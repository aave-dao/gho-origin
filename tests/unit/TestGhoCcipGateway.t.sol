// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import './TestGhoBase.t.sol';
import {Pausable} from 'openzeppelin-contracts/contracts/utils/Pausable.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';
import {Client, IAny2EVMMessageReceiver, IRouterClient} from 'src/contracts/dependencies/ccip/Ccip.sol';
import {GhoCcipGateway} from 'src/contracts/facilitators/gsm/GhoCcipGateway.sol';
import {GhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/GhoCcipGatewayBase.sol';
import {GhoCcipRemoteGateway} from 'src/contracts/facilitators/gsm/GhoCcipRemoteGateway.sol';
import {IGhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipGatewayBase.sol';
import {IGhoCcipGateway} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipGateway.sol';
import {IGhoCcipRemoteGateway} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipRemoteGateway.sol';
import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';
import {MockCcipRouter} from '../mocks/MockCcipRouter.sol';

/// @dev Both chains are simulated on the same chain, with the same GHO token and CCIP Router
contract TestGhoCcipGateway is TestGhoBase {
  uint64 internal constant GATEWAY_SELECTOR = 1;
  uint64 internal constant REMOTE_SELECTOR = 2;
  uint256 internal constant RECEIVER_GAS_LIMIT = 200_000;
  uint256 internal constant RESERVE_BALANCE = 20_000_000 ether;
  uint256 internal constant RESERVE_LIMIT = 8_000_000 ether;
  uint128 internal constant MIN_AMOUNT = 1 ether;
  uint128 internal constant MAX_AMOUNT = 5_000_000 ether;
  uint40 internal constant MIN_DELAY = 45 minutes;

  address internal ADMIN = makeAddr('ADMIN');
  address internal GUARDIAN = makeAddr('GUARDIAN');

  MockCcipRouter internal ROUTER;
  GhoReserve internal RESERVE;
  GhoReserve internal REMOTE_RESERVE;
  GhoCcipGateway internal GATEWAY;
  GhoCcipRemoteGateway internal REMOTE_GATEWAY;
  bytes32 internal SENDER_ROLE;
  uint256 internal FEE;

  function setUp() public {
    ROUTER = new MockCcipRouter();
    ROUTER.setFeeToken(address(0));
    ROUTER.setFeeToken(address(GHO_TOKEN));
    ROUTER.setFeeToken(address(WETH));
    FEE = ROUTER.FEE();

    RESERVE = _deployReserve();
    REMOTE_RESERVE = _deployReserve();
    ghoFaucet(address(RESERVE), RESERVE_BALANCE);
    ghoFaucet(address(REMOTE_RESERVE), RESERVE_BALANCE);

    // each gateway has the address of the other
    address remoteGateway = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
    GATEWAY = _deployGateway(remoteGateway);
    REMOTE_GATEWAY = _deployRemoteGateway(RECEIVER_GAS_LIMIT);
    assertEq(address(REMOTE_GATEWAY), remoteGateway);
    SENDER_ROLE = GATEWAY.SENDER_ROLE();

    _setUpGateway(RESERVE, GATEWAY);
    _setUpGateway(REMOTE_RESERVE, REMOTE_GATEWAY);
    skip(MIN_DELAY);
  }

  function testConstructor() public {
    GATEWAY = _deployGateway(address(REMOTE_GATEWAY));
    _assertConstructor(GATEWAY, RESERVE, REMOTE_SELECTOR, address(REMOTE_RESERVE), 0);
    assertEq(GATEWAY.REMOTE_GATEWAY(), address(REMOTE_GATEWAY));

    REMOTE_GATEWAY = _deployRemoteGateway(RECEIVER_GAS_LIMIT);
    _assertConstructor(
      REMOTE_GATEWAY,
      REMOTE_RESERVE,
      GATEWAY_SELECTOR,
      address(GATEWAY),
      RECEIVER_GAS_LIMIT
    );
  }

  function testRevertConstructorZeroAddress() public {
    for (uint256 i = 0; i < 5; i++) {
      address[5] memory a = [
        ADMIN,
        GUARDIAN,
        address(RESERVE),
        address(ROUTER),
        address(REMOTE_RESERVE)
      ];
      a[i] = address(0);
      vm.expectRevert(IPausableACL.ZeroAddress.selector);
      new GhoCcipGateway(a[0], a[1], a[2], a[3], REMOTE_SELECTOR, a[4], address(REMOTE_GATEWAY));
      vm.expectRevert(IPausableACL.ZeroAddress.selector);
      new GhoCcipRemoteGateway(a[0], a[1], a[2], a[3], GATEWAY_SELECTOR, a[4], RECEIVER_GAS_LIMIT);
    }

    vm.expectRevert(IPausableACL.ZeroAddress.selector);
    _deployGateway(address(0));
  }

  function testRevertConstructorZeroGasLimit() public {
    vm.expectRevert(IGhoCcipRemoteGateway.ZeroGasLimit.selector);
    _deployRemoteGateway(0);
  }

  function testSendFeeInNative() public {
    vm.deal(address(GATEWAY), 2 ether);
    _testSend({amount: MAX_AMOUNT, feeToken: address(0)});
    assertEq(address(GATEWAY).balance, 2 ether - FEE);
  }

  function testSendFeeInGho() public {
    ghoFaucet(address(GATEWAY), 2 ether);
    _testSend({amount: MAX_AMOUNT, feeToken: address(GHO_TOKEN)});
    assertEq(GHO_TOKEN.balanceOf(address(GATEWAY)), 2 ether - FEE);
  }

  function testSendFeeInOtherToken() public {
    deal(address(WETH), address(GATEWAY), 2 ether);
    _testSend({amount: MAX_AMOUNT, feeToken: address(WETH)});
    assertEq(WETH.balanceOf(address(GATEWAY)), 2 ether - FEE);
  }

  function testSendFuzz(uint256 amount) public {
    amount = bound(amount, MIN_AMOUNT, MAX_AMOUNT);
    ghoFaucet(address(GATEWAY), FEE);
    _testSend({amount: amount, feeToken: address(GHO_TOKEN)});
    assertEq(GHO_TOKEN.balanceOf(address(GATEWAY)), 0);
  }

  function testSendBackFeeInNative() public {
    vm.deal(address(REMOTE_GATEWAY), 2 ether);
    _testSendBack({amount: MAX_AMOUNT, feeToken: address(0)});
    assertEq(address(REMOTE_GATEWAY).balance, 2 ether - FEE);
  }

  function testSendBackFeeInGho() public {
    ghoFaucet(address(REMOTE_GATEWAY), 2 ether);
    _testSendBack({amount: MAX_AMOUNT, feeToken: address(GHO_TOKEN)});
    assertEq(GHO_TOKEN.balanceOf(address(REMOTE_GATEWAY)), 2 ether - FEE);
  }

  function testSendBackFeeInOtherToken() public {
    deal(address(WETH), address(REMOTE_GATEWAY), 2 ether);
    _testSendBack({amount: MAX_AMOUNT, feeToken: address(WETH)});
    assertEq(WETH.balanceOf(address(REMOTE_GATEWAY)), 2 ether - FEE);
  }

  /// @dev Any amount can be sent back, more or less than what was sent, without using the fee budget of the gateway
  function testSendBackFuzz(uint256 sendAmount, uint256 sendBackAmount) public {
    sendAmount = bound(sendAmount, MIN_AMOUNT, MAX_AMOUNT);
    sendBackAmount = bound(sendBackAmount, MIN_AMOUNT, MAX_AMOUNT);
    ghoFaucet(address(GATEWAY), 2 ether + FEE);
    ghoFaucet(address(REMOTE_GATEWAY), FEE);

    _testSend({amount: sendAmount, feeToken: address(GHO_TOKEN)});
    _testSendBack({amount: sendBackAmount, feeToken: address(GHO_TOKEN)});

    assertEq(GHO_TOKEN.balanceOf(address(GATEWAY)), 2 ether);
    assertEq(GHO_TOKEN.balanceOf(address(REMOTE_GATEWAY)), 0);
  }

  /// @dev GHO sent back can be sent again, so the limit caps the GHO given to the remote chain at any time
  function testSendBackFreesLimit() public {
    vm.deal(address(GATEWAY), 3 * FEE);
    vm.deal(address(REMOTE_GATEWAY), FEE);
    RESERVE.setLimit(address(GATEWAY), MAX_AMOUNT);

    _testSend({amount: MAX_AMOUNT, feeToken: address(0)});
    skip(MIN_DELAY);
    vm.expectRevert('LIMIT_EXCEEDED');
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(MIN_AMOUNT, address(0));

    _testSendBack({amount: 2_000_000 ether, feeToken: address(0)});
    vm.expectRevert('LIMIT_EXCEEDED');
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(2_000_000 ether + 1, address(0));
    _testSend({amount: 2_000_000 ether, feeToken: address(0)});
  }

  /// @dev A reserve can only remove an entity that uses no GHO
  function testRemoveGatewayAfterSendBack() public {
    vm.deal(address(GATEWAY), FEE);
    vm.deal(address(REMOTE_GATEWAY), FEE);
    _testSend({amount: MAX_AMOUNT, feeToken: address(0)});
    _testSendBack({amount: MAX_AMOUNT, feeToken: address(0)});

    RESERVE.setLimit(address(GATEWAY), 0);
    RESERVE.removeEntity(address(GATEWAY));
    assertFalse(RESERVE.isEntity(address(GATEWAY)));
  }

  function testRevertSendFeeNotFunded() public {
    vm.startPrank(RISK_COUNCIL);

    vm.expectRevert();
    GATEWAY.send(1000 ether, address(0));

    // the GHO taken from the reserve can't be used to pay the fee
    vm.expectRevert(stdError.arithmeticError);
    GATEWAY.send(1000 ether, address(GHO_TOKEN));

    vm.expectRevert();
    GATEWAY.send(1000 ether, address(WETH));

    vm.stopPrank();
    assertEq(GHO_TOKEN.balanceOf(address(RESERVE)), RESERVE_BALANCE);
  }

  function testRevertSendFeeTokenNotSupported() public {
    vm.expectRevert('FEE_TOKEN_NOT_SUPPORTED');
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1000 ether, address(USDX_TOKEN));
  }

  function testRevertSendNoRole() public {
    vm.startPrank(ALICE);
    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(SENDER_ROLE, ALICE));
    GATEWAY.send(1000 ether, address(0));
    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(SENDER_ROLE, ALICE));
    REMOTE_GATEWAY.send(1000 ether, address(0));
    vm.stopPrank();
  }

  /// @dev The DAO can let a job send GHO, next to the Risk Council
  function testSendFromJob() public {
    address job = makeAddr('JOB');
    vm.deal(address(GATEWAY), FEE);
    vm.prank(ADMIN);
    GATEWAY.grantRole(SENDER_ROLE, job);

    vm.prank(job);
    GATEWAY.send(1000 ether, address(0));
    assertEq(RESERVE.getUsed(address(GATEWAY)), 1000 ether);
  }

  function testRevertSendPaused() public {
    vm.deal(address(GATEWAY), FEE);
    vm.prank(GUARDIAN);
    GATEWAY.pause();
    vm.expectRevert(Pausable.EnforcedPause.selector);
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1000 ether, address(0));

    vm.prank(GUARDIAN);
    GATEWAY.unpause();
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1000 ether, address(0));
  }

  function testRevertSendNotEntity() public {
    RESERVE.setLimit(address(GATEWAY), 0);
    RESERVE.removeEntity(address(GATEWAY));

    vm.expectRevert('LIMIT_EXCEEDED');
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1000 ether, address(0));
  }

  function testRevertSendReserveBalanceExceeded() public {
    RESERVE.transfer(address(this), RESERVE_BALANCE - 1000 ether);

    vm.expectRevert(stdError.arithmeticError);
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1000 ether + 1, address(0));
  }

  function testSendReserveLimit() public {
    vm.deal(address(GATEWAY), 2 * FEE);
    vm.startPrank(RISK_COUNCIL);

    GATEWAY.send(MAX_AMOUNT, address(0));
    skip(MIN_DELAY);

    uint256 left = RESERVE_LIMIT - MAX_AMOUNT;
    vm.expectRevert('LIMIT_EXCEEDED');
    GATEWAY.send(left + 1, address(0));

    GATEWAY.send(left, address(0));
    assertEq(RESERVE.getUsed(address(GATEWAY)), RESERVE_LIMIT);
    vm.stopPrank();
  }

  function testSendMinAmount() public {
    vm.deal(address(GATEWAY), FEE);
    vm.startPrank(RISK_COUNCIL);

    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    GATEWAY.send(MIN_AMOUNT - 1, address(0));

    GATEWAY.send(MIN_AMOUNT, address(0));
    vm.stopPrank();
  }

  function testSendMaxAmount() public {
    vm.deal(address(GATEWAY), FEE);
    vm.startPrank(RISK_COUNCIL);

    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    GATEWAY.send(uint256(MAX_AMOUNT) + 1, address(0));

    GATEWAY.send(MAX_AMOUNT, address(0));
    vm.stopPrank();
  }

  function testSendMinDelay() public {
    vm.deal(address(GATEWAY), 2 * FEE);
    vm.deal(address(REMOTE_GATEWAY), FEE);
    vm.startPrank(RISK_COUNCIL);

    GATEWAY.send(1 ether, address(0));
    assertEq(GATEWAY.getSendLastUpdated(), vm.getBlockTimestamp());
    // the delays of the two gateways are independent
    REMOTE_GATEWAY.send(1 ether, address(0));

    skip(MIN_DELAY - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    GATEWAY.send(1 ether, address(0));

    skip(1);
    GATEWAY.send(1 ether, address(0));
    assertEq(GATEWAY.getSendLastUpdated(), vm.getBlockTimestamp());
    vm.stopPrank();
  }

  function testRevertSendConfigNotSet() public {
    GATEWAY = _deployGateway(address(REMOTE_GATEWAY));
    _addEntity(RESERVE, GATEWAY);
    vm.prank(ADMIN);
    GATEWAY.grantRole(SENDER_ROLE, RISK_COUNCIL);

    vm.expectRevert(ParamLimits.MinDelayNotSet.selector);
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1, address(0));
  }

  /// @dev The limit is only freed by GHO coming from the remote gateway
  function testCcipReceiveFromUnexpectedSender() public {
    vm.deal(address(GATEWAY), FEE);
    _testSend({amount: 1000 ether, feeToken: address(0)});
    uint256 reserveBefore = GHO_TOKEN.balanceOf(address(RESERVE));
    bytes memory remoteGateway = abi.encode(REMOTE_GATEWAY);

    _receiveUnexpected(address(GHO_TOKEN), REMOTE_SELECTOR, abi.encode(ALICE));
    // the same address on another chain
    _receiveUnexpected(address(GHO_TOKEN), REMOTE_SELECTOR + 1, remoteGateway);
    // the sender is not an address on all chains
    _receiveUnexpected(address(GHO_TOKEN), REMOTE_SELECTOR + 1, abi.encode(type(uint256).max));
    _receiveUnexpected(address(WETH), REMOTE_SELECTOR, abi.encode(ALICE));

    assertEq(RESERVE.getUsed(address(GATEWAY)), 1000 ether);
    assertEq(GHO_TOKEN.balanceOf(address(RESERVE)), reserveBefore);

    vm.startPrank(ADMIN);
    GATEWAY.emergencyTokenTransfer(address(GHO_TOKEN), ALICE, 300 ether);
    GATEWAY.emergencyTokenTransfer(address(WETH), ALICE, 100 ether);
    vm.stopPrank();
    assertEq(GHO_TOKEN.balanceOf(ALICE), 300 ether);
    assertEq(WETH.balanceOf(ALICE), 100 ether);
  }

  function testCcipReceiveMinAmount() public {
    vm.deal(address(GATEWAY), FEE);
    _testSend({amount: 1000 ether, feeToken: address(0)});

    ghoFaucet(address(GATEWAY), 1);
    vm.prank(address(ROUTER));
    GATEWAY.ccipReceive(_receivedMessage(address(GHO_TOKEN), 1));
    assertEq(RESERVE.getUsed(address(GATEWAY)), 1000 ether - 1);
  }

  /// @dev Receiving GHO does not depend on the limits or the pause, otherwise messages would fail on arrival
  function testCcipReceiveNotLimited() public {
    vm.deal(address(GATEWAY), FEE);
    _testSend({amount: 1000 ether, feeToken: address(0)});
    RESERVE.setLimit(address(GATEWAY), 0);
    IGhoCcipGatewayBase.SendConfig memory emptyConfig;
    vm.startPrank(ADMIN);
    GATEWAY.setSendConfig(emptyConfig);
    GATEWAY.pause();
    vm.stopPrank();

    ghoFaucet(address(GATEWAY), 1000 ether);
    vm.prank(address(ROUTER));
    GATEWAY.ccipReceive(_receivedMessage(address(GHO_TOKEN), 1000 ether));

    assertEq(RESERVE.getUsed(address(GATEWAY)), 0);
  }

  function testRevertCcipReceiveInvalidCaller() public {
    vm.expectRevert(IGhoCcipGateway.InvalidCaller.selector);
    GATEWAY.ccipReceive(_receivedMessage(address(GHO_TOKEN), 1 ether));
  }

  /// @dev Otherwise, any token could be used to move the GHO held to pay fees
  function testRevertCcipReceiveInvalidToken() public {
    ghoFaucet(address(GATEWAY), 1 ether);

    vm.expectRevert(IGhoCcipGateway.InvalidToken.selector);
    vm.prank(address(ROUTER));
    GATEWAY.ccipReceive(_receivedMessage(address(WETH), 1 ether));
  }

  function testSetSendConfig() public {
    IGhoCcipGatewayBase.SendConfig memory config = IGhoCcipGatewayBase.SendConfig({
      minDelay: 1 hours,
      minAmount: 1000 ether,
      maxAmount: 2000 ether
    });

    vm.expectEmit(address(GATEWAY));
    emit IGhoCcipGatewayBase.SendConfigUpdated(config);
    vm.prank(ADMIN);
    GATEWAY.setSendConfig(config);

    _assertConfig(GATEWAY, config);
  }

  function testSetSendConfigKeepsDelay() public {
    vm.deal(address(GATEWAY), FEE);
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1 ether, address(0));
    vm.prank(ADMIN);
    GATEWAY.setSendConfig(_defaultConfig());

    assertEq(GATEWAY.getSendLastUpdated(), vm.getBlockTimestamp());
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    vm.prank(RISK_COUNCIL);
    GATEWAY.send(1 ether, address(0));
  }

  function testRevertSetSendConfigInvalid() public {
    IGhoCcipGatewayBase.SendConfig memory config = _defaultConfig();
    config.minAmount = 2;
    config.maxAmount = 1;

    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    vm.prank(ADMIN);
    GATEWAY.setSendConfig(config);
  }

  function testRevertSetSendConfigNotAdmin() public {
    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(DEFAULT_ADMIN_ROLE, RISK_COUNCIL));
    vm.prank(RISK_COUNCIL);
    GATEWAY.setSendConfig(_defaultConfig());
  }

  function testQuoteFee() public {
    assertEq(GATEWAY.quoteFee(1 ether, address(0)), FEE);
    assertEq(REMOTE_GATEWAY.quoteFee(1 ether, address(GHO_TOKEN)), FEE);

    vm.expectRevert('FEE_TOKEN_NOT_SUPPORTED');
    GATEWAY.quoteFee(1 ether, address(USDX_TOKEN));
  }

  /// @dev The fee is quoted for the message that would be sent, to the same chain
  function testQuoteFeeUsesMessageSent() public {
    vm.deal(address(GATEWAY), FEE);
    _testSend({amount: 1000 ether, feeToken: address(0)});

    vm.expectCall(
      address(ROUTER),
      abi.encodeCall(IRouterClient.getFee, (REMOTE_SELECTOR, ROUTER.getLastMessage()))
    );
    GATEWAY.quoteFee(1000 ether, address(0));
  }

  function testRescue() public {
    GhoCcipGatewayBase[2] memory gateways = [
      GhoCcipGatewayBase(GATEWAY),
      GhoCcipGatewayBase(REMOTE_GATEWAY)
    ];
    for (uint256 i = 0; i < gateways.length; i++) {
      GhoCcipGatewayBase gateway = gateways[i];
      address recipient = makeAddr(vm.toString(i));
      ghoFaucet(address(gateway), 3 ether);
      vm.deal(address(gateway), 2 ether);
      assertEq(gateway.maxRescue(address(GHO_TOKEN)), 3 ether);

      vm.startPrank(ADMIN);
      gateway.emergencyTokenTransfer(address(GHO_TOKEN), recipient, 1 ether);
      assertEq(GHO_TOKEN.balanceOf(recipient), 1 ether);
      gateway.emergencyTokenTransfer(address(GHO_TOKEN), recipient, type(uint256).max);
      assertEq(GHO_TOKEN.balanceOf(recipient), 3 ether);
      gateway.emergencyEtherTransfer(recipient, 2 ether);
      assertEq(recipient.balance, 2 ether);
      vm.stopPrank();
    }
  }

  function testRevertRescueNotAdmin() public {
    vm.startPrank(RISK_COUNCIL);
    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(DEFAULT_ADMIN_ROLE, RISK_COUNCIL));
    GATEWAY.emergencyTokenTransfer(address(GHO_TOKEN), RISK_COUNCIL, 1);
    vm.expectRevert(AccessControlErrorsLib.UNAUTHORIZED_ACCOUNT(DEFAULT_ADMIN_ROLE, RISK_COUNCIL));
    REMOTE_GATEWAY.emergencyEtherTransfer(RISK_COUNCIL, 1);
    vm.stopPrank();
  }

  function testReceiveNative() public {
    vm.deal(ALICE, 1 ether);
    vm.prank(ALICE);
    (bool success, ) = address(GATEWAY).call{value: 1 ether}('');
    assertTrue(success);
    assertEq(address(GATEWAY).balance, 1 ether);
  }

  function testSupportsInterface() public view {
    assertTrue(GATEWAY.supportsInterface(type(IAny2EVMMessageReceiver).interfaceId));
    assertTrue(GATEWAY.supportsInterface(type(IAccessControl).interfaceId));
    assertTrue(GATEWAY.supportsInterface(type(IERC165).interfaceId));
    assertFalse(GATEWAY.supportsInterface(0xffffffff));
    assertFalse(REMOTE_GATEWAY.supportsInterface(type(IAny2EVMMessageReceiver).interfaceId));
  }

  /// @dev Sends and delivers the message, checking that the remote reserve receives the exact amount
  function _testSend(uint256 amount, address feeToken) internal {
    uint256 usedBefore = RESERVE.getUsed(address(GATEWAY));
    uint256 reserveBefore = GHO_TOKEN.balanceOf(address(RESERVE));
    uint256 remoteReserveBefore = GHO_TOKEN.balanceOf(address(REMOTE_RESERVE));

    vm.expectEmit(false, false, false, true, address(GATEWAY));
    emit IGhoCcipGatewayBase.GhoSent(bytes32(0), amount);
    vm.prank(RISK_COUNCIL);
    bytes32 messageId = GATEWAY.send(amount, feeToken);

    _assertMessage(messageId, REMOTE_SELECTOR, address(REMOTE_RESERVE), amount, feeToken);
    assertEq(GHO_TOKEN.balanceOf(address(RESERVE)), reserveBefore - amount);
    assertEq(RESERVE.getUsed(address(GATEWAY)), usedBefore + amount);

    ROUTER.deliver(GATEWAY_SELECTOR);
    assertEq(GHO_TOKEN.balanceOf(address(REMOTE_RESERVE)), remoteReserveBefore + amount);
    _assertNoAllowance(address(GATEWAY));
  }

  /// @dev Sends back and delivers the message, checking that the reserve receives the exact amount and that the amount
  /// used is lowered
  function _testSendBack(uint256 amount, address feeToken) internal {
    uint256 usedBefore = RESERVE.getUsed(address(GATEWAY));
    uint256 remoteUsedBefore = REMOTE_RESERVE.getUsed(address(REMOTE_GATEWAY));
    uint256 supplyBefore = GHO_TOKEN.totalSupply();
    uint256 gatewayBefore = GHO_TOKEN.balanceOf(address(GATEWAY));
    uint256 reserveBefore = GHO_TOKEN.balanceOf(address(RESERVE));
    uint256 remoteReserveBefore = GHO_TOKEN.balanceOf(address(REMOTE_RESERVE));

    vm.expectEmit(false, false, false, true, address(REMOTE_GATEWAY));
    emit IGhoCcipGatewayBase.GhoSent(bytes32(0), amount);
    vm.prank(RISK_COUNCIL);
    bytes32 messageId = REMOTE_GATEWAY.send(amount, feeToken);

    _assertMessage(messageId, GATEWAY_SELECTOR, address(GATEWAY), amount, feeToken);
    assertEq(GHO_TOKEN.balanceOf(address(REMOTE_RESERVE)), remoteReserveBefore - amount);
    assertEq(REMOTE_RESERVE.getUsed(address(REMOTE_GATEWAY)), remoteUsedBefore + amount);

    uint256 restored = amount < usedBefore ? amount : usedBefore;
    vm.expectEmit(address(GATEWAY));
    emit IGhoCcipGateway.GhoReceived({messageId: messageId, amount: amount, restored: restored});
    ROUTER.deliver(REMOTE_SELECTOR);
    assertEq(GHO_TOKEN.balanceOf(address(RESERVE)), reserveBefore + amount);
    assertEq(RESERVE.getUsed(address(GATEWAY)), usedBefore - restored);
    assertEq(GHO_TOKEN.balanceOf(address(GATEWAY)), gatewayBefore);
    assertEq(GHO_TOKEN.allowance(address(GATEWAY), address(RESERVE)), 0);
    assertEq(GHO_TOKEN.totalSupply(), supplyBefore);
    _assertNoAllowance(address(REMOTE_GATEWAY));
  }

  /// @dev Checks that the tokens stay in the gateway
  function _receiveUnexpected(
    address token,
    uint64 sourceChainSelector,
    bytes memory sender
  ) internal {
    deal(token, address(GATEWAY), IERC20(token).balanceOf(address(GATEWAY)) + 100 ether);
    uint256 balanceBefore = IERC20(token).balanceOf(address(GATEWAY));
    Client.Any2EVMMessage memory message = _receivedMessage(token, 100 ether);
    message.sourceChainSelector = sourceChainSelector;
    message.sender = sender;

    vm.expectEmit(address(GATEWAY));
    emit IGhoCcipGateway.UnexpectedMessageReceived('id', sourceChainSelector, sender);
    vm.prank(address(ROUTER));
    GATEWAY.ccipReceive(message);

    assertEq(IERC20(token).balanceOf(address(GATEWAY)), balanceBefore);
  }

  function _deployGateway(address remoteGateway) internal returns (GhoCcipGateway) {
    return
      new GhoCcipGateway({
        admin: ADMIN,
        guardian: GUARDIAN,
        reserve: address(RESERVE),
        router: address(ROUTER),
        remoteChainSelector: REMOTE_SELECTOR,
        remoteReserve: address(REMOTE_RESERVE),
        remoteGateway: remoteGateway
      });
  }

  function _deployRemoteGateway(uint256 receiverGasLimit) internal returns (GhoCcipRemoteGateway) {
    return
      new GhoCcipRemoteGateway({
        admin: ADMIN,
        guardian: GUARDIAN,
        reserve: address(REMOTE_RESERVE),
        router: address(ROUTER),
        gatewayChainSelector: GATEWAY_SELECTOR,
        gateway: address(GATEWAY),
        receiverGasLimit: receiverGasLimit
      });
  }

  function _setUpGateway(GhoReserve reserve, GhoCcipGatewayBase gateway) internal {
    _addEntity(reserve, gateway);
    vm.startPrank(ADMIN);
    gateway.grantRole(SENDER_ROLE, RISK_COUNCIL);
    gateway.setSendConfig(_defaultConfig());
    vm.stopPrank();
  }

  function _addEntity(GhoReserve reserve, GhoCcipGatewayBase gateway) internal {
    reserve.addEntity(address(gateway));
    reserve.setLimit(address(gateway), RESERVE_LIMIT);
  }

  function _assertConstructor(
    GhoCcipGatewayBase gateway,
    GhoReserve reserve,
    uint64 selector,
    address receiver,
    uint256 receiverGasLimit
  ) internal view {
    IGhoCcipGatewayBase.SendConfig memory emptyConfig;
    assertEq(gateway.GHO_TOKEN(), address(GHO_TOKEN));
    assertEq(gateway.GHO_RESERVE(), address(reserve));
    assertEq(gateway.CCIP_ROUTER(), address(ROUTER));
    assertEq(gateway.DESTINATION_CHAIN_SELECTOR(), selector);
    assertEq(gateway.RECEIVER(), receiver);
    assertEq(gateway.RECEIVER_GAS_LIMIT(), receiverGasLimit);
    assertTrue(gateway.hasRole(DEFAULT_ADMIN_ROLE, ADMIN));
    assertFalse(gateway.hasRole(SENDER_ROLE, ADMIN));
    assertTrue(gateway.hasRole(gateway.PAUSE_GUARDIAN_ROLE(), ADMIN));
    assertTrue(gateway.hasRole(gateway.PAUSE_GUARDIAN_ROLE(), GUARDIAN));
    assertFalse(gateway.hasRole(DEFAULT_ADMIN_ROLE, GUARDIAN));
    assertEq(gateway.getSendLastUpdated(), 0);
    _assertConfig(gateway, emptyConfig);
  }

  function _assertConfig(
    GhoCcipGatewayBase gateway,
    IGhoCcipGatewayBase.SendConfig memory expected
  ) internal view {
    assertEq(abi.encode(gateway.getSendConfig()), abi.encode(expected));
  }

  function _assertMessage(
    bytes32 messageId,
    uint64 selector,
    address receiver,
    uint256 amount,
    address feeToken
  ) internal view {
    Client.EVM2AnyMessage memory message = ROUTER.getLastMessage();
    assertEq(messageId, ROUTER.lastMessageId());
    assertEq(ROUTER.lastDestinationChainSelector(), selector);
    assertEq(message.receiver, abi.encode(receiver));
    assertEq(message.data, '');
    assertEq(message.tokenAmounts.length, 1);
    assertEq(message.tokenAmounts[0].token, address(GHO_TOKEN));
    assertEq(message.tokenAmounts[0].amount, amount);
    assertEq(message.feeToken, feeToken);
  }

  function _assertNoAllowance(address sender) internal view {
    assertEq(GHO_TOKEN.allowance(sender, address(ROUTER)), 0);
    assertEq(WETH.allowance(sender, address(ROUTER)), 0);
  }

  function _defaultConfig() internal pure returns (IGhoCcipGatewayBase.SendConfig memory) {
    return
      IGhoCcipGatewayBase.SendConfig({
        minDelay: MIN_DELAY,
        minAmount: MIN_AMOUNT,
        maxAmount: MAX_AMOUNT
      });
  }

  function _receivedMessage(
    address token,
    uint256 amount
  ) internal view returns (Client.Any2EVMMessage memory) {
    Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
    tokenAmounts[0] = Client.EVMTokenAmount(token, amount);
    return
      Client.Any2EVMMessage({
        messageId: 'id',
        sourceChainSelector: REMOTE_SELECTOR,
        sender: abi.encode(REMOTE_GATEWAY),
        data: '',
        destTokenAmounts: tokenAmounts
      });
  }
}
