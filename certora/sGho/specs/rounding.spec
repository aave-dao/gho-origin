/*
 * sGho rounding: no deposit, mint, withdraw or redeem gives a user more value than it takes.
 *
 * Value is measured at the live index I as `RAY * GHO + I * shares`. One step can only keep or
 * lower it, from any state, so any sequence of these operations at the same index cannot raise it.
 * `indexIndependentOfUserActions` in sGhoYieldIndex.spec proves they leave the index unchanged.
 *
 * Models:
 *   - `_accrueYieldIndex` is an uninterpreted function of its four arguments. The real function is
 *     pure, so what holds for an arbitrary function holds for it.
 *   - `Math.mulDiv` with rounding is replaced by the repo's shared `mulDivNondetRounding`: the
 *     exact quotient, rounded down or up. `mulDiv_equivalence.spec` proves it equal to the plain
 *     division form. Paths on which the real function reverts (zero denominator, overflow) are
 *     excluded.
 *   - GHO is `DummyERC20Impl`, a plain ERC-20 without hooks.
 */

import "../../gsm/specs/shared/mulDiv_summaries.spec";

using DummyERC20Impl as gho;

methods {
    function asset() external returns (address) envfree;
    function balanceOf(address) external returns (uint256) envfree;
    function gho.balanceOf(address) external returns (uint256) envfree;

    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp) internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);

    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator, Math.Rounding rounding) internal returns (uint256) => mulDivNondetRounding(x, y, denominator, rounding == Math.Rounding.Ceil || rounding == Math.Rounding.Expand);

    function _.transfer(address, uint256) external => DISPATCHER(true);
    function _.transferFrom(address, address, uint256) external => DISPATCHER(true);
    function _.balanceOf(address) external => DISPATCHER(true);
}

persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;

definition RAY() returns mathint = 10 ^ 27;

// What `user` holds, valued at `index`: RAY * GHO + index * shares.
function walletValue(address user, mathint index) returns mathint {
    return RAY() * gho.balanceOf(user) + index * balanceOf(user);
}

// In each rule the caller acts for themselves: they pay or receive the GHO and the shares.
// One rule per operation, so the vacuity check covers each of them.

rule depositNeverGainsValue(env e, uint256 assets) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    require user != currentContract, "the vault never calls itself";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    deposit(e, assets, user);

    assert walletValue(user, index) <= valueBefore, "deposit raised the caller's value";
}

rule mintNeverGainsValue(env e, uint256 shares) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    require user != currentContract, "the vault never calls itself";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    mint(e, shares, user);

    assert walletValue(user, index) <= valueBefore, "mint raised the caller's value";
}

rule withdrawNeverGainsValue(env e, uint256 assets) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    require user != currentContract, "the vault never calls itself";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    withdraw(e, assets, user, user);

    assert walletValue(user, index) <= valueBefore, "withdraw raised the caller's value";
}

rule redeemNeverGainsValue(env e, uint256 shares) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    require user != currentContract, "the vault never calls itself";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    redeem(e, shares, user, user);

    assert walletValue(user, index) <= valueBefore, "redeem raised the caller's value";
}
