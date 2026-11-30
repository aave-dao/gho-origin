// The last recorded update cannot be in the future.
// Both the current rate and any scheduled rate stay within the vault's limit.
// A scheduled rate starts after the last update. With no change scheduled, the stored pending rate is zero.
// The stored share price is either zero or at least one GHO per share.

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

    // Use the two index bounds below to check which values a checkpoint can store.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);
}

// Give identical starting indices, rates and timestamps the same modeled accrual result.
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
    {
        preserved with (env eF) {
            require eF.block.timestamp <= e.block.timestamp, "calls happen before the time the invariant is read at";
        }
    }

/// The stored current and scheduled rates never exceed MAX_SAFE_RATE.
invariant ratesBounded()
    storedTargetRate() <= MAX_SAFE_RATE() && storedPendingTargetRate() <= MAX_SAFE_RATE();

/// A pending change starts strictly after the checkpoint, and both pending fields are zero when no change is scheduled.
invariant pendingScheduleConsistent()
    (storedPendingRateEffectiveAt() == 0 || storedPendingRateEffectiveAt() > storedLastUpdate())
    && (storedPendingRateEffectiveAt() == 0 => storedPendingTargetRate() == 0)
    {
        preserved with (env eF) {
            requireInvariant lastUpdateNotInFuture(eF);
        }
    }

/// The stored index is either zero, as in a fresh proxy, or at least RAY.
invariant yieldIndexAtLeastRay()
    storedYieldIndex() == 0 || storedYieldIndex() >= RAY();
