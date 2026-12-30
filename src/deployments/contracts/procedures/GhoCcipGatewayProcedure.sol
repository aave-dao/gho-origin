// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

import {ICreateX} from 'src/contracts/dependencies/createx/ICreateX.sol';
import {GhoCcipGateway} from 'src/contracts/facilitators/gsm/GhoCcipGateway.sol';
import {GhoCcipRemoteGateway} from 'src/contracts/facilitators/gsm/GhoCcipRemoteGateway.sol';

/**
 * @dev Deploys the two gateways of a remote chain at the same address with CREATE3, so each one can have the address of
 * the other as an immutable. The `version` must change to deploy the gateways of a remote chain again.
 */
contract GhoCcipGatewayProcedure {
  /**
   * @dev Parameters of both gateways:
   * - deployer, remoteChainSelector, version: Set the address, so they must be the same on both chains
   * - admin, guardian, reserve, router: Addresses on the chain of the gateway
   */
  struct GatewayParams {
    address deployer;
    uint64 remoteChainSelector;
    uint24 version;
    address admin;
    address guardian;
    address reserve;
    address router;
  }

  /// @dev Same address on all chains
  ICreateX internal constant CREATE_X = ICreateX(0xba5Ed099633D3B313e4D5F7bdc1305d3c28ba5Ed);

  error UnexpectedGatewayAddress();

  function _deployGhoCcipGateway(
    GatewayParams memory params,
    address remoteReserve
  ) internal returns (address) {
    return
      _deployGateway(
        params,
        abi.encodePacked(
          type(GhoCcipGateway).creationCode,
          abi.encode(
            params.admin,
            params.guardian,
            params.reserve,
            params.router,
            params.remoteChainSelector,
            remoteReserve,
            _predictGatewayAddress(params.deployer, params.remoteChainSelector, params.version)
          )
        )
      );
  }

  function _deployGhoCcipRemoteGateway(
    GatewayParams memory params,
    uint64 gatewayChainSelector,
    uint256 receiverGasLimit
  ) internal returns (address) {
    return
      _deployGateway(
        params,
        abi.encodePacked(
          type(GhoCcipRemoteGateway).creationCode,
          abi.encode(
            params.admin,
            params.guardian,
            params.reserve,
            params.router,
            gatewayChainSelector,
            _predictGatewayAddress(params.deployer, params.remoteChainSelector, params.version),
            receiverGasLimit
          )
        )
      );
  }

  function _deployGateway(
    GatewayParams memory params,
    bytes memory initCode
  ) internal returns (address) {
    address gateway = CREATE_X.deployCreate3(
      _gatewaySalt(params.deployer, params.remoteChainSelector, params.version),
      initCode
    );
    // CreateX uses another address if it is not called by the deployer
    require(
      gateway ==
        _predictGatewayAddress(params.deployer, params.remoteChainSelector, params.version),
      UnexpectedGatewayAddress()
    );
    return gateway;
  }

  /// @dev Returns the address of both gateways of a remote chain, deployed or not
  function _predictGatewayAddress(
    address deployer,
    uint64 remoteChainSelector,
    uint24 version
  ) internal view returns (address) {
    bytes32 salt = _gatewaySalt(deployer, remoteChainSelector, version);
    // CreateX hashes the salt with its caller
    return CREATE_X.computeCreate3Address(keccak256(abi.encode(deployer, salt)));
  }

  /// @dev Starts with the deployer, so only it can use the salt, and a 0 byte to have the same address on all chains
  function _gatewaySalt(
    address deployer,
    uint64 remoteChainSelector,
    uint24 version
  ) internal pure returns (bytes32) {
    return bytes32(abi.encodePacked(deployer, bytes1(0), remoteChainSelector, version));
  }
}
