// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {DummyERC20Impl} from '../../gsm/harness/DummyERC20Impl.sol';

/// @dev aToken that holds its underlying and burns only for its Pool.
contract ATokenMock is DummyERC20Impl {
  address public POOL;
  address public UNDERLYING_ASSET_ADDRESS;

  function burn(address from, address receiverOfUnderlying, uint256 amount) external {
    require(msg.sender == POOL);
    b[from] = sub(b[from], amount);
    t = sub(t, amount);
    require(IERC20(UNDERLYING_ASSET_ADDRESS).transfer(receiverOfUnderlying, amount));
  }
}
