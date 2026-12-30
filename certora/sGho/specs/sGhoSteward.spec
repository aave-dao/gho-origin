// A compromised steward role is limited by delays and bounds.
// A rate update starts at least MINIMUM_RATE_DELAY later, respects its limits, and the current rate does not change in the call.
// A cancellation clears the pending rate update and leaves the current rate unchanged.
// A supply cap update respects its limits, and is recorded. A supply cap of 0 cannot be updated.
// Funding respects the delay and the range of amounts, and leaves the steward's own source balance unchanged.
// sGho gains at least the requested GHO on every route and exactly that amount on fundSGho.
// Each entrypoint other than role management reverts for a sender without its role.
// No update and no funding is possible while the steward is paused.
// Only the updates and fundings move the timestamps, and only the admin setters move the configs.
// A stored config never has its minimum value above its maximum value.
// A zero funding, an unchanged rate or cap, and an invalid funding source revert.

import "../../steward/specs/shared/stewardBase.spec";

using sGhoHarness as sgho;
using DummyERC20A as gho;
using DummyERC20B as token;
using Collector as collector;

methods {
    function getTargetRateConfig() external returns (IsGhoSteward.TargetRateConfig) envfree;
    function getSupplyCapConfig() external returns (IsGhoSteward.SupplyCapConfig) envfree;
    function getFundingConfig() external returns (IsGhoSteward.FundingConfig) envfree;
    function getTargetRateLastUpdated() external returns (uint40) envfree;
    function getSupplyCapLastUpdated() external returns (uint40) envfree;
    function getFundingLastUpdated() external returns (uint40) envfree;
    function MINIMUM_RATE_DELAY() external returns (uint256) envfree;
    function COLLECTOR() external returns (address) envfree;
    function FUNDING_MANAGER_ROLE() external returns (bytes32) envfree;

    function sgho.supplyCap() external returns (uint256) envfree;
    function sgho.storedPendingRateEffectiveAt() external returns (uint40) envfree;
    function sgho.storedPendingTargetRate() external returns (uint16) envfree;
    function gho.balanceOf(address) external returns (uint256) envfree;
    function token.balanceOf(address) external returns (uint256) envfree;

    // The accrued index does not decide the rate or the pending schedule, so any index stands in for the loop.
    function sGho._accrueYieldIndex(uint120, uint16, uint40, uint256) internal returns (uint120) => NONDET;

    // POOL, getReserveAToken and asset return a fixed value per contract, so a rule can read what the steward checked.
    function _.POOL() external => poolOf(calledContract) expect address;
    function _.getReserveAToken(address asset) external => reserveATokenOf(calledContract, asset) expect address;
    function _.asset() external => assetOf(calledContract) expect address;
    function _.previewWithdraw(uint256) external => NONDET;
    // The vault is DummyERC20B in fundingRespectsLimits, which has no withdraw, so the call would always revert.
    function _.withdraw(uint256, address, address) external => HAVOC_ECF;
    // Pool and vault calls can move any token balance, but they do not call back into the steward.
    // A callee without a steward role cannot change steward state, as onlyRoleHolderCalls shows.
    // A callee with a role could only make calls that its role already allows, so role holders are trusted not to be funding sources.
    unresolved external in _._ => DISPATCH [] default HAVOC_ECF;

    // The Collector sends ETH only for its ETH placeholder token. sGho and the steward cannot receive ETH,
    // so that transfer reverts. Model it as a transfer that moves nothing.
    function Address.sendValue(address, uint256) internal => NONDET;

    function _.balanceOf(address) external => DISPATCHER(true);
    function _.transfer(address, uint256) external => DISPATCHER(true);
}

persistent ghost poolOf(address) returns address;
persistent ghost reserveATokenOf(address, address) returns address;
persistent ghost assetOf(address) returns address;

definition isFunding(method f) returns bool =
    f.selector == sig:fundSGho(uint256).selector
    || f.selector == sig:fundSGhoFromAToken(address,uint256).selector
    || f.selector == sig:fundSGhoFromVault(address,uint256).selector;

definition isUpdate(method f) returns bool =
    f.selector == sig:updateTargetRate(uint16,uint40).selector
    || f.selector == sig:updateSupplyCap(uint256).selector;

// Any entrypoint not listed here falls back to the admin role, so a new one with another role fails the rule.
function roleFor(method f) returns bytes32 {
    if (isUpdate(f) || f.selector == sig:cancelTargetRate().selector) {
        return RISK_COUNCIL_ROLE();
    }
    if (isPauseManagement(f)) {
        return PAUSE_GUARDIAN_ROLE();
    }
    if (isFunding(f)) {
        return FUNDING_MANAGER_ROLE();
    }
    return DEFAULT_ADMIN_ROLE();
}

/// Each steward entrypoint other than role management reverts for a sender without its role.
rule onlyRoleHolderCalls(method f, env e, calldataarg args) filtered { f -> !f.isView && !isRoleManagement(f) } {
    bool authorized = hasRole(roleFor(f), e.msg.sender);

    f@withrevert(e, args);

    assert !authorized => lastReverted, "a sender without the required role called the steward";
}

/// No update and no funding is possible while the steward is paused.
rule pauseBlocksUpdates(method f, env e, calldataarg args) filtered { f -> isUpdate(f) || isFunding(f) } {
    bool isPaused = paused();

    f@withrevert(e, args);

    assert isPaused => lastReverted, "an update or a funding succeeded while paused";
}

/// A steward rate update is scheduled at least MINIMUM_RATE_DELAY ahead, respects its limits and leaves the current rate unchanged.
rule rateChangeIsDelayed(env e, uint16 rate, uint40 effectiveAt) {
    IsGhoSteward.TargetRateConfig config = getTargetRateConfig();
    uint40 lastUpdatedBefore = getTargetRateLastUpdated();
    uint16 rateBefore = sgho.targetRate(e);

    updateTargetRate(e, rate, effectiveAt);

    assert effectiveAt >= e.block.timestamp + MINIMUM_RATE_DELAY(), "the rate update starts before the minimum delay";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "the rate was updated before the minimum delay";
    assert respectsAbsoluteLimits(config.targetRate, rateBefore, rate), "the rate update does not respect its limits";
    assert getTargetRateLastUpdated() == require_uint40(e.block.timestamp), "the update time was not recorded";
    assert sgho.storedPendingRateEffectiveAt() == effectiveAt && sgho.storedPendingTargetRate() == rate,"sGho did not schedule the requested update";
    assert sgho.targetRate(e) == rateBefore, "the steward changed the current rate at once";
}

/// A steward cancellation clears the pending rate update on sGho and leaves the current rate unchanged.
rule cancelTargetRateClearsPending(env e) {
    uint16 rateBefore = sgho.targetRate(e);

    cancelTargetRate(e);

    assert sgho.storedPendingRateEffectiveAt() == 0 && sgho.storedPendingTargetRate() == 0, "the pending rate update was not cleared";
    assert sgho.targetRate(e) == rateBefore, "the cancellation changed the current rate";
}

/// A steward supply cap update respects its limits, is recorded, and never starts from 0.
rule supplyCapChangeIsBounded(env e, uint256 cap) {
    IsGhoSteward.SupplyCapConfig config = getSupplyCapConfig();
    uint40 lastUpdatedBefore = getSupplyCapLastUpdated();
    uint256 capBefore = sgho.supplyCap();

    updateSupplyCap(e, cap);

    assert capBefore != 0, "the cap was updated from 0";
    assert sgho.supplyCap() == cap, "sGho did not store the new cap";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "the cap changed before the minimum delay";
    assert respectsRelativeLimits(config.supplyCap, capBefore, cap), "the cap update does not respect its limits";
    assert getSupplyCapLastUpdated() == require_uint40(e.block.timestamp), "the update time was not recorded";
}

/// Each funding route requests an amount within the range, only after the minimum delay,
/// gives sGho at least the amount, and leaves the steward's own balance of the source token unchanged.
/// fundSGho moves exactly the amount from the collector to sGho.
rule fundingRespectsLimits(method f, env e, uint256 amount) filtered { f -> isFunding(f) } {
    IsGhoSteward.FundingConfig config = getFundingConfig();
    uint40 lastUpdatedBefore = getFundingLastUpdated();
    mathint sGhoBalance = gho.balanceOf(sgho);
    mathint collectorGho = gho.balanceOf(collector);
    mathint stewardSource = f.selector == sig:fundSGho(uint256).selector
        ? gho.balanceOf(currentContract)
        : token.balanceOf(currentContract);

    // The aToken and the vault are plain ERC20 tokens here, so a leftover can be read and is not a GHO balance.
    if (f.selector == sig:fundSGho(uint256).selector) {
        fundSGho(e, amount);
    } else if (f.selector == sig:fundSGhoFromAToken(address,uint256).selector) {
        fundSGhoFromAToken(e, token, amount);
    } else {
        fundSGhoFromVault(e, token, amount);
    }

    mathint stewardSourceAfter = f.selector == sig:fundSGho(uint256).selector
        ? gho.balanceOf(currentContract)
        : token.balanceOf(currentContract);

    assert amount >= config.minAmount && amount <= config.maxAmount, "a funding amount was out of range";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "a funding came before the minimum delay";
    assert getFundingLastUpdated() == require_uint40(e.block.timestamp), "the funding time was not recorded";
    assert gho.balanceOf(sgho) >= sGhoBalance + amount, "sGho received less than the amount";
    // Only fundSGho has no havoced call after the collector transfer, so only it can be checked exactly.
    assert f.selector == sig:fundSGho(uint256).selector =>
        gho.balanceOf(collector) == collectorGho - amount && gho.balanceOf(sgho) == sGhoBalance + amount,
        "the collector did not send exactly the amount";
    // Unused source tokens go back to the collector, and a call that burns more than the collector sent reverts.
    assert stewardSourceAfter == stewardSource, "the steward's own source balance changed";
}

/// Only the matching update or a funding moves a timestamp.
rule delaysMoveOnlyOnUpdate(method f, env e, calldataarg args) filtered { f -> !f.isView } {
    uint40 rateTime = getTargetRateLastUpdated();
    uint40 capTime = getSupplyCapLastUpdated();
    uint40 fundingTime = getFundingLastUpdated();

    f(e, args);

    assert getTargetRateLastUpdated() != rateTime => f.selector == sig:updateTargetRate(uint16,uint40).selector, "a call other than updateTargetRate moved the rate timestamp";
    assert getSupplyCapLastUpdated() != capTime => f.selector == sig:updateSupplyCap(uint256).selector, "a call other than updateSupplyCap moved the supply cap timestamp";
    assert getFundingLastUpdated() != fundingTime => isFunding(f), "a call other than a funding moved the funding timestamp";
}

/// Only the matching admin setter moves a config.
rule configChangesOnlyBySetter(method f, env e, calldataarg args) filtered { f -> !f.isView } {
    IsGhoSteward.TargetRateConfig rateBefore = getTargetRateConfig();
    IsGhoSteward.SupplyCapConfig capBefore = getSupplyCapConfig();
    IsGhoSteward.FundingConfig fundingBefore = getFundingConfig();

    f(e, args);

    IsGhoSteward.TargetRateConfig rateAfter = getTargetRateConfig();
    IsGhoSteward.SupplyCapConfig capAfter = getSupplyCapConfig();
    IsGhoSteward.FundingConfig fundingAfter = getFundingConfig();
    assert rateBefore.minDelay != rateAfter.minDelay || !isSameAbsoluteLimits(rateBefore.targetRate, rateAfter.targetRate)
        => f.selector == sig:setTargetRateConfig(IsGhoSteward.TargetRateConfig).selector, "another function moved the rate config";
    assert capBefore.minDelay != capAfter.minDelay || !isSameRelativeLimits(capBefore.supplyCap, capAfter.supplyCap)
        => f.selector == sig:setSupplyCapConfig(IsGhoSteward.SupplyCapConfig).selector, "another function moved the supply cap config";
    assert fundingBefore.minDelay != fundingAfter.minDelay
        || fundingBefore.minAmount != fundingAfter.minAmount
        || fundingBefore.maxAmount != fundingAfter.maxAmount
        => f.selector == sig:setFundingConfig(IsGhoSteward.FundingConfig).selector, "another function moved the funding config";
}

/// The minimum value of a rate config is never above its maximum value.
invariant targetRateConfigIsValid()
    getTargetRateConfig().targetRate.minValue <= getTargetRateConfig().targetRate.maxValue;

/// The minimum value of a supply cap config is never above its maximum value.
invariant supplyCapConfigIsValid()
    getSupplyCapConfig().supplyCap.minValue <= getSupplyCapConfig().supplyCap.maxValue;

/// The minimum amount of a funding config is never above its maximum amount.
invariant fundingConfigIsValid()
    getFundingConfig().minAmount <= getFundingConfig().maxAmount;

/// A funding of zero reverts on every route.
rule zeroFundingReverts(method f, env e, address source) filtered { f -> isFunding(f) } {
    if (f.selector == sig:fundSGho(uint256).selector) {
        fundSGho@withrevert(e, 0);
    } else if (f.selector == sig:fundSGhoFromAToken(address,uint256).selector) {
        fundSGhoFromAToken@withrevert(e, source, 0);
    } else {
        fundSGhoFromVault@withrevert(e, source, 0);
    }

    assert lastReverted, "a zero funding succeeded";
}

/// Scheduling the current rate again reverts.
rule unchangedRateReverts(env e, uint40 effectiveAt) {
    uint16 currentRate = sgho.targetRate(e);

    updateTargetRate@withrevert(e, currentRate, effectiveAt);

    assert lastReverted, "the steward scheduled the current rate";
}

/// Setting the current supply cap again reverts.
rule unchangedSupplyCapReverts(env e) {
    uint256 currentCap = sgho.supplyCap();
    updateSupplyCap@withrevert(e, currentCap);
    assert lastReverted, "the steward set the current supply cap again";
}

/// A vault that is sGho or whose asset is not GHO, or an aToken that is not the GHO aToken of its Pool, reverts.
rule invalidFundingSourceReverts(env e, address vault, address aToken, uint256 amount, bool fromVault) {
    if (fromVault) {
        require vault == sgho || assetOf(vault) != gho, "Vault is not a valid GHO source";
        fundSGhoFromVault@withrevert(e, vault, amount);
    } else {
        require reserveATokenOf(poolOf(aToken), gho) != aToken, "Given aToken is not the GHO aToken of its Pool";
        fundSGhoFromAToken@withrevert(e, aToken, amount);
    }

    assert lastReverted, "a funding from an invalid source succeeded";
}

/// Across successful non-funding calls, only updateSupplyCap can change sGho's supply cap.
/// Only updateTargetRate or cancelTargetRate can change the stored pending schedule.
/// The current rate at the call timestamp stays unchanged.
/// emergencyEtherTransfer is excluded, since the admin picks its recipient, which can run any code.
rule entrypointMovesOnlyItsParameter(method f, env e, calldataarg args)
    filtered { f -> !f.isView && !isFunding(f) && f.selector != sig:emergencyEtherTransfer(address,uint256).selector }
{
    uint256 capBefore = sgho.supplyCap();
    uint40 pendingAtBefore = sgho.storedPendingRateEffectiveAt();
    uint16 pendingRateBefore = sgho.storedPendingTargetRate();
    uint16 rateBefore = sgho.targetRate(e);

    f(e, args);

    assert sgho.supplyCap() != capBefore => f.selector == sig:updateSupplyCap(uint256).selector, "a call other than updateSupplyCap changed the supply cap";
    assert (sgho.storedPendingRateEffectiveAt() != pendingAtBefore || sgho.storedPendingTargetRate() != pendingRateBefore)
        => (f.selector == sig:updateTargetRate(uint16,uint40).selector || f.selector == sig:cancelTargetRate().selector),
        "a call other than updateTargetRate or cancelTargetRate changed the pending schedule";
    assert sgho.targetRate(e) == rateBefore, "a call changed the current rate";
}