// Rules for sGho._calculateCompoundedInterest, the per-second compounding loop.
//
// The loop computes (RAY + rate / SECONDS_PER_YEAR) ^ elapsed by repeated squaring. It reads elapsed one bit at a time,
// multiplies the result by base when the bit is set, then squares base. The prover unrolls the loop only ELAPSED_BITS
// times, so the rules come in two parts.
//
// Part 1 runs the contract, for elapsed below 2^ELAPSED_BITS:
// - Zero elapsed returns exactly RAY, for any rate.
// - The result fits in uint120.
// - The call reverts exactly when end is before start, rate * elapsed overflows, or the accrual guard trips.
// - A later end never gives a smaller result.
// - The loop returns exactly what modelGrowth, a CVL copy of the loop, returns.
//
// Part 2 checks one iteration of that copy, for any elapsed:
// - One iteration keeps two runs ordered by elapsed.
// - One iteration keeps both products below 2^256 and the result below uint120. This is Part 2 of
//   tests/misc/z3/sgho_compound_per_second.py, which also proves the growth cap this rule assumes.
// These are inductive steps only. The induction over more iterations, and its link to the contract above
// 2^ELAPSED_BITS, is not verified.
//
// compoundedInterestFloor.spec checks that the result is never below RAY, for every elapsed below 2^40.

import "shared/compoundedInterest_definitions.spec";

// Bits of elapsed time the prover unrolls. Keep equal to loop_iter in compoundedInterest.conf.
definition ELAPSED_BITS() returns mathint = 4;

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

// Part 1: the contract, for elapsed below 2^ELAPSED_BITS.

/// Over zero elapsed time the growth factor is exactly RAY, for any rate. Unbounded: the loop does not run.
rule zeroElapsedIsRay(uint256 rate, uint40 start) {
    assert calculateCompoundedInterest(rate, start, start) == RAY(), "zero elapsed time did not give RAY";
}

/// A call that does not revert returns a value that fits in uint120. The rate is free, so the guard is tested at its limit.
rule growthFitsUint120(uint256 rate, uint40 start, uint256 end) {
    require start <= end && end - start < 2 ^ ELAPSED_BITS(), "Bounded exponent: the loop runs at most ELAPSED_BITS times";

    assert calculateCompoundedInterest(rate, start, end) <= max_uint120, "the growth factor does not fit in uint120";
}

/// The call reverts exactly when end is before start, `rate * elapsed` overflows, or the accrual guard trips.
rule growthRevertConditions(uint256 rate, uint40 start, uint256 end) {
    require end < start || end - start < 2 ^ ELAPSED_BITS(), "Bounded exponent";

    mathint elapsed = end - start;
    bool shouldRevert = end < start
        || rate * elapsed > max_uint256
        || (rate * elapsed) / SECONDS_PER_YEAR() > MAX_ACCRUAL_EXPONENT() * RAY();

    calculateCompoundedInterest@withrevert(rate, start, end);

    assert lastReverted <=> shouldRevert, "the revert condition does not match the code";
}

/// From the same start, a later end never gives a smaller growth factor.
rule growthMonotoneInTime(uint256 rate, uint40 start, uint256 end1, uint256 end2) {
    require start <= end1 && end1 <= end2, "First end is between the start and the second end";
    require end2 - start < 2 ^ ELAPSED_BITS(), "Bounded exponent: the loop runs at most ELAPSED_BITS times";

    uint256 early = calculateCompoundedInterest(rate, start, end1);
    uint256 late = calculateCompoundedInterest(rate, start, end2);

    assert early <= late, "a later end gave a smaller growth factor";
}

/// A call that does not revert returns exactly what the model returns, so the model's iteration is the contract's.
/// A change to the loop body fails here. Elapsed below 2^ELAPSED_BITS runs every line of the loop.
rule loopMatchesModel(uint256 rate, uint40 start, uint256 end) {
    require start <= end && end - start < 2 ^ ELAPSED_BITS(), "Bounded exponent: the loop runs at most ELAPSED_BITS times";

    assert calculateCompoundedInterest(rate, start, end) == modelGrowth(rate, end - start), "the loop and its model disagree";
}

// Part 2: one iteration of the model, for any elapsed.

/// One iteration keeps `RAY <= result <= base`, and the run with fewer processed seconds never gets the larger result.
/// This is the inductive step of growthMonotoneInTime. loopMatchesModel ties it to the contract loop for elapsed below
/// 2^ELAPSED_BITS. Above that, the start state, the early return and the absence of overflow are not verified.
rule loopIterationKeepsOrder(mathint result1, mathint processed1, bool bit1, mathint result2, mathint processed2, bool bit2, mathint base, mathint step) 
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

/// One iteration that starts within `RAY <= result <= P(processed)` and `RAY <= base <= P(step)` keeps both products
/// below 2^256, ends within the bounds, and returns a value that fits in uint120.
/// P(t) = (RAY + rate / SECONDS_PER_YEAR) ^ t, in RAY and not rounded, is not computable in CVL, so each p* below is
/// floor(P(t)), constrained only by facts true for any rate. The z3 script proves P(elapsed) <= MAX_GROWTH.
/// loopMatchesModel ties this iteration to the contract loop for elapsed below 2^ELAPSED_BITS. Above that, the start
/// state and the link to the contract loop are not verified.
rule loopIterationStaysBounded(mathint result, mathint base, mathint processed, mathint step, mathint m, mathint pProcessed, mathint pStep, mathint pProcessedPlusStep, mathint pTwoSteps, mathint pElapsed)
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
