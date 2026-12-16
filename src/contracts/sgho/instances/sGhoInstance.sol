// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.19;

import {sGho} from 'src/contracts/sgho/sGho.sol';

/**
 * @title sGhoInstance
 * @author TokenLogic & Aave Labs
 * @notice Deployable implementation of the sGHO vault.
 */
contract sGhoInstance is sGho {
  /// @dev Same revision as `sGhoInstanceStoragePatch`, so mainnet ends locked at the revision new chains initialize at
  uint64 public constant SGHO_REVISION = 2;

  constructor() {
    _disableInitializers();
  }

  /**
   * @notice Initializes the sGHO vault.
   * @param gho Address of the underlying GHO token.
   * @param initialSupplyCap The supply cap for the vault, in whole assets.
   * @param owner The address granted `DEFAULT_ADMIN_ROLE` and `PAUSE_GUARDIAN_ROLE`.
   * @param initialYieldIndex The initial yield index, expressed in RAY.
   * @param initialLastUpdate The initial checkpoint timestamp.
   * @param initialTargetRate The initial target rate, in basis points.
   */
  function initialize(
    address gho,
    uint40 initialSupplyCap,
    address owner,
    uint120 initialYieldIndex,
    uint40 initialLastUpdate,
    uint16 initialTargetRate
  ) external reinitializer(SGHO_REVISION) {
    __sGho_init({
      gho: gho,
      initialSupplyCap: initialSupplyCap,
      owner: owner,
      initialYieldIndex: initialYieldIndex,
      initialLastUpdate: initialLastUpdate,
      initialTargetRate: initialTargetRate
    });
  }
}
