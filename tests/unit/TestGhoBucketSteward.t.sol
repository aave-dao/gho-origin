// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Pausable} from 'openzeppelin-contracts/contracts/utils/Pausable.sol';
import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';
import {IGhoBucketSteward} from 'src/contracts/misc/interfaces/IGhoBucketSteward.sol';
import './TestGhoBase.t.sol';

contract TestGhoBucketSteward is TestGhoBase {
  uint40 internal constant MIN_DELAY = 1 days;

  address internal ADMIN = makeAddr('ADMIN');
  address internal GUARDIAN = makeAddr('GUARDIAN');
  address internal FACILITATOR_1 = makeAddr('FACILITATOR_1');
  address internal FACILITATOR_2 = makeAddr('FACILITATOR_2');

  bytes32 internal RISK_COUNCIL_ROLE;

  function setUp() public {
    GHO_BUCKET_STEWARD = GhoBucketSteward(
      _deployGhoBucketSteward({
        admin: ADMIN,
        guardian: GUARDIAN,
        riskCouncil: RISK_COUNCIL,
        ghoToken: address(GHO_TOKEN)
      })
    );
    RISK_COUNCIL_ROLE = GHO_BUCKET_STEWARD.RISK_COUNCIL_ROLE();

    GHO_TOKEN.addFacilitator(FACILITATOR_1, 'Facilitator 1', DEFAULT_CAPACITY);
    GHO_TOKEN.addFacilitator(FACILITATOR_2, 'Facilitator 2', DEFAULT_CAPACITY);
    GHO_TOKEN.grantRole(GHO_TOKEN_BUCKET_MANAGER_ROLE, address(GHO_BUCKET_STEWARD));

    _setConfig(_defaultConfig());
    vm.warp(MIN_DELAY);
  }

  function testConstructor() public view {
    bytes32 guardianRole = GHO_BUCKET_STEWARD.PAUSE_GUARDIAN_ROLE();
    assertTrue(GHO_BUCKET_STEWARD.hasRole(DEFAULT_ADMIN_ROLE, ADMIN));
    assertTrue(GHO_BUCKET_STEWARD.hasRole(guardianRole, ADMIN));
    assertTrue(GHO_BUCKET_STEWARD.hasRole(guardianRole, GUARDIAN));
    assertTrue(GHO_BUCKET_STEWARD.hasRole(RISK_COUNCIL_ROLE, RISK_COUNCIL));
    assertFalse(GHO_BUCKET_STEWARD.hasRole(DEFAULT_ADMIN_ROLE, GUARDIAN));
    assertFalse(GHO_BUCKET_STEWARD.hasRole(guardianRole, RISK_COUNCIL));
    assertEq(GHO_BUCKET_STEWARD.GHO_TOKEN(), address(GHO_TOKEN));
  }

  function testRevertConstructorZeroAddress() public {
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoBucketSteward(ADMIN, GUARDIAN, address(0), address(GHO_TOKEN));
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoBucketSteward(ADMIN, GUARDIAN, RISK_COUNCIL, address(0));
  }

  function testSetFacilitatorBucketCapacityConfig() public {
    IGhoBucketSteward.FacilitatorBucketCapacityConfig memory config = _defaultConfig();
    config.bucketCapacity.maxPercentChange = 5;

    vm.expectEmit(address(GHO_BUCKET_STEWARD));
    emit IGhoBucketSteward.FacilitatorBucketCapacityConfigUpdated(FACILITATOR_1, config);
    _setConfig(config);

    assertEq(
      abi.encode(GHO_BUCKET_STEWARD.getFacilitatorBucketCapacityConfig(FACILITATOR_1)),
      abi.encode(config)
    );
  }

  function testSetFacilitatorBucketCapacityConfigKeepsDelay() public {
    _updateCapacity(DEFAULT_CAPACITY + 1);
    _setConfig(_defaultConfig());

    assertEq(
      GHO_BUCKET_STEWARD.getFacilitatorBucketCapacityLastUpdated(FACILITATOR_1),
      vm.getBlockTimestamp()
    );
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateCapacity(DEFAULT_CAPACITY + 2);
  }

  function testRevertSetFacilitatorBucketCapacityConfigNotAdmin() public {
    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(DEFAULT_ADMIN_ROLE, RISK_COUNCIL));
    vm.prank(RISK_COUNCIL);
    GHO_BUCKET_STEWARD.setFacilitatorBucketCapacityConfig(FACILITATOR_1, _defaultConfig());
  }

  function testRevertSetFacilitatorBucketCapacityConfigMinAboveMax() public {
    IGhoBucketSteward.FacilitatorBucketCapacityConfig memory config = _defaultConfig();
    config.bucketCapacity.minValue = config.bucketCapacity.maxValue + 1;

    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    _setConfig(config);
  }

  function testUpdateFacilitatorBucketCapacity() public {
    _updateCapacity(2 * DEFAULT_CAPACITY);
    assertEq(_capacity(), 2 * DEFAULT_CAPACITY);
    assertEq(
      GHO_BUCKET_STEWARD.getFacilitatorBucketCapacityLastUpdated(FACILITATOR_1),
      vm.getBlockTimestamp()
    );
    assertEq(GHO_BUCKET_STEWARD.getFacilitatorBucketCapacityLastUpdated(FACILITATOR_2), 0);
  }

  function testUpdateFacilitatorBucketCapacityDecrease() public {
    _updateCapacity(DEFAULT_CAPACITY / 2);
    assertEq(_capacity(), DEFAULT_CAPACITY / 2);
  }

  function testRevertUpdateNotRiskCouncil() public {
    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(RISK_COUNCIL_ROLE, ADMIN));
    vm.prank(ADMIN);
    GHO_BUCKET_STEWARD.updateFacilitatorBucketCapacity(FACILITATOR_1, DEFAULT_CAPACITY + 1);
  }

  function testRevertUpdatePaused() public {
    vm.prank(GUARDIAN);
    GHO_BUCKET_STEWARD.pause();
    vm.expectRevert(Pausable.EnforcedPause.selector);
    _updateCapacity(DEFAULT_CAPACITY + 1);

    vm.prank(GUARDIAN);
    GHO_BUCKET_STEWARD.unpause();
    _updateCapacity(DEFAULT_CAPACITY + 1);
  }

  function testRevertUpdateNotConfigured() public {
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    vm.prank(RISK_COUNCIL);
    GHO_BUCKET_STEWARD.updateFacilitatorBucketCapacity(FACILITATOR_2, DEFAULT_CAPACITY + 1);
  }

  /// @dev Removing the limits of a facilitator blocks its updates
  function testRevertUpdateAfterConfigRemoved() public {
    IGhoBucketSteward.FacilitatorBucketCapacityConfig memory empty;
    _setConfig(empty);

    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    _updateCapacity(DEFAULT_CAPACITY + 1);
  }

  function testRevertUpdateNoChange() public {
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    _updateCapacity(DEFAULT_CAPACITY);
  }

  function testRevertUpdateFromZero() public {
    _updateCapacity(0);
    assertEq(_capacity(), 0);

    skip(MIN_DELAY);
    vm.expectRevert(IGhoStewardBase.UpdateFromZeroNotAllowed.selector);
    _updateCapacity(1);
  }

  function testRevertUpdateNotFacilitator() public {
    vm.expectRevert(IGhoStewardBase.UpdateFromZeroNotAllowed.selector);
    vm.prank(RISK_COUNCIL);
    GHO_BUCKET_STEWARD.updateFacilitatorBucketCapacity(ALICE, 1);
  }

  function testMinDelay() public {
    _updateCapacity(DEFAULT_CAPACITY + 1);

    skip(MIN_DELAY - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateCapacity(DEFAULT_CAPACITY + 2);

    skip(1);
    _updateCapacity(DEFAULT_CAPACITY + 2);
  }

  function testRevertUpdateMaxChange() public {
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    _updateCapacity(2 * DEFAULT_CAPACITY + 1);
  }

  /// @dev Repeated updates can't go above the maximum value
  function testRevertUpdateAboveMaxValue() public {
    _updateCapacity(2 * DEFAULT_CAPACITY);
    skip(MIN_DELAY);
    _updateCapacity(3 * DEFAULT_CAPACITY);
    skip(MIN_DELAY);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateCapacity(3 * DEFAULT_CAPACITY + 1);
  }

  function testRevertUpdateWithoutBucketManagerRole() public {
    GHO_TOKEN.revokeRole(GHO_TOKEN_BUCKET_MANAGER_ROLE, address(GHO_BUCKET_STEWARD));
    vm.expectRevert(
      AccessControlErrorsLib.MISSING_ROLE(
        GHO_TOKEN_BUCKET_MANAGER_ROLE,
        address(GHO_BUCKET_STEWARD)
      )
    );
    _updateCapacity(DEFAULT_CAPACITY + 1);
  }

  function _defaultConfig()
    internal
    pure
    returns (IGhoBucketSteward.FacilitatorBucketCapacityConfig memory)
  {
    return
      IGhoBucketSteward.FacilitatorBucketCapacityConfig({
        minDelay: MIN_DELAY,
        bucketCapacity: ParamLimits.RelativeLimits({
          maxPercentChange: 100_00,
          minValue: 0,
          maxValue: 3 * DEFAULT_CAPACITY
        })
      });
  }

  function _setConfig(IGhoBucketSteward.FacilitatorBucketCapacityConfig memory config) internal {
    vm.prank(ADMIN);
    GHO_BUCKET_STEWARD.setFacilitatorBucketCapacityConfig(FACILITATOR_1, config);
  }

  function _updateCapacity(uint128 newCapacity) internal {
    vm.prank(RISK_COUNCIL);
    GHO_BUCKET_STEWARD.updateFacilitatorBucketCapacity(FACILITATOR_1, newCapacity);
  }

  function _capacity() internal view returns (uint256) {
    (uint256 capacity, ) = GHO_TOKEN.getFacilitatorBucket(FACILITATOR_1);
    return capacity;
  }
}
