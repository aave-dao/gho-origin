// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from 'forge-std/Test.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {ERC20} from 'openzeppelin-contracts/contracts/token/ERC20/ERC20.sol';
import {IERC20Metadata} from 'openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Metadata.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {IAccessControl} from 'openzeppelin-contracts/contracts/access/IAccessControl.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {SafeCast} from 'openzeppelin-contracts/contracts/utils/math/SafeCast.sol';
import {TransparentUpgradeableProxy} from 'openzeppelin-contracts/contracts/proxy/transparent/TransparentUpgradeableProxy.sol';
import {ICollector} from 'aave-v3-origin/contracts/treasury/ICollector.sol';
import {IPool} from 'aave-v3-origin/contracts/interfaces/IPool.sol';
import {IScaledBalanceToken} from 'aave-v3-origin/contracts/interfaces/IScaledBalanceToken.sol';
import {WadRayMath} from 'aave-v3-origin/contracts/protocol/libraries/math/WadRayMath.sol';

import {sGho} from 'src/contracts/sgho/sGho.sol';
import {sGhoInstance} from 'src/contracts/sgho/instances/sGhoInstance.sol';
import {sGhoSteward, IsGhoSteward} from 'src/contracts/misc/sGhoSteward.sol';
import {AaveV3StataEnvironment} from '../../helpers/AaveV3StataEnvironment.sol';
import {MockERC4626} from '../../mocks/MockERC4626.sol';

/// @dev Claims to be the GHO aToken of a real pool, which maps GHO to another aToken
contract FakeAToken {
  address public immutable UNDERLYING_ASSET_ADDRESS;
  IPool public immutable POOL;

  constructor(address underlying, IPool pool) {
    UNDERLYING_ASSET_ADDRESS = underlying;
    POOL = pool;
  }
}

/// @dev GHO aToken of a `PartialBurnPool`
contract PartialBurnAToken is ERC20 {
  address public immutable POOL;

  constructor() ERC20('Partial Burn aGHO', 'pbaGHO') {
    POOL = msg.sender;
  }

  function mint(address account, uint256 amount) external {
    _mint(account, amount);
  }

  function burn(address account, uint256 amount) external {
    require(msg.sender == POOL);
    _burn(account, amount);
  }
}

/// @dev Burns one aToken less than `amount` on `withdraw`
contract PartialBurnPool {
  PartialBurnAToken public immutable A_TOKEN;

  constructor() {
    A_TOKEN = new PartialBurnAToken();
  }

  function getReserveAToken(address) external view returns (address) {
    return address(A_TOKEN);
  }

  function withdraw(address asset, uint256 amount, address to) external returns (uint256) {
    A_TOKEN.burn(msg.sender, amount - 1);
    IERC20(asset).transfer(to, amount);
    return amount;
  }
}

/// @dev Quotes one share more in `previewWithdraw` than `withdraw` burns, as ERC4626 allows
contract RoundingUpVault is MockERC4626 {
  constructor(
    string memory name,
    string memory symbol,
    address asset
  ) MockERC4626(name, symbol, asset) {}

  function previewWithdraw(uint256 assets) public view override returns (uint256) {
    return super.previewWithdraw(assets) + 1;
  }

  function withdraw(
    uint256 assets,
    address receiver,
    address owner
  ) public override returns (uint256) {
    uint256 shares = super.previewWithdraw(assets);
    _withdraw(_msgSender(), receiver, owner, assets, shares);
    return shares;
  }
}

/// @dev Sends one wei less than `assets` on `withdraw`
contract ShortPayingVault is MockERC4626 {
  constructor(
    string memory name,
    string memory symbol,
    address asset
  ) MockERC4626(name, symbol, asset) {}

  function withdraw(
    uint256 assets,
    address receiver,
    address owner
  ) public override returns (uint256) {
    uint256 shares = previewWithdraw(assets);
    _withdraw(_msgSender(), receiver, owner, assets - 1, shares);
    return shares;
  }
}

/// @dev Burns one share more on `withdraw` than `previewWithdraw` quotes
contract OverBurningVault is MockERC4626 {
  constructor(
    string memory name,
    string memory symbol,
    address asset
  ) MockERC4626(name, symbol, asset) {}

  function withdraw(
    uint256 assets,
    address receiver,
    address owner
  ) public override returns (uint256) {
    uint256 shares = previewWithdraw(assets) + 1;
    _withdraw(_msgSender(), receiver, owner, assets, shares);
    return shares;
  }
}

/**
 * @title TestSGhoStewardFunding
 * @notice sGhoSteward funding against a real collector, aToken and static aToken on a local Aave
 * v3 market. WETH stands in for GHO.
 */
contract TestSGhoStewardFunding is Test {
  using SafeCast for uint256;

  uint256 internal constant MAX_FUNDING_AMOUNT = 100_000 ether;
  uint16 internal constant SGHO_RATE = 10_00;
  uint256 internal constant DEPOSIT = 1_000 ether;
  uint256 internal constant COLLECTOR_FUNDS = 1_000 ether;

  AaveV3StataEnvironment internal AAVE;
  IERC20 internal GHO;
  sGho internal SGHO;
  sGhoSteward internal STEWARD;
  address internal COLLECTOR;
  address internal A_GHO;
  IERC4626 internal STATA_GHO;
  IERC4626 internal VAULT_GHO;

  address internal governance = makeAddr('governance');
  address internal riskCouncil = makeAddr('riskCouncil');
  address internal user = makeAddr('user');

  function setUp() public {
    AAVE = new AaveV3StataEnvironment();
    AAVE.deploy();
    GHO = IERC20(AAVE.wethToken());
    COLLECTOR = AAVE.collector();
    A_GHO = AAVE.aToken(address(GHO));
    STATA_GHO = IERC4626(AAVE.stataToken(address(GHO)));
    VAULT_GHO = IERC4626(address(new MockERC4626('Vault GHO', 'vGHO', address(GHO))));

    SGHO = sGho(
      address(
        new TransparentUpgradeableProxy(
          address(new sGhoInstance()),
          makeAddr('proxyAdmin'),
          abi.encodeCall(
            sGhoInstance.initialize,
            (
              address(GHO),
              type(uint40).max,
              address(this),
              WadRayMath.RAY.toUint120(),
              block.timestamp.toUint40(),
              SGHO_RATE
            )
          )
        )
      )
    );

    STEWARD = new sGhoSteward({
      owner: governance,
      sGho: address(SGHO),
      collector: COLLECTOR,
      maxFundingAmount: MAX_FUNDING_AMOUNT
    });
    AAVE.grantFundsAdmin(address(STEWARD));
    vm.startPrank(governance);
    STEWARD.grantRole(STEWARD.RATE_MANAGER_ROLE(), riskCouncil);
    STEWARD.grantRole(STEWARD.SUPPLY_CAP_MANAGER_ROLE(), riskCouncil);
    STEWARD.grantRole(STEWARD.FUNDING_MANAGER_ROLE(), riskCouncil);
    vm.stopPrank();

    // Depositors, so sGHO owes more GHO than it holds once yield accrues
    deal(address(GHO), user, DEPOSIT);
    vm.startPrank(user);
    GHO.approve(address(SGHO), DEPOSIT);
    SGHO.deposit(DEPOSIT, user);
    vm.stopPrank();

    // The collector holds GHO, aGHO, static aGHO shares and vault shares
    deal(address(GHO), COLLECTOR, COLLECTOR_FUNDS);
    AAVE.supply(address(GHO), COLLECTOR_FUNDS * 3, address(this));
    AAVE.supply(address(GHO), COLLECTOR_FUNDS, COLLECTOR);
    _depositInto(STATA_GHO, COLLECTOR_FUNDS);
    _depositInto(VAULT_GHO, COLLECTOR_FUNDS);

    vm.warp(block.timestamp + 30 days);
  }

  // ========================================
  // FUNDING SOURCES
  // ========================================

  function test_fundSGho(uint256 amount) external {
    amount = bound(amount, 1, COLLECTOR_FUNDS);
    uint256 collectorBefore = GHO.balanceOf(COLLECTOR);

    _assertFunds(address(GHO), amount);

    assertEq(collectorBefore - GHO.balanceOf(COLLECTOR), amount, 'collector GHO');
  }

  /// @dev The collector loses exactly the scaled aToken balance a withdrawal of `amount` burns
  function test_fundSGhoFromAToken(uint256 amount, uint256 elapsed) external {
    _growIndex(bound(elapsed, 0, 365 days));
    amount = bound(amount, 1, IERC20(A_GHO).balanceOf(COLLECTOR));
    uint256 index = AAVE.normalizedIncome(address(GHO));
    uint256 scaledBefore = IScaledBalanceToken(A_GHO).scaledBalanceOf(COLLECTOR);
    uint256 scaledBurned = Math.mulDiv(amount, WadRayMath.RAY, index, Math.Rounding.Ceil);
    uint256 collectorGhoBefore = GHO.balanceOf(COLLECTOR);

    vm.expectCall(
      COLLECTOR,
      abi.encodeCall(ICollector.transfer, (IERC20(A_GHO), address(STEWARD), amount))
    );
    _assertFunds(A_GHO, amount);

    assertEq(
      scaledBefore - IScaledBalanceToken(A_GHO).scaledBalanceOf(COLLECTOR),
      scaledBurned,
      'collector scaled aGHO'
    );
    assertEq(
      IERC20(A_GHO).balanceOf(COLLECTOR),
      Math.mulDiv(scaledBefore - scaledBurned, index, WadRayMath.RAY),
      'collector aGHO'
    );
    assertEq(GHO.balanceOf(COLLECTOR), collectorGhoBefore, 'collector GHO');
  }

  function test_fundSGhoFromVault_staticAToken(uint256 amount, uint256 elapsed) external {
    _growIndex(bound(elapsed, 0, 365 days));
    amount = bound(amount, 1, STATA_GHO.maxWithdraw(COLLECTOR));
    uint256 sharesBefore = STATA_GHO.balanceOf(COLLECTOR);
    uint256 expectedShares = STATA_GHO.previewWithdraw(amount);

    vm.expectCall(
      COLLECTOR,
      abi.encodeCall(
        ICollector.transfer,
        (IERC20(address(STATA_GHO)), address(STEWARD), expectedShares)
      )
    );
    _assertFunds(address(STATA_GHO), amount);

    assertEq(sharesBefore - STATA_GHO.balanceOf(COLLECTOR), expectedShares, 'collector shares');
  }

  function test_fundSGhoFromVault_erc4626(uint256 amount) external {
    amount = bound(amount, 1, VAULT_GHO.maxWithdraw(COLLECTOR));
    uint256 sharesBefore = VAULT_GHO.balanceOf(COLLECTOR);
    uint256 expectedShares = VAULT_GHO.previewWithdraw(amount);

    vm.expectCall(
      COLLECTOR,
      abi.encodeCall(
        ICollector.transfer,
        (IERC20(address(VAULT_GHO)), address(STEWARD), expectedShares)
      )
    );
    _assertFunds(address(VAULT_GHO), amount);

    assertEq(sharesBefore - VAULT_GHO.balanceOf(COLLECTOR), expectedShares, 'collector shares');
  }

  /// @dev A vault may quote more shares than `withdraw` burns; the rest go back to the collector
  function test_fundSGhoFromVault_returnsUnusedShares() external {
    IERC4626 vault = IERC4626(address(new RoundingUpVault('Vault GHO', 'rvGHO', address(GHO))));
    _depositInto(vault, COLLECTOR_FUNDS);
    uint256 amount = 1 ether;
    uint256 sharesBefore = vault.balanceOf(COLLECTOR);
    uint256 sharesBurned = vault.previewWithdraw(amount) - 1;

    _assertFunds(address(vault), amount);

    assertEq(sharesBefore - vault.balanceOf(COLLECTOR), sharesBurned, 'collector shares');
  }

  // ========================================
  // TOKENS HELD BY THE STEWARD
  // ========================================

  /// @dev GHO the steward held before the funding stays on it
  function test_fundSGho_stewardHoldsGho(uint256 amount, uint256 held) external {
    amount = bound(amount, 1, COLLECTOR_FUNDS);
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(GHO), held);
    uint256 collectorBefore = GHO.balanceOf(COLLECTOR);

    _assertFunds(address(GHO), amount);

    assertEq(GHO.balanceOf(address(STEWARD)), held, 'steward GHO');
    assertEq(collectorBefore - GHO.balanceOf(COLLECTOR), amount, 'collector GHO');
  }

  /// @dev aTokens the steward held before the funding stay on it
  function test_fundSGhoFromAToken_stewardHoldsAToken(
    uint256 amount,
    uint256 held,
    uint256 elapsed
  ) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(A_GHO, held);
    _growIndex(bound(elapsed, 0, 365 days));
    amount = bound(amount, 1, IERC20(A_GHO).balanceOf(COLLECTOR));
    uint256 index = AAVE.normalizedIncome(address(GHO));
    uint256 stewardScaledBefore = IScaledBalanceToken(A_GHO).scaledBalanceOf(address(STEWARD));
    uint256 scaledBefore = IScaledBalanceToken(A_GHO).scaledBalanceOf(COLLECTOR);
    uint256 scaledBurned = Math.mulDiv(amount, WadRayMath.RAY, index, Math.Rounding.Ceil);
    uint256 collectorGhoBefore = GHO.balanceOf(COLLECTOR);

    _assertFunds(A_GHO, amount);

    assertEq(
      IScaledBalanceToken(A_GHO).scaledBalanceOf(address(STEWARD)),
      stewardScaledBefore,
      'steward scaled aGHO'
    );
    assertEq(
      scaledBefore - IScaledBalanceToken(A_GHO).scaledBalanceOf(COLLECTOR),
      scaledBurned,
      'collector scaled aGHO'
    );
    assertEq(GHO.balanceOf(COLLECTOR), collectorGhoBefore, 'collector GHO');
  }

  /// @dev Only the aTokens the pool did not burn go back to the collector, not the ones the steward held
  function test_fundSGhoFromAToken_returnsUnusedATokens(uint256 held) external {
    PartialBurnPool pool = new PartialBurnPool();
    IERC20 aToken = IERC20(address(pool.A_TOKEN()));
    deal(address(GHO), address(pool), COLLECTOR_FUNDS);
    PartialBurnAToken(address(aToken)).mint(COLLECTOR, COLLECTOR_FUNDS);
    held = bound(held, 0, COLLECTOR_FUNDS);
    PartialBurnAToken(address(aToken)).mint(address(STEWARD), held);
    uint256 amount = 1 ether;
    uint256 sGhoBefore = GHO.balanceOf(address(SGHO));

    vm.expectEmit(address(STEWARD));
    emit IsGhoSteward.SGhoFunded(riskCouncil, address(aToken), amount);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(address(aToken), amount);

    assertEq(GHO.balanceOf(address(SGHO)) - sGhoBefore, amount, 'sGHO GHO');
    assertEq(aToken.balanceOf(address(STEWARD)), held, 'steward aGHO');
    assertEq(COLLECTOR_FUNDS - aToken.balanceOf(COLLECTOR), amount - 1, 'collector aGHO');
    assertEq(GHO.balanceOf(address(STEWARD)), 0, 'steward GHO');
  }

  /// @dev Static aToken shares the steward held before the funding stay on it
  function test_fundSGhoFromVault_staticAToken_stewardHoldsShares(
    uint256 amount,
    uint256 held,
    uint256 elapsed
  ) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(STATA_GHO), held);
    _growIndex(bound(elapsed, 0, 365 days));
    amount = bound(amount, 1, STATA_GHO.maxWithdraw(COLLECTOR));
    uint256 stewardSharesBefore = STATA_GHO.balanceOf(address(STEWARD));
    uint256 sharesBefore = STATA_GHO.balanceOf(COLLECTOR);
    uint256 expectedShares = STATA_GHO.previewWithdraw(amount);

    _assertFunds(address(STATA_GHO), amount);

    assertEq(STATA_GHO.balanceOf(address(STEWARD)), stewardSharesBefore, 'steward shares');
    assertEq(sharesBefore - STATA_GHO.balanceOf(COLLECTOR), expectedShares, 'collector shares');
  }

  /// @dev Vault shares the steward held before the funding stay on it
  function test_fundSGhoFromVault_erc4626_stewardHoldsShares(
    uint256 amount,
    uint256 held
  ) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(VAULT_GHO), held);
    amount = bound(amount, 1, VAULT_GHO.maxWithdraw(COLLECTOR));
    uint256 stewardSharesBefore = VAULT_GHO.balanceOf(address(STEWARD));
    uint256 sharesBefore = VAULT_GHO.balanceOf(COLLECTOR);
    uint256 expectedShares = VAULT_GHO.previewWithdraw(amount);

    _assertFunds(address(VAULT_GHO), amount);

    assertEq(VAULT_GHO.balanceOf(address(STEWARD)), stewardSharesBefore, 'steward shares');
    assertEq(sharesBefore - VAULT_GHO.balanceOf(COLLECTOR), expectedShares, 'collector shares');
  }

  /// @dev Only the shares the vault did not burn go back to the collector, not the ones the steward held
  function test_fundSGhoFromVault_returnsUnusedShares_stewardHoldsShares(uint256 held) external {
    IERC4626 vault = IERC4626(address(new RoundingUpVault('Vault GHO', 'rvGHO', address(GHO))));
    _depositInto(vault, COLLECTOR_FUNDS);
    held = bound(held, 1, COLLECTOR_FUNDS);
    _depositInto(vault, held, address(STEWARD));
    uint256 amount = 1 ether;
    uint256 stewardSharesBefore = vault.balanceOf(address(STEWARD));
    uint256 sharesBefore = vault.balanceOf(COLLECTOR);
    uint256 sharesBurned = vault.previewWithdraw(amount) - 1;

    _assertFunds(address(vault), amount);

    assertEq(vault.balanceOf(address(STEWARD)), stewardSharesBefore, 'steward shares');
    assertEq(sharesBefore - vault.balanceOf(COLLECTOR), sharesBurned, 'collector shares');
  }

  /// @dev A vault that burns more shares than it quoted takes them from the steward; nothing goes back
  function test_fundSGhoFromVault_burnsMoreThanQuoted() external {
    IERC4626 vault = IERC4626(address(new OverBurningVault('Vault GHO', 'obGHO', address(GHO))));
    _depositInto(vault, COLLECTOR_FUNDS);
    _depositInto(vault, 1 ether, address(STEWARD));
    uint256 amount = 1 ether;
    uint256 stewardSharesBefore = vault.balanceOf(address(STEWARD));
    uint256 sharesBefore = vault.balanceOf(COLLECTOR);
    uint256 sharesQuoted = vault.previewWithdraw(amount);
    uint256 sGhoBefore = GHO.balanceOf(address(SGHO));

    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromVault(address(vault), amount);

    assertEq(GHO.balanceOf(address(SGHO)) - sGhoBefore, amount, 'sGHO GHO');
    assertEq(stewardSharesBefore - vault.balanceOf(address(STEWARD)), 1, 'steward shares');
    assertEq(sharesBefore - vault.balanceOf(COLLECTOR), sharesQuoted, 'collector shares');
  }

  // ========================================
  // LIMITS
  // ========================================

  /// @dev A funding does not depend on how much GHO sGHO already holds
  function test_fund_sGhoHoldsMoreThanTotalAssets() external {
    deal(address(GHO), address(SGHO), SGHO.totalAssets() * 2);

    _assertFunds(address(GHO), 1 ether);
  }

  function test_revert_fund_aboveMaxFundingAmount() external {
    vm.prank(governance);
    STEWARD.setMaxFundingAmount(1 ether);

    vm.expectRevert(abi.encodeWithSelector(IsGhoSteward.FundingAmountExceeded.selector, 1 ether));
    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether + 1);

    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether);
  }

  function test_revert_fund_zeroAmount() external {
    vm.expectRevert(IsGhoSteward.InvalidAmount.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGho(0);
  }

  /// @dev A funding is allowed again exactly `MINIMUM_FUNDING_DELAY` after the last one, from any source
  function test_revert_fund_debounce() external {
    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether);

    vm.warp(block.timestamp + 1 days - 1);
    vm.expectRevert(IsGhoSteward.DebounceNotRespected.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(A_GHO, 1 ether);

    vm.warp(block.timestamp + 1);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(A_GHO, 1 ether);
    assertEq(STEWARD.getLastFundingTimestamp(), block.timestamp, 'last funding');
  }

  // ========================================
  // ACCESS AND SOURCE VALIDATION
  // ========================================

  function test_revert_fund_notFundingManager(address caller) external {
    vm.assume(caller != riskCouncil);
    bytes memory error = abi.encodeWithSelector(
      IAccessControl.AccessControlUnauthorizedAccount.selector,
      caller,
      STEWARD.FUNDING_MANAGER_ROLE()
    );

    vm.startPrank(caller);
    vm.expectRevert(error);
    STEWARD.fundSGho(1 ether);
    vm.expectRevert(error);
    STEWARD.fundSGhoFromAToken(A_GHO, 1 ether);
    vm.expectRevert(error);
    STEWARD.fundSGhoFromVault(address(STATA_GHO), 1 ether);
    vm.stopPrank();
  }

  function test_revert_fundSGhoFromAToken_otherUnderlying() external {
    address aUsdx = AAVE.aToken(AAVE.usdxToken());

    vm.expectRevert(IsGhoSteward.InvalidFundingSource.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(aUsdx, 1 ether);
  }

  function test_revert_fundSGhoFromAToken_notPoolAToken() external {
    address fake = address(new FakeAToken(address(GHO), IPool(AAVE.pool())));

    vm.expectRevert(IsGhoSteward.InvalidFundingSource.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(fake, 1 ether);
  }

  function test_revert_fundSGhoFromVault_otherAsset() external {
    address stataUsdx = AAVE.stataToken(AAVE.usdxToken());

    vm.expectRevert(IsGhoSteward.InvalidFundingSource.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromVault(stataUsdx, 1 ether);
  }

  /// @dev Withdrawing from sGHO into sGHO would burn the collector's shares without adding GHO
  function test_revert_fundSGhoFromVault_sGho() external {
    deal(address(GHO), address(this), COLLECTOR_FUNDS);
    GHO.approve(address(SGHO), COLLECTOR_FUNDS);
    SGHO.deposit(COLLECTOR_FUNDS, COLLECTOR);
    uint256 sharesBefore = SGHO.balanceOf(COLLECTOR);
    assertGt(sharesBefore, 0, 'collector sGHO');

    vm.expectRevert(IsGhoSteward.InvalidFundingSource.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromVault(address(SGHO), 1 ether);

    assertEq(SGHO.balanceOf(COLLECTOR), sharesBefore, 'collector sGHO');
  }

  function test_revert_fundSGhoFromVault_notReceived() external {
    IERC4626 vault = IERC4626(address(new ShortPayingVault('Vault GHO', 'spGHO', address(GHO))));
    _depositInto(vault, COLLECTOR_FUNDS);

    vm.expectRevert(IsGhoSteward.FundingNotReceived.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromVault(address(vault), 1 ether);
  }

  function test_revert_fund_stewardNotFundsAdmin() external {
    sGhoSteward steward = new sGhoSteward({
      owner: governance,
      sGho: address(SGHO),
      collector: COLLECTOR,
      maxFundingAmount: MAX_FUNDING_AMOUNT
    });
    bytes32 fundingManagerRole = steward.FUNDING_MANAGER_ROLE();
    vm.prank(governance);
    steward.grantRole(fundingManagerRole, riskCouncil);

    vm.expectRevert(ICollector.OnlyFundsAdmin.selector);
    vm.prank(riskCouncil);
    steward.fundSGho(1 ether);
  }

  // ========================================
  // MAX FUNDING AMOUNT
  // ========================================

  function test_setMaxFundingAmount() external {
    vm.expectEmit(address(STEWARD));
    emit IsGhoSteward.MaxFundingAmountUpdated(governance, 50_000 ether);
    vm.prank(governance);
    STEWARD.setMaxFundingAmount(50_000 ether);

    assertEq(STEWARD.getMaxFundingAmount(), 50_000 ether, 'max funding amount');
  }

  /// @dev A zero cap blocks every funding
  function test_setMaxFundingAmount_zero() external {
    vm.expectEmit(address(STEWARD));
    emit IsGhoSteward.MaxFundingAmountUpdated(governance, 0);
    vm.prank(governance);
    STEWARD.setMaxFundingAmount(0);

    assertEq(STEWARD.getMaxFundingAmount(), 0, 'max funding amount');

    bytes memory error = abi.encodeWithSelector(IsGhoSteward.FundingAmountExceeded.selector, 0);
    vm.startPrank(riskCouncil);
    vm.expectRevert(error);
    STEWARD.fundSGho(1);
    vm.expectRevert(error);
    STEWARD.fundSGhoFromAToken(A_GHO, 1);
    vm.expectRevert(error);
    STEWARD.fundSGhoFromVault(address(STATA_GHO), 1);
    vm.stopPrank();
  }

  function test_revert_setMaxFundingAmount_unchanged() external {
    vm.expectRevert(IsGhoSteward.MaxFundingAmountUnchanged.selector);
    vm.prank(governance);
    STEWARD.setMaxFundingAmount(MAX_FUNDING_AMOUNT);
  }

  function test_revert_setMaxFundingAmount_notAdmin() external {
    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        riskCouncil,
        STEWARD.DEFAULT_ADMIN_ROLE()
      )
    );
    vm.prank(riskCouncil);
    STEWARD.setMaxFundingAmount(50_000 ether);
  }

  // ========================================
  // RESCUE
  // ========================================

  function test_rescueToken(uint256 held, uint256 amount) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    amount = bound(amount, 0, held);
    _sendToSteward(address(GHO), held);
    uint256 collectorBefore = GHO.balanceOf(COLLECTOR);
    uint256 sGhoBefore = GHO.balanceOf(address(SGHO));

    vm.expectEmit(address(STEWARD));
    emit IsGhoSteward.TokenRescued(governance, address(GHO), user, amount);
    vm.prank(governance);
    STEWARD.rescueToken(address(GHO), user, amount);

    assertEq(GHO.balanceOf(user), amount, 'recipient GHO');
    assertEq(GHO.balanceOf(address(STEWARD)), held - amount, 'steward GHO');
    assertEq(GHO.balanceOf(COLLECTOR), collectorBefore, 'collector GHO');
    assertEq(GHO.balanceOf(address(SGHO)), sGhoBefore, 'sGHO GHO');
  }

  function test_rescueToken_vaultShares(uint256 held, uint256 amount) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(VAULT_GHO), held);
    uint256 stewardSharesBefore = VAULT_GHO.balanceOf(address(STEWARD));
    amount = bound(amount, 0, stewardSharesBefore);
    uint256 collectorBefore = VAULT_GHO.balanceOf(COLLECTOR);

    vm.expectEmit(address(STEWARD));
    emit IsGhoSteward.TokenRescued(governance, address(VAULT_GHO), user, amount);
    vm.prank(governance);
    STEWARD.rescueToken(address(VAULT_GHO), user, amount);

    assertEq(VAULT_GHO.balanceOf(user), amount, 'recipient shares');
    assertEq(VAULT_GHO.balanceOf(address(STEWARD)), stewardSharesBefore - amount, 'steward shares');
    assertEq(VAULT_GHO.balanceOf(COLLECTOR), collectorBefore, 'collector shares');
  }

  /// @dev Shares the steward held before a funding are still there to rescue after it
  function test_rescueToken_afterFunding(uint256 held) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(VAULT_GHO), held);
    uint256 stewardSharesBefore = VAULT_GHO.balanceOf(address(STEWARD));
    _assertFunds(address(VAULT_GHO), 1 ether);

    vm.prank(governance);
    STEWARD.rescueToken(address(VAULT_GHO), user, stewardSharesBefore);

    assertEq(VAULT_GHO.balanceOf(user), stewardSharesBefore, 'recipient shares');
    assertEq(VAULT_GHO.balanceOf(address(STEWARD)), 0, 'steward shares');
  }

  function test_revert_rescueToken_notAdmin(address caller) external {
    vm.assume(caller != governance);
    _sendToSteward(address(GHO), 1 ether);

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        caller,
        STEWARD.DEFAULT_ADMIN_ROLE()
      )
    );
    vm.prank(caller);
    STEWARD.rescueToken(address(GHO), user, 1 ether);
  }

  /// @dev The manager roles do not allow a rescue
  function test_revert_rescueToken_riskCouncil() external {
    _sendToSteward(address(GHO), 1 ether);

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        riskCouncil,
        STEWARD.DEFAULT_ADMIN_ROLE()
      )
    );
    vm.prank(riskCouncil);
    STEWARD.rescueToken(address(GHO), user, 1 ether);
  }

  function test_revert_rescueToken_zeroToken() external {
    vm.expectRevert(IsGhoSteward.ZeroAddress.selector);
    vm.prank(governance);
    STEWARD.rescueToken(address(0), user, 1 ether);
  }

  function test_revert_rescueToken_zeroRecipient() external {
    _sendToSteward(address(GHO), 1 ether);

    vm.expectRevert(IsGhoSteward.ZeroAddress.selector);
    vm.prank(governance);
    STEWARD.rescueToken(address(GHO), address(0), 1 ether);
  }

  // ========================================
  // HELPERS
  // ========================================

  /// @dev Funds `amount` from `source` and checks sGHO received exactly that, the steward's
  /// balances did not move, and the funding is recorded
  function _assertFunds(address source, uint256 amount) internal {
    uint256 sGhoBefore = GHO.balanceOf(address(SGHO));
    uint256 stewardGhoBefore = GHO.balanceOf(address(STEWARD));
    uint256 stewardSourceBefore = IERC20(source).balanceOf(address(STEWARD));

    vm.expectEmit(address(STEWARD));
    emit IsGhoSteward.SGhoFunded(riskCouncil, source, amount);
    vm.prank(riskCouncil);
    if (source == address(GHO)) {
      STEWARD.fundSGho(amount);
    } else if (source == A_GHO) {
      STEWARD.fundSGhoFromAToken(source, amount);
    } else {
      STEWARD.fundSGhoFromVault(source, amount);
    }

    assertEq(GHO.balanceOf(address(SGHO)) - sGhoBefore, amount, 'sGHO GHO');
    assertEq(GHO.balanceOf(address(STEWARD)), stewardGhoBefore, 'steward GHO');
    assertEq(IERC20(source).balanceOf(address(STEWARD)), stewardSourceBefore, 'steward source');
    assertEq(STEWARD.getLastFundingTimestamp(), block.timestamp, 'last funding');
    assertEq(STEWARD.getLastSupplyCapUpdateTimestamp(), 0, 'last supply cap update');
  }

  /// @dev Borrows half the GHO reserve against USDX and lets interest accrue, so the aToken index grows
  function _growIndex(uint256 elapsed) internal {
    if (elapsed == 0) return;
    uint256 liquidity = AAVE.availableLiquidity(address(GHO));
    IERC20Metadata usdx = IERC20Metadata(AAVE.usdxToken());
    AAVE.borrow({
      asset: address(GHO),
      amount: liquidity / 2,
      collateral: address(usdx),
      collateralAmount: 1_000_000_000 * 10 ** usdx.decimals()
    });
    assertEq(
      AAVE.availableLiquidity(address(GHO)),
      liquidity - liquidity / 2,
      'GHO reserve liquidity'
    );
    vm.warp(block.timestamp + elapsed);
  }

  function _depositInto(IERC4626 vault, uint256 amount) internal {
    _depositInto(vault, amount, COLLECTOR);
  }

  function _depositInto(IERC4626 vault, uint256 amount, address receiver) internal {
    deal(address(GHO), address(this), amount);
    GHO.approve(address(vault), amount);
    vault.deposit(amount, receiver);
  }

  /// @dev Gives the steward `amount` of GHO, or of `source` backed by `amount` of GHO
  function _sendToSteward(address source, uint256 amount) internal {
    if (source == address(GHO)) {
      deal(address(GHO), address(STEWARD), amount);
    } else if (source == A_GHO) {
      AAVE.supply(address(GHO), amount, address(STEWARD));
    } else {
      _depositInto(IERC4626(source), amount, address(STEWARD));
    }
  }
}
