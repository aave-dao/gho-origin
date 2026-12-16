// maxWithdraw is the lower of the owner's value (rounded down) and the vault's GHO.
// maxRedeem is the lower of the owner's shares and the shares the vault's GHO covers. A zero price gives zero.
// A funded caller can deposit maxDeposit, or any smaller amount worth at least one share, and mint any positive
// number of shares up to maxMint.
// A zero quote leaves nothing to enter.
// A paused vault quotes zero and reverts every deposit, mint, withdrawal and redemption.

// Use the shared model for multiplication and division with rounding.
import "../../gsm/specs/shared/mulDiv_summaries.spec";

// Use the GHO contract to measure how much the vault can pay.
using GhoToken as gho;

methods {
    // Read the address of the vault's underlying asset.
    function asset() external returns (address) envfree;
    // Check whether the vault is paused.
    function paused() external returns (bool) envfree;
    // Read an account's sGHO shares.
    function balanceOf(address) external returns (uint256) envfree;
    // Read how many shares a spender can use on the owner's behalf.
    function allowance(address, address) external returns (uint256) envfree;
    // Read the vault's GHO balance to cap exits at the funds available.
    function gho.balanceOf(address) external returns (uint256) envfree;
    // Read how much GHO a depositor lets the vault pull.
    function gho.allowance(address, address) external returns (uint256) envfree;

    // Run the matching token's balance lookup when the vault checks its GHO holdings.
    function _.balanceOf(address) external => DISPATCHER(false);
    // Run the matching token's transfer when the vault pays an exit.
    function _.transfer(address, uint256) external => DISPATCHER(false);
    // Run the matching token's transferFrom when the vault pulls a deposit.
    function _.transferFrom(address, address, uint256) external => DISPATCHER(false);
    // Run the matching token's permit when depositWithPermit signs the approval.
    function _.permit(address, address, uint256, uint256, uint8, bytes32, bytes32) external => DISPATCHER(false);

    // Use the same interest model for the quote and the exit.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTime, uint256 toTime)
        internal returns (uint120) => modelAccrual(index, rate, fromTime, toTime);
    // Model the conversion's rounding direction and arithmetic reverts.
    // GhoToken brings a second Math library, so name the vault's rounding type through sGhoHarness.
    function Math.mulDiv(uint256 x, uint256 y, uint256 d, sGhoHarness.Rounding rounding)
        internal returns (uint256) => checkedMulDiv(x, y, d,
            rounding == sGhoHarness.Rounding.Ceil || rounding == sGhoHarness.Rounding.Expand);
}

// Give each set of accrual inputs a fixed index to return on success.
persistent ghost accruedIndex(uint120, uint16, uint40, uint256) returns uint120;
// Fix whether accrual reverts for each set of inputs.
persistent ghost accrualReverts(uint120, uint16, uint40, uint256) returns bool;

// Return the modeled index or revert according to those same inputs.
function modelAccrual(uint120 index, uint16 rate, uint40 fromTime, uint256 toTime) returns uint120 {
    if ( accrualReverts(index, rate, fromTime, toTime)) { revert(); }

    return accruedIndex(index, rate, fromTime, toTime);
}

// Revert on a zero divisor or an overflowing result and return the correctly rounded quotient otherwise.
function checkedMulDiv(uint256 x, uint256 y, uint256 d, bool roundUp) returns uint256 {
    mathint product = x * y;
    if (d == 0 || (roundUp ? product > max_uint256 * d : product >= (max_uint256 + 1) * d)) {
        revert();
    }
    return mulDivNondetRounding(x, y, d, roundUp);
}

// Use the vault's 27-decimal scale for the share price.
definition RAY() returns mathint = 10 ^ 27;

// min(cap, numerator / denominator), with the division rounded down.
definition cappedFloor(mathint cap, mathint numerator, mathint denominator) returns mathint =
    numerator / denominator < cap ? numerator / denominator : cap;

/// An open vault caps the owner's rounded-down claim at its available GHO.
rule maxWithdrawQuotesAvailableAssets(env e, address owner) {
    require !paused(), "Vault is open";
    require asset() == gho, "GHO is the vault's asset";

    mathint index = currentYieldIndex(e);
    mathint position = balanceOf(owner) * index;
    mathint available = gho.balanceOf(currentContract);
    require position < (max_uint256 + 1) * RAY(), "Owner's claim fits in uint256 assets";

    // Get Quote
    uint256 quote = maxWithdraw@withrevert(e, owner);

    assert !lastReverted, "maxWithdraw must return a quote";
    assert quote == cappedFloor(available, position, RAY()), "maxWithdraw must quote the smaller of the owner's claim and the available GHO";
}

/// An open vault caps redemptions at the owner's shares and the shares its GHO can cover.
rule maxRedeemQuotesAvailableShares(env e, address owner) {
    require !paused(), "Vault is open";
    require asset() == gho, "GHO is the vault's asset";

    mathint index = currentYieldIndex(e);
    mathint backing = gho.balanceOf(currentContract) * RAY();
    uint256 ownerShares = balanceOf(owner);
    require index == 0 || backing < (max_uint256 + 1) * index, "At a positive index the available GHO converts to a uint256 share amount";

    // Get Quote
    uint256 quote = maxRedeem@withrevert(e, owner);

    assert !lastReverted, "maxRedeem must return a quote";
    if (index == 0) {
        assert quote == 0, "a zero index must quote zero shares";
    } else {
        assert quote == cappedFloor(ownerShares, backing, index),"maxRedeem must quote the smaller of the owner's shares and the shares backed by GHO";
    }
}

/// An authorized caller can withdraw any positive amount up to the quoted maximum while the vault is open.
/// A zero amount reverts: zeroShare.spec covers it.
rule quotedWithdrawalSucceeds(env e, address receiver, address owner, uint256 assets) {
    require asset() == gho, "GHO is the vault's asset";
    require !paused(), "Vault is open";
    require owner != 0, "Burning from the zero address reverts";
    require e.msg.sender != 0, "No transaction comes from the zero address";
    require assets > 0 && assets <= maxWithdraw(e, owner), "A positive withdrawal within the quote";

    // Enough shares to cover the assets at this index, including withdrawal rounding.
    mathint index = currentYieldIndex(e);
    require e.msg.sender == owner || allowance(owner, e.msg.sender) * index >= assets * (10 ^ 27), "Caller owns the shares or its allowance covers them";

    withdraw@withrevert(e, assets, receiver, owner);
    assert !lastReverted, "a withdrawal within the quoted limit must succeed";
}

/// An authorized caller can redeem any positive number of shares up to the quoted limit while the vault is open.
/// A zero amount reverts: zeroShare.spec covers it.
rule quotedRedemptionSucceeds(env e, address receiver, address owner, uint256 shares) {
    require asset() == gho, "GHO is the vault's asset";
    require !paused(), "Vault is open";
    require owner != 0, "Burning from the zero address reverts";
    require e.msg.sender != 0, "No transaction comes from the zero address";
    require shares > 0 && shares <= maxRedeem(e, owner), "A positive redemption within the quote";
    require e.msg.sender == owner || allowance(owner, e.msg.sender) >= shares,
        "Caller owns the shares or its allowance covers them";

    redeem@withrevert(e, shares, receiver, owner);
    
    assert !lastReverted, "a redemption within the quoted limit must succeed";
}

/// A funded caller can deposit the full quote, or any smaller amount worth at least one share, while the vault is open.
/// A zero quote leaves nothing to deposit.
rule quotedDepositSucceeds(env e, address receiver, uint256 assets) {
    require asset() == gho, "GHO is the vault's asset";
    require !paused(), "Vault is open";
    require receiver != 0, "Minting to the zero address reverts";
    require e.msg.sender != currentContract, "Vault never deposits into itself";
    require e.msg.value == 0, "Deposit is not payable";

    uint256 quote = maxDeposit(e, receiver);
    require assets <= quote, "A deposit within the quote";
    require assets == quote || previewDeposit(e, assets) > 0, "Full quote, or a smaller amount worth at least one share";
    require gho.balanceOf(e.msg.sender) >= assets && gho.allowance(e.msg.sender, currentContract) >= assets,"Caller holds and approved the GHO";

    deposit@withrevert(e, assets, receiver);

    assert !lastReverted <=> quote > 0, "a deposit within a positive quote must succeed, and a zero quote must revert";
}

/// A funded caller can mint any positive number of shares up to the quote while the vault is open.
/// A zero quote leaves nothing to mint.
rule quotedMintSucceeds(env e, address receiver, uint256 shares) {
    require asset() == gho, "GHO is the vault's asset";
    require !paused(), "Vault is open";
    require receiver != 0, "Minting to the zero address reverts";
    require e.msg.sender != currentContract, "Vault never mints to itself";
    require e.msg.value == 0, "Mint is not payable";

    require shares <= maxMint(e, receiver), "A mint within the quote";
    uint256 assets = previewMint(e, shares);
    require gho.balanceOf(e.msg.sender) >= assets && gho.allowance(e.msg.sender, currentContract) >= assets,
        "Caller holds and approved the GHO";

    mint@withrevert(e, shares, receiver);

    assert !lastReverted <=> shares > 0, "a positive mint within the quote must succeed, and a zero mint must revert";
}

// Call the quote getter that f selects.
function pausedQuote(method f, env e, address account) returns uint256 {
    if (f.selector == sig:maxDeposit(address).selector) {
        return maxDeposit(e, account);
    } else if (f.selector == sig:maxMint(address).selector) {
        return maxMint(e, account);
    } else if (f.selector == sig:maxWithdraw(address).selector) {
        return maxWithdraw(e, account);
    }
    return maxRedeem(e, account);
}

/// A paused vault quotes zero for every entry and exit, without reverting.
rule pausedVaultQuotesZero(method f, env e, address account) filtered {
    f -> f.selector == sig:maxDeposit(address).selector
      || f.selector == sig:maxMint(address).selector
      || f.selector == sig:maxWithdraw(address).selector
      || f.selector == sig:maxRedeem(address).selector
} {
    require paused(), "Vault is paused";
    require e.msg.value == 0, "Quote getters are not payable";

    uint256 quote = pausedQuote@withrevert(f, e, account);

    assert !lastReverted, "a paused vault must return a quote";
    assert quote == 0, "a paused vault must quote zero";
}

/// A paused vault rejects every deposit, with or without permit, mint, withdrawal and redemption.
rule pausedVaultBlocksEntriesAndExits(method f, env e, calldataarg args) filtered {
    f -> f.selector == sig:deposit(uint256, address).selector
      || f.selector == sig:depositWithPermit(uint256, address, uint256, IsGho.SignatureParams).selector
      || f.selector == sig:mint(uint256, address).selector
      || f.selector == sig:withdraw(uint256, address, address).selector
      || f.selector == sig:redeem(uint256, address, address).selector
} {
    require paused(), "Vault is paused";

    f@withrevert(e, args);

    assert lastReverted, "a paused vault must revert";
}
