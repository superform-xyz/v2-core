// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// external
import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { IEntryPointSimulations } from "modulekit/external/ERC4337.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { TransientSlot } from "@openzeppelin/contracts/utils/TransientSlot.sol";

import { UserOperationLib } from "../vendor/account-abstraction/UserOperationLib.sol";
import { PackedUserOperation } from "modulekit/external/ERC4337.sol";

// superform
import { BasePaymaster } from "../vendor/account-abstraction/BasePaymaster.sol";
import { ISuperNativePaymaster } from "../interfaces/ISuperNativePaymaster.sol";
import { INativeFeeSponsorship } from "../interfaces/INativeFeeSponsorship.sol";

/// @title SuperNativePaymaster
/// @author Superform Labs
/// @notice A paymaster contract that allows users to pay for their operations with native tokens.
/// @dev Inspired by https://github.com/0xPolycode/klaster-smart-contracts/blob/master/contracts/KlasterPaymasterV7.so
contract SuperNativePaymaster is BasePaymaster, ISuperNativePaymaster {
    using UserOperationLib for PackedUserOperation;
    using TransientSlot for bytes32;
    using TransientSlot for TransientSlot.Uint256Slot;

    uint256 internal constant MAX_NODE_OPERATOR_PREMIUM = 10_000;

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    constructor(IEntryPoint _entryPoint) payable BasePaymaster(_entryPoint) { }

    /*//////////////////////////////////////////////////////////////
                                 VIEW METHODS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperNativePaymaster
    function calculateRefund(
        uint256 maxGasLimit,
        uint256 maxFeePerGas,
        uint256 actualGasCost,
        uint256 nodeOperatorPremium
    )
        public
        pure
        returns (uint256 refund)
    {
        if (nodeOperatorPremium > MAX_NODE_OPERATOR_PREMIUM) revert INVALID_NODE_OPERATOR_PREMIUM();
        uint256 costWithPremium =
            Math.mulDiv(actualGasCost, MAX_NODE_OPERATOR_PREMIUM + nodeOperatorPremium, MAX_NODE_OPERATOR_PREMIUM);

        uint256 maxCost = maxGasLimit * maxFeePerGas;
        if (costWithPremium < maxCost) {
            refund = maxCost - costWithPremium;
        }
    }

    /*//////////////////////////////////////////////////////////////
                                 EXTERNAL METHODS
    //////////////////////////////////////////////////////////////*/
    /// @inheritdoc ISuperNativePaymaster
    function handleOps(PackedUserOperation[] calldata ops) public payable {
        uint256 balance = address(this).balance;
        uint256 withdrawnAmount = _handleOps(ops, balance);
        emit UserOperationsHandled(msg.sender, ops.length, balance, withdrawnAmount);
    }

    uint256 internal constant MAX_DEPOSITS = 50;

    /// @inheritdoc ISuperNativePaymaster
    function handleOpsWithRefunds(
        PackedUserOperation[] calldata ops,
        uint256[] calldata userPaidGasWei,
        NativeFeeDeposit[] calldata deposits,
        address sponsorship
    )
        external
        payable
    {
        if (ops.length != userPaidGasWei.length) revert INVALID_GAS_CONTRIBUTION();
        uint256 totalNative = deposits.length == 0 ? 0 : _depositNativeFees(deposits, sponsorship);
        uint256 gasAmount = msg.value - totalNative;
        _authorizeRefunds(ops, userPaidGasWei, gasAmount);
        uint256 withdrawnAmount = _handleOps(ops, gasAmount);
        emit UserOperationsHandled(msg.sender, ops.length, gasAmount, withdrawnAmount);
        if (deposits.length != 0) emit SponsorNativeAndHandleOps(msg.sender, totalNative, ops.length);
    }

    function _authorizeRefunds(
        PackedUserOperation[] calldata ops,
        uint256[] calldata userPaidGasWei,
        uint256 remaining
    )
        private
    {
        // Only the caller advancing gas sets the allocation. User-controlled paymasterAndData cannot opt in.
        // EntryPoint validates every op before execution, so bind each one-shot amount to the exact operation.
        for (uint256 i; i < ops.length; ++i) {
            uint256 paid = userPaidGasWei[i];
            if (paid == 0) continue;
            if (paid > remaining || address(bytes20(ops[i].paymasterAndData)) != address(this)) {
                revert INVALID_GAS_CONTRIBUTION();
            }
            remaining -= paid;
            entryPoint.getUserOpHash(ops[i]).asUint256().tstore(paid);
        }
    }

    /// @inheritdoc ISuperNativePaymaster
    function sponsorNativeAndHandleOps(
        PackedUserOperation[] calldata ops,
        NativeFeeDeposit[] calldata deposits,
        address sponsorship
    )
        external
        payable
    {
        uint256 totalNative = _depositNativeFees(deposits, sponsorship);
        _handleOps(ops, msg.value - totalNative);
        emit SponsorNativeAndHandleOps(msg.sender, totalNative, ops.length);
    }

    function _depositNativeFees(
        NativeFeeDeposit[] calldata deposits,
        address sponsorship
    )
        private
        returns (uint256 totalNative)
    {
        if (sponsorship == address(0)) revert INVALID_SPONSORSHIP();
        if (deposits.length > MAX_DEPOSITS) revert TOO_MANY_DEPOSITS();

        // Pre-validate total native amount before sending any ETH
        uint256 depositsLength = deposits.length;
        for (uint256 i; i < depositsLength; ++i) {
            totalNative += deposits[i].amount;
        }
        if (totalNative > msg.value) revert NATIVE_AMOUNT_EXCEEDS_VALUE();

        // Deposit into sponsorship (caller is the sponsor of record, so they can reclaim unused deposits)
        for (uint256 i; i < depositsLength; ++i) {
            INativeFeeSponsorship(sponsorship).depositForAccount{ value: deposits[i].amount }(
                msg.sender, deposits[i].account
            );
        }
    }

    function _handleOps(
        PackedUserOperation[] calldata ops,
        uint256 gasAmount
    )
        private
        returns (uint256 withdrawnAmount)
    {
        if (gasAmount > 0) {
            (bool success,) = payable(address(entryPoint)).call{ value: gasAmount }("");
            if (!success) revert INSUFFICIENT_BALANCE();
        }

        // NOTE: `handleOps` reverts only when an op fails VALIDATION. An op that reverts during EXECUTION leaves
        // this transaction successful, so the sponsorship deposits made above are NOT rolled back. That is
        // intentional: `msg.sender` is the sponsor of record and can reclaim unused deposits from the sponsorship.
        entryPoint.handleOps(ops, payable(msg.sender));

        // Withdraw remaining deposit back to bundler
        withdrawnAmount = entryPoint.getDepositInfo(address(this)).deposit;
        if (withdrawnAmount > 0) {
            entryPoint.withdrawTo(payable(msg.sender), withdrawnAmount);
        }
    }

    /// @notice Simulate the handling of a user operation.
    /// @dev used by Bundler to validate a user operation before executing it.
    /// @dev `EntryPointSimulations` is not deployed. This works only with an `eth_call` while changing
    ///      the bytecode of `EntryPoint` with the one from `EntryPointSimulations`.
    /// @param op The user operation to simulate.
    /// @param target The target address of the user operation.
    /// @param callData The call data for the user operation.
    function simulateHandleOp(
        PackedUserOperation calldata op,
        address target,
        bytes calldata callData
    )
        external
        payable
        returns (IEntryPointSimulations.ExecutionResult memory)
    {
        if (msg.value == 0) {
            revert EMPTY_MESSAGE_VALUE();
        }
        IEntryPointSimulations entryPointWithSimulations = _getEntryPointWithSimulations();
        entryPointWithSimulations.depositTo{ value: msg.value }(address(this));
        return entryPointWithSimulations.simulateHandleOp(op, target, callData);
    }

    /// @notice Simulate the validation of a user operation.
    /// @dev used by Bundler to validate a user operation before executing it.
    /// @dev `EntryPointSimulations` is not deployed. This works only with an `eth_call` while changing
    ///      the bytecode of `EntryPoint` with the one from `EntryPointSimulations`.
    /// @param op The user operation to simulate.
    function simulateValidation(PackedUserOperation calldata op)
        external
        payable
        returns (IEntryPointSimulations.ValidationResult memory)
    {
        if (msg.value == 0) {
            revert EMPTY_MESSAGE_VALUE();
        }
        IEntryPointSimulations entryPointWithSimulations = _getEntryPointWithSimulations();
        entryPointWithSimulations.depositTo{ value: msg.value }(address(this));
        return entryPointWithSimulations.simulateValidation(op);
    }

    /*//////////////////////////////////////////////////////////////
                                 INTERNAL METHODS
    //////////////////////////////////////////////////////////////*/
    function _validatePaymasterUserOp(
        PackedUserOperation calldata userOp,
        bytes32 userOpHash,
        uint256
    )
        internal
        virtual
        override
        returns (bytes memory context, uint256 validationData)
    {
        (uint256 maxGasLimit, uint256 nodeOperatorPremium, uint256 postOpGas) =
            abi.decode(userOp.paymasterAndData[PAYMASTER_DATA_OFFSET:], (uint256, uint256, uint256));

        if (nodeOperatorPremium > MAX_NODE_OPERATOR_PREMIUM) {
            revert INVALID_NODE_OPERATOR_PREMIUM();
        }
        TransientSlot.Uint256Slot slot = userOpHash.asUint256();
        uint256 paid = slot.tload();
        if (paid != 0) {
            slot.tstore(0);
            if (paid > maxGasLimit * userOp.unpackMaxFeePerGas()) revert INVALID_GAS_CONTRIBUTION();
        }
        return (
            abi.encode(
                userOp.sender,
                userOp.unpackMaxFeePerGas(),
                userOp.unpackMaxPriorityFeePerGas(),
                maxGasLimit,
                nodeOperatorPremium,
                postOpGas,
                paid
            ),
            0
        );
    }

    /// @notice Handle the post-operation logic.
    ///         Gives back a refund to the userOp.sender if the sender has overpaid for a SUCCESSFUL execution.
    /// @dev Verified to be called only through the entryPoint.
    ///      If subclass returns a non-empty context from validatePaymasterUserOp, it must also implement this method.
    /// @dev REFUND ONLY ON SUCCESS. The native refund is paid out of this paymaster's EntryPoint deposit, which the
    ///      bundler funds in `handleOps`/`sponsorNativeAndHandleOps`. The ERC-20 gas fee is collected by a hook
    ///      DURING execution, so when the userOp reverts that fee was never paid: refunding anyway hands the sender
    ///      bundler-funded native value for an operation it did not pay for. EntryPoint still charges this paymaster
    ///      for the gas actually consumed and returns the unused prefund to the deposit, which the wrapper then
    ///      sweeps back to its caller — so skipping the refund loses nothing that is owed.
    ///      Returning normally (rather than reverting) is deliberate: a reverting postOp makes EntryPoint re-enter
    ///      with `postOpReverted` and recovers no part of the unpaid token fee.
    /// @dev The caller authorizes the user's contribution separately from the operation. Unallocated gas
    ///      refunds stay in the EntryPoint deposit for the caller to recover after the batch.
    /// @param mode opSucceeded - userOp succeeded; opReverted - userOp reverted but gas is still owed;
    ///             postOpReverted - never passed to `postOp` by EntryPoint v0.7, handled here for completeness.
    /// @param context The context value returned by validatePaymasterUserOp.
    /// @param actualGasCost The actual gas used so far (without this postOp call).
    function _postOp(
        PostOpMode mode,
        bytes calldata context,
        uint256 actualGasCost,
        uint256
    )
        /**
         * actualUserOpFeePerGas
         */
        internal
        virtual
        override
    {
        // Failed operation: no refund, no withdrawal. Keep the diagnostic event so the callback stays observable.
        if (mode != PostOpMode.opSucceeded) {
            emit SuperNativePaymasterPostOp(context);
            return;
        }

        (
            address sender,
            uint256 maxFeePerGas,
            uint256 maxPriorityFeePerGas,
            uint256 maxGasLimit,
            uint256 nodeOperatorPremium,
            uint256 postOpGas,
            uint256 paid
        ) = abi.decode(context, (address, uint256, uint256, uint256, uint256, uint256, uint256));

        if (paid == 0) {
            emit SuperNativePaymasterPostOp(context);
            return;
        }

        uint256 price = _getPriceFee(maxFeePerGas, maxPriorityFeePerGas);
        actualGasCost += (postOpGas * price);
        uint256 refund = calculateRefund(maxGasLimit, maxFeePerGas, actualGasCost, nodeOperatorPremium);
        if (refund > 0) {
            uint256 deposit = entryPoint.getDepositInfo(address(this)).deposit;
            // Split only available funds. EntryPoint still holds the prefund during postOp.
            uint256 maxCost = maxGasLimit * maxFeePerGas;
            uint256 refundAmount = Math.mulDiv(Math.min(refund, deposit), paid, maxCost);
            if (refundAmount > 0) {
                entryPoint.withdrawTo(payable(sender), refundAmount);
                emit SuperNativePaymasterRefund(sender, refundAmount, Math.mulDiv(refund, paid, maxCost));
            }
        }

        emit SuperNativePaymasterPostOp(context);
    }

    /*//////////////////////////////////////////////////////////////
                                 PRIVATE METHODS
    //////////////////////////////////////////////////////////////*/
    function _getEntryPointWithSimulations() private view returns (IEntryPointSimulations) {
        return IEntryPointSimulations(address(entryPoint));
    }

    function _getPriceFee(uint256 maxFeePerGas, uint256 maxPriorityFeePerGas) private view returns (uint256) {
        if (maxFeePerGas == maxPriorityFeePerGas) {
            //legacy mode (for networks that don't support basefee opcode)
            return maxFeePerGas;
        }

        return Math.min(maxFeePerGas, maxPriorityFeePerGas + block.basefee);
    }
}
