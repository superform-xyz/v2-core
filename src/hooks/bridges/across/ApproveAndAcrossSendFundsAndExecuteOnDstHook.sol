// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// external
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { BytesLib } from "../../../vendor/BytesLib.sol";
import { IAcrossSpokePoolV3 } from "../../../vendor/bridges/across/IAcrossSpokePoolV3.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

// Superform
import { BaseHook } from "../../BaseHook.sol";
import { HookSubTypes } from "../../../libraries/HookSubTypes.sol";
import { ISuperSignatureStorage } from "../../../interfaces/ISuperSignatureStorage.sol";
import {
    ISuperHookResult,
    ISuperHookContextAware,
    ISuperHookInspector,
    ISuperHookInflowOutflow,
    ISuperHookOutflow
} from "../../../interfaces/ISuperHook.sol";

/// @title ApproveAndAcrossSendFundsAndExecuteOnDstHook
/// @author Superform Labs
/// @dev ERC20-only version of AcrossSendFundsAndExecuteOnDstHook with approval pattern
/// @dev inputAmount and outputAmount have to be predicted by the SuperBundler
/// @dev `destinationMessage` field won't contain the signature for the destination executor
/// @dev      signature is retrieved from the validator contract transient storage
/// @dev      This is needed to avoid circular dependency between merkle root which contains the signature needed to
/// sign it
/// @dev This hook adds approval pattern (approve 0 → approve amount → execute → approve 0) to the bridge
/// operation
/// @dev For native token transfers, use AcrossSendFundsAndExecuteOnDstHook instead
/// @dev data has the following structure (standard 52-byte strategy header + hook-specific):
/// @notice         bytes32 placeholder0 = BytesLib.toBytes32(data, 0);
/// @notice         address placeholder1 = BytesLib.toAddress(data, 32);
/// @notice         uint256 value = BytesLib.toUint256(data, 52);
/// @notice         address recipient = BytesLib.toAddress(data, 84);
/// @notice         address inputToken = BytesLib.toAddress(data, 104);
/// @notice         address outputToken = BytesLib.toAddress(data, 124);
/// @notice         uint256 inputAmount = BytesLib.toUint256(data, 144);
/// @notice         uint256 outputAmount = BytesLib.toUint256(data, 176);
/// @notice         uint256 destinationChainId = BytesLib.toUint256(data, 208);
/// @notice         address exclusiveRelayer = BytesLib.toAddress(data, 240);
/// @notice         uint32 fillDeadlineOffset = BytesLib.toUint32(data, 260);
/// @notice         uint32 exclusivityPeriod = BytesLib.toUint32(data, 264);
/// @notice         bool usePrevHookAmount = _decodeBool(data, 268);
/// @notice         bytes destinationMessage = BytesLib.slice(data, 269, data.length - 269);
contract ApproveAndAcrossSendFundsAndExecuteOnDstHook is
    BaseHook,
    ISuperHookContextAware,
    ISuperHookInflowOutflow,
    ISuperHookOutflow
{
    /*//////////////////////////////////////////////////////////////
                                 STORAGE
    //////////////////////////////////////////////////////////////*/
    address public immutable SPOKE_POOL_V3;
    address private immutable VALIDATOR;
    uint256 private constant USE_PREV_HOOK_AMOUNT_POSITION = 268;
    uint256 private constant AMOUNT_POSITION = 144;

    struct AcrossV3DepositAndExecuteData {
        uint256 value;
        address recipient;
        address inputToken;
        address outputToken;
        uint256 inputAmount;
        uint256 outputAmount;
        uint256 destinationChainId;
        address exclusiveRelayer;
        uint32 fillDeadlineOffset;
        uint32 exclusivityPeriod;
        bool usePrevHookAmount;
        bytes destinationMessage;
    }

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/
    error DATA_NOT_VALID();

    constructor(address spokePoolV3_, address validator_) BaseHook(HookType.NONACCOUNTING, HookSubTypes.BRIDGE) {
        if (spokePoolV3_ == address(0) || validator_ == address(0)) revert ADDRESS_NOT_VALID();
        SPOKE_POOL_V3 = spokePoolV3_;
        VALIDATOR = validator_;
    }

    /// @notice Human-readable name for UI display
    function name() external pure virtual override returns (string memory) {
        return "Approve and Across Bridge";
    }

    /// @notice One-sentence description of what this hook does
    function description() external pure virtual override returns (string memory) {
        return "Approves and bridges tokens via Across with destination execution";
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
        if (data.length < 217) revert DATA_NOT_VALID();

        AcrossV3DepositAndExecuteData memory acrossV3DepositAndExecuteData;
        acrossV3DepositAndExecuteData.value = BytesLib.toUint256(data, 52);
        acrossV3DepositAndExecuteData.recipient = BytesLib.toAddress(data, 84);
        acrossV3DepositAndExecuteData.inputToken = BytesLib.toAddress(data, 104);
        acrossV3DepositAndExecuteData.outputToken = BytesLib.toAddress(data, 124);
        acrossV3DepositAndExecuteData.inputAmount = BytesLib.toUint256(data, 144);
        acrossV3DepositAndExecuteData.outputAmount = BytesLib.toUint256(data, 176);
        acrossV3DepositAndExecuteData.destinationChainId = BytesLib.toUint256(data, 208);
        acrossV3DepositAndExecuteData.exclusiveRelayer = BytesLib.toAddress(data, 240);
        acrossV3DepositAndExecuteData.fillDeadlineOffset = BytesLib.toUint32(data, 260);
        acrossV3DepositAndExecuteData.exclusivityPeriod = BytesLib.toUint32(data, 264);
        acrossV3DepositAndExecuteData.usePrevHookAmount = _decodeBool(data, USE_PREV_HOOK_AMOUNT_POSITION);
        acrossV3DepositAndExecuteData.destinationMessage = BytesLib.slice(data, 269, data.length - 269);

        if (acrossV3DepositAndExecuteData.usePrevHookAmount) {
            uint256 outAmount = ISuperHookResult(prevHook).getOutAmount(account);

            // update `outputAmount` with the % `inputAmount` was updated by
            if (acrossV3DepositAndExecuteData.inputAmount > 0 && acrossV3DepositAndExecuteData.outputAmount > 0) {
                // outputAmount *= outAmount / inputAmount
                acrossV3DepositAndExecuteData.outputAmount = Math.mulDiv(
                    acrossV3DepositAndExecuteData.outputAmount, outAmount, acrossV3DepositAndExecuteData.inputAmount
                );
            }

            acrossV3DepositAndExecuteData.inputAmount = outAmount;
        }

        if (acrossV3DepositAndExecuteData.inputAmount == 0) revert AMOUNT_NOT_VALID();

        if (acrossV3DepositAndExecuteData.recipient == address(0)) {
            revert ADDRESS_NOT_VALID();
        }

        // if `destinationMessage` is present append signature to it
        if (acrossV3DepositAndExecuteData.destinationMessage.length > 0) {
            bytes memory signature = ISuperSignatureStorage(VALIDATOR).retrieveSignatureData(account);

            (
                bytes memory initData,
                bytes memory executorCalldata,
                address _account,
                address[] memory dstTokens,
                uint256[] memory intentAmounts
            ) = abi.decode(
                acrossV3DepositAndExecuteData.destinationMessage, (bytes, bytes, address, address[], uint256[])
            );
            acrossV3DepositAndExecuteData.destinationMessage =
                abi.encode(initData, executorCalldata, _account, dstTokens, intentAmounts, signature);
        }

        // Always use approve pattern for ERC20 tokens: approve 0 → approve amount → execute → approve 0
        executions = new Execution[](4);

        // Execution 0: Reset approval to 0 (prevents approval race conditions)
        executions[0] = Execution({
            target: acrossV3DepositAndExecuteData.inputToken,
            value: 0,
            callData: abi.encodeCall(IERC20.approve, (SPOKE_POOL_V3, 0))
        });

        // Execution 1: Approve exact amount
        executions[1] = Execution({
            target: acrossV3DepositAndExecuteData.inputToken,
            value: 0,
            callData: abi.encodeCall(IERC20.approve, (SPOKE_POOL_V3, acrossV3DepositAndExecuteData.inputAmount))
        });

        // Execution 2: Bridge call
        executions[2] = _buildBridgeExecution(acrossV3DepositAndExecuteData, account);

        // Execution 3: Cleanup approval to 0
        executions[3] = Execution({
            target: acrossV3DepositAndExecuteData.inputToken,
            value: 0,
            callData: abi.encodeCall(IERC20.approve, (SPOKE_POOL_V3, 0))
        });
    }

    /*//////////////////////////////////////////////////////////////
                                 EXTERNAL METHODS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperHookContextAware
    function decodeUsePrevHookAmount(bytes memory data) external pure returns (bool) {
        return _decodeBool(data, USE_PREV_HOOK_AMOUNT_POSITION);
    }

    /// @inheritdoc ISuperHookInflowOutflow
    function decodeAmounts(bytes memory data) external pure override returns (uint256[] memory amounts) {
        amounts = new uint256[](1);
        amounts[0] = BytesLib.toUint256(data, AMOUNT_POSITION);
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
            ISuperHookInflowOutflow.Direction.IN, ISuperHookInflowOutflow.Denomination.TOKEN
        );
    }

    /// @dev This hook implements ISuperHookInflowOutflow + ISuperHookOutflow
    function _supportsSizingInterface() internal pure override returns (bool) {
        return true;
    }

    /// @inheritdoc ISuperHookOutflow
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

    /// @inheritdoc ISuperHookInspector
    /// @dev view + virtual so cap-aware subclasses can extend the leaf with governance-resolved
    ///      cap dimensions (mutability/virtuality only — no behavior change for this hook).
    /// @dev exclusiveRelayer (offset 240) is deliberately NOT part of the leaf: it only restricts who may fill
    ///      during the exclusivity window (enforced on-chain by the SpokePool) and the worst outcome is a
    ///      fill-after-window or an Across refund. It is a runtime/bundler parameter like outputAmount,
    ///      fillDeadlineOffset and exclusivityPeriod, which were never leaf-pinned either.
    function inspect(bytes calldata data) external view virtual override returns (bytes memory) {
        return abi.encodePacked(
            BytesLib.toAddress(data, 84), // recipient
            BytesLib.toAddress(data, 104), // inputToken
            BytesLib.toAddress(data, 124) // outputToken
        );
    }

    /*//////////////////////////////////////////////////////////////
                                 PRIVATE METHODS
    //////////////////////////////////////////////////////////////*/

    /// @dev Builds the bridge execution call to Across SpokePool V3
    function _buildBridgeExecution(
        AcrossV3DepositAndExecuteData memory data,
        address account
    )
        private
        view
        returns (Execution memory)
    {
        return Execution({
            target: SPOKE_POOL_V3,
            value: data.value,
            callData: abi.encodeCall(
                IAcrossSpokePoolV3.depositV3Now,
                (
                    account,
                    data.recipient,
                    data.inputToken,
                    data.outputToken,
                    data.inputAmount,
                    data.outputAmount,
                    data.destinationChainId,
                    data.exclusiveRelayer,
                    data.fillDeadlineOffset,
                    data.exclusivityPeriod,
                    data.destinationMessage
                )
            )
        });
    }
}
