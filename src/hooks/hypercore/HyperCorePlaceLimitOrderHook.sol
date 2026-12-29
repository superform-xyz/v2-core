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
///      `limitPx` and `sz` are the human value times 1e8. Tif: 1 = ALO, 2 = GTC, 3 = IOC. `cloid == 0` means none.
/// @dev Built for a low-turnover hedge. What a root allows is decided by the values `inspect` commits: the
///      market, the direction, whether the order is reduce-only, the time in force, the position cap, the
///      per-order size clip, the turnover budget and the price band. The manager chooses only `limitPx`, `sz`
///      and `cloid`, each inside those bounds.
/// @dev RESTING ORDERS. HyperCore offers NO read of an account's resting orders, so the position cap cannot be
///      checked against them. The hook removes the need instead:
///        - an order that is not reduce-only may increase exposure, so it must be IOC. It fills or is cancelled
///          when HyperCore processes it and can never rest;
///        - a reduce-only order may rest (ALO or GTC) when its leaf commits that time in force, because
///          HyperCore will not let it increase or flip the position. It carries no cap and must carry a cloid
///          so it can be cancelled. A resting order keeps the price validated at placement and never expires;
///          a root that does not want that authorises only the IOC reduce-only leaf.
///      A short hedge is therefore two leaves: sell / not reduce-only / IOC (open) and buy / reduce-only (close).
/// @dev UNPROCESSED ORDERS. CoreWriter actions are processed by HyperCore up to a few seconds after the EVM
///      block, and the position precompile reflects HyperCore state at EVM block construction, so an order just
///      sent is not yet in the position the next one reads. Two rules cover that gap:
///        - at most one exposure-increasing order per account and market every `INCREASE_COOLDOWN` seconds;
///        - the size of every exposure-increasing order keeps counting against the cap, on top of the position
///          read, until `PENDING_WINDOW` seconds have passed with no further such order. This double-counts a
///          filled order for that long, which only makes the check stricter.
///      The cap therefore holds as long as HyperCore processes an order within `PENDING_WINDOW`.
/// @dev TURNOVER. Every order, reduce-only included, draws on a per-account, per-market size budget
///      (`maxWindowSz`, committed by the leaf) that refills every `TURNOVER_WINDOW` seconds. Without it a manager
///      could sell at the bottom of the band and buy back at the top once per cooldown. The window is fixed, so
///      up to twice the budget can pass across one boundary. An order HyperCore rejects still uses budget.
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
/// @dev Size must be a lot multiple and the limit price a multiple of the market's price decimals
///      (`6 - szDecimals`); HyperCore's five-significant-figure and minimum-notional rules are NOT checked, so
///      an order breaking those passes here, is dropped by HyperCore and still consumes cooldown and budget.
/// @dev A non-zero cloid must sit in the family's `CLOID_NAMESPACE`, the only ids the cancel leaf can cancel.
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

    /// @notice Bounds for the cooldown. Below the floor it cannot outlast CoreWriter's processing delay; an
    ///         oversized value (for example one passed in milliseconds) would block every order for good.
    uint256 public constant MIN_INCREASE_COOLDOWN = 10 seconds;
    uint256 public constant MAX_INCREASE_COOLDOWN = 7 days;

    /// @notice Bounds for the turnover window
    uint256 public constant MIN_TURNOVER_WINDOW = 1 hours;
    uint256 public constant MAX_TURNOVER_WINDOW = 30 days;

    /// @notice Minimum seconds between two exposure-increasing orders of one account on one market
    uint256 public immutable INCREASE_COOLDOWN;

    /// @notice Seconds an exposure-increasing order keeps counting against the cap after the last such order
    /// @dev At least `INCREASE_COOLDOWN`, at most `MAX_INCREASE_COOLDOWN`.
    uint256 public immutable PENDING_WINDOW;

    /// @notice Length in seconds of the window over which the turnover budget is measured
    uint256 public immutable TURNOVER_WINDOW;

    /*//////////////////////////////////////////////////////////////
                                 STORAGE
    //////////////////////////////////////////////////////////////*/

    /// @notice Per account and market bookkeeping. Sizes are in the 1e8 order scale.
    /// @param lastIncreaseAt Timestamp of the last exposure-increasing order
    /// @param pendingBuySz Sum of exposure-increasing buys since the pending window last lapsed
    /// @param pendingSellSz Sum of exposure-increasing sells since the pending window last lapsed
    /// @param windowStart Start of the current turnover window
    /// @param windowUsedSz Size of every order placed in the current turnover window
    struct OrderState {
        uint48 lastIncreaseAt;
        uint80 pendingBuySz;
        uint80 pendingSellSz;
        uint48 windowStart;
        uint128 windowUsedSz;
    }

    /// @dev Written in `preExecute`, which only the account itself can call for its own slot.
    mapping(address account => mapping(uint32 asset => OrderState state)) private _orderState;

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
    /// @notice Thrown when the time in force is unknown, or would let an exposure-increasing order rest
    error TIF_NOT_VALID();
    /// @notice Thrown when a resting order carries no cloid, or a reduce-only leaf carries a position cap
    error ORDER_NOT_VALID();
    /// @notice Thrown when a non-zero cloid is outside the family's namespace
    error CLOID_NOT_VALID();
    /// @notice Thrown when the oracle price is zero or the market's size decimals are out of range
    error MARKET_NOT_VALID();
    /// @notice Thrown when the limit price has more decimals than the market allows
    error PRICE_NOT_TICK_MULTIPLE();
    /// @notice Thrown when the limit price is outside the committed band around the oracle price
    error PRICE_OUT_OF_BAND();
    /// @notice Thrown when the order could take the position beyond the committed cap
    error POSITION_CAP_EXCEEDED();
    /// @notice Thrown when an exposure-increasing order is placed before the cooldown has elapsed
    error COOLDOWN_ACTIVE();
    /// @notice Thrown when the order would exceed the committed turnover budget of the current window
    error TURNOVER_EXCEEDED();

    constructor(
        address coreWriter_,
        uint256 increaseCooldown_,
        uint256 pendingWindow_,
        uint256 turnoverWindow_
    )
        BaseHyperCoreWriterHook(coreWriter_)
    {
        if (increaseCooldown_ < MIN_INCREASE_COOLDOWN || increaseCooldown_ > MAX_INCREASE_COOLDOWN) {
            revert WINDOW_NOT_VALID();
        }
        if (pendingWindow_ < increaseCooldown_ || pendingWindow_ > MAX_INCREASE_COOLDOWN) revert WINDOW_NOT_VALID();
        if (turnoverWindow_ < MIN_TURNOVER_WINDOW || turnoverWindow_ > MAX_TURNOVER_WINDOW) {
            revert WINDOW_NOT_VALID();
        }
        INCREASE_COOLDOWN = increaseCooldown_;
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

    /// @notice Timestamp of the last exposure-increasing order of `account` on `asset`
    function lastIncreaseAt(address account, uint32 asset) external view returns (uint256) {
        return _orderState[account][asset].lastIncreaseAt;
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
        uint256 szScale = _validateMarket(o);
        if (!o.reduceOnly) _validateIncrease(o, state, account, szScale);
        _validateTurnover(o, state);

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

    /// @dev Books the order: cooldown and pending size for an exposure-increasing one, turnover for every one.
    ///      `build` has already validated `data` in this same execution; the cooldown and the budget are
    ///      re-checked here because `build` is a view and two orders built before either executed would both
    ///      have passed it.
    /// @dev Does not call the base implementation on purpose: this hook is `TRANSFORM`, for which the base
    ///      forwards nothing.
    function _preExecute(address, address account, bytes calldata data) internal override {
        Order memory o = _decode(data);
        OrderState memory state = _orderState[account][o.asset];

        if (!o.reduceOnly) {
            if (_cooldownActive(state)) revert COOLDOWN_ACTIVE();
            (uint256 pendingBuy, uint256 pendingSell) = _pending(state);
            if (o.isBuy) pendingBuy += o.sz;
            else pendingSell += o.sz;
            // Unreachable through `build` (the cap check stops far earlier); guards a direct call.
            if (pendingBuy > type(uint80).max || pendingSell > type(uint80).max) revert POSITION_CAP_EXCEEDED();
            state.pendingBuySz = uint80(pendingBuy);
            state.pendingSellSz = uint80(pendingSell);
            state.lastIncreaseAt = uint48(block.timestamp);
        }

        _validateTurnover(o, state);
        if (_turnoverWindowLapsed(state)) {
            state.windowStart = uint48(block.timestamp);
            state.windowUsedSz = o.sz;
        } else {
            state.windowUsedSz += o.sz;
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
        // A resting order must be cancellable through the cancel-by-cloid leaf.
        if (o.tif != TIF_IOC && o.cloid == 0) revert ORDER_NOT_VALID();
        if (o.cloid != 0 && o.cloid & CLOID_NAMESPACE_MASK != CLOID_NAMESPACE) revert CLOID_NOT_VALID();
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
    }

    /// @dev Position cap and cooldown for an order that is not reduce-only.
    function _validateIncrease(Order memory o, OrderState memory state, address account, uint256 szScale) private view {
        // Checked first: it needs no precompile read.
        if (_cooldownActive(state)) revert COOLDOWN_ACTIVE();

        // Negative `szi` is a short. Worked in int256 so int64.min cannot overflow on negation.
        int256 position = int256(HyperCoreReadLib.position(account, o.asset).szi) * int256(szScale);
        int256 size = int256(uint256(o.sz));
        int256 cap = int256(uint256(o.maxPositionSz));

        // 1. The position this order alone would leave.
        int256 next = o.isBuy ? position + size : position - size;
        if (next > cap || next < -cap) revert POSITION_CAP_EXCEEDED();

        // 2. The same, assuming every recent order on this side is still unprocessed and will fill.
        (uint256 pendingBuy, uint256 pendingSell) = _pending(state);
        if (o.isBuy) {
            if (next + int256(pendingBuy) > cap) revert POSITION_CAP_EXCEEDED();
        } else {
            if (next - int256(pendingSell) < -cap) revert POSITION_CAP_EXCEEDED();
        }
    }

    /// @dev Turnover budget of the current window, for every order.
    function _validateTurnover(Order memory o, OrderState memory state) private view {
        uint256 used = _turnoverWindowLapsed(state) ? 0 : state.windowUsedSz;
        if (used + o.sz > o.maxWindowSz) revert TURNOVER_EXCEEDED();
    }

    function _cooldownActive(OrderState memory state) private view returns (bool) {
        return state.lastIncreaseAt != 0 && block.timestamp < uint256(state.lastIncreaseAt) + INCREASE_COOLDOWN;
    }

    /// @dev Pending sizes, or zero once the pending window has passed with no exposure-increasing order.
    function _pending(OrderState memory state) private view returns (uint256 pendingBuy, uint256 pendingSell) {
        if (state.lastIncreaseAt == 0 || block.timestamp >= uint256(state.lastIncreaseAt) + PENDING_WINDOW) {
            return (0, 0);
        }
        return (state.pendingBuySz, state.pendingSellSz);
    }

    function _turnoverWindowLapsed(OrderState memory state) private view returns (bool) {
        return state.windowStart == 0 || block.timestamp >= uint256(state.windowStart) + TURNOVER_WINDOW;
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
