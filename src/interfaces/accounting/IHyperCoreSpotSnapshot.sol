// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

/// @title IHyperCoreSpotSnapshot
/// @author Superform Labs
/// @notice HyperCore spot balances, spot pair prices and lending state of an EVM account, read through the HyperEVM
///         read precompiles.
/// @dev Raw rows, nothing converted or summed. Units are HyperCore's, not the perp oracle's: balances and lending
///      figures in token wei (`weiDecimals`, 8 for USDC and HYPE), spot prices with `8 - szDecimals(base)` decimals
///      in the pair's quote token. Decimals come from `getTokenInfo`.
/// @dev One row per input, in input order. Pricing is opt-in: `spotIndex == NO_SPOT_INDEX` gives an unpriced row;
///      otherwise the pair's base must be the queried token and its quote must be `quoteToken`, or the call
///      reverts. A zero price reverts too. `spotPx` is the pair's current price as HyperCore reports it, not a
///      TWAP; where a reserve exists, `getReserveState(token).oraclePx` is the more robust price.
/// @dev UNDER PORTFOLIO MARGIN THE SPOT ROWS CAN ALL READ ZERO. Observed live: the whole balance of a token with
///      a lending reserve migrates into lending supply, and debt appears only as lending borrow. Spot plus perp
///      alone then understates the account badly. A consumer must value
///      `spot + lending supply - lending borrow + perp`, which reproduced Hyperliquid's own figure to about 1%.
/// @dev `getLendingSnapshot` first reads the token's reserve (0x812, strict), so an unknown or non-lendable token
///      reverts. Only then is 0x811 read leniently: it fails for an (account, token) with no lending entry, so each
///      row carries `hasEntry`. False means "no entry, or 0x811 did not answer" (a 0x811-only fault or the gas cap
///      look the same); do not read the value fields of such a row, and corroborate liabilities off-chain before
///      netting them into a NAV. A false row still burns the full per-read gas cap, but for LIABILITIES pass every
///      borrowable reserve anyway (live: USDC and USDT0 carry borrows): a borrow in a reserve you did not query is
///      invisible, so trimming the token list to save gas can hide debt. Everything else fails closed
///      (`PRECOMPILE_CALL_FAILED`, `PRECOMPILE_BAD_RETURN`, `INSUFFICIENT_GAS`), with no partial snapshot.
/// @dev Values are HyperCore state as of block construction, so a CoreWriter action in the same transaction is
///      not visible yet. Not for ERC-4337 validation (ERC-7562). No precompile reports the account's abstraction
///      mode.
interface IHyperCoreSpotSnapshot {
    /// @notice One balance query: a token, and optionally the spot pair to price it with.
    /// @param token HyperCore token index (0 = USDC)
    /// @param spotIndex Spot pair index whose base must be `token`, or `NO_SPOT_INDEX` (`type(uint64).max`) for an
    ///        unpriced row
    /// @param quoteToken Quote token the pair must have (0 = USDC); ignored when unpriced
    struct SpotQuery {
        uint64 token;
        uint64 spotIndex;
        uint64 quoteToken;
    }

    /// @notice One spot row for an account.
    /// @param token Token index as supplied
    /// @param spotIndex Spot pair index as supplied (`NO_SPOT_INDEX` when unpriced)
    /// @param total Total spot balance, token wei
    /// @param hold Portion of `total` locked by resting orders, token wei
    /// @param entryNtl Entry notional as HyperCore reports it (unit not documented by Hyperliquid)
    /// @param spotPx Last-trade pair price, `8 - szDecimals(base)` decimals in `quoteToken`; zero when unpriced,
    ///        never zero when priced
    /// @param baseToken Pair base token index (equals `token` when priced); zero when unpriced
    /// @param quoteToken Pair quote token index (0 = USDC); zero when unpriced
    struct SpotRow {
        uint64 token;
        uint64 spotIndex;
        uint64 total;
        uint64 hold;
        uint64 entryNtl;
        uint64 spotPx;
        uint64 baseToken;
        uint64 quoteToken;
    }

    /// @notice Spot rows for an account, in query order.
    /// @param coreUserExists Whether HyperCore knows the account; false means every balance is zero
    /// @param rows `rows[i]` is the row for `queries[i]`
    struct SpotSnapshot {
        bool coreUserExists;
        SpotRow[] rows;
    }

    /// @notice One lending row for an account and token, token wei.
    /// @param token Token index as supplied
    /// @param hasEntry Whether 0x811 answered for this (account, token). The reserve is verified first, so false
    ///        means "no entry, or 0x811 did not answer", never "unknown token"; the value fields are zero and must
    ///        not be read
    /// @param borrowBasis Borrow principal basis
    /// @param borrowValue Borrow value including accrued interest
    /// @param supplyBasis Supply principal basis
    /// @param supplyValue Supply value including accrued interest
    struct LendingRow {
        uint64 token;
        bool hasEntry;
        uint64 borrowBasis;
        uint64 borrowValue;
        uint64 supplyBasis;
        uint64 supplyValue;
    }

    /// @notice Lending rows for an account, in request order.
    /// @param coreUserExists Whether HyperCore knows the account
    /// @param rows `rows[i]` is the row for `tokens[i]`
    struct LendingSnapshot {
        bool coreUserExists;
        LendingRow[] rows;
    }

    /// @notice Lending reserve state of a token, as HyperCore reports it.
    /// @param token Token index as supplied
    /// @param borrowYearlyRateBps Current yearly borrow rate, bps
    /// @param supplyYearlyRateBps Current yearly supply rate, bps
    /// @param balance Reserve balance, token wei
    /// @param utilizationBps Utilisation, bps
    /// @param oraclePx Reserve oracle price of the token, `8 - szDecimals(token)` decimals
    /// @param ltvBps Collateral LTV, bps
    /// @param totalSupplied Total supplied, token wei
    /// @param totalBorrowed Total borrowed, token wei
    struct ReserveState {
        uint64 token;
        uint64 borrowYearlyRateBps;
        uint64 supplyYearlyRateBps;
        uint64 balance;
        uint64 utilizationBps;
        uint64 oraclePx;
        uint64 ltvBps;
        uint64 totalSupplied;
        uint64 totalBorrowed;
    }

    /// @notice Static token info: decimals, linked EVM contract and the token's base-side spot pairs.
    /// @param token Token index as supplied
    /// @param name Token name
    /// @param szDecimals Size decimals; prices of pairs with this base carry `8 - szDecimals` decimals
    /// @param weiDecimals Decimals of HyperCore balances of this token
    /// @param evmExtraWeiDecimals EVM decimals of the linked contract minus `weiDecimals`; 0 when nothing is linked
    /// @param evmContract Linked HyperEVM contract, zero when none (for USDC it is the deposit gateway)
    /// @param deployer Token deployer
    /// @param deployerTradingFeeShare Deployer fee share as HyperCore reports it
    /// @param spots Spot pair indices where this token is the base (empty for USDC, which only quotes)
    struct TokenInfoView {
        uint64 token;
        string name;
        uint8 szDecimals;
        uint8 weiDecimals;
        int8 evmExtraWeiDecimals;
        address evmContract;
        address deployer;
        uint64 deployerTradingFeeShare;
        uint64[] spots;
    }

    /// @notice Read one unpriced spot balance.
    /// @dev Strict: a zero account reverts `ZERO_ADDRESS`, an unknown token reverts `PRECOMPILE_CALL_FAILED`.
    /// @param account The account whose balance is read
    /// @param token The token index
    /// @return row The balance row with the pricing fields zero
    function getSpotBalance(address account, uint64 token) external view returns (SpotRow memory row);

    /// @notice Read spot balances for `queries`, pricing each row whose `spotIndex` is set.
    /// @dev Rows map 1:1 onto `queries`. A priced query reverts `SPOT_PAIR_MISMATCH` when the pair base is not the
    ///      queried token, `SPOT_QUOTE_MISMATCH` when its quote is not `quoteToken`, and `SPOT_PX_ZERO` on a zero
    ///      price. An empty `queries` returns only `coreUserExists`.
    /// @param account The account whose balances are read
    /// @param queries The tokens to cover and the pairs to price them with
    /// @return snapshot One row per query, never converted or summed
    function getSpotSnapshot(
        address account,
        SpotQuery[] calldata queries
    )
        external
        view
        returns (SpotSnapshot memory snapshot);

    /// @notice Read `account`'s borrow and supply on each `tokens[i]` lending reserve.
    /// @dev Rows map 1:1 onto `tokens`. Each token's reserve is read strictly first, so an unknown or non-lendable
    ///      token reverts `PRECOMPILE_CALL_FAILED`. A valid reserve with no entry for the account comes back with
    ///      `hasEntry == false` and zeros instead of failing the call. Wrong chain and too little gas still revert.
    /// @param account The account whose lending state is read
    /// @param tokens The token indices to cover
    /// @return snapshot One row per token
    function getLendingSnapshot(
        address account,
        uint64[] calldata tokens
    )
        external
        view
        returns (LendingSnapshot memory snapshot);

    /// @notice Read the lending reserve state of `token`.
    /// @param token The token index
    /// @return state Rates, utilisation, LTV and totals as HyperCore reports them
    function getReserveState(uint64 token) external view returns (ReserveState memory state);

    /// @notice Read the static info of `token`.
    /// @dev Strict: an unknown token reverts `PRECOMPILE_CALL_FAILED`.
    /// @param token The token index
    /// @return info Decimals, linked contract, fee share and base-side pairs as HyperCore reports them
    function getTokenInfo(uint64 token) external view returns (TokenInfoView memory info);
}
