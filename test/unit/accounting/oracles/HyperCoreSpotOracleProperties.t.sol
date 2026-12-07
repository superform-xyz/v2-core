// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import "forge-std/Test.sol";

import { HyperCoreSpotOracle } from "../../../../src/accounting/oracles/HyperCoreSpotOracle.sol";
import { IHyperCoreSpotSnapshot } from "../../../../src/interfaces/accounting/IHyperCoreSpotSnapshot.sol";
import { HyperCoreReadLib } from "../../../../src/vendor/hyperliquid/HyperCoreReadLib.sol";

contract GasBurnerAll2 {
    fallback() external {
        assembly {
            invalid()
        }
    }
}

/// @notice Property tests for `HyperCoreSpotOracle`: raw pass-through of every field, ordering, isolation between
///         the three read paths, and the on-chain pair check, over fuzzed inputs.
contract HyperCoreSpotOraclePropertiesTest is Test {
    address internal constant SPOT_BALANCE = 0x0000000000000000000000000000000000000801;
    address internal constant SPOT_PX = 0x0000000000000000000000000000000000000808;
    address internal constant SPOT_INFO = 0x000000000000000000000000000000000000080b;
    address internal constant CORE_USER_EXISTS = 0x0000000000000000000000000000000000000810;
    address internal constant BORROW_LEND_USER_STATE = 0x0000000000000000000000000000000000000811;
    address internal constant BORROW_LEND_RESERVE_STATE = 0x0000000000000000000000000000000000000812;
    uint64 internal constant NONE = type(uint64).max;

    HyperCoreSpotOracle internal oracle;
    address internal user = makeAddr("user");

    function setUp() public {
        oracle = new HyperCoreSpotOracle();
        vm.mockCall(CORE_USER_EXISTS, abi.encode(user), abi.encode(true));
    }

    function _mockBalance(uint64 token, uint64 total, uint64 hold, uint64 entryNtl) internal {
        vm.mockCall(
            SPOT_BALANCE, abi.encode(user, token), abi.encode(HyperCoreReadLib.SpotBalance(total, hold, entryNtl))
        );
    }

    function _mockPair(uint64 spotIndex, uint64 base, uint64 quote, uint64 px) internal {
        uint64[2] memory tokens = [base, quote];
        vm.mockCall(SPOT_INFO, abi.encode(spotIndex), abi.encode(HyperCoreReadLib.SpotInfo("p", tokens)));
        vm.mockCall(SPOT_PX, abi.encode(spotIndex), abi.encode(px));
    }

    function _mockReserve(uint64 token) internal {
        vm.mockCall(
            BORROW_LEND_RESERVE_STATE,
            abi.encode(token),
            abi.encode(HyperCoreReadLib.BorrowLendReserveState(1, 2, 3, 4, 5, 6, 7, 8))
        );
    }

    function _q(uint64 token, uint64 spotIndex) internal pure returns (IHyperCoreSpotSnapshot.SpotQuery memory) {
        return _q(token, spotIndex, 0);
    }

    function _q(
        uint64 token,
        uint64 spotIndex,
        uint64 quote
    )
        internal
        pure
        returns (IHyperCoreSpotSnapshot.SpotQuery memory)
    {
        return IHyperCoreSpotSnapshot.SpotQuery({ token: token, spotIndex: spotIndex, quoteToken: quote });
    }

    /*//////////////////////////////////////////////////////////////
                        RAW PASS-THROUGH PROPERTIES
    //////////////////////////////////////////////////////////////*/

    /// @dev Every balance field reaches the row untouched, for any uint64 values, hold > total included (HyperCore
    ///      decides what is consistent, the oracle does not).
    function testFuzz_SpotRow_BalanceFieldsVerbatim(uint64 token, uint64 total, uint64 hold, uint64 entryNtl) public {
        _mockBalance(token, total, hold, entryNtl);
        IHyperCoreSpotSnapshot.SpotRow memory r = oracle.getSpotBalance(user, token);
        assertEq(r.token, token);
        assertEq(r.total, total);
        assertEq(r.hold, hold);
        assertEq(r.entryNtl, entryNtl);
        assertEq(r.spotIndex, NONE);
        assertEq(r.spotPx, 0);
        assertEq(r.baseToken, 0);
        assertEq(r.quoteToken, 0);
    }

    /// @dev A priced row carries the pair's price and both pair tokens verbatim, for any values and any quote.
    function testFuzz_SpotRow_PriceAndPairVerbatim(uint64 token, uint64 spotIndex, uint64 quote, uint64 px) public {
        vm.assume(spotIndex != NONE && px != 0);
        _mockBalance(token, 1, 0, 0);
        _mockPair(spotIndex, token, quote, px);
        IHyperCoreSpotSnapshot.SpotSnapshot memory s =
            oracle.getSpotSnapshot(user, _single(_q(token, spotIndex, quote)));
        assertEq(s.rows[0].spotIndex, spotIndex);
        assertEq(s.rows[0].spotPx, px);
        assertEq(s.rows[0].baseToken, token);
        assertEq(s.rows[0].quoteToken, quote);
    }

    /// @dev Any pair whose base differs from the queried token is refused by name, with the actual base reported.
    function testFuzz_PairMismatch_AlwaysReverts(uint64 token, uint64 base, uint64 spotIndex) public {
        vm.assume(base != token && spotIndex != NONE);
        _mockBalance(token, 1, 0, 0);
        _mockPair(spotIndex, base, 0, 1);
        vm.expectRevert(abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_PAIR_MISMATCH.selector, token, spotIndex, base));
        oracle.getSpotSnapshot(user, _single(_q(token, spotIndex)));
    }

    /// @dev Any pair whose quote differs from the expected one is refused by name, with the actual quote reported.
    function testFuzz_QuoteMismatch_AlwaysReverts(
        uint64 token,
        uint64 spotIndex,
        uint64 quote,
        uint64 expected
    )
        public
    {
        vm.assume(quote != expected && spotIndex != NONE);
        _mockBalance(token, 1, 0, 0);
        _mockPair(spotIndex, token, quote, 1);
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_QUOTE_MISMATCH.selector, spotIndex, expected, quote)
        );
        oracle.getSpotSnapshot(user, _single(_q(token, spotIndex, expected)));
    }

    /// @dev A zero price never reaches a row.
    function testFuzz_ZeroPrice_AlwaysReverts(uint64 token, uint64 spotIndex, uint64 quote) public {
        vm.assume(spotIndex != NONE);
        _mockBalance(token, 1, 0, 0);
        _mockPair(spotIndex, token, quote, 0);
        vm.expectRevert(abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_PX_ZERO.selector, spotIndex));
        oracle.getSpotSnapshot(user, _single(_q(token, spotIndex, quote)));
    }

    /// @dev `getSpotBalance(token)` and a one-element unpriced snapshot are the same row.
    function testFuzz_GetSpotBalance_EqualsSingleUnpricedSnapshotRow(uint64 token, uint64 total, uint64 hold) public {
        _mockBalance(token, total, hold, 7);
        IHyperCoreSpotSnapshot.SpotRow memory a = oracle.getSpotBalance(user, token);
        IHyperCoreSpotSnapshot.SpotRow memory b = oracle.getSpotSnapshot(user, _single(_q(token, NONE))).rows[0];
        assertEq(keccak256(abi.encode(a)), keccak256(abi.encode(b)));
    }

    /*//////////////////////////////////////////////////////////////
                         ORDER, DUPLICATES, LENGTH
    //////////////////////////////////////////////////////////////*/

    /// @dev N queries in, N rows out, in order, duplicates included; priced and unpriced interleaved at random.
    function testFuzz_Snapshot_OneRowPerQueryInOrder(uint8 nRaw, uint256 seed) public {
        uint256 n = bound(nRaw, 0, 24);
        IHyperCoreSpotSnapshot.SpotQuery[] memory qs = new IHyperCoreSpotSnapshot.SpotQuery[](n);
        for (uint256 i; i < n; ++i) {
            uint64 token = uint64(uint256(keccak256(abi.encode(seed, i))) % 6); // many duplicates
            bool priced = uint256(keccak256(abi.encode(seed, i, "p"))) % 2 == 0;
            uint64 pair = priced ? token + 1000 : NONE;
            qs[i] = _q(token, pair);
            _mockBalance(token, token * 11 + 1, token, 0);
            if (priced) _mockPair(pair, token, 0, token * 7 + 3);
        }
        IHyperCoreSpotSnapshot.SpotSnapshot memory s = oracle.getSpotSnapshot(user, qs);
        assertEq(s.rows.length, n);
        for (uint256 i; i < n; ++i) {
            assertEq(s.rows[i].token, qs[i].token, "row i is query i");
            assertEq(s.rows[i].spotIndex, qs[i].spotIndex);
            assertEq(s.rows[i].total, qs[i].token * 11 + 1);
            if (qs[i].spotIndex == NONE) {
                assertEq(s.rows[i].spotPx, 0);
            } else {
                assertEq(s.rows[i].spotPx, qs[i].token * 7 + 3);
                assertEq(s.rows[i].baseToken, qs[i].token);
            }
        }
    }

    function testFuzz_LendingSnapshot_OneRowPerTokenInOrder(uint8 nRaw, uint256 seed) public {
        uint256 n = bound(nRaw, 0, 24);
        uint64[] memory tokens = new uint64[](n);
        for (uint256 i; i < n; ++i) {
            uint64 token = uint64(uint256(keccak256(abi.encode(seed, i))) % 5);
            tokens[i] = token;
            _mockReserve(token);
            vm.mockCall(
                BORROW_LEND_USER_STATE,
                abi.encode(user, token),
                abi.encode(
                    HyperCoreReadLib.BorrowLendUserState(
                        HyperCoreReadLib.BasisAndValue(token, token + 1),
                        HyperCoreReadLib.BasisAndValue(token + 2, token + 3)
                    )
                )
            );
        }
        IHyperCoreSpotSnapshot.LendingSnapshot memory s = oracle.getLendingSnapshot(user, tokens);
        assertEq(s.rows.length, n);
        for (uint256 i; i < n; ++i) {
            assertEq(s.rows[i].token, tokens[i]);
            assertTrue(s.rows[i].hasEntry);
            assertEq(s.rows[i].borrowBasis, tokens[i]);
            assertEq(s.rows[i].borrowValue, tokens[i] + 1);
            assertEq(s.rows[i].supplyBasis, tokens[i] + 2);
            assertEq(s.rows[i].supplyValue, tokens[i] + 3);
        }
    }

    function testFuzz_ReserveState_Verbatim(uint64 token, uint64[8] memory f) public {
        vm.mockCall(
            BORROW_LEND_RESERVE_STATE,
            abi.encode(token),
            abi.encode(HyperCoreReadLib.BorrowLendReserveState(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7]))
        );
        IHyperCoreSpotSnapshot.ReserveState memory r = oracle.getReserveState(token);
        assertEq(r.token, token);
        assertEq(r.borrowYearlyRateBps, f[0]);
        assertEq(r.supplyYearlyRateBps, f[1]);
        assertEq(r.balance, f[2]);
        assertEq(r.utilizationBps, f[3]);
        assertEq(r.oraclePx, f[4]);
        assertEq(r.ltvBps, f[5]);
        assertEq(r.totalSupplied, f[6]);
        assertEq(r.totalBorrowed, f[7]);
    }

    /*//////////////////////////////////////////////////////////////
                       ISOLATION BETWEEN READ PATHS
    //////////////////////////////////////////////////////////////*/

    /// @dev An unpriced query never touches the pair precompiles: with both burning gas, the call still succeeds.
    function testFuzz_UnpricedQuery_NeverReadsPairPrecompiles(uint64 token) public {
        vm.etch(SPOT_INFO, type(GasBurnerAll2).runtimeCode);
        vm.etch(SPOT_PX, type(GasBurnerAll2).runtimeCode);
        _mockBalance(token, 5, 0, 0);
        IHyperCoreSpotSnapshot.SpotSnapshot memory s = oracle.getSpotSnapshot(user, _single(_q(token, NONE)));
        assertEq(s.rows[0].total, 5);
    }

    /// @dev Spot snapshot never reads the lending precompiles, and the lending snapshot never reads spot ones: a
    ///      token without a reserve cannot fail a balance read, and vice versa.
    function test_SpotAndLending_DoNotCrossRead() public {
        vm.etch(BORROW_LEND_USER_STATE, type(GasBurnerAll2).runtimeCode);
        vm.etch(BORROW_LEND_RESERVE_STATE, type(GasBurnerAll2).runtimeCode);
        _mockBalance(150, 1, 0, 0);
        _mockPair(107, 150, 0, 1);
        oracle.getSpotSnapshot(user, _single(_q(150, 107)));

        vm.etch(SPOT_BALANCE, type(GasBurnerAll2).runtimeCode);
        vm.etch(SPOT_PX, type(GasBurnerAll2).runtimeCode);
        vm.etch(SPOT_INFO, type(GasBurnerAll2).runtimeCode);
        _mockReserve(0);
        vm.mockCall(
            BORROW_LEND_USER_STATE,
            abi.encode(user, uint64(0)),
            abi.encode(
                HyperCoreReadLib.BorrowLendUserState(
                    HyperCoreReadLib.BasisAndValue(0, 0), HyperCoreReadLib.BasisAndValue(1, 1)
                )
            )
        );
        uint64[] memory tokens = new uint64[](1);
        tokens[0] = 0;
        oracle.getLendingSnapshot(user, tokens);
    }

    /// @dev `getReserveState` is per token, not per account: it never reads `coreUserExists`.
    function test_ReserveState_DoesNotReadAccountPrecompiles() public {
        vm.clearMockedCalls();
        vm.etch(CORE_USER_EXISTS, type(GasBurnerAll2).runtimeCode);
        vm.mockCall(
            BORROW_LEND_RESERVE_STATE,
            abi.encode(uint64(0)),
            abi.encode(HyperCoreReadLib.BorrowLendReserveState(1, 2, 3, 4, 5, 6, 7, 8))
        );
        assertEq(oracle.getReserveState(0).ltvBps, 6);
    }

    /// @dev A no-entry token (reserve answers, 0x811 fails) in a lending request is a `hasEntry == false` row, the
    ///      others are unaffected, and the failed read burned at most one gas cap.
    function testFuzz_LendingSnapshot_NoEntryToken_IsFalseRow_BoundedBurn(uint8 badPos, uint8 nRaw) public {
        uint256 n = bound(nRaw, 1, 12);
        uint256 bad = bound(badPos, 0, n - 1);
        vm.etch(BORROW_LEND_USER_STATE, type(GasBurnerAll2).runtimeCode);
        uint64[] memory tokens = new uint64[](n);
        for (uint256 i; i < n; ++i) {
            tokens[i] = uint64(i);
            _mockReserve(uint64(i));
            if (i == bad) continue;
            vm.mockCall(
                BORROW_LEND_USER_STATE,
                abi.encode(user, uint64(i)),
                abi.encode(
                    HyperCoreReadLib.BorrowLendUserState(
                        HyperCoreReadLib.BasisAndValue(1, 2), HyperCoreReadLib.BasisAndValue(3, 4)
                    )
                )
            );
        }
        uint256 g = gasleft();
        IHyperCoreSpotSnapshot.LendingSnapshot memory s = oracle.getLendingSnapshot(user, tokens);
        uint256 used = g - gasleft();
        for (uint256 i; i < n; ++i) {
            if (i == bad) {
                assertFalse(s.rows[i].hasEntry);
                assertEq(s.rows[i].supplyValue, 0);
            } else {
                assertTrue(s.rows[i].hasEntry);
                assertEq(s.rows[i].supplyValue, 4);
            }
        }
        assertLt(used, 500_000 + 150_000 + n * 30_000, "one cap for the failed read plus bounded overhead");
    }

    /// @dev A token whose reserve read fails (unknown or non-lendable) fails the whole call, wherever it sits and
    ///      whatever 0x811 would have said.
    function testFuzz_LendingSnapshot_NoReserveToken_FailsClosed(uint8 badPos, uint8 nRaw) public {
        uint256 n = bound(nRaw, 1, 12);
        uint256 bad = bound(badPos, 0, n - 1);
        vm.etch(BORROW_LEND_RESERVE_STATE, type(GasBurnerAll2).runtimeCode);
        uint64[] memory tokens = new uint64[](n);
        for (uint256 i; i < n; ++i) {
            tokens[i] = uint64(i);
            if (i != bad) _mockReserve(uint64(i));
            vm.mockCall(
                BORROW_LEND_USER_STATE,
                abi.encode(user, uint64(i)),
                abi.encode(
                    HyperCoreReadLib.BorrowLendUserState(
                        HyperCoreReadLib.BasisAndValue(1, 2), HyperCoreReadLib.BasisAndValue(3, 4)
                    )
                )
            );
        }
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, BORROW_LEND_RESERVE_STATE)
        );
        oracle.getLendingSnapshot(user, tokens);
    }

    /// @dev Wrong chain, all three entry points: fail closed by name on the FIRST read each path makes.
    function test_WrongChain_AllEntryPointsFailClosed() public {
        vm.clearMockedCalls();
        bytes memory noUser =
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, CORE_USER_EXISTS, uint256(0));
        vm.expectRevert(noUser);
        oracle.getSpotSnapshot(user, _single(_q(0, NONE)));
        uint64[] memory tokens = new uint64[](1);
        vm.expectRevert(noUser);
        oracle.getLendingSnapshot(user, tokens);
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, SPOT_BALANCE, uint256(0))
        );
        oracle.getSpotBalance(user, 0);
        vm.expectRevert(
            abi.encodeWithSelector(
                HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, BORROW_LEND_RESERVE_STATE, uint256(0)
            )
        );
        oracle.getReserveState(0);
    }

    /*//////////////////////////////////////////////////////////////
                           SHAPE AND GAS
    //////////////////////////////////////////////////////////////*/

    function test_Abi_FunctionAndErrorSelectors() public pure {
        assertEq(IHyperCoreSpotSnapshot.getSpotBalance.selector, bytes4(keccak256("getSpotBalance(address,uint64)")));
        assertEq(
            IHyperCoreSpotSnapshot.getSpotSnapshot.selector,
            bytes4(keccak256("getSpotSnapshot(address,(uint64,uint64,uint64)[])"))
        );
        assertEq(
            IHyperCoreSpotSnapshot.getLendingSnapshot.selector,
            bytes4(keccak256("getLendingSnapshot(address,uint64[])"))
        );
        assertEq(IHyperCoreSpotSnapshot.getReserveState.selector, bytes4(keccak256("getReserveState(uint64)")));
        assertEq(IHyperCoreSpotSnapshot.getTokenInfo.selector, bytes4(keccak256("getTokenInfo(uint64)")));
        assertEq(HyperCoreSpotOracle.ZERO_ADDRESS.selector, bytes4(keccak256("ZERO_ADDRESS()")));
        assertEq(
            HyperCoreSpotOracle.SPOT_PAIR_MISMATCH.selector,
            bytes4(keccak256("SPOT_PAIR_MISMATCH(uint64,uint64,uint64)"))
        );
        assertEq(
            HyperCoreSpotOracle.SPOT_QUOTE_MISMATCH.selector,
            bytes4(keccak256("SPOT_QUOTE_MISMATCH(uint64,uint64,uint64)"))
        );
        assertEq(HyperCoreSpotOracle.SPOT_PX_ZERO.selector, bytes4(keccak256("SPOT_PX_ZERO(uint64)")));
    }

    function test_NoSpotIndex_IsMaxUint64() public view {
        assertEq(oracle.NO_SPOT_INDEX(), type(uint64).max);
    }

    /// @dev The largest index in the precompile's uint32 domain is a real index, not a sentinel.
    function test_SpotIndex_MaxUint32_IsPriced() public {
        uint64 idx = type(uint32).max;
        _mockBalance(9, 1, 0, 0);
        _mockPair(idx, 9, 0, 77);
        assertEq(oracle.getSpotSnapshot(user, _single(_q(9, idx))).rows[0].spotPx, 77);
    }

    /// @dev A 24-row priced snapshot stays well inside a HyperEVM small block (3M gas) when the precompiles answer
    ///      at their documented cost. Mocked precompiles are cheaper than real ones, so this is a sanity bound on
    ///      the oracle's own overhead, not a live gas figure.
    function test_Gas_TwentyFourPricedRows_OracleOverheadBounded() public {
        uint256 n = 24;
        IHyperCoreSpotSnapshot.SpotQuery[] memory qs = new IHyperCoreSpotSnapshot.SpotQuery[](n);
        for (uint64 i; i < n; ++i) {
            qs[i] = _q(i, 5000 + i);
            _mockBalance(i, 1, 0, 0);
            _mockPair(5000 + i, i, 0, 1);
        }
        uint256 g = gasleft();
        oracle.getSpotSnapshot(user, qs);
        uint256 used = g - gasleft();
        assertLt(used, 1_500_000, "oracle overhead for 24 priced rows");
    }

    function _single(IHyperCoreSpotSnapshot.SpotQuery memory q)
        internal
        pure
        returns (IHyperCoreSpotSnapshot.SpotQuery[] memory qs)
    {
        qs = new IHyperCoreSpotSnapshot.SpotQuery[](1);
        qs[0] = q;
    }
}
