// The compounding loop in sGho._calculateCompoundedInterest never returns less than RAY.
// These rules run the contract for every elapsed below 2^40, with the loop unrolled in full by compoundedInterestFull.conf.
// Each rule covers one range of elapsed, so every query stays small enough for the prover.

import "shared/compoundedInterest_definitions.spec";

/// A call that does not revert never returns less than RAY. Covers elapsed < 2^9, for any rate.
rule growthAtLeastRayBelow512(uint256 rate, uint40 start, uint256 end) {
    require start <= end && end - start < 512, "This rule covers elapsed below 2^9, the band rules cover the rest";
    assert calculateCompoundedInterest(rate, start, end) >= RAY(), "the growth factor fell below RAY";
}

/// Checks one band of elapsed time: first <= elapsed < 2 * first.
/// For an elapsed of at least `first`, the accrual guard caps the loop's starting base at `baseCap`.
/// A rate above the cap must revert. At or below the cap, a call that does not revert returns at least RAY.
/// The two cases cover every rate, so nothing is assumed beyond the band.
function assertGrowthFloorInBand(uint256 rate, uint40 start, uint256 end, mathint first) {
    require start <= end && first <= end - start && end - start < 2 * first, "This rule covers one band, the other rules cover the rest";
    // Largest rate * elapsed that passes the accrual guard.
    mathint productLimit = (MAX_ACCRUAL_EXPONENT() * RAY() + 1) * SECONDS_PER_YEAR() - 1;
    mathint initialBase = RAY() + rate / SECONDS_PER_YEAR();
    mathint baseCap = RAY() + productLimit / (first * SECONDS_PER_YEAR());
    if (initialBase > baseCap) {
        calculateCompoundedInterest@withrevert(rate, start, end);
        assert lastReverted, "a rate above this band's base cap must revert";
    } else {
        assert calculateCompoundedInterest(rate, start, end) >= RAY(), "the growth factor fell below RAY";
    }
}

// A call that does not revert never returns less than RAY, one band of elapsed per rule.

/// Covers 2^9 <= elapsed < 2^10.
rule growthAtLeastRayBand9(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 9);
}

/// Covers 2^10 <= elapsed < 2^11.
rule growthAtLeastRayBand10(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 10);
}

/// Covers 2^11 <= elapsed < 2^12.
rule growthAtLeastRayBand11(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 11);
}

/// Covers 2^12 <= elapsed < 2^13.
rule growthAtLeastRayBand12(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 12);
}

/// Covers 2^13 <= elapsed < 2^14.
rule growthAtLeastRayBand13(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 13);
}

/// Covers 2^14 <= elapsed < 2^15.
rule growthAtLeastRayBand14(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 14);
}

/// Covers 2^15 <= elapsed < 2^16.
rule growthAtLeastRayBand15(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 15);
}

/// Covers 2^16 <= elapsed < 2^17.
rule growthAtLeastRayBand16(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 16);
}

/// Covers 2^17 <= elapsed < 2^18.
rule growthAtLeastRayBand17(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 17);
}

/// Covers 2^18 <= elapsed < 2^19.
rule growthAtLeastRayBand18(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 18);
}

/// Covers 2^19 <= elapsed < 2^20.
rule growthAtLeastRayBand19(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 19);
}

/// Covers 2^20 <= elapsed < 2^21.
rule growthAtLeastRayBand20(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 20);
}

/// Covers 2^21 <= elapsed < 2^22.
rule growthAtLeastRayBand21(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 21);
}

/// Covers 2^22 <= elapsed < 2^23.
rule growthAtLeastRayBand22(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 22);
}

/// Covers 2^23 <= elapsed < 2^24.
rule growthAtLeastRayBand23(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 23);
}

/// Covers 2^24 <= elapsed < 2^25.
rule growthAtLeastRayBand24(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 24);
}

/// Covers 2^25 <= elapsed < 2^26.
rule growthAtLeastRayBand25(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 25);
}

/// Covers 2^26 <= elapsed < 2^27.
rule growthAtLeastRayBand26(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 26);
}

/// Covers 2^27 <= elapsed < 2^28.
rule growthAtLeastRayBand27(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 27);
}

/// Covers 2^28 <= elapsed < 2^29.
rule growthAtLeastRayBand28(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 28);
}

/// Covers 2^29 <= elapsed < 2^30.
rule growthAtLeastRayBand29(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 29);
}

/// Covers 2^30 <= elapsed < 2^31.
rule growthAtLeastRayBand30(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 30);
}

/// Covers 2^31 <= elapsed < 2^32.
rule growthAtLeastRayBand31(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 31);
}

/// Covers 2^32 <= elapsed < 2^33.
rule growthAtLeastRayBand32(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 32);
}

/// Covers 2^33 <= elapsed < 2^34.
rule growthAtLeastRayBand33(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 33);
}

/// Covers 2^34 <= elapsed < 2^35.
rule growthAtLeastRayBand34(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 34);
}

/// Covers 2^35 <= elapsed < 2^36.
rule growthAtLeastRayBand35(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 35);
}

/// Covers 2^36 <= elapsed < 2^37.
rule growthAtLeastRayBand36(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 36);
}

/// Covers 2^37 <= elapsed < 2^38.
rule growthAtLeastRayBand37(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 37);
}

/// Covers 2^38 <= elapsed < 2^39.
rule growthAtLeastRayBand38(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 38);
}

/// Covers 2^39 <= elapsed < 2^40.
rule growthAtLeastRayBand39(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 39);
}
