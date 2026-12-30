// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Pausable} from 'openzeppelin-contracts/contracts/utils/Pausable.sol';
import {RateLimiter} from 'src/contracts/dependencies/ccip/Ccip.sol';
import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';
import {IGhoCcipSteward} from 'src/contracts/misc/interfaces/IGhoCcipSteward.sol';
import './TestGhoBase.t.sol';

contract TestGhoCcipSteward is TestGhoBase {
  uint40 internal constant MIN_DELAY = 1 days;
  uint40 internal constant BRIDGE_LIMIT_MIN_DELAY = 2 days;
  uint64 internal constant LANE_1 = 2;
  uint64 internal constant LANE_2 = 3;
  uint256 internal constant BRIDGE_LIMIT = 265_000_000 ether;
  uint128 internal constant CAPACITY = 5_000_000 ether;
  uint128 internal constant RATE = 1000 ether;
  uint128 internal constant INBOUND_CAPACITY = 4_000_000 ether;
  uint128 internal constant INBOUND_RATE = 900 ether;

  address internal ADMIN = makeAddr('ADMIN');
  address internal GUARDIAN = makeAddr('GUARDIAN');

  bytes32 internal RISK_COUNCIL_ROLE;

  function setUp() public {
    GHO_CCIP_STEWARD = GhoCcipSteward(
      _deployGhoCcipSteward({
        admin: ADMIN,
        guardian: GUARDIAN,
        riskCouncil: RISK_COUNCIL,
        ghoTokenPool: address(GHO_TOKEN_POOL)
      })
    );
    RISK_COUNCIL_ROLE = GHO_CCIP_STEWARD.RISK_COUNCIL_ROLE();

    _setLane(LANE_1, true, true);
    _setLane(LANE_2, true, true);
    vm.startPrank(GHO_TOKEN_POOL.owner());
    GHO_TOKEN_POOL.setBridgeLimit(BRIDGE_LIMIT);
    GHO_TOKEN_POOL.setRateLimitAdmin(address(GHO_CCIP_STEWARD));
    GHO_TOKEN_POOL.setBridgeLimitAdmin(address(GHO_CCIP_STEWARD));
    vm.stopPrank();

    _setBridgeLimitConfig(_bridgeLimitConfig());
    _setRateLimitConfig(LANE_1, _rateLimitConfig());
    _setRateLimitConfig(LANE_2, _rateLimitConfig());
    vm.warp(BRIDGE_LIMIT_MIN_DELAY);
  }

  function testConstructor() public view {
    bytes32 guardianRole = GHO_CCIP_STEWARD.PAUSE_GUARDIAN_ROLE();
    assertTrue(GHO_CCIP_STEWARD.hasRole(DEFAULT_ADMIN_ROLE, ADMIN));
    assertTrue(GHO_CCIP_STEWARD.hasRole(guardianRole, ADMIN));
    assertTrue(GHO_CCIP_STEWARD.hasRole(guardianRole, GUARDIAN));
    assertTrue(GHO_CCIP_STEWARD.hasRole(RISK_COUNCIL_ROLE, RISK_COUNCIL));
    assertFalse(GHO_CCIP_STEWARD.hasRole(DEFAULT_ADMIN_ROLE, GUARDIAN));
    assertFalse(GHO_CCIP_STEWARD.hasRole(guardianRole, RISK_COUNCIL));
    assertEq(GHO_CCIP_STEWARD.GHO_TOKEN_POOL(), address(GHO_TOKEN_POOL));
  }

  function testRevertConstructorZeroAddress() public {
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoCcipSteward(ADMIN, GUARDIAN, address(0), address(GHO_TOKEN_POOL));
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoCcipSteward(ADMIN, GUARDIAN, RISK_COUNCIL, address(0));
  }

  function testSetBridgeLimitConfig() public {
    IGhoCcipSteward.BridgeLimitConfig memory config = _bridgeLimitConfig();
    config.bridgeLimit.maxPercentChange = 5;

    vm.expectEmit(address(GHO_CCIP_STEWARD));
    emit IGhoCcipSteward.BridgeLimitConfigUpdated(config);
    _setBridgeLimitConfig(config);

    assertEq(abi.encode(GHO_CCIP_STEWARD.getBridgeLimitConfig()), abi.encode(config));
  }

  /// @dev Each lane has its own limits
  function testSetRateLimitConfig() public {
    IGhoCcipSteward.RateLimitConfig memory config = _rateLimitConfig();
    config.capacity.maxValue = 2 * CAPACITY;

    vm.expectEmit(address(GHO_CCIP_STEWARD));
    emit IGhoCcipSteward.RateLimitConfigUpdated(LANE_1, config);
    _setRateLimitConfig(LANE_1, config);

    assertEq(abi.encode(GHO_CCIP_STEWARD.getRateLimitConfig(LANE_1)), abi.encode(config));
    assertEq(
      abi.encode(GHO_CCIP_STEWARD.getRateLimitConfig(LANE_2)),
      abi.encode(_rateLimitConfig())
    );
  }

  function testSetBridgeLimitConfigKeepsDelay() public {
    _updateBridgeLimit(BRIDGE_LIMIT + 1);
    _setBridgeLimitConfig(_bridgeLimitConfig());

    assertEq(GHO_CCIP_STEWARD.getBridgeLimitLastUpdated(), vm.getBlockTimestamp());
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateBridgeLimit(BRIDGE_LIMIT + 2);
  }

  function testSetRateLimitConfigKeepsDelay() public {
    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
    _setRateLimitConfig(LANE_1, _rateLimitConfig());

    assertEq(GHO_CCIP_STEWARD.getRateLimitLastUpdated(LANE_1), vm.getBlockTimestamp());
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateRateLimit(LANE_1, _limit(CAPACITY + 2, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  function testRevertSetConfigNotAdmin() public {
    bytes memory err = AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(
      DEFAULT_ADMIN_ROLE,
      RISK_COUNCIL
    );
    vm.startPrank(RISK_COUNCIL);
    vm.expectRevert(err);
    GHO_CCIP_STEWARD.setBridgeLimitConfig(_bridgeLimitConfig());
    vm.expectRevert(err);
    GHO_CCIP_STEWARD.setRateLimitConfig(LANE_1, _rateLimitConfig());
    vm.stopPrank();
  }

  function testRevertSetConfigMinAboveMax() public {
    IGhoCcipSteward.BridgeLimitConfig memory config = _bridgeLimitConfig();
    (config.bridgeLimit.minValue, config.bridgeLimit.maxValue) = (2, 1);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    _setBridgeLimitConfig(config);

    IGhoCcipSteward.RateLimitConfig memory rateLimit = _rateLimitConfig();
    (rateLimit.capacity.minValue, rateLimit.capacity.maxValue) = (2, 1);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    _setRateLimitConfig(LANE_1, rateLimit);

    rateLimit = _rateLimitConfig();
    (rateLimit.rate.minValue, rateLimit.rate.maxValue) = (2, 1);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    _setRateLimitConfig(LANE_1, rateLimit);
  }

  function testRevertUpdateNotRiskCouncil() public {
    bytes memory err = AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(RISK_COUNCIL_ROLE, ADMIN);
    vm.startPrank(ADMIN);
    vm.expectRevert(err);
    GHO_CCIP_STEWARD.updateBridgeLimit(BRIDGE_LIMIT + 1);
    vm.expectRevert(err);
    GHO_CCIP_STEWARD.updateRateLimit(
      LANE_1,
      _limit(CAPACITY + 1, RATE),
      _limit(INBOUND_CAPACITY, INBOUND_RATE)
    );
    vm.stopPrank();
  }

  function testRevertUpdatePaused() public {
    vm.prank(GUARDIAN);
    GHO_CCIP_STEWARD.pause();
    vm.expectRevert(Pausable.EnforcedPause.selector);
    _updateBridgeLimit(BRIDGE_LIMIT + 1);
    vm.expectRevert(Pausable.EnforcedPause.selector);
    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));

    vm.prank(GUARDIAN);
    GHO_CCIP_STEWARD.unpause();
    _updateBridgeLimit(BRIDGE_LIMIT + 1);
    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  function testRevertUpdateNotConfigured() public {
    IGhoCcipSteward.BridgeLimitConfig memory emptyBridgeLimit;
    _setBridgeLimitConfig(emptyBridgeLimit);
    IGhoCcipSteward.RateLimitConfig memory emptyRateLimit;
    _setRateLimitConfig(LANE_1, emptyRateLimit);

    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    _updateBridgeLimit(BRIDGE_LIMIT + 1);
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    _updateRateLimit(LANE_1, _limit(CAPACITY, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE + 1));
  }

  function testUpdateBridgeLimit() public {
    _updateBridgeLimit(2 * BRIDGE_LIMIT);
    assertEq(GHO_TOKEN_POOL.getBridgeLimit(), 2 * BRIDGE_LIMIT);
    assertEq(GHO_CCIP_STEWARD.getBridgeLimitLastUpdated(), vm.getBlockTimestamp());

    skip(BRIDGE_LIMIT_MIN_DELAY - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateBridgeLimit(BRIDGE_LIMIT);

    skip(1);
    _updateBridgeLimit(BRIDGE_LIMIT);
    assertEq(GHO_TOKEN_POOL.getBridgeLimit(), BRIDGE_LIMIT);
  }

  function testRevertUpdateBridgeLimitMaxChange() public {
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    _updateBridgeLimit(2 * BRIDGE_LIMIT + 1);
  }

  function testRevertUpdateBridgeLimitNotInRange() public {
    IGhoCcipSteward.BridgeLimitConfig memory config = _bridgeLimitConfig();
    config.bridgeLimit.minValue = uint128(BRIDGE_LIMIT - 10);
    config.bridgeLimit.maxValue = uint128(BRIDGE_LIMIT + 10);
    _setBridgeLimitConfig(config);

    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateBridgeLimit(BRIDGE_LIMIT - 11);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateBridgeLimit(BRIDGE_LIMIT + 11);
    _updateBridgeLimit(BRIDGE_LIMIT + 10);
  }

  function testRevertUpdateBridgeLimitNoChange() public {
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    _updateBridgeLimit(BRIDGE_LIMIT);
  }

  function testRevertUpdateBridgeLimitFromZero() public {
    _updateBridgeLimit(0);
    skip(MIN_DELAY);
    vm.expectRevert(IGhoStewardBase.UpdateFromZeroNotAllowed.selector);
    _updateBridgeLimit(1);
  }

  function testUpdateRateLimit() public {
    IGhoCcipSteward.RateLimit memory outbound = _limit(CAPACITY + 1, RATE + 2);
    IGhoCcipSteward.RateLimit memory inbound = _limit(INBOUND_CAPACITY - 3, INBOUND_RATE - 4);
    _updateRateLimit(LANE_1, outbound, inbound);
    _assertLane(LANE_1, outbound, inbound);

    assertEq(GHO_CCIP_STEWARD.getRateLimitLastUpdated(LANE_1), vm.getBlockTimestamp());
  }

  /// @dev Updating a lane does not start the delay of the others
  function testUpdateRateLimitLanesAreIndependent() public {
    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
    _updateRateLimit(LANE_2, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));

    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateRateLimit(LANE_1, _limit(CAPACITY + 2, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  /// @dev Updating any of the 4 values starts the delay of all of them
  function testUpdateRateLimitValuesShareDelay() public {
    uint128[4] memory values = [CAPACITY, RATE, INBOUND_CAPACITY, INBOUND_RATE];
    for (uint256 i = 0; i < 4; i++) {
      values[i]++;
      _updateRateLimit(LANE_1, _limit(values[0], values[1]), _limit(values[2], values[3]));
      _assertLane(LANE_1, _limit(values[0], values[1]), _limit(values[2], values[3]));

      skip(MIN_DELAY - 1);
      for (uint256 j = 0; j < 4; j++) {
        values[j]++;
        vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
        _updateRateLimit(LANE_1, _limit(values[0], values[1]), _limit(values[2], values[3]));
        values[j]--;
      }
      skip(1);
    }
  }

  /// @dev A lane can be allowed to go higher than another
  function testUpdateRateLimitUsesConfigOfLane() public {
    IGhoCcipSteward.RateLimitConfig memory config = _rateLimitConfig();
    config.capacity.maxValue = CAPACITY;
    _setRateLimitConfig(LANE_2, config);

    _updateRateLimit(LANE_1, _limit(2 * CAPACITY, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateRateLimit(LANE_2, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  /// @dev The change of each direction is measured from its own current value
  function testRevertUpdateRateLimitMaxChange() public {
    uint128[4] memory values = [CAPACITY, RATE, INBOUND_CAPACITY, INBOUND_RATE];
    for (uint256 i = 0; i < 4; i++) {
      uint128 value = values[i];
      values[i] = value + (i % 2 == 0 ? CAPACITY : RATE) + 1;
      vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
      _updateRateLimit(LANE_1, _limit(values[0], values[1]), _limit(values[2], values[3]));
      values[i] = value;
    }
  }

  /// @dev A rate close to the capacity would remove the limit, repeated updates can't get there
  function testRevertUpdateRateAboveMaxValue() public {
    _updateRateLimit(LANE_1, _limit(CAPACITY, 2 * RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
    skip(MIN_DELAY);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateRateLimit(
      LANE_1,
      _limit(CAPACITY, 2 * RATE + 1),
      _limit(INBOUND_CAPACITY, INBOUND_RATE)
    );
  }

  function testRevertUpdateRateLimitNoChange() public {
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    _updateRateLimit(LANE_1, _limit(CAPACITY, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  /// @dev A disabled rate limit is unlimited, so enabling it is always stricter
  function testUpdateRateLimitFromDisabled() public {
    _setLane(LANE_1, false, false);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));

    _updateRateLimit(LANE_1, _limit(CAPACITY, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
    _assertLane(LANE_1, _limit(CAPACITY, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  /// @dev A direction can't be left disabled when updating the other
  function testUpdateRateLimitFromOneDirectionDisabled() public {
    _setLane(LANE_1, true, false);
    vm.expectRevert(
      abi.encodeWithSelector(
        RateLimiter.InvalidRateLimitRate.selector,
        RateLimiter.Config({isEnabled: true, capacity: 0, rate: 0})
      )
    );
    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(0, 0));

    _updateRateLimit(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
    _assertLane(LANE_1, _limit(CAPACITY + 1, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  function testRevertUpdateRateLimitUnknownLane() public {
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    _updateRateLimit(99, _limit(CAPACITY, RATE), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  /// @dev The Risk Council can't disable a rate limit, the token pool rejects 0 when it is enabled
  function testRevertUpdateRateLimitToZero() public {
    vm.expectRevert(
      abi.encodeWithSelector(
        RateLimiter.InvalidRateLimitRate.selector,
        RateLimiter.Config({isEnabled: true, capacity: 0, rate: 0})
      )
    );
    _updateRateLimit(LANE_1, _limit(0, 0), _limit(INBOUND_CAPACITY, INBOUND_RATE));
  }

  function _bridgeLimitConfig() internal pure returns (IGhoCcipSteward.BridgeLimitConfig memory) {
    return
      IGhoCcipSteward.BridgeLimitConfig({
        minDelay: BRIDGE_LIMIT_MIN_DELAY,
        bridgeLimit: ParamLimits.RelativeLimits({
          maxPercentChange: 100_00,
          minValue: 0,
          maxValue: type(uint128).max
        })
      });
  }

  function _rateLimitConfig() internal pure returns (IGhoCcipSteward.RateLimitConfig memory) {
    return
      IGhoCcipSteward.RateLimitConfig({
        minDelay: MIN_DELAY,
        capacity: ParamLimits.AbsoluteLimits({
          maxAbsoluteChange: CAPACITY,
          minValue: 0,
          maxValue: type(uint128).max
        }),
        rate: ParamLimits.AbsoluteLimits({maxAbsoluteChange: RATE, minValue: 0, maxValue: 2 * RATE})
      });
  }

  function _setBridgeLimitConfig(IGhoCcipSteward.BridgeLimitConfig memory config) internal {
    vm.prank(ADMIN);
    GHO_CCIP_STEWARD.setBridgeLimitConfig(config);
  }

  function _setRateLimitConfig(
    uint64 lane,
    IGhoCcipSteward.RateLimitConfig memory config
  ) internal {
    vm.prank(ADMIN);
    GHO_CCIP_STEWARD.setRateLimitConfig(lane, config);
  }

  function _setLane(uint64 lane, bool isOutboundEnabled, bool isInboundEnabled) internal {
    vm.prank(GHO_TOKEN_POOL.owner());
    GHO_TOKEN_POOL.setChainRateLimiterConfig(
      lane,
      _limiterConfig(isOutboundEnabled, _limit(CAPACITY, RATE)),
      _limiterConfig(isInboundEnabled, _limit(INBOUND_CAPACITY, INBOUND_RATE))
    );
  }

  function _updateBridgeLimit(uint256 newBridgeLimit) internal {
    vm.prank(RISK_COUNCIL);
    GHO_CCIP_STEWARD.updateBridgeLimit(newBridgeLimit);
  }

  function _updateRateLimit(
    uint64 lane,
    IGhoCcipSteward.RateLimit memory outbound,
    IGhoCcipSteward.RateLimit memory inbound
  ) internal {
    vm.prank(RISK_COUNCIL);
    GHO_CCIP_STEWARD.updateRateLimit(lane, outbound, inbound);
  }

  function _assertLane(
    uint64 lane,
    IGhoCcipSteward.RateLimit memory outbound,
    IGhoCcipSteward.RateLimit memory inbound
  ) internal view {
    RateLimiter.TokenBucket memory current = GHO_TOKEN_POOL.getCurrentOutboundRateLimiterState(
      lane
    );
    assertTrue(current.isEnabled);
    assertEq(current.capacity, outbound.capacity);
    assertEq(current.rate, outbound.rate);

    current = GHO_TOKEN_POOL.getCurrentInboundRateLimiterState(lane);
    assertTrue(current.isEnabled);
    assertEq(current.capacity, inbound.capacity);
    assertEq(current.rate, inbound.rate);
  }

  function _limiterConfig(
    bool isEnabled,
    IGhoCcipSteward.RateLimit memory limit
  ) internal pure returns (RateLimiter.Config memory) {
    return
      RateLimiter.Config({
        isEnabled: isEnabled,
        capacity: isEnabled ? limit.capacity : 0,
        rate: isEnabled ? limit.rate : 0
      });
  }

  function _limit(
    uint128 capacity,
    uint128 rate
  ) internal pure returns (IGhoCcipSteward.RateLimit memory) {
    return IGhoCcipSteward.RateLimit({capacity: capacity, rate: rate});
  }
}
