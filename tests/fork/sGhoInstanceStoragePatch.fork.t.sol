// SPDX-License-Identifier: agpl-3
pragma solidity ^0.8.19;

import {Test} from 'forge-std/Test.sol';
import {SafeCast} from 'openzeppelin-contracts/contracts/utils/math/SafeCast.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {ProxyAdmin} from 'openzeppelin-contracts/contracts/proxy/transparent/ProxyAdmin.sol';
import {ITransparentUpgradeableProxy} from 'openzeppelin-contracts/contracts/proxy/transparent/TransparentUpgradeableProxy.sol';
import {TransparentUpgradeableProxy} from 'openzeppelin-contracts/contracts/proxy/transparent/TransparentUpgradeableProxy.sol';
import {Initializable} from 'openzeppelin-contracts-upgradeable/contracts/proxy/utils/Initializable.sol';
import {ERC4626Upgradeable} from 'openzeppelin-contracts-upgradeable/contracts/token/ERC20/extensions/ERC4626Upgradeable.sol';
import {IsGho} from 'src/contracts/sgho/interfaces/IsGho.sol';
import {sGho} from 'src/contracts/sgho/sGho.sol';
import {sGhoInstance} from 'src/contracts/sgho/instances/sGhoInstance.sol';
import {sGhoInstanceStoragePatch} from 'src/contracts/sgho/instances/sGhoInstanceStoragePatch.sol';
import {SGhoYieldMath} from 'tests/helpers/SGhoYieldMath.sol';

/// @dev Rate setter of the pre-upgrade implementation, removed from the current interface
interface IsGhoLegacy {
  function setTargetRate(uint16 newRate) external;
}

/// @dev Forks Ethereum mainnet and verifies the storage-layout migration of the live sGHO instance.
contract sGhoInstanceStoragePatchForkTest is Test {
  using SafeCast for uint256;

  address internal constant PROXY = 0xE1753F2e00940cC31213dd92013cF019DFE4ca1d;
  address internal constant PROXY_ADMIN = 0xc15700631020Eba02317964550365B95a9a28aDb;
  address internal constant OWNER = 0x5300A1a15135EA4dc7aD5a167152C01EFc9b192A; // owns PROXY_ADMIN, is DEFAULT_ADMIN
  address internal constant HOLDER = 0x1eb3bef5C90B848ce1f848B1f31Dac068Fa54e9B; // active position

  bytes32 internal constant STORAGE_LOCATION =
    0x52190d4bcaca04cac5a7c2ae78ea3854d285be3b91819fb1b3ed9862d9a9a400;

  uint256 internal constant FORK_BLOCK = 25430761;

  sGho internal sgho = sGho(PROXY);
  bool internal forked;

  function setUp() external {
    string memory rpc = vm.envOr('RPC_MAINNET', string(''));
    if (bytes(rpc).length == 0) return;
    vm.createSelectFork(rpc, FORK_BLOCK);
    forked = true;
  }

  modifier onlyForked() {
    vm.skip(!forked);
    _;
  }

  /// @dev Re-sets the same rate, only to checkpoint the yield index before the layout changes.
  function _checkpoint() internal {
    vm.startPrank(OWNER);
    // OWNER is DEFAULT_ADMIN; grant itself YIELD_MANAGER so it can checkpoint the index
    sgho.grantRole(sgho.YIELD_MANAGER_ROLE(), OWNER);
    IsGhoLegacy(PROXY).setTargetRate(sgho.targetRate());
    vm.stopPrank();
  }

  /// @dev Swaps the implementation for the storage patch (atomic with its `initialize`).
  function _patch(uint256 yieldIndex, uint256 lastUpdate) internal {
    address newImpl = address(new sGhoInstanceStoragePatch());
    vm.prank(OWNER);
    ProxyAdmin(PROXY_ADMIN).upgradeAndCall(
      ITransparentUpgradeableProxy(PROXY),
      newImpl,
      abi.encodeCall(
        sGhoInstanceStoragePatch.initialize,
        (yieldIndex.toUint120(), lastUpdate.toUint40())
      )
    );
  }

  /// @dev Swaps the patch for the canonical implementation, without any initializer call.
  function _finalize() internal {
    address newImpl = address(new sGhoInstance());
    vm.prank(OWNER);
    ProxyAdmin(PROXY_ADMIN).upgradeAndCall(ITransparentUpgradeableProxy(PROXY), newImpl, '');
  }

  /// @dev Checkpoints the index, applies the storage patch with that checkpoint, then swaps to the
  /// canonical implementation.
  function _upgrade() internal {
    _checkpoint();
    _patch(sgho.yieldIndex(), sgho.lastUpdate());
    _finalize();
  }

  function test_fork_upgrade_preservesStorageValues() external onlyForked {
    // Checkpoint first so the stored values reflect accrual up to now and are written to storage
    _checkpoint();

    uint256 yieldIndexBefore = sgho.yieldIndex();
    uint256 lastUpdateBefore = sgho.lastUpdate();
    uint16 targetRateBefore = sgho.targetRate();
    uint256 supplyCapBefore = sgho.supplyCap(); // asset terms in the old layout

    _patch(yieldIndexBefore, lastUpdateBefore);

    // Every affected field survives the upgrade unchanged (supplyCap is converted to whole units)
    assertEq(sgho.yieldIndex(), yieldIndexBefore, 'yieldIndex changed');
    assertEq(sgho.lastUpdate(), lastUpdateBefore, 'lastUpdate changed');
    assertEq(sgho.targetRate(), targetRateBefore, 'targetRate changed');
    assertEq(sgho.supplyCap(), supplyCapBefore / 10 ** sgho.decimals(), 'supplyCap not converted');
  }

  function test_fork_upgrade_preservesPosition() external onlyForked {
    uint256 sharesBefore = sgho.balanceOf(HOLDER);
    assertGt(sharesBefore, 0, 'holder should have an active position');
    uint256 assetsBefore = sgho.convertToAssets(sharesBefore);
    uint256 totalSupplyBefore = sgho.totalSupply();
    uint16 rateBefore = sgho.targetRate();
    uint256 supplyCapBefore = sgho.supplyCap(); // asset terms in the old layout

    _upgrade();

    // The holder's position is consistent across the upgrade
    assertEq(sgho.balanceOf(HOLDER), sharesBefore, 'shares changed');
    assertEq(sgho.convertToAssets(sharesBefore), assetsBefore, 'asset value changed');
    assertEq(sgho.totalSupply(), totalSupplyBefore, 'totalSupply changed');

    // Migrated fields are correct in the new layout
    assertEq(sgho.targetRate(), rateBefore, 'targetRate not preserved');
    assertEq(
      sgho.supplyCap(),
      supplyCapBefore / 10 ** sgho.decimals(),
      'supplyCap not converted to whole units'
    );

    // The repacked fields use the low 216 bits of slot 0 (uint120 + uint40 + uint16 + uint40); the
    // high bits hold `pendingRateEffectiveAt` and must start clear of any leftover from the old layout
    assertEq(
      uint256(vm.load(PROXY, STORAGE_LOCATION)) >> 216,
      0,
      'unused bits of slot 0 not cleared'
    );

    // The orphaned second slot of the old layout is wiped
    bytes32 slot1 = bytes32(uint256(STORAGE_LOCATION) + 1);
    assertEq(vm.load(PROXY, slot1), bytes32(0), 'old slot 1 not cleared');
  }

  function test_fork_upgrade_preservesDepositLimit() external onlyForked {
    // The old layout compares an asset-terms cap with totalAssets; the new one scales a whole-GHO cap
    uint256 maxDepositBefore = sgho.maxDeposit(address(0));
    assertGt(maxDepositBefore, 0, 'vault should accept deposits');

    _upgrade();

    // Converting to whole GHO can only round the limit down, by less than 1 GHO
    uint256 maxDepositAfter = sgho.maxDeposit(address(0));
    assertLe(maxDepositAfter, maxDepositBefore, 'deposit limit increased');
    assertLt(
      maxDepositBefore - maxDepositAfter,
      10 ** sgho.decimals(),
      'deposit limit lost more than rounding'
    );

    // The limit is enforced: one wei over reverts, the limit itself goes through
    address user = makeAddr('capUser');
    deal(sgho.asset(), user, maxDepositAfter + 1);
    vm.startPrank(user);
    IERC20(sgho.asset()).approve(address(sgho), maxDepositAfter + 1);
    vm.expectRevert(
      abi.encodeWithSelector(
        ERC4626Upgradeable.ERC4626ExceededMaxDeposit.selector,
        user,
        maxDepositAfter + 1,
        maxDepositAfter
      )
    );
    sgho.deposit(maxDepositAfter + 1, user);
    sgho.deposit(maxDepositAfter, user);
    vm.stopPrank();
  }

  function test_fork_patch_emitsYieldUpdated() external onlyForked {
    _checkpoint();

    uint256 yieldIndexBefore = sgho.yieldIndex();
    uint256 lastUpdateBefore = sgho.lastUpdate();
    uint16 targetRateBefore = sgho.targetRate();
    assertEq(lastUpdateBefore, block.timestamp, 'lastUpdate');

    address newImpl = address(new sGhoInstanceStoragePatch());
    vm.expectEmit(PROXY);
    emit IsGho.YieldUpdated(yieldIndexBefore, targetRateBefore, lastUpdateBefore);
    vm.prank(OWNER);
    ProxyAdmin(PROXY_ADMIN).upgradeAndCall(
      ITransparentUpgradeableProxy(PROXY),
      newImpl,
      abi.encodeCall(
        sGhoInstanceStoragePatch.initialize,
        (yieldIndexBefore.toUint120(), lastUpdateBefore.toUint40())
      )
    );
  }

  /// @dev A checkpoint read before the upgrade is written as is, and the index compounds from it
  function test_fork_patch_pastCheckpoint() external onlyForked {
    _assertPastCheckpoint(0);
    _assertPastCheckpoint(1 hours);
    _assertPastCheckpoint(6 days);
    _assertPastCheckpoint(30 days);
  }

  function test_fork_patch_revertsIfLastUpdateInFuture() external onlyForked {
    uint256 yieldIndex = sgho.yieldIndex();

    _expectPatchRevert(yieldIndex, block.timestamp + 1, IsGho.InvalidLastUpdate.selector);
    _expectPatchRevert(yieldIndex, 0, IsGho.InvalidLastUpdate.selector);
  }

  /// @dev The previous index accrues linearly since its checkpoint, and the new index cannot start below it
  function test_fork_patch_revertsIfBelowAccruedYieldIndex() external onlyForked {
    vm.warp(block.timestamp + 6 days);
    uint256 accruedIndex = sgho.convertToAssets(1e27);

    _expectPatchRevert(
      accruedIndex - 1,
      block.timestamp,
      sGhoInstanceStoragePatch.YieldIndexDecreased.selector
    );
    _patch(accruedIndex, block.timestamp);
    assertEq(sgho.convertToAssets(1e27), accruedIndex, 'index');
  }

  function test_fork_patch_revertsIfYieldIndexDecreased() external onlyForked {
    _checkpoint();
    uint256 yieldIndex = sgho.yieldIndex();

    _expectPatchRevert(
      yieldIndex - 1,
      block.timestamp,
      sGhoInstanceStoragePatch.YieldIndexDecreased.selector
    );
    _patch(yieldIndex, block.timestamp);
    assertEq(sgho.yieldIndex(), yieldIndex, 'yieldIndex');
  }

  /// @dev A new instance initialized with the same checkpoint and rate schedule has the same index
  function test_fork_patch_alignsWithNewInstance() external onlyForked {
    uint256 yieldIndex = sgho.yieldIndex();
    uint256 lastUpdate = sgho.lastUpdate();
    uint16 rate = sgho.targetRate();
    vm.warp(block.timestamp + 5 days);

    _patch(yieldIndex, lastUpdate);
    _finalize();
    sGhoInstance newInstance = sGhoInstance(
      address(
        new TransparentUpgradeableProxy(
          address(new sGhoInstance()),
          address(this),
          abi.encodeCall(
            sGhoInstance.initialize,
            (sgho.asset(), 0, address(this), yieldIndex.toUint120(), lastUpdate.toUint40(), rate)
          )
        )
      )
    );

    uint40 effectiveAt = (block.timestamp + 2 days).toUint40();
    vm.startPrank(OWNER);
    sgho.grantRole(sgho.YIELD_MANAGER_ROLE(), OWNER);
    sgho.setTargetRate(440, effectiveAt);
    vm.stopPrank();
    vm.warp(block.timestamp + 1 hours);
    newInstance.grantRole(newInstance.YIELD_MANAGER_ROLE(), address(this));
    newInstance.setTargetRate(440, effectiveAt);

    uint256 ray = 1e27;
    assertEq(
      newInstance.convertToAssets(ray),
      sgho.convertToAssets(ray),
      'index before effectiveAt'
    );
    vm.warp(effectiveAt + 1 days);
    assertEq(
      newInstance.convertToAssets(ray),
      sgho.convertToAssets(ray),
      'index after effectiveAt'
    );
    vm.warp(effectiveAt + 365 days);
    assertEq(newInstance.convertToAssets(ray), sgho.convertToAssets(ray), 'index after a year');
  }

  function test_fork_upgrade_initializeLocked() external onlyForked {
    address gho = sgho.asset();

    assertEq(_initializedVersion(PROXY), 1, 'version before upgrade');
    _upgrade();
    assertEq(_initializedVersion(PROXY), 2, 'version after upgrade');

    // The patch consumed SGHO_REVISION, so the initializer is not callable again
    vm.expectRevert(Initializable.InvalidInitialization.selector);
    sGhoInstance(PROXY).initialize({
      gho: gho,
      initialSupplyCap: 0,
      owner: address(this),
      initialYieldIndex: uint120(1e27),
      initialLastUpdate: block.timestamp.toUint40(),
      initialTargetRate: 0
    });
  }

  function test_fork_postUpgrade_existingUserAccrues() external onlyForked {
    _upgrade();

    uint256 ray = 1e27;
    uint16 rate = sgho.targetRate();
    uint256 shares = sgho.balanceOf(HOLDER);

    uint256 indexBefore = sgho.convertToAssets(ray);
    uint256 assetsBefore = sgho.convertToAssets(shares);

    vm.warp(block.timestamp + 365 days);

    // The index compounds at `rate` from its checkpointed value
    uint256 indexAfter = SGhoYieldMath.accrue(indexBefore, rate, 365 days);
    assertEq(sgho.convertToAssets(ray), indexAfter, 'index not compounded');

    // The existing holder's position grows by the same factor, up to share rounding
    assertApproxEqAbs(
      sgho.convertToAssets(shares),
      (assetsBefore * indexAfter) / indexBefore,
      2,
      'existing user accrual mismatch'
    );
  }

  function test_fork_postUpgrade_newUserAccrues() external onlyForked {
    _upgrade();

    address newUser = makeAddr('newUser');
    uint256 depositAmount = 10_000e18;
    deal(sgho.asset(), newUser, depositAmount);

    vm.startPrank(newUser);
    IERC20(sgho.asset()).approve(address(sgho), depositAmount);
    uint256 shares = sgho.deposit(depositAmount, newUser);
    vm.stopPrank();

    uint16 rate = sgho.targetRate();
    uint256 assetsBefore = sgho.convertToAssets(shares);

    vm.warp(block.timestamp + 365 days);

    // A position opened after the upgrade grows by one year of `rate`, up to share rounding
    assertApproxEqAbs(
      sgho.convertToAssets(shares),
      (assetsBefore * SGhoYieldMath.accrue(SGhoYieldMath.RAY, rate, 365 days)) / SGhoYieldMath.RAY,
      2,
      'new user accrual mismatch'
    );
  }

  function test_fork_upgrade_holderCanRedeem() external onlyForked {
    _upgrade();

    uint256 shares = sgho.balanceOf(HOLDER) / 10;
    assertLe(shares, sgho.maxRedeem(HOLDER), 'insufficient redeemable liquidity');

    uint256 ghoBefore = IERC20(sgho.asset()).balanceOf(HOLDER);
    uint256 expected = sgho.previewRedeem(shares);

    vm.prank(HOLDER);
    uint256 assets = sgho.redeem(shares, HOLDER, HOLDER);

    assertEq(assets, expected, 'redeem returned unexpected assets');
    assertEq(IERC20(sgho.asset()).balanceOf(HOLDER), ghoBefore + assets, 'GHO not received');
  }

  /// @dev Patches with the checkpoint stored `elapsed` seconds before the upgrade, then checks it
  function _assertPastCheckpoint(uint256 elapsed) internal {
    uint256 snapshot = vm.snapshotState();
    uint256 yieldIndex = sgho.yieldIndex();
    uint256 lastUpdate = sgho.lastUpdate();
    uint16 rate = sgho.targetRate();
    vm.warp(block.timestamp + elapsed);
    uint256 previousIndex = sgho.convertToAssets(1e27);

    _patch(yieldIndex, lastUpdate);

    assertEq(sgho.yieldIndex(), yieldIndex, 'yieldIndex');
    assertEq(sgho.lastUpdate(), lastUpdate, 'lastUpdate');
    assertEq(sgho.targetRate(), rate, 'targetRate');
    uint256 index = SGhoYieldMath.accrue(yieldIndex, rate, block.timestamp - lastUpdate);
    assertEq(sgho.convertToAssets(1e27), index, 'index not compounded from the checkpoint');
    assertGe(index, previousIndex, 'index decreased');
    vm.revertToState(snapshot);
  }

  function _expectPatchRevert(uint256 yieldIndex, uint256 lastUpdate, bytes4 selector) internal {
    address newImpl = address(new sGhoInstanceStoragePatch());
    vm.prank(OWNER);
    vm.expectRevert(selector);
    ProxyAdmin(PROXY_ADMIN).upgradeAndCall(
      ITransparentUpgradeableProxy(PROXY),
      newImpl,
      abi.encodeCall(
        sGhoInstanceStoragePatch.initialize,
        (yieldIndex.toUint120(), lastUpdate.toUint40())
      )
    );
  }

  /// @dev Reads OpenZeppelin's initialized version from its ERC-7201 `Initializable` slot
  function _initializedVersion(address proxy) internal view returns (uint64) {
    bytes32 slot = keccak256(
      abi.encode(uint256(keccak256('openzeppelin.storage.Initializable')) - 1)
    ) & ~bytes32(uint256(0xff));
    // `_initialized` is the low 64 bits of the slot, the truncation is intentional
    return uint64(uint256(vm.load(proxy, slot)));
  }
}
