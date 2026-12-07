// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// Superform
import { HyperCoreReadLib } from "../../vendor/hyperliquid/HyperCoreReadLib.sol";
import { IHyperCoreSpotSnapshot } from "../../interfaces/accounting/IHyperCoreSpotSnapshot.sol";

/// @title HyperCoreSpotOracle
/// @author Superform Labs
/// @notice Read-only oracle exposing an account's HyperCore spot balances, spot pair prices and lending state
/// @dev Sibling of `HyperCorePerpPositionOracle` for the spot clearinghouse and the lending reserves. Same
///      construction: synchronous precompile reads through `HyperCoreReadLib`, no external feed, no storage, no
///      constructor, values as of the construction of the current EVM block. HyperEVM only; elsewhere every read
///      reverts `PRECOMPILE_BAD_RETURN`.
/// @dev Not an `IYieldSourceOracle`. A structured snapshot for an off-chain or execution-phase consumer to convert
///      and net; units differ from the perp oracle's (see the interface). Not for ERC-4337 validation.
/// @dev Each read is capped at `PRECOMPILE_GAS_LIMIT`. A lending row is one strict 0x812 read (so an unknown or
///      non-lendable token reverts) plus one lenient 0x811 read; a no-entry row burns the full cap, so about four
///      of them fit a 3M small block.
/// @dev Do not trim the lending token list to save gas when the caller cares about debt: a borrow in a reserve
///      that was not queried is invisible. Pass every borrowable reserve and batch across calls if gas requires.
contract HyperCoreSpotOracle is IHyperCoreSpotSnapshot {
    /*//////////////////////////////////////////////////////////////
                                 CONSTANTS
    //////////////////////////////////////////////////////////////*/

    /// @notice `SpotQuery.spotIndex` value meaning "do not price this row"
    uint64 public constant NO_SPOT_INDEX = type(uint64).max;

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice Thrown when the queried account is the zero address
    error ZERO_ADDRESS();

    /// @notice Thrown when a priced query names a pair whose base token is not the queried token
    /// @param token The token the caller asked to price
    /// @param spotIndex The pair the caller supplied
    /// @param baseToken The pair's actual base token
    error SPOT_PAIR_MISMATCH(uint64 token, uint64 spotIndex, uint64 baseToken);

    /// @notice Thrown when a priced query names a pair whose quote token is not the expected one
    /// @param spotIndex The pair the caller supplied
    /// @param expectedQuote The quote token the caller expected
    /// @param quoteToken The pair's actual quote token
    error SPOT_QUOTE_MISMATCH(uint64 spotIndex, uint64 expectedQuote, uint64 quoteToken);

    /// @notice Thrown when a priced pair reports a zero price
    /// @param spotIndex The pair the caller supplied
    error SPOT_PX_ZERO(uint64 spotIndex);

    /*//////////////////////////////////////////////////////////////
                              EXTERNAL VIEWS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc IHyperCoreSpotSnapshot
    function getSpotBalance(address account, uint64 token) external view returns (SpotRow memory row) {
        if (account == address(0)) revert ZERO_ADDRESS();
        row = _spotRow(account, SpotQuery({ token: token, spotIndex: NO_SPOT_INDEX, quoteToken: 0 }));
    }

    /// @inheritdoc IHyperCoreSpotSnapshot
    function getSpotSnapshot(
        address account,
        SpotQuery[] calldata queries
    )
        external
        view
        returns (SpotSnapshot memory snapshot)
    {
        if (account == address(0)) revert ZERO_ADDRESS();
        snapshot.coreUserExists = HyperCoreReadLib.coreUserExists(account);

        // rows[i] is always queries[i], duplicates included
        uint256 n = queries.length;
        snapshot.rows = new SpotRow[](n);
        for (uint256 i; i < n; ++i) {
            snapshot.rows[i] = _spotRow(account, queries[i]);
        }
    }

    /// @inheritdoc IHyperCoreSpotSnapshot
    function getLendingSnapshot(
        address account,
        uint64[] calldata tokens
    )
        external
        view
        returns (LendingSnapshot memory snapshot)
    {
        if (account == address(0)) revert ZERO_ADDRESS();
        snapshot.coreUserExists = HyperCoreReadLib.coreUserExists(account);

        uint256 n = tokens.length;
        snapshot.rows = new LendingRow[](n);
        for (uint256 i; i < n; ++i) {
            // strict reserve probe first: an unknown or non-lendable token reverts instead of reading as "no debt"
            HyperCoreReadLib.borrowLendReserveState(tokens[i]);
            // 0x811 fails for a (user, token) with no lending entry; on a real reserve that is an answer, not an error
            (bool hasEntry, HyperCoreReadLib.BorrowLendUserState memory st) =
                HyperCoreReadLib.tryBorrowLendUserState(account, tokens[i]);
            snapshot.rows[i] = LendingRow({
                token: tokens[i],
                hasEntry: hasEntry,
                borrowBasis: st.borrow.basis,
                borrowValue: st.borrow.value,
                supplyBasis: st.supply.basis,
                supplyValue: st.supply.value
            });
        }
    }

    /// @inheritdoc IHyperCoreSpotSnapshot
    function getReserveState(uint64 token) external view returns (ReserveState memory state) {
        HyperCoreReadLib.BorrowLendReserveState memory r = HyperCoreReadLib.borrowLendReserveState(token);
        state = ReserveState({
            token: token,
            borrowYearlyRateBps: r.borrowYearlyRateBps,
            supplyYearlyRateBps: r.supplyYearlyRateBps,
            balance: r.balance,
            utilizationBps: r.utilizationBps,
            oraclePx: r.oraclePx,
            ltvBps: r.ltvBps,
            totalSupplied: r.totalSupplied,
            totalBorrowed: r.totalBorrowed
        });
    }

    /// @inheritdoc IHyperCoreSpotSnapshot
    function getTokenInfo(uint64 token) external view returns (TokenInfoView memory info) {
        HyperCoreReadLib.TokenInfo memory t = HyperCoreReadLib.tokenInfo(token);
        info = TokenInfoView({
            token: token,
            name: t.name,
            szDecimals: t.szDecimals,
            weiDecimals: t.weiDecimals,
            evmExtraWeiDecimals: t.evmExtraWeiDecimals,
            evmContract: t.evmContract,
            deployer: t.deployer,
            deployerTradingFeeShare: t.deployerTradingFeeShare,
            spots: t.spots
        });
    }

    /*//////////////////////////////////////////////////////////////
                            INTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Assemble one row: the balance, plus the pair's info and price when the query asks for it
    /// @dev Base and quote are checked before the price is read, so a row never carries another asset's price or
    ///      an unexpected denomination. A zero price reverts.
    function _spotRow(address account, SpotQuery memory q) private view returns (SpotRow memory row) {
        HyperCoreReadLib.SpotBalance memory bal = HyperCoreReadLib.spotBalance(account, q.token);
        row.token = q.token;
        row.spotIndex = q.spotIndex;
        row.total = bal.total;
        row.hold = bal.hold;
        row.entryNtl = bal.entryNtl;

        if (q.spotIndex == NO_SPOT_INDEX) return row;

        HyperCoreReadLib.SpotInfo memory info = HyperCoreReadLib.spotInfo(q.spotIndex);
        if (info.tokens[0] != q.token) revert SPOT_PAIR_MISMATCH(q.token, q.spotIndex, info.tokens[0]);
        if (info.tokens[1] != q.quoteToken) revert SPOT_QUOTE_MISMATCH(q.spotIndex, q.quoteToken, info.tokens[1]);
        row.baseToken = info.tokens[0];
        row.quoteToken = info.tokens[1];
        row.spotPx = HyperCoreReadLib.spotPx(q.spotIndex);
        if (row.spotPx == 0) revert SPOT_PX_ZERO(q.spotIndex);
    }
}
