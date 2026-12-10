// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// external
import { BytesLib } from "../../../vendor/BytesLib.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import { INestVault } from "../../../vendor/vaults/nest/INestVault.sol";

// Superform
import { BaseHook } from "../../BaseHook.sol";
import { HookSubTypes } from "../../../libraries/HookSubTypes.sol";
import { HookDataDecoder } from "../../../libraries/HookDataDecoder.sol";
import {
    ISuperHook,
    ISuperHookResult,
    ISuperHookInspector,
    ISuperHookInflowOutflow,
    ISuperHookOutflow
} from "../../../interfaces/ISuperHook.sol";

/// @title UpdateRedeemNestVaultHook
/// @author Superform Labs
/// @notice Reduces or cancels the account's pending redeem request on a Nest vault.
/// @dev Nest has no `cancelRedeemRequest`. `updateRedeem` sets the pending total, so a non-zero
///      `newPendingShares` resizes the request and zero cancels it. The request can only shrink.
/// @dev Nest compares the new total against the current pending only. If part of the request was fulfilled
///      after the intent was sized, a stale total at or below what is left would still be accepted and would
///      exit more than intended. So a resize states the pending and claimable amounts it was sized against and
///      reverts when a fill may have landed since. The caller then reconciles pending and claimable and builds
///      again.
/// @dev A fill moves shares from pending to claimable, so it lowers pending, raises claimable, or both when it
///      is followed by a new request. The resize reverts when pending is below `expectedPendingShares` or
///      claimable differs from `expectedClaimableShares`.
/// @dev Pending above `expectedPendingShares` is accepted. Nest lets any share holder add to another
///      controller's pending, so an exact match could be blocked with one unit of dust. The extra is returned to
///      the account with the rest of the reduction.
/// @dev Claimable falls only when the account claims. A claim plus a new request between sizing and execution
///      can restore both values and is not detected, so the account must not do that with a resize in flight.
/// @dev The live pending and claimable amounts are read when this hook is built, after any earlier hook in the
///      same batch has executed.
/// @dev Only the vault is in `inspect`. The new total and both expected values are chosen by whoever builds the
///      bundle, so the guard protects against stale sizing by an honest builder, not against the builder.
///      Whatever the values, shares released by Nest go back to the account.
/// @dev A cancel ignores both expected values. Returning whatever is still pending is right whatever was
///      fulfilled, and Nest leaves the claimable balance untouched.
/// @dev Controller and owner are always the executing account. The out amount is the shares returned to it.
/// @dev data has the following structure
/// @notice         bytes32 placeholder0 = BytesLib.toBytes32(data, 0);
/// @notice         address yieldSource = BytesLib.toAddress(data, 32);
/// @notice         uint256 newPendingShares = BytesLib.toUint256(data, 52);
/// @notice         uint256 expectedPendingShares = BytesLib.toUint256(data, 84);
/// @notice         uint256 expectedClaimableShares = BytesLib.toUint256(data, 116);
contract UpdateRedeemNestVaultHook is BaseHook, ISuperHookInflowOutflow {
    using HookDataDecoder for bytes;

    uint256 private constant NEW_PENDING_SHARES_POSITION = 52;
    uint256 private constant EXPECTED_PENDING_SHARES_POSITION = 84;
    uint256 private constant EXPECTED_CLAIMABLE_SHARES_POSITION = 116;
    uint256 private constant DATA_LENGTH = 148;

    /// @notice Thrown when the account has no pending redeem request to resize or cancel
    error NO_PENDING_REDEEM();

    /// @notice Thrown when the pending amount is below the one a resize was sized against
    /// @param pending The live pending amount of shares
    /// @param expected The pending amount of shares stated in the hook data
    error PENDING_REDEEM_MISMATCH(uint256 pending, uint256 expected);

    /// @notice Thrown when the claimable amount differs from the one a resize was sized against
    /// @param claimable The live claimable amount of shares
    /// @param expected The claimable amount of shares stated in the hook data
    error CLAIMABLE_REDEEM_MISMATCH(uint256 claimable, uint256 expected);

    /// @notice Thrown when the hook data length is not `DATA_LENGTH`
    error INVALID_DATA_LENGTH();

    constructor() BaseHook(HookType.NONACCOUNTING, HookSubTypes.CANCEL_REDEEM_REQUEST) { }

    /// @notice Human-readable name for UI display
    function name() external pure override returns (string memory) {
        return "Update Redeem Nest Vault";
    }

    /// @notice One-sentence description of what this hook does
    function description() external pure override returns (string memory) {
        return "Reduces or cancels a pending redeem request on a Nest vault";
    }

    /*//////////////////////////////////////////////////////////////
                                 VIEW METHODS
    //////////////////////////////////////////////////////////////*/
    /// @inheritdoc BaseHook
    function _buildHookExecutions(
        address,
        address account,
        bytes calldata data
    )
        internal
        view
        override
        returns (Execution[] memory executions)
    {
        if (data.length != DATA_LENGTH) revert INVALID_DATA_LENGTH();

        address yieldSource = data.extractYieldSource();
        uint256 newPendingShares = BytesLib.toUint256(data, NEW_PENDING_SHARES_POSITION);

        if (yieldSource == address(0)) revert ADDRESS_NOT_VALID();

        uint256 pending = INestVault(yieldSource).pendingRedeemRequest(0, account);
        if (pending == 0) revert NO_PENDING_REDEEM();

        if (newPendingShares != 0) {
            uint256 expectedPendingShares = BytesLib.toUint256(data, EXPECTED_PENDING_SHARES_POSITION);
            if (pending < expectedPendingShares) revert PENDING_REDEEM_MISMATCH(pending, expectedPendingShares);

            uint256 expectedClaimableShares = BytesLib.toUint256(data, EXPECTED_CLAIMABLE_SHARES_POSITION);
            uint256 claimable = INestVault(yieldSource).claimableRedeemRequest(0, account);
            if (claimable != expectedClaimableShares) {
                revert CLAIMABLE_REDEEM_MISMATCH(claimable, expectedClaimableShares);
            }

            // Nest cannot increase a request and the same value would be a silent no-op
            if (newPendingShares >= pending) revert AMOUNT_NOT_VALID();
        }

        executions = new Execution[](1);
        executions[0] = Execution({
            target: yieldSource,
            value: 0,
            callData: abi.encodeCall(INestVault.updateRedeem, (newPendingShares, account, account))
        });
    }

    /// @inheritdoc ISuperHookInspector
    function inspect(bytes calldata data) external pure override returns (bytes memory) {
        return abi.encodePacked(data.extractYieldSource());
    }

    /// @inheritdoc ISuperHookInflowOutflow
    /// @dev Sizeless: the new total is tied to the expected amounts and must not be rewritten at execution
    function decodeAmounts(bytes memory) external pure override returns (uint256[] memory amounts) {
        amounts = new uint256[](0);
    }

    /// @inheritdoc ISuperHookInflowOutflow
    function amountRoles(bytes memory)
        external
        pure
        override
        returns (ISuperHookInflowOutflow.AmountMeta[] memory meta)
    {
        meta = new ISuperHookInflowOutflow.AmountMeta[](0);
    }

    /// @inheritdoc IERC165
    /// @dev S2: implements ISuperHookInflowOutflow (decode-only) but NOT ISuperHookOutflow
    function supportsInterface(bytes4 interfaceId) external pure override returns (bool) {
        if (interfaceId == type(ISuperHookInflowOutflow).interfaceId) return true;
        if (interfaceId == type(ISuperHookOutflow).interfaceId) return false;
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(ISuperHook).interfaceId
            || interfaceId == type(ISuperHookResult).interfaceId || interfaceId == type(ISuperHookInspector).interfaceId;
    }

    /*//////////////////////////////////////////////////////////////
                                 INTERNAL METHODS
    //////////////////////////////////////////////////////////////*/
    function _preExecute(address, address account, bytes calldata data) internal override {
        // the share token is the BoringVault, not the Nest vault
        spToken = INestVault(data.extractYieldSource()).share();
        // store current balance
        _setOutAmount(IERC20(spToken).balanceOf(account), account);
    }

    function _postExecute(address, address account, bytes calldata data) internal override {
        // read again rather than from `spToken`, which is contract wide and can be rewritten by a nested run
        address shareToken = INestVault(data.extractYieldSource()).share();
        _setOutAmount(IERC20(shareToken).balanceOf(account) - getOutAmount(account), account);
        _setOutToken(shareToken, account);
    }
}
