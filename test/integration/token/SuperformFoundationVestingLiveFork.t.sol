// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { SuperformFoundationVesting } from "../../../src/token/SuperformFoundationVesting.sol";

/// @title SuperformFoundationVestingLiveForkTest
/// @notice Two-year simulation against the DEPLOYED prod contract on Ethereum, funded with the treasury's real UP.
/// @dev Nothing is deployed with `new` and no balance is dealt: the treasury moves the full 244,139,285 UP from its
///      own balance, then time is warped through all 25 unlocks. Run with ETHEREUM_RPC_URL. Everything happens only
///      inside the local fork.
contract SuperformFoundationVestingLiveForkTest is Test {
    /// @dev Deployed 2026-12-14, tx 0x8efc21bc9c5e7bb33a49e4ad0b0060c0aea3e20c34ea09e06293f280763bd3ce (block 26629631)
    SuperformFoundationVesting internal constant VESTING =
        SuperformFoundationVesting(0x91D239Ad4CdEBB6e8F515e1aa79a2D3D0B3084B8);
    uint256 internal constant FORK_BLOCK = 26_629_647;

    address internal constant UP = 0x1D926bbE67425C9F507b9A0E8030eEdc7880BF33;
    address internal constant RECIPIENT = 0x7B1ef3016db22f65b40817b74705aB455Ad572D6; // also the owner
    address internal constant TREASURY = 0x0027Eea9e867845182c407d51adcaE77fb906cE2;

    uint256 internal constant INSTALLMENT = 9_765_571.4 ether;
    uint256 internal constant TOTAL = 244_139_285 ether;
    uint256 internal constant COUNT = 25;

    IERC20Metadata internal up = IERC20Metadata(UP);
    address internal keeper = makeAddr("anyone");

    event Released(address indexed recipient, uint256 amount);

    function setUp() public {
        vm.createSelectFork(vm.envString("ETHEREUM_RPC_URL"), FORK_BLOCK);

        // The live contract is the reviewed build, untouched and unfunded
        assertEq(
            keccak256(address(VESTING).code),
            keccak256(vm.getDeployedCode("SuperformFoundationVesting.sol:SuperformFoundationVesting")),
            "deployed runtime == source build"
        );
        assertEq(VESTING.owner(), RECIPIENT, "owner");
        assertEq(VESTING.pendingOwner(), address(0), "no pending owner");
        assertEq(VESTING.totalReleased(), 0, "nothing released");
        assertEq(VESTING.exitExecutableAt(), 0, "no exit pending");
        assertFalse(VESTING.exited(), "not exited");
        assertEq(up.balanceOf(address(VESTING)), 0, "unfunded");
        assertEq(INSTALLMENT * COUNT, TOTAL, "installments add up to the total");
        assertGe(up.balanceOf(TREASURY), TOTAL, "treasury can fund the full amount");
    }

    /*//////////////////////////////////////////////////////////////
                          FULL TWO-YEAR SCHEDULE
    //////////////////////////////////////////////////////////////*/

    /// @notice Fund in full now, then release on every unlock for two years: exact amounts, nothing early, zero dust
    function testLiveFork_FullSchedule_MonthByMonth() public {
        _fundFromTreasury(TOTAL);
        uint256 recipientStart = up.balanceOf(RECIPIENT);

        // Nothing before the first unlock
        assertEq(VESTING.releasable(), 0);
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        VESTING.release();

        uint256 prevUnlock;
        for (uint256 i; i < COUNT; ++i) {
            uint256 unlock = VESTING.unlockTimestamp(i);
            _assertTenthMidnightUtc(unlock, i);
            if (i > 0) {
                assertGt(unlock, prevUnlock, "unlocks increase");
                uint256 gapDays = (unlock - prevUnlock) / 1 days;
                assertTrue(gapDays >= 28 && gapDays <= 31, "one calendar month apart");
            }
            prevUnlock = unlock;

            // One second before: nothing new
            vm.warp(unlock - 1);
            assertEq(VESTING.releasable(), 0, "nothing early");
            vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
            VESTING.release();

            // At the unlock: exactly one installment, to the fixed recipient, by anyone
            vm.warp(unlock);
            assertEq(VESTING.releasable(), INSTALLMENT, "one installment");
            vm.expectEmit(true, false, false, true, address(VESTING));
            emit Released(RECIPIENT, INSTALLMENT);
            vm.prank(keeper);
            VESTING.release();

            assertEq(VESTING.totalReleased(), (i + 1) * INSTALLMENT, "cumulative released");
            assertEq(up.balanceOf(RECIPIENT) - recipientStart, (i + 1) * INSTALLMENT, "recipient received");
            assertEq(up.balanceOf(address(VESTING)), TOTAL - (i + 1) * INSTALLMENT, "remaining balance");
            assertEq(up.balanceOf(keeper), 0, "caller gets nothing");
        }

        assertEq(block.timestamp, VESTING.FINAL_UNLOCK(), "ends on Jan 10 2029");
        assertEq(VESTING.totalReleased(), TOTAL, "everything released");
        assertEq(up.balanceOf(address(VESTING)), 0, "no dust left");

        // Long after the end: nothing more, ever
        vm.warp(block.timestamp + 5 * 365 days);
        assertEq(VESTING.releasable(), 0);
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        VESTING.release();
    }

    /// @notice Nobody calls release for a year: one call catches up exactly; the rest still flows on schedule
    function testLiveFork_MissedMonths_CatchUpInOneCall() public {
        _fundFromTreasury(TOTAL);
        uint256 recipientStart = up.balanceOf(RECIPIENT);

        vm.warp(VESTING.unlockTimestamp(11) + 3 days); // Dec 13 2027: 12 installments due
        VESTING.release();
        assertEq(up.balanceOf(RECIPIENT) - recipientStart, 12 * INSTALLMENT, "12 installments at once");

        vm.warp(VESTING.unlockTimestamp(12) - 1);
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        VESTING.release();

        vm.warp(VESTING.FINAL_UNLOCK());
        VESTING.release();
        assertEq(up.balanceOf(RECIPIENT) - recipientStart, TOTAL, "full amount");
        assertEq(up.balanceOf(address(VESTING)), 0);
    }

    /// @notice Funding arrives late (after month 5): the first release pays everything already due
    function testLiveFork_LateFunding_PaysBacklog() public {
        vm.warp(VESTING.unlockTimestamp(4) + 1 days);
        assertEq(VESTING.releasable(), 0, "unfunded: nothing releasable");

        _fundFromTreasury(TOTAL);
        assertEq(VESTING.releasable(), 5 * INSTALLMENT, "backlog of 5");
        VESTING.release();
        assertEq(VESTING.totalReleased(), 5 * INSTALLMENT);
    }

    /// @notice Partial funding caps releases at the balance; topping up later restores the schedule
    function testLiveFork_PartialFunding_ThenTopUp() public {
        _fundFromTreasury(INSTALLMENT * 3);

        vm.warp(VESTING.unlockTimestamp(5)); // 6 due, 3 funded
        VESTING.release();
        assertEq(VESTING.totalReleased(), 3 * INSTALLMENT, "capped by balance");

        _fundFromTreasury(TOTAL - 3 * INSTALLMENT);
        VESTING.release();
        assertEq(VESTING.totalReleased(), 6 * INSTALLMENT, "caught up after top-up");

        vm.warp(VESTING.FINAL_UNLOCK());
        VESTING.release();
        assertEq(VESTING.totalReleased(), TOTAL);
        assertEq(up.balanceOf(address(VESTING)), 0);
    }

    /// @notice Over-funding: the surplus is never released; only the exit (to the treasury) recovers it
    function testLiveFork_OverFunding_SurplusOnlyViaExit() public {
        uint256 surplus = 1000 ether;
        _fundFromTreasury(TOTAL + surplus);

        vm.warp(VESTING.FINAL_UNLOCK());
        VESTING.release();
        assertEq(VESTING.totalReleased(), TOTAL, "release capped at the schedule");
        assertEq(up.balanceOf(address(VESTING)), surplus, "surplus stays");
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        VESTING.release();

        uint256 treasuryBefore = up.balanceOf(TREASURY);
        _exit();
        assertEq(up.balanceOf(TREASURY) - treasuryBefore, surplus, "exit returns the surplus");
    }

    /*//////////////////////////////////////////////////////////////
                              EMERGENCY EXIT
    //////////////////////////////////////////////////////////////*/

    /// @notice Exit after year one: the unreleased half goes back to the treasury, the contract closes for good
    function testLiveFork_ExitAfterYearOne_ReturnsRemainderToTreasury() public {
        _fundFromTreasury(TOTAL);

        vm.warp(VESTING.unlockTimestamp(12));
        VESTING.release();
        assertEq(VESTING.totalReleased(), 13 * INSTALLMENT);

        vm.prank(RECIPIENT);
        VESTING.initiateExit();

        // Releases keep working while the exit is pending
        vm.warp(VESTING.unlockTimestamp(13));
        VESTING.release();
        assertEq(VESTING.totalReleased(), 14 * INSTALLMENT, "release during pending exit");

        // Re-initiate (the first one is still in its window, so cancel first), then execute after 48h
        vm.prank(RECIPIENT);
        VESTING.cancelExit();
        vm.prank(RECIPIENT);
        VESTING.initiateExit();
        vm.warp(block.timestamp + VESTING.EXIT_DELAY());

        uint256 treasuryBefore = up.balanceOf(TREASURY);
        vm.prank(RECIPIENT);
        VESTING.executeExit();

        assertEq(up.balanceOf(TREASURY) - treasuryBefore, TOTAL - 14 * INSTALLMENT, "remainder to treasury");
        assertEq(up.balanceOf(address(VESTING)), 0);
        assertTrue(VESTING.exited());

        vm.warp(VESTING.FINAL_UNLOCK());
        assertEq(VESTING.releasable(), 0, "closed");
        vm.expectRevert(SuperformFoundationVesting.VESTING_EXITED.selector);
        VESTING.release();
        vm.prank(RECIPIENT);
        vm.expectRevert(SuperformFoundationVesting.VESTING_EXITED.selector);
        VESTING.initiateExit();

        // UP sent afterwards is swept back to the treasury by anyone
        _fundFromTreasury(INSTALLMENT);
        treasuryBefore = up.balanceOf(TREASURY);
        vm.prank(keeper);
        VESTING.sweepToTreasury();
        assertEq(up.balanceOf(TREASURY) - treasuryBefore, INSTALLMENT, "sweep");
    }

    /// @notice The exit must wait 48h, expires after the 7-day window, and only the owner can drive it
    function testLiveFork_ExitTimingAndAccess() public {
        _fundFromTreasury(TOTAL);

        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, keeper));
        VESTING.initiateExit();

        vm.prank(RECIPIENT);
        VESTING.initiateExit();
        uint256 executableAt = VESTING.exitExecutableAt();

        vm.warp(executableAt - 1);
        vm.prank(RECIPIENT);
        vm.expectRevert(SuperformFoundationVesting.EXIT_DELAY_NOT_ELAPSED.selector);
        VESTING.executeExit();

        vm.warp(executableAt + VESTING.EXIT_WINDOW() + 1);
        vm.prank(RECIPIENT);
        vm.expectRevert(SuperformFoundationVesting.EXIT_EXPIRED.selector);
        VESTING.executeExit();

        // Expired exit can be replaced directly; the funds were never at risk
        vm.prank(RECIPIENT);
        VESTING.initiateExit();
        assertEq(up.balanceOf(address(VESTING)), TOTAL, "untouched");
    }

    /// @notice Ownership moves only via the two-step flow; the payees never change
    function testLiveFork_OwnershipHandover_PayeesFixed() public {
        _fundFromTreasury(TOTAL);
        address newOwner = makeAddr("newOwner");

        vm.prank(RECIPIENT);
        VESTING.transferOwnership(newOwner);
        assertEq(VESTING.owner(), RECIPIENT, "not until accepted");
        vm.prank(newOwner);
        VESTING.acceptOwnership();
        assertEq(VESTING.owner(), newOwner);

        vm.prank(RECIPIENT);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, RECIPIENT));
        VESTING.initiateExit();

        vm.prank(newOwner);
        vm.expectRevert(SuperformFoundationVesting.RENOUNCE_OWNERSHIP_DISABLED.selector);
        VESTING.renounceOwnership();

        // Releases still go to the hardcoded recipient, exits still to the hardcoded treasury
        uint256 recipientBefore = up.balanceOf(RECIPIENT);
        vm.warp(VESTING.FIRST_UNLOCK());
        VESTING.release();
        assertEq(up.balanceOf(RECIPIENT) - recipientBefore, INSTALLMENT);

        uint256 treasuryBefore = up.balanceOf(TREASURY);
        vm.prank(newOwner);
        VESTING.initiateExit();
        vm.warp(block.timestamp + VESTING.EXIT_DELAY());
        vm.prank(newOwner);
        VESTING.executeExit();
        assertEq(up.balanceOf(TREASURY) - treasuryBefore, TOTAL - INSTALLMENT);
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev Moves real UP from the treasury's balance (no deal)
    function _fundFromTreasury(uint256 amount) internal {
        uint256 before = up.balanceOf(address(VESTING));
        vm.prank(TREASURY);
        assertTrue(up.transfer(address(VESTING), amount));
        assertEq(up.balanceOf(address(VESTING)) - before, amount, "UP transfer is exact (no fee on transfer)");
    }

    function _exit() internal {
        vm.prank(RECIPIENT);
        VESTING.initiateExit();
        vm.warp(block.timestamp + VESTING.EXIT_DELAY());
        vm.prank(RECIPIENT);
        VESTING.executeExit();
    }

    /// @dev Unlock i must be the 10th of month (Jan 2027 + i) at 00:00:00 UTC
    function _assertTenthMidnightUtc(uint256 ts, uint256 i) internal pure {
        assertEq(ts % 1 days, 0, "midnight UTC");
        (uint256 y, uint256 m, uint256 d) = _civil(ts / 1 days);
        assertEq(d, 10, "10th of the month");
        assertEq(y * 12 + (m - 1), 2027 * 12 + i, "consecutive months from Jan 2027");
    }

    /// @dev days since 1970-01-01 -> (year, month, day), Howard Hinnant's civil_from_days
    function _civil(uint256 z) internal pure returns (uint256 y, uint256 m, uint256 d) {
        z += 719_468;
        uint256 era = z / 146_097;
        uint256 doe = z - era * 146_097;
        uint256 yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
        y = yoe + era * 400;
        uint256 doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
        uint256 mp = (5 * doy + 2) / 153;
        d = doy - (153 * mp + 2) / 5 + 1;
        m = mp < 10 ? mp + 3 : mp - 9;
        if (m <= 2) y += 1;
    }
}
