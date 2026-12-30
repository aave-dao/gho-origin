// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/**
 * @title IGhoCcipSteward
 * @author Aave Labs
 * @notice Defines the basic interface of the GhoCcipSteward
 */
interface IGhoCcipSteward is IGhoStewardBase {
  struct BridgeLimitConfig {
    uint40 minDelay;
    ParamLimits.RelativeLimits bridgeLimit;
  }

  /// @dev Limits of the rate limits of a lane, the same in both directions
  struct RateLimitConfig {
    uint40 minDelay;
    ParamLimits.AbsoluteLimits capacity;
    ParamLimits.AbsoluteLimits rate;
  }

  /**
   * @dev Rate limit of a lane in one direction:
   * - capacity: The maximum amount of GHO that can be sent at once
   * - rate: The amount of GHO refilled per second
   */
  struct RateLimit {
    uint128 capacity;
    uint128 rate;
  }

  struct BridgeLimitState {
    BridgeLimitConfig config;
    uint40 lastUpdated;
  }

  struct RateLimitState {
    RateLimitConfig config;
    uint40 lastUpdated;
  }

  /// @dev Emitted when the limits of the bridge limit are updated
  event BridgeLimitConfigUpdated(BridgeLimitConfig config);

  /// @dev Emitted when the limits of the rate limits of a lane are updated
  event RateLimitConfigUpdated(uint64 indexed remoteChainSelector, RateLimitConfig config);

  /**
   * @notice Sets the limits of the bridge limit, which is shared by all lanes
   * @dev Only callable by addresses with `DEFAULT_ADMIN_ROLE` role
   */
  function setBridgeLimitConfig(BridgeLimitConfig calldata config) external;

  /**
   * @notice Sets the limits of the rate limits of a lane
   * @dev Only callable by addresses with `DEFAULT_ADMIN_ROLE` role
   */
  function setRateLimitConfig(uint64 remoteChainSelector, RateLimitConfig calldata config) external;

  /**
   * @notice Updates the CCIP bridge limit, within its limits
   * @dev Only callable by addresses with `RISK_COUNCIL_ROLE` role, when not paused
   * @dev Only supported by the token pool of Ethereum
   * @dev Reverts if the current bridge limit is 0. Must be updated via AIP in this case
   * @param newBridgeLimit The new desired bridge limit
   */
  function updateBridgeLimit(uint256 newBridgeLimit) external;

  /**
   * @notice Updates the rate limits of a lane, within their limits
   * @dev Only callable by addresses with `RISK_COUNCIL_ROLE` role, when not paused
   * @dev All values share the same delay. A value that does not change is not validated
   * @dev Enables the rate limits if they are disabled, and can't disable them
   * @dev Rate limit update must be consistent with other pools' rate limit
   * @param remoteChainSelector The remote chain selector for which the rate limits apply.
   * @param newOutbound The new rate limit to the remote chain
   * @param newInbound The new rate limit from the remote chain
   */
  function updateRateLimit(
    uint64 remoteChainSelector,
    RateLimit calldata newOutbound,
    RateLimit calldata newInbound
  ) external;

  /// @notice Returns the limits of the bridge limit
  function getBridgeLimitConfig() external view returns (BridgeLimitConfig memory);

  /// @notice Returns the limits of the rate limits of a lane
  function getRateLimitConfig(
    uint64 remoteChainSelector
  ) external view returns (RateLimitConfig memory);

  /// @notice Returns the timestamp of the last update of the bridge limit
  function getBridgeLimitLastUpdated() external view returns (uint40);

  /// @notice Returns the timestamp of the last update of the rate limits of a lane
  function getRateLimitLastUpdated(uint64 remoteChainSelector) external view returns (uint40);

  /**
   * @notice Returns the address of the Gho CCIP Token Pool
   * @return The address of the Gho CCIP Token Pool
   */
  function GHO_TOKEN_POOL() external view returns (address);
}
