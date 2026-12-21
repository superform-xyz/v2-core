// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Client } from "./Client.sol";

/// @title IRouterClient
/// @notice Minimal interface of the Chainlink CCIP Router used by Superform CCIP hooks
/// @dev Vendored from smartcontractkit/chainlink-ccip `chains/evm/contracts/interfaces/IRouterClient.sol` (MIT).
interface IRouterClient {
    error UnsupportedDestinationChain(uint64 destChainSelector);
    error InsufficientFeeTokenAmount();
    error InvalidMsgValue();

    /// @notice Checks whether a destination chain is supported by the router
    /// @param destChainSelector The CCIP chain selector of the destination chain
    /// @return supported True when the destination chain has a configured lane
    function isChainSupported(uint64 destChainSelector) external view returns (bool supported);

    /// @notice Quotes the fee for sending a message
    /// @param destinationChainSelector The CCIP chain selector of the destination chain
    /// @param message The message to quote
    /// @return fee The fee, denominated in `message.feeToken` (native when address(0))
    function getFee(
        uint64 destinationChainSelector,
        Client.EVM2AnyMessage memory message
    )
        external
        view
        returns (uint256 fee);

    /// @notice Sends a message to the destination chain
    /// @dev With a native fee the router keeps the whole msg.value; any overpayment is NOT refunded
    /// @param destinationChainSelector The CCIP chain selector of the destination chain
    /// @param message The message to send
    /// @return messageId The CCIP message id
    function ccipSend(
        uint64 destinationChainSelector,
        Client.EVM2AnyMessage calldata message
    )
        external
        payable
        returns (bytes32 messageId);
}
