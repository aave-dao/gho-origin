// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';

/**
 * @title IGhoStewardBase
 * @author Aave Labs
 * @notice Defines the behaviour shared by the GHO stewards
 */
interface IGhoStewardBase is IPausableACL {
  error NoChange();

  /// @dev The current value is 0, and only the DAO can change it.
  error UpdateFromZeroNotAllowed();

  /// @notice Returns the identifier of the Risk Council Role
  function RISK_COUNCIL_ROLE() external pure returns (bytes32);
}
