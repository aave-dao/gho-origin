// The last recorded update cannot be in the future.
// Both the current rate and any scheduled rate stay within the vault's limit.
// A scheduled rate starts after the last update. With no change scheduled, the stored pending rate is zero.
// An initialized vault's stored share price is at least one GHO per share. Before initialization it is zero.
// An initialized vault's last update is positive, and initialize rejects a zero or future one.
// At a fixed timestamp, an entry cannot take the value of outstanding shares over the supply cap, and every entry at or above it reverts.

import "../../gsm/specs/shared/mulDiv_summaries.spec";

methods {
    // Read the contract's upper bound for current and scheduled rates.
    function MAX_SAFE_RATE() external returns (uint16) envfree;
    // Read the yield index recorded at the last checkpoint.
    function storedYieldIndex() external returns (uint120) envfree;
    // Read the timestamp recorded at the last checkpoint.
    function storedLastUpdate() external returns (uint40) envfree;
    // Read the target rate recorded at the last checkpoint.
    function storedTargetRate() external returns (uint16) envfree;
    // Read the stored time at which the pending rate takes effect.
    function storedPendingRateEffectiveAt() external returns (uint40) envfree;
    // Read the rate stored for the pending change.
    function storedPendingTargetRate() external returns (uint16) envfree;
    function initializedVersion() external returns (uint64) envfree;
    function SGHO_REVISION() external returns (uint64) envfree;
    function supplyCap() external returns (uint256) envfree;
    function totalSupply() external returns (uint256) envfree;

    // Use the two index bounds below to check which values a checkpoint can store.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);
    function Math.mulDiv(uint256 x, uint256 y, uint256 d, Math.Rounding rounding)
        internal returns (uint256) => mulDivNondetRounding(x, y, d,
            rounding == Math.Rounding.Ceil || rounding == Math.Rounding.Expand);
}

// Give identical starting indices, rates and timestamps the same modeled accrual result.
// accrualNeverLowersIndex in accrualScaling.spec proves both axioms against the real accrual code, given a growth
// factor of at least RAY (compoundedInterestFloor.spec).
persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120 {
    // Model nondecreasing accrual because the rounded growth factor is at least RAY.
    axiom forall uint120 i. forall uint16 r. forall uint40 f. forall uint256 t. accrueG(i, r, f, t) >= i;
    // Keep a zero index at zero because multiplying by any growth factor still gives zero.
    axiom forall uint16 r. forall uint40 f. forall uint256 t. accrueG(0, r, f, t) == 0;
}

// Define RAY as the index at which one share is worth one unit of GHO.
definition RAY() returns mathint = 10 ^ 27;

/// The stored checkpoint cannot be later than the time it is read.
invariant lastUpdateNotInFuture(env e)
    storedLastUpdate() <= e.block.timestamp
    filtered { f -> !f.isPure }
    {
        // Sound: block time never decreases, so every call that built the state read at e ran at or before e.
        preserved with (env eF) {
            require eF.block.timestamp <= e.block.timestamp, "Calls happen before the time the invariant is read at";
        }
    }

/// The stored current and scheduled rates never exceed MAX_SAFE_RATE.
invariant ratesBounded()
    storedTargetRate() <= MAX_SAFE_RATE() && storedPendingTargetRate() <= MAX_SAFE_RATE()
    filtered { f -> !f.isPure }

/// A pending change starts strictly after the checkpoint, and both pending fields are zero when no change is scheduled.
invariant pendingScheduleConsistent()
    initializedVersion() == SGHO_REVISION() => (
        (storedPendingRateEffectiveAt() == 0 || storedPendingRateEffectiveAt() > storedLastUpdate())
        && (storedPendingRateEffectiveAt() == 0 => storedPendingTargetRate() == 0)
    )
    filtered { f -> !f.isPure }
    {
        // An initialized vault has 0 < storedLastUpdate() <= eF.block.timestamp, so block time is positive.
        preserved with (env eF) {
            requireInvariant lastUpdateNotInFuture(eF);
            requireInvariant lastUpdatePositive();
        }
    }

/// An initialized vault stores an index of at least RAY. Before initialization the index is zero.
/// "Initialized" means version SGHO_REVISION: the constructor sets the maximum version while the index is still zero.
invariant yieldIndexAtLeastRay()
    initializedVersion() == SGHO_REVISION() ? storedYieldIndex() >= RAY() : storedYieldIndex() == 0
    filtered { f -> !f.isPure }

/// An initialized vault stores a positive checkpoint timestamp, so accrual never starts from time zero.
invariant lastUpdatePositive()
    initializedVersion() == SGHO_REVISION() => storedLastUpdate() > 0
    filtered { f -> !f.isPure }

// Value all outstanding shares at the live index, scaled by RAY and not rounded.
function outstandingAssets(env e) returns mathint {
    return totalSupply() * currentYieldIndex(e);
}

/// A successful entry finishes within the cap. Every entry at or above the cap reverts.
rule entryRespectsSupplyCap(method f, env e, uint256 amount, address receiver)
filtered {
    f -> f.selector == sig:deposit(uint256,address).selector
      || f.selector == sig:mint(uint256,address).selector
      || f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector
} {
    mathint cap = supplyCap() * 10 ^ 18 * RAY();
    mathint before = outstandingAssets(e);

    if (f.selector == sig:deposit(uint256,address).selector) {
        deposit@withrevert(e, amount, receiver);
    } else if (f.selector == sig:mint(uint256,address).selector) {
        mint@withrevert(e, amount, receiver);
    } else {
        uint256 deadline; IsGho.SignatureParams signature;
        depositWithPermit@withrevert(e, amount, receiver, deadline, signature);
    }
    bool reverted = lastReverted;

    assert before >= cap => reverted, "an entry succeeded at or above the supply cap";
    assert !reverted => outstandingAssets(e) <= cap, "entry crossed the supply cap";
}

/// initialize reverts on a zero or future checkpoint timestamp.
rule initializeRejectsInvalidLastUpdate(env e, address gho, uint40 cap, address owner, uint120 index, uint40 lastUpdate, uint16 rate) {
    initialize@withrevert(e, gho, cap, owner, index, lastUpdate, rate);

    assert (lastUpdate == 0 || lastUpdate > e.block.timestamp) => lastReverted, "initialize accepted a zero or future checkpoint";
}
