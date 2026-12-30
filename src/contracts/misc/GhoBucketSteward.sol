// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IGhoToken} from 'src/contracts/gho/interfaces/IGhoToken.sol';
import {GhoStewardBase} from 'src/contracts/misc/GhoStewardBase.sol';
import {IGhoBucketSteward} from 'src/contracts/misc/interfaces/IGhoBucketSteward.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/**
 * @title GhoBucketSteward
 * @author Aave Labs
 * @notice Helper contract for managing bucket capacities of facilitators
 * @dev Only the Risk Council is able to update the capacities, within the limits set by the admin for each facilitator.
 * @dev Requires role GHO_TOKEN_BUCKET_MANAGER_ROLE on GhoToken
 */
contract GhoBucketSteward is GhoStewardBase, IGhoBucketSteward {
  using ParamLimits for ParamLimits.RelativeLimits;

  /// @inheritdoc IGhoBucketSteward
  address public immutable GHO_TOKEN;

  mapping(address facilitator => FacilitatorBucketCapacityState)
    internal _facilitatorBucketCapacityStates;

  /**
   * @dev Constructor
   * @param admin The address of the admin, which sets the limits of each facilitator
   * @param guardian The address of the guardian, which can pause and unpause the updates
   * @param riskCouncil The address of the risk council
   * @param ghoToken The address of the GhoToken
   */
  constructor(
    address admin,
    address guardian,
    address riskCouncil,
    address ghoToken
  ) GhoStewardBase(admin, guardian, riskCouncil) {
    require(ghoToken != address(0), ZeroAddress());

    GHO_TOKEN = ghoToken;
  }

  /// @inheritdoc IGhoBucketSteward
  function setFacilitatorBucketCapacityConfig(
    address facilitator,
    FacilitatorBucketCapacityConfig calldata config
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    config.bucketCapacity.validateLimits();

    _facilitatorBucketCapacityStates[facilitator].config = config;

    emit FacilitatorBucketCapacityConfigUpdated(facilitator, config);
  }

  /// @inheritdoc IGhoBucketSteward
  function updateFacilitatorBucketCapacity(
    address facilitator,
    uint128 newBucketCapacity
  ) external onlyRoleWhenNotPaused(RISK_COUNCIL_ROLE) {
    (uint256 currentBucketCapacity, ) = IGhoToken(GHO_TOKEN).getFacilitatorBucket(facilitator);
    require(currentBucketCapacity != 0, UpdateFromZeroNotAllowed());
    require(newBucketCapacity != currentBucketCapacity, NoChange());

    FacilitatorBucketCapacityState storage state = _facilitatorBucketCapacityStates[facilitator];
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    state.config.bucketCapacity.validateUpdate({
      currentValue: currentBucketCapacity,
      newValue: newBucketCapacity
    });
    state.lastUpdated = uint40(block.timestamp);

    IGhoToken(GHO_TOKEN).setFacilitatorBucketCapacity(facilitator, newBucketCapacity);
  }

  /// @inheritdoc IGhoBucketSteward
  function getFacilitatorBucketCapacityConfig(
    address facilitator
  ) external view returns (FacilitatorBucketCapacityConfig memory) {
    return _facilitatorBucketCapacityStates[facilitator].config;
  }

  /// @inheritdoc IGhoBucketSteward
  function getFacilitatorBucketCapacityLastUpdated(
    address facilitator
  ) external view returns (uint40) {
    return _facilitatorBucketCapacityStates[facilitator].lastUpdated;
  }
}
