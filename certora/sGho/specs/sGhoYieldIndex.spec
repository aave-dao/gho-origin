// User actions leave a later share price unchanged when both price reads succeed.
// Cancelling a new rate before it starts preserves both the later price and whether it can be read.

methods {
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


/// Check that an intervening user action leaves a later index reading unchanged when both reads succeed.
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
    require storedPendingRateEffectiveAt(schedule) <= schedule.block.timestamp;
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