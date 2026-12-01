// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import "forge-std/Test.sol";

import { HyperCoreSpotOracle } from "../../../../src/accounting/oracles/HyperCoreSpotOracle.sol";
import { IHyperCoreSpotSnapshot } from "../../../../src/interfaces/accounting/IHyperCoreSpotSnapshot.sol";
import { HyperCoreReadLib } from "../../../../src/vendor/hyperliquid/HyperCoreReadLib.sol";

/// @dev Stand-in for a failing precompile that burns all forwarded gas on every call.
contract GasBurnerAll {
    fallback() external {
        assembly {
            invalid()
        }
    }
}

/// @notice Unit tests for the HyperCore spot / lending oracle.
/// @dev Precompiles are mocked at their fixed addresses with `vm.mockCall` using the L1Read.sol wire shapes
///      (static tuples, struct-wrapped `spotInfo`, no selector). Fixtures: USDC = token 0 (unpriced);
///      HYPE = token 150, priced through spot pair index 107 (base 150, quote 0), szDecimals 2 so the price
///      carries 6 decimals: 38_125_000 = $38.125; balances are 8-dp token wei.
contract HyperCoreSpotOracleTest is Test {
    // Address literals duplicated on purpose (see the perp oracle test): each suite pins the wire contract
    // independently; `HyperCoreReadLib.t.sol` asserts they equal the library constants.
    address internal constant SPOT_BALANCE = 0x0000000000000000000000000000000000000801;
    address internal constant SPOT_PX = 0x0000000000000000000000000000000000000808;
    address internal constant SPOT_INFO = 0x000000000000000000000000000000000000080b;
    address internal constant CORE_USER_EXISTS = 0x0000000000000000000000000000000000000810;
    address internal constant BORROW_LEND_USER_STATE = 0x0000000000000000000000000000000000000811;
    address internal constant BORROW_LEND_RESERVE_STATE = 0x0000000000000000000000000000000000000812;

    uint64 internal constant USDC = 0;
    uint64 internal constant HYPE = 150;
    uint64 internal constant HYPE_USDC_PAIR = 107;
    uint64 internal constant PURR = 1;
    uint64 internal constant PURR_USDC_PAIR = 0;
    uint64 internal constant HYPE_PX = 38_125_000; // $38.125, 6 dp (8 - szDecimals 2)
    uint64 internal constant NO_SPOT_INDEX = type(uint64).max;

    HyperCoreSpotOracle internal oracle;
    address internal user = makeAddr("user");

    function setUp() public {
        oracle = new HyperCoreSpotOracle();
        vm.mockCall(CORE_USER_EXISTS, abi.encode(user), abi.encode(true));
        _mockBalance(user, USDC, 1500e8, 0, 0);
        _mockBalance(user, HYPE, 100e8, 10e8, 3600e8);
        _mockPair(HYPE_USDC_PAIR, "@107", HYPE, USDC, HYPE_PX);
        _mockPair(PURR_USDC_PAIR, "PURR/USDC", PURR, USDC, 250_000);
        _mockLending(user, USDC, 0, 0, 1000e8, 1001e8);
        _mockLending(user, HYPE, 0, 0, 0, 0);
        _mockReserve(USDC);
        _mockReserve(HYPE);
    }

    /*//////////////////////////////////////////////////////////////
                              MOCK HELPERS
    //////////////////////////////////////////////////////////////*/

    function _mockBalance(address account, uint64 token, uint64 total, uint64 hold, uint64 entryNtl) internal {
        vm.mockCall(
            SPOT_BALANCE, abi.encode(account, token), abi.encode(HyperCoreReadLib.SpotBalance(total, hold, entryNtl))
        );
    }

    function _mockPair(uint64 spotIndex, string memory name, uint64 base, uint64 quote, uint64 px) internal {
        uint64[2] memory tokens = [base, quote];
        vm.mockCall(SPOT_INFO, abi.encode(spotIndex), abi.encode(HyperCoreReadLib.SpotInfo(name, tokens)));
        vm.mockCall(SPOT_PX, abi.encode(spotIndex), abi.encode(px));
    }

    function _mockLending(
        address account,
        uint64 token,
        uint64 borrowBasis,
        uint64 borrowValue,
        uint64 supplyBasis,
        uint64 supplyValue
    )
        internal
    {
        vm.mockCall(
            BORROW_LEND_USER_STATE,
            abi.encode(account, token),
            abi.encode(
                HyperCoreReadLib.BorrowLendUserState(
                    HyperCoreReadLib.BasisAndValue(borrowBasis, borrowValue),
                    HyperCoreReadLib.BasisAndValue(supplyBasis, supplyValue)
                )
            )
        );
    }

    /// @dev A token with a lending reserve; figures are placeholders, only "answers" matters for the probe.
    function _mockReserve(uint64 token) internal {
        vm.mockCall(
            BORROW_LEND_RESERVE_STATE,
            abi.encode(token),
            abi.encode(HyperCoreReadLib.BorrowLendReserveState(1, 2, 3, 4, 5, 6, 7, 8))
        );
    }

    function _q(uint64 token, uint64 spotIndex) internal pure returns (IHyperCoreSpotSnapshot.SpotQuery memory) {
        return _q(token, spotIndex, USDC);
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
                             GET SPOT BALANCE
    //////////////////////////////////////////////////////////////*/

    function test_GetSpotBalance_RawTokenWei_Unpriced() public view {
        IHyperCoreSpotSnapshot.SpotRow memory r = oracle.getSpotBalance(user, HYPE);
        assertEq(r.token, HYPE);
        assertEq(r.spotIndex, NO_SPOT_INDEX, "unpriced row echoes the sentinel");
        assertEq(r.total, 100e8, "token wei, not 6-dp USD");
        assertEq(r.hold, 10e8);
        assertEq(r.entryNtl, 3600e8);
        assertEq(r.spotPx, 0);
        assertEq(r.baseToken, 0);
        assertEq(r.quoteToken, 0);
    }

    function test_GetSpotBalance_NeverHeldToken_ZeroRowNotRevert() public {
        _mockBalance(user, PURR, 0, 0, 0);
        IHyperCoreSpotSnapshot.SpotRow memory r = oracle.getSpotBalance(user, PURR);
        assertEq(r.total, 0);
    }

    function test_GetSpotBalance_RevertsZeroAccount() public {
        vm.expectRevert(HyperCoreSpotOracle.ZERO_ADDRESS.selector);
        oracle.getSpotBalance(address(0), HYPE);
    }

    /*//////////////////////////////////////////////////////////////
                             GET SPOT SNAPSHOT
    //////////////////////////////////////////////////////////////*/

    function test_GetSpotSnapshot_OneRowPerQuery_InOrder_PricedAndUnpriced() public view {
        IHyperCoreSpotSnapshot.SpotQuery[] memory qs = new IHyperCoreSpotSnapshot.SpotQuery[](3);
        qs[0] = _q(HYPE, HYPE_USDC_PAIR);
        qs[1] = _q(USDC, NO_SPOT_INDEX);
        qs[2] = _q(HYPE, HYPE_USDC_PAIR); // duplicate: returned twice, never collapsed

        IHyperCoreSpotSnapshot.SpotSnapshot memory s = oracle.getSpotSnapshot(user, qs);
        assertTrue(s.coreUserExists);
        assertEq(s.rows.length, 3, "one row per input");

        assertEq(s.rows[0].token, HYPE);
        assertEq(s.rows[0].spotIndex, HYPE_USDC_PAIR);
        assertEq(s.rows[0].total, 100e8);
        assertEq(s.rows[0].spotPx, HYPE_PX, "priced row carries the pair price verbatim");
        assertEq(s.rows[0].baseToken, HYPE, "pair base is the queried token");
        assertEq(s.rows[0].quoteToken, USDC, "denomination surfaced to the consumer");

        assertEq(s.rows[1].token, USDC);
        assertEq(s.rows[1].total, 1500e8);
        assertEq(s.rows[1].spotPx, 0, "unpriced");
        assertEq(s.rows[1].quoteToken, 0);

        assertEq(s.rows[2].token, HYPE);
        assertEq(s.rows[2].spotPx, HYPE_PX, "duplicate row is a full row");
    }

    /// @dev The consumer-side conversion the interface documents, checked once against the fixture so the doc
    ///      formula and the raw fields agree: value in quote wei = total * px / 10^(weiDecimals - szDecimals).
    ///      USDC-specific: the short form only holds because the quote (USDC) has 8 wei decimals.
    function test_GetSpotSnapshot_DocumentedConversionYieldsExpectedQuoteWei() public view {
        IHyperCoreSpotSnapshot.SpotRow memory r = oracle.getSpotBalance(user, HYPE);
        uint64 px = oracle.getSpotSnapshot(user, _single(_q(HYPE, HYPE_USDC_PAIR))).rows[0].spotPx;
        // HYPE: weiDecimals 8, szDecimals 2 -> divide by 1e6. 100 HYPE * $38.125 = $3,812.5 = 3_812.5e8 USDC wei.
        uint256 quoteWei = uint256(r.total) * uint256(px) / 1e6;
        assertEq(quoteWei, 381_250_000_000);
    }

    function test_GetSpotSnapshot_EmptyQueries_OnlyAccountFlag() public view {
        IHyperCoreSpotSnapshot.SpotQuery[] memory qs = new IHyperCoreSpotSnapshot.SpotQuery[](0);
        IHyperCoreSpotSnapshot.SpotSnapshot memory s = oracle.getSpotSnapshot(user, qs);
        assertTrue(s.coreUserExists);
        assertEq(s.rows.length, 0);
    }

    function test_GetSpotSnapshot_UnknownAccount_ZeroBalances_PricesStillReturned() public {
        address stranger = makeAddr("stranger");
        vm.mockCall(CORE_USER_EXISTS, abi.encode(stranger), abi.encode(false));
        _mockBalance(stranger, HYPE, 0, 0, 0);
        IHyperCoreSpotSnapshot.SpotSnapshot memory s =
            oracle.getSpotSnapshot(stranger, _single(_q(HYPE, HYPE_USDC_PAIR)));
        assertFalse(s.coreUserExists);
        assertEq(s.rows[0].total, 0);
        assertEq(s.rows[0].spotPx, HYPE_PX, "market data does not depend on the account");
    }

    /// @dev Pricing HYPE through the PURR/USDC pair, or USDC through the HYPE/USDC pair (inverted), must fail
    ///      by name rather than return another asset's price.
    function test_GetSpotSnapshot_RevertsOnPairBaseMismatch() public {
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_PAIR_MISMATCH.selector, HYPE, PURR_USDC_PAIR, PURR)
        );
        oracle.getSpotSnapshot(user, _single(_q(HYPE, PURR_USDC_PAIR)));

        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_PAIR_MISMATCH.selector, USDC, HYPE_USDC_PAIR, HYPE)
        );
        oracle.getSpotSnapshot(user, _single(_q(USDC, HYPE_USDC_PAIR)));
    }

    /// @dev The mismatch is detected from `spotInfo` BEFORE `spotPx` is read: no price read is paid for a bad pair.
    function test_GetSpotSnapshot_MismatchDoesNotReadPrice() public {
        // expectCall with count 0, as in the perp oracle tests; an etch would be shadowed by setUp's mocks.
        vm.expectCall(SPOT_PX, abi.encode(PURR_USDC_PAIR), 0);
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_PAIR_MISMATCH.selector, HYPE, PURR_USDC_PAIR, PURR)
        );
        oracle.getSpotSnapshot(user, _single(_q(HYPE, PURR_USDC_PAIR)));
    }

    function test_GetSpotSnapshot_RevertsOnQuoteMismatch() public {
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_QUOTE_MISMATCH.selector, HYPE_USDC_PAIR, uint64(5), USDC)
        );
        oracle.getSpotSnapshot(user, _single(_q(HYPE, HYPE_USDC_PAIR, 5)));
    }

    function test_GetSpotSnapshot_RevertsOnZeroPrice() public {
        vm.mockCall(SPOT_PX, abi.encode(HYPE_USDC_PAIR), abi.encode(uint64(0)));
        vm.expectRevert(abi.encodeWithSelector(HyperCoreSpotOracle.SPOT_PX_ZERO.selector, HYPE_USDC_PAIR));
        oracle.getSpotSnapshot(user, _single(_q(HYPE, HYPE_USDC_PAIR)));
    }

    function test_GetSpotSnapshot_RevertsZeroAccount() public {
        vm.expectRevert(HyperCoreSpotOracle.ZERO_ADDRESS.selector);
        oracle.getSpotSnapshot(address(0), _single(_q(HYPE, NO_SPOT_INDEX)));
    }

    /// @dev An unknown pair index fails the precompile and the WHOLE call, no partial snapshot.
    function test_GetSpotSnapshot_InvalidPairIndex_FailsWholeCall() public {
        vm.etch(SPOT_INFO, address(new GasBurnerAll()).code);
        vm.clearMockedCalls();
        vm.mockCall(CORE_USER_EXISTS, abi.encode(user), abi.encode(true));
        _mockBalance(user, USDC, 1, 0, 0);
        _mockBalance(user, HYPE, 1, 0, 0);
        IHyperCoreSpotSnapshot.SpotQuery[] memory qs = new IHyperCoreSpotSnapshot.SpotQuery[](2);
        qs[0] = _q(USDC, NO_SPOT_INDEX);
        qs[1] = _q(HYPE, 999_999);
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, SPOT_INFO));
        oracle.getSpotSnapshot(user, qs);
    }

    /// @dev Wrong chain: the precompile addresses are code-less, every read answers empty, the oracle fails closed.
    function test_GetSpotSnapshot_WrongChain_FailsClosed() public {
        vm.clearMockedCalls();
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, CORE_USER_EXISTS, uint256(0))
        );
        oracle.getSpotSnapshot(user, _single(_q(HYPE, NO_SPOT_INDEX)));
    }

    /*//////////////////////////////////////////////////////////////
                            GET LENDING SNAPSHOT
    //////////////////////////////////////////////////////////////*/

    function test_GetLendingSnapshot_OneRowPerToken_BasisAndValue() public view {
        uint64[] memory tokens = new uint64[](2);
        tokens[0] = USDC;
        tokens[1] = HYPE;
        IHyperCoreSpotSnapshot.LendingSnapshot memory s = oracle.getLendingSnapshot(user, tokens);
        assertTrue(s.coreUserExists);
        assertEq(s.rows.length, 2);
        assertEq(s.rows[0].token, USDC);
        assertTrue(s.rows[0].hasEntry);
        assertTrue(s.rows[1].hasEntry, "an answering precompile is an entry even when the figures are zero");
        assertEq(s.rows[0].supplyBasis, 1000e8, "auto-supplied principal");
        assertEq(s.rows[0].supplyValue, 1001e8, "with accrued interest");
        assertEq(s.rows[0].borrowBasis, 0);
        assertEq(s.rows[0].borrowValue, 0);
        assertEq(s.rows[1].token, HYPE);
        assertEq(s.rows[1].supplyValue, 0);
    }

    function test_GetLendingSnapshot_BorrowSide_SignalsPortfolioMarginDebt() public {
        _mockLending(user, USDC, 2000e8, 2003e8, 0, 0);
        uint64[] memory tokens = new uint64[](1);
        tokens[0] = USDC;
        IHyperCoreSpotSnapshot.LendingSnapshot memory s = oracle.getLendingSnapshot(user, tokens);
        assertEq(s.rows[0].borrowBasis, 2000e8);
        assertEq(s.rows[0].borrowValue, 2003e8, "value includes interest owed");
    }

    /// @dev Live behaviour: 0x811 fails for an (account, token) with no lending entry. On a token whose reserve
    ///      answers, that row is reported, not thrown: `hasEntry == false`, zeros, other rows unaffected.
    function test_GetLendingSnapshot_ValidReserveNoEntry_IsAFalseRowNotARevert() public {
        vm.mockCallRevert(BORROW_LEND_USER_STATE, abi.encode(user, HYPE), "");
        uint64[] memory tokens = new uint64[](3);
        tokens[0] = USDC;
        tokens[1] = HYPE;
        tokens[2] = USDC;
        IHyperCoreSpotSnapshot.LendingSnapshot memory s = oracle.getLendingSnapshot(user, tokens);
        assertEq(s.rows.length, 3);
        assertTrue(s.rows[0].hasEntry);
        assertFalse(s.rows[1].hasEntry, "no entry");
        assertEq(s.rows[1].borrowBasis, 0);
        assertEq(s.rows[1].borrowValue, 0);
        assertEq(s.rows[1].supplyBasis, 0);
        assertEq(s.rows[1].supplyValue, 0);
        assertTrue(s.rows[2].hasEntry, "rows after a false row are still read");
        assertEq(s.rows[2].supplyValue, 1001e8);
    }

    /// @dev An unknown token index: the reserve probe fails, so the whole call fails closed instead of a false row.
    function test_GetLendingSnapshot_UnknownToken_FailsClosed() public {
        vm.etch(BORROW_LEND_RESERVE_STATE, address(new GasBurnerAll()).code);
        vm.clearMockedCalls();
        vm.mockCall(CORE_USER_EXISTS, abi.encode(user), abi.encode(true));
        _mockLending(user, 9999, 0, 0, 0, 0); // even an answering 0x811 does not rescue an unknown token
        uint64[] memory tokens = new uint64[](1);
        tokens[0] = 9999;
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, BORROW_LEND_RESERVE_STATE)
        );
        oracle.getLendingSnapshot(user, tokens);
    }

    /// @dev A real token without a reserve (live: PURR) reverts; it is not "no debt".
    function test_GetLendingSnapshot_NonReserveToken_Reverts() public {
        vm.mockCallRevert(BORROW_LEND_RESERVE_STATE, abi.encode(PURR), "");
        vm.mockCallRevert(BORROW_LEND_USER_STATE, abi.encode(user, PURR), "");
        uint64[] memory tokens = new uint64[](2);
        tokens[0] = USDC;
        tokens[1] = PURR;
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, BORROW_LEND_RESERVE_STATE)
        );
        oracle.getLendingSnapshot(user, tokens);
    }

    /// @dev The reserve probe runs before the lenient read: a non-reserve token never reaches 0x811.
    function test_GetLendingSnapshot_ReserveProbePrecedesUserRead() public {
        vm.mockCallRevert(BORROW_LEND_RESERVE_STATE, abi.encode(PURR), "");
        vm.expectCall(BORROW_LEND_USER_STATE, abi.encode(user, PURR), 0);
        uint64[] memory tokens = new uint64[](1);
        tokens[0] = PURR;
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, BORROW_LEND_RESERVE_STATE)
        );
        oracle.getLendingSnapshot(user, tokens);
    }

    /// @dev A fresh account with no lending entries anywhere: every row false, call succeeds.
    function test_GetLendingSnapshot_FreshAccount_AllFalse() public {
        address fresh = makeAddr("fresh");
        vm.mockCall(CORE_USER_EXISTS, abi.encode(fresh), abi.encode(true));
        vm.mockCallRevert(BORROW_LEND_USER_STATE, abi.encode(fresh, USDC), "");
        vm.mockCallRevert(BORROW_LEND_USER_STATE, abi.encode(fresh, HYPE), "");
        uint64[] memory tokens = new uint64[](2);
        tokens[0] = USDC;
        tokens[1] = HYPE;
        IHyperCoreSpotSnapshot.LendingSnapshot memory s = oracle.getLendingSnapshot(fresh, tokens);
        assertFalse(s.rows[0].hasEntry);
        assertFalse(s.rows[1].hasEntry);
    }

    /// @dev Leniency is for the precompile FAILING, not for it answering badly: a wrong-length answer still fails
    ///      closed by name.
    function test_GetLendingSnapshot_WrongLengthStillFailsClosed() public {
        vm.mockCall(BORROW_LEND_USER_STATE, abi.encode(user, HYPE), new bytes(96));
        uint64[] memory tokens = new uint64[](1);
        tokens[0] = HYPE;
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, BORROW_LEND_USER_STATE, 96)
        );
        oracle.getLendingSnapshot(user, tokens);
    }

    function test_GetLendingSnapshot_EmptyTokens_OnlyAccountFlag() public view {
        uint64[] memory tokens = new uint64[](0);
        IHyperCoreSpotSnapshot.LendingSnapshot memory s = oracle.getLendingSnapshot(user, tokens);
        assertTrue(s.coreUserExists);
        assertEq(s.rows.length, 0);
    }

    /// @dev The per-read gas floor surfaces by name through the oracle entry point, not only through the library.
    function test_InsufficientGas_SurfacesByNameThroughOracle() public {
        (bool ok, bytes memory ret) =
            address(oracle).call{ gas: 200_000 }(abi.encodeCall(oracle.getSpotBalance, (user, HYPE)));
        assertFalse(ok);
        assertEq(bytes4(ret), HyperCoreReadLib.INSUFFICIENT_GAS.selector);
    }

    /*//////////////////////////////////////////////////////////////
                              GET TOKEN INFO
    //////////////////////////////////////////////////////////////*/

    address internal constant TOKEN_INFO = 0x000000000000000000000000000000000000080C;

    function _tokenInfoWire(
        string memory name,
        uint64[] memory spots,
        address evmContract,
        uint8 sz,
        uint8 wei_,
        int8 extra
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encode(HyperCoreReadLib.TokenInfo(name, spots, 42, address(0xDE1), evmContract, sz, wei_, extra));
    }

    /// @dev USDC-shaped (live 2026-11-30): 384 bytes, EMPTY base-side spots although USDC quotes most pairs, and the
    ///      linked contract is the DEPOSIT GATEWAY 0x6B9E…0A24 (`IHyperCoreDepositGateway`), not the USDC ERC-20.
    function test_GetTokenInfo_UsdcShape_EmptySpots() public {
        uint64[] memory none = new uint64[](0);
        bytes memory wire = _tokenInfoWire("USDC", none, 0x6B9E773128f453f5c2C60935Ee2DE2CBc5390A24, 8, 8, -2);
        assertEq(wire.length, 384, "live USDC tokenInfo is 384 bytes");
        vm.mockCall(TOKEN_INFO, abi.encode(USDC), wire);
        IHyperCoreSpotSnapshot.TokenInfoView memory t = oracle.getTokenInfo(USDC);
        assertEq(t.token, USDC);
        assertEq(t.name, "USDC");
        assertEq(t.spots.length, 0);
        assertEq(t.deployerTradingFeeShare, 42, "all eight precompile fields pass through");
        assertEq(t.deployer, address(0xDE1));
        assertEq(t.szDecimals, 8);
        assertEq(t.weiDecimals, 8);
        assertEq(t.evmExtraWeiDecimals, -2);
        assertEq(t.evmContract, 0x6B9E773128f453f5c2C60935Ee2DE2CBc5390A24, "linked contract is the gateway");
        assertTrue(t.evmContract != 0xb88339CB7199b77E23DB6E890353E22632Ba630f, "and not the USDC ERC-20");
    }

    /// @dev HYPE-shaped (live 2026-11-30): 512 bytes, 4 base-side pairs, szDecimals 2 / weiDecimals 8, NO linked
    ///      contract and therefore evmExtraWeiDecimals 0 (native HYPE's 18 EVM decimals are not in this field).
    function test_GetTokenInfo_HypeShape_FourSpots() public {
        uint64[] memory spots = new uint64[](4);
        spots[0] = 107;
        spots[1] = 207;
        spots[2] = 232;
        spots[3] = 255;
        bytes memory wire = _tokenInfoWire("HYPE", spots, address(0), 2, 8, 0);
        assertEq(wire.length, 512, "live HYPE tokenInfo is 512 bytes");
        vm.mockCall(TOKEN_INFO, abi.encode(HYPE), wire);
        IHyperCoreSpotSnapshot.TokenInfoView memory t = oracle.getTokenInfo(HYPE);
        assertEq(t.spots.length, 4);
        assertEq(t.spots[0], HYPE_USDC_PAIR);
        assertEq(t.szDecimals, 2);
        assertEq(t.weiDecimals, 8);
        assertEq(t.evmExtraWeiDecimals, 0, "nothing linked");
        assertEq(t.evmContract, address(0));
        assertEq(t.deployerTradingFeeShare, 42, "fixture helper value passes through");
        assertEq(uint256(t.weiDecimals) - uint256(t.szDecimals), 6, "documented HYPE conversion exponent");
    }

    function test_GetTokenInfo_UnknownToken_FailsClosed() public {
        vm.etch(TOKEN_INFO, address(new GasBurnerAll()).code);
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, TOKEN_INFO));
        oracle.getTokenInfo(999_999);
    }

    function test_GetLendingSnapshot_RevertsZeroAccount() public {
        uint64[] memory tokens = new uint64[](0);
        vm.expectRevert(HyperCoreSpotOracle.ZERO_ADDRESS.selector);
        oracle.getLendingSnapshot(address(0), tokens);
    }

    /*//////////////////////////////////////////////////////////////
                             GET RESERVE STATE
    //////////////////////////////////////////////////////////////*/

    function test_GetReserveState_Verbatim() public {
        vm.mockCall(
            BORROW_LEND_RESERVE_STATE,
            abi.encode(USDC),
            abi.encode(HyperCoreReadLib.BorrowLendReserveState(500, 300, 1e14, 6000, 1e8, 0, 9e14, 5e14))
        );
        IHyperCoreSpotSnapshot.ReserveState memory r = oracle.getReserveState(USDC);
        assertEq(r.token, USDC);
        assertEq(r.borrowYearlyRateBps, 500);
        assertEq(r.supplyYearlyRateBps, 300);
        assertEq(r.balance, 1e14);
        assertEq(r.utilizationBps, 6000);
        assertEq(r.oraclePx, 1e8);
        assertEq(r.ltvBps, 0);
        assertEq(r.totalSupplied, 9e14);
        assertEq(r.totalBorrowed, 5e14);
    }

    function test_GetReserveState_UnknownToken_FailsClosed() public {
        vm.etch(BORROW_LEND_RESERVE_STATE, address(new GasBurnerAll()).code);
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, BORROW_LEND_RESERVE_STATE)
        );
        oracle.getReserveState(123_456);
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    function _single(IHyperCoreSpotSnapshot.SpotQuery memory q)
        internal
        pure
        returns (IHyperCoreSpotSnapshot.SpotQuery[] memory qs)
    {
        qs = new IHyperCoreSpotSnapshot.SpotQuery[](1);
        qs[0] = q;
    }
}
