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
    address internal constant TREASURY = 0x0027Eea9e867845182c407d51adcaE77fb906cE2;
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
        assertEq(token.balanceOf(address(vesting)), AMOUNT); // Surplus stays until exit.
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

    function _exit() internal {
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(block.timestamp + 48 hours);
        vm.prank(FOUNDATION);
        vesting.executeExit();
    }

    function test_ExitRequires48HoursAndPaysTreasury() public {
        token.mint(address(vesting), AMOUNT * 25);
        vm.warp(FIRST);
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        assertEq(vesting.exitExecutableAt(), FIRST + 48 hours);
        vesting.release(); // Releases continue while pending.
        vm.warp(FIRST + 48 hours - 1);
        vm.prank(FOUNDATION);
        vm.expectRevert(SuperformFoundationVesting.EXIT_DELAY_NOT_ELAPSED.selector);
        vesting.executeExit();
        vm.warp(FIRST + 48 hours);
        vm.prank(FOUNDATION);
        vesting.executeExit();
        assertTrue(vesting.exited());
        assertEq(vesting.exitExecutableAt(), 0);
        assertEq(token.balanceOf(TREASURY), AMOUNT * 24);
        assertEq(token.balanceOf(FOUNDATION), AMOUNT);
        assertEq(token.balanceOf(address(vesting)), 0);
        assertEq(vesting.totalReleased(), AMOUNT); // Exit is not a scheduled release.
    }

    function test_ExitIsTerminal() public {
        token.mint(address(vesting), AMOUNT);
        _exit();
        token.mint(address(vesting), AMOUNT * 30);
        vm.warp(FINAL);
        assertEq(vesting.releasable(), 0);
        vm.expectRevert(SuperformFoundationVesting.VESTING_EXITED.selector);
        vesting.release();
        vm.startPrank(FOUNDATION);
        vm.expectRevert(SuperformFoundationVesting.VESTING_EXITED.selector);
        vesting.initiateExit();
        vm.expectRevert(SuperformFoundationVesting.NO_PENDING_EXIT.selector);
        vesting.executeExit();
        vm.stopPrank();
    }

    function test_ExitExpiresAfterWindowAndCanBeReinitiated() public {
        token.mint(address(vesting), AMOUNT);
        vm.startPrank(FOUNDATION);
        vesting.initiateExit();
        uint256 executableAt = vesting.exitExecutableAt();
        vm.warp(executableAt + 7 days);
        vm.expectRevert(SuperformFoundationVesting.EXIT_ALREADY_PENDING.selector);
        vesting.initiateExit(); // Still inside the window.
        vm.warp(executableAt + 7 days + 1);
        vm.expectRevert(SuperformFoundationVesting.EXIT_EXPIRED.selector);
        vesting.executeExit();
        assertFalse(vesting.exited());
        vesting.initiateExit(); // Replaces the expired exit.
        assertEq(vesting.exitExecutableAt(), block.timestamp + 48 hours);
        vm.expectRevert(SuperformFoundationVesting.EXIT_DELAY_NOT_ELAPSED.selector);
        vesting.executeExit();
        vm.warp(block.timestamp + 48 hours + 7 days); // Last second of the window.
        vesting.executeExit();
        vm.stopPrank();
        assertEq(token.balanceOf(TREASURY), AMOUNT);
    }

    function test_ExpiredExitCanBeCancelled() public {
        vm.startPrank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(block.timestamp + 48 hours + 7 days + 1);
        vesting.cancelExit();
        vm.stopPrank();
        assertEq(vesting.exitExecutableAt(), 0);
    }

    function test_SweepRecoversUpSentAfterExit() public {
        vm.expectRevert(SuperformFoundationVesting.NOT_EXITED.selector);
        vesting.sweepToTreasury();
        _exit(); // Exit on the unfunded contract.
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_SWEEP.selector);
        vesting.sweepToTreasury();
        token.mint(address(vesting), AMOUNT * 25); // Funding arrives late.
        vm.warp(FINAL);
        vm.expectRevert(SuperformFoundationVesting.VESTING_EXITED.selector);
        vesting.release();
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.Swept(TREASURY, AMOUNT * 25);
        vesting.sweepToTreasury(); // Caller is not the owner.
        assertEq(token.balanceOf(TREASURY), AMOUNT * 25);
        assertEq(token.balanceOf(FOUNDATION), 0);
        assertEq(token.balanceOf(address(vesting)), 0);
        assertEq(vesting.totalReleased(), 0);
    }

    function test_SweepCannotBeReentered() public {
        _exit();
        token.mint(address(vesting), 10);
        token.configure(abi.encodeCall(vesting.sweepToTreasury, ()), false);
        vesting.sweepToTreasury();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), abi.encodeWithSignature("ReentrancyGuardReentrantCall()"));
        assertEq(token.balanceOf(TREASURY), 10);
    }

    function test_CrossFunctionReentrancyRejected() public {
        bytes memory guard = abi.encodeWithSignature("ReentrancyGuardReentrantCall()");
        // Token becomes owner so executeExit callbacks reach the guard, not onlyOwner.
        vm.prank(FOUNDATION);
        vesting.transferOwnership(UP);
        vm.prank(UP);
        vesting.acceptOwnership();
        vm.warp(FIRST);
        vm.prank(UP);
        vesting.initiateExit();
        vm.warp(FIRST + 48 hours);

        // executeExit, then sweep, inside release.
        token.mint(address(vesting), AMOUNT / 2);
        token.configure(abi.encodeCall(vesting.executeExit, ()), false);
        vesting.release();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), guard);
        assertFalse(vesting.exited());
        token.mint(address(vesting), AMOUNT / 2);
        token.configure(abi.encodeCall(vesting.sweepToTreasury, ()), false);
        vesting.release();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), guard);
        assertEq(token.balanceOf(FOUNDATION), AMOUNT);

        // release inside executeExit.
        token.mint(address(vesting), 10);
        token.configure(abi.encodeCall(vesting.release, ()), false);
        vm.prank(UP);
        vesting.executeExit();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), guard);

        // release, then executeExit, inside sweep.
        token.mint(address(vesting), 10);
        vesting.sweepToTreasury();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), guard);
        token.mint(address(vesting), 10);
        token.configure(abi.encodeCall(vesting.executeExit, ()), false);
        vesting.sweepToTreasury();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), guard);
        assertEq(token.balanceOf(TREASURY), 30);
        assertEq(vesting.totalReleased(), AMOUNT);
    }

    function test_ReleaseWorksAfterDelayUntilExitExecutes() public {
        token.mint(address(vesting), AMOUNT * 2);
        vm.warp(FIRST - 48 hours);
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(FIRST + 1 days); // Delay elapsed, exit not executed.
        vesting.release();
        assertEq(token.balanceOf(FOUNDATION), AMOUNT);
        vm.prank(FOUNDATION);
        vesting.executeExit();
        assertEq(token.balanceOf(TREASURY), AMOUNT);
    }

    function test_PendingAndPreviousOwnersCannotUseExit() public {
        address next = address(0xCAFE);
        vm.startPrank(FOUNDATION);
        vesting.initiateExit();
        vesting.transferOwnership(next);
        vm.stopPrank();
        vm.warp(block.timestamp + 48 hours);
        bytes memory err = abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", next);
        vm.startPrank(next); // Nominated, not accepted.
        vm.expectRevert(err);
        vesting.initiateExit();
        vm.expectRevert(err);
        vesting.cancelExit();
        vm.expectRevert(err);
        vesting.executeExit();
        vesting.acceptOwnership();
        vm.stopPrank();
        err = abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", FOUNDATION);
        vm.startPrank(FOUNDATION);
        vm.expectRevert(err);
        vesting.cancelExit();
        vm.expectRevert(err);
        vesting.executeExit();
        vm.stopPrank();
        vm.prank(next);
        vesting.cancelExit();
        assertEq(vesting.exitExecutableAt(), 0);
    }

    function test_ExitAtUnlockSecondSendsUnreleasedInstallmentToTreasury() public {
        token.mint(address(vesting), AMOUNT * 25);
        vm.warp(FIRST - 48 hours);
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(FIRST);
        assertEq(vesting.releasable(), AMOUNT); // Unlocked but nobody released.
        vm.prank(FOUNDATION);
        vesting.executeExit();
        assertEq(token.balanceOf(TREASURY), AMOUNT * 25);
        assertEq(token.balanceOf(FOUNDATION), 0);
        assertEq(vesting.totalReleased(), 0);
        assertEq(vesting.releasable(), 0);
    }

    function test_ExitAfterFullScheduleThenSweepTopup() public {
        token.mint(address(vesting), AMOUNT * 25); // Exact funding.
        vm.warp(FINAL);
        vesting.release();
        assertEq(token.balanceOf(address(vesting)), 0);
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(block.timestamp + 48 hours);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.Exited(TREASURY, 0);
        vm.prank(FOUNDATION);
        vesting.executeExit();
        assertEq(token.balanceOf(TREASURY), 0);
        token.mint(address(vesting), 7);
        vesting.sweepToTreasury();
        assertEq(token.balanceOf(TREASURY), 7);
        assertEq(token.balanceOf(FOUNDATION), AMOUNT * 25);
        assertEq(vesting.totalReleased(), AMOUNT * 25);
    }

    function test_ExitWithEmptyBalanceStillCloses() public {
        _exit();
        assertTrue(vesting.exited());
        assertEq(token.balanceOf(TREASURY), 0);
    }

    function test_ExitCancelAndPendingGuards() public {
        vm.startPrank(FOUNDATION);
        vm.expectRevert(SuperformFoundationVesting.NO_PENDING_EXIT.selector);
        vesting.cancelExit();
        vm.expectRevert(SuperformFoundationVesting.NO_PENDING_EXIT.selector);
        vesting.executeExit();
        vesting.initiateExit();
        vm.expectRevert(SuperformFoundationVesting.EXIT_ALREADY_PENDING.selector);
        vesting.initiateExit();
        vesting.cancelExit();
        assertEq(vesting.exitExecutableAt(), 0);
        vm.warp(block.timestamp + 48 hours);
        vm.expectRevert(SuperformFoundationVesting.NO_PENDING_EXIT.selector);
        vesting.executeExit();
        vesting.initiateExit(); // Restarts the delay.
        assertEq(vesting.exitExecutableAt(), block.timestamp + 48 hours);
        vm.stopPrank();
        assertFalse(vesting.exited());
    }

    function test_ExitFunctionsAreOwnerOnly() public {
        bytes memory err = abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this));
        vm.expectRevert(err);
        vesting.initiateExit();
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(block.timestamp + 48 hours);
        vm.expectRevert(err);
        vesting.cancelExit();
        vm.expectRevert(err);
        vesting.executeExit();
    }

    function test_PendingExitSurvivesOwnershipHandover() public {
        token.mint(address(vesting), AMOUNT);
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.prank(FOUNDATION);
        vesting.transferOwnership(address(0xCAFE));
        vm.prank(address(0xCAFE));
        vesting.acceptOwnership();
        vm.warp(block.timestamp + 48 hours);
        vm.prank(FOUNDATION);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", FOUNDATION));
        vesting.executeExit();
        vm.prank(address(0xCAFE));
        vesting.executeExit();
        assertEq(token.balanceOf(TREASURY), AMOUNT);
    }

    function test_TransferFailuresRollbackBothOutflowPaths() public {
        vm.warp(FIRST);
        token.mint(address(vesting), AMOUNT);
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(FIRST + 48 hours);
        bytes memory releaseCall = abi.encodeCall(token.transfer, (FOUNDATION, AMOUNT));
        bytes memory exitCall = abi.encodeCall(token.transfer, (TREASURY, AMOUNT));
        vm.mockCall(UP, releaseCall, abi.encode(false));
        vm.mockCall(UP, exitCall, abi.encode(false));
        vm.expectRevert(abi.encodeWithSignature("SafeERC20FailedOperation(address)", UP));
        vesting.release();
        vm.prank(FOUNDATION);
        vm.expectRevert(abi.encodeWithSignature("SafeERC20FailedOperation(address)", UP));
        vesting.executeExit();
        vm.clearMockedCalls();
        vm.mockCallRevert(UP, releaseCall, abi.encodeWithSignature("TokenRestricted()"));
        vm.mockCallRevert(UP, exitCall, abi.encodeWithSignature("TokenRestricted()"));
        vm.expectRevert(bytes4(keccak256("TokenRestricted()")));
        vesting.release();
        vm.prank(FOUNDATION);
        vm.expectRevert(bytes4(keccak256("TokenRestricted()")));
        vesting.executeExit();
        vm.clearMockedCalls();
        assertEq(vesting.totalReleased(), 0);
        assertFalse(vesting.exited());
        assertEq(vesting.exitExecutableAt(), FIRST + 48 hours);
        assertEq(token.balanceOf(address(vesting)), AMOUNT);
        vesting.release();
        assertEq(vesting.totalReleased(), AMOUNT);
    }

    function test_TokenWithoutReturnDataSupported() public {
        vm.warp(FIRST);
        token.configure("", true);
        token.mint(address(vesting), AMOUNT * 2);
        vesting.release();
        _exit();
        assertEq(token.balanceOf(FOUNDATION), AMOUNT);
        assertEq(token.balanceOf(TREASURY), AMOUNT);
    }

    function test_ReentrancyRejectedAcrossBothOutflowPaths() public {
        // Token becomes owner so executeExit callbacks reach the guard, not onlyOwner.
        vm.prank(FOUNDATION);
        vesting.transferOwnership(UP);
        vm.prank(UP);
        vesting.acceptOwnership();
        vm.warp(FIRST);
        token.mint(address(vesting), 10);
        token.configure(abi.encodeCall(vesting.release, ()), false);
        vesting.release();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), abi.encodeWithSignature("ReentrancyGuardReentrantCall()"));
        token.mint(address(vesting), 10);
        vm.prank(UP);
        vesting.initiateExit();
        vm.warp(FIRST + 48 hours);
        token.configure(abi.encodeCall(vesting.executeExit, ()), false);
        vm.prank(UP);
        vesting.executeExit();
        assertFalse(token.callbackSucceeded());
        assertEq(token.callbackResult(), abi.encodeWithSignature("ReentrancyGuardReentrantCall()"));
        assertEq(token.balanceOf(TREASURY), 10);
        assertEq(token.balanceOf(FOUNDATION), 10);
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
        vm.stopPrank();
        assertEq(vesting.pendingOwner(), address(0));
        vm.prank(address(0xBEEF));
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(0xBEEF)));
        vesting.acceptOwnership();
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

    function testFuzz_ExitConservesFunds(uint256 timestamp, uint256 funding) public {
        timestamp = bound(timestamp, FIRST - 365 days, FINAL + 365 days);
        funding = bound(funding, 0, AMOUNT * 40);
        token.mint(address(vesting), funding);
        vm.warp(timestamp);
        if (vesting.releasable() != 0) vesting.release();
        uint256 released = vesting.totalReleased();
        _exit();
        assertLe(released, 244_139_285 ether);
        assertEq(token.balanceOf(FOUNDATION), released);
        assertEq(token.balanceOf(TREASURY), funding - released);
        assertEq(token.balanceOf(address(vesting)), 0);
    }

    function test_Events() public {
        vm.warp(FIRST);
        token.mint(address(vesting), AMOUNT * 2);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.Released(FOUNDATION, AMOUNT);
        vesting.release();
        vm.expectEmit(false, false, false, true, address(vesting));
        emit SuperformFoundationVesting.ExitInitiated(FIRST + 48 hours);
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.expectEmit(false, false, false, true, address(vesting));
        emit SuperformFoundationVesting.ExitCancelled();
        vm.prank(FOUNDATION);
        vesting.cancelExit();
        vm.prank(FOUNDATION);
        vesting.initiateExit();
        vm.warp(FIRST + 48 hours);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit SuperformFoundationVesting.Exited(TREASURY, AMOUNT);
        vm.prank(FOUNDATION);
        vesting.executeExit();
    }

    function test_ProductionConfiguration() public view {
        assertEq(vesting.TOKEN(), UP);
        assertEq(vesting.owner(), FOUNDATION);
        assertEq(vesting.RECIPIENT(), FOUNDATION);
        assertEq(vesting.TREASURY(), TREASURY);
        assertEq(vesting.INSTALLMENT_AMOUNT(), 9_765_571_400_000_000_000_000_000);
        assertEq(vesting.INSTALLMENT_COUNT(), 25);
        assertEq(vesting.FIRST_UNLOCK(), FIRST);
        assertEq(vesting.FINAL_UNLOCK(), FINAL);
        assertEq(vesting.FIRST_UNLOCK(), vesting.unlockTimestamp(0));
        assertEq(vesting.FINAL_UNLOCK(), vesting.unlockTimestamp(24));
        assertEq(vesting.EXIT_DELAY(), 48 hours);
        assertEq(vesting.EXIT_WINDOW(), 7 days);
        assertEq(vesting.totalReleased(), 0);
        assertEq(vesting.exitExecutableAt(), 0);
        assertFalse(vesting.exited());
    }
}
