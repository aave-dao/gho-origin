// Index is monotonic in time, and no call except initialize changes it at a fixed timestamp.

methods {
    // Replace only the exponentiation loop. The rest of accrual runs as written.
    function sGho._calculateCompoundedInterest(uint256 rate, uint40 start, uint256 end)
        internal returns (uint256) => growth(rate, start, end);
}

// tests/misc/z3/sgho_compound_per_second.py checks that every successful growth result fits in uint120.
persistent ghost growth(uint256, uint40, uint256) returns uint120 {
    // The growth factor is at least RAY.
    // tests/misc/z3/sgho_compound_per_second.py proves it: every iteration keeps `result` and `base` at least RAY.
    axiom forall uint256 r. forall uint40 s. forall uint256 t. growth(r, s, t) >= 10 ^ 27;
    // Over zero elapsed time the growth factor is exactly RAY: the code returns RAY before the loop.
    axiom forall uint256 r. forall uint40 s. forall uint256 t. t == s => growth(r, s, t) == 10 ^ 27;
    // From the same start, a later end never gives a smaller growth factor.
    // Assumed. roundedProductKeepsOrder below proves the rounding step this relies on.
    // The argument over the bits of the two durations is not machine-checked.
    axiom forall uint256 r. forall uint40 s. forall uint256 t1. forall uint256 t2.
        t1 <= t2 => growth(r, s, t1) <= growth(r, s, t2);
}

// Lemma : the loop only ever computes `(x * base) / RAY`, rounded down. Multiplying a smaller value by the
// same base never gives a larger rounded product. With `y == base` this is the step behind the
// second axiom: a running product that is at most `base` stays at most the next base, `(base * base) / RAY`.
rule roundedProductKeepsOrder(mathint x, mathint y, mathint base) {
    require 0 <= x && x <= y && base >= 0, "the loop's values are never negative";

    assert (x * base) / 10 ^ 27 <= (y * base) / 10 ^ 27, "a smaller factor gave a larger rounded product";
}

/// For a fixed state, a later read of the yield index never returns less, including across a scheduled rate change.
rule indexMonotoneInTime(env e1, env e2) {
    require e1.block.timestamp <= e2.block.timestamp, "the second read is not before the first";

    uint256 indexEarly = currentYieldIndex(e1);
    uint256 indexLate = currentYieldIndex(e2);

    assert indexEarly <= indexLate, "the yield index decreased as time passed";
}

/// At a fixed timestamp, no call except initialize changes the yield index, including a rate change.
/// With indexMonotoneInTime, the index never falls across any sequence of calls.
rule indexUnchangedAcrossCalls(method f, env e, calldataarg args)
filtered {
    f -> !f.isView && !f.isPure && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector
} {

    uint256 before = currentYieldIndex(e);

    f(e, args);

    assert currentYieldIndex(e) == before, "a call moved the yield index";
}


