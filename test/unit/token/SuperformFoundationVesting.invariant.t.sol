// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { StdInvariant } from "forge-std/StdInvariant.sol";
import { SuperformFoundationVesting } from "../../../src/token/SuperformFoundationVesting.sol";
import { FoundationTokenMock } from "./SuperformFoundationVesting.t.sol";

contract FoundationVestingHandler is Test {
    SuperformFoundationVesting public immutable vesting;
    FoundationTokenMock public immutable token;
    uint256 public totalFunded;
    uint256 public totalPaid;
    uint256 public scheduledPaid;
    uint256 internal constant AMOUNT = 9_765_571.4 ether;
    uint256 internal constant FINAL = 1_862_697_600;

    constructor(SuperformFoundationVesting vesting_, FoundationTokenMock token_) {
        vesting = vesting_;
        token = token_;
    }

    function fund(uint256 amount) external {
        amount = bound(amount, 1, AMOUNT * 30);
        token.mint(address(vesting), amount);
        totalFunded += amount;
    }

    function advance(uint256 secondsForward) external {
        uint256 next = block.timestamp + bound(secondsForward, 1, 60 days);
        vm.warp(next < FINAL + 365 days ? next : FINAL + 365 days);
    }

    // Reference model uses calendar lengths, not the contract's table or scheduledAmount().
    function referenceScheduled() public view returns (uint256 result) {
        uint256[12] memory monthDays = [uint256(31), 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
        uint256 timestamp = 1_799_539_200;
        for (uint256 i; i < 25; ++i) {
            if (block.timestamp < timestamp) break;
            result += AMOUNT;
            timestamp += (i == 13 ? 29 : monthDays[i % 12]) * 1 days;
        }
    }

    function release() external {
        uint256 scheduled = referenceScheduled();
        uint256 expected = totalPaid >= scheduled ? 0 : scheduled - totalPaid;
        uint256 balance = token.balanceOf(address(vesting));
        if (expected > balance) expected = balance;
        address destination = vesting.recipient();
        uint256 beforeBalance = token.balanceOf(destination);
        if (expected == 0) vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        vesting.release();
        assertEq(token.balanceOf(destination) - beforeBalance, expected);
        totalPaid += expected;
        scheduledPaid += expected;
    }

    function withdraw(uint256 amount, bool authorized) external {
        uint256 balance = token.balanceOf(address(vesting));
        amount = bound(amount, 0, balance + 1);
        address caller = authorized ? vesting.owner() : address(0xBAD);
        address destination = vesting.recipient();
        uint256 beforeBalance = token.balanceOf(destination);
        bool succeeds = authorized && block.timestamp >= FINAL && amount != 0 && amount <= balance;
        vm.prank(caller);
        if (!authorized) {
            vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", caller));
        } else if (block.timestamp < FINAL) {
            vm.expectRevert(SuperformFoundationVesting.VESTING_NOT_ENDED.selector);
        } else if (amount == 0) {
            vm.expectRevert(SuperformFoundationVesting.ZERO_AMOUNT.selector);
        } else if (amount > balance) {
            vm.expectRevert(SuperformFoundationVesting.INSUFFICIENT_BALANCE.selector);
        }
        vesting.withdraw(amount);
        uint256 paid = succeeds ? amount : 0;
        assertEq(token.balanceOf(destination) - beforeBalance, paid);
        totalPaid += paid;
    }

    function rotateRecipient(uint8 action, uint8 actor) external {
        uint256 beforeReleased = vesting.totalReleased();
        uint256 beforeBalance = token.balanceOf(address(vesting));
        address beforeRecipient = vesting.recipient();
        address owner = vesting.owner();
        action %= 3;
        if (action == 0) {
            vm.prank(owner);
            vesting.proposeRecipient(address(uint160(0x100 + actor % 4)));
            assertEq(vesting.recipient(), beforeRecipient);
            assertEq(vesting.recipientAcceptAfter(), block.timestamp + 48 hours);
        } else if (action == 1) {
            address pending = vesting.pendingRecipient();
            if (pending != address(0)) {
                bool ready = block.timestamp >= vesting.recipientAcceptAfter();
                vm.prank(pending);
                if (!ready) vm.expectRevert(SuperformFoundationVesting.RECIPIENT_DELAY_NOT_ELAPSED.selector);
                vesting.acceptRecipient();
                assertEq(vesting.recipient(), ready ? pending : beforeRecipient);
            }
        } else {
            vm.prank(owner);
            vesting.cancelRecipient();
            assertEq(vesting.pendingRecipient(), address(0));
            assertEq(vesting.recipient(), beforeRecipient);
        }
        assertEq(vesting.totalReleased(), beforeReleased);
        assertEq(token.balanceOf(address(vesting)), beforeBalance);
        assertEq(vesting.owner(), owner);
    }

    function rotateOwner(uint8 actor, bool accept) external {
        uint256 beforeReleased = vesting.totalReleased();
        uint256 beforeBalance = token.balanceOf(address(vesting));
        address beforeRecipient = vesting.recipient();
        address owner = vesting.owner();
        address next = address(uint160(0x200 + actor % 4));
        vm.prank(owner);
        vesting.transferOwnership(next);
        assertEq(vesting.pendingRecipient(), address(0));
        if (accept) {
            vm.prank(next);
            vesting.acceptOwnership();
        }
        assertEq(vesting.owner(), accept ? next : owner);
        assertEq(vesting.recipient(), beforeRecipient);
        assertEq(vesting.totalReleased(), beforeReleased);
        assertEq(token.balanceOf(address(vesting)), beforeBalance);
    }
}

contract SuperformFoundationVestingInvariantTest is StdInvariant, Test {
    SuperformFoundationVesting internal vesting;
    FoundationTokenMock internal token;
    FoundationVestingHandler internal handler;

    function setUp() public {
        vm.warp(1_799_539_200 - 10 days);
        vesting = new SuperformFoundationVesting();
        FoundationTokenMock implementation = new FoundationTokenMock();
        vm.etch(vesting.TOKEN(), address(implementation).code);
        token = FoundationTokenMock(vesting.TOKEN());
        handler = new FoundationVestingHandler(vesting, token);
        bytes4[] memory selectors = new bytes4[](6);
        selectors[0] = handler.fund.selector;
        selectors[1] = handler.advance.selector;
        selectors[2] = handler.release.selector;
        selectors[3] = handler.withdraw.selector;
        selectors[4] = handler.rotateRecipient.selector;
        selectors[5] = handler.rotateOwner.selector;
        targetSelector(FuzzSelector({ addr: address(handler), selectors: selectors }));
        targetContract(address(handler));
    }

    function invariant_ConservationEntitlementAndRoleSafety() public view {
        uint256 scheduled = handler.referenceScheduled();
        uint256 paid = handler.totalPaid();
        uint256 balance = token.balanceOf(address(vesting));
        assertEq(vesting.totalReleased(), paid);
        assertEq(balance + paid, handler.totalFunded());
        assertLe(handler.scheduledPaid(), 244_139_285 ether);
        if (block.timestamp < 1_862_697_600) assertLe(paid, scheduled);
        uint256 expected = paid >= scheduled ? 0 : scheduled - paid;
        assertEq(vesting.releasable(), expected < balance ? expected : balance);
        assertTrue(vesting.owner() != address(0));
        assertTrue(vesting.recipient() != address(0) && vesting.recipient() != address(vesting));
        if (vesting.pendingRecipient() == address(0)) assertEq(vesting.recipientAcceptAfter(), 0);
    }
}
