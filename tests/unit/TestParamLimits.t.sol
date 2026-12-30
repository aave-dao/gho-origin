// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Test} from 'forge-std/Test.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

contract ParamLimitsHarness {
  using ParamLimits for ParamLimits.RelativeLimits;
  using ParamLimits for ParamLimits.AbsoluteLimits;

  function validateDelay(uint40 lastUpdated, uint40 minDelay) external view {
    ParamLimits.validateDelay({lastUpdated: lastUpdated, minDelay: minDelay});
  }

  function validateRange(uint256 value, uint256 minValue, uint256 maxValue) external pure {
    ParamLimits.validateLimits({minValue: minValue, maxValue: maxValue});
    ParamLimits.validateRange({value: value, minValue: minValue, maxValue: maxValue});
  }

  function validateRelative(
    ParamLimits.RelativeLimits calldata limits,
    uint256 currentValue,
    uint256 newValue
  ) external pure {
    limits.validateLimits();
    limits.validateUpdate({currentValue: currentValue, newValue: newValue});
  }

  function validateAbsolute(
    ParamLimits.AbsoluteLimits calldata limits,
    uint256 currentValue,
    uint256 newValue
  ) external pure {
    limits.validateLimits();
    limits.validateUpdate({currentValue: currentValue, newValue: newValue});
  }
}

contract TestParamLimits is Test {
  ParamLimitsHarness internal HARNESS = new ParamLimitsHarness();

  function testMaxPercentChange() public {
    ParamLimits.RelativeLimits memory limits = ParamLimits.RelativeLimits({
      maxPercentChange: 10_00,
      minValue: 0,
      maxValue: 2000
    });
    HARNESS.validateRelative(limits, 1000, 1100);
    HARNESS.validateRelative(limits, 1000, 900);
    // the change follows the current value
    HARNESS.validateRelative(limits, 500, 550);

    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateRelative(limits, 1000, 1101);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateRelative(limits, 1000, 899);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateRelative(limits, 500, 551);
  }

  /// @dev 10% of 1005 is 100.5, rounded down to 100
  function testMaxPercentChangeRoundsDown() public {
    ParamLimits.RelativeLimits memory limits = ParamLimits.RelativeLimits({
      maxPercentChange: 10_00,
      minValue: 0,
      maxValue: 2000
    });
    HARNESS.validateRelative(limits, 1005, 1105);
    HARNESS.validateRelative(limits, 1005, 905);

    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateRelative(limits, 1005, 1106);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateRelative(limits, 1005, 904);
  }

  function testMaxAbsoluteChange() public {
    ParamLimits.AbsoluteLimits memory limits = ParamLimits.AbsoluteLimits({
      maxAbsoluteChange: 100,
      minValue: 0,
      maxValue: 2000
    });
    HARNESS.validateAbsolute(limits, 1000, 1100);
    HARNESS.validateAbsolute(limits, 1000, 900);
    // the change does not depend on the current value
    HARNESS.validateAbsolute(limits, 0, 100);

    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateAbsolute(limits, 1000, 1101);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateAbsolute(limits, 1000, 899);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    HARNESS.validateAbsolute(limits, 0, 101);
  }

  function testFuzzDelay(uint40 lastUpdated, uint40 minDelay, uint40 elapsed) public {
    vm.warp(uint256(lastUpdated) + elapsed);
    if (minDelay == 0) {
      vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    } else if (elapsed < minDelay) {
      vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    }
    HARNESS.validateDelay(lastUpdated, minDelay);
  }

  function testRevertDelayNotSet() public {
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    HARNESS.validateDelay({lastUpdated: 0, minDelay: 0});
  }

  function testFuzzRange(uint256 value, uint256 minValue, uint256 maxValue) public {
    if (minValue > maxValue) {
      vm.expectRevert(ParamLimits.InvalidLimits.selector);
    } else if (value < minValue || value > maxValue) {
      vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    }
    HARNESS.validateRange(value, minValue, maxValue);
  }

  /// @dev Whatever the update, it either respects the limits or reverts
  function testFuzzRelative(
    ParamLimits.RelativeLimits memory limits,
    uint128 currentValue,
    uint128 newValue
  ) public {
    limits.maxPercentChange = uint128(bound(limits.maxPercentChange, 0, 1000_00));
    _expectResult({
      minValue: limits.minValue,
      maxValue: limits.maxValue,
      maxChange: (uint256(currentValue) * limits.maxPercentChange) / 100_00,
      currentValue: currentValue,
      newValue: newValue
    });
    HARNESS.validateRelative(limits, currentValue, newValue);
  }

  /// @dev Whatever the update, it either respects the limits or reverts
  function testFuzzAbsolute(
    ParamLimits.AbsoluteLimits memory limits,
    uint128 currentValue,
    uint128 newValue
  ) public {
    _expectResult({
      minValue: limits.minValue,
      maxValue: limits.maxValue,
      maxChange: limits.maxAbsoluteChange,
      currentValue: currentValue,
      newValue: newValue
    });
    HARNESS.validateAbsolute(limits, currentValue, newValue);
  }

  function _expectResult(
    uint256 minValue,
    uint256 maxValue,
    uint256 maxChange,
    uint256 currentValue,
    uint256 newValue
  ) internal {
    if (minValue > maxValue) {
      vm.expectRevert(ParamLimits.InvalidLimits.selector);
    } else if (newValue > currentValue + maxChange || newValue + maxChange < currentValue) {
      vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    } else if (newValue < minValue || newValue > maxValue) {
      vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    }
  }
}
