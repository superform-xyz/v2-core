// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { BaseHyperCoreWriterHook } from "../../../../src/hooks/hypercore/BaseHyperCoreWriterHook.sol";
import { HyperCoreSetUnifiedAccountHook } from "../../../../src/hooks/hypercore/HyperCoreSetUnifiedAccountHook.sol";
import {
    HyperCoreSetPortfolioMarginAccountHook
} from "../../../../src/hooks/hypercore/HyperCoreSetPortfolioMarginAccountHook.sol";
import { HyperCoreSetStandardAccountHook } from "../../../../src/hooks/hypercore/HyperCoreSetStandardAccountHook.sol";
import { HookSubTypes } from "../../../../src/libraries/HookSubTypes.sol";
import { ICoreWriter } from "../../../../src/vendor/hyperliquid/ICoreWriter.sol";
import {
    ISuperHook,
    ISuperHookResult,
    ISuperHookInspector,
    ISuperHookInflowOutflow,
    ISuperHookOutflow,
    ISuperHookContextAware
} from "../../../../src/interfaces/ISuperHook.sol";
import { MockCoreWriter } from "../../../mocks/MockCoreWriter.sol";
import { Helpers } from "../../../utils/Helpers.sol";

/// @notice Property and shape tests for the three `setAbstraction` (action 16) leaves.
/// @dev `HyperCoreHooks.t.sol` holds the byte-exact fixtures. This file holds what should be true for ANY input:
///      the mode is a contract constant, the header is ignored, the user is always the executing account, and the
///      leaves are otherwise indistinguishable from the rest of the family (sizeless, passthrough, inspect = writer).
contract HyperCoreSetAbstractionHooksTest is Helpers {
    address internal constant CORE_WRITER = 0x3333333333333333333333333333333333333333;
    uint24 internal constant ACTION_SET_ABSTRACTION = 16;
    uint8 internal constant MODE_STANDARD = 1;
    uint8 internal constant MODE_UNIFIED = 2;
    uint8 internal constant MODE_PORTFOLIO_MARGIN = 3;

    HyperCoreSetStandardAccountHook internal setStandard;
    HyperCoreSetUnifiedAccountHook internal setUnified;
    HyperCoreSetPortfolioMarginAccountHook internal setPortfolioMargin;

    function setUp() public {
        setStandard = new HyperCoreSetStandardAccountHook(CORE_WRITER);
        setUnified = new HyperCoreSetUnifiedAccountHook(CORE_WRITER);
        setPortfolioMargin = new HyperCoreSetPortfolioMarginAccountHook(CORE_WRITER);
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    function _leaves() internal view returns (BaseHyperCoreWriterHook[3] memory l, uint8[3] memory modes) {
        l = [
            BaseHyperCoreWriterHook(address(setStandard)),
            BaseHyperCoreWriterHook(address(setUnified)),
            BaseHyperCoreWriterHook(address(setPortfolioMargin))
        ];
        modes = [MODE_STANDARD, MODE_UNIFIED, MODE_PORTFOLIO_MARGIN];
    }

    function _header() internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), bytes20(0));
    }

    function _expected(address account, uint8 mode) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes1(0x01), bytes3(ACTION_SET_ABSTRACTION), abi.encode(account, mode));
    }

    /// @dev Strips the `sendRawAction(bytes)` selector and decodes the single bytes argument.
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

    /*//////////////////////////////////////////////////////////////
                         PROPERTIES OVER ANY ACCOUNT
    //////////////////////////////////////////////////////////////*/

    /// @dev For every non-zero account and every leaf: payload is exactly the envelope + abi.encode(account, mode).
    function testFuzz_Payload_IsEnvelopePlusAccountAndConstantMode(address account) public view {
        vm.assume(account != address(0));
        (BaseHyperCoreWriterHook[3] memory l, uint8[3] memory modes) = _leaves();
        for (uint256 i; i < 3; ++i) {
            bytes memory p = _payloadOf(l[i].build(address(0), account, _header()));
            assertEq(p, _expected(account, modes[i]));
            assertEq(p.length, 68);
        }
    }

    /// @dev The 52 header bytes are opaque to the leaf: any content yields the same payload.
    function testFuzz_Header_IsIgnored(bytes32 w0, bytes20 w1, address account) public view {
        vm.assume(account != address(0));
        bytes memory header = abi.encodePacked(w0, w1);
        assertEq(header.length, 52);
        (BaseHyperCoreWriterHook[3] memory l, uint8[3] memory modes) = _leaves();
        for (uint256 i; i < 3; ++i) {
            assertEq(_payloadOf(l[i].build(address(0), account, header)), _expected(account, modes[i]));
        }
    }

    /// @dev `prevHook` plays no role: the leaf never reads it.
    function testFuzz_PrevHook_IsIgnored(address prevHook, address account) public view {
        vm.assume(account != address(0));
        bytes memory a = _payloadOf(setPortfolioMargin.build(prevHook, account, _header()));
        bytes memory b = _payloadOf(setPortfolioMargin.build(address(0), account, _header()));
        assertEq(a, b);
    }

    /// @dev Any data length other than 52 is rejected, by every leaf, before anything else is looked at.
    function testFuzz_DataLength_MustBeExactly52(uint16 len) public {
        vm.assume(len != 52);
        bytes memory data = new bytes(len);
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
            l[i].build(address(0), address(this), data);
        }
    }

    /// @dev Length is checked before the account, so a wrong-length payload with a zero account is a length error.
    function test_Revert_LengthCheckedBeforeAccount() public {
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        setStandard.build(address(0), address(0), new bytes(53));
    }

    function test_Revert_ZeroAccount_AllLeaves() public {
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
            l[i].build(address(0), address(0), _header());
        }
    }

    /// @dev The three leaves agree on everything except byte 67, and the three mode bytes are distinct.
    function testFuzz_ThreeLeaves_DisagreeOnlyOnTheModeByte(address account) public view {
        vm.assume(account != address(0));
        (BaseHyperCoreWriterHook[3] memory l, uint8[3] memory modes) = _leaves();
        bytes[3] memory p;
        for (uint256 i; i < 3; ++i) {
            p[i] = _payloadOf(l[i].build(address(0), account, _header()));
        }
        for (uint256 b; b < 67; ++b) {
            assertEq(p[0][b], p[1][b]);
            assertEq(p[0][b], p[2][b]);
        }
        assertEq(uint8(p[0][67]), modes[0]);
        assertEq(uint8(p[1][67]), modes[1]);
        assertEq(uint8(p[2][67]), modes[2]);
        assertTrue(modes[0] != modes[1] && modes[1] != modes[2] && modes[0] != modes[2]);
    }

    /// @dev The abi word for the mode is zero-padded: bytes 36..66 are all zero, so nothing else rides along.
    function testFuzz_ModeWord_IsCleanlyPadded(address account) public view {
        vm.assume(account != address(0));
        bytes memory p = _payloadOf(setPortfolioMargin.build(address(0), account, _header()));
        for (uint256 b = 36; b < 67; ++b) {
            assertEq(uint8(p[b]), 0, "mode word padding must be zero");
        }
        // and the account word is the account, left-padded
        assertEq(address(uint160(uint256(bytes32(_slice(p, 4, 32))))), account);
    }

    /*//////////////////////////////////////////////////////////////
                    THE BYTES REALLY REACH A CORE WRITER
    //////////////////////////////////////////////////////////////*/

    /// @dev Executing the built calldata against a recording CoreWriter proves the execution is a well-formed
    ///      `sendRawAction(bytes)` call, not only something the test helper can decode.
    function testFuzz_Execution_DeliversPayloadToCoreWriter(address account) public {
        vm.assume(account != address(0));
        MockCoreWriter writer = new MockCoreWriter();
        HyperCoreSetPortfolioMarginAccountHook leaf = new HyperCoreSetPortfolioMarginAccountHook(address(writer));
        Execution[] memory ex = leaf.build(address(0), account, _header());

        (bool ok,) = ex[1].target.call{ value: ex[1].value }(ex[1].callData);
        assertTrue(ok);
        assertEq(writer.count(), 1);
        assertEq(writer.lastData(), _expected(account, MODE_PORTFOLIO_MARGIN));
        assertEq(writer.lastSender(), address(this), "CoreWriter sees whoever executes: the account in production");
    }

    /*//////////////////////////////////////////////////////////////
                           FAMILY INVARIANTS
    //////////////////////////////////////////////////////////////*/

    function test_Constructor_RejectsZeroCoreWriter_AllLeaves() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new HyperCoreSetStandardAccountHook(address(0));
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new HyperCoreSetUnifiedAccountHook(address(0));
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new HyperCoreSetPortfolioMarginAccountHook(address(0));
    }

    function test_Constructor_PinsCoreWriter() public {
        address w1 = address(0x1111);
        address w2 = address(0x2222);
        assertEq(new HyperCoreSetStandardAccountHook(w1).CORE_WRITER(), w1);
        assertEq(new HyperCoreSetPortfolioMarginAccountHook(w2).CORE_WRITER(), w2);
    }

    /// @dev S2 at the ABI level: `replaceCalldataAmounts` does not exist on any of the three leaves.
    function test_ReplaceCalldataAmounts_DoesNotExist() public {
        uint256[] memory amounts = new uint256[](1);
        bytes memory cd = abi.encodeCall(ISuperHookOutflow.replaceCalldataAmounts, (_header(), amounts));
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            (bool ok, bytes memory ret) = address(l[i]).call(cd);
            assertFalse(ok);
            assertEq(ret.length, 0, "no such function, no fallback");
        }
    }

    function test_TypeAndSubtype_AreNonAccountingHyperCore() public view {
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            assertEq(uint8(l[i].hookType()), uint8(ISuperHook.HookType.NONACCOUNTING));
            assertEq(l[i].SUB_TYPE(), HookSubTypes.HYPERCORE);
        }
    }

    function test_NamesAndDescriptions_AreDistinctAndNonEmpty() public view {
        assertEq(setStandard.name(), "HyperCore Set Standard Account");
        assertEq(setUnified.name(), "HyperCore Set Unified Account");
        assertEq(setPortfolioMargin.name(), "HyperCore Set Portfolio Margin Account");
        assertTrue(bytes(setStandard.description()).length > 0);
        assertTrue(bytes(setPortfolioMargin.description()).length > 0);
        assertTrue(keccak256(bytes(setStandard.description())) != keccak256(bytes(setPortfolioMargin.description())));
    }

    /// @dev S2: sizeless and explicitly NOT an outflow hook, for every leaf.
    function test_SupportsInterface_Matrix() public view {
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            IERC165 h = IERC165(address(l[i]));
            assertTrue(h.supportsInterface(type(IERC165).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHook).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHookResult).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHookInspector).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHookInflowOutflow).interfaceId));
            assertFalse(h.supportsInterface(type(ISuperHookOutflow).interfaceId), "no replaceCalldataAmounts");
            assertFalse(h.supportsInterface(type(ISuperHookContextAware).interfaceId), "no usePrevHookAmount");
        }
    }

    function testFuzz_SupportsInterface_UnknownIdIsFalse(bytes4 id) public view {
        vm.assume(id != type(IERC165).interfaceId && id != type(ISuperHook).interfaceId);
        vm.assume(id != type(ISuperHookResult).interfaceId && id != type(ISuperHookInspector).interfaceId);
        vm.assume(id != type(ISuperHookInflowOutflow).interfaceId);
        assertFalse(setPortfolioMargin.supportsInterface(id));
    }

    /// @dev Sizeless for ANY data: the bundler has no amount to resize.
    function testFuzz_Sizeless_ForAnyData(bytes memory data) public view {
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            assertEq(l[i].decodeAmounts(data).length, 0);
            assertEq(l[i].amountRoles(data).length, 0);
        }
    }

    /// @dev `inspect` depends on nothing in the data: always exactly the 20-byte writer address.
    function testFuzz_Inspect_IsWriterOnly(bytes memory data) public view {
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            bytes memory out = ISuperHookInspector(address(l[i])).inspect(data);
            assertEq(out.length, 20);
            assertEq(out, abi.encodePacked(CORE_WRITER));
        }
    }

    /// @dev PASSTHROUGH: whatever the previous hook published is forwarded unchanged, for any amount / token.
    function testFuzz_PipeMode_Passthrough(uint256 amount, address token) public {
        PrevStub prev = new PrevStub(amount, token);
        (BaseHyperCoreWriterHook[3] memory l,) = _leaves();
        for (uint256 i; i < 3; ++i) {
            l[i].preExecute(address(prev), address(this), _header());
            assertEq(l[i].getOutAmount(address(this)), amount);
            assertEq(l[i].getOutToken(address(this)), token);
            l[i].postExecute(address(prev), address(this), _header());
            assertEq(l[i].getOutAmount(address(this)), amount, "postExecute publishes nothing new");
        }
    }

    /// @dev First in a chain: nothing to forward, nothing to invent.
    function test_PipeMode_FirstInChain_PublishesZero() public {
        setStandard.preExecute(address(0), address(this), _header());
        assertEq(setStandard.getOutAmount(address(this)), 0);
        assertEq(setStandard.getOutToken(address(this)), address(0));
    }

    function _slice(bytes memory b, uint256 start, uint256 len) internal pure returns (bytes memory out) {
        out = new bytes(len);
        for (uint256 i; i < len; ++i) {
            out[i] = b[start + i];
        }
    }
}

contract PrevStub {
    uint256 internal immutable AMOUNT;
    address internal immutable TOKEN;

    constructor(uint256 amount_, address token_) {
        AMOUNT = amount_;
        TOKEN = token_;
    }

    function getOutAmount(address) external view returns (uint256) {
        return AMOUNT;
    }

    function getOutToken(address) external view returns (address) {
        return TOKEN;
    }
}
