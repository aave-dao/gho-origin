// SPDX-License-Identifier: agpl-3
pragma solidity ^0.8.19;

import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {SafeCast} from 'openzeppelin-contracts/contracts/utils/math/SafeCast.sol';
import {WadRayMath} from 'aave-v3-origin/contracts/protocol/libraries/math/WadRayMath.sol';
import {sGho} from 'src/contracts/sgho/sGho.sol';

/**
 * @title sGhoInstanceStoragePatch
 * @author TokenLogic & Aave Labs
 * @notice One-off implementation that migrates the live Ethereum mainnet sGHO to the repacked storage layout.
 * @dev The proxy is upgraded to this patch (atomically with `initialize`) and then to `sGhoInstance`,
 * so no migration logic remains in the final implementation.
 */
contract sGhoInstanceStoragePatch is sGho {
  using Math for uint256;
  using SafeCast for uint256;

  /// @dev Same as `sGhoInstance.SGHO_REVISION`, so the final swap needs no initializer call
  uint64 public constant SGHO_REVISION = 2;

  /// @dev Thrown when the new yield index is below the previous yield index at the current timestamp
  error YieldIndexDecreased();

  constructor() {
    _disableInitializers();
  }

  /**
   * @notice Rewrites the namespaced storage from the previous two-slot layout into the repacked layout.
   * @dev Must run atomically with the implementation swap.
   * @dev Sets the checkpoint to `initialYieldIndex` at `initialLastUpdate` and keeps `targetRate`.
   * @dev Converts `supplyCap` to whole assets and zeroes the second slot of the previous layout.
   * @dev Reverts with `InvalidLastUpdate` if `initialLastUpdate` is zero or after the current timestamp.
   * @dev Reverts with `YieldIndexDecreased` if the new yield index is below the previous one at the current timestamp.
   *
   * Previous layout:
   *   slot 0: yieldIndex(uint176) | lastUpdate(uint64) << 176 | targetRate(uint16) << 240
   *   slot 1: supplyCap(uint160, asset terms) | ratePerSecond(uint96) << 160
   *
   * @param initialYieldIndex The yield index at `initialLastUpdate`, expressed in RAY.
   * @param initialLastUpdate The checkpoint timestamp.
   */
  function initialize(
    uint120 initialYieldIndex,
    uint40 initialLastUpdate
  ) external reinitializer(SGHO_REVISION) {
    if (initialLastUpdate == 0 || initialLastUpdate > block.timestamp) {
      revert InvalidLastUpdate();
    }

    uint256 slot0;
    uint256 slot1;
    assembly {
      slot0 := sload(sGhoStorageLocation)
      slot1 := sload(add(sGhoStorageLocation, 1))
    }

    // The plain casts extract the fields of the packed previous layout, truncating on purpose
    uint256 previousYieldIndex = uint176(slot0);
    uint256 previousLastUpdate = uint64(slot0 >> 176);
    uint16 targetRate_ = uint16(slot0 >> 240);
    uint256 ratePerSecond = uint96(slot1 >> 160);
    uint40 supplyCap_ = (uint256(uint160(slot1)) / 10 ** decimals()).toUint40();

    // Accrues linearly from the previous checkpoint, as the previous implementation does
    uint256 previousCurrentYieldIndex = previousYieldIndex.mulDiv(
      WadRayMath.RAY + ratePerSecond * (block.timestamp - previousLastUpdate),
      WadRayMath.RAY
    );

    assembly {
      sstore(sGhoStorageLocation, 0)
      sstore(add(sGhoStorageLocation, 1), 0)
    }

    sGhoStorage storage $ = _getSGhoStorage();
    $.yieldIndex = initialYieldIndex;
    $.lastUpdate = initialLastUpdate;
    $.targetRate = targetRate_;
    $.supplyCap = supplyCap_;

    if (_getCurrentYieldIndex() < previousCurrentYieldIndex) revert YieldIndexDecreased();

    emit YieldUpdated(initialYieldIndex, targetRate_, initialLastUpdate);
  }
}
