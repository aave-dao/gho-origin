// SPDX-License-Identifier: agpl-3
pragma solidity ^0.8.19;

import {TestSGhoBase} from '../unit/TestSGhoBase.t.sol';

import {AccessControl} from 'openzeppelin-contracts/contracts/access/AccessControl.sol';
import {IAccessControl} from 'openzeppelin-contracts/contracts/access/IAccessControl.sol';
import {Pausable} from 'openzeppelin-contracts/contracts/utils/Pausable.sol';
import {SafeCast} from 'openzeppelin-contracts/contracts/utils/math/SafeCast.sol';

import {sGho, IsGho} from 'src/contracts/sgho/sGho.sol';
import {sGhoInstance} from 'src/contracts/sgho/instances/sGhoInstance.sol';
import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';
import {sGhoSteward, IsGhoSteward} from 'src/contracts/misc/sGhoSteward.sol';

contract sGhoStewardTest is TestSGhoBase {
  using SafeCast for uint256;

  sGhoSteward public steward;

  address public riskCouncil = makeAddr('riskCouncil');
  address public governance = makeAddr('governance');
  address public guardian = makeAddr('guardian');

  bytes32 public constant DEFAULT_ADMIN_ROLE = 0x00;
  bytes32 public constant RISK_COUNCIL_ROLE = keccak256('RISK_COUNCIL_ROLE');
  bytes32 public constant STEWARD_GUARDIAN_ROLE = keccak256('PAUSE_GUARDIAN_ROLE');
  bytes32 public constant FUNDING_MANAGER_ROLE = keccak256('FUNDING_MANAGER_ROLE');

  address public collector = makeAddr('collector');
  uint128 public constant NO_LIMIT = type(uint128).max;
  uint40 public constant MIN_RATE_DELAY = 1;

  function setUp() public override {
    // The first supply cap update needs its minimum delay to have passed since timestamp 0
    vm.warp(36 hours);
    super.setUp();

    steward = _deploySteward({
      owner: governance,
      sGhoAddress: address(sgho),
      collectorAddress: collector
    });
    sgho.grantRole(sgho.YIELD_MANAGER_ROLE(), address(steward));
    sgho.grantRole(sgho.RATE_CANCELLER_ROLE(), address(steward));

    _setLimits(steward);
  }

  // ========================================
  // SETUP & ACCESS CONTROL
  // ========================================

  function test_revert_constructor_zeroOwner() public {
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    _deploySteward({owner: address(0), sGhoAddress: address(sgho), collectorAddress: collector});
  }

  function test_revert_constructor_zeroRiskCouncil() public {
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new sGhoSteward(governance, guardian, address(0), address(sgho), collector);
  }

  function test_revert_constructor_zeroSGho() public {
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    _deploySteward({owner: governance, sGhoAddress: address(0), collectorAddress: collector});
  }

  function test_revert_constructor_zeroCollector() public {
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    _deploySteward({owner: governance, sGhoAddress: address(sgho), collectorAddress: address(0)});
  }

  function test_revert_constructor_zeroGho() public {
    address implementation = address(new sGhoInstance());
    assertEq(IsGho(implementation).GHO(), address(0), 'GHO');

    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    _deploySteward({owner: governance, sGhoAddress: implementation, collectorAddress: collector});
  }

  function test_revert_constructor_sGhoWithoutCode() public {
    vm.expectRevert(bytes(''));
    _deploySteward({
      owner: governance,
      sGhoAddress: makeAddr('sGhoWithoutCode'),
      collectorAddress: collector
    });
  }

  /// @dev The constructor grants every role but `FUNDING_MANAGER_ROLE`
  function test_constructor_roles() public {
    sGhoSteward newSteward = _deploySteward({
      owner: governance,
      sGhoAddress: address(sgho),
      collectorAddress: collector
    });

    assertTrue(newSteward.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertTrue(newSteward.hasRole(STEWARD_GUARDIAN_ROLE, governance));
    assertTrue(newSteward.hasRole(STEWARD_GUARDIAN_ROLE, guardian));
    assertTrue(newSteward.hasRole(RISK_COUNCIL_ROLE, riskCouncil));
    assertFalse(newSteward.hasRole(RISK_COUNCIL_ROLE, governance));
    assertFalse(newSteward.hasRole(FUNDING_MANAGER_ROLE, governance));
    assertFalse(newSteward.hasRole(DEFAULT_ADMIN_ROLE, riskCouncil));
    assertFalse(newSteward.hasRole(DEFAULT_ADMIN_ROLE, guardian));
    assertFalse(newSteward.hasRole(FUNDING_MANAGER_ROLE, riskCouncil));
  }

  /// @dev A deployer can set up the roles, hand the admin role to governance and renounce its own
  function test_setup_deployerHandsOverToGovernance() public {
    address deployer = makeAddr('deployer');
    sGhoSteward newSteward = _deploySteward({
      owner: deployer,
      sGhoAddress: address(sgho),
      collectorAddress: collector
    });

    vm.startPrank(deployer);
    newSteward.grantRole(FUNDING_MANAGER_ROLE, riskCouncil);
    newSteward.grantRole(DEFAULT_ADMIN_ROLE, governance);
    newSteward.renounceRole(STEWARD_GUARDIAN_ROLE, deployer);
    newSteward.renounceRole(DEFAULT_ADMIN_ROLE, deployer);
    vm.stopPrank();

    assertFalse(newSteward.hasRole(DEFAULT_ADMIN_ROLE, deployer));
    assertFalse(newSteward.hasRole(STEWARD_GUARDIAN_ROLE, deployer));
    assertFalse(newSteward.hasRole(RISK_COUNCIL_ROLE, deployer));
    assertFalse(newSteward.hasRole(FUNDING_MANAGER_ROLE, deployer));
    assertTrue(newSteward.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertTrue(newSteward.hasRole(RISK_COUNCIL_ROLE, riskCouncil));
    assertTrue(newSteward.hasRole(FUNDING_MANAGER_ROLE, riskCouncil));

    vm.expectRevert(_craftError(deployer, DEFAULT_ADMIN_ROLE));
    vm.prank(deployer);
    newSteward.grantRole(RISK_COUNCIL_ROLE, deployer);
  }

  function test_initial() public view {
    assertEq(steward.RISK_COUNCIL_ROLE(), RISK_COUNCIL_ROLE);
    assertEq(steward.PAUSE_GUARDIAN_ROLE(), STEWARD_GUARDIAN_ROLE);
    assertEq(steward.FUNDING_MANAGER_ROLE(), FUNDING_MANAGER_ROLE);
    assertEq(steward.MINIMUM_RATE_DELAY(), 5 days);
    assertEq(steward.getTargetRateLastUpdated(), 0);
    assertEq(steward.getSupplyCapLastUpdated(), 0);
    assertEq(steward.getFundingLastUpdated(), 0);
    assertEq(address(steward.COLLECTOR()), collector);

    assertTrue(steward.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertFalse(steward.hasRole(DEFAULT_ADMIN_ROLE, riskCouncil));

    assertTrue(steward.hasRole(RISK_COUNCIL_ROLE, riskCouncil));
    assertFalse(steward.hasRole(FUNDING_MANAGER_ROLE, riskCouncil));

    assertFalse(steward.hasRole(RISK_COUNCIL_ROLE, governance));
    assertFalse(steward.hasRole(FUNDING_MANAGER_ROLE, governance));

    assertEq(address(steward.SGHO()), address(sgho));
    assertEq(address(steward.GHO()), address(gho));
  }

  function test_riskCouncilCannotGrantRoles() public {
    address user = makeAddr('user');

    vm.expectRevert(_craftError(riskCouncil, DEFAULT_ADMIN_ROLE));
    vm.prank(riskCouncil);
    AccessControl(steward).grantRole(RISK_COUNCIL_ROLE, user);

    vm.expectRevert(_craftError(riskCouncil, DEFAULT_ADMIN_ROLE));
    vm.prank(riskCouncil);
    AccessControl(steward).grantRole(FUNDING_MANAGER_ROLE, user);
  }

  function test_revert_updateTargetRate_notRiskCouncil(address caller) public {
    vm.assume(caller != riskCouncil);

    vm.expectRevert(_craftError(caller, RISK_COUNCIL_ROLE));
    vm.prank(caller);
    steward.updateTargetRate(2000, block.timestamp.toUint40());
  }

  function test_revert_updateTargetRate_afterRoleRevoked() public {
    vm.prank(governance);
    steward.revokeRole(RISK_COUNCIL_ROLE, riskCouncil);

    vm.expectRevert(_craftError(riskCouncil, RISK_COUNCIL_ROLE));
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, block.timestamp.toUint40());
  }

  /// @dev The funding manager can't change the target rate or the supply cap
  function test_revert_update_fundingManager() public {
    address fundingManager = makeAddr('fundingManager');
    vm.prank(governance);
    steward.grantRole(FUNDING_MANAGER_ROLE, fundingManager);

    bytes memory err = _craftError(fundingManager, RISK_COUNCIL_ROLE);
    vm.startPrank(fundingManager);
    vm.expectRevert(err);
    steward.updateTargetRate(2000, (vm.getBlockTimestamp() + 5 days).toUint40());
    vm.expectRevert(err);
    steward.cancelTargetRate();
    vm.expectRevert(err);
    steward.updateSupplyCap(SUPPLY_CAP_UNITS + 1);
    vm.stopPrank();
  }

  // ========================================
  // TARGET RATE
  // ========================================

  /// @dev An update is rejected unless it is scheduled at least `MINIMUM_RATE_DELAY` ahead
  function test_revert_updateTargetRate_tooSoon(uint256 lead) public {
    lead = bound(lead, 0, 5 days - 1);

    vm.expectRevert(IsGhoSteward.EffectiveTimestampTooSoon.selector);
    vm.prank(riskCouncil);
    steward.updateTargetRate(400, (block.timestamp + lead).toUint40());

    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 0, 'Nothing must be scheduled');
    assertEq(pendingEffectiveAt, 0, 'Nothing must be scheduled');
    assertEq(sgho.targetRate(), 1000, 'Rate must not change');
  }

  function test_updateTargetRate_scheduled() public {
    uint40 effectiveAt = (block.timestamp + 5 days).toUint40();

    vm.expectEmit(true, true, true, true, address(steward));
    emit IsGhoSteward.TargetRateScheduled(riskCouncil, 400, effectiveAt);
    vm.prank(riskCouncil);
    steward.updateTargetRate(400, effectiveAt);

    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 400);
    assertEq(pendingEffectiveAt, effectiveAt);
    assertEq(sgho.targetRate(), 1000);

    vm.warp(effectiveAt);
    assertEq(sgho.targetRate(), 400);
  }

  function test_updateTargetRate_fuzz(uint16 rate, uint32 delay) public {
    rate = (bound(rate, 0, MAX_SAFE_RATE)).toUint16();
    vm.assume(rate != sgho.targetRate());
    uint40 effectiveAt = (block.timestamp + 5 days + delay).toUint40();

    vm.prank(riskCouncil);
    steward.updateTargetRate(rate, effectiveAt);

    vm.warp(effectiveAt);
    assertEq(sgho.targetRate(), rate, 'Rate not in force at effectiveAt');
  }

  function test_revert_updateTargetRate_pastEffectiveAt() public {
    vm.expectRevert(IsGhoSteward.EffectiveTimestampTooSoon.selector);
    vm.prank(riskCouncil);
    steward.updateTargetRate(400, (block.timestamp - 1).toUint40());
  }

  function test_revert_updateTargetRate_aboveMax(uint16 rate) public {
    rate = (bound(rate, uint256(MAX_SAFE_RATE) + 1, type(uint16).max)).toUint16();

    vm.expectRevert(IsGho.MaxRateExceeded.selector);
    vm.prank(riskCouncil);
    steward.updateTargetRate(rate, (block.timestamp + 5 days).toUint40());
  }

  /// @dev The change is measured from the current rate, and is limited up and down
  function test_revert_updateTargetRate_maxChange() public {
    IsGhoSteward.TargetRateConfig memory config = _targetRateConfig();
    config.targetRate.maxAbsoluteChange = 200;
    vm.prank(governance);
    steward.setTargetRateConfig(config);
    uint40 effectiveAt = (vm.getBlockTimestamp() + 6 days).toUint40();

    vm.startPrank(riskCouncil);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    steward.updateTargetRate(1201, effectiveAt);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    steward.updateTargetRate(799, effectiveAt);
    steward.updateTargetRate(1200, effectiveAt);
    skip(MIN_RATE_DELAY);
    // Still measured from the current rate, not from the scheduled one
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    steward.updateTargetRate(1400, effectiveAt);
    steward.updateTargetRate(800, effectiveAt);
    vm.stopPrank();
  }

  function test_revert_updateTargetRate_notInRange() public {
    IsGhoSteward.TargetRateConfig memory config = _targetRateConfig();
    (config.targetRate.minValue, config.targetRate.maxValue) = (900, 1100);
    vm.prank(governance);
    steward.setTargetRateConfig(config);
    uint40 effectiveAt = (vm.getBlockTimestamp() + 5 days).toUint40();

    vm.startPrank(riskCouncil);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    steward.updateTargetRate(899, effectiveAt);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    steward.updateTargetRate(1101, effectiveAt);
    steward.updateTargetRate(1100, effectiveAt);
    vm.stopPrank();
  }

  /// @dev A scheduled rate can be cancelled at once, but only replaced after the minimum delay
  function test_revert_updateTargetRate_debounce() public {
    IsGhoSteward.TargetRateConfig memory config = _targetRateConfig();
    config.minDelay = 1 days;
    vm.prank(governance);
    steward.setTargetRateConfig(config);
    uint256 firstUpdate = vm.getBlockTimestamp();
    uint40 effectiveAt = (firstUpdate + 10 days).toUint40();

    vm.startPrank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);
    steward.cancelTargetRate();
    vm.warp(firstUpdate + 1 days - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    steward.updateTargetRate(1500, effectiveAt);
    vm.warp(firstUpdate + 1 days);
    steward.updateTargetRate(1500, effectiveAt);
    vm.stopPrank();

    assertEq(steward.getTargetRateLastUpdated(), firstUpdate + 1 days, 'Timestamp not recorded');
  }

  /// @dev Unlike the supply cap, the target rate can be updated from 0
  function test_updateTargetRate_fromAndToZero() public {
    uint40 effectiveAt = (vm.getBlockTimestamp() + 5 days).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(0, effectiveAt);
    vm.warp(effectiveAt);
    assertEq(sgho.targetRate(), 0);

    effectiveAt += 5 days;
    vm.prank(riskCouncil);
    steward.updateTargetRate(1000, effectiveAt);
    vm.warp(effectiveAt);
    assertEq(sgho.targetRate(), 1000);
  }

  // ========================================
  // SAME-RATE UPDATES
  // ========================================

  function test_revert_updateTargetRate_unchanged() public {
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    vm.prank(riskCouncil);
    steward.updateTargetRate(1000, (block.timestamp + 5 days).toUint40());

    // The unchanged check comes before the minimum delay check
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    vm.prank(riskCouncil);
    steward.updateTargetRate(1000, block.timestamp.toUint40());
  }

  /// @dev A due update counts as in force even before sGho persists it
  function test_revert_updateTargetRate_unchangedAfterDueUpdate() public {
    uint40 effectiveAt = (block.timestamp + 5 days).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 1);
    (, , , uint40 rawEffectiveAt, ) = _rawStorage(sgho);
    assertEq(rawEffectiveAt, effectiveAt, 'Update already persisted');

    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, (block.timestamp + 5 days).toUint40());
  }

  /// @dev The rate in force is rejected even with an update pending; cancelling goes through
  /// `cancelTargetRate`
  function test_revert_updateTargetRate_currentRateWithPending() public {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);

    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    vm.prank(riskCouncil);
    steward.updateTargetRate(1000, effectiveAt);
  }

  /// @dev Passing the pending rate again with another timestamp moves it
  function test_updateTargetRate_pendingRateRescheduled() public {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    uint40 laterEffectiveAt = (block.timestamp + 20 days).toUint40();
    vm.startPrank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);
    skip(MIN_RATE_DELAY);
    steward.updateTargetRate(2000, laterEffectiveAt);
    vm.stopPrank();

    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 2000);
    assertEq(pendingEffectiveAt, laterEffectiveAt);

    vm.warp(effectiveAt);
    assertEq(sgho.targetRate(), 1000, 'Moved update applied early');
    vm.warp(laterEffectiveAt);
    assertEq(sgho.targetRate(), 2000, 'Moved update not applied');
  }

  /// @dev The steward reverts on a same-rate update exactly when the rate is in force, whatever
  /// is scheduled
  function test_updateTargetRate_unchangedRule_fuzz(
    uint16 scheduledRate,
    uint16 newRate,
    uint32 delay,
    uint32 elapsed
  ) public {
    scheduledRate = (bound(scheduledRate, 0, MAX_SAFE_RATE)).toUint16();
    // Hit the rate in force before and after the update as often as any other rate
    uint256 pick = newRate % 3;
    newRate = pick == 0 ? 1000 : pick == 1
      ? scheduledRate
      : (bound(newRate, 0, MAX_SAFE_RATE)).toUint16();
    delay = (bound(delay, 5 days, 365 days)).toUint32();
    elapsed = (bound(elapsed, MIN_RATE_DELAY, 730 days)).toUint32();
    vm.assume(scheduledRate != sgho.targetRate());

    uint40 effectiveAt = (block.timestamp + delay).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(scheduledRate, effectiveAt);
    vm.warp(block.timestamp + elapsed);

    uint16 rateInForce = block.timestamp < effectiveAt ? 1000 : scheduledRate;
    if (newRate == rateInForce) {
      vm.expectRevert(IGhoStewardBase.NoChange.selector);
    }
    vm.prank(riskCouncil);
    steward.updateTargetRate(newRate, (block.timestamp + 5 days).toUint40());
  }

  // ========================================
  // CANCEL
  // ========================================

  function test_cancelTargetRate() public {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);
    (uint120 rawIndex, uint40 rawLastUpdate, uint16 rawRate, , ) = _rawStorage(sgho);

    vm.warp(block.timestamp + 1 days);
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.PendingTargetRateCancelled(2000, effectiveAt);
    vm.expectEmit(true, true, true, true, address(steward));
    emit IsGhoSteward.TargetRateCancelled(riskCouncil);
    vm.prank(riskCouncil);
    steward.cancelTargetRate();

    // The pending update is gone and the checkpoint is untouched
    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 0, 'Pending rate not cleared');
    assertEq(pendingEffectiveAt, 0, 'Pending timestamp not cleared');
    assertEq(
      _encodeRawStorage(sgho),
      abi.encode(rawIndex, rawLastUpdate, rawRate, uint40(0), uint16(0)),
      'Cancel must only clear the pending update'
    );

    // Accrual is exactly as if nothing had been scheduled
    vm.warp(effectiveAt + 365 days);
    assertEq(sgho.targetRate(), 1000, 'Cancelled rate applied');
    assertEq(
      sgho.convertToAssets(RAY),
      _emulateYieldIndex(rawIndex, 1000, block.timestamp - rawLastUpdate),
      'Accrual differs from never scheduling'
    );
  }

  function test_revert_cancelTargetRate_notRiskCouncil(address caller) public {
    vm.assume(caller != riskCouncil);
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, (block.timestamp + 10 days).toUint40());

    vm.expectRevert(_craftError(caller, RISK_COUNCIL_ROLE));
    vm.prank(caller);
    steward.cancelTargetRate();
  }

  /// @dev The steward needs `RATE_CANCELLER_ROLE` on sGho to cancel
  function test_revert_cancelTargetRate_stewardNotRateCanceller() public {
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, (block.timestamp + 5 days).toUint40());
    sgho.revokeRole(sgho.RATE_CANCELLER_ROLE(), address(steward));

    vm.expectRevert(_craftError(address(steward), sgho.RATE_CANCELLER_ROLE()));
    vm.prank(riskCouncil);
    steward.cancelTargetRate();
  }

  function test_revert_cancelTargetRate_nothingPending() public {
    vm.expectRevert(IsGho.NoPendingTargetRate.selector);
    vm.prank(riskCouncil);
    steward.cancelTargetRate();
  }

  /// @dev A due update is effective even before sGho persists it, so it cannot be cancelled
  function test_revert_cancelTargetRate_alreadyEffective() public {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt);
    vm.expectRevert(IsGho.NoPendingTargetRate.selector);
    vm.prank(riskCouncil);
    steward.cancelTargetRate();

    // Persisted by a deposit, still not cancellable
    vm.warp(effectiveAt + 1 days);
    vm.prank(user1);
    sgho.deposit(1 ether, user1);
    vm.expectRevert(IsGho.NoPendingTargetRate.selector);
    vm.prank(riskCouncil);
    steward.cancelTargetRate();
    assertEq(sgho.targetRate(), 2000, 'Effective rate lost');
  }

  function test_cancelTargetRate_thenReschedule() public {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.startPrank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);
    steward.cancelTargetRate();
    skip(MIN_RATE_DELAY);
    steward.updateTargetRate(3000, effectiveAt);
    vm.stopPrank();

    vm.warp(effectiveAt);
    assertEq(sgho.targetRate(), 3000, 'Rescheduled rate not applied');
  }

  // ========================================
  // SUPPLY CAP
  // ========================================

  /// @dev The supply cap can be doubled in one update
  function test_updateSupplyCap_doubled() public {
    assertEq(sgho.supplyCap(), SUPPLY_CAP_UNITS);
    uint256 newSupplyCap = uint256(SUPPLY_CAP_UNITS) * 2;

    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.SupplyCapUpdated(newSupplyCap);
    vm.expectEmit(true, true, true, true, address(steward));
    emit IsGhoSteward.SupplyCapUpdated(riskCouncil, newSupplyCap);
    vm.prank(riskCouncil);
    steward.updateSupplyCap(newSupplyCap);

    assertEq(sgho.supplyCap(), newSupplyCap, 'Supply cap not updated');
    assertEq(steward.getSupplyCapLastUpdated(), block.timestamp, 'Timestamp not recorded');
    assertEq(steward.getFundingLastUpdated(), 0, 'Funding timestamp must not change');
  }

  function test_revert_updateSupplyCap_maxChange() public {
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    vm.prank(riskCouncil);
    steward.updateSupplyCap(uint256(SUPPLY_CAP_UNITS) * 2 + 1);

    assertEq(sgho.supplyCap(), SUPPLY_CAP_UNITS, 'Supply cap must not change');
    assertEq(steward.getSupplyCapLastUpdated(), 0, 'Timestamp must not be recorded');
  }

  function test_updateSupplyCap_withinMaxChange_fuzz(uint256 newSupplyCap) public {
    newSupplyCap = bound(newSupplyCap, 0, uint256(SUPPLY_CAP_UNITS) * 2);
    vm.assume(newSupplyCap != SUPPLY_CAP_UNITS);

    vm.prank(riskCouncil);
    steward.updateSupplyCap(newSupplyCap);

    assertEq(sgho.supplyCap(), newSupplyCap, 'Supply cap not updated');
    assertEq(steward.getSupplyCapLastUpdated(), block.timestamp, 'Timestamp not recorded');
  }

  function test_revert_updateSupplyCap_maxChange_fuzz(uint256 newSupplyCap) public {
    newSupplyCap = bound(newSupplyCap, uint256(SUPPLY_CAP_UNITS) * 2 + 1, type(uint256).max);

    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    vm.prank(riskCouncil);
    steward.updateSupplyCap(newSupplyCap);
  }

  /// @dev A supply cap of 0 is allowed, and the steward cannot raise it afterwards
  function test_updateSupplyCap_zero() public {
    vm.prank(riskCouncil);
    steward.updateSupplyCap(0);
    assertEq(sgho.supplyCap(), 0, 'Supply cap not set to 0');

    vm.warp(block.timestamp + 36 hours);
    vm.expectRevert(IGhoStewardBase.UpdateFromZeroNotAllowed.selector);
    vm.prank(riskCouncil);
    steward.updateSupplyCap(1);
  }

  /// @dev A second update is allowed exactly the minimum delay after the last one
  function test_revert_updateSupplyCap_debounce() public {
    uint256 firstSupplyCap = uint256(SUPPLY_CAP_UNITS) * 2;
    uint256 secondSupplyCap = firstSupplyCap * 2;
    vm.prank(riskCouncil);
    steward.updateSupplyCap(firstSupplyCap);
    uint256 firstUpdate = block.timestamp;

    vm.warp(firstUpdate + 36 hours - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    vm.prank(riskCouncil);
    steward.updateSupplyCap(secondSupplyCap);
    assertEq(steward.getSupplyCapLastUpdated(), firstUpdate, 'Timestamp must not change');

    vm.warp(firstUpdate + 36 hours);
    vm.prank(riskCouncil);
    steward.updateSupplyCap(secondSupplyCap);
    assertEq(sgho.supplyCap(), secondSupplyCap, 'Supply cap not updated');
    assertEq(steward.getSupplyCapLastUpdated(), block.timestamp, 'Timestamp not recorded');
  }

  function test_revert_updateSupplyCap_unchanged() public {
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    vm.prank(riskCouncil);
    steward.updateSupplyCap(SUPPLY_CAP_UNITS);
  }

  function test_revert_updateSupplyCap_afterRoleRevoked() public {
    vm.prank(governance);
    steward.revokeRole(RISK_COUNCIL_ROLE, riskCouncil);

    vm.expectRevert(_craftError(riskCouncil, RISK_COUNCIL_ROLE));
    vm.prank(riskCouncil);
    steward.updateSupplyCap(uint256(SUPPLY_CAP_UNITS) * 2);
  }

  /// @dev A supply cap above `uint40` is within range only when the current one is near the top
  function test_revert_updateSupplyCap_aboveUint40(uint256 newSupplyCap) public {
    sgho.grantRole(sgho.YIELD_MANAGER_ROLE(), address(this));
    sgho.setSupplyCap(type(uint40).max);
    newSupplyCap = bound(
      newSupplyCap,
      uint256(type(uint40).max) + 1,
      uint256(type(uint40).max) * 2
    );

    vm.expectRevert(
      abi.encodeWithSignature('SafeCastOverflowedUintDowncast(uint8,uint256)', 40, newSupplyCap)
    );
    vm.prank(riskCouncil);
    steward.updateSupplyCap(newSupplyCap);
  }

  function test_revert_updateSupplyCap_notInRange() public {
    IsGhoSteward.SupplyCapConfig memory config = _supplyCapConfig();
    (config.supplyCap.minValue, config.supplyCap.maxValue) = (
      SUPPLY_CAP_UNITS - 10,
      SUPPLY_CAP_UNITS + 10
    );
    vm.prank(governance);
    steward.setSupplyCapConfig(config);

    vm.startPrank(riskCouncil);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    steward.updateSupplyCap(SUPPLY_CAP_UNITS - 11);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    steward.updateSupplyCap(SUPPLY_CAP_UNITS + 11);
    steward.updateSupplyCap(SUPPLY_CAP_UNITS + 10);
    vm.stopPrank();
  }

  // ========================================
  // LIMITS
  // ========================================

  function test_setTargetRateConfig() public {
    IsGhoSteward.TargetRateConfig memory config = _targetRateConfig();
    config.minDelay = 1 days;
    config.targetRate.maxAbsoluteChange = 200;

    vm.expectEmit(address(steward));
    emit IsGhoSteward.TargetRateConfigUpdated(config);
    vm.prank(governance);
    steward.setTargetRateConfig(config);

    assertEq(abi.encode(steward.getTargetRateConfig()), abi.encode(config));
  }

  function test_setSupplyCapConfig() public {
    IsGhoSteward.SupplyCapConfig memory config = _supplyCapConfig();
    config.supplyCap.minValue = 5;

    vm.expectEmit(address(steward));
    emit IsGhoSteward.SupplyCapConfigUpdated(config);
    vm.prank(governance);
    steward.setSupplyCapConfig(config);

    assertEq(abi.encode(steward.getSupplyCapConfig()), abi.encode(config));
  }

  function test_setConfig_keepsDelay() public {
    vm.prank(riskCouncil);
    steward.updateSupplyCap(SUPPLY_CAP_UNITS + 1);
    uint40 effectiveAt = (vm.getBlockTimestamp() + 5 days).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(1001, effectiveAt);
    _setLimits(steward);

    assertEq(steward.getSupplyCapLastUpdated(), vm.getBlockTimestamp());
    assertEq(steward.getTargetRateLastUpdated(), vm.getBlockTimestamp());
    vm.startPrank(riskCouncil);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    steward.updateSupplyCap(SUPPLY_CAP_UNITS + 2);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    steward.updateTargetRate(1002, effectiveAt);
    vm.stopPrank();
  }

  function test_revert_setConfig_notAdmin() public {
    bytes memory err = _craftError(riskCouncil, DEFAULT_ADMIN_ROLE);
    vm.startPrank(riskCouncil);
    vm.expectRevert(err);
    steward.setTargetRateConfig(_targetRateConfig());
    vm.expectRevert(err);
    steward.setSupplyCapConfig(_supplyCapConfig());
    vm.stopPrank();
  }

  function test_revert_setConfig_minAboveMax() public {
    IsGhoSteward.TargetRateConfig memory targetRate = _targetRateConfig();
    (targetRate.targetRate.minValue, targetRate.targetRate.maxValue) = (2, 1);
    IsGhoSteward.SupplyCapConfig memory supplyCap = _supplyCapConfig();
    (supplyCap.supplyCap.minValue, supplyCap.supplyCap.maxValue) = (2, 1);

    vm.startPrank(governance);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    steward.setTargetRateConfig(targetRate);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    steward.setSupplyCapConfig(supplyCap);
    vm.stopPrank();
  }

  function test_revert_update_withoutLimits() public {
    sGhoSteward newSteward = _deploySteward({
      owner: governance,
      sGhoAddress: address(sgho),
      collectorAddress: collector
    });
    vm.startPrank(riskCouncil);
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    newSteward.updateTargetRate(1001, (vm.getBlockTimestamp() + 5 days).toUint40());
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    newSteward.updateSupplyCap(SUPPLY_CAP_UNITS + 1);
    vm.stopPrank();
  }

  // ========================================
  // PAUSE
  // ========================================

  function test_pause() public {
    uint40 effectiveAt = (vm.getBlockTimestamp() + 5 days).toUint40();
    address[2] memory callers = [governance, guardian];
    for (uint256 i = 0; i < callers.length; i++) {
      vm.prank(callers[i]);
      steward.pause();

      vm.startPrank(riskCouncil);
      vm.expectRevert(Pausable.EnforcedPause.selector);
      steward.updateTargetRate(2000, effectiveAt);
      vm.expectRevert(Pausable.EnforcedPause.selector);
      steward.updateSupplyCap(SUPPLY_CAP_UNITS + 1);
      vm.stopPrank();

      vm.prank(callers[i]);
      steward.unpause();
    }

    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, effectiveAt);
  }

  /// @dev Cancelling only keeps the current rate, so the pause does not block it
  function test_cancelTargetRate_whenPaused() public {
    vm.prank(riskCouncil);
    steward.updateTargetRate(2000, (vm.getBlockTimestamp() + 5 days).toUint40());
    vm.prank(guardian);
    steward.pause();

    vm.prank(riskCouncil);
    steward.cancelTargetRate();

    (, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingEffectiveAt, 0, 'Pending update not cleared');
  }

  function test_revert_pause_notGuardian() public {
    bytes memory err = _craftError(riskCouncil, STEWARD_GUARDIAN_ROLE);
    vm.startPrank(riskCouncil);
    vm.expectRevert(err);
    steward.pause();
    vm.expectRevert(err);
    steward.unpause();
    vm.stopPrank();
  }

  // ========================================
  // MULTI-CHAIN
  // ========================================

  /// @dev A new chain cold-started from a live checkpoint, rate included, stays in sync with no
  /// steward call of its own; the first rate change scheduled on both stewards keeps them in sync.
  function test_coldStart_staysInSyncThroughMirroredUpdate() public {
    vm.warp(block.timestamp + 180 days);
    (sGho l2, sGhoSteward l2Steward) = _coldStartFrom(sgho);
    assertEq(l2.convertToAssets(RAY), sgho.convertToAssets(RAY), 'Not in sync at deployment');

    vm.warp(block.timestamp + 100 days);
    assertEq(l2.convertToAssets(RAY), sgho.convertToAssets(RAY), 'Diverged before any update');

    // One rate change scheduled on both stewards at the same effectiveAt, executed 12h apart
    uint256 checkpointIndex = sgho.yieldIndex();
    uint256 checkpointTime = sgho.lastUpdate();
    uint40 effectiveAt = (block.timestamp + 6 days).toUint40();
    vm.prank(riskCouncil);
    steward.updateTargetRate(1500, effectiveAt);
    vm.warp(block.timestamp + 12 hours);
    vm.prank(riskCouncil);
    l2Steward.updateTargetRate(1500, effectiveAt);

    vm.warp(effectiveAt + 365 days);
    uint256 expectedIndex = _emulateYieldIndex(
      _emulateYieldIndex(checkpointIndex, 1000, effectiveAt - checkpointTime),
      1500,
      365 days
    );
    assertEq(sgho.convertToAssets(RAY), expectedIndex, 'Source index off spec');
    assertEq(l2.convertToAssets(RAY), expectedIndex, 'L2 index off spec');
    assertEq(l2.targetRate(), 1500, 'L2 rate not applied');
  }

  /// @dev Setting a rate through the new chain's steward on its own checkpoints that chain only,
  /// so it accrues on a different base than the source from then on.
  function test_coldStart_standaloneStewardUpdateDesyncs() public {
    vm.warp(block.timestamp + 180 days);
    (sGho l2, sGhoSteward l2Steward) = _coldStartFrom(sgho);

    uint40 effectiveAt = (block.timestamp + 5 days).toUint40();
    vm.prank(riskCouncil);
    l2Steward.updateTargetRate(1200, effectiveAt);

    vm.warp(effectiveAt + 365 days);
    assertTrue(
      l2.convertToAssets(RAY) != sgho.convertToAssets(RAY),
      'A standalone update must desync'
    );
  }

  /// @dev Two chains receive the same steward calls at skewed times, each strictly before the
  /// effective timestamp and after the previous one, including cancels. Both chains accept or
  /// both reject every call, and their indexes match each other and the schedule.
  function test_stewards_crossChain_fuzz(uint256 seed) public {
    (sGho l2, sGhoSteward l2Steward) = _coldStartFrom(sgho);
    uint256 expectedIndex = sgho.yieldIndex();
    uint256 from = sgho.lastUpdate();
    uint16 rate = sgho.targetRate();

    for (uint256 k = 0; k < 5; k++) {
      uint256 roundSeed = uint256(keccak256(abi.encode(seed, k)));
      uint256 effectiveAt = block.timestamp + 5 days + bound(roundSeed, 2, 90 days);
      // One in three rounds repeats the rate in force, which both stewards must reject
      uint16 newRate = (roundSeed >> 64) % 3 == 0
        ? rate
        : (bound(roundSeed >> 128, 0, MAX_SAFE_RATE)).toUint16();

      bool applied = _crossChainRound({
        l2Steward: l2Steward,
        roundSeed: roundSeed,
        newRate: newRate,
        effectiveAt: effectiveAt,
        rateInForce: rate
      });

      vm.warp(effectiveAt);
      if (applied) {
        expectedIndex = _emulateYieldIndex(expectedIndex, rate, effectiveAt - from);
        from = effectiveAt;
        rate = newRate;
      }
      vm.warp(effectiveAt + bound(roundSeed >> 160, 0, 30 days));
      uint256 live = _emulateYieldIndex(expectedIndex, rate, block.timestamp - from);
      assertEq(sgho.convertToAssets(RAY), live, 'Source index off spec');
      assertEq(l2.convertToAssets(RAY), live, 'L2 index off spec');
    }
  }

  /// @dev Runs one round of mirrored steward calls and returns whether the update stays scheduled.
  /// One in three accepted updates is then cancelled on both chains, at skewed times after both
  /// executions and before it is effective.
  function _crossChainRound(
    sGhoSteward l2Steward,
    uint256 roundSeed,
    uint16 newRate,
    uint256 effectiveAt,
    uint16 rateInForce
  ) internal returns (bool) {
    // Both executions keep at least `MINIMUM_RATE_DELAY` before the effective timestamp
    uint256 window = effectiveAt - 5 days - block.timestamp;
    uint256 execA = block.timestamp + ((roundSeed >> 32) % window);
    uint256 execB = block.timestamp + ((roundSeed >> 96) % window);

    bool acceptedA;
    bool acceptedB;
    if (execA <= execB) {
      acceptedA = _stewardCallAt(steward, newRate, effectiveAt, execA);
      acceptedB = _stewardCallAt(l2Steward, newRate, effectiveAt, execB);
    } else {
      acceptedB = _stewardCallAt(l2Steward, newRate, effectiveAt, execB);
      acceptedA = _stewardCallAt(steward, newRate, effectiveAt, execA);
    }
    assertEq(acceptedA, acceptedB, 'Chains disagreed on the same call');
    assertEq(acceptedA, newRate != rateInForce, 'Same-rate rule not applied');
    if (!acceptedA || (roundSeed >> 200) % 3 != 0) return acceptedA;

    uint256 lastExec = execA > execB ? execA : execB;
    uint256 cancelA = lastExec + ((roundSeed >> 208) % (effectiveAt - lastExec));
    uint256 cancelB = lastExec + ((roundSeed >> 216) % (effectiveAt - lastExec));
    if (cancelA <= cancelB) {
      _stewardCancelAt(steward, cancelA);
      _stewardCancelAt(l2Steward, cancelB);
    } else {
      _stewardCancelAt(l2Steward, cancelB);
      _stewardCancelAt(steward, cancelA);
    }
    return false;
  }

  // ========================================
  // HELPERS
  // ========================================

  /// @dev Calls the steward at `timestamp` and returns whether it accepted the update.
  function _stewardCallAt(
    sGhoSteward target,
    uint16 rate,
    uint256 effectiveAt,
    uint256 timestamp
  ) internal returns (bool accepted) {
    vm.warp(timestamp);
    vm.prank(riskCouncil);
    try target.updateTargetRate(rate, effectiveAt.toUint40()) {
      accepted = true;
    } catch (bytes memory reason) {
      assertEq(bytes4(reason), IGhoStewardBase.NoChange.selector, 'Unexpected revert');
    }
  }

  function _encodeRawStorage(sGho target) internal view returns (bytes memory) {
    (
      uint120 index,
      uint40 lastUpdate_,
      uint16 rate,
      uint40 pendingEffectiveAt,
      uint16 pendingRate
    ) = _rawStorage(target);
    return abi.encode(index, lastUpdate_, rate, pendingEffectiveAt, pendingRate);
  }

  function _stewardCancelAt(sGhoSteward target, uint256 timestamp) internal {
    vm.warp(timestamp);
    vm.prank(riskCouncil);
    target.cancelTargetRate();
  }

  function _craftError(address account, bytes32 role) internal pure returns (bytes memory) {
    return
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        account,
        role
      );
  }

  function _coldStartFrom(sGho source) internal returns (sGho l2, sGhoSteward l2Steward) {
    l2 = _deploySGho(
      source.yieldIndex().toUint120(),
      source.lastUpdate().toUint40(),
      source.targetRate()
    );
    l2Steward = _deploySteward({
      owner: governance,
      sGhoAddress: address(l2),
      collectorAddress: collector
    });
    _setLimits(l2Steward);
    l2.grantRole(l2.YIELD_MANAGER_ROLE(), address(l2Steward));
    l2.grantRole(l2.RATE_CANCELLER_ROLE(), address(l2Steward));
  }

  /// @dev The target rate only has a minimal delay here, tests that need limits set them
  function _targetRateConfig() internal pure returns (IsGhoSteward.TargetRateConfig memory) {
    return
      IsGhoSteward.TargetRateConfig({
        minDelay: MIN_RATE_DELAY,
        targetRate: ParamLimits.AbsoluteLimits({
          maxAbsoluteChange: NO_LIMIT,
          minValue: 0,
          maxValue: NO_LIMIT
        })
      });
  }

  function _supplyCapConfig() internal pure returns (IsGhoSteward.SupplyCapConfig memory) {
    return
      IsGhoSteward.SupplyCapConfig({
        minDelay: 36 hours,
        supplyCap: ParamLimits.RelativeLimits({
          maxPercentChange: 100_00,
          minValue: 0,
          maxValue: NO_LIMIT
        })
      });
  }

  function _setLimits(sGhoSteward target) internal {
    vm.startPrank(governance);
    target.setTargetRateConfig(_targetRateConfig());
    target.setSupplyCapConfig(_supplyCapConfig());
    vm.stopPrank();
  }

  function _deploySteward(
    address owner,
    address sGhoAddress,
    address collectorAddress
  ) internal returns (sGhoSteward) {
    return
      new sGhoSteward({
        admin: owner,
        guardian: guardian,
        riskCouncil: riskCouncil,
        sGho: sGhoAddress,
        collector: collectorAddress
      });
  }
}
