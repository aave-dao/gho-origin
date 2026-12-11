// A deposit, mint, withdrawal or redemption for zero shares reverts.
// A successful entry or exit mints or burns at least one share.

// Use the shared rounding model checked in mulDiv_equivalence.spec.
import "../../gsm/specs/shared/mulDiv_summaries.spec";

// Use a plain ERC-20 without callbacks to model GHO balances and transfers.
using DummyERC20Impl as gho;

methods {
    // Read the vault's asset address so each rule can select the GHO model.
    function asset() external returns (address) envfree;
    // Read the shares outstanding to see that a call minted or burned shares.
    function totalSupply() external returns (uint256) envfree;

    // Any deterministic index stands in for accrual. A real accrual revert only makes the call revert.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);
    // Apply the vault's rounding direction when the divisor is nonzero and the result fits in uint256.
    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator, Math.Rounding rounding) internal returns (uint256)
        => mulDivNondetRounding(x, y, denominator, rounding == Math.Rounding.Ceil || rounding == Math.Rounding.Expand);

    // Dispatch GHO calls to the modeled token so entries and exits move balances.
    function _.transfer(address, uint256) external => DISPATCHER(true);
    function _.transferFrom(address, address, uint256) external => DISPATCHER(true);
    function _.balanceOf(address) external => DISPATCHER(true);
    
    // A permit only sets a GHO allowance and a nonce. It does not change the share price.
    function _.permit(address, address, uint256, uint256, uint8, bytes32, bytes32) external => NONDET;
}

// Give identical starting indices, rates and timestamps the same modeled accrual result.
persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;

definition isEntryOrExit(method f) returns bool =
    f.selector == sig:deposit(uint256,address).selector
    || f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector
    || f.selector == sig:mint(uint256,address).selector
    || f.selector == sig:withdraw(uint256,address,address).selector
    || f.selector == sig:redeem(uint256,address,address).selector;

/// A deposit, mint, withdrawal or redemption for zero shares reverts.
rule zeroSharesRevert(method f, env e, uint256 amount, address receiver, address owner)
    filtered { f -> isEntryOrExit(f) }
{
    // The shares the call mints or burns, as the vault computes them at this state.
    uint256 shares = amount;

    if (f.selector == sig:deposit(uint256,address).selector) {
        shares = previewDeposit(e, amount);
        deposit@withrevert(e, amount, receiver);
    } else if (f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector) {
        shares = previewDeposit(e, amount);
        uint256 deadline; IsGho.SignatureParams signature;
        depositWithPermit@withrevert(e, amount, receiver, deadline, signature);
    } else if (f.selector == sig:mint(uint256,address).selector) {
        mint@withrevert(e, amount, receiver);
    } else if (f.selector == sig:withdraw(uint256,address,address).selector) {
        shares = previewWithdraw(e, amount);
        withdraw@withrevert(e, amount, receiver, owner);
    } else {
        redeem@withrevert(e, amount, receiver, owner);
    }

    assert shares == 0 => lastReverted, "a call for zero shares succeeded";
}

/// A successful entry or exit mints or burns at least one share. A deposit never returns zero shares.
rule successfulCallMovesShares(method f, env e, uint256 amount, address receiver, address owner) 
    filtered { f -> isEntryOrExit(f) }
{
    require asset() == gho, "GHO is the vault's asset";
    mathint supplyBefore = totalSupply();
    uint256 moved;

    if (f.selector == sig:deposit(uint256,address).selector) {
        moved = deposit(e, amount, receiver);
    } else if (f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector) {
        uint256 deadline; IsGho.SignatureParams signature;
        moved = depositWithPermit(e, amount, receiver, deadline, signature);
    } else if (f.selector == sig:mint(uint256,address).selector) {
        mint(e, amount, receiver);
        moved = amount;
    } else if (f.selector == sig:withdraw(uint256,address,address).selector) {
        moved = withdraw(e, amount, receiver, owner);
    } else {
        redeem(e, amount, receiver, owner);
        moved = amount;
    }

    assert moved > 0, "a successful call moved zero shares";
    assert to_mathint(totalSupply()) != supplyBefore, "a successful call left the share supply unchanged";
}
