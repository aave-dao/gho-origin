// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {ATokenMock} from './ATokenMock.sol';

/// @dev Pool that burns the caller's aTokens on a withdrawal and sends the underlying to the receiver.
contract PoolMock {
  mapping(address => address) internal _aTokens;

  function getReserveAToken(address asset) external view returns (address) {
    return _aTokens[asset];
  }

  function withdraw(address asset, uint256 amount, address to) external returns (uint256) {
    ATokenMock(_aTokens[asset]).burn(msg.sender, to, amount);
    return amount;
  }
}
