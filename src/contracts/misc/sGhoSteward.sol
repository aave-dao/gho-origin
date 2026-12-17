// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.10;

import {AccessControl} from 'openzeppelin-contracts/contracts/access/AccessControl.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {SafeERC20} from 'openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol';
import {RescuableACL} from 'solidity-utils/contracts/utils/RescuableACL.sol';
import {RescuableBase, IRescuableBase} from 'solidity-utils/contracts/utils/RescuableBase.sol';
import {ICollector} from 'aave-v3-origin/contracts/treasury/ICollector.sol';
import {IPool} from 'aave-v3-origin/contracts/interfaces/IPool.sol';
import {AToken} from 'aave-v3-origin/contracts/protocol/tokenization/AToken.sol';
import {PercentageMath} from 'aave-v3-origin/contracts/protocol/libraries/math/PercentageMath.sol';
import {IsGho} from 'src/contracts/sgho/interfaces/IsGho.sol';
import {IsGhoSteward} from 'src/contracts/misc/interfaces/IsGhoSteward.sol';

/**
 * @title sGhoSteward
 * @author TokenLogic & Aave Labs
 * @notice Helper contract for managing rate and supply cap parameters for sGho, and for funding
 * sGho with GHO from the collector.
 */
contract sGhoSteward is AccessControl, RescuableACL, IsGhoSteward {
  using SafeERC20 for IERC20;
  using PercentageMath for uint256;

  /// @inheritdoc IsGhoSteward
  bytes32 public constant RATE_MANAGER_ROLE = keccak256('RATE_MANAGER_ROLE');

  /// @inheritdoc IsGhoSteward
  bytes32 public constant SUPPLY_CAP_MANAGER_ROLE = keccak256('SUPPLY_CAP_MANAGER_ROLE');

  /// @inheritdoc IsGhoSteward
  bytes32 public constant FUNDING_MANAGER_ROLE = keccak256('FUNDING_MANAGER_ROLE');

  /// @inheritdoc IsGhoSteward
  uint256 public constant MINIMUM_FUNDING_DELAY = 1 days;

  /// @inheritdoc IsGhoSteward
  uint256 public constant MINIMUM_RATE_DELAY = 5 days;

  /// @inheritdoc IsGhoSteward
  uint256 public constant MINIMUM_SUPPLY_CAP_DELAY = 36 hours;

  /// @inheritdoc IsGhoSteward
  uint256 public constant MAX_SUPPLY_CAP_PERCENT_CHANGE = PercentageMath.PERCENTAGE_FACTOR;

  /// @inheritdoc IsGhoSteward
  IsGho public immutable SGHO;

  /// @inheritdoc IsGhoSteward
  IERC20 public immutable GHO;

  /// @inheritdoc IsGhoSteward
  ICollector public immutable COLLECTOR;

  /// @dev Maximum amount of GHO a single funding can send, expressed in asset units
  uint256 internal _maxFundingAmount;

  /// @dev Timestamp of the last funding
  uint256 internal _lastFundingTimestamp;

  /// @dev Timestamp of the last supply cap update
  uint256 internal _lastSupplyCapUpdateTimestamp;

  /**
   * @dev Constructor.
   * @dev Grants only `DEFAULT_ADMIN_ROLE`. Every other role is granted by the admin afterwards.
   * @param owner Address granted `DEFAULT_ADMIN_ROLE`
   * @param sGho Address of the sGho contract
   * @param collector Address of the collector funding sGho
   * @param maxFundingAmount Maximum amount of GHO a single funding can send, expressed in asset units
   */
  constructor(address owner, address sGho, address collector, uint256 maxFundingAmount) {
    if (owner == address(0) || sGho == address(0) || collector == address(0)) {
      revert ZeroAddress();
    }

    SGHO = IsGho(sGho);
    address gho = SGHO.GHO();
    if (gho == address(0)) {
      revert ZeroAddress();
    }

    GHO = IERC20(gho);
    COLLECTOR = ICollector(collector);
    _maxFundingAmount = maxFundingAmount;

    _grantRole(DEFAULT_ADMIN_ROLE, owner);
  }

  /// @inheritdoc IsGhoSteward
  function setTargetRate(
    uint16 targetRate,
    uint40 effectiveAt
  ) external onlyRole(RATE_MANAGER_ROLE) {
    if (targetRate == SGHO.targetRate()) {
      revert RateUnchanged();
    }
    if (effectiveAt < block.timestamp + MINIMUM_RATE_DELAY) {
      revert EffectiveTimestampTooSoon();
    }

    SGHO.setTargetRate(targetRate, effectiveAt);
    emit TargetRateScheduled(msg.sender, targetRate, effectiveAt);
  }

  /// @inheritdoc IsGhoSteward
  function cancelTargetRate() external onlyRole(RATE_MANAGER_ROLE) {
    SGHO.cancelPendingTargetRate();
    emit TargetRateCancelled(msg.sender);
  }

  /// @inheritdoc IsGhoSteward
  function setSupplyCap(uint256 supplyCap) external onlyRole(SUPPLY_CAP_MANAGER_ROLE) {
    uint256 currentSupplyCap = SGHO.supplyCap();

    if (currentSupplyCap == supplyCap) {
      revert SupplyCapUnchanged();
    }
    if (block.timestamp - _lastSupplyCapUpdateTimestamp < MINIMUM_SUPPLY_CAP_DELAY) {
      revert DebounceNotRespected();
    }
    uint256 change = supplyCap > currentSupplyCap
      ? supplyCap - currentSupplyCap
      : currentSupplyCap - supplyCap;
    if (change > currentSupplyCap.percentMul(MAX_SUPPLY_CAP_PERCENT_CHANGE)) {
      revert UpdateNotInRange();
    }

    _lastSupplyCapUpdateTimestamp = block.timestamp;

    SGHO.setSupplyCap(supplyCap);
    emit SupplyCapUpdated(msg.sender, supplyCap);
  }

  /// @inheritdoc IsGhoSteward
  function fundSGho(uint256 ghoAmount) external onlyRole(FUNDING_MANAGER_ROLE) {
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
  ) external onlyRole(FUNDING_MANAGER_ROLE) {
    uint256 ghoBalanceBefore = _validateFunding(ghoAmount);

    IPool pool = AToken(aToken).POOL();
    if (pool.getReserveAToken(address(GHO)) != aToken) {
      revert InvalidFundingSource();
    }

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
  ) external onlyRole(FUNDING_MANAGER_ROLE) {
    uint256 ghoBalanceBefore = _validateFunding(ghoAmount);

    if (vault == address(SGHO) || IERC4626(vault).asset() != address(GHO)) {
      revert InvalidFundingSource();
    }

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
  function setMaxFundingAmount(uint256 maxFundingAmount) external onlyRole(DEFAULT_ADMIN_ROLE) {
    if (maxFundingAmount == _maxFundingAmount) {
      revert MaxFundingAmountUnchanged();
    }

    _maxFundingAmount = maxFundingAmount;
    emit MaxFundingAmountUpdated(msg.sender, maxFundingAmount);
  }

  /// @inheritdoc IRescuableBase
  function maxRescue(
    address erc20Token
  ) public view override(IRescuableBase, RescuableBase) returns (uint256) {
    return IERC20(erc20Token).balanceOf(address(this));
  }

  /// @inheritdoc IsGhoSteward
  function getMaxFundingAmount() external view returns (uint256) {
    return _maxFundingAmount;
  }

  /// @inheritdoc IsGhoSteward
  function getLastFundingTimestamp() external view returns (uint256) {
    return _lastFundingTimestamp;
  }

  /// @inheritdoc IsGhoSteward
  function getLastSupplyCapUpdateTimestamp() external view returns (uint256) {
    return _lastSupplyCapUpdateTimestamp;
  }

  /**
   * @dev Validates the funding against `MINIMUM_FUNDING_DELAY` and the maximum funding amount.
   * @dev Records the funding timestamp.
   * @param ghoAmount Amount of GHO to fund, expressed in asset units
   * @return The GHO held by sGho before the funding, expressed in asset units
   */
  function _validateFunding(uint256 ghoAmount) internal returns (uint256) {
    if (block.timestamp - _lastFundingTimestamp < MINIMUM_FUNDING_DELAY) {
      revert DebounceNotRespected();
    }
    if (ghoAmount == 0) {
      revert InvalidAmount();
    }
    if (ghoAmount > _maxFundingAmount) {
      revert FundingAmountExceeded(_maxFundingAmount);
    }

    _lastFundingTimestamp = block.timestamp;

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
    if (GHO.balanceOf(address(SGHO)) < ghoBalanceBefore + ghoAmount) {
      revert FundingNotReceived();
    }

    uint256 sourceBalance = IERC20(source).balanceOf(address(this));
    if (sourceBalance < sourceBalanceBefore) {
      revert FundingSourceOverdrawn();
    }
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
