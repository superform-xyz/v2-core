// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

/// @title HyperCoreReadLib
/// @author Superform Labs
/// @notice Typed `staticcall` readers for Hyperliquid's HyperCore read precompiles (0x800+) on HyperEVM
/// @dev The read precompiles take RAW `abi.encode(args)` — there is NO 4-byte function selector — and return
///      abi-encoded values that match the latest HyperCore state at the time the EVM block was constructed.
///      That is why this is a library of low-level calls and not a Solidity `interface`: an interface call
///      would prepend a selector and every read would fail. Documented gas is `2000 + 65 * (inputLen + outputLen)`;
///      measured live it is about half of that.
/// @dev INVALID INPUT (e.g. an unknown perp index) makes the precompile fail AND consume all gas forwarded to
///      the call frame. Every read therefore forwards at most `PRECOMPILE_GAS_LIMIT`, which bounds the burn an
///      on-chain caller can suffer while leaving >13x headroom over the most expensive documented read, and every
///      read first requires the caller to hold `MIN_CALLER_GAS` so the cap is actually forwarded (EIP-150 would
///      otherwise clamp it silently and a VALID read could run out of gas and look like an invalid index). A
///      failure is terminal for every read except `tryBorrowLendUserState`, the one reader whose failure is a
///      normal live answer ("no lending entry") and is reported instead. Addresses are protocol constants on 999/998.
/// @dev DECIMALS: value figures (`entryNtl`, `isolatedRawUsd`, `withdrawable`, every margin-summary field) have 6
///      decimals and are denominated in the perp dex's COLLATERAL TOKEN (USDC on dex 0; builder dexes may use
///      USDH, USDE, USDT0, …). Prices (`markPx`, `oraclePx`) carry `6 - szDecimals` decimals. `szi` is
///      denominated in `szDecimals` of the perp, so `|szi| * markPx` is a 6-decimal notional in that token.
library HyperCoreReadLib {
    /*//////////////////////////////////////////////////////////////
                              PRECOMPILES
    //////////////////////////////////////////////////////////////*/

    /// @notice `withdrawable(address user) -> uint64` withdrawable perp margin, 6-dp USD
    address internal constant WITHDRAWABLE_PRECOMPILE = 0x0000000000000000000000000000000000000803;
    /// @notice `markPx(uint32 perp) -> uint64` mark price, `6 - szDecimals` decimals
    address internal constant MARK_PX_PRECOMPILE = 0x0000000000000000000000000000000000000806;
    /// @notice `oraclePx(uint32 perp) -> uint64` oracle price, `6 - szDecimals` decimals
    address internal constant ORACLE_PX_PRECOMPILE = 0x0000000000000000000000000000000000000807;
    /// @notice `perpAssetInfo(uint32 perp) -> PerpAssetInfo`
    address internal constant PERP_ASSET_INFO_PRECOMPILE = 0x000000000000000000000000000000000000080a;
    /// @notice `accountMarginSummary(uint32 perpDexIndex, address user) -> AccountMarginSummary`
    address internal constant ACCOUNT_MARGIN_SUMMARY_PRECOMPILE = 0x000000000000000000000000000000000000080F;
    /// @notice `coreUserExists(address user) -> bool`
    address internal constant CORE_USER_EXISTS_PRECOMPILE = 0x0000000000000000000000000000000000000810;
    /// @notice `position2(address user, uint32 perp) -> Position`
    /// @dev The uint32-indexed successor of `position` (0x800, uint16). Perp indices are
    ///      `perpDexIndex * 10000 + indexInMeta` (NOT the trading API's `100000 + …` asset id, which reverts), so
    ///      builder dexes from index 7 upward (>= 70000) are unreachable through the uint16 `position`; `position2`
    ///      is required, not stylistic. The precompile decides which indices exist; nothing is validated here.
    address internal constant POSITION2_PRECOMPILE = 0x0000000000000000000000000000000000000813;
    /// @notice `spotBalance(address user, uint64 token) -> SpotBalance` (total, hold, entryNtl), token wei
    address internal constant SPOT_BALANCE_PRECOMPILE = 0x0000000000000000000000000000000000000801;
    /// @notice `spotPx(uint64 spotIndex) -> uint64` spot pair price, `8 - szDecimals(base)` decimals in the quote token
    address internal constant SPOT_PX_PRECOMPILE = 0x0000000000000000000000000000000000000808;
    /// @notice `spotInfo(uint64 spotIndex) -> SpotInfo` (name, [base, quote] token indices)
    address internal constant SPOT_INFO_PRECOMPILE = 0x000000000000000000000000000000000000080b;
    /// @notice `borrowLendUserState(address user, uint64 token) -> BorrowLendUserState` (borrow and supply,
    ///         basis and value)
    address internal constant BORROW_LEND_USER_STATE_PRECOMPILE = 0x0000000000000000000000000000000000000811;
    /// @notice `borrowLendReserveState(uint64 token) -> BorrowLendReserveState` (rates, utilisation, LTV, totals)
    address internal constant BORROW_LEND_RESERVE_STATE_PRECOMPILE = 0x0000000000000000000000000000000000000812;
    /// @notice `tokenInfo(uint64 token) -> TokenInfo` (name, base-side spot pairs, decimals, EVM contract)
    address internal constant TOKEN_INFO_PRECOMPILE = 0x000000000000000000000000000000000000080C;

    /// @notice Gas forwarded to every precompile read — a ceiling, not a floor
    /// @dev The most expensive documented read (`tokenInfo` for HYPE, 512-byte output) costs 2000 + 65 * 544 =
    ///      37,360, so there is >13x headroom. The cap bounds the burn on an invalid index to this amount per read
    ///      instead of 63/64 of the caller's frame. If Hyperliquid ever reprices beyond it the strict readers fail
    ///      closed (`tryBorrowLendUserState` reports `hasEntry == false` instead).
    uint256 internal constant PRECOMPILE_GAS_LIMIT = 500_000;

    /// @notice Minimum gas the caller must have left before a read
    /// @dev EIP-150 forwards at most 63/64 of the remaining gas, so the full `PRECOMPILE_GAS_LIMIT` is only
    ///      forwarded when `gasleft() >= cap * 64 / 63` (≈ 507,937); the rest is margin for the check itself and
    ///      for decoding. Below this the read reverts `INSUFFICIENT_GAS` instead of letting a clamped frame fail
    ///      a legitimate read and mis-signal it as `PRECOMPILE_CALL_FAILED` ("unknown index").
    uint256 internal constant MIN_CALLER_GAS = 520_000;

    /// @dev Expected returndata sizes. Static tuples are exact; `PerpAssetInfo` is dynamic (string) so only a
    ///      lower bound applies: offset word + 5 head words + string length word = 224 bytes with an empty coin.
    uint256 private constant WORD = 32;
    uint256 private constant POSITION_LEN = 160;
    uint256 private constant MARGIN_SUMMARY_LEN = 128;
    uint256 private constant PERP_ASSET_INFO_MIN_LEN = 224;
    uint256 private constant SPOT_BALANCE_LEN = 96;
    /// @dev `SpotInfo` is dynamic (string): offset word + name offset + 2 inline `uint64[2]` words + string length
    ///      word = 160 bytes with an empty name.
    uint256 private constant SPOT_INFO_MIN_LEN = 160;
    uint256 private constant BORROW_LEND_USER_STATE_LEN = 128;
    uint256 private constant BORROW_LEND_RESERVE_STATE_LEN = 256;
    /// @dev `TokenInfo` is dynamic (string + uint64[]): offset word + 8 head words + name length word + spots
    ///      length word = 352 bytes with an empty name and no pairs (live: USDC 384, HYPE 512).
    uint256 private constant TOKEN_INFO_MIN_LEN = 352;

    /*//////////////////////////////////////////////////////////////
                               RETURN TYPES
    //////////////////////////////////////////////////////////////*/

    /// @notice `position2` output. All-static tuple, 160 bytes on the wire.
    /// @param szi Signed size in `szDecimals` (negative = short); zero when there is no open position
    /// @param entryNtl Entry notional, 6-dp USD
    /// @param isolatedRawUsd Isolated margin, 6-dp USD, signed; zero for cross-margin positions
    /// @param leverage Configured leverage. Observed live to be NON-ZERO on zero-size rows — not a position flag.
    /// @param isIsolated True when the perp is in isolated margin mode for the user
    struct Position {
        int64 szi;
        uint64 entryNtl;
        int64 isolatedRawUsd;
        uint32 leverage;
        bool isIsolated;
    }

    /// @notice `perpAssetInfo` output. Contains a `string`, so it is STRUCT-WRAPPED on the wire (a leading
    ///         offset word); decode it as `(PerpAssetInfo)`, never as a flat tuple.
    /// @param coin Market symbol, e.g. "BTC"; builder-deployed (HIP-3) markets are prefixed `"dex:COIN"`
    /// @param marginTableId HyperCore margin table id
    /// @param szDecimals Size decimals of the perp; prices carry `6 - szDecimals` decimals
    /// @param maxLeverage Maximum leverage allowed on the perp
    /// @param onlyIsolated True when the perp only supports isolated margin
    struct PerpAssetInfo {
        string coin;
        uint32 marginTableId;
        uint8 szDecimals;
        uint8 maxLeverage;
        bool onlyIsolated;
    }

    /// @notice `accountMarginSummary` output. All-static tuple, 128 bytes on the wire. All 6-dp USD.
    /// @param accountValue HyperCore-netted account value on the dex, SIGNED
    /// @param marginUsed Margin currently in use on the dex
    /// @param ntlPos Total open notional on the dex
    /// @param rawUsd Raw USD balance on the dex, SIGNED
    struct AccountMarginSummary {
        int64 accountValue;
        uint64 marginUsed;
        uint64 ntlPos;
        int64 rawUsd;
    }

    /// @notice `spotBalance` output. All-static tuple, 96 bytes on the wire. Amounts are token wei
    ///         (`weiDecimals` from `tokenInfo`; 8 for USDC and HYPE), not the 6-dp perp USD unit.
    /// @param total Total spot balance of the token, token wei
    /// @param hold Portion of `total` locked by resting orders, token wei
    /// @param entryNtl Entry notional as HyperCore reports it
    struct SpotBalance {
        uint64 total;
        uint64 hold;
        uint64 entryNtl;
    }

    /// @notice `spotInfo` output. Contains a `string`, so it is struct-wrapped on the wire (leading offset word).
    /// @param name Pair name as HyperCore reports it
    /// @param tokens `[base, quote]` token indices of the pair
    struct SpotInfo {
        string name;
        uint64[2] tokens;
    }

    /// @notice One side of the lending book for a user and token
    /// @param basis Principal basis as HyperCore tracks it, token wei
    /// @param value Current value including accrued interest, token wei
    struct BasisAndValue {
        uint64 basis;
        uint64 value;
    }

    /// @notice `borrowLendUserState` output. All-static nested tuple, 128 bytes on the wire.
    /// @param borrow What the user owes on `token`
    /// @param supply What the user has supplied to the `token` reserve
    struct BorrowLendUserState {
        BasisAndValue borrow;
        BasisAndValue supply;
    }

    /// @notice `tokenInfo` output. Contains a `string` and a dynamic array, so it is struct-wrapped on the wire.
    /// @param name Token name as HyperCore reports it
    /// @param spots Spot pair indices in which the token is the base (USDC's list is empty: it only quotes)
    /// @param deployerTradingFeeShare Deployer fee share as HyperCore reports it
    /// @param deployer Token deployer
    /// @param evmContract Linked HyperEVM contract, zero when none. For USDC this is the deposit gateway, not the
    ///        ERC-20; for native HYPE it is zero.
    /// @param szDecimals Size decimals; spot prices carry `8 - szDecimals` decimals
    /// @param weiDecimals Decimals of HyperCore balances of this token (8 for USDC and HYPE; most tokens differ)
    /// @param evmExtraWeiDecimals EVM decimals of the linked contract minus `weiDecimals` (-2 for USDC); 0 when
    ///        nothing is linked, so it says nothing about native HYPE's EVM decimals
    struct TokenInfo {
        string name;
        uint64[] spots;
        uint64 deployerTradingFeeShare;
        address deployer;
        address evmContract;
        uint8 szDecimals;
        uint8 weiDecimals;
        int8 evmExtraWeiDecimals;
    }

    /// @notice `borrowLendReserveState` output. All-static tuple, 256 bytes on the wire.
    /// @param borrowYearlyRateBps Current yearly borrow rate, bps
    /// @param supplyYearlyRateBps Current yearly supply rate, bps
    /// @param balance Reserve balance, token wei
    /// @param utilizationBps Reserve utilisation, bps
    /// @param oraclePx Reserve oracle price of the token, `8 - szDecimals(token)` decimals, same convention as
    ///        `spotPx`
    /// @param ltvBps Collateral LTV of the token, bps
    /// @param totalSupplied Total supplied to the reserve, token wei
    /// @param totalBorrowed Total borrowed from the reserve, token wei
    struct BorrowLendReserveState {
        uint64 borrowYearlyRateBps;
        uint64 supplyYearlyRateBps;
        uint64 balance;
        uint64 utilizationBps;
        uint64 oraclePx;
        uint64 ltvBps;
        uint64 totalSupplied;
        uint64 totalBorrowed;
    }

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice Thrown when the precompile itself fails (live: an invalid input such as an unknown perp index)
    /// @param precompile The precompile address whose read failed
    error PRECOMPILE_CALL_FAILED(address precompile);

    /// @notice Thrown when the caller has too little gas left for the cap to be forwarded in full
    /// @param available Gas left at the check
    /// @param required `MIN_CALLER_GAS`
    error INSUFFICIENT_GAS(uint256 available, uint256 required);

    /// @notice Thrown when the precompile returned, but with returndata of an unexpected size
    /// @dev Length 0 is the wrong-chain signature: on a chain without HyperCore the fixed addresses are code-less
    ///      and a staticcall to them "succeeds" with nothing. Any other unexpected length means the wire shape
    ///      drifted from what this library decodes. LENGTH drift is named here so a deploy or upgrade mismatch
    ///      fails closed with a diagnosable reason; VALUE-level drift (a dirty `uint32`/`bool` word, a malformed
    ///      string offset) is still rejected by `abi.decode`, but with an empty revert. Both fail closed.
    /// @param precompile The precompile address that answered
    /// @param length The returndata length received
    error PRECOMPILE_BAD_RETURN(address precompile, uint256 length);

    /*//////////////////////////////////////////////////////////////
                                 READERS
    //////////////////////////////////////////////////////////////*/

    /// @notice Reads `user`'s position on `perp` via `position2`
    /// @dev A user HyperCore has never seen and a perp the user never traded both return `szi == 0` without
    ///      reverting (other fields such as `leverage` may still be non-zero); only an unknown `perp` reverts.
    function position(address user, uint32 perp) internal view returns (Position memory) {
        return abi.decode(_staticcall(POSITION2_PRECOMPILE, abi.encode(user, perp), POSITION_LEN, true), (Position));
    }

    /// @notice Reads `user`'s withdrawable perp margin, 6-dp USD
    function withdrawable(address user) internal view returns (uint64) {
        return abi.decode(_staticcall(WITHDRAWABLE_PRECOMPILE, abi.encode(user), WORD, true), (uint64));
    }

    /// @notice Reads the mark price of `perp`, `6 - szDecimals` decimals
    function markPx(uint32 perp) internal view returns (uint64) {
        return abi.decode(_staticcall(MARK_PX_PRECOMPILE, abi.encode(perp), WORD, true), (uint64));
    }

    /// @notice Reads the oracle price of `perp`, `6 - szDecimals` decimals
    function oraclePx(uint32 perp) internal view returns (uint64) {
        return abi.decode(_staticcall(ORACLE_PX_PRECOMPILE, abi.encode(perp), WORD, true), (uint64));
    }

    /// @notice Reads the static market info of `perp`
    /// @dev Reverts for an unknown index — as EVERY perp-indexed precompile does (verified live: `position2`,
    ///      `markPx` and `oraclePx` all fail on index 110000). It is read for `coin` and `szDecimals`, not as a
    ///      validation step; no read order buys fail-fast or gas on an invalid index.
    function perpAssetInfo(uint32 perp) internal view returns (PerpAssetInfo memory) {
        return abi.decode(
            _staticcall(PERP_ASSET_INFO_PRECOMPILE, abi.encode(perp), PERP_ASSET_INFO_MIN_LEN, false), (PerpAssetInfo)
        );
    }

    /// @notice Reads HyperCore's own netted margin figures for `user` on `perpDexIndex`
    /// @dev Argument order is DEX FIRST, then user — the reverse of `position`.
    function accountMarginSummary(
        uint32 perpDexIndex,
        address user
    )
        internal
        view
        returns (AccountMarginSummary memory)
    {
        return abi.decode(
            _staticcall(ACCOUNT_MARGIN_SUMMARY_PRECOMPILE, abi.encode(perpDexIndex, user), MARGIN_SUMMARY_LEN, true),
            (AccountMarginSummary)
        );
    }

    /// @notice Whether HyperCore has an account for `user`
    function coreUserExists(address user) internal view returns (bool) {
        return abi.decode(_staticcall(CORE_USER_EXISTS_PRECOMPILE, abi.encode(user), WORD, true), (bool));
    }

    /// @notice Reads `user`'s spot balance of `token`, token wei
    /// @dev A token the user never held returns zeros without reverting; an unknown token index reverts.
    function spotBalance(address user, uint64 token) internal view returns (SpotBalance memory) {
        return abi.decode(
            _staticcall(SPOT_BALANCE_PRECOMPILE, abi.encode(user, token), SPOT_BALANCE_LEN, true), (SpotBalance)
        );
    }

    /// @notice Reads the price of spot pair `spotIndex`, `8 - szDecimals(base)` decimals in the pair's quote token
    /// @dev Indexed by spot pair, not by token; `spotInfo` says which tokens a pair prices. L1Read declares the
    ///      index `uint32`; `uint64` here is wire-identical and the precompile rejects anything >= 2^32.
    function spotPx(uint64 spotIndex) internal view returns (uint64) {
        return abi.decode(_staticcall(SPOT_PX_PRECOMPILE, abi.encode(spotIndex), WORD, true), (uint64));
    }

    /// @notice Reads the static info of spot pair `spotIndex`
    /// @dev Index type as for `spotPx`: `uint32` in L1Read, `uint64` here, wire-identical.
    function spotInfo(uint64 spotIndex) internal view returns (SpotInfo memory) {
        return
            abi.decode(_staticcall(SPOT_INFO_PRECOMPILE, abi.encode(spotIndex), SPOT_INFO_MIN_LEN, false), (SpotInfo));
    }

    /// @notice Reads `user`'s borrow and supply on the `token` lending reserve, token wei
    /// @dev The precompile fails (consuming the forwarded gas) for any (user, token) with no lending entry, the
    ///      same way it fails for an unknown token. Use `tryBorrowLendUserState` when "no entry" is expected.
    function borrowLendUserState(address user, uint64 token) internal view returns (BorrowLendUserState memory) {
        return abi.decode(
            _staticcall(BORROW_LEND_USER_STATE_PRECOMPILE, abi.encode(user, token), BORROW_LEND_USER_STATE_LEN, true),
            (BorrowLendUserState)
        );
    }

    /// @notice Like `borrowLendUserState`, but a precompile failure is reported as `hasEntry == false` with zeros
    ///         instead of reverting
    /// @dev The one tolerated precompile failure: live it is the normal answer for an account with no lending
    ///      entry and cannot be told apart from bad input. Still costs the full cap on failure, still requires
    ///      `MIN_CALLER_GAS`, and still reverts `PRECOMPILE_BAD_RETURN` on a wrong length (wrong chain).
    function tryBorrowLendUserState(
        address user,
        uint64 token
    )
        internal
        view
        returns (bool hasEntry, BorrowLendUserState memory state)
    {
        bytes memory ret;
        (hasEntry, ret) =
            _tryStaticcall(BORROW_LEND_USER_STATE_PRECOMPILE, abi.encode(user, token), BORROW_LEND_USER_STATE_LEN);
        if (hasEntry) state = abi.decode(ret, (BorrowLendUserState));
    }

    /// @notice Reads the `token` lending reserve's rates, utilisation, LTV and totals
    function borrowLendReserveState(uint64 token) internal view returns (BorrowLendReserveState memory) {
        return abi.decode(
            _staticcall(BORROW_LEND_RESERVE_STATE_PRECOMPILE, abi.encode(token), BORROW_LEND_RESERVE_STATE_LEN, true),
            (BorrowLendReserveState)
        );
    }

    /// @notice Reads the static info of `token`
    /// @dev Output grows with the token's base-side pair count; live no token has more than 4, and the per-read
    ///      cap bounds a caller-chosen index to one cap plus decoding.
    function tokenInfo(uint64 token) internal view returns (TokenInfo memory) {
        return abi.decode(_staticcall(TOKEN_INFO_PRECOMPILE, abi.encode(token), TOKEN_INFO_MIN_LEN, false), (TokenInfo));
    }

    /*//////////////////////////////////////////////////////////////
                                 INTERNAL
    //////////////////////////////////////////////////////////////*/

    /// @notice Single choke point for every read
    /// @dev Requires `MIN_CALLER_GAS` (else `INSUFFICIENT_GAS`), forwards `PRECOMPILE_GAS_LIMIT`, reverts
    ///      `PRECOMPILE_CALL_FAILED` when the precompile fails and `PRECOMPILE_BAD_RETURN` when the returndata
    ///      length is not `expectedLen` (`exact`) or is below it.
    /// @param precompile The precompile to call
    /// @param input Raw abi-encoded arguments (no selector)
    /// @param expectedLen Expected returndata length (exact for static tuples, lower bound for dynamic ones)
    /// @param exact Whether `expectedLen` must match exactly
    function _staticcall(
        address precompile,
        bytes memory input,
        uint256 expectedLen,
        bool exact
    )
        private
        view
        returns (bytes memory ret)
    {
        uint256 available = gasleft();
        if (available < MIN_CALLER_GAS) revert INSUFFICIENT_GAS(available, MIN_CALLER_GAS);
        bool ok;
        (ok, ret) = precompile.staticcall{ gas: PRECOMPILE_GAS_LIMIT }(input);
        if (!ok) revert PRECOMPILE_CALL_FAILED(precompile);
        if (exact ? ret.length != expectedLen : ret.length < expectedLen) {
            revert PRECOMPILE_BAD_RETURN(precompile, ret.length);
        }
    }

    /// @notice `_staticcall` that reports a precompile failure instead of reverting on it
    /// @dev Same floor, cap and length check as `_staticcall`; only the `!ok` branch differs.
    function _tryStaticcall(
        address precompile,
        bytes memory input,
        uint256 expectedLen
    )
        private
        view
        returns (bool ok, bytes memory ret)
    {
        uint256 available = gasleft();
        if (available < MIN_CALLER_GAS) revert INSUFFICIENT_GAS(available, MIN_CALLER_GAS);
        (ok, ret) = precompile.staticcall{ gas: PRECOMPILE_GAS_LIMIT }(input);
        if (!ok) return (false, ret);
        if (ret.length != expectedLen) revert PRECOMPILE_BAD_RETURN(precompile, ret.length);
    }
}
