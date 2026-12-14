// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {AccessControl} from 'openzeppelin-contracts/contracts/access/AccessControl.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {SafeERC20} from 'openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol';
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
contract sGhoSteward is AccessControl, IsGhoSteward {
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

  /// @dev Maximum amount of GHO a single funding can send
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
   * @param maxFundingAmount Maximum amount of GHO a single funding can send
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
  function fundSGho(uint256 amount) external onlyRole(FUNDING_MANAGER_ROLE) {
    uint256 balanceBefore = _validateFunding(amount);

    COLLECTOR.transfer(GHO, address(SGHO), amount);

    _finalizeFunding({source: address(GHO), amount: amount, balanceBefore: balanceBefore});
  }

  /// @inheritdoc IsGhoSteward
  function fundSGhoFromAToken(
    address aToken,
    uint256 amount
  ) external onlyRole(FUNDING_MANAGER_ROLE) {
    uint256 balanceBefore = _validateFunding(amount);

    IPool pool = AToken(aToken).POOL();
    if (pool.getReserveAToken(address(GHO)) != aToken) {
      revert InvalidFundingSource();
    }

    uint256 sourceBalanceBefore = IERC20(aToken).balanceOf(address(this));
    COLLECTOR.transfer(IERC20(aToken), address(this), amount);
    pool.withdraw({asset: address(GHO), amount: amount, to: address(SGHO)});

    _returnLeftover({source: aToken, sourceBalanceBefore: sourceBalanceBefore});
    _finalizeFunding({source: aToken, amount: amount, balanceBefore: balanceBefore});
  }

  /// @inheritdoc IsGhoSteward
  function fundSGhoFromVault(
    address vault,
    uint256 amount
  ) external onlyRole(FUNDING_MANAGER_ROLE) {
    uint256 balanceBefore = _validateFunding(amount);

    if (vault == address(SGHO) || IERC4626(vault).asset() != address(GHO)) {
      revert InvalidFundingSource();
    }

    uint256 sourceBalanceBefore = IERC20(vault).balanceOf(address(this));
    COLLECTOR.transfer(IERC20(vault), address(this), IERC4626(vault).previewWithdraw(amount));
    IERC4626(vault).withdraw({assets: amount, receiver: address(SGHO), owner: address(this)});

    _returnLeftover({source: vault, sourceBalanceBefore: sourceBalanceBefore});
    _finalizeFunding({source: vault, amount: amount, balanceBefore: balanceBefore});
  }

  /// @inheritdoc IsGhoSteward
  function setMaxFundingAmount(uint256 maxFundingAmount) external onlyRole(DEFAULT_ADMIN_ROLE) {
    if (maxFundingAmount == _maxFundingAmount) {
      revert MaxFundingAmountUnchanged();
    }

    _maxFundingAmount = maxFundingAmount;
    emit MaxFundingAmountUpdated(msg.sender, maxFundingAmount);
  }

  /// @inheritdoc IsGhoSteward
  function rescueToken(
    address token,
    address to,
    uint256 amount
  ) external onlyRole(DEFAULT_ADMIN_ROLE) {
    if (token == address(0) || to == address(0)) {
      revert ZeroAddress();
    }

    IERC20(token).safeTransfer(to, amount);
    emit TokenRescued(msg.sender, token, to, amount);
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
   * @param amount Amount of GHO to fund
   * @return The GHO held by sGho before the funding
   */
  function _validateFunding(uint256 amount) internal returns (uint256) {
    if (block.timestamp - _lastFundingTimestamp < MINIMUM_FUNDING_DELAY) {
      revert DebounceNotRespected();
    }
    if (amount == 0) {
      revert InvalidAmount();
    }
    if (amount > _maxFundingAmount) {
      revert FundingAmountExceeded(_maxFundingAmount);
    }

    _lastFundingTimestamp = block.timestamp;

    return GHO.balanceOf(address(SGHO));
  }

  /**
   * @dev Returns to the collector the `source` taken from it and left on this contract.
   * @param source Token taken from the collector
   * @param sourceBalanceBefore The `source` held by this contract before the funding
   */
  function _returnLeftover(address source, uint256 sourceBalanceBefore) internal {
    uint256 sourceBalance = IERC20(source).balanceOf(address(this));
    if (sourceBalance > sourceBalanceBefore) {
      IERC20(source).safeTransfer(address(COLLECTOR), sourceBalance - sourceBalanceBefore);
    }
  }

  /**
   * @dev Reverts with `FundingNotReceived` if sGho received less than `amount`.
   * @param source Token taken from the collector
   * @param amount Amount of GHO funded
   * @param balanceBefore The GHO held by sGho before the funding
   */
  function _finalizeFunding(address source, uint256 amount, uint256 balanceBefore) internal {
    if (GHO.balanceOf(address(SGHO)) < balanceBefore + amount) {
      revert FundingNotReceived();
    }

    emit SGhoFunded(msg.sender, source, amount);
  }
}
