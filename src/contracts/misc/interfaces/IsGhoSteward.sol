// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {ICollector} from 'aave-v3-origin/contracts/treasury/ICollector.sol';
import {IsGho} from '../../sgho/interfaces/IsGho.sol';

/**
 * @title IsGhoSteward Interface
 * @notice Interface for the sGHO steward contract, which manages the `targetRate` and `supplyCap` of the sGHO contract
 * and funds it with GHO from the collector.
 */
interface IsGhoSteward {
  /**
   * @notice Emitted when a `targetRate` update is scheduled.
   * @param caller Message sender, who initiated the update
   * @param targetRate Target rate scheduled in `sGHO`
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
   * @param supplyCap Supply Cap set in `sGHO` after update
   */
  event SupplyCapUpdated(address indexed caller, uint256 supplyCap);

  /**
   * @notice Emitted when `sGHO` is funded with GHO from the collector.
   * @param caller Message sender, who initiated the funding
   * @param source Token taken from the collector: GHO, a GHO aToken or a GHO ERC4626 vault share
   * @param amount Amount of GHO sent to `sGHO`
   */
  event SGhoFunded(address indexed caller, address indexed source, uint256 amount);

  /**
   * @notice Emitted when the maximum funding amount is updated.
   * @param caller Message sender, who initiated the update
   * @param maxFundingAmount New maximum amount of GHO per funding
   */
  event MaxFundingAmountUpdated(address indexed caller, uint256 maxFundingAmount);

  /**
   * @notice Thrown when a zero address is provided.
   */
  error ZeroAddress();

  /**
   * @notice Thrown when the funding amount is zero.
   */
  error InvalidAmount();

  /**
   * @notice Thrown when funding before `MINIMUM_DELAY` has passed since the last funding.
   */
  error DebounceNotRespected();

  /**
   * @notice Thrown when the funding amount exceeds the maximum funding amount.
   * @param maxFundingAmount The maximum amount of GHO per funding
   */
  error FundingAmountExceeded(uint256 maxFundingAmount);

  /**
   * @notice Thrown when the funding amount exceeds the funding headroom.
   * @param headroom The maximum amount of GHO that can be funded now
   */
  error FundingHeadroomExceeded(uint256 headroom);

  /**
   * @notice Thrown when the aToken or vault does not redeem for GHO, or is `sGHO` itself.
   */
  error InvalidFundingSource();

  /**
   * @notice Thrown when `sGHO` receives less GHO than the amount funded.
   */
  error FundingNotReceived();

  /**
   * @notice Thrown when the maximum funding amount is already set to the given value.
   */
  error MaxFundingAmountUnchanged();

  /**
   * @notice Thrown when the given target rate is already the current target rate.
   */
  error RateUnchanged();

  /**
   * @notice Thrown when the supply cap is already set to the given value.
   */
  error SupplyCapUnchanged();

  /**
   * @notice Updates `targetRate` on `sGHO`, effective at `effectiveAt`.
   * @dev Only callable by `RATE_MANAGER_ROLE`.
   * @dev Reverts with `RateUnchanged` if `targetRate` is already the current target rate.
   * @dev Overwrites a scheduled update that is not yet effective.
   * @param targetRate New annual rate, in basis points
   * @param effectiveAt Timestamp at which the rate takes effect
   */
  function setTargetRate(uint16 targetRate, uint40 effectiveAt) external;

  /**
   * @notice Cancels the scheduled `targetRate` update on `sGHO`.
   * @dev Only callable by `RATE_MANAGER_ROLE`.
   * @dev Reverts if no update is scheduled or it is already effective.
   */
  function cancelTargetRate() external;

  /**
   * @notice Updates `supplyCap` on `sGHO`.
   * @dev Only callable by `SUPPLY_CAP_MANAGER_ROLE`.
   * @dev Supply cap is in whole assets (not scaled by decimals).
   * @dev Reverts with `SupplyCapUnchanged` if the supply cap is already set to the given value.
   * @param supplyCap_ New `supplyCap` to set.
   */
  function setSupplyCap(uint256 supplyCap_) external;

  /**
   * @notice Sends GHO held by the collector to `sGHO`.
   * @dev Only callable by `FUNDING_MANAGER_ROLE`.
   * @dev This contract needs `FUNDS_ADMIN_ROLE` on the collector.
   * @dev Reverts with `DebounceNotRespected` if called within `MINIMUM_DELAY` of the last funding.
   * @dev Reverts with `FundingAmountExceeded` if `amount` exceeds the maximum funding amount.
   * @dev Reverts with `FundingHeadroomExceeded` if `amount` exceeds `getFundingHeadroom`.
   * @param amount Amount of GHO to send
   */
  function fundSGho(uint256 amount) external;

  /**
   * @notice Withdraws GHO from an Aave pool using an aToken held by the collector, and sends it to `sGHO`.
   * @dev Same access and limits as `fundSGho`.
   * @dev Reverts with `InvalidFundingSource` if `aToken` is not the GHO aToken of its own `POOL`.
   * @dev Any `aToken` left after the withdrawal is returned to the collector.
   * @param aToken GHO aToken held by the collector
   * @param amount Amount of GHO to send
   */
  function fundSGhoFromAToken(address aToken, uint256 amount) external;

  /**
   * @notice Withdraws GHO from an ERC4626 vault using shares held by the collector, and sends it to `sGHO`.
   * @dev Same access and limits as `fundSGho`.
   * @dev Reverts with `InvalidFundingSource` if `vault` does not have GHO as its `asset`, or is `sGHO`.
   * @dev Shares left after the withdrawal are returned to the collector.
   * @param vault ERC4626 vault over GHO, such as a static aToken or a tokenization spoke
   * @param amount Amount of GHO to send
   */
  function fundSGhoFromVault(address vault, uint256 amount) external;

  /**
   * @notice Updates the maximum amount of GHO per funding.
   * @dev Only callable by `DEFAULT_ADMIN_ROLE`.
   * @dev Reverts with `MaxFundingAmountUnchanged` if the value is already set.
   * @param maxFundingAmount New maximum amount of GHO per funding
   */
  function setMaxFundingAmount(uint256 maxFundingAmount) external;

  /**
   * @notice Returns the maximum amount of GHO per funding.
   */
  function getMaxFundingAmount() external view returns (uint256);

  /**
   * @notice Returns the timestamp of the last funding.
   */
  function getLastFundingTimestamp() external view returns (uint256);

  /**
   * @notice Returns the maximum amount of GHO that can be funded now.
   * @dev Calculated as `totalAssets` plus `FUNDING_BUFFER_DURATION` of yield at the current `targetRate`, minus the GHO held by `sGHO`.
   * @dev The buffer uses simple interest.
   */
  function getFundingHeadroom() external view returns (uint256);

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
   * @notice Returns the identifier of the role that can update the `targetRate`.
   */
  function RATE_MANAGER_ROLE() external view returns (bytes32);

  /**
   * @notice Returns the identifier of the role that can update the `supplyCap`.
   */
  function SUPPLY_CAP_MANAGER_ROLE() external view returns (bytes32);

  /**
   * @notice Returns the identifier of the role that can fund `sGHO` from the collector.
   */
  function FUNDING_MANAGER_ROLE() external view returns (bytes32);

  /**
   * @notice Returns the minimum delay between two fundings, in seconds.
   */
  function MINIMUM_DELAY() external view returns (uint256);

  /**
   * @notice Returns the funding buffer duration, in seconds.
   * @dev A funding can leave `sGHO` holding up to this duration of yield above `totalAssets`.
   */
  function FUNDING_BUFFER_DURATION() external view returns (uint256);
}
