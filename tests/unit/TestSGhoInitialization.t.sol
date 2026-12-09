// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import './TestSGhoBase.t.sol';

contract TestSGhoInitialization is TestSGhoBase {
  using SafeCast for uint256;

  function test_constructor() external view {
    assertEq(sgho.GHO(), address(gho), 'GHO address mismatch');
    assertEq(sgho.DOMAIN_SEPARATOR(), DOMAIN_SEPARATOR_sGho, 'Domain separator mismatch');
  }

  function test_metadata() external view {
    assertEq(sgho.name(), 'sGho', 'Name mismatch');
    assertEq(sgho.symbol(), 'sGho', 'Symbol mismatch');
    assertEq(sgho.decimals(), 18, 'Decimals mismatch');
  }

  function test_storageSlot_verification() external pure {
    // Calculate the expected storage slot value
    // keccak256(abi.encode(uint256(keccak256("gho.storage.sGho")) - 1)) & ~bytes32(uint256(0xff))

    // Step 1: Calculate keccak256("gho.storage.sGho")
    bytes32 firstHash = keccak256(abi.encodePacked('gho.storage.sGho'));

    // Step 2: Convert to uint256 and subtract 1
    uint256 firstHashUint = uint256(firstHash);
    uint256 subtractedValue = firstHashUint - 1;

    // Step 3: Encode as uint256
    bytes memory encoded = abi.encode(subtractedValue);

    // Step 4: Calculate keccak256 of the encoded value
    bytes32 secondHash = keccak256(encoded);

    // Step 5: Apply the mask: & ~bytes32(uint256(0xff))
    bytes32 mask = ~bytes32(uint256(0xff));
    bytes32 expectedStorageSlot = secondHash & mask;

    // The expected value should be: 0x52190d4bcaca04cac5a7c2ae78ea3854d285be3b91819fb1b3ed9862d9a9a400
    bytes32 expectedValue = 0x52190d4bcaca04cac5a7c2ae78ea3854d285be3b91819fb1b3ed9862d9a9a400;

    assertEq(expectedStorageSlot, expectedValue, 'Storage slot calculation is incorrect');

    // Note: We can't directly access the private constant sGhoStorageLocation from the contract
    // but we can verify that our calculation matches the expected value
    // The storage slot calculation remains the same even though the storage layout has changed
  }

  function test_4626_initialState() external view {
    assertEq(sgho.asset(), address(gho), 'Asset mismatch');
    assertEq(sgho.totalAssets(), 0, 'Initial totalAssets mismatch');
    assertEq(sgho.totalSupply(), 0, 'Initial totalSupply mismatch');
    assertEq(sgho.decimals(), gho.decimals(), 'Decimals mismatch'); // Inherits ERC20 decimals
  }

  function test_initialization() external {
    // Deploy a new sGho instance
    sGho newSgho = _deploySGho();

    // Should work after initialization
    assertEq(newSgho.totalAssets(), 0, 'Should be initialized');
  }

  function test_initializedVersion() external view {
    assertEq(_initializedVersion(address(sgho)), 2, 'initialized version');
  }

  function test_revert_initialize_twice() external {
    sGho newSgho = _deploySGho();

    // Should revert on second initialization via proxy
    vm.expectRevert();
    sGhoInstance(address(newSgho)).initialize({
      gho: address(gho),
      initialSupplyCap: SUPPLY_CAP_UNITS,
      owner: address(this),
      initialYieldIndex: RAY.toUint120(),
      initialLastUpdate: block.timestamp.toUint40(),
      initialTargetRate: 0
    });
  }

  function test_initialize_emitsYieldUpdated() external {
    vm.warp(block.timestamp + 1 days);
    uint120 initialYieldIndex = (RAY + 1e25).toUint120();
    uint40 initialLastUpdate = (block.timestamp - 1 days).toUint40();

    vm.recordLogs();
    sGho newSgho = _deploySGho(initialYieldIndex, initialLastUpdate, 1000);

    Vm.Log[] memory logs = _yieldLogs(address(newSgho));
    assertEq(logs.length, 1, 'Unexpected number of events');
    _assertLog(
      logs[0],
      IsGho.YieldUpdated.selector,
      abi.encode(initialYieldIndex, 1000, initialLastUpdate)
    );
  }

  /// @dev Cold start: initializing with a live deployment's checkpoint puts the new vault in
  /// sync from the very first block.
  function test_initialize_coldStartMatchesSourceChain() external {
    // `sgho` from setUp is the live source: 10% annual rate running for 100 days
    vm.warp(block.timestamp + 100 days);

    sGho newSgho = _deploySGho(
      sgho.yieldIndex().toUint120(),
      sgho.lastUpdate().toUint40(),
      sgho.targetRate()
    );

    assertEq(newSgho.yieldIndex(), sgho.yieldIndex(), 'Checkpoint index diverged');
    assertEq(newSgho.lastUpdate(), sgho.lastUpdate(), 'Checkpoint timestamp diverged');
    assertEq(newSgho.targetRate(), sgho.targetRate(), 'Rate diverged');
    assertEq(newSgho.convertToAssets(RAY), sgho.convertToAssets(RAY), 'Live index diverged');

    vm.warp(block.timestamp + 365 days);
    assertEq(
      newSgho.convertToAssets(RAY),
      sgho.convertToAssets(RAY),
      'Live index diverged over time'
    );
  }

  function test_revert_initialize_timestampInFuture() external {
    address impl = address(new sGhoInstance());
    vm.expectRevert(IsGho.InvalidLastUpdate.selector);
    new TransparentUpgradeableProxy(
      impl,
      Admin,
      abi.encodeCall(
        sGhoInstance.initialize,
        (
          address(gho),
          SUPPLY_CAP_UNITS,
          address(this),
          RAY.toUint120(),
          (block.timestamp + 1).toUint40(),
          uint16(0)
        )
      )
    );
  }

  function test_revert_initialize_timestampZero() external {
    address impl = address(new sGhoInstance());
    vm.expectRevert(IsGho.InvalidLastUpdate.selector);
    new TransparentUpgradeableProxy(
      impl,
      Admin,
      abi.encodeCall(
        sGhoInstance.initialize,
        (address(gho), SUPPLY_CAP_UNITS, address(this), RAY.toUint120(), uint40(0), uint16(0))
      )
    );
  }

  function test_revert_initialize_indexBelowRay() external {
    address impl = address(new sGhoInstance());
    vm.expectRevert(IsGho.YieldIndexTooLow.selector);
    new TransparentUpgradeableProxy(
      impl,
      Admin,
      abi.encodeCall(
        sGhoInstance.initialize,
        (
          address(gho),
          SUPPLY_CAP_UNITS,
          address(this),
          (RAY - 1).toUint120(),
          block.timestamp.toUint40(),
          uint16(0)
        )
      )
    );
  }

  function test_revert_initialize_maxRateExceeded() external {
    address impl = address(new sGhoInstance());
    vm.expectRevert(IsGho.MaxRateExceeded.selector);
    new TransparentUpgradeableProxy(
      impl,
      Admin,
      abi.encodeCall(
        sGhoInstance.initialize,
        (
          address(gho),
          SUPPLY_CAP_UNITS,
          address(this),
          RAY.toUint120(),
          block.timestamp.toUint40(),
          uint16(MAX_SAFE_RATE + 1)
        )
      )
    );
  }

  function test_initialize_maxSafeRate() external {
    sGho newSgho = _deploySGho(RAY.toUint120(), block.timestamp.toUint40(), MAX_SAFE_RATE);

    assertEq(newSgho.targetRate(), MAX_SAFE_RATE, 'Target rate should be the max rate');
    assertEq(newSgho.yieldIndex(), RAY, 'Yield index mismatch');
    assertEq(newSgho.lastUpdate(), block.timestamp, 'Last update mismatch');
  }

  function test_getter_RATE_CANCELLER_ROLE() external view {
    assertEq(sgho.RATE_CANCELLER_ROLE(), keccak256('RATE_CANCELLER_ROLE'), 'Role id mismatch');
  }

  function test_revision() external view {
    assertEq(sGhoInstance(address(sgho)).SGHO_REVISION(), 2, 'Revision mismatch');
  }

  // ========================================
  // GETTER FUNCTIONS & STATE ACCESS TESTS
  // ========================================

  function test_getter_GHO() external view {
    assertEq(sgho.GHO(), address(gho), 'GHO address getter should return correct address');
  }

  function test_getter_name() external view {
    assertEq(sgho.name(), 'sGho', 'Name should be sGho');
  }

  function test_getter_symbol() external view {
    assertEq(sgho.symbol(), 'sGho', 'Symbol should be sGho');
  }

  function test_getter_decimals() external view {
    assertEq(sgho.decimals(), 18, 'Decimals should be 18');
  }

  function test_getter_asset() external view {
    assertEq(sgho.asset(), address(gho), 'Asset should return GHO address');
  }

  function test_getter_targetRate() external view {
    assertEq(sgho.targetRate(), 1000, 'Target rate should be 10% (1000 bps)');
  }

  function test_getter_MAX_SAFE_RATE() external view {
    assertEq(sgho.MAX_SAFE_RATE(), 5000, 'Max target rate should match constant');
  }

  function test_getter_supplyCap() external view {
    assertEq(sgho.supplyCap(), SUPPLY_CAP_UNITS, 'Supply cap should match constant');
  }

  function test_getter_yieldIndex() external view {
    assertEq(sgho.yieldIndex(), 1e27, 'Initial yield index should be RAY (1e27)');
  }

  function test_getter_lastUpdate() external view {
    assertEq(sgho.lastUpdate(), block.timestamp, 'Last update should be current timestamp');
  }

  function test_getter_pendingTargetRate() external view {
    (uint16 pendingRate, uint40 pendingEffectiveAt) = sgho.pendingTargetRate();
    assertEq(pendingRate, 0, 'Initial pending rate should be 0');
    assertEq(pendingEffectiveAt, 0, 'Initial pending effective timestamp should be 0');
  }

  function test_getter_PAUSE_GUARDIAN_ROLE() external view {
    assertEq(
      sgho.PAUSE_GUARDIAN_ROLE(),
      keccak256('PAUSE_GUARDIAN_ROLE'),
      'PAUSE_GUARDIAN_ROLE should match hash'
    );
  }

  function test_getter_TOKEN_RESCUER_ROLE() external view {
    assertEq(
      sgho.TOKEN_RESCUER_ROLE(),
      keccak256('TOKEN_RESCUER_ROLE'),
      'TOKEN_RESCUER_ROLE should match hash'
    );
  }

  function test_getter_YIELD_MANAGER_ROLE() external view {
    assertEq(
      sgho.YIELD_MANAGER_ROLE(),
      keccak256('YIELD_MANAGER_ROLE'),
      'YIELD_MANAGER_ROLE should match hash'
    );
  }

  function test_getter_DOMAIN_SEPARATOR() external view {
    assertEq(
      sgho.DOMAIN_SEPARATOR(),
      DOMAIN_SEPARATOR_sGho,
      'Domain separator should match calculated value'
    );
  }

  function test_getter_totalSupply() external view {
    assertEq(sgho.totalSupply(), 0, 'Initial total supply should be 0');
  }

  function test_getter_balanceOf() external {
    vm.startPrank(user1);
    uint256 depositAmount = 100 ether;
    sgho.deposit(depositAmount, user1);
    assertEq(sgho.balanceOf(user1), depositAmount, 'Balance should match deposited amount');
    assertEq(sgho.balanceOf(user2), 0, 'User2 balance should be 0');
    vm.stopPrank();
  }

  function test_getter_totalAssets() external view {
    assertEq(sgho.totalAssets(), 0, 'Initial total assets should be 0');
  }

  function test_revert_initialize_zeroGho() external {
    _assertInitializeReverts(address(0), address(this));
  }

  function test_revert_initialize_zeroOwner() external {
    _assertInitializeReverts(address(gho), address(0));
  }

  function test_revert_initialize_decimalsBelowVault() external {
    _assertInitializeRevertsWithInvalidDecimals(17);
  }

  function test_revert_initialize_decimalsAboveVault() external {
    _assertInitializeRevertsWithInvalidDecimals(19);
  }

  function test_revert_initialize_ghoWithoutCode() external {
    address impl = address(new sGhoInstance());
    vm.expectRevert(Errors.FailedCall.selector);
    new TransparentUpgradeableProxy(
      impl,
      address(this),
      abi.encodeCall(
        sGhoInstance.initialize,
        (
          makeAddr('ghoWithoutCode'),
          SUPPLY_CAP_UNITS,
          address(this),
          RAY.toUint120(),
          block.timestamp.toUint40(),
          uint16(0)
        )
      )
    );
  }

  function _assertInitializeRevertsWithInvalidDecimals(uint8 tokenDecimals) internal {
    address token = address(new TestnetERC20('Token', 'TKN', tokenDecimals, address(this)));
    address impl = address(new sGhoInstance());
    vm.expectRevert(IsGho.InvalidDecimals.selector);
    new TransparentUpgradeableProxy(
      impl,
      address(this),
      abi.encodeCall(
        sGhoInstance.initialize,
        (
          token,
          SUPPLY_CAP_UNITS,
          address(this),
          RAY.toUint120(),
          block.timestamp.toUint40(),
          uint16(0)
        )
      )
    );
  }

  function _assertInitializeReverts(address ghoToken, address owner) internal {
    address impl = address(new sGhoInstance());
    vm.expectRevert(IsGho.ZeroAddressNotAllowed.selector);
    new TransparentUpgradeableProxy(
      impl,
      address(this),
      abi.encodeCall(
        sGhoInstance.initialize,
        (ghoToken, SUPPLY_CAP_UNITS, owner, RAY.toUint120(), block.timestamp.toUint40(), uint16(0))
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
