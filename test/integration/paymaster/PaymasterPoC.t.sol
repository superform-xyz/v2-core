// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

// external
import { PackedUserOperation } from "modulekit/external/ERC4337.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { PaymasterHelper } from "./PaymasterHelper.t.sol";
import "forge-std/console2.sol";
import "forge-std/Test.sol";

// Superform
import { ISuperExecutor } from "../../../src/interfaces/ISuperExecutor.sol";
import { ISuperNativePaymaster } from "../../../src/interfaces/ISuperNativePaymaster.sol";
import { SuperNativePaymaster } from "../../../src/paymaster/SuperNativePaymaster.sol";
import { UserOperationLib } from "../../../src/vendor/account-abstraction/UserOperationLib.sol";

contract PoC is PaymasterHelper {
    address[] public attesters;
    uint8 public threshold;

    bytes public mockSignature;

    // Define a struct to hold test data to avoid stack too deep errors
    struct TestData {
        address nexusAccount;
        uint256 amount;
        address[] hooksAddresses;
        bytes[] hooksData;
        ISuperExecutor.ExecutorEntry entry;
        uint256 maxGasLimit;
        SuperNativePaymaster paymaster;
        uint128 paymasterVerificationGasLimit;
        uint128 paymasterPostOpGasLimit;
        bytes paymasterData;
        bytes paymasterAndData;
        PackedUserOperation[] ops;
    }

    function setUp() public override {
        blockNumber = ETH_BLOCK;
        super.setUp();
        attesters = new address[](1);
        attesters[0] = address(MANAGER);
        threshold = 1;

        mockSignature = abi.encodePacked(hex"41414141");
    }

    function test_extraGas() public {
        TestData memory data;

        // create account
        data.nexusAccount = _createWithNexus(attesters, threshold, 0);

        // fund account
        vm.deal(data.nexusAccount, LARGE);

        data.amount = 10e18;

        // add tokens to account
        _getTokens(CHAIN_1_WETH, data.nexusAccount, data.amount);

        // create SuperExecutor data
        data.hooksAddresses = new address[](1);
        data.hooksData = new bytes[](1);
        data.hooksAddresses[0] = approveHook;
        data.hooksData[0] = _createApproveHookData(CHAIN_1_WETH, address(MANAGER), data.amount, false);
        data.entry = ISuperExecutor.ExecutorEntry({ hooksAddresses: data.hooksAddresses, hooksData: data.hooksData });

        // create paymaster
        // set maxGasLimit
        // paymasterVerificationGasLimit + paymasterPostOpGasLimit + callGasLimit + verificationGasLimit +
        // preVerificationGas
        // every value was set to 10e6, so in total we have 50e6
        data.maxGasLimit = 50e6;

        data.paymaster = new SuperNativePaymaster(IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032));
        data.paymasterVerificationGasLimit = 10e6;
        data.paymasterPostOpGasLimit = 10e6;
        data.paymasterData = abi.encode(data.maxGasLimit, uint256(0), uint256(10e6)); // premium is zero
        data.paymasterAndData = abi.encodePacked(
            address(data.paymaster),
            data.paymasterVerificationGasLimit,
            data.paymasterPostOpGasLimit,
            data.paymasterData
        );

        data.ops = _createUserOpWithPaymaster(data.nexusAccount, data.entry, data.paymasterAndData);

        _assertNoDirectCashback(data);
    }

    function test_incorrectFees() public {
        TestData memory data;

        // create account
        data.nexusAccount = _createWithNexus(attesters, threshold, 0);

        // fund account
        vm.deal(data.nexusAccount, LARGE);

        data.amount = 10e18;

        // add tokens to account
        _getTokens(CHAIN_1_WETH, data.nexusAccount, data.amount);

        // create SuperExecutor data
        data.hooksAddresses = new address[](1);
        data.hooksData = new bytes[](1);
        data.hooksAddresses[0] = approveHook;
        data.hooksData[0] = _createApproveHookData(CHAIN_1_WETH, address(MANAGER), data.amount, false);
        data.entry = ISuperExecutor.ExecutorEntry({ hooksAddresses: data.hooksAddresses, hooksData: data.hooksData });

        // create paymaster
        // set maxGasLimit
        // paymasterVerificationGasLimit + paymasterPostOpGasLimit + callGasLimit + verificationGasLimit +
        // preVerificationGas
        // every value was set to 10e6, so in total we have 50e6
        data.maxGasLimit = 50e6;

        data.paymaster = new SuperNativePaymaster(IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032));
        data.paymasterVerificationGasLimit = 10e6;
        data.paymasterPostOpGasLimit = 10e6;
        data.paymasterData = abi.encode(data.maxGasLimit, uint256(0), uint256(0)); // premium is zero
        data.paymasterAndData = abi.encodePacked(
            address(data.paymaster),
            data.paymasterVerificationGasLimit,
            data.paymasterPostOpGasLimit,
            data.paymasterData
        );

        data.ops = _createUserOpWithPaymaster(data.nexusAccount, data.entry, data.paymasterAndData);

        _assertNoDirectCashback(data);
    }

    // Both historical over-refund cases execute the approval, but the direct EntryPoint call carries no
    // allocation from the funder. Even a large gas quote and a surplus deposit cannot authorize cashback.
    function _assertNoDirectCashback(TestData memory data) internal {
        uint256 before = data.nexusAccount.balance;
        vm.txGasPrice(4e6);
        vm.fee(1);
        vm.deal(address(this), 0.01 ether);
        IEntryPoint ep = data.paymaster.entryPoint();
        ep.depositTo{ value: 0.01 ether }(address(data.paymaster));
        ep.handleOps{ gas: data.maxGasLimit }(data.ops, payable(address(this)));

        assertEq(IERC20(CHAIN_1_WETH).allowance(data.nexusAccount, address(MANAGER)), data.amount);
        assertEq(data.nexusAccount.balance, before);
    }

    function test_incorrectGas() public {
        // create account
        address nexusAccount = _createWithNexus(attesters, threshold, 0);

        // fund account
        vm.deal(nexusAccount, LARGE);

        uint256 amount = 10e18;

        // add tokens to account
        _getTokens(CHAIN_1_WETH, nexusAccount, amount);

        // create SuperExecutor data
        address[] memory hooksAddresses = new address[](1);
        bytes[] memory hooksData = new bytes[](1);
        hooksAddresses[0] = approveHook;
        hooksData[0] = _createApproveHookData(CHAIN_1_WETH, address(MANAGER), amount, false);
        ISuperExecutor.ExecutorEntry memory entry =
            ISuperExecutor.ExecutorEntry({ hooksAddresses: hooksAddresses, hooksData: hooksData });

        // create paymaster
        // set maxGasLimit
        // paymasterVerificationGasLimit + paymasterPostOpGasLimit + callGasLimit + verificationGasLimit +
        // preVerificationGas
        // every value was set to 10e6, so in total we have 50e6
        uint256 maxGasLimit = 50e6;

        SuperNativePaymaster paymaster =
            new SuperNativePaymaster(IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032));
        uint128 paymasterVerificationGasLimit = 10e6;
        uint128 paymasterPostOpGasLimit = 10e6;
        bytes memory paymasterData = abi.encode(maxGasLimit, uint256(0), uint256(0)); // premium is zero
        bytes memory paymasterAndData =
            abi.encodePacked(address(paymaster), paymasterVerificationGasLimit, paymasterPostOpGasLimit, paymasterData);

        PackedUserOperation[] memory ops = _createUserOpWithPaymaster(nexusAccount, entry, paymasterAndData);

        // our maxFeePerGas is 1e8,
        uint256 maxFeePerGas = 1e8;

        // set the price to maxFeePerGas to calculate the gas of `actualGasCost` in `_postOp() manually
        vm.txGasPrice(1e8);

        vm.deal(address(this), maxGasLimit * maxFeePerGas * 10);

        // open a deposit for paymaster. it must be more than maxGasLimit * maxFeePerGas so that bundle does not revert
        // the actualGasCost value postOp() function gets: 1011091300000000 [1.011e15]
        IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032).depositTo{ value: maxGasLimit * maxFeePerGas + 5e15 }(
            address(paymaster)
        );

        // we prank paymaster because we want to use the actual gas in entryPoint.handleOps(). without the gas in the
        // wrapper
        vm.prank(address(paymaster));

        vm.startSnapshotGas("handleOps");

        // beneficiary is this as it does not matter for gas estimations
        IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032).handleOps{ gas: maxGasLimit }(
            ops, payable(address(this))
        );

        uint256 actualGas = vm.stopSnapshotGas();

        // the real gas cost
        // we add 10e6 because EntryPoint adds verificationGasLimit to gasUsed value in its calculations internally and
        // we need to account for that
        // the real gas cost after handleOps is: 1015177900000000 [1.015e15]
        uint256 realGasCost = (actualGas + 10e6) * tx.gasprice;

        console2.log(realGasCost);
    }

    function test_postOpGasMultiplier() public {
        vm.fee(1 gwei); // The UserOp fee cap binds.
        _assertPostOpRefundDelta(0, 5e6);
    }

    function test_postOpGasMultiplier_ExtraRefund() public {
        vm.fee(1e6); // The base fee plus priority fee is below the UserOp fee cap.
        _assertPostOpRefundDelta(5e6, 15e6);
    }

    function _postOpFixture() internal returns (TestData memory data) {
        data.nexusAccount = _createWithNexus(attesters, threshold, 0);
        data.paymaster = new SuperNativePaymaster(IEntryPoint(ENTRYPOINT_ADDR));
        data.hooksAddresses = new address[](1);
        data.hooksData = new bytes[](1);
        data.hooksAddresses[0] = approveHook;
        data.hooksData[0] = _createApproveHookData(CHAIN_1_WETH, address(MANAGER), 1 ether, false);
        data.entry = ISuperExecutor.ExecutorEntry({ hooksAddresses: data.hooksAddresses, hooksData: data.hooksData });
        data.maxGasLimit = 50e6;
        data.paymasterVerificationGasLimit = 5e6;
        data.paymasterPostOpGasLimit = 15e6;
    }

    function _signPostOpQuote(TestData memory data, uint256 postOpGas) internal view {
        // Keep the EntryPoint limits fixed. Only the signed gas charge in the paymaster payload changes.
        bytes memory paymasterAndData = abi.encodePacked(
            address(data.paymaster),
            data.paymasterVerificationGasLimit,
            data.paymasterPostOpGasLimit,
            abi.encode(data.maxGasLimit, uint256(0), postOpGas)
        );
        data.ops = _createUserOpWithPaymaster(data.nexusAccount, data.entry, paymasterAndData);
    }

    function _assertPostOpRefundDelta(uint256 lowerGas, uint256 higherGas) internal {
        TestData memory data = _postOpFixture();
        _signPostOpQuote(data, lowerGas);
        (uint256 priorityFee, uint256 maxFee) = UserOperationLib.unpackUints(data.ops[0].gasFees);
        uint256 price = Math.min(maxFee, block.basefee + priorityFee);
        // EntryPoint holds the prefund during postOp. Leave enough available for the full refund.
        uint256 advance = 2 * data.maxGasLimit * maxFee;
        uint256 snapshot = vm.snapshotState();
        (uint256 largerRefund, uint256 quoted) = _runRefund(data, advance, 1);
        assertEq(largerRefund, quoted);

        // Replay from the same nonce, allowance and account balances to isolate the postOp charge.
        assertTrue(vm.revertToState(snapshot));
        _signPostOpQuote(data, higherGas);
        (uint256 smallerRefund, uint256 newQuote) = _runRefund(data, advance, 1);
        assertEq(smallerRefund, newQuote);
        assertGt(smallerRefund, 0);
        assertEq(largerRefund - smallerRefund, (higherGas - lowerGas) * price);
    }

    function test_postOpGasMultiplier_PostOpTooHigh() public {
        TestData memory data = _postOpFixture();
        _signPostOpQuote(data, data.paymasterPostOpGasLimit);
        IEntryPoint ep = data.paymaster.entryPoint();
        ep.depositTo{ value: data.maxGasLimit * uint128(uint256(data.ops[0].gasFees)) }(address(data.paymaster));

        // 20M outer gas cannot cover the 10M call limit plus the 15M postOp limit.
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA95 out of gas"));
        ep.handleOps{ gas: 20e6 }(data.ops, payable(address(this)));
    }

    function test_refundDOS() public {
        TestData memory data;

        // create account
        data.nexusAccount = _createWithNexus(attesters, threshold, 0);

        // fund account
        vm.deal(data.nexusAccount, LARGE);

        data.amount = 10e18;

        // add tokens to account
        _getTokens(CHAIN_1_WETH, data.nexusAccount, data.amount);

        // create SuperExecutor data
        data.hooksAddresses = new address[](1);
        data.hooksData = new bytes[](1);
        data.hooksAddresses[0] = approveHook;
        data.hooksData[0] = _createApproveHookData(CHAIN_1_WETH, address(MANAGER), data.amount, false);
        data.entry = ISuperExecutor.ExecutorEntry({ hooksAddresses: data.hooksAddresses, hooksData: data.hooksData });

        // create paymaster
        // set maxGasLimit
        // paymasterVerificationGasLimit + paymasterPostOpGasLimit + callGasLimit + verificationGasLimit +
        // preVerificationGas
        // every value was set to 50e6, so in total we have 250e6
        data.maxGasLimit = 250e6;

        data.paymaster = new SuperNativePaymaster(IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032));
        data.paymasterVerificationGasLimit = 50e6;
        data.paymasterPostOpGasLimit = 50e6;
        data.paymasterData = abi.encode(data.maxGasLimit, uint256(0), uint256(0)); // premium is zero
        data.paymasterAndData = abi.encodePacked(
            address(data.paymaster),
            data.paymasterVerificationGasLimit,
            data.paymasterPostOpGasLimit,
            data.paymasterData
        );

        data.ops = _createUserOpWithPaymaster(data.nexusAccount, data.entry, data.paymasterAndData);

        // gasPrice in EntryPoint is `min(maxFeePerGas, maxPriorityFeePerGas + block.basefee);`
        // our priorityFee is 4e6, and we set the 1e2 basefee
        // the tx.gasprice is 1e5, so maxPriorityFeePerGas + block.basefee covers the gas price
        vm.txGasPrice(1e5);
        vm.fee(1e2);

        (uint256 refundAmount, uint256 initialRefund) = _runRefund(data, 1 ether, 1);
        assertEq(refundAmount, initialRefund);
        assertGt(refundAmount, 0);
    }

    function _runRefund(
        TestData memory data,
        uint256 advance,
        uint256 divisor
    )
        internal
        returns (uint256, uint256)
    {
        uint256[] memory paid = new uint256[](1);
        paid[0] = data.maxGasLimit * uint128(uint256(data.ops[0].gasFees)) / divisor;
        vm.deal(address(this), advance);
        uint256 balanceBefore = data.nexusAccount.balance;
        vm.recordLogs();
        data.paymaster.handleOpsWithRefunds{ gas: data.maxGasLimit, value: advance }(
            data.ops, paid, new ISuperNativePaymaster.NativeFeeDeposit[](0), address(0)
        );
        Vm.Log[] memory entries = vm.getRecordedLogs();

        bytes32 expectedTopic = keccak256("SuperNativePaymasterRefund(address,uint256,uint256)");
        for (uint256 i; i < entries.length; ++i) {
            Vm.Log memory log = entries[i];
            if (log.emitter == address(data.paymaster) && log.topics.length == 2 && log.topics[0] == expectedTopic) {
                assertEq(address(uint160(uint256(log.topics[1]))), data.nexusAccount);
                (uint256 amount, uint256 initialRefund) = abi.decode(log.data, (uint256, uint256));
                assertEq(data.nexusAccount.balance - balanceBefore, amount);
                return (amount, initialRefund);
            }
        }
        revert("missing paymaster refund");
    }

    function test_refundDOS_LessDeposit() public {
        TestData memory data;

        // create account
        data.nexusAccount = _createWithNexus(attesters, threshold, 0);

        // fund account
        vm.deal(data.nexusAccount, LARGE);

        data.amount = 10e18;

        // add tokens to account
        _getTokens(CHAIN_1_WETH, data.nexusAccount, data.amount);

        // create SuperExecutor data
        data.hooksAddresses = new address[](1);
        data.hooksData = new bytes[](1);
        data.hooksAddresses[0] = approveHook;
        data.hooksData[0] = _createApproveHookData(CHAIN_1_WETH, address(MANAGER), data.amount, false);
        data.entry = ISuperExecutor.ExecutorEntry({ hooksAddresses: data.hooksAddresses, hooksData: data.hooksData });

        // create paymaster
        // set maxGasLimit
        // paymasterVerificationGasLimit + paymasterPostOpGasLimit + callGasLimit + verificationGasLimit +
        // preVerificationGas
        // every value was set to 50e6, so in total we have 250e6
        data.maxGasLimit = 250e6;

        data.paymaster = new SuperNativePaymaster(IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032));
        data.paymasterVerificationGasLimit = 50e6;
        data.paymasterPostOpGasLimit = 50e6;
        data.paymasterData = abi.encode(data.maxGasLimit, uint256(0), uint256(0));
        data.paymasterAndData = abi.encodePacked(
            address(data.paymaster),
            data.paymasterVerificationGasLimit,
            data.paymasterPostOpGasLimit,
            data.paymasterData
        );

        data.ops = _createUserOpWithPaymaster(data.nexusAccount, data.entry, data.paymasterAndData);

        // gasPrice in EntryPoint is `min(maxFeePerGas, maxPriorityFeePerGas + block.basefee);`
        // our priorityFee is 4e6, and we set the 1e2 basefee
        // the tx.gasprice is 1e5, so maxPriorityFeePerGas + block.basefee covers the gas price
        vm.txGasPrice(1e5);
        vm.fee(1e2);

        // Half user-funded. Only 0.007 ETH of the advance remains available during postOp.
        (uint256 refundAmount, uint256 initialRefund) = _runRefund(data, 2e16, 2);
        assertEq(refundAmount, 0.007e18 / 2);
        assertGt(initialRefund, refundAmount);
    }

    receive() external payable { }
}
