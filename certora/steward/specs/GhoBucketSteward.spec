// A bucket capacity update respects the delay, maximum change and range set for the facilitator, and is recorded.
// Each entrypoint other than role management reverts for a sender without its role.
// The council cannot update while the steward is paused.
// Only the council update moves the timestamp, and only the admin setter moves the config.
// A stored config never has its minimum value above its maximum value.

import "shared/stewardBase.spec";

methods {
    function getFacilitatorBucketCapacityConfig(address) external returns (IGhoBucketSteward.FacilitatorBucketCapacityConfig) envfree;
    function getFacilitatorBucketCapacityLastUpdated(address) external returns (uint40) envfree;

    function _.getFacilitatorBucket(address facilitator) external =>
        getBucket(facilitator) expect (uint256, uint256);
    function _.setFacilitatorBucketCapacity(address facilitator, uint128 newCapacity) external =>
        setBucketCapacity(facilitator, newCapacity) expect void;
}

persistent ghost mapping(address => uint256) bucketCapacity;

function getBucket(address facilitator) returns (uint256, uint256) {
    uint256 bucketLevel;
    return (bucketCapacity[facilitator], bucketLevel);
}

function setBucketCapacity(address facilitator, uint128 newCapacity) {
    bucketCapacity[facilitator] = newCapacity;
}

// Any entrypoint not listed here falls back to the admin role, so a new one with another role fails the rule.
function roleFor(method f) returns bytes32 {
    if (f.selector == sig:updateFacilitatorBucketCapacity(address,uint128).selector) {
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

/// The council cannot update a bucket capacity while the steward is paused.
rule pauseBlocksUpdates(env e, calldataarg args) {
    bool pausedBefore = paused();

    updateFacilitatorBucketCapacity@withrevert(e, args);

    assert pausedBefore => lastReverted, "a bucket capacity was updated while paused";
}

/// A bucket capacity update respects the config of the facilitator, never starts from zero, and is recorded.
rule bucketCapacityUpdateRespectsLimits(env e, address facilitator, uint128 newCapacity) {
    IGhoBucketSteward.FacilitatorBucketCapacityConfig config = getFacilitatorBucketCapacityConfig(facilitator);
    uint40 lastUpdatedBefore = getFacilitatorBucketCapacityLastUpdated(facilitator);
    uint256 capacityBefore = bucketCapacity[facilitator];

    updateFacilitatorBucketCapacity(e, facilitator, newCapacity);

    assert capacityBefore != 0, "a capacity of zero was updated";
    assert newCapacity != capacityBefore, "an update without a change succeeded";
    assert respectsDelay(e, lastUpdatedBefore, config.minDelay), "the delay has not elapsed";
    assert respectsRelativeLimits(config.bucketCapacity, capacityBefore, newCapacity), "the update is outside the limits";
    assert bucketCapacity[facilitator] == newCapacity, "the new capacity was not set";
    assert getFacilitatorBucketCapacityLastUpdated(facilitator) == require_uint40(e.block.timestamp), "the update was not recorded";
}

/// A bucket capacity update leaves the other facilitators unchanged.
rule bucketCapacityUpdateIsIsolated(env e, address facilitator, address other, uint128 newCapacity) {
    uint256 capacityBefore = bucketCapacity[other];
    uint40 lastUpdatedBefore = getFacilitatorBucketCapacityLastUpdated(other);

    updateFacilitatorBucketCapacity(e, facilitator, newCapacity);

    assert other != facilitator => bucketCapacity[other] == capacityBefore, "another capacity changed";
    assert other != facilitator => getFacilitatorBucketCapacityLastUpdated(other) == lastUpdatedBefore, "another timestamp changed";
}

/// Only the council update moves the timestamp of a facilitator.
rule lastUpdatedChangesOnlyByUpdate(method f, env e, calldataarg args, address facilitator) filtered { f -> !f.isView } {
    uint40 lastUpdatedBefore = getFacilitatorBucketCapacityLastUpdated(facilitator);

    f(e, args);

    assert getFacilitatorBucketCapacityLastUpdated(facilitator) != lastUpdatedBefore
        => f.selector == sig:updateFacilitatorBucketCapacity(address,uint128).selector, "another function moved the timestamp";
}

/// Only the admin setter moves the config of a facilitator.
rule configChangesOnlyBySetter(method f, env e, calldataarg args, address facilitator) filtered { f -> !f.isView } {
    IGhoBucketSteward.FacilitatorBucketCapacityConfig configBefore = getFacilitatorBucketCapacityConfig(facilitator);

    f(e, args);

    IGhoBucketSteward.FacilitatorBucketCapacityConfig configAfter = getFacilitatorBucketCapacityConfig(facilitator);
    assert configBefore.minDelay != configAfter.minDelay
        || !isSameRelativeLimits(configBefore.bucketCapacity, configAfter.bucketCapacity)
        => f.selector == sig:setFacilitatorBucketCapacityConfig(address,IGhoBucketSteward.FacilitatorBucketCapacityConfig).selector, "another function moved the config";
}

/// The minimum value of a config is never above its maximum value.
invariant configIsValid(address facilitator)
    getFacilitatorBucketCapacityConfig(facilitator).bucketCapacity.minValue <= getFacilitatorBucketCapacityConfig(facilitator).bucketCapacity.maxValue;

/// Every function has a path that does not revert.
rule sanity(method f, env e, calldataarg args) {
    f(e, args);
    satisfy true;
}
