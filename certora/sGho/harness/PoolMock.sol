// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {TokenMath} from 'aave-v3-origin/contracts/protocol/libraries/helpers/TokenMath.sol';
import {ATokenMock} from './ATokenMock.sol';

/// @dev Pool with a liquidity index, which burns the caller's aTokens on a withdrawal as the v3 Pool does.
contract PoolMock {
  using TokenMath for uint256;

  mapping(address => address) internal _aTokens;
  uint256 public liquidityIndex;

  function getReserveAToken(address asset) external view returns (address) {
    return _aTokens[asset];
  }

  function getReserveNormalizedIncome(address) external view returns (uint256) {
    return liquidityIndex;
  }

  function withdraw(address asset, uint256 amount, address to) external returns (uint256) {
    uint256 scaledAmount = amount.getATokenBurnScaledAmount(liquidityIndex);
    ATokenMock(_aTokens[asset]).burn({
      from: msg.sender,
      receiverOfUnderlying: to,
      amount: amount,
      scaledAmount: scaledAmount
    });
    return amount;
  }
}
