// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {AccessControl} from 'openzeppelin-contracts/contracts/access/AccessControl.sol';
import {Pausable} from 'openzeppelin-contracts/contracts/utils/Pausable.sol';
import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';

/**
 * @title PausableACL
 * @author Aave Labs
 * @notice Base contract with an admin and guardians that can pause it
 * @dev Contracts must restrict the functions to pause with `onlyRoleWhenNotPaused`
 */
abstract contract PausableACL is AccessControl, Pausable, IPausableACL {
  /// @inheritdoc IPausableACL
  bytes32 public constant PAUSE_GUARDIAN_ROLE = keccak256('PAUSE_GUARDIAN_ROLE');

  /// @dev Only addresses with `role` can call functions marked by this modifier, when not paused.
  modifier onlyRoleWhenNotPaused(bytes32 role) {
    _checkRole(role);
    _requireNotPaused();
    _;
  }

  /**
   * @dev Constructor
   * @param admin The address granted `DEFAULT_ADMIN_ROLE` and `PAUSE_GUARDIAN_ROLE`
   * @param guardian The address granted `PAUSE_GUARDIAN_ROLE`
   */
  constructor(address admin, address guardian) {
    require(admin != address(0) && guardian != address(0), ZeroAddress());

    _grantRole(DEFAULT_ADMIN_ROLE, admin);
    _grantRole(PAUSE_GUARDIAN_ROLE, admin);
    _grantRole(PAUSE_GUARDIAN_ROLE, guardian);
  }

  /// @inheritdoc IPausableACL
  function pause() external onlyRole(PAUSE_GUARDIAN_ROLE) {
    _pause();
  }

  /// @inheritdoc IPausableACL
  function unpause() external onlyRole(PAUSE_GUARDIAN_ROLE) {
    _unpause();
  }
}
