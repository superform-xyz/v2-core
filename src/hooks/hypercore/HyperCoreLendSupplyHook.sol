// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// External
import { BytesLib } from "../../vendor/BytesLib.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";

// Superform
import { BaseHook } from "../BaseHook.sol";
import { BaseHyperCoreWriterHook } from "./BaseHyperCoreWriterHook.sol";
import { ISuperHook, ISuperHookInspector } from "../../interfaces/ISuperHook.sol";

/// @title HyperCoreLendSupplyHook
/// @author Superform Labs
/// @notice Supplies a HyperCore spot balance of the executing account to the token's lending reserve
/// @dev CoreWriter action 15, arguments (uint8 encodedOperation, uint64 token, uint64 wei), operation 0 = Supply.
///      The operation is a constant here, not a data field. HyperCoreLendWithdrawHook is the inverse.
/// @dev `wei == 0` means "max" on HyperCore and is rejected here: it is unbounded at sign time.
/// @dev `amountWei` is in HyperCore units (`weiDecimals` of the token: 8 for USDC and HYPE, most others differ),
///      not EVM wei, so there is no usePrevHookAmount. CoreWriter never reverts; an oversized amount is dropped
///      silently.
/// @dev Under Portfolio Margin idle USDC may already be auto-supplied; whether a manual supply is accepted there
///      is unconfirmed.
/// @dev A collateral-only reserve pays no supply interest; supplying it only creates borrow capacity. Live, HYPE
///      and UBTC have a positive LTV and a zero supply rate, while USDC and USDT0 are the borrowed side.
/// @dev data has the following structure (standard 52-byte strategy header + hook-specific):
/// @notice         bytes32 placeholder0 = BytesLib.toBytes32(data, 0);
/// @notice         address placeholder1 = BytesLib.toAddress(data, 32);
/// @notice         uint64 token = BytesLib.toUint64(data, 52);
/// @notice         uint64 amountWei = BytesLib.toUint64(data, 60);
contract HyperCoreLendSupplyHook is BaseHyperCoreWriterHook {
    uint256 private constant TOKEN_POSITION = 52;
    uint256 private constant AMOUNT_WEI_POSITION = 60;
    uint256 private constant DATA_LENGTH = 68;

    /// @notice encodedOperation 0 = Supply
    uint8 private constant OPERATION = 0;

    constructor(address coreWriter_) BaseHyperCoreWriterHook(coreWriter_) { }

    /// @inheritdoc ISuperHook
    function name() external pure override returns (string memory) {
        return "HyperCore Lend Supply";
    }

    /// @inheritdoc ISuperHook
    function description() external pure override returns (string memory) {
        return "Supplies a HyperCore spot balance to the token's lending reserve";
    }

    /*//////////////////////////////////////////////////////////////
                                 VIEW METHODS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc BaseHook
    function _buildHookExecutions(
        address,
        address,
        bytes calldata data
    )
        internal
        view
        override
        returns (Execution[] memory executions)
    {
        if (data.length != DATA_LENGTH) revert DATA_NOT_VALID();
        uint64 token = BytesLib.toUint64(data, TOKEN_POSITION);
        uint64 amountWei = BytesLib.toUint64(data, AMOUNT_WEI_POSITION);
        // token 0 is USDC and valid; only the amount is checked
        if (amountWei == 0) revert AMOUNT_NOT_VALID();
        executions = _coreWriterExecution(ACTION_BORROW_LEND_OPERATION, abi.encode(OPERATION, token, amountWei));
    }

    /// @inheritdoc ISuperHookInspector
    /// @dev Writer plus the token, so a root commits to one token rather than any index.
    /// @dev The index is widened to a 20-byte address: the off-chain root generator concatenates only
    ///      address-sized args, so a uint64 would produce a leaf it cannot emit.
    function inspect(bytes calldata data) external view override returns (bytes memory) {
        return abi.encodePacked(CORE_WRITER, address(uint160(BytesLib.toUint64(data, TOKEN_POSITION))));
    }

    /*//////////////////////////////////////////////////////////////
                                 PIPE MODE
    //////////////////////////////////////////////////////////////*/

    /// @dev Moves value: the upstream outAmount no longer describes the account and CoreWriter reports nothing,
    ///      so nothing is forwarded.
    function _pipeMode() internal pure override returns (PipeMode) {
        return PipeMode.TRANSFORM;
    }
}
