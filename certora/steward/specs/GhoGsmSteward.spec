// An exposure cap update respects the delay, maximum change and range set for the GSM, and is recorded.
// A fee update respects the delay, and the limits of each fee that changes, sets the strategy with both fees, and is recorded.
// Each entrypoint other than role management reverts for a sender without its role.
// The council cannot update while the steward is paused.
// Only the council updates move the timestamps, and only the admin setters move the configs.
// A stored config never has its minimum value above its maximum value.

import "shared/stewardBase.spec";

using FixedFeeStrategyFactory as factory;

methods {
    function getGsmExposureCapConfig(address) external returns (IGhoGsmSteward.GsmExposureCapConfig) envfree;
    function getGsmBuySellFeesConfig(address) external returns (IGhoGsmSteward.GsmBuySellFeesConfig) envfree;
    function getGsmExposureCapLastUpdated(address) external returns (uint40) envfree;
    function getGsmBuySellFeesLastUpdated(address) external returns (uint40) envfree;
    function factory.getFixedFeeStrategy(uint256, uint256) external returns (address) envfree;

    function _.getExposureCap() external => getExposureCap(calledContract) expect uint128;
    function _.updateExposureCap(uint128 newExposureCap) external =>
        setExposureCap(calledContract, newExposureCap) expect void;

    function _.getFeeStrategy() external => getFeeStrategy(calledContract) expect address;
    function _.updateFeeStrategy(address newFeeStrategy) external =>
        setFeeStrategy(calledContract, newFeeStrategy) expect void;

    // The steward reads the fees on 1e4, which gives the fees in bps.
    function _.getBuyFee(uint256) external => buyFeeOf(calledContract) expect uint256;
    function _.getSellFee(uint256) external => sellFeeOf(calledContract) expect uint256;
}

persistent ghost mapping(address => uint128) exposureCap;
persistent ghost mapping(address => address) feeStrategy;
persistent ghost buyFeeOf(address) returns uint256;
persistent ghost sellFeeOf(address) returns uint256;

function getExposureCap(address gsm) returns uint128 {
    return exposureCap[gsm];
}

function setExposureCap(address gsm, uint128 newExposureCap) {
    exposureCap[gsm] = newExposureCap;
}

function getFeeStrategy(address gsm) returns address {
    return feeStrategy[gsm];
}

function setFeeStrategy(address gsm, address newFeeStrategy) {
    feeStrategy[gsm] = newFeeStrategy;
}

definition isUpdate(method f) returns bool =
    f.selector == sig:updateGsmExposureCap(address,uint128).selector
    || f.selector == sig:updateGsmBuySellFees(address,uint256,uint256).selector;

// Any entrypoint not listed here falls back to the admin role, so a new one with another role fails the rule.
function roleFor(method f) returns bytes32 {
    if (isUpdate(f)) {
        return RISK_COUNCIL_ROLE();
    }
    if (isPauseManagement(f)) {
        return PAUSE_GUARDIAN_ROLE();
    }
    return DEFAULT_ADMIN_ROLE();
}

/// Each steward entrypoint other than role management reverts for a sender without its role.
rule onlyRoleHolderCalls(method f, env e, calldataarg args) filtered { f -> !f.isView && !isRoleManagement(f) } {
    bool authorized = hasRole(roleFor(f), e.msg.sender);

    f@withrevert(e, args);

    assert !authorized => lastReverted, "a sender without the required role called the steward";
}

/// The council cannot update a parameter while the steward is paused.
rule pauseBlocksUpdates(method f, env e, calldataarg args) filtered { f -> isUpdate(f) } {
    bool pausedBefore = paused();

    f@withrevert(e, args);

    assert pausedBefore => lastReverted, "a parameter was updated while paused";
}

/// An exposure cap update respects the config of the GSM, never starts from zero, and is recorded.
rule exposureCapUpdateRespectsLimits(env e, address gsm, uint128 newExposureCap) {
    IGhoGsmSteward.GsmExposureCapConfig config = getGsmExposureCapConfig(gsm);
    uint40 lastUpdatedBefore = getGsmExposureCapLastUpdated(gsm);
    uint128 exposureCapBefore = exposureCap[gsm];

    updateGsmExposureCap(e, gsm, newExposureCap);

    assert exposureCapBefore != 0, "an exposure cap of zero was updated";
    assert newExposureCap != exposureCapBefore, "an update without a change succeeded";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "the delay has not elapsed";
    assert respectsRelativeLimits(config.exposureCap, exposureCapBefore, newExposureCap), "the update is outside the limits";
    assert exposureCap[gsm] == newExposureCap, "the new exposure cap was not set";
    assert getGsmExposureCapLastUpdated(gsm) == require_uint40(e.block.timestamp), "the update was not recorded";
}

/// A fee update respects the delay, and each fee that changes respects its limits.
rule feesUpdateRespectsLimits(env e, address gsm, uint256 newBuyFee, uint256 newSellFee) {
    IGhoGsmSteward.GsmBuySellFeesConfig config = getGsmBuySellFeesConfig(gsm);
    uint40 lastUpdatedBefore = getGsmBuySellFeesLastUpdated(gsm);
    uint256 buyFeeBefore = buyFeeOf(feeStrategy[gsm]);
    uint256 sellFeeBefore = sellFeeOf(feeStrategy[gsm]);

    updateGsmBuySellFees(e, gsm, newBuyFee, newSellFee);

    assert newBuyFee != buyFeeBefore || newSellFee != sellFeeBefore, "an update without a change succeeded";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "the delay has not elapsed";
    assert newBuyFee != buyFeeBefore
        => respectsAbsoluteLimits(config.buyFee, buyFeeBefore, newBuyFee), "the buy fee is outside the limits";
    assert newSellFee != sellFeeBefore
        => respectsAbsoluteLimits(config.sellFee, sellFeeBefore, newSellFee), "the sell fee is outside the limits";
}

/// A fee update sets the strategy that the factory holds for both fees, and is recorded.
rule feesUpdateIsSet(env e, address gsm, uint256 newBuyFee, uint256 newSellFee) {
    address feeStrategyBefore = feeStrategy[gsm];

    updateGsmBuySellFees(e, gsm, newBuyFee, newSellFee);

    assert feeStrategyBefore != 0, "the fees of a GSM without a strategy were updated";
    assert feeStrategy[gsm] == factory.getFixedFeeStrategy(newBuyFee, newSellFee), "the new strategy was not set";
    assert getGsmBuySellFeesLastUpdated(gsm) == require_uint40(e.block.timestamp), "the update was not recorded";
}

/// Only the matching council update moves a timestamp.
rule lastUpdatedChangesOnlyByUpdate(method f, env e, calldataarg args, address gsm) filtered { f -> !f.isView } {
    uint40 exposureCapLastUpdatedBefore = getGsmExposureCapLastUpdated(gsm);
    uint40 feesLastUpdatedBefore = getGsmBuySellFeesLastUpdated(gsm);

    f(e, args);

    assert getGsmExposureCapLastUpdated(gsm) != exposureCapLastUpdatedBefore
        => f.selector == sig:updateGsmExposureCap(address,uint128).selector, "another function moved the exposure cap timestamp";
    assert getGsmBuySellFeesLastUpdated(gsm) != feesLastUpdatedBefore
        => f.selector == sig:updateGsmBuySellFees(address,uint256,uint256).selector, "another function moved the fees timestamp";
}

/// Only the matching admin setter moves a config.
rule configChangesOnlyBySetter(method f, env e, calldataarg args, address gsm) filtered { f -> !f.isView } {
    IGhoGsmSteward.GsmExposureCapConfig exposureCapConfigBefore = getGsmExposureCapConfig(gsm);
    IGhoGsmSteward.GsmBuySellFeesConfig feesConfigBefore = getGsmBuySellFeesConfig(gsm);

    f(e, args);

    IGhoGsmSteward.GsmExposureCapConfig exposureCapConfigAfter = getGsmExposureCapConfig(gsm);
    IGhoGsmSteward.GsmBuySellFeesConfig feesConfigAfter = getGsmBuySellFeesConfig(gsm);
    assert exposureCapConfigBefore.minDelay != exposureCapConfigAfter.minDelay
        || !isSameRelativeLimits(exposureCapConfigBefore.exposureCap, exposureCapConfigAfter.exposureCap)
        => f.selector == sig:setGsmExposureCapConfig(address,IGhoGsmSteward.GsmExposureCapConfig).selector, "another function moved the exposure cap config";
    assert feesConfigBefore.minDelay != feesConfigAfter.minDelay
        || !isSameAbsoluteLimits(feesConfigBefore.buyFee, feesConfigAfter.buyFee)
        || !isSameAbsoluteLimits(feesConfigBefore.sellFee, feesConfigAfter.sellFee)
        => f.selector == sig:setGsmBuySellFeesConfig(address,IGhoGsmSteward.GsmBuySellFeesConfig).selector, "another function moved the fees config";
}

/// The minimum value of an exposure cap config is never above its maximum value.
invariant exposureCapConfigIsValid(address gsm)
    getGsmExposureCapConfig(gsm).exposureCap.minValue <= getGsmExposureCapConfig(gsm).exposureCap.maxValue;

/// The minimum values of a fees config are never above their maximum values.
invariant feesConfigIsValid(address gsm)
    getGsmBuySellFeesConfig(gsm).buyFee.minValue <= getGsmBuySellFeesConfig(gsm).buyFee.maxValue
    && getGsmBuySellFeesConfig(gsm).sellFee.minValue <= getGsmBuySellFeesConfig(gsm).sellFee.maxValue;

/// Every function has a path that does not revert.
rule sanity(method f, env e, calldataarg args) {
    f(e, args);
    satisfy true;
}
