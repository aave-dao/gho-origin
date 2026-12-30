// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IGsm} from 'src/contracts/facilitators/gsm/interfaces/IGsm.sol';
import {IGsmFeeStrategy} from 'src/contracts/facilitators/gsm/feeStrategy/interfaces/IGsmFeeStrategy.sol';
import {IFixedFeeStrategyFactory} from 'src/contracts/facilitators/gsm/feeStrategy/interfaces/IFixedFeeStrategyFactory.sol';
import {GhoStewardBase} from 'src/contracts/misc/GhoStewardBase.sol';
import {IGhoGsmSteward} from 'src/contracts/misc/interfaces/IGhoGsmSteward.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/**
 * @title GhoGsmSteward
 * @author Aave Labs
 * @notice Helper contract for managing parameters of the GSM
 * @dev Only the Risk Council is able to update the parameters, within the limits set by the admin for each GSM.
 * @dev Requires role GSM_CONFIGURATOR_ROLE on every GSM contract to be managed
 */
contract GhoGsmSteward is GhoStewardBase, IGhoGsmSteward {
  using ParamLimits for ParamLimits.RelativeLimits;
  using ParamLimits for ParamLimits.AbsoluteLimits;

  /// @inheritdoc IGhoGsmSteward
  address public immutable FIXED_FEE_STRATEGY_FACTORY;

  mapping(address gsm => GsmExposureCapState) internal _gsmExposureCapStates;
  mapping(address gsm => GsmBuySellFeesState) internal _gsmBuySellFeesStates;

  /**
   * @dev Constructor
   * @param admin The address of the admin, which sets the limits of each GSM
   * @param guardian The address of the guardian, which can pause and unpause the updates
   * @param riskCouncil The address of the risk council
   * @param fixedFeeStrategyFactory The address of the Fixed Fee Strategy Factory
   */
  constructor(
    address admin,
    address guardian,
    address riskCouncil,
    address fixedFeeStrategyFactory
  ) GhoStewardBase(admin, guardian, riskCouncil) {
    require(fixedFeeStrategyFactory != address(0), ZeroAddress());

    FIXED_FEE_STRATEGY_FACTORY = fixedFeeStrategyFactory;
  }

  /// @inheritdoc IGhoGsmSteward
  function setGsmExposureCapConfig(
    address gsm,
    GsmExposureCapConfig calldata config
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    config.exposureCap.validateLimits();

    _gsmExposureCapStates[gsm].config = config;

    emit GsmExposureCapConfigUpdated(gsm, config);
  }

  /// @inheritdoc IGhoGsmSteward
  function setGsmBuySellFeesConfig(
    address gsm,
    GsmBuySellFeesConfig calldata config
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    config.buyFee.validateLimits();
    config.sellFee.validateLimits();

    _gsmBuySellFeesStates[gsm].config = config;

    emit GsmBuySellFeesConfigUpdated(gsm, config);
  }

  /// @inheritdoc IGhoGsmSteward
  function updateGsmExposureCap(
    address gsm,
    uint128 newExposureCap
  ) external onlyRoleWhenNotPaused(RISK_COUNCIL_ROLE) {
    uint128 currentExposureCap = IGsm(gsm).getExposureCap();
    require(currentExposureCap != 0, UpdateFromZeroNotAllowed());
    require(newExposureCap != currentExposureCap, NoChange());

    GsmExposureCapState storage state = _gsmExposureCapStates[gsm];
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    state.config.exposureCap.validateUpdate({
      currentValue: currentExposureCap,
      newValue: newExposureCap
    });
    state.lastUpdated = uint40(block.timestamp);

    IGsm(gsm).updateExposureCap(newExposureCap);
  }

  /// @inheritdoc IGhoGsmSteward
  function updateGsmBuySellFees(
    address gsm,
    uint256 newBuyFee,
    uint256 newSellFee
  ) external onlyRoleWhenNotPaused(RISK_COUNCIL_ROLE) {
    address currentFeeStrategy = IGsm(gsm).getFeeStrategy();
    require(currentFeeStrategy != address(0), FeeStrategyNotFound());

    uint256 currentBuyFee = IGsmFeeStrategy(currentFeeStrategy).getBuyFee(1e4);
    uint256 currentSellFee = IGsmFeeStrategy(currentFeeStrategy).getSellFee(1e4);
    require(newBuyFee != currentBuyFee || newSellFee != currentSellFee, NoChange());

    GsmBuySellFeesState storage state = _gsmBuySellFeesStates[gsm];
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    if (newBuyFee != currentBuyFee) {
      state.config.buyFee.validateUpdate({currentValue: currentBuyFee, newValue: newBuyFee});
    }
    if (newSellFee != currentSellFee) {
      state.config.sellFee.validateUpdate({currentValue: currentSellFee, newValue: newSellFee});
    }
    state.lastUpdated = uint40(block.timestamp);

    IFixedFeeStrategyFactory strategyFactory = IFixedFeeStrategyFactory(FIXED_FEE_STRATEGY_FACTORY);
    uint256[] memory buyFeeList = new uint256[](1);
    uint256[] memory sellFeeList = new uint256[](1);
    buyFeeList[0] = newBuyFee;
    sellFeeList[0] = newSellFee;
    address strategy = strategyFactory.createStrategies(buyFeeList, sellFeeList)[0];

    IGsm(gsm).updateFeeStrategy(strategy);
  }

  /// @inheritdoc IGhoGsmSteward
  function getGsmExposureCapConfig(
    address gsm
  ) external view returns (GsmExposureCapConfig memory) {
    return _gsmExposureCapStates[gsm].config;
  }

  /// @inheritdoc IGhoGsmSteward
  function getGsmBuySellFeesConfig(
    address gsm
  ) external view returns (GsmBuySellFeesConfig memory) {
    return _gsmBuySellFeesStates[gsm].config;
  }

  /// @inheritdoc IGhoGsmSteward
  function getGsmExposureCapLastUpdated(address gsm) external view returns (uint40) {
    return _gsmExposureCapStates[gsm].lastUpdated;
  }

  /// @inheritdoc IGhoGsmSteward
  function getGsmBuySellFeesLastUpdated(address gsm) external view returns (uint40) {
    return _gsmBuySellFeesStates[gsm].lastUpdated;
  }
}
