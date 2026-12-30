// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/**
 * @title IGhoGsmSteward
 * @author Aave Labs
 * @notice Defines the basic interface of the GhoGsmSteward
 */
interface IGhoGsmSteward is IGhoStewardBase {
  /// @dev Limits of the exposure cap of a GSM, in underlying asset terms
  struct GsmExposureCapConfig {
    uint40 minDelay;
    ParamLimits.RelativeLimits exposureCap;
  }

  /// @dev Limits of the fees of a GSM, in bps
  struct GsmBuySellFeesConfig {
    uint40 minDelay;
    ParamLimits.AbsoluteLimits buyFee;
    ParamLimits.AbsoluteLimits sellFee;
  }

  struct GsmExposureCapState {
    GsmExposureCapConfig config;
    uint40 lastUpdated;
  }

  struct GsmBuySellFeesState {
    GsmBuySellFeesConfig config;
    uint40 lastUpdated;
  }

  /// @dev Emitted when the limits of the exposure cap of a GSM are updated
  event GsmExposureCapConfigUpdated(address indexed gsm, GsmExposureCapConfig config);

  /// @dev Emitted when the limits of the fees of a GSM are updated
  event GsmBuySellFeesConfigUpdated(address indexed gsm, GsmBuySellFeesConfig config);

  error FeeStrategyNotFound();

  /**
   * @notice Sets the limits of the exposure cap of a GSM
   * @dev Only callable by addresses with `DEFAULT_ADMIN_ROLE` role
   */
  function setGsmExposureCapConfig(address gsm, GsmExposureCapConfig calldata config) external;

  /**
   * @notice Sets the limits of the fees of a GSM
   * @dev Only callable by addresses with `DEFAULT_ADMIN_ROLE` role
   */
  function setGsmBuySellFeesConfig(address gsm, GsmBuySellFeesConfig calldata config) external;

  /**
   * @notice Updates the exposure cap of the GSM, within its limits
   * @dev Only callable by addresses with `RISK_COUNCIL_ROLE` role, when not paused
   * @dev Reverts if the current exposure cap is 0. Must be updated via AIP in this case
   * @param gsm The gsm address to update
   * @param newExposureCap The new exposure cap (in underlying asset terms)
   */
  function updateGsmExposureCap(address gsm, uint128 newExposureCap) external;

  /**
   * @notice Updates the fixed percent fees of the GSM, within their limits
   * @dev Only callable by addresses with `RISK_COUNCIL_ROLE` role, when not paused
   * @dev Both fees share the same delay. A fee that does not change is not validated
   * @dev Reverts if fee strategy is not set. Must be updated via AIP in this case
   * @param gsm The gsm address to update
   * @param newBuyFee The new buy fee (expressed in bps) (e.g. 0.0150e4 results in 1.50%)
   * @param newSellFee The new sell fee (expressed in bps) (e.g. 0.0150e4 results in 1.50%)
   */
  function updateGsmBuySellFees(address gsm, uint256 newBuyFee, uint256 newSellFee) external;

  /// @notice Returns the limits of the exposure cap of a GSM
  function getGsmExposureCapConfig(address gsm) external view returns (GsmExposureCapConfig memory);

  /// @notice Returns the limits of the fees of a GSM
  function getGsmBuySellFeesConfig(address gsm) external view returns (GsmBuySellFeesConfig memory);

  /// @notice Returns the timestamp of the last exposure cap update of a GSM
  function getGsmExposureCapLastUpdated(address gsm) external view returns (uint40);

  /// @notice Returns the timestamp of the last fees update of a GSM
  function getGsmBuySellFeesLastUpdated(address gsm) external view returns (uint40);

  /**
   * @notice Returns the address of the GSM Fee Strategy Factory
   * @return The address of the GSM Fee Strategy Factory
   */
  function FIXED_FEE_STRATEGY_FACTORY() external view returns (address);
}
