// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IGhoCcipGatewayBase} from 'src/contracts/facilitators/gsm/interfaces/IGhoCcipGatewayBase.sol';

/**
 * @title IGhoCcipRemoteGateway
 * @author Aave Labs
 * @notice Defines the behaviour of a GhoCcipRemoteGateway
 */
interface IGhoCcipRemoteGateway is IGhoCcipGatewayBase {
  error ZeroGasLimit();
}
