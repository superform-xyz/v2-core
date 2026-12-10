// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import { SuperformFoundationVesting } from "../../../src/token/SuperformFoundationVesting.sol";

contract FoundationTokenMock is ERC20 {
    bytes public callback;
    bool public callbackSucceeded;
    bytes public callbackResult;
    bool public omitReturn;

    constructor() ERC20("Mock UP", "UP") { }

    function configure(bytes calldata callback_, bool omitReturn_) external {
        callback = callback_;
        omitReturn = omitReturn_;
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        if (callback.length != 0) {
            (callbackSucceeded, callbackResult) = msg.sender.call(callback);
        }
        super.transfer(to, amount);
        if (omitReturn) {
            assembly ("memory-safe") { return(0, 0) }
        }
        return true;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract SuperformFoundationVestingTest is Test {
    address internal constant UP = 0x1D926bbE67425C9F507b9A0E8030eEdc7880BF33;
    address internal constant FOUNDATION = 0x7B1ef3016db22f65b40817b74705aB455Ad572D6;
    uint256 internal constant AMOUNT = 9_765_571.4 ether;
    uint256 internal constant FIRST = 1_799_539_200;
    uint256 internal constant FINAL = 1_862_697_600;
    SuperformFoundationVesting internal vesting;
    FoundationTokenMock internal token;

    function setUp() public {
        vm.warp(FIRST - 10 days);
        FoundationTokenMock implementation = new FoundationTokenMock();
        vm.etch(UP, address(implementation).code);
        token = FoundationTokenMock(UP);
        vesting = new SuperformFoundationVesting();
    }

    // Independent reference: calendar month lengths, including February 2028's leap day.
    function referenceUnlock(uint256 index) internal pure returns (uint256 timestamp) {
        uint256[12] memory daysInMonth = [uint256(31), 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
        timestamp = FIRST;
        for (uint256 i; i < index; ++i) {
            timestamp += (i == 13 ? 29 : daysInMonth[i % 12]) * 1 days;
        }
    }

    function test_All25CalendarReleaseBoundaries() public {
        token.mint(address(vesting), AMOUNT * 26);
        for (uint256 i; i < 25; ++i) {
            uint256 timestamp = referenceUnlock(i);
            assertEq(vesting.unlockTimestamp(i), timestamp);
            vm.warp(timestamp - 1);
            assertEq(vesting.scheduledAmount(block.timestamp), AMOUNT * i);
            assertEq(vesting.releasable(), 0);
            vm.expectRevert(bytes4(keccak256("NOTHING_TO_RELEASE()")));
            vesting.release();
            vm.warp(timestamp);
            assertEq(vesting.releasable(), AMOUNT);
            vesting.release(); // Caller is neither owner nor recipient.
            assertEq(token.balanceOf(FOUNDATION), AMOUNT * (i + 1));
            assertEq(vesting.totalReleased(), AMOUNT * (i + 1));
            vm.warp(timestamp + 1);
            assertEq(vesting.scheduledAmount(block.timestamp), AMOUNT * (i + 1));
            vm.expectRevert(bytes4(keccak256("NOTHING_TO_RELEASE()")));
            vesting.release();
        }
        assertEq(token.balanceOf(address(vesting)), AMOUNT); // No final sweep.
    }

    function test_WithdrawalConsumesUnpaidScheduleAndNeverUnlocksTopups() public {
        token.mint(address(vesting), AMOUNT * 30);
        vm.warp(FINAL - 1);
        vm.prank(FOUNDATION);
        vm.expectRevert(bytes4(keccak256("VESTING_NOT_ENDED()")));
        vesting.withdraw(1);
        vm.warp(FINAL);
        vm.prank(FOUNDATION);
        vesting.withdraw(AMOUNT);
        assertEq(vesting.totalReleased(), AMOUNT);
        assertEq(vesting.releasable(), AMOUNT * 24);
        vesting.release();
        assertEq(token.balanceOf(address(vesting)), AMOUNT * 5);
        vm.prank(FOUNDATION);
        vesting.withdraw(AMOUNT * 2);
        token.mint(address(vesting), AMOUNT);
        assertEq(vesting.totalReleased(), AMOUNT * 27);
        assertEq(vesting.releasable(), 0);
        assertEq(token.balanceOf(FOUNDATION), AMOUNT * 27);
        assertEq(token.balanceOf(address(vesting)), AMOUNT * 4);
        vm.expectRevert(bytes4(keccak256("NOTHING_TO_RELEASE()")));
        vesting.release();
    }

    function test_WithdrawalRequiresOwnerPositiveAmountAndBalance() public {
        vm.warp(FINAL);
        token.mint(address(vesting), 10);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        vesting.withdraw(1);
        vm.startPrank(FOUNDATION);
        vm.expectRevert(bytes4(keccak256("ZERO_AMOUNT()")));
        vesting.withdraw(0);
        vm.expectRevert(bytes4(keccak256("INSUFFICIENT_BALANCE()")));
        vesting.withdraw(11);
        vesting.withdraw(4);
        vm.warp(FINAL + 1);
        vesting.withdraw(6);
        vm.stopPrank();
        assertEq(vesting.totalReleased(), 10);
        assertEq(token.balanceOf(FOUNDATION), 10);
    }

    function test_RecipientAcceptanceRequires48HoursAndPaysOnlyAcceptedRecipient() public {
        address next = address(0xBEEF);
        token.mint(address(vesting), AMOUNT * 26);
        vm.warp(FIRST);
        vm.prank(FOUNDATION);
        vesting.proposeRecipient(next);
        assertEq(vesting.pendingRecipient(), next);
        assertEq(vesting.recipientAcceptAfter(), FIRST + 48 hours);
        vm.prank(next);
        vm.expectRevert(bytes4(keccak256("RECIPIENT_DELAY_NOT_ELAPSED()")));
        vesting.acceptRecipient();
        vm.warp(FIRST + 48 hours - 1);
        vm.prank(next);
        vm.expectRevert(bytes4(keccak256("RECIPIENT_DELAY_NOT_ELAPSED()")));
        vesting.acceptRecipient();
        vesting.release();
        assertEq(token.balanceOf(FOUNDATION), AMOUNT);
        vm.warp(FIRST + 48 hours);
        vm.expectRevert(bytes4(keccak256("NOT_PENDING_RECIPIENT()")));
        vesting.acceptRecipient();
        vm.prank(next);
        vesting.acceptRecipient();
        assertEq(vesting.pendingRecipient(), address(0));
        assertEq(vesting.recipientAcceptAfter(), 0);
        assertEq(vesting.recipient(), next);
        assertEq(vesting.owner(), FOUNDATION);
        assertEq(vesting.totalReleased(), AMOUNT);
        vm.warp(referenceUnlock(1));
        vesting.release();
        assertEq(token.balanceOf(next), AMOUNT);
        vm.warp(FINAL);
        vm.prank(FOUNDATION);
        vesting.withdraw(AMOUNT);
        assertEq(token.balanceOf(next), AMOUNT * 2);
        assertEq(token.balanceOf(FOUNDATION), AMOUNT);
    }

    function test_RecipientProposalRejectsInvalidAndUnauthorizedCallers() public {
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        vesting.proposeRecipient(address(0xBEEF));
        vm.startPrank(FOUNDATION);
        vm.expectRevert(bytes4(keccak256("INVALID_RECIPIENT()")));
        vesting.proposeRecipient(address(0));
        vm.expectRevert(bytes4(keccak256("INVALID_RECIPIENT()")));
        vesting.proposeRecipient(address(vesting));
        vm.stopPrank();
        vm.expectRevert(bytes4(keccak256("NOT_PENDING_RECIPIENT()")));
        vesting.acceptRecipient();
    }

    function test_CancelAndReplaceRecipientInvalidateStaleAcceptances() public {
        vm.prank(FOUNDATION);
        vesting.proposeRecipient(address(0xBEEF));
        vm.warp(block.timestamp + 48 hours);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        vesting.cancelRecipient();
        vm.prank(FOUNDATION);
        vesting.cancelRecipient();
        assertEq(vesting.pendingRecipient(), address(0));
        assertEq(vesting.recipientAcceptAfter(), 0);
        vm.prank(address(0xBEEF));
        vm.expectRevert(bytes4(keccak256("NOT_PENDING_RECIPIENT()")));
        vesting.acceptRecipient();
        vm.startPrank(FOUNDATION);
        vesting.proposeRecipient(address(0xBEEF));
        vm.warp(block.timestamp + 48 hours);
        vesting.proposeRecipient(address(0xCAFE));
        vm.stopPrank();
        vm.prank(address(0xBEEF));
        vm.expectRevert(bytes4(keccak256("NOT_PENDING_RECIPIENT()")));
        vesting.acceptRecipient();
        vm.prank(address(0xCAFE));
        vm.expectRevert(bytes4(keccak256("RECIPIENT_DELAY_NOT_ELAPSED()")));
        vesting.acceptRecipient();
    }

    function test_OwnershipHandoverClearsProposalsAtBothStepsWithoutChangingRecipient() public {
        token.mint(address(vesting), AMOUNT);
        vm.warp(FIRST);
        vesting.release();
        vm.startPrank(FOUNDATION);
        vesting.proposeRecipient(address(0xBEEF));
        vesting.transferOwnership(address(0xCAFE));
        assertEq(vesting.pendingRecipient(), address(0));
        vesting.proposeRecipient(address(0xBEEF)); // Proposal made during handover.
        vm.stopPrank();
        vm.prank(address(0xCAFE));
        vesting.acceptOwnership();
        assertEq(vesting.owner(), address(0xCAFE));
        assertEq(vesting.recipient(), FOUNDATION);
        assertEq(vesting.pendingRecipient(), address(0));
        assertEq(vesting.recipientAcceptAfter(), 0);
        assertEq(vesting.totalReleased(), AMOUNT);
        vm.warp(FIRST + 48 hours);
        vm.prank(address(0xBEEF));
        vm.expectRevert(bytes4(keccak256("NOT_PENDING_RECIPIENT()")));
        vesting.acceptRecipient();
        vm.prank(FOUNDATION);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", FOUNDATION));
        vesting.proposeRecipient(address(0xBEEF));
        vm.prank(address(0xCAFE));
        vesting.proposeRecipient(address(0xBEEF));
    }

    function test_RenunciationDisabledAndSelfOwnershipRejected() public {
        vm.prank(FOUNDATION);
        vm.expectRevert(bytes4(keccak256("RENOUNCE_OWNERSHIP_DISABLED()")));
        vesting.renounceOwnership();
        vm.prank(FOUNDATION);
        vm.expectRevert(abi.encodeWithSignature("OwnableInvalidOwner(address)", address(vesting)));
        vesting.transferOwnership(address(vesting));
        assertEq(vesting.owner(), FOUNDATION);
    }

    function test_December2028IsInstallment24NotWithdrawalExpiry() public {
        token.mint(address(vesting), AMOUNT * 26);
        vm.warp(1_860_019_200);
        assertEq(vesting.scheduledAmount(block.timestamp), AMOUNT * 24);
        vesting.release();
        assertEq(token.balanceOf(address(vesting)), AMOUNT * 2);
        vm.prank(FOUNDATION);
        vm.expectRevert(bytes4(keccak256("VESTING_NOT_ENDED()")));
        vesting.withdraw(1);
        vm.warp(FINAL);
        assertEq(vesting.releasable(), AMOUNT);
        vesting.release();
        assertEq(token.balanceOf(address(vesting)), AMOUNT);
    }

    function test_EmptyPartialLateFundingAndMissedInstallments() public {
        vm.warp(referenceUnlock(7));
        assertEq(vesting.releasable(), 0);
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        vesting.release();
        token.mint(address(vesting), AMOUNT / 3);
        vesting.release();
        assertEq(vesting.totalReleased(), AMOUNT / 3);
        token.mint(address(vesting), AMOUNT * 30);
        vesting.release();
        assertEq(vesting.totalReleased(), AMOUNT * 8);
        assertEq(token.balanceOf(FOUNDATION), AMOUNT * 8);
        vm.warp(FINAL + 365 days);
        vesting.release();
        assertEq(vesting.totalReleased(), AMOUNT * 25);
        token.mint(address(vesting), AMOUNT);
        assertEq(vesting.releasable(), 0);
    }

    function test_WithdrawBeyondEntireScheduleBeforeAnyReleaseSaturates() public {
        vm.warp(FINAL);
        token.mint(address(vesting), AMOUNT * 30);
        vm.prank(FOUNDATION);
        vesting.withdraw(AMOUNT * 30);
        token.mint(address(vesting), AMOUNT);
        assertEq(vesting.releasable(), 0);
        assertEq(vesting.totalReleased(), AMOUNT * 30);
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        vesting.release();
    }

    function test_TransferFailuresRollbackBothOutflowPaths() public {
        vm.warp(FINAL);
        token.mint(address(vesting), AMOUNT);
        bytes memory transferCall = abi.encodeCall(token.transfer, (FOUNDATION, AMOUNT));
        vm.mockCall(UP, transferCall, abi.encode(false));
        vm.expectRevert(abi.encodeWithSignature("SafeERC20FailedOperation(address)", UP));
        vesting.release();
        vm.prank(FOUNDATION);
        vm.expectRevert(abi.encodeWithSignature("SafeERC20FailedOperation(address)", UP));
        vesting.withdraw(AMOUNT);
        vm.clearMockedCalls();
        vm.mockCallRevert(UP, transferCall, abi.encodeWithSignature("TokenRestricted()"));
        vm.expectRevert(bytes4(keccak256("TokenRestricted()")));
        vesting.release();
        vm.prank(FOUNDATION);
        vm.expectRevert(bytes4(keccak256("TokenRestricted()")));
        vesting.withdraw(AMOUNT);
        assertEq(vesting.totalReleased(), 0);
        assertEq(token.balanceOf(FOUNDATION), 0);
        assertEq(token.balanceOf(address(vesting)), AMOUNT);
        vm.clearMockedCalls();
        vesting.release();
        assertEq(vesting.totalReleased(), AMOUNT);
    }

    function test_TokenWithoutReturnDataSupported() public {
        vm.warp(FIRST);
        token.configure("", true);
        token.mint(address(vesting), AMOUNT * 2);
        vesting.release();
        vm.warp(FINAL);
        vm.prank(FOUNDATION);
        vesting.withdraw(AMOUNT);
        assertEq(token.balanceOf(FOUNDATION), AMOUNT * 2);
        assertEq(vesting.totalReleased(), AMOUNT * 2);
    }

    function test_ReentrancyRejectedAcrossBothOutflowPaths() public {
        // Token becomes owner so withdraw callbacks reach the reentrancy guard, not onlyOwner.
        vm.prank(FOUNDATION);
        vesting.transferOwnership(UP);
        vm.prank(UP);
        vesting.acceptOwnership();
        vm.warp(FINAL);
        for (uint256 i; i < 4; ++i) {
            token.mint(address(vesting), 10);
            bytes memory callback =
                i % 2 == 0 ? abi.encodeCall(vesting.release, ()) : abi.encodeCall(vesting.withdraw, (1));
            token.configure(callback, false);
            if (i < 2) {
                vesting.release();
            } else {
                vm.prank(UP);
                vesting.withdraw(10);
            }
            assertFalse(token.callbackSucceeded());
            assertEq(token.callbackResult(), abi.encodeWithSignature("ReentrancyGuardReentrantCall()"));
            assertEq(vesting.totalReleased(), 10 * (i + 1));
            assertEq(token.balanceOf(FOUNDATION), 10 * (i + 1));
            assertEq(token.balanceOf(address(vesting)), 0);
        }
    }

    function test_OwnershipCancellationAndUnauthorizedActions() public {
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        vesting.transferOwnership(address(0xBEEF));
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        vesting.acceptOwnership();
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        vesting.renounceOwnership();
        vm.startPrank(FOUNDATION);
        vesting.transferOwnership(address(0xBEEF));
        vesting.transferOwnership(address(0));
        vesting.cancelRecipient(); // Idempotent with no proposal.
        vm.stopPrank();
        assertEq(vesting.pendingOwner(), address(0));
        vm.prank(address(0xBEEF));
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(0xBEEF)));
        vesting.acceptOwnership();
    }

    function test_ContractRecipientCanAcceptAfterDelay() public {
        vm.prank(FOUNDATION);
        vesting.proposeRecipient(address(this));
        vm.warp(block.timestamp + 48 hours + 1);
        vesting.acceptRecipient();
        assertEq(vesting.recipient(), address(this));
    }

    function test_ScheduleExtremesAndInvalidIndex() public {
        assertEq(vesting.scheduledAmount(0), 0);
        assertEq(vesting.scheduledAmount(type(uint256).max), 244_139_285 ether);
        vm.expectRevert(SuperformFoundationVesting.INVALID_INSTALLMENT.selector);
        vesting.unlockTimestamp(25);
        vm.expectRevert(SuperformFoundationVesting.INVALID_INSTALLMENT.selector);
        vesting.unlockTimestamp(type(uint256).max);
    }

    function testFuzz_ScheduleAndPartialFunding(uint256 timestamp, uint256 funding) public {
        timestamp = bound(timestamp, FIRST - 365 days, FINAL + 365 days);
        funding = bound(funding, 0, AMOUNT * 40);
        uint256 expected;
        for (uint256 i; i < 25; ++i) {
            if (timestamp >= referenceUnlock(i)) expected += AMOUNT;
        }
        vm.warp(timestamp);
        token.mint(address(vesting), funding);
        assertEq(vesting.scheduledAmount(timestamp), expected);
        uint256 payout = funding < expected ? funding : expected;
        assertEq(vesting.releasable(), payout);
        if (payout == 0) {
            vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
            vesting.release();
        } else {
            vesting.release();
        }
        assertEq(vesting.totalReleased(), payout);
        assertEq(token.balanceOf(FOUNDATION), payout);
        assertEq(vesting.releasable(), 0);
    }

    function testFuzz_WithdrawalAndLateTopup(uint256 amount, uint256 topup) public {
        uint256 funded = AMOUNT * 40;
        amount = bound(amount, 1, funded);
        topup = bound(topup, 0, funded);
        vm.warp(FINAL);
        token.mint(address(vesting), funded);
        vm.prank(FOUNDATION);
        vesting.withdraw(amount);
        token.mint(address(vesting), topup);
        uint256 unpaid = amount >= AMOUNT * 25 ? 0 : AMOUNT * 25 - amount;
        uint256 balance = funded - amount + topup;
        uint256 expected = unpaid < balance ? unpaid : balance;
        assertEq(vesting.releasable(), expected);
        if (expected != 0) vesting.release();
        assertEq(vesting.totalReleased(), amount + expected);
        assertEq(token.balanceOf(FOUNDATION), amount + expected);
    }

    function test_EventsDescribeRecipientAndOutflowChanges() public {
        vm.warp(FIRST);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.RecipientProposed(address(this), FIRST + 48 hours);
        vm.prank(FOUNDATION);
        vesting.proposeRecipient(address(this));
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.RecipientCancelled(address(this));
        vm.prank(FOUNDATION);
        vesting.cancelRecipient();
        vm.prank(FOUNDATION);
        vesting.proposeRecipient(address(this));
        vm.warp(FIRST + 48 hours);
        vm.expectEmit(true, true, false, true, address(vesting));
        emit SuperformFoundationVesting.RecipientAccepted(FOUNDATION, address(this));
        vesting.acceptRecipient();
        token.mint(address(vesting), AMOUNT * 2);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.Released(address(this), AMOUNT);
        vesting.release();
        vm.warp(FINAL);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.Withdrawn(address(this), AMOUNT);
        vm.prank(FOUNDATION);
        vesting.withdraw(AMOUNT);
    }

    function testFuzz_RecipientReplacementRestartsDelay(uint256 elapsed) public {
        elapsed = bound(elapsed, 0, 10 days);
        vm.prank(FOUNDATION);
        vesting.proposeRecipient(address(this));
        vm.warp(block.timestamp + elapsed);
        vm.prank(FOUNDATION);
        vesting.proposeRecipient(address(this));
        uint256 ready = block.timestamp + 48 hours;
        assertEq(vesting.recipientAcceptAfter(), ready);
        vm.warp(ready - 1);
        vm.expectRevert(SuperformFoundationVesting.RECIPIENT_DELAY_NOT_ELAPSED.selector);
        vesting.acceptRecipient();
        vm.warp(ready);
        vesting.acceptRecipient();
        assertEq(vesting.recipient(), address(this));
        assertEq(vesting.totalReleased(), 0);
    }

    function test_ProductionConfiguration() public view {
        assertEq(vesting.TOKEN(), UP);
        assertEq(vesting.owner(), FOUNDATION);
        assertEq(vesting.recipient(), FOUNDATION);
        assertEq(vesting.INSTALLMENT_AMOUNT(), 9_765_571_400_000_000_000_000_000);
        assertEq(vesting.INSTALLMENT_COUNT(), 25);
        assertEq(vesting.FIRST_UNLOCK(), FIRST);
        assertEq(vesting.FINAL_UNLOCK(), FINAL);
        assertEq(vesting.RECIPIENT_CHANGE_DELAY(), 48 hours);
        assertEq(vesting.totalReleased(), 0);
    }
}
