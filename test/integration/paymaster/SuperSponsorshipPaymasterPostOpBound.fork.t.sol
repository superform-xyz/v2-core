// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";
import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { PackedUserOperation } from "modulekit/external/ERC4337.sol";

import { SuperSponsorshipPaymaster } from "../../../src/paymaster/SuperSponsorshipPaymaster.sol";
import { ISuperSponsorshipPaymaster } from "../../../src/interfaces/ISuperSponsorshipPaymaster.sol";

interface IMainManager {
    function getMainManager(address strategy) external view returns (address);
}

/// @title SuperSponsorshipPaymasterPostOpBoundForkTest
/// @notice Replays two recorded self-bundled UserOps against SuperSponsorshipPaymaster 0xBdf5…7Ef9 on Base and
///         Ethereum (same sender, same calldata, forked at the block before each transaction) to check that a
///         strategy is debited at least what the EntryPoint takes from the shared deposit for its op.
///
///         Shape of the op: a sender that is primary manager of its own strategy funds that strategy's budget,
///         bundles one UserOp with a large unused callGasLimit at a high gas price with itself as beneficiary,
///         then withdraws the remaining budget. EntryPoint v0.7 charges the deposit the 10% unused-gas penalty
///         and the postOp gas after `postOp` returns; VERSION 7 debited only `actualGasCost + overhead * price`.
///
///         - `*_V7_*` : reference. VERSION 7 under-debits (deposit falls below totalAllocated).
///         - `*_V8_*` : VERSION 8 etched over the same address (same storage); the debit covers the charge.
contract SuperSponsorshipPaymasterPostOpBoundForkTest is Test {
    address internal constant PAYMASTER = 0xBdf571ce14e228B370Bf6B4e5fd4cD19013e7Ef9;
    address internal constant ENTRYPOINT = 0x0000000071727De22E5E9d8BAf0edAc6f37da032;
    address internal constant AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant SENDER_EOA = 0xA0FfA2d140c9C64ed86a93Bd71b9794f8424c8B1;
    address internal constant SENDER_CONTRACT = 0xc70B703829E848EDB53f33C775C0948402EdAbbc;

    // Base: tx 0xc2fdfb5e146eb4b0c1e8f09ac497da115e6c2c7f9cb94ca55e874e57fa30a512 in block 71750060
    uint256 internal constant BASE_FORK_BLOCK = 71_750_059;
    address internal constant BASE_OTHER_STRATEGY = 0x5bE8c059A8E101d24B107aFb5A013feF505280b9; // superUSDC
    // Ethereum: tx 0xfc6dc47db7e949cfaacaf0df27d1d34a72233b518370d804f0bad35942997f38 in block 26652589
    uint256 internal constant ETH_FORK_BLOCK = 26_652_588;
    address internal constant ETH_OTHER_STRATEGY = 0x41A9Eb398518D2487301c61D2b33E4e966A9F1DD; // superUSDC

    uint256 internal constant REPLAY_TX_GAS = 4_800_000;
    /// @dev Storage slot of `_maxGasPerOp` (VERSION 8 appends it after `globalPaused`, slot 6).
    uint256 internal constant MAX_GAS_PER_OP_SLOT = 7;

    /*//////////////////////////////////////////////////////////////
                                BASE
    //////////////////////////////////////////////////////////////*/

    function test_Base_V7_UnderDebitsTheSharedDeposit() public {
        vm.createSelectFork(vm.envString("BASE_RPC_URL"), BASE_FORK_BLOCK);
        _assertV7UnderDebits(_baseCalldata(), BASE_OTHER_STRATEGY);
    }

    function test_Base_V7_InnerSteps_SenderGains() public {
        vm.createSelectFork(vm.envString("BASE_RPC_URL"), BASE_FORK_BLOCK);
        (bool accepted, int256 net) = _runInnerSteps(_baseCalldata());
        assertTrue(accepted);
        assertGt(net, 0, "VERSION 7: the inner steps leave the sender ahead");
    }

    function test_Base_V8_InnerSteps_DebitCoversCharge() public {
        vm.createSelectFork(vm.envString("BASE_RPC_URL"), BASE_FORK_BLOCK);
        _etchV8Paymaster();
        _assertV8InnerStepsCovered(_baseCalldata(), BASE_OTHER_STRATEGY);
    }

    function test_Base_V8_ReplayedTxReverts() public {
        vm.createSelectFork(vm.envString("BASE_RPC_URL"), BASE_FORK_BLOCK);
        _etchV8Paymaster();
        _assertV8Reverts(_baseCalldata(), BASE_OTHER_STRATEGY);
    }

    /*//////////////////////////////////////////////////////////////
                              ETHEREUM
    //////////////////////////////////////////////////////////////*/

    function test_Ethereum_V7_UnderDebitsTheSharedDeposit() public {
        vm.createSelectFork(vm.envString("ETHEREUM_RPC_URL"), ETH_FORK_BLOCK);
        _assertV7UnderDebits(_ethCalldata(), ETH_OTHER_STRATEGY);
    }

    function test_Ethereum_V7_InnerSteps_SenderGains() public {
        vm.createSelectFork(vm.envString("ETHEREUM_RPC_URL"), ETH_FORK_BLOCK);
        (bool accepted, int256 net) = _runInnerSteps(_ethCalldata());
        assertTrue(accepted);
        assertGt(net, 0, "VERSION 7: the inner steps leave the sender ahead");
    }

    function test_Ethereum_V8_InnerSteps_DebitCoversCharge() public {
        vm.createSelectFork(vm.envString("ETHEREUM_RPC_URL"), ETH_FORK_BLOCK);
        _etchV8Paymaster();
        _assertV8InnerStepsCovered(_ethCalldata(), ETH_OTHER_STRATEGY);
    }

    function test_Ethereum_V8_ReplayedTxReverts() public {
        vm.createSelectFork(vm.envString("ETHEREUM_RPC_URL"), ETH_FORK_BLOCK);
        _etchV8Paymaster();
        _assertV8Reverts(_ethCalldata(), ETH_OTHER_STRATEGY);
    }

    /*//////////////////////////////////////////////////////////////
                              HELPERS
    //////////////////////////////////////////////////////////////*/

    function _assertV7UnderDebits(bytes memory data, address otherStrategy) internal {
        assertEq(SuperSponsorshipPaymaster(payable(PAYMASTER)).VERSION(), 7, "deployed code is VERSION 7");
        (uint256 dep0, uint256 alloc0) = _state();
        assertGe(dep0, alloc0, "deposit covers allocations before the replay");

        (bool ok, uint256 senderGain) = _replay(data);
        assertTrue(ok, "replayed tx succeeds against VERSION 7");

        (uint256 dep1, uint256 alloc1) = _state();
        console2.log("v7: deposit before / after", dep0, dep1);
        console2.log("v7: totalAllocated before / after", alloc0, alloc1);
        console2.log("v7: sender gain (wei)", senderGain);

        assertLt(dep1, alloc1, "shared deposit no longer backs the books");
        assertGt(alloc1 - dep1, (alloc0 * 90) / 100, "over 90% of allocations left unbacked");
        assertFalse(_otherStrategyCanWithdraw(otherStrategy), "other strategy cannot withdraw its budget");
    }

    function _assertV8Reverts(bytes memory data, address otherStrategy) internal {
        assertEq(SuperSponsorshipPaymaster(payable(PAYMASTER)).VERSION(), 8, "fixed code etched");
        (uint256 dep0, uint256 alloc0) = _state();

        (bool ok, uint256 senderGain) = _replay(data);
        (uint256 dep1, uint256 alloc1) = _state();
        console2.log("v8: replayed tx success =", ok);
        console2.log("v8: deposit before / after", dep0, dep1);
        console2.log("v8: totalAllocated before / after", alloc0, alloc1);

        // The whole tx reverts: the sender's contract cannot repay its flash loan. State is unchanged, so the
        // accounting itself is checked separately on committed state by `_assertV8InnerStepsCovered`.
        assertFalse(ok, "replayed tx reverts against VERSION 8");
        assertEq(senderGain, 0, "sender gains nothing");
        assertEq(dep1, dep0, "deposit unchanged");
        assertTrue(_otherStrategyCanWithdraw(otherStrategy), "other strategy can still withdraw its budget");
    }

    /// @dev Runs the sender contract's inner steps on committed state (no flash loan, so nothing reverts):
    ///      fund its own strategy with the prefund, bundle the decoded op with itself as beneficiary, withdraw
    ///      the remaining budget as primary manager. Then checks the books and the sender's net.
    function _assertV8InnerStepsCovered(bytes memory data, address otherStrategy) internal {
        // Under the 3M default cap the replayed 4M-gas op is rejected outright...
        uint256 snap = vm.snapshotState();
        (bool acceptedAtDefault,) = _runInnerSteps(data);
        assertFalse(acceptedAtDefault, "4M-gas op rejected by the 3M default cap");
        vm.revertToState(snap);

        // ...and even with the cap raised to admit it, the debit bound makes it a loss.
        vm.store(PAYMASTER, bytes32(MAX_GAS_PER_OP_SLOT), bytes32(uint256(4_000_000)));
        (bool accepted, int256 net) = _runInnerSteps(data);
        assertTrue(accepted, "op admitted once the cap is raised to 4M");
        (uint256 dep1, uint256 alloc1) = _state();
        console2.log("v8, inner steps: sender net (wei)");
        console2.logInt(net);
        assertLt(net, 0, "sender pays more than it gets back");
        assertGe(dep1, alloc1, "deposit still backs every budget");
        assertTrue(_otherStrategyCanWithdraw(otherStrategy), "other strategy can still withdraw its budget");
    }

    function _runInnerSteps(bytes memory data) internal returns (bool accepted, int256 net) {
        (uint256 capital, PackedUserOperation memory op) = this.decodeSenderCall(data);
        address strategy = address(bytes20(this.slice(op.paymasterAndData, 52, 72)));
        uint256 bal0 = SENDER_CONTRACT.balance;
        vm.deal(SENDER_CONTRACT, bal0 + capital);

        vm.startPrank(SENDER_CONTRACT, SENDER_EOA);
        SuperSponsorshipPaymaster(payable(PAYMASTER)).fundStrategy{ value: capital }(strategy);
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        (bool ok,) = ENTRYPOINT.call(abi.encodeWithSelector(bytes4(0x765e827f), ops, SENDER_CONTRACT));
        if (!ok) {
            vm.stopPrank();
            return (false, 0);
        }
        uint256 left = SuperSponsorshipPaymaster(payable(PAYMASTER)).getStrategyBudget(strategy).balance;
        if (left > 0) SuperSponsorshipPaymaster(payable(PAYMASTER)).withdrawStrategyFundsAsManager(strategy, left);
        vm.stopPrank();

        accepted = true;
        net = int256(SENDER_CONTRACT.balance) - int256(bal0 + capital);
    }

    /// @dev The sender contract's entry point takes (uint256 flashAmount, PackedUserOperation op, bytes signature,
    ///      uint256): the op is passed unsigned and the session-key signature separately.
    function decodeSenderCall(bytes calldata data)
        external
        pure
        returns (uint256 capital, PackedUserOperation memory op)
    {
        bytes memory signature;
        (capital, op, signature) = abi.decode(data[4:], (uint256, PackedUserOperation, bytes));
        op.signature = signature;
    }

    function slice(bytes calldata b, uint256 from, uint256 to) external pure returns (bytes memory) {
        return b[from:to];
    }

    /// @dev Sends the recorded transaction (same sender and calldata) to its contract.
    function _replay(bytes memory data) internal returns (bool ok, uint256 senderGain) {
        uint256 before = SENDER_EOA.balance + SENDER_CONTRACT.balance;
        vm.prank(SENDER_EOA, SENDER_EOA);
        (ok,) = SENDER_CONTRACT.call{ gas: REPLAY_TX_GAS }(data);
        // the sender's contract may forward proceeds to its EOA or keep them; count both, as a difference
        uint256 after_ = SENDER_EOA.balance + SENDER_CONTRACT.balance;
        senderGain = after_ > before ? after_ - before : 0;
    }

    function _etchV8Paymaster() internal {
        SuperSponsorshipPaymaster fixed_ =
            new SuperSponsorshipPaymaster(IEntryPoint(ENTRYPOINT), address(this), AGGREGATOR);
        // Storage layout is unchanged between VERSION 7 and 8; immutables (entryPoint, aggregator) match.
        vm.etch(PAYMASTER, address(fixed_).code);
    }

    function _state() internal view returns (uint256 deposit, uint256 allocated) {
        deposit = IEntryPoint(ENTRYPOINT).balanceOf(PAYMASTER);
        allocated = SuperSponsorshipPaymaster(payable(PAYMASTER)).totalAllocated();
    }

    function _otherStrategyCanWithdraw(address strategy) internal returns (bool ok) {
        uint256 bal = SuperSponsorshipPaymaster(payable(PAYMASTER)).getStrategyBudget(strategy).balance;
        if (bal == 0) return true;
        vm.prank(IMainManager(AGGREGATOR).getMainManager(strategy));
        try SuperSponsorshipPaymaster(payable(PAYMASTER)).withdrawStrategyFundsAsManager(strategy, bal) {
            ok = true;
        } catch { }
    }

    function _baseCalldata() internal pure returns (bytes memory) {
        return hex"0012ec630000000000000000000000000000000000000000000000002afad9f2ea9c9944000000000000000000000000"
            hex"000000000000000000000000000000000000008000000000000000000000000000000000000000000000000000000000"
            hex"0000042000000000000000000000000000000000000000000000000003703a655a72ed8a000000000000000000000000"
            hex"183e3171eef801ce2a29fd48b3b21188f241875d000000003a5970398f47c72feb910fb0a9326866250fac8300000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000120000000000000000000000000"
            hex"000000000000000000000000000000000000014000000000000000000000000000013880000000000000000000000000"
            hex"0039387000000000000000000000000000000000000000000000000000000000000000000000000000000000000000b4"
            hex"454db10a0000000000000000000000b4454db10a00000000000000000000000000000000000000000000000000000000"
            hex"000003000000000000000000000000000000000000000000000000000000000000000380000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000001844fb2fbd50000000000000000000000003a5970398f47c72feb910fb0a9326866250fac830000000000000000"
            hex"000000000000000000000000000000000000000000000040000000000000000000000000000000000000000000000000"
            hex"00000000000000a000000000000000000000000000000000000000000000000000000000000000c00000000000000000"
            hex"0000000000000000000000000000000000000000000000e0000000000000000000000000000000000000000000000000"
            hex"000000000000010000000000000000000000000000000000000000000000000000000000000001200000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000048bdf571ce14e228b370bf6b4e5fd4cd19013e7ef90000000000000000"
            hex"0000000000011170000000000000000000000000000186a03a5970398f47c72feb910fb0a9326866250fac8300000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000041066ebbd3ec1ae9461461e8ad"
            hex"f2172c0fcfdcce1cbb2517cbef1aaf606adb81b26990be5a7a2fdb840cf7f4793c37a5dcd822e6cf14302fc3db6ee1e9"
            hex"74b306f21b00000000000000000000000000000000000000000000000000000000000000";
    }

    function _ethCalldata() internal pure returns (bytes memory) {
        return hex"0012ec63000000000000000000000000000000000000000000000000199090aae20f11bc000000000000000000000000"
            hex"000000000000000000000000000000000000008000000000000000000000000000000000000000000000000000000000"
            hex"00000420000000000000000000000000000000000000000000000000020b90b182b98689000000000000000000000000"
            hex"183e3171eef801ce2a29fd48b3b21188f241875d00000000e7e7f3743d82c64a71d6db597d26665cfae951b200000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000120000000000000000000000000"
            hex"000000000000000000000000000000000000014000000000000000000000000000013880000000000000000000000000"
            hex"00393870000000000000000000000000000000000000000000000000000000000000000000000000000000000000006b"
            hex"39e5469900000000000000000000006b39e5469900000000000000000000000000000000000000000000000000000000"
            hex"000003000000000000000000000000000000000000000000000000000000000000000380000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000001844fb2fbd5000000000000000000000000e7e7f3743d82c64a71d6db597d26665cfae951b20000000000000000"
            hex"000000000000000000000000000000000000000000000040000000000000000000000000000000000000000000000000"
            hex"00000000000000a000000000000000000000000000000000000000000000000000000000000000c00000000000000000"
            hex"0000000000000000000000000000000000000000000000e0000000000000000000000000000000000000000000000000"
            hex"000000000000010000000000000000000000000000000000000000000000000000000000000001200000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000048bdf571ce14e228b370bf6b4e5fd4cd19013e7ef90000000000000000"
            hex"0000000000011170000000000000000000000000000186a0e7e7f3743d82c64a71d6db597d26665cfae951b200000000"
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000000000000000000000000000000000000413e7195af2b7070b9ae927044"
            hex"29efd0633a03f029c2346f7cba431ddefd8ff8546e0bdc6e59a95658573cfab4e145eafe2ed8b74bed6dde9dc67f3053"
            hex"07c0fc461c00000000000000000000000000000000000000000000000000000000000000";
    }
}
