// Shared by GhoBucketSteward.spec, GhoCcipSteward.spec, GhoGsmSteward.spec and sGhoSteward.spec.

methods {
    function hasRole(bytes32, address) external returns (bool) envfree;
    function paused() external returns (bool) envfree;
    function DEFAULT_ADMIN_ROLE() external returns (bytes32) envfree;
    function RISK_COUNCIL_ROLE() external returns (bytes32) envfree;
    function PAUSE_GUARDIAN_ROLE() external returns (bytes32) envfree;
}

// PercentageMath.PERCENTAGE_FACTOR, the scale of maxPercentChange.
definition PERCENTAGE_FACTOR() returns mathint = 10 ^ 4;

definition isRoleManagement(method f) returns bool =
    f.selector == sig:grantRole(bytes32,address).selector
    || f.selector == sig:revokeRole(bytes32,address).selector
    || f.selector == sig:renounceRole(bytes32,address).selector;

definition isPauseManagement(method f) returns bool =
    f.selector == sig:pause().selector
    || f.selector == sig:unpause().selector;

definition absDiff(mathint a, mathint b) returns mathint = a > b ? a - b : b - a;

/// Whether a minimum delay is set and has elapsed since the last update.
function respectsDelay(env e, uint40 lastUpdated, uint40 minDelay) returns bool {
    return minDelay != 0 && e.block.timestamp - lastUpdated >= minDelay;
}

/// Whether an update respects the maximum change up or down, and the range of relative limits.
function respectsRelativeLimits(
    ParamLimits.RelativeLimits limits,
    mathint currentValue,
    mathint newValue
) returns bool {
    return absDiff(newValue, currentValue) * PERCENTAGE_FACTOR() <= currentValue * limits.maxPercentChange
        && newValue >= limits.minValue
        && newValue <= limits.maxValue;
}

/// Whether an update respects the maximum change up or down, and the range of absolute limits.
function respectsAbsoluteLimits(
    ParamLimits.AbsoluteLimits limits,
    mathint currentValue,
    mathint newValue
) returns bool {
    return absDiff(newValue, currentValue) <= limits.maxAbsoluteChange
        && newValue >= limits.minValue
        && newValue <= limits.maxValue;
}

function isSameRelativeLimits(
    ParamLimits.RelativeLimits a,
    ParamLimits.RelativeLimits b
) returns bool {
    return a.maxPercentChange == b.maxPercentChange
        && a.minValue == b.minValue
        && a.maxValue == b.maxValue;
}

function isSameAbsoluteLimits(
    ParamLimits.AbsoluteLimits a,
    ParamLimits.AbsoluteLimits b
) returns bool {
    return a.maxAbsoluteChange == b.maxAbsoluteChange
        && a.minValue == b.minValue
        && a.maxValue == b.maxValue;
}
