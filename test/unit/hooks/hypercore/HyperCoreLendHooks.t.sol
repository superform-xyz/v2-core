// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { BaseHyperCoreWriterHook } from "../../../../src/hooks/hypercore/BaseHyperCoreWriterHook.sol";
import { HyperCoreLendSupplyHook } from "../../../../src/hooks/hypercore/HyperCoreLendSupplyHook.sol";
import { HyperCoreLendWithdrawHook } from "../../../../src/hooks/hypercore/HyperCoreLendWithdrawHook.sol";
import { HyperCoreSendAssetHook } from "../../../../src/hooks/hypercore/HyperCoreSendAssetHook.sol";
import { TransferERC20Hook } from "../../../../src/hooks/tokens/erc20/TransferERC20Hook.sol";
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

/// @notice Property and shape tests for the two action 15 "Borrow lend operation" leaves.
/// @dev `HyperCoreHooks.t.sol` holds the byte-exact fixtures. Here: any token, any amount, any length, the
///      asymmetric zero rule, and the TRANSFORM pipe mode exercised with a real downstream consumer.
contract HyperCoreLendHooksTest is Helpers {
    address internal constant CORE_WRITER = 0x3333333333333333333333333333333333333333;
    uint24 internal constant ACTION = 15;
    uint8 internal constant OP_SUPPLY = 0;
    uint8 internal constant OP_WITHDRAW = 1;

    HyperCoreLendSupplyHook internal supply;
    HyperCoreLendWithdrawHook internal withdraw;

    function setUp() public {
        supply = new HyperCoreLendSupplyHook(CORE_WRITER);
        withdraw = new HyperCoreLendWithdrawHook(CORE_WRITER);
    }

    function _header() internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), bytes20(0));
    }

    function _data(uint64 token, uint64 amountWei) internal pure returns (bytes memory) {
        return abi.encodePacked(_header(), token, amountWei);
    }

    function _expected(uint8 op, uint64 token, uint64 amountWei) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes1(0x01), bytes3(ACTION), abi.encode(op, token, amountWei));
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

    /*//////////////////////////////////////////////////////////////
                            ENCODING PROPERTIES
    //////////////////////////////////////////////////////////////*/

    function testFuzz_Supply_EncodesAnyTokenAndNonZeroAmount(uint64 token, uint64 amountWei) public view {
        vm.assume(amountWei != 0);
        bytes memory p = _payloadOf(supply.build(address(0), address(this), _data(token, amountWei)));
        assertEq(p, _expected(OP_SUPPLY, token, amountWei));
        assertEq(p.length, 100);
    }

    function testFuzz_Withdraw_EncodesAnyTokenAndAnyAmountIncludingZero(uint64 token, uint64 amountWei) public view {
        bytes memory p = _payloadOf(withdraw.build(address(0), address(this), _data(token, amountWei)));
        assertEq(p, _expected(OP_WITHDRAW, token, amountWei));
        assertEq(p.length, 100);
    }

    /// @dev The asymmetric zero rule, over every token: Supply refuses, Withdraw accepts.
    function testFuzz_ZeroAmount_SupplyRefusesWithdrawAccepts(uint64 token) public {
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        supply.build(address(0), address(this), _data(token, 0));

        bytes memory p = _payloadOf(withdraw.build(address(0), address(this), _data(token, 0)));
        assertEq(p, _expected(OP_WITHDRAW, token, 0));
    }

    /// @dev Token index 0 is USDC and must be accepted by both leaves; the top of the range must too.
    function test_TokenBoundaries_Accepted() public view {
        _payloadOf(supply.build(address(0), address(this), _data(0, 1)));
        _payloadOf(supply.build(address(0), address(this), _data(type(uint64).max, 1)));
        _payloadOf(withdraw.build(address(0), address(this), _data(0, 0)));
        _payloadOf(withdraw.build(address(0), address(this), _data(type(uint64).max, type(uint64).max)));
    }

    /// @dev The header is opaque, the executing account is not part of this action, prevHook is unused.
    function testFuzz_HeaderAccountAndPrevHook_AreIgnored(
        bytes32 w0,
        bytes20 w1,
        address account,
        address prevHook,
        uint64 token,
        uint64 amountWei
    )
        public
        view
    {
        vm.assume(amountWei != 0);
        bytes memory data = abi.encodePacked(w0, w1, token, amountWei);
        assertEq(_payloadOf(supply.build(prevHook, account, data)), _expected(OP_SUPPLY, token, amountWei));
        assertEq(_payloadOf(withdraw.build(prevHook, account, data)), _expected(OP_WITHDRAW, token, amountWei));
    }

    function testFuzz_DataLength_MustBeExactly68(uint16 len) public {
        vm.assume(len != 68);
        bytes memory data = new bytes(len);
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        supply.build(address(0), address(this), data);
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        withdraw.build(address(0), address(this), data);
    }

    /// @dev Length is checked before the amount: a 67-byte Supply payload with a zero amount is a length error.
    function test_Revert_LengthCheckedBeforeAmount() public {
        vm.expectRevert(BaseHyperCoreWriterHook.DATA_NOT_VALID.selector);
        supply.build(address(0), address(this), abi.encodePacked(_header(), uint64(0), bytes7(0)));
    }

    /// @dev Same data through both leaves: only the op word differs, and the op is the last byte of word 0.
    function testFuzz_TwoLeaves_DifferOnlyInOpWord(uint64 token, uint64 amountWei) public view {
        vm.assume(amountWei != 0);
        bytes memory a = _payloadOf(supply.build(address(0), address(this), _data(token, amountWei)));
        bytes memory b = _payloadOf(withdraw.build(address(0), address(this), _data(token, amountWei)));
        for (uint256 i; i < 100; ++i) {
            if (i == 35) continue;
            assertEq(a[i], b[i]);
        }
        assertEq(uint8(a[35]), OP_SUPPLY);
        assertEq(uint8(b[35]), OP_WITHDRAW);
        for (uint256 i = 4; i < 35; ++i) {
            assertEq(uint8(a[i]), 0, "op word padding");
        }
    }

    /// @dev The token and amount land in words 1 and 2, right-aligned, matching abi.encode of uint64.
    function testFuzz_TokenAndAmount_LandInWords1And2(uint64 token, uint64 amountWei) public view {
        bytes memory p = _payloadOf(withdraw.build(address(0), address(this), _data(token, amountWei)));
        assertEq(uint256(bytes32(_slice(p, 36, 32))), uint256(token));
        assertEq(uint256(bytes32(_slice(p, 68, 32))), uint256(amountWei));
    }

    /*//////////////////////////////////////////////////////////////
                         THE BYTES REACH A WRITER
    //////////////////////////////////////////////////////////////*/

    function testFuzz_Execution_DeliversPayloadToCoreWriter(uint64 token, uint64 amountWei) public {
        MockCoreWriter writer = new MockCoreWriter();
        HyperCoreLendWithdrawHook leaf = new HyperCoreLendWithdrawHook(address(writer));
        Execution[] memory ex = leaf.build(address(0), address(this), _data(token, amountWei));
        (bool ok,) = ex[1].target.call(ex[1].callData);
        assertTrue(ok);
        assertEq(writer.lastData(), _expected(OP_WITHDRAW, token, amountWei));
        assertEq(writer.count(), 1);
    }

    /*//////////////////////////////////////////////////////////////
                               PIPE MODE
    //////////////////////////////////////////////////////////////*/

    /// @dev TRANSFORM: nothing upstream is forwarded and nothing is published, whatever the previous hook says.
    function testFuzz_PipeMode_Transform_PublishesNothing(uint256 amount, address token) public {
        vm.assume(amount != 0 && token != address(0)); // a zero upstream would make the assertions vacuous
        PrevStub prev = new PrevStub(amount, token);
        bytes memory data = _data(0, 1);

        supply.preExecute(address(prev), address(this), data);
        assertEq(supply.getOutAmount(address(this)), 0);
        assertEq(supply.getOutToken(address(this)), address(0));
        supply.postExecute(address(prev), address(this), data);
        assertEq(supply.getOutAmount(address(this)), 0);

        withdraw.preExecute(address(prev), address(this), data);
        assertEq(withdraw.getOutAmount(address(this)), 0);
        assertEq(withdraw.getOutToken(address(this)), address(0));
        withdraw.postExecute(address(prev), address(this), data);
        assertEq(withdraw.getOutAmount(address(this)), 0);
    }

    /// @dev End to end with a REAL downstream consumer: `TransferERC20Hook(usePrevHookAmount = true)` after a lend
    ///      leaf reads 0 and refuses, exactly as it does after `HyperCoreSendAssetHook`.
    function test_PipeMode_Chain_DownstreamRefusesAfterLendLeaves() public {
        PrevStub hook1 = new PrevStub(1234, address(0xCAFE));
        TransferERC20Hook consumer = new TransferERC20Hook();
        bytes memory consumerData =
            abi.encodePacked(_header(), bytes20(address(0xCAFE)), bytes20(address(0xDE57)), uint256(777), true);

        supply.preExecute(address(hook1), address(this), _data(0, 1));
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        consumer.build(address(supply), address(this), consumerData);

        withdraw.preExecute(address(hook1), address(this), _data(0, 0));
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        consumer.build(address(withdraw), address(this), consumerData);

        // control: the existing value-moving leaf behaves identically
        HyperCoreSendAssetHook sendAsset = new HyperCoreSendAssetHook(CORE_WRITER);
        sendAsset.preExecute(
            address(hook1), address(this), abi.encodePacked(_header(), bytes20(address(0xDE57)), uint64(0), uint64(1))
        );
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        consumer.build(address(sendAsset), address(this), consumerData);
    }

    /*//////////////////////////////////////////////////////////////
                           FAMILY INVARIANTS
    //////////////////////////////////////////////////////////////*/

    function test_Constructor_RejectsZeroCoreWriter() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new HyperCoreLendSupplyHook(address(0));
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new HyperCoreLendWithdrawHook(address(0));
    }

    function test_TypeAndSubtype() public view {
        assertEq(uint8(supply.hookType()), uint8(ISuperHook.HookType.NONACCOUNTING));
        assertEq(uint8(withdraw.hookType()), uint8(ISuperHook.HookType.NONACCOUNTING));
        assertEq(supply.SUB_TYPE(), HookSubTypes.HYPERCORE);
        assertEq(withdraw.SUB_TYPE(), HookSubTypes.HYPERCORE);
    }

    function test_Names() public view {
        assertEq(supply.name(), "HyperCore Lend Supply");
        assertEq(withdraw.name(), "HyperCore Lend Withdraw");
        assertTrue(keccak256(bytes(supply.description())) != keccak256(bytes(withdraw.description())));
    }

    function test_SupportsInterface_Matrix() public view {
        address[2] memory hs = [address(supply), address(withdraw)];
        for (uint256 i; i < 2; ++i) {
            IERC165 h = IERC165(hs[i]);
            assertTrue(h.supportsInterface(type(IERC165).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHook).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHookResult).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHookInspector).interfaceId));
            assertTrue(h.supportsInterface(type(ISuperHookInflowOutflow).interfaceId));
            assertFalse(h.supportsInterface(type(ISuperHookOutflow).interfaceId), "no replaceCalldataAmounts");
            assertFalse(h.supportsInterface(type(ISuperHookContextAware).interfaceId), "no usePrevHookAmount");
        }
    }

    /// @dev Sizeless even though the data carries a uint64 amount: the bundler must never resize a HyperCore-unit
    ///      figure. True for any data.
    function testFuzz_Sizeless_ForAnyData(bytes memory data) public view {
        assertEq(supply.decodeAmounts(data).length, 0);
        assertEq(withdraw.decodeAmounts(data).length, 0);
        assertEq(supply.amountRoles(data).length, 0);
        assertEq(withdraw.amountRoles(data).length, 0);
    }

    /// @dev `inspect` pins the token next to the writer, widened to an address so the off-chain root
    ///      generator can emit the leaf. 40 bytes, two address-sized words.
    function testFuzz_Inspect_IsWriterPlusTokenAsAddress(uint64 token, uint64 amountWei) public view {
        bytes memory data = abi.encodePacked(bytes32(0), bytes20(0), token, amountWei);
        bytes memory expected = abi.encodePacked(CORE_WRITER, address(uint160(token)));
        assertEq(supply.inspect(data), expected);
        assertEq(withdraw.inspect(data), expected);
        assertEq(supply.inspect(data).length, 40, "leaf must be address-sized words only");
    }

    function test_Inspect_ShortDataReverts() public {
        bytes memory short = abi.encodePacked(bytes32(0), bytes20(0));
        vm.expectRevert();
        supply.inspect(short);
        vm.expectRevert();
        withdraw.inspect(short);
    }

    /// @dev S2 at the ABI level: the resize entry point does not exist on either leaf. A low-level call to
    ///      `replaceCalldataAmounts` hits no function and reverts with empty data (no fallback either).
    function test_ReplaceCalldataAmounts_DoesNotExist() public {
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 1;
        bytes memory cd = abi.encodeCall(ISuperHookOutflow.replaceCalldataAmounts, (_data(0, 1), amounts));
        (bool ok, bytes memory ret) = address(supply).call(cd);
        assertFalse(ok);
        assertEq(ret.length, 0, "no such function, no fallback");
        (ok, ret) = address(withdraw).call(cd);
        assertFalse(ok);
        assertEq(ret.length, 0);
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
