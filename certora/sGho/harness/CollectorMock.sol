// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';

contract CollectorMock {
  function transfer(IERC20 token, address recipient, uint256 amount) external {
    require(token.transfer(recipient, amount));
  }
}
