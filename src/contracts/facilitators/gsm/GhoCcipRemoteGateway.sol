// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {GhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/GhoCcipGatewayBase.sol';
import {IGhoCcipRemoteGateway} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipRemoteGateway.sol';

/**
 * @title GhoCcipRemoteGateway
 * @author Aave Labs
 * @notice Sends unused GHO from the GhoReserve of a remote chain back to the GhoCcipGateway that funds it.
 * @dev GHO received from the GhoCcipGateway goes directly to the GhoReserve and does not lower the amount used by this
 * contract, so its limit in the GhoReserve caps the total amount of GHO sent back.
 */
contract GhoCcipRemoteGateway is GhoCcipGatewayBase, IGhoCcipRemoteGateway {
  /// @dev `receiverGasLimit` must cover the call that restores GHO on reception, so it can't be 0
  constructor(
    address admin,
    address guardian,
    address reserve,
    address router,
    uint64 gatewayChainSelector,
    address gateway,
    uint256 receiverGasLimit
  )
    GhoCcipGatewayBase(
      admin,
      guardian,
      reserve,
      router,
      gatewayChainSelector,
      gateway,
      receiverGasLimit
    )
  {
    require(receiverGasLimit > 0, ZeroGasLimit());
  }
}
