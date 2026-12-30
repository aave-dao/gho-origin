// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IGhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipGatewayBase.sol';

/**
 * @title IGhoCcipGateway
 * @author Aave Labs
 * @notice Defines the behaviour of a GhoCcipGateway
 */
interface IGhoCcipGateway is IGhoCcipGatewayBase {
  /**
   * @dev Emitted when GHO is received from the remote gateway and given to the GhoReserve
   * @param restored The part of `amount` that lowered the amount used by this contract
   */
  event GhoReceived(bytes32 indexed messageId, uint256 amount, uint256 restored);

  /**
   * @dev Emitted when a message is not from the remote gateway. Its tokens stay in this contract, and the admin can return
   * them with `emergencyTokenTransfer`
   */
  event UnexpectedMessageReceived(
    bytes32 indexed messageId,
    uint64 sourceChainSelector,
    bytes sender
  );

  /// @dev The caller is not the CCIP Router.
  error InvalidCaller();

  /// @dev The token received is not GHO.
  error InvalidToken();

  /// @notice Returns the address of the GhoCcipRemoteGateway that sends GHO back, on the remote chain
  function REMOTE_GATEWAY() external view returns (address);
}
