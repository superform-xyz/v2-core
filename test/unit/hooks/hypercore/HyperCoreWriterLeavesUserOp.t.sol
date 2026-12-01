// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { RhinestoneModuleKit, ModuleKitHelpers, AccountInstance, UserOpData } from "modulekit/ModuleKit.sol";
import { MODULE_TYPE_EXECUTOR } from "modulekit/accounts/kernel/types/Constants.sol";
import { getExpectRevert } from "modulekit/test/utils/Storage.sol";

import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { SuperExecutor } from "../../../../src/executors/SuperExecutor.sol";
import { ISuperExecutor } from "../../../../src/interfaces/ISuperExecutor.sol";
import {
    HyperCoreSetPortfolioMarginAccountHook
} from "../../../../src/hooks/hypercore/HyperCoreSetPortfolioMarginAccountHook.sol";
import { HyperCoreSetStandardAccountHook } from "../../../../src/hooks/hypercore/HyperCoreSetStandardAccountHook.sol";
import { HyperCoreLendWithdrawHook } from "../../../../src/hooks/hypercore/HyperCoreLendWithdrawHook.sol";
import { HyperCoreLendSupplyHook } from "../../../../src/hooks/hypercore/HyperCoreLendSupplyHook.sol";
import { MockCoreWriter } from "../../../mocks/MockCoreWriter.sol";
import { MockLedger, MockLedgerConfiguration } from "../../../mocks/MockLedger.sol";
import { Helpers } from "../../../utils/Helpers.sol";

/// @notice RPC-free, real EntryPoint / account / SuperExecutor run of the new CoreWriter leaves.
/// @dev CoreWriter is replaced at its real address by a recording mock, so the test can assert two things no unit
///      test can: that `msg.sender` at CoreWriter is the smart account (the HyperCore actor), and the exact bytes
///      that leave the account when several leaves run in one user op.
contract HyperCoreWriterLeavesUserOpTest is Helpers, RhinestoneModuleKit {
    using ModuleKitHelpers for *;

    address private constant CORE_WRITER = 0x3333333333333333333333333333333333333333;

    AccountInstance private instance;
    SuperExecutor private executor;
    MockCoreWriter private writer;
    HyperCoreSetPortfolioMarginAccountHook private setPM;
    HyperCoreSetStandardAccountHook private setStandard;
    HyperCoreLendWithdrawHook private lendWithdraw;
    HyperCoreLendSupplyHook private lendSupply;

    function setUp() public {
        instance = makeAccountInstance(keccak256("HyperCoreWriterLeavesUserOp"));
        MockLedgerConfiguration ledgerConfig = new MockLedgerConfiguration(
            address(new MockLedger()), makeAddr("recipient"), address(0), 0, address(this)
        );
        executor = new SuperExecutor(address(ledgerConfig));
        instance.installModule({ moduleTypeId: MODULE_TYPE_EXECUTOR, module: address(executor), data: "" });

        vm.etch(CORE_WRITER, address(new MockCoreWriter()).code);
        writer = MockCoreWriter(CORE_WRITER);

        setPM = new HyperCoreSetPortfolioMarginAccountHook(CORE_WRITER);
        setStandard = new HyperCoreSetStandardAccountHook(CORE_WRITER);
        lendWithdraw = new HyperCoreLendWithdrawHook(CORE_WRITER);
        lendSupply = new HyperCoreLendSupplyHook(CORE_WRITER);
        vm.deal(instance.account, 10 ether);
    }

    function _header() internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), bytes20(0));
    }

    function _run(address[] memory hooks, bytes[] memory data) private {
        ISuperExecutor.ExecutorEntry memory entry = ISuperExecutor.ExecutorEntry(hooks, data);
        UserOpData memory userOp = instance.getExecOps(
            address(executor),
            0,
            abi.encodeCall(executor.execute, (abi.encode(entry))),
            address(instance.defaultValidator)
        );
        userOp.execUserOps();
    }

    /// @dev Encoding and order only. A mode leaf and a leg that depends on the new mode must not share a user op
    ///      in production (the mode is not readable on-chain); the hooks cannot enforce that, the planner does.
    function test_UserOp_PMThenWithdrawAll_SenderIsAccount_BytesExact() public {
        address[] memory hooks = new address[](2);
        hooks[0] = address(setPM);
        hooks[1] = address(lendWithdraw);
        bytes[] memory data = new bytes[](2);
        data[0] = _header();
        data[1] = abi.encodePacked(_header(), uint64(0), uint64(0));

        _run(hooks, data);

        assertEq(writer.count(), 2, "two actions, one per leaf");
        assertEq(writer.lastSender(), instance.account, "the HyperCore actor is the smart account, not the executor");
        assertEq(
            writer.actionAt(0),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(16)), abi.encode(instance.account, uint8(3))),
            "setAbstraction(account, 3) with the ACCOUNT as user"
        );
        assertEq(
            writer.actionAt(1),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(15)), abi.encode(uint8(1), uint64(0), uint64(0))),
            "borrowLend(Withdraw, USDC, all)"
        );
    }

    /// @dev Encoding and order only (same caveat as above). Order on the wire is the hook order.
    function test_UserOp_SupplyThenStandard_OrderPreserved() public {
        address[] memory hooks = new address[](2);
        hooks[0] = address(lendSupply);
        hooks[1] = address(setStandard);
        bytes[] memory data = new bytes[](2);
        data[0] = abi.encodePacked(_header(), uint64(150), uint64(5e8));
        data[1] = _header();

        _run(hooks, data);

        assertEq(writer.count(), 2);
        assertEq(writer.lastSender(), instance.account);
        assertEq(
            writer.actionAt(0),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(15)), abi.encode(uint8(0), uint64(150), uint64(5e8)))
        );
        assertEq(
            writer.actionAt(1),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(16)), abi.encode(instance.account, uint8(1)))
        );
    }

    /// @dev A bad leaf payload fails the whole user op at the executor: nothing reaches CoreWriter.
    function test_UserOp_InvalidLeafData_NothingReachesCoreWriter() public {
        address[] memory hooks = new address[](2);
        hooks[0] = address(setPM);
        hooks[1] = address(lendSupply);
        bytes[] memory data = new bytes[](2);
        data[0] = _header();
        data[1] = abi.encodePacked(_header(), uint64(0), uint64(0)); // supply-all is rejected

        // The op reverts inside the EntryPoint with the second leaf's error; the EntryPoint-level rollback is what
        // must leave the mock untouched, so the expectation is declared on the 4337 path, not caught around it.
        instance.expect4337Revert(BaseHook.AMOUNT_NOT_VALID.selector);
        _run(hooks, data);
        // ModuleKit only consumes the expectation on a FAILED op; a flag still armed here would mean the op
        // silently succeeded, so check it was cleared (the count assertion below is the second guard).
        assertEq(getExpectRevert(), 0, "the op must actually have reverted inside the EntryPoint");
        assertEq(writer.count(), 0, "the first leaf's action must have been rolled back with the op");
    }

    /// @dev Standard-mode exit as the FIRST and only leaf, and a three-leaf op: order on the wire is hook order.
    function test_UserOp_StandardFirst_ThenThreeLeafChain() public {
        address[] memory one = new address[](1);
        one[0] = address(setStandard);
        bytes[] memory oneData = new bytes[](1);
        oneData[0] = _header();
        _run(one, oneData);
        assertEq(writer.count(), 1);
        assertEq(writer.lastSender(), instance.account);
        assertEq(
            writer.actionAt(0),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(16)), abi.encode(instance.account, uint8(1)))
        );

        address[] memory hooks = new address[](3);
        hooks[0] = address(setPM);
        hooks[1] = address(lendSupply);
        hooks[2] = address(lendWithdraw);
        bytes[] memory data = new bytes[](3);
        data[0] = _header();
        data[1] = abi.encodePacked(_header(), uint64(0), uint64(7));
        data[2] = abi.encodePacked(_header(), uint64(0), uint64(0));
        _run(hooks, data);
        assertEq(writer.count(), 4);
        assertEq(
            writer.actionAt(1),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(16)), abi.encode(instance.account, uint8(3)))
        );
        assertEq(
            writer.actionAt(2),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(15)), abi.encode(uint8(0), uint64(0), uint64(7)))
        );
        assertEq(
            writer.actionAt(3),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(15)), abi.encode(uint8(1), uint64(0), uint64(0)))
        );
    }
}
