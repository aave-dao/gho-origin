// SPDX-License-Identifier: agpl-3
pragma solidity ^0.8.19;

import {sGhoInstance} from 'src/contracts/sgho/instances/sGhoInstance.sol';

contract sGhoHarness is sGhoInstance {
  /// @dev The index every conversion uses: storage plus a due scheduled rate plus accrual to now.
  function currentYieldIndex() external view returns (uint256) {
    return _getCurrentYieldIndex();
  }

  // Raw storage fields. The public getters return the resolved checkpoint, not storage.
  function storedYieldIndex() external view returns (uint120) {
    return _getSGhoStorage().yieldIndex;
  }

  function storedLastUpdate() external view returns (uint40) {
    return _getSGhoStorage().lastUpdate;
  }

  function storedTargetRate() external view returns (uint16) {
    return _getSGhoStorage().targetRate;
  }

  function storedPendingRateEffectiveAt() external view returns (uint40) {
    return _getSGhoStorage().pendingRateEffectiveAt;
  }

  function storedPendingTargetRate() external view returns (uint16) {
    return _getSGhoStorage().pendingTargetRate;
  }

  function accrueYieldIndex(
    uint120 index,
    uint16 rateBps,
    uint40 start,
    uint256 end
  ) external pure returns (uint120) {
    return _accrueYieldIndex(index, rateBps, start, end);
  }

  function calculateCompoundedInterest(
    uint256 rate,
    uint40 start,
    uint256 end
  ) external pure returns (uint256) {
    return _calculateCompoundedInterest(rate, start, end);
  }

  function initializedVersion() external view returns (uint64) {
    return _getInitializedVersion();
  }
}
