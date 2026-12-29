// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// External
import { BytesLib } from "../../vendor/BytesLib.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";

// Superform
import { BaseHook } from "../BaseHook.sol";
import { BaseHyperCoreWriterHook } from "./BaseHyperCoreWriterHook.sol";
import { ISuperHookInspector } from "../../interfaces/ISuperHook.sol";

/// @title HyperCoreCancelOrderByCloidHook
/// @author Superform Labs
/// @notice Cancels one of the executing account's HyperCore orders by its client order id
/// @dev CoreWriter action 11, arguments (uint32 asset, uint128 cloid).
/// @dev The cloid is chosen when the order is placed, so it is known on chain; an exchange order id is only
///      known off chain. `HyperCorePlaceLimitOrderHook` requires a cloid on every order that can rest.
/// @dev Cancelling cannot increase exposure, so the leaf commits only the market and the cloid stays the
///      manager's choice, but only inside the family's `CLOID_NAMESPACE`: the place-order hook puts every
///      order it can leave resting there, so this leaf can cancel those and cannot cancel an order another
///      operator placed under a cloid of its own. Perp dex 0 only (`asset < 10_000`), matching the place hook.
/// @dev CoreWriter performs no validation and cannot revert: cancelling an unknown or already-filled cloid is
///      a silent no-op, and nothing reports whether the cancel took effect.
/// @dev data has the following structure (standard 52-byte strategy header + hook-specific):
/// @notice         bytes32 placeholder0 = BytesLib.toBytes32(data, 0);
/// @notice         address placeholder1 = BytesLib.toAddress(data, 32);
/// @notice         uint32 asset = BytesLib.toUint32(data, 52);
/// @notice         uint128 cloid = BytesLib.toUint128(data, 56);
contract HyperCoreCancelOrderByCloidHook is BaseHyperCoreWriterHook {
    uint256 private constant ASSET_POSITION = 52;
    uint256 private constant CLOID_POSITION = 56;
    uint256 private constant DATA_LENGTH = 72;

    /// @notice First asset id that is not a perp on the default dex
    uint32 private constant FIRST_UNSUPPORTED_ASSET = 10_000;

    /// @notice Thrown when the asset is not a perp on the default dex
    error ASSET_NOT_SUPPORTED();
    /// @notice Thrown when the cloid is outside the family's namespace (which excludes zero, "no cloid")
    error CLOID_NOT_VALID();

    constructor(address coreWriter_) BaseHyperCoreWriterHook(coreWriter_) { }

    /// @notice Human-readable name for UI display
    function name() external pure override returns (string memory) {
        return "HyperCore Cancel Order By Cloid";
    }

    /// @notice One-sentence description of what this hook does
    function description() external pure override returns (string memory) {
        return "Cancels a HyperCore order by its client order id";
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

        uint32 asset = BytesLib.toUint32(data, ASSET_POSITION);
        uint128 cloid = BytesLib.toUint128(data, CLOID_POSITION);

        if (asset >= FIRST_UNSUPPORTED_ASSET) revert ASSET_NOT_SUPPORTED();
        if (cloid & CLOID_NAMESPACE_MASK != CLOID_NAMESPACE) revert CLOID_NOT_VALID();

        executions = _coreWriterExecution(ACTION_CANCEL_ORDER_BY_CLOID, abi.encode(asset, cloid));
    }

    /// @inheritdoc ISuperHookInspector
    /// @dev PROTOCOL REQUIREMENT: inspector functions MUST only return addresses.
    /// @dev Writer plus the market, widened to a 20-byte address, so a root commits to one market.
    function inspect(bytes calldata data) external view override returns (bytes memory) {
        if (data.length != DATA_LENGTH) revert DATA_NOT_VALID();
        return abi.encodePacked(CORE_WRITER, address(uint160(BytesLib.toUint32(data, ASSET_POSITION))));
    }
}
