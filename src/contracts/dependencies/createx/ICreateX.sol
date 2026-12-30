// SPDX-License-Identifier: MIT
pragma solidity ^0.8.10;

/// @dev Reduced interface of CreateX, from https://github.com/pcaversaccio/createx
interface ICreateX {
  function deployCreate3(bytes32 salt, bytes memory initCode) external payable returns (address);

  function computeCreate3Address(bytes32 salt) external view returns (address);
}
