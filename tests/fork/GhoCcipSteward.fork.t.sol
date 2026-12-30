// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {Test} from 'forge-std/Test.sol';
import {IUpgradeableLockReleaseTokenPool, RateLimiter} from 'src/contracts/dependencies/ccip/Ccip.sol';
import {GhoCcipSteward} from 'src/contracts/misc/GhoCcipSteward.sol';
import {IGhoCcipSteward} from 'src/contracts/misc/interfaces/IGhoCcipSteward.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/// @dev Cheatcode missing from the installed version of forge-std
interface IVmEvmVersion {
  function setEvmVersion(string calldata evm) external;
}

/// @dev Functions of the live token pools that are missing from the reduced interface
interface ITokenPool is IUpgradeableLockReleaseTokenPool {
  function owner() external view returns (address);

  function getSupportedChains() external view returns (uint64[] memory);
}

/// @dev Uses the live GHO token pools and all their lanes
contract GhoCcipStewardForkTest is Test {
  ITokenPool internal constant ETHEREUM_POOL =
    ITokenPool(0x06179f7C1be40863405f374E7f5F8806c728660A);
  ITokenPool internal constant ARBITRUM_POOL =
    ITokenPool(0xB94Ab28c6869466a46a42abA834ca2B3cECCA5eB);

  address internal COUNCIL = makeAddr('COUNCIL');

  function testForkEthereum() external {
    _selectFork('RPC_MAINNET', 26702042);
    GhoCcipSteward steward = _deploySteward(ETHEREUM_POOL);
    vm.prank(ETHEREUM_POOL.owner());
    ETHEREUM_POOL.setBridgeLimitAdmin(address(steward));

    uint256 bridgeLimit = ETHEREUM_POOL.getBridgeLimit() + 1;
    vm.prank(COUNCIL);
    steward.updateBridgeLimit(bridgeLimit);
    assertEq(ETHEREUM_POOL.getBridgeLimit(), bridgeLimit);

    _updateAllLanes(steward, ETHEREUM_POOL);
  }

  function testForkArbitrum() external {
    _selectFork('RPC_ARBITRUM', 536364240);
    GhoCcipSteward steward = _deploySteward(ARBITRUM_POOL);

    // the bridge limit only exists on Ethereum
    vm.expectRevert();
    vm.prank(COUNCIL);
    steward.updateBridgeLimit(1);

    _updateAllLanes(steward, ARBITRUM_POOL);
  }

  function _selectFork(string memory rpcName, uint256 blockNumber) internal {
    string memory rpc = vm.envOr(rpcName, string(''));
    vm.skip(bytes(rpc).length == 0);
    // the live contracts use opcodes added after the EVM version of the config
    IVmEvmVersion(address(vm)).setEvmVersion('osaka');
    vm.createSelectFork(rpc, blockNumber);
  }

  function _deploySteward(ITokenPool pool) internal returns (GhoCcipSteward) {
    address admin = pool.owner();
    GhoCcipSteward steward = new GhoCcipSteward({
      admin: admin,
      guardian: makeAddr('GUARDIAN'),
      riskCouncil: COUNCIL,
      ghoTokenPool: address(pool)
    });
    ParamLimits.AbsoluteLimits memory limits = ParamLimits.AbsoluteLimits({
      maxAbsoluteChange: 2,
      minValue: 0,
      maxValue: type(uint128).max
    });

    uint64[] memory lanes = pool.getSupportedChains();
    vm.startPrank(admin);
    pool.setRateLimitAdmin(address(steward));
    steward.setBridgeLimitConfig(
      IGhoCcipSteward.BridgeLimitConfig({
        minDelay: 1 days,
        bridgeLimit: ParamLimits.RelativeLimits({
          maxPercentChange: 100_00,
          minValue: 0,
          maxValue: type(uint128).max
        })
      })
    );
    for (uint256 i = 0; i < lanes.length; i++) {
      steward.setRateLimitConfig(
        lanes[i],
        IGhoCcipSteward.RateLimitConfig({minDelay: 1 days, capacity: limits, rate: limits})
      );
    }
    vm.stopPrank();
    return steward;
  }

  function _updateAllLanes(GhoCcipSteward steward, ITokenPool pool) internal {
    uint64[] memory lanes = pool.getSupportedChains();
    assertGt(lanes.length, 0);
    emit log_named_uint('Lanes', lanes.length);

    for (uint256 i = 0; i < lanes.length; i++) {
      IGhoCcipSteward.RateLimit memory outbound = _increase(
        pool.getCurrentOutboundRateLimiterState(lanes[i]),
        1
      );
      IGhoCcipSteward.RateLimit memory inbound = _increase(
        pool.getCurrentInboundRateLimiterState(lanes[i]),
        2
      );
      vm.prank(COUNCIL);
      steward.updateRateLimit(lanes[i], outbound, inbound);

      _assertLimit(pool.getCurrentOutboundRateLimiterState(lanes[i]), outbound);
      _assertLimit(pool.getCurrentInboundRateLimiterState(lanes[i]), inbound);
    }
  }

  function _assertLimit(
    RateLimiter.TokenBucket memory current,
    IGhoCcipSteward.RateLimit memory expected
  ) internal pure {
    assertTrue(current.isEnabled);
    assertEq(current.capacity, expected.capacity);
    assertEq(current.rate, expected.rate);
  }

  function _increase(
    RateLimiter.TokenBucket memory current,
    uint128 amount
  ) internal pure returns (IGhoCcipSteward.RateLimit memory) {
    return
      IGhoCcipSteward.RateLimit({capacity: current.capacity + amount, rate: current.rate + amount});
  }
}
