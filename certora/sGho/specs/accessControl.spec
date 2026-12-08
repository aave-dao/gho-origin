// Default deny: a call that is not permissionless succeeds only for a holder of its listed role.
// No call changes the pause state, the supply cap, the rate in force, the scheduled rate or a role without the matching role.
// Every role's admin is DEFAULT_ADMIN_ROLE.
// initialize is excluded: it runs once, and indexMonotone.spec : initializeRevertsOnceInitialized covers it.

methods {
    function hasRole(bytes32, address) external returns (bool) envfree;
    function getRoleAdmin(bytes32) external returns (bytes32) envfree;
    function paused() external returns (bool) envfree;
    function supplyCap() external returns (uint256) envfree;
    function PAUSE_GUARDIAN_ROLE() external returns (bytes32) envfree;
    function YIELD_MANAGER_ROLE() external returns (bytes32) envfree;
    function RATE_CANCELLER_ROLE() external returns (bytes32) envfree;
    function TOKEN_RESCUER_ROLE() external returns (bytes32) envfree;
    function DEFAULT_ADMIN_ROLE() external returns (bytes32) envfree;

    // Give identical accrual inputs the same index, so a read before and after a call compares like with like.
    function sGho._accrueYieldIndex(uint120 index, uint16 rate, uint40 fromTimestamp, uint256 toTimestamp)
        internal returns (uint120) => accrueG(index, rate, fromTimestamp, toTimestamp);

    // Unresolved external calls are modeled without callbacks into sGho.
    // The access-control assertions use the top-level sender's roles before the call.
    unresolved external in _._ => DISPATCH [] default HAVOC_ECF;
}

persistent ghost accrueG(uint120, uint16, uint40, uint256) returns uint120;

definition isInitialize(method f) returns bool =
    f.selector == sig:initialize(address,uint40,address,uint120,uint40,uint16).selector;

/// Calls that any sender may make. Every other state-changing call must be gated by a known role.
definition isPermissionless(method f) returns bool =
    f.selector == sig:deposit(uint256,address).selector
    || f.selector == sig:mint(uint256,address).selector
    || f.selector == sig:withdraw(uint256,address,address).selector
    || f.selector == sig:redeem(uint256,address,address).selector
    || f.selector == sig:depositWithPermit(uint256,address,uint256,IsGho.SignatureParams).selector
    || f.selector == sig:transfer(address,uint256).selector
    || f.selector == sig:transferFrom(address,address,uint256).selector
    || f.selector == sig:approve(address,uint256).selector
    || f.selector == sig:permit(address,address,uint256,uint256,uint8,bytes32,bytes32).selector
    || f.selector == sig:renounceRole(bytes32,address).selector;

/// Return whether the sender holds the role that gates f. An unlisted function has no role, so no sender holds it.
function holdsRequiredRole(method f, address sender) returns bool {
    if (f.selector == sig:pause().selector || f.selector == sig:unpause().selector) {
        return hasRole(PAUSE_GUARDIAN_ROLE(), sender);
    }
    if (f.selector == sig:setTargetRate(uint16,uint40).selector || f.selector == sig:setSupplyCap(uint256).selector) {
        return hasRole(YIELD_MANAGER_ROLE(), sender);
    }
    if (f.selector == sig:cancelPendingTargetRate().selector) {
        return hasRole(RATE_CANCELLER_ROLE(), sender);
    }
    if (f.selector == sig:emergencyTokenTransfer(address,address,uint256).selector
        || f.selector == sig:emergencyEtherTransfer(address,uint256).selector) {
        return hasRole(TOKEN_RESCUER_ROLE(), sender);
    }
    if (f.selector == sig:grantRole(bytes32,address).selector || f.selector == sig:revokeRole(bytes32,address).selector) {
        return hasRole(DEFAULT_ADMIN_ROLE(), sender);
    }
    return false;
}

// A role's admin is the DEFAULT_ADMIN_ROLE.
invariant roleAdminIsDefault(bytes32 role) 
    getRoleAdmin(role) == DEFAULT_ADMIN_ROLE();

/// Default deny: a call that is not permissionless succeeds only if the sender held the exact role listed for it.
/// A new function, or a function moved to another role, fails here until it is listed in holdsRequiredRole.
rule restrictedCallNeedsRole(method f, env e, calldataarg args, bytes32 role, address account)
    filtered { f -> !f.isView && !f.isPure && !isInitialize(f) && !isPermissionless(f) }
{
    bool authorized = holdsRequiredRole(f, e.msg.sender);

    // Call grantRole and revokeRole with named arguments so the invariant applies to the role they check.
    if (f.selector == sig:grantRole(bytes32,address).selector) {
        requireInvariant roleAdminIsDefault(role);
        grantRole(e, role, account);
    } else if (f.selector == sig:revokeRole(bytes32,address).selector) {
        requireInvariant roleAdminIsDefault(role);
        revokeRole(e, role, account);
    } else {
        f(e, args);
    }

    assert authorized, "a restricted call succeeded for a sender without its listed role";
}

/// No call changes the pause state, the supply cap, the rate in force or the scheduled rate
/// unless the sender holds the role that controls it.
rule privilegedStateNeedsRole(method f, env e, calldataarg args)
    filtered { f -> !f.isView && !f.isPure && !isInitialize(f) } 
{
    bool guardian = hasRole(PAUSE_GUARDIAN_ROLE(), e.msg.sender);
    bool manager = hasRole(YIELD_MANAGER_ROLE(), e.msg.sender);
    bool canceller = hasRole(RATE_CANCELLER_ROLE(), e.msg.sender);

    bool pausedBefore = paused();
    uint256 capBefore = supplyCap();
    // Read the checkpoint as the views resolve it, so applying a due update does not count as a change.
    uint16 rateBefore = targetRate(e);
    uint256 startBefore = lastUpdate(e);
    uint256 indexBefore = yieldIndex(e);
    uint16 pendingRateBefore; uint40 pendingAtBefore;
    pendingRateBefore, pendingAtBefore = pendingTargetRate(e);

    f(e, args);

    uint16 pendingRateAfter; uint40 pendingAtAfter;
    pendingRateAfter, pendingAtAfter = pendingTargetRate(e);

    assert paused() != pausedBefore => guardian, "the pause state changed without PAUSE_GUARDIAN_ROLE";
    assert supplyCap() != capBefore => manager, "the supply cap changed without YIELD_MANAGER_ROLE";
    assert (targetRate(e) != rateBefore || lastUpdate(e) != startBefore || yieldIndex(e) != indexBefore) => manager, "the rate in force changed without YIELD_MANAGER_ROLE";
    assert (pendingRateAfter != pendingRateBefore || pendingAtAfter != pendingAtBefore) => manager || canceller, "the scheduled rate changed without YIELD_MANAGER_ROLE or RATE_CANCELLER_ROLE";
}

/// A role is granted only by a holder of its admin role, and removed only by that admin or by the holder itself.
rule roleChangeNeedsAdmin(method f, env e, calldataarg args, bytes32 role, address account)
    filtered { f -> !f.isView && !f.isPure && !isInitialize(f) } 
{
    bool hadRole = hasRole(role, account);
    bool admin = hasRole(getRoleAdmin(role), e.msg.sender);

    f(e, args);

    bool hasRoleAfter = hasRole(role, account);

    assert !hadRole && hasRoleAfter => admin, "a role was granted by a sender without its admin role";
    assert hadRole && !hasRoleAfter => admin || e.msg.sender == account, "a role was removed by a sender that is neither its admin nor the holder";
}