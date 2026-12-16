// Index is monotonic in time, and no call except initialize changes it at a fixed timestamp.
// Once the vault is at SGHO_REVISION, initialize reverts, and no call lowers the initialized version.

methods {
    function initializedVersion() external returns (uint64) envfree;
    function SGHO_REVISION() external returns (uint64) envfree;
    
    // Model the whole _calculateCompoundedInterest helper with a growth factor that
    // always returns. This omits the helper's revert paths. The outer accrual code still runs.
    function sGho._calculateCompoundedInterest(uint256 rate, uint40 start, uint256 end)
        internal returns (uint256) => growth(rate, start, end);
}

// The result fits in uint120: compoundedInterest.spec : growthFitsUint120 below 2^4 elapsed, loopIterationStaysBounded
// above, with Part 1 of tests/misc/z3/sgho_compound_per_second.py for the e^21 bound. The induction over more
// iterations is not verified.
persistent ghost growth(uint256, uint40, uint256) returns uint120 {
    // At least RAY: compoundedInterestFloor.spec : growthAtLeastRay rules, for every elapsed below 2^40.
    axiom forall uint256 r. forall uint40 s. forall uint256 t. growth(r, s, t) >= 10 ^ 27;
    // Exactly RAY over zero elapsed time: compoundedInterest.spec : zeroElapsedIsRay.
    axiom forall uint256 r. forall uint40 s. forall uint256 t. t == s => growth(r, s, t) == 10 ^ 27;
    // A later end never gives less: compoundedInterest.spec : growthMonotoneInTime below 2^4 elapsed, loopIterationKeepsOrder
    // above, with loopIterationStaysBounded for the absence of overflow. loopMatchesModel checks the iteration that both
    // lemmas use against the contract loop below 2^4 elapsed. The induction over more iterations is not verified.
    axiom forall uint256 r. forall uint40 s. forall uint256 t1. forall uint256 t2.
        t1 <= t2 => growth(r, s, t1) <= growth(r, s, t2);
}

/// For a fixed state, a later read of the yield index never returns less, including across a scheduled rate change.
rule indexMonotoneInTime(env e1, env e2) {
    require e1.block.timestamp <= e2.block.timestamp, "Second read is not before the first";

    uint256 indexEarly = currentYieldIndex(e1);
    uint256 indexLate = currentYieldIndex(e2);

    assert indexEarly <= indexLate, "the yield index decreased as time passed";
}

/// At a fixed timestamp, no call except initialize changes the yield index, including a rate change.
/// With indexMonotoneInTime, initializeRevertsOnceInitialized and initializedVersionNeverDecreases,
/// the index never falls across any sequence of calls once the vault is at SGHO_REVISION.
rule indexUnchangedAcrossCalls(method f, env e, calldataarg args)
filtered {
    f -> !f.isView && !f.isPure && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector
} {

    uint256 before = currentYieldIndex(e);

    f(e, args);

    assert currentYieldIndex(e) == before, "a call moved the yield index";
}

/// Once the vault is at SGHO_REVISION, initialize always reverts.
rule initializeRevertsOnceInitialized(env e, address gho, uint40 cap, address owner, uint120 index, uint40 lastUpdate, uint16 rate) 
{
    uint64 versionBefore = initializedVersion();
    initialize@withrevert(e, gho, cap, owner, index, lastUpdate, rate);
    bool reverted = lastReverted;

    assert versionBefore >= SGHO_REVISION() => reverted, "initialize ran on an initialized vault";
}

/// No call lowers the initialized version, so an initialized vault stays initialized.
rule initializedVersionNeverDecreases(method f, env e, calldataarg args)
    filtered { f -> !f.isView && !f.isPure } 
{
    uint64 before = initializedVersion();
    f(e, args);
    assert initializedVersion() >= before, "a call lowered the initialized version";
}

