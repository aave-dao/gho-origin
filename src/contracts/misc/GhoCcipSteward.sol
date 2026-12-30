// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IUpgradeableLockReleaseTokenPool, RateLimiter} from 'src/contracts/dependencies/ccip/Ccip.sol';
import {GhoStewardBase} from 'src/contracts/misc/GhoStewardBase.sol';
import {IGhoCcipSteward} from 'src/contracts/misc/interfaces/IGhoCcipSteward.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/**
 * @title GhoCcipSteward
 * @author Aave Labs
 * @notice Helper contract for managing parameters of the CCIP token pools
 * @dev Only the Risk Council is able to update the parameters, within the limits set by the admin.
 * @dev Requires roles RateLimitAdmin and BridgeLimitAdmin (if on Ethereum) on GhoTokenPool
 */
contract GhoCcipSteward is GhoStewardBase, IGhoCcipSteward {
  using ParamLimits for ParamLimits.RelativeLimits;
  using ParamLimits for ParamLimits.AbsoluteLimits;

  /// @inheritdoc IGhoCcipSteward
  address public immutable GHO_TOKEN_POOL;

  BridgeLimitState internal _bridgeLimitState;
  mapping(uint64 remoteChainSelector => RateLimitState) internal _rateLimitStates;

  /**
   * @dev Constructor
   * @param admin The address of the admin, which sets the limits of the parameters
   * @param guardian The address of the guardian, which can pause and unpause the updates
   * @param riskCouncil The address of the risk council
   * @param ghoTokenPool The address of the Gho CCIP Token Pool
   */
  constructor(
    address admin,
    address guardian,
    address riskCouncil,
    address ghoTokenPool
  ) GhoStewardBase(admin, guardian, riskCouncil) {
    require(ghoTokenPool != address(0), ZeroAddress());

    GHO_TOKEN_POOL = ghoTokenPool;
  }

  /// @inheritdoc IGhoCcipSteward
  function setBridgeLimitConfig(
    BridgeLimitConfig calldata config
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    config.bridgeLimit.validateLimits();

    _bridgeLimitState.config = config;

    emit BridgeLimitConfigUpdated(config);
  }

  /// @inheritdoc IGhoCcipSteward
  function setRateLimitConfig(
    uint64 remoteChainSelector,
    RateLimitConfig calldata config
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    config.capacity.validateLimits();
    config.rate.validateLimits();

    _rateLimitStates[remoteChainSelector].config = config;

    emit RateLimitConfigUpdated(remoteChainSelector, config);
  }

  /// @inheritdoc IGhoCcipSteward
  function updateBridgeLimit(
    uint256 newBridgeLimit
  ) external onlyRoleWhenNotPaused(RISK_COUNCIL_ROLE) {
    uint256 currentBridgeLimit = IUpgradeableLockReleaseTokenPool(GHO_TOKEN_POOL).getBridgeLimit();
    require(currentBridgeLimit != 0, UpdateFromZeroNotAllowed());
    require(newBridgeLimit != currentBridgeLimit, NoChange());

    BridgeLimitState storage state = _bridgeLimitState;
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    state.config.bridgeLimit.validateUpdate({
      currentValue: currentBridgeLimit,
      newValue: newBridgeLimit
    });
    state.lastUpdated = uint40(block.timestamp);

    IUpgradeableLockReleaseTokenPool(GHO_TOKEN_POOL).setBridgeLimit(newBridgeLimit);
  }

  /// @inheritdoc IGhoCcipSteward
  function updateRateLimit(
    uint64 remoteChainSelector,
    RateLimit calldata newOutbound,
    RateLimit calldata newInbound
  ) external onlyRoleWhenNotPaused(RISK_COUNCIL_ROLE) {
    IUpgradeableLockReleaseTokenPool pool = IUpgradeableLockReleaseTokenPool(GHO_TOKEN_POOL);
    RateLimiter.TokenBucket memory currentOutbound = pool.getCurrentOutboundRateLimiterState(
      remoteChainSelector
    );
    RateLimiter.TokenBucket memory currentInbound = pool.getCurrentInboundRateLimiterState(
      remoteChainSelector
    );

    require(
      newOutbound.capacity != currentOutbound.capacity ||
        newOutbound.rate != currentOutbound.rate ||
        newInbound.capacity != currentInbound.capacity ||
        newInbound.rate != currentInbound.rate,
      NoChange()
    );

    RateLimitState storage state = _rateLimitStates[remoteChainSelector];
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    _validateRateLimit(state.config, currentOutbound, newOutbound);
    _validateRateLimit(state.config, currentInbound, newInbound);
    state.lastUpdated = uint40(block.timestamp);

    pool.setChainRateLimiterConfig(
      remoteChainSelector,
      RateLimiter.Config({isEnabled: true, capacity: newOutbound.capacity, rate: newOutbound.rate}),
      RateLimiter.Config({isEnabled: true, capacity: newInbound.capacity, rate: newInbound.rate})
    );
  }

  /// @inheritdoc IGhoCcipSteward
  function getBridgeLimitConfig() external view returns (BridgeLimitConfig memory) {
    return _bridgeLimitState.config;
  }

  /// @inheritdoc IGhoCcipSteward
  function getRateLimitConfig(
    uint64 remoteChainSelector
  ) external view returns (RateLimitConfig memory) {
    return _rateLimitStates[remoteChainSelector].config;
  }

  /// @inheritdoc IGhoCcipSteward
  function getBridgeLimitLastUpdated() external view returns (uint40) {
    return _bridgeLimitState.lastUpdated;
  }

  /// @inheritdoc IGhoCcipSteward
  function getRateLimitLastUpdated(uint64 remoteChainSelector) external view returns (uint40) {
    return _rateLimitStates[remoteChainSelector].lastUpdated;
  }

  /// @dev Validates the update of the rate limit of a direction. A value that does not change is not validated
  function _validateRateLimit(
    RateLimitConfig storage config,
    RateLimiter.TokenBucket memory currentRateLimit,
    RateLimit calldata newRateLimit
  ) internal view {
    if (newRateLimit.capacity != currentRateLimit.capacity) {
      config.capacity.validateUpdate({
        currentValue: currentRateLimit.capacity,
        newValue: newRateLimit.capacity
      });
    }
    if (newRateLimit.rate != currentRateLimit.rate) {
      config.rate.validateUpdate({
        currentValue: currentRateLimit.rate,
        newValue: newRateLimit.rate
      });
    }
  }
}
