// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import './TestSGhoBase.t.sol';

contract TestSGhoConfig is TestSGhoBase {
  using SafeCast for uint256;

  // ========================================
  // ADMINISTRATIVE FUNCTIONS TESTS
  // ========================================
  function test_setTargetRate_event() external {
    vm.startPrank(yManager);
    uint16 newRate = 2000; // 20% annual rate
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.TargetRateScheduled(newRate, block.timestamp);
    sgho.setTargetRate(newRate, block.timestamp.toUint40());
    vm.stopPrank();
    assertEq(sgho.targetRate(), newRate, 'Target rate should be updated');
  }

  function test_revert_setTargetRate_exceedsMaxRate() external {
    vm.startPrank(yManager);
    uint16 newRate = MAX_SAFE_RATE + 1;
    vm.expectRevert(IsGho.MaxRateExceeded.selector);
    sgho.setTargetRate(newRate, block.timestamp.toUint40());
    vm.stopPrank();
  }

  function test_setTargetRate_atMaxRate() external {
    vm.startPrank(yManager);
    sgho.setTargetRate(MAX_SAFE_RATE, block.timestamp.toUint40());
    vm.stopPrank();
    assertEq(sgho.targetRate(), MAX_SAFE_RATE, 'Target rate should be updated to max rate');
  }

  function test_setSupplyCap_event() external {
    vm.startPrank(yManager);
    uint40 newSupplyCap = 1000;
    vm.expectEmit(true, true, true, true, address(sgho));
    emit IsGho.SupplyCapUpdated(newSupplyCap);
    sgho.setSupplyCap(newSupplyCap);
    vm.stopPrank();
    assertEq(sgho.supplyCap(), newSupplyCap, 'Supply cap should be updated');
  }

  function test_setTargetRate() external {
    uint16 newRate = 2000; // 20% annual rate

    vm.startPrank(yManager);
    sgho.setTargetRate(newRate, block.timestamp.toUint40());
    vm.stopPrank();

    assertEq(sgho.targetRate(), newRate, 'Target rate not set correctly');
  }

  function test_revert_setTargetRate_notYieldManager() external {
    uint16 newRate = 2000; // 20% annual rate

    vm.startPrank(user1);
    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        user1,
        sgho.YIELD_MANAGER_ROLE()
      )
    );
    sgho.setTargetRate(newRate, block.timestamp.toUint40());
    vm.stopPrank();
  }

  function test_revert_setTargetRate_rateGreaterThanMaxRate() external {
    uint16 newRate = 5001; // 50.01% annual rate
    vm.startPrank(yManager);
    vm.expectRevert(IsGho.MaxRateExceeded.selector);
    sgho.setTargetRate(newRate, block.timestamp.toUint40());
    vm.stopPrank();
  }

  function test_revert_setSupplyCap_notYieldManager() external {
    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        user1,
        sgho.YIELD_MANAGER_ROLE()
      )
    );
    vm.prank(user1);
    sgho.setSupplyCap(1000);
  }
}
