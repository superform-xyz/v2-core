// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { RhinestoneModuleKit, ModuleKitHelpers, AccountInstance, UserOpData } from "modulekit/ModuleKit.sol";
import { MODULE_TYPE_EXECUTOR } from "modulekit/accounts/kernel/types/Constants.sol";
import { getExpectRevert } from "modulekit/test/utils/Storage.sol";

import { SuperExecutor } from "../../../../src/executors/SuperExecutor.sol";
import { ISuperExecutor } from "../../../../src/interfaces/ISuperExecutor.sol";
import { HyperCorePlaceLimitOrderHook } from "../../../../src/hooks/hypercore/HyperCorePlaceLimitOrderHook.sol";
import { HyperCoreCancelOrderByCloidHook } from "../../../../src/hooks/hypercore/HyperCoreCancelOrderByCloidHook.sol";
import { HyperCoreReadLib } from "../../../../src/vendor/hyperliquid/HyperCoreReadLib.sol";
import { MockCoreWriter } from "../../../mocks/MockCoreWriter.sol";
import { MockLedger, MockLedgerConfiguration } from "../../../mocks/MockLedger.sol";
import { Helpers } from "../../../utils/Helpers.sol";

/// @notice RPC-free end-to-end run of the HyperCore order leaves: real EntryPoint, real smart account, real
///         SuperExecutor. CoreWriter is a recording mock at its real address and the read precompiles are mocked.
/// @dev What this proves beyond the unit tests: the HyperCore actor is the smart account; the cap and the
///      cooldown are enforced on the real execution path (each hook is built after the previous one executed);
///      and a rejected order rolls the whole user op back, so nothing reaches CoreWriter.
/// @dev The hedge lifecycle is simulated by moving the mocked position between user ops, the way HyperCore would
///      after processing an order. Market: BTC, perp 0, szDecimals 5, oracle 804120 (= $80,412.0).
contract HyperCoreOrderHooksUserOpTest is Helpers, RhinestoneModuleKit {
    using ModuleKitHelpers for *;

    address private constant CORE_WRITER = 0x3333333333333333333333333333333333333333;
    address private constant POSITION2 = 0x0000000000000000000000000000000000000813;
    address private constant ORACLE_PX = 0x0000000000000000000000000000000000000807;
    address private constant PERP_ASSET_INFO = 0x000000000000000000000000000000000000080a;

    uint256 private constant COOLDOWN = 60;
    uint256 private constant PENDING = 300;
    uint256 private constant WINDOW = 1 days;
    uint128 private constant NS = uint128(0x5355504552) << 88; // "SUPER" cloid namespace
    uint64 private constant BUDGET = 1_000_000_000; // 10 BTC per window
    uint32 private constant BTC = 0;
    uint64 private constant ORACLE_E8 = 8_041_200_000_000;
    uint64 private constant CAP = 5_000_000; // 0.05 BTC
    uint64 private constant CLIP = 2_000_000; // 0.02 BTC
    uint16 private constant BAND = 50;
    uint8 private constant GTC = 2;
    uint8 private constant IOC = 3;

    AccountInstance private instance;
    SuperExecutor private executor;
    MockCoreWriter private writer;
    HyperCorePlaceLimitOrderHook private place;
    HyperCoreCancelOrderByCloidHook private cancel;
    uint128 private cloidNonce;

    function setUp() public {
        vm.warp(1_800_000_000);
        instance = makeAccountInstance(keccak256("HyperCoreOrderHooksUserOp"));
        MockLedgerConfiguration ledgerConfig = new MockLedgerConfiguration(
            address(new MockLedger()), makeAddr("recipient"), address(0), 0, address(this)
        );
        executor = new SuperExecutor(address(ledgerConfig));
        instance.installModule({ moduleTypeId: MODULE_TYPE_EXECUTOR, module: address(executor), data: "" });

        vm.etch(CORE_WRITER, address(new MockCoreWriter()).code);
        writer = MockCoreWriter(CORE_WRITER);

        place = new HyperCorePlaceLimitOrderHook(CORE_WRITER, COOLDOWN, PENDING, WINDOW);
        cancel = new HyperCoreCancelOrderByCloidHook(CORE_WRITER);
        vm.deal(instance.account, 10 ether);

        HyperCoreReadLib.PerpAssetInfo memory info = HyperCoreReadLib.PerpAssetInfo({
            coin: "BTC", marginTableId: 56, szDecimals: 5, maxLeverage: 40, onlyIsolated: false
        });
        vm.mockCall(PERP_ASSET_INFO, abi.encode(BTC), abi.encode(info));
        vm.mockCall(ORACLE_PX, abi.encode(BTC), abi.encode(uint64(804_120)));
        _setPosition(0);
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev `szi` is in szDecimals units: -1000 is short 0.01 BTC.
    function _setPosition(int64 szi) private {
        vm.mockCall(
            POSITION2, abi.encode(instance.account, BTC), abi.encode(szi, uint64(0), int64(0), uint32(20), false)
        );
    }

    /// @dev Opening leg of the short hedge: sell, not reduce-only, IOC, at the oracle price.
    /// @dev Each call takes the next cloid, so the first open of a test carries `NS | 1`.
    function _openData(uint64 sz) private returns (bytes memory) {
        return abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, false, false, IOC, CAP),
            CLIP,
            BUDGET,
            BAND,
            ORACLE_E8,
            sz,
            NS | ++cloidNonce
        );
    }

    /// @dev Closing leg: buy, reduce-only, resting, no cap, with a cloid.
    function _closeData(uint64 sz, uint128 cloid) private pure returns (bytes memory) {
        return abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, true, true, GTC, uint64(0)),
            CLIP,
            BUDGET,
            BAND,
            ORACLE_E8,
            sz,
            cloid
        );
    }

    /// @dev Immediate reduce-only close under a leaf with its own turnover budget.
    function _closeBudgetData(uint64 sz, uint64 budget) private returns (bytes memory) {
        return abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, true, true, IOC, uint64(0)),
            CLIP,
            budget,
            BAND,
            ORACLE_E8,
            sz,
            NS | ++cloidNonce
        );
    }

    function _cancelData(uint128 cloid) private pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), bytes20(0), BTC, cloid);
    }

    function _order(
        bool isBuy,
        uint64 sz,
        bool reduceOnly,
        uint8 tif,
        uint128 cloid
    )
        private
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(
            bytes1(0x01), bytes3(uint24(1)), abi.encode(BTC, isBuy, ORACLE_E8, sz, reduceOnly, tif, cloid)
        );
    }

    function _one(address hook, bytes memory data) private {
        address[] memory hooks = new address[](1);
        hooks[0] = hook;
        bytes[] memory datas = new bytes[](1);
        datas[0] = data;
        _run(hooks, datas);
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

    function _expectOpRevert(bytes4 selector) private {
        instance.expect4337Revert(selector);
    }

    /// @dev ModuleKit only consumes the expectation on a FAILED op, so a still-armed flag means it succeeded.
    function _assertOpReverted() private view {
        assertEq(getExpectRevert(), 0, "the op must actually have reverted inside the EntryPoint");
    }

    /*//////////////////////////////////////////////////////////////
                                  TESTS
    //////////////////////////////////////////////////////////////*/

    function test_E2E_OpenShort_SenderIsAccount_BytesExact_CooldownStarted() public {
        _one(address(place), _openData(1_000_000));

        assertEq(writer.count(), 1);
        assertEq(writer.lastSender(), instance.account, "the HyperCore actor is the smart account, not the executor");
        assertEq(writer.actionAt(0), _order(false, 1_000_000, false, IOC, NS | 1));
        assertEq(place.lastExposureAt(instance.account, BTC), block.timestamp);
    }

    /// @dev Both opens would fit the cap on their own. The second is built after the first executed, so it sees
    ///      the cooldown and the whole op is rolled back: not even the first order leaves the account.
    function test_E2E_TwoOpensInOneOp_WholeOpReverts_NothingReachesCoreWriter() public {
        address[] memory hooks = new address[](2);
        hooks[0] = address(place);
        hooks[1] = address(place);
        bytes[] memory data = new bytes[](2);
        data[0] = _openData(1_000_000);
        data[1] = _openData(1_000_000);

        _expectOpRevert(HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);
        _run(hooks, data);
        _assertOpReverted();

        assertEq(writer.count(), 0, "the first order must have been rolled back with the op");
        assertEq(place.lastExposureAt(instance.account, BTC), 0, "and so must the cooldown it started");
    }

    /// @dev The full low-turnover lifecycle: build the hedge to the cap over several windows, get refused at
    ///      the cap, rest a reduce-only close, cancel it, then close.
    function test_E2E_HedgeLifecycle_BuildToCap_RefusedAtCap_RestCloseCancel() public {
        // 1. Open 0.02, then HyperCore fills it.
        _one(address(place), _openData(2_000_000));
        _setPosition(-2000);

        // 2. Inside the cooldown a second open is refused even though the cap has room.
        _expectOpRevert(HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);
        _one(address(place), _openData(2_000_000));
        _assertOpReverted();
        assertEq(writer.count(), 1);

        // 3. After the cooldown but inside the pending window the first order still counts twice (filled and
        //    pending), so a full clip would breach the cap on paper and is refused.
        vm.warp(block.timestamp + COOLDOWN);
        _expectOpRevert(HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        _one(address(place), _openData(2_000_000));
        _assertOpReverted();
        assertEq(writer.count(), 1);

        //    Once the pending window has passed: 0.02 more (0.04 short), then 0.01 more reaches the cap.
        vm.warp(block.timestamp + PENDING);
        _one(address(place), _openData(2_000_000));
        _setPosition(-4000);
        vm.warp(block.timestamp + PENDING);
        _one(address(place), _openData(1_000_000));
        _setPosition(-5000);
        assertEq(writer.count(), 3);

        // 4. At the cap, the smallest further open is refused, however long ago the last order was.
        vm.warp(block.timestamp + PENDING);
        _expectOpRevert(HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        _one(address(place), _openData(13_000));
        _assertOpReverted();
        assertEq(writer.count(), 3);

        // 5. A resting reduce-only close and its cancel in one op: no cooldown, no cap, order preserved.
        address[] memory hooks = new address[](2);
        hooks[0] = address(place);
        hooks[1] = address(cancel);
        bytes[] memory data = new bytes[](2);
        data[0] = _closeData(2_000_000, NS | 42);
        data[1] = _cancelData(NS | 42);
        uint256 cooldownBefore = place.lastExposureAt(instance.account, BTC);
        _run(hooks, data);

        assertEq(writer.count(), 5);
        assertEq(writer.lastSender(), instance.account);
        assertEq(writer.actionAt(3), _order(true, 2_000_000, true, GTC, NS | 42));
        assertEq(writer.actionAt(4), abi.encodePacked(bytes1(0x01), bytes3(uint24(11)), abi.encode(BTC, NS | 42)));
        assertEq(place.lastExposureAt(instance.account, BTC), cooldownBefore, "a reduce-only order starts no cooldown");

        // 6. Two reduce-only closes back to back: no cooldown between them.
        _one(address(place), _closeData(2_000_000, NS | 43));
        _one(address(place), _closeData(2_000_000, NS | 44));
        assertEq(writer.count(), 7);

        // 7. Closes are bounded by their own turnover budget instead: with 0.06 closed so far, a leaf that
        //    allows 0.07 per window takes 0.01 more and then nothing until the window ends.
        _one(address(place), _closeBudgetData(1_000_000, 7_000_000));
        assertEq(writer.count(), 8);
        _expectOpRevert(HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);
        _one(address(place), _closeBudgetData(1000, 7_000_000));
        _assertOpReverted();
        assertEq(writer.count(), 8);
    }

    /// @dev Regression, same-op path: short at the cap, a reduce-only buy for the whole position and an
    ///      exposure buy of twice the cap in ONE user operation. The position read cannot see the
    ///      first order, so the second gets no headroom from the short and the whole op reverts.
    function test_E2E_ReduceOnlyThenExposureBuy_SameOp_CannotDoubleTheCap() public {
        _setPosition(-5000);
        address[] memory hooks = new address[](2);
        hooks[0] = address(place);
        hooks[1] = address(place);
        bytes[] memory data = new bytes[](2);
        data[0] = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, true, true, IOC, uint64(0)),
            CAP,
            BUDGET,
            BAND,
            ORACLE_E8,
            CAP,
            NS | 101
        );
        data[1] = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, true, false, IOC, CAP),
            2 * CAP,
            BUDGET,
            BAND,
            ORACLE_E8,
            2 * CAP,
            NS | 102
        );

        _expectOpRevert(HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        _run(hooks, data);
        _assertOpReverted();
        assertEq(writer.count(), 0);
    }

    /// @dev A buy that is not reduce-only would flip the hedge long. It needs its own leaf (direction is
    ///      committed), and even with one the cap applies to the long side.
    function test_E2E_NonReduceOnlyBuy_IsCappedOnTheLongSide() public {
        _setPosition(4000); // long 0.04
        bytes memory buy = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, true, false, IOC, CAP),
            CLIP,
            BUDGET,
            BAND,
            ORACLE_E8,
            uint64(2_000_000),
            NS | 103
        );
        _expectOpRevert(HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        _one(address(place), buy);
        _assertOpReverted();
        assertEq(writer.count(), 0);
    }

    /// @dev One cloid twice in ONE user operation: the second order is built after the first executed, so the
    ///      whole op reverts and the cloid stays free.
    function test_E2E_SameCloidTwice_SameOp_WholeOpReverts() public {
        _setPosition(-5000);
        address[] memory hooks = new address[](2);
        hooks[0] = address(place);
        hooks[1] = address(place);
        bytes[] memory data = new bytes[](2);
        data[0] = _closeData(1_000_000, NS | 42);
        data[1] = _closeData(1_000_000, NS | 42);

        _expectOpRevert(HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);
        _run(hooks, data);
        _assertOpReverted();
        assertEq(writer.count(), 0);
        assertFalse(place.cloidUsed(instance.account, NS | 42));

        // Sent once it goes through, and cannot be replayed in a later op.
        _one(address(place), _closeData(1_000_000, NS | 42));
        assertEq(writer.count(), 1);
        assertTrue(place.cloidUsed(instance.account, NS | 42));
        _expectOpRevert(HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);
        _one(address(place), _closeData(1_000_000, NS | 42));
        _assertOpReverted();
        assertEq(writer.count(), 1);
    }

    /// @dev An exposure order that could rest never leaves the account.
    function test_E2E_RestingOpen_Rejected() public {
        bytes memory restingOpen = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, false, false, GTC, CAP),
            CLIP,
            BUDGET,
            BAND,
            ORACLE_E8,
            uint64(1_000_000),
            NS | 5
        );
        _expectOpRevert(HyperCorePlaceLimitOrderHook.TIF_NOT_VALID.selector);
        _one(address(place), restingOpen);
        _assertOpReverted();
        assertEq(writer.count(), 0);
    }

    /// @dev The oracle moves 1% between two ops: the same limit price that was accepted is now outside the band.
    function test_E2E_OracleMoves_SamePriceLeavesTheBand() public {
        _one(address(place), _openData(1_000_000));
        vm.warp(block.timestamp + COOLDOWN);

        vm.mockCall(ORACLE_PX, abi.encode(BTC), abi.encode(uint64(812_162))); // +1%
        _expectOpRevert(HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
        _one(address(place), _openData(1_000_000));
        _assertOpReverted();
        assertEq(writer.count(), 1);
    }
}
