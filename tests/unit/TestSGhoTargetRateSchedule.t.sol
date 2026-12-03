// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import './TestSGhoBase.t.sol';
import {ERC1967Utils} from 'openzeppelin-contracts/contracts/proxy/ERC1967/ERC1967Utils.sol';

contract TestSGhoTargetRateSchedule is TestSGhoBase {
  using SafeCast for uint256;

  // ========================================
  // SCHEDULING
  // ========================================

  function test_schedule_storesPendingWithoutCheckpoint() external {
    uint256 indexBefore = sgho.yieldIndex();
    uint256 lastUpdateBefore = sgho.lastUpdate();
    uint40 effectiveAt = (block.timestamp + 1 days).toUint40();

    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 2000, 'Pending rate not stored');
    assertEq(pendingEffectiveAt, effectiveAt, 'Pending effective timestamp not stored');

    // Current rate and checkpoint are untouched until the update is effective
    assertEq(sgho.targetRate(), 1000, 'Current rate must not change on scheduling');
    assertEq(sgho.yieldIndex(), indexBefore, 'Index must not be checkpointed on scheduling');
    assertEq(sgho.lastUpdate(), lastUpdateBefore, 'lastUpdate must not change on scheduling');
  }

  /// @dev The scheduled update stops being pending exactly at its effective timestamp
  function test_pendingTargetRate_atEffectiveTimestamp() external {
    uint40 effectiveAt = (block.timestamp + 1 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt - 1);
    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 2000, 'Pending rate before the effective timestamp');
    assertEq(pendingEffectiveAt, effectiveAt, 'Pending timestamp before the effective timestamp');
    assertEq(sgho.targetRate(), 1000, 'Current rate before the effective timestamp');

    vm.warp(effectiveAt);
    (pendingRate, pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 0, 'Pending rate at the effective timestamp');
    assertEq(pendingEffectiveAt, 0, 'Pending timestamp at the effective timestamp');
    assertEq(sgho.targetRate(), 2000, 'Current rate at the effective timestamp');
  }

  function test_schedule_event() external {
    uint40 effectiveAt = (block.timestamp + 1 days).toUint40();
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.TargetRateScheduled(2000, effectiveAt);
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);
  }

  function test_revert_schedule_notYieldManager() external {
    vm.startPrank(user1);
    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        user1,
        sgho.YIELD_MANAGER_ROLE()
      )
    );
    sgho.setTargetRate(2000, (block.timestamp + 1 days).toUint40());
    vm.stopPrank();
  }

  function test_revert_schedule_maxRateExceeded() external {
    vm.prank(yManager);
    vm.expectRevert(IsGho.MaxRateExceeded.selector);
    sgho.setTargetRate(MAX_SAFE_RATE + 1, (block.timestamp + 1 days).toUint40());
  }

  function test_revert_schedule_effectiveTimestampInPast() external {
    vm.prank(yManager);
    vm.expectRevert(IsGho.EffectiveTimestampInPast.selector);
    sgho.setTargetRate(2000, (block.timestamp - 1).toUint40());
  }

  function test_schedule_effectiveAtNow_appliesImmediately() external {
    vm.warp(block.timestamp + 30 days);
    uint256 expectedIndex = _emulateYieldIndex(sgho.yieldIndex(), 1000, 30 days);

    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.TargetRateScheduled(2000, block.timestamp);
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.YieldUpdated(expectedIndex, 2000, block.timestamp);
    vm.prank(yManager);
    sgho.setTargetRate(2000, block.timestamp.toUint40());

    assertEq(sgho.targetRate(), 2000, 'Rate not applied immediately');
    assertEq(sgho.yieldIndex(), expectedIndex, 'Index not checkpointed at the old rate');
    assertEq(sgho.lastUpdate(), block.timestamp, 'lastUpdate not advanced');
    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 0, 'No pending rate expected');
    assertEq(pendingEffectiveAt, 0, 'No pending timestamp expected');
  }

  function test_schedule_effectiveAtMaxUint40() external {
    vm.prank(yManager);
    sgho.setTargetRate(2000, type(uint40).max);

    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 2000, 'Pending rate not stored');
    assertEq(pendingEffectiveAt, type(uint40).max, 'Pending effective timestamp not stored');
    assertEq(sgho.targetRate(), 1000, 'Current rate must not change');
  }

  // ========================================
  // ACCRUAL AROUND THE EFFECTIVE TIMESTAMP
  // ========================================

  function test_schedule_rateSwitchesExactlyAtEffectiveTime() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    // One second before: still accruing at the old rate, update still pending
    vm.warp(effectiveAt - 1);
    assertEq(
      sgho.convertToAssets(RAY),
      _emulateYieldIndex(index0, 1000, 10 days - 1),
      'Old rate must apply until the effective timestamp'
    );
    assertEq(sgho.targetRate(), 1000, 'Rate must not switch early');

    // At the effective timestamp: checkpoint at the old rate, new rate in force
    vm.warp(effectiveAt);
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);
    assertEq(sgho.convertToAssets(RAY), indexAtEffective, 'Index at the effective timestamp');
    assertEq(sgho.targetRate(), 2000, 'Rate must switch at the effective timestamp');

    // After: accrues at the new rate from the effective timestamp
    vm.warp(effectiveAt + 5 days);
    assertEq(
      sgho.convertToAssets(RAY),
      _emulateYieldIndex(indexAtEffective, 2000, 5 days),
      'New rate must accrue from the effective timestamp'
    );
  }

  function test_schedule_zeroRate_stopsAccrualAtEffectiveTime() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(0, effectiveAt);

    vm.warp(effectiveAt + 365 days);
    assertEq(
      sgho.convertToAssets(RAY),
      _emulateYieldIndex(index0, 1000, 10 days),
      'Index must freeze at the effective timestamp'
    );
    assertEq(sgho.targetRate(), 0, 'Rate must be zero after the effective timestamp');
  }

  function test_schedule_fromZeroRate() external {
    vm.prank(yManager);
    sgho.setTargetRate(0, block.timestamp.toUint40());
    uint256 index0 = sgho.yieldIndex();

    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(1000, effectiveAt);

    vm.warp(effectiveAt);
    assertEq(sgho.convertToAssets(RAY), index0, 'Index must stay flat at zero rate');

    vm.warp(effectiveAt + 365 days);
    assertEq(
      sgho.convertToAssets(RAY),
      _emulateYieldIndex(index0, 1000, 365 days),
      'Index must accrue from the effective timestamp'
    );
  }

  function test_schedule_gettersReflectDueUpdateBeforePersisting() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 lastUpdateBefore = block.timestamp.toUint40();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 30 days);

    // Getters resolve the due update as if it had been persisted at its effective timestamp
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);
    assertEq(sgho.yieldIndex(), indexAtEffective, 'yieldIndex must reflect the due update');
    assertEq(sgho.lastUpdate(), effectiveAt, 'lastUpdate must reflect the due update');
    assertEq(sgho.targetRate(), 2000, 'targetRate must reflect the due update');
    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 0, 'A due update is no longer pending');
    assertEq(pendingEffectiveAt, 0, 'A due update is no longer pending');

    // While raw storage is untouched (lazy application)
    (uint120 rawIndex, uint40 rawLastUpdate, uint16 rawRate, uint40 rawEffectiveAt, ) = _rawStorage(
      sgho
    );
    assertEq(rawIndex, index0, 'Raw index must be untouched');
    assertEq(rawLastUpdate, lastUpdateBefore, 'Raw lastUpdate must be untouched');
    assertEq(rawRate, 1000, 'Raw rate must be untouched');
    assertEq(rawEffectiveAt, effectiveAt, 'Raw pending timestamp must be untouched');
  }

  function test_schedule_operationsPersistDueUpdate() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.prank(user1);
    sgho.deposit(100 ether, user1);

    vm.warp(effectiveAt + 30 days);
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);

    // Plain transfers are exempt from persisting the due update
    vm.prank(user1);
    sgho.transfer(user2, 1 ether);
    (, , , uint40 rawEffectiveAtAfterTransfer, ) = _rawStorage(sgho);
    assertEq(rawEffectiveAtAfterTransfer, effectiveAt, 'Transfers must not persist the update');

    // The first deposit or withdrawal persists it, checkpointed at its effective timestamp
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.YieldUpdated(indexAtEffective, 2000, effectiveAt);
    vm.prank(user1);
    sgho.withdraw(10 ether, user1, user1);

    (
      uint120 rawIndex,
      uint40 rawLastUpdate,
      uint16 rawRate,
      uint40 rawEffectiveAt,
      uint16 rawPendingRate
    ) = _rawStorage(sgho);
    assertEq(rawIndex, indexAtEffective, 'Index not checkpointed at the effective timestamp');
    assertEq(rawLastUpdate, effectiveAt, 'lastUpdate must be the effective timestamp');
    assertEq(rawRate, 2000, 'Due rate not persisted');
    assertEq(rawEffectiveAt, 0, 'Pending timestamp not cleared');
    assertEq(rawPendingRate, 0, 'Pending rate not cleared');

    // Follow-up operations run on the committed checkpoint, without further writes
    vm.prank(user1);
    sgho.deposit(10 ether, user1);
    (, uint40 rawLastUpdateAfter, , , ) = _rawStorage(sgho);
    assertEq(rawLastUpdateAfter, effectiveAt, 'Operations must not checkpoint at their own time');
  }

  function test_schedule_conversionsUseDueUpdateIndex() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 5 days);
    uint256 liveIndex = _emulateYieldIndex(_emulateYieldIndex(index0, 1000, 10 days), 2000, 5 days);

    vm.prank(user1);
    uint256 shares = sgho.deposit(100 ether, user1);
    assertEq(shares, (100 ether * RAY) / liveIndex, 'Deposit must convert at the live index');
    assertEq(sgho.previewRedeem(shares), (shares * liveIndex) / RAY, 'Redeem preview mismatch');
  }

  // ========================================
  // PERSISTENCE OF A DUE UPDATE
  // ========================================

  function test_schedule_dueUpdatePersistedOnNextImmediateSet() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 30 days);
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);
    uint256 indexNow = _emulateYieldIndex(indexAtEffective, 2000, 30 days);

    // The due update is checkpointed at its effective timestamp, then the new rate at `now`
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.YieldUpdated(indexAtEffective, 2000, effectiveAt);
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.TargetRateScheduled(3000, block.timestamp);
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.YieldUpdated(indexNow, 3000, block.timestamp);
    vm.prank(yManager);
    sgho.setTargetRate(3000, block.timestamp.toUint40());

    (
      uint120 rawIndex,
      uint40 rawLastUpdate,
      uint16 rawRate,
      uint40 rawEffectiveAt,
      uint16 rawPendingRate
    ) = _rawStorage(sgho);
    assertEq(rawIndex, indexNow, 'Index not persisted');
    assertEq(rawLastUpdate, block.timestamp, 'lastUpdate not persisted');
    assertEq(rawRate, 3000, 'Rate not persisted');
    assertEq(rawEffectiveAt, 0, 'Pending timestamp not cleared');
    assertEq(rawPendingRate, 0, 'Pending rate not cleared');
  }

  function test_schedule_dueUpdatePersistedOnNextSchedule() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 30 days);
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);
    uint40 nextEffectiveAt = (block.timestamp + 10 days).toUint40();

    // Scheduling persists the due update at its effective timestamp, without a checkpoint at `now`
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.YieldUpdated(indexAtEffective, 2000, effectiveAt);
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.TargetRateScheduled(3000, nextEffectiveAt);
    vm.prank(yManager);
    sgho.setTargetRate(3000, nextEffectiveAt);

    (
      uint120 rawIndex,
      uint40 rawLastUpdate,
      uint16 rawRate,
      uint40 rawEffectiveAt,
      uint16 rawPendingRate
    ) = _rawStorage(sgho);
    assertEq(rawIndex, indexAtEffective, 'Index not checkpointed at the effective timestamp');
    assertEq(rawLastUpdate, effectiveAt, 'lastUpdate must be the effective timestamp');
    assertEq(rawRate, 2000, 'Due rate not persisted');
    assertEq(rawEffectiveAt, nextEffectiveAt, 'New pending timestamp not stored');
    assertEq(rawPendingRate, 3000, 'New pending rate not stored');
  }

  // ========================================
  // OVERWRITING A PENDING UPDATE
  // ========================================

  function test_schedule_overwritesPendingBeforeEffective() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt1 = (block.timestamp + 10 days).toUint40();
    uint40 effectiveAt2 = (block.timestamp + 20 days).toUint40();

    vm.startPrank(yManager);
    sgho.setTargetRate(2000, effectiveAt1);
    sgho.setTargetRate(3000, effectiveAt2);
    vm.stopPrank();

    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 3000, 'Last scheduled rate must win');
    assertEq(pendingEffectiveAt, effectiveAt2, 'Last scheduled timestamp must win');

    // The overwritten update must never take effect
    vm.warp(effectiveAt1 + 1 days);
    assertEq(sgho.targetRate(), 1000, 'Overwritten update must not take effect');

    vm.warp(effectiveAt2 + 365 days);
    assertEq(
      sgho.convertToAssets(RAY),
      _emulateYieldIndex(_emulateYieldIndex(index0, 1000, 20 days), 3000, 365 days),
      'Accrual must follow the overwriting schedule only'
    );
  }

  function test_cancel_clearsPendingWithoutCheckpoint() external {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);
    (uint120 rawIndex, uint40 rawLastUpdate, uint16 rawRate, , ) = _rawStorage(sgho);

    vm.warp(block.timestamp + 1 days);
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.PendingTargetRateCancelled(2000, effectiveAt);
    vm.prank(yManager);
    sgho.cancelPendingTargetRate();

    (
      uint120 indexAfter,
      uint40 lastUpdateAfter,
      uint16 rateAfter,
      uint40 rawEffectiveAt,
      uint16 rawPendingRate
    ) = _rawStorage(sgho);
    assertEq(indexAfter, rawIndex, 'Cancel checkpointed the index');
    assertEq(lastUpdateAfter, rawLastUpdate, 'Cancel moved the checkpoint');
    assertEq(rateAfter, rawRate, 'Cancel changed the rate');
    assertEq(rawEffectiveAt, 0, 'Pending timestamp not cleared');
    assertEq(rawPendingRate, 0, 'Pending rate not cleared');

    // Accrual is exactly as if nothing had been scheduled
    vm.warp(effectiveAt + 365 days);
    assertEq(sgho.targetRate(), 1000, 'Cancelled rate applied');
    assertEq(
      sgho.convertToAssets(RAY),
      _emulateYieldIndex(rawIndex, 1000, block.timestamp - rawLastUpdate),
      'Accrual differs from never scheduling'
    );
  }

  function test_revert_cancel_notRateCanceller(address caller) external {
    // The proxy admin cannot reach the implementation at all; the truncation reads the address
    address proxyAdmin = address(uint160(uint256(vm.load(address(sgho), ERC1967Utils.ADMIN_SLOT))));
    vm.assume(caller != yManager && caller != rateCanceller && caller != proxyAdmin);
    vm.prank(yManager);
    sgho.setTargetRate(2000, (block.timestamp + 10 days).toUint40());

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        caller,
        sgho.RATE_CANCELLER_ROLE()
      )
    );
    vm.prank(caller);
    sgho.cancelPendingTargetRate();
  }

  /// @dev `YIELD_MANAGER_ROLE` alone does not allow cancelling
  function test_revert_cancel_yieldManagerWithoutRateCancellerRole() external {
    address yieldManagerOnly = makeAddr('yieldManagerOnly');
    sgho.grantRole(sgho.YIELD_MANAGER_ROLE(), yieldManagerOnly);
    vm.prank(yieldManagerOnly);
    sgho.setTargetRate(2000, (block.timestamp + 10 days).toUint40());

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        yieldManagerOnly,
        sgho.RATE_CANCELLER_ROLE()
      )
    );
    vm.prank(yieldManagerOnly);
    sgho.cancelPendingTargetRate();
  }

  /// @dev `RATE_CANCELLER_ROLE` alone allows cancelling an update scheduled by the yield manager
  function test_cancel_byRateCanceller() external {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);
    (uint120 rawIndex, uint40 rawLastUpdate, uint16 rawRate, , ) = _rawStorage(sgho);

    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.PendingTargetRateCancelled(2000, effectiveAt);
    vm.prank(rateCanceller);
    sgho.cancelPendingTargetRate();

    (
      uint120 rawIndexAfter,
      uint40 rawLastUpdateAfter,
      uint16 rawRateAfter,
      uint40 rawEffectiveAt,
      uint16 rawPendingRate
    ) = _rawStorage(sgho);
    assertEq(rawIndexAfter, rawIndex, 'Index must not change');
    assertEq(rawLastUpdateAfter, rawLastUpdate, 'lastUpdate must not change');
    assertEq(rawRateAfter, rawRate, 'Rate must not change');
    assertEq(rawEffectiveAt, 0, 'Pending timestamp not cleared');
    assertEq(rawPendingRate, 0, 'Pending rate not cleared');

    vm.warp(effectiveAt + 1);
    assertEq(sgho.targetRate(), 1000, 'Cancelled rate must not take effect');
  }

  /// @dev `RATE_CANCELLER_ROLE` alone does not allow setting the target rate or the supply cap
  function test_revert_rateCanceller_cannotSetRateOrCap() external {
    bytes memory unauthorized = abi.encodeWithSelector(
      IAccessControl.AccessControlUnauthorizedAccount.selector,
      rateCanceller,
      sgho.YIELD_MANAGER_ROLE()
    );

    vm.expectRevert(unauthorized);
    vm.prank(rateCanceller);
    sgho.setTargetRate(2000, (block.timestamp + 10 days).toUint40());

    vm.expectRevert(unauthorized);
    vm.prank(rateCanceller);
    sgho.setSupplyCap(1);
  }

  function test_revert_cancel_nothingPending() external {
    vm.expectRevert(IsGho.NoPendingTargetRate.selector);
    vm.prank(yManager);
    sgho.cancelPendingTargetRate();
  }

  /// @dev A due update is effective even before it is persisted, so it cannot be cancelled
  function test_revert_cancel_dueOrPersisted() external {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt);
    vm.expectRevert(IsGho.NoPendingTargetRate.selector);
    vm.prank(yManager);
    sgho.cancelPendingTargetRate();

    vm.warp(effectiveAt + 1 days);
    vm.prank(user1);
    sgho.deposit(1 ether, user1);
    vm.expectRevert(IsGho.NoPendingTargetRate.selector);
    vm.prank(yManager);
    sgho.cancelPendingTargetRate();
    assertEq(sgho.targetRate(), 2000, 'Effective rate lost');
  }

  /// @dev A due previous update is persisted by the next schedule, so cancelling the new one
  /// keeps the previous rate in force
  function test_cancel_afterPreviousUpdateApplied() external {
    uint40 effectiveAt1 = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt1);

    vm.warp(effectiveAt1 + 1 days);
    uint40 effectiveAt2 = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(3000, effectiveAt2);
    vm.prank(yManager);
    sgho.cancelPendingTargetRate();

    vm.warp(effectiveAt2 + 1 days);
    assertEq(sgho.targetRate(), 2000, 'Previous rate not kept');
    assertEq(sgho.lastUpdate(), effectiveAt1, 'Checkpoint not at the previous update');
  }

  function test_schedule_immediateSetDiscardsPending() external {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.startPrank(yManager);
    sgho.setTargetRate(2000, effectiveAt);
    sgho.setTargetRate(1500, block.timestamp.toUint40());
    vm.stopPrank();

    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 0, 'Pending rate not discarded');
    assertEq(pendingEffectiveAt, 0, 'Pending timestamp not discarded');
    assertEq(sgho.targetRate(), 1500, 'Immediate rate not applied');

    vm.warp(effectiveAt + 1 days);
    assertEq(sgho.targetRate(), 1500, 'Discarded update must not take effect');
  }

  // ========================================
  // CROSS-CHAIN SYNC PROPERTIES
  // ========================================

  /// @dev Two deployments receiving the same scheduled updates at different execution times
  /// (multi-chain AIP skew) must hold a bit-identical index at all times.
  function test_schedule_crossChainDeterminism() external {
    sGho chainA = _deploySGho();
    sGho chainB = _deploySGho();
    vm.startPrank(yManager);
    chainA.setTargetRate(1000, block.timestamp.toUint40());
    chainB.setTargetRate(1000, block.timestamp.toUint40());
    vm.stopPrank();

    uint40 effectiveAt1 = (block.timestamp + 10 days).toUint40();
    uint40 effectiveAt2 = (block.timestamp + 20 days).toUint40();

    // First AIP: chain A executes 1 day before chain B
    vm.prank(yManager);
    chainA.setTargetRate(2000, effectiveAt1);
    vm.warp(block.timestamp + 1 days);
    vm.prank(yManager);
    chainB.setTargetRate(2000, effectiveAt1);
    _assertInSync(chainA, chainB);

    // A deposit on chain A persists the first update (checkpointed at its effective timestamp,
    // not at the deposit time); chain B stays lazy
    vm.warp(effectiveAt1 + 1 days);
    vm.startPrank(user1);
    gho.approve(address(chainA), type(uint256).max);
    chainA.deposit(1_000 ether, user1);
    vm.stopPrank();
    _assertInSync(chainA, chainB);

    // Second AIP, executed after the first is effective, again at skewed execution times
    vm.prank(yManager);
    chainA.setTargetRate(3000, effectiveAt2);
    _assertInSync(chainA, chainB);
    vm.warp(block.timestamp + 1 days);
    vm.prank(yManager);
    chainB.setTargetRate(3000, effectiveAt2);
    _assertInSync(chainA, chainB);

    // Both chains persisted the first checkpoint at different times, yet raw storage is identical
    (
      uint120 rawIndexA,
      uint40 rawLastUpdateA,
      uint16 rawRateA,
      uint40 rawEffectiveAtA,
      uint16 rawPendingRateA
    ) = _rawStorage(chainA);
    (
      uint120 rawIndexB,
      uint40 rawLastUpdateB,
      uint16 rawRateB,
      uint40 rawEffectiveAtB,
      uint16 rawPendingRateB
    ) = _rawStorage(chainB);
    assertEq(rawIndexA, rawIndexB, 'Raw index diverged');
    assertEq(rawLastUpdateA, rawLastUpdateB, 'Raw lastUpdate diverged');
    assertEq(rawRateA, rawRateB, 'Raw rate diverged');
    assertEq(rawEffectiveAtA, rawEffectiveAtB, 'Raw pending timestamp diverged');
    assertEq(rawPendingRateA, rawPendingRateB, 'Raw pending rate diverged');

    // In sync through the second effective timestamp
    vm.warp(effectiveAt2);
    _assertInSync(chainA, chainB);

    // Third AIP: a same-rate re-schedule also checkpoints, which rounds the index, so it must be
    // mirrored on every chain like any other update
    uint40 effectiveAt3 = (block.timestamp + 30 days).toUint40();
    vm.prank(yManager);
    chainA.setTargetRate(3000, effectiveAt3);
    _assertInSync(chainA, chainB);
    vm.warp(block.timestamp + 1 days);
    vm.prank(yManager);
    chainB.setTargetRate(3000, effectiveAt3);
    _assertInSync(chainA, chainB);

    vm.warp(effectiveAt3 + 365 days);
    _assertInSync(chainA, chainB);
  }

  function test_schedule_crossChainDeterminism_fuzz(
    uint16 rate1,
    uint16 rate2,
    uint32 executionSkew,
    uint32 timeToEffective,
    uint32 timeAfterEffective
  ) external {
    rate1 = (bound(rate1, 0, MAX_SAFE_RATE)).toUint16();
    rate2 = (bound(rate2, 0, MAX_SAFE_RATE)).toUint16();
    timeToEffective = (bound(timeToEffective, 1, 30 days)).toUint32();
    executionSkew = (bound(executionSkew, 0, timeToEffective - 1)).toUint32();
    timeAfterEffective = (bound(timeAfterEffective, 0, 3650 days)).toUint32();

    sGho chainA = _deploySGho();
    sGho chainB = _deploySGho();
    vm.startPrank(yManager);
    chainA.setTargetRate(rate1, block.timestamp.toUint40());
    chainB.setTargetRate(rate1, block.timestamp.toUint40());
    vm.stopPrank();

    // Both chains schedule the same update with the same effective timestamp, at skewed times
    uint40 effectiveAt = (block.timestamp + timeToEffective).toUint40();
    vm.prank(yManager);
    chainA.setTargetRate(rate2, effectiveAt);
    vm.warp(block.timestamp + executionSkew);
    vm.prank(yManager);
    chainB.setTargetRate(rate2, effectiveAt);
    _assertInSync(chainA, chainB);

    vm.warp(effectiveAt + timeAfterEffective);
    // Persist on chain A only (via a same-rate schedule far in the future); chain B stays lazy
    vm.prank(yManager);
    chainA.setTargetRate(rate2, (block.timestamp + 365 days).toUint40());
    _assertInSync(chainA, chainB);

    vm.warp(block.timestamp + 180 days);
    _assertInSync(chainA, chainB);
  }

  /// @dev An overwrite of a pending update must execute on every chain on the same side of the
  /// pending `effectiveAt`. Here both chains overwrite before it and stay in sync.
  function test_schedule_overwriteBeforeEffectiveOnAllChains_staysInSync() external {
    (sGho chainA, sGho chainB) = _deployTwoChainsAt(1000);

    uint40 effectiveAt1 = (block.timestamp + 10 days).toUint40();
    uint40 effectiveAt2 = (block.timestamp + 20 days).toUint40();
    vm.startPrank(yManager);
    chainA.setTargetRate(2000, effectiveAt1);
    chainB.setTargetRate(2000, effectiveAt1);
    vm.stopPrank();

    // The correction executes 2 days and 1 day before effectiveAt1, on chains A and B
    vm.warp(effectiveAt1 - 2 days);
    vm.prank(yManager);
    chainA.setTargetRate(3000, effectiveAt2);
    vm.warp(effectiveAt1 - 1 days);
    vm.prank(yManager);
    chainB.setTargetRate(3000, effectiveAt2);

    vm.warp(effectiveAt1 + 1 days);
    _assertInSync(chainA, chainB);
    assertEq(chainA.targetRate(), 1000, 'Overwritten rate must not apply');

    vm.warp(effectiveAt2 + 365 days);
    _assertInSync(chainA, chainB);
    assertEq(chainA.targetRate(), 3000, 'Correction must apply');
  }

  /// @dev An overwrite that straddles the pending `effectiveAt` desyncs the chains: the chain
  /// executing before it skips the pending rate, the one executing after applies it first.
  function test_schedule_overwriteStraddlingEffectiveAt_desyncs() external {
    (sGho chainA, sGho chainB) = _deployTwoChainsAt(1000);

    uint40 effectiveAt1 = (block.timestamp + 10 days).toUint40();
    uint40 effectiveAt2 = (block.timestamp + 20 days).toUint40();
    vm.startPrank(yManager);
    chainA.setTargetRate(2000, effectiveAt1);
    chainB.setTargetRate(2000, effectiveAt1);
    vm.stopPrank();

    // Chain A executes the correction before effectiveAt1, chain B after it
    vm.warp(effectiveAt1 - 1 days);
    vm.prank(yManager);
    chainA.setTargetRate(3000, effectiveAt2);
    vm.warp(effectiveAt1 + 1 days);
    vm.prank(yManager);
    chainB.setTargetRate(3000, effectiveAt2);

    // Chain A never ran at 2000, chain B did from effectiveAt1
    assertEq(chainA.targetRate(), 1000, 'Chain A must have skipped the pending rate');
    assertEq(chainB.targetRate(), 2000, 'Chain B must have applied the pending rate');
    assertTrue(
      chainA.convertToAssets(RAY) != chainB.convertToAssets(RAY),
      'Chains must have diverged'
    );

    // Both apply 3000 at effectiveAt2, yet the divergence persists
    vm.warp(effectiveAt2 + 30 days);
    assertEq(chainA.targetRate(), chainB.targetRate(), 'Both chains must run the corrected rate');
    assertTrue(
      chainA.convertToAssets(RAY) != chainB.convertToAssets(RAY),
      'Divergence must persist without reconciliation'
    );

    // Chain B ran at the higher pending rate
    assertGt(chainB.convertToAssets(RAY), chainA.convertToAssets(RAY), 'Chain B must be ahead');
  }

  // ========================================
  // ACCRUAL CAP
  // ========================================

  function test_revert_schedule_dueUpdateAfterSegmentAboveCap() external {
    vm.prank(yManager);
    sgho.setTargetRate(MAX_SAFE_RATE, block.timestamp.toUint40());
    vm.prank(user1);
    sgho.deposit(1 ether, user1);

    // 43 years at 50% before the scheduled rate takes over: past the 42-year cap
    uint40 effectiveAt = (block.timestamp + 43 * 365 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(100, effectiveAt);

    vm.warp(effectiveAt + 1 days);
    vm.expectRevert(IsGho.YieldIndexOverflow.selector);
    sgho.convertToAssets(RAY);
    vm.expectRevert(IsGho.YieldIndexOverflow.selector);
    sgho.yieldIndex();
    vm.expectRevert(IsGho.YieldIndexOverflow.selector);
    vm.prank(user1);
    sgho.redeem(1, user1, user1);
  }

  /// @dev The cap applies to each segment between checkpoints, not to the time since the stored one
  function test_schedule_capAppliesPerSegment() external {
    vm.prank(yManager);
    sgho.setTargetRate(MAX_SAFE_RATE, block.timestamp.toUint40());
    uint256 startIndex = sgho.yieldIndex();

    // 30 years at 50%, then 30,000 years at 0.01%, with no checkpoint persisted
    uint40 effectiveAt = (block.timestamp + 30 * 365 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(1, effectiveAt);
    vm.warp(effectiveAt + 30_000 * 365 days);

    uint256 expected = _emulateYieldIndex(
      _emulateYieldIndex(startIndex, MAX_SAFE_RATE, 30 * 365 days),
      1,
      30_000 * 365 days
    );
    assertEq(sgho.convertToAssets(RAY), expected, 'index across both segments');
  }

  function _deployTwoChainsAt(uint16 rate) internal returns (sGho chainA, sGho chainB) {
    chainA = _deploySGho();
    chainB = _deploySGho();
    vm.startPrank(yManager);
    chainA.setTargetRate(rate, block.timestamp.toUint40());
    chainB.setTargetRate(rate, block.timestamp.toUint40());
    vm.stopPrank();
  }

  function _assertInSync(sGho chainA, sGho chainB) internal view {
    assertEq(chainA.convertToAssets(RAY), chainB.convertToAssets(RAY), 'Live index diverged');
    assertEq(chainA.yieldIndex(), chainB.yieldIndex(), 'Checkpoint index diverged');
    assertEq(chainA.lastUpdate(), chainB.lastUpdate(), 'Checkpoint timestamp diverged');
    assertEq(chainA.targetRate(), chainB.targetRate(), 'Rate diverged');
  }

  // ========================================
  // CONTINUITY & CONSISTENCY
  // ========================================

  function test_schedule_indexContinuity_fuzz(uint16 newRate, uint32 timeAfterEffective) external {
    newRate = (bound(newRate, 0, MAX_SAFE_RATE)).toUint16();
    timeAfterEffective = (bound(timeAfterEffective, 1, 365 days)).toUint32();

    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(newRate, effectiveAt);

    vm.warp(effectiveAt - 1);
    uint256 indexJustBefore = sgho.convertToAssets(RAY);
    vm.warp(effectiveAt);
    uint256 indexAtEffective = sgho.convertToAssets(RAY);
    vm.warp(effectiveAt + timeAfterEffective);
    uint256 indexAfter = sgho.convertToAssets(RAY);

    // The index never jumps or decreases across the rate switch
    assertGe(indexAtEffective, indexJustBefore, 'Index decreased at the effective timestamp');
    // At most one second of old-rate growth on the index just before, plus flooring of both
    assertLe(
      indexAtEffective - indexJustBefore,
      _emulateYieldIndex(indexJustBefore, 1000, 1) - indexJustBefore + 2,
      'Index jumped at the effective timestamp'
    );
    assertGe(indexAfter, indexAtEffective, 'Index decreased after the effective timestamp');
  }

  function test_schedule_holderValueGrowsThroughRateSwitch() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    uint256 shares = sgho.balanceOf(user1);

    uint40 effectiveAt = (block.timestamp + 182 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    // 182 days at 10%, then 183 days at 20% compounding on the checkpointed index
    vm.warp(block.timestamp + 365 days);
    uint256 expectedIndex = _emulateYieldIndex(
      _emulateYieldIndex(RAY, 1000, 182 days),
      2000,
      183 days
    );
    assertEq(
      sgho.previewRedeem(shares),
      (shares * expectedIndex) / RAY,
      'Holder value must compound at each rate across the switch'
    );
  }

  // ========================================
  // EVENTS
  // ========================================

  function test_events_schedule() external {
    uint40 effectiveAt = (block.timestamp + 1 days).toUint40();

    vm.recordLogs();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 1, 'Unexpected number of events');
    _assertLog(logs[0], IsGho.TargetRateScheduled.selector, abi.encode(2000, effectiveAt));
  }

  function test_events_immediate() external {
    vm.warp(block.timestamp + 30 days);
    uint256 expectedIndex = _emulateYieldIndex(sgho.yieldIndex(), 1000, 30 days);

    vm.recordLogs();
    vm.prank(yManager);
    sgho.setTargetRate(2000, block.timestamp.toUint40());

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 2, 'Unexpected number of events');
    _assertLog(logs[0], IsGho.TargetRateScheduled.selector, abi.encode(2000, block.timestamp));
    _assertLog(
      logs[1],
      IsGho.YieldUpdated.selector,
      abi.encode(expectedIndex, 2000, block.timestamp)
    );
  }

  /// @dev A second immediate update at the same timestamp emits the same events, with an unchanged index
  function test_events_immediate_sameTimestamp() external {
    vm.warp(block.timestamp + 30 days);
    uint256 expectedIndex = _emulateYieldIndex(sgho.yieldIndex(), 1000, 30 days);
    vm.prank(yManager);
    sgho.setTargetRate(2000, block.timestamp.toUint40());

    vm.recordLogs();
    vm.prank(yManager);
    sgho.setTargetRate(3000, block.timestamp.toUint40());

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 2, 'Unexpected number of events');
    _assertLog(logs[0], IsGho.TargetRateScheduled.selector, abi.encode(3000, block.timestamp));
    _assertLog(
      logs[1],
      IsGho.YieldUpdated.selector,
      abi.encode(expectedIndex, 3000, block.timestamp)
    );
  }

  function test_events_scheduledUpdateAppliedOnDeposit() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 30 days);
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);

    vm.recordLogs();
    vm.prank(user1);
    sgho.deposit(100 ether, user1);

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 1, 'Unexpected number of events');
    _assertLog(
      logs[0],
      IsGho.YieldUpdated.selector,
      abi.encode(indexAtEffective, 2000, effectiveAt)
    );
  }

  function test_events_scheduledUpdateAppliedOnNextSchedule() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 30 days);
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);
    uint40 nextEffectiveAt = (block.timestamp + 10 days).toUint40();

    vm.recordLogs();
    vm.prank(yManager);
    sgho.setTargetRate(3000, nextEffectiveAt);

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 2, 'Unexpected number of events');
    _assertLog(
      logs[0],
      IsGho.YieldUpdated.selector,
      abi.encode(indexAtEffective, 2000, effectiveAt)
    );
    _assertLog(logs[1], IsGho.TargetRateScheduled.selector, abi.encode(3000, nextEffectiveAt));
  }

  function test_events_scheduledUpdateAppliedOnNextImmediate() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(effectiveAt + 30 days);
    uint256 indexAtEffective = _emulateYieldIndex(index0, 1000, 10 days);
    uint256 indexNow = _emulateYieldIndex(indexAtEffective, 2000, 30 days);

    vm.recordLogs();
    vm.prank(yManager);
    sgho.setTargetRate(3000, block.timestamp.toUint40());

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 3, 'Unexpected number of events');
    _assertLog(
      logs[0],
      IsGho.YieldUpdated.selector,
      abi.encode(indexAtEffective, 2000, effectiveAt)
    );
    _assertLog(logs[1], IsGho.TargetRateScheduled.selector, abi.encode(3000, block.timestamp));
    _assertLog(logs[2], IsGho.YieldUpdated.selector, abi.encode(indexNow, 3000, block.timestamp));
  }

  function test_events_overwriteWithSchedule() external {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(block.timestamp + 1 days);
    uint40 nextEffectiveAt = (block.timestamp + 20 days).toUint40();

    vm.recordLogs();
    vm.prank(yManager);
    sgho.setTargetRate(3000, nextEffectiveAt);

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 2, 'Unexpected number of events');
    _assertLog(logs[0], IsGho.PendingTargetRateCancelled.selector, abi.encode(2000, effectiveAt));
    _assertLog(logs[1], IsGho.TargetRateScheduled.selector, abi.encode(3000, nextEffectiveAt));
  }

  function test_events_overwriteWithImmediate() external {
    uint256 index0 = sgho.yieldIndex();
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.warp(block.timestamp + 1 days);
    uint256 indexNow = _emulateYieldIndex(index0, 1000, 1 days);

    vm.recordLogs();
    vm.prank(yManager);
    sgho.setTargetRate(3000, block.timestamp.toUint40());

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 3, 'Unexpected number of events');
    _assertLog(logs[0], IsGho.PendingTargetRateCancelled.selector, abi.encode(2000, effectiveAt));
    _assertLog(logs[1], IsGho.TargetRateScheduled.selector, abi.encode(3000, block.timestamp));
    _assertLog(logs[2], IsGho.YieldUpdated.selector, abi.encode(indexNow, 3000, block.timestamp));
  }

  function test_events_cancel() external {
    uint40 effectiveAt = (block.timestamp + 10 days).toUint40();
    vm.prank(yManager);
    sgho.setTargetRate(2000, effectiveAt);

    vm.recordLogs();
    vm.prank(yManager);
    sgho.cancelPendingTargetRate();

    Vm.Log[] memory logs = _yieldLogs(address(sgho));
    assertEq(logs.length, 1, 'Unexpected number of events');
    _assertLog(logs[0], IsGho.PendingTargetRateCancelled.selector, abi.encode(2000, effectiveAt));
  }
}
