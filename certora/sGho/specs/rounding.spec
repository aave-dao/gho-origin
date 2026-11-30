// At a fixed share price, users cannot gain value by depositing, minting, withdrawing or redeeming for themselves.
// At the same timestamp, none of these actions can shrink the vault's GHO surplus or deepen a shortfall.

// Use the shared rounding model checked in mulDiv_equivalence.spec.
import "../../gsm/specs/shared/mulDiv_summaries.spec";

// Use a plain ERC-20 without callbacks to model GHO balances and transfers.
using DummyERC20Impl as gho;

methods {
    // Read the vault's asset address so each rule can select the GHO model.
    function asset() external returns (address) envfree;
    // Read a holder's sGHO shares to value their position.
    function balanceOf(address) external returns (uint256) envfree;
    // Read the shares outstanding to bound the owner's balance before a burn.
    function totalSupply() external returns (uint256) envfree;
    // Read GHO balances to measure changes in wallet value and vault funding.
    function gho.balanceOf(address) external returns (uint256) envfree;

    // Replace pure accrual with a model that returns an index for every input.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp) internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);

    // Apply the vault's rounding direction when the divisor is nonzero and the result fits in uint256.
    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator, Math.Rounding rounding) internal returns (uint256) => mulDivNondetRounding(x, y, denominator, rounding == Math.Rounding.Ceil || rounding == Math.Rounding.Expand);

    // Dispatch transfers to the modeled token so vault payouts update balances.
    function _.transfer(address, uint256) external => DISPATCHER(true);
    // Dispatch transfers from the payer so entries update balances and allowances.
    function _.transferFrom(address, address, uint256) external => DISPATCHER(true);
    // Dispatch balance queries to the matching token's balance ledger.
    function _.balanceOf(address) external => DISPATCHER(true);
}

// Give identical starting indices, rates and timestamps the same modeled accrual result.
persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;

// Define RAY as the index at which one share is worth one unit of GHO.
definition RAY() returns mathint = 10 ^ 27;

// Value the user's GHO and shares at the given index without rounding.
function walletValue(address user, mathint index) returns mathint {
    return RAY() * gho.balanceOf(user) + index * balanceOf(user);
}

/// Depositing GHO for oneself cannot increase the caller's wallet value.
rule depositNeverGainsValue(env e, uint256 assets) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    require user != currentContract, "the vault never calls itself";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    deposit(e, assets, user);

    assert walletValue(user, index) <= valueBefore, "deposit raised the caller's value";
}

/// Minting shares for oneself cannot increase the caller's wallet value.
rule mintNeverGainsValue(env e, uint256 shares) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    require user != currentContract, "the vault never calls itself";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    mint(e, shares, user);

    assert walletValue(user, index) <= valueBefore, "mint raised the caller's value";
}

/// Withdrawing GHO against one's own shares cannot increase the caller's wallet value.
rule withdrawNeverGainsValue(env e, uint256 assets) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    withdraw(e, assets, user, user);

    assert walletValue(user, index) <= valueBefore, "withdraw raised the caller's value";
}

/// Redeeming one's own shares for GHO cannot increase the caller's wallet value.
rule redeemNeverGainsValue(env e, uint256 shares) {
    address user = e.msg.sender;
    require asset() == gho, "GHO is the vault's asset";
    mathint index = currentYieldIndex(e);
    mathint valueBefore = walletValue(user, index);

    redeem(e, shares, user, user);

    assert walletValue(user, index) <= valueBefore, "redeem raised the caller's value";
}

// Subtract the value of all outstanding shares from the vault's GHO balance so a shortfall is negative.
function vaultSurplus(env e) returns mathint {
    return to_mathint(gho.balanceOf(currentContract)) - totalAssets(e);
}

/// A successful entry or exit at the same timestamp can only preserve or improve vault funding.
rule userFlowPreservesFunding(method f, env e, uint256 amount, address receiver, address owner)
filtered {
    f -> f.selector == sig:deposit(uint256,address).selector
      || f.selector == sig:mint(uint256,address).selector
      || f.selector == sig:withdraw(uint256,address,address).selector
      || f.selector == sig:redeem(uint256,address,address).selector
} {
    require asset() == gho;
    mathint surplusBefore = vaultSurplus(e);

    if (f.selector == sig:deposit(uint256,address).selector || f.selector == sig:mint(uint256,address).selector) {
        require e.msg.sender != currentContract, "the vault never calls itself to fund an entry";
        if (f.selector == sig:deposit(uint256,address).selector) {
            deposit(e, amount, receiver);
        } else {
            mint(e, amount, receiver);
        }
    } else {
        // The owner's balance is part of total supply, so burning those shares cannot underflow it.
        require balanceOf(owner) <= totalSupply();
        if (f.selector == sig:withdraw(uint256,address,address).selector) {
            withdraw(e, amount, receiver, owner);
        } else {
            redeem(e, amount, receiver, owner);
        }
    }

    assert vaultSurplus(e) >= surplusBefore, "the vault's GHO balance minus totalAssets decreased";
}
