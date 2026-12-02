// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { AcrossSendFundsAndExecuteOnDstHook } from
    "../../../../src/hooks/bridges/across/AcrossSendFundsAndExecuteOnDstHook.sol";
import { ApproveAndAcrossSendFundsAndExecuteOnDstHook } from
    "../../../../src/hooks/bridges/across/ApproveAndAcrossSendFundsAndExecuteOnDstHook.sol";
import { DeBridgeSendOrderAndExecuteOnDstHook } from
    "../../../../src/hooks/bridges/debridge/DeBridgeSendOrderAndExecuteOnDstHook.sol";
import { DeBridgeCancelOrderHook } from "../../../../src/hooks/bridges/debridge/DeBridgeCancelOrderHook.sol";
import { ISuperValidator } from "../../../../src/interfaces/ISuperValidator.sol";
import { ISuperHook, ISuperHookResult } from "../../../../src/interfaces/ISuperHook.sol";
import { IAcrossSpokePoolV3 } from "../../../../src/vendor/bridges/across/IAcrossSpokePoolV3.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { MockHook } from "../../../mocks/MockHook.sol";
import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { Helpers } from "../../../utils/Helpers.sol";
import { DlnExternalCallLib } from "../../../../lib/pigeon/src/debridge/libraries/DlnExternalCallLib.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

contract MockSignatureStorage {
    function retrieveSignatureData(address) external view returns (bytes memory) {
        uint48 validUntil = uint48(block.timestamp + 3600);
        bytes32 merkleRoot = keccak256("test_merkle_root");
        bytes32[] memory proofSrc = new bytes32[](1);
        proofSrc[0] = keccak256("src1");

        ISuperValidator.DstProof[] memory proofDst = new ISuperValidator.DstProof[](0);
        /**
         * bytes32[] memory proofs = new bytes32[](1);
         *     proofs[0] = keccak256("dst1");
         *     proofDst[0] = ISuperValidator.DstProof({proof: proofs, dstChainId: uint64(block.chainid)});
         */
        bytes memory signature = hex"abcdef";
        return abi.encode(new uint64[](0), validUntil, 0, merkleRoot, proofSrc, proofDst, signature);
    }
}

contract MockDebridgeCancelOrderHook is DeBridgeCancelOrderHook {
    constructor(address dlnDestination_) DeBridgeCancelOrderHook(dlnDestination_) { }

    // Expose internal methods for testing
    function exposed_preExecute(address from, address to, bytes calldata data) external {
        _preExecute(from, to, data);
    }

    function exposed_postExecute(address from, address to, bytes calldata data) external {
        _postExecute(from, to, data);
    }
}

contract BridgeHooks is Helpers {
    AcrossSendFundsAndExecuteOnDstHook public acrossV3hook;
    ApproveAndAcrossSendFundsAndExecuteOnDstHook public approveAndAcrossV3hook;
    DeBridgeSendOrderAndExecuteOnDstHook public deBridgehook;
    DeBridgeCancelOrderHook public cancelOrderHook;
    address public mockSpokePool;
    address public mockAccount;
    address public mockPrevHook;
    address public mockRecipient;
    address public mockInputToken;
    address public mockOutputToken;
    address public mockExclusiveRelayer;
    uint256 public mockValue;
    uint256 public mockInputAmount;
    uint256 public mockOutputAmount;
    uint256 public mockDestinationChainId;
    uint32 public mockFillDeadlineOffset;
    uint32 public mockExclusivityPeriod;
    bytes public mockMessage;
    MockSignatureStorage public mockSignatureStorage;

    function setUp() public {
        mockSpokePool = makeAddr("spokePool");
        mockAccount = makeAddr("account");
        mockRecipient = makeAddr("recipient");
        mockInputToken = makeAddr("inputToken");
        mockOutputToken = makeAddr("outputToken");
        mockExclusiveRelayer = makeAddr("exclusiveRelayer");

        mockValue = 0.1 ether;
        mockInputAmount = 1000;
        mockOutputAmount = 950;
        mockDestinationChainId = 10;
        mockFillDeadlineOffset = 3600;
        mockExclusivityPeriod = 1800;
        mockSignatureStorage = new MockSignatureStorage();
        acrossV3hook = new AcrossSendFundsAndExecuteOnDstHook(mockSpokePool, address(mockSignatureStorage));
        approveAndAcrossV3hook = new ApproveAndAcrossSendFundsAndExecuteOnDstHook(mockSpokePool, address(mockSignatureStorage));
        deBridgehook = new DeBridgeSendOrderAndExecuteOnDstHook(address(this), address(mockSignatureStorage));
        cancelOrderHook = new DeBridgeCancelOrderHook(address(this)); // Initialize with this contract as dlnSource

        address[] memory dstTokens = new address[](1);
        dstTokens[0] = address(mockOutputToken);
        uint256[] memory intentAmounts = new uint256[](1);
        intentAmounts[0] = 1;
        mockMessage = abi.encode(bytes("0x123"), bytes("0x123"), address(this), dstTokens, intentAmounts, mockMessage);
    }

    function test_AcrossV3_Constructor() public view {
        assertEq(address(acrossV3hook.SPOKE_POOL_V3()), mockSpokePool);
        assertEq(uint256(acrossV3hook.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
    }

    function test_AcrossV3_Constructor_RevertIf_ZeroAddress() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new AcrossSendFundsAndExecuteOnDstHook(address(0), address(this));
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new AcrossSendFundsAndExecuteOnDstHook(address(this), address(0));
    }

    function test_AcrossV3_Build() public {
        bytes memory data = _encodeAcrossData(false);

        Execution[] memory executions = acrossV3hook.build(address(0), mockAccount, data);

        assertEq(executions.length, 3);
        assertEq(executions[1].target, mockSpokePool);
        assertEq(executions[1].value, mockValue);

        bytes memory sigData = mockSignatureStorage.retrieveSignatureData(address(0));

        address[] memory dstTokens = new address[](1);
        dstTokens[0] = address(mockOutputToken);
        uint256[] memory intentAmounts = new uint256[](1);
        intentAmounts[0] = 1;
        mockMessage = abi.encode(bytes("0x123"), bytes("0x123"), address(this), dstTokens, intentAmounts, sigData);

        bytes memory expectedCallData = abi.encodeCall(
            IAcrossSpokePoolV3.depositV3Now,
            (
                mockAccount,
                mockRecipient,
                mockInputToken,
                mockOutputToken,
                mockInputAmount,
                mockOutputAmount,
                mockDestinationChainId,
                mockExclusiveRelayer,
                mockFillDeadlineOffset,
                mockExclusivityPeriod,
                mockMessage
            )
        );

        assertEq(executions[1].callData, expectedCallData);
    }

    function test_AcrossV3_Inspector() public view {
        bytes memory data = _encodeAcrossData(false);
        bytes memory argsEncoded = acrossV3hook.inspect(data);
        // recipient | inputToken | outputToken (3 * 20 = 60 bytes); exclusiveRelayer is NOT leaf-pinned
        assertEq(argsEncoded.length, 60);
        assertEq(argsEncoded, abi.encodePacked(mockRecipient, mockInputToken, mockOutputToken));
    }

    /// @notice SUP-22033: two payloads that differ only in exclusiveRelayer (offset 240) must map to the
    ///         same leaf, for both V1 hooks, so managers never have to enumerate Across relayers in a root.
    function test_AcrossV3_Inspector_IgnoresExclusiveRelayer() public {
        bytes memory withRelayer = _encodeAcrossData(false); // mockExclusiveRelayer is non-zero in setUp
        mockExclusiveRelayer = address(0);
        bytes memory withoutRelayer = _encodeAcrossData(false);
        assertTrue(keccak256(withRelayer) != keccak256(withoutRelayer), "encodings must differ at offset 240");

        assertEq(acrossV3hook.inspect(withRelayer), acrossV3hook.inspect(withoutRelayer));
        assertEq(approveAndAcrossV3hook.inspect(withRelayer), approveAndAcrossV3hook.inspect(withoutRelayer));

        // Leaf shape used by v2-periphery (Bank / SuperVaultAggregator): keccak256(abi.encode(hook, inspect(data)))
        assertEq(
            keccak256(abi.encode(address(acrossV3hook), acrossV3hook.inspect(withRelayer))),
            keccak256(abi.encode(address(acrossV3hook), acrossV3hook.inspect(withoutRelayer)))
        );
    }

    function test_AcrossV3_Build_RevertIf_AmountNotValid() public {
        mockInputAmount = 0;
        bytes memory data = _encodeAcrossData(false);

        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        acrossV3hook.build(address(0), mockAccount, data);
    }

    function test_AcrossV3_Build_RevertIf_RecipientNotValid() public {
        mockRecipient = address(0);
        bytes memory data = _encodeAcrossData(false);

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        acrossV3hook.build(address(0), mockAccount, data);
    }

    function test_AcrossV3_Build_WithPrevHookAmountABC() public {
        uint256 prevHookAmount = 2000;
        vm.mockCall(
            mockSpokePool,
            abi.encodeWithSelector(IAcrossSpokePoolV3.wrappedNativeToken.selector),
            abi.encode(mockInputToken)
        );

        mockPrevHook = address(new MockHook(ISuperHook.HookType.INFLOW, mockInputToken));
        MockHook(mockPrevHook).setOutAmount(prevHookAmount, address(this));
        assertEq(MockHook(mockPrevHook).getOutAmount(address(this)), prevHookAmount);

        vm.mockCall(
            mockPrevHook, abi.encodeWithSelector(ISuperHookResult.getOutAmount.selector), abi.encode(prevHookAmount)
        );

        bytes memory data = _encodeAcrossData(true);

        Execution[] memory executions = acrossV3hook.build(mockPrevHook, mockAccount, data);

        assertEq(executions.length, 3);

        address[] memory dstTokens = new address[](1);
        dstTokens[0] = address(mockOutputToken);
        uint256[] memory intentAmounts = new uint256[](1);
        intentAmounts[0] = 1;
        bytes memory sigData = mockSignatureStorage.retrieveSignatureData(address(0));
        mockMessage = abi.encode(bytes("0x123"), bytes("0x123"), address(this), dstTokens, intentAmounts, sigData);

        uint256 finalOutputAmount = Math.mulDiv(mockOutputAmount, prevHookAmount, mockInputAmount);
        bytes memory expectedCallData = abi.encodeCall(
            IAcrossSpokePoolV3.depositV3Now,
            (
                mockAccount,
                mockRecipient,
                mockInputToken,
                mockOutputToken,
                prevHookAmount,
                finalOutputAmount,
                mockDestinationChainId,
                mockExclusiveRelayer,
                mockFillDeadlineOffset,
                mockExclusivityPeriod,
                mockMessage
            )
        );

        assertEq(executions[1].callData, expectedCallData);
    }

    function test_AcrossV3_Build_WithPrevHookAmount_AndRevertIfAmountZero() public {
        uint256 prevHookAmount = 0;

        vm.mockCall(
            mockSpokePool, abi.encodeWithSelector(IAcrossSpokePoolV3.wrappedNativeToken.selector), abi.encode(0)
        );

        mockPrevHook = address(new MockHook(ISuperHook.HookType.INFLOW, mockInputToken));
        MockHook(mockPrevHook).setOutAmount(prevHookAmount, address(this));

        bytes memory data = _encodeAcrossData(true);

        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        acrossV3hook.build(mockPrevHook, mockAccount, data);
    }

    function test_AcrossV3_Build_NoLengthCheck() public {
        // Create data shorter than required 217 bytes
        bytes memory malformedData = abi.encodePacked(
            uint256(1 ether), // value (32 bytes)
            address(0x1), // recipient (20 bytes)
            address(0x2), // inputToken (20 bytes)
            address(0x3), // outputToken (20 bytes)
            uint256(1000), // inputAmount (32 bytes)
            uint256(900), // outputAmount (32 bytes)
            uint256(1) // destinationChainId (32 bytes)
        );
        // Missing remaining required fields - total length = 188 bytes

        // This should revert due to out of bounds read, but it doesn't
        // The build function will try to read past the end of the bytes array
        vm.expectRevert(); // Any revert would prove length is checked
        acrossV3hook.build(address(0), mockAccount, malformedData);
    }

    function test_AcrossV3_Build_WithPrevHookAmount_AndRevertIfAmountZero_WithWrappedNative() public {
        uint256 prevHookAmount = 0;

        vm.mockCall(
            mockSpokePool,
            abi.encodeWithSelector(IAcrossSpokePoolV3.wrappedNativeToken.selector),
            abi.encode(mockInputToken)
        );

        mockPrevHook = address(new MockHook(ISuperHook.HookType.INFLOW, mockInputToken));
        MockHook(mockPrevHook).setOutAmount(prevHookAmount, address(this));

        bytes memory data = _encodeAcrossData(true);

        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        acrossV3hook.build(mockPrevHook, mockAccount, data);
    }

    function test_AcrossV3_Build_RevertIf_ZeroAmount() public {
        mockInputAmount = 0;
        bytes memory data = _encodeAcrossData(false);

        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        acrossV3hook.build(address(0), mockAccount, data);
    }

    function test_AcrossV3_Build_RevertIf_ZeroRecipient() public {
        mockRecipient = address(0);
        bytes memory data = _encodeAcrossData(false);

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        acrossV3hook.build(address(0), mockAccount, data);
    }

    function test_AcrossV3_PreExecute() public {
        acrossV3hook.preExecute(address(0), address(this), "");
    }

    function test_AcrossV3_PostExecute() public {
        acrossV3hook.postExecute(address(0), address(this), "");
    }

    function test_AcrossV3_DecodePrevHookAmount() public view {
        bytes memory data = _encodeAcrossData(false);
        assertFalse(acrossV3hook.decodeUsePrevHookAmount(data));

        data = _encodeAcrossData(true);
        assertTrue(acrossV3hook.decodeUsePrevHookAmount(data));
    }

    function test_DeBridge_Constructor() public view {
        assertEq(address(deBridgehook.DLN_SOURCE()), address(this));
        assertEq(uint256(deBridgehook.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
    }

    function test_DeBridge_Constructor_RevertIf_ZeroAddress() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new DeBridgeSendOrderAndExecuteOnDstHook(address(0), address(this));
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new DeBridgeSendOrderAndExecuteOnDstHook(address(this), address(0));
    }

    function test_DeBridge_Inspector() public view {
        bytes memory data = _encodeDebridgeData(false, 100, 100, address(mockInputToken));
        bytes memory argsEncoded = deBridgehook.inspect(data);
        assertGt(argsEncoded.length, 0);
    }

    function test_Debrigdge_Build() public view {
        bytes memory data = _encodeDebridgeData(false, 100, 100, address(mockInputToken));
        Execution[] memory executions = deBridgehook.build(address(0), mockAccount, data);
        assertEq(executions.length, 3);
    }

    function test_Debrigdge_Build_UsePrevAmount() public {
        mockPrevHook = address(new MockHook(ISuperHook.HookType.INFLOW, mockInputToken));
        MockHook(mockPrevHook).setOutAmount(100, address(this));

        bytes memory data = _encodeDebridgeData(true, 100, 100, address(mockInputToken));
        Execution[] memory executions = deBridgehook.build(mockPrevHook, mockAccount, data);
        assertEq(executions.length, 3);
    }

    function test_Debrigdge_Build_UsePrevAmount_ETH() public {
        mockPrevHook = address(new MockHook(ISuperHook.HookType.INFLOW, mockInputToken));
        MockHook(mockPrevHook).setOutAmount(100, address(this));

        bytes memory data = _encodeDebridgeData(true, 100, 100, address(0));
        Execution[] memory executions = deBridgehook.build(mockPrevHook, mockAccount, data);
        assertEq(executions.length, 3);
    }

    function test_Debridge_RevertAmountZero() public {
        bytes memory data = _encodeDebridgeData(false, 0, 0, address(mockInputToken));

        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        deBridgehook.build(address(0), mockAccount, data);
    }

    function test_Debrigdge_Build_UsePrevAmount_ETH_Underflow() public {
        mockPrevHook = address(new MockHook(ISuperHook.HookType.INFLOW, mockInputToken));
        MockHook(mockPrevHook).setOutAmount(100, address(this));

        bytes memory data = _encodeDebridgeData(true, 100, 0, address(0));
        vm.expectRevert(DeBridgeSendOrderAndExecuteOnDstHook.AMOUNT_UNDERFLOW.selector);
        deBridgehook.build(mockPrevHook, mockAccount, data);
    }

    function test_subtype() public view {
        assertNotEq(BaseHook(address(deBridgehook)).subtype(), bytes32(0));
    }

    function test_Debridge_PreExecute() public {
        deBridgehook.preExecute(address(0), address(this), "");
    }

    function test_Debridge_PostExecute() public {
        deBridgehook.postExecute(address(0), address(this), "");
    }

    function test_Debridge_DecodePrevHookAmount() public view {
        bytes memory data = _encodeDebridgeData(true, 100, 0, address(0));
        assertTrue(deBridgehook.decodeUsePrevHookAmount(data));

        data = _encodeDebridgeData(false, 100, 0, address(0));
        assertFalse(deBridgehook.decodeUsePrevHookAmount(data));
    }

    function test_DeBridge_DecodeAmounts() public view {
        bytes memory data = _encodeDebridgeData(false, 100, 0, address(mockInputToken));
        assertEq(deBridgehook.decodeAmounts(data)[0], 100);
    }

    function test_DeBridge_ReplaceCalldataAmounts() public view {
        bytes memory data = _encodeDebridgeData(false, 100, 0, address(mockInputToken));
        uint256 newAmount = 200;
        bytes memory result = deBridgehook.replaceCalldataAmounts(data, _singleAmount(newAmount));
        assertEq(result.length, data.length);
        assertEq(deBridgehook.decodeAmounts(result)[0], newAmount);
    }

    function testFuzz_DeBridge_ReplaceCalldataAmounts(uint256 fuzzAmount) public view {
        vm.assume(fuzzAmount > 0);
        bytes memory data = _encodeDebridgeData(false, 100, 0, address(mockInputToken));
        bytes memory result = deBridgehook.replaceCalldataAmounts(data, _singleAmount(fuzzAmount));
        assertEq(deBridgehook.decodeAmounts(result)[0], fuzzAmount);
    }

    function test_DeBridge_ReplaceCalldataAmounts_ThenBuild() public view {
        bytes memory data = _encodeDebridgeData(false, 100, 0, address(mockInputToken));
        uint256 newAmount = 500;
        bytes memory replaced = deBridgehook.replaceCalldataAmounts(data, _singleAmount(newAmount));
        Execution[] memory executions = deBridgehook.build(address(0), mockAccount, replaced);
        assertEq(executions.length, 3);
        assertEq(deBridgehook.decodeAmounts(replaced)[0], newAmount);
    }

    // DeBridge Cancel Order Hook Tests
    function test_CancelOrderHook_Constructor() public view {
        assertEq(address(cancelOrderHook.DLN_DESTINATION()), address(this));
        assertEq(uint256(cancelOrderHook.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
    }

    function test_CancelOrderHook_Constructor_RevertIf_ZeroAddress() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new DeBridgeCancelOrderHook(address(0));
    }

    function test_CancelOrderHook_Build() public view {
        // Create order data for cancellation
        bytes memory data = _encodeCancelOrderData();

        // Test the build function
        Execution[] memory executions = cancelOrderHook.build(address(0), mockAccount, data);

        // Verify the execution
        assertEq(executions.length, 3);
        assertEq(executions[1].target, address(this)); // Should be the dlnSource address
        assertEq(executions[1].value, 0.1 ether); // Using mockValue

        // Skip checking the exact selector since it's complex to extract in Solidity
        // Just verify the callData is not empty and the target is correct
        assertTrue(executions[1].callData.length > 0, "CallData should not be empty");
    }

    function test_CancelOrderHook_Inspector() public view {
        bytes memory data = _encodeCancelOrderData();
        bytes memory argsEncoded = cancelOrderHook.inspect(data);
        assertGt(argsEncoded.length, 0);
    }

    function test_PreAndPostExecute_CancelOrderHook() public {
        // does nothing; affects coverage only
        cancelOrderHook.preExecute(address(0), address(this), "");
        cancelOrderHook.postExecute(address(0), address(this), "");
    }

    function test_InternalExecuteMethods_CancelOrderHook() public {
        address mockDlnDestination = address(0x123);
        MockDebridgeCancelOrderHook mockHook = new MockDebridgeCancelOrderHook(mockDlnDestination);

        // Direct calls to internal methods via the exposed functions
        mockHook.exposed_preExecute(address(0), address(this), "");
        mockHook.exposed_postExecute(address(0), address(this), "");
    }

    /*//////////////////////////////////////////////////////////////
                    DECODE/REPLACE AMOUNT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_AcrossV3_DecodeAmounts() public view {
        bytes memory data = _encodeAcrossData(false);
        assertEq(acrossV3hook.decodeAmounts(data)[0], mockInputAmount);
    }

    function test_AcrossV3_ReplaceCalldataAmounts() public view {
        bytes memory data = _encodeAcrossData(false);
        uint256 newAmount = 2e18;
        bytes memory result = acrossV3hook.replaceCalldataAmounts(data, _singleAmount(newAmount));
        assertEq(result.length, data.length);
        assertEq(acrossV3hook.decodeAmounts(result)[0], newAmount);
    }

    function testFuzz_AcrossV3_ReplaceCalldataAmounts(uint256 fuzzAmount) public view {
        vm.assume(fuzzAmount > 0);
        bytes memory data = _encodeAcrossData(false);
        bytes memory result = acrossV3hook.replaceCalldataAmounts(data, _singleAmount(fuzzAmount));
        assertEq(acrossV3hook.decodeAmounts(result)[0], fuzzAmount);
    }

    function test_ApproveAndAcrossV3_DecodeAmounts() public view {
        bytes memory data = _encodeAcrossData(false);
        assertEq(approveAndAcrossV3hook.decodeAmounts(data)[0], mockInputAmount);
    }

    function test_ApproveAndAcrossV3_ReplaceCalldataAmounts() public view {
        bytes memory data = _encodeAcrossData(false);
        uint256 newAmount = 2e18;
        bytes memory result = approveAndAcrossV3hook.replaceCalldataAmounts(data, _singleAmount(newAmount));
        assertEq(result.length, data.length);
        assertEq(approveAndAcrossV3hook.decodeAmounts(result)[0], newAmount);
    }

    function testFuzz_ApproveAndAcrossV3_ReplaceCalldataAmounts(uint256 fuzzAmount) public view {
        vm.assume(fuzzAmount > 0);
        bytes memory data = _encodeAcrossData(false);
        bytes memory result = approveAndAcrossV3hook.replaceCalldataAmounts(data, _singleAmount(fuzzAmount));
        assertEq(approveAndAcrossV3hook.decodeAmounts(result)[0], fuzzAmount);
    }

    /*//////////////////////////////////////////////////////////////
                                 PRIVATE METHODS
    //////////////////////////////////////////////////////////////*/
    function _encodeAcrossData(bool usePrevHookAmount) internal view returns (bytes memory) {
        bytes memory header = abi.encodePacked(
            bytes(new bytes(52)), // 52-byte placeholder
            mockValue,
            mockRecipient,
            mockInputToken,
            mockOutputToken,
            mockInputAmount,
            mockOutputAmount
        );
        return abi.encodePacked(
            header,
            mockDestinationChainId,
            mockExclusiveRelayer,
            mockFillDeadlineOffset,
            mockExclusivityPeriod,
            usePrevHookAmount,
            mockMessage
        );
    }

    struct DebridgeOrderData {
        bool usePrevHookAmount;
        uint256 value;
        address giveTokenAddress;
        uint256 giveAmount;
        uint8 version;
        address fallbackAddress;
        address executorAddress;
        uint256 executionFee;
        bool allowDelayedExecution;
        bool requireSuccessfulExecution;
        bytes payload;
        address takeTokenAddress;
        uint256 takeAmount;
        uint256 takeChainId;
        address receiverDst;
        address givePatchAuthoritySrc;
        bytes orderAuthorityAddressDst;
        bytes allowedTakerDst;
        bytes allowedCancelBeneficiarySrc;
        bytes affiliateFee;
        uint32 referralCode;
    }

    function _encodeDebridgeData(
        bool usePrevHookAmount,
        uint256 amount,
        uint256 value,
        address tokenIn
    )
        internal
        view
        returns (bytes memory hookData)
    {
        DebridgeOrderData memory data = DebridgeOrderData({
            usePrevHookAmount: usePrevHookAmount,
            value: value,
            giveTokenAddress: tokenIn,
            giveAmount: amount,
            version: 0,
            fallbackAddress: address(0),
            executorAddress: address(0),
            executionFee: 0,
            allowDelayedExecution: false,
            requireSuccessfulExecution: false,
            payload: "",
            takeTokenAddress: address(mockOutputToken),
            takeAmount: amount,
            takeChainId: 100,
            receiverDst: address(this),
            givePatchAuthoritySrc: address(0),
            orderAuthorityAddressDst: "",
            allowedTakerDst: "",
            allowedCancelBeneficiarySrc: "",
            affiliateFee: "",
            referralCode: 0
        });

        address[] memory dstTokens = new address[](1);
        dstTokens[0] = address(mockOutputToken);
        uint256[] memory intentAmounts = new uint256[](1);
        intentAmounts[0] = 100;
        data.payload = abi.encode("", "", address(this), dstTokens, intentAmounts);

        bytes memory part1 = _encodeDebridgePart1(data);
        bytes memory part2 = _encodeDebridgePart2(data);
        bytes memory part3 = _encodeDebridgePart3(data);
        hookData = bytes.concat(part1, part2, part3);
    }

    function _createDebridgeExternalCallEnvelope(
        address executorAddress,
        uint160 executionFee,
        address fallbackAddress,
        bytes memory payload,
        bool allowDelayedExecution,
        bool requireSuccessfulExecution // Note: Keep typo from library 'requireSuccessfullExecution'
    )
        internal
        pure
        returns (bytes memory)
    {
        DlnExternalCallLib.ExternalCallEnvelopV1 memory dataEnvelope = DlnExternalCallLib.ExternalCallEnvelopV1({
            executorAddress: executorAddress,
            executionFee: executionFee,
            fallbackAddress: fallbackAddress,
            payload: payload,
            allowDelayedExecution: allowDelayedExecution,
            requireSuccessfullExecution: requireSuccessfulExecution
        });

        // Prepend version byte (1) to the encoded envelope
        return abi.encodePacked(uint8(1), abi.encode(dataEnvelope));
    }

    function _encodeDebridgePart1(DebridgeOrderData memory d) internal pure returns (bytes memory) {
        return abi.encodePacked(
            bytes(new bytes(52)), // 52-byte placeholder
            d.usePrevHookAmount,
            d.value,
            d.giveTokenAddress,
            d.giveAmount,
            d.version,
            d.fallbackAddress,
            d.executorAddress
        );
    }

    function _encodeDebridgePart2(DebridgeOrderData memory d) internal pure returns (bytes memory) {
        return abi.encodePacked(
            d.executionFee,
            d.allowDelayedExecution,
            d.requireSuccessfulExecution,
            d.payload.length,
            d.payload,
            abi.encodePacked(d.takeTokenAddress).length,
            abi.encodePacked(d.takeTokenAddress),
            d.takeAmount,
            d.takeChainId
        );
    }

    function _encodeDebridgePart3(DebridgeOrderData memory d) internal pure returns (bytes memory) {
        return abi.encodePacked(
            abi.encodePacked(d.receiverDst).length,
            abi.encodePacked(d.receiverDst),
            d.givePatchAuthoritySrc,
            d.orderAuthorityAddressDst.length,
            d.orderAuthorityAddressDst,
            d.allowedTakerDst.length,
            d.allowedTakerDst,
            d.allowedCancelBeneficiarySrc.length,
            d.allowedCancelBeneficiarySrc,
            d.affiliateFee.length,
            d.affiliateFee,
            d.referralCode
        );
    }

    function _decodeBool(bytes memory data, uint256 offset) internal pure returns (bool) {
        return data[offset] != 0;
    }

    function _encodeCancelOrderData() internal view returns (bytes memory) {
        // Create and return the combined data in parts to avoid stack too deep error
        return _combineOrderCancellationData(_createOrderCancellationPart1(), _createOrderCancellationPart2());
    }

    // First part of the cancellation data
    function _createOrderCancellationPart1() internal view returns (bytes memory) {
        bytes memory makerSrc = abi.encodePacked(mockAccount);
        bytes memory giveTokenAddress = abi.encodePacked(mockInputToken);
        bytes memory takeTokenAddress = abi.encodePacked(mockOutputToken);

        uint64 makerOrderNonce = 123_456;
        uint256 giveAmount = mockInputAmount;
        uint256 takeAmount = mockOutputAmount;

        bytes memory part1a = abi.encodePacked(
            bytes(new bytes(52)), // 52-byte placeholder
            mockValue, // value
            makerOrderNonce, // makerOrderNonce
            uint256(makerSrc.length), // makerSrc length
            makerSrc, // makerSrc
            uint256(giveTokenAddress.length), // giveTokenAddress length
            giveTokenAddress // giveTokenAddress
        );
        return abi.encodePacked(
            part1a,
            giveAmount, // giveAmount
            uint256(1), // giveChainId
            mockDestinationChainId, // takeChainId
            uint256(takeTokenAddress.length), // takeTokenAddress length
            takeTokenAddress, // takeTokenAddress
            takeAmount // takeAmount
        );
    }

    // Second part of the cancellation data
    function _createOrderCancellationPart2() internal view returns (bytes memory) {
        bytes memory receiverDst = abi.encodePacked(mockRecipient);
        bytes memory givePatchAuthoritySrc = abi.encodePacked(address(this));
        bytes memory orderAuthorityAddressDst = abi.encodePacked(address(this));
        bytes memory allowedTakerDst = abi.encodePacked(address(0));
        bytes memory allowedCancelBeneficiarySrc = abi.encodePacked(mockAccount);

        uint256 executionFee = 0.01 ether;

        return abi.encodePacked(
            uint256(receiverDst.length), // receiverDst length
            receiverDst, // receiverDst
            uint256(givePatchAuthoritySrc.length), // givePatchAuthoritySrc length
            givePatchAuthoritySrc, // givePatchAuthoritySrc
            uint256(orderAuthorityAddressDst.length), // orderAuthorityAddressDst length
            orderAuthorityAddressDst, // orderAuthorityAddressDst
            uint256(allowedTakerDst.length), // allowedTakerDst length
            allowedTakerDst, // allowedTakerDst
            uint256(allowedCancelBeneficiarySrc.length), // allowedCancelBeneficiarySrc length
            allowedCancelBeneficiarySrc, // allowedCancelBeneficiarySrc
            executionFee // executionFee
        );
    }

    // Helper function to combine the data parts
    function _combineOrderCancellationData(
        bytes memory part1,
        bytes memory part2
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(part1, part2);
    }

    /*//////////////////////////////////////////////////////////////
                       APPROVE AND ACROSS V3 HOOK TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_ApproveAndAcrossV3_Constructor() public view {
        assertEq(address(approveAndAcrossV3hook.SPOKE_POOL_V3()), mockSpokePool);
        assertEq(uint256(approveAndAcrossV3hook.hookType()), uint256(ISuperHook.HookType.NONACCOUNTING));
    }

    function test_ApproveAndAcrossV3_Constructor_RevertIf_ZeroAddress() public {
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new ApproveAndAcrossSendFundsAndExecuteOnDstHook(address(0), address(this));
        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        new ApproveAndAcrossSendFundsAndExecuteOnDstHook(address(this), address(0));
    }

    function test_ApproveAndAcrossV3_Build_ERC20() public view {
        bytes memory data = _encodeAcrossData(false);

        Execution[] memory executions = approveAndAcrossV3hook.build(address(0), mockAccount, data);

        assertEq(executions.length, 6, "Should have 6 executions for ERC20 (4 hook + preExecute + postExecute)");
        
        // Check approval reset to 0 (index 1 after preExecute)
        assertEq(executions[1].target, mockInputToken);
        assertEq(executions[1].value, 0);
        assertEq(executions[1].callData, abi.encodeCall(IERC20.approve, (mockSpokePool, 0)));

        // Check approval to exact amount
        assertEq(executions[2].target, mockInputToken);
        assertEq(executions[2].value, 0);
        assertEq(executions[2].callData, abi.encodeCall(IERC20.approve, (mockSpokePool, mockInputAmount)));

        // Check bridge execution
        assertEq(executions[3].target, mockSpokePool);
        assertEq(executions[3].value, mockValue);

        // Check approval cleanup
        assertEq(executions[4].target, mockInputToken);
        assertEq(executions[4].value, 0);
        assertEq(executions[4].callData, abi.encodeCall(IERC20.approve, (mockSpokePool, 0)));
    }


    function test_ApproveAndAcrossV3_Build_WithPrevHookAmount() public {
        uint256 prevHookAmount = 2000;
        
        mockPrevHook = address(new MockHook(ISuperHook.HookType.INFLOW, mockInputToken));
        MockHook(mockPrevHook).setOutAmount(prevHookAmount, mockAccount);

        vm.mockCall(
            mockPrevHook, abi.encodeWithSelector(ISuperHookResult.getOutAmount.selector), abi.encode(prevHookAmount)
        );

        bytes memory data = _encodeAcrossData(true);

        Execution[] memory executions = approveAndAcrossV3hook.build(mockPrevHook, mockAccount, data);

        assertEq(executions.length, 6, "Should have 6 executions for ERC20 with prev amount (4 hook + preExecute + postExecute)");
        
        // Check that approval uses prev hook amount (index 2 after preExecute)
        assertEq(executions[2].callData, abi.encodeCall(IERC20.approve, (mockSpokePool, prevHookAmount)));
        
        // Verify bridge call uses updated amounts
        uint256 finalOutputAmount = Math.mulDiv(mockOutputAmount, prevHookAmount, mockInputAmount);
        bytes memory sigData = mockSignatureStorage.retrieveSignatureData(address(0));

        address[] memory dstTokens = new address[](1);
        dstTokens[0] = address(mockOutputToken);
        uint256[] memory intentAmounts = new uint256[](1);
        intentAmounts[0] = 1;
        bytes memory expectedMessage = abi.encode(
            bytes("0x123"), bytes("0x123"), address(this), dstTokens, intentAmounts, sigData
        );

        bytes memory expectedBridgeCall = abi.encodeCall(
            IAcrossSpokePoolV3.depositV3Now,
            (
                mockAccount,
                mockRecipient,
                mockInputToken,
                mockOutputToken,
                prevHookAmount,
                finalOutputAmount,
                mockDestinationChainId,
                mockExclusiveRelayer,
                mockFillDeadlineOffset,
                mockExclusivityPeriod,
                expectedMessage
            )
        );
        
        assertEq(executions[3].callData, expectedBridgeCall);
    }

    function test_ApproveAndAcrossV3_Build_RevertIf_AmountNotValid() public {
        mockInputAmount = 0;
        bytes memory data = _encodeAcrossData(false);

        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        approveAndAcrossV3hook.build(address(0), mockAccount, data);
    }

    function test_ApproveAndAcrossV3_Build_RevertIf_RecipientNotValid() public {
        mockRecipient = address(0);
        bytes memory data = _encodeAcrossData(false);

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        approveAndAcrossV3hook.build(address(0), mockAccount, data);
    }

    function test_ApproveAndAcrossV3_Build_RevertIf_DataNotValid() public {
        // Create data shorter than required 217 bytes
        bytes memory malformedData = abi.encodePacked(
            uint256(1 ether), // value (32 bytes)
            address(0x1), // recipient (20 bytes)
            address(0x2) // inputToken (20 bytes) - total 72 bytes, should fail
        );

        vm.expectRevert(ApproveAndAcrossSendFundsAndExecuteOnDstHook.DATA_NOT_VALID.selector);
        approveAndAcrossV3hook.build(address(0), mockAccount, malformedData);
    }

    function test_ApproveAndAcrossV3_Inspector() public view {
        bytes memory data = _encodeAcrossData(false);
        bytes memory argsEncoded = approveAndAcrossV3hook.inspect(data);

        // Should return same result as original hook
        bytes memory originalResult = acrossV3hook.inspect(data);
        assertEq(argsEncoded, originalResult);
        assertEq(argsEncoded.length, 60);
        assertEq(argsEncoded, abi.encodePacked(mockRecipient, mockInputToken, mockOutputToken));
    }

    function test_ApproveAndAcrossV3_DecodeUsePrevHookAmount() public view {
        bytes memory data = _encodeAcrossData(false);
        assertFalse(approveAndAcrossV3hook.decodeUsePrevHookAmount(data));

        data = _encodeAcrossData(true);
        assertTrue(approveAndAcrossV3hook.decodeUsePrevHookAmount(data));
    }

    function test_ApproveAndAcrossV3_PreExecute() public {
        approveAndAcrossV3hook.preExecute(address(0), address(this), "");
    }

    function test_ApproveAndAcrossV3_PostExecute() public {
        approveAndAcrossV3hook.postExecute(address(0), address(this), "");
    }


    function test_ApproveAndAcrossV3_Build_WithMessage() public view {
        bytes memory data = _encodeAcrossData(false);

        Execution[] memory executions = approveAndAcrossV3hook.build(address(0), mockAccount, data);

        assertEq(executions.length, 6);
        
        // Verify the bridge call includes the processed message with signature (index 3 after preExecute)
        bytes memory sigData = mockSignatureStorage.retrieveSignatureData(address(0));
        address[] memory dstTokens = new address[](1);
        dstTokens[0] = address(mockOutputToken);
        uint256[] memory intentAmounts = new uint256[](1);
        intentAmounts[0] = 1;
        bytes memory expectedMessage = abi.encode(
            bytes("0x123"), bytes("0x123"), address(this), dstTokens, intentAmounts, sigData
        );

        bytes memory expectedBridgeCall = abi.encodeCall(
            IAcrossSpokePoolV3.depositV3Now,
            (
                mockAccount,
                mockRecipient,
                mockInputToken,
                mockOutputToken,
                mockInputAmount,
                mockOutputAmount,
                mockDestinationChainId,
                mockExclusiveRelayer,
                mockFillDeadlineOffset,
                mockExclusivityPeriod,
                expectedMessage
            )
        );
        
        assertEq(executions[3].callData, expectedBridgeCall);
    }
}
