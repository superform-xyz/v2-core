// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { Vm } from "forge-std/Vm.sol";

import { HyperCorePlaceLimitOrderHook } from "../../../src/hooks/hypercore/HyperCorePlaceLimitOrderHook.sol";
import { HyperCoreCancelOrderByCloidHook } from "../../../src/hooks/hypercore/HyperCoreCancelOrderByCloidHook.sol";
import { HyperCoreReadLib } from "../../../src/vendor/hyperliquid/HyperCoreReadLib.sol";
import { HyperCorePrecompileForwarderLib } from "../../utils/HyperCorePrecompileForwarder.sol";
import { Helpers } from "../../utils/Helpers.sol";

/// @title HyperCoreOrderHooksFork
/// @notice The order leaves against REAL HyperEVM mainnet (chain 999): the deployed CoreWriter and LIVE read
///         precompiles (BTC szDecimals, oracle price, the account's position).
/// @dev What a fork can and cannot verify here:
///      - CAN: that the hook's unit conversions agree with the live market (an order priced at the live oracle
///        is inside the band, a 10% worse one is not; one live lot is accepted, a fraction of it is not); that
///        the deployed CoreWriter accepts the calldata and echoes the payload verbatim in `RawAction`.
///      - CANNOT: observe HyperCore accepting, filling or cancelling the order. A fork never reaches HyperCore,
///        so action ids and argument layouts are still confirmed only by a real testnet/mainnet order.
/// @dev The read precompiles are node logic; `HyperCorePrecompileForwarder` relays each read to the live node,
///      so two reads may straddle HyperCore states. Prices are therefore asserted with a wide band, never exact.
/// @dev Runs against HYPEREVM_RPC_URL, defaulting to the public https://rpc.hyperliquid.xyz/evm. Reads live
///      state, so it is excluded from `make ftest-ci` like the other live HyperCore suites.
contract HyperCoreOrderHooksFork is Helpers {
    address internal constant CORE_WRITER = 0x3333333333333333333333333333333333333333;
    bytes32 internal constant RAW_ACTION_TOPIC = keccak256("RawAction(address,bytes)");

    uint32 internal constant BTC = 0;
    uint256 internal constant COOLDOWN = 60;
    uint256 internal constant PENDING = 300;
    uint256 internal constant WINDOW = 1 days;
    uint128 internal constant NS = uint128(0x5355504552) << 88; // "SUPER" cloid namespace
    uint64 internal constant BUDGET = type(uint64).max;
    uint16 internal constant BAND = 200; // 2%, wide enough for the oracle to move between two live reads
    uint8 internal constant GTC = 2;
    uint8 internal constant IOC = 3;

    address internal account;
    HyperCorePlaceLimitOrderHook internal place;
    HyperCoreCancelOrderByCloidHook internal cancel;

    uint8 internal szDecimals;
    uint64 internal lot;
    uint64 internal oracleE8;
    /// @dev The live oracle rounded down to a whole dollar: valid under the five-significant-figure rule.
    uint64 internal px;

    function setUp() public {
        vm.selectFork(vm.createFork(envOr("HYPEREVM_RPC_URL", "https://rpc.hyperliquid.xyz/evm")));
        HyperCorePrecompileForwarderLib.install();

        account = makeAddr("hyperOrderAccount");
        place = new HyperCorePlaceLimitOrderHook(CORE_WRITER, COOLDOWN, PENDING, WINDOW);
        cancel = new HyperCoreCancelOrderByCloidHook(CORE_WRITER);

        szDecimals = HyperCoreReadLib.perpAssetInfo(BTC).szDecimals;
        lot = uint64(10 ** (8 - szDecimals));
        oracleE8 = uint64(uint256(HyperCoreReadLib.oraclePx(BTC)) * 10 ** (2 + szDecimals));
        px = oracleE8 / 1e8 * 1e8;
        assertEq(HyperCoreReadLib.position(account, BTC).szi, 0, "the test account must be flat");
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev Sizes are in units of 100 lots (0.001 BTC), comfortably above the $10 minimum order value.
    function _open(uint64 limitPx, uint64 sz) internal view returns (bytes memory) {
        return abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, false, false, IOC, uint64(5000 * lot)),
            uint64(2000 * lot),
            BUDGET,
            BAND,
            limitPx,
            sz,
            NS | 9
        );
    }

    function _executeAs(address account_, Execution[] memory executions) internal {
        for (uint256 i; i < executions.length; ++i) {
            vm.prank(account_);
            (bool ok, bytes memory ret) = executions[i].target.call(executions[i].callData);
            require(ok, string(ret));
        }
    }

    function _rawActionPayload(Vm.Log[] memory logs, address user) internal pure returns (bytes memory payload) {
        uint256 found;
        for (uint256 i; i < logs.length; ++i) {
            if (
                logs[i].emitter == CORE_WRITER && logs[i].topics[0] == RAW_ACTION_TOPIC
                    && logs[i].topics[1] == bytes32(uint256(uint160(user)))
            ) {
                payload = abi.decode(logs[i].data, (bytes));
                ++found;
            }
        }
        assertEq(found, 1, "expected exactly one RawAction for user");
    }

    /*//////////////////////////////////////////////////////////////
                                  TESTS
    //////////////////////////////////////////////////////////////*/

    /// @dev Sanity of the live market the other tests rely on.
    function test_Fork_LiveMarket_IsBtcOnChain999() public view {
        assertEq(block.chainid, 999, "must fork HyperEVM mainnet");
        assertGt(CORE_WRITER.code.length, 0, "CoreWriter must have code");
        assertEq(HyperCoreReadLib.perpAssetInfo(BTC).coin, "BTC");
        assertEq(szDecimals, 5, "BTC szDecimals");
        // $10k .. $10M at the 1e8 order scale: catches a wrong decimal conversion by orders of magnitude.
        assertGt(oracleE8, 10_000e8);
        assertLt(oracleE8, 10_000_000e8);
        assertEq(HyperCoreReadLib.position(account, BTC).szi, 0, "a fresh account is flat");
    }

    /// @dev An order priced at the live oracle passes every check and the deployed CoreWriter logs the exact
    ///      payload for the account; the cooldown starts.
    function test_Fork_OpenAtLiveOracle_RealCoreWriterEchoesPayload() public {
        uint64 sz = 1000 * lot;
        Execution[] memory executions = place.build(address(0), account, _open(px, sz));

        vm.recordLogs();
        _executeAs(account, executions);

        bytes memory payload = _rawActionPayload(vm.getRecordedLogs(), account);
        assertEq(
            payload,
            abi.encodePacked(bytes1(0x01), bytes3(uint24(1)), abi.encode(BTC, false, px, sz, false, IOC, NS | 9)),
            "real CoreWriter must log the hook payload byte-for-byte"
        );
        assertEq(payload.length, 228);
        assertEq(place.lastExposureAt(account, BTC), block.timestamp);

        assertTrue(place.cloidUsed(account, NS | 9));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);
        place.build(address(0), account, _open(px, sz));
    }

    /// @dev The band is measured against the LIVE oracle: 10% through it is refused on either side.
    function test_Fork_PriceBand_AgainstLiveOracle() public {
        vm.expectRevert(HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
        place.build(address(0), account, _open(px * 90 / 100 / 1e8 * 1e8, 100 * lot));

        bytes memory buy = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, true, true, GTC, uint64(0)),
            uint64(20 * lot),
            BUDGET,
            BAND,
            px * 110 / 100 / 1e8 * 1e8,
            lot,
            NS | 1
        );
        vm.expectRevert(HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
        place.build(address(0), account, buy);
    }

    /// @dev Lot size and cap use the live szDecimals: one lot passes, half a lot does not, cap + 1 lot does not.
    function test_Fork_LotAndCap_AgainstLiveMarket() public {
        place.build(address(0), account, _open(px, 100 * lot));

        vm.expectRevert(HyperCorePlaceLimitOrderHook.SIZE_NOT_LOT_MULTIPLE.selector);
        place.build(address(0), account, _open(px, 100 * lot + lot / 2));

        // The live price puts one lot far below the $10 minimum order value.
        vm.expectRevert(HyperCorePlaceLimitOrderHook.ORDER_VALUE_TOO_SMALL.selector);
        place.build(address(0), account, _open(px, lot));

        bytes memory overCap = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, false, false, IOC, uint64(500 * lot)),
            uint64(2000 * lot),
            BUDGET,
            BAND,
            px,
            uint64(600 * lot),
            NS | 10
        );
        vm.expectRevert(HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        place.build(address(0), account, overCap);
    }

    /// @dev A perp index HyperCore does not know fails the live read instead of producing an order.
    function test_Fork_UnknownPerp_Reverts() public {
        bytes memory data = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), uint32(9999), false, false, IOC, uint64(5000 * lot)),
            uint64(2000 * lot),
            BUDGET,
            BAND,
            px,
            100 * lot,
            NS | 11
        );
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, address(0x80a)));
        place.build(address(0), account, data);
    }

    /// @dev Resting reduce-only close, then its cancel: both payloads reach the deployed CoreWriter.
    function test_Fork_RestingCloseThenCancel_RealCoreWriterEchoesBoth() public {
        bytes memory close = abi.encodePacked(
            abi.encodePacked(bytes32(0), bytes20(0), BTC, true, true, GTC, uint64(0)),
            uint64(20 * lot),
            BUDGET,
            BAND,
            px,
            lot,
            NS | 77
        );
        vm.recordLogs();
        _executeAs(account, place.build(address(0), account, close));
        assertEq(
            _rawActionPayload(vm.getRecordedLogs(), account),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(1)), abi.encode(BTC, true, px, lot, true, GTC, NS | 77))
        );
        assertEq(place.lastExposureAt(account, BTC), 0, "a reduce-only order starts no cooldown");

        bytes memory cancelData = abi.encodePacked(bytes32(0), bytes20(0), BTC, NS | 77);
        vm.recordLogs();
        _executeAs(account, cancel.build(address(0), account, cancelData));
        assertEq(
            _rawActionPayload(vm.getRecordedLogs(), account),
            abi.encodePacked(bytes1(0x01), bytes3(uint24(11)), abi.encode(BTC, NS | 77))
        );
    }
}
