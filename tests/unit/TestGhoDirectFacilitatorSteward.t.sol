// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import './TestGhoBase.t.sol';
import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';
import {GhoDirectFacilitatorSteward} from 'src/contracts/facilitators/gsm/misc/GhoDirectFacilitatorSteward.sol';

contract TestGhoDirectFacilitatorSteward is TestGhoBase {
  address internal governance = makeAddr('governance');
  address internal guardian = makeAddr('guardian');

  GhoDirectFacilitatorSteward internal steward;
  GhoDirectFacilitator internal facilitator;

  function setUp() public {
    steward = new GhoDirectFacilitatorSteward(governance, guardian);
    facilitator = new GhoDirectFacilitator(governance, address(GHO_TOKEN));
    GHO_TOKEN.addFacilitator(address(facilitator), 'StewardTest', DEFAULT_CAPACITY);

    vm.prank(governance);
    facilitator.grantRole(DEFAULT_ADMIN_ROLE, address(steward));
  }

  function testConstructor() public view {
    assertEq(steward.owner(), governance);
    assertEq(steward.guardian(), guardian);
  }

  function testRevertConstructorZeroOwner() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
    new GhoDirectFacilitatorSteward(address(0), guardian);
  }

  function testConstructorZeroGuardian() public {
    GhoDirectFacilitatorSteward noGuardian = new GhoDirectFacilitatorSteward(governance, address(0));
    vm.prank(governance);
    facilitator.grantRole(DEFAULT_ADMIN_ROLE, address(noGuardian));

    assertEq(noGuardian.owner(), governance);
    assertEq(noGuardian.guardian(), address(0));
    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));

    vm.prank(governance);
    noGuardian.revokeMinter(address(facilitator), governance);

    assertFalse(facilitator.hasRole(MINTER_ROLE, governance));
    assertTrue(facilitator.hasRole(BURNER_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, governance));
  }

  function testRevokeMinterByGovernance() public {
    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));
    assertTrue(facilitator.hasRole(BURNER_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));

    vm.prank(governance);
    steward.revokeMinter(address(facilitator), governance);

    assertFalse(facilitator.hasRole(MINTER_ROLE, governance));
    assertTrue(facilitator.hasRole(BURNER_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));
  }

  function testRevokeMinterByGuardian() public {
    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));
    assertTrue(facilitator.hasRole(BURNER_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));

    vm.prank(guardian);
    steward.revokeMinter(address(facilitator), governance);

    assertFalse(facilitator.hasRole(MINTER_ROLE, governance));
    assertTrue(facilitator.hasRole(BURNER_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));
  }

  function testRevokeMinterBlocksMint() public {
    vm.prank(governance);
    facilitator.mint(governance, 1 ether);
    assertEq(GHO_TOKEN.balanceOf(governance), 1 ether);

    vm.prank(guardian);
    steward.revokeMinter(address(facilitator), governance);

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        governance,
        MINTER_ROLE
      )
    );
    vm.prank(governance);
    facilitator.mint(governance, 1 ether);
    assertEq(GHO_TOKEN.balanceOf(governance), 1 ether);
  }

  function testRevokeMinterMultipleFacilitators() public {
    GhoDirectFacilitator other = new GhoDirectFacilitator(governance, address(GHO_TOKEN));
    vm.prank(governance);
    other.grantRole(DEFAULT_ADMIN_ROLE, address(steward));

    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));
    assertTrue(other.hasRole(MINTER_ROLE, governance));

    vm.startPrank(guardian);
    steward.revokeMinter(address(facilitator), governance);
    steward.revokeMinter(address(other), governance);
    vm.stopPrank();

    assertFalse(facilitator.hasRole(MINTER_ROLE, governance));
    assertFalse(other.hasRole(MINTER_ROLE, governance));
    assertTrue(facilitator.hasRole(BURNER_ROLE, governance));
    assertTrue(other.hasRole(BURNER_ROLE, governance));
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, governance));
    assertTrue(other.hasRole(DEFAULT_ADMIN_ROLE, governance));
  }

  function testRevertRevokeMinterInvalidCaller() public {
    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));

    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, ALICE)
    );
    vm.prank(ALICE);
    steward.revokeMinter(address(facilitator), governance);

    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));
  }

  function testRevertRevokeMinterNotAdmin() public {
    GhoDirectFacilitator other = new GhoDirectFacilitator(governance, address(GHO_TOKEN));

    assertTrue(other.hasRole(MINTER_ROLE, governance));
    assertFalse(other.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        address(steward),
        DEFAULT_ADMIN_ROLE
      )
    );
    vm.prank(guardian);
    steward.revokeMinter(address(other), governance);

    assertTrue(other.hasRole(MINTER_ROLE, governance));
  }

  function testRevertRevokeMinterAfterAdminRevoked() public {
    assertTrue(facilitator.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));
    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));

    vm.prank(governance);
    facilitator.revokeRole(DEFAULT_ADMIN_ROLE, address(steward));

    assertFalse(facilitator.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        address(steward),
        DEFAULT_ADMIN_ROLE
      )
    );
    vm.prank(guardian);
    steward.revokeMinter(address(facilitator), governance);

    assertTrue(facilitator.hasRole(MINTER_ROLE, governance));
    assertFalse(facilitator.hasRole(DEFAULT_ADMIN_ROLE, address(steward)));
  }
}
