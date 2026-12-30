// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";

import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { BaseHyperCoreWriterHook } from "../../../../src/hooks/hypercore/BaseHyperCoreWriterHook.sol";
import { HyperCorePlaceLimitOrderHook } from "../../../../src/hooks/hypercore/HyperCorePlaceLimitOrderHook.sol";
import { HyperCoreCancelOrderByCloidHook } from "../../../../src/hooks/hypercore/HyperCoreCancelOrderByCloidHook.sol";
import { HyperCoreReadLib } from "../../../../src/vendor/hyperliquid/HyperCoreReadLib.sol";
import { HookSubTypes } from "../../../../src/libraries/HookSubTypes.sol";
import { ICoreWriter } from "../../../../src/vendor/hyperliquid/ICoreWriter.sol";
import {
    ISuperHook,
    ISuperHookInflowOutflow,
    ISuperHookOutflow,
    ISuperHookContextAware
} from "../../../../src/interfaces/ISuperHook.sol";
import { MockCoreWriter } from "../../../mocks/MockCoreWriter.sol";
import { Helpers } from "../../../utils/Helpers.sol";

/// @notice Tests for the HyperCore order leaves: action 1 (limit order) and action 11 (cancel by cloid).
/// @dev Action ids, argument order, tif encoding and the 1e8 px/sz scale come from Hyperliquid's published
///      CoreWriter table. The fixtures below are built from that table, NOT transcribed from a live payload:
///      they must be replaced with observed `RawAction` bytes once the actions are exercised on testnet.
/// @dev Market used throughout: BTC, perp index 0, szDecimals 5, oracle 804121 (= $80,412.1), so one lot is
///      1e3 at the 1e8 order scale and the oracle is 8_041_210_000_000 at the 1e8 price scale.
contract HyperCoreOrderHooksTest is Helpers {
    address internal constant CORE_WRITER = 0x3333333333333333333333333333333333333333;
    address internal constant POSITION2 = 0x0000000000000000000000000000000000000813;
    address internal constant ORACLE_PX = 0x0000000000000000000000000000000000000807;
    address internal constant PERP_ASSET_INFO = 0x000000000000000000000000000000000000080a;

    uint256 internal constant COOLDOWN = 60;
    uint256 internal constant PENDING = 300;
    uint256 internal constant WINDOW = 1 days;
    /// @dev Top five bytes of a hook-family cloid: ASCII "SUPER".
    uint128 internal constant NS = uint128(0x5355504552) << 88;
    uint64 internal constant BUDGET = 1_000_000_000; // 10 BTC per window
    uint32 internal constant BTC = 0;
    uint64 internal constant ORACLE_RAW = 804_120;
    uint256 internal constant ORACLE_E8 = 8_041_200_000_000;
    uint64 internal constant LOT = 1e3;
    uint256 internal constant TICK = 1e7;

    uint8 internal constant ALO = 1;
    uint8 internal constant GTC = 2;
    uint8 internal constant IOC = 3;

    uint64 internal constant CAP = 5_000_000; // 0.05 BTC
    uint64 internal constant CLIP = 2_000_000; // 0.02 BTC
    uint16 internal constant BAND = 50; // 0.5%

    HyperCorePlaceLimitOrderHook internal place;
    HyperCoreCancelOrderByCloidHook internal cancel;

    /// @dev Starts above the cloids the tests set by hand.
    uint128 internal _cloidNonce = 1000;

    struct Order {
        uint32 asset;
        bool isBuy;
        bool reduceOnly;
        uint8 tif;
        uint64 maxPositionSz;
        uint64 maxOrderSz;
        uint64 maxWindowSz;
        uint16 maxDeviationBps;
        uint64 limitPx;
        uint64 sz;
        uint128 cloid;
    }

    function setUp() public {
        vm.warp(1_800_000_000);
        place = new HyperCorePlaceLimitOrderHook(CORE_WRITER, COOLDOWN, PENDING, WINDOW);
        cancel = new HyperCoreCancelOrderByCloidHook(CORE_WRITER);
        _mockMarket(BTC, 5, ORACLE_RAW);
        _mockPosition(address(this), BTC, 0);
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    function _mockMarket(uint32 asset, uint8 szDecimals, uint64 oracle) internal {
        HyperCoreReadLib.PerpAssetInfo memory info = HyperCoreReadLib.PerpAssetInfo({
            coin: "BTC", marginTableId: 56, szDecimals: szDecimals, maxLeverage: 40, onlyIsolated: false
        });
        vm.mockCall(PERP_ASSET_INFO, abi.encode(asset), abi.encode(info));
        vm.mockCall(ORACLE_PX, abi.encode(asset), abi.encode(oracle));
    }

    function _mockPosition(address account, uint32 asset, int64 szi) internal {
        vm.mockCall(POSITION2, abi.encode(account, asset), abi.encode(szi, uint64(0), int64(0), uint32(20), false));
    }

    /// @dev Opening leg of a short hedge: sell, not reduce-only, IOC, priced at the oracle.
    function _open() internal pure returns (Order memory o) {
        o = Order({
            asset: BTC,
            isBuy: false,
            reduceOnly: false,
            tif: IOC,
            maxPositionSz: CAP,
            maxOrderSz: CLIP,
            maxWindowSz: BUDGET,
            maxDeviationBps: BAND,
            limitPx: uint64(ORACLE_E8),
            sz: 1_000_000,
            cloid: NS | 1
        });
    }

    /// @dev Closing leg of a short hedge: buy, reduce-only, may rest, no cap.
    function _close() internal pure returns (Order memory o) {
        o = _open();
        o.isBuy = true;
        o.reduceOnly = true;
        o.maxPositionSz = 0;
        o.tif = GTC;
        o.cloid = NS | 7;
    }

    function _data(Order memory o) internal pure returns (bytes memory) {
        bytes memory head = abi.encodePacked(
            bytes32(0), bytes20(0), o.asset, o.isBuy, o.reduceOnly, o.tif, o.maxPositionSz, o.maxOrderSz
        );
        return abi.encodePacked(head, o.maxWindowSz, o.maxDeviationBps, o.limitPx, o.sz, o.cloid);
    }

    /// @dev Moves any value into the family's cloid namespace.
    function _ns(uint128 cloid) internal pure returns (uint128) {
        return NS | (cloid & ((uint128(1) << 88) - 1));
    }

    function _cancelData(uint32 asset, uint128 cloid) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), bytes20(0), asset, cloid);
    }

    function _expected(Order memory o) internal pure returns (bytes memory) {
        return abi.encodePacked(
            bytes1(0x01), bytes3(uint24(1)), abi.encode(o.asset, o.isBuy, o.limitPx, o.sz, o.reduceOnly, o.tif, o.cloid)
        );
    }

    function _payloadOf(Execution[] memory ex) internal pure returns (bytes memory) {
        assertEq(ex.length, 3, "pre + action + post");
        assertEq(ex[1].target, CORE_WRITER);
        assertEq(ex[1].value, 0);
        bytes memory cd = ex[1].callData;
        assertEq(bytes4(cd), ICoreWriter.sendRawAction.selector);
        bytes memory args = new bytes(cd.length - 4);
        for (uint256 i; i < args.length; ++i) {
            args[i] = cd[i + 4];
        }
        return abi.decode(args, (bytes));
    }

    function _build(Order memory o) internal view returns (bytes memory) {
        return _payloadOf(place.build(address(0), address(this), _data(o)));
    }

    function _expectBuildRevert(Order memory o, bytes4 err) internal {
        vm.expectRevert(err);
        place.build(address(0), address(this), _data(o));
    }

    /// @dev Runs the stateful half of an execution as the account, in a fresh execution context.
    /// @dev A cloid is single-use, so `o` gets a fresh one before the call and another after it: whatever the
    ///      test does with `o` next is not refused for its cloid.
    function _preExecute(Order memory o) internal {
        o.cloid = NS | ++_cloidNonce;
        place.setExecutionContext(address(this));
        place.preExecute(address(0), address(this), _data(o));
        o.cloid = NS | ++_cloidNonce;
    }

    /*//////////////////////////////////////////////////////////////
                         FIXTURES (FROM THE DOCS TABLE)
    //////////////////////////////////////////////////////////////*/

    /// @dev Sell 0.01 BTC at 80,412, IOC, not reduce-only, cloid 1 in the family namespace.
    function test_Fixture_LimitOrder_FromDocsTable_Unconfirmed() public view {
        bytes memory expected = hex"01000001" hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"000000000000000000000000000000000000000000000000000007503cde9c00"
            hex"00000000000000000000000000000000000000000000000000000000000f4240"
            hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000000000000000000000000000003"
            hex"0000000000000000000000000000000053555045520000000000000000000001";
        bytes memory p = _build(_open());
        assertEq(p, expected);
        assertEq(p.length, 228);
    }

    /// @dev Cancel cloid 7 (in the family namespace) on BTC.
    function test_Fixture_CancelByCloid_FromDocsTable_Unconfirmed() public view {
        bytes memory expected = hex"0100000b" hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000053555045520000000000000000000007";
        bytes memory p = _payloadOf(cancel.build(address(0), address(this), _cancelData(BTC, NS | 7)));
        assertEq(p, expected);
        assertEq(p.length, 68);
    }

    /*//////////////////////////////////////////////////////////////
                                 ENCODING
    //////////////////////////////////////////////////////////////*/

    function testFuzz_Place_ReduceOnly_EncodesEveryField(
        bool isBuy,
        uint64 lots,
        uint8 tifSeed,
        uint128 cloid
    )
        public
        view
    {
        Order memory o = _close();
        o.isBuy = isBuy;
        o.sz = uint64(bound(lots, 1, CLIP / LOT)) * LOT;
        o.tif = uint8(bound(tifSeed, ALO, IOC));
        o.cloid = _ns(cloid);
        assertEq(_build(o), _expected(o));
    }

    function testFuzz_Cancel_EncodesAssetAndCloid(uint32 asset, uint128 cloid) public view {
        asset = uint32(bound(asset, 0, 9999));
        cloid = _ns(cloid);
        bytes memory p = _payloadOf(cancel.build(address(0), address(this), _cancelData(asset, cloid)));
        assertEq(p, abi.encodePacked(bytes1(0x01), bytes3(uint24(11)), abi.encode(asset, cloid)));
    }

    function test_Execution_DeliversPayloadToCoreWriter() public {
        MockCoreWriter writer = new MockCoreWriter();
        HyperCorePlaceLimitOrderHook hook = new HyperCorePlaceLimitOrderHook(address(writer), COOLDOWN, PENDING, WINDOW);
        Order memory o = _open();
        Execution[] memory ex = hook.build(address(0), address(this), _data(o));
        hook.setExecutionContext(address(this));
        for (uint256 i; i < ex.length; ++i) {
            (bool ok,) = ex[i].target.call(ex[i].callData);
            assertTrue(ok);
        }
        assertEq(writer.lastSender(), address(this));
        assertEq(writer.lastData(), _expected(o));
        assertEq(hook.lastExposureAt(address(this), BTC), block.timestamp);
    }

    /*//////////////////////////////////////////////////////////////
                             LENGTH AND BOOLS
    //////////////////////////////////////////////////////////////*/

    function testFuzz_Place_RevertWhen_LengthIsNotExact(uint8 len) public {
        vm.assume(len != 117);
        bytes memory data = new bytes(len);
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        place.build(address(0), address(this), data);
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        place.inspect(data);
    }

    function testFuzz_Cancel_RevertWhen_LengthIsNotExact(uint8 len) public {
        vm.assume(len != 72);
        bytes memory data = new bytes(len);
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        cancel.build(address(0), address(this), data);
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        cancel.inspect(data);
    }

    function test_Place_RevertWhen_BoolByteIsNotZeroOrOne() public {
        bytes memory data = _data(_open());
        data[56] = 0x02;
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        place.build(address(0), address(this), data);
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        place.inspect(data);

        data = _data(_open());
        data[57] = 0x02;
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        place.build(address(0), address(this), data);
    }

    /*//////////////////////////////////////////////////////////////
                              MARKET AND SIZE
    //////////////////////////////////////////////////////////////*/

    function test_Place_RevertWhen_AssetIsNotADefaultDexPerp() public {
        Order memory o = _open();
        o.asset = 10_000;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ASSET_NOT_SUPPORTED.selector);
        o.asset = 110_000;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ASSET_NOT_SUPPORTED.selector);
    }

    function test_Place_HighestDefaultDexPerp_Accepted() public {
        _mockMarket(9999, 5, ORACLE_RAW);
        _mockPosition(address(this), 9999, 0);
        Order memory o = _open();
        o.asset = 9999;
        assertEq(_build(o), _expected(o));
    }

    function test_Place_RevertWhen_MarketIsUnknown() public {
        vm.clearMockedCalls();
        Order memory o = _open();
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, PERP_ASSET_INFO, 0));
        place.build(address(0), address(this), _data(o));
    }

    function test_Place_RevertWhen_SizeOrPriceIsZero() public {
        Order memory o = _open();
        o.sz = 0;
        _expectBuildRevert(o, BaseHook.AMOUNT_NOT_VALID.selector);
        o = _open();
        o.limitPx = 0;
        _expectBuildRevert(o, BaseHook.AMOUNT_NOT_VALID.selector);
    }

    function test_Place_SizeClip_Boundary() public {
        Order memory o = _open();
        o.sz = CLIP;
        assertEq(_build(o), _expected(o));
        o.sz = CLIP + LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ORDER_SIZE_EXCEEDED.selector);
    }

    function test_Place_RevertWhen_SizeIsNotALotMultiple() public {
        Order memory o = _open();
        o.sz = 1_000_001;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.SIZE_NOT_LOT_MULTIPLE.selector);
    }

    function test_Place_RevertWhen_OracleIsZeroOrDecimalsOutOfRange() public {
        _mockMarket(BTC, 5, 0);
        _expectBuildRevert(_open(), HyperCorePlaceLimitOrderHook.MARKET_NOT_VALID.selector);
        _mockMarket(BTC, 7, ORACLE_RAW);
        _expectBuildRevert(_open(), HyperCorePlaceLimitOrderHook.MARKET_NOT_VALID.selector);
    }

    /*//////////////////////////////////////////////////////////////
                         TIME IN FORCE AND SHAPE
    //////////////////////////////////////////////////////////////*/

    /// @dev An order that can increase exposure may never rest.
    function test_Place_Exposure_OnlyIocAccepted() public {
        Order memory o = _open();
        o.cloid = NS | 9;
        for (uint8 tif; tif < 6; ++tif) {
            o.tif = tif;
            if (tif == IOC) assertEq(_build(o), _expected(o));
            else _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.TIF_NOT_VALID.selector);
        }
    }

    function test_Place_ReduceOnly_AllThreeTifsAccepted_UnknownRejected() public {
        Order memory o = _close();
        for (uint8 tif; tif < 6; ++tif) {
            o.tif = tif;
            if (tif >= ALO && tif <= IOC) assertEq(_build(o), _expected(o));
            else _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.TIF_NOT_VALID.selector);
        }
    }

    /// @dev Every order needs a cloid, resting or not, reduce-only or not.
    function test_Place_EveryOrder_RequiresCloid() public {
        Order memory o = _close();
        o.cloid = 0;
        for (uint8 tif = ALO; tif <= IOC; ++tif) {
            o.tif = tif;
            _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.CLOID_NOT_VALID.selector);
        }
        o = _open();
        o.cloid = 0;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.CLOID_NOT_VALID.selector);
    }

    function test_Place_ReduceOnly_RevertWhen_CapIsNonZero() public {
        Order memory o = _close();
        o.maxPositionSz = 1;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ORDER_NOT_VALID.selector);
    }

    function test_Place_RevertWhen_DeviationIsFullRange() public {
        Order memory o = _open();
        o.maxDeviationBps = 10_000;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.DEVIATION_NOT_VALID.selector);
    }

    /*//////////////////////////////////////////////////////////////
                                PRICE BAND
    //////////////////////////////////////////////////////////////*/

    /// @dev Floor is oracle * 0.995 = 8_000_994_000_000; BTC prices move in ticks of 1e7 at the 1e8 scale.
    function test_Place_Sell_PriceBand_Boundary() public {
        Order memory o = _open();
        o.limitPx = 8_001_000_000_000; // first tick at or above the floor
        assertEq(_build(o), _expected(o));
        o.limitPx = 8_000_990_000_000; // one tick lower
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
        // The passive side is unbounded: asking for more only makes a sell less likely to fill.
        o.limitPx = uint64((type(uint64).max / 1e8) * 1e8);
        assertEq(_build(o), _expected(o));
    }

    /// @dev Ceiling is oracle * 1.005 = 8_081_406_000_000.
    function test_Place_Buy_PriceBand_Boundary_AppliesToReduceOnly() public {
        Order memory o = _close();
        o.limitPx = 8_081_400_000_000; // last tick at or below the ceiling
        assertEq(_build(o), _expected(o));
        o.limitPx = 8_081_410_000_000; // one tick higher
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
        o.limitPx = uint64(TICK);
        assertEq(_build(o), _expected(o));
    }

    /// @dev The two combinations the short-hedge leaves do not use: the band is keyed on the side alone.
    function test_Place_PriceBand_ReduceOnlySell_And_ExposureBuy() public {
        Order memory sellClose = _close();
        sellClose.isBuy = false;
        sellClose.limitPx = 8_001_000_000_000;
        assertEq(_build(sellClose), _expected(sellClose));
        sellClose.limitPx = 8_000_990_000_000;
        _expectBuildRevert(sellClose, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);

        Order memory buyOpen = _open();
        buyOpen.isBuy = true;
        buyOpen.limitPx = 8_081_400_000_000;
        assertEq(_build(buyOpen), _expected(buyOpen));
        buyOpen.limitPx = 8_081_410_000_000;
        _expectBuildRevert(buyOpen, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);

        // Exactly on the ceiling is accepted: with no band, a buy at the oracle price itself.
        buyOpen.maxDeviationBps = 0;
        buyOpen.limitPx = uint64(ORACLE_E8);
        assertEq(_build(buyOpen), _expected(buyOpen));
        buyOpen.limitPx = uint64(ORACLE_E8) + 1e8;
        _expectBuildRevert(buyOpen, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
    }

    /// @dev Inside the band but with more decimals than BTC allows (one): HyperCore would drop it.
    function test_Place_RevertWhen_PriceIsNotATickMultiple() public {
        Order memory o = _open();
        o.limitPx = uint64(ORACLE_E8) + 1;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_NOT_TICK_MULTIPLE.selector);
        o.limitPx = uint64(ORACLE_E8) + uint64(TICK) / 2;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_NOT_TICK_MULTIPLE.selector);
    }

    /// @dev HyperCore accepts at most five significant figures unless the price is an integer.
    function test_Place_RevertWhen_PriceHasMoreThanFiveSignificantFigures() public {
        Order memory o = _open();
        o.limitPx = uint64(ORACLE_E8) + uint64(TICK); // 80,412.1: on tick, six figures
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_TOO_PRECISE.selector);
        o.limitPx = uint64(ORACLE_E8) + 1e8; // 80,413: integer
        assertEq(_build(o), _expected(o));

        // An integer price may carry any number of figures.
        _mockMarket(4, 5, 1_234_560); // $123,456.0
        _mockPosition(address(this), 4, 0);
        o = _open();
        o.asset = 4;
        o.limitPx = 123_456e8;
        assertEq(_build(o), _expected(o));
        o.limitPx = 123_456e8 + uint64(TICK);
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_TOO_PRECISE.selector);

        // Below $1 the leading zeros do not count: 0.012345 has five figures, 0.123456 has six.
        _mockMarket(5, 0, 12_345);
        _mockPosition(address(this), 5, 0);
        o = _open();
        o.asset = 5;
        o.maxPositionSz = 10_000e8;
        o.maxOrderSz = 10_000e8;
        o.maxWindowSz = 10_000e8;
        o.sz = 10_000e8; // $123 at 0.012345
        o.limitPx = 1_234_500;
        assertEq(_build(o), _expected(o));
        _mockMarket(5, 0, 123_456);
        o.limitPx = 12_345_600;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_TOO_PRECISE.selector);
        o.limitPx = 12_346_000;
        assertEq(_build(o), _expected(o));
    }

    /// @dev ETH-like market: szDecimals 4, so prices carry 2 decimals, one lot is 1e4 and one tick 1e6.
    function test_Place_OtherSzDecimals_BandLotTickAndPositionScale() public {
        _mockMarket(1, 4, 250_000); // $2,500.00
        _mockPosition(address(this), 1, 0);
        Order memory o = _open();
        o.asset = 1;
        o.sz = 1_000_000; // 0.01 ETH, $25
        o.limitPx = uint64(2500e8 * 9950 / 10_000);
        assertEq(_build(o), _expected(o));
        o.limitPx -= 1_000_000;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);

        // Lot: 5_000 is a BTC lot multiple but half an ETH lot.
        o.limitPx = 2500e8;
        o.sz = 1_005_000;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.SIZE_NOT_LOT_MULTIPLE.selector);
        // Tick: 1e5 is below the ETH tick of 1e6.
        o.sz = 1_000_000;
        o.limitPx = 2500e8 + 100_000;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_NOT_TICK_MULTIPLE.selector);

        // Position scale: -400 is short 0.04 at szDecimals 4, i.e. 4_000_000 at 1e8. BTC's position is
        // mocked the other way so a read of the wrong market would show.
        _mockPosition(address(this), BTC, 4000);
        _mockPosition(address(this), 1, -400);
        o.limitPx = 2500e8;
        o.sz = 1_000_000;
        assertEq(_build(o), _expected(o));
        o.sz = 1_010_000;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    /// @dev The whole supported szDecimals range is accepted: 0 (lot 1e8, tick 1e2) and 6 (lot 1e2, tick 1e8).
    function test_Place_SzDecimalsBounds_Accepted() public {
        _mockMarket(2, 0, 1_500_000); // $1.5 with 6 price decimals
        _mockPosition(address(this), 2, 0);
        Order memory o = _open();
        o.asset = 2;
        o.maxPositionSz = 100e8;
        o.maxOrderSz = 100e8;
        o.maxWindowSz = 100e8;
        o.sz = 10e8; // $15
        o.limitPx = 150_000_000;
        assertEq(_build(o), _expected(o));
        o.sz = 10e8 + 1e7;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.SIZE_NOT_LOT_MULTIPLE.selector);

        _mockMarket(3, 6, 7); // $7 with 0 price decimals
        _mockPosition(address(this), 3, 0);
        o = _open();
        o.asset = 3;
        o.maxPositionSz = 10e8;
        o.maxOrderSz = 10e8;
        o.sz = 2e8; // $14
        o.limitPx = 7e8;
        assertEq(_build(o), _expected(o));
        o.sz = 2e8 + 50;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.SIZE_NOT_LOT_MULTIPLE.selector);
    }

    /// @dev Whole-dollar prices bounded to twice the oracle, so both sides of the ceiling are actually sampled.
    function testFuzz_Place_Buy_NeverAcceptedAboveBand(uint64 ticks, uint16 bps) public {
        bps = uint16(bound(bps, 0, 9999));
        Order memory o = _close();
        o.maxDeviationBps = bps;
        o.limitPx = uint64(bound(ticks, 1, 2 * ORACLE_E8 / 1e8) * 1e8);
        if (uint256(o.limitPx) * 10_000 > ORACLE_E8 * (10_000 + bps)) {
            _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
        } else {
            assertEq(_build(o), _expected(o));
        }
    }

    function testFuzz_Place_Sell_NeverAcceptedBelowBand(uint64 ticks, uint16 bps) public {
        bps = uint16(bound(bps, 0, 9999));
        Order memory o = _open();
        o.maxDeviationBps = bps;
        // From $1,000 up, so the 0.01 BTC order is always worth the $10 minimum.
        o.limitPx = uint64(bound(ticks, 1000, 2 * ORACLE_E8 / 1e8) * 1e8);
        if (uint256(o.limitPx) * 10_000 < ORACLE_E8 * (10_000 - bps)) {
            _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.PRICE_OUT_OF_BAND.selector);
        } else {
            assertEq(_build(o), _expected(o));
        }
    }

    /*//////////////////////////////////////////////////////////////
                               POSITION CAP
    //////////////////////////////////////////////////////////////*/

    function test_Place_Cap_FromFlat_Boundary() public {
        Order memory o = _open();
        o.maxOrderSz = CAP + LOT;
        o.sz = CAP;
        assertEq(_build(o), _expected(o));
        o.sz = CAP + LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    /// @dev Position is in szDecimals units (5 for BTC): -4000 is short 0.04 BTC, i.e. 4_000_000 at 1e8.
    function test_Place_Cap_FromExistingShort_Boundary() public {
        _mockPosition(address(this), BTC, -4000);
        Order memory o = _open();
        o.sz = 1_000_000;
        assertEq(_build(o), _expected(o));
        o.sz = 1_000_000 + LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    /// @dev A long leaf uses the same cap on the other side.
    function test_Place_Cap_FromExistingLong_Boundary() public {
        _mockPosition(address(this), BTC, 4000);
        Order memory o = _open();
        o.isBuy = true;
        o.sz = 1_000_000;
        assertEq(_build(o), _expected(o));
        o.sz = 1_000_000 + LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    /// @dev A position already beyond the cap (e.g. the cap was lowered) cannot be added to, but an order in
    ///      the reducing direction is judged on the position it would leave.
    function test_Place_Cap_PositionAlreadyBeyondCap() public {
        _mockPosition(address(this), BTC, -9000);
        Order memory o = _open();
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        o.isBuy = true;
        o.sz = CLIP;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector); // leaves 0.07 short
        o.maxOrderSz = 9_000_000;
        o.sz = 4_000_000;
        assertEq(_build(o), _expected(o)); // leaves exactly 0.05 short
    }

    function test_Place_Cap_ExtremePositions_DoNotOverflow() public {
        Order memory o = _open();
        _mockPosition(address(this), BTC, type(int64).min);
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        _mockPosition(address(this), BTC, type(int64).max);
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    /// @dev A reduce-only order never reads the position: HyperCore enforces reduce-only itself.
    function test_Place_ReduceOnly_DoesNotReadPosition() public {
        vm.clearMockedCalls();
        _mockMarket(BTC, 5, ORACLE_RAW);
        Order memory o = _close();
        assertEq(_build(o), _expected(o));
    }

    function testFuzz_Place_Exposure_NeverPassesBeyondCap(int32 startLots, uint16 orderLots, bool isBuy) public {
        orderLots = uint16(bound(orderLots, 13, CLIP / LOT)); // 13 lots is the smallest order worth $10
        startLots = int32(bound(startLots, -8000, 8000)); // cap is 5000 lots: both outcomes are sampled
        _mockPosition(address(this), BTC, startLots);
        Order memory o = _open();
        o.isBuy = isBuy;
        o.sz = uint64(orderLots) * LOT;
        int256 next =
            int256(startLots) * int256(uint256(LOT)) + (isBuy ? int256(uint256(o.sz)) : -int256(uint256(o.sz)));
        uint256 magnitude = next < 0 ? uint256(-next) : uint256(next);
        if (magnitude > CAP) _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        else assertEq(_build(o), _expected(o));
    }

    /*//////////////////////////////////////////////////////////////
                                 COOLDOWN
    //////////////////////////////////////////////////////////////*/

    function test_Cooldown_BlocksASecondExposureOrderUntilElapsed() public {
        Order memory o = _open();
        _build(o);
        _preExecute(o);
        assertEq(place.lastExposureAt(address(this), BTC), block.timestamp);

        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);
        place.preExecute(address(0), address(this), _data(o));

        vm.warp(block.timestamp + COOLDOWN - 1);
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);

        vm.warp(block.timestamp + 1);
        _build(o);
        _preExecute(o);
    }

    /// @dev Two orders built before either executes both pass `build`; the second must fail in `preExecute`.
    function test_Cooldown_TwoOrdersBuiltTogether_SecondFailsOnExecution() public {
        Order memory o = _open();
        _build(o);
        _build(o);
        _preExecute(o);
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);
        place.preExecute(address(0), address(this), _data(o));
    }

    function test_Cooldown_IsPerAccountAndPerMarket() public {
        _mockMarket(1, 5, ORACLE_RAW);
        _mockPosition(address(this), 1, 0);
        Order memory o = _open();
        _preExecute(o);

        Order memory other = _open();
        other.asset = 1;
        _build(other);
        _preExecute(other);
        assertEq(place.lastExposureAt(address(this), 1), block.timestamp);
        // Market 1 is now blocked by its OWN order, and stays blocked after BTC's window would have ended.
        _expectBuildRevert(other, HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);
        vm.warp(block.timestamp + COOLDOWN);
        _build(o);
        _preExecute(o);
        _build(other);
        _preExecute(other);
        vm.warp(block.timestamp + COOLDOWN - 1);
        _expectBuildRevert(other, HyperCorePlaceLimitOrderHook.COOLDOWN_ACTIVE.selector);

        address account2 = address(0xA11CE);
        _mockPosition(account2, BTC, 0);
        _payloadOf(place.build(address(0), account2, _data(o)));
        vm.startPrank(account2);
        place.setExecutionContext(account2);
        place.preExecute(address(0), account2, _data(o));
        vm.stopPrank();
    }

    function test_PreExecute_RevertWhen_LengthIsNotExact() public {
        place.setExecutionContext(address(this));
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        place.preExecute(address(0), address(this), abi.encodePacked(_data(_open()), bytes1(0)));
    }

    /// @dev A non-reduce-only order in the reducing direction may cross zero, but a position on the other
    ///      side gives it no headroom: its size alone must fit the cap. It still starts the cooldown.
    function test_Place_Exposure_CrossingZero_NoHeadroomFromOppositePosition() public {
        _mockPosition(address(this), BTC, 1000); // long 0.01
        Order memory o = _open(); // sell
        o.sz = CLIP; // leaves 0.01 short
        assertEq(_build(o), _expected(o));
        _preExecute(o);
        assertEq(place.lastExposureAt(address(this), BTC), block.timestamp);

        vm.warp(block.timestamp + PENDING);
        _mockPosition(address(this), BTC, 4000); // long 0.04
        o.maxOrderSz = 10_000_000;
        o.sz = CAP; // would leave 0.01 short; the size equals the cap
        assertEq(_build(o), _expected(o));
        o.sz = CAP + LOT; // would leave only 0.01001 short, but exceeds the cap if the long is already gone
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    /// @dev Regression: short at the cap, a reduce-only buy for the whole position is in flight (untracked),
    ///      then an exposure buy of twice the cap. Read position is still -cap, so the projected
    ///      position is +cap; filled in sequence the account would end at twice the cap.
    function test_Place_Exposure_InFlightReduceOnly_CannotDoubleTheCap_ShortToLong() public {
        _mockPosition(address(this), BTC, -5000);
        Order memory close = _close();
        close.maxOrderSz = CAP;
        close.sz = CAP;
        close.tif = IOC;
        _build(close);
        _preExecute(close);

        Order memory buy = _open();
        buy.isBuy = true;
        buy.maxOrderSz = 2 * CAP;
        buy.sz = 2 * CAP;
        _expectBuildRevert(buy, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        buy.sz = CAP + LOT;
        _expectBuildRevert(buy, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        buy.sz = CAP; // worst case +cap
        assertEq(_build(buy), _expected(buy));
    }

    function test_Place_Exposure_InFlightReduceOnly_CannotDoubleTheCap_LongToShort() public {
        _mockPosition(address(this), BTC, 5000);
        Order memory close = _close();
        close.isBuy = false;
        close.maxOrderSz = CAP;
        close.sz = CAP;
        close.tif = IOC;
        _build(close);
        _preExecute(close);

        Order memory sell = _open();
        sell.maxOrderSz = 2 * CAP;
        sell.sz = 2 * CAP;
        _expectBuildRevert(sell, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        sell.sz = CAP + LOT;
        _expectBuildRevert(sell, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        sell.sz = CAP;
        assertEq(_build(sell), _expected(sell));
    }

    /// @dev Pending same-side orders stack on top of the no-headroom rule.
    function test_Place_Exposure_OppositePosition_PendingStillCounts() public {
        _mockPosition(address(this), BTC, -5000);
        Order memory buy = _open();
        buy.isBuy = true;
        buy.sz = CLIP;
        _preExecute(buy);
        vm.warp(block.timestamp + COOLDOWN);
        buy.maxOrderSz = CAP;
        buy.sz = CAP - CLIP;
        assertEq(_build(buy), _expected(buy));
        buy.sz = CAP - CLIP + LOT;
        _expectBuildRevert(buy, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    function test_Cooldown_ReduceOnly_NeitherReadsNorWrites() public {
        _preExecute(_open());
        Order memory c = _close();
        assertEq(_build(c), _expected(c));
        uint256 before = place.lastExposureAt(address(this), BTC);
        vm.warp(block.timestamp + 5);
        _preExecute(c);
        assertEq(place.lastExposureAt(address(this), BTC), before);
    }

    function test_PreExecute_RevertWhen_CallerIsNotTheAccount() public {
        vm.expectRevert(BaseHook.UNAUTHORIZED_CALLER.selector);
        place.preExecute(address(0), address(0xBEEF), _data(_open()));
    }

    function test_Constructor_WindowBoundsAndWriter() public {
        bytes4 err = HyperCorePlaceLimitOrderHook.WINDOW_NOT_VALID.selector;
        // Cooldown: 10 seconds to 7 days. A value passed in milliseconds would block every order for good.
        uint256[4] memory badCooldown = [uint256(0), 9, 7 days + 1, 60_000_000];
        for (uint256 i; i < 4; ++i) {
            vm.expectRevert(err);
            new HyperCorePlaceLimitOrderHook(CORE_WRITER, badCooldown[i], 7 days, WINDOW);
        }
        // Pending window: at least the cooldown, at most 7 days.
        vm.expectRevert(err);
        new HyperCorePlaceLimitOrderHook(CORE_WRITER, 60, 59, WINDOW);
        vm.expectRevert(err);
        new HyperCorePlaceLimitOrderHook(CORE_WRITER, 60, 7 days + 1, WINDOW);
        // Turnover window: 1 hour to 30 days.
        vm.expectRevert(err);
        new HyperCorePlaceLimitOrderHook(CORE_WRITER, 60, 60, 1 hours - 1);
        vm.expectRevert(err);
        new HyperCorePlaceLimitOrderHook(CORE_WRITER, 60, 60, 30 days + 1);

        HyperCorePlaceLimitOrderHook low = new HyperCorePlaceLimitOrderHook(CORE_WRITER, 10, 10, 1 hours);
        assertEq(low.EXPOSURE_COOLDOWN(), 10);
        assertEq(low.PENDING_WINDOW(), 10);
        assertEq(low.TURNOVER_WINDOW(), 1 hours);
        HyperCorePlaceLimitOrderHook high = new HyperCorePlaceLimitOrderHook(CORE_WRITER, 7 days, 7 days, 30 days);
        assertEq(high.EXPOSURE_COOLDOWN(), 7 days);
        assertEq(high.PENDING_WINDOW(), 7 days);
        assertEq(high.TURNOVER_WINDOW(), 30 days);

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new HyperCorePlaceLimitOrderHook(address(0), COOLDOWN, PENDING, WINDOW);
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new HyperCoreCancelOrderByCloidHook(address(0));
    }

    /*//////////////////////////////////////////////////////////////
                                  CANCEL
    //////////////////////////////////////////////////////////////*/

    function test_Cancel_RevertWhen_AssetUnsupportedOrCloidZero() public {
        vm.expectRevert(HyperCoreCancelOrderByCloidHook.ASSET_NOT_SUPPORTED.selector);
        cancel.build(address(0), address(this), _cancelData(10_000, NS | 7));
        vm.expectRevert(HyperCoreCancelOrderByCloidHook.CLOID_NOT_VALID.selector);
        cancel.build(address(0), address(this), _cancelData(BTC, 0));
    }

    /*//////////////////////////////////////////////////////////////
                                 INSPECT
    //////////////////////////////////////////////////////////////*/

    function test_Inspect_Place_CommitsEveryBound() public view {
        Order memory o = _open();
        bytes memory head = abi.encodePacked(
            CORE_WRITER, address(uint160(BTC)), address(uint160(0)), address(uint160(0)), address(uint160(IOC))
        );
        bytes memory expected = abi.encodePacked(
            head, address(uint160(CAP)), address(uint160(CLIP)), address(uint160(BUDGET)), address(uint160(BAND))
        );
        assertEq(place.inspect(_data(o)), expected);
        assertEq(expected.length, 180);
    }

    function testFuzz_Inspect_Place_IgnoresManagerChoices(uint64 limitPx, uint64 sz, uint128 cloid) public view {
        Order memory o = _open();
        bytes memory base = place.inspect(_data(o));
        o.limitPx = limitPx;
        o.sz = sz;
        o.cloid = cloid;
        assertEq(place.inspect(_data(o)), base);
    }

    function test_Inspect_Place_ChangesWithEveryCommittedField() public view {
        bytes32 base = keccak256(place.inspect(_data(_open())));
        Order memory o = _open();
        o.asset = 1;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
        o = _open();
        o.isBuy = true;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
        o = _open();
        o.reduceOnly = true;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
        o = _open();
        o.maxPositionSz += 1;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
        o = _open();
        o.maxOrderSz += 1;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
        o = _open();
        o.maxDeviationBps += 1;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
        o = _open();
        o.maxWindowSz += 1;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
        // Time in force is committed: a root can authorise the IOC close without the resting one.
        o = _open();
        o.tif = GTC;
        assertTrue(keccak256(place.inspect(_data(o))) != base);
    }

    function test_Inspect_Cancel_CommitsMarketOnly() public view {
        assertEq(cancel.inspect(_cancelData(3, NS | 7)), abi.encodePacked(CORE_WRITER, address(uint160(3))));
        assertEq(cancel.inspect(_cancelData(3, NS | 7)), cancel.inspect(_cancelData(3, NS | 8)));
    }

    /// @dev No zero words: asset 7, buy, reduce-only, GTC, namespaced cloid 0xabcdef. Every slot is pinned by bytes
    ///      this test did not compute, so two swapped fields cannot cancel out.
    function test_Fixture_LimitOrder_NoZeroWords_FromDocsTable_Unconfirmed() public {
        _mockMarket(7, 5, ORACLE_RAW);
        Order memory o = _close();
        o.asset = 7;
        o.sz = 2_000_000;
        o.cloid = NS | 0xabcdef;
        bytes memory expected = hex"01000001" hex"0000000000000000000000000000000000000000000000000000000000000007"
            hex"0000000000000000000000000000000000000000000000000000000000000001"
            hex"000000000000000000000000000000000000000000000000000007503cde9c00"
            hex"00000000000000000000000000000000000000000000000000000000001e8480"
            hex"0000000000000000000000000000000000000000000000000000000000000001"
            hex"0000000000000000000000000000000000000000000000000000000000000002"
            hex"0000000000000000000000000000000053555045520000000000000000abcdef";
        assertEq(_build(o), expected);
    }

    /// @dev Full-width values: a truncated widening would map two leaves to one inspect output.
    function testFuzz_Inspect_Place_FullWidth(
        uint32 asset,
        bool isBuy,
        bool reduceOnly,
        uint64 cap,
        uint64 clip,
        uint16 bps
    )
        public
        view
    {
        Order memory o = _open();
        o.asset = asset;
        o.isBuy = isBuy;
        o.reduceOnly = reduceOnly;
        o.maxPositionSz = cap;
        o.maxOrderSz = clip;
        o.maxWindowSz = ~clip;
        o.tif = uint8(bps >> 3);
        o.maxDeviationBps = bps;
        bytes memory out = place.inspect(_data(o));
        assertEq(out.length, 180);
        assertEq(out, _independentInspect(o));
    }

    /// @dev Built by padding each raw field to 20 bytes, not with the hook's own address widening.
    function _independentInspect(Order memory o) internal pure returns (bytes memory) {
        bytes memory head = abi.encodePacked(
            bytes20(CORE_WRITER), bytes16(0), o.asset, bytes19(0), o.isBuy, bytes19(0), o.reduceOnly, bytes19(0), o.tif
        );
        bytes memory caps = abi.encodePacked(bytes12(0), o.maxPositionSz, bytes12(0), o.maxOrderSz);
        return abi.encodePacked(head, caps, bytes12(0), o.maxWindowSz, bytes18(0), o.maxDeviationBps);
    }

    function test_Inspect_Place_RevertWhen_ReduceOnlyByteIsNotZeroOrOne() public {
        bytes memory data = _data(_open());
        data[57] = 0x02;
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        place.inspect(data);
    }

    /*//////////////////////////////////////////////////////////////
                        PENDING SIZE AND TURNOVER
    //////////////////////////////////////////////////////////////*/

    /// @dev HyperCore has not processed the earlier orders, so the position read stays flat. The cap must
    ///      still hold: sizes already sent keep counting until the pending window lapses.
    function test_Pending_UnprocessedOrdersCountAgainstCap() public {
        Order memory o = _open();
        o.sz = CLIP; // 0.02, cap 0.05
        _build(o);
        _preExecute(o);
        vm.warp(block.timestamp + COOLDOWN);
        _build(o);
        _preExecute(o);
        assertEq(place.orderState(address(this), BTC).pendingSellSz, 2 * CLIP);
        assertEq(place.orderState(address(this), BTC).pendingBuySz, 0);

        vm.warp(block.timestamp + COOLDOWN);
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        o.sz = 1_000_000 + LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        o.sz = 1_000_000; // exactly the cap with both earlier orders pending
        assertEq(_build(o), _expected(o));

        // Pending is per side: a buy on the same market is not charged for pending sells.
        Order memory buy = _open();
        buy.isBuy = true;
        buy.sz = CLIP;
        assertEq(_build(buy), _expected(buy));

        // One second before the window lapses the orders still count; at the window they no longer do.
        o.sz = CLIP;
        vm.warp(block.timestamp + PENDING - COOLDOWN - 1);
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        vm.warp(block.timestamp + 1);
        assertEq(_build(o), _expected(o));
        _preExecute(o);
        assertEq(place.orderState(address(this), BTC).pendingSellSz, CLIP);
    }

    /// @dev Same on the long side: unprocessed buys count against the cap, pending sells do not.
    function test_Pending_BuySide_UnprocessedOrdersCountAgainstCap() public {
        Order memory buy = _open();
        buy.isBuy = true;
        buy.sz = CLIP;
        _preExecute(buy);
        vm.warp(block.timestamp + COOLDOWN);
        _preExecute(buy);
        assertEq(place.orderState(address(this), BTC).pendingBuySz, 2 * CLIP);
        assertEq(place.orderState(address(this), BTC).pendingSellSz, 0);

        vm.warp(block.timestamp + COOLDOWN);
        _expectBuildRevert(buy, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        buy.sz = 1_000_000;
        assertEq(_build(buy), _expected(buy));
        Order memory sell = _open();
        sell.sz = CLIP;
        assertEq(_build(sell), _expected(sell));
    }

    /// @dev Once filled, an order is counted in the position AND as pending until the window lapses.
    function test_Pending_FilledOrderIsDoubleCountedUntilWindowLapses() public {
        Order memory o = _open();
        o.sz = CLIP;
        _preExecute(o);
        _mockPosition(address(this), BTC, -2000); // the 0.02 filled
        vm.warp(block.timestamp + COOLDOWN);
        o.sz = 1_000_000; // -0.02 position, -0.02 pending, -0.01 order: at the cap
        assertEq(_build(o), _expected(o));
        o.sz = 1_000_000 + LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        vm.warp(block.timestamp + PENDING - COOLDOWN);
        o.sz = CLIP;
        assertEq(_build(o), _expected(o));
    }

    /// @dev Reduce-only orders and the others keep separate books, each refilled per window.
    function test_Turnover_SeparateBooks_RefillPerWindow() public {
        Order memory open = _open();
        open.maxWindowSz = 3_000_000;
        open.sz = CLIP;
        Order memory close = _close();
        close.maxWindowSz = 3_000_000;
        close.sz = 1_000_000;

        _build(open);
        _preExecute(open);
        _build(close);
        _preExecute(close);
        assertEq(place.orderState(address(this), BTC).exposureUsedSz, CLIP);
        assertEq(place.orderState(address(this), BTC).reduceUsedSz, 1_000_000);
        assertEq(place.orderState(address(this), BTC).exposureWindowStart, block.timestamp);
        assertEq(place.orderState(address(this), BTC).reduceWindowStart, block.timestamp);

        // The close book has 0.02 left although open and close together already traded 0.03.
        close.sz = CLIP;
        _build(close);
        _preExecute(close);
        close.sz = LOT;
        _expectBuildRevert(close, HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);
        place.preExecute(address(0), address(this), _data(close));

        // The open book: 0.01 left, then nothing.
        vm.warp(block.timestamp + PENDING);
        open.sz = 1_000_000 + LOT;
        _expectBuildRevert(open, HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);
        open.sz = 1_000_000;
        _build(open);
        _preExecute(open);
        assertEq(place.orderState(address(this), BTC).exposureUsedSz, 3_000_000);
        assertEq(place.orderState(address(this), BTC).exposureWindowStart, block.timestamp - PENDING);

        vm.warp(block.timestamp + WINDOW - PENDING - 1);
        _expectBuildRevert(close, HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);
        vm.warp(block.timestamp + 1);
        close.sz = 3_000_000;
        close.maxOrderSz = 3_000_000;
        assertEq(_build(close), _expected(close));
        _preExecute(close);
        assertEq(place.orderState(address(this), BTC).reduceUsedSz, 3_000_000);
        assertEq(place.orderState(address(this), BTC).reduceWindowStart, block.timestamp);
    }

    /// @dev The trading budget is spent and so is the ordinary close leaf's. A pre-authorised emergency
    ///      leaf (reduce-only, immediate, large budget, wide band) still exits; it cannot add exposure.
    function test_Turnover_EmergencyExitLeaf_WorksWithOrdinaryBudgetsExhausted() public {
        _mockPosition(address(this), BTC, -5000);
        Order memory open = _open();
        open.maxWindowSz = CLIP;
        open.sz = CLIP;
        _preExecute(open);
        Order memory close = _close();
        close.maxWindowSz = CLIP;
        close.sz = CLIP;
        _preExecute(close);
        _expectBuildRevert(close, HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);

        Order memory exit = _close();
        exit.tif = IOC;
        exit.maxOrderSz = CAP;
        exit.maxWindowSz = type(uint64).max;
        exit.maxDeviationBps = 2000;
        exit.sz = CAP;
        exit.limitPx = 96_000e8; // 19% through the oracle: far outside the ordinary 0.5% band
        assertEq(_build(exit), _expected(exit));
        _preExecute(exit);
        // The emergency leaf's bytes cannot carry a position cap, so they cannot be reused to open.
        exit.reduceOnly = false;
        exit.maxPositionSz = 0;
        vm.warp(block.timestamp + COOLDOWN);
        _expectBuildRevert(exit, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
    }

    function test_Turnover_IsPerAccountAndPerMarket() public {
        _mockMarket(1, 5, ORACLE_RAW);
        Order memory close = _close();
        close.maxWindowSz = CLIP;
        close.sz = CLIP;
        _preExecute(close);
        _expectBuildRevert(close, HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);

        Order memory other = _close();
        other.asset = 1;
        other.maxWindowSz = CLIP;
        other.sz = CLIP;
        assertEq(_build(other), _expected(other));
        assertEq(_payloadOf(place.build(address(0), address(0xA11CE), _data(close))), _expected(close));
    }

    /// @dev Two orders built before either executed both pass `build`; the second fails when it executes.
    function test_Turnover_RecheckedAtExecution() public {
        Order memory close = _close();
        close.maxWindowSz = CLIP;
        close.sz = CLIP;
        _build(close);
        _build(close);
        _preExecute(close);
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.TURNOVER_EXCEEDED.selector);
        place.preExecute(address(0), address(this), _data(close));
    }

    /*//////////////////////////////////////////////////////////////
                              CLOID NAMESPACE
    //////////////////////////////////////////////////////////////*/

    /// @dev Top five bytes must spell "SUPER": the only ids the cancel leaf can cancel.
    function test_Cloid_MustBeInNamespace_PlaceAndCancel() public {
        assertEq(NS, uint128(bytes16(bytes5("SUPER"))));
        Order memory o = _close();
        uint128[4] memory bad = [uint128(7), NS >> 8, NS + (uint128(1) << 88), type(uint128).max];
        for (uint256 i; i < 4; ++i) {
            o.cloid = bad[i];
            _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.CLOID_NOT_VALID.selector);
            vm.expectRevert(HyperCoreCancelOrderByCloidHook.CLOID_NOT_VALID.selector);
            cancel.build(address(0), address(this), _cancelData(BTC, bad[i]));
        }
        // The bare namespace and its last id are both valid.
        o.cloid = NS;
        assertEq(_build(o), _expected(o));
        o.cloid = NS | ((uint128(1) << 88) - 1);
        assertEq(_build(o), _expected(o));
        _payloadOf(cancel.build(address(0), address(this), _cancelData(BTC, NS)));
    }

    /// @dev A cloid is single-use per account, across markets and order kinds; other accounts are unaffected.
    function test_Cloid_SingleUsePerAccount() public {
        Order memory o = _close();
        o.cloid = NS | 500;
        assertFalse(place.cloidUsed(address(this), NS | 500));
        place.setExecutionContext(address(this));
        place.preExecute(address(0), address(this), _data(o));
        assertTrue(place.cloidUsed(address(this), NS | 500));

        // Replaying the same bytes fails in `build` and in `preExecute`.
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);
        place.preExecute(address(0), address(this), _data(o));

        // Same cloid on another kind of order and on another market.
        Order memory open = _open();
        open.cloid = NS | 500;
        _expectBuildRevert(open, HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);
        _mockMarket(1, 5, ORACLE_RAW);
        o.asset = 1;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);

        // The next id is free, and another account can use the first one.
        o.asset = BTC;
        o.cloid = NS | 501;
        assertEq(_build(o), _expected(o));
        o.cloid = NS | 500;
        address other = address(0xBEEF);
        assertFalse(place.cloidUsed(other, NS | 500));
        assertEq(_payloadOf(place.build(address(0), other, _data(o))), _expected(o));
    }

    /// @dev Two orders built before either executes both pass `build`; the duplicate cloid fails in `preExecute`
    ///      before anything else is booked.
    function test_Cloid_DuplicateBuiltTwice_SecondFailsInPreExecute() public {
        Order memory o = _close();
        o.cloid = NS | 600;
        _build(o);
        _build(o);
        place.setExecutionContext(address(this));
        place.preExecute(address(0), address(this), _data(o));
        uint256 usedBefore = place.orderState(address(this), BTC).reduceUsedSz;
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.CLOID_ALREADY_USED.selector);
        place.preExecute(address(0), address(this), _data(o));
        assertEq(place.orderState(address(this), BTC).reduceUsedSz, usedBefore);
    }

    /*//////////////////////////////////////////////////////////////
                             MINIMUM ORDER VALUE
    //////////////////////////////////////////////////////////////*/

    /// @dev $10 at the limit price. At 80,412 that is 0.00013 BTC (13 lots, $10.45); 12 lots is $9.65.
    function test_MinValue_Boundary_OnlyForOrdersThatAreNotReduceOnly() public {
        assertEq(place.MIN_ORDER_VALUE(), 10e16);
        Order memory o = _open();
        o.sz = 13 * LOT;
        assertEq(_build(o), _expected(o));
        o.sz = 12 * LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ORDER_VALUE_TOO_SMALL.selector);

        // A buy is valued at its limit. Exactly $10: 0.0001 at 100,000 (inside a wide band).
        o = _open();
        o.isBuy = true;
        o.maxDeviationBps = 5000;
        o.sz = 10 * LOT;
        o.limitPx = 100_000e8;
        assertEq(_build(o), _expected(o));
        o.limitPx = 99_999e8;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ORDER_VALUE_TOO_SMALL.selector);

        // A reduce-only order is never refused for its value: an exit of one lot still goes out.
        Order memory close = _close();
        close.sz = LOT;
        assertEq(_build(close), _expected(close));
        close.isBuy = false;
        close.tif = IOC;
        assertEq(_build(close), _expected(close));
    }

    /// @dev A sell may be priced any distance above the market, so a high limit must not lift a dust order over
    ///      the floor: it is valued at the oracle price at most, and at its own limit when that is lower.
    function test_MinValue_Sell_PassiveLimitDoesNotLiftDustOverTheFloor() public {
        Order memory o = _open();
        o.sz = LOT; // $0.80 at the oracle
        o.limitPx = 1_300_000e8; // $13 at the limit
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ORDER_VALUE_TOO_SMALL.selector);
        o.sz = 12 * LOT;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ORDER_VALUE_TOO_SMALL.selector);
        o.sz = 13 * LOT;
        assertEq(_build(o), _expected(o));

        // Below the oracle the limit is the value: 0.000125 BTC is $10.05 at the oracle, $9.99 at 79,900.
        _mockMarket(BTC, 6, ORACLE_RAW / 10);
        o.maxDeviationBps = 5000;
        o.sz = 12_500;
        o.limitPx = uint64(ORACLE_E8);
        assertEq(_build(o), _expected(o));
        o.limitPx = 79_900e8;
        _expectBuildRevert(o, HyperCorePlaceLimitOrderHook.ORDER_VALUE_TOO_SMALL.selector);
    }

    /*//////////////////////////////////////////////////////////////
                         PENDING, PER SIDE
    //////////////////////////////////////////////////////////////*/

    /// @dev Orders on the other side do not keep a side's pending size alive: it lapses one pending window
    ///      after the last order on ITS side.
    function test_Pending_OtherSideOrders_DoNotKeepItAlive() public {
        Order memory sell = _open();
        sell.sz = CLIP;
        _preExecute(sell);
        uint256 sellAt = block.timestamp;

        Order memory buy = _open();
        buy.isBuy = true;
        buy.sz = 13 * LOT;
        vm.warp(sellAt + PENDING - 1);
        _preExecute(buy);

        // Once the buy's cooldown has passed, the sell side's window (which ended at sellAt + PENDING) has
        // lapsed even though an order was placed inside it: the whole cap is available to a sell again.
        vm.warp(sellAt + PENDING + COOLDOWN - 1);
        sell.maxOrderSz = CAP;
        sell.sz = CAP;
        assertEq(_build(sell), _expected(sell));
        // The buy is still pending on its own side.
        buy.maxOrderSz = CAP;
        buy.sz = CAP - 13 * LOT + LOT;
        _expectBuildRevert(buy, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        buy.sz = CAP - 13 * LOT;
        assertEq(_build(buy), _expected(buy));

        _preExecute(sell);
        HyperCorePlaceLimitOrderHook.OrderState memory st = place.orderState(address(this), BTC);
        assertEq(st.pendingSellSz, CAP, "the lapsed 0.02 is gone");
        assertEq(st.pendingBuySz, 13 * LOT);
        assertEq(st.lastSellAt, block.timestamp);
        assertEq(st.lastBuyAt, sellAt + PENDING - 1);
    }

    /// @dev Same-side orders spaced closer than the pending window keep the whole run counted.
    function test_Pending_SameSideOrders_KeepItAlive() public {
        Order memory sell = _open();
        sell.sz = CLIP;
        _preExecute(sell);
        sell.sz = 13 * LOT;
        for (uint256 i; i < 3; ++i) {
            vm.warp(block.timestamp + PENDING - 1);
            _preExecute(sell);
        }
        assertEq(place.orderState(address(this), BTC).pendingSellSz, CLIP + 39 * LOT);
        vm.warp(block.timestamp + PENDING - 1);
        sell.maxOrderSz = CAP;
        sell.sz = CAP - CLIP - 39 * LOT + LOT;
        _expectBuildRevert(sell, HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        vm.warp(block.timestamp + 1);
        assertEq(_build(sell), _expected(sell));
    }

    /// @dev The pending sums are uint80. `build` stops an order long before they could fill, so the state is
    ///      seeded directly: a booking that would overflow reverts instead of wrapping to a small number.
    function test_Pending_BookingThatWouldOverflow_Reverts() public {
        // `_orderState` is slot 1. First word: lastExposureAt | pendingBuySz << 48 | pendingSellSz << 128 |
        // lastBuyAt << 208. Second word starts with lastSellAt.
        bytes32 slot = keccak256(abi.encode(uint256(BTC), keccak256(abi.encode(address(this), uint256(1)))));
        uint256 full = type(uint80).max;

        vm.store(address(place), slot, bytes32(full << 128));
        vm.store(address(place), bytes32(uint256(slot) + 1), bytes32(block.timestamp));
        HyperCorePlaceLimitOrderHook.OrderState memory st = place.orderState(address(this), BTC);
        assertEq(st.pendingSellSz, full);
        assertEq(st.lastSellAt, block.timestamp);
        assertEq(st.lastExposureAt, 0);

        Order memory sell = _open();
        sell.sz = 1;
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        place.preExecute(address(0), address(this), _data(sell));

        vm.store(address(place), slot, bytes32(full << 48 | block.timestamp << 208));
        vm.store(address(place), bytes32(uint256(slot) + 1), bytes32(0));
        st = place.orderState(address(this), BTC);
        assertEq(st.pendingBuySz, full);
        assertEq(st.lastBuyAt, block.timestamp);

        Order memory buy = _open();
        buy.isBuy = true;
        buy.sz = 1;
        place.setExecutionContext(address(this));
        vm.expectRevert(HyperCorePlaceLimitOrderHook.POSITION_CAP_EXCEEDED.selector);
        place.preExecute(address(0), address(this), _data(buy));

        // The other side still books: a sell against the full buy sum.
        sell.cloid = NS | 2;
        place.setExecutionContext(address(this));
        place.preExecute(address(0), address(this), _data(sell));
        assertEq(place.orderState(address(this), BTC).pendingSellSz, 1);
    }

    /*//////////////////////////////////////////////////////////////
                    CAP UNDER DELAYED PROCESSING (MODEL)
    //////////////////////////////////////////////////////////////*/

    struct Queued {
        uint256 placedAt;
        bool isBuy;
        bool reduceOnly;
        int256 lots;
    }

    Queued[] internal _queue;
    int256 internal _modelPos; // in lots; one lot is one `szi` unit at szDecimals 5

    /// @dev Fills (wholly, partly or not at all) every queued order at least `minAge` old, oldest first, the way
    ///      HyperCore would: a reduce-only order never grows or flips the position.
    function _process(uint256 minAge, uint256 rnd) internal {
        uint256 kept;
        for (uint256 i; i < _queue.length; ++i) {
            Queued memory q = _queue[i];
            if (block.timestamp - q.placedAt < minAge) {
                _queue[kept++] = q;
                continue;
            }
            rnd = uint256(keccak256(abi.encode(rnd, i)));
            int256 fill = rnd % 8 == 0 ? int256(0) : rnd % 8 == 1 ? q.lots / 2 : q.lots;
            if (q.reduceOnly) {
                int256 room = q.isBuy ? -_modelPos : _modelPos;
                if (room < 0) room = 0;
                if (fill > room) fill = room;
            }
            _modelPos += q.isBuy ? fill : -fill;
            int256 magnitude = _modelPos < 0 ? -_modelPos : _modelPos;
            assertLe(magnitude, int256(uint256(CAP / LOT)), "position beyond the cap");
        }
        while (_queue.length > kept) _queue.pop();
    }

    /// @dev Random orders on both sides, reduce-only or not, with random waits and fills. HyperCore processes
    ///      each order some time within the pending window; the position must never leave the cap.
    function testFuzz_CapHolds_UnderDelayedProcessing(uint256 seed) public {
        uint256 accepted;
        for (uint256 step; step < 60; ++step) {
            uint256 rnd = uint256(keccak256(abi.encode(seed, step)));
            vm.warp(block.timestamp + rnd % 130);
            // Anything as old as the pending window has been processed; younger orders may have been.
            _process(PENDING, rnd >> 8);
            if ((rnd >> 16) % 2 == 0) _process((rnd >> 24) % PENDING, rnd >> 40);
            _mockPosition(address(this), BTC, int64(_modelPos));

            Order memory o = (rnd >> 56) % 3 == 0 ? _close() : _open();
            o.tif = IOC;
            o.isBuy = (rnd >> 64) % 2 == 0;
            // Up to twice the cap, so a buy against a short (and the reverse) is sampled too.
            o.maxOrderSz = 2 * CAP;
            o.sz = uint64(500 + (rnd >> 72) % 9501) * LOT;
            try place.build(address(0), address(this), _data(o)) returns (Execution[] memory) {
                _preExecute(o);
                _queue.push(Queued(block.timestamp, o.isBuy, o.reduceOnly, int256(uint256(o.sz / LOT))));
                ++accepted;
            } catch { }
        }
        vm.warp(block.timestamp + PENDING);
        _process(0, seed);
        assertGt(accepted, 0);
    }

    /*//////////////////////////////////////////////////////////////
                                PIPE MODE
    //////////////////////////////////////////////////////////////*/

    /// @dev The place hook is TRANSFORM: it forwards nothing from the previous hook. The cancel hook moves no
    ///      value and stays PASSTHROUGH.
    function test_PipeMode_PlaceForwardsNothing_CancelForwards() public {
        PrevHookStub prev = new PrevHookStub(123, address(0xABCD));

        place.setExecutionContext(address(this));
        place.preExecute(address(prev), address(this), _data(_close()));
        assertEq(place.getOutAmount(address(this)), 0);
        assertEq(place.getOutToken(address(this)), address(0));

        cancel.setExecutionContext(address(this));
        cancel.preExecute(address(prev), address(this), _cancelData(BTC, NS | 7));
        assertEq(cancel.getOutAmount(address(this)), 123);
        assertEq(cancel.getOutToken(address(this)), address(0xABCD));
    }

    function test_NamesAndDescriptions() public view {
        assertEq(place.name(), "HyperCore Place Limit Order");
        assertEq(place.description(), "Places a bounded perp limit order on HyperCore");
        assertEq(cancel.name(), "HyperCore Cancel Order By Cloid");
        assertEq(cancel.description(), "Cancels a HyperCore order by its client order id");
        assertEq(uint256(cancel.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
    }

    /*//////////////////////////////////////////////////////////////
                             FAMILY INVARIANTS
    //////////////////////////////////////////////////////////////*/

    function test_FamilyInvariants() public view {
        assertEq(uint256(place.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
        assertEq(place.SUB_TYPE(), HookSubTypes.HYPERCORE);
        assertEq(cancel.SUB_TYPE(), HookSubTypes.HYPERCORE);
        assertEq(place.EXPOSURE_COOLDOWN(), COOLDOWN);
        assertEq(place.CORE_WRITER(), CORE_WRITER);

        assertTrue(place.supportsInterface(type(ISuperHookInflowOutflow).interfaceId));
        assertFalse(place.supportsInterface(type(ISuperHookOutflow).interfaceId));
        assertFalse(place.supportsInterface(type(ISuperHookContextAware).interfaceId));
        assertFalse(cancel.supportsInterface(type(ISuperHookOutflow).interfaceId));

        assertEq(place.decodeAmounts(_data(_open())).length, 0);
        assertEq(cancel.decodeAmounts(_cancelData(BTC, NS | 7)).length, 0);
    }
}

/// @dev Minimal previous hook publishing an out amount and token.
contract PrevHookStub {
    uint256 internal immutable AMOUNT;
    address internal immutable TOKEN;

    constructor(uint256 amount, address token) {
        AMOUNT = amount;
        TOKEN = token;
    }

    function getOutAmount(address) external view returns (uint256) {
        return AMOUNT;
    }

    function getOutToken(address) external view returns (address) {
        return TOKEN;
    }
}
