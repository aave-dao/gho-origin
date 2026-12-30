// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';
import {Client, IRouterClient, IAny2EVMMessageReceiver} from 'src/contracts/dependencies/ccip/Ccip.sol';

/// @dev Mock of the CCIP Router that holds the tokens sent, until the last message is delivered on the same chain
contract MockCcipRouter is IRouterClient {
  uint256 public constant FEE = 0.5 ether;

  bytes32 public lastMessageId;
  address public lastSender;
  uint64 public lastDestinationChainSelector;
  Client.EVM2AnyMessage internal _lastMessage;
  mapping(address => bool) public isFeeToken;

  function setFeeToken(address token) external {
    isFeeToken[token] = true;
  }

  function getLastMessage() external view returns (Client.EVM2AnyMessage memory) {
    return _lastMessage;
  }

  function getFee(uint64, Client.EVM2AnyMessage memory message) public view returns (uint256) {
    require(isFeeToken[message.feeToken], 'FEE_TOKEN_NOT_SUPPORTED');
    return FEE;
  }

  function ccipSend(
    uint64 destinationChainSelector,
    Client.EVM2AnyMessage calldata message
  ) external payable returns (bytes32) {
    uint256 fee = getFee(destinationChainSelector, message);
    if (message.feeToken == address(0)) {
      // as the real router, the excess is not refunded
      if (msg.value < fee) revert InsufficientFeeTokenAmount();
    } else {
      if (msg.value > 0) revert InvalidMsgValue();
      IERC20(message.feeToken).transferFrom(msg.sender, address(this), fee);
    }

    Client.EVMTokenAmount memory tokenAmount = message.tokenAmounts[0];
    IERC20(tokenAmount.token).transferFrom(msg.sender, address(this), tokenAmount.amount);

    lastMessageId = keccak256(abi.encode(lastMessageId, message));
    lastSender = msg.sender;
    lastDestinationChainSelector = destinationChainSelector;
    _lastMessage = message;
    return lastMessageId;
  }

  /// @dev Delivers the last message sent, following the logic of the CCIP OffRamp
  function deliver(uint64 sourceChainSelector) external {
    Client.EVM2AnyMessage memory message = _lastMessage;
    address receiver = abi.decode(message.receiver, (address));
    uint256 gasLimit = this.decodeGasLimit(message.extraArgs);

    IERC20(message.tokenAmounts[0].token).transfer(receiver, message.tokenAmounts[0].amount);

    if (gasLimit == 0 && message.data.length == 0) return;
    if (!IERC165(receiver).supportsInterface(type(IAny2EVMMessageReceiver).interfaceId)) return;

    IAny2EVMMessageReceiver(receiver).ccipReceive{gas: gasLimit}(
      Client.Any2EVMMessage({
        messageId: lastMessageId,
        sourceChainSelector: sourceChainSelector,
        sender: abi.encode(lastSender),
        data: message.data,
        destTokenAmounts: message.tokenAmounts
      })
    );
  }

  function decodeGasLimit(bytes calldata extraArgs) external pure returns (uint256) {
    require(bytes4(extraArgs[:4]) == Client.EVM_EXTRA_ARGS_V2_TAG, 'INVALID_EXTRA_ARGS_TAG');
    Client.GenericExtraArgs memory args = abi.decode(extraArgs[4:], (Client.GenericExtraArgs));
    require(args.allowOutOfOrderExecution, 'OUT_OF_ORDER_EXECUTION_REQUIRED');
    return args.gasLimit;
  }

  function test_coverage_ignore() public {
    // Intentionally left blank.
    // Excludes contract from coverage.
  }
}
