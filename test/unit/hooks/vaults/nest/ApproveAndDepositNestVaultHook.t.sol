// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test, stdError } from "forge-std/Test.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

import { BaseHook } from "../../../../../src/hooks/BaseHook.sol";
import {
    ApproveAndDepositNestVaultHook
} from "../../../../../src/hooks/vaults/nest/ApproveAndDepositNestVaultHook.sol";
import { INestComplianceProxy } from "../../../../../src/vendor/vaults/nest/INestComplianceProxy.sol";
import {
    ISuperHook,
    ISuperHookInflowOutflow,
    ISuperHookOutflow,
    ISuperHookContextAware
} from "../../../../../src/interfaces/ISuperHook.sol";
import { HookSubTypes } from "../../../../../src/libraries/HookSubTypes.sol";
import { BytesLib } from "../../../../../src/vendor/BytesLib.sol";
import { MockERC20 } from "../../../../mocks/MockERC20.sol";
import {
    MockNestVault,
    MockNestComplianceProxy,
    NestPrevHookStub,
    NestPreExecuteReenterer
} from "../../../../mocks/NestMocks.sol";

/// @title ApproveAndDepositNestVaultHookTest
/// @notice SUP-22110: the compliance-gated Nest deposit. The 177-byte head plus the attestation tail, the proxy
///         as approve spender, the Nest vault as yield source, the recipient in the leaf and the blob out of it.
contract ApproveAndDepositNestVaultHookTest is Test {
    struct Attestation {
        string uuid;
        uint256 expiration;
        address attester;
        bytes signature;
    }

    ApproveAndDepositNestVaultHook internal hook;
    MockERC20 internal usdc;
    MockERC20 internal nopal;
    MockNestVault internal vault;
    MockNestComplianceProxy internal proxy;

    address internal account = address(0xACC0);
    address internal other = address(0xB0B);

    bytes32 internal constant ORACLE_ID = bytes32(uint256(0xFEED));
    uint256 internal constant AMOUNT = 1000e6;
    uint256 internal constant HEAD = 177;

    function setUp() public {
        hook = new ApproveAndDepositNestVaultHook();
        usdc = new MockERC20("USD Coin", "USDC", 6);
        nopal = new MockERC20("Nest OPAL", "nOPAL", 6);
        vault = new MockNestVault(nopal);
        proxy = new MockNestComplianceProxy(nopal);
        usdc.mint(account, AMOUNT * 10);
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/
    /// @dev Same shape as a live blob: abi.encode(Attestation), 384 bytes with a 36-char uuid and a 65-byte signature
    function _blob(bytes1 fill) internal pure returns (bytes memory) {
        bytes memory signature = new bytes(65);
        for (uint256 i; i < 65; ++i) {
            signature[i] = fill;
        }
        return abi.encode(
            Attestation({
                uuid: "0a1b2c3d-0000-4000-8000-00000000abcd",
                expiration: 1_800_000_000,
                attester: address(0xA77E),
                signature: signature
            })
        );
    }

    function _data(
        address yieldSource,
        address complianceProxy,
        address token,
        address recipient,
        uint256 amount,
        bool usePrev,
        bytes memory blob
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(
            ORACLE_ID, yieldSource, complianceProxy, token, recipient, amount, usePrev, blob.length, blob
        );
    }

    function _data(address recipient, uint256 amount, bool usePrev) internal view returns (bytes memory) {
        return _data(address(vault), address(proxy), address(usdc), recipient, amount, usePrev, _blob(0x11));
    }

    /// @dev The fixed head up to and including the flag byte, 145 bytes
    function _head(uint256 amount, bytes1 flag) internal view returns (bytes memory) {
        return abi.encodePacked(ORACLE_ID, address(vault), address(proxy), address(usdc), address(0), amount, flag);
    }

    /// @dev `len` pseudo-random bytes, so a blob need not be a multiple of 32 nor look like ABI data
    function _randomBlob(uint256 len, uint256 seed) internal pure returns (bytes memory blob) {
        blob = new bytes(len);
        bytes32 word;
        for (uint256 i; i < len; ++i) {
            if (i % 32 == 0) word = keccak256(abi.encode(seed, i));
            blob[i] = word[i % 32];
        }
    }

    function _run(address prevHook, bytes memory data) internal {
        (bool ok,) = _runReturningPost(prevHook, data);
        assertTrue(ok, "postExecute failed");
    }

    /// @dev Runs every execution as the account, forwarding its value. All but the last must succeed; the
    ///      result of the last one, `postExecute`, is returned so a test can assert how it failed.
    function _runReturningPost(address prevHook, bytes memory data) internal returns (bool ok, bytes memory ret) {
        vm.startPrank(account);
        hook.setExecutionContext(account);
        Execution[] memory all = hook.build(prevHook, account, data);
        uint256 last = all.length - 1;
        for (uint256 i; i < all.length; ++i) {
            assertEq(all[i].value, 0, "no execution carries value");
            (ok, ret) = all[i].target.call{ value: all[i].value }(all[i].callData);
            if (i != last) assertTrue(ok, "execution failed");
        }
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                                 METADATA
    //////////////////////////////////////////////////////////////*/
    function test_Constructor() public view {
        assertEq(uint256(hook.hookType()), uint256(ISuperHook.HookType.INFLOW));
        assertEq(hook.subtype(), HookSubTypes.ERC7540);
        assertEq(hook.name(), "Approve and Deposit Nest Vault");
        assertEq(hook.description(), "Approves and deposits assets into a Nest vault through its compliance proxy");
    }

    /// @dev The proxy is unverified, so the selector is the only tie to the deployed contract
    function test_DepositSelector_MatchesTheDeployedProxy() public pure {
        assertEq(INestComplianceProxy.deposit.selector, bytes4(0x16c730be));
    }

    function test_Blob_IsTheLiveSize() public pure {
        assertEq(_blob(0x11).length, 384);
    }

    /*//////////////////////////////////////////////////////////////
                                 BUILD
    //////////////////////////////////////////////////////////////*/
    function test_Build_ApprovesTheProxyAndDepositsForTheAccount() public view {
        bytes memory blob = _blob(0x11);
        bytes memory data = _data(address(0), AMOUNT, false);
        assertEq(data.length, HEAD + 384);

        Execution[] memory all = hook.build(address(0), account, data);
        assertEq(all.length, 6);

        assertEq(all[0].target, address(hook));
        assertEq(all[5].target, address(hook));

        assertEq(all[1].target, address(usdc));
        assertEq(all[1].callData, abi.encodeCall(IERC20.approve, (address(proxy), 0)));
        assertEq(all[2].target, address(usdc));
        assertEq(all[2].callData, abi.encodeCall(IERC20.approve, (address(proxy), AMOUNT)));

        assertEq(all[3].target, address(proxy));
        assertEq(all[3].value, 0);
        assertEq(
            all[3].callData,
            abi.encodeCall(INestComplianceProxy.deposit, (address(usdc), AMOUNT, account, address(vault), blob))
        );

        assertEq(all[4].target, address(usdc));
        assertEq(all[4].callData, abi.encodeCall(IERC20.approve, (address(proxy), 0)));
    }

    function test_Build_ExplicitRecipient_IsPassedThrough() public view {
        Execution[] memory all = hook.build(address(0), account, _data(other, AMOUNT, false));
        assertEq(
            all[3].callData,
            abi.encodeCall(INestComplianceProxy.deposit, (address(usdc), AMOUNT, other, address(vault), _blob(0x11)))
        );
    }

    function test_Build_UsePrevHookAmount() public {
        NestPrevHookStub prev = new NestPrevHookStub();
        prev.publish(250e6, address(usdc), account);

        Execution[] memory all = hook.build(address(prev), account, _data(address(0), AMOUNT, true));
        assertEq(all[2].callData, abi.encodeCall(IERC20.approve, (address(proxy), 250e6)));
        assertEq(
            all[3].callData,
            abi.encodeCall(INestComplianceProxy.deposit, (address(usdc), 250e6, account, address(vault), _blob(0x11)))
        );
    }

    function test_Build_BlobOfAnotherLength() public view {
        bytes memory blob = hex"deadbeef01";
        bytes memory data = _data(address(vault), address(proxy), address(usdc), address(0), AMOUNT, false, blob);
        Execution[] memory all = hook.build(address(0), account, data);
        assertEq(
            all[3].callData,
            abi.encodeCall(INestComplianceProxy.deposit, (address(usdc), AMOUNT, account, address(vault), blob))
        );
    }

    function test_Build_RevertIf_ZeroAmount() public {
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        hook.build(address(0), account, _data(address(0), 0, false));
    }

    function test_Build_RevertIf_ZeroAmountFromPrevHook() public {
        NestPrevHookStub prev = new NestPrevHookStub();
        vm.expectRevert(BaseHook.AMOUNT_NOT_VALID.selector);
        hook.build(address(prev), account, _data(address(0), AMOUNT, true));
    }

    function test_Build_RevertIf_ZeroAddress() public {
        bytes memory blob = _blob(0x11);

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(
            address(0), account, _data(address(0), address(proxy), address(usdc), address(0), AMOUNT, false, blob)
        );

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(
            address(0), account, _data(address(vault), address(0), address(usdc), address(0), AMOUNT, false, blob)
        );

        vm.expectRevert(BaseHook.ADDRESS_NOT_VALID.selector);
        hook.build(
            address(0), account, _data(address(vault), address(proxy), address(0), address(0), AMOUNT, false, blob)
        );
    }

    function test_Build_RevertIf_EmptyBlob() public {
        bytes memory data = _data(address(vault), address(proxy), address(usdc), address(0), AMOUNT, false, "");
        vm.expectRevert(ApproveAndDepositNestVaultHook.COMPLIANCE_DATA_NOT_VALID.selector);
        hook.build(address(0), account, data);
    }

    function test_Build_RevertIf_DeclaredLengthDoesNotMatchTheTail() public {
        bytes memory blob = _blob(0x11);
        bytes memory head =
            abi.encodePacked(ORACLE_ID, address(vault), address(proxy), address(usdc), address(0), AMOUNT, false);

        // declares more than the tail holds
        vm.expectRevert(ApproveAndDepositNestVaultHook.COMPLIANCE_DATA_NOT_VALID.selector);
        hook.build(address(0), account, abi.encodePacked(head, blob.length + 1, blob));

        // declares less than the tail holds, so trailing bytes would ride along unaccounted
        vm.expectRevert(ApproveAndDepositNestVaultHook.COMPLIANCE_DATA_NOT_VALID.selector);
        hook.build(address(0), account, abi.encodePacked(head, blob.length - 1, blob));
    }

    /*//////////////////////////////////////////////////////////////
                                 INSPECT
    //////////////////////////////////////////////////////////////*/
    function test_Inspect_CommitsVaultProxyTokenAndRecipient() public view {
        bytes memory out = hook.inspect(_data(other, AMOUNT, false));
        assertEq(out, abi.encodePacked(address(vault), address(proxy), address(usdc), other));
        assertEq(out.length, 80);
    }

    function test_Inspect_ZeroRecipient_CommitsSelfOnly() public view {
        bytes memory self = hook.inspect(_data(address(0), AMOUNT, false));
        assertEq(self, abi.encodePacked(address(vault), address(proxy), address(usdc), address(0)));
        assertNotEq(keccak256(self), keccak256(hook.inspect(_data(other, AMOUNT, false))), "recipient is in the leaf");
    }

    function test_Inspect_IgnoresAmountFlagAndBlob() public view {
        bytes memory a = _data(address(vault), address(proxy), address(usdc), address(0), AMOUNT, false, _blob(0x11));
        bytes memory b = _data(address(vault), address(proxy), address(usdc), address(0), 7, true, hex"c0ffee");
        assertEq(hook.inspect(a), hook.inspect(b));
    }

    /*//////////////////////////////////////////////////////////////
                                 SIZING
    //////////////////////////////////////////////////////////////*/
    function test_SizingSurface() public view {
        bytes memory data = _data(address(0), AMOUNT, true);

        uint256[] memory amounts = hook.decodeAmounts(data);
        assertEq(amounts.length, 1);
        assertEq(amounts[0], AMOUNT);

        ISuperHookInflowOutflow.AmountMeta[] memory meta = hook.amountRoles(data);
        assertEq(meta.length, 1);
        assertEq(uint256(meta[0].dir), uint256(ISuperHookInflowOutflow.Direction.IN));
        assertEq(uint256(meta[0].denom), uint256(ISuperHookInflowOutflow.Denomination.ASSETS));

        assertTrue(hook.decodeUsePrevHookAmount(data));
        assertFalse(hook.decodeUsePrevHookAmount(_data(address(0), AMOUNT, false)));
    }

    function test_ReplaceCalldataAmounts_LeavesEverythingElseIntact() public view {
        bytes memory data = _data(other, AMOUNT, false);
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 42e6;

        bytes memory replaced = hook.replaceCalldataAmounts(data, amounts);
        assertEq(replaced, _data(other, 42e6, false));
        assertEq(hook.decodeAmounts(replaced)[0], 42e6);
    }

    function test_ReplaceCalldataAmounts_RevertIf_WrongLength() public {
        vm.expectRevert(BaseHook.INVALID_AMOUNTS_LENGTH.selector);
        hook.replaceCalldataAmounts(_data(address(0), AMOUNT, false), new uint256[](2));
    }

    /// @dev The last line pins BaseHook's ERC-165 answer: it never advertises ISuperHookContextAware, although
    ///      this hook implements `decodeUsePrevHookAmount`. Callers must not use ERC-165 to detect it.
    function test_SupportsInterface() public view {
        assertTrue(hook.supportsInterface(type(ISuperHookInflowOutflow).interfaceId));
        assertTrue(hook.supportsInterface(type(ISuperHookOutflow).interfaceId));
        assertTrue(hook.supportsInterface(type(IERC165).interfaceId));
        assertTrue(hook.supportsInterface(type(ISuperHook).interfaceId));
        assertFalse(hook.supportsInterface(type(ISuperHookContextAware).interfaceId));
    }

    /*//////////////////////////////////////////////////////////////
                                 EXECUTION
    //////////////////////////////////////////////////////////////*/
    function test_Execute_OutAmountIsTheShareTokenDelta() public {
        // a prior balance proves the out amount is a delta read on share(), not on the vault
        nopal.mint(account, 5e6);

        _run(address(0), _data(address(0), AMOUNT, false));

        assertEq(nopal.balanceOf(account), 5e6 + AMOUNT);
        assertEq(hook.getOutAmount(account), AMOUNT);
        assertEq(hook.getOutToken(account), address(nopal));

        assertEq(usdc.balanceOf(account), AMOUNT * 9);
        assertEq(usdc.allowance(account, address(proxy)), 0, "allowance reset");
        assertEq(usdc.allowance(account, address(vault)), 0, "the vault is never approved");

        assertEq(proxy.lastCaller(), account);
        assertEq(proxy.lastNestVault(), address(vault));
        assertEq(proxy.lastRecipient(), account);
        assertEq(proxy.lastComplianceData(), _blob(0x11));
    }

    /// @notice At any share rate the out amount is exactly the shares minted to the account, and a deposit that
    ///         mints nothing reverts with NO_SHARES_MINTED
    function testFuzz_Execute_OutAmountIsTheMintAtAnyRate(uint256 amount, uint256 rate, uint256 prior) public {
        amount = bound(amount, 1, AMOUNT * 10);
        rate = bound(rate, 0, 1e30);
        prior = bound(prior, 0, 1e30);
        proxy.setShareRate(rate);
        nopal.mint(account, prior);
        uint256 expected = Math.mulDiv(amount, rate, 1e18);

        (bool ok, bytes memory ret) = _runReturningPost(address(0), _data(address(0), amount, false));
        if (expected == 0) {
            assertFalse(ok, "a zero mint must revert");
            assertEq(ret, abi.encodeWithSelector(ApproveAndDepositNestVaultHook.NO_SHARES_MINTED.selector));
            return;
        }
        assertTrue(ok, "postExecute failed");
        assertEq(nopal.balanceOf(account), prior + expected);
        assertEq(hook.getOutAmount(account), expected);
        assertEq(usdc.allowance(account, address(proxy)), 0, "allowance reset");
    }

    /// @notice Two accounts interleaving their deposits on the one hook instance each get their own out amount
    /// @dev Order: pre A, pre B, deposit A, deposit B, post B, post A
    function test_InterleavedAccounts_OutAmountsStaySeparate() public {
        usdc.mint(other, AMOUNT);
        nopal.mint(other, 3e6);
        bytes memory dataA = _data(address(0), AMOUNT, false);
        bytes memory dataB = _data(address(0), 250e6, false);

        vm.prank(account);
        hook.setExecutionContext(account);
        vm.prank(other);
        hook.setExecutionContext(other);

        vm.prank(account);
        hook.preExecute(address(0), account, dataA);
        vm.prank(other);
        hook.preExecute(address(0), other, dataB);

        vm.startPrank(account);
        usdc.approve(address(proxy), AMOUNT);
        proxy.deposit(address(usdc), AMOUNT, account, address(vault), _blob(0x11));
        vm.stopPrank();
        vm.startPrank(other);
        usdc.approve(address(proxy), 250e6);
        proxy.deposit(address(usdc), 250e6, other, address(vault), _blob(0x11));
        vm.stopPrank();

        vm.prank(other);
        hook.postExecute(address(0), other, dataB);
        vm.prank(account);
        hook.postExecute(address(0), account, dataA);

        assertEq(hook.getOutAmount(account), AMOUNT, "the account's mint");
        assertEq(hook.getOutAmount(other), 250e6, "the other account's mint, without its prior balance");
    }

    /// @dev A third-party recipient takes the shares; the account's ledger inflow is zero
    function test_Execute_ThirdPartyRecipient_OutAmountIsZero() public {
        _run(address(0), _data(other, AMOUNT, false));

        assertEq(nopal.balanceOf(other), AMOUNT);
        assertEq(nopal.balanceOf(account), 0);
        assertEq(hook.getOutAmount(account), 0);
        assertEq(hook.getOutToken(account), address(nopal));
        assertEq(usdc.balanceOf(account), AMOUNT * 9);
    }

    function test_PreExecute_OnlyTheAccount() public {
        bytes memory data = _data(address(0), AMOUNT, false);
        vm.prank(account);
        hook.setExecutionContext(account);

        vm.prank(other);
        vm.expectRevert(BaseHook.UNAUTHORIZED_CALLER.selector);
        hook.preExecute(address(0), account, data);
    }

    /*//////////////////////////////////////////////////////////////
                             BUILD: FUZZ AND BOUNDARIES
    //////////////////////////////////////////////////////////////*/
    /// @notice For any amount, recipient and blob of 1 to 1024 bytes (most lengths are not a multiple of 32), the
    ///         deposit calldata is exactly `abi.encodeCall(INestComplianceProxy.deposit, ...)`, the leaf depends
    ///         on neither amount, flag, oracle id nor blob, and a resize rewrites bytes 112..143 and nothing else.
    function testFuzz_Build_DepositCalldataLeafAndResize(
        uint256 amount,
        uint256 blobLength,
        address recipient,
        uint256 seed
    )
        public
        view
    {
        amount = bound(amount, 1, type(uint256).max);
        blobLength = bound(blobLength, 1, 1024);
        bytes memory blob = _randomBlob(blobLength, seed);
        bytes memory data = _data(address(vault), address(proxy), address(usdc), recipient, amount, false, blob);
        assertEq(data.length, HEAD + blobLength);

        Execution[] memory all = hook.build(address(0), account, data);
        assertEq(all.length, 6);
        for (uint256 i; i < all.length; ++i) {
            assertEq(all[i].value, 0, "no execution carries value");
        }
        assertEq(all[1].callData, abi.encodeCall(IERC20.approve, (address(proxy), 0)));
        assertEq(all[2].callData, abi.encodeCall(IERC20.approve, (address(proxy), amount)));
        assertEq(all[3].target, address(proxy));
        assertEq(
            all[3].callData,
            abi.encodeCall(
                INestComplianceProxy.deposit,
                (address(usdc), amount, recipient == address(0) ? account : recipient, address(vault), blob)
            ),
            "deposit calldata"
        );
        assertEq(all[4].callData, abi.encodeCall(IERC20.approve, (address(proxy), 0)));

        _assertLeafIgnoresTheRest(data, recipient, amount, blobLength, seed);
        _assertResizeTouchesOnlyTheAmount(data, seed);
    }

    /// @dev Same vault, proxy, token and recipient; another oracle id, amount, flag and blob (other length too)
    function _assertLeafIgnoresTheRest(
        bytes memory data,
        address recipient,
        uint256 amount,
        uint256 blobLength,
        uint256 seed
    )
        internal
        view
    {
        bytes memory leaf = hook.inspect(data);
        assertEq(leaf, abi.encodePacked(address(vault), address(proxy), address(usdc), recipient));

        bytes memory otherBlob = _randomBlob(blobLength % 1024 + 1, ~seed);
        bytes memory otherData = abi.encodePacked(
            keccak256(abi.encode(seed)),
            address(vault),
            address(proxy),
            address(usdc),
            recipient,
            ~amount,
            true,
            otherBlob.length,
            otherBlob
        );
        assertEq(hook.inspect(otherData), leaf, "leaf ignores oracle id, amount, flag and blob");
    }

    function _assertResizeTouchesOnlyTheAmount(bytes memory data, uint256 newAmount) internal view {
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = newAmount;
        bytes memory replaced = hook.replaceCalldataAmounts(data, amounts);

        assertEq(replaced.length, data.length);
        assertEq(BytesLib.slice(replaced, 0, 112), BytesLib.slice(data, 0, 112), "bytes before the amount");
        assertEq(BytesLib.toUint256(replaced, 112), newAmount, "bytes 112..143");
        assertEq(
            BytesLib.slice(replaced, 144, data.length - 144),
            BytesLib.slice(data, 144, data.length - 144),
            "flag, length and blob"
        );
    }

    /// @notice The smallest accepted blob is one byte
    function test_Build_OneByteBlob() public view {
        bytes memory data = abi.encodePacked(_head(AMOUNT, 0x00), uint256(1), hex"ab");
        assertEq(data.length, HEAD + 1);
        Execution[] memory all = hook.build(address(0), account, data);
        assertEq(
            all[3].callData,
            abi.encodeCall(INestComplianceProxy.deposit, (address(usdc), AMOUNT, account, address(vault), hex"ab"))
        );
    }

    /// @notice A declared length near `type(uint256).max` gets the hook's own error like every other bad length,
    ///         not an arithmetic panic
    function test_Build_RevertIf_DeclaredLengthIsHuge() public {
        bytes memory data = abi.encodePacked(_head(AMOUNT, 0x00), type(uint256).max, _blob(0x11));
        vm.expectRevert(ApproveAndDepositNestVaultHook.COMPLIANCE_DATA_NOT_VALID.selector);
        hook.build(address(0), account, data);

        data = abi.encodePacked(_head(AMOUNT, 0x00), type(uint256).max - HEAD, _blob(0x11));
        vm.expectRevert(ApproveAndDepositNestVaultHook.COMPLIANCE_DATA_NOT_VALID.selector);
        hook.build(address(0), account, data);
    }

    /// @notice Pins how a truncated head fails: with the decoder's own error, not a hook error.
    ///         144 bytes has no flag byte (index out of bounds); 145 and 176 bytes have no full length word.
    function test_Build_RevertIf_HeadIsTruncated() public {
        bytes memory noFlag =
            abi.encodePacked(ORACLE_ID, address(vault), address(proxy), address(usdc), address(0), AMOUNT);
        assertEq(noFlag.length, 144);
        vm.expectRevert(stdError.indexOOBError);
        hook.build(address(0), account, noFlag);

        bytes memory noLength = _head(AMOUNT, 0x00);
        assertEq(noLength.length, 145);
        vm.expectRevert(bytes("toUint256_outOfBounds"));
        hook.build(address(0), account, noLength);

        bytes memory partialLength = abi.encodePacked(noLength, new bytes(31));
        assertEq(partialLength.length, 176);
        vm.expectRevert(bytes("toUint256_outOfBounds"));
        hook.build(address(0), account, partialLength);
    }

    /// @notice A head with a full length word and no blob is refused by the hook, whatever length it declares
    function test_Build_RevertIf_HeadOnly() public {
        vm.expectRevert(ApproveAndDepositNestVaultHook.COMPLIANCE_DATA_NOT_VALID.selector);
        hook.build(address(0), account, abi.encodePacked(_head(AMOUNT, 0x00), uint256(1)));
    }

    /// @notice One byte after the declared blob is refused, so nothing unaccounted reaches the proxy
    function test_Build_RevertIf_OneTrailingByte() public {
        bytes memory blob = _blob(0x11);
        bytes memory data = abi.encodePacked(_head(AMOUNT, 0x00), blob.length, blob, hex"00");
        vm.expectRevert(ApproveAndDepositNestVaultHook.COMPLIANCE_DATA_NOT_VALID.selector);
        hook.build(address(0), account, data);
    }

    /// @notice Pins today's behaviour: any non-zero flag byte is "use the previous hook's amount", here 0x02
    function test_Build_FlagByte0x02_IsTreatedAsTrue() public {
        NestPrevHookStub prev = new NestPrevHookStub();
        prev.publish(250e6, address(usdc), account);

        bytes memory blob = _blob(0x11);
        bytes memory data = abi.encodePacked(_head(AMOUNT, 0x02), blob.length, blob);
        assertTrue(hook.decodeUsePrevHookAmount(data));

        Execution[] memory all = hook.build(address(prev), account, data);
        assertEq(all[2].callData, abi.encodeCall(IERC20.approve, (address(proxy), 250e6)));
        assertEq(
            all[3].callData,
            abi.encodeCall(INestComplianceProxy.deposit, (address(usdc), 250e6, account, address(vault), blob))
        );
    }

    /// @notice Pins today's behaviour: the hook does not check the previous hook's out token, same as sibling
    ///         hooks. A previous hook that published another token still sizes this deposit of `token`.
    function test_Build_UsePrevHookAmount_PrevOutTokenIsNotChecked() public {
        NestPrevHookStub prev = new NestPrevHookStub();
        prev.publish(250e6, address(nopal), account);
        assertNotEq(prev.getOutToken(account), address(usdc));

        Execution[] memory all = hook.build(address(prev), account, _data(address(0), AMOUNT, true));
        assertEq(all[2].target, address(usdc));
        assertEq(all[2].callData, abi.encodeCall(IERC20.approve, (address(proxy), 250e6)));
        assertEq(
            all[3].callData,
            abi.encodeCall(INestComplianceProxy.deposit, (address(usdc), 250e6, account, address(vault), _blob(0x11)))
        );
    }

    /// @notice `inspect` reads the first 112 bytes only: one byte less reverts in the decoder, exactly 112 passes
    function test_Inspect_RevertIf_ShorterThanTheLeafFields() public {
        bytes memory leafFields = abi.encodePacked(ORACLE_ID, address(vault), address(proxy), address(usdc), other);
        assertEq(leafFields.length, 112);
        assertEq(hook.inspect(leafFields), abi.encodePacked(address(vault), address(proxy), address(usdc), other));

        vm.expectRevert(bytes("toAddress_outOfBounds"));
        hook.inspect(BytesLib.slice(leafFields, 0, 111));

        vm.expectRevert(bytes("toAddress_outOfBounds"));
        hook.inspect("");
    }

    /// @notice `preExecute` reads the yield source only, so it reverts in the decoder below 52 bytes
    function test_PreExecute_RevertIf_ShorterThanTheYieldSource() public {
        bytes memory data = _data(address(0), AMOUNT, false);
        vm.startPrank(account);
        hook.setExecutionContext(account);

        vm.expectRevert(bytes("toAddress_outOfBounds"));
        hook.preExecute(address(0), account, BytesLib.slice(data, 0, 51));

        vm.expectRevert(bytes("toAddress_outOfBounds"));
        hook.preExecute(address(0), account, "");
        vm.stopPrank();
    }

    /// @notice Pins today's behaviour: `preExecute` does not validate the rest of the head. 52 bytes naming a
    ///         real vault are enough for it; the truncated data is refused by `build`, not here.
    function test_PreExecute_AcceptsDataTruncatedAfterTheYieldSource() public {
        bytes memory data = _data(address(0), AMOUNT, false);
        nopal.mint(account, 5e6);

        vm.startPrank(account);
        hook.setExecutionContext(account);
        hook.preExecute(address(0), account, BytesLib.slice(data, 0, 52));
        vm.stopPrank();

        assertEq(hook.getOutAmount(account), 5e6, "the pre-deposit share balance is stored");
    }

    /*//////////////////////////////////////////////////////////////
                             EXECUTION: ADVERSARIAL PROXY
    //////////////////////////////////////////////////////////////*/
    /// @notice The out amount is the shares minted, not the assets deposited. At 0.89 shares per asset the two differ.
    function test_Execute_NonUnitRate_OutAmountIsSharesNotAssets() public {
        proxy.setShareRate(0.89e18);
        nopal.mint(account, 5e6);

        _run(address(0), _data(address(0), AMOUNT, false));

        assertEq(nopal.balanceOf(account), 5e6 + 890e6);
        assertEq(hook.getOutAmount(account), 890e6, "out amount is the minted shares");
        assertNotEq(hook.getOutAmount(account), AMOUNT, "out amount is not the asset amount");
        assertEq(hook.getOutToken(account), address(nopal));
        assertEq(usdc.balanceOf(account), AMOUNT * 9);
    }

    /// @notice A proxy that pulls less than it was approved for leaves no allowance behind. This is the only
    ///         case the final approve-to-zero exists for.
    function test_Execute_PartialPull_AllowanceIsResetToZero() public {
        proxy.setPullShortfall(1);

        _run(address(0), _data(address(0), AMOUNT, false));

        assertEq(usdc.balanceOf(account), AMOUNT * 9 + 1, "one unit was left unpulled");
        assertEq(usdc.balanceOf(address(proxy)), AMOUNT - 1);
        assertEq(usdc.allowance(account, address(proxy)), 0, "the unspent unit of allowance is cleared");
        assertEq(hook.getOutAmount(account), AMOUNT);
    }

    /// @notice A deposit that mints nothing to the account reverts in `postExecute`, whether the recipient field
    ///         is zero or names the account itself
    function test_Execute_ZeroSharesMintedToTheAccount_Reverts() public {
        proxy.setShareRate(0);

        (bool ok, bytes memory ret) = _runReturningPost(address(0), _data(address(0), AMOUNT, false));
        assertFalse(ok, "postExecute must revert");
        assertEq(ret, abi.encodeWithSelector(ApproveAndDepositNestVaultHook.NO_SHARES_MINTED.selector));

        (ok, ret) = _runReturningPost(address(0), _data(account, AMOUNT, false));
        assertFalse(ok, "postExecute must revert");
        assertEq(ret, abi.encodeWithSelector(ApproveAndDepositNestVaultHook.NO_SHARES_MINTED.selector));
    }

    /// @notice With a third-party recipient a zero out amount is expected, so the zero-mint check does not apply
    function test_Execute_ThirdPartyRecipient_ZeroOutAmountIsAccepted() public {
        _run(address(0), _data(other, AMOUNT, false));

        assertEq(nopal.balanceOf(other), AMOUNT, "the third party got the shares");
        assertEq(hook.getOutAmount(account), 0);
        assertEq(hook.getOutToken(account), address(nopal));
    }

    /// @notice A rate so low that the deposit rounds down to zero shares is refused like any other zero mint
    function test_Execute_MintRoundsDownToZero_Reverts() public {
        proxy.setShareRate(1); // 1e-18 shares per asset unit: 1,000e6 units mint 0

        (bool ok, bytes memory ret) = _runReturningPost(address(0), _data(address(0), AMOUNT, false));
        assertFalse(ok, "postExecute must revert");
        assertEq(ret, abi.encodeWithSelector(ApproveAndDepositNestVaultHook.NO_SHARES_MINTED.selector));
    }

    /// @notice The zero-mint check applies exactly when the account is the recipient (zero field or the account
    ///         itself); for any other recipient a zero out amount is accepted
    function testFuzz_Execute_ZeroMintCheck_OnlyWhenTheAccountIsTheRecipient(address recipient) public {
        vm.assume(recipient.code.length == 0);
        proxy.setShareRate(0);

        (bool ok, bytes memory ret) = _runReturningPost(address(0), _data(recipient, AMOUNT, false));

        if (recipient == address(0) || recipient == account) {
            assertFalse(ok, "postExecute must revert");
            assertEq(ret, abi.encodeWithSelector(ApproveAndDepositNestVaultHook.NO_SHARES_MINTED.selector));
        } else {
            assertTrue(ok, "postExecute succeeds");
            assertEq(hook.getOutAmount(account), 0);
        }
    }

    /// @notice If the account's share balance falls during the deposit, `postExecute` reverts with an arithmetic
    ///         panic. The delta is a checked subtraction and never wraps into a huge out amount.
    function test_Execute_ShareBalanceDecreases_PostExecutePanics() public {
        nopal.mint(account, 5e6);
        proxy.setSharesBurnedFromCaller(1);

        // shares go to a third party, so the account ends one unit below where it started
        (bool ok, bytes memory ret) = _runReturningPost(address(0), _data(other, AMOUNT, false));

        assertEq(nopal.balanceOf(account), 5e6 - 1);
        assertFalse(ok, "postExecute must revert");
        assertEq(ret, stdError.arithmeticError);
    }

    /// @notice A `preExecute` by another account, nested inside the deposit, must not change which token the
    ///         victim's out amount is measured in.
    /// @dev The nested call overwrites the contract-wide transient `spToken` with a token the attacker controls
    ///      and in which the victim holds a large balance. `_postExecute` reads the share token from the vault
    ///      again, so the overwrite has no effect.
    function test_Execute_NestedPreExecuteByAnotherAccount_DoesNotClobberTheShareToken() public {
        MockERC20 attackerToken = new MockERC20("Attacker", "ATK", 6);
        MockNestVault fakeVault = new MockNestVault(attackerToken);
        NestPreExecuteReenterer attacker = new NestPreExecuteReenterer();
        attackerToken.mint(account, 1_000_000e6);

        bytes memory fakeData =
            _data(address(fakeVault), address(proxy), address(usdc), address(0), AMOUNT, false, _blob(0x22));
        proxy.setReentrantCall(address(attacker), abi.encodeCall(attacker.reenter, (address(hook), fakeData)));

        _run(address(0), _data(address(0), AMOUNT, false));

        assertEq(nopal.balanceOf(account), AMOUNT);
        assertEq(hook.getOutAmount(account), AMOUNT, "out amount is the real minted shares");
        assertEq(hook.getOutToken(account), address(nopal), "out token is the real share token");
    }
}
