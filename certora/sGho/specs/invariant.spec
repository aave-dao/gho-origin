// The last recorded update cannot be in the future.
// Both the current rate and any scheduled rate stay within the vault's limit.
// A scheduled rate starts after the last update. With no change scheduled, the stored pending rate is zero.
// An initialized vault's stored share price is at least one GHO per share. Before initialization it is zero.
// At a fixed timestamp, an entry cannot take the value of outstanding shares over the supply cap.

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
// accrualNeverLowersIndex in accrualScaling.spec proves both axioms against the real accrual code.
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
            require eF.block.timestamp <= e.block.timestamp, "calls happen before the time the invariant is read at";
        }
    }

/// The stored current and scheduled rates never exceed MAX_SAFE_RATE.
invariant ratesBounded()
    storedTargetRate() <= MAX_SAFE_RATE() && storedPendingTargetRate() <= MAX_SAFE_RATE()
    filtered { f -> !f.isPure }

/// A pending change starts strictly after the checkpoint, and both pending fields are zero when no change is scheduled.
invariant pendingScheduleConsistent()
    (storedPendingRateEffectiveAt() == 0 || storedPendingRateEffectiveAt() > storedLastUpdate())
    && (storedPendingRateEffectiveAt() == 0 => storedPendingTargetRate() == 0)
    filtered { f -> !f.isPure }
    {
        // Sound: lastUpdateNotInFuture is proven for every env, and the state before a call at eF was built by calls no later than eF.
        preserved with (env eF) {
            requireInvariant lastUpdateNotInFuture(eF);
            // Sound: block time is a Unix time, so it is never zero. Zero is also the stored value for "no change scheduled",
            // so at time zero setTargetRate(rate, 0) would pass the past-timestamp check and store a rate with no effective time.
            require eF.block.timestamp > 0, "block time is never zero";
        }
    }

/// An initialized vault stores an index of at least RAY. Before initialization the index is zero.
/// "Initialized" means version SGHO_REVISION: the constructor sets the maximum version while the index is still zero.
invariant yieldIndexAtLeastRay()
    initializedVersion() == SGHO_REVISION() ? storedYieldIndex() >= RAY() : storedYieldIndex() == 0
    filtered { f -> !f.isPure }

// Value all outstanding shares at the live index, scaled by RAY and not rounded.
function outstandingAssets(env e) returns mathint {
    return totalSupply() * currentYieldIndex(e);
}

/// An entry that starts within the cap must finish within it. Above the cap, only a zero-size entry may succeed.
rule entryRespectsSupplyCap(method f, env e, uint256 amount, address receiver)
filtered {
    f -> f.selector == sig:deposit(uint256,address).selector
      || f.selector == sig:mint(uint256,address).selector
      || f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector
} {
    mathint cap = supplyCap() * 10 ^ 18 * RAY();
    mathint before = outstandingAssets(e);

    if (f.selector == sig:deposit(uint256,address).selector) {
        deposit(e, amount, receiver);
    } else if (f.selector == sig:mint(uint256,address).selector) {
        mint(e, amount, receiver);
    } else {
        uint256 deadline; IsGho.SignatureParams signature;
        depositWithPermit(e, amount, receiver, deadline, signature);
    }

    assert before <= cap => outstandingAssets(e) <= cap, "entry crossed the supply cap";
    assert before > cap => amount == 0, "a positive entry succeeded above the supply cap";
}
