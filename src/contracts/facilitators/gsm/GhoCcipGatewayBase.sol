// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {SafeERC20} from 'openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol';
import {RescuableACL} from 'solidity-utils/contracts/utils/RescuableACL.sol';
import {RescuableBase, IRescuableBase} from 'solidity-utils/contracts/utils/RescuableBase.sol';
import {Client, IRouterClient} from 'src/contracts/dependencies/ccip/Ccip.sol';
import {IGhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipGatewayBase.sol';
import {IGhoReserve} from 'src/contracts/facilitators/gsm/interfaces/IGhoReserve.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';
import {PausableACL} from 'src/contracts/misc/PausableACL.sol';

/**
 * @title GhoCcipGatewayBase
 * @author Aave Labs
 * @notice Sends unused GHO from the GhoReserve of its chain to a fixed receiver on another chain, through CCIP.
 * @dev This contract must be an entity of the GhoReserve, whose limit caps the amount of GHO it can use.
 * @dev Sending reverts until the admin grants `SENDER_ROLE` and sets the limits with `setSendConfig`.
 * @dev CCIP fees are paid with the tokens held by this contract, which must be funded in advance with any fee token
 * supported by CCIP. The admin can withdraw them with the rescue functions.
 */
abstract contract GhoCcipGatewayBase is PausableACL, RescuableACL, IGhoCcipGatewayBase {
  using SafeERC20 for IERC20;

  /// @inheritdoc IGhoCcipGatewayBase
  bytes32 public constant SENDER_ROLE = keccak256('SENDER_ROLE');

  /// @inheritdoc IGhoCcipGatewayBase
  address public immutable GHO_TOKEN;

  /// @inheritdoc IGhoCcipGatewayBase
  address public immutable GHO_RESERVE;

  /// @inheritdoc IGhoCcipGatewayBase
  address public immutable CCIP_ROUTER;

  /// @inheritdoc IGhoCcipGatewayBase
  uint64 public immutable DESTINATION_CHAIN_SELECTOR;

  /// @inheritdoc IGhoCcipGatewayBase
  address public immutable RECEIVER;

  /// @inheritdoc IGhoCcipGatewayBase
  uint256 public immutable RECEIVER_GAS_LIMIT;

  SendState internal _sendState;

  /**
   * @dev Constructor
   * @param admin The address of the admin, which sets the limits of the sends
   * @param guardian The address of the guardian, which can pause and unpause the sends
   * @param reserve The address of the GhoReserve that GHO is taken from
   * @param router The address of the CCIP Router
   * @param destinationChainSelector The CCIP selector of the chain GHO is sent to
   * @param receiver The address receiving GHO on the destination chain
   * @param receiverGasLimit The gas limit of the call to the receiver, 0 to only transfer GHO
   */
  constructor(
    address admin,
    address guardian,
    address reserve,
    address router,
    uint64 destinationChainSelector,
    address receiver,
    uint256 receiverGasLimit
  ) PausableACL(admin, guardian) {
    require(reserve != address(0) && router != address(0) && receiver != address(0), ZeroAddress());

    GHO_TOKEN = IGhoReserve(reserve).GHO_TOKEN();
    GHO_RESERVE = reserve;
    CCIP_ROUTER = router;
    DESTINATION_CHAIN_SELECTOR = destinationChainSelector;
    RECEIVER = receiver;
    RECEIVER_GAS_LIMIT = receiverGasLimit;
  }

  /// @dev Accepts native tokens, used to pay CCIP fees
  receive() external payable {}

  /// @inheritdoc IGhoCcipGatewayBase
  function setSendConfig(SendConfig calldata config) external onlyRole(DEFAULT_ADMIN_ROLE) {
    ParamLimits.validateLimits({minValue: config.minAmount, maxValue: config.maxAmount});

    _sendState.config = config;

    emit SendConfigUpdated(config);
  }

  /// @inheritdoc IGhoCcipGatewayBase
  function send(
    uint256 amount,
    address feeToken
  ) external onlyRoleWhenNotPaused(SENDER_ROLE) returns (bytes32) {
    SendState storage state = _sendState;
    ParamLimits.validateDelay({lastUpdated: state.lastUpdated, minDelay: state.config.minDelay});
    ParamLimits.validateRange({
      value: amount,
      minValue: state.config.minAmount,
      maxValue: state.config.maxAmount
    });
    state.lastUpdated = uint40(block.timestamp);

    IGhoReserve(GHO_RESERVE).use(amount);
    bytes32 messageId = _ccipSend(amount, feeToken);

    emit GhoSent(messageId, amount);

    return messageId;
  }

  /// @inheritdoc IGhoCcipGatewayBase
  function quoteFee(uint256 amount, address feeToken) external view returns (uint256) {
    return _quoteFee(_buildMessage(amount, feeToken));
  }

  /// @inheritdoc IGhoCcipGatewayBase
  function getSendConfig() external view returns (SendConfig memory) {
    return _sendState.config;
  }

  /// @inheritdoc IGhoCcipGatewayBase
  function getSendLastUpdated() external view returns (uint40) {
    return _sendState.lastUpdated;
  }

  /// @inheritdoc IRescuableBase
  function maxRescue(
    address erc20Token
  ) public view override(IRescuableBase, RescuableBase) returns (uint256) {
    return IERC20(erc20Token).balanceOf(address(this));
  }

  /// @dev Sends GHO held by this contract to the receiver. The fee is paid on top of `amount`
  function _ccipSend(uint256 amount, address feeToken) internal returns (bytes32) {
    Client.EVM2AnyMessage memory message = _buildMessage(amount, feeToken);
    uint256 fee = _quoteFee(message);

    uint256 value = 0;
    if (feeToken == GHO_TOKEN) {
      IERC20(GHO_TOKEN).forceApprove(CCIP_ROUTER, amount + fee);
    } else {
      IERC20(GHO_TOKEN).forceApprove(CCIP_ROUTER, amount);
      if (feeToken == address(0)) {
        value = fee;
      } else {
        IERC20(feeToken).forceApprove(CCIP_ROUTER, fee);
      }
    }

    return IRouterClient(CCIP_ROUTER).ccipSend{value: value}(DESTINATION_CHAIN_SELECTOR, message);
  }

  function _buildMessage(
    uint256 amount,
    address feeToken
  ) internal view returns (Client.EVM2AnyMessage memory) {
    Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
    tokenAmounts[0] = Client.EVMTokenAmount(GHO_TOKEN, amount);

    return
      Client.EVM2AnyMessage({
        receiver: abi.encode(RECEIVER),
        data: '',
        tokenAmounts: tokenAmounts,
        feeToken: feeToken,
        extraArgs: Client._argsToBytes(
          Client.GenericExtraArgs({gasLimit: RECEIVER_GAS_LIMIT, allowOutOfOrderExecution: true})
        )
      });
  }

  function _quoteFee(Client.EVM2AnyMessage memory message) internal view returns (uint256) {
    return IRouterClient(CCIP_ROUTER).getFee(DESTINATION_CHAIN_SELECTOR, message);
  }

  /// @dev Overrides RescuableACL `_checkRescueGuardian` function to require `DEFAULT_ADMIN_ROLE`.
  function _checkRescueGuardian() internal view override {
    _checkRole(DEFAULT_ADMIN_ROLE);
  }
}
