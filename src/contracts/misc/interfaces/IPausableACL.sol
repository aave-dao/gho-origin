// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IAccessControl} from 'openzeppelin-contracts/contracts/access/IAccessControl.sol';

/**
 * @title IPausableACL
 * @author Aave Labs
 * @notice Defines the behaviour of a PausableACL
 */
interface IPausableACL is IAccessControl {
  error ZeroAddress();

  /**
   * @notice Pauses the functions restricted by `onlyRoleWhenNotPaused`
   * @dev Only callable by addresses with `PAUSE_GUARDIAN_ROLE` role
   */
  function pause() external;

  /**
   * @notice Unpauses the functions restricted by `onlyRoleWhenNotPaused`
   * @dev Only callable by addresses with `PAUSE_GUARDIAN_ROLE` role
   */
  function unpause() external;

  /// @notice Returns the identifier of the Pause Guardian Role
  function PAUSE_GUARDIAN_ROLE() external pure returns (bytes32);
}
