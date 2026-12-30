// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Pausable} from 'openzeppelin-contracts/contracts/utils/Pausable.sol';
import {IGhoStewardBase} from 'src/contracts/misc/interfaces/IGhoStewardBase.sol';
import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';
import {IGhoGsmSteward} from 'src/contracts/misc/interfaces/IGhoGsmSteward.sol';
import './TestGhoBase.t.sol';

contract TestGhoGsmSteward is TestGhoBase {
  uint40 internal constant MIN_DELAY = 1 days;
  uint128 internal constant NO_LIMIT = type(uint128).max;
  uint128 internal constant BUY_FEE = 1000;
  uint128 internal constant SELL_FEE = 500;

  address internal ADMIN = makeAddr('ADMIN');
  address internal GUARDIAN = makeAddr('GUARDIAN');
  address internal GSM;

  bytes32 internal RISK_COUNCIL_ROLE;
  bytes32 internal STEWARD_GUARDIAN_ROLE;

  function setUp() public {
    GSM = address(GHO_GSM);
    FIXED_FEE_STRATEGY_FACTORY = new FixedFeeStrategyFactory();
    GHO_GSM_STEWARD = GhoGsmSteward(
      _deployGhoGsmSteward({
        admin: ADMIN,
        guardian: GUARDIAN,
        riskCouncil: RISK_COUNCIL,
        fixedFeeStrategyFactory: address(FIXED_FEE_STRATEGY_FACTORY)
      })
    );
    RISK_COUNCIL_ROLE = GHO_GSM_STEWARD.RISK_COUNCIL_ROLE();
    STEWARD_GUARDIAN_ROLE = GHO_GSM_STEWARD.PAUSE_GUARDIAN_ROLE();

    GHO_GSM.grantRole(GSM_CONFIGURATOR_ROLE, address(GHO_GSM_STEWARD));
    GHO_GSM.updateFeeStrategy(address(new FixedFeeStrategy(BUY_FEE, SELL_FEE)));

    _setExposureCapConfig(_exposureCapConfig());
    _setFeesConfig(_feesConfig());
    vm.warp(MIN_DELAY);
  }

  function testConstructor() public view {
    assertTrue(GHO_GSM_STEWARD.hasRole(DEFAULT_ADMIN_ROLE, ADMIN));
    assertTrue(GHO_GSM_STEWARD.hasRole(STEWARD_GUARDIAN_ROLE, ADMIN));
    assertTrue(GHO_GSM_STEWARD.hasRole(STEWARD_GUARDIAN_ROLE, GUARDIAN));
    assertTrue(GHO_GSM_STEWARD.hasRole(RISK_COUNCIL_ROLE, RISK_COUNCIL));
    assertFalse(GHO_GSM_STEWARD.hasRole(RISK_COUNCIL_ROLE, ADMIN));
    assertFalse(GHO_GSM_STEWARD.hasRole(DEFAULT_ADMIN_ROLE, address(this)));
    assertFalse(GHO_GSM_STEWARD.hasRole(DEFAULT_ADMIN_ROLE, GUARDIAN));
    assertEq(GHO_GSM_STEWARD.FIXED_FEE_STRATEGY_FACTORY(), address(FIXED_FEE_STRATEGY_FACTORY));
  }

  function testRevertConstructorZeroAddress() public {
    address factory = address(FIXED_FEE_STRATEGY_FACTORY);
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoGsmSteward(address(0), GUARDIAN, RISK_COUNCIL, factory);
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoGsmSteward(ADMIN, address(0), RISK_COUNCIL, factory);
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoGsmSteward(ADMIN, GUARDIAN, address(0), factory);
    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    new GhoGsmSteward(ADMIN, GUARDIAN, RISK_COUNCIL, address(0));
  }

  function testSetGsmExposureCapConfig() public {
    IGhoGsmSteward.GsmExposureCapConfig memory config = _exposureCapConfig();
    config.exposureCap.minValue = 5;

    vm.expectEmit(address(GHO_GSM_STEWARD));
    emit IGhoGsmSteward.GsmExposureCapConfigUpdated(GSM, config);
    _setExposureCapConfig(config);

    assertEq(abi.encode(GHO_GSM_STEWARD.getGsmExposureCapConfig(GSM)), abi.encode(config));
  }

  function testSetGsmBuySellFeesConfig() public {
    IGhoGsmSteward.GsmBuySellFeesConfig memory config = _feesConfig();
    config.buyFee.maxAbsoluteChange = 1;

    vm.expectEmit(address(GHO_GSM_STEWARD));
    emit IGhoGsmSteward.GsmBuySellFeesConfigUpdated(GSM, config);
    _setFeesConfig(config);

    assertEq(abi.encode(GHO_GSM_STEWARD.getGsmBuySellFeesConfig(GSM)), abi.encode(config));
  }

  function testSetGsmBuySellFeesConfigKeepsDelay() public {
    _updateFees(BUY_FEE + 1, SELL_FEE);
    _setFeesConfig(_feesConfig());

    assertEq(GHO_GSM_STEWARD.getGsmBuySellFeesLastUpdated(GSM), vm.getBlockTimestamp());
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateFees(BUY_FEE + 2, SELL_FEE);
  }

  function testSetGsmExposureCapConfigKeepsDelay() public {
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 1);
    _setExposureCapConfig(_exposureCapConfig());

    assertEq(GHO_GSM_STEWARD.getGsmExposureCapLastUpdated(GSM), vm.getBlockTimestamp());
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 2);
  }

  function testRevertSetConfigNotAdmin() public {
    bytes memory err = AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(
      DEFAULT_ADMIN_ROLE,
      RISK_COUNCIL
    );
    vm.startPrank(RISK_COUNCIL);
    vm.expectRevert(err);
    GHO_GSM_STEWARD.setGsmExposureCapConfig(GSM, _exposureCapConfig());
    vm.expectRevert(err);
    GHO_GSM_STEWARD.setGsmBuySellFeesConfig(GSM, _feesConfig());
    vm.stopPrank();
  }

  function testRevertSetConfigMinAboveMax() public {
    IGhoGsmSteward.GsmExposureCapConfig memory exposureCap = _exposureCapConfig();
    (exposureCap.exposureCap.minValue, exposureCap.exposureCap.maxValue) = (2, 1);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    _setExposureCapConfig(exposureCap);

    IGhoGsmSteward.GsmBuySellFeesConfig memory fees = _feesConfig();
    (fees.buyFee.minValue, fees.buyFee.maxValue) = (2, 1);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    _setFeesConfig(fees);

    fees = _feesConfig();
    (fees.sellFee.minValue, fees.sellFee.maxValue) = (2, 1);
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    _setFeesConfig(fees);
  }

  function testPause() public {
    address[2] memory callers = [ADMIN, GUARDIAN];
    for (uint256 i = 0; i < callers.length; i++) {
      vm.prank(callers[i]);
      GHO_GSM_STEWARD.pause();

      vm.startPrank(RISK_COUNCIL);
      vm.expectRevert(Pausable.EnforcedPause.selector);
      GHO_GSM_STEWARD.updateGsmExposureCap(GSM, DEFAULT_GSM_USDX_EXPOSURE + 1);
      vm.expectRevert(Pausable.EnforcedPause.selector);
      GHO_GSM_STEWARD.updateGsmBuySellFees(GSM, BUY_FEE + 1, SELL_FEE);
      vm.stopPrank();

      vm.prank(callers[i]);
      GHO_GSM_STEWARD.unpause();
      assertFalse(GHO_GSM_STEWARD.paused());
    }

    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 1);
  }

  function testRevertPauseNotAuthorized() public {
    bytes memory err = AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(
      STEWARD_GUARDIAN_ROLE,
      RISK_COUNCIL
    );
    vm.startPrank(RISK_COUNCIL);
    vm.expectRevert(err);
    GHO_GSM_STEWARD.pause();
    vm.expectRevert(err);
    GHO_GSM_STEWARD.unpause();
    vm.stopPrank();
  }

  function testRevertUpdateNotRiskCouncil() public {
    bytes memory err = AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(RISK_COUNCIL_ROLE, ADMIN);
    vm.startPrank(ADMIN);
    vm.expectRevert(err);
    GHO_GSM_STEWARD.updateGsmExposureCap(GSM, DEFAULT_GSM_USDX_EXPOSURE + 1);
    vm.expectRevert(err);
    GHO_GSM_STEWARD.updateGsmBuySellFees(GSM, BUY_FEE + 1, SELL_FEE);
    vm.stopPrank();
  }

  function testReplaceRiskCouncil() public {
    vm.startPrank(ADMIN);
    GHO_GSM_STEWARD.revokeRole(RISK_COUNCIL_ROLE, RISK_COUNCIL);
    GHO_GSM_STEWARD.grantRole(RISK_COUNCIL_ROLE, ALICE);
    vm.stopPrank();

    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(RISK_COUNCIL_ROLE, RISK_COUNCIL));
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 1);

    vm.prank(ALICE);
    GHO_GSM_STEWARD.updateGsmExposureCap(GSM, DEFAULT_GSM_USDX_EXPOSURE + 1);
  }

  /// @dev The limits of a GSM do not apply to the others
  function testRevertUpdateNotConfigured() public {
    GHO_GSM_4626.grantRole(GSM_CONFIGURATOR_ROLE, address(GHO_GSM_STEWARD));
    address gsm = address(GHO_GSM_4626);

    vm.startPrank(RISK_COUNCIL);
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    GHO_GSM_STEWARD.updateGsmExposureCap(gsm, DEFAULT_GSM_USDX_EXPOSURE + 1);
    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    GHO_GSM_STEWARD.updateGsmBuySellFees(gsm, BUY_FEE + 1, SELL_FEE);
    vm.stopPrank();
  }

  function testUpdateGsmExposureCap() public {
    _updateExposureCap(2 * DEFAULT_GSM_USDX_EXPOSURE);
    assertEq(GHO_GSM.getExposureCap(), 2 * DEFAULT_GSM_USDX_EXPOSURE);

    assertEq(GHO_GSM_STEWARD.getGsmExposureCapLastUpdated(GSM), vm.getBlockTimestamp());
    assertEq(GHO_GSM_STEWARD.getGsmBuySellFeesLastUpdated(GSM), 0);
  }

  function testRevertUpdateGsmExposureCapNoChange() public {
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE);
  }

  /// @dev The Risk Council can stop a GSM by lowering its cap to 0, but only the DAO can raise it again
  function testRevertUpdateFromZero() public {
    // even without any limit on the change
    IGhoGsmSteward.GsmExposureCapConfig memory config = _exposureCapConfig();
    config.exposureCap.maxPercentChange = NO_LIMIT;
    _setExposureCapConfig(config);

    _updateExposureCap(0);
    assertEq(GHO_GSM.getExposureCap(), 0);

    skip(MIN_DELAY);
    vm.expectRevert(IGhoStewardBase.UpdateFromZeroNotAllowed.selector);
    _updateExposureCap(1);

    GHO_GSM.updateExposureCap(100);
    _updateExposureCap(101);
  }

  function testUpdateGsmBuySellFees() public {
    _updateFees(BUY_FEE + 50, SELL_FEE - 30);
    _assertFees(BUY_FEE + 50, SELL_FEE - 30);

    address[] memory strategies = FIXED_FEE_STRATEGY_FACTORY.getFixedFeeStrategies();
    assertEq(strategies.length, 1);
    assertEq(GHO_GSM.getFeeStrategy(), strategies[0]);

    assertEq(GHO_GSM_STEWARD.getGsmBuySellFeesLastUpdated(GSM), vm.getBlockTimestamp());
    assertEq(GHO_GSM_STEWARD.getGsmExposureCapLastUpdated(GSM), 0);
  }

  /// @dev Updating one fee also starts the delay of the other
  function testUpdateGsmBuySellFeesShareDelay() public {
    _updateFees(BUY_FEE + 1, SELL_FEE);

    skip(MIN_DELAY - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateFees(BUY_FEE + 1, SELL_FEE + 1);

    skip(1);
    _updateFees(BUY_FEE + 1, SELL_FEE + 1);
    _assertFees(BUY_FEE + 1, SELL_FEE + 1);

    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateFees(BUY_FEE + 2, SELL_FEE + 1);
  }

  function testUpdateGsmBuySellFeesFromAndToZero() public {
    GHO_GSM.updateFeeStrategy(address(new FixedFeeStrategy(0, 30)));

    _updateFees(30, 0);
    _assertFees(30, 0);
  }

  function testRevertUpdateGsmBuySellFeesMaxChange() public {
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    _updateFees(BUY_FEE + 51, SELL_FEE);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    _updateFees(BUY_FEE - 51, SELL_FEE);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    _updateFees(BUY_FEE, SELL_FEE + 31);
    vm.expectRevert(ParamLimits.MaxChangeExceeded.selector);
    _updateFees(BUY_FEE, SELL_FEE - 31);
  }

  function testRevertUpdateGsmBuySellFeesNotInRange() public {
    IGhoGsmSteward.GsmBuySellFeesConfig memory config = _feesConfig();
    (config.buyFee.minValue, config.buyFee.maxValue) = (BUY_FEE - 10, BUY_FEE + 10);
    (config.sellFee.minValue, config.sellFee.maxValue) = (SELL_FEE - 10, SELL_FEE + 10);
    _setFeesConfig(config);

    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateFees(BUY_FEE + 11, SELL_FEE);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateFees(BUY_FEE - 11, SELL_FEE);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateFees(BUY_FEE, SELL_FEE + 11);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateFees(BUY_FEE, SELL_FEE - 11);

    _updateFees(BUY_FEE + 10, SELL_FEE - 10);
    _assertFees(BUY_FEE + 10, SELL_FEE - 10);
  }

  /// @dev A fee outside its range does not block the update of the other
  function testUpdateGsmBuySellFeesUnchangedFeeNotValidated() public {
    IGhoGsmSteward.GsmBuySellFeesConfig memory config = _feesConfig();
    config.buyFee.maxValue = BUY_FEE - 1;
    _setFeesConfig(config);
    _updateFees(BUY_FEE, SELL_FEE + 1);
    _assertFees(BUY_FEE, SELL_FEE + 1);

    config = _feesConfig();
    config.sellFee.maxValue = SELL_FEE - 1;
    _setFeesConfig(config);
    skip(MIN_DELAY);
    _updateFees(BUY_FEE + 1, SELL_FEE + 1);
    _assertFees(BUY_FEE + 1, SELL_FEE + 1);
  }

  function testRevertUpdateGsmBuySellFeesNoChange() public {
    vm.expectRevert(IGhoStewardBase.NoChange.selector);
    _updateFees(BUY_FEE, SELL_FEE);
  }

  function testRevertUpdateGsmBuySellFeesNoFeeStrategy() public {
    GHO_GSM.updateFeeStrategy(address(0));
    vm.expectRevert(IGhoGsmSteward.FeeStrategyNotFound.selector);
    _updateFees(BUY_FEE, SELL_FEE);
  }

  function testMinDelay() public {
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 1);

    skip(MIN_DELAY - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 2);

    skip(1);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 2);
  }

  /// @dev The exposure cap and the fees have their own delay
  function testDelaysAreIndependent() public {
    IGhoGsmSteward.GsmBuySellFeesConfig memory config = _feesConfig();
    config.minDelay = 2 * MIN_DELAY;
    _setFeesConfig(config);
    skip(MIN_DELAY);

    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 1);
    _updateFees(BUY_FEE + 1, SELL_FEE);

    skip(MIN_DELAY);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 2);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    _updateFees(BUY_FEE + 2, SELL_FEE);

    skip(MIN_DELAY);
    _updateFees(BUY_FEE + 2, SELL_FEE);
  }

  function testValueRange() public {
    IGhoGsmSteward.GsmExposureCapConfig memory config = _exposureCapConfig();
    config.exposureCap.minValue = DEFAULT_GSM_USDX_EXPOSURE - 10;
    config.exposureCap.maxValue = DEFAULT_GSM_USDX_EXPOSURE + 10;
    _setExposureCapConfig(config);

    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE - 11);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 11);

    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE - 10);
    skip(MIN_DELAY);
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 10);
  }

  function testRevertUpdateIfStewardLostRole() public {
    GHO_GSM.revokeRole(GSM_CONFIGURATOR_ROLE, address(GHO_GSM_STEWARD));

    vm.expectRevert(
      AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(GSM_CONFIGURATOR_ROLE, address(GHO_GSM_STEWARD))
    );
    _updateExposureCap(DEFAULT_GSM_USDX_EXPOSURE + 1);
  }

  function _updateExposureCap(uint128 newExposureCap) internal {
    vm.prank(RISK_COUNCIL);
    GHO_GSM_STEWARD.updateGsmExposureCap(GSM, newExposureCap);
  }

  function _updateFees(uint256 buyFee, uint256 sellFee) internal {
    vm.prank(RISK_COUNCIL);
    GHO_GSM_STEWARD.updateGsmBuySellFees({gsm: GSM, newBuyFee: buyFee, newSellFee: sellFee});
  }

  function _setExposureCapConfig(IGhoGsmSteward.GsmExposureCapConfig memory config) internal {
    vm.prank(ADMIN);
    GHO_GSM_STEWARD.setGsmExposureCapConfig(GSM, config);
  }

  function _setFeesConfig(IGhoGsmSteward.GsmBuySellFeesConfig memory config) internal {
    vm.prank(ADMIN);
    GHO_GSM_STEWARD.setGsmBuySellFeesConfig(GSM, config);
  }

  function _assertFees(uint256 buyFee, uint256 sellFee) internal view {
    IGsmFeeStrategy strategy = IGsmFeeStrategy(GHO_GSM.getFeeStrategy());
    assertEq(strategy.getBuyFee(1e4), buyFee);
    assertEq(strategy.getSellFee(1e4), sellFee);
  }

  function _exposureCapConfig() internal pure returns (IGhoGsmSteward.GsmExposureCapConfig memory) {
    return
      IGhoGsmSteward.GsmExposureCapConfig({
        minDelay: MIN_DELAY,
        exposureCap: ParamLimits.RelativeLimits({
          maxPercentChange: 100_00,
          minValue: 0,
          maxValue: NO_LIMIT
        })
      });
  }

  function _feesConfig() internal pure returns (IGhoGsmSteward.GsmBuySellFeesConfig memory) {
    return
      IGhoGsmSteward.GsmBuySellFeesConfig({
        minDelay: MIN_DELAY,
        buyFee: ParamLimits.AbsoluteLimits({
          maxAbsoluteChange: 50,
          minValue: 0,
          maxValue: NO_LIMIT
        }),
        sellFee: ParamLimits.AbsoluteLimits({
          maxAbsoluteChange: 30,
          minValue: 0,
          maxValue: NO_LIMIT
        })
      });
  }
}
