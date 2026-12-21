// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @title Client
/// @notice Minimal subset of Chainlink CCIP's `Client` library (EVM source, native-fee token transfers)
/// @dev Vendored from smartcontractkit/chainlink-ccip `chains/evm/contracts/libraries/Client.sol` (MIT).
///      Only the structs and extra-args encoding used by the Superform CCIP hooks are kept.
library Client {
    /// @notice A token and amount pair carried by a CCIP message
    struct EVMTokenAmount {
        address token;
        uint256 amount;
    }

    /// @notice A CCIP message sent from an EVM chain
    /// @param receiver abi.encode(receiver address) for EVM destinations
    /// @param data Payload passed to the receiver's `ccipReceive` (empty for a pure token transfer)
    /// @param tokenAmounts Tokens and amounts to bridge
    /// @param feeToken Fee token, address(0) means the fee is paid in native gas token via msg.value
    /// @param extraArgs Encoded extra args (see `GenericExtraArgsV2`)
    struct EVM2AnyMessage {
        bytes receiver;
        bytes data;
        EVMTokenAmount[] tokenAmounts;
        address feeToken;
        bytes extraArgs;
    }

    /// @notice Tag of the generic extra args V2 encoding (accepted by CCIP 1.5, 1.6 and 2.0 lanes)
    bytes4 internal constant GENERIC_EXTRA_ARGS_V2_TAG = 0x181dcf10;

    /// @notice Generic extra args V2
    /// @param gasLimit Gas limit for the destination `ccipReceive` call (0 = no callback)
    /// @param allowOutOfOrderExecution Whether the message may execute out of order on the destination
    struct GenericExtraArgsV2 {
        uint256 gasLimit;
        bool allowOutOfOrderExecution;
    }

    /// @notice Encodes generic extra args V2 with their tag
    function _argsToBytes(GenericExtraArgsV2 memory extraArgs) internal pure returns (bytes memory bts) {
        return abi.encodeWithSelector(GENERIC_EXTRA_ARGS_V2_TAG, extraArgs);
    }
}
