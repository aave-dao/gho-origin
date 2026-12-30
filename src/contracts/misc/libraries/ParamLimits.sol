// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {PercentageMath} from 'aave-v3-origin/contracts/protocol/libraries/math/PercentageMath.sol';

/**
 * @title ParamLimits
 * @author Aave Labs
 * @notice Validates the changes of a parameter against the limits set for it
 */
library ParamLimits {
  using PercentageMath for uint256;

  /// @dev Limits of a parameter that changes by a percentage, in bps of its current value
  struct RelativeLimits {
    uint128 maxPercentChange;
    uint128 minValue;
    uint128 maxValue;
  }

  /// @dev Limits of a parameter that changes by an amount, in its own unit
  struct AbsoluteLimits {
    uint128 maxAbsoluteChange;
    uint128 minValue;
    uint128 maxValue;
  }

  /// @dev The minimum value is above the maximum value.
  error InvalidLimits();

  error MinDelayNotSet();

  error DebounceNotRespected();

  error MaxChangeExceeded();

  error ValueNotInRange();

  /// @dev Validates the delay since the last update. Without a minimum delay set, any update reverts
  function validateDelay(uint40 lastUpdated, uint40 minDelay) internal view {
    require(minDelay != 0, MinDelayNotSet());
    require(block.timestamp - lastUpdated >= minDelay, DebounceNotRespected());
  }

  /// @dev Validates the update of a parameter against its relative limits. Without limits set, any change reverts
  function validateUpdate(
    RelativeLimits memory limits,
    uint256 currentValue,
    uint256 newValue
  ) internal pure {
    _validateChange({
      currentValue: currentValue,
      newValue: newValue,
      maxChange: currentValue.percentMulFloor(limits.maxPercentChange)
    });
    validateRange({value: newValue, minValue: limits.minValue, maxValue: limits.maxValue});
  }

  /// @dev Validates the update of a parameter against its absolute limits. Without limits set, any change reverts
  function validateUpdate(
    AbsoluteLimits memory limits,
    uint256 currentValue,
    uint256 newValue
  ) internal pure {
    _validateChange({
      currentValue: currentValue,
      newValue: newValue,
      maxChange: limits.maxAbsoluteChange
    });
    validateRange({value: newValue, minValue: limits.minValue, maxValue: limits.maxValue});
  }

  function validateRange(uint256 value, uint256 minValue, uint256 maxValue) internal pure {
    require(value >= minValue && value <= maxValue, ValueNotInRange());
  }

  function validateLimits(RelativeLimits calldata limits) internal pure {
    validateLimits({minValue: limits.minValue, maxValue: limits.maxValue});
  }

  function validateLimits(AbsoluteLimits calldata limits) internal pure {
    validateLimits({minValue: limits.minValue, maxValue: limits.maxValue});
  }

  function validateLimits(uint256 minValue, uint256 maxValue) internal pure {
    require(minValue <= maxValue, InvalidLimits());
  }

  function _validateChange(uint256 currentValue, uint256 newValue, uint256 maxChange) private pure {
    unchecked {
      uint256 change = newValue > currentValue ? newValue - currentValue : currentValue - newValue;
      require(change <= maxChange, MaxChangeExceeded());
    }
  }
}
