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
import {Pausable} from 'openzeppelin-contracts/contracts/utils/Pausable.sol';
import {IRescuableBase} from 'solidity-utils/contracts/utils/interfaces/IRescuableBase.sol';
import {ICollector} from 'aave-v3-origin/contracts/treasury/ICollector.sol';
import {IPool} from 'aave-v3-origin/contracts/interfaces/IPool.sol';
import {IScaledBalanceToken} from 'aave-v3-origin/contracts/interfaces/IScaledBalanceToken.sol';
import {WadRayMath} from 'aave-v3-origin/contracts/protocol/libraries/math/WadRayMath.sol';

import {sGho} from 'src/contracts/sgho/sGho.sol';
import {sGhoInstance} from 'src/contracts/sgho/instances/sGhoInstance.sol';
import {ParamLimits} from 'src/contracts/misc/libraries/ParamLimits.sol';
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

/// @dev GHO aToken of a `PartialBurnPool` or an `OverBurningPool`
contract MockPoolAToken is ERC20 {
  address public immutable POOL;

  constructor() ERC20('Mock Pool aGHO', 'mpaGHO') {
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
  MockPoolAToken public immutable A_TOKEN;

  constructor() {
    A_TOKEN = new MockPoolAToken();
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

/// @dev Burns one aToken more than `amount` on `withdraw`
contract OverBurningPool {
  MockPoolAToken public immutable A_TOKEN;

  constructor() {
    A_TOKEN = new MockPoolAToken();
  }

  function getReserveAToken(address) external view returns (address) {
    return address(A_TOKEN);
  }

  function withdraw(address asset, uint256 amount, address to) external returns (uint256) {
    A_TOKEN.burn(msg.sender, amount + 1);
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

  uint128 internal constant MAX_FUNDING_AMOUNT = 100_000 ether;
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
  IERC4626 internal ROUNDING_UP_VAULT;
  IERC4626 internal OVER_BURNING_VAULT;
  IERC4626 internal SHORT_PAYING_VAULT;
  PartialBurnPool internal PARTIAL_BURN_POOL;
  IERC20 internal PARTIAL_BURN_A_GHO;
  OverBurningPool internal OVER_BURNING_POOL;
  IERC20 internal OVER_BURNING_A_GHO;

  address internal governance = makeAddr('governance');
  address internal guardian = makeAddr('guardian');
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
    ROUNDING_UP_VAULT = IERC4626(address(new RoundingUpVault('Vault GHO', 'rvGHO', address(GHO))));
    OVER_BURNING_VAULT = IERC4626(
      address(new OverBurningVault('Vault GHO', 'obGHO', address(GHO)))
    );
    SHORT_PAYING_VAULT = IERC4626(
      address(new ShortPayingVault('Vault GHO', 'spGHO', address(GHO)))
    );
    PARTIAL_BURN_POOL = new PartialBurnPool();
    PARTIAL_BURN_A_GHO = IERC20(address(PARTIAL_BURN_POOL.A_TOKEN()));
    OVER_BURNING_POOL = new OverBurningPool();
    OVER_BURNING_A_GHO = IERC20(address(OVER_BURNING_POOL.A_TOKEN()));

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
      admin: governance,
      guardian: guardian,
      riskCouncil: riskCouncil,
      sGho: address(SGHO),
      collector: COLLECTOR
    });
    AAVE.grantFundsAdmin(address(STEWARD));
    vm.startPrank(governance);
    STEWARD.setFundingConfig(_fundingConfig(0, MAX_FUNDING_AMOUNT));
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
    _depositInto(ROUNDING_UP_VAULT, COLLECTOR_FUNDS);
    _depositInto(OVER_BURNING_VAULT, COLLECTOR_FUNDS);
    _depositInto(SHORT_PAYING_VAULT, COLLECTOR_FUNDS);
    deal(address(GHO), address(PARTIAL_BURN_POOL), COLLECTOR_FUNDS);
    MockPoolAToken(address(PARTIAL_BURN_A_GHO)).mint(COLLECTOR, COLLECTOR_FUNDS);
    deal(address(GHO), address(OVER_BURNING_POOL), COLLECTOR_FUNDS);
    MockPoolAToken(address(OVER_BURNING_A_GHO)).mint(COLLECTOR, COLLECTOR_FUNDS);

    vm.warp(block.timestamp + 30 days);
  }

  // ========================================
  // FUNDING SOURCES
  // ========================================

  function test_fundSGho(uint256 amount) external {
    amount = bound(amount, 1, COLLECTOR_FUNDS);
    uint256 collectorBefore = GHO.balanceOf(COLLECTOR);

    _fundAndAssert(address(GHO), amount);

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
    _fundAndAssert(A_GHO, amount);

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
    _fundAndAssert(address(STATA_GHO), amount);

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
    _fundAndAssert(address(VAULT_GHO), amount);

    assertEq(sharesBefore - VAULT_GHO.balanceOf(COLLECTOR), expectedShares, 'collector shares');
  }

  /// @dev A vault may quote more shares than `withdraw` burns; the rest go back to the collector
  function test_fundSGhoFromVault_returnsUnusedShares() external {
    uint256 amount = 1 ether;
    uint256 sharesBefore = ROUNDING_UP_VAULT.balanceOf(COLLECTOR);
    uint256 sharesBurned = ROUNDING_UP_VAULT.previewWithdraw(amount) - 1;

    _fundAndAssert(address(ROUNDING_UP_VAULT), amount);

    assertEq(
      sharesBefore - ROUNDING_UP_VAULT.balanceOf(COLLECTOR),
      sharesBurned,
      'collector shares'
    );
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

    _fundAndAssert(address(GHO), amount);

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

    _fundAndAssert(A_GHO, amount);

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
    IERC20 aToken = PARTIAL_BURN_A_GHO;
    held = bound(held, 0, COLLECTOR_FUNDS);
    MockPoolAToken(address(aToken)).mint(address(STEWARD), held);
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

  /// @dev A funding reverts if the pool burns more aTokens than `amount`, even if the steward holds aTokens
  function test_revert_fundSGhoFromAToken_burnsMoreThanAmount(uint256 held) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    MockPoolAToken(address(OVER_BURNING_A_GHO)).mint(address(STEWARD), held);

    vm.expectRevert(IsGhoSteward.FundingSourceOverdrawn.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(address(OVER_BURNING_A_GHO), 1 ether);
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

    _fundAndAssert(address(STATA_GHO), amount);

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

    _fundAndAssert(address(VAULT_GHO), amount);

    assertEq(VAULT_GHO.balanceOf(address(STEWARD)), stewardSharesBefore, 'steward shares');
    assertEq(sharesBefore - VAULT_GHO.balanceOf(COLLECTOR), expectedShares, 'collector shares');
  }

  /// @dev Only the shares the vault did not burn go back to the collector, not the ones the steward held
  function test_fundSGhoFromVault_returnsUnusedShares_stewardHoldsShares(uint256 held) external {
    IERC4626 vault = ROUNDING_UP_VAULT;
    held = bound(held, 1, COLLECTOR_FUNDS);
    _depositInto(vault, held, address(STEWARD));
    uint256 amount = 1 ether;
    uint256 stewardSharesBefore = vault.balanceOf(address(STEWARD));
    uint256 sharesBefore = vault.balanceOf(COLLECTOR);
    uint256 sharesBurned = vault.previewWithdraw(amount) - 1;

    _fundAndAssert(address(vault), amount);

    assertEq(vault.balanceOf(address(STEWARD)), stewardSharesBefore, 'steward shares');
    assertEq(sharesBefore - vault.balanceOf(COLLECTOR), sharesBurned, 'collector shares');
  }

  /// @dev A funding reverts if the vault burns more shares than it quoted, even if the steward holds shares
  function test_revert_fundSGhoFromVault_burnsMoreThanQuoted(uint256 held) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _depositInto(OVER_BURNING_VAULT, held, address(STEWARD));

    vm.expectRevert(IsGhoSteward.FundingSourceOverdrawn.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromVault(address(OVER_BURNING_VAULT), 1 ether);
  }

  // ========================================
  // LIMITS
  // ========================================

  /// @dev A funding does not depend on how much GHO sGHO already holds
  function test_fund_sGhoHoldsMoreThanTotalAssets() external {
    deal(address(GHO), address(SGHO), SGHO.totalAssets() * 2);

    _fundAndAssert(address(GHO), 1 ether);
  }

  function test_revert_fund_notInRange() external {
    vm.prank(governance);
    STEWARD.setFundingConfig(_fundingConfig(1 ether, 2 ether));

    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether - 1);

    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGho(2 ether + 1);

    vm.prank(riskCouncil);
    STEWARD.fundSGho(2 ether);
  }

  function test_revert_fund_zeroAmount() external {
    vm.expectRevert(IsGhoSteward.InvalidAmount.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGho(0);
  }

  /// @dev A funding is allowed again exactly the minimum delay after the last one, from any source
  function test_revert_fund_debounce() external {
    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether);

    vm.warp(block.timestamp + 1 days - 1);
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(A_GHO, 1 ether);

    vm.warp(block.timestamp + 1);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromAToken(A_GHO, 1 ether);
    assertEq(STEWARD.getFundingLastUpdated(), block.timestamp, 'last funding');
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
    vm.expectRevert(IsGhoSteward.FundingNotReceived.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGhoFromVault(address(SHORT_PAYING_VAULT), 1 ether);
  }

  /// @dev A funding reverts if the collector transfer sends no GHO to sGHO
  function test_revert_fundSGho_notReceived(uint256 held) external {
    held = bound(held, 0, COLLECTOR_FUNDS);
    _sendToSteward(address(GHO), held);
    vm.mockCall(COLLECTOR, abi.encodeCall(ICollector.transfer, (GHO, address(SGHO), 1 ether)), '');

    vm.expectRevert(IsGhoSteward.FundingNotReceived.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether);
  }

  function test_revert_fund_stewardNotFundsAdmin() external {
    sGhoSteward steward = new sGhoSteward({
      admin: governance,
      guardian: guardian,
      riskCouncil: riskCouncil,
      sGho: address(SGHO),
      collector: COLLECTOR
    });
    bytes32 fundingManagerRole = steward.FUNDING_MANAGER_ROLE();
    vm.startPrank(governance);
    steward.setFundingConfig(_fundingConfig(0, MAX_FUNDING_AMOUNT));
    steward.grantRole(fundingManagerRole, riskCouncil);
    vm.stopPrank();

    vm.expectRevert(ICollector.OnlyFundsAdmin.selector);
    vm.prank(riskCouncil);
    steward.fundSGho(1 ether);
  }

  function test_revert_fund_paused() external {
    vm.prank(guardian);
    STEWARD.pause();

    vm.startPrank(riskCouncil);
    vm.expectRevert(Pausable.EnforcedPause.selector);
    STEWARD.fundSGho(1 ether);
    vm.expectRevert(Pausable.EnforcedPause.selector);
    STEWARD.fundSGhoFromAToken(A_GHO, 1 ether);
    vm.expectRevert(Pausable.EnforcedPause.selector);
    STEWARD.fundSGhoFromVault(address(STATA_GHO), 1 ether);
    vm.stopPrank();
  }

  // ========================================
  // FUNDING LIMITS
  // ========================================

  function test_setFundingConfig() external {
    IsGhoSteward.FundingConfig memory config = _fundingConfig(1 ether, 50_000 ether);
    vm.expectEmit(address(STEWARD));
    emit IsGhoSteward.FundingConfigUpdated(config);
    vm.prank(governance);
    STEWARD.setFundingConfig(config);

    assertEq(abi.encode(STEWARD.getFundingConfig()), abi.encode(config), 'funding config');
  }

  function test_setFundingConfig_keepsDelay() external {
    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether);
    vm.prank(governance);
    STEWARD.setFundingConfig(_fundingConfig(0, MAX_FUNDING_AMOUNT));

    assertEq(STEWARD.getFundingLastUpdated(), vm.getBlockTimestamp(), 'last funding');
    vm.expectRevert(ParamLimits.DebounceNotRespected.selector);
    vm.prank(riskCouncil);
    STEWARD.fundSGho(1 ether);
  }

  /// @dev A zero cap blocks every funding
  function test_setFundingConfig_zero() external {
    vm.prank(governance);
    STEWARD.setFundingConfig(_fundingConfig(0, 0));

    vm.startPrank(riskCouncil);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    STEWARD.fundSGho(1);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    STEWARD.fundSGhoFromAToken(A_GHO, 1);
    vm.expectRevert(ParamLimits.ValueNotInRange.selector);
    STEWARD.fundSGhoFromVault(address(STATA_GHO), 1);
    vm.stopPrank();
  }

  function test_revert_setFundingConfig_minAboveMax() external {
    vm.expectRevert(ParamLimits.InvalidLimits.selector);
    vm.prank(governance);
    STEWARD.setFundingConfig(_fundingConfig(2, 1));
  }

  function test_revert_setFundingConfig_notAdmin() external {
    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        riskCouncil,
        STEWARD.DEFAULT_ADMIN_ROLE()
      )
    );
    vm.prank(riskCouncil);
    STEWARD.setFundingConfig(_fundingConfig(0, 50_000 ether));
  }

  // ========================================
  // RESCUE
  // ========================================

  function test_emergencyTokenTransfer(uint256 held, uint256 amount) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    amount = bound(amount, 0, held);
    _sendToSteward(address(GHO), held);
    uint256 collectorBefore = GHO.balanceOf(COLLECTOR);
    uint256 sGhoBefore = GHO.balanceOf(address(SGHO));

    vm.expectEmit(address(STEWARD));
    emit IRescuableBase.ERC20Rescued(governance, address(GHO), user, amount);
    vm.prank(governance);
    STEWARD.emergencyTokenTransfer(address(GHO), user, amount);

    assertEq(GHO.balanceOf(user), amount, 'recipient GHO');
    assertEq(GHO.balanceOf(address(STEWARD)), held - amount, 'steward GHO');
    assertEq(GHO.balanceOf(COLLECTOR), collectorBefore, 'collector GHO');
    assertEq(GHO.balanceOf(address(SGHO)), sGhoBefore, 'sGHO GHO');
  }

  function test_emergencyTokenTransfer_vaultShares(uint256 held, uint256 amount) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(VAULT_GHO), held);
    uint256 stewardSharesBefore = VAULT_GHO.balanceOf(address(STEWARD));
    amount = bound(amount, 0, stewardSharesBefore);
    uint256 collectorBefore = VAULT_GHO.balanceOf(COLLECTOR);

    vm.expectEmit(address(STEWARD));
    emit IRescuableBase.ERC20Rescued(governance, address(VAULT_GHO), user, amount);
    vm.prank(governance);
    STEWARD.emergencyTokenTransfer(address(VAULT_GHO), user, amount);

    assertEq(VAULT_GHO.balanceOf(user), amount, 'recipient shares');
    assertEq(VAULT_GHO.balanceOf(address(STEWARD)), stewardSharesBefore - amount, 'steward shares');
    assertEq(VAULT_GHO.balanceOf(COLLECTOR), collectorBefore, 'collector shares');
  }

  /// @dev An amount above the balance transfers the balance
  function test_emergencyTokenTransfer_amountGreaterThanBalance(
    uint256 held,
    uint256 amount
  ) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    amount = bound(amount, held + 1, type(uint256).max);
    _sendToSteward(address(GHO), held);

    vm.expectEmit(address(STEWARD));
    emit IRescuableBase.ERC20Rescued(governance, address(GHO), user, held);
    vm.prank(governance);
    STEWARD.emergencyTokenTransfer(address(GHO), user, amount);

    assertEq(GHO.balanceOf(user), held, 'recipient GHO');
    assertEq(GHO.balanceOf(address(STEWARD)), 0, 'steward GHO');
  }

  /// @dev Shares the steward held before a funding are still there to rescue after it
  function test_emergencyTokenTransfer_afterFunding(uint256 held) external {
    held = bound(held, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(VAULT_GHO), held);
    uint256 stewardSharesBefore = VAULT_GHO.balanceOf(address(STEWARD));
    _fundAndAssert(address(VAULT_GHO), 1 ether);

    vm.prank(governance);
    STEWARD.emergencyTokenTransfer(address(VAULT_GHO), user, stewardSharesBefore);

    assertEq(VAULT_GHO.balanceOf(user), stewardSharesBefore, 'recipient shares');
    assertEq(VAULT_GHO.balanceOf(address(STEWARD)), 0, 'steward shares');
  }

  function test_revert_emergencyTokenTransfer_notAdmin(address caller) external {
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
    STEWARD.emergencyTokenTransfer(address(GHO), user, 1 ether);
  }

  /// @dev The manager roles do not allow a rescue
  function test_revert_emergencyTokenTransfer_riskCouncil() external {
    _sendToSteward(address(GHO), 1 ether);

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        riskCouncil,
        STEWARD.DEFAULT_ADMIN_ROLE()
      )
    );
    vm.prank(riskCouncil);
    STEWARD.emergencyTokenTransfer(address(GHO), user, 1 ether);
  }

  function test_maxRescue(uint256 heldGho, uint256 heldShares) external {
    assertEq(STEWARD.maxRescue(address(GHO)), 0, 'max GHO, empty');

    heldGho = bound(heldGho, 1, COLLECTOR_FUNDS);
    heldShares = bound(heldShares, 1, COLLECTOR_FUNDS);
    _sendToSteward(address(GHO), heldGho);
    _sendToSteward(address(VAULT_GHO), heldShares);

    assertEq(STEWARD.maxRescue(address(GHO)), heldGho, 'max GHO');
    assertEq(
      STEWARD.maxRescue(address(VAULT_GHO)),
      VAULT_GHO.balanceOf(address(STEWARD)),
      'max shares'
    );
  }

  function test_emergencyEtherTransfer(uint256 held, uint256 amount) external {
    held = bound(held, 1, 1_000 ether);
    amount = bound(amount, 0, held);
    vm.deal(address(STEWARD), held);

    vm.expectEmit(address(STEWARD));
    emit IRescuableBase.NativeTokensRescued(governance, user, amount);
    vm.prank(governance);
    STEWARD.emergencyEtherTransfer(user, amount);

    assertEq(user.balance, amount, 'recipient native');
    assertEq(address(STEWARD).balance, held - amount, 'steward native');
  }

  function test_revert_emergencyEtherTransfer_notAdmin(address caller) external {
    vm.assume(caller != governance);
    vm.deal(address(STEWARD), 1 ether);

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        caller,
        STEWARD.DEFAULT_ADMIN_ROLE()
      )
    );
    vm.prank(caller);
    STEWARD.emergencyEtherTransfer(user, 1 ether);
  }

  // ========================================
  // HELPERS
  // ========================================

  function _fundingConfig(
    uint128 minAmount,
    uint128 maxAmount
  ) internal pure returns (IsGhoSteward.FundingConfig memory) {
    return
      IsGhoSteward.FundingConfig({minDelay: 1 days, minAmount: minAmount, maxAmount: maxAmount});
  }

  /// @dev Funds `amount` from `source` and checks sGHO received exactly that, the steward's
  /// balances did not move, and the funding is recorded
  function _fundAndAssert(address source, uint256 amount) internal {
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
    assertEq(STEWARD.getFundingLastUpdated(), block.timestamp, 'last funding');
    assertEq(STEWARD.getSupplyCapLastUpdated(), 0, 'last supply cap update');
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
