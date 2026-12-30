// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.10;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {SafeERC20} from 'openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol';
import {RescuableACL} from 'solidity-utils/contracts/utils/RescuableACL.sol';
import {RescuableBase, IRescuableBase} from 'solidity-utils/contracts/utils/RescuableBase.sol';
import {ICollector} from 'aave-v3-origin/contracts/treasury/ICollector.sol';
import {IPool} from 'aave-v3-origin/contracts/interfaces/IPool.sol';
import {AToken} from 'aave-v3-origin/contracts/protocol/tokenization/AToken.sol';
import {IsGho} from 'src/contracts/sgho/interfaces/IsGho.sol';
import {GhoStewardBase} from 'src/contracts/misc/GhoStewardBase.sol';
import {IsGhoSteward} from 'src/contracts/misc/interfaces/IsGhoSteward.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/**
 * @title sGhoSteward
 * @author TokenLogic & Aave Labs
 * @notice Helper contract for managing rate and supply cap parameters for sGho, and for funding
 * sGho with GHO from the collector.
 */
contract sGhoSteward is GhoStewardBase, RescuableACL, IsGhoSteward {
  using SafeERC20 for IERC20;
  using ParamLimits for ParamLimits.RelativeLimits;
  using ParamLimits for ParamLimits.AbsoluteLimits;

  /// @inheritdoc IsGhoSteward
  bytes32 public constant FUNDING_MANAGER_ROLE = keccak256('FUNDING_MANAGER_ROLE');

  /// @inheritdoc IsGhoSteward
  uint256 public constant MINIMUM_RATE_DELAY = 5 days;

  /// @inheritdoc IsGhoSteward
  IsGho public immutable SGHO;

  /// @inheritdoc IsGhoSteward
  IERC20 public immutable GHO;

  /// @inheritdoc IsGhoSteward
  ICollector public immutable COLLECTOR;

  TargetRateState internal _targetRateState;
  SupplyCapState internal _supplyCapState;
  FundingState internal _fundingState;

  /**
   * @dev Constructor.
   * @dev `FUNDING_MANAGER_ROLE` is granted by the admin afterwards.
   * @param admin Address granted `DEFAULT_ADMIN_ROLE` and `PAUSE_GUARDIAN_ROLE`
   * @param guardian Address granted `PAUSE_GUARDIAN_ROLE`
   * @param riskCouncil Address granted `RISK_COUNCIL_ROLE`
   * @param sGho Address of the sGho contract
   * @param collector Address of the collector funding sGho
   */
  constructor(
    address admin,
    address guardian,
    address riskCouncil,
    address sGho,
    address collector
  ) GhoStewardBase(admin, guardian, riskCouncil) {
    require(sGho != address(0) && collector != address(0), ZeroAddress());
    address gho = IsGho(sGho).GHO();
    require(gho != address(0), ZeroAddress());

    SGHO = IsGho(sGho);
    COLLECTOR = ICollector(collector);
    GHO = IERC20(gho);
  }

  /// @inheritdoc IsGhoSteward
  function updateTargetRate(
    uint16 newTargetRate,
    uint40 effectiveAt
  ) external onlyRoleWhenNotPaused(RISK_COUNCIL_ROLE) {
    uint256 currentTargetRate = SGHO.targetRate();

    require(newTargetRate != currentTargetRate, NoChange());
    require(effectiveAt >= block.timestamp + MINIMUM_RATE_DELAY, EffectiveTimestampTooSoon());

    TargetRateState storage state = _targetRateState;
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    state.config.targetRate.validateUpdate({
      currentValue: currentTargetRate,
      newValue: newTargetRate
    });
    state.lastUpdated = uint40(block.timestamp);

    SGHO.setTargetRate(newTargetRate, effectiveAt);
    emit TargetRateScheduled(msg.sender, newTargetRate, effectiveAt);
  }

  /// @inheritdoc IsGhoSteward
  function cancelTargetRate() external onlyRole(RISK_COUNCIL_ROLE) {
    SGHO.cancelPendingTargetRate();
    emit TargetRateCancelled(msg.sender);
  }

  /// @inheritdoc IsGhoSteward
  function updateSupplyCap(uint256 newSupplyCap) external onlyRoleWhenNotPaused(RISK_COUNCIL_ROLE) {
    uint256 currentSupplyCap = SGHO.supplyCap();

    require(currentSupplyCap != 0, UpdateFromZeroNotAllowed());
    require(newSupplyCap != currentSupplyCap, NoChange());

    SupplyCapState storage state = _supplyCapState;
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    state.config.supplyCap.validateUpdate({currentValue: currentSupplyCap, newValue: newSupplyCap});
    state.lastUpdated = uint40(block.timestamp);

    SGHO.setSupplyCap(newSupplyCap);
    emit SupplyCapUpdated(msg.sender, newSupplyCap);
  }

  /// @inheritdoc IsGhoSteward
  function fundSGho(uint256 ghoAmount) external onlyRoleWhenNotPaused(FUNDING_MANAGER_ROLE) {
    uint256 ghoBalanceBefore = _validateFunding(ghoAmount);

    uint256 sourceBalanceBefore = GHO.balanceOf(address(this));
    COLLECTOR.transfer(GHO, address(SGHO), ghoAmount);

    _finalizeFunding({
      source: address(GHO),
      sourceBalanceBefore: sourceBalanceBefore,
      ghoAmount: ghoAmount,
      ghoBalanceBefore: ghoBalanceBefore
    });
  }

  /// @inheritdoc IsGhoSteward
  function fundSGhoFromAToken(
    address aToken,
    uint256 ghoAmount
  ) external onlyRoleWhenNotPaused(FUNDING_MANAGER_ROLE) {
    uint256 ghoBalanceBefore = _validateFunding(ghoAmount);

    IPool pool = AToken(aToken).POOL();
    require(pool.getReserveAToken(address(GHO)) == aToken, InvalidFundingSource());

    uint256 sourceBalanceBefore = IERC20(aToken).balanceOf(address(this));
    COLLECTOR.transfer(IERC20(aToken), address(this), ghoAmount);
    pool.withdraw({asset: address(GHO), amount: ghoAmount, to: address(SGHO)});

    _finalizeFunding({
      source: aToken,
      sourceBalanceBefore: sourceBalanceBefore,
      ghoAmount: ghoAmount,
      ghoBalanceBefore: ghoBalanceBefore
    });
  }

  /// @inheritdoc IsGhoSteward
  function fundSGhoFromVault(
    address vault,
    uint256 ghoAmount
  ) external onlyRoleWhenNotPaused(FUNDING_MANAGER_ROLE) {
    uint256 ghoBalanceBefore = _validateFunding(ghoAmount);

    require(
      vault != address(SGHO) && IERC4626(vault).asset() == address(GHO),
      InvalidFundingSource()
    );

    uint256 sourceBalanceBefore = IERC20(vault).balanceOf(address(this));
    COLLECTOR.transfer(IERC20(vault), address(this), IERC4626(vault).previewWithdraw(ghoAmount));
    IERC4626(vault).withdraw({assets: ghoAmount, receiver: address(SGHO), owner: address(this)});

    _finalizeFunding({
      source: vault,
      sourceBalanceBefore: sourceBalanceBefore,
      ghoAmount: ghoAmount,
      ghoBalanceBefore: ghoBalanceBefore
    });
  }

  /// @inheritdoc IsGhoSteward
  function setTargetRateConfig(
    TargetRateConfig calldata config
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    config.targetRate.validateLimits();

    _targetRateState.config = config;
    emit TargetRateConfigUpdated(config);
  }

  /// @inheritdoc IsGhoSteward
  function setSupplyCapConfig(
    SupplyCapConfig calldata config
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    config.supplyCap.validateLimits();

    _supplyCapState.config = config;
    emit SupplyCapConfigUpdated(config);
  }

  /// @inheritdoc IsGhoSteward
  function setFundingConfig(FundingConfig calldata config) external onlyRole(DEFAULT_ADMIN_ROLE) {
    ParamLimits.validateLimits({minValue: config.minAmount, maxValue: config.maxAmount});

    _fundingState.config = config;
    emit FundingConfigUpdated(config);
  }

  /// @inheritdoc IRescuableBase
  function maxRescue(
    address erc20Token
  ) public view override(IRescuableBase, RescuableBase) returns (uint256) {
    return IERC20(erc20Token).balanceOf(address(this));
  }

  /// @inheritdoc IsGhoSteward
  function getTargetRateConfig() external view returns (TargetRateConfig memory) {
    return _targetRateState.config;
  }

  /// @inheritdoc IsGhoSteward
  function getSupplyCapConfig() external view returns (SupplyCapConfig memory) {
    return _supplyCapState.config;
  }

  /// @inheritdoc IsGhoSteward
  function getFundingConfig() external view returns (FundingConfig memory) {
    return _fundingState.config;
  }

  /// @inheritdoc IsGhoSteward
  function getTargetRateLastUpdated() external view returns (uint40) {
    return _targetRateState.lastUpdated;
  }

  /// @inheritdoc IsGhoSteward
  function getSupplyCapLastUpdated() external view returns (uint40) {
    return _supplyCapState.lastUpdated;
  }

  /// @inheritdoc IsGhoSteward
  function getFundingLastUpdated() external view returns (uint40) {
    return _fundingState.lastUpdated;
  }

  /**
   * @dev Validates the funding against its limits.
   * @dev Records the funding timestamp.
   * @param ghoAmount Amount of GHO to fund, expressed in asset units
   * @return The GHO held by sGho before the funding, expressed in asset units
   */
  function _validateFunding(uint256 ghoAmount) internal returns (uint256) {
    require(ghoAmount != 0, InvalidAmount());

    FundingState storage state = _fundingState;
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    ParamLimits.validateRange({
      value: ghoAmount,
      minValue: state.config.minAmount,
      maxValue: state.config.maxAmount
    });
    state.lastUpdated = uint40(block.timestamp);

    return GHO.balanceOf(address(SGHO));
  }

  /**
   * @dev Reverts with `FundingNotReceived` if sGho received less than `ghoAmount`.
   * @dev Reverts with `FundingSourceOverdrawn` if this contract holds less `source` than `sourceBalanceBefore`.
   * @dev Returns any unused `source` to the collector.
   * @param source Token the collector sent
   * @param sourceBalanceBefore The `source` held by this contract before the funding
   * @param ghoAmount Amount of GHO funded, expressed in asset units
   * @param ghoBalanceBefore The GHO held by sGho before the funding, expressed in asset units
   */
  function _finalizeFunding(
    address source,
    uint256 sourceBalanceBefore,
    uint256 ghoAmount,
    uint256 ghoBalanceBefore
  ) internal {
    require(GHO.balanceOf(address(SGHO)) >= ghoBalanceBefore + ghoAmount, FundingNotReceived());

    uint256 sourceBalance = IERC20(source).balanceOf(address(this));
    require(sourceBalance >= sourceBalanceBefore, FundingSourceOverdrawn());
    if (sourceBalance > sourceBalanceBefore) {
      IERC20(source).safeTransfer(address(COLLECTOR), sourceBalance - sourceBalanceBefore);
    }

    emit SGhoFunded(msg.sender, source, ghoAmount);
  }

  /// @dev Overrides RescuableACL `_checkRescueGuardian` function to require `DEFAULT_ADMIN_ROLE`.
  function _checkRescueGuardian() internal view override {
    _checkRole(DEFAULT_ADMIN_ROLE);
  }
}
