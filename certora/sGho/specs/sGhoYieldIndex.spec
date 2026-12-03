// User actions leave a later share price unchanged when both price reads succeed.
// Cancelling a new rate before it starts preserves both the later price and whether it can be read.
// No call drops an effective update: the rate in force changes only when setTargetRate takes effect in the same block.
// cancelPendingTargetRate reverts only without the role, without an update still pending, or with ETH attached.

methods {

    // Read the stored time at which the pending rate takes effect.
    function storedPendingRateEffectiveAt() external returns (uint40) envfree;
    function hasRole(bytes32, address) external returns (bool) envfree;
    function RATE_CANCELLER_ROLE() external returns (bytes32) envfree;

    // Give identical accrual inputs the same outcome, including whether accrual reverts.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => modelAccrual(index, rate, fromTimestamp, toTimestamp);
}

// Assign a fixed index to each starting index, rate and time interval.
persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;
// Record whether accrual reverts for each combination of those inputs.
persistent ghost accrualReverts(uint120, uint16, uint40, uint256) returns bool;

// Reproduce the modeled revert or return the modeled index for the same inputs.
function modelAccrual(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp) returns uint120 {
    if (accrualReverts(index, rate, fromTimestamp, toTimestamp)) {
        revert();
    }
    return accrueG(index, rate, fromTimestamp, toTimestamp);
}

/// Select state-changing calls that neither initialize the vault nor set or cancel a rate.
definition isUserAction(method f) returns bool =
    !f.isView && !f.isPure
    && f.selector != sig:setTargetRate(uint16,uint40).selector
    && f.selector != sig:cancelPendingTargetRate().selector
    && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector;


/// A user action does not change the yield index.
rule indexIndependentOfUserActions(method f) filtered { f -> isUserAction(f) } {
    env e1; env e2; calldataarg args;
    require e2.block.timestamp >= e1.block.timestamp, "the index is read after the action";

    storage init = lastStorage;

    // Read the index before the action.
    uint256 untouched = currentYieldIndex(e2);

    // Call the action.
    f(e1, args) at init;

    // Check that the index is unchanged.
    uint256 touched = currentYieldIndex(e2);

    assert touched == untouched, "an action other than a rate change moved the yield index";
}

/// Check that scheduling and cancelling a future rate change preserves whether a later index read succeeds and what it returns.
rule cancellingEqualsNeverScheduling(env schedule, env cancel, env reader, uint16 rate, uint40 effectiveAt) {
    // No scheduled change is still waiting, so setTargetRate does not replace one that cancel cannot restore.
    require storedPendingRateEffectiveAt() <= schedule.block.timestamp;
    require schedule.block.timestamp <= cancel.block.timestamp;
    require cancel.block.timestamp <= reader.block.timestamp;

    // Read the index before the schedule and cancel.
    uint256 untouched = currentYieldIndex@withrevert(reader);
    bool untouchedReverted = lastReverted;

    setTargetRate(schedule, rate, effectiveAt);
    cancelPendingTargetRate(cancel);
    uint256 cancelled = currentYieldIndex@withrevert(reader);

    assert lastReverted == untouchedReverted, "cancellation changed whether the index can be read";
    assert !untouchedReverted => cancelled == untouched, "cancellation changed the live index";
}

/// No call drops an effective update. The rate in force, the time it started and the index at that time
/// change only when setTargetRate takes effect in the same block.
rule noCallDropsEffectiveUpdate(method f, env e, calldataarg args, uint16 newRate, uint40 effectiveAt)
filtered {
    f -> !f.isView && !f.isPure && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector
} {
    require e.block.timestamp > 0, "block time is never zero";

    // Read the checkpoint as the views resolve it, with an update that is already effective counted in.
    uint16 rateBefore = targetRate(e);
    uint256 startBefore = lastUpdate(e);
    uint256 indexBefore = yieldIndex(e);
    // An immediate rate change must start from the index accrued up to now.
    uint256 indexNow = currentYieldIndex@withrevert(e);
    bool indexNowReverted = lastReverted;

    // Call setTargetRate with named arguments so the rule knows when the new rate takes effect.
    if (f.selector == sig:setTargetRate(uint16,uint40).selector) {
        setTargetRate(e, newRate, effectiveAt);
    } else {
        f(e, args);
    }

    bool immediateRateChange = f.selector == sig:setTargetRate(uint16,uint40).selector && effectiveAt == e.block.timestamp;

    assert !immediateRateChange => (targetRate(e) == rateBefore && lastUpdate(e) == startBefore && yieldIndex(e) == indexBefore),"a call changed the rate in force, its start time or its starting index";
    assert immediateRateChange => (targetRate(e) == newRate && lastUpdate(e) == e.block.timestamp), "an immediate rate change did not take effect in this block";
    assert immediateRateChange => (!indexNowReverted && yieldIndex(e) == indexNow), "an immediate rate change did not start from the index accrued up to now";
}

/// cancelPendingTargetRate reverts only without the role, without an update still pending, or with ETH attached.
rule cancelRevertsOnlyWithoutRoleOrPending(env e) {
    bool authorized = hasRole(RATE_CANCELLER_ROLE(), e.msg.sender);
    bool stillPending = storedPendingRateEffectiveAt() > e.block.timestamp;

    cancelPendingTargetRate@withrevert(e);

    assert lastReverted <=> (!authorized || !stillPending || e.msg.value != 0), "the cancel reverted for an authorized caller with an update still pending, or succeeded without one";
}
