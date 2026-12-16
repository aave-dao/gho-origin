// With the Aave Collector and funding sources that behave as specified, every funding moves exact amounts.
// A funding from the GHO aToken, at any liquidity index of at least RAY, takes from the Collector exactly the scaled aTokens the Pool burns
// and sends exactly the amount of GHO to sGho.
// A funding from a vault takes exactly the shares the vault quotes for the amount and sends exactly that GHO to sGho.
// Tokens the steward already held stay on it, and the Collector's GHO does not move.
// sGhoSteward.spec covers fundSGho and sources that misbehave.

// Use the shared model for multiplication and division with rounding.
import "../../gsm/specs/shared/mulDiv_summaries.spec";

using sGhoHarness as sgho;
using DummyERC20A as gho;
using Collector as collector;
using ATokenMock as aToken;
using PoolMock as pool;
using ERC4626Mock as vault;

methods {
    function gho.balanceOf(address) external returns (uint256) envfree;
    function aToken.scaledBalanceOf(address) external returns (uint256) envfree;
    function pool.liquidityIndex() external returns (uint256) envfree;
    function vault.balanceOf(address) external returns (uint256) envfree;
    function vault.totalSupply() external returns (uint256) envfree;
    function vault.previewWithdraw(uint256) external returns (uint256) envfree;

    // Run the linked contract's code for every call the steward, the Collector, the Pool and the vault make.
    function _.balanceOf(address) external => DISPATCHER(true);
    function _.transfer(address, uint256) external => DISPATCHER(true);
    function _.POOL() external => DISPATCHER(true);
    function _.getReserveAToken(address) external => DISPATCHER(true);
    function _.withdraw(address, uint256, address) external => DISPATCHER(true);
    function _.burn(address, address, uint256, uint256) external => DISPATCHER(true);
    function _.getReserveNormalizedIncome(address) external => DISPATCHER(true);
    function _.asset() external => DISPATCHER(true);
    function _.previewWithdraw(uint256) external => DISPATCHER(true);
    function _.withdraw(uint256, address, address) external => DISPATCHER(true);

    // The Collector sends ETH only for its ETH placeholder token. sGho and the steward cannot receive ETH,
    // so that transfer reverts. Model it as a transfer that moves nothing.
    function Address.sendValue(address, uint256) internal => NONDET;

    // Give the vault's full-precision division its exact value. The rounding step on top of it runs as written.
    function Math.mulDiv(uint256 x, uint256 y, uint256 d) internal returns (uint256) => mulDivSummary(x, y, d);
}

definition RAY() returns mathint = 10 ^ 27;

/// A funding from the GHO aToken, at any liquidity index of at least RAY, takes from the Collector exactly the scaled aTokens the Pool burns
/// for `amount`, and sends exactly `amount` of GHO to sGho.
rule aTokenFundingMovesExactAmounts(env e, uint256 amount) {
    mathint index = pool.liquidityIndex();
    require index >= RAY(), "The liquidity index starts at RAY and only grows";
    // The Pool burns amount / index in scaled aTokens, rounded up.
    mathint scaledAmount = (amount * RAY() + index - 1) / index;
    mathint sGhoGho = gho.balanceOf(sgho);
    mathint collectorGho = gho.balanceOf(collector);
    mathint aTokenGho = gho.balanceOf(aToken);
    mathint collectorScaled = aToken.scaledBalanceOf(collector);
    mathint stewardScaled = aToken.scaledBalanceOf(currentContract);
    mathint stewardGho = gho.balanceOf(currentContract);

    fundSGhoFromAToken(e, aToken, amount);

    assert gho.balanceOf(sgho) == sGhoGho + amount, "sGho did not receive exactly the amount";
    assert gho.balanceOf(aToken) == aTokenGho - amount, "the GHO did not come from the aToken";
    assert aToken.scaledBalanceOf(collector) == collectorScaled - scaledAmount, "the Collector did not send exactly the scaled aTokens the Pool burns";
    assert aToken.scaledBalanceOf(currentContract) == stewardScaled, "the steward's own aTokens moved";
    assert gho.balanceOf(currentContract) == stewardGho, "the steward's own GHO moved";
    assert gho.balanceOf(collector) == collectorGho, "the Collector's GHO moved";
}

/// A funding from the GHO aToken can succeed at a liquidity index above RAY with an amount the index does not divide.
rule aTokenFundingSucceedsWithRounding(env e, uint256 amount) {
    mathint index = pool.liquidityIndex();
    require index > RAY(), "The liquidity index has grown";
    require (amount * RAY()) % index != 0, "The scaled amount is rounded";

    fundSGhoFromAToken(e, aToken, amount);

    satisfy true;
}

/// A funding from a vault takes exactly the shares quoted for `amount` from the Collector and sends exactly `amount` of GHO to sGho.
rule vaultFundingMovesExactAmounts(env e, uint256 amount) {
    mathint sGhoGho = gho.balanceOf(sgho);
    mathint collectorGho = gho.balanceOf(collector);
    mathint vaultGho = gho.balanceOf(vault);
    mathint supply = vault.totalSupply();
    mathint collectorShares = vault.balanceOf(collector);
    mathint stewardShares = vault.balanceOf(currentContract);
    mathint stewardGho = gho.balanceOf(currentContract);
    // The vault adds balances unchecked, relying on their sum never exceeding the total supply.
    require collectorShares + stewardShares <= supply, "Two distinct share balances sum to at most the total supply";
    mathint shares = vault.previewWithdraw(amount);

    fundSGhoFromVault(e, vault, amount);

    assert gho.balanceOf(sgho) == sGhoGho + amount, "sGho did not receive exactly the amount";
    assert gho.balanceOf(vault) == vaultGho - amount, "the GHO did not come from the vault";
    assert vault.balanceOf(collector) == collectorShares - shares, "the Collector did not send exactly the quoted shares";
    assert vault.totalSupply() == supply - shares, "the vault did not burn exactly the quoted shares";
    assert vault.balanceOf(currentContract) == stewardShares, "the steward's own shares moved";
    assert gho.balanceOf(currentContract) == stewardGho, "the steward's own GHO moved";
    assert gho.balanceOf(collector) == collectorGho, "the Collector's GHO moved";
}
