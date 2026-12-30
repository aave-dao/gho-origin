// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IGhoAaveSteward} from 'src/contracts/misc/interfaces/IGhoAaveSteward.sol';
import {GhoAaveSteward} from 'src/contracts/misc/GhoAaveSteward.sol';
import {GhoBucketSteward} from 'src/contracts/misc/GhoBucketSteward.sol';
import {GhoCcipSteward} from 'src/contracts/misc/GhoCcipSteward.sol';
import {GhoGsmSteward} from 'src/contracts/misc/GhoGsmSteward.sol';

contract GhoStewardProcedure {
  function _deployGhoAaveSteward(
    address owner,
    address poolAddressesProvider,
    address poolDataProvider,
    address ghoToken,
    address riskCouncil,
    IGhoAaveSteward.BorrowRateConfig memory borrowRateConfig
  ) internal returns (address) {
    return
      address(
        new GhoAaveSteward(
          owner,
          poolAddressesProvider,
          poolDataProvider,
          ghoToken,
          riskCouncil,
          borrowRateConfig
        )
      );
  }

  function _deployGhoBucketSteward(
    address admin,
    address guardian,
    address riskCouncil,
    address ghoToken
  ) internal returns (address) {
    return
      address(
        new GhoBucketSteward({
          admin: admin,
          guardian: guardian,
          riskCouncil: riskCouncil,
          ghoToken: ghoToken
        })
      );
  }

  function _deployGhoCcipSteward(
    address admin,
    address guardian,
    address riskCouncil,
    address ghoTokenPool
  ) internal returns (address) {
    return
      address(
        new GhoCcipSteward({
          admin: admin,
          guardian: guardian,
          riskCouncil: riskCouncil,
          ghoTokenPool: ghoTokenPool
        })
      );
  }

  function _deployGhoGsmSteward(
    address admin,
    address guardian,
    address riskCouncil,
    address fixedFeeStrategyFactory
  ) internal returns (address) {
    return
      address(
        new GhoGsmSteward({
          admin: admin,
          guardian: guardian,
          riskCouncil: riskCouncil,
          fixedFeeStrategyFactory: fixedFeeStrategyFactory
        })
      );
  }
}
