// SPDX-License-Identifier: agpl-3

pragma solidity ^0.8.19;

import {stdStorage, StdStorage} from 'forge-std/Test.sol';
import {Vm} from 'forge-std/Vm.sol';
import {TestnetProcedures, TestnetERC20} from 'lib/aave-v3-origin/tests/utils/TestnetProcedures.sol';
import {IAccessControl} from 'openzeppelin-contracts/contracts/access/IAccessControl.sol';
import {AccessControlUpgradeable} from 'openzeppelin-contracts-upgradeable/contracts/access/AccessControlUpgradeable.sol';
import {ECDSA} from 'openzeppelin-contracts/contracts/utils/cryptography/ECDSA.sol';
import {ERC20PermitUpgradeable} from 'openzeppelin-contracts-upgradeable/contracts/token/ERC20/extensions/ERC20PermitUpgradeable.sol';
import {ERC4626} from 'openzeppelin-contracts/contracts/token/ERC20/extensions/ERC4626.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {IERC20Errors} from 'openzeppelin-contracts/contracts/interfaces/draft-IERC6093.sol';
import {IERC20Metadata as IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Metadata.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {SafeCast} from 'openzeppelin-contracts/contracts/utils/math/SafeCast.sol';
import {Errors} from 'openzeppelin-contracts/contracts/utils/Errors.sol';
import {TransparentUpgradeableProxy} from 'openzeppelin-contracts/contracts/proxy/transparent/TransparentUpgradeableProxy.sol';
import {PausableUpgradeable} from 'openzeppelin-contracts-upgradeable/contracts/utils/PausableUpgradeable.sol';

import {IsGho} from '../../src/contracts/sgho/interfaces/IsGho.sol';
import {sGho} from '../../src/contracts/sgho/sGho.sol';
import {sGhoInstance} from '../../src/contracts/sgho/instances/sGhoInstance.sol';
import {SGhoYieldMath} from '../helpers/SGhoYieldMath.sol';

contract TestSGhoBase is TestnetProcedures {
  using SafeCast for uint256;

  using stdStorage for StdStorage;
  using Math for uint256;

  // Constants for yield calculations (using ray precision - 27 decimals)
  uint256 internal constant RAY = 1e27;

  // Contracts
  sGho internal sgho;
  TestnetERC20 internal gho;

  // Users & Keys
  address internal user1;
  uint256 internal user1PrivateKey;
  address internal user2;
  address internal Admin;
  address internal yManager; // Yield manager user, also holds the rate canceller role
  address internal rateCanceller; // Holds the rate canceller role only
  address internal fundsAdmin; // Funds admin user

  uint16 internal constant MAX_SAFE_RATE = 50_00; // 50%
  uint40 internal constant SUPPLY_CAP_UNITS = 1_000_000; // 1M GHO (whole units, no decimals)
  uint256 internal constant SUPPLY_CAP = uint256(SUPPLY_CAP_UNITS) * 1e18; // asset terms

  // Permit constants
  string internal constant VERSION = '1'; // Matches sGho constructor
  bytes32 internal DOMAIN_SEPARATOR_sGho;

  function setUp() public virtual {
    initTestEnvironment(false); // Use TestnetProcedures setup

    // Users
    (user1, user1PrivateKey) = makeAddrAndKey('user1');
    user2 = makeAddr('0xCAFE');
    Admin = makeAddr('0x1234'); // proxy admin address
    yManager = makeAddr('0xDEAD'); // Yield manager address
    rateCanceller = makeAddr('rateCanceller');
    fundsAdmin = makeAddr('0xA11D'); // Funds admin address

    // Deploy Mocks & sGho
    gho = new TestnetERC20('Mock GHO', 'GHO', 18, poolAdmin);

    // Deploy sGho implementation and proxy
    address sghoImpl = address(new sGhoInstance());
    sgho = sGho(
      address(
        new TransparentUpgradeableProxy(
          sghoImpl,
          Admin,
          abi.encodeCall(
            sGhoInstance.initialize,
            (
              address(gho),
              SUPPLY_CAP_UNITS,
              address(this),
              RAY.toUint120(),
              block.timestamp.toUint40(),
              uint16(0)
            )
          )
        )
      )
    );

    sgho.grantRole(sgho.YIELD_MANAGER_ROLE(), yManager);
    sgho.grantRole(sgho.RATE_CANCELLER_ROLE(), yManager);
    sgho.grantRole(sgho.RATE_CANCELLER_ROLE(), rateCanceller);
    sgho.grantRole(sgho.TOKEN_RESCUER_ROLE(), fundsAdmin);

    deal(address(user1), 10 ether);
    deal(address(gho), address(sgho), 1 ether, true);

    // Set target rate as yield manager
    vm.startPrank(yManager);
    sgho.setTargetRate(1000, block.timestamp.toUint40()); // 10% annual rate
    vm.stopPrank();

    // Calculate domain separator for permits
    DOMAIN_SEPARATOR_sGho = sgho.DOMAIN_SEPARATOR();

    // Initial GHO funding for users
    deal(address(gho), user1, 1_000_000 ether, true);
    deal(address(gho), user2, 1_000_000 ether, true);

    // Approve sGho to spend user GHO
    vm.startPrank(user1);
    gho.approve(address(sgho), type(uint256).max);
    vm.stopPrank();
    vm.startPrank(user2);
    gho.approve(address(sgho), type(uint256).max);
    vm.stopPrank();
  }

  // ========================================
  // INTERNAL UTILITY FUNCTIONS
  // ========================================

  /// @dev Spec: the checkpointed index compounded every second at `targetRate / year`, every
  /// product rounded down
  function _emulateYieldIndex(
    uint256 prevYieldIndex,
    uint16 targetRate,
    uint256 timeSinceLastUpdate
  ) internal pure returns (uint256) {
    return SGhoYieldMath.accrue(prevYieldIndex, targetRate, timeSinceLastUpdate);
  }

  /// @dev Deploys a fresh sGho proxy with the same config as the one from `setUp`
  function _deploySGho() internal returns (sGho) {
    return _deploySGho(RAY.toUint120(), block.timestamp.toUint40(), 0);
  }

  /// @dev Deploys a fresh sGho proxy initialized with the given checkpoint (cold start)
  function _deploySGho(
    uint120 initialYieldIndex,
    uint40 initialLastUpdate,
    uint16 initialTargetRate
  ) internal returns (sGho newSgho) {
    address impl = address(new sGhoInstance());
    newSgho = sGho(
      address(
        new TransparentUpgradeableProxy(
          impl,
          Admin,
          abi.encodeCall(
            sGhoInstance.initialize,
            (
              address(gho),
              SUPPLY_CAP_UNITS,
              address(this),
              initialYieldIndex,
              initialLastUpdate,
              initialTargetRate
            )
          )
        )
      )
    );
    newSgho.grantRole(newSgho.YIELD_MANAGER_ROLE(), yManager);
    newSgho.grantRole(newSgho.RATE_CANCELLER_ROLE(), yManager);
  }

  // Mirrors sGho.sGhoStorageLocation
  bytes32 internal constant SGHO_STORAGE_SLOT =
    0x52190d4bcaca04cac5a7c2ae78ea3854d285be3b91819fb1b3ed9862d9a9a400;

  /// @dev Reads the raw (persisted) sGho storage, bypassing the lazy pending-aware getters.
  /// The plain casts truncate deliberately: they extract the fields of the packed slot.
  /// @dev Returns the recorded yield and target rate events of `vault`, in emission order
  function _yieldLogs(address vault) internal returns (Vm.Log[] memory) {
    Vm.Log[] memory logs = vm.getRecordedLogs();
    Vm.Log[] memory yieldLogs = new Vm.Log[](logs.length);
    uint256 count;
    for (uint256 i; i < logs.length; ++i) {
      if (logs[i].emitter != vault || logs[i].topics.length == 0) continue;
      bytes32 topic = logs[i].topics[0];
      if (
        topic == IsGho.YieldUpdated.selector ||
        topic == IsGho.TargetRateScheduled.selector ||
        topic == IsGho.PendingTargetRateCancelled.selector
      ) {
        yieldLogs[count++] = logs[i];
      }
    }
    assembly {
      mstore(yieldLogs, count)
    }
    return yieldLogs;
  }

  function _assertLog(Vm.Log memory log, bytes32 topic, bytes memory data) internal pure {
    assertEq(log.topics[0], topic, 'Unexpected event');
    assertEq(log.data, data, 'Unexpected event data');
  }

  function _rawStorage(
    sGho target
  )
    internal
    view
    returns (
      uint120 yieldIndex_,
      uint40 lastUpdate_,
      uint16 targetRate_,
      uint40 pendingRateEffectiveAt_,
      uint16 pendingTargetRate_
    )
  {
    uint256 slot0 = uint256(vm.load(address(target), SGHO_STORAGE_SLOT));
    yieldIndex_ = uint120(slot0);
    lastUpdate_ = uint40(slot0 >> 120);
    targetRate_ = uint16(slot0 >> 160);
    pendingRateEffectiveAt_ = uint40(slot0 >> 216);
    pendingTargetRate_ = uint16(
      uint256(vm.load(address(target), bytes32(uint256(SGHO_STORAGE_SLOT) + 1)))
    );
  }

  function _createPermitSignature(
    address owner,
    address spender,
    uint256 value,
    uint256 nonce,
    uint256 deadline,
    uint256 privateKey
  ) internal view returns (uint8 v, bytes32 r, bytes32 s) {
    bytes32 structHash = vm.eip712HashStruct(
      'Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)',
      abi.encode(owner, spender, value, nonce, deadline)
    );

    bytes32 hash = keccak256(abi.encodePacked('\x19\x01', sgho.DOMAIN_SEPARATOR(), structHash));
    return vm.sign(privateKey, hash);
  }
}
