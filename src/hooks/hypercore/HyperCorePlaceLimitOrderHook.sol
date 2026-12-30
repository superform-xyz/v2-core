// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// External
import { BytesLib } from "../../vendor/BytesLib.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";

// Superform
import { BaseHook } from "../BaseHook.sol";
import { BaseHyperCoreWriterHook } from "./BaseHyperCoreWriterHook.sol";
import { HyperCoreReadLib } from "../../vendor/hyperliquid/HyperCoreReadLib.sol";
import { ISuperHookInspector } from "../../interfaces/ISuperHook.sol";

/// @title HyperCorePlaceLimitOrderHook
/// @author Superform Labs
/// @notice Places a bounded perp limit order on HyperCore for the executing account
/// @dev CoreWriter action 1, arguments
///      (uint32 asset, bool isBuy, uint64 limitPx, uint64 sz, bool reduceOnly, uint8 encodedTif, uint128 cloid).
///      `limitPx` and `sz` are the human value times 1e8. Tif: 1 = ALO, 2 = GTC, 3 = IOC. HyperCore reads
///      `cloid == 0` as none; this hook never sends it.
/// @dev Built for a low-turnover hedge. What a root allows is decided by the values `inspect` commits: the
///      market, the direction, whether the order is reduce-only, the time in force, the position cap, the
///      per-order size clip, the turnover budget and the price band. The manager chooses only `limitPx`, `sz`
///      and `cloid`, each inside those bounds.
/// @dev RESTING ORDERS. HyperCore offers NO read of an account's resting orders, so the position cap cannot be
///      checked against them. The hook removes the need instead:
///        - an order that is not reduce-only may increase exposure, so it must be IOC. It fills or is cancelled
///          when HyperCore processes it and can never rest;
///        - a reduce-only order may rest (ALO or GTC) when its leaf commits that time in force, because
///          HyperCore will not let it increase or flip the position. It carries no cap. A resting order
///          keeps the price validated at placement and never expires; a root that does not want that
///          authorises only the IOC reduce-only leaf.
///      A short hedge is therefore two leaves: sell / not reduce-only / IOC (open) and buy / reduce-only (close).
/// @dev UNPROCESSED ORDERS. CoreWriter actions are processed by HyperCore up to a few seconds after the EVM
///      block, and the position precompile reflects HyperCore state at EVM block construction, so an order just
///      sent is not yet in the position the next one reads. An "exposure order" below is every order that
///      is not reduce-only: it MAY add exposure, even when it happens to reduce the position. Two rules
///      cover the gap:
///        - at most one exposure order per account and market every `EXPOSURE_COOLDOWN` seconds;
///        - the size of every exposure order keeps counting against the cap, on top of the position
///          read, until `PENDING_WINDOW` seconds have passed with no further such order ON THE SAME SIDE.
///          This double-counts a filled order for that long, which only makes the check stricter: a run of
///          same-side orders spaced closer than `PENDING_WINDOW` can add at most the cap in total, whatever
///          was closed in between, until one quiet `PENDING_WINDOW` clears it.
///      The cap therefore holds as long as HyperCore processes an order within `PENDING_WINDOW`.
/// @dev The cap bounds where an order may LEAVE the position. A position already beyond the cap (liquidation
///      aside, only something outside this hook can cause that) cannot be partly reduced by an order that is
///      not reduce-only unless it lands inside the cap; the reduce-only leaf is the way out.
/// @dev OPPOSITE-SIDE POSITION. A reduce-only order is not tracked as pending, so a short that the position
///      read still shows may already be closing. An order that is not reduce-only therefore gets no headroom
///      from a position on the other side: a buy is checked as if the account were at least flat, a sell as
///      if it were at most flat. Crossing zero in one order is limited to the cap, not cap plus the position.
/// @dev TURNOVER. Orders draw on a per-account, per-market size budget (`maxWindowSz`, committed by the leaf)
///      that refills every `TURNOVER_WINDOW` seconds. There are two separate books: one for orders that are
///      not reduce-only and one for reduce-only orders, so spending the trading budget never blocks an exit.
///      Each leaf checks the book it draws on against its OWN `maxWindowSz`: when two leaves of one kind
///      carry different limits, the larger one is the effective limit, which is how a root pre-authorises an
///      emergency exit (a reduce-only leaf with a large budget and a wide band). A round trip always needs an
///      order that is not reduce-only, so the first book bounds churn. The window is fixed, so up to twice a
///      budget can pass across one boundary. An order HyperCore rejects still uses budget.
/// @dev NOT guaranteed here: that the order was accepted or filled (CoreWriter reports nothing and cannot
///      revert); the fill price relative to the oracle at fill time (the band uses the oracle at placement);
///      anything done to the position outside this hook (an approved API wallet, another CoreWriter leaf,
///      liquidation). A rejected order still consumes the cooldown.
/// @dev Perp dex 0 only (`asset < 10_000`), where the order asset id equals the read-precompile perp index.
/// @dev The cooldown, pending size and turnover are storage of THIS deployment. Two deployments whose leaves
///      sit in the same root keep separate books and together allow what one would refuse: keep one instance
///      per root, and retire the old leaf before authorising a replacement.
/// @dev GAS: `build` reads two precompiles (three when not reduce-only) through `HyperCoreReadLib`, and each
///      read requires `MIN_CALLER_GAS` (about 520k) to be left, far more than the hook itself uses. Size the
///      call gas for that floor, not from measured usage.
/// @dev Size must be a lot multiple. The limit price must follow HyperCore's price rule: at most
///      `6 - szDecimals` decimals, and at most five significant figures unless it is an integer.
/// @dev MINIMUM VALUE. HyperCore drops an order worth less than $10. An order that is not reduce-only must be
///      worth at least `MIN_ORDER_VALUE`, so a dust order cannot burn the cooldown and budget. A buy is
///      valued at its limit price, a sell at the lower of its limit and the oracle price, since a sell may
///      be priced any distance above the market. HyperCore does not document the price it measures
///      against, so an order within a band's width of the minimum can still be dropped. A reduce-only order is NOT
/// checked: refusing an exit here would be worse than HyperCore dropping it.
/// @dev CLOID. Every order carries a cloid in the family's `CLOID_NAMESPACE`, the only ids the cancel leaf
///      can cancel, and an account can use each cloid once across all markets. That gives every order an
///      identity the off-chain service can reconcile, and makes a replayed submission revert. It proves
///      nothing about orders placed outside this hook.
/// @dev data has the following structure (standard 52-byte strategy header + hook-specific):
/// @notice         bytes32 placeholder0 = BytesLib.toBytes32(data, 0);
/// @notice         address placeholder1 = BytesLib.toAddress(data, 32);
/// @notice         uint32 asset = BytesLib.toUint32(data, 52);
/// @notice         bool isBuy = data[56]; // strictly 0 or 1, any other byte reverts
/// @notice         bool reduceOnly = data[57]; // strictly 0 or 1, any other byte reverts
/// @notice         uint8 tif = BytesLib.toUint8(data, 58);
/// @notice         uint64 maxPositionSz = BytesLib.toUint64(data, 59); // 1e8 scale, like `sz`
/// @notice         uint64 maxOrderSz = BytesLib.toUint64(data, 67); // 1e8 scale, like `sz`
/// @notice         uint64 maxWindowSz = BytesLib.toUint64(data, 75); // 1e8 scale, like `sz`
/// @notice         uint16 maxDeviationBps = BytesLib.toUint16(data, 83);
/// @notice         uint64 limitPx = BytesLib.toUint64(data, 85);
/// @notice         uint64 sz = BytesLib.toUint64(data, 93);
/// @notice         uint128 cloid = BytesLib.toUint128(data, 101);
contract HyperCorePlaceLimitOrderHook is BaseHyperCoreWriterHook {
    /*//////////////////////////////////////////////////////////////
                                 CONSTANTS
    //////////////////////////////////////////////////////////////*/

    uint256 private constant ASSET_POSITION = 52;
    uint256 private constant IS_BUY_POSITION = 56;
    uint256 private constant REDUCE_ONLY_POSITION = 57;
    uint256 private constant TIF_POSITION = 58;
    uint256 private constant MAX_POSITION_SZ_POSITION = 59;
    uint256 private constant MAX_ORDER_SZ_POSITION = 67;
    uint256 private constant MAX_WINDOW_SZ_POSITION = 75;
    uint256 private constant MAX_DEVIATION_BPS_POSITION = 83;
    uint256 private constant LIMIT_PX_POSITION = 85;
    uint256 private constant SZ_POSITION = 93;
    uint256 private constant CLOID_POSITION = 101;
    uint256 private constant DATA_LENGTH = 117;

    /// @notice First asset id that is not a perp on the default dex
    uint32 private constant FIRST_UNSUPPORTED_ASSET = 10_000;

    uint8 private constant TIF_ALO = 1;
    uint8 private constant TIF_GTC = 2;
    uint8 private constant TIF_IOC = 3;

    uint256 private constant BPS = 10_000;

    /// @notice Order sizes and prices are 1e8-scaled; positions carry `szDecimals`, prices `6 - szDecimals`
    uint8 private constant ORDER_DECIMALS = 8;
    uint8 private constant MAX_SZ_DECIMALS = 6;

    /// @notice One whole price unit at the 1e8 scale, and the first value with six significant figures
    uint256 private constant PX_UNIT = 1e8;
    uint256 private constant MAX_SIGNIFICANT = 1e5;

    /// @notice Minimum value of an order that is not reduce-only: $10, as `sz * limitPx` at the 1e8 scales
    uint256 public constant MIN_ORDER_VALUE = 10e16;

    /// @notice Bounds for the cooldown. Below the floor it cannot outlast CoreWriter's processing delay; an
    ///         oversized value (for example one passed in milliseconds) would block every order for good.
    uint256 public constant MIN_EXPOSURE_COOLDOWN = 10 seconds;
    uint256 public constant MAX_EXPOSURE_COOLDOWN = 7 days;

    /// @notice Bounds for the turnover window
    uint256 public constant MIN_TURNOVER_WINDOW = 1 hours;
    uint256 public constant MAX_TURNOVER_WINDOW = 30 days;

    /// @notice Minimum seconds between two exposure orders of one account on one market
    uint256 public immutable EXPOSURE_COOLDOWN;

    /// @notice Seconds an exposure order keeps counting against the cap after the last such order
    /// @dev At least `EXPOSURE_COOLDOWN`, at most `MAX_EXPOSURE_COOLDOWN`.
    uint256 public immutable PENDING_WINDOW;

    /// @notice Length in seconds of the window over which the turnover budget is measured
    uint256 public immutable TURNOVER_WINDOW;

    /*//////////////////////////////////////////////////////////////
                                 STORAGE
    //////////////////////////////////////////////////////////////*/

    /// @notice Per account and market bookkeeping. Sizes are in the 1e8 order scale.
    /// @param lastExposureAt Timestamp of the last exposure order, on either side (cooldown)
    /// @param pendingBuySz Sum of exposure buys since the buy side's pending window last lapsed
    /// @param pendingSellSz Sum of exposure sells since the sell side's pending window last lapsed
    /// @param lastBuyAt Timestamp of the last exposure buy
    /// @param lastSellAt Timestamp of the last exposure sell
    /// @param exposureWindowStart Start of the current turnover window of orders that are not reduce-only
    /// @param reduceWindowStart Start of the current turnover window of reduce-only orders
    /// @param exposureUsedSz Size of the orders that are not reduce-only placed in their current window
    /// @param reduceUsedSz Size of the reduce-only orders placed in their current window
    struct OrderState {
        uint48 lastExposureAt;
        uint80 pendingBuySz;
        uint80 pendingSellSz;
        uint48 lastBuyAt;
        uint48 lastSellAt;
        uint48 exposureWindowStart;
        uint48 reduceWindowStart;
        uint96 exposureUsedSz;
        uint96 reduceUsedSz;
    }

    /// @dev Written in `preExecute`, which only the account itself can call for its own slot.
    mapping(address account => mapping(uint32 asset => OrderState state)) private _orderState;

    /// @dev Cloids already sent by an account. Written in `preExecute`, like `_orderState`.
    mapping(address account => mapping(uint128 cloid => bool used)) private _cloidUsed;

    /// @dev Decoded hook data. Kept in memory to stay within the stack.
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

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice Thrown when a constructor window is outside its bounds
    error WINDOW_NOT_VALID();
    /// @notice Thrown when the asset is not a perp on the default dex
    error ASSET_NOT_SUPPORTED();
    /// @notice Thrown when the order size exceeds the committed per-order clip
    error ORDER_SIZE_EXCEEDED();
    /// @notice Thrown when the order size is not a multiple of the market's lot size
    error SIZE_NOT_LOT_MULTIPLE();
    /// @notice Thrown when the committed deviation is 100% or more
    error DEVIATION_NOT_VALID();
    /// @notice Thrown when the time in force is unknown, or would let an exposure order rest
    error TIF_NOT_VALID();
    /// @notice Thrown when a reduce-only leaf carries a position cap
    error ORDER_NOT_VALID();
    /// @notice Thrown when the cloid is zero or outside the family's namespace
    error CLOID_NOT_VALID();
    /// @notice Thrown when the account has already sent an order with this cloid
    error CLOID_ALREADY_USED();
    /// @notice Thrown when an order that is not reduce-only is worth less than the minimum order value
    error ORDER_VALUE_TOO_SMALL();
    /// @notice Thrown when the oracle price is zero or the market's size decimals are out of range
    error MARKET_NOT_VALID();
    /// @notice Thrown when the limit price has more decimals than the market allows
    error PRICE_NOT_TICK_MULTIPLE();
    /// @notice Thrown when a non-integer limit price has more than five significant figures
    error PRICE_TOO_PRECISE();
    /// @notice Thrown when the limit price is outside the committed band around the oracle price
    error PRICE_OUT_OF_BAND();
    /// @notice Thrown when the order could take the position beyond the committed cap
    error POSITION_CAP_EXCEEDED();
    /// @notice Thrown when an exposure order is placed before the cooldown has elapsed
    error COOLDOWN_ACTIVE();
    /// @notice Thrown when the order would exceed the committed turnover budget of the current window
    error TURNOVER_EXCEEDED();

    constructor(
        address coreWriter_,
        uint256 exposureCooldown_,
        uint256 pendingWindow_,
        uint256 turnoverWindow_
    )
        BaseHyperCoreWriterHook(coreWriter_)
    {
        if (exposureCooldown_ < MIN_EXPOSURE_COOLDOWN || exposureCooldown_ > MAX_EXPOSURE_COOLDOWN) {
            revert WINDOW_NOT_VALID();
        }
        if (pendingWindow_ < exposureCooldown_ || pendingWindow_ > MAX_EXPOSURE_COOLDOWN) revert WINDOW_NOT_VALID();
        if (turnoverWindow_ < MIN_TURNOVER_WINDOW || turnoverWindow_ > MAX_TURNOVER_WINDOW) {
            revert WINDOW_NOT_VALID();
        }
        EXPOSURE_COOLDOWN = exposureCooldown_;
        PENDING_WINDOW = pendingWindow_;
        TURNOVER_WINDOW = turnoverWindow_;
    }

    /// @notice Human-readable name for UI display
    function name() external pure override returns (string memory) {
        return "HyperCore Place Limit Order";
    }

    /// @notice One-sentence description of what this hook does
    function description() external pure override returns (string memory) {
        return "Places a bounded perp limit order on HyperCore";
    }

    /*//////////////////////////////////////////////////////////////
                                 VIEW METHODS
    //////////////////////////////////////////////////////////////*/

    /// @notice Bookkeeping of `account` on `asset`
    function orderState(address account, uint32 asset) external view returns (OrderState memory) {
        return _orderState[account][asset];
    }

    /// @notice Timestamp of the last exposure order of `account` on `asset`
    function lastExposureAt(address account, uint32 asset) external view returns (uint256) {
        return _orderState[account][asset].lastExposureAt;
    }

    /// @notice Whether `account` has already sent an order with `cloid` through this hook
    function cloidUsed(address account, uint128 cloid) external view returns (bool) {
        return _cloidUsed[account][cloid];
    }

    /// @inheritdoc BaseHook
    function _buildHookExecutions(
        address,
        address account,
        bytes calldata data
    )
        internal
        view
        override
        returns (Execution[] memory executions)
    {
        Order memory o = _decode(data);
        OrderState memory state = _orderState[account][o.asset];

        if (o.asset >= FIRST_UNSUPPORTED_ASSET) revert ASSET_NOT_SUPPORTED();
        // A zero size or price is a silent CoreWriter no-op: fail loudly instead.
        if (o.sz == 0 || o.limitPx == 0) revert AMOUNT_NOT_VALID();
        if (o.sz > o.maxOrderSz) revert ORDER_SIZE_EXCEEDED();

        _validateOrderShape(o);
        // Checked before the market: these need no precompile read.
        if (_cloidUsed[account][o.cloid]) revert CLOID_ALREADY_USED();
        if (!o.reduceOnly && _cooldownActive(state)) revert COOLDOWN_ACTIVE();
        _validateTurnover(o, state);

        uint256 szScale = _validateMarket(o);
        if (!o.reduceOnly) _validateCap(o, state, account, szScale);

        executions = _coreWriterExecution(
            ACTION_LIMIT_ORDER, abi.encode(o.asset, o.isBuy, o.limitPx, o.sz, o.reduceOnly, o.tif, o.cloid)
        );
    }

    /// @inheritdoc ISuperHookInspector
    /// @dev PROTOCOL REQUIREMENT: inspector functions MUST only return addresses.
    /// @dev Writer plus every bound, each widened to a 20-byte address because the off-chain root generator
    ///      concatenates only address-sized args: market, direction, reduce-only flag, time in force, position
    ///      cap, per-order clip, turnover budget and price band. `limitPx`, `sz` and `cloid` are deliberately
    ///      NOT committed: they are the manager's choices inside those bounds.
    function inspect(bytes calldata data) external view override returns (bytes memory) {
        Order memory o = _decode(data);
        bytes memory head = abi.encodePacked(
            CORE_WRITER,
            address(uint160(o.asset)),
            address(uint160(o.isBuy ? 1 : 0)),
            address(uint160(o.reduceOnly ? 1 : 0)),
            address(uint160(o.tif))
        );
        return abi.encodePacked(
            head,
            address(uint160(o.maxPositionSz)),
            address(uint160(o.maxOrderSz)),
            address(uint160(o.maxWindowSz)),
            address(uint160(o.maxDeviationBps))
        );
    }

    /*//////////////////////////////////////////////////////////////
                                 INTERNAL METHODS
    //////////////////////////////////////////////////////////////*/

    /// @dev Books the order: its cloid, cooldown and pending size for an exposure order, turnover for
    ///      every one. The executor calls `build` on the same `data` right before, which is what validates
    ///      it; the cloid, the cooldown and the budget are re-checked here because `build` is a view and two
    ///      orders built before either executed would both have passed it. An account that calls this
    ///      directly, without `build`, only books against itself.
    /// @dev Does not call the base implementation on purpose: this hook is `TRANSFORM`, for which the base
    ///      forwards nothing.
    function _preExecute(address, address account, bytes calldata data) internal override {
        Order memory o = _decode(data);
        OrderState memory state = _orderState[account][o.asset];

        if (_cloidUsed[account][o.cloid]) revert CLOID_ALREADY_USED();
        _cloidUsed[account][o.cloid] = true;

        if (!o.reduceOnly) {
            if (_cooldownActive(state)) revert COOLDOWN_ACTIVE();
            (uint256 pendingBuy, uint256 pendingSell) = _pending(state);
            if (o.isBuy) {
                pendingBuy += o.sz;
                state.lastBuyAt = uint48(block.timestamp);
            } else {
                pendingSell += o.sz;
                state.lastSellAt = uint48(block.timestamp);
            }
            // Unreachable through `build` (the cap check stops far earlier); guards a direct call.
            if (pendingBuy > type(uint80).max || pendingSell > type(uint80).max) revert POSITION_CAP_EXCEEDED();
            state.pendingBuySz = uint80(pendingBuy);
            state.pendingSellSz = uint80(pendingSell);
            state.lastExposureAt = uint48(block.timestamp);
        }

        uint96 used = uint96(_validateTurnover(o, state) + o.sz);
        if (o.reduceOnly) {
            if (_windowLapsed(state.reduceWindowStart)) state.reduceWindowStart = uint48(block.timestamp);
            state.reduceUsedSz = used;
        } else {
            if (_windowLapsed(state.exposureWindowStart)) state.exposureWindowStart = uint48(block.timestamp);
            state.exposureUsedSz = used;
        }

        _orderState[account][o.asset] = state;
    }

    /// @dev Exact length, strict bools.
    function _decode(bytes calldata data) private pure returns (Order memory o) {
        if (data.length != DATA_LENGTH) revert DATA_NOT_VALID();
        o.asset = BytesLib.toUint32(data, ASSET_POSITION);
        o.isBuy = _strictBool(data, IS_BUY_POSITION);
        o.reduceOnly = _strictBool(data, REDUCE_ONLY_POSITION);
        o.tif = BytesLib.toUint8(data, TIF_POSITION);
        o.maxPositionSz = BytesLib.toUint64(data, MAX_POSITION_SZ_POSITION);
        o.maxOrderSz = BytesLib.toUint64(data, MAX_ORDER_SZ_POSITION);
        o.maxWindowSz = BytesLib.toUint64(data, MAX_WINDOW_SZ_POSITION);
        o.maxDeviationBps = BytesLib.toUint16(data, MAX_DEVIATION_BPS_POSITION);
        o.limitPx = BytesLib.toUint64(data, LIMIT_PX_POSITION);
        o.sz = BytesLib.toUint64(data, SZ_POSITION);
        o.cloid = BytesLib.toUint128(data, CLOID_POSITION);
    }

    /// @dev Time in force, cloid and cap rules that depend only on the data.
    function _validateOrderShape(Order memory o) private pure {
        if (o.maxDeviationBps >= BPS) revert DEVIATION_NOT_VALID();
        if (o.tif != TIF_ALO && o.tif != TIF_GTC && o.tif != TIF_IOC) revert TIF_NOT_VALID();

        if (o.reduceOnly) {
            // One canonical leaf per reduce-only market, direction and tif: the cap is unused, so it is zero.
            if (o.maxPositionSz != 0) revert ORDER_NOT_VALID();
        } else if (o.tif != TIF_IOC) {
            // Only an order that cannot increase exposure may rest.
            revert TIF_NOT_VALID();
        }
        // Every order is identifiable, and cancellable through the cancel-by-cloid leaf. Zero fails the mask.
        if (o.cloid & CLOID_NAMESPACE_MASK != CLOID_NAMESPACE) revert CLOID_NOT_VALID();
    }

    /// @dev Lot size, price band and price tick, read from the market's static info and oracle price.
    /// @return szScale Factor that converts a position size (`szDecimals`) to the 1e8 order scale
    function _validateMarket(Order memory o) private view returns (uint256 szScale) {
        uint8 szDecimals = HyperCoreReadLib.perpAssetInfo(o.asset).szDecimals;
        uint256 oracle = HyperCoreReadLib.oraclePx(o.asset);
        if (oracle == 0 || szDecimals > MAX_SZ_DECIMALS) revert MARKET_NOT_VALID();

        szScale = 10 ** (ORDER_DECIMALS - szDecimals);
        if (o.sz % szScale != 0) revert SIZE_NOT_LOT_MULTIPLE();

        // Oracle prices carry `6 - szDecimals` decimals; bring them to the 1e8 order scale.
        uint256 pxScale = 10 ** (2 + szDecimals);
        uint256 oracleE8 = oracle * pxScale;

        // One-sided: a buy may not pay more than the band, a sell may not accept less. Pricing an order
        // further on the passive side only makes it less likely to fill.
        if (o.isBuy) {
            if (uint256(o.limitPx) * BPS > oracleE8 * (BPS + o.maxDeviationBps)) revert PRICE_OUT_OF_BAND();
        } else {
            if (uint256(o.limitPx) * BPS < oracleE8 * (BPS - o.maxDeviationBps)) revert PRICE_OUT_OF_BAND();
        }
        // HyperCore drops a price with more than `6 - szDecimals` decimals; refuse it here so it cannot burn
        // the cooldown.
        if (o.limitPx % pxScale != 0) revert PRICE_NOT_TICK_MULTIPLE();
        // ... and one with more than five significant figures, unless it is an integer price.
        if (o.limitPx % PX_UNIT != 0) {
            uint256 digits = o.limitPx;
            while (digits % 10 == 0) digits /= 10;
            if (digits >= MAX_SIGNIFICANT) revert PRICE_TOO_PRECISE();
        }
        // A sell may be priced any distance above the market, so it is valued at the oracle price at most.
        if (!o.reduceOnly) {
            uint256 valuePx = o.isBuy || o.limitPx < oracleE8 ? o.limitPx : oracleE8;
            if (uint256(o.sz) * valuePx < MIN_ORDER_VALUE) revert ORDER_VALUE_TOO_SMALL();
        }
    }

    /// @dev Position cap for an order that is not reduce-only.
    function _validateCap(Order memory o, OrderState memory state, address account, uint256 szScale) private view {
        // Negative `szi` is a short. Worked in int256 so int64.min cannot overflow on negation.
        int256 position = int256(HyperCoreReadLib.position(account, o.asset).szi) * int256(szScale);
        int256 size = int256(uint256(o.sz));
        int256 cap = int256(uint256(o.maxPositionSz));

        // 1. The position this order alone would leave.
        int256 next = o.isBuy ? position + size : position - size;
        if (next > cap || next < -cap) revert POSITION_CAP_EXCEEDED();

        // 2. The worst case: every recent order on this side is still unprocessed and will fill, and a
        //    position on the other side is already gone (an in-flight reduce-only order is not tracked, so
        //    it gives no headroom).
        (uint256 pendingBuy, uint256 pendingSell) = _pending(state);
        if (o.isBuy) {
            if ((position > 0 ? position : int256(0)) + size + int256(pendingBuy) > cap) {
                revert POSITION_CAP_EXCEEDED();
            }
        } else {
            if ((position < 0 ? position : int256(0)) - size - int256(pendingSell) < -cap) {
                revert POSITION_CAP_EXCEEDED();
            }
        }
    }

    /// @dev Turnover budget of the current window of the order's own book.
    /// @return used Size already drawn in that window
    function _validateTurnover(Order memory o, OrderState memory state) private view returns (uint256 used) {
        if (o.reduceOnly) used = _windowLapsed(state.reduceWindowStart) ? 0 : state.reduceUsedSz;
        else used = _windowLapsed(state.exposureWindowStart) ? 0 : state.exposureUsedSz;
        if (used + o.sz > o.maxWindowSz) revert TURNOVER_EXCEEDED();
    }

    function _cooldownActive(OrderState memory state) private view returns (bool) {
        return state.lastExposureAt != 0 && block.timestamp < uint256(state.lastExposureAt) + EXPOSURE_COOLDOWN;
    }

    /// @dev Pending size of each side, or zero once the pending window has passed with no exposure
    ///      order on that side. Every order of a side is at least as old as the side's last one, so all of
    ///      them have been processed by then.
    function _pending(OrderState memory state) private view returns (uint256 pendingBuy, uint256 pendingSell) {
        if (block.timestamp < uint256(state.lastBuyAt) + PENDING_WINDOW) pendingBuy = state.pendingBuySz;
        if (block.timestamp < uint256(state.lastSellAt) + PENDING_WINDOW) pendingSell = state.pendingSellSz;
    }

    function _windowLapsed(uint48 windowStart) private view returns (bool) {
        return windowStart == 0 || block.timestamp >= uint256(windowStart) + TURNOVER_WINDOW;
    }

    /// @dev A bool byte must be exactly 0 or 1, so one logical leaf has one byte encoding.
    function _strictBool(bytes calldata data, uint256 offset) private pure returns (bool) {
        uint8 value = uint8(data[offset]);
        if (value > 1) revert DATA_NOT_VALID();
        return value == 1;
    }

    /*//////////////////////////////////////////////////////////////
                                 PIPE MODE
    //////////////////////////////////////////////////////////////*/

    /// @dev An order changes the account's exposure and CoreWriter reports nothing, so the upstream outAmount
    ///      no longer describes the value in flight and nothing is forwarded.
    function _pipeMode() internal pure override returns (PipeMode) {
        return PipeMode.TRANSFORM;
    }
}
