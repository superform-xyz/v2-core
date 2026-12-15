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
    uint256 public scheduledPaid;
    uint256 public exitPaid;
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
        uint256 expected = scheduledPaid >= scheduled ? 0 : scheduled - scheduledPaid;
        uint256 balance = token.balanceOf(address(vesting));
        if (expected > balance) expected = balance;
        uint256 beforeBalance = token.balanceOf(vesting.RECIPIENT());
        if (vesting.exited()) {
            vm.expectRevert(SuperformFoundationVesting.VESTING_EXITED.selector);
            expected = 0;
        } else if (expected == 0) {
            vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        }
        vesting.release();
        assertEq(token.balanceOf(vesting.RECIPIENT()) - beforeBalance, expected);
        scheduledPaid += expected;
    }

    function initiateExit(bool authorized) external {
        address caller = authorized ? vesting.owner() : address(0xBAD);
        bool isExited = vesting.exited();
        uint256 pendingAt = vesting.exitExecutableAt();
        bool pending = pendingAt != 0 && block.timestamp <= pendingAt + 7 days;
        vm.prank(caller);
        if (!authorized) {
            vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", caller));
        } else if (isExited) {
            vm.expectRevert(SuperformFoundationVesting.VESTING_EXITED.selector);
        } else if (pending) {
            vm.expectRevert(SuperformFoundationVesting.EXIT_ALREADY_PENDING.selector);
        }
        vesting.initiateExit();
    }

    function cancelExit() external {
        bool pending = vesting.exitExecutableAt() != 0;
        vm.prank(vesting.owner());
        if (!pending) vm.expectRevert(SuperformFoundationVesting.NO_PENDING_EXIT.selector);
        vesting.cancelExit();
        assertEq(vesting.exitExecutableAt(), 0);
    }

    function executeExit(uint8 seed) external {
        if (seed % 16 != 0) return; // Keep the contract live for most of a run.
        uint256 executableAt = vesting.exitExecutableAt();
        uint256 balance = token.balanceOf(address(vesting));
        uint256 beforeTreasury = token.balanceOf(vesting.TREASURY());
        bool expired = executableAt != 0 && block.timestamp > executableAt + 7 days;
        bool succeeds = executableAt != 0 && block.timestamp >= executableAt && !expired;
        vm.prank(vesting.owner());
        if (executableAt == 0) {
            vm.expectRevert(SuperformFoundationVesting.NO_PENDING_EXIT.selector);
        } else if (expired) {
            vm.expectRevert(SuperformFoundationVesting.EXIT_EXPIRED.selector);
        } else if (!succeeds) {
            vm.expectRevert(SuperformFoundationVesting.EXIT_DELAY_NOT_ELAPSED.selector);
        }
        vesting.executeExit();
        uint256 paid = succeeds ? balance : 0;
        assertEq(token.balanceOf(vesting.TREASURY()) - beforeTreasury, paid);
        exitPaid += paid;
    }

    function sweep() external {
        uint256 balance = token.balanceOf(address(vesting));
        uint256 beforeTreasury = token.balanceOf(vesting.TREASURY());
        bool succeeds = vesting.exited() && balance != 0;
        if (!vesting.exited()) {
            vm.expectRevert(SuperformFoundationVesting.NOT_EXITED.selector);
        } else if (balance == 0) {
            vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_SWEEP.selector);
        }
        vesting.sweepToTreasury();
        uint256 paid = succeeds ? balance : 0;
        assertEq(token.balanceOf(vesting.TREASURY()) - beforeTreasury, paid);
        exitPaid += paid;
    }

    function rotateOwner(uint8 actor, bool accept) external {
        uint256 beforeReleased = vesting.totalReleased();
        uint256 beforeBalance = token.balanceOf(address(vesting));
        uint256 beforeExit = vesting.exitExecutableAt();
        address owner = vesting.owner();
        address next = address(uint160(0x200 + actor % 4));
        vm.prank(owner);
        vesting.transferOwnership(next);
        if (accept) {
            vm.prank(next);
            vesting.acceptOwnership();
        }
        assertEq(vesting.owner(), accept ? next : owner);
        assertEq(vesting.exitExecutableAt(), beforeExit);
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
        bytes4[] memory selectors = new bytes4[](8);
        selectors[0] = handler.fund.selector;
        selectors[1] = handler.advance.selector;
        selectors[2] = handler.release.selector;
        selectors[3] = handler.initiateExit.selector;
        selectors[4] = handler.cancelExit.selector;
        selectors[5] = handler.executeExit.selector;
        selectors[6] = handler.rotateOwner.selector;
        selectors[7] = handler.sweep.selector;
        targetSelector(FuzzSelector({ addr: address(handler), selectors: selectors }));
        targetContract(address(handler));
    }

    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_ConservationEntitlementAndRoleSafety() public view {
        uint256 scheduled = handler.referenceScheduled();
        uint256 released = handler.scheduledPaid();
        uint256 balance = token.balanceOf(address(vesting));
        assertEq(vesting.totalReleased(), released);
        assertEq(balance + released + handler.exitPaid(), handler.totalFunded());
        assertLe(released, scheduled);
        assertLe(released, 244_139_285 ether);
        if (vesting.exited()) {
            assertEq(vesting.releasable(), 0);
            assertEq(vesting.exitExecutableAt(), 0);
        } else {
            uint256 expected = scheduled - released;
            assertEq(vesting.releasable(), expected < balance ? expected : balance);
            assertEq(handler.exitPaid(), 0);
        }
        assertTrue(vesting.owner() != address(0));
    }
}
