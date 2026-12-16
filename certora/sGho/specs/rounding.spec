// At the same timestamp, a deposit, mint, withdrawal or redemption cannot shrink the vault's GHO surplus or deepen a shortfall.

// Use the shared rounding model checked in mulDiv_equivalence.spec.
import "../../gsm/specs/shared/mulDiv_summaries.spec";

// Use a plain ERC-20 without callbacks to model GHO balances and transfers.
using DummyERC20Impl as gho;

methods {
    // Read the vault's asset address so each rule can select the GHO model.
    function asset() external returns (address) envfree;
    // Read the owner's sGHO shares to bound them by the shares outstanding.
    function balanceOf(address) external returns (uint256) envfree;
    // Read the shares outstanding to bound the owner's balance before a burn.
    function totalSupply() external returns (uint256) envfree;
    // Read the vault's GHO balance to measure its funding.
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
    // A permit only sets an allowance and a nonce, never a balance. The rule already allows any starting allowance.
    function _.permit(address, address, uint256, uint256, uint8, bytes32, bytes32) external => NONDET;
}

// Give identical starting indices, rates and timestamps the same modeled accrual result.
persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;

function vaultSurplus(env e) returns mathint {
    return to_mathint(gho.balanceOf(currentContract)) - totalAssets(e);
}

/// A successful entry or exit can only preserve or improve vault funding.
rule userFlowPreservesFunding(method f, env e, uint256 amount, address receiver, address owner)
filtered {
    f -> f.selector == sig:deposit(uint256,address).selector
      || f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector
      || f.selector == sig:mint(uint256,address).selector
      || f.selector == sig:withdraw(uint256,address,address).selector
      || f.selector == sig:redeem(uint256,address,address).selector
} {
    require asset() == gho, "GHO is the vault's asset";
    mathint surplusBefore = vaultSurplus(e);

    if (f.selector == sig:deposit(uint256,address).selector
        || f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector
        || f.selector == sig:mint(uint256,address).selector) {
        require e.msg.sender != currentContract, "Vault never calls itself to fund an entry";
        if (f.selector == sig:deposit(uint256,address).selector) {
            deposit(e, amount, receiver);
        } else if (f.selector == sig:mint(uint256,address).selector) {
            mint(e, amount, receiver);
        } else {
            uint256 deadline; IsGho.SignatureParams signature;
            depositWithPermit(e, amount, receiver, deadline, signature);
        }
    } else {
        // The owner's balance is part of total supply, so burning those shares cannot underflow it.
        require balanceOf(owner) <= totalSupply(), "Owner's balance is part of total supply";
        if (f.selector == sig:withdraw(uint256,address,address).selector) {
            withdraw(e, amount, receiver, owner);
        } else {
            redeem(e, amount, receiver, owner);
        }
    }

    assert vaultSurplus(e) >= surplusBefore, "the vault's GHO balance minus totalAssets decreased";
}
