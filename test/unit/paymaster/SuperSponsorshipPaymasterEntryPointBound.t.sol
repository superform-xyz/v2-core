// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";
import { EntryPoint } from "account-abstraction/core/EntryPoint.sol";
import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { PackedUserOperation } from "modulekit/external/ERC4337.sol";

import { SuperSponsorshipPaymaster } from "../../../src/paymaster/SuperSponsorshipPaymaster.sol";
import { ISuperSponsorshipPaymaster } from "../../../src/interfaces/ISuperSponsorshipPaymaster.sol";
import { MockSuperVaultAggregator } from "../../mocks/MockSuperVaultAggregator.sol";

/// @dev Minimal account standing in for the SuperVaultExecutor: accepts every op and burns the gas amount
///      encoded after the strategy word, then optionally reverts.
contract GasBurnerAccount {
    function validateUserOp(PackedUserOperation calldata, bytes32, uint256) external pure returns (uint256) {
        return 0;
    }

    fallback() external payable {
        // calldata: [0:4] executeFromEntryPoint selector, [4:36] strategy, [36:68] burn, [68:100] revert flag
        (uint256 burn, bool fail) = abi.decode(msg.data[36:100], (uint256, bool));
        uint256 start = gasleft();
        while (start - gasleft() < burn) { }
        if (fail) revert("burned");
    }
}

/// @title SuperSponsorshipPaymasterEntryPointBoundTest
/// @notice Runs ops through a real EntryPoint v0.7 and checks the accounting bound: whatever
///         gas limits, gas price and actual usage a sender picks, the strategy is debited at least what the
///         EntryPoint takes from the shared deposit for that op, so `deposit >= totalAllocated` holds after every
///         bundle and a self-bundling sender never ends up with more ETH than it put in.
contract SuperSponsorshipPaymasterEntryPointBoundTest is Test {
    bytes4 internal constant EXECUTE_FROM_ENTRYPOINT_SELECTOR = 0x4fb2fbd5;
    bytes32 internal constant USER_OPERATION_EVENT =
        keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");

    EntryPoint internal entryPoint;
    SuperSponsorshipPaymaster internal paymaster;
    GasBurnerAccount internal account;

    address internal admin = makeAddr("admin");
    address internal attacker = makeAddr("attacker");
    address internal victimStrategy = makeAddr("victimStrategy");
    address internal attackerStrategy = makeAddr("attackerStrategy");

    struct OpParams {
        uint256 verificationGasLimit;
        uint256 callGasLimit;
        uint256 preVerificationGas;
        uint256 paymasterVerificationGasLimit;
        uint256 postOpGasLimit;
        uint256 price; // maxFeePerGas
        uint256 burn;
        bool fail;
    }

    function setUp() public virtual {
        entryPoint = new EntryPoint();
        MockSuperVaultAggregator aggregator = new MockSuperVaultAggregator();
        paymaster = new SuperSponsorshipPaymaster(IEntryPoint(address(entryPoint)), admin, address(aggregator));
        account = new GasBurnerAccount();

        vm.startPrank(admin);
        paymaster.setAllowedSender(victimStrategy, address(account));
        paymaster.setAllowedSender(attackerStrategy, address(account));
        vm.stopPrank();

        // The shared pool other strategies rely on.
        vm.deal(admin, 10 ether);
        vm.prank(admin);
        paymaster.fundStrategy{ value: 0.3 ether }(victimStrategy);
    }

    /*//////////////////////////////////////////////////////////////
                     LARGE UNUSED GAS LIMIT (SINGLE OP)
    //////////////////////////////////////////////////////////////*/

    /// @notice Large unused callGasLimit, sender-chosen price, sender as beneficiary.
    function test_LargeUnusedGas_SelfBundlerDoesNotProfit() public {
        (int256 net, uint256 dep, uint256 alloc) = _selfBundle(_largeUnusedGasParams(), 1);
        assertLe(net, 0, "self-bundling attacker does not profit");
        assertGe(dep, alloc, "deposit still backs every budget");
        assertEq(paymaster.getStrategyBudget(victimStrategy).balance, 0.3 ether, "victim budget untouched");
    }

    /// @notice A 4M-gas op is rejected outright under the 3M default cap.
    function test_FourMillionGasOp_RejectedByDefaultCap() public {
        OpParams memory p = _largeUnusedGasParams();
        p.callGasLimit = 3_750_000;
        uint256 capital = _totalGas(p) * p.price;
        vm.deal(attacker, capital);
        vm.prank(attacker);
        paymaster.fundStrategy{ value: capital }(attackerStrategy);
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = _op(p, attackerStrategy, entryPoint.getNonce(address(account), 0));
        vm.prank(attacker, attacker);
        vm.expectRevert();
        entryPoint.handleOps(ops, payable(attacker));
    }

    /// @notice Same property over arbitrary gas limits, prices and actual usage.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_DebitCoversEntryPointCharge(
        uint256 verificationGasLimit,
        uint256 callGasLimit,
        uint256 preVerificationGas,
        uint256 postOpGasLimit,
        uint256 price,
        uint256 burn,
        bool fail
    )
        public
    {
        OpParams memory p = _boundParams(verificationGasLimit, callGasLimit, preVerificationGas, postOpGasLimit, burn);
        p.price = bound(price, 1 gwei, 2000 gwei);
        p.fail = fail;

        (int256 net, uint256 dep, uint256 alloc) = _selfBundle(p, 1);
        assertLe(net, 0, "self-bundling sender never profits");
        assertGe(dep, alloc, "deposit >= totalAllocated");
        assertEq(paymaster.getStrategyBudget(victimStrategy).balance, 0.3 ether, "victim budget untouched");
    }

    /*//////////////////////////////////////////////////////////////
                               BUNDLES
    //////////////////////////////////////////////////////////////*/

    /// @notice Several large-unused-gas ops for the same strategy in one bundle: each pre-charge and debit stands on
    ///         its own, so batching does not let the untracked gas add up.
    function test_Bundle_FiveLargeUnusedGasOpsSameStrategy() public {
        (int256 net, uint256 dep, uint256 alloc) = _selfBundle(_largeUnusedGasParams(), 5);
        assertLe(net, 0, "no profit across a bundle");
        assertGe(dep, alloc, "deposit >= totalAllocated");
        assertEq(paymaster.getStrategyBudget(victimStrategy).balance, 0.3 ether, "victim budget untouched");
    }

    /// @notice An honest op of the victim strategy and an attacker op in the same bundle, attacker as bundler:
    ///         every op's strategy is debited at least the EntryPoint's charge for that op.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_Bundle_VictimAndAttackerOps(
        uint256 callGasLimit,
        uint256 postOpGasLimit,
        uint256 price,
        uint256 burn,
        bool fail
    )
        public
    {
        OpParams memory a = _boundParams(150_000, callGasLimit, 0, postOpGasLimit, burn);
        a.price = bound(price, 1 gwei, 500 gwei);
        a.fail = fail;
        OpParams memory v = OpParams({
            verificationGasLimit: 100_000,
            callGasLimit: 300_000,
            preVerificationGas: 50_000,
            paymasterVerificationGasLimit: 70_000,
            postOpGasLimit: 60_000,
            price: 1 gwei,
            burn: 200_000,
            fail: false
        });

        uint256 capital = _totalGas(a) * a.price;
        vm.deal(attacker, capital);
        vm.prank(attacker);
        paymaster.fundStrategy{ value: capital }(attackerStrategy);

        uint256 nonce = entryPoint.getNonce(address(account), 0);
        PackedUserOperation[] memory ops = new PackedUserOperation[](2);
        ops[0] = _op(v, victimStrategy, nonce);
        ops[1] = _op(a, attackerStrategy, nonce + 1);

        vm.recordLogs();
        vm.prank(attacker, attacker);
        entryPoint.handleOps(ops, payable(attacker));
        _assertEachDebitCoversCharge(vm.getRecordedLogs());

        assertGe(entryPoint.balanceOf(address(paymaster)), paymaster.totalAllocated(), "deposit >= totalAllocated");
    }

    /*//////////////////////////////////////////////////////////////
                         POSTOP / PRICE EDGES
    //////////////////////////////////////////////////////////////*/

    /// @notice postOpGasLimit too small for our postOp: the EntryPoint treats it as postOpReverted, never calls
    ///         postOp again and charges the deposit; the strategy keeps the full pre-charge (no refund), so the
    ///         books stay at or below the deposit and the sender only loses.
    function test_PostOpReverted_TinyPostOpLimit_SenderOnlyLoses() public {
        OpParams memory p = _largeUnusedGasParams();
        p.postOpGasLimit = 5000;
        uint256 capital = _totalGas(p) * p.price;

        (int256 net, uint256 dep, uint256 alloc) = _selfBundle(p, 1);
        assertLe(net, 0, "no profit");
        assertGe(dep, alloc, "deposit >= totalAllocated");
        // nothing was refunded: the whole pre-charge stayed debited
        assertEq(paymaster.getStrategyBudget(attackerStrategy).totalDebited, 0, "postOp never ran");
        assertEq(paymaster.getStrategyBudget(attackerStrategy).balance, 0, "pre-charge kept, budget emptied");
        assertGt(paymaster.unallocatedBalance(), 0, "uncharged part of the pre-charge is unallocated surplus");
        assertLe(paymaster.unallocatedBalance(), capital, "surplus bounded by the pre-charge");
    }

    /// @notice The EntryPoint prices the op at min(maxFeePerGas, basefee + maxPriorityFeePerGas), below the
    ///         maxFeePerGas the pre-charge used. The debit uses the effective price and still covers the charge.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_BasefeeBelowMaxFee(uint256 basefee, uint256 priority, uint256 maxFee, uint256 burn) public {
        OpParams memory p = _largeUnusedGasParams();
        p.burn = bound(burn, 0, p.callGasLimit - 40_000);
        maxFee = bound(maxFee, 1 gwei, 1000 gwei);
        basefee = bound(basefee, 0, maxFee);
        priority = bound(priority, 0, maxFee);
        vm.fee(basefee);

        uint256 capital = _totalGas(p) * maxFee;
        vm.deal(attacker, capital);
        vm.prank(attacker);
        paymaster.fundStrategy{ value: capital }(attackerStrategy);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = _op(p, attackerStrategy, entryPoint.getNonce(address(account), 0));
        ops[0].gasFees = bytes32((priority << 128) | maxFee);
        ops[0].signature = "";

        vm.recordLogs();
        vm.prank(attacker, attacker);
        entryPoint.handleOps(ops, payable(attacker));
        _assertEachDebitCoversCharge(vm.getRecordedLogs());

        _withdrawAttackerBudget();
        assertLe(attacker.balance, capital, "no profit");
        assertGe(entryPoint.balanceOf(address(paymaster)), paymaster.totalAllocated(), "deposit >= totalAllocated");
    }

    /// @notice A zero gas price is accepted and moves nothing.
    function test_ZeroPrice_NoChargeNoDebit() public {
        OpParams memory p = _largeUnusedGasParams();
        p.price = 0;
        uint256 dep0 = entryPoint.balanceOf(address(paymaster));
        (int256 net,,) = _selfBundle(p, 1);
        assertEq(net, 0);
        assertEq(entryPoint.balanceOf(address(paymaster)), dep0, "deposit unchanged");
        assertEq(paymaster.getStrategyBudget(attackerStrategy).totalDebited, 0);
    }

    /*//////////////////////////////////////////////////////////////
                        HONEST OPS: COST OF THE FIX
    //////////////////////////////////////////////////////////////*/

    /// @notice A realistic keeper op (successful, ~2/3 of callGasLimit used, 60k postOp limit). The debit covers the
    ///         charge and the over-debit is bounded by the unused postOp limit + overhead + 10% of the validation
    ///         limits' slack.
    function test_HonestKeeperOp_OverDebitBounded() public {
        OpParams memory p = OpParams({
            verificationGasLimit: 100_000,
            callGasLimit: 300_000,
            preVerificationGas: 50_000,
            paymasterVerificationGasLimit: 70_000,
            postOpGasLimit: 60_000,
            price: 1 gwei,
            burn: 200_000,
            fail: false
        });
        (uint256 debit, uint256 charge) = _runVictimOp(p);

        assertGe(debit, charge, "debit covers the EntryPoint charge");
        uint256 slackGas = p.postOpGasLimit + paymaster.postOpGasOverhead()
            + (p.verificationGasLimit + p.paymasterVerificationGasLimit + p.preVerificationGas) / 10 + 1;
        assertLe(debit - charge, slackGas * p.price, "over-debit bounded");
        console2.log("honest op: EntryPoint charge (wei)", charge);
        console2.log("honest op: strategy debit (wei)  ", debit);
        console2.log("honest op: over-debit bps        ", (debit - charge) * 10_000 / charge);
    }

    /// @notice The over-debit of honest ops accrues as unallocated deposit, which FUNDING_ROLE can credit back.
    function test_HonestOps_SurplusCanBeCreditedBack() public {
        OpParams memory p = OpParams({
            verificationGasLimit: 100_000,
            callGasLimit: 300_000,
            preVerificationGas: 50_000,
            paymasterVerificationGasLimit: 70_000,
            postOpGasLimit: 60_000,
            price: 1 gwei,
            burn: 200_000,
            fail: false
        });
        for (uint256 i; i < 3; ++i) {
            _runVictimOp(p);
        }
        uint256 surplus = paymaster.unallocatedBalance();
        assertGt(surplus, 0, "over-debit accrued as unallocated balance");

        uint256 before = paymaster.getStrategyBudget(victimStrategy).balance;
        vm.prank(admin);
        paymaster.creditStrategy(victimStrategy, surplus);
        assertEq(paymaster.getStrategyBudget(victimStrategy).balance, before + surplus);
        assertEq(entryPoint.balanceOf(address(paymaster)), paymaster.totalAllocated(), "books match deposit exactly");
    }

    /*//////////////////////////////////////////////////////////////
                              HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev A mostly unused callGasLimit that fits the 3M default cap, at a high gas price.
    function _largeUnusedGasParams() internal pure returns (OpParams memory) {
        return OpParams({
            verificationGasLimit: 80_000,
            callGasLimit: 2_750_000,
            preVerificationGas: 0,
            paymasterVerificationGasLimit: 70_000,
            postOpGasLimit: 100_000,
            price: 774 gwei,
            burn: 0,
            fail: true
        });
    }

    function _boundParams(
        uint256 verificationGasLimit,
        uint256 callGasLimit,
        uint256 preVerificationGas,
        uint256 postOpGasLimit,
        uint256 burn
    )
        internal
        pure
        returns (OpParams memory p)
    {
        // below ~60k the EntryPoint's own validation bookkeeping trips AA26
        p.verificationGasLimit = bound(verificationGasLimit, 60_000, 200_000);
        p.paymasterVerificationGasLimit =
            bound(uint256(keccak256(abi.encode(verificationGasLimit, burn))), 30_000, 200_000);
        // our postOp needs ~28k (more on a strategy's first debit: fresh `totalDebited` slot); an out-of-gas postOp
        // is covered by the postOpReverted test
        p.postOpGasLimit = bound(postOpGasLimit, 30_000, 300_000);
        uint256 maxCall = 3_000_000 - p.verificationGasLimit - p.paymasterVerificationGasLimit - p.postOpGasLimit;
        p.callGasLimit = bound(callGasLimit, 50_000, maxCall);
        p.preVerificationGas = bound(preVerificationGas, 0, maxCall - p.callGasLimit);
        p.burn = bound(burn, 0, p.callGasLimit - 40_000);
    }

    function _totalGas(OpParams memory p) internal pure returns (uint256) {
        return p.verificationGasLimit + p.callGasLimit + p.preVerificationGas + p.paymasterVerificationGasLimit
            + p.postOpGasLimit;
    }

    /// @dev Attacker funds exactly the prefund of `count` ops, bundles them as beneficiary, withdraws what is left.
    ///      `net` = ETH the attacker ends with minus ETH it started with (its own tx gas is ignored, which only
    ///      favours the attacker). Also checks the per-op debit >= charge property from the emitted events.
    function _selfBundle(OpParams memory p, uint256 count) internal returns (int256 net, uint256 dep, uint256 alloc) {
        uint256 capital = _totalGas(p) * p.price * count;
        vm.deal(attacker, capital);
        if (capital > 0) {
            vm.prank(attacker);
            paymaster.fundStrategy{ value: capital }(attackerStrategy);
        }

        uint256 nonce = entryPoint.getNonce(address(account), 0);
        PackedUserOperation[] memory ops = new PackedUserOperation[](count);
        for (uint256 i; i < count; ++i) {
            ops[i] = _op(p, attackerStrategy, nonce + i);
        }

        vm.recordLogs();
        vm.txGasPrice(p.price);
        vm.prank(attacker, attacker);
        entryPoint.handleOps(ops, payable(attacker));
        _assertEachDebitCoversCharge(vm.getRecordedLogs());

        _withdrawAttackerBudget();
        net = int256(attacker.balance) - int256(capital);
        dep = entryPoint.balanceOf(address(paymaster));
        alloc = paymaster.totalAllocated();
    }

    /// @dev The mock aggregator has no main managers; withdraw the attacker's remaining budget via FUNDING_ROLE
    ///      (same effect as `withdrawStrategyFundsAsManager`: the remaining balance goes to the attacker).
    function _withdrawAttackerBudget() internal {
        uint256 left = paymaster.getStrategyBudget(attackerStrategy).balance;
        if (left > 0) {
            vm.prank(admin);
            paymaster.withdrawStrategyFunds(attackerStrategy, attacker, left);
        }
    }

    /// @dev Runs one op billed to the victim strategy (bundled by a neutral bundler); returns its debit and charge.
    function _runVictimOp(OpParams memory p) internal returns (uint256 debit, uint256 charge) {
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = _op(p, victimStrategy, entryPoint.getNonce(address(account), 0));
        vm.recordLogs();
        vm.prank(makeAddr("bundler"), makeAddr("bundler"));
        entryPoint.handleOps(ops, payable(makeAddr("bundler")));
        (debit, charge) = _assertEachDebitCoversCharge(vm.getRecordedLogs());
    }

    /// @dev Pairs each StrategyDebited (emitted in postOp) with the UserOperationEvent that follows it and checks the
    ///      strategy's debit >= the EntryPoint's charge for that op. Returns the last pair.
    function _assertEachDebitCoversCharge(Vm.Log[] memory logs) internal pure returns (uint256 debit, uint256 charge) {
        bool pending;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == ISuperSponsorshipPaymaster.StrategyDebited.selector) {
                debit = abi.decode(logs[i].data, (uint256));
                pending = true;
            } else if (logs[i].topics[0] == USER_OPERATION_EVENT) {
                (,, charge,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
                // an op whose postOp reverted emits no StrategyDebited: its full pre-charge stays debited
                if (pending) assertGe(debit, charge, "strategy debit >= EntryPoint charge for the op");
                pending = false;
            }
        }
    }

    function _op(
        OpParams memory p,
        address strategy,
        uint256 nonce
    )
        internal
        view
        returns (PackedUserOperation memory op)
    {
        op.sender = address(account);
        op.nonce = nonce;
        op.callData =
            abi.encodePacked(EXECUTE_FROM_ENTRYPOINT_SELECTOR, abi.encode(strategy), abi.encode(p.burn, p.fail));
        op.accountGasLimits = bytes32((p.verificationGasLimit << 128) | p.callGasLimit);
        op.preVerificationGas = p.preVerificationGas;
        op.gasFees = bytes32((p.price << 128) | p.price);
        op.paymasterAndData = abi.encodePacked(
            address(paymaster), uint128(p.paymasterVerificationGasLimit), uint128(p.postOpGasLimit), strategy
        );
    }
}
