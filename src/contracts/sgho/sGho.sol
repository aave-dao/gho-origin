// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.19;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC20Permit} from 'openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Permit.sol';
import {IERC20Metadata} from 'openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Metadata.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {SafeCast} from 'openzeppelin-contracts/contracts/utils/math/SafeCast.sol';
import {Initializable} from 'openzeppelin-contracts-upgradeable/contracts/proxy/utils/Initializable.sol';
import {ERC4626Upgradeable} from 'openzeppelin-contracts-upgradeable/contracts/token/ERC20/extensions/ERC4626Upgradeable.sol';
import {ERC20PermitUpgradeable} from 'openzeppelin-contracts-upgradeable/contracts/token/ERC20/extensions/ERC20PermitUpgradeable.sol';
import {AccessControlUpgradeable} from 'openzeppelin-contracts-upgradeable/contracts/access/AccessControlUpgradeable.sol';
import {ERC20Upgradeable} from 'openzeppelin-contracts-upgradeable/contracts/token/ERC20/ERC20Upgradeable.sol';
import {PausableUpgradeable} from 'openzeppelin-contracts-upgradeable/contracts/utils/PausableUpgradeable.sol';
import {RescuableACL} from 'solidity-utils/contracts/utils/RescuableACL.sol';
import {RescuableBase, IRescuableBase} from 'solidity-utils/contracts/utils/RescuableBase.sol';
import {WadRayMath} from 'aave-v3-origin/contracts/protocol/libraries/math/WadRayMath.sol';
import {PercentageMath} from 'aave-v3-origin/contracts/protocol/libraries/math/PercentageMath.sol';
import {MathUtils} from 'aave-v3-origin/contracts/protocol/libraries/math/MathUtils.sol';
import {IsGho} from 'src/contracts/sgho/interfaces/IsGho.sol';

/**
 * @title sGHO Token
 * @author TokenLogic & Aave Labs
 * @notice sGHO is an ERC4626 vault that allows users to deposit GHO and earn yield.
 */
abstract contract sGho is
  Initializable,
  ERC4626Upgradeable,
  ERC20PermitUpgradeable,
  AccessControlUpgradeable,
  RescuableACL,
  PausableUpgradeable,
  IsGho
{
  using Math for uint256;
  using SafeCast for uint256;

  /// @dev yieldIndex The yield index at the last checkpoint, expressed in RAY.
  /// @dev lastUpdate The timestamp of the last checkpoint.
  /// @dev targetRate The annual rate, compounded every second, expressed in basis points.
  /// @dev supplyCap The maximum total assets allowed in the vault, expressed in whole assets (not scaled by decimals).
  /// @dev pendingRateEffectiveAt The timestamp at which the scheduled update takes effect, zero if there is none.
  /// @dev pendingTargetRate The scheduled target rate, expressed in basis points.
  /// @custom:storage-location erc7201:gho.storage.sGho
  struct sGhoStorage {
    uint120 yieldIndex;
    uint40 lastUpdate;
    uint16 targetRate;
    uint40 supplyCap;
    uint40 pendingRateEffectiveAt;
    //
    uint16 pendingTargetRate;
  }

  // keccak256(abi.encode(uint256(keccak256("gho.storage.sGho")) - 1)) & ~bytes32(uint256(0xff))
  bytes32 internal constant sGhoStorageLocation =
    0x52190d4bcaca04cac5a7c2ae78ea3854d285be3b91819fb1b3ed9862d9a9a400;

  function _getSGhoStorage() internal pure returns (sGhoStorage storage $) {
    assembly {
      $.slot := sGhoStorageLocation
    }
  }

  /// @inheritdoc IsGho
  uint16 public constant MAX_SAFE_RATE = 50_00;

  /// @dev Maximum value of `rate * elapsed / year` since the last checkpoint.
  /// @dev Bounds the growth factor by `e ^ MAX_ACCRUAL_EXPONENT`, so the unchecked compounding cannot overflow.
  uint256 internal constant MAX_ACCRUAL_EXPONENT = 21;

  /// @inheritdoc IsGho
  bytes32 public constant PAUSE_GUARDIAN_ROLE = keccak256('PAUSE_GUARDIAN_ROLE');

  /// @inheritdoc IsGho
  bytes32 public constant TOKEN_RESCUER_ROLE = keccak256('TOKEN_RESCUER_ROLE');

  /// @inheritdoc IsGho
  bytes32 public constant YIELD_MANAGER_ROLE = keccak256('YIELD_MANAGER_ROLE');

  /// @inheritdoc IsGho
  bytes32 public constant RATE_CANCELLER_ROLE = keccak256('RATE_CANCELLER_ROLE');

  /**
   * @dev Initializes the vault state. Must be called within an initializer or reinitializer.
   * @dev Reverts with `InvalidDecimals` if the GHO token does not have the same decimals as the vault.
   * @dev Reverts if the initial yield index is below RAY or the initial checkpoint timestamp is in the future.
   * @param gho Address of the underlying GHO token.
   * @param initialSupplyCap The supply cap for the vault, in whole assets.
   * @param owner The address granted `DEFAULT_ADMIN_ROLE` and `PAUSE_GUARDIAN_ROLE`.
   * @param initialYieldIndex The initial yield index, expressed in RAY.
   * @param initialLastUpdate The initial checkpoint timestamp.
   * @param initialTargetRate The initial target rate, in basis points.
   */
  function __sGho_init(
    address gho,
    uint40 initialSupplyCap,
    address owner,
    uint120 initialYieldIndex,
    uint40 initialLastUpdate,
    uint16 initialTargetRate
  ) internal onlyInitializing {
    if (gho == address(0) || owner == address(0)) revert ZeroAddressNotAllowed();
    if (IERC20Metadata(gho).decimals() != decimals()) revert InvalidDecimals();

    __ERC20_init('sGho', 'sGho');
    __ERC4626_init(IERC20(gho));
    __ERC20Permit_init('sGho');
    __AccessControl_init();
    __Pausable_init();
    _grantRole(DEFAULT_ADMIN_ROLE, owner);
    _grantRole(PAUSE_GUARDIAN_ROLE, owner);

    if (initialTargetRate > MAX_SAFE_RATE) {
      revert MaxRateExceeded();
    }
    if (initialLastUpdate == 0 || initialLastUpdate > block.timestamp) {
      revert InvalidLastUpdate();
    }
    if (initialYieldIndex < WadRayMath.RAY) {
      revert YieldIndexTooLow();
    }

    _getSGhoStorage().supplyCap = initialSupplyCap;
    _setCheckpoint(initialYieldIndex, initialLastUpdate, initialTargetRate);
    emit YieldUpdated(initialYieldIndex, initialTargetRate, initialLastUpdate);
  }

  /// @inheritdoc IsGho
  function depositWithPermit(
    uint256 assets,
    address receiver,
    uint256 deadline,
    SignatureParams memory sig
  ) external returns (uint256) {
    try
      IERC20Permit(asset()).permit(
        _msgSender(),
        address(this),
        assets,
        deadline,
        sig.v,
        sig.r,
        sig.s
      )
    {} catch {}
    return deposit(assets, receiver);
  }

  /// @inheritdoc IsGho
  function pause() external onlyRole(PAUSE_GUARDIAN_ROLE) {
    _pause();
  }

  /// @inheritdoc IsGho
  function unpause() external onlyRole(PAUSE_GUARDIAN_ROLE) {
    _unpause();
  }

  /// @inheritdoc IsGho
  function setTargetRate(uint16 newRate, uint40 effectiveAt) public onlyRole(YIELD_MANAGER_ROLE) {
    if (newRate > MAX_SAFE_RATE) {
      revert MaxRateExceeded();
    }
    if (effectiveAt < block.timestamp) {
      revert EffectiveTimestampInPast();
    }

    _applyPendingTargetRate();

    sGhoStorage storage $ = _getSGhoStorage();
    if ($.pendingRateEffectiveAt != 0) {
      _cancelPendingTargetRate();
    }

    $.pendingRateEffectiveAt = effectiveAt;
    $.pendingTargetRate = newRate;
    emit TargetRateScheduled(newRate, effectiveAt);

    _applyPendingTargetRate();
  }

  /// @inheritdoc IsGho
  function cancelPendingTargetRate() external onlyRole(RATE_CANCELLER_ROLE) {
    uint40 effectiveAt = _getSGhoStorage().pendingRateEffectiveAt;
    if (effectiveAt == 0 || block.timestamp >= effectiveAt) {
      revert NoPendingTargetRate();
    }

    _cancelPendingTargetRate();
  }

  /// @inheritdoc IsGho
  function setSupplyCap(uint256 newSupplyCap) public onlyRole(YIELD_MANAGER_ROLE) {
    _getSGhoStorage().supplyCap = newSupplyCap.toUint40();
    emit SupplyCapUpdated(newSupplyCap);
  }

  /// @inheritdoc IRescuableBase
  function maxRescue(
    address erc20Token
  ) public view override(IRescuableBase, RescuableBase) returns (uint256) {
    if (erc20Token == asset()) {
      return 0; // Cannot rescue GHO
    }
    return IERC20(erc20Token).balanceOf(address(this));
  }

  /// @inheritdoc IERC20Metadata
  function decimals() public pure override(ERC20Upgradeable, ERC4626Upgradeable) returns (uint8) {
    return 18;
  }

  /// @inheritdoc IsGho
  function lastUpdate() public view returns (uint256) {
    (, uint40 timestamp, , ) = _getCheckpoint();
    return timestamp;
  }

  /// @inheritdoc IsGho
  function targetRate() public view returns (uint16) {
    (, , uint16 rate, ) = _getCheckpoint();
    return rate;
  }

  /// @inheritdoc IsGho
  function pendingTargetRate() public view returns (uint16, uint40) {
    sGhoStorage storage $ = _getSGhoStorage();
    uint40 effectiveAt = $.pendingRateEffectiveAt;
    if (effectiveAt == 0 || block.timestamp >= effectiveAt) {
      return (0, 0);
    }
    return ($.pendingTargetRate, effectiveAt);
  }

  /// @inheritdoc IsGho
  function GHO() public view returns (address) {
    return asset();
  }

  /// @inheritdoc IERC4626
  function maxWithdraw(address owner) public view override returns (uint256) {
    if (paused()) {
      return 0;
    }

    uint256 ghoBalance = IERC20(asset()).balanceOf(address(this));
    uint256 maxWithdrawAssets = super.maxWithdraw(owner);
    return maxWithdrawAssets < ghoBalance ? maxWithdrawAssets : ghoBalance;
  }

  /// @inheritdoc IERC4626
  function maxRedeem(address owner) public view override returns (uint256) {
    if (paused()) {
      return 0;
    }

    uint256 ghoBalance = IERC20(asset()).balanceOf(address(this));
    uint256 maxRedeemShares = super.maxRedeem(owner);
    uint256 sharesForBalance = convertToShares(ghoBalance);
    return maxRedeemShares < sharesForBalance ? maxRedeemShares : sharesForBalance;
  }

  /// @inheritdoc IERC4626
  function maxDeposit(address) public view override returns (uint256) {
    if (paused()) {
      return 0;
    }

    return _maxDeposit(_getCurrentYieldIndex());
  }

  /// @inheritdoc IERC4626
  function maxMint(address receiver) public view override returns (uint256) {
    if (paused()) {
      return 0;
    }

    uint256 currentYieldIndex = _getCurrentYieldIndex();
    return
      _toShares({
        assets: _maxDeposit(currentYieldIndex),
        index: currentYieldIndex,
        rounding: Math.Rounding.Floor
      });
  }

  /// @inheritdoc IsGho
  function supplyCap() public view returns (uint256) {
    return _getSGhoStorage().supplyCap;
  }

  /**
   * @notice Returns the total supply converted to assets, rounded down.
   */
  function totalAssets() public view override returns (uint256) {
    return _convertToAssets(totalSupply(), Math.Rounding.Floor);
  }

  /// @inheritdoc IsGho
  function yieldIndex() public view returns (uint256) {
    (uint120 index, , , ) = _getCheckpoint();
    return index;
  }

  /**
   * @dev Override `ERC20._update`
   * @dev Can only be called when the contract is not paused.
   * @param from Address to deduct tokens from
   * @param to Address to accrue tokens to
   * @param value Amount of tokens to move
   */
  function _update(address from, address to, uint256 value) internal override whenNotPaused {
    super._update(from, to, value);
  }

  /**
   * @dev Override `ERC4626._deposit`
   * @dev Reverts with `InvalidShares` if `shares` is zero.
   * @dev Applies a scheduled update that is already effective.
   */
  function _deposit(
    address caller,
    address receiver,
    uint256 assets,
    uint256 shares
  ) internal override {
    if (shares == 0) {
      revert InvalidShares();
    }
    _applyPendingTargetRate();
    super._deposit({caller: caller, receiver: receiver, assets: assets, shares: shares});
  }

  /**
   * @dev Override `ERC4626._withdraw`
   * @dev Reverts with `InvalidShares` if `shares` is zero.
   * @dev Applies a scheduled update that is already effective.
   */
  function _withdraw(
    address caller,
    address receiver,
    address owner,
    uint256 assets,
    uint256 shares
  ) internal override {
    if (shares == 0) {
      revert InvalidShares();
    }
    _applyPendingTargetRate();
    super._withdraw({
      caller: caller,
      receiver: receiver,
      owner: owner,
      assets: assets,
      shares: shares
    });
  }

  /**
   * @dev Applies the scheduled update if it is effective, checkpointing the yield index at its effective timestamp.
   */
  function _applyPendingTargetRate() internal {
    (uint120 index, uint40 timestamp, uint16 rate, bool pendingDue) = _getCheckpoint();
    if (!pendingDue) return;

    _setCheckpoint(index, timestamp, rate);
    emit YieldUpdated(index, rate, timestamp);
  }

  /**
   * @dev Clears the scheduled update.
   */
  function _cancelPendingTargetRate() internal {
    sGhoStorage storage $ = _getSGhoStorage();
    uint40 effectiveAt = $.pendingRateEffectiveAt;
    uint16 rate = $.pendingTargetRate;
    $.pendingRateEffectiveAt = 0;
    $.pendingTargetRate = 0;
    emit PendingTargetRateCancelled(rate, effectiveAt);
  }

  /**
   * @dev Writes the checkpoint and clears the scheduled update.
   * @param index The yield index at the checkpoint, expressed in RAY.
   * @param timestamp The checkpoint timestamp.
   * @param rate The target rate, in basis points.
   */
  function _setCheckpoint(uint120 index, uint40 timestamp, uint16 rate) internal {
    sGhoStorage storage $ = _getSGhoStorage();
    $.yieldIndex = index;
    $.lastUpdate = timestamp;
    $.targetRate = rate;
    $.pendingRateEffectiveAt = 0;
    $.pendingTargetRate = 0;
  }

  /**
   * @dev Override to check the sender has `TOKEN_RESCUER_ROLE` role
   */
  function _checkRescueGuardian() internal view override {
    if (!hasRole(TOKEN_RESCUER_ROLE, _msgSender())) {
      revert AccessControlUnauthorizedAccount(_msgSender(), TOKEN_RESCUER_ROLE);
    }
  }

  /**
   * @dev Override `ERC4626._convertToShares` to convert at the current yield index.
   */
  function _convertToShares(
    uint256 assets,
    Math.Rounding rounding
  ) internal view virtual override returns (uint256) {
    uint256 currentYieldIndex = _getCurrentYieldIndex();
    if (currentYieldIndex == 0) return 0;
    return _toShares({assets: assets, index: currentYieldIndex, rounding: rounding});
  }

  /**
   * @dev Override `ERC4626._convertToAssets` to convert at the current yield index.
   */
  function _convertToAssets(
    uint256 shares,
    Math.Rounding rounding
  ) internal view virtual override returns (uint256) {
    return _toAssets({shares: shares, index: _getCurrentYieldIndex(), rounding: rounding});
  }

  /**
   * @dev Returns the maximum amount of assets that can be deposited at the given yield index.
   * @dev Returns zero if the remaining assets under the supply cap convert to zero shares.
   * @param index The yield index, expressed in RAY.
   */
  function _maxDeposit(uint256 index) internal view returns (uint256) {
    uint256 cap = uint256(_getSGhoStorage().supplyCap) * 10 ** decimals();
    uint256 currentAssets = _toAssets({
      shares: totalSupply(),
      index: index,
      rounding: Math.Rounding.Ceil
    });
    if (currentAssets >= cap) {
      return 0;
    }

    uint256 maxDepositAssets = cap - currentAssets;
    return
      _toShares({assets: maxDepositAssets, index: index, rounding: Math.Rounding.Floor}) == 0
        ? 0
        : maxDepositAssets;
  }

  /**
   * @dev Returns the checkpoint, accounting for a scheduled update that is effective but not yet applied.
   * @return index The yield index at the checkpoint, expressed in RAY.
   * @return timestamp The checkpoint timestamp.
   * @return rate The target rate, in basis points.
   * @return pendingDue True if a scheduled update is accounted for.
   */
  function _getCheckpoint() internal view returns (uint120, uint40, uint16, bool) {
    sGhoStorage storage $ = _getSGhoStorage();
    uint40 effectiveAt = $.pendingRateEffectiveAt;
    if (effectiveAt != 0 && block.timestamp >= effectiveAt) {
      uint120 index = _accrueYieldIndex({
        index: $.yieldIndex,
        rate: $.targetRate,
        fromTimestamp: $.lastUpdate,
        toTimestamp: effectiveAt
      });
      return (index, effectiveAt, $.pendingTargetRate, true);
    }
    return ($.yieldIndex, $.lastUpdate, $.targetRate, false);
  }

  /**
   * @dev Calculates the current yield index, including yield accrued since the last checkpoint.
   * @return The current yield index, expressed in RAY.
   */
  function _getCurrentYieldIndex() internal view returns (uint120) {
    (uint120 index, uint40 timestamp, uint16 rate, ) = _getCheckpoint();
    return
      _accrueYieldIndex({
        index: index,
        rate: rate,
        fromTimestamp: timestamp,
        toTimestamp: block.timestamp
      });
  }

  /**
   * @dev Calculates `index * (1 + rate / year) ^ (toTimestamp - fromTimestamp)`.
   * @param index The yield index at `fromTimestamp`, expressed in RAY.
   * @param rate The annual rate, in basis points.
   * @param fromTimestamp The timestamp to accrue from.
   * @param toTimestamp The timestamp to accrue to.
   * @return The yield index at `toTimestamp`, expressed in RAY.
   */
  function _accrueYieldIndex(
    uint120 index,
    uint16 rate,
    uint40 fromTimestamp,
    uint256 toTimestamp
  ) internal pure returns (uint120) {
    if (rate == 0) return index;

    uint256 growthFactor = _calculateCompoundedInterest({
      rate: (uint256(rate) * WadRayMath.RAY) / PercentageMath.PERCENTAGE_FACTOR,
      lastUpdateTimestamp: fromTimestamp,
      currentTimestamp: toTimestamp
    });
    return uint256(index).mulDiv(growthFactor, WadRayMath.RAY).toUint120();
  }

  /**
   * @notice Compounds `rate / year` every second from `lastUpdateTimestamp` to `currentTimestamp`.
   * @dev Computes `(RAY + rate / year) ^ elapsed` in RAY by binary exponentiation, rounding every product down.
   * @dev It reverts if `rate * elapsed / year` exceeds `MAX_ACCRUAL_EXPONENT`, which bounds every product below `2^256`.
   * @param rate The annual rate, in RAY.
   * @param lastUpdateTimestamp The timestamp to accrue from.
   * @param currentTimestamp The timestamp to accrue to.
   * @return result The growth factor between the two timestamps, in RAY.
   */
  function _calculateCompoundedInterest(
    uint256 rate,
    uint40 lastUpdateTimestamp,
    uint256 currentTimestamp
  ) internal pure returns (uint256 result) {
    uint256 elapsed = currentTimestamp - uint256(lastUpdateTimestamp);
    if ((rate * elapsed) / MathUtils.SECONDS_PER_YEAR > MAX_ACCRUAL_EXPONENT * WadRayMath.RAY) {
      revert YieldIndexOverflow();
    }

    result = WadRayMath.RAY;
    if (elapsed == 0) return result;

    uint256 base = WadRayMath.RAY + rate / MathUtils.SECONDS_PER_YEAR;
    unchecked {
      while (true) {
        if (elapsed & 1 != 0) result = (result * base) / WadRayMath.RAY;
        elapsed >>= 1;
        if (elapsed == 0) return result;
        base = (base * base) / WadRayMath.RAY;
      }
    }
  }

  /**
   * @dev Calculates the amount of shares for the given assets at the given yield index.
   * @param index The yield index, expressed in RAY.
   */
  function _toShares(
    uint256 assets,
    uint256 index,
    Math.Rounding rounding
  ) internal pure returns (uint256) {
    return assets.mulDiv(WadRayMath.RAY, index, rounding);
  }

  /**
   * @dev Calculates the amount of assets for the given shares at the given yield index.
   * @param index The yield index, expressed in RAY.
   */
  function _toAssets(
    uint256 shares,
    uint256 index,
    Math.Rounding rounding
  ) internal pure returns (uint256) {
    return shares.mulDiv(index, WadRayMath.RAY, rounding);
  }
}
