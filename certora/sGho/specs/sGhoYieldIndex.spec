// User actions leave a later share price unchanged when both price reads succeed.
// Two vaults with the same stored yield data quote the same value for a fixed number of shares at the same time.
// Cancelling a new rate before it starts preserves both the later price and whether it can be read.

// Use a second vault with separate storage to compare quotes at the same time.
using sGhoPeerHarness as peer;

methods {
    // Give both vaults the same accrual model so identical inputs produce the same outcome.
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
    !f.isView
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

/// Check that vaults with matching stored yield data quote the same GHO amount for RAY shares at the same time.
rule sameYieldDataSameQuote(env readerA, env readerB) {
    
    // Check that the timestamps and stored data are the same.
    require readerA.block.timestamp == readerB.block.timestamp;
    require storedYieldIndex(readerA) == peer.storedYieldIndex(readerB);
    require storedLastUpdate(readerA) == peer.storedLastUpdate(readerB);
    require storedTargetRate(readerA) == peer.storedTargetRate(readerB);
    require storedPendingRateEffectiveAt(readerA) == peer.storedPendingRateEffectiveAt(readerB);
    require storedPendingTargetRate(readerA) == peer.storedPendingTargetRate(readerB);

    // Converting RAY shares exposes the live index exactly.
    uint256 ray = 10 ^ 27;
    // Convert the index to GHO.
    uint256 quoteA = convertToAssets(readerA, ray);
    uint256 quoteB = peer.convertToAssets(readerB, ray);

    assert quoteA == quoteB, "vaults quote different live indices";
}

/// Check that scheduling and cancelling a future rate change preserves whether a later index read succeeds and what it returns.
rule cancellingEqualsNeverScheduling(env schedule, env cancel, env reader, uint16 rate, uint40 effectiveAt) {
    // Check that the schedule is before the schedule timestamp.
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
