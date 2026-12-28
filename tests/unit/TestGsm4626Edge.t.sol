// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import './TestGhoBase.t.sol';

contract TestGsm4626Edge is TestGhoBase {
  using PercentageMath for uint256;
  using PercentageMath for uint128;

  function testOngoingExposureSellAsset() public {
    uint256 ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, 0);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), 0);
    assertEq(USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))), 0);
    assertEq(GHO_GSM_4626.getAvailableUnderlyingExposure(), DEFAULT_GSM_USDX_EXPOSURE);
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), 0);

    uint128 sellAssetAmount = DEFAULT_GSM_USDX_AMOUNT;
    uint256 sellFee = DEFAULT_GSM_GHO_AMOUNT.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 calcGhoMinted = DEFAULT_GSM_GHO_AMOUNT;
    uint256 calcExposure = DEFAULT_GSM_USDX_AMOUNT;
    uint256 ghoBought = _sellAsset(
      GHO_GSM_4626,
      USDX_4626_TOKEN,
      USDX_TOKEN,
      ALICE,
      sellAssetAmount
    );
    assertEq(ghoBought, calcGhoMinted - sellFee, 'Unexpected GHO amount bought');

    ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), sellAssetAmount);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount
    );

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, sellAssetAmount, true);

    // same exposure
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), calcExposure);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount * 2
    );

    // more GHO minted with same amount sold
    uint256 ghoAmountBefore = GHO_TOKEN.balanceOf(ALICE);
    uint256 ghoReceived = ghoAmountBefore;

    sellFee = (DEFAULT_GSM_GHO_AMOUNT * 2).percentMul(DEFAULT_GSM_SELL_FEE);
    calcGhoMinted += DEFAULT_GSM_GHO_AMOUNT * 2;
    calcExposure += DEFAULT_GSM_USDX_AMOUNT;
    ghoBought = _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, sellAssetAmount);
    assertEq(ghoBought, (DEFAULT_GSM_GHO_AMOUNT * 2) - sellFee, 'Unexpected GHO amount bought');

    uint256 ghoAmountAfter = GHO_TOKEN.balanceOf(ALICE) - ghoAmountBefore;
    assertEq(ghoAmountAfter, ghoReceived * 2);

    ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), calcExposure);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount * 2 * 2
    );

    // Deflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, sellAssetAmount * 3, false);

    // same exposure
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), calcExposure);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount
    );

    // less GHO minted with same amount sold
    ghoAmountBefore = GHO_TOKEN.balanceOf(ALICE);

    sellFee = (DEFAULT_GSM_GHO_AMOUNT / 2).percentMul(DEFAULT_GSM_SELL_FEE);
    calcGhoMinted += DEFAULT_GSM_GHO_AMOUNT / 2;
    calcExposure += DEFAULT_GSM_USDX_AMOUNT;
    ghoBought = _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, sellAssetAmount);
    assertEq(ghoBought, (DEFAULT_GSM_GHO_AMOUNT / 2) - sellFee, 'Unexpected GHO amount bought');

    ghoAmountAfter = GHO_TOKEN.balanceOf(ALICE) - ghoAmountBefore;
    assertEq(ghoAmountAfter, ghoReceived / 2);
  }

  function testSellAssetWithHighExchangeRate() public {
    uint256 resultingAssets = DEFAULT_GSM_USDX_AMOUNT * 2;
    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT * 2;
    uint256 fee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - fee;

    _mintVaultAssets(USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT, true);
    assertEq(USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(ALICE)), resultingAssets);

    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), DEFAULT_GSM_USDX_AMOUNT);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGsm.SellAsset(ALICE, ALICE, DEFAULT_GSM_USDX_AMOUNT, grossAmount, fee);
    (uint256 assetAmount, uint256 ghoBought) = GHO_GSM_4626.sellAsset(
      DEFAULT_GSM_USDX_AMOUNT,
      ALICE
    );
    vm.stopPrank();

    assertEq(ghoBought, ghoOut, 'Unexpected GHO amount bought');
    assertEq(assetAmount, DEFAULT_GSM_USDX_AMOUNT, 'Unexpected asset amount sold');
    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), fee, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );
  }

  function testSellAssetWithLowExchangeRate() public {
    uint256 resultingAssets = DEFAULT_GSM_USDX_AMOUNT / 2;
    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT / 2;
    uint256 fee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - fee;

    _mintVaultAssets(USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);

    // Deflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT / 2, false);
    assertEq(USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(ALICE)), resultingAssets);

    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), DEFAULT_GSM_USDX_AMOUNT);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGsm.SellAsset(ALICE, ALICE, DEFAULT_GSM_USDX_AMOUNT, grossAmount, fee);
    (uint256 assetAmount, uint256 ghoBought) = GHO_GSM_4626.sellAsset(
      DEFAULT_GSM_USDX_AMOUNT,
      ALICE
    );
    vm.stopPrank();

    assertEq(ghoBought, ghoOut, 'Unexpected GHO amount bought');
    assertEq(assetAmount, DEFAULT_GSM_USDX_AMOUNT, 'Unexpected asset amount sold');
    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), fee, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );
  }

  function testExposureLimitWithSharpExchangeRate() public {
    Gsm4626 gsm = _deployGsm4626Proxy({
      underlyingToken: address(USDX_4626_TOKEN),
      priceStrategy: address(GHO_GSM_4626_FIXED_PRICE_STRATEGY),
      exposureCap: uint128(DEFAULT_GSM_USDX_EXPOSURE - 1)
    });
    GHO_RESERVE.addEntity(address(gsm));
    GHO_RESERVE.setLimit(address(gsm), DEFAULT_CAPACITY);

    uint128 depositAmount = DEFAULT_GSM_USDX_EXPOSURE / 2;
    _mintVaultAssets(USDX_4626_TOKEN, USDX_TOKEN, ALICE, depositAmount);

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, depositAmount, true);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(ALICE)),
      DEFAULT_GSM_USDX_EXPOSURE
    );

    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(gsm), depositAmount);
    gsm.sellAsset(depositAmount, ALICE);
    assertEq(gsm.getAvailableLiquidity(), depositAmount);
    assertEq(gsm.getAvailableUnderlyingExposure(), DEFAULT_GSM_USDX_EXPOSURE - 1 - depositAmount);
    vm.stopPrank();
  }

  function testRevertExposureWithSharpExchangeRate() public {
    Gsm4626 gsm = _deployGsm4626Proxy({
      underlyingToken: address(USDX_4626_TOKEN),
      priceStrategy: address(GHO_GSM_4626_FIXED_PRICE_STRATEGY),
      exposureCap: uint128(DEFAULT_GSM_USDX_EXPOSURE - 1)
    });
    GHO_RESERVE.addEntity(address(gsm));
    GHO_RESERVE.setLimit(address(gsm), DEFAULT_CAPACITY);

    uint128 depositAmount = DEFAULT_GSM_USDX_EXPOSURE * 2;
    _mintVaultAssets(USDX_4626_TOKEN, USDX_TOKEN, ALICE, depositAmount);

    // Deflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_EXPOSURE, false);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(ALICE)),
      DEFAULT_GSM_USDX_EXPOSURE
    );

    vm.prank(ALICE);
    vm.expectRevert('EXOGENOUS_ASSET_EXPOSURE_TOO_HIGH');
    gsm.sellAsset(depositAmount, ALICE);
  }

  function testDistributeYieldToTreasury() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. ExchangeRate increases, so there is an excess of backing
     * 3. Distribute GHO fees to treasury, which redirect excess yield in form of GHO too
     */

    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT;
    uint256 fee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - fee;

    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    assertEq(GHO_GSM_4626.getAccruedFees(), fee, 'Unexpected GSM accrued fees');

    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), fee, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    uint256 backingBefore = USDX_4626_TOKEN.previewRedeem(
      USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))
    );

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT, true);
    // Accrued dees does not change
    assertEq(GHO_GSM_4626.getAccruedFees(), fee, 'Unexpected GSM accrued fees');

    // Same underlying exposure
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    // More backing than before
    uint256 backingAfter = USDX_4626_TOKEN.previewRedeem(
      USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))
    );
    assertEq(backingAfter, backingBefore * 2);

    // Distribute fees and yield in form of GHO to the treasury
    uint256 totalBackedGho = GHO_GSM_4626_FIXED_PRICE_STRATEGY.getAssetPriceInGho(
      GHO_GSM_4626.getAvailableLiquidity(),
      true
    );
    uint256 totalMintedGho = GHO_GSM_4626.getUsed();
    assertEq(totalBackedGho, totalMintedGho + DEFAULT_GSM_GHO_AMOUNT);

    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGhoFacilitator.FeesDistributedToTreasury(
      TREASURY,
      address(GHO_TOKEN),
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)) + DEFAULT_GSM_GHO_AMOUNT
    );

    // Accrued fees does not change, only upon swap action or distribution of fees
    assertEq(GHO_GSM_4626.getAccruedFees(), fee, 'Unexpected GSM accrued fees');

    GHO_GSM_4626.distributeFeesToTreasury();

    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      0,
      'Unexpected GSM GHO balance post-distribution'
    );
    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');
    assertEq(
      GHO_TOKEN.balanceOf(TREASURY),
      fee + DEFAULT_GSM_GHO_AMOUNT,
      'Unexpected GHO balance in treasury'
    );

    totalMintedGho = GHO_GSM_4626.getUsed();
    assertEq(
      totalBackedGho,
      GHO_GSM_4626_FIXED_PRICE_STRATEGY.getAssetPriceInGho(
        GHO_GSM_4626.getAvailableLiquidity(),
        false
      )
    );
    assertEq(totalBackedGho, totalMintedGho);
  }

  function testDistributeYieldToTreasuryDoNothing() public {
    uint256 gsmBalanceBefore = GHO_TOKEN.balanceOf(address(GHO_GSM_4626));
    uint256 treasuryBalanceBefore = GHO_TOKEN.balanceOf(address(TREASURY));
    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');

    GHO_GSM_4626.distributeFeesToTreasury();

    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      gsmBalanceBefore,
      'Unexpected GSM GHO balance post-distribution'
    );
    assertEq(
      GHO_TOKEN.balanceOf(TREASURY),
      treasuryBalanceBefore,
      'Unexpected GHO balance in treasury'
    );
  }

  function testDistributeYieldToTreasuryWithNoExcess() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. Distribute GHO fees to treasury, but there is no yield from excess backing
     */

    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT;
    uint256 fee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - fee;

    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    assertEq(GHO_GSM_4626.getAccruedFees(), fee, 'Unexpected GSM accrued fees');

    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), fee, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    // Distribute fees, with no yield in GHO to redirect
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGhoFacilitator.FeesDistributedToTreasury(
      TREASURY,
      address(GHO_TOKEN),
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626))
    );
    uint256 totalBackedGho = GHO_GSM_4626_FIXED_PRICE_STRATEGY.getAssetPriceInGho(
      GHO_GSM_4626.getAvailableLiquidity(),
      false
    );
    uint256 totalMintedGho = GHO_GSM_4626.getUsed();
    assertEq(totalBackedGho, totalMintedGho);

    GHO_GSM_4626.distributeFeesToTreasury();

    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      0,
      'Unexpected GSM GHO balance post-distribution'
    );
    assertEq(GHO_TOKEN.balanceOf(TREASURY), fee, 'Unexpected GHO balance in treasury');

    totalMintedGho = GHO_GSM_4626.getUsed();
    assertEq(totalBackedGho, totalMintedGho);
  }

  function testDistributeYieldToTreasuryWithLosses() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. ExchangeRate decreases, so there is a loss
     * 3. Distribute of GHO fees only
     * 4. Portion of minted GHO unbacked
     */

    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT;
    uint256 fee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - fee;

    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    assertEq(GHO_GSM_4626.getAccruedFees(), fee, 'Unexpected GSM accrued fees');

    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), fee, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    uint256 backingBefore = USDX_4626_TOKEN.previewRedeem(
      USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))
    );

    // Deflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT / 2, false);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      DEFAULT_GSM_USDX_AMOUNT / 2
    );
    // Accrued fees does not change
    assertEq(GHO_GSM_4626.getAccruedFees(), fee, 'Unexpected GSM accrued fees');

    // Same underlying exposure
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    // Less backing than before
    uint256 backingAfter = USDX_4626_TOKEN.previewRedeem(
      USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))
    );
    assertEq(backingAfter, backingBefore / 2);

    // Distribute fees
    uint256 totalBackedGho = GHO_GSM_4626_FIXED_PRICE_STRATEGY.getAssetPriceInGho(
      GHO_GSM_4626.getAvailableLiquidity(),
      false
    );
    uint256 totalMintedGho = GHO_GSM_4626.getUsed();
    assertEq(totalBackedGho, totalMintedGho / 2);

    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGhoFacilitator.FeesDistributedToTreasury(
      TREASURY,
      address(GHO_TOKEN),
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626))
    );

    GHO_GSM_4626.distributeFeesToTreasury();

    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      0,
      'Unexpected GSM GHO balance post-distribution'
    );
    assertEq(GHO_TOKEN.balanceOf(TREASURY), fee, 'Unexpected GHO balance in treasury');
    assertEq(totalBackedGho, totalMintedGho / 2);
  }

  function testDistributeYieldToTreasuryWithExcessExceedingCapacity() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. Facilitator capacity set to an amount less than the accrued fees
     * 3. ExchangeRate increases, so there is an excess of backing
     * 4. The distribution fees should mint up to the remaining capacity
     */
    uint256 ongoingAccruedFees = 0;

    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT;
    uint256 fee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - fee;

    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    ongoingAccruedFees += fee;

    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');
    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), fee, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    // set the capacity to be less than the amount of fees accrued
    uint128 feePercentToMint = 0.3e4; // 30%
    uint128 margin = uint128(fee.percentMul(feePercentToMint));
    uint128 capacity = DEFAULT_GSM_GHO_AMOUNT + margin;
    GHO_RESERVE.setLimit(address(GHO_GSM_4626), capacity);

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT, true);
    (uint256 excessBeforeDistribution, uint256 deficitBeforeDistribution) = GHO_GSM_4626
      .getCurrentBacking();
    assertEq(excessBeforeDistribution, (DEFAULT_GSM_USDX_AMOUNT) * 1e12, 'Unexpected excess');
    assertEq(deficitBeforeDistribution, 0, 'Unexpected non-zero deficit');

    uint256 ghoLevel = GHO_GSM_4626.getUsed();
    uint256 ghoLimit = GHO_RESERVE.getLimit(address(GHO_GSM_4626));
    uint256 ghoAvailableToMint = ghoLimit - ghoLevel;

    assertEq(ghoAvailableToMint, margin, 'Unexpected GHO amount available to mint');

    // Fee distribution
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGhoFacilitator.FeesDistributedToTreasury(
      TREASURY,
      address(GHO_TOKEN),
      ongoingAccruedFees + margin
    );
    GHO_GSM_4626.distributeFeesToTreasury();

    ghoLevel = GHO_GSM_4626.getUsed();
    ghoLimit = GHO_RESERVE.getLimit(address(GHO_GSM_4626));
    ghoAvailableToMint = ghoLimit - ghoLevel;
    assertEq(ghoAvailableToMint, 0);

    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), 0, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_TOKEN.balanceOf(address(TREASURY)),
      ongoingAccruedFees + margin,
      'Unexpected Treasury GHO balance'
    );

    (uint256 excessAfterDistribution, uint256 deficitAfterDistribution) = GHO_GSM_4626
      .getCurrentBacking();
    assertEq(
      excessAfterDistribution,
      excessBeforeDistribution - fee.percentMul(feePercentToMint),
      'Unexpected excess'
    );
    assertEq(deficitAfterDistribution, 0, 'Unexpected non-zero deficit');
  }

  function testGetAccruedFeesWithHighExchangeRate() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. ExchangeRate increases, so there is an excess of backing
     * 3. Accrued fees does not factor in new yield in form of GHO
     * 4. A new sellAsset does not accrue fees from yield (only the swap fee)
     * 5. A new buyAsset accrues fees from the swap fee and yield
     * 6. The distribution of fees does not add new fees
     */
    uint256 ongoingAccruedFees = 0;

    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT;
    uint256 sellFee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - sellFee;

    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    ongoingAccruedFees += sellFee;
    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');

    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      ongoingAccruedFees,
      'Unexpected GSM GHO balance'
    );
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT, true);
    // Accrued dees does not change
    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      ongoingAccruedFees,
      'Unexpected GSM GHO balance'
    );

    // Yield in form of GHO, not accrued yet
    uint256 totalBackedGho = GHO_GSM_4626_FIXED_PRICE_STRATEGY.getAssetPriceInGho(
      GHO_GSM_4626.getAvailableLiquidity(),
      false
    );
    uint256 totalMintedGho = GHO_GSM_4626.getUsed();
    uint256 yieldInGho = totalBackedGho - totalMintedGho;
    assertEq(yieldInGho, DEFAULT_GSM_GHO_AMOUNT);

    // Sell asset accrues only the swap fee
    grossAmount = DEFAULT_GSM_GHO_AMOUNT * 2; // taking exchange rate into account
    sellFee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    ongoingAccruedFees += sellFee;
    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');

    // Buy asset accrues only the swap fee
    grossAmount = DEFAULT_GSM_GHO_AMOUNT * 2; // taking exchange rate into account
    uint256 buyFee = grossAmount.percentMul(DEFAULT_GSM_BUY_FEE);
    ghoFaucet(BOB, grossAmount + buyFee);
    vm.startPrank(BOB);
    GHO_TOKEN.approve(address(GHO_GSM_4626), grossAmount + buyFee);
    GHO_GSM_4626.buyAsset(DEFAULT_GSM_USDX_AMOUNT, BOB);
    vm.stopPrank();

    ongoingAccruedFees += buyFee + yieldInGho;
    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      ongoingAccruedFees,
      'Unexpected GSM GHO balance'
    );

    // Fee distribution
    uint256 treasuryBalanceBefore = GHO_TOKEN.balanceOf(address(TREASURY));
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGhoFacilitator.FeesDistributedToTreasury(
      TREASURY,
      address(GHO_TOKEN),
      ongoingAccruedFees
    );
    GHO_GSM_4626.distributeFeesToTreasury();

    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), 0, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_TOKEN.balanceOf(address(TREASURY)) - treasuryBalanceBefore,
      ongoingAccruedFees,
      'Unexpected Treasury GHO balance'
    );
  }

  function testGetAccruedFeesWithHighExchangeRateAndMaxedOutCapacity() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. ExchangeRate increases, so there is an excess of backing
     * 3. Accrued fees does not factor in new yield in form of GHO
     * 4. A new sellAsset does not accrue fees from yield (only the swap fee)
     * 5. Bucket capacity is set to 0, so yield in form of GHO cannot be minted
     * 6. The distribution of fees does not accrue fees from yield in form of GHO
     */
    uint256 ongoingAccruedFees = 0;

    uint256 grossAmount = DEFAULT_GSM_GHO_AMOUNT;
    uint256 sellFee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    uint256 ghoOut = grossAmount - sellFee;

    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    ongoingAccruedFees += sellFee;
    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');

    assertEq(USDX_TOKEN.balanceOf(ALICE), 0, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), ghoOut, 'Unexpected final GHO balance');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      ongoingAccruedFees,
      'Unexpected GSM GHO balance'
    );
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available underlying exposure'
    );
    assertEq(
      GHO_GSM_4626.getAvailableLiquidity(),
      DEFAULT_GSM_USDX_AMOUNT,
      'Unexpected available liquidity'
    );

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT, true);
    // Accrued dees does not change
    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_GSM_4626)),
      ongoingAccruedFees,
      'Unexpected GSM GHO balance'
    );

    // Yield in form of GHO, not accrued yet
    uint256 totalBackedGho = GHO_GSM_4626_FIXED_PRICE_STRATEGY.getAssetPriceInGho(
      GHO_GSM_4626.getAvailableLiquidity(),
      false
    );
    uint256 totalMintedGho = GHO_GSM_4626.getUsed();
    uint256 yieldInGho = totalBackedGho - totalMintedGho;
    assertEq(yieldInGho, DEFAULT_GSM_GHO_AMOUNT);

    // Sell asset accrues only the swap fee
    grossAmount = DEFAULT_GSM_GHO_AMOUNT * 2; // taking exchange rate into account
    sellFee = grossAmount.percentMul(DEFAULT_GSM_SELL_FEE);
    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_AMOUNT);
    ongoingAccruedFees += sellFee;
    assertEq(GHO_GSM_4626.getAccruedFees(), ongoingAccruedFees, 'Unexpected GSM accrued fees');

    // Bucket capacity of GSM set to 0 so no more GHO can be minted (including yield in form of GHO)
    GHO_RESERVE.setLimit(address(GHO_GSM_4626), 0);

    // Fee distribution
    uint256 treasuryBalanceBefore = GHO_TOKEN.balanceOf(address(TREASURY));
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGhoFacilitator.FeesDistributedToTreasury(
      TREASURY,
      address(GHO_TOKEN),
      ongoingAccruedFees
    );
    GHO_GSM_4626.distributeFeesToTreasury();

    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected GSM accrued fees');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_GSM_4626)), 0, 'Unexpected GSM GHO balance');
    assertEq(
      GHO_TOKEN.balanceOf(address(TREASURY)) - treasuryBalanceBefore,
      ongoingAccruedFees,
      'Unexpected Treasury GHO balance'
    );
  }

  function testBuyAssetAfterHighExchangeRate() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. Exchange rate increases, there is an excess of underlying backing GHO
     * 3. Alice buyAsset of the current exposure. There is a mint of GHO before the action so the level is updated.
     */

    uint256 ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, 0);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), 0);
    assertEq(USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))), 0);
    assertEq(GHO_GSM_4626.getAvailableUnderlyingExposure(), DEFAULT_GSM_USDX_EXPOSURE);
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), 0);

    uint128 sellAssetAmount = DEFAULT_GSM_USDX_AMOUNT;
    uint256 calcGhoMinted = DEFAULT_GSM_GHO_AMOUNT;
    uint256 calcExposure = DEFAULT_GSM_USDX_AMOUNT;
    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, sellAssetAmount);

    ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), sellAssetAmount);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount
    );

    // Inflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, sellAssetAmount, true);

    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), calcExposure);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount * 2
    );

    // Top up Alice with GHO
    ghoFaucet(ALICE, 1_000_000e18);

    // Alice buy all assets and there is a mint of GHO backed by excess of underlying before the action
    vm.startPrank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);

    uint256 totalBackedGho = GHO_GSM_4626_FIXED_PRICE_STRATEGY.getAssetPriceInGho(
      GHO_GSM_4626.getAvailableLiquidity(),
      false
    );
    uint256 totalMintedGho = GHO_GSM_4626.getUsed();
    assertEq(totalBackedGho, totalMintedGho + DEFAULT_GSM_GHO_AMOUNT);

    calcGhoMinted = 0;
    calcExposure = 0;
    GHO_GSM_4626.buyAsset(DEFAULT_GSM_USDX_AMOUNT, ALICE);
    vm.stopPrank();

    ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), calcExposure);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))), 0);
  }

  function testBuyAssetAfterLowExchangeRate() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate
     * 2. Exchange rate decreases, there is a portion of GHO unbacked
     * 3. Alice buyAsset of the current exposure
     * 4. Exposure is 0 but level is not 0, so there is unbacked GHO
     */

    uint256 ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, 0);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), 0);
    assertEq(USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))), 0);
    assertEq(GHO_GSM_4626.getAvailableUnderlyingExposure(), DEFAULT_GSM_USDX_EXPOSURE);
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), 0);

    uint128 sellAssetAmount = DEFAULT_GSM_USDX_AMOUNT;
    uint256 calcGhoMinted = DEFAULT_GSM_GHO_AMOUNT;
    uint256 calcExposure = DEFAULT_GSM_USDX_AMOUNT;
    _sellAsset(GHO_GSM_4626, USDX_4626_TOKEN, USDX_TOKEN, ALICE, sellAssetAmount);

    ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), sellAssetAmount);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount
    );

    // Deflate exchange rate
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_AMOUNT / 2, false);

    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), calcExposure);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(
      USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))),
      sellAssetAmount / 2
    );

    // Top up Alice with GHO
    ghoFaucet(ALICE, 1_000_000e18);

    // Buy all assets
    vm.startPrank(ALICE);
    calcGhoMinted = DEFAULT_GSM_GHO_AMOUNT / 2;
    calcExposure = 0;
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);
    GHO_GSM_4626.buyAsset(DEFAULT_GSM_USDX_AMOUNT, ALICE);
    vm.stopPrank();

    // 0 exposure, but non-zero level
    ghoLevel = GHO_GSM_4626.getUsed();
    assertTrue(ghoLevel != 0);
    assertEq(ghoLevel, calcGhoMinted);
    assertEq(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626)), calcExposure);
    assertEq(
      GHO_GSM_4626.getAvailableUnderlyingExposure(),
      DEFAULT_GSM_USDX_EXPOSURE - calcExposure
    );
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), calcExposure);
    assertEq(USDX_4626_TOKEN.previewRedeem(USDX_4626_TOKEN.balanceOf(address(GHO_GSM_4626))), 0);
  }

  function testBuyAssetAtCapacityWithGain() public {
    /**
     * 1. Alice sellAsset with 1:1 exchangeRate, up to the maximum exposure
     * 2. Exchange rate increases,  there is an excess of underlying backing GHO
     * 3. Alice buyAsset of the maximum exposure, but excess is not minted due to maximum exposure maxed out
     * 4. Excess is minted once a buyAsset occurs and the maximum is not maxed out
     */
    // Use zero fees for easier calculations
    vm.expectEmit(true, true, false, true, address(GHO_GSM_4626));
    emit IGsm.FeeStrategyUpdated(address(GHO_GSM_FIXED_FEE_STRATEGY), address(0));
    GHO_GSM_4626.updateFeeStrategy(address(0));

    // Supply assets to the GSM first
    _mintVaultAssets(USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_EXPOSURE);
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), DEFAULT_GSM_USDX_EXPOSURE);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGsm.SellAsset(ALICE, ALICE, DEFAULT_GSM_USDX_EXPOSURE, DEFAULT_CAPACITY, 0);
    GHO_GSM_4626.sellAsset(DEFAULT_GSM_USDX_EXPOSURE, ALICE);
    vm.stopPrank();

    uint256 ghoLevel = GHO_GSM_4626.getUsed();
    uint256 ghoLimit = GHO_RESERVE.getLimit(address(GHO_GSM_4626));
    assertEq(ghoLevel, ghoLimit, 'Unexpected GHO bucket level after initial sell');

    // Simulate a gain
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_EXPOSURE / 4, true);
    (uint256 excess, uint256 deficit) = GHO_GSM_4626.getCurrentBacking();
    assertEq(excess, (DEFAULT_GSM_USDX_EXPOSURE / 4) * 1e12, 'Unexpected excess');
    assertEq(deficit, 0, 'Unexpected non-zero deficit');
    uint128 buyAmount = DEFAULT_CAPACITY / (((5 * DEFAULT_GSM_USDX_EXPOSURE) / 4) / 100);

    vm.startPrank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), DEFAULT_CAPACITY);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGsm.BuyAsset(ALICE, ALICE, buyAmount, DEFAULT_CAPACITY, 0);
    GHO_GSM_4626.buyAsset(buyAmount, ALICE);
    vm.stopPrank();

    assertEq(USDX_4626_TOKEN.balanceOf(ALICE), buyAmount, 'Unexpected final USDX balance');
    assertEq(GHO_TOKEN.balanceOf(ALICE), 0, 'Unexpected final GHO balance');

    // Ensure GHO level is at 0, but that excess is unchanged
    ghoLevel = GHO_GSM_4626.getUsed();
    ghoLimit = GHO_RESERVE.getLimit(address(GHO_GSM_4626));
    assertEq(ghoLevel, 0, 'Unexpected GHO bucket level after initial sell');
    (excess, deficit) = GHO_GSM_4626.getCurrentBacking();
    assertEq(excess, (DEFAULT_GSM_USDX_EXPOSURE / 4) * 1e12, 'Unexpected excess');
    assertEq(deficit, 0, 'Unexpected non-zero deficit');

    // Sell a bit of asset so its possible to buy
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), 2);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    // Expected amount is a result of a 25% gain on 2 of the underlying getting rounded down
    emit IGsm.SellAsset(ALICE, ALICE, 2, 2e12, 0);
    GHO_GSM_4626.sellAsset(2, ALICE);
    vm.stopPrank();

    // Ensure GHO level is at 2e12, but that excess is unchanged
    ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(ghoLevel, 2e12, 'Unexpected GHO bucket level after initial sell');
    (excess, deficit) = GHO_GSM_4626.getCurrentBacking();
    assertEq(excess, (DEFAULT_GSM_USDX_EXPOSURE / 4) * 1e12, 'Unexpected excess');
    assertEq(deficit, 0, 'Unexpected non-zero deficit');

    // Buy a bit of asset so the excess is minted
    vm.startPrank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), 2e12);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGsm.BuyAsset(ALICE, ALICE, 1, 2e12, 0);
    GHO_GSM_4626.buyAsset(1, ALICE);
    vm.stopPrank();

    // Ensure GHO level is at the previous amount of excess, and excess is now 1e12
    ghoLevel = GHO_GSM_4626.getUsed();
    assertEq(
      ghoLevel,
      (DEFAULT_GSM_USDX_EXPOSURE / 4) * 1e12,
      'Unexpected GHO bucket level after final buy'
    );
    (excess, deficit) = GHO_GSM_4626.getCurrentBacking();
    // Excess of 1e12 due to the last purchase (rounding is causing excess on every sell-buy)
    assertEq(excess, 1e12, 'Unexpected excess');
    assertEq(deficit, 0, 'Unexpected non-zero deficit');
  }

  function testExcessBuildUpDueToUnbalanced4626() public {
    /**
     * 1. Vault gets unbalanced, 1 share equals 1.25 assets
     * 2. Alice sells 2 assets for 2e12 GHO
     * 3. Alice buys 1 asset for 2e12 GHO
     * 4. GSM gets 1 asset due to the imprecision error caused by math and unbalance vault
     */
    // Use zero fees for easier calculations
    vm.expectEmit(true, true, false, true, address(GHO_GSM_4626));
    emit IGsm.FeeStrategyUpdated(address(GHO_GSM_FIXED_FEE_STRATEGY), address(0));
    GHO_GSM_4626.updateFeeStrategy(address(0));

    // Mint some vault shares first
    _mintVaultAssets(USDX_4626_TOKEN, USDX_TOKEN, ALICE, DEFAULT_GSM_USDX_EXPOSURE);

    // Simulate imbalance in vault (e.g. gift made to the vault, yield accumulation)
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, DEFAULT_GSM_USDX_EXPOSURE / 4, true);

    // Sell 2 assets for 2e12 GHO
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), 2);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    // Expected amount is a result of a 25% gain on 2 of the underlying getting rounded down
    emit IGsm.SellAsset(ALICE, ALICE, 2, 2e12, 0);
    GHO_GSM_4626.sellAsset(2, ALICE);
    vm.stopPrank();

    // Buy 1 asset for 2e12 GHO
    vm.startPrank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), 2e12);
    vm.expectEmit(true, true, true, true, address(GHO_GSM_4626));
    emit IGsm.BuyAsset(ALICE, ALICE, 1, 2e12, 0);
    GHO_GSM_4626.buyAsset(1, ALICE);
    vm.stopPrank();

    (uint256 excess, uint256 deficit) = GHO_GSM_4626.getCurrentBacking();
    // Excess of 1e12 due to the last purchase (rounding is causing excess on every sell-buy)
    assertEq(excess, 1e12, 'Unexpected excess');
    assertEq(deficit, 0, 'Unexpected non-zero deficit');
  }

  /// @dev With limit `0`, yield is not booked, so the last participant cannot fully unwind.
  function testLastParticipantCannotUnwindWhenLimitIsZero() public {
    uint256 shares = 1_000_000e6;
    GHO_GSM_4626.updateFeeStrategy(address(0));

    _mintVaultShares(USDX_4626_TOKEN, USDX_TOKEN, ALICE, shares);
    _mintVaultShares(USDX_4626_TOKEN, USDX_TOKEN, BOB, shares);
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), shares);
    GHO_GSM_4626.sellAsset(shares, ALICE);
    vm.stopPrank();
    vm.startPrank(BOB);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), shares);
    GHO_GSM_4626.sellAsset(shares, BOB);
    vm.stopPrank();
    assertEq(GHO_RESERVE.getUsed(address(GHO_GSM_4626)), 2_000_000e18, 'Unexpected used');

    // share price 1.00 -> 1.02, yield is 2% of the 2M assets held by the vault
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, 40_000e6, true);
    GHO_RESERVE.setLimit(address(GHO_GSM_4626), 0);

    ghoFaucet(ALICE, 2_000_000e18);
    ghoFaucet(BOB, 2_000_000e18);

    // Alice repays 1M shares at 1.02
    vm.startPrank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);
    (uint256 aliceShares, uint256 aliceGho) = GHO_GSM_4626.buyAsset(shares, ALICE);
    vm.stopPrank();
    assertEq(aliceShares, shares, 'Unexpected Alice shares');
    assertEq(aliceGho, 1_020_000e18, 'Unexpected Alice GHO');
    assertEq(GHO_RESERVE.getUsed(address(GHO_GSM_4626)), 980_000e18, 'Unexpected used');

    // Whole shares Bob can repay: floor(980000 / 1.02) = 960784
    uint256 bobWholeShares = 960_784e6;
    vm.startPrank(BOB);
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);
    (uint256 bobShares, uint256 bobGho) = GHO_GSM_4626.buyAsset(bobWholeShares, BOB);
    assertEq(bobShares, bobWholeShares, 'Unexpected Bob shares');
    assertEq(bobGho, 979_999.68e18, 'Unexpected Bob GHO');
    assertEq(GHO_RESERVE.getUsed(address(GHO_GSM_4626)), 0.32e18, 'Unexpected used');

    // one more share costs 1.02 GHO but only 0.32 GHO is left in `used`
    vm.expectRevert(stdError.arithmeticError);
    GHO_GSM_4626.buyAsset(1e6, BOB);
    vm.stopPrank();

    // raising the limit lets the yield be booked, which unsticks the remaining 39216 shares
    GHO_RESERVE.setLimit(address(GHO_GSM_4626), DEFAULT_CAPACITY);
    vm.prank(BOB);
    (bobShares, bobGho) = GHO_GSM_4626.buyAsset(39_216e6, BOB);
    assertEq(bobShares, 39_216e6, 'Unexpected remaining shares');
    assertEq(bobGho, 40_000.32e18, 'Unexpected remaining GHO');
    assertEq(GHO_RESERVE.getUsed(address(GHO_GSM_4626)), 0, 'Unexpected final used');
    assertEq(GHO_GSM_4626.getAccruedFees(), 40_000e18, 'Unexpected booked yield');
    assertEq(GHO_GSM_4626.getAvailableLiquidity(), 0, 'Unexpected final liquidity');
  }

  /// @dev Any non-zero limit eventually books all the yield, so the position can always be fully
  /// unwound by buying in chunks that fit within `used`. Only a zero limit leaves shares stuck.
  function testFuzzUnwindWithNonZeroLimit(uint256 shares, uint256 yieldBps, uint256 limit) public {
    shares = bound(shares, 1e6, 10_000_000e6);
    yieldBps = bound(yieldBps, 1, 10_000);
    GHO_GSM_4626.updateFeeStrategy(address(0));

    _mintVaultShares(USDX_4626_TOKEN, USDX_TOKEN, ALICE, shares);
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), shares);
    GHO_GSM_4626.sellAsset(shares, ALICE);
    vm.stopPrank();
    uint256 used = GHO_RESERVE.getUsed(address(GHO_GSM_4626));

    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, (shares * yieldBps) / 10_000, true);
    uint256 yield = USDX_4626_TOKEN.previewRedeem(shares) * 1e12 - used;

    // lower bound keeps the number of chunks small, the limit may still be cut below `used`
    limit = bound(limit, yield / 8 + 1, used + yield * 2);
    GHO_RESERVE.setLimit(address(GHO_GSM_4626), limit);

    ghoFaucet(ALICE, used + yield);
    vm.prank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);

    uint256 treasuryBefore = GHO_TOKEN.balanceOf(TREASURY);
    uint256 buys;
    for (; buys < 16 && GHO_GSM_4626.getAvailableLiquidity() > 0; buys++) {
      // books as much yield as the remaining headroom allows
      GHO_GSM_4626.distributeFeesToTreasury();
      (uint256 chunk, , , ) = GHO_GSM_4626.getAssetAmountForBuyAsset(
        GHO_RESERVE.getUsed(address(GHO_GSM_4626))
      );
      // only the last share wei can be left, as its rounded-up price may exceed `used`
      if (chunk == 0) break;
      uint256 remaining = GHO_GSM_4626.getAvailableLiquidity();
      vm.prank(ALICE);
      GHO_GSM_4626.buyAsset(chunk < remaining ? chunk : remaining, ALICE);
    }

    assertLe(GHO_GSM_4626.getAvailableLiquidity(), 1, 'Unexpected stuck shares');
    assertLe(GHO_RESERVE.getUsed(address(GHO_GSM_4626)), 1e12, 'Unexpected final used');
    GHO_GSM_4626.distributeFeesToTreasury();
    // each buy rounds its price up by at most 1 USDX wei (1e12 GHO wei)
    assertApproxEqAbs(
      GHO_TOKEN.balanceOf(TREASURY) - treasuryBefore,
      yield,
      (buys + 1) * 1e12,
      'Unexpected booked yield'
    );
  }

  /// @dev Limits can exceed the GHO held by the reserve, so sellers can empty it. A buy that fits
  /// within `used` must still work, and the yield is booked once the reserve holds GHO again.
  function testBuyAssetWhenReserveIsEmpty() public {
    uint256 shares = 1_000_000e6;
    uint256 yield = 10_000e18;
    GHO_GSM_4626.updateFeeStrategy(address(0));
    GHO_RESERVE.transfer(FAUCET, GHO_TOKEN.balanceOf(address(GHO_RESERVE)) - 1_000_000e18);

    _mintVaultShares(USDX_4626_TOKEN, USDX_TOKEN, ALICE, shares);
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), shares);
    GHO_GSM_4626.sellAsset(shares, ALICE);
    GHO_TOKEN.transfer(BOB, 101_000e18);
    vm.stopPrank();

    // share price 1.00 -> 1.01
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, 10_000e6, true);

    (uint256 limit, uint256 used) = GHO_RESERVE.getUsage(address(GHO_GSM_4626));
    (uint256 excess, ) = GHO_GSM_4626.getCurrentBacking();
    assertGt(limit, used, 'Unexpected limit reached');
    assertEq(excess, yield, 'Unexpected excess');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_RESERVE)), 0, 'Unexpected reserve balance');

    vm.startPrank(BOB);
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);
    (uint256 assetBought, uint256 ghoSold) = GHO_GSM_4626.buyAsset(100_000e6, BOB);
    vm.stopPrank();
    assertEq(assetBought, 100_000e6, 'Unexpected asset bought');
    assertEq(ghoSold, 101_000e18, 'Unexpected GHO sold');
    assertEq(USDX_4626_TOKEN.balanceOf(BOB), 100_000e6, 'Unexpected BOB shares');
    assertEq(GHO_TOKEN.balanceOf(address(GHO_RESERVE)), 101_000e18, 'Unexpected reserve refill');
    assertEq(GHO_GSM_4626.getAccruedFees(), 0, 'Unexpected booked yield');

    // the refilled reserve lets the whole yield be booked
    uint256 treasuryBefore = GHO_TOKEN.balanceOf(TREASURY);
    GHO_GSM_4626.distributeFeesToTreasury();
    assertEq(GHO_TOKEN.balanceOf(TREASURY) - treasuryBefore, yield, 'Unexpected treasury yield');
    (excess, ) = GHO_GSM_4626.getCurrentBacking();
    assertEq(excess, 0, 'Unexpected final excess');
  }

  /// @dev Unbooked yield is not part of `used`, so buying the whole position at once reverts while the
  /// reserve is empty. The first of two smaller buys refills the reserve, which lets the second book it.
  function testFullUnwindNeedsTwoBuysWhenReserveIsEmpty() public {
    uint256 shares = 1_000_000e6;
    GHO_GSM_4626.updateFeeStrategy(address(0));

    _mintVaultShares(USDX_4626_TOKEN, USDX_TOKEN, ALICE, shares);
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), shares);
    GHO_GSM_4626.sellAsset(shares, ALICE);
    vm.stopPrank();

    GHO_RESERVE.transfer(FAUCET, GHO_TOKEN.balanceOf(address(GHO_RESERVE)));
    // share price 1.00 -> 1.01
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, 10_000e6, true);
    ghoFaucet(ALICE, 10_000e18);

    vm.startPrank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);
    // costs 1.01M GHO but only 1M GHO is in `used`
    vm.expectRevert(stdError.arithmeticError);
    GHO_GSM_4626.buyAsset(shares, ALICE);

    GHO_GSM_4626.buyAsset(shares / 2, ALICE);
    GHO_GSM_4626.buyAsset(shares / 2, ALICE);
    vm.stopPrank();

    assertEq(GHO_GSM_4626.getAvailableLiquidity(), 0, 'Unexpected final liquidity');
    assertEq(GHO_GSM_4626.getUsed(), 0, 'Unexpected final used');
    assertEq(GHO_GSM_4626.getAccruedFees(), 10_000e18, 'Unexpected booked yield');
  }

  /// @dev Yield is booked up to the lowest of the excess, the remaining limit and the reserve balance.
  function testFuzzYieldIsCappedByReserveBalance(
    uint256 yieldAssets,
    uint256 headroom,
    uint256 reserveBalance
  ) public {
    uint256 shares = 1_000_000e6;
    yieldAssets = bound(yieldAssets, 0, 1_000_000e6);
    headroom = bound(headroom, 0, 2_000_000e18);
    reserveBalance = bound(reserveBalance, 0, 2_000_000e18);
    GHO_GSM_4626.updateFeeStrategy(address(0));

    _mintVaultShares(USDX_4626_TOKEN, USDX_TOKEN, ALICE, shares);
    vm.startPrank(ALICE);
    USDX_4626_TOKEN.approve(address(GHO_GSM_4626), shares);
    GHO_GSM_4626.sellAsset(shares, ALICE);
    vm.stopPrank();

    uint256 used = GHO_GSM_4626.getUsed();
    GHO_RESERVE.setLimit(address(GHO_GSM_4626), used + headroom);
    GHO_RESERVE.transfer(FAUCET, GHO_TOKEN.balanceOf(address(GHO_RESERVE)) - reserveBalance);
    _changeExchangeRate(USDX_4626_TOKEN, USDX_TOKEN, yieldAssets, true);

    (uint256 excess, ) = GHO_GSM_4626.getCurrentBacking();
    uint256 expected = excess < headroom ? excess : headroom;
    expected = expected < reserveBalance ? expected : reserveBalance;

    vm.startPrank(ALICE);
    GHO_TOKEN.approve(address(GHO_GSM_4626), type(uint256).max);
    (, uint256 ghoSold) = GHO_GSM_4626.buyAsset(shares / 4, ALICE);
    vm.stopPrank();

    assertEq(GHO_GSM_4626.getAccruedFees(), expected, 'Unexpected booked yield');
    assertEq(GHO_GSM_4626.getUsed(), used + expected - ghoSold, 'Unexpected used');
    assertEq(
      GHO_TOKEN.balanceOf(address(GHO_RESERVE)),
      reserveBalance - expected + ghoSold,
      'Unexpected reserve balance'
    );
  }
}
