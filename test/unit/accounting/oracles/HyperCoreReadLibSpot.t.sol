// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import "forge-std/Test.sol";

import { HyperCoreReadLib } from "../../../../src/vendor/hyperliquid/HyperCoreReadLib.sol";
import { HyperCoreReadLibHarness, GasBurner, GasHog } from "./HyperCoreReadLib.t.sol";

/// @notice The spot / lending readers of `HyperCoreReadLib` under the same scrutiny as the perp ones: selector-less
///         calldata in the documented argument order, exact-length rejection both ways, revert data not bubbled,
///         the per-read gas cap and floor, and decode round-trips over fuzzed values.
contract HyperCoreReadLibSpotTest is Test {
    address internal constant SPOT_BALANCE = 0x0000000000000000000000000000000000000801;
    address internal constant SPOT_PX = 0x0000000000000000000000000000000000000808;
    address internal constant SPOT_INFO = 0x000000000000000000000000000000000000080b;
    address internal constant BORROW_LEND_USER_STATE = 0x0000000000000000000000000000000000000811;
    address internal constant BORROW_LEND_RESERVE_STATE = 0x0000000000000000000000000000000000000812;

    HyperCoreReadLibHarness internal lib;
    address internal user = makeAddr("user");

    function setUp() public {
        lib = new HyperCoreReadLibHarness();
    }

    /*//////////////////////////////////////////////////////////////
                                CALLDATA
    //////////////////////////////////////////////////////////////*/

    /// @dev Raw `abi.encode(args)`, no selector, user BEFORE token for the two user-indexed readers.
    function test_Calldata_SelectorlessAndOrdered() public {
        vm.mockCall(SPOT_BALANCE, abi.encode(user, uint64(150)), abi.encode(HyperCoreReadLib.SpotBalance(1, 2, 3)));
        vm.mockCall(SPOT_PX, abi.encode(uint64(107)), abi.encode(uint64(9)));
        uint64[2] memory t = [uint64(150), uint64(0)];
        vm.mockCall(SPOT_INFO, abi.encode(uint64(107)), abi.encode(HyperCoreReadLib.SpotInfo("x", t)));
        vm.mockCall(
            BORROW_LEND_USER_STATE,
            abi.encode(user, uint64(0)),
            abi.encode(
                HyperCoreReadLib.BorrowLendUserState(
                    HyperCoreReadLib.BasisAndValue(1, 1), HyperCoreReadLib.BasisAndValue(2, 2)
                )
            )
        );
        vm.mockCall(
            BORROW_LEND_RESERVE_STATE,
            abi.encode(uint64(0)),
            abi.encode(HyperCoreReadLib.BorrowLendReserveState(1, 2, 3, 4, 5, 6, 7, 8))
        );

        vm.expectCall(SPOT_BALANCE, abi.encode(user, uint64(150)));
        vm.expectCall(SPOT_PX, abi.encode(uint64(107)));
        vm.expectCall(SPOT_INFO, abi.encode(uint64(107)));
        vm.expectCall(BORROW_LEND_USER_STATE, abi.encode(user, uint64(0)));
        vm.expectCall(BORROW_LEND_RESERVE_STATE, abi.encode(uint64(0)));

        lib.spotBalance(user, 150);
        lib.spotPx(107);
        lib.spotInfo(107);
        lib.borrowLendUserState(user, 0);
        lib.borrowLendReserveState(0);
    }

    /*//////////////////////////////////////////////////////////////
                            FAIL CLOSED, BOTH WAYS
    //////////////////////////////////////////////////////////////*/

    /// @dev Trailing bytes on the static tuples (a future appended field) are rejected instead of silently ignored.
    function test_FailClosed_TrailingReturndata_Named() public {
        vm.mockCall(SPOT_BALANCE, abi.encode(user, uint64(0)), new bytes(97));
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, SPOT_BALANCE, 97));
        lib.spotBalance(user, 0);

        vm.mockCall(SPOT_PX, abi.encode(uint64(0)), new bytes(33));
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, SPOT_PX, 33));
        lib.spotPx(0);

        vm.mockCall(BORROW_LEND_RESERVE_STATE, abi.encode(uint64(0)), new bytes(288));
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, BORROW_LEND_RESERVE_STATE, 288)
        );
        lib.borrowLendReserveState(0);
    }

    /// @dev Any wrong length on a static reader is named; fuzzed over the length.
    function testFuzz_FailClosed_AnyWrongLength_SpotBalance(uint16 len) public {
        vm.assume(len != 96);
        vm.mockCall(SPOT_BALANCE, abi.encode(user, uint64(0)), new bytes(len));
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, SPOT_BALANCE, len));
        lib.spotBalance(user, 0);
    }

    function testFuzz_FailClosed_AnyWrongLength_UserState(uint16 len) public {
        vm.assume(len != 128);
        vm.mockCall(BORROW_LEND_USER_STATE, abi.encode(user, uint64(0)), new bytes(len));
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, BORROW_LEND_USER_STATE, len)
        );
        lib.borrowLendUserState(user, 0);
    }

    /// @dev Dynamic reader: below the 160-byte floor is named; at or above it, abi.decode decides.
    function testFuzz_FailClosed_SpotInfo_BelowFloorNamed(uint8 lenSeed) public {
        uint8 len = uint8(bound(lenSeed, 0, 159));
        vm.mockCall(SPOT_INFO, abi.encode(uint64(0)), new bytes(len));
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, SPOT_INFO, len));
        lib.spotInfo(0);
    }

    /// @dev Revert data from the precompile is NOT bubbled for the new readers either.
    function test_FailClosed_RevertDataNotBubbled() public {
        vm.mockCallRevert(SPOT_PX, abi.encode(uint64(0)), abi.encodeWithSignature("Error(string)", "nope"));
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, SPOT_PX));
        lib.spotPx(0);
        vm.mockCallRevert(BORROW_LEND_USER_STATE, abi.encode(user, uint64(0)), hex"deadbeef");
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, BORROW_LEND_USER_STATE)
        );
        lib.borrowLendUserState(user, 0);
    }

    /*//////////////////////////////////////////////////////////////
                               GAS CAP / FLOOR
    //////////////////////////////////////////////////////////////*/

    function test_GasCap_BoundsBurn_SpotBalance() public {
        vm.etch(SPOT_BALANCE, type(GasBurner).runtimeCode);
        uint256 before = gasleft();
        (bool ok, bytes memory ret) = address(lib).call{ gas: 5_000_000 }(abi.encodeCall(lib.spotBalance, (user, 0)));
        uint256 used = before - gasleft();
        assertFalse(ok);
        assertEq(ret, abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_CALL_FAILED.selector, SPOT_BALANCE));
        assertLt(used, 600_000);
        assertGt(used, 400_000);
    }

    function test_GasFloor_InsufficientCallerGas_Named_UserState() public {
        vm.mockCall(
            BORROW_LEND_USER_STATE,
            abi.encode(user, uint64(0)),
            abi.encode(
                HyperCoreReadLib.BorrowLendUserState(
                    HyperCoreReadLib.BasisAndValue(0, 0), HyperCoreReadLib.BasisAndValue(0, 0)
                )
            )
        );
        (bool ok, bytes memory ret) =
            address(lib).call{ gas: 300_000 }(abi.encodeCall(lib.borrowLendUserState, (user, 0)));
        assertFalse(ok);
        assertEq(bytes4(ret), HyperCoreReadLib.INSUFFICIENT_GAS.selector);
    }

    /// @dev A valid read under any budget is either a success or the named floor error, never misreported.
    function testFuzz_GasFloor_ValidSpotPxNeverMisreported(uint32 gasSeed) public {
        uint256 gas = 60_000 + (uint256(gasSeed) % 2_000_000);
        vm.mockCall(SPOT_PX, abi.encode(uint64(3)), abi.encode(uint64(42)));
        (bool ok, bytes memory ret) = address(lib).call{ gas: gas }(abi.encodeCall(lib.spotPx, (3)));
        if (ok) {
            assertEq(abi.decode(ret, (uint64)), 42);
        } else {
            assertEq(bytes4(ret), HyperCoreReadLib.INSUFFICIENT_GAS.selector);
        }
    }

    function test_GasCap_NearCapReadSucceeds_SpotPx() public {
        vm.etch(SPOT_PX, type(GasHog).runtimeCode);
        assertEq(lib.spotPx(1), 123);
    }

    /*//////////////////////////////////////////////////////////////
                         DECODE ROUND TRIPS (FUZZ)
    //////////////////////////////////////////////////////////////*/

    function testFuzz_Decode_SpotBalance(address u, uint64 token, uint64 total, uint64 hold, uint64 entryNtl) public {
        vm.mockCall(SPOT_BALANCE, abi.encode(u, token), abi.encode(HyperCoreReadLib.SpotBalance(total, hold, entryNtl)));
        HyperCoreReadLib.SpotBalance memory b = lib.spotBalance(u, token);
        assertEq(b.total, total);
        assertEq(b.hold, hold);
        assertEq(b.entryNtl, entryNtl);
    }

    function testFuzz_Decode_SpotPx(uint64 idx, uint64 px) public {
        vm.mockCall(SPOT_PX, abi.encode(idx), abi.encode(px));
        assertEq(lib.spotPx(idx), px);
    }

    function testFuzz_Decode_SpotInfo(uint64 idx, uint64 base, uint64 quote, string memory name) public {
        vm.assume(bytes(name).length < 200);
        uint64[2] memory t = [base, quote];
        vm.mockCall(SPOT_INFO, abi.encode(idx), abi.encode(HyperCoreReadLib.SpotInfo(name, t)));
        HyperCoreReadLib.SpotInfo memory info = lib.spotInfo(idx);
        assertEq(info.name, name);
        assertEq(info.tokens[0], base);
        assertEq(info.tokens[1], quote);
    }

    /// @dev Pair names at the 32-byte word boundary decode and pass the floor.
    function test_Decode_SpotInfo_NameWordBoundary() public {
        string memory n32 = "abcdefghijklmnopqrstuvwxyz012345";
        string memory n33 = "abcdefghijklmnopqrstuvwxyz0123456";
        uint64[2] memory t = [uint64(1), uint64(0)];
        bytes memory r32 = abi.encode(HyperCoreReadLib.SpotInfo(n32, t));
        bytes memory r33 = abi.encode(HyperCoreReadLib.SpotInfo(n33, t));
        assertEq(r32.length, 192);
        assertEq(r33.length, 224);
        vm.mockCall(SPOT_INFO, abi.encode(uint64(5)), r32);
        vm.mockCall(SPOT_INFO, abi.encode(uint64(6)), r33);
        assertEq(lib.spotInfo(5).name, n32);
        assertEq(lib.spotInfo(6).name, n33);
    }

    function testFuzz_Decode_BorrowLendUserState(address u, uint64 token, uint64[4] memory v) public {
        vm.mockCall(
            BORROW_LEND_USER_STATE,
            abi.encode(u, token),
            abi.encode(
                HyperCoreReadLib.BorrowLendUserState(
                    HyperCoreReadLib.BasisAndValue(v[0], v[1]), HyperCoreReadLib.BasisAndValue(v[2], v[3])
                )
            )
        );
        HyperCoreReadLib.BorrowLendUserState memory st = lib.borrowLendUserState(u, token);
        assertEq(st.borrow.basis, v[0]);
        assertEq(st.borrow.value, v[1]);
        assertEq(st.supply.basis, v[2]);
        assertEq(st.supply.value, v[3]);
    }

    function testFuzz_Decode_BorrowLendReserveState(uint64 token, uint64[8] memory f) public {
        vm.mockCall(
            BORROW_LEND_RESERVE_STATE,
            abi.encode(token),
            abi.encode(HyperCoreReadLib.BorrowLendReserveState(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7]))
        );
        HyperCoreReadLib.BorrowLendReserveState memory r = lib.borrowLendReserveState(token);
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
                 LIVE WIRE BYTES (chain 999, captured 2026-11-30)
    //////////////////////////////////////////////////////////////*/

    /// @dev `spotInfo(107)`: 192 bytes, struct-wrapped, name "@107", tokens [150, 0]. Pins struct-wrapping and the
    ///      inline `uint64[2]` against a real answer rather than our own encoder.
    function test_Live_SpotInfo107() public {
        bytes memory wire = hex"0000000000000000000000000000000000000000000000000000000000000020"
            hex"0000000000000000000000000000000000000000000000000000000000000060"
            hex"0000000000000000000000000000000000000000000000000000000000000096"
            hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000000000000000000000000000004"
            hex"4031303700000000000000000000000000000000000000000000000000000000";
        assertEq(wire.length, 192);
        vm.mockCall(SPOT_INFO, abi.encode(uint64(107)), wire);
        HyperCoreReadLib.SpotInfo memory info = lib.spotInfo(107);
        assertEq(info.name, "@107");
        assertEq(info.tokens[0], 150, "HYPE is the base");
        assertEq(info.tokens[1], 0, "USDC is the quote");
        uint64[2] memory t = [uint64(150), uint64(0)];
        assertEq(abi.encode(HyperCoreReadLib.SpotInfo("@107", t)), wire, "our encoder reproduces the live bytes");
    }

    /// @dev `spotPx(107)` = 0x03e06a98 = 65_039_000: HYPE szDecimals 2 -> 6 dp -> $65.039.
    function test_Live_SpotPx107() public {
        vm.mockCall(
            SPOT_PX, abi.encode(uint64(107)), hex"0000000000000000000000000000000000000000000000000000000003e06a98"
        );
        assertEq(lib.spotPx(107), 65_039_000);
    }

    /// @dev `borrowLendReserveState(0)` for USDC: borrow 500 bps, supply 262 bps, utilisation 5829 bps, oraclePx 1
    ///      (USDC szDecimals 8 -> 0 dp), ltv 0, and `totalBorrowed / totalSupplied` reproduces the utilisation.
    function test_Live_ReserveState_Usdc() public {
        bytes memory wire = hex"00000000000000000000000000000000000000000000000000000000000001f4"
            hex"0000000000000000000000000000000000000000000000000000000000000106"
            hex"000000000000000000000000000000000000000000000000005d8796f2180b2d"
            hex"00000000000000000000000000000000000000000000000000000000000016c5"
            hex"0000000000000000000000000000000000000000000000000000000000000001"
            hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"00000000000000000000000000000000000000000000000000e040361a344c4b"
            hex"0000000000000000000000000000000000000000000000000082b8a24bcb5a1c";
        vm.mockCall(BORROW_LEND_RESERVE_STATE, abi.encode(uint64(0)), wire);
        HyperCoreReadLib.BorrowLendReserveState memory r = lib.borrowLendReserveState(0);
        assertEq(r.borrowYearlyRateBps, 500);
        assertEq(r.supplyYearlyRateBps, 262);
        assertEq(r.utilizationBps, 5829);
        assertEq(r.oraclePx, 1);
        assertEq(r.ltvBps, 0);
        assertEq(uint256(r.totalBorrowed) * 10_000 / uint256(r.totalSupplied), 5829, "utilisation is consistent");
    }

    /// @dev `borrowLendUserState(<active lender>, 0)`: no borrow, supply basis 19,148,034.37 USDC and value
    ///      19,161,986.54 USDC (8 dp, from the captured words; the API read 19,161,985.26 moments earlier):
    ///      value > basis, i.e. accrued interest is in `value`.
    function test_Live_UserState_ActiveLender() public {
        address lender = 0x6cd5661646289FB6E65EA5C032310fDEd797D0a2;
        bytes memory wire = hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000000000000000000000000000000"
            hex"0000000000000000000000000000000000000000000000000006cd80eaaa6a4f"
            hex"0000000000000000000000000000000000000000000000000006cec5c4141d78";
        vm.mockCall(BORROW_LEND_USER_STATE, abi.encode(lender, uint64(0)), wire);
        HyperCoreReadLib.BorrowLendUserState memory st = lib.borrowLendUserState(lender, 0);
        assertEq(st.borrow.basis, 0);
        assertEq(st.borrow.value, 0);
        assertEq(st.supply.basis / 1e8, 19_148_034, "whole USDC of basis");
        assertEq(st.supply.value / 1e8, 19_161_986, "whole USDC of value");
        assertGt(st.supply.value, st.supply.basis, "interest accrues into value");
    }

    /*//////////////////////////////////////////////////////////////
                        tryBorrowLendUserState (LENIENT)
    //////////////////////////////////////////////////////////////*/

    function test_Try_NoEntry_IsFalseWithZeros() public {
        vm.mockCallRevert(BORROW_LEND_USER_STATE, abi.encode(user, uint64(0)), "");
        (bool has, HyperCoreReadLib.BorrowLendUserState memory st) = lib.tryBorrowLendUserState(user, 0);
        assertFalse(has);
        assertEq(st.supply.value, 0);
        assertEq(st.borrow.value, 0);
    }

    function testFuzz_Try_Entry_IsTrueWithValues(uint64[4] memory v) public {
        vm.mockCall(
            BORROW_LEND_USER_STATE,
            abi.encode(user, uint64(5)),
            abi.encode(
                HyperCoreReadLib.BorrowLendUserState(
                    HyperCoreReadLib.BasisAndValue(v[0], v[1]), HyperCoreReadLib.BasisAndValue(v[2], v[3])
                )
            )
        );
        (bool has, HyperCoreReadLib.BorrowLendUserState memory st) = lib.tryBorrowLendUserState(user, 5);
        assertTrue(has);
        assertEq(st.borrow.basis, v[0]);
        assertEq(st.supply.value, v[3]);
    }

    /// @dev Leniency covers failure only. Wrong chain (empty success) and a wrong length still revert by name.
    function test_Try_WrongChain_StillFailsClosed() public {
        assertEq(BORROW_LEND_USER_STATE.code.length, 0);
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, BORROW_LEND_USER_STATE, 0)
        );
        lib.tryBorrowLendUserState(user, 0);
    }

    function testFuzz_Try_WrongLength_StillFailsClosed(uint16 len) public {
        vm.assume(len != 128);
        vm.mockCall(BORROW_LEND_USER_STATE, abi.encode(user, uint64(0)), new bytes(len));
        vm.expectRevert(
            abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, BORROW_LEND_USER_STATE, len)
        );
        lib.tryBorrowLendUserState(user, 0);
    }

    /// @dev The failure path still costs at most the cap, and the floor still applies.
    function test_Try_FailureBurnIsCapped_AndFloorNamed() public {
        vm.etch(BORROW_LEND_USER_STATE, type(GasBurner).runtimeCode);
        uint256 before = gasleft();
        (bool ok, bytes memory ret) =
            address(lib).call{ gas: 5_000_000 }(abi.encodeCall(lib.tryBorrowLendUserState, (user, 0)));
        uint256 used = before - gasleft();
        assertTrue(ok, "a burning precompile is reported, not thrown");
        (bool has,) = abi.decode(ret, (bool, HyperCoreReadLib.BorrowLendUserState));
        assertFalse(has);
        assertLt(used, 600_000);
        assertGt(used, 400_000);

        (ok, ret) = address(lib).call{ gas: 300_000 }(abi.encodeCall(lib.tryBorrowLendUserState, (user, 0)));
        assertFalse(ok);
        assertEq(bytes4(ret), HyperCoreReadLib.INSUFFICIENT_GAS.selector);
    }

    /*//////////////////////////////////////////////////////////////
                                tokenInfo
    //////////////////////////////////////////////////////////////*/

    address internal constant TOKEN_INFO = 0x000000000000000000000000000000000000080C;

    function test_TokenInfo_MinLength352_AndShapes() public {
        uint64[] memory none = new uint64[](0);
        bytes memory empty = abi.encode(HyperCoreReadLib.TokenInfo("", none, 0, address(0), address(0), 0, 0, 0));
        assertEq(empty.length, 352, "offset + 8 head words + name len + spots len");
        uint64[] memory four = new uint64[](4);
        bytes memory hype = abi.encode(HyperCoreReadLib.TokenInfo("HYPE", four, 0, address(0), address(0), 2, 8, 0));
        assertEq(hype.length, 512, "live HYPE size");

        vm.mockCall(TOKEN_INFO, abi.encode(uint64(150)), hype);
        HyperCoreReadLib.TokenInfo memory t = lib.tokenInfo(150);
        assertEq(t.name, "HYPE");
        assertEq(t.spots.length, 4);
        assertEq(t.evmExtraWeiDecimals, 0, "HYPE has no linked contract");

        vm.mockCall(TOKEN_INFO, abi.encode(uint64(1)), new bytes(351));
        vm.expectRevert(abi.encodeWithSelector(HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, TOKEN_INFO, 351));
        lib.tokenInfo(1);
    }

    /// @dev 160 zero bytes decode as `SpotInfo("", [0, 0])`: a length-valid, value-empty answer is NOT rejected by
    ///      the library. Pinned so it is understood that the oracle's base check is what stands between such an
    ///      answer and a priced USDC row; live, unknown pairs fail instead of answering zeros.
    function test_SpotInfo_AllZeroAtFloor_DecodesAsEmpty() public {
        vm.mockCall(SPOT_INFO, abi.encode(uint64(77)), new bytes(160));
        HyperCoreReadLib.SpotInfo memory info = lib.spotInfo(77);
        assertEq(bytes(info.name).length, 0);
        assertEq(info.tokens[0], 0);
        assertEq(info.tokens[1], 0);
    }

    /// @dev A dirty high word in a uint64 slot (a future wider type) is rejected by abi.decode, not accepted.
    function test_Decode_DirtyUint64Word_Rejected() public {
        bytes memory wire = abi.encode(uint256(type(uint64).max) + 1, uint64(0), uint64(0));
        vm.mockCall(SPOT_BALANCE, abi.encode(user, uint64(0)), wire);
        vm.expectRevert();
        lib.spotBalance(user, 0);
    }
}
