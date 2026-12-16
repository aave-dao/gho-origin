// When rescue recipients cannot call back, only withdrawals and redemptions can reduce the vault's GHO balance.
// Deposits take the requested GHO from the caller and round the minted shares down.
// Mints mint the requested shares and round the GHO taken from the caller up.
// Withdrawals burn the fewest shares that cover the requested GHO and pay the receiver exactly that GHO.
// Redemptions burn the requested shares and pay the receiver their value rounded down.

// Use the shared model for multiplication and division with rounding.
import "../../gsm/specs/shared/mulDiv_summaries.spec";

// Use the GHO contract to read the vault's GHO balance.
using GhoToken as gho;

methods {
    // Read the address of the vault's underlying asset.
    function asset() external returns (address) envfree;
    // Read an account's sGHO shares.
    function balanceOf(address) external returns (uint256) envfree;
    // Read how many sGHO shares are outstanding.
    function totalSupply() external returns (uint256) envfree;
    // Read GHO balances before and after a call to see whether the vault's balance fell.
    function gho.balanceOf(address) external returns (uint256) envfree;

    // Read real GHO and sGHO balances and allow other tokens to report any balance.
    function _.balanceOf(address) external => DISPATCH [GhoToken._, sGhoHarness._] default NONDET;
    // Run GHO and sGHO transfers and model other rescued tokens without callbacks.
    function _.transfer(address, uint256) external => DISPATCH [GhoToken._, sGhoHarness._] default NONDET;
    // Use the matching token implementation for transfers made on a holder's behalf.
    function _.transferFrom(address, address, uint256) external => DISPATCHER(false);
    // Use the matching token implementation for signed approvals.
    function _.permit(address, address, uint256, uint256, uint8, bytes32, bytes32) external => DISPATCHER(false);
    // Allow the ETH recipient to return an arbitrary result without calling back into the vault.
    unresolved external in sGhoHarness.emergencyEtherTransfer(address, uint256) => NONDET;

    // The index may be any deterministic function of the checkpoint and time.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTime, uint256 toTime)
        internal returns (uint120) => accruedIndex(index, rate, fromTime, toTime);
    // Model share and asset conversions with the rounding direction used by the vault.
    // GhoToken brings a second Math library, so name the vault's rounding type through sGhoHarness.
    function Math.mulDiv(uint256 x, uint256 y, uint256 d, sGhoHarness.Rounding rounding) internal returns (uint256)
        => mulDivNondetRounding(x, y, d, rounding == sGhoHarness.Rounding.Ceil || rounding == sGhoHarness.Rounding.Expand);
}

// Return the same modeled index whenever the accrual inputs match.
persistent ghost accruedIndex(uint120, uint16, uint40, uint256) returns uint120;

// Use the vault's 27-decimal scale for the share price.
definition RAY() returns mathint = 10 ^ 27;

/// Only a withdrawal or redemption may reduce the vault's GHO balance.
rule vaultBalanceTransitions(method f, env e, calldataarg args) filtered { f -> !f.isView && !f.isPure } {
    // A fresh proxy has no asset until initialize runs.
    require asset() == gho || f.selector == sig:initialize(address,uint40,address,uint120,uint40,uint16).selector,
        "GHO is the vault's asset, or the call is initialize";
    mathint vaultGho = gho.balanceOf(currentContract);

    // Two distinct GHO balances sum to at most the total supply, so a transfer between them cannot overflow.
    require e.msg.sender != currentContract => gho.balanceOf(e.msg.sender) + vaultGho <= max_uint256, "Two distinct GHO balances fit in uint256";

    f(e, args);

    assert gho.balanceOf(currentContract) < vaultGho =>
        (f.selector == sig:withdraw(uint256,address,address).selector ||
         f.selector == sig:redeem(uint256,address,address).selector), "only withdraw or redeem may lower the vault's GHO balance";
}

/// A deposit takes the requested GHO from the caller and mints the most shares that it covers.
rule depositMintsExactShares(env e, uint256 assets, address receiver) {
    require asset() == gho, "GHO is the vault's asset";

    mathint index = currentYieldIndex(e);
    // asset() == gho means initialized: yieldIndexAtLeastRay (invariant.spec) and accrualNeverLowersIndex (accrualScaling.spec) keep the index at least RAY.
    require index > 0, "Initialized vault keeps the index at least RAY";
    mathint receiverShares = balanceOf(receiver);
    mathint supply = totalSupply();
    // The receiver's balance is part of total supply, so minting to it cannot overflow it.
    require receiverShares <= supply, "Receiver's balance is part of total supply";
    mathint callerGho = gho.balanceOf(e.msg.sender);
    mathint vaultGho = gho.balanceOf(currentContract);
    // Two distinct GHO balances sum to at most the total supply, so a transfer between them cannot overflow.
    require e.msg.sender != currentContract => callerGho + vaultGho <= max_uint256, "Two distinct GHO balances fit in uint256";

    mathint shares = deposit(e, assets, receiver);

    // Check that the shares are the most that the assets cover.
    assert shares * index <= assets * RAY() && assets * RAY() < (shares + 1) * index, "deposit mints the assets' value rounded down";
    // Check that the receiver gets exactly the minted shares.
    assert balanceOf(receiver) == receiverShares + shares && totalSupply() == supply + shares, "the receiver's shares are minted";
    // Check that the caller pays exactly the requested GHO.
    assert gho.balanceOf(e.msg.sender) == callerGho - (e.msg.sender == currentContract ? 0 : assets), "the caller pays the requested GHO";
    // Check that the vault receives exactly the requested GHO.
    assert gho.balanceOf(currentContract) == vaultGho + (e.msg.sender == currentContract ? 0 : assets), "the vault receives the requested GHO";
}

/// A mint mints the requested shares to the receiver and takes their value rounded up from the caller.
rule mintMintsExactShares(env e, uint256 shares, address receiver) {
    require asset() == gho, "GHO is the vault's asset";

    mathint index = currentYieldIndex(e);
    mathint receiverShares = balanceOf(receiver);
    mathint supply = totalSupply();
    // The receiver's balance is part of total supply, so minting to it cannot overflow it.
    require receiverShares <= supply, "Receiver's balance is part of total supply";
    mathint callerGho = gho.balanceOf(e.msg.sender);
    mathint vaultGho = gho.balanceOf(currentContract);
    // Two distinct GHO balances sum to at most the total supply, so a transfer between them cannot overflow.
    require e.msg.sender != currentContract => callerGho + vaultGho <= max_uint256, "Two distinct GHO balances fit in uint256";

    mathint assets = mint(e, shares, receiver);

    // Check that the assets are the value of the shares rounded up.
    assert shares * index <= assets * RAY() && (assets == 0 || (assets - 1) * RAY() < shares * index), "mint charges the shares' value rounded up";
    // Check that the receiver gets exactly the requested shares.
    assert balanceOf(receiver) == receiverShares + shares && totalSupply() == supply + shares, "the receiver's shares are minted";
    // Check that the caller pays exactly the charged GHO.
    assert gho.balanceOf(e.msg.sender) == callerGho - (e.msg.sender == currentContract ? 0 : assets), "the caller pays the charged GHO";
    // Check that the vault receives exactly the charged GHO.
    assert gho.balanceOf(currentContract) == vaultGho + (e.msg.sender == currentContract ? 0 : assets), "the vault receives the charged GHO";
}

/// A withdrawal burns from the owner the fewest shares that cover the requested GHO.
rule withdrawBurnsExactShares(env e, uint256 assets, address receiver, address owner) {
    require asset() == gho, "GHO is the vault's asset";
    
    mathint index = currentYieldIndex(e);
    mathint ownerShares = balanceOf(owner);
    mathint supply = totalSupply();
    // The owner's balance is part of total supply, so burning those shares cannot underflow it.
    require ownerShares <= supply, "Owner's balance is part of total supply";
    mathint receiverGho = gho.balanceOf(receiver);
    mathint vaultGho = gho.balanceOf(currentContract);
    // Two distinct GHO balances sum to at most the total supply, so a transfer between them cannot overflow.
    require receiver != currentContract => receiverGho + vaultGho <= max_uint256, "Two distinct GHO balances fit in uint256";

    mathint shares = withdraw(e, assets, receiver, owner);

    // Check that the shares are the fewest that cover the assets.
    assert assets * RAY() <= shares * index && (shares == 0 || (shares - 1) * index < assets * RAY()), "withdraw burns the fewest shares that cover the assets";
    // Check that the owner's exact shares are burned.
    assert balanceOf(owner) == ownerShares - shares && totalSupply() == supply - shares, "the owner's shares are burned";
    // Check that the receiver gets exactly the requested GHO.
    assert gho.balanceOf(receiver) == receiverGho + (receiver == currentContract ? 0 : assets), "the receiver gets the requested GHO";
    // Check that the vault sends exactly the requested GHO.
    assert gho.balanceOf(currentContract) == vaultGho - (receiver == currentContract ? 0 : assets), "the vault sends the requested GHO";
}

/// A redemption burns the requested shares from the owner and pays the receiver their value rounded down.
rule redeemBurnsExactShares(env e, uint256 shares, address receiver, address owner) {
    require asset() == gho, "GHO is the vault's asset";
    mathint index = currentYieldIndex(e);
    mathint ownerShares = balanceOf(owner);
    mathint supply = totalSupply();

    // The owner's balance is part of total supply, so burning those shares cannot underflow it.
    require ownerShares <= supply, "Owner's balance is part of total supply";
    mathint receiverGho = gho.balanceOf(receiver);
    mathint vaultGho = gho.balanceOf(currentContract);
    // Two distinct GHO balances sum to at most the total supply, so a transfer between them cannot overflow.
    require receiver != currentContract => receiverGho + vaultGho <= max_uint256, "Two distinct GHO balances fit in uint256";

    mathint assets = redeem(e, shares, receiver, owner);

    // Check that the assets are the value of the shares rounded down.
    assert assets * RAY() <= shares * index && shares * index < (assets + 1) * RAY(), "redeem pays the shares' value rounded down";
    // Check that the owner's exact shares are burned.
    assert balanceOf(owner) == ownerShares - shares && totalSupply() == supply - shares, "the owner's shares are burned";
    // Check that the receiver gets exactly the paid GHO.
    assert gho.balanceOf(receiver) == receiverGho + (receiver == currentContract ? 0 : assets), "the receiver gets the paid GHO";
    // Check that the vault sends exactly the paid GHO.
    assert gho.balanceOf(currentContract) == vaultGho - (receiver == currentContract ? 0 : assets), "the vault sends the paid GHO";
}
