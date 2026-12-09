// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import './TestSGhoBase.t.sol';

contract TestSGhoERC4626 is TestSGhoBase {
  using SafeCast for uint256;

  // ========================================
  // ERC4626 VAULT FUNCTIONALITY TESTS
  // ========================================

  function test_4626_deposit_mint_preview(uint256 amount) external {
    amount = uint256(bound(amount, 1, 100_000 ether));
    vm.startPrank(user1);

    // Preview
    uint256 previewShares = sgho.previewDeposit(amount);
    uint256 previewAssets = sgho.previewMint(previewShares);
    assertEq(previewAssets, amount, 'Preview mismatch deposit/mint'); // Should be 1:1 initially
    assertEq(sgho.convertToShares(amount), previewShares, 'convertToShares mismatch');
    assertEq(sgho.convertToAssets(previewShares), amount, 'convertToAssets mismatch');

    // Deposit
    uint256 initialGhoBalance = gho.balanceOf(user1);
    uint256 initialSghoBalance = sgho.balanceOf(user1);
    uint256 shares = sgho.deposit(amount, user1);

    assertEq(shares, previewShares, 'Shares mismatch');
    assertEq(sgho.balanceOf(user1), initialSghoBalance + shares, 'sGho balance mismatch');
    assertEq(gho.balanceOf(user1), initialGhoBalance - amount, 'GHO balance mismatch');
    assertEq(sgho.totalAssets(), amount, 'totalAssets mismatch after deposit');
    assertEq(sgho.totalSupply(), shares, 'totalSupply mismatch after deposit');

    vm.stopPrank();
  }

  function test_4626_mint(uint256 shares) external {
    shares = uint256(bound(shares, 1, 100_000 ether));
    vm.startPrank(user1);

    // Preview
    uint256 previewAssets = sgho.previewMint(shares);

    // Mint
    uint256 initialGhoBalance = gho.balanceOf(user1);
    uint256 initialSghoBalance = sgho.balanceOf(user1);
    uint256 assets = sgho.mint(shares, user1);

    assertEq(assets, previewAssets, 'Assets mismatch');
    assertEq(sgho.balanceOf(user1), initialSghoBalance + shares, 'sGho balance mismatch');
    assertEq(gho.balanceOf(user1), initialGhoBalance - assets, 'GHO balance mismatch');
    assertEq(sgho.totalAssets(), assets, 'totalAssets mismatch after mint');
    assertEq(sgho.totalSupply(), shares, 'totalSupply mismatch after mint');

    vm.stopPrank();
  }

  function test_4626_withdraw_redeem_preview(
    uint256 depositAmount,
    uint256 withdrawAmount
  ) external {
    depositAmount = uint256(bound(depositAmount, 1, 100_000 ether));
    vm.assume(withdrawAmount <= depositAmount);
    withdrawAmount = uint256(bound(withdrawAmount, 1, depositAmount));

    // Initial deposit
    vm.startPrank(user1);
    uint256 sharesDeposited = sgho.deposit(depositAmount, user1);

    // Preview
    uint256 previewShares = sgho.previewWithdraw(withdrawAmount);
    uint256 previewAssets = sgho.previewRedeem(previewShares);
    // Allow for rounding differences if ratio != 1
    assertApproxEqAbs(previewAssets, withdrawAmount, 1, 'Preview mismatch withdraw/redeem');

    // Withdraw
    uint256 initialGhoBalance = gho.balanceOf(user1);
    uint256 initialSghoBalance = sgho.balanceOf(user1);
    uint256 sharesWithdrawn = sgho.withdraw(withdrawAmount, user1, user1);

    assertApproxEqAbs(sharesWithdrawn, previewShares, 1, 'Shares withdrawn mismatch');
    assertApproxEqAbs(
      sgho.balanceOf(user1),
      initialSghoBalance - sharesWithdrawn,
      1,
      'sGho balance mismatch after withdraw'
    );
    assertEq(
      gho.balanceOf(user1),
      initialGhoBalance + withdrawAmount,
      'GHO balance mismatch after withdraw'
    );
    assertApproxEqAbs(
      sgho.totalAssets(),
      depositAmount - withdrawAmount,
      1,
      'totalAssets mismatch after withdraw'
    );
    assertApproxEqAbs(
      sgho.totalSupply(),
      sharesDeposited - sharesWithdrawn,
      1,
      'totalSupply mismatch after withdraw'
    );

    vm.stopPrank();
  }

  function test_4626_redeem(uint256 depositAmount, uint256 redeemShares) external {
    depositAmount = uint256(bound(depositAmount, 1, 100_000 ether));

    // Initial deposit
    vm.startPrank(user1);
    uint256 sharesDeposited = sgho.deposit(depositAmount, user1);
    redeemShares = uint256(bound(redeemShares, 1, sharesDeposited));

    // Preview
    uint256 previewAssets = sgho.previewRedeem(redeemShares);

    // Redeem
    uint256 initialGhoBalance = gho.balanceOf(user1);
    uint256 initialSghoBalance = sgho.balanceOf(user1);
    uint256 assetsRedeemed = sgho.redeem(redeemShares, user1, user1);

    assertApproxEqAbs(assetsRedeemed, previewAssets, 1, 'Assets redeemed mismatch');
    assertApproxEqAbs(
      sgho.balanceOf(user1),
      initialSghoBalance - redeemShares,
      1,
      'sGho balance mismatch after redeem'
    );
    assertEq(
      gho.balanceOf(user1),
      initialGhoBalance + assetsRedeemed,
      'GHO balance mismatch after redeem'
    );
    assertApproxEqAbs(
      sgho.totalAssets(),
      depositAmount - assetsRedeemed,
      1,
      'totalAssets mismatch after redeem'
    );
    assertApproxEqAbs(
      sgho.totalSupply(),
      sharesDeposited - redeemShares,
      1,
      'totalSupply mismatch after redeem'
    );

    vm.stopPrank();
  }

  function test_4626_maxMethods() external {
    // Max deposit should be the supply cap initially
    assertEq(sgho.maxDeposit(user1), SUPPLY_CAP, 'maxDeposit should be supply cap');

    // Max mint should correspond to the supply cap
    uint256 expectedMaxMint = sgho.convertToShares(SUPPLY_CAP);
    assertEq(sgho.maxMint(user1), expectedMaxMint, 'maxMint should be supply cap in shares');

    // Deposit some amount and check max withdraw/redeem
    vm.startPrank(user1);
    uint256 depositAmount = 100 ether;
    sgho.deposit(depositAmount, user1);
    uint256 shares = sgho.balanceOf(user1);

    assertEq(sgho.maxWithdraw(user1), depositAmount, 'maxWithdraw mismatch');
    assertEq(sgho.maxRedeem(user1), shares, 'maxRedeem mismatch');

    // Max deposit should be reduced by the deposited amount
    assertEq(sgho.maxDeposit(user1), SUPPLY_CAP - depositAmount, 'maxDeposit should be reduced');
    vm.stopPrank();
  }

  function test_4626_convertToShares() external {
    uint256 assets = 100 ether;
    uint256 shares = sgho.convertToShares(assets);

    // Initially, 1:1 conversion since yield index starts at RAY
    assertEq(shares, assets, 'Initial convertToShares should be 1:1');

    // After some yield accrual, conversion should change
    vm.warp(block.timestamp + 365 days);
    uint256 sharesAfterYield = sgho.convertToShares(assets);
    assertTrue(sharesAfterYield < assets, 'Shares should be less than assets after yield accrual');
  }

  function test_4626_convertToAssets() external {
    uint256 shares = 100 ether;
    uint256 assets = sgho.convertToAssets(shares);

    // Initially, 1:1 conversion since yield index starts at RAY
    assertEq(assets, shares, 'Initial convertToAssets should be 1:1');

    // After some yield accrual, conversion should change
    vm.warp(block.timestamp + 365 days);
    uint256 assetsAfterYield = sgho.convertToAssets(shares);
    assertTrue(
      assetsAfterYield > shares,
      'Assets should be greater than shares after yield accrual'
    );
  }

  function test_4626_convertFunctionsConsistency() external view {
    uint256 assets = 100 ether;
    uint256 shares = sgho.convertToShares(assets);
    uint256 convertedBackAssets = sgho.convertToAssets(shares);

    // Round-trip conversion should be consistent (allowing for rounding)
    assertApproxEqAbs(assets, convertedBackAssets, 1, 'Round-trip conversion should be consistent');
  }

  function test_revert_4626_withdraw_max() external {
    vm.startPrank(user1);
    uint256 depositAmount = 100 ether;
    sgho.deposit(depositAmount, user1);

    uint256 maxAssets = sgho.maxWithdraw(user1);
    uint256 withdrawAmount = maxAssets + 1;

    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxWithdraw.selector,
        user1,
        withdrawAmount,
        maxAssets
      )
    );
    sgho.withdraw(withdrawAmount, user1, user1);

    vm.stopPrank();
  }

  function test_revert_4626_redeem_max() external {
    vm.startPrank(user1);
    uint256 depositAmount = 100 ether;
    sgho.deposit(depositAmount, user1);

    uint256 maxShares = sgho.maxRedeem(user1);
    uint256 redeemShares = maxShares + 1;

    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxRedeem.selector,
        user1,
        redeemShares,
        maxShares
      )
    );
    sgho.redeem(redeemShares, user1, user1);

    vm.stopPrank();
  }

  function test_revert_deposit_zeroAssets() external {
    vm.expectRevert(IsGho.InvalidShares.selector);
    vm.prank(user1);
    sgho.deposit(0, user1);
  }

  function test_revert_mint_zeroShares() external {
    vm.expectRevert(IsGho.InvalidShares.selector);
    vm.prank(user1);
    sgho.mint(0, user1);
  }

  function test_revert_withdraw_zeroAssets() external {
    vm.startPrank(user1);
    sgho.deposit(100 ether, user1);

    vm.expectRevert(IsGho.InvalidShares.selector);
    sgho.withdraw(0, user1, user1);
    vm.stopPrank();
  }

  function test_revert_redeem_zeroShares() external {
    vm.startPrank(user1);
    sgho.deposit(100 ether, user1);

    vm.expectRevert(IsGho.InvalidShares.selector);
    sgho.redeem(0, user1, user1);
    vm.stopPrank();
  }

  function test_revert_deposit_assetsRoundToZeroShares(uint256 elapsed) external {
    elapsed = bound(elapsed, 1, 365 days);
    vm.warp(block.timestamp + elapsed);
    assertEq(sgho.previewDeposit(1), 0, 'rounding has no effect');

    vm.expectRevert(IsGho.InvalidShares.selector);
    vm.prank(user1);
    sgho.deposit(1, user1);
  }

  function test_4626_deposit_oneShare() external {
    vm.warp(block.timestamp + 365 days);
    uint256 index = _indexAfterOneYear();
    uint256 assets = (index + RAY - 1) / RAY;
    assertEq((assets * RAY) / index, 1, 'assets do not convert to one share');

    uint256 userGhoBefore = gho.balanceOf(user1);
    uint256 vaultGhoBefore = gho.balanceOf(address(sgho));
    vm.prank(user1);
    uint256 shares = sgho.deposit(assets, user1);

    assertEq(shares, 1, 'shares returned');
    assertEq(sgho.balanceOf(user1), 1, 'shares minted');
    assertEq(sgho.totalSupply(), 1, 'total supply');
    assertEq(userGhoBefore - gho.balanceOf(user1), assets, 'GHO pulled');
    assertEq(gho.balanceOf(address(sgho)) - vaultGhoBefore, assets, 'GHO received');
  }

  function test_4626_withdraw_oneShare() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    vm.warp(block.timestamp + 365 days);

    uint256 userGhoBefore = gho.balanceOf(user1);
    uint256 vaultGhoBefore = gho.balanceOf(address(sgho));
    vm.prank(user1);
    uint256 shares = sgho.withdraw(1, user1, user1);

    assertEq(shares, 1, 'shares returned');
    assertEq(sgho.balanceOf(user1), 100 ether - 1, 'shares burned');
    assertEq(sgho.totalSupply(), 100 ether - 1, 'total supply');
    assertEq(gho.balanceOf(user1) - userGhoBefore, 1, 'GHO received');
    assertEq(vaultGhoBefore - gho.balanceOf(address(sgho)), 1, 'GHO sent');
  }

  function test_4626_maxDeposit_remainingRoundsToZeroShares() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    vm.warp(block.timestamp + 365 days);
    vm.prank(yManager);
    sgho.setSupplyCap(200);

    uint256 maxMint = sgho.maxMint(user2);
    vm.prank(user2);
    sgho.mint(maxMint, user2);

    uint256 index = _indexAfterOneYear();
    uint256 remaining = 200 ether - (sgho.totalSupply() * index + RAY - 1) / RAY;
    assertEq(remaining, 1, 'no remaining assets');
    assertEq((remaining * RAY) / index, 0, 'rounding has no effect');

    assertEq(sgho.maxDeposit(user2), 0, 'maxDeposit');
    assertEq(sgho.maxMint(user2), 0, 'maxMint');

    vm.expectRevert(
      abi.encodeWithSelector(ERC4626.ERC4626ExceededMaxDeposit.selector, user2, remaining, 0)
    );
    vm.prank(user2);
    sgho.deposit(remaining, user2);
  }

  function test_4626_maxDeposit_remainingIsOneShare() external {
    vm.prank(yManager);
    sgho.setTargetRate(0, block.timestamp.toUint40());
    vm.prank(user1);
    sgho.deposit(SUPPLY_CAP - 1, user1);

    assertEq(sgho.maxDeposit(user2), 1, 'maxDeposit');
    assertEq(sgho.maxMint(user2), 1, 'maxMint');

    vm.prank(user2);
    uint256 shares = sgho.deposit(1, user2);

    assertEq(shares, 1, 'shares returned');
    assertEq(sgho.balanceOf(user2), 1, 'shares minted');
    assertEq(sgho.totalAssets(), SUPPLY_CAP, 'total assets');
    assertEq(sgho.maxDeposit(user2), 0, 'maxDeposit at the cap');
  }

  function test_4626_previewZero() external view {
    assertEq(sgho.previewDeposit(0), 0, 'previewDeposit(0) should be 0');
    assertEq(sgho.previewMint(0), 0, 'previewMint(0) should be 0');
    assertEq(sgho.previewWithdraw(0), 0, 'previewWithdraw(0) should be 0');
    assertEq(sgho.previewRedeem(0), 0, 'previewRedeem(0) should be 0');
  }

  function test_4626_maxTypeDeposit() external {
    assertLt(sgho.supplyCap(), type(uint256).max, 'Supply cap should be less than max uint256');
    vm.startPrank(user1);
    // Try to deposit max uint256 - should revert due to supply cap
    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxDeposit.selector,
        user1,
        type(uint256).max,
        SUPPLY_CAP
      )
    );
    sgho.deposit(type(uint256).max, user1);
    vm.stopPrank();
  }

  function test_4626_maxTypeMint() external {
    assertLt(sgho.supplyCap(), type(uint256).max, 'Supply cap should be less than max uint256');
    vm.startPrank(user1);
    // Try to mint max uint256 shares - should revert due to supply cap
    uint256 maxShares = sgho.convertToShares(SUPPLY_CAP);
    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxMint.selector,
        user1,
        type(uint256).max,
        maxShares
      )
    );
    sgho.mint(type(uint256).max, user1);
    vm.stopPrank();
  }

  function test_4626_maxTypeWithdraw() external {
    vm.startPrank(user1);
    // First deposit some amount
    uint256 depositAmount = 100 ether;
    sgho.deposit(depositAmount, user1);

    // Try to withdraw max uint256 - should revert due to insufficient balance
    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxWithdraw.selector,
        user1,
        type(uint256).max,
        depositAmount
      )
    );
    sgho.withdraw(type(uint256).max, user1, user1);
    vm.stopPrank();
  }

  function test_4626_maxTypeRedeem() external {
    vm.startPrank(user1);
    // First deposit some amount
    uint256 depositAmount = 100 ether;
    sgho.deposit(depositAmount, user1);
    uint256 shares = sgho.balanceOf(user1);

    // Try to redeem max uint256 shares - should revert due to insufficient shares
    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxRedeem.selector,
        user1,
        type(uint256).max,
        shares
      )
    );
    sgho.redeem(type(uint256).max, user1, user1);
    vm.stopPrank();
  }

  function test_4626_maxTypePreview() external view {
    // Conversions use mulDiv (512-bit intermediate), so preview handles max uint256 without reverting
    assertGt(sgho.previewDeposit(type(uint256).max), 0, 'previewDeposit should handle max uint256');
    assertGt(sgho.previewMint(type(uint256).max), 0, 'previewMint should handle max uint256');
  }

  function test_4626_previewWithdrawMaxType() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);

    assertGt(
      sgho.previewWithdraw(type(uint256).max),
      0,
      'previewWithdraw should handle max uint256'
    );
  }

  function test_4626_previewRedeemMaxType() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    uint256 shares = sgho.balanceOf(user1);

    uint256 maxPreviewRedeem = sgho.previewRedeem(type(uint256).max);
    assertGt(maxPreviewRedeem, shares, 'previewRedeem should handle max uint256');
  }

  // ========================================
  // SUPPLY CAP & LIMITS TESTS
  // ========================================

  function test_revert_deposit_exceedsCap() external {
    vm.startPrank(user1);
    uint256 amount = SUPPLY_CAP + 1;
    vm.expectRevert(
      abi.encodeWithSelector(ERC4626.ERC4626ExceededMaxDeposit.selector, user1, amount, SUPPLY_CAP)
    );
    sgho.deposit(amount, user1);
    vm.stopPrank();
  }

  function test_revert_mint_exceedsCap() external {
    vm.startPrank(user1);
    uint256 shares = sgho.convertToShares(SUPPLY_CAP) + 1;
    uint256 maxShares = sgho.maxMint(user1);
    vm.expectRevert(
      abi.encodeWithSelector(ERC4626.ERC4626ExceededMaxMint.selector, user1, shares, maxShares)
    );
    sgho.mint(shares, user1);
    vm.stopPrank();
  }

  function test_deposit_atCap() external {
    vm.startPrank(user1);
    sgho.deposit(SUPPLY_CAP, user1);
    assertEq(sgho.totalAssets(), SUPPLY_CAP, 'Total assets should equal supply cap');
    // The contract balance will be the supply cap plus the 1 GHO donated in setUp
    assertEq(
      gho.balanceOf(address(sgho)),
      SUPPLY_CAP + 1 ether,
      'Contract balance should be supply cap + initial donation'
    );
    vm.stopPrank();
  }

  function test_maxDeposit_atCap() external {
    vm.startPrank(user1);
    sgho.deposit(SUPPLY_CAP, user1);
    vm.stopPrank();

    // Max deposit should be 0 when at cap
    assertEq(sgho.maxDeposit(user2), 0, 'maxDeposit should be 0 when at supply cap');
    assertEq(sgho.maxMint(user2), 0, 'maxMint should be 0 when at supply cap');
  }

  function test_maxDeposit_partialCap() external {
    vm.startPrank(user1);
    uint256 depositAmount = SUPPLY_CAP / 2;
    sgho.deposit(depositAmount, user1);
    vm.stopPrank();

    // Max deposit should be remaining capacity
    assertEq(
      sgho.maxDeposit(user2),
      SUPPLY_CAP - depositAmount,
      'maxDeposit should be remaining capacity'
    );
    uint256 expectedMaxMint = sgho.convertToShares(SUPPLY_CAP - depositAmount);
    assertEq(
      sgho.maxMint(user2),
      expectedMaxMint,
      'maxMint should be remaining capacity in shares'
    );
  }

  // ========================================
  // ROUNDING AT A NON-RAY INDEX
  // ========================================

  /// @dev Index after one year at the 10% rate from setUp. Conversions at this index have a
  /// remainder, so the rounding direction shows in the result
  function _indexAfterOneYear() internal pure returns (uint256) {
    return _emulateYieldIndex(RAY, 1000, 365 days);
  }

  function test_4626_mint_roundsAssetsUp() external {
    vm.warp(block.timestamp + 365 days);
    uint256 index = _indexAfterOneYear();
    uint256 shares = 1 ether;
    uint256 expectedAssets = (shares * index + RAY - 1) / RAY;
    assertTrue((shares * index) % RAY != 0, 'rounding has no effect');

    uint256 ghoBefore = gho.balanceOf(user1);
    vm.prank(user1);
    uint256 assets = sgho.mint(shares, user1);

    assertEq(assets, expectedAssets, 'mint must round assets up');
    assertEq(ghoBefore - gho.balanceOf(user1), expectedAssets, 'GHO pulled');
    assertEq(sgho.balanceOf(user1), shares, 'shares minted');
  }

  function test_4626_withdraw_roundsSharesUp() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    vm.warp(block.timestamp + 365 days);
    uint256 index = _indexAfterOneYear();
    uint256 assets = 1 ether;
    uint256 expectedShares = (assets * RAY + index - 1) / index;
    assertTrue((assets * RAY) % index != 0, 'rounding has no effect');

    vm.prank(user1);
    uint256 shares = sgho.withdraw(assets, user1, user1);

    assertEq(shares, expectedShares, 'withdraw must round shares up');
    assertEq(sgho.balanceOf(user1), 100 ether - expectedShares, 'shares burned');
  }

  function test_4626_mint_exactlyMaxMint() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    vm.warp(block.timestamp + 365 days);
    vm.prank(yManager);
    sgho.setSupplyCap(200);

    uint256 index = _indexAfterOneYear();
    uint256 remaining = 200 ether - (100 ether * index + RAY - 1) / RAY;
    uint256 expectedMaxMint = (remaining * RAY) / index;
    assertTrue((remaining * RAY) % index != 0, 'rounding has no effect');
    assertEq(sgho.maxMint(user2), expectedMaxMint, 'maxMint must round down');

    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxMint.selector,
        user2,
        expectedMaxMint + 1,
        expectedMaxMint
      )
    );
    vm.prank(user2);
    sgho.mint(expectedMaxMint + 1, user2);

    vm.prank(user2);
    sgho.mint(expectedMaxMint, user2);
    assertEq(sgho.balanceOf(user2), expectedMaxMint, 'maxMint not mintable');
    assertLe(sgho.totalAssets(), 200 ether, 'supply cap exceeded');
  }

  function test_4626_maxDeposit_roundsAssetsUp() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    vm.warp(block.timestamp + 365 days);
    vm.prank(yManager);
    sgho.setSupplyCap(200);

    uint256 index = _indexAfterOneYear();
    uint256 currentAssets = (100 ether * index + RAY - 1) / RAY;
    assertTrue((100 ether * index) % RAY != 0, 'rounding has no effect');

    assertEq(sgho.maxDeposit(user2), 200 ether - currentAssets, 'maxDeposit must round assets up');
    assertEq(sgho.totalAssets(), currentAssets - 1, 'totalAssets must round down');
  }

  function test_4626_deposit_exactlyMaxDeposit() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    vm.warp(block.timestamp + 365 days);
    vm.prank(yManager);
    sgho.setSupplyCap(200);

    uint256 index = _indexAfterOneYear();
    uint256 expectedMaxDeposit = 200 ether - (100 ether * index + RAY - 1) / RAY;
    uint256 expectedShares = (expectedMaxDeposit * RAY) / index;
    assertEq(sgho.maxDeposit(user2), expectedMaxDeposit, 'maxDeposit must round assets up');

    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626.ERC4626ExceededMaxDeposit.selector,
        user2,
        expectedMaxDeposit + 1,
        expectedMaxDeposit
      )
    );
    vm.prank(user2);
    sgho.deposit(expectedMaxDeposit + 1, user2);

    uint256 userGhoBefore = gho.balanceOf(user2);
    uint256 vaultGhoBefore = gho.balanceOf(address(sgho));
    vm.prank(user2);
    uint256 shares = sgho.deposit(expectedMaxDeposit, user2);

    assertEq(shares, expectedShares, 'shares returned');
    assertEq(sgho.balanceOf(user2), expectedShares, 'shares minted');
    assertEq(sgho.balanceOf(user1), 100 ether, 'other shares changed');
    assertEq(userGhoBefore - gho.balanceOf(user2), expectedMaxDeposit, 'GHO pulled');
    assertEq(gho.balanceOf(address(sgho)) - vaultGhoBefore, expectedMaxDeposit, 'GHO received');
    assertLe(sgho.totalSupply() * index, 200 ether * RAY, 'supply cap exceeded');
    assertGt(sgho.totalSupply() * index + index + RAY, 200 ether * RAY, 'maxDeposit not maximal');
  }

  function test_4626_deposit_maxDeposit_withinCap(uint256 depositAmount, uint256 elapsed) external {
    depositAmount = bound(depositAmount, 1 ether, 100_000 ether);
    elapsed = bound(elapsed, 1, 365 days);
    vm.prank(user1);
    sgho.deposit(depositAmount, user1);
    vm.warp(block.timestamp + elapsed);

    uint256 index = _emulateYieldIndex(RAY, 1000, elapsed);
    uint256 expectedMaxDeposit = SUPPLY_CAP - (depositAmount * index + RAY - 1) / RAY;
    assertEq(sgho.maxDeposit(user2), expectedMaxDeposit, 'maxDeposit must round assets up');

    vm.prank(user2);
    uint256 shares = sgho.deposit(expectedMaxDeposit, user2);

    assertEq(shares, (expectedMaxDeposit * RAY) / index, 'shares returned');
    assertLe(sgho.totalSupply() * index, SUPPLY_CAP * RAY, 'supply cap exceeded');
    assertGt(sgho.totalSupply() * index + index + RAY, SUPPLY_CAP * RAY, 'maxDeposit not maximal');
  }

  function test_4626_maxRedeem_limitedByVaultBalance() external {
    vm.prank(user1);
    sgho.deposit(100 ether, user1);
    // The yield is not funded, so the vault's GHO balance is the limit
    vm.warp(block.timestamp + 365 days);

    uint256 index = _indexAfterOneYear();
    uint256 vaultGho = gho.balanceOf(address(sgho));
    uint256 expectedMaxRedeem = (vaultGho * RAY) / index;
    assertTrue((vaultGho * RAY) % index != 0, 'rounding has no effect');
    assertLt(expectedMaxRedeem, sgho.balanceOf(user1), 'balance not limiting');
    assertEq(sgho.maxRedeem(user1), expectedMaxRedeem, 'maxRedeem must round down');
  }
}
