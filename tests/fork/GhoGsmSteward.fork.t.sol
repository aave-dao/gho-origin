// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {Test} from 'forge-std/Test.sol';
import {IAccessControl} from 'openzeppelin-contracts/contracts/access/IAccessControl.sol';
import {IGsm} from 'src/contracts/facilitators/gsm/interfaces/IGsm.sol';
import {IGhoReserve} from 'src/contracts/facilitators/gsm/interfaces/IGhoReserve.sol';
import {IGsmFeeStrategy} from 'src/contracts/facilitators/gsm/feeStrategy/interfaces/IGsmFeeStrategy.sol';
import {FixedFeeStrategyFactory} from 'src/contracts/facilitators/gsm/feeStrategy/FixedFeeStrategyFactory.sol';
import {GhoGsmSteward} from 'src/contracts/misc/GhoGsmSteward.sol';
import {IGhoGsmSteward} from 'src/contracts/misc/interfaces/IGhoGsmSteward.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';

/// @dev Cheatcode missing from the installed version of forge-std
interface IVmEvmVersion {
  function setEvmVersion(string calldata evm) external;
}

/// @dev Uses the live GhoReserve of Arbitrum and all its GSMs
contract GhoGsmStewardForkTest is Test {
  IGhoReserve internal constant RESERVE = IGhoReserve(0xC912D64F9F649897dC0244da3835869d410d053e);
  address internal constant EXECUTOR = 0xFF1137243698CaA18EE364Cc966CF0e02A4e6327;

  address internal COUNCIL = makeAddr('COUNCIL');

  function testForkUpdateAllParameters() external {
    string memory rpc = vm.envOr('RPC_ARBITRUM', string(''));
    vm.skip(bytes(rpc).length == 0);
    // the live contracts use opcodes added after the EVM version of the config
    IVmEvmVersion(address(vm)).setEvmVersion('osaka');
    vm.createSelectFork(rpc, 536364240);

    GhoGsmSteward steward = new GhoGsmSteward({
      admin: EXECUTOR,
      guardian: makeAddr('GUARDIAN'),
      riskCouncil: COUNCIL,
      fixedFeeStrategyFactory: address(new FixedFeeStrategyFactory())
    });
    ParamLimits.RelativeLimits memory capLimits = ParamLimits.RelativeLimits({
      maxPercentChange: type(uint128).max,
      minValue: 0,
      maxValue: type(uint128).max
    });
    ParamLimits.AbsoluteLimits memory feeLimits = ParamLimits.AbsoluteLimits({
      maxAbsoluteChange: type(uint128).max,
      minValue: 0,
      maxValue: type(uint128).max
    });

    address[] memory gsms = RESERVE.getEntities();
    assertGt(gsms.length, 0);
    emit log_named_uint('GSMs', gsms.length);

    for (uint256 i = 0; i < gsms.length; i++) {
      IGsm gsm = IGsm(gsms[i]);
      vm.startPrank(EXECUTOR);
      IAccessControl(address(gsm)).grantRole(keccak256('CONFIGURATOR_ROLE'), address(steward));
      steward.setGsmExposureCapConfig(
        address(gsm),
        IGhoGsmSteward.GsmExposureCapConfig({minDelay: 1 days, exposureCap: capLimits})
      );
      steward.setGsmBuySellFeesConfig(
        address(gsm),
        IGhoGsmSteward.GsmBuySellFeesConfig({
          minDelay: 1 days,
          buyFee: feeLimits,
          sellFee: feeLimits
        })
      );
      vm.stopPrank();

      uint128 exposureCap = gsm.getExposureCap() + 1;
      uint256 buyFee = IGsmFeeStrategy(gsm.getFeeStrategy()).getBuyFee(1e4) + 1;
      uint256 sellFee = IGsmFeeStrategy(gsm.getFeeStrategy()).getSellFee(1e4) + 2;

      vm.startPrank(COUNCIL);
      steward.updateGsmExposureCap(address(gsm), exposureCap);
      steward.updateGsmBuySellFees({gsm: address(gsm), newBuyFee: buyFee, newSellFee: sellFee});
      vm.stopPrank();

      assertEq(gsm.getExposureCap(), exposureCap);
      assertEq(IGsmFeeStrategy(gsm.getFeeStrategy()).getBuyFee(1e4), buyFee);
      assertEq(IGsmFeeStrategy(gsm.getFeeStrategy()).getSellFee(1e4), sellFee);
    }
  }
}
