// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// External
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

// Superform
import { BaseHook } from "../BaseHook.sol";
import { HookSubTypes } from "../../libraries/HookSubTypes.sol";
import { ICoreWriter } from "../../vendor/hyperliquid/ICoreWriter.sol";
import {
    ISuperHook,
    ISuperHookResult,
    ISuperHookInspector,
    ISuperHookInflowOutflow,
    ISuperHookOutflow
} from "../../interfaces/ISuperHook.sol";

/// @title BaseHyperCoreWriterHook
/// @author Superform Labs
/// @notice Shared envelope encoder for every hook that drives Hyperliquid's CoreWriter
/// @dev The executing smart account is the HyperCore master account, because CoreWriter's HyperCore
///      actor is msg.sender of sendRawAction and Superform hooks execute as the account.
/// @dev CoreWriter cannot fail. It never reverts, never validates the action id, and never reports
///      an outcome. Payload correctness is entirely the responsibility of these hooks, which is why
///      every leaf pins its data length exactly and why the fixtures assert bytes rather than shape.
abstract contract BaseHyperCoreWriterHook is BaseHook, ISuperHookInflowOutflow {
    /*//////////////////////////////////////////////////////////////
                                 CONSTANTS
    //////////////////////////////////////////////////////////////*/

    /// @notice CoreWriter system contract
    /// @dev Immutable rather than hardcoded: repo convention, testnet 998 reuse, and the unit tests
    ///      inject a mock that records payloads.
    address public immutable CORE_WRITER;

    /// @notice Envelope version byte. Every action observed in production use is under 0x01.
    bytes1 internal constant ENCODING_VERSION = 0x01;

    /// @notice The complete set of HyperCore actions reachable through this hook family.
    /// @dev Listed in one place so the reachable surface is auditable at a glance. A typed leaf per
    ///      action is deliberate — a generic (actionId, bytes) encoder would let any signed intent
    ///      perform any HyperCore action.
    uint24 internal constant ACTION_LIMIT_ORDER = 1;
    uint24 internal constant ACTION_USD_CLASS_TRANSFER = 7;
    uint24 internal constant ACTION_ADD_API_WALLET = 9;
    uint24 internal constant ACTION_CANCEL_ORDER_BY_CLOID = 11;
    uint24 internal constant ACTION_APPROVE_BUILDER_FEE = 12;
    uint24 internal constant ACTION_SEND_ASSET = 13;
    uint24 internal constant ACTION_BORROW_LEND_OPERATION = 15;
    uint24 internal constant ACTION_SET_ABSTRACTION = 16;

    /// @notice Namespace for client order ids of orders placed through this hook family
    /// @dev The top five bytes of the uint128 cloid, ASCII "SUPER". The place-order leaf only accepts a cloid
    ///      inside it and the cancel leaf only cancels one inside it, so a manager cannot cancel an order that
    ///      another operator placed under a cloid of its own.
    uint128 internal constant CLOID_NAMESPACE = uint128(0x5355504552) << 88;
    uint128 internal constant CLOID_NAMESPACE_MASK = uint128(0xFFFFFFFFFF) << 88;

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice Thrown when hook data length does not exactly match the declared layout
    /// @dev Length is pinned with strict equality rather than a lower bound. CoreWriter accepts and
    ///      ignores trailing bytes, so an exact match is the only way to reject a padded payload.
    error DATA_NOT_VALID();

    constructor(address coreWriter_) BaseHook(HookType.NONACCOUNTING, HookSubTypes.HYPERCORE) {
        if (coreWriter_ == address(0)) revert ADDRESS_NOT_VALID();
        CORE_WRITER = coreWriter_;
    }

    /*//////////////////////////////////////////////////////////////
                                 INTERNAL METHODS
    //////////////////////////////////////////////////////////////*/

    /// @notice Builds the versioned CoreWriter envelope
    /// @dev version byte ‖ uint24 big-endian action id ‖ abi.encode(args)
    function _encodeAction(uint24 actionId, bytes memory args) internal pure returns (bytes memory) {
        return abi.encodePacked(ENCODING_VERSION, bytes3(actionId), args);
    }

    /// @notice Wraps an encoded action into the single Execution every leaf emits
    function _coreWriterExecution(
        uint24 actionId,
        bytes memory args
    )
        internal
        view
        returns (Execution[] memory executions)
    {
        executions = new Execution[](1);
        executions[0] = Execution({
            target: CORE_WRITER,
            value: 0,
            callData: abi.encodeCall(ICoreWriter.sendRawAction, (_encodeAction(actionId, args)))
        });
    }

    /// @dev DEFAULT: side-effect only — auto-forward the previous hook's outAmount and outToken. A
    ///      CoreWriter action produces nothing EVM-observable, so there is no delta to measure, and a leaf
    ///      that genuinely changes nothing about the value in flight is right to stay transparent.
    /// @dev A LEAF THAT MOVES VALUE MUST OVERRIDE THIS WITH `TRANSFORM`, and the five that do
    ///      (`HyperCoreSendAssetHook`, `HyperCoreUsdClassTransferHook`, `HyperCoreLendSupplyHook`,
    ///      `HyperCoreLendWithdrawHook`, `HyperCorePlaceLimitOrderHook`) explain why at the override.
    ///      `PASSTHROUGH` is a CLAIM — "the upstream amount still describes the value in flight" — and for
    ///      a hook that has just moved assets onto HyperCore that claim is false: the upstream figure
    ///      describes a balance the account no longer has. Forwarding it hands the next hook a stale number
    ///      that looks plausible, so `Hook1 -> SendAsset -> Hook3(usePrevHookAmount = true)` silently
    ///      operated on Hook1's amount. `TRANSFORM` makes `BaseHook._preExecute` write nothing, so such a
    ///      consumer reads 0 and the chain fails instead of proceeding on a stale figure.
    ///      This was previously NOT virtual, on the reasoning that "no leaf may regress to TRANSFORM".
    ///      That holds for a leaf which moves nothing; for one that does, `TRANSFORM` is not a regression
    ///      but the only honest answer, since the amount it moved is in HyperCore units and can never be
    ///      published into an EVM-scale `outAmount`.
    function _pipeMode() internal pure virtual override returns (PipeMode) {
        return PipeMode.PASSTHROUGH;
    }

    /*//////////////////////////////////////////////////////////////
                                 EXTERNAL METHODS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperHookInflowOutflow
    /// @dev Authoritatively sizeless. These hooks carry no resizable amount.
    ///      Not virtual: no leaf may re-expose a resizable amount.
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
    /// @dev S2: implements ISuperHookInflowOutflow (decode-only) but explicitly NOT
    ///      ISuperHookOutflow. replaceCalldataAmounts lives on ISuperHookOutflow, so by not
    ///      inheriting it the rewrite function does not exist on these contracts at all — the
    ///      bundler's amount-resizing cannot touch a fee rate, an ntl, or a token index.
    function supportsInterface(bytes4 interfaceId) external pure override returns (bool) {
        if (interfaceId == type(ISuperHookInflowOutflow).interfaceId) return true;
        if (interfaceId == type(ISuperHookOutflow).interfaceId) return false;
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(ISuperHook).interfaceId
            || interfaceId == type(ISuperHookResult).interfaceId || interfaceId == type(ISuperHookInspector).interfaceId;
    }
}
