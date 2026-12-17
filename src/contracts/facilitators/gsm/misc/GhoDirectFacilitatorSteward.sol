// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.10;

import {Ownable2StepWithGuardian} from 'solidity-utils/contracts/access-control/Ownable2StepWithGuardian.sol';
import {IGhoDirectFacilitator} from 'src/contracts/facilitators/gsm/interfaces/IGhoDirectFacilitator.sol';
import {IGhoDirectFacilitatorSteward} from 'src/contracts/facilitators/gsm/misc/IGhoDirectFacilitatorSteward.sol';

/**
 * @title GhoDirectFacilitatorSteward
 * @author TokenLogic
 * @notice Steward to manage emergency actions on any GhoDirectFacilitator.
 * @dev Must hold DEFAULT_ADMIN_ROLE on the target facilitator.
 */
contract GhoDirectFacilitatorSteward is IGhoDirectFacilitatorSteward, Ownable2StepWithGuardian {
  constructor(
    address initialOwner,
    address initialGuardian
  ) Ownable2StepWithGuardian(initialOwner, initialGuardian) {}

  /// @inheritdoc IGhoDirectFacilitatorSteward
  function revokeMinter(address facilitator, address account) external onlyOwnerOrGuardian {
    IGhoDirectFacilitator(facilitator).revokeRole(
      IGhoDirectFacilitator(facilitator).MINTER_ROLE(),
      account
    );
  }
}
