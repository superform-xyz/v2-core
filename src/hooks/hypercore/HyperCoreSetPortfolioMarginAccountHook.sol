// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { ISuperHook, ISuperHookInspector } from "../../interfaces/ISuperHook.sol";
import { BaseHook } from "../BaseHook.sol";
import { BaseHyperCoreWriterHook } from "./BaseHyperCoreWriterHook.sol";

/// @title HyperCoreSetPortfolioMarginAccountHook
/// @author Superform Labs
/// @notice Enables Portfolio Margin (abstraction 3) for the executing smart account on HyperCore.
/// @dev Hook data consists solely of the 52-byte strategy header. CoreWriter action 16 takes
///      (address user, uint8 abstraction); the mode is a constant here, not a data field.
/// @dev HyperCore gates PM on account value and only enables it on a flat account. None of that is readable
///      on-chain and CoreWriter never reverts, so a refused request is a silent no-op. Confirm the mode off-chain
///      and do not chain a PM-dependent leg in the same user op.
/// @dev Persistent setting; the exit is a separate intent via HyperCoreSetStandardAccountHook. Under Unified
///      mode usdClassTransfer, spotSend and usdSend are rejected and only sendAsset moves funds; the same is
///      expected for PM but not yet verified.
/// @dev ALLOW-LISTING THIS LEAF DOES NOT CONTROL THE MODE. Hyperliquid exposes `agentSetAbstraction`, so any
///      approved API wallet can switch the account's mode without this hook. Treat the leaf as one path, not a gate.
contract HyperCoreSetPortfolioMarginAccountHook is BaseHyperCoreWriterHook {
    uint256 private constant DATA_LENGTH = 52;
    uint8 private constant PORTFOLIO_MARGIN_ACCOUNT = 3;

    constructor(address coreWriter_) BaseHyperCoreWriterHook(coreWriter_) { }

    /// @inheritdoc ISuperHook
    function name() external pure override returns (string memory) {
        return "HyperCore Set Portfolio Margin Account";
    }

    /// @inheritdoc ISuperHook
    function description() external pure override returns (string memory) {
        return "Enables Portfolio Margin for the executing account on HyperCore";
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
        return _coreWriterExecution(ACTION_SET_ABSTRACTION, abi.encode(account, PORTFOLIO_MARGIN_ACCOUNT));
    }

    /// @inheritdoc ISuperHookInspector
    function inspect(bytes calldata) external view override returns (bytes memory) {
        return abi.encodePacked(CORE_WRITER);
    }
}
