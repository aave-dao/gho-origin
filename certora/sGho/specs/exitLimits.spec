
import "../../gsm/specs/shared/mulDiv_summaries.spec";

using GhoToken as gho;

methods {
    function asset() external returns (address) envfree;
    function paused() external returns (bool) envfree;
    function balanceOf(address) external returns (uint256) envfree;
    function allowance(address, address) external returns (uint256) envfree;
    function gho.balanceOf(address) external returns (uint256) envfree;

    function _.balanceOf(address) external => DISPATCHER(false);
    function _.transfer(address, uint256) external => DISPATCHER(false);

    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTime, uint256 toTime)
        internal returns (uint120) => modelAccrual(index, rate, fromTime, toTime);
    function Math.mulDiv(uint256 x, uint256 y, uint256 d, sGhoHarness.Rounding rounding)
        internal returns (uint256) => checkedMulDiv(x, y, d,
            rounding == sGhoHarness.Rounding.Ceil || rounding == sGhoHarness.Rounding.Expand);
}

// The quote and the exit use the same pure accrual function. A new set of inputs may revert.
persistent ghost accruedIndex(uint120, uint16, uint40, uint256) returns uint120;
persistent ghost accrualReverts(uint120, uint16, uint40, uint256) returns bool;

function modelAccrual(uint120 index, uint16 rate, uint40 fromTime, uint256 toTime) returns uint120 {
    if (accrualReverts(index, rate, fromTime, toTime)) {
        revert();
    }
    return accruedIndex(index, rate, fromTime, toTime);
}

// Preserve both division by zero and overflow of the rounded result.
function checkedMulDiv(uint256 x, uint256 y, uint256 d, bool roundUp) returns uint256 {
    mathint product = x * y;
    if (d == 0 || (roundUp ? product > max_uint256 * d : product >= (max_uint256 + 1) * d)) {
        revert();
    }
    return mulDivNondetRounding(x, y, d, roundUp);
}

/// An authorized caller can withdraw any quoted amount, up to and including the maximum.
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

/// An authorized caller can redeem any quoted share amount in the same state.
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
