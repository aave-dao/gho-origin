// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {AccessControl} from 'openzeppelin-contracts/contracts/access/AccessControl.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {SafeERC20} from 'openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {Client, IAny2EVMMessageReceiver} from 'src/contracts/dependencies/ccip/Ccip.sol';
import {GhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/GhoCcipGatewayBase.sol';
import {IGhoCcipGateway} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipGateway.sol';
import {IGhoReserve} from 'src/contracts/facilitators/gsm/interfaces/IGhoReserve.sol';

/**
 * @title GhoCcipGateway
 * @author Aave Labs
 * @notice Funds the GhoReserve of a remote chain with unused GHO from the GhoReserve of its chain, and restores the GHO
 * sent back by the GhoCcipRemoteGateway.
 * @dev Each remote chain has its own GhoCcipGateway, so its limit in the GhoReserve caps the GHO given to that chain.
 */
contract GhoCcipGateway is GhoCcipGatewayBase, IAny2EVMMessageReceiver, IGhoCcipGateway {
  using SafeERC20 for IERC20;

  /// @inheritdoc IGhoCcipGateway
  address public immutable REMOTE_GATEWAY;

  /**
   * @dev Sets the receiver gas limit to 0, as the remote GhoReserve only receives GHO
   * @dev The GhoCcipRemoteGateway also has the address of this contract, so the address must be predicted
   */
  constructor(
    address admin,
    address guardian,
    address reserve,
    address router,
    uint64 remoteChainSelector,
    address remoteReserve,
    address remoteGateway
  ) GhoCcipGatewayBase(admin, guardian, reserve, router, remoteChainSelector, remoteReserve, 0) {
    require(remoteGateway != address(0), ZeroAddress());

    REMOTE_GATEWAY = remoteGateway;
  }

  /**
   * @inheritdoc IAny2EVMMessageReceiver
   * @dev Restores the GHO received from the remote gateway, up to the amount used by this contract. Any excess, such as
   * GHO bridged before this contract existed, is transferred to the GhoReserve.
   * @dev Tokens from any other sender are kept in this contract, as reverting would leave them stuck in CCIP.
   * @dev Not affected by the pause or the limits, otherwise the CCIP message would fail on arrival.
   */
  function ccipReceive(Client.Any2EVMMessage calldata message) external {
    require(msg.sender == CCIP_ROUTER, InvalidCaller());
    if (
      message.sourceChainSelector != DESTINATION_CHAIN_SELECTOR ||
      abi.decode(message.sender, (address)) != REMOTE_GATEWAY
    ) {
      emit UnexpectedMessageReceived(
        message.messageId,
        message.sourceChainSelector,
        message.sender
      );
      return;
    }

    require(message.destTokenAmounts[0].token == GHO_TOKEN, InvalidToken());

    uint256 amount = message.destTokenAmounts[0].amount;
    uint256 restored = Math.min(amount, IGhoReserve(GHO_RESERVE).getUsed(address(this)));
    if (restored > 0) {
      IERC20(GHO_TOKEN).forceApprove(GHO_RESERVE, restored);
      IGhoReserve(GHO_RESERVE).restore(restored);
    }
    if (amount > restored) {
      IERC20(GHO_TOKEN).safeTransfer(GHO_RESERVE, amount - restored);
    }

    emit GhoReceived(message.messageId, amount, restored);
  }

  /// @inheritdoc AccessControl
  function supportsInterface(bytes4 interfaceId) public view override returns (bool) {
    return
      interfaceId == type(IAny2EVMMessageReceiver).interfaceId ||
      super.supportsInterface(interfaceId);
  }
}
