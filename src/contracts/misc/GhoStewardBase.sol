// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {PausableACL} from 'src/contracts/misc/PausableACL.sol';

/**
 * @title GhoStewardBase
 * @author Aave Labs
 * @notice Base contract of the GHO stewards, whose parameters are updated by the Risk Council
 */
abstract contract GhoStewardBase is PausableACL, IGhoStewardBase {
  /// @inheritdoc IGhoStewardBase
  bytes32 public constant RISK_COUNCIL_ROLE = keccak256('RISK_COUNCIL_ROLE');

  /**
   * @dev Constructor
   * @param admin The address granted `DEFAULT_ADMIN_ROLE` and `PAUSE_GUARDIAN_ROLE`
   * @param guardian The address granted `PAUSE_GUARDIAN_ROLE`
   * @param riskCouncil The address granted `RISK_COUNCIL_ROLE`
   */
  constructor(address admin, address guardian, address riskCouncil) PausableACL(admin, guardian) {
    require(riskCouncil != address(0), ZeroAddress());

    _grantRole(RISK_COUNCIL_ROLE, riskCouncil);
  }
}
