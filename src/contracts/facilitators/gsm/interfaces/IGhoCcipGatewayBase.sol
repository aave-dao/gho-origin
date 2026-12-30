// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IPausableACL} from 'src/contracts/misc/interfaces/IPausableACL.sol';

/**
 * @title IGhoCcipGatewayBase
 * @author Aave Labs
 * @notice Defines the behaviour of a GhoCcipGatewayBase
 */
interface IGhoCcipGatewayBase is IPausableACL {
  /// @dev Limits of the sends. With a `maxAmount` of 0, nothing can be sent
  struct SendConfig {
    uint40 minDelay;
    uint128 minAmount;
    uint128 maxAmount;
  }

  struct SendState {
    SendConfig config;
    uint40 lastUpdated;
  }

  /// @dev Emitted when GHO is sent to the receiver
  event GhoSent(bytes32 indexed messageId, uint256 amount);

  /// @dev Emitted when the limits of the sends are updated
  event SendConfigUpdated(SendConfig config);

  /**
   * @notice Sets the limits of the sends
   * @dev Only callable by addresses with `DEFAULT_ADMIN_ROLE` role
   */
  function setSendConfig(SendConfig calldata config) external;

  /**
   * @notice Takes unused GHO from the GhoReserve and sends it to the receiver
   * @dev Only callable by addresses with `SENDER_ROLE` role, when not paused
   * @dev The amount used by this contract can't exceed its limit in the GhoReserve
   * @dev The CCIP fee is paid with the balance of this contract, on top of `amount`
   * @param feeToken The token used to pay the CCIP fee, address(0) for the native token
   * @return The id of the CCIP message
   */
  function send(uint256 amount, address feeToken) external returns (bytes32);

  /**
   * @notice Returns the CCIP fee to send GHO to the receiver
   * @param feeToken The token used to pay the fee, address(0) for the native token
   * @return The fee, in units of `feeToken`
   */
  function quoteFee(uint256 amount, address feeToken) external view returns (uint256);

  /// @notice Returns the limits of the sends
  function getSendConfig() external view returns (SendConfig memory);

  /// @notice Returns the timestamp of the last send
  function getSendLastUpdated() external view returns (uint40);

  /// @notice Returns the identifier of the role that can send GHO
  function SENDER_ROLE() external pure returns (bytes32);

  /// @notice Returns the address of the GHO token
  function GHO_TOKEN() external view returns (address);

  /// @notice Returns the address of the GhoReserve that GHO is taken from
  function GHO_RESERVE() external view returns (address);

  /// @notice Returns the address of the CCIP Router
  function CCIP_ROUTER() external view returns (address);

  /// @notice Returns the CCIP selector of the chain GHO is sent to
  function DESTINATION_CHAIN_SELECTOR() external view returns (uint64);

  /// @notice Returns the only address GHO can be sent to, on the destination chain
  function RECEIVER() external view returns (address);

  /// @notice Returns the gas limit of the call to the receiver, 0 if GHO is only transferred
  function RECEIVER_GAS_LIMIT() external view returns (uint256);
}
