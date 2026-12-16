// Checks whether an earlier user action changes what someone pays or receives on a deposit, mint, withdrawal or redemption.
// The comparison covers calls that succeed both with and without the earlier action.

// Use the shared rounding model checked in mulDiv_equivalence.spec.
import "../../gsm/specs/shared/mulDiv_summaries.spec";

methods {
    // Use the same modeled share price in both execution orders whenever the accrual inputs match.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);
    // Zero-share calls revert, so the sanity witness needs nonzero shares. OZ's 512-bit mulDiv makes that search time out.
    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator, Math.Rounding rounding) internal returns (uint256)
        => mulDivNondetRounding(x, y, denominator, rounding == Math.Rounding.Ceil || rounding == Math.Rounding.Expand);
}

// Assign a fixed index to each starting index, rate and time interval, including inputs where actual accrual could revert.
persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;

/// Select earlier state-changing calls other than initialization, rate changes and pause controls.
definition isUserAction(method f) returns bool =
    !f.isView && !f.isPure
    && f.selector != sig:setTargetRate(uint16,uint40).selector
    && f.selector != sig:cancelPendingTargetRate().selector
    && f.selector != sig:pause().selector
    && f.selector != sig:unpause().selector
    && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector;

/// Run the user's chosen vault operation and return its amount in shares or GHO.
function victimAction(env e, uint8 op, uint256 amount, address receiver, address owner) returns uint256 {
    if (op == 0) return deposit(e, amount, receiver);
    if (op == 1) return mint(e, amount, receiver);
    if (op == 2) return withdraw(e, amount, receiver, owner);
    return redeem(e, amount, receiver, owner);
}

/// Check that an earlier action leaves the user's return amount unchanged when the user's call succeeds in both cases.
rule noFrontRunning(method f) filtered { f -> isUserAction(f) } {

    env eA; env eV; calldataarg args;
    uint8 op; uint256 amount; address receiver; address owner;
    
    require eV.block.timestamp >= eA.block.timestamp, "Attacker acts first";

    storage init = lastStorage;

    // Call the victim's action without the attacker's action.
    uint256 alone = victimAction(eV, op, amount, receiver, owner);

    // Call the attacker's action and then the victim's action.
    f(eA, args) at init;
    uint256 frontRun = victimAction(eV, op, amount, receiver, owner);

    // Check that the victim's amount is unchanged.
    assert frontRun == alone, "another user's action changed the victim's amount";
}
