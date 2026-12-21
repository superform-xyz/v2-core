// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { ApproveAndCCIPSendTokenHook } from "../../../../src/hooks/bridges/ccip/ApproveAndCCIPSendTokenHook.sol";
import { Client } from "../../../../src/vendor/bridges/ccip/Client.sol";
import { IRouterClient } from "../../../../src/vendor/bridges/ccip/IRouterClient.sol";
import { ISuperHook, ISuperHookResult, ISuperHookInflowOutflow } from "../../../../src/interfaces/ISuperHook.sol";
import { HookSubTypes } from "../../../../src/libraries/HookSubTypes.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { MockHook } from "../../../mocks/MockHook.sol";
import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { Helpers } from "../../../utils/Helpers.sol";

/// @dev A previous hook from before `getOutToken` existed: it only reports an amount
contract CCIPLegacyPrevHook {
    uint256 internal immutable OUT_AMOUNT;

    constructor(uint256 outAmount) {
        OUT_AMOUNT = outAmount;
    }

    function getOutAmount(address) external view returns (uint256) {
        return OUT_AMOUNT;
    }
}

contract CCIPHooks is Helpers {
    ApproveAndCCIPSendTokenHook public hook;

    address public router;
    address public account;
    address public token;
    address public receiver;

    uint256 public constant AMOUNT = 1000e18;
    uint64 public constant DST_SELECTOR = 15_971_525_489_660_198_786; // Base
    uint256 public constant FEE = 0.0004 ether;
    uint256 public constant MAX_FEE = 0.001 ether;

    function setUp() public {
        router = makeAddr("ccipRouter");
        vm.etch(router, hex"00");
        account = makeAddr("account");
        token = makeAddr("token");
        receiver = makeAddr("receiver");

        hook = new ApproveAndCCIPSendTokenHook(router);
        vm.mockCall(router, abi.encodeWithSelector(IRouterClient.getFee.selector), abi.encode(FEE));
    }

    /*//////////////////////////////////////////////////////////////
                             CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    function test_CCIP_Constructor() public view {
        assertEq(hook.ROUTER(), router);
        assertEq(uint256(hook.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
        assertEq(hook.subtype(), HookSubTypes.BRIDGE);
        assertGt(bytes(hook.name()).length, 0);
        assertGt(bytes(hook.description()).length, 0);
    }

    function test_CCIP_Constructor_RevertIf_ZeroRouter() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new ApproveAndCCIPSendTokenHook(address(0));
    }

    /*//////////////////////////////////////////////////////////////
                                BUILD
    //////////////////////////////////////////////////////////////*/

    function test_CCIP_Build_ExecutionsAndApprovals() public view {
        Execution[] memory executions = hook.build(address(0), account, _data(AMOUNT, MAX_FEE, false));

        // preExecute + 4 hook executions + postExecute
        assertEq(executions.length, 6);
        assertEq(executions[0].target, address(hook));
        assertEq(executions[5].target, address(hook));

        assertEq(executions[1].target, token);
        assertEq(executions[1].value, 0);
        assertEq(executions[1].callData, abi.encodeCall(IERC20.approve, (router, 0)));

        assertEq(executions[2].target, token);
        assertEq(executions[2].value, 0);
        assertEq(executions[2].callData, abi.encodeCall(IERC20.approve, (router, AMOUNT)));

        assertEq(executions[3].target, router);
        assertEq(executions[3].value, FEE, "exactly the quoted fee");

        assertEq(executions[4].target, token);
        assertEq(executions[4].value, 0);
        assertEq(executions[4].callData, abi.encodeCall(IERC20.approve, (router, 0)));
    }

    function test_CCIP_Build_MessageShape() public view {
        Execution[] memory executions = hook.build(address(0), account, _data(AMOUNT, MAX_FEE, false));
        assertEq(
            executions[3].callData, abi.encodeCall(IRouterClient.ccipSend, (DST_SELECTOR, _expectedMessage(AMOUNT)))
        );

        (uint64 selector, Client.EVM2AnyMessage memory m) = this.decodeSend(executions[3].callData);
        assertEq(selector, DST_SELECTOR);
        assertEq(abi.decode(m.receiver, (address)), receiver);
        assertEq(m.data.length, 0, "pure token transfer");
        assertEq(m.tokenAmounts.length, 1);
        assertEq(m.tokenAmounts[0].token, token);
        assertEq(m.tokenAmounts[0].amount, AMOUNT);
        assertEq(m.feeToken, address(0), "native fee");
        assertEq(m.extraArgs, abi.encodePacked(bytes4(0x181dcf10), abi.encode(uint256(0), true)));
    }

    function test_CCIP_Build_QuotesTheSameMessage() public {
        vm.expectCall(router, abi.encodeCall(IRouterClient.getFee, (DST_SELECTOR, _expectedMessage(AMOUNT))));
        hook.build(address(0), account, _data(AMOUNT, MAX_FEE, false));
    }

    function test_CCIP_Build_FeeEqualToMax_Passes() public view {
        Execution[] memory executions = hook.build(address(0), account, _data(AMOUNT, FEE, false));
        assertEq(executions[3].value, FEE);
    }

    function test_CCIP_Build_RevertIf_FeeExceedsMax() public {
        vm.expectRevert(abi.encodeWithSelector(ApproveAndCCIPSendTokenHook.FEE_EXCEEDS_MAX.selector, FEE, FEE - 1));
        hook.build(address(0), account, _data(AMOUNT, FEE - 1, false));
    }

    function test_CCIP_Build_RevertIf_RouterRejectsDestination() public {
        vm.mockCallRevert(
            router,
            abi.encodeWithSelector(IRouterClient.getFee.selector),
            abi.encodeWithSelector(IRouterClient.UnsupportedDestinationChain.selector, DST_SELECTOR)
        );
        vm.expectRevert(abi.encodeWithSelector(IRouterClient.UnsupportedDestinationChain.selector, DST_SELECTOR));
        hook.build(address(0), account, _data(AMOUNT, MAX_FEE, false));
    }

    /*//////////////////////////////////////////////////////////////
                           USE PREV HOOK AMOUNT
    //////////////////////////////////////////////////////////////*/

    function test_CCIP_Build_UsePrevHookAmount() public {
        uint256 prevAmount = 777e18;
        address prevHook = _prevHook(prevAmount);

        vm.expectCall(router, abi.encodeCall(IRouterClient.getFee, (DST_SELECTOR, _expectedMessage(prevAmount))));
        Execution[] memory executions = hook.build(prevHook, account, _data(AMOUNT, MAX_FEE, true));

        assertEq(executions[2].callData, abi.encodeCall(IERC20.approve, (router, prevAmount)));
        assertEq(
            executions[3].callData, abi.encodeCall(IRouterClient.ccipSend, (DST_SELECTOR, _expectedMessage(prevAmount)))
        );
    }

    function test_CCIP_Build_RevertIf_PrevHookAmountZero() public {
        address prevHook = _prevHook(0);
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        hook.build(prevHook, account, _data(AMOUNT, MAX_FEE, true));
    }

    function test_CCIP_Build_UsePrevHookAmount_MatchingOutToken() public {
        uint256 prevAmount = 555e18;
        address prevHook = _prevHook(prevAmount);
        MockHook(prevHook).setOutToken(token);

        Execution[] memory executions = hook.build(prevHook, account, _data(AMOUNT, MAX_FEE, true));
        assertEq(executions[2].callData, abi.encodeCall(IERC20.approve, (router, prevAmount)));
    }

    function test_CCIP_Build_RevertIf_PrevHookOutTokenMismatch() public {
        address prevHook = _prevHook(555e18);
        MockHook(prevHook).setOutToken(makeAddr("otherToken"));

        vm.expectRevert(ApproveAndCCIPSendTokenHook.TOKEN_MISMATCH.selector);
        hook.build(prevHook, account, _data(AMOUNT, MAX_FEE, true));
    }

    /// @dev Older hooks predate `getOutToken`. Chaining after one with usePrevHookAmount = true cannot be checked
    ///      for a token mismatch, so the build reverts (with no reason data) instead of trusting the amount
    function test_CCIP_Build_RevertIf_PrevHookHasNoGetOutToken() public {
        address legacyPrevHook = address(new CCIPLegacyPrevHook(555e18));

        vm.expectRevert(bytes(""));
        hook.build(legacyPrevHook, account, _data(AMOUNT, MAX_FEE, true));

        // The same hook is fine when its amount is not used
        Execution[] memory executions = hook.build(legacyPrevHook, account, _data(AMOUNT, MAX_FEE, false));
        assertEq(executions[2].callData, abi.encodeCall(IERC20.approve, (router, AMOUNT)));
    }

    function test_CCIP_Build_RevertIf_UsePrevHookAmountWithoutPrevHook() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(address(0), account, _data(AMOUNT, MAX_FEE, true));
    }

    /// @dev With usePrevHookAmount = false the previous hook is never read
    function test_CCIP_Build_IgnoresPrevHookWhenNotUsed() public {
        address prevHook = makeAddr("revertingPrevHook");
        vm.etch(prevHook, hex"00");
        vm.mockCallRevert(prevHook, abi.encodeWithSelector(ISuperHookResult.getOutAmount.selector), "PREV_CALLED");
        vm.mockCallRevert(prevHook, abi.encodeWithSelector(ISuperHookResult.getOutToken.selector), "PREV_CALLED");

        Execution[] memory executions = hook.build(prevHook, account, _data(AMOUNT, MAX_FEE, false));
        assertEq(executions[2].callData, abi.encodeCall(IERC20.approve, (router, AMOUNT)));
    }

    /*//////////////////////////////////////////////////////////////
                              VALIDATION
    //////////////////////////////////////////////////////////////*/

    function test_CCIP_Build_RevertIf_DataTooShort() public {
        bytes memory data = _data(AMOUNT, MAX_FEE, false);
        assembly {
            mstore(data, 164)
        }
        vm.expectRevert(ApproveAndCCIPSendTokenHook.DATA_NOT_VALID.selector);
        hook.build(address(0), account, data);
    }

    function test_CCIP_Build_RevertIf_ZeroToken() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(address(0), account, _encode(address(0), AMOUNT, DST_SELECTOR, receiver, MAX_FEE, false));
    }

    function test_CCIP_Build_RevertIf_ZeroReceiver() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(address(0), account, _encode(token, AMOUNT, DST_SELECTOR, address(0), MAX_FEE, false));
    }

    function test_CCIP_Build_RevertIf_ZeroSelector() public {
        vm.expectRevert(ApproveAndCCIPSendTokenHook.CHAIN_SELECTOR_NOT_VALID.selector);
        hook.build(address(0), account, _encode(token, AMOUNT, 0, receiver, MAX_FEE, false));
    }

    function test_CCIP_Build_RevertIf_ZeroAmount() public {
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        hook.build(address(0), account, _data(0, MAX_FEE, false));
    }

    /// @dev Static checks fire before the prev hook is read
    function test_CCIP_Build_FailFast_BeforePrevHookCall() public {
        address prevHook = makeAddr("revertingPrevHook");
        vm.etch(prevHook, hex"00");
        vm.mockCallRevert(prevHook, abi.encodeWithSelector(ISuperHookResult.getOutAmount.selector), "PREV_CALLED");

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(prevHook, account, _encode(token, AMOUNT, DST_SELECTOR, address(0), MAX_FEE, true));

        vm.expectRevert(ApproveAndCCIPSendTokenHook.CHAIN_SELECTOR_NOT_VALID.selector);
        hook.build(prevHook, account, _encode(token, AMOUNT, 0, receiver, MAX_FEE, true));
    }

    /*//////////////////////////////////////////////////////////////
                                INSPECT
    //////////////////////////////////////////////////////////////*/

    function test_CCIP_Inspect() public view {
        bytes memory out = hook.inspect(_data(AMOUNT, MAX_FEE, false));
        assertEq(out.length, 60);
        assertEq(out, abi.encodePacked(token, receiver, address(uint160(DST_SELECTOR))));
    }

    function test_CCIP_Inspect_BindsReceiverAndSelector_NotAmountFeeOrFlag() public {
        bytes memory base = hook.inspect(_data(AMOUNT, MAX_FEE, false));

        assertNotEq(
            keccak256(hook.inspect(_encode(token, AMOUNT, DST_SELECTOR, makeAddr("other"), MAX_FEE, false))),
            keccak256(base)
        );
        assertNotEq(
            keccak256(hook.inspect(_encode(token, AMOUNT, 4_949_039_107_694_359_620, receiver, MAX_FEE, false))),
            keccak256(base)
        );
        assertNotEq(
            keccak256(hook.inspect(_encode(makeAddr("otherToken"), AMOUNT, DST_SELECTOR, receiver, MAX_FEE, false))),
            keccak256(base)
        );
        assertEq(keccak256(hook.inspect(_data(1, 0, true))), keccak256(base));
    }

    /*//////////////////////////////////////////////////////////////
                                SIZING
    //////////////////////////////////////////////////////////////*/

    function test_CCIP_DecodeUsePrevHookAmount() public view {
        assertTrue(hook.decodeUsePrevHookAmount(_data(AMOUNT, MAX_FEE, true)));
        assertFalse(hook.decodeUsePrevHookAmount(_data(AMOUNT, MAX_FEE, false)));
    }

    function test_CCIP_AmountRoles() public view {
        ISuperHookInflowOutflow.AmountMeta[] memory meta = hook.amountRoles("");
        assertEq(meta.length, 1);
        assertEq(uint256(meta[0].dir), uint256(ISuperHookInflowOutflow.Direction.IN));
        assertEq(uint256(meta[0].denom), uint256(ISuperHookInflowOutflow.Denomination.TOKEN));
    }

    function test_CCIP_ReplaceCalldataAmounts_RevertIf_WrongLength() public {
        vm.expectRevert(BaseHook.INVALID_AMOUNTS_LENGTH.selector);
        hook.replaceCalldataAmounts(_data(AMOUNT, MAX_FEE, false), new uint256[](2));
    }

    function testFuzz_CCIP_DecodeReplaceRoundtrip(uint256 newAmount, uint64 selector) public view {
        vm.assume(selector != 0);
        bytes memory data = _encode(token, AMOUNT, selector, receiver, MAX_FEE, false);
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = newAmount;

        bytes memory replaced = hook.replaceCalldataAmounts(data, amounts);
        assertEq(replaced.length, data.length);
        assertEq(hook.decodeAmounts(replaced)[0], newAmount);
        assertEq(hook.decodeAmounts(data)[0], AMOUNT);
        assertEq(keccak256(hook.inspect(replaced)), keccak256(hook.inspect(data)), "amount is not leaf material");
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    function decodeSend(bytes calldata callData) external pure returns (uint64, Client.EVM2AnyMessage memory) {
        return abi.decode(callData[4:], (uint64, Client.EVM2AnyMessage));
    }

    function _prevHook(uint256 outAmount) internal returns (address prevHook) {
        prevHook = address(new MockHook(ISuperHook.HookType.INFLOW, token));
        MockHook(prevHook).setOutAmount(outAmount, address(this));
    }

    function _data(uint256 amount, uint256 maxFee, bool usePrev) internal view returns (bytes memory) {
        return _encode(token, amount, DST_SELECTOR, receiver, maxFee, usePrev);
    }

    function _encode(
        address token_,
        uint256 amount,
        uint64 selector,
        address receiver_,
        uint256 maxFee,
        bool usePrev
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(uint256(0), address(0), token_, amount, selector, receiver_, maxFee, usePrev);
    }

    function _expectedMessage(uint256 amount) internal view returns (Client.EVM2AnyMessage memory) {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({ token: token, amount: amount });
        return Client.EVM2AnyMessage({
            receiver: abi.encode(receiver),
            data: "",
            tokenAmounts: tokenAmounts,
            feeToken: address(0),
            extraArgs: Client._argsToBytes(Client.GenericExtraArgsV2({ gasLimit: 0, allowOutOfOrderExecution: true }))
        });
    }
}
