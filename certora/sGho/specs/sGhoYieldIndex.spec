/*
 * sGho yield index properties.
 *
 * Both vaults use the same model of the pure `_accrueYieldIndex`. Its four arguments determine
 * whether accrual reverts and the index it returns on success. The rounding formula is abstract.
 */

using sGhoPeerHarness as peer;

methods {
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => modelAccrual(index, rate, fromTimestamp, toTimestamp);
}

persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;
persistent ghost accrualReverts(uint120, uint16, uint40, uint256) returns bool;

function modelAccrual(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp) returns uint120 {
    if (accrualReverts(index, rate, fromTimestamp, toTimestamp)) {
        revert();
    }
    return accrueG(index, rate, fromTimestamp, toTimestamp);
}

/// Every state-changing call except rate management and initialization.
definition isUserAction(method f) returns bool =
    !f.isView
    && f.selector != sig:setTargetRate(uint16,uint40).selector
    && f.selector != sig:cancelPendingTargetRate().selector
    && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector;

/// The yield index at a later time does not depend on what anyone did in between, other than
/// setting or cancelling a rate.
rule indexIndependentOfUserActions(method f) filtered { f -> isUserAction(f) } {
    env e1; env e2; calldataarg args;
    require e2.block.timestamp >= e1.block.timestamp, "the index is read after the action";

    storage init = lastStorage;

    uint256 untouched = currentYieldIndex(e2);

    f(e1, args) at init;
    uint256 touched = currentYieldIndex(e2);

    assert touched == untouched, "an action other than a rate change moved the yield index";
}

/// At the same time, vaults with matching raw yield fields give any reader the same public quote.
rule sameYieldDataSameQuote(env readerA, env readerB) {
    
    require readerA.block.timestamp == readerB.block.timestamp;
    require storedYieldIndex(readerA) == peer.storedYieldIndex(readerB);
    require storedLastUpdate(readerA) == peer.storedLastUpdate(readerB);
    require storedTargetRate(readerA) == peer.storedTargetRate(readerB);
    require storedPendingRateEffectiveAt(readerA) == peer.storedPendingRateEffectiveAt(readerB);
    require storedPendingTargetRate(readerA) == peer.storedPendingTargetRate(readerB);

    // Converting RAY shares exposes the live index exactly.
    uint256 ray = 10 ^ 27;
    uint256 quoteA = convertToAssets(readerA, ray);
    uint256 quoteB = peer.convertToAssets(readerB, ray);

    assert quoteA == quoteB, "vaults quote different live indices";
}

/// A future rate change cancelled before it takes effect leaves every later live index read unchanged.
rule cancellingEqualsNeverScheduling(env schedule, env cancel, env reader, uint16 rate, uint40 effectiveAt) {
    // Replacing a still-pending change would discard the original schedule.
    require storedPendingRateEffectiveAt(schedule) <= schedule.block.timestamp;
    require schedule.block.timestamp <= cancel.block.timestamp;
    require cancel.block.timestamp <= reader.block.timestamp;

    uint256 untouched = currentYieldIndex@withrevert(reader);
    bool untouchedReverted = lastReverted;

    setTargetRate(schedule, rate, effectiveAt);
    cancelPendingTargetRate(cancel);
    uint256 cancelled = currentYieldIndex@withrevert(reader);

    assert lastReverted == untouchedReverted, "cancellation changed whether the index can be read";
    assert !untouchedReverted => cancelled == untouched, "cancellation changed the live index";
}
