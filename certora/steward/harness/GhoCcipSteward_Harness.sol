// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {GhoCcipSteward} from 'src/contracts/misc/GhoCcipSteward.sol';

contract GhoCcipSteward_Harness is GhoCcipSteward {
  constructor(
    address admin,
    address guardian,
    address riskCouncil,
    address ghoTokenPool
  ) GhoCcipSteward(admin, guardian, riskCouncil, ghoTokenPool) {}
}
