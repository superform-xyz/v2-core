// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// external
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { BytesLib } from "../../../vendor/BytesLib.sol";
import { Client } from "../../../vendor/bridges/ccip/Client.sol";
import { IRouterClient } from "../../../vendor/bridges/ccip/IRouterClient.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";

// Superform
import { BaseHook } from "../../BaseHook.sol";
import { HookSubTypes } from "../../../libraries/HookSubTypes.sol";
import {
    ISuperHookResult,
    ISuperHookContextAware,
    ISuperHookInspector,
    ISuperHookInflowOutflow,
    ISuperHookOutflow
} from "../../../interfaces/ISuperHook.sol";

/// @title ApproveAndCCIPSendTokenHook
/// @author Superform Labs
/// @notice Bridges an ERC-20 to a fixed receiver on another chain through the Chainlink CCIP Router
/// @dev Uses the approval pattern (approve 0 -> approve amount -> ccipSend -> approve 0); the spender is the ROUTER
/// @dev Pure token transfer: `data` is empty and `gasLimit` is 0, so no `ccipReceive` callback runs on the
///      destination and any address (EOA, smart account, vault strategy) can receive the tokens
/// @dev The fee is paid in native token. The CCIP Router keeps the whole msg.value and never refunds an
///      overpayment, so the hook quotes `getFee` on-chain while building and forwards exactly that fee.
///      `maxNativeFee` only caps the quote; the executing account must hold enough native balance
/// @dev Some CCIP token pools may deduct an in-token fee, so the delivered amount can be lower than `amount`
/// @dev EVM destinations only: the receiver is encoded as `abi.encode(address)` with `GenericExtraArgsV2`.
///      The receiver must be an address someone controls on the destination chain (contract addresses such as
///      smart accounts or strategies can differ per chain); this cannot be checked on the source chain
/// @dev `maxNativeFee` and `amount` are not part of the `inspect()` leaf. Whoever supplies the hook data (the
///      signer on the userOp path, the manager on the strategy path) controls them; the fee forwarded is always
///      the router's own quote, but repeated sends spend the executing account's native balance on real fees
/// @dev With `usePrevHookAmount`, the previous hook must have produced `token` (or not report an out token)
/// @dev data has the following structure (standard 52-byte strategy header + hook-specific):
/// @notice         bytes32 placeholder0 = BytesLib.toBytes32(data, 0);
/// @notice         address placeholder1 = BytesLib.toAddress(data, 32);
/// @notice         address token = BytesLib.toAddress(data, 52);
/// @notice         uint256 amount = BytesLib.toUint256(data, 72);
/// @notice         uint64 destinationChainSelector = BytesLib.toUint64(data, 104);
/// @notice         address receiver = BytesLib.toAddress(data, 112);
/// @notice         uint256 maxNativeFee = BytesLib.toUint256(data, 132);
/// @notice         bool usePrevHookAmount = _decodeBool(data, 164);
contract ApproveAndCCIPSendTokenHook is BaseHook, ISuperHookContextAware, ISuperHookInflowOutflow, ISuperHookOutflow {
    /*//////////////////////////////////////////////////////////////
                                 STORAGE
    //////////////////////////////////////////////////////////////*/
    /// @notice The Chainlink CCIP Router on this chain
    address public immutable ROUTER;

    uint256 private constant TOKEN_POSITION = 52;
    uint256 private constant AMOUNT_POSITION = 72;
    uint256 private constant DESTINATION_CHAIN_SELECTOR_POSITION = 104;
    uint256 private constant RECEIVER_POSITION = 112;
    uint256 private constant MAX_NATIVE_FEE_POSITION = 132;
    uint256 private constant USE_PREV_HOOK_AMOUNT_POSITION = 164;
    uint256 private constant DATA_LENGTH = 165;

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/
    /// @notice Thrown when the input data is shorter than the fixed layout
    error DATA_NOT_VALID();

    /// @notice Thrown when the destination chain selector is zero
    error CHAIN_SELECTOR_NOT_VALID();

    /// @notice Thrown when the quoted CCIP fee exceeds the caller's cap
    /// @param fee The fee quoted by the router
    /// @param maxNativeFee The cap from the hook data
    error FEE_EXCEEDS_MAX(uint256 fee, uint256 maxNativeFee);

    /// @notice Thrown when the previous hook reports an output token different from the token being bridged
    error TOKEN_MISMATCH();

    /// @param router_ The Chainlink CCIP Router address
    constructor(address router_) BaseHook(HookType.NONACCOUNTING, HookSubTypes.BRIDGE) {
        if (router_ == address(0)) revert ADDRESS_NOT_VALID();
        ROUTER = router_;
    }

    /// @notice Human-readable name for UI display
    function name() external pure override returns (string memory) {
        return "Approve and CCIP Send Token";
    }

    /// @notice One-sentence description of what this hook does
    function description() external pure override returns (string memory) {
        return "Approves and bridges an ERC-20 to a fixed receiver via Chainlink CCIP";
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
        if (data.length < DATA_LENGTH) revert DATA_NOT_VALID();

        address token = BytesLib.toAddress(data, TOKEN_POSITION);
        uint256 amount = BytesLib.toUint256(data, AMOUNT_POSITION);
        uint64 destinationChainSelector = BytesLib.toUint64(data, DESTINATION_CHAIN_SELECTOR_POSITION);
        address receiver = BytesLib.toAddress(data, RECEIVER_POSITION);
        uint256 maxNativeFee = BytesLib.toUint256(data, MAX_NATIVE_FEE_POSITION);

        // Fail-fast validation on fixed fields before external calls
        if (token == address(0) || receiver == address(0)) revert ADDRESS_NOT_VALID();
        if (destinationChainSelector == 0) revert CHAIN_SELECTOR_NOT_VALID();

        if (_decodeBool(data, USE_PREV_HOOK_AMOUNT_POSITION)) {
            if (prevHook == address(0)) revert ADDRESS_NOT_VALID();
            address prevOutToken = ISuperHookResult(prevHook).getOutToken(account);
            if (prevOutToken != address(0) && prevOutToken != token) revert TOKEN_MISMATCH();
            amount = ISuperHookResult(prevHook).getOutAmount(account);
        }
        if (amount == 0) revert AMOUNT_NOT_VALID();

        Client.EVM2AnyMessage memory message = _buildMessage(token, amount, receiver);

        // Quote on-chain: the router keeps any overpayment, so forward exactly the quoted fee
        uint256 fee = IRouterClient(ROUTER).getFee(destinationChainSelector, message);
        if (fee > maxNativeFee) revert FEE_EXCEEDS_MAX(fee, maxNativeFee);

        executions = new Execution[](4);

        // Execution 0: reset approval to 0 (tokens that require a zero allowance before a change)
        executions[0] = Execution({ target: token, value: 0, callData: abi.encodeCall(IERC20.approve, (ROUTER, 0)) });

        // Execution 1: approve the exact amount the router pulls
        executions[1] =
            Execution({ target: token, value: 0, callData: abi.encodeCall(IERC20.approve, (ROUTER, amount)) });

        // Execution 2: send through CCIP, paying exactly the quoted native fee
        executions[2] = Execution({
            target: ROUTER,
            value: fee,
            callData: abi.encodeCall(IRouterClient.ccipSend, (destinationChainSelector, message))
        });

        // Execution 3: cleanup approval to 0
        executions[3] = Execution({ target: token, value: 0, callData: abi.encodeCall(IERC20.approve, (ROUTER, 0)) });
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
    /// @dev Returns token, receiver and the destination chain selector (cast to an address) so a leaf binds
    ///      where the funds go. The router is pinned by the hook address itself
    function inspect(bytes calldata data) external pure override returns (bytes memory) {
        return abi.encodePacked(
            BytesLib.toAddress(data, TOKEN_POSITION),
            BytesLib.toAddress(data, RECEIVER_POSITION),
            address(uint160(BytesLib.toUint64(data, DESTINATION_CHAIN_SELECTOR_POSITION)))
        );
    }

    /*//////////////////////////////////////////////////////////////
                                 INTERNAL METHODS
    //////////////////////////////////////////////////////////////*/
    /// @dev Builds a native-fee, pure token transfer message (no payload, no destination callback)
    function _buildMessage(
        address token,
        uint256 amount,
        address receiver
    )
        private
        pure
        returns (Client.EVM2AnyMessage memory message)
    {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({ token: token, amount: amount });

        message = Client.EVM2AnyMessage({
            receiver: abi.encode(receiver),
            data: "",
            tokenAmounts: tokenAmounts,
            feeToken: address(0),
            extraArgs: Client._argsToBytes(Client.GenericExtraArgsV2({ gasLimit: 0, allowOutOfOrderExecution: true }))
        });
    }
}
