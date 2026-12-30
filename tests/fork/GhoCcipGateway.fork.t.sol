// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {Test} from 'forge-std/Test.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {Client, IRouter} from 'src/contracts/dependencies/ccip/Ccip.sol';
import {IGhoReserve} from 'src/contracts/facilitators/gsm/interfaces/IGhoReserve.sol';
import {GhoCcipGateway} from 'src/contracts/facilitators/gsm/GhoCcipGateway.sol';
import {GhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/GhoCcipGatewayBase.sol';
import {GhoCcipRemoteGateway} from 'src/contracts/facilitators/gsm/GhoCcipRemoteGateway.sol';
import {GhoCcipGatewayProcedure} from 'src/deployments/contracts/procedures/GhoCcipGatewayProcedure.sol';
import {IGhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipGatewayBase.sol';

/// @dev Cheatcode missing from the installed version of forge-std
interface IVmEvmVersion {
  function setEvmVersion(string calldata evm) external;
}

interface ITokenPool {
  struct ReleaseOrMintInV1 {
    bytes originalSender;
    uint64 remoteChainSelector;
    address receiver;
    uint256 amount;
    address localToken;
    bytes sourcePoolAddress;
    bytes sourcePoolData;
    bytes offchainTokenData;
  }

  function releaseOrMint(ReleaseOrMintInV1 calldata input) external returns (uint256);
}

/**
 * @dev Uses the live GHO, CCIP and GhoReserve contracts of Ethereum and Arbitrum. The delivery by the CCIP nodes is
 * simulated from the OffRamp, through the live token pool and Router.
 */
contract GhoCcipGatewayForkTest is Test, GhoCcipGatewayProcedure {
  struct CcipChain {
    uint256 fork;
    uint64 selector;
    address executor;
    address gho;
    address link;
    address router;
    address reserve;
    address pool;
    address offRamp;
  }

  uint256 internal constant AMOUNT = 5_000_000 ether; // capacity of the lanes
  uint256 internal constant RECEIVER_GAS_LIMIT = 200_000;
  uint24 internal constant VERSION = 1;

  address internal GUARDIAN = makeAddr('GUARDIAN');
  address internal COUNCIL = makeAddr('COUNCIL');

  CcipChain internal ethereum;
  CcipChain internal arbitrum;
  GhoCcipGateway internal gateway;
  GhoCcipRemoteGateway internal remoteGateway;
  bool internal forked;

  function setUp() external {
    string memory ethereumRpc = vm.envOr('RPC_MAINNET', string(''));
    string memory arbitrumRpc = vm.envOr('RPC_ARBITRUM', string(''));
    if (bytes(ethereumRpc).length == 0 || bytes(arbitrumRpc).length == 0) return;
    forked = true;
    // the live contracts use opcodes added after the EVM version of the config
    IVmEvmVersion(address(vm)).setEvmVersion('osaka');

    ethereum = CcipChain({
      fork: vm.createFork(ethereumRpc, 26702042),
      selector: 5009297550715157269,
      executor: 0x5300A1a15135EA4dc7aD5a167152C01EFc9b192A,
      gho: 0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f,
      link: 0x514910771AF9Ca656af840dff83E8264EcF986CA,
      router: 0x80226fc0Ee2b096224EeAc085Bb9a8cba1146f7D,
      reserve: 0x54C58157DeF387A880AE62332D1445f03adbE7E9,
      pool: 0x06179f7C1be40863405f374E7f5F8806c728660A,
      offRamp: 0x408428bca0e24A25ac8baAc1b70f64AF257717c3
    });
    arbitrum = CcipChain({
      fork: vm.createFork(arbitrumRpc, 536364240),
      selector: 4949039107694359620,
      executor: 0xFF1137243698CaA18EE364Cc966CF0e02A4e6327,
      gho: 0x7dfF72693f6A4149b17e7C6314655f6A9F7c8B33,
      link: 0xf97f4df75117a78c1A5a0DBb814Af92458539FB4,
      router: 0x141fa059441E0ca23ce184B6A78bafD2A517DdE8,
      reserve: 0xC912D64F9F649897dC0244da3835869d410d053e,
      pool: 0xB94Ab28c6869466a46a42abA834ca2B3cECCA5eB,
      offRamp: 0xD4ad79ed3372460F1e63Feb8fC41C3b757198C6e
    });

    vm.selectFork(ethereum.fork);
    gateway = _deployEthereumGateway(address(this));
    _setUpGateway(ethereum, gateway);

    vm.selectFork(arbitrum.fork);
    remoteGateway = GhoCcipRemoteGateway(
      payable(
        _deployGhoCcipRemoteGateway({
          params: _params(address(this), arbitrum),
          gatewayChainSelector: ethereum.selector,
          receiverGasLimit: RECEIVER_GAS_LIMIT
        })
      )
    );
    _setUpGateway(arbitrum, remoteGateway);
  }

  modifier onlyForked() {
    vm.skip(!forked);
    _;
  }

  /// @dev Both gateways have the predicted address, and the address of each other
  function testForkDeployment() external onlyForked {
    vm.selectFork(ethereum.fork);
    address predicted = _predictGatewayAddress(address(this), arbitrum.selector, VERSION);
    assertEq(address(gateway), predicted);
    assertEq(gateway.REMOTE_GATEWAY(), address(remoteGateway));
    assertEq(gateway.RECEIVER(), arbitrum.reserve);
    assertEq(gateway.RECEIVER_GAS_LIMIT(), 0);
    _assertDeployment(ethereum, arbitrum, gateway);
    assertNotEq(_predictGatewayAddress(address(this), arbitrum.selector, VERSION + 1), predicted);
    assertNotEq(_predictGatewayAddress(address(this), ethereum.selector, VERSION), predicted);
    assertNotEq(_predictGatewayAddress(GUARDIAN, arbitrum.selector, VERSION), predicted);

    vm.selectFork(arbitrum.fork);
    assertEq(address(remoteGateway), predicted);
    assertEq(_predictGatewayAddress(address(this), arbitrum.selector, VERSION), predicted);
    assertEq(remoteGateway.RECEIVER(), address(gateway));
    assertEq(remoteGateway.RECEIVER_GAS_LIMIT(), RECEIVER_GAS_LIMIT);
    _assertDeployment(arbitrum, ethereum, remoteGateway);
  }

  function testForkRevertDeployTwice() external onlyForked {
    vm.selectFork(ethereum.fork);
    vm.expectRevert(abi.encodeWithSignature('FailedContractCreation(address)', CREATE_X));
    this.deployEthereumGateway(address(this));
  }

  /// @dev Only the deployer can deploy at its addresses
  function testForkRevertDeployNotDeployer() external onlyForked {
    vm.selectFork(ethereum.fork);
    vm.expectRevert(UnexpectedGatewayAddress.selector);
    this.deployEthereumGateway(GUARDIAN);
  }

  function testForkSendFeeInNative() external onlyForked {
    _testSend(address(0));
  }

  function testForkSendFeeInGho() external onlyForked {
    _testSend(ethereum.gho);
  }

  function testForkSendFeeInLink() external onlyForked {
    _testSend(ethereum.link);
  }

  function testForkSendBackFeeInNative() external onlyForked {
    _testSendBack(address(0));
  }

  function testForkSendBackFeeInGho() external onlyForked {
    _testSendBack(arbitrum.gho);
  }

  function testForkSendBackFeeInLink() external onlyForked {
    _testSendBack(arbitrum.link);
  }

  function testForkSendThenSendBack() external onlyForked {
    _testSend(address(0));
    _testSendBack(address(0));
  }

  function testForkRevertZeroAmount() external onlyForked {
    vm.selectFork(arbitrum.fork);
    vm.expectRevert('INVALID_AMOUNT');
    vm.prank(COUNCIL);
    remoteGateway.send(0, address(0));
  }

  function deployEthereumGateway(address deployer) external {
    _deployEthereumGateway(deployer);
  }

  function _deployEthereumGateway(address deployer) internal returns (GhoCcipGateway) {
    return
      GhoCcipGateway(payable(_deployGhoCcipGateway(_params(deployer, ethereum), arbitrum.reserve)));
  }

  function _params(
    address deployer,
    CcipChain memory chain
  ) internal view returns (GatewayParams memory) {
    return
      GatewayParams({
        deployer: deployer,
        remoteChainSelector: arbitrum.selector,
        version: VERSION,
        admin: chain.executor,
        guardian: GUARDIAN,
        reserve: chain.reserve,
        router: chain.router
      });
  }

  function _assertDeployment(
    CcipChain memory chain,
    CcipChain memory destination,
    GhoCcipGatewayBase target
  ) internal view {
    assertTrue(target.hasRole(target.DEFAULT_ADMIN_ROLE(), chain.executor));
    assertTrue(target.hasRole(target.PAUSE_GUARDIAN_ROLE(), GUARDIAN));
    assertFalse(target.hasRole(target.DEFAULT_ADMIN_ROLE(), GUARDIAN));
    assertEq(target.GHO_RESERVE(), chain.reserve);
    assertEq(target.CCIP_ROUTER(), chain.router);
    assertEq(target.DESTINATION_CHAIN_SELECTOR(), destination.selector);
  }

  function _testSend(address feeToken) internal {
    _send(ethereum, gateway, feeToken);

    vm.selectFork(arbitrum.fork);
    uint256 reserveBefore = IERC20(arbitrum.gho).balanceOf(arbitrum.reserve);
    _releaseOrMint(ethereum, arbitrum, address(gateway), arbitrum.reserve);
    assertEq(IERC20(arbitrum.gho).balanceOf(arbitrum.reserve), reserveBefore + AMOUNT);
  }

  /// @dev Without a previous send, the GHO sent back was bridged before the GhoCcipGateway existed
  function _testSendBack(address feeToken) internal {
    bytes32 messageId = _send(arbitrum, remoteGateway, feeToken);

    vm.selectFork(ethereum.fork);
    uint256 reserveBefore = IERC20(ethereum.gho).balanceOf(ethereum.reserve);
    uint256 gatewayBefore = IERC20(ethereum.gho).balanceOf(address(gateway));

    _releaseOrMint(arbitrum, ethereum, address(remoteGateway), address(gateway));
    Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
    tokenAmounts[0] = Client.EVMTokenAmount(ethereum.gho, AMOUNT);
    vm.prank(ethereum.offRamp);
    (bool success, , uint256 gasUsed) = IRouter(ethereum.router).routeMessage({
      message: Client.Any2EVMMessage({
        messageId: messageId,
        sourceChainSelector: arbitrum.selector,
        sender: abi.encode(address(remoteGateway)),
        data: '',
        destTokenAmounts: tokenAmounts
      }),
      gasForCallExactCheck: 5_000,
      gasLimit: RECEIVER_GAS_LIMIT,
      receiver: address(gateway)
    });

    assertTrue(success);
    emit log_named_uint('ccipReceive gas', gasUsed);
    assertLt(gasUsed, RECEIVER_GAS_LIMIT / 2);
    assertEq(IERC20(ethereum.gho).balanceOf(ethereum.reserve), reserveBefore + AMOUNT);
    assertEq(IERC20(ethereum.gho).balanceOf(address(gateway)), gatewayBefore);
    assertEq(IGhoReserve(ethereum.reserve).getUsed(address(gateway)), 0);
  }

  function _send(
    CcipChain memory source,
    GhoCcipGatewayBase sourceGateway,
    address feeToken
  ) internal returns (bytes32) {
    vm.selectFork(source.fork);
    uint256 fee = sourceGateway.quoteFee(AMOUNT, feeToken);
    uint256 feeBalanceBefore = _balance(feeToken, address(sourceGateway));
    uint256 reserveBefore = IERC20(source.gho).balanceOf(source.reserve);

    vm.prank(COUNCIL);
    bytes32 messageId = sourceGateway.send(AMOUNT, feeToken);

    assertEq(IERC20(source.gho).balanceOf(source.reserve), reserveBefore - AMOUNT);
    assertEq(IGhoReserve(source.reserve).getUsed(address(sourceGateway)), AMOUNT);
    assertGt(fee, 0);
    assertEq(_balance(feeToken, address(sourceGateway)), feeBalanceBefore - fee);

    return messageId;
  }

  function _setUpGateway(CcipChain memory chain, GhoCcipGatewayBase target) internal {
    vm.startPrank(chain.executor);
    target.grantRole(target.SENDER_ROLE(), COUNCIL);
    target.setSendConfig(
      IGhoCcipGatewayBase.SendConfig({
        minDelay: 45 minutes,
        minAmount: 0,
        maxAmount: uint128(AMOUNT)
      })
    );
    IGhoReserve(chain.reserve).addEntity(address(target));
    IGhoReserve(chain.reserve).setLimit(address(target), AMOUNT);
    vm.stopPrank();
    _fundFees(chain, payable(address(target)));
  }

  function _releaseOrMint(
    CcipChain memory source,
    CcipChain memory destination,
    address sender,
    address receiver
  ) internal {
    vm.prank(destination.offRamp);
    ITokenPool(destination.pool).releaseOrMint(
      ITokenPool.ReleaseOrMintInV1({
        originalSender: abi.encode(sender),
        remoteChainSelector: source.selector,
        receiver: receiver,
        amount: AMOUNT,
        localToken: destination.gho,
        sourcePoolAddress: abi.encode(source.pool),
        sourcePoolData: '',
        offchainTokenData: ''
      })
    );
  }

  function _fundFees(CcipChain memory chain, address payable target) internal {
    vm.deal(target, 1 ether);
    deal(chain.link, target, 10 ether);
    deal(chain.gho, target, 10 ether);
  }

  function _balance(address token, address account) internal view returns (uint256) {
    return token == address(0) ? account.balance : IERC20(token).balanceOf(account);
  }
}
