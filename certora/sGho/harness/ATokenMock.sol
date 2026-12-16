// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {TokenMath} from 'aave-v3-origin/contracts/protocol/libraries/helpers/TokenMath.sol';
import {PoolMock} from './PoolMock.sol';

/// @dev aToken with scaled balances, which rounds balances, transfers and burns as the v3 AToken does.
contract ATokenMock {
  using TokenMath for uint256;

  address public POOL;
  address public UNDERLYING_ASSET_ADDRESS;

  mapping(address => uint256) internal _scaledBalances;
  uint256 internal _scaledTotalSupply;

  function scaledBalanceOf(address user) external view returns (uint256) {
    return _scaledBalances[user];
  }

  function balanceOf(address user) external view returns (uint256) {
    return _scaledBalances[user].getATokenBalance(_index());
  }

  function transfer(address to, uint256 amount) external returns (bool) {
    uint256 scaledAmount = amount.getATokenTransferScaledAmount(_index());
    _scaledBalances[msg.sender] -= scaledAmount;
    _scaledBalances[to] += scaledAmount;
    return true;
  }

  function burn(
    address from,
    address receiverOfUnderlying,
    uint256 amount,
    uint256 scaledAmount
  ) external {
    require(msg.sender == POOL);
    require(scaledAmount != 0);
    _scaledBalances[from] -= scaledAmount;
    _scaledTotalSupply -= scaledAmount;
    require(IERC20(UNDERLYING_ASSET_ADDRESS).transfer(receiverOfUnderlying, amount));
  }

  function _index() internal view returns (uint256) {
    return PoolMock(POOL).getReserveNormalizedIncome(UNDERLYING_ASSET_ADDRESS);
  }
}
