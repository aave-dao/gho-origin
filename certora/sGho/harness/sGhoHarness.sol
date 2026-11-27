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
}

/// @dev A second sGHO instance with independent storage for comparing vault quotes.
contract sGhoPeerHarness is sGhoHarness {}
