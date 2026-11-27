/*
 * sGho checkpoint invariants, stated on raw storage.
 *
 * `_accrueYieldIndex` is replaced by an uninterpreted function with two axioms, both true of the
 * real function whenever it does not revert:
 *   - it never returns less than its input index: the growth factor starts at RAY and every
 *     rounded product of two values at least RAY is at least RAY;
 *   - an index of 0 stays 0: `0.mulDiv(g, RAY) == 0`.
 */

methods {
    function MAX_SAFE_RATE() external returns (uint16) envfree;
    function storedYieldIndex() external returns (uint120) envfree;
    function storedLastUpdate() external returns (uint40) envfree;
    function storedTargetRate() external returns (uint16) envfree;
    function storedPendingRateEffectiveAt() external returns (uint40) envfree;
    function storedPendingTargetRate() external returns (uint16) envfree;

    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);
}

// Axioms for the accrueG function
persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120 {
    // holds because every rounded product of numbers ≥ RAY is still ≥ RAY.
    axiom forall uint120 i. forall uint16 r. forall uint40 f. forall uint256 t. accrueG(i, r, f, t) >= i;
    // an index of 0 stays 0: `0.mulDiv(g, RAY) == 0`.
    axiom forall uint16 r. forall uint40 f. forall uint256 t. accrueG(0, r, f, t) == 0;
}

definition RAY() returns mathint = 10 ^ 27;

/*
 * 1. The checkpoint is never in the future.
 * `e` is the time the invariant is read at. Every call happens no later than that.
 */
invariant lastUpdateNotInFuture(env e)
    storedLastUpdate() <= e.block.timestamp
    {
        preserved with (env eF) {
            require eF.block.timestamp <= e.block.timestamp, "calls happen before the time the invariant is read at";
        }
    }

/// 2. The current and scheduled rates never exceed MAX_SAFE_RATE.
invariant ratesBounded()
    storedTargetRate() <= MAX_SAFE_RATE() && storedPendingTargetRate() <= MAX_SAFE_RATE();

/*
 * 3. A scheduled rate change is either absent (both fields 0) or strictly after the checkpoint.
 */
invariant pendingScheduleConsistent()
    (storedPendingRateEffectiveAt() == 0 || storedPendingRateEffectiveAt() > storedLastUpdate())
    && (storedPendingRateEffectiveAt() == 0 => storedPendingTargetRate() == 0)
    {
        preserved with (env eF) {
            requireInvariant lastUpdateNotInFuture(eF);
        }
    }

/*
 * 4. The stored yield index is at least RAY once set.
 * Before `initialize` the proxy storage is zero, so the base case needs the `== 0` disjunct.
 */
invariant yieldIndexAtLeastRay()
    storedYieldIndex() == 0 || storedYieldIndex() >= RAY();
