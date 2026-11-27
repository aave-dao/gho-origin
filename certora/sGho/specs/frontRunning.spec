/*
 * sGho yield index properties.
 *
 * `_accrueYieldIndex` is replaced by an uninterpreted function of its four arguments. The real
 * function is pure, so every property proved for an arbitrary function also holds for it. The
 * prover never sees the exponentiation loop. The summary does not revert, so the rules also cover
 * paths on which the real function would revert.
 */

methods {
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);
}

persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;

/// Every state-changing call except rate management, initialization and pausing. `pause` and
/// `unpause` make the rule vacuous: every victim call reverts while paused.
definition isUserAction(method f) returns bool =
    !f.isView
    && f.selector != sig:setTargetRate(uint16,uint40).selector
    && f.selector != sig:cancelPendingTargetRate().selector
    && f.selector != sig:pause().selector
    && f.selector != sig:unpause().selector
    && f.selector != sig:initialize(address,uint40,address,uint120,uint40,uint16).selector;

/// The victim's ERC-4626 call, chosen by `op`: deposit, mint, withdraw or redeem. The return value
/// is what ERC-4626 defines: shares for deposit and withdraw, assets for mint and redeem.
function victimAction(env e, uint8 op, uint256 amount, address receiver, address owner) returns uint256 {
    if (op == 0) return deposit(e, amount, receiver);
    if (op == 1) return mint(e, amount, receiver);
    if (op == 2) return withdraw(e, amount, receiver, owner);
    return redeem(e, amount, receiver, owner);
}

/*
 * No front-running: a victim's deposit, mint, withdraw or redeem returns the same amount whether or
 * not someone else acted first.
 *
 * World A: the victim calls at tV from the initial state.
 * World B: from the same state, someone calls `f` at tA <= tV, then the victim makes the same call.
 *
 * Only paths where the victim's call succeeds in both worlds are compared. An attacker can still
 * make the victim's call revert, for example by filling the supply cap; that is not checked here.
 */
rule noFrontRunning(method f) filtered { f -> isUserAction(f) } {
    env eA; env eV; calldataarg args;
    uint8 op; uint256 amount; address receiver; address owner;
    require eV.block.timestamp >= eA.block.timestamp, "the attacker acts first";

    storage init = lastStorage;

    uint256 alone = victimAction(eV, op, amount, receiver, owner);

    f(eA, args) at init;
    uint256 frontRun = victimAction(eV, op, amount, receiver, owner);

    assert frontRun == alone, "another user's action changed the victim's amount";
}
