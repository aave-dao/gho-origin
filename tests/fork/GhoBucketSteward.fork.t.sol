// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {Test} from 'forge-std/Test.sol';
import {IGhoToken} from 'src/contracts/gho/interfaces/IGhoToken.sol';
import {GhoBucketSteward} from 'src/contracts/misc/GhoBucketSteward.sol';
import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {IGhoBucketSteward} from 'src/contracts/misc/interfaces/IGhoBucketSteward.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/// @dev Cheatcode missing from the installed version of forge-std
interface IVmEvmVersion {
  function setEvmVersion(string calldata evm) external;
}

/// @dev Uses the live GHO token of Ethereum and all its facilitators
contract GhoBucketStewardForkTest is Test {
  IGhoToken internal constant GHO = IGhoToken(0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f);
  address internal constant EXECUTOR = 0x5300A1a15135EA4dc7aD5a167152C01EFc9b192A;

  address internal COUNCIL = makeAddr('COUNCIL');

  function testForkUpdateAllFacilitators() external {
    string memory rpc = vm.envOr('RPC_MAINNET', string(''));
    vm.skip(bytes(rpc).length == 0);
    // the live contracts use opcodes added after the EVM version of the config
    IVmEvmVersion(address(vm)).setEvmVersion('osaka');
    vm.createSelectFork(rpc, 26702042);

    GhoBucketSteward steward = new GhoBucketSteward({
      admin: EXECUTOR,
      guardian: makeAddr('GUARDIAN'),
      riskCouncil: COUNCIL,
      ghoToken: address(GHO)
    });
    bytes32 bucketManagerRole = GHO.BUCKET_MANAGER_ROLE();
    vm.prank(EXECUTOR);
    GHO.grantRole(bucketManagerRole, address(steward));

    address[] memory facilitators = GHO.getFacilitatorsList();
    assertGt(facilitators.length, 0);
    emit log_named_uint('Facilitators', facilitators.length);

    for (uint256 i = 0; i < facilitators.length; i++) {
      address facilitator = facilitators[i];
      vm.prank(EXECUTOR);
      steward.setFacilitatorBucketCapacityConfig(
        facilitator,
        IGhoBucketSteward.FacilitatorBucketCapacityConfig({
          minDelay: 1 days,
          bucketCapacity: ParamLimits.RelativeLimits({
            maxPercentChange: 100_00,
            minValue: 0,
            maxValue: type(uint128).max
          })
        })
      );

      (uint256 capacity, ) = GHO.getFacilitatorBucket(facilitator);
      if (capacity == 0) {
        vm.expectRevert(IGhoStewardBase.UpdateFromZeroNotAllowed.selector);
        vm.prank(COUNCIL);
        steward.updateFacilitatorBucketCapacity(facilitator, 1);
        continue;
      }

      vm.prank(COUNCIL);
      steward.updateFacilitatorBucketCapacity(facilitator, uint128(2 * capacity));
      (uint256 newCapacity, ) = GHO.getFacilitatorBucket(facilitator);
      assertEq(newCapacity, 2 * capacity);
    }
  }
}
