// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import { BaseHook } from "../../../../../src/hooks/BaseHook.sol";
import { UpdateRedeemNestVaultHook } from "../../../../../src/hooks/vaults/nest/UpdateRedeemNestVaultHook.sol";
import { INestVault } from "../../../../../src/vendor/vaults/nest/INestVault.sol";
import {
    ISuperHook,
    ISuperHookResult,
    ISuperHookInspector,
    ISuperHookInflowOutflow,
    ISuperHookOutflow,
    ISuperHookContextAware
} from "../../../../../src/interfaces/ISuperHook.sol";
import { HookSubTypes } from "../../../../../src/libraries/HookSubTypes.sol";
import { MockERC20 } from "../../../../mocks/MockERC20.sol";
import { BytesLib } from "../../../../../src/vendor/BytesLib.sol";
import { MockNestVault, NestPreExecuteReenterer } from "../../../../mocks/NestMocks.sol";

/// @title UpdateRedeemNestVaultHookTest
/// @notice SUP-22110: resize or cancel a pending Nest redeem request. The 148-byte layout, the pending and
///         claimable amounts a resize must be sized against, and the partial fill that makes a stale resize revert.
contract UpdateRedeemNestVaultHookTest is Test {
    UpdateRedeemNestVaultHook internal hook;
    MockERC20 internal nopal;
    MockNestVault internal vault;

    address internal account = address(0xACC0);

    uint256 internal constant REQUESTED = 1000e6;

    function setUp() public {
        hook = new UpdateRedeemNestVaultHook();
        nopal = new MockERC20("Nest OPAL", "nOPAL", 6);
        vault = new MockNestVault(nopal);

        nopal.mint(account, REQUESTED);
        vm.startPrank(account);
        nopal.approve(address(vault), REQUESTED);
        vault.requestRedeem(REQUESTED, account, account);
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/
    function _data(
        address yieldSource,
        uint256 newPending,
        uint256 expectedPending,
        uint256 expectedClaimable
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(bytes32(0), yieldSource, newPending, expectedPending, expectedClaimable);
    }

    function _data(
        uint256 newPending,
        uint256 expectedPending,
        uint256 expectedClaimable
    )
        internal
        view
        returns (bytes memory)
    {
        return _data(address(vault), newPending, expectedPending, expectedClaimable);
    }

    /// @dev Nothing is claimable after `setUp`
    function _data(uint256 newPending, uint256 expectedPending) internal view returns (bytes memory) {
        return _data(newPending, expectedPending, 0);
    }

    function _run(bytes memory data) internal {
        _runAs(account, data);
    }

    function _runAs(address who, bytes memory data) internal {
        vm.startPrank(who);
        hook.setExecutionContext(who);
        Execution[] memory all = hook.build(address(0), who, data);
        for (uint256 i; i < all.length; ++i) {
            assertEq(all[i].value, 0, "no execution carries value");
            (bool ok,) = all[i].target.call{ value: all[i].value }(all[i].callData);
            assertTrue(ok, "execution failed");
        }
        vm.stopPrank();
    }

    /// @dev Mints `shares` to `owner` and queues them for `controller`
    function _request(address owner, address controller, uint256 shares) internal {
        nopal.mint(owner, shares);
        vm.startPrank(owner);
        nopal.approve(address(vault), shares);
        vault.requestRedeem(shares, controller, owner);
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                                 METADATA
    //////////////////////////////////////////////////////////////*/
    function test_Constructor() public view {
        assertEq(uint256(hook.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
        assertEq(hook.subtype(), HookSubTypes.CANCEL_REDEEM_REQUEST);
        assertEq(hook.name(), "Update Redeem Nest Vault");
        assertEq(hook.description(), "Reduces or cancels a pending redeem request on a Nest vault");
    }

    /// @dev The vault is unverified, so the selector is the only tie to the deployed contract
    function test_UpdateRedeemSelector_MatchesTheDeployedVault() public pure {
        assertEq(INestVault.updateRedeem.selector, bytes4(0x2df1360c));
    }

    function test_DataLength() public view {
        assertEq(_data(1, 2, 3).length, 148);
    }

    /*//////////////////////////////////////////////////////////////
                                 BUILD
    //////////////////////////////////////////////////////////////*/
    function test_Build_Resize_WhenPendingMatches() public view {
        Execution[] memory all = hook.build(address(0), account, _data(400e6, REQUESTED));
        assertEq(all.length, 3);
        assertEq(all[0].value, 0);
        assertEq(all[2].value, 0);
        assertEq(all[1].target, address(vault));
        assertEq(all[1].value, 0);
        assertEq(all[1].callData, abi.encodeCall(INestVault.updateRedeem, (400e6, account, account)));
    }

    function test_Build_Cancel_IgnoresBothExpectedValues() public view {
        Execution[] memory all = hook.build(address(0), account, _data(0, REQUESTED + 123, 456));
        assertEq(all[1].target, address(vault));
        assertEq(all[1].callData, abi.encodeCall(INestVault.updateRedeem, (0, account, account)));
    }

    function test_Build_RevertIf_ZeroVault() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(address(0), account, _data(address(0), 400e6, REQUESTED, 0));
    }

    function test_Build_RevertIf_NothingPending() public {
        address idle = address(0x1D1E);
        vm.expectRevert(UpdateRedeemNestVaultHook.NO_PENDING_REDEEM.selector);
        hook.build(address(0), idle, _data(400e6, REQUESTED));

        vm.expectRevert(UpdateRedeemNestVaultHook.NO_PENDING_REDEEM.selector);
        hook.build(address(0), idle, _data(0, 0));
    }

    function test_Build_RevertIf_PendingBelowExpected() public {
        vm.expectRevert(
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, REQUESTED, REQUESTED + 1)
        );
        hook.build(address(0), account, _data(400e6, REQUESTED + 1));
    }

    /// @notice Pending above the expected value is accepted: only a fall in pending can mean a fill
    function test_Build_Resize_WhenPendingAboveExpected() public view {
        Execution[] memory all = hook.build(address(0), account, _data(400e6, 900e6));
        assertEq(all[1].callData, abi.encodeCall(INestVault.updateRedeem, (400e6, account, account)));
    }

    function test_Build_RevertIf_ClaimableMismatch() public {
        vm.expectRevert(abi.encodeWithSelector(UpdateRedeemNestVaultHook.CLAIMABLE_REDEEM_MISMATCH.selector, 0, 1));
        hook.build(address(0), account, _data(400e6, REQUESTED, 1));
    }

    /// @notice The pending check runs before the claimable check
    function test_Build_RevertIf_BothMismatch_ReportsPendingFirst() public {
        vm.expectRevert(
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, REQUESTED, REQUESTED + 1)
        );
        hook.build(address(0), account, _data(400e6, REQUESTED + 1, 1));
    }

    function test_Build_RevertIf_NotAReduction() public {
        // the same value would be a silent no-op on Nest
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        hook.build(address(0), account, _data(REQUESTED, REQUESTED));

        // Nest cannot increase a request
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        hook.build(address(0), account, _data(REQUESTED + 1, REQUESTED));
    }

    /*//////////////////////////////////////////////////////////////
                             INSPECT AND SIZING
    //////////////////////////////////////////////////////////////*/
    function test_Inspect_CommitsTheVaultOnly() public view {
        assertEq(hook.inspect(_data(400e6, REQUESTED)), abi.encodePacked(address(vault)));
        assertEq(hook.inspect(_data(400e6, REQUESTED)), hook.inspect(_data(0, 7, 9)));
    }

    function test_Sizeless() public view {
        bytes memory data = _data(400e6, REQUESTED);
        assertEq(hook.decodeAmounts(data).length, 0);
        assertEq(hook.amountRoles(data).length, 0);
    }

    function test_SupportsInterface_DecodeOnly() public view {
        assertTrue(hook.supportsInterface(type(ISuperHookInflowOutflow).interfaceId));
        assertFalse(hook.supportsInterface(type(ISuperHookOutflow).interfaceId));
        assertTrue(hook.supportsInterface(type(IERC165).interfaceId));
        assertTrue(hook.supportsInterface(type(ISuperHook).interfaceId));
    }

    /*//////////////////////////////////////////////////////////////
                                 EXECUTION
    //////////////////////////////////////////////////////////////*/
    function test_Execute_ResizeDown_ReturnsTheDelta() public {
        _run(_data(400e6, REQUESTED));

        assertEq(vault.pending(account), 400e6);
        assertEq(nopal.balanceOf(account), 600e6);
        assertEq(hook.getOutAmount(account), 600e6);
        assertEq(hook.getOutToken(account), address(nopal));
    }

    function test_Execute_CancelToZero_ReturnsEverythingPending() public {
        _run(_data(0, 0));

        assertEq(vault.pending(account), 0);
        assertEq(nopal.balanceOf(account), REQUESTED);
        assertEq(hook.getOutAmount(account), REQUESTED);
        assertEq(hook.getOutToken(account), address(nopal));
    }

    /// @notice The case the guard exists for. 1000 requested, 400 fulfilled, intent was "leave 500 pending".
    /// @dev Nest itself accepts `updateRedeem(500)` here, which would exit 900 instead of the intended 500.
    function test_PartialFillBeforeResize_StaleIntentReverts_ReconciledOneReducesOnlyPending() public {
        vault.fulfil(account, 400e6);
        assertEq(vault.pending(account), 600e6);
        assertEq(vault.claimable(account), 400e6);

        // sized against the pre-fill pending: refused by the hook, although Nest would take it
        vm.expectRevert(
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, 600e6, REQUESTED)
        );
        hook.build(address(0), account, _data(500e6, REQUESTED, 0));

        // reconciled: 400 already exits, so 100 more keeps the total at 500
        _run(_data(100e6, 600e6, 400e6));

        assertEq(vault.pending(account), 100e6, "only the remaining pending shares are reduced");
        assertEq(vault.claimable(account), 400e6, "claimable is unchanged");
        assertEq(nopal.balanceOf(account), 500e6);
        assertEq(hook.getOutAmount(account), 500e6);
    }

    function test_PartialFillBeforeCancel_ReturnsOnlyWhatIsStillPending() public {
        vault.fulfil(account, 400e6);

        _run(_data(0, REQUESTED, 0)); // stale expected values do not block a cancel

        assertEq(vault.pending(account), 0);
        assertEq(vault.claimable(account), 400e6, "claimable is unchanged");
        assertEq(hook.getOutAmount(account), 600e6);
    }

    function test_FullFillBeforeCancel_Reverts() public {
        vault.fulfil(account, REQUESTED);

        vm.expectRevert(UpdateRedeemNestVaultHook.NO_PENDING_REDEEM.selector);
        hook.build(address(0), account, _data(0, 0));
    }

    /*//////////////////////////////////////////////////////////////
                             BUILD: FUZZ AND BOUNDARIES
    //////////////////////////////////////////////////////////////*/
    /// @notice Pending and claimable are read for request id 0 and for the account, and the call carries no value
    function test_Build_ReadsPendingAndClaimableForRequestIdZero() public {
        vm.expectCall(address(vault), abi.encodeCall(INestVault.pendingRedeemRequest, (0, account)));
        vm.expectCall(address(vault), abi.encodeCall(INestVault.claimableRedeemRequest, (0, account)));
        Execution[] memory all = hook.build(address(0), account, _data(400e6, REQUESTED));
        for (uint256 i; i < all.length; ++i) {
            assertEq(all[i].value, 0, "no execution carries value");
        }
    }

    /// @notice The out amount is the shares returned, not the account's share balance: shares it already held
    ///         are not counted
    function test_Execute_OutAmountIsADelta_NotTheBalance() public {
        nopal.mint(account, 7e6);

        _run(_data(400e6, REQUESTED));

        assertEq(nopal.balanceOf(account), 607e6);
        assertEq(hook.getOutAmount(account), 600e6);
    }

    /// @notice The two smallest steps: one unit less than pending, and one unit left pending
    function test_Execute_Resize_Edges() public {
        _run(_data(REQUESTED - 1, REQUESTED));
        assertEq(vault.pending(account), REQUESTED - 1);
        assertEq(hook.getOutAmount(account), 1);
        assertEq(nopal.balanceOf(account), 1);

        _run(_data(1, REQUESTED - 1));
        assertEq(vault.pending(account), 1);
        assertEq(hook.getOutAmount(account), REQUESTED - 2);
        assertEq(nopal.balanceOf(account), REQUESTED - 1);
    }

    /// @notice The build succeeds iff it is a cancel of something pending, or a strict reduction where pending
    ///         has not fallen below the expected value and claimable equals the expected value. Every other
    ///         combination reverts with one exact error, checked in this order: NO_PENDING_REDEEM,
    ///         PENDING_REDEEM_MISMATCH(pending, expected), CLAIMABLE_REDEEM_MISMATCH(claimable, expected),
    ///         AMOUNT_NOT_VALID. A successful one returns exactly `pending - newPending` and leaves claimable alone.
    /// @dev `shape` steers the raw inputs onto the interesting relations, which uniform values would never hit
    function testFuzz_Build_SucceedsIffCancelOrReductionWithoutAFill(
        uint256 pending,
        uint256 newPending,
        uint256 expected,
        uint256 claimed,
        uint256 expectedClaimable,
        uint8 shape
    )
        public
    {
        address who = address(0xF022);
        pending = shape % 7 == 0 ? 0 : bound(pending, 1, 1e30);
        claimed = bound(claimed, 0, 1e30);

        if (shape % 5 == 0) newPending = 0;
        else if (shape % 5 == 1) newPending = bound(newPending, 0, pending);
        else if (shape % 5 == 2) newPending = pending == 0 ? 0 : pending - 1;
        else if (shape % 5 == 3) newPending = pending;

        if (shape % 3 == 1) expected = pending;
        else if (shape % 3 == 2) expected = bound(expected, 0, pending);

        if (shape % 2 == 0) expectedClaimable = claimed;

        if (pending + claimed != 0) _request(who, who, pending + claimed);
        if (claimed != 0) vault.fulfil(who, claimed);
        assertEq(vault.pending(who), pending);
        assertEq(vault.claimable(who), claimed);

        bytes memory data = _data(address(vault), newPending, expected, expectedClaimable);
        bool succeeds = pending > 0
            && (newPending == 0 || (pending >= expected && claimed == expectedClaimable && newPending < pending));

        if (!succeeds) {
            if (pending == 0) {
                vm.expectRevert(UpdateRedeemNestVaultHook.NO_PENDING_REDEEM.selector);
            } else if (pending < expected) {
                vm.expectRevert(
                    abi.encodeWithSelector(
                        UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, pending, expected
                    )
                );
            } else if (claimed != expectedClaimable) {
                vm.expectRevert(
                    abi.encodeWithSelector(
                        UpdateRedeemNestVaultHook.CLAIMABLE_REDEEM_MISMATCH.selector, claimed, expectedClaimable
                    )
                );
            } else {
                vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
            }
            hook.build(address(0), who, data);
            return;
        }

        Execution[] memory all = hook.build(address(0), who, data);
        assertEq(all[1].callData, abi.encodeCall(INestVault.updateRedeem, (newPending, who, who)));

        _runAs(who, data);
        assertEq(vault.pending(who), newPending);
        assertEq(vault.claimable(who), claimed, "claimable is unchanged");
        assertEq(hook.getOutAmount(who), pending - newPending);
        assertEq(nopal.balanceOf(who), pending - newPending);
        assertEq(hook.getOutToken(who), address(nopal));
    }

    /// @notice The data must be exactly 148 bytes, for a cancel and a resize alike: the old 116-byte layout, an
    ///         84-byte cancel without the expected words, one byte short, trailing bytes and empty data all revert
    ///         with the hook's own error before anything is decoded
    function test_Build_RevertIf_DataLengthIsNot148() public {
        bytes memory full = _data(400e6, REQUESTED);
        bytes[] memory bad = new bytes[](6);
        bad[0] = abi.encodePacked(bytes32(0), address(vault), uint256(0));
        bad[1] = abi.encodePacked(bytes32(0), address(vault), uint256(400e6), REQUESTED);
        bad[2] = BytesLib.slice(full, 0, 147);
        bad[3] = abi.encodePacked(full, hex"00");
        bad[4] = abi.encodePacked(_data(0, 0), hex"deadbeef");
        bad[5] = "";

        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(UpdateRedeemNestVaultHook.INVALID_DATA_LENGTH.selector);
            hook.build(address(0), account, bad[i]);
        }
    }

    /// @notice The ERC-165 surface beyond sizing: result and inspector are advertised, the invalid id and
    ///         ISuperHookContextAware (which this hook does not implement) are not
    function test_SupportsInterface_ResultAndInspectorOnly() public view {
        assertTrue(hook.supportsInterface(type(ISuperHookResult).interfaceId));
        assertTrue(hook.supportsInterface(type(ISuperHookInspector).interfaceId));
        assertFalse(hook.supportsInterface(0xffffffff));
        assertFalse(hook.supportsInterface(type(ISuperHookContextAware).interfaceId));
    }

    /*//////////////////////////////////////////////////////////////
                             THIRD PARTIES AND KNOWN LIMITS
    //////////////////////////////////////////////////////////////*/
    /// @dev The mock refuses a caller that is neither controller nor owner, as measured on Arc
    function test_Mock_UpdateRedeem_RevertIf_CallerIsNeitherControllerNorOwner() public {
        vm.prank(address(0x5712A));
        vm.expectRevert(MockNestVault.Unauthorized.selector);
        vault.updateRedeem(0, account, account);
    }

    /// @notice Any share holder can add to another controller's pending. A stranger adding one unit does not
    ///         block a resize signed against the old pending: the unit is returned with the reduction.
    function test_ThirdPartyDust_DoesNotBlockResize() public {
        address stranger = address(0x5712A);
        _request(stranger, account, 1);
        assertEq(vault.pending(account), REQUESTED + 1);

        _run(_data(400e6, REQUESTED));

        assertEq(vault.pending(account), 400e6);
        assertEq(nopal.balanceOf(account), 600e6 + 1, "the dust comes back to the account");
        assertEq(nopal.balanceOf(stranger), 0);
        assertEq(hook.getOutAmount(account), 600e6 + 1);
    }

    function test_ThirdPartyDust_DoesNotBlockCancel() public {
        _request(address(0x5712A), account, 1);

        _run(_data(0, REQUESTED));

        assertEq(vault.pending(account), 0);
        assertEq(hook.getOutAmount(account), REQUESTED + 1);
    }

    /// @notice 1000 requested, 400 fulfilled, 400 requested again: pending is 1000 once more, but claimable rose
    ///         from 0 to 400, so a resize sized against the first state is refused
    function test_FillThenReRequestToTheSamePending_Reverts() public {
        vault.fulfil(account, 400e6);
        _request(account, account, 400e6);
        assertEq(vault.pending(account), REQUESTED, "same number as when the intent was sized");
        assertEq(vault.claimable(account), 400e6);

        vm.expectRevert(abi.encodeWithSelector(UpdateRedeemNestVaultHook.CLAIMABLE_REDEEM_MISMATCH.selector, 400e6, 0));
        hook.build(address(0), account, _data(500e6, REQUESTED, 0));
    }

    /// @notice A stranger's dust cannot hide a fill: pending is back at 1000, but claimable moved
    function test_FillThenThirdPartyTopUp_Reverts() public {
        vault.fulfil(account, 400e6);
        _request(address(0x5712A), account, 400e6);
        assertEq(vault.pending(account), REQUESTED);

        vm.expectRevert(abi.encodeWithSelector(UpdateRedeemNestVaultHook.CLAIMABLE_REDEEM_MISMATCH.selector, 400e6, 0));
        hook.build(address(0), account, _data(500e6, REQUESTED, 0));
    }

    /// @notice A partial claim lowers claimable, so a resize sized before it is refused; one sized after passes
    function test_PartialClaimBeforeResize_Reverts_ReconciledPasses() public {
        vault.fulfil(account, 400e6);
        vault.claim(account, 150e6);

        vm.expectRevert(
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.CLAIMABLE_REDEEM_MISMATCH.selector, 250e6, 400e6)
        );
        hook.build(address(0), account, _data(100e6, 600e6, 400e6));

        _run(_data(100e6, 600e6, 250e6));
        assertEq(vault.pending(account), 100e6);
        assertEq(vault.claimable(account), 250e6, "claimable is unchanged");
        assertEq(hook.getOutAmount(account), 500e6);
    }

    /// @notice Pins documented behaviour: the account adding to its own request without a fill raises pending,
    ///         which the guard accepts, so a resize to the signed total also returns the addition
    function test_OwnTopUpWithoutFill_ResizeReturnsTheAddition() public {
        _request(account, account, 200e6);
        assertEq(vault.pending(account), REQUESTED + 200e6);

        _run(_data(400e6, REQUESTED));

        assertEq(vault.pending(account), 400e6, "pending is the signed total");
        assertEq(hook.getOutAmount(account), 800e6, "the 600 reduction plus the 200 added");
    }

    /// @notice A cancel built with expected values that would fail a resize still goes through
    function test_Cancel_WithMismatchedExpectedValues_StillCancels() public {
        vault.fulfil(account, 400e6);
        _request(address(0x5712A), account, 1);

        _run(_data(0, REQUESTED + 1e6, 7));

        assertEq(vault.pending(account), 0);
        assertEq(vault.claimable(account), 400e6, "claimable is unchanged");
        assertEq(hook.getOutAmount(account), 600e6 + 1);
    }

    /// @notice Known limitation. A fill, then the account claiming it and requesting the same amount again,
    ///         restores both pending and claimable, so a stale resize passes. Only the account can claim, so this
    ///         needs the account itself to act with a resize in flight.
    function test_KnownLimitation_FillClaimAndReRequest_PassesTheGuard() public {
        vault.fulfil(account, 400e6);
        vault.claim(account, 400e6);
        _request(account, account, 400e6);
        assertEq(vault.pending(account), REQUESTED);
        assertEq(vault.claimable(account), 0);

        _run(_data(500e6, REQUESTED, 0));

        assertEq(vault.pending(account), 500e6);
        assertEq(hook.getOutAmount(account), 500e6);
    }

    /// @notice A `preExecute` by another account, nested inside `updateRedeem`, must not change which token the
    ///         victim's out amount is measured in.
    /// @dev The nested call overwrites the contract-wide transient `spToken` with a token the attacker controls
    ///      and in which the victim holds a large balance. `_postExecute` reads the share token from the vault
    ///      again, so the overwrite has no effect.
    function test_Execute_NestedPreExecuteByAnotherAccount_DoesNotClobberTheShareToken() public {
        MockERC20 attackerToken = new MockERC20("Attacker", "ATK", 6);
        MockNestVault fakeVault = new MockNestVault(attackerToken);
        NestPreExecuteReenterer attacker = new NestPreExecuteReenterer();
        attackerToken.mint(account, 1_000_000e6);

        bytes memory fakeData = _data(address(fakeVault), 0, 0, 0);
        vault.setReentrantCall(address(attacker), abi.encodeCall(attacker.reenter, (address(hook), fakeData)));

        _run(_data(400e6, REQUESTED));

        assertEq(nopal.balanceOf(account), 600e6);
        assertEq(hook.getOutAmount(account), 600e6, "out amount is the real returned shares");
        assertEq(hook.getOutToken(account), address(nopal), "out token is the real share token");
    }

    /*//////////////////////////////////////////////////////////////
                         ISOLATION AND CALLER RULES
    //////////////////////////////////////////////////////////////*/
    /// @notice The hook is sizeless and never reads the previous hook: a previous hook with no code, which would
    ///         revert on any call, changes nothing in the build
    function test_Build_IgnoresThePrevHook() public view {
        address eoa = address(0xBEEF);
        bytes memory data = _data(400e6, REQUESTED);
        Execution[] memory withPrev = hook.build(eoa, account, data);
        Execution[] memory withoutPrev = hook.build(address(0), account, data);
        assertEq(withPrev.length, 3);
        assertEq(withPrev[1].target, withoutPrev[1].target);
        assertEq(withPrev[1].callData, withoutPrev[1].callData);
    }

    /// @notice Only the account can run the pre and post steps for itself
    function test_PreAndPostExecute_RevertIf_CallerIsNotTheAccount() public {
        bytes memory data = _data(400e6, REQUESTED);
        vm.startPrank(address(0x5712A));
        vm.expectRevert(BaseHook.UNAUTHORIZED_CALLER.selector);
        hook.preExecute(address(0), account, data);
        vm.expectRevert(BaseHook.UNAUTHORIZED_CALLER.selector);
        hook.postExecute(address(0), account, data);
        vm.stopPrank();
    }

    /// @notice Two accounts interleaving their runs on the one hook instance each get their own out amount
    /// @dev Order: pre A, pre B, update A, update B, post B, post A. A shared slot would hand A's balance
    ///      snapshot to B or the other way round.
    function test_InterleavedAccounts_OutAmountsStaySeparate() public {
        address bob = address(0xB0B);
        _request(bob, bob, 300e6);
        nopal.mint(bob, 11e6); // a different prior balance from the account's

        bytes memory dataA = _data(400e6, REQUESTED);
        bytes memory dataB = _data(0, 0);

        vm.prank(account);
        hook.setExecutionContext(account);
        vm.prank(bob);
        hook.setExecutionContext(bob);

        vm.prank(account);
        hook.preExecute(address(0), account, dataA);
        vm.prank(bob);
        hook.preExecute(address(0), bob, dataB);

        vm.prank(account);
        vault.updateRedeem(400e6, account, account);
        vm.prank(bob);
        vault.updateRedeem(0, bob, bob);

        vm.prank(bob);
        hook.postExecute(address(0), bob, dataB);
        vm.prank(account);
        hook.postExecute(address(0), account, dataA);

        assertEq(hook.getOutAmount(account), 600e6, "the account's reduction");
        assertEq(hook.getOutAmount(bob), 300e6, "bob's cancel, without his prior balance");
        assertEq(nopal.balanceOf(bob), 311e6);
    }

    /// @notice Pending that a stranger created for the account, with no request of its own, can be cancelled by
    ///         the account, and the shares come to the account, not back to the stranger
    function test_StrangerOnlyPending_CancelReturnsTheSharesToTheAccount() public {
        address bob = address(0xB0B);
        address stranger = address(0x5712A);
        _request(stranger, bob, 50e6);
        assertEq(vault.pending(bob), 50e6);

        _runAs(bob, _data(0, 0));

        assertEq(vault.pending(bob), 0);
        assertEq(nopal.balanceOf(bob), 50e6, "the shares go to the account");
        assertEq(nopal.balanceOf(stranger), 0, "not back to the stranger");
        assertEq(hook.getOutAmount(bob), 50e6);
    }
}
