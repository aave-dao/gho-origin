// Over zero elapsed time the growth factor is exactly RAY, for any rate.
// A call that does not revert returns at least RAY, for every elapsed below 2^40.
// A call that does not revert fits in uint120, for elapsed below 2^ELAPSED_BITS.
// The call reverts exactly when end is before start, rate * elapsed overflows, or the accrual guard trips, for elapsed below 2^ELAPSED_BITS.
// From the same start, a later end never gives a smaller growth factor, for elapsed below 2^ELAPSED_BITS.
// The loop returns exactly what a model of its iterations returns, for elapsed below 2^ELAPSED_BITS.
// One iteration of a model of the loop keeps two runs in order of elapsed.
// One iteration of a model of the loop keeps its products below 2^256 and its result below uint120, as the z3 script does.

methods {
    function calculateCompoundedInterest(uint256, uint40, uint256) external returns (uint256) envfree;
}

// Bits of elapsed time the prover unrolls. Keep equal to loop_iter in compoundedInterest.conf.
definition ELAPSED_BITS() returns mathint = 4;
definition RAY() returns mathint = 10 ^ 27;
definition SECONDS_PER_YEAR() returns mathint = 365 * 24 * 3600;
definition MAX_ACCRUAL_EXPONENT() returns mathint = 21;

// One iteration of the loop in _calculateCompoundedInterest, not rounded to uint256.
// loopMatchesModel checks them against the contract. The loopIteration rules reason about them.
definition stepResult(mathint result, mathint base, bool bitSet) returns mathint =
    bitSet ? (result * base) / RAY() : result;
definition stepBase(mathint base) returns mathint = (base * base) / RAY();

// Run the model for the ELAPSED_BITS lowest bits of elapsed, one line per bit.
function modelGrowth(mathint rate, mathint elapsed) returns mathint {
    mathint base0 = RAY() + rate / SECONDS_PER_YEAR();
    mathint result0 = stepResult(RAY(), base0, elapsed % 2 == 1);
    mathint base1 = stepBase(base0);
    mathint result1 = stepResult(result0, base1, (elapsed / 2) % 2 == 1);
    mathint base2 = stepBase(base1);
    mathint result2 = stepResult(result1, base2, (elapsed / 4) % 2 == 1);
    mathint base3 = stepBase(base2);
    return stepResult(result2, base3, (elapsed / 8) % 2 == 1);
}

/// A call that does not revert returns exactly what the model returns, so the model's iteration is the contract's.
/// A change to the loop body fails here. Bounded: elapsed < 2^ELAPSED_BITS, which runs every line of the loop.
rule loopMatchesModel(uint256 rate, uint40 start, uint256 end) {
    require start <= end && end - start < 2 ^ ELAPSED_BITS(), "Bounded exponent: the loop runs at most ELAPSED_BITS times";

    assert calculateCompoundedInterest(rate, start, end) == modelGrowth(rate, end - start), "the loop and its model disagree";
}

/// From the same start, a later end never gives a smaller growth factor. Bounded: elapsed < 2^ELAPSED_BITS.
rule growthMonotoneInTime(uint256 rate, uint40 start, uint256 end1, uint256 end2) {
    require start <= end1 && end1 <= end2, "First end is between the start and the second end";
    require end2 - start < 2 ^ ELAPSED_BITS(), "Bounded exponent: the loop runs at most ELAPSED_BITS times";

    uint256 early = calculateCompoundedInterest(rate, start, end1);
    uint256 late = calculateCompoundedInterest(rate, start, end2);

    assert early <= late, "a later end gave a smaller growth factor";
}

/// Inductive step of growthMonotoneInTime at any elapsed: one iteration keeps `RAY <= result <= base`, and the run with fewer processed seconds never gets the larger result.
/// The start state, the early return and the absence of overflow in the unchecked loop are not machine-checked.
rule loopIterationKeepsOrder(mathint result1, mathint processed1, bool bit1,mathint result2, mathint processed2, bool bit2,mathint base, mathint step) 
{
    mathint RAY = 10 ^ 27;
    require RAY <= result1 && result1 <= base, "Invariant for the first run";
    require RAY <= result2 && result2 <= base, "Invariant for the second run";
    require 0 <= processed1 && processed1 < step && 0 <= processed2 && processed2 < step,"Processed seconds come from the bits below step";
    require processed1 <= processed2 => result1 <= result2, "Invariant: order of the two runs";

    mathint newResult1 = stepResult(result1, base, bit1);
    mathint newResult2 = stepResult(result2, base, bit2);
    mathint newProcessed1 = bit1 ? processed1 + step : processed1;
    mathint newProcessed2 = bit2 ? processed2 + step : processed2;
    mathint newBase = stepBase(base);

    assert RAY <= newResult1 && newResult1 <= newBase, "first run left the invariant";
    assert RAY <= newResult2 && newResult2 <= newBase, "second run left the invariant";
    assert newProcessed1 <= newProcessed2 => newResult1 <= newResult2, "the run with fewer seconds got ahead";
}

/// Part 2 of tests/misc/z3/sgho_compound_per_second.py at any elapsed: one iteration that starts within
/// `RAY <= result <= P(processed)` and `RAY <= base <= P(step)` keeps both products below 2^256, ends within the bounds,
/// and returns a value that fits in uint120. P(t) = (RAY + rate / year)^t, in RAY and not rounded, is not computable in CVL,
/// so each p* below is floor(P(t)), constrained only by facts true for any rate. Part 1 of the script proves
/// P(elapsed) <= MAX_GROWTH. The start state and the link to the contract loop are not machine-checked.
rule loopIterationStaysBounded(mathint result, mathint base, mathint processed, mathint step, mathint m,mathint pProcessed, mathint pStep, mathint pProcessedPlusStep, mathint pTwoSteps, mathint pElapsed)
{
    mathint RAY = 10 ^ 27;
    mathint MAX_GROWTH = 1318816 * 10 ^ 30;
    // `step` = 2^k is the bit being read, `processed` the seconds of the bits already read, `m` = elapsed >> k.
    require 0 <= processed && processed < step && m >= 1, "Loop state at the start of an iteration";
    mathint elapsed = processed + step * m;

    // P(a) * P(b) = P(a + b) * RAY, so floor(P(a)) * floor(P(b)) < (floor(P(a + b)) + 1) * RAY.
    require pProcessed >= RAY && pStep >= RAY, "Growth over any time is at least RAY";
    require pProcessed * pStep < (pProcessedPlusStep + 1) * RAY, "P(processed) * P(step) = P(processed + step) * RAY";
    require pStep * pStep < (pTwoSteps + 1) * RAY, "P(step) * P(step) = P(2 * step) * RAY";
    require pProcessed <= pElapsed, "More seconds never give less growth";
    require processed + step <= elapsed => pProcessedPlusStep <= pElapsed, "More seconds never give less growth";
    require 2 * step <= elapsed => pTwoSteps <= pElapsed, "More seconds never give less growth";
    require pElapsed <= MAX_GROWTH, "Part 1 of the z3 script: P(elapsed) <= e^21 * RAY";

    require RAY <= result && result <= pProcessed, "Invariant for result";
    require RAY <= base && base <= pStep, "Invariant for base";

    bool bitSet = m % 2 == 1;
    bool loopContinues = m / 2 != 0;
    mathint nextResult = stepResult(result, base, bitSet);
    mathint nextBase = stepBase(base);

    assert bitSet => result * base <= max_uint256, "result * base overflows";
    assert loopContinues => base * base <= max_uint256, "base * base overflows";
    assert RAY <= nextResult && nextResult <= (bitSet ? pProcessedPlusStep : pProcessed) && nextResult <= MAX_GROWTH, "next result left its bounds";
    assert loopContinues => RAY <= nextBase && nextBase <= pTwoSteps && nextBase <= MAX_GROWTH, "next base left its bounds";
    assert !loopContinues => nextResult <= max_uint120, "the returned growth does not fit in uint120";
}

/// Over zero elapsed time the growth factor is exactly RAY, for any rate. Unbounded: the loop does not run.
rule zeroElapsedIsRay(uint256 rate, uint40 start) {
    assert calculateCompoundedInterest(rate, start, start) == RAY(), "zero elapsed time did not give RAY";
}

/// A call that does not revert returns a value that fits in uint120. The rate is free, so the guard is tested at its limit.
/// Covers elapsed < 2^ELAPSED_BITS.
rule growthFitsUint120(uint256 rate, uint40 start, uint256 end) {
    require start <= end && end - start < 2 ^ ELAPSED_BITS(), "Bounded exponent: the loop runs at most ELAPSED_BITS times";

    assert calculateCompoundedInterest(rate, start, end) <= max_uint120, "the growth factor does not fit in uint120";
}

/// The call reverts exactly when end is before start, `rate * elapsed` overflows, or the accrual guard trips.
/// Bounded: elapsed < 2^ELAPSED_BITS when end is not before start.
rule growthRevertConditions(uint256 rate, uint40 start, uint256 end) {
    require end < start || end - start < 2 ^ ELAPSED_BITS(), "Bounded exponent";

    mathint elapsed = end - start;
    bool shouldRevert = end < start
        || rate * elapsed > max_uint256
        || (rate * elapsed) / SECONDS_PER_YEAR() > MAX_ACCRUAL_EXPONENT() * RAY();

    calculateCompoundedInterest@withrevert(rate, start, end);

    assert lastReverted <=> shouldRevert, "the revert condition does not match the code";
}

/// A call that does not revert never returns less than RAY. Covers elapsed < 512, for any rate.
rule growthAtLeastRayBelow512(uint256 rate, uint40 start, uint256 end) {
    require start <= end && end - start < 512, "This rule covers elapsed below 2^9, the band rules cover the rest";
    assert calculateCompoundedInterest(rate, start, end) >= RAY(), "the growth factor fell below RAY";
}

/// Check one band of elapsed time: first <= elapsed < 2 * first.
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

/// A call that does not revert never returns less than RAY. Covers 2^9 <= elapsed < 2^10.
rule growthAtLeastRayBand9(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 9);
}

/// A call that does not revert never returns less than RAY. Covers 2^10 <= elapsed < 2^11.
rule growthAtLeastRayBand10(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 10);
}

/// A call that does not revert never returns less than RAY. Covers 2^11 <= elapsed < 2^12.
rule growthAtLeastRayBand11(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 11);
}

/// A call that does not revert never returns less than RAY. Covers 2^12 <= elapsed < 2^13.
rule growthAtLeastRayBand12(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 12);
}

/// A call that does not revert never returns less than RAY. Covers 2^13 <= elapsed < 2^14.
rule growthAtLeastRayBand13(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 13);
}

/// A call that does not revert never returns less than RAY. Covers 2^14 <= elapsed < 2^15.
rule growthAtLeastRayBand14(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 14);
}

/// A call that does not revert never returns less than RAY. Covers 2^15 <= elapsed < 2^16.
rule growthAtLeastRayBand15(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 15);
}

/// A call that does not revert never returns less than RAY. Covers 2^16 <= elapsed < 2^17.
rule growthAtLeastRayBand16(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 16);
}

/// A call that does not revert never returns less than RAY. Covers 2^17 <= elapsed < 2^18.
rule growthAtLeastRayBand17(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 17);
}

/// A call that does not revert never returns less than RAY. Covers 2^18 <= elapsed < 2^19.
rule growthAtLeastRayBand18(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 18);
}

/// A call that does not revert never returns less than RAY. Covers 2^19 <= elapsed < 2^20.
rule growthAtLeastRayBand19(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 19);
}

/// A call that does not revert never returns less than RAY. Covers 2^20 <= elapsed < 2^21.
rule growthAtLeastRayBand20(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 20);
}

/// A call that does not revert never returns less than RAY. Covers 2^21 <= elapsed < 2^22.
rule growthAtLeastRayBand21(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 21);
}

/// A call that does not revert never returns less than RAY. Covers 2^22 <= elapsed < 2^23.
rule growthAtLeastRayBand22(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 22);
}

/// A call that does not revert never returns less than RAY. Covers 2^23 <= elapsed < 2^24.
rule growthAtLeastRayBand23(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 23);
}

/// A call that does not revert never returns less than RAY. Covers 2^24 <= elapsed < 2^25.
rule growthAtLeastRayBand24(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 24);
}

/// A call that does not revert never returns less than RAY. Covers 2^25 <= elapsed < 2^26.
rule growthAtLeastRayBand25(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 25);
}

/// A call that does not revert never returns less than RAY. Covers 2^26 <= elapsed < 2^27.
rule growthAtLeastRayBand26(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 26);
}

/// A call that does not revert never returns less than RAY. Covers 2^27 <= elapsed < 2^28.
rule growthAtLeastRayBand27(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 27);
}

/// A call that does not revert never returns less than RAY. Covers 2^28 <= elapsed < 2^29.
rule growthAtLeastRayBand28(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 28);
}

/// A call that does not revert never returns less than RAY. Covers 2^29 <= elapsed < 2^30.
rule growthAtLeastRayBand29(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 29);
}

/// A call that does not revert never returns less than RAY. Covers 2^30 <= elapsed < 2^31.
rule growthAtLeastRayBand30(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 30);
}

/// A call that does not revert never returns less than RAY. Covers 2^31 <= elapsed < 2^32.
rule growthAtLeastRayBand31(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 31);
}

/// A call that does not revert never returns less than RAY. Covers 2^32 <= elapsed < 2^33.
rule growthAtLeastRayBand32(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 32);
}

/// A call that does not revert never returns less than RAY. Covers 2^33 <= elapsed < 2^34.
rule growthAtLeastRayBand33(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 33);
}

/// A call that does not revert never returns less than RAY. Covers 2^34 <= elapsed < 2^35.
rule growthAtLeastRayBand34(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 34);
}

/// A call that does not revert never returns less than RAY. Covers 2^35 <= elapsed < 2^36.
rule growthAtLeastRayBand35(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 35);
}

/// A call that does not revert never returns less than RAY. Covers 2^36 <= elapsed < 2^37.
rule growthAtLeastRayBand36(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 36);
}

/// A call that does not revert never returns less than RAY. Covers 2^37 <= elapsed < 2^38.
rule growthAtLeastRayBand37(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 37);
}

/// A call that does not revert never returns less than RAY. Covers 2^38 <= elapsed < 2^39.
rule growthAtLeastRayBand38(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 38);
}

/// A call that does not revert never returns less than RAY. Covers 2^39 <= elapsed < 2^40.
rule growthAtLeastRayBand39(uint256 rate, uint40 start, uint256 end) {
    assertGrowthFloorInBand(rate, start, end, 2 ^ 39);
}
