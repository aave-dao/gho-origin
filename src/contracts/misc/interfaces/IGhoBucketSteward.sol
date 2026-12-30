// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/**
 * @title IGhoBucketSteward
 * @author Aave Labs
 * @notice Defines the basic interface of the GhoBucketSteward
 */
interface IGhoBucketSteward is IGhoStewardBase {
  struct FacilitatorBucketCapacityConfig {
    uint40 minDelay;
    ParamLimits.RelativeLimits bucketCapacity;
  }

  struct FacilitatorBucketCapacityState {
    FacilitatorBucketCapacityConfig config;
    uint40 lastUpdated;
  }

  /// @dev Emitted when the limits of the bucket capacity of a facilitator are updated
  event FacilitatorBucketCapacityConfigUpdated(
    address indexed facilitator,
    FacilitatorBucketCapacityConfig config
  );

  /**
   * @notice Sets the limits of the bucket capacity of a facilitator
   * @dev Only callable by addresses with `DEFAULT_ADMIN_ROLE` role
   */
  function setFacilitatorBucketCapacityConfig(
    address facilitator,
    FacilitatorBucketCapacityConfig calldata config
  ) external;

  /**
   * @notice Updates the bucket capacity of facilitator, within its limits
   * @dev Only callable by addresses with `RISK_COUNCIL_ROLE` role, when not paused
   * @dev Reverts if the current bucket capacity is 0. Must be updated via AIP in this case
   * @param facilitator The facilitator address
   * @param newBucketCapacity The new facilitator bucket capacity
   */
  function updateFacilitatorBucketCapacity(address facilitator, uint128 newBucketCapacity) external;

  /// @notice Returns the limits of the bucket capacity of a facilitator
  function getFacilitatorBucketCapacityConfig(
    address facilitator
  ) external view returns (FacilitatorBucketCapacityConfig memory);

  /// @notice Returns the timestamp of the last bucket capacity update of a facilitator
  function getFacilitatorBucketCapacityLastUpdated(
    address facilitator
  ) external view returns (uint40);

  /**
   * @notice Returns the address of the Gho Token
   * @return The address of the GhoToken
   */
  function GHO_TOKEN() external view returns (address);
}
