// A bridge limit update respects the delay, maximum change and range of its config, and is recorded.
// A rate limit update respects the delay, and the limits of each value that changes, enables both directions, and is recorded.
// Each entrypoint other than role management reverts for a sender without its role.
// The council cannot update while the steward is paused.
// Only the council updates move the timestamps, and only the admin setters move the configs.
// A stored config never has its minimum value above its maximum value.

import "shared/stewardBase.spec";

methods {
    function getBridgeLimitConfig() external returns (IGhoCcipSteward.BridgeLimitConfig) envfree;
    function getBridgeLimitLastUpdated() external returns (uint40) envfree;
    function getRateLimitConfig(uint64) external returns (IGhoCcipSteward.RateLimitConfig) envfree;
    function getRateLimitLastUpdated(uint64) external returns (uint40) envfree;

    function _.getBridgeLimit() external => bridgeLimit expect uint256;
    function _.setBridgeLimit(uint256 newBridgeLimit) external => setBridgeLimit(newBridgeLimit) expect void;

    function _.getCurrentOutboundRateLimiterState(uint64 chain) external =>
        getOutbound(chain) expect RateLimiter.TokenBucket;
    function _.getCurrentInboundRateLimiterState(uint64 chain) external =>
        getInbound(chain) expect RateLimiter.TokenBucket;
    function _.setChainRateLimiterConfig(
        uint64 chain,
        RateLimiter.Config outbound,
        RateLimiter.Config inbound
    ) external => setRateLimits(chain, outbound, inbound) expect void;
}

persistent ghost uint256 bridgeLimit;

persistent ghost mapping(uint64 => bool) outboundEnabled;
persistent ghost mapping(uint64 => uint128) outboundCapacity;
persistent ghost mapping(uint64 => uint128) outboundRate;
persistent ghost mapping(uint64 => bool) inboundEnabled;
persistent ghost mapping(uint64 => uint128) inboundCapacity;
persistent ghost mapping(uint64 => uint128) inboundRate;

function setBridgeLimit(uint256 newBridgeLimit) {
    bridgeLimit = newBridgeLimit;
}

function getOutbound(uint64 chain) returns RateLimiter.TokenBucket {
    RateLimiter.TokenBucket bucket;
    require bucket.isEnabled == outboundEnabled[chain], "Read the outbound state of the lane";
    require bucket.capacity == outboundCapacity[chain], "Read the outbound capacity of the lane";
    require bucket.rate == outboundRate[chain], "Read the outbound rate of the lane";
    return bucket;
}

function getInbound(uint64 chain) returns RateLimiter.TokenBucket {
    RateLimiter.TokenBucket bucket;
    require bucket.isEnabled == inboundEnabled[chain], "Read the inbound state of the lane";
    require bucket.capacity == inboundCapacity[chain], "Read the inbound capacity of the lane";
    require bucket.rate == inboundRate[chain], "Read the inbound rate of the lane";
    return bucket;
}

function setRateLimits(uint64 chain, RateLimiter.Config outbound, RateLimiter.Config inbound) {
    outboundEnabled[chain] = outbound.isEnabled;
    outboundCapacity[chain] = outbound.capacity;
    outboundRate[chain] = outbound.rate;
    inboundEnabled[chain] = inbound.isEnabled;
    inboundCapacity[chain] = inbound.capacity;
    inboundRate[chain] = inbound.rate;
}

definition isUpdateRateLimit(method f) returns bool =
    f.selector == sig:updateRateLimit(uint64,IGhoCcipSteward.RateLimit,IGhoCcipSteward.RateLimit).selector;

// Any entrypoint not listed here falls back to the admin role, so a new one with another role fails the rule.
function roleFor(method f) returns bytes32 {
    if (f.selector == sig:updateBridgeLimit(uint256).selector || isUpdateRateLimit(f)) {
        return RISK_COUNCIL_ROLE();
    }
    if (isPauseManagement(f)) {
        return PAUSE_GUARDIAN_ROLE();
    }
    return DEFAULT_ADMIN_ROLE();
}

/// Each steward entrypoint other than role management reverts for a sender without its role.
rule onlyRoleHolderCalls(method f, env e, calldataarg args) filtered { f -> !f.isView && !isRoleManagement(f) } {
    bool authorized = hasRole(roleFor(f), e.msg.sender);

    f@withrevert(e, args);

    assert !authorized => lastReverted, "a sender without the required role called the steward";
}

/// The council cannot update a parameter while the steward is paused.
rule pauseBlocksUpdates(method f, env e, calldataarg args)
filtered { f -> f.selector == sig:updateBridgeLimit(uint256).selector || isUpdateRateLimit(f) } {
    bool pausedBefore = paused();

    f@withrevert(e, args);

    assert pausedBefore => lastReverted, "a parameter was updated while paused";
}

/// A bridge limit update respects its config, never starts from zero, and is recorded.
rule bridgeLimitUpdateRespectsLimits(env e, uint256 newBridgeLimit) {
    IGhoCcipSteward.BridgeLimitConfig config = getBridgeLimitConfig();
    uint40 lastUpdatedBefore = getBridgeLimitLastUpdated();
    uint256 bridgeLimitBefore = bridgeLimit;

    updateBridgeLimit(e, newBridgeLimit);

    assert bridgeLimitBefore != 0, "a bridge limit of zero was updated";
    assert newBridgeLimit != bridgeLimitBefore, "an update without a change succeeded";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "the delay has not elapsed";
    assert respectsRelativeLimits(config.bridgeLimit, bridgeLimitBefore, newBridgeLimit), "the update is outside the limits";
    assert bridgeLimit == newBridgeLimit, "the new bridge limit was not set";
    assert getBridgeLimitLastUpdated() == require_uint40(e.block.timestamp), "the update was not recorded";
}

/// A rate limit update respects the delay, and each capacity and rate that changes respects its limits.
rule rateLimitUpdateRespectsLimits(
    env e,
    uint64 chain,
    IGhoCcipSteward.RateLimit newOutbound,
    IGhoCcipSteward.RateLimit newInbound
) {
    IGhoCcipSteward.RateLimitConfig config = getRateLimitConfig(chain);
    uint40 lastUpdatedBefore = getRateLimitLastUpdated(chain);
    uint128 outboundCapacityBefore = outboundCapacity[chain];
    uint128 outboundRateBefore = outboundRate[chain];
    uint128 inboundCapacityBefore = inboundCapacity[chain];
    uint128 inboundRateBefore = inboundRate[chain];

    updateRateLimit(e, chain, newOutbound, newInbound);

    assert newOutbound.capacity != outboundCapacityBefore || newOutbound.rate != outboundRateBefore
        || newInbound.capacity != inboundCapacityBefore || newInbound.rate != inboundRateBefore, "an update without a change succeeded";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "the delay has not elapsed";
    assert newOutbound.capacity != outboundCapacityBefore
        => respectsAbsoluteLimits(config.capacity, outboundCapacityBefore, newOutbound.capacity), "the outbound capacity is outside the limits";
    assert newOutbound.rate != outboundRateBefore
        => respectsAbsoluteLimits(config.rate, outboundRateBefore, newOutbound.rate), "the outbound rate is outside the limits";
    assert newInbound.capacity != inboundCapacityBefore
        => respectsAbsoluteLimits(config.capacity, inboundCapacityBefore, newInbound.capacity), "the inbound capacity is outside the limits";
    assert newInbound.rate != inboundRateBefore
        => respectsAbsoluteLimits(config.rate, inboundRateBefore, newInbound.rate), "the inbound rate is outside the limits";
}

/// A rate limit update sets the requested values, enables both directions, and is recorded.
rule rateLimitUpdateIsSet(
    env e,
    uint64 chain,
    IGhoCcipSteward.RateLimit newOutbound,
    IGhoCcipSteward.RateLimit newInbound
) {
    updateRateLimit(e, chain, newOutbound, newInbound);

    assert outboundCapacity[chain] == newOutbound.capacity && outboundRate[chain] == newOutbound.rate, "the outbound limit was not set";
    assert inboundCapacity[chain] == newInbound.capacity && inboundRate[chain] == newInbound.rate, "the inbound limit was not set";
    assert outboundEnabled[chain] && inboundEnabled[chain], "a direction is not rate limited";
    assert getRateLimitLastUpdated(chain) == require_uint40(e.block.timestamp), "the update was not recorded";
}

/// Only the matching council update moves a timestamp.
rule lastUpdatedChangesOnlyByUpdate(method f, env e, calldataarg args, uint64 chain) filtered { f -> !f.isView } {
    uint40 bridgeLimitLastUpdatedBefore = getBridgeLimitLastUpdated();
    uint40 rateLimitLastUpdatedBefore = getRateLimitLastUpdated(chain);

    f(e, args);

    assert getBridgeLimitLastUpdated() != bridgeLimitLastUpdatedBefore
        => f.selector == sig:updateBridgeLimit(uint256).selector, "another function moved the bridge limit timestamp";
    assert getRateLimitLastUpdated(chain) != rateLimitLastUpdatedBefore
        => isUpdateRateLimit(f), "another function moved the rate limit timestamp";
}

/// Only the matching admin setter moves a config.
rule configChangesOnlyBySetter(method f, env e, calldataarg args, uint64 chain) filtered { f -> !f.isView } {
    IGhoCcipSteward.BridgeLimitConfig bridgeLimitConfigBefore = getBridgeLimitConfig();
    IGhoCcipSteward.RateLimitConfig rateLimitConfigBefore = getRateLimitConfig(chain);

    f(e, args);

    IGhoCcipSteward.BridgeLimitConfig bridgeLimitConfigAfter = getBridgeLimitConfig();
    IGhoCcipSteward.RateLimitConfig rateLimitConfigAfter = getRateLimitConfig(chain);
    assert bridgeLimitConfigBefore.minDelay != bridgeLimitConfigAfter.minDelay
        || !isSameRelativeLimits(bridgeLimitConfigBefore.bridgeLimit, bridgeLimitConfigAfter.bridgeLimit)
        => f.selector == sig:setBridgeLimitConfig(IGhoCcipSteward.BridgeLimitConfig).selector, "another function moved the bridge limit config";
    assert rateLimitConfigBefore.minDelay != rateLimitConfigAfter.minDelay
        || !isSameAbsoluteLimits(rateLimitConfigBefore.capacity, rateLimitConfigAfter.capacity)
        || !isSameAbsoluteLimits(rateLimitConfigBefore.rate, rateLimitConfigAfter.rate)
        => f.selector == sig:setRateLimitConfig(uint64,IGhoCcipSteward.RateLimitConfig).selector, "another function moved the rate limit config";
}

/// The minimum value of the bridge limit config is never above its maximum value.
invariant bridgeLimitConfigIsValid()
    getBridgeLimitConfig().bridgeLimit.minValue <= getBridgeLimitConfig().bridgeLimit.maxValue;

/// The minimum values of a rate limit config are never above their maximum values.
invariant rateLimitConfigIsValid(uint64 chain)
    getRateLimitConfig(chain).capacity.minValue <= getRateLimitConfig(chain).capacity.maxValue
    && getRateLimitConfig(chain).rate.minValue <= getRateLimitConfig(chain).rate.maxValue;

/// Every function has a path that does not revert.
rule sanity(method f, env e, calldataarg args) {
    f(e, args);
    satisfy true;
}
