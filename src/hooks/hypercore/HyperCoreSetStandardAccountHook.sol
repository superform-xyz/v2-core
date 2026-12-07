// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { ISuperHook, ISuperHookInspector } from "../../interfaces/ISuperHook.sol";
import { BaseHook } from "../BaseHook.sol";
import { BaseHyperCoreWriterHook } from "./BaseHyperCoreWriterHook.sol";

/// @title HyperCoreSetStandardAccountHook
/// @author Superform Labs
/// @notice Returns the executing smart account to standard margining (abstraction 1) on HyperCore.
/// @dev Hook data consists solely of the 52-byte strategy header. CoreWriter action 16 takes
///      (address user, uint8 abstraction); the mode is a constant here, not a data field. Exit for both
///      Unified (2) and Portfolio Margin (3).
/// @dev HyperCore refuses to disable an abstracted account with open positions, orders or TWAPs (seen for
///      Unified, assumed for PM). CoreWriter never reverts, so on a non-flat account this is a silent no-op.
///      Confirm the mode off-chain afterwards.
/// @dev Should an exit ever go through on a non-flat account, the spot leg stops collateralising the short.
///      Allow-list this leaf separately from the PM one.
/// @dev ALLOW-LISTING THIS LEAF DOES NOT CONTROL THE MODE. Hyperliquid exposes `agentSetAbstraction`, so any
///      approved API wallet can switch the account's mode without this hook. Treat the leaf as one path, not a gate.
contract HyperCoreSetStandardAccountHook is BaseHyperCoreWriterHook {
    uint256 private constant DATA_LENGTH = 52;
    uint8 private constant STANDARD_ACCOUNT = 1;

    constructor(address coreWriter_) BaseHyperCoreWriterHook(coreWriter_) { }

    /// @inheritdoc ISuperHook
    function name() external pure override returns (string memory) {
        return "HyperCore Set Standard Account";
    }

    /// @inheritdoc ISuperHook
    function description() external pure override returns (string memory) {
        return "Disables account abstraction, returning the executing account to standard margining on HyperCore";
    }

    /// @inheritdoc BaseHook
    function _buildHookExecutions(
        address,
        address account,
        bytes calldata data
    )
        internal
        view
        override
        returns (Execution[] memory)
    {
        if (data.length != DATA_LENGTH) revert DATA_NOT_VALID();
        if (account == address(0)) revert ADDRESS_NOT_VALID();
        return _coreWriterExecution(ACTION_SET_ABSTRACTION, abi.encode(account, STANDARD_ACCOUNT));
    }

    /// @inheritdoc ISuperHookInspector
    function inspect(bytes calldata) external view override returns (bytes memory) {
        return abi.encodePacked(CORE_WRITER);
    }
}
