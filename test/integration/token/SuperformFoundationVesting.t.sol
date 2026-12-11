// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { SuperformFoundationVesting } from "../../../src/token/SuperformFoundationVesting.sol";

/// @dev Run explicitly with ETHEREUM_RPC_URL. All deployments/transfers occur only inside the local fork.
contract SuperformFoundationVestingForkTest is Test {
    SuperformFoundationVesting internal vesting;
    IERC20Metadata internal token;
    address internal constant FOUNDATION = 0x7B1ef3016db22f65b40817b74705aB455Ad572D6;
    uint256 internal constant AMOUNT = 9_765_571.4 ether;

    function setUp() public {
        vm.createSelectFork(vm.envString("ETHEREUM_RPC_URL"), 26_599_858);
        assertEq(block.chainid, 1);
        vesting = new SuperformFoundationVesting();
        token = IERC20Metadata(vesting.TOKEN());
        assertEq(token.name(), "Superform");
        assertEq(token.symbol(), "UP");
        assertEq(token.decimals(), 18);
    }

    function testFork_ActualHolderFundingAndPartialRelease() public {
        // Uses the holder's real balance at the pinned block, without token storage overrides.
        uint256 beforeBalance = token.balanceOf(FOUNDATION);
        assertGe(beforeBalance, 1 ether);
        vm.prank(FOUNDATION);
        assertTrue(token.transfer(address(vesting), 1 ether));
        vm.expectRevert(SuperformFoundationVesting.NOTHING_TO_RELEASE.selector);
        vesting.release();
        vm.warp(1_799_539_200);
        vesting.release();
        assertEq(token.balanceOf(FOUNDATION), beforeBalance);
        assertEq(vesting.totalReleased(), 1 ether);
        assertEq(token.balanceOf(address(vesting)), 0);
    }

    function testFork_FullScheduleSurplusAndOwnerWithdrawal() public {
        // Synthetic funding balance ONLY; original UP bytecode and transfers remain unmodified.
        address funder = makeAddr("fork-funder");
        deal(address(token), funder, AMOUNT * 26);
        vm.prank(funder);
        assertTrue(token.transfer(address(vesting), AMOUNT * 26));
        uint256 beforeBalance = token.balanceOf(FOUNDATION);
        vm.warp(1_860_019_200); // December 2028: installment 24, still locked for owner withdrawals.
        vesting.release();
        assertEq(token.balanceOf(FOUNDATION) - beforeBalance, AMOUNT * 24);
        vm.prank(FOUNDATION);
        vm.expectRevert(SuperformFoundationVesting.VESTING_NOT_ENDED.selector);
        vesting.withdraw(1);
        vm.warp(1_862_697_600);
        vesting.release();
        assertEq(token.balanceOf(address(vesting)), AMOUNT);
        assertEq(vesting.totalReleased(), 244_139_285 ether);
        vm.prank(FOUNDATION);
        vesting.withdraw(AMOUNT / 2);
        assertEq(token.balanceOf(address(vesting)), AMOUNT / 2);
        deal(address(token), funder, AMOUNT);
        vm.prank(funder);
        assertTrue(token.transfer(address(vesting), AMOUNT));
        assertEq(vesting.releasable(), 0);
    }
}
