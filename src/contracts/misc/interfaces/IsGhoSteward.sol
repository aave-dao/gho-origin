// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {ICollector} from 'aave-v3-origin/contracts/treasury/ICollector.sol';
import {IsGho} from '../../sgho/interfaces/IsGho.sol';
import {ParamLimits} from '../libraries/ParamLimits.sol';
import {IGhoStewardBase} from './IGhoStewardBase.sol';

/**
 * @title IsGhoSteward Interface
 * @notice Interface for the sGHO steward contract, which manages the `targetRate` and `supplyCap` of the sGHO contract
 * and funds it with GHO from the collector.
 */
interface IsGhoSteward is IGhoStewardBase {
  /// @dev Limits of the target rate, in basis points.
  struct TargetRateConfig {
    uint40 minDelay;
    ParamLimits.AbsoluteLimits targetRate;
  }

  /// @dev Limits of the supply cap, in whole assets (not scaled by decimals).
  struct SupplyCapConfig {
    uint40 minDelay;
    ParamLimits.RelativeLimits supplyCap;
  }

  /// @dev Limits of each funding, from any source. Amounts are expressed in asset units.
  struct FundingConfig {
    uint40 minDelay;
    uint128 minAmount;
    uint128 maxAmount;
  }

  struct TargetRateState {
    TargetRateConfig config;
    uint40 lastUpdated;
  }

  struct SupplyCapState {
    SupplyCapConfig config;
    uint40 lastUpdated;
  }

  struct FundingState {
    FundingConfig config;
    uint40 lastUpdated;
  }

  /**
   * @notice Emitted when a `targetRate` update is scheduled.
   * @param caller Message sender, who initiated the update
   * @param targetRate Target rate scheduled in `sGHO`, in basis points
   * @param effectiveAt Timestamp at which the target rate takes effect on `sGHO`
   */
  event TargetRateScheduled(address indexed caller, uint16 targetRate, uint40 effectiveAt);

  /**
   * @notice Emitted when a scheduled `targetRate` update is cancelled.
   * @param caller Message sender, who initiated the cancellation
   */
  event TargetRateCancelled(address indexed caller);

  /**
   * @notice Emitted when the `supplyCap` is updated.
   * @param caller Message sender, who initiated the update
   * @param supplyCap Supply Cap set in `sGHO` after update, in whole assets (not scaled by decimals)
   */
  event SupplyCapUpdated(address indexed caller, uint256 supplyCap);

  /**
   * @notice Emitted when `sGHO` is funded with GHO from the collector.
   * @param caller Message sender, who initiated the funding
   * @param source Token taken from the collector: GHO, a GHO aToken or a GHO ERC4626 vault share
   * @param ghoAmount Amount of GHO sent to `sGHO`, expressed in asset units
   */
  event SGhoFunded(address indexed caller, address indexed source, uint256 ghoAmount);

  /// @notice Emitted when the limits of the target rate are updated.
  event TargetRateConfigUpdated(TargetRateConfig config);

  /// @notice Emitted when the limits of the supply cap are updated.
  event SupplyCapConfigUpdated(SupplyCapConfig config);

  /// @notice Emitted when the limits of the fundings are updated.
  event FundingConfigUpdated(FundingConfig config);

  /**
   * @notice Thrown when the funding amount is zero.
   */
  error InvalidAmount();

  /**
   * @notice Thrown when a target rate update is scheduled less than `MINIMUM_RATE_DELAY` ahead.
   */
  error EffectiveTimestampTooSoon();

  /**
   * @notice Thrown when the aToken or vault does not redeem for GHO, or is `sGHO` itself.
   */
  error InvalidFundingSource();

  /**
   * @notice Thrown when `sGHO` receives less GHO than the amount funded.
   */
  error FundingNotReceived();

  /**
   * @notice Thrown when the aToken or vault burns more than the collector sent to this contract.
   */
  error FundingSourceOverdrawn();

  /**
   * @notice Updates `targetRate` on `sGHO`, effective at `effectiveAt`, within its limits.
   * @dev Only callable by `RISK_COUNCIL_ROLE`, when not paused.
   * @dev Reverts with `NoChange` if `newTargetRate` is already the current target rate.
   * @dev Reverts with `EffectiveTimestampTooSoon` if `effectiveAt` is less than `MINIMUM_RATE_DELAY` ahead.
   * @dev Overwrites a scheduled update that is not yet effective.
   * @dev The maximum change is measured from the current target rate, not from the scheduled one.
   * @param newTargetRate New annual rate, in basis points
   * @param effectiveAt Timestamp at which the rate takes effect
   */
  function updateTargetRate(uint16 newTargetRate, uint40 effectiveAt) external;

  /**
   * @notice Cancels the scheduled `targetRate` update on `sGHO`.
   * @dev Only callable by `RISK_COUNCIL_ROLE`, even when paused.
   * @dev Reverts if no update is scheduled or it is already effective.
   */
  function cancelTargetRate() external;

  /**
   * @notice Updates `supplyCap` on `sGHO`, within its limits.
   * @dev Only callable by `RISK_COUNCIL_ROLE`, when not paused.
   * @dev Reverts with `NoChange` if the supply cap is already set to the given value.
   * @dev Reverts with `UpdateFromZeroNotAllowed` if the current supply cap is 0.
   * @param newSupplyCap New `supplyCap` to set, in whole assets (not scaled by decimals).
   */
  function updateSupplyCap(uint256 newSupplyCap) external;

  /**
   * @notice Sends GHO held by the collector to `sGHO`, within the limits of the fundings.
   * @dev Only callable by `FUNDING_MANAGER_ROLE`, when not paused.
   * @dev This contract needs `FUNDS_ADMIN_ROLE` on the collector.
   * @param ghoAmount Amount of GHO to send, expressed in asset units
   */
  function fundSGho(uint256 ghoAmount) external;

  /**
   * @notice Withdraws GHO from an Aave pool using an aToken held by the collector, and sends it to `sGHO`.
   * @dev Same access and limits as `fundSGho`.
   * @dev Reverts with `InvalidFundingSource` if `aToken` is not the GHO aToken of its own `POOL`.
   * @dev Any unused `aToken` is returned to the collector.
   * @param aToken GHO aToken held by the collector
   * @param ghoAmount Amount of GHO to send, expressed in asset units
   */
  function fundSGhoFromAToken(address aToken, uint256 ghoAmount) external;

  /**
   * @notice Withdraws GHO from an ERC4626 vault using shares held by the collector, and sends it to `sGHO`.
   * @dev Same access and limits as `fundSGho`.
   * @dev Reverts with `InvalidFundingSource` if `vault` does not have GHO as its `asset`, or is `sGHO`.
   * @dev Any unused shares are returned to the collector.
   * @param vault ERC4626 vault with GHO as its `asset`, such as a static aToken or a tokenization spoke
   * @param ghoAmount Amount of GHO to send, expressed in asset units
   */
  function fundSGhoFromVault(address vault, uint256 ghoAmount) external;

  /**
   * @notice Sets the limits of the target rate.
   * @dev Only callable by `DEFAULT_ADMIN_ROLE`.
   */
  function setTargetRateConfig(TargetRateConfig calldata config) external;

  /**
   * @notice Sets the limits of the supply cap.
   * @dev Only callable by `DEFAULT_ADMIN_ROLE`.
   */
  function setSupplyCapConfig(SupplyCapConfig calldata config) external;

  /**
   * @notice Sets the limits of the fundings.
   * @dev Only callable by `DEFAULT_ADMIN_ROLE`.
   */
  function setFundingConfig(FundingConfig calldata config) external;

  /// @notice Returns the limits of the target rate.
  function getTargetRateConfig() external view returns (TargetRateConfig memory);

  /// @notice Returns the limits of the supply cap.
  function getSupplyCapConfig() external view returns (SupplyCapConfig memory);

  /// @notice Returns the limits of the fundings.
  function getFundingConfig() external view returns (FundingConfig memory);

  /// @notice Returns the timestamp of the last target rate update.
  function getTargetRateLastUpdated() external view returns (uint40);

  /**
   * @notice Returns the timestamp of the last supply cap update.
   */
  function getSupplyCapLastUpdated() external view returns (uint40);

  /**
   * @notice Returns the timestamp of the last funding.
   */
  function getFundingLastUpdated() external view returns (uint40);

  /**
   * @notice Returns the collector funding `sGHO`.
   */
  function COLLECTOR() external view returns (ICollector);

  /**
   * @notice Returns the `sGHO` contract.
   */
  function SGHO() external view returns (IsGho);

  /**
   * @notice Returns the GHO token.
   */
  function GHO() external view returns (IERC20);

  /**
   * @notice Returns the identifier of the role that can fund `sGHO` from the collector.
   */
  function FUNDING_MANAGER_ROLE() external view returns (bytes32);

  /**
   * @notice Returns the minimum delay between scheduling a target rate update and its effective timestamp, in seconds.
   */
  function MINIMUM_RATE_DELAY() external view returns (uint256);
}
