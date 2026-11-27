import "../../gsm/specs/shared/mulDiv_summaries.spec";

using GhoToken as gho;

methods {
    function asset() external returns (address) envfree;
    function balanceOf(address) external returns (uint256) envfree;
    function totalSupply() external returns (uint256) envfree;
    function allowance(address, address) external returns (uint256) envfree;
    function gho.balanceOf(address) external returns (uint256) envfree;

    // Token calls run the real GHO and sGHO code. Any other rescued token, and the ETH
    // recipient, return arbitrary values and do not call back.
    function _.balanceOf(address) external => DISPATCH [GhoToken._, sGhoHarness._] default NONDET;
    function _.transfer(address, uint256) external => DISPATCH [GhoToken._, sGhoHarness._] default NONDET;
    function _.transferFrom(address, address, uint256) external => DISPATCHER(false);
    function _.permit(address, address, uint256, uint256, uint8, bytes32, bytes32) external => DISPATCHER(false);
    unresolved external in sGhoHarness.emergencyEtherTransfer(address, uint256) => NONDET;

    // The index may be any deterministic function of the checkpoint and time.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTime, uint256 toTime)
        internal returns (uint120) => accruedIndex(index, rate, fromTime, toTime);
    function Math.mulDiv(uint256 x, uint256 y, uint256 d, sGhoHarness.Rounding rounding) internal returns (uint256)
        => mulDivNondetRounding(x, y, d, rounding == sGhoHarness.Rounding.Ceil || rounding == sGhoHarness.Rounding.Expand);
}

persistent ghost accruedIndex(uint120, uint16, uint40, uint256) returns uint120;

definition RAY() returns mathint = 10 ^ 27;

/// GHO leaves the vault only through withdraw or redeem. 
rule vaultBalanceTransitions(method f, env e, calldataarg args) filtered { f -> !f.isView } {
    // A fresh proxy has no asset until initialize runs.
    require asset() == gho || f.selector == sig:initialize(address,uint40,address,uint120,uint40,uint16).selector;
    mathint vaultGho = gho.balanceOf(currentContract);

    // GHO credits the payee unchecked. Two distinct balances of one ledger fit in uint256.
    require e.msg.sender != currentContract => gho.balanceOf(e.msg.sender) + vaultGho <= max_uint256;

    f(e, args);

    assert gho.balanceOf(currentContract) < vaultGho =>
        (f.selector == sig:withdraw(uint256,address,address).selector ||
         f.selector == sig:redeem(uint256,address,address).selector),
        "only withdraw or redeem may lower the vault's GHO balance";
}

/// Withdraw moves exactly `assets` to the receiver and burns the fewest owner shares covering them.
rule withdrawBurnsAuthorizedShares(env e, uint256 assets, address receiver, address owner) {
    require asset() == gho;
    mathint index = currentYieldIndex(e);
    mathint vaultGho = gho.balanceOf(currentContract);
    mathint receiverGho = gho.balanceOf(receiver);
    mathint ownerShares = balanceOf(owner);
    mathint supply = totalSupply();
    mathint allowed = allowance(owner, e.msg.sender);
    // GHO credits the payee unchecked. Two distinct balances of one ledger fit in uint256.
    require receiver != currentContract => receiverGho + vaultGho <= max_uint256;
    // The burn lowers the supply unchecked. A balance is at most the supply.
    require ownerShares <= supply;

    mathint shares = withdraw(e, assets, receiver, owner);

    assert assets * RAY() <= shares * index && (shares == 0 || (shares - 1) * index < assets * RAY()), "withdraw burns the fewest shares that cover the assets";
    assert receiver != currentContract =>
        gho.balanceOf(currentContract) == vaultGho - assets && gho.balanceOf(receiver) == receiverGho + assets, "exactly `assets` GHO moves from the vault to the receiver";
    assert balanceOf(owner) == ownerShares - shares && totalSupply() == supply - shares, "the owner's shares are burned";
    assert e.msg.sender == owner || allowed >= shares, "a delegate needs enough share allowance";
}

/// Redeem burns exactly `shares` of the owner and moves their value, rounded down, to the receiver.
rule redeemBurnsAuthorizedShares(env e, uint256 shares, address receiver, address owner) {
    require asset() == gho;
    mathint index = currentYieldIndex(e);
    mathint vaultGho = gho.balanceOf(currentContract);
    mathint receiverGho = gho.balanceOf(receiver);
    mathint ownerShares = balanceOf(owner);
    mathint supply = totalSupply();
    mathint allowed = allowance(owner, e.msg.sender);

    // GHO credits the payee unchecked. Two distinct balances of one ledger fit in uint256.
    require receiver != currentContract => receiverGho + vaultGho <= max_uint256;
    // The burn lowers the supply unchecked. A balance is at most the supply.
    require ownerShares <= supply;

    mathint assets = redeem(e, shares, receiver, owner);

    assert assets * RAY() <= shares * index && shares * index < (assets + 1) * RAY(), "redeem pays the shares' value rounded down";
    assert receiver != currentContract =>
        gho.balanceOf(currentContract) == vaultGho - assets && gho.balanceOf(receiver) == receiverGho + assets, "exactly `assets` GHO moves from the vault to the receiver";
    assert balanceOf(owner) == ownerShares - shares && totalSupply() == supply - shares, "the owner's shares are burned";
    assert e.msg.sender == owner || allowed >= shares, "a delegate needs enough share allowance";
}
