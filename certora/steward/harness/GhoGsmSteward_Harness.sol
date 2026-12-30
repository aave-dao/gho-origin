// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {GhoGsmSteward} from 'src/contracts/misc/GhoGsmSteward.sol';

contract GhoGsmSteward_Harness is GhoGsmSteward {
  constructor(
    address admin,
    address guardian,
    address riskCouncil,
    address fixedFeeStrategyFactory
  ) GhoGsmSteward(admin, guardian, riskCouncil, fixedFeeStrategyFactory) {}
}
