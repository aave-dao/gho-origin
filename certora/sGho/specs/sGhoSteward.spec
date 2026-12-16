// A compromised steward role is limited by delays and bounds.
// A rate update starts at least MINIMUM_RATE_DELAY later, and the current rate does not change in the call.
// A cancellation clears the pending rate update and leaves the current rate unchanged.
// A supply cap update changes the cap by at most MAX_SUPPLY_CAP_PERCENT_CHANGE, up or down, once per MINIMUM_SUPPLY_CAP_DELAY.
// Funding caps the requested amount, enforces MINIMUM_FUNDING_DELAY, and leaves the steward's own source balance unchanged.
// sGho gains at least the requested GHO on every route and exactly that amount on fundSGho.
// Each entrypoint other than role management reverts for a sender without its role, and only the admin path moves maxFundingAmount.
// A zero funding, an unchanged rate or cap, and an invalid funding source revert.

using sGhoHarness as sgho;
using DummyERC20A as gho;
using DummyERC20B as token;
using Collector as collector;

methods {
    function getMaxFundingAmount() external returns (uint256) envfree;
    function getLastFundingTimestamp() external returns (uint256) envfree;
    function getLastSupplyCapUpdateTimestamp() external returns (uint256) envfree;
    function MINIMUM_RATE_DELAY() external returns (uint256) envfree;
    function MINIMUM_SUPPLY_CAP_DELAY() external returns (uint256) envfree;
    function MINIMUM_FUNDING_DELAY() external returns (uint256) envfree;
    function MAX_SUPPLY_CAP_PERCENT_CHANGE() external returns (uint256) envfree;
    function COLLECTOR() external returns (address) envfree;
    function hasRole(bytes32, address) external returns (bool) envfree;
    function DEFAULT_ADMIN_ROLE() external returns (bytes32) envfree;
    function RATE_MANAGER_ROLE() external returns (bytes32) envfree;
    function SUPPLY_CAP_MANAGER_ROLE() external returns (bytes32) envfree;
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

// PercentageMath.PERCENTAGE_FACTOR, the scale of MAX_SUPPLY_CAP_PERCENT_CHANGE.
definition PERCENTAGE_FACTOR() returns mathint = 10 ^ 4;

definition isFunding(method f) returns bool =
    f.selector == sig:fundSGho(uint256).selector
    || f.selector == sig:fundSGhoFromAToken(address,uint256).selector
    || f.selector == sig:fundSGhoFromVault(address,uint256).selector;

definition isRoleManagement(method f) returns bool =
    f.selector == sig:grantRole(bytes32,address).selector
    || f.selector == sig:revokeRole(bytes32,address).selector
    || f.selector == sig:renounceRole(bytes32,address).selector;

// Any entrypoint not listed here falls back to the admin role, so a new one with another role fails the rule.
function roleFor(method f) returns bytes32 {
    if (f.selector == sig:setTargetRate(uint16,uint40).selector || f.selector == sig:cancelTargetRate().selector) {
        return RATE_MANAGER_ROLE();
    }
    if (f.selector == sig:setSupplyCap(uint256).selector) {
        return SUPPLY_CAP_MANAGER_ROLE();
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

/// A steward rate update is scheduled at least MINIMUM_RATE_DELAY ahead and leaves the current rate unchanged.
rule rateChangeIsDelayed(env e, uint16 rate, uint40 effectiveAt) {
    uint16 rateBefore = sgho.targetRate(e);

    setTargetRate(e, rate, effectiveAt);

    assert effectiveAt >= e.block.timestamp + MINIMUM_RATE_DELAY(), "the rate update starts before the minimum delay";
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

/// A steward supply cap update changes the cap, up or down, by at most MAX_SUPPLY_CAP_PERCENT_CHANGE,
/// and only after MINIMUM_SUPPLY_CAP_DELAY.
rule supplyCapChangeIsBounded(env e, uint256 cap) {
    mathint capBefore = sgho.supplyCap();
    mathint lastUpdate = getLastSupplyCapUpdateTimestamp();

    setSupplyCap(e, cap);

    mathint change = cap > capBefore ? cap - capBefore : capBefore - cap;
    assert sgho.supplyCap() == cap, "sGho did not store the new cap";
    // percentMul rounds half up, so the bound allows half a unit more.
    assert PERCENTAGE_FACTOR() * change <= capBefore * MAX_SUPPLY_CAP_PERCENT_CHANGE() + PERCENTAGE_FACTOR() / 2,"the cap changed by more than MAX_SUPPLY_CAP_PERCENT_CHANGE";
    assert e.block.timestamp - lastUpdate >= MINIMUM_SUPPLY_CAP_DELAY(), "the cap changed before the minimum delay";
    assert getLastSupplyCapUpdateTimestamp() == e.block.timestamp, "the update time was not recorded";
}

/// Each funding route requests at most maxFundingAmount, only after MINIMUM_FUNDING_DELAY,
/// gives sGho at least the amount, and leaves the steward's own balance of the source token unchanged.
/// fundSGho moves exactly the amount from the collector to sGho.
rule fundingRespectsLimits(method f, env e, uint256 amount) filtered { f -> isFunding(f) } {
    mathint maxAmount = getMaxFundingAmount();
    mathint lastFunding = getLastFundingTimestamp();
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

    assert amount <= maxAmount, "a funding sent more than maxFundingAmount";
    assert e.block.timestamp - lastFunding >= MINIMUM_FUNDING_DELAY(), "a funding came before the minimum delay";
    assert getLastFundingTimestamp() == e.block.timestamp, "the funding time was not recorded";
    assert gho.balanceOf(sgho) >= sGhoBalance + amount, "sGho received less than the amount";
    // Only fundSGho has no havoced call after the collector transfer, so only it can be checked exactly.
    assert f.selector == sig:fundSGho(uint256).selector =>
        gho.balanceOf(collector) == collectorGho - amount && gho.balanceOf(sgho) == sGhoBalance + amount,
        "the collector did not send exactly the amount";
    // Unused source tokens go back to the collector, and a call that burns more than the collector sent reverts.
    assert stewardSourceAfter == stewardSource, "the steward's own source balance changed";
}

/// Only setSupplyCap moves the supply cap delay, only a funding moves the funding delay,
/// and only setMaxFundingAmount moves the funding limit.
rule delaysMoveOnlyOnUpdate(method f, env e, calldataarg args) filtered { f -> !f.isView } {
    uint256 capTime = getLastSupplyCapUpdateTimestamp();
    uint256 fundingTime = getLastFundingTimestamp();
    uint256 maxAmount = getMaxFundingAmount();

    f(e, args);

    assert getMaxFundingAmount() != maxAmount => f.selector == sig:setMaxFundingAmount(uint256).selector, "a call other than setMaxFundingAmount moved the funding limit";

    assert getLastSupplyCapUpdateTimestamp() != capTime => f.selector == sig:setSupplyCap(uint256).selector, "a call other than setSupplyCap moved the supply cap delay";
    assert getLastFundingTimestamp() != fundingTime => isFunding(f), "a call other than a funding moved the funding delay";
}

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

    setTargetRate@withrevert(e, currentRate, effectiveAt);

    assert lastReverted, "the steward scheduled the current rate";
}

/// Setting the current supply cap again reverts.
rule unchangedSupplyCapReverts(env e) {
    uint256 currentCap = sgho.supplyCap();
    setSupplyCap@withrevert(e, currentCap);
    assert lastReverted, "the steward set the current supply cap again";
}

/// Calling setMaxFundingAmount stores the new value.
rule setMaxFundingAmountStoresValue(env e, uint256 newMax) {
    
    setMaxFundingAmount(e, newMax);
    
    assert getMaxFundingAmount() == newMax, "setMaxFundingAmount did not store the new value";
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

/// Across successful non-funding calls, only setSupplyCap can change sGho's supply cap.
/// Only setTargetRate or cancelTargetRate can change the stored pending schedule.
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

    assert sgho.supplyCap() != capBefore => f.selector == sig:setSupplyCap(uint256).selector, "a call other than setSupplyCap changed the supply cap";
    assert (sgho.storedPendingRateEffectiveAt() != pendingAtBefore || sgho.storedPendingTargetRate() != pendingRateBefore)
        => (f.selector == sig:setTargetRate(uint16,uint40).selector || f.selector == sig:cancelTargetRate().selector),
        "a call other than setTargetRate or cancelTargetRate changed the pending schedule";
    assert sgho.targetRate(e) == rateBefore, "a call changed the current rate";
}