// A paused vault quotes zero for withdrawals and redemptions.
// When open, the GHO limit is the smaller of the owner's share value rounded down and the vault's GHO balance.
// The share limit is the smaller of the owner's shares and the shares that balance covers, rounded down.
// A zero share price gives a redemption limit of zero.
// A caller with permission can withdraw GHO or redeem shares up to the quoted limit.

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

    // Run the matching token's balance lookup when the vault checks its GHO holdings.
    function _.balanceOf(address) external => DISPATCHER(false);
    // Run the matching token's transfer when the vault pays an exit.
    function _.transfer(address, uint256) external => DISPATCHER(false);

    // Use the same interest model for the quote and the exit.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTime, uint256 toTime)
        internal returns (uint120) => modelAccrual(index, rate, fromTime, toTime);
    // Model the conversion's rounding direction and arithmetic reverts.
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

/// A paused vault returns zero for both exit limits.
rule pausedExitLimitsAreZero(env e, address owner) {
    require e.msg.value == 0, "the views are nonpayable";
    require paused();

    uint256 assets = maxWithdraw@withrevert(e, owner);
    assert !lastReverted, "maxWithdraw must return a quote while paused";
    assert assets == 0, "a paused vault must quote zero GHO";

    uint256 shares = maxRedeem@withrevert(e, owner);
    assert !lastReverted, "maxRedeem must return a quote while paused";
    assert shares == 0, "a paused vault must quote zero shares";
}

// Check that the quote equals the smaller of the cap and the quotient rounded down.
definition isCappedFloor(mathint quote, mathint cap, mathint numerator, mathint denominator) returns bool =
    quote <= cap && quote * denominator <= numerator // The quote is less than or equal to the cap
    && (quote == cap || (quote + 1) * denominator > numerator); // The quote is less than the cap or the next quote is greater than the numerator

/// An open vault caps the owner's rounded-down claim at its available GHO.
rule maxWithdrawQuotesAvailableAssets(env e, address owner) {
    require !paused();
    require asset() == gho;

    mathint index = currentYieldIndex(e);
    mathint position = balanceOf(owner) * index;
    mathint available = gho.balanceOf(currentContract);
    require position < (max_uint256 + 1) * RAY(), "the owner's claim fits in uint256 assets";

    uint256 quote = maxWithdraw@withrevert(e, owner);
    assert !lastReverted, "maxWithdraw must return a quote";
    assert isCappedFloor(quote, available, position, RAY()), "maxWithdraw must quote the smaller of the owner's claim and the available GHO";
}

/// An open vault caps redemptions at the owner's shares and the shares its GHO can cover.
rule maxRedeemQuotesAvailableShares(env e, address owner) {
    require !paused();
    require asset() == gho;

    mathint index = currentYieldIndex(e);
    mathint backing = gho.balanceOf(currentContract) * RAY();
    uint256 ownerShares = balanceOf(owner);
    require index == 0 || backing < (max_uint256 + 1) * index,"at a positive index the available GHO converts to a uint256 share amount";

    uint256 quote = maxRedeem@withrevert(e, owner);
    assert !lastReverted, "maxRedeem must return a quote";
    if (index == 0) {
        assert quote == 0, "a zero index must quote zero shares";
    } else {
        assert isCappedFloor(quote, ownerShares, backing, index),"maxRedeem must quote the smaller of the owner's shares and the shares backed by GHO";
    }
}

/// An authorized caller can withdraw up to the quoted maximum while the vault is open.
rule quotedWithdrawalSucceeds(env e, address receiver, address owner, uint256 assets) {
    require asset() == gho;
    require !paused();
    require owner != 0;
    require e.msg.sender != 0;
    require assets <= maxWithdraw(e, owner);

    // Enough shares to cover the assets at this index, including withdrawal rounding.
    mathint index = currentYieldIndex(e);
    require e.msg.sender == owner || allowance(owner, e.msg.sender) * index >= assets * (10 ^ 27);
    uint256 ownerShares = balanceOf(owner);
    uint256 vaultGho = gho.balanceOf(currentContract);

    uint256 burned = withdraw@withrevert(e, assets, receiver, owner);
    assert !lastReverted, "a withdrawal within the quoted limit must succeed";
}

/// An authorized caller can redeem up to the quoted share limit while the vault is open.
rule quotedRedemptionSucceeds(env e, address receiver, address owner, uint256 shares) {
    require asset() == gho;
    require !paused();
    require owner != 0;
    require e.msg.sender != 0;
    require shares <= maxRedeem(e, owner);
    require e.msg.sender == owner || allowance(owner, e.msg.sender) >= shares;

    uint256 ownerShares = balanceOf(owner);
    uint256 vaultGho = gho.balanceOf(currentContract);

    uint256 paid = redeem@withrevert(e, shares, receiver, owner);
    
    assert !lastReverted, "a redemption within the quoted limit must succeed";
}
