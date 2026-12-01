// At a positive rate, sGHO applies the growth factor for that rate and time interval
// to the starting index and rounds down.
// Accrual reverts exactly when the growth calculation fails or the rounded index does not fit in uint120.
// A zero interest rate leaves the yield index unchanged, however much time passes.

methods {
    function accrueYieldIndex(uint120,uint16,uint40,uint256) external returns (uint120) envfree;

    // Replace the exponentiation loop with any growth factor that fits in uint120, which
    // tests/misc/z3/sgho_compound_per_second.py proves. The model may also revert, so the rule
    // checks that accrual passes a failed growth calculation on.
    function sGho._calculateCompoundedInterest(uint256 rate, uint40 start, uint256 end)
        internal returns (uint256) => modelGrowth(rate, start, end);
}

persistent ghost growth(uint256,uint40,uint256) returns uint120;
persistent ghost growthReverts(uint256,uint40,uint256) returns bool;

function modelGrowth(uint256 rate, uint40 start, uint256 end) returns uint256 {
    if (growthReverts(rate, start, end)) {
        revert();
    }
    return growth(rate, start, end);
}

definition RAY() returns mathint = 10 ^ 27;

/// Applying any growth factor from the loop uses the correct rate and interval, rounds down once,
/// and reverts precisely for a failing growth calculation or a result that does not fit in uint120.
rule scaledIndexMatchesGrowth(uint120 index, uint16 rateBps, uint40 start, uint256 end) {
    require rateBps > 0;
    
    uint256 annualRate = assert_uint256(rateBps * RAY() / 10000);
    mathint product = to_mathint(index) * growth(annualRate, start, end);

    // Revert if the growth calculation fails or the result does not fit in uint120.
    bool expectedRevert = growthReverts(annualRate, start, end) || product >= (max_uint120 + 1) * RAY();

    uint120 actual = accrueYieldIndex@withrevert(index, rateBps, start, end);

    assert lastReverted == expectedRevert, "growth reverts and the uint120 limit must be respected";
    assert !lastReverted => actual * RAY() <= product && product < (actual + 1) * RAY(), "the checkpoint must be multiplied by growth and rounded down";
}

/// A zero rate preserves any checkpoint independently of elapsed time or growth computation.
rule zeroRatePreservesIndex(uint120 index, uint40 start, uint256 end) {
    uint120 actual = accrueYieldIndex@withrevert(index, 0, start, end);
    assert !lastReverted, "zero rate must return";
    assert actual == index, "zero rate must preserve the stored index";
}
