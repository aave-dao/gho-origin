// User actions leave a later share price unchanged when both price reads succeed.
// Cancelling a new rate before it starts preserves both the later price and whether it can be read,
// when no earlier scheduled change is still waiting.
// No call except initialize drops an effective update: the rate in force changes only when setTargetRate takes effect
// in the same block.
// Once a scheduled update is due, the views that do not revert report its rate from its effective time.
// cancelPendingTargetRate reverts only without the role, without an update still pending, or with ETH attached.
// Scheduling the same rate and effective time at two different times gives the same index at any later time,
// unless an older scheduled change becomes due between the two calls.

methods {

    // Read the stored time at which the pending rate takes effect.
    function storedPendingRateEffectiveAt() external returns (uint40) envfree;
    function storedPendingTargetRate() external returns (uint16) envfree;
    function storedYieldIndex() external returns (uint120) envfree;
    function storedTargetRate() external returns (uint16) envfree;
    function storedLastUpdate() external returns (uint40) envfree;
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
    require e2.block.timestamp >= e1.block.timestamp, "Index is read after the action";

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
    require storedPendingRateEffectiveAt() <= schedule.block.timestamp, "No scheduled change is still waiting";
    require schedule.block.timestamp <= cancel.block.timestamp, "Cancel comes after the schedule";
    require cancel.block.timestamp <= reader.block.timestamp, "Index is read after the cancel";

    // Read the index before the schedule and cancel.
    uint256 untouched = currentYieldIndex@withrevert(reader);
    bool untouchedReverted = lastReverted;

    setTargetRate(schedule, rate, effectiveAt);
    cancelPendingTargetRate(cancel);
    uint256 cancelled = currentYieldIndex@withrevert(reader);

    assert lastReverted == untouchedReverted, "cancellation changed whether the index can be read";
    assert !untouchedReverted => cancelled == untouched, "cancellation changed the live index";
}

/// No call except initialize drops an effective update. The rate in force, the time it started and the index at that time
/// change only when setTargetRate takes effect in the same block.
rule noCallDropsEffectiveUpdate(method f, env e, calldataarg args, uint16 newRate, uint40 effectiveAt)
filtered {
    f -> !f.isView && !f.isPure && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector
} {
    require e.block.timestamp > 0, "Block time is never zero";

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

/// Once a scheduled update is due, the views report its rate as the rate in force, starting at its effective time,
/// from the index accrued at the old rate up to that time. Each view is checked whenever it does not revert.
rule dueUpdateTakesEffect(env e) {
    uint40 effectiveAt = storedPendingRateEffectiveAt();
    require effectiveAt != 0 && e.block.timestamp >= effectiveAt, "A scheduled update is due";
    uint120 accruedToEffectiveAt = accrueG(storedYieldIndex(), storedTargetRate(), storedLastUpdate(), effectiveAt);

    uint16 rate = targetRate@withrevert(e);
    bool rateReverted = lastReverted;
    uint256 start = lastUpdate@withrevert(e);
    bool startReverted = lastReverted;
    uint256 index = yieldIndex@withrevert(e);
    bool indexReverted = lastReverted;

    assert !rateReverted => rate == storedPendingTargetRate(), "a due update did not become the rate in force";
    assert !startReverted => start == effectiveAt, "a due update did not start at its effective time";
    assert !indexReverted => index == accruedToEffectiveAt, "a due update did not start from the index accrued at the old rate";
}

/// cancelPendingTargetRate reverts only without the role, without an update still pending, or with ETH attached.
rule cancelRevertsOnlyWithoutRoleOrPending(env e) {
    bool authorized = hasRole(RATE_CANCELLER_ROLE(), e.msg.sender);
    bool stillPending = storedPendingRateEffectiveAt() > e.block.timestamp;

    cancelPendingTargetRate@withrevert(e);

    assert lastReverted <=> (!authorized || !stillPending || e.msg.value != 0), "the cancel reverted for an authorized caller with an update still pending, or succeeded without one";
}

/// Scheduling the same rate and effective time at two different times gives the same index at any later time.
/// Holds when the older scheduled change is due on every chain or on none when the new one arrives.
/// Not covered: an older change that becomes due between the two calls. 
rule scheduleTimeDoesNotChangeIndex(env early, env late, env reader, uint16 rate, uint40 effectiveAt) {
    require early.block.timestamp <= late.block.timestamp, "First call is the earlier one";
    require late.block.timestamp <= reader.block.timestamp, "Index is read after both calls";

    // An older scheduled change that falls between the two calls is cancelled by one and applied by the other.
    uint40 olderEffectiveAt = storedPendingRateEffectiveAt();
    require olderEffectiveAt <= early.block.timestamp || olderEffectiveAt > late.block.timestamp, "An older scheduled change is due at both calls or at neither";
    
    // Save the state before the early call.
    storage init = lastStorage;

    // Call the early setTargetRate.
    setTargetRate(early, rate, effectiveAt);
    uint256 earlyIndex = currentYieldIndex@withrevert(reader);
    bool earlyReverted = lastReverted;
    
    // Call the late setTargetRate.
    setTargetRate(late, rate, effectiveAt) at init;
    uint256 lateIndex = currentYieldIndex@withrevert(reader);
    
    // Check that the index is unchanged.
    assert lastReverted == earlyReverted, "the call time changed whether the index can be read";
    assert !earlyReverted => lateIndex == earlyIndex, "the call time changed the index";
}
