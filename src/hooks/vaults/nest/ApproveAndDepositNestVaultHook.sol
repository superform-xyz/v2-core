// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// external
import { BytesLib } from "../../../vendor/BytesLib.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { INestVault } from "../../../vendor/vaults/nest/INestVault.sol";
import { INestComplianceProxy } from "../../../vendor/vaults/nest/INestComplianceProxy.sol";

// Superform
import { BaseHook } from "../../BaseHook.sol";
import { VaultBankLockableHook } from "../../VaultBankLockableHook.sol";
import { HookSubTypes } from "../../../libraries/HookSubTypes.sol";
import { HookDataDecoder } from "../../../libraries/HookDataDecoder.sol";
import {
    ISuperHookResult,
    ISuperHookInflowOutflow,
    ISuperHookOutflow,
    ISuperHookContextAware,
    ISuperHookInspector
} from "../../../interfaces/ISuperHook.sol";

/// @title ApproveAndDepositNestVaultHook
/// @author Superform Labs
/// @notice Deposits into a Nest vault through its compliance proxy, which is the only open deposit path.
/// @notice This hook does not support tokens reverting on 0 approval
/// @dev The proxy pulls the asset, so it is the approve spender. The yield source stays the Nest vault so the
///      ledger key matches the ERC-7540 exit hooks.
/// @dev `complianceData` is the attestation Nest issues off-chain for the executing account. It is short lived
///      and single use, so it is not part of `inspect`. It is forwarded only to the committed proxy as one
///      `bytes` argument, so a wrong blob can only make the deposit revert.
/// @dev The attestation does not bind `recipient`, so the proxy mints to whichever address is named. That is
///      why `recipient` is part of `inspect`. A zero `recipient` means the executing account.
/// @dev The out amount is the account's own share balance change. When the account is the recipient, a deposit
///      that mints it nothing reverts, so an upgraded or paused proxy cannot take the asset silently.
/// @dev With any other recipient the out amount is zero, the ledger books no shares and a following hook using
///      the previous amount receives zero.
/// @dev Nest's deposit takes no minimum shares out and this hook adds none.
/// @dev data has the following structure
/// @notice         bytes32 yieldSourceOracleId = bytes32(BytesLib.slice(data, 0, 32), 0);
/// @notice         address yieldSource = BytesLib.toAddress(data, 32);
/// @notice         address complianceProxy = BytesLib.toAddress(data, 52);
/// @notice         address token = BytesLib.toAddress(data, 72);
/// @notice         address recipient = BytesLib.toAddress(data, 92);
/// @notice         uint256 amount = BytesLib.toUint256(data, 112);
/// @notice         bool usePrevHookAmount = _decodeBool(data, 144);
/// @notice         uint256 complianceData_paramLength = BytesLib.toUint256(data, 145);
/// @notice         bytes complianceData = BytesLib.slice(data, 177, complianceData_paramLength);
contract ApproveAndDepositNestVaultHook is
    BaseHook,
    VaultBankLockableHook,
    ISuperHookInflowOutflow,
    ISuperHookOutflow,
    ISuperHookContextAware
{
    using HookDataDecoder for bytes;

    uint256 private constant COMPLIANCE_PROXY_POSITION = 52;
    uint256 private constant TOKEN_POSITION = 72;
    uint256 private constant RECIPIENT_POSITION = 92;
    uint256 private constant AMOUNT_POSITION = 112;
    uint256 private constant USE_PREV_HOOK_AMOUNT_POSITION = 144;
    uint256 private constant COMPLIANCE_DATA_LENGTH_POSITION = 145;
    uint256 private constant COMPLIANCE_DATA_POSITION = 177;

    /// @notice Thrown when the compliance blob is empty or its declared length does not match the data
    error COMPLIANCE_DATA_NOT_VALID();

    /// @notice Thrown when a deposit to the executing account mints it no shares
    error NO_SHARES_MINTED();

    constructor() BaseHook(HookType.INFLOW, HookSubTypes.ERC7540) { }

    /// @notice Human-readable name for UI display
    function name() external pure override returns (string memory) {
        return "Approve and Deposit Nest Vault";
    }

    /// @notice One-sentence description of what this hook does
    function description() external pure override returns (string memory) {
        return "Approves and deposits assets into a Nest vault through its compliance proxy";
    }

    /*//////////////////////////////////////////////////////////////
                                 VIEW METHODS
    //////////////////////////////////////////////////////////////*/
    /// @inheritdoc BaseHook
    function _buildHookExecutions(
        address prevHook,
        address account,
        bytes calldata data
    )
        internal
        view
        override
        returns (Execution[] memory executions)
    {
        address yieldSource = data.extractYieldSource();
        address complianceProxy = BytesLib.toAddress(data, COMPLIANCE_PROXY_POSITION);
        address token = BytesLib.toAddress(data, TOKEN_POSITION);
        address recipient = BytesLib.toAddress(data, RECIPIENT_POSITION);
        uint256 amount = _decodeAmount(data);

        if (_decodeBool(data, USE_PREV_HOOK_AMOUNT_POSITION)) {
            amount = ISuperHookResult(prevHook).getOutAmount(account);
        }

        // the proxy accepts a zero amount, so it is refused here
        if (amount == 0) revert AMOUNT_NOT_VALID();
        if (yieldSource == address(0) || complianceProxy == address(0) || token == address(0)) {
            revert ADDRESS_NOT_VALID();
        }

        // reading the length proves data.length >= COMPLIANCE_DATA_POSITION, so the subtraction cannot underflow
        uint256 complianceDataLength = BytesLib.toUint256(data, COMPLIANCE_DATA_LENGTH_POSITION);
        if (complianceDataLength == 0 || complianceDataLength != data.length - COMPLIANCE_DATA_POSITION) {
            revert COMPLIANCE_DATA_NOT_VALID();
        }

        if (recipient == address(0)) recipient = account;

        executions = new Execution[](4);
        executions[0] =
            Execution({ target: token, value: 0, callData: abi.encodeCall(IERC20.approve, (complianceProxy, 0)) });
        executions[1] =
            Execution({ target: token, value: 0, callData: abi.encodeCall(IERC20.approve, (complianceProxy, amount)) });
        executions[2] = Execution({
            target: complianceProxy,
            value: 0,
            callData: abi.encodeCall(
                INestComplianceProxy.deposit, (token, amount, recipient, yieldSource, data[COMPLIANCE_DATA_POSITION:])
            )
        });
        executions[3] =
            Execution({ target: token, value: 0, callData: abi.encodeCall(IERC20.approve, (complianceProxy, 0)) });
    }

    /*//////////////////////////////////////////////////////////////
                                 EXTERNAL METHODS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperHookInflowOutflow
    function decodeAmounts(bytes memory data) external pure override returns (uint256[] memory amounts) {
        amounts = new uint256[](1);
        amounts[0] = _decodeAmount(data);
    }

    /// @inheritdoc ISuperHookInflowOutflow
    function amountRoles(bytes memory)
        external
        pure
        override
        returns (ISuperHookInflowOutflow.AmountMeta[] memory meta)
    {
        meta = new ISuperHookInflowOutflow.AmountMeta[](1);
        meta[0] = ISuperHookInflowOutflow.AmountMeta(
            ISuperHookInflowOutflow.Direction.IN, ISuperHookInflowOutflow.Denomination.ASSETS
        );
    }

    /// @dev This hook implements ISuperHookInflowOutflow + ISuperHookOutflow
    function _supportsSizingInterface() internal pure override returns (bool) {
        return true;
    }

    /// @inheritdoc ISuperHookOutflow
    /// @dev The attestation does not bind the amount, so resizing leaves the compliance blob valid
    function replaceCalldataAmounts(
        bytes memory data,
        uint256[] memory amounts
    )
        external
        pure
        override
        returns (bytes memory)
    {
        if (amounts.length != 1) revert INVALID_AMOUNTS_LENGTH();
        return _replaceCalldataAmount(data, amounts[0], AMOUNT_POSITION);
    }

    /// @inheritdoc ISuperHookContextAware
    function decodeUsePrevHookAmount(bytes memory data) external pure returns (bool) {
        return _decodeBool(data, USE_PREV_HOOK_AMOUNT_POSITION);
    }

    /// @inheritdoc ISuperHookInspector
    /// @dev Commits the raw `recipient` field, so a zero recipient commits "the executing account only"
    function inspect(bytes calldata data) external pure override returns (bytes memory) {
        return abi.encodePacked(
            data.extractYieldSource(),
            BytesLib.toAddress(data, COMPLIANCE_PROXY_POSITION),
            BytesLib.toAddress(data, TOKEN_POSITION),
            BytesLib.toAddress(data, RECIPIENT_POSITION)
        );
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
        uint256 minted = IERC20(shareToken).balanceOf(account) - getOutAmount(account);

        address recipient = BytesLib.toAddress(data, RECIPIENT_POSITION);
        if (minted == 0 && (recipient == address(0) || recipient == account)) revert NO_SHARES_MINTED();

        _setOutAmount(minted, account);
        _setOutToken(shareToken, account);
    }

    /*//////////////////////////////////////////////////////////////
                                 PRIVATE METHODS
    //////////////////////////////////////////////////////////////*/
    function _decodeAmount(bytes memory data) private pure returns (uint256) {
        return BytesLib.toUint256(data, AMOUNT_POSITION);
    }
}
