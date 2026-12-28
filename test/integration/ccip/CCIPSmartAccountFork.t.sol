// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { ERC4626 } from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import { Vm } from "forge-std/Vm.sol";

import { ApproveAndCCIPSendTokenHook } from "../../../src/hooks/bridges/ccip/ApproveAndCCIPSendTokenHook.sol";
import { ApproveERC20Hook } from "../../../src/hooks/tokens/erc20/ApproveERC20Hook.sol";
import { Client } from "../../../src/vendor/bridges/ccip/Client.sol";
import { IRouterClient } from "../../../src/vendor/bridges/ccip/IRouterClient.sol";
import { ISuperExecutor } from "../../../src/interfaces/ISuperExecutor.sol";
import { MinimalBaseNexusIntegrationTest } from "../MinimalBaseNexusIntegrationTest.t.sol";
import { MockERC20 } from "../../mocks/MockERC20.sol";
import { CcipV2Helper } from "@pigeon/ccip-v2/CcipV2Helper.sol";
import { Mock4626Vault } from "../../mocks/Mock4626Vault.sol";
import { CCIPPigeonRelay, ICCIPRouterRamps } from "./CCIPPigeonRelay.sol";

/// @dev CCIP OnRamp 2.0.0: the pool a source token is sent through
interface ICCIPOnRampPools {
    function getPoolBySourceToken(uint64 destChainSelector, address sourceToken) external view returns (address);
}

/// @dev CCIP token pool: the outbound rate limiter of a lane
interface ICCIPPoolRateLimit {
    struct TokenBucket {
        uint128 tokens;
        uint32 lastUpdated;
        bool isEnabled;
        uint128 capacity;
        uint128 rate;
    }

    function getCurrentOutboundRateLimiterState(uint64 remoteChainSelector) external view returns (TokenBucket memory);
}

interface IEntryPointDeposits {
    function balanceOf(address account) external view returns (uint256);
}

/// @dev Plain OpenZeppelin ERC-4626: assets sent to it raise the share price, which is the yield the ledger charges on
contract CCIPYieldVault is ERC4626 {
    constructor(IERC20 asset_) ERC4626(asset_) ERC20("CCIP Fork Yield Vault", "vyCCIP") { }
}

/// @title CCIPSmartAccountForkBase
/// @notice Fork e2e: UserOp -> EntryPoint -> Nexus -> SuperExecutor -> ApproveAndCCIPSendTokenHook -> CCIP Router
///         on the source fork, then CCIP 2.0 delivery to the destination fork
/// @dev Source side is fully real (Router 1.2.0, OnRamp 2.0.0, live token pool). Destination delivery is simulated by
///      pigeon's CcipV2Helper (see CCIPPigeonRelay)
abstract contract CCIPSmartAccountForkBase is MinimalBaseNexusIntegrationTest, CCIPPigeonRelay {
    uint256 internal constant ETH_FORK_BLOCK = 26_628_000;
    uint256 internal constant BASE_FORK_BLOCK = 70_330_000;

    address internal constant CCIP_ROUTER_ETH = 0x80226fc0Ee2b096224EeAc085Bb9a8cba1146f7D;
    address internal constant CCIP_ROUTER_BASE = 0x881e3A65B4d4a04dD529061dd0071cf975F58bCD;
    uint64 internal constant CCIP_SELECTOR_ETH = 5_009_297_550_715_157_269;
    uint64 internal constant CCIP_SELECTOR_BASE = 15_971_525_489_660_198_786;

    /// @dev LINK, a CCIP-enabled token on both chains (addresses differ per chain)
    address internal constant LINK_ETH = 0x514910771AF9Ca656af840dff83E8264EcF986CA;
    address internal constant LINK_BASE = 0x88Fb150BDc53A65fe94Dea0c9BA0a6dAf8C6e196;

    uint256 internal constant AMOUNT = 1000e18;
    uint256 internal constant MAX_FEE = 0.01 ether;

    ApproveAndCCIPSendTokenHook internal ccipHook;
    address internal smartAccount;
    address internal receiver;
    uint256 internal srcFork;
    uint256 internal dstFork;

    /*//////////////////////////////////////////////////////////////
                              LANE CONFIG
    //////////////////////////////////////////////////////////////*/
    function _srcRpcKey() internal view virtual returns (string memory);
    function _srcBlock() internal view virtual returns (uint256);
    function _dstRpcKey() internal view virtual returns (string memory);
    function _dstBlock() internal view virtual returns (uint256);
    function _srcRouter() internal view virtual returns (address);
    function _dstRouter() internal view virtual returns (address);
    function _srcToken() internal view virtual returns (address);
    function _dstToken() internal view virtual returns (address);
    function _srcSelector() internal view virtual returns (uint64);
    function _dstSelector() internal view virtual returns (uint64);

    function _forkRpcKey() internal view override returns (string memory) {
        return _srcRpcKey();
    }

    function setUp() public override {
        blockNumber = _srcBlock();
        super.setUp();
        srcFork = vm.activeFork();
        _deployCcipHelper();

        ccipHook = new ApproveAndCCIPSendTokenHook(_srcRouter());
        smartAccount = _createWithNexus(new address[](0), 0, 10 ether);
        receiver = makeAddr("dstReceiver");
        vm.label(smartAccount, "SmartAccount");

        dstFork = _createDstFork();
        vm.selectFork(srcFork);
    }

    /// @dev The destination fork, pinned; a lane whose destination RPC is not a required env var overrides this
    function _createDstFork() internal virtual returns (uint256) {
        return vm.createFork(vm.envString(_dstRpcKey()), _dstBlock());
    }

    /*//////////////////////////////////////////////////////////////
                                 TESTS
    //////////////////////////////////////////////////////////////*/

    function test_Fork_SmartAccount_CCIPSend_DeliversOnDestination() public {
        deal(_srcToken(), smartAccount, AMOUNT);
        uint256 fee = _quote(AMOUNT, receiver);
        assertGt(fee, 0, "fee quoted");
        assertLe(fee, MAX_FEE, "fee under cap");

        uint256 nativeBefore = smartAccount.balance + _deposit(smartAccount);

        _executeThroughEntrypoint(smartAccount, _entry(_hookData(AMOUNT, receiver, MAX_FEE, false)));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertTrue(_userOpSucceeded(logs), "userOp succeeded");

        // Source side
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), 0, "tokens left the account");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "router allowance reset");
        assertEq(
            nativeBefore - (smartAccount.balance + _deposit(smartAccount)), fee, "account paid exactly the quoted fee"
        );

        // Message
        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.sourceChainSelector, _srcSelector(), "source selector");
        assertEq(s.destChainSelector, _dstSelector(), "dest selector");
        assertEq(s.sender, smartAccount, "sender is the account");
        assertEq(s.receiver, receiver, "receiver");
        assertEq(s.tokenReceiver, receiver, "token receiver");
        assertEq(s.sourceToken, _srcToken(), "source token");
        assertEq(s.destToken, _dstToken(), "dest token");
        assertEq(s.amount, AMOUNT, "no pool fee on this lane");
        assertEq(s.amountBeforePoolFees, AMOUNT, "amount before pool fees");
        // The router wraps msg.value, so a native fee shows up as the wrapped native token
        assertEq(s.feeToken, ICCIPRouterRamps(_srcRouter()).getWrappedNative(), "native fee, wrapped by router");
        assertEq(s.feeTokenAmount, fee, "receipts add up to the quoted fee");
        assertEq(s.data.length, 0, "no payload");
        assertEq(s.ccipReceiveGasLimit, 0, "no callback");

        assertTrue(s.hasToken, "token transfer");
        assertEq(s.sourcePoolData, abi.encode(uint256(18)), "standard pool data: source decimals");

        // Destination side (simulated: pigeon credits tokenReceiver; the message checks above are the proof)
        _relay(logs);
        assertTrue(
            ICCIPRouterRamps(_dstRouter()).isOffRamp(_srcSelector(), s.offRamp),
            "message addressed to an OffRamp registered on the destination router"
        );
        assertEq(IERC20(_dstToken()).balanceOf(receiver), AMOUNT, "receiver credited on destination");
    }

    /// @notice Two CCIP sends in one userOp: two messages, both delivered, allowance reset after each
    function test_Fork_SmartAccount_CCIPSend_TwoSendsInOneUserOp() public {
        deal(_srcToken(), smartAccount, AMOUNT);
        uint256 halfFee = _quote(AMOUNT / 2, receiver);
        uint256 nativeBefore = smartAccount.balance + _deposit(smartAccount);

        address[] memory hooks = new address[](2);
        hooks[0] = address(ccipHook);
        hooks[1] = address(ccipHook);
        bytes[] memory data = new bytes[](2);
        data[0] = _hookData(AMOUNT / 2, receiver, MAX_FEE, false);
        data[1] = _hookData(AMOUNT / 2, receiver, MAX_FEE, false);

        _executeThroughEntrypoint(
            smartAccount, ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: data })
        );
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertTrue(_userOpSucceeded(logs), "userOp succeeded");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), 0, "both halves sent");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "router allowance reset");

        assertEq(
            nativeBefore - (smartAccount.balance + _deposit(smartAccount)),
            2 * halfFee,
            "account paid exactly the two quoted fees"
        );

        CcipV2Helper.Message[] memory sends = _ccipSends(logs);
        assertEq(sends.length, 2, "two CCIP messages");
        for (uint256 i; i < 2; ++i) {
            assertEq(sends[i].destChainSelector, _dstSelector(), "dest selector");
            assertEq(sends[i].sender, smartAccount, "sender is the account");
            assertEq(sends[i].tokenReceiver, receiver, "token receiver");
            assertEq(sends[i].sourceToken, _srcToken(), "source token");
            assertEq(sends[i].destToken, _dstToken(), "dest token");
            assertEq(sends[i].amount, AMOUNT / 2, "half per message");
            assertEq(sends[i].feeTokenAmount, halfFee, "each message paid its quote");
        }
        assertTrue(sends[0].messageId != sends[1].messageId, "distinct messages");

        // Simulated delivery (pigeon credits tokenReceiver with each message's `amount`)
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(receiver), AMOUNT, "receiver credited with both halves");

        // Relaying the same logs again delivers nothing: each message is credited once
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(receiver), AMOUNT, "no double delivery");
    }

    function test_Fork_SmartAccount_CCIPSend_RevertIf_FeeAboveCap() public {
        deal(_srcToken(), smartAccount, AMOUNT);
        uint256 fee = _quote(AMOUNT, receiver);

        _executeThroughEntrypoint(smartAccount, _entry(_hookData(AMOUNT, receiver, fee - 1, false)));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(
            _userOpRevertReason(logs),
            abi.encodeWithSelector(ApproveAndCCIPSendTokenHook.FEE_EXCEEDS_MAX.selector, fee, fee - 1),
            "reverts with the quoted fee and the cap"
        );
        assertEq(_ccipSends(logs).length, 0, "no CCIP message");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), AMOUNT, "tokens untouched");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "no dangling allowance");
    }

    function test_Fork_SmartAccount_CCIPSend_FailsIf_NativeBelowFee() public {
        deal(_srcToken(), smartAccount, AMOUNT);
        uint256 fee = _quote(AMOUNT, receiver);
        // Enough for the userOp gas prefund (at most 4.3e13 wei with the base's gas fields), not for the CCIP fee
        vm.deal(smartAccount, fee / 2);
        assertGt(fee / 2, 4.3e13, "test precondition: prefund fits");

        _executeThroughEntrypoint(smartAccount, _entry(_hookData(AMOUNT, receiver, MAX_FEE, false)));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertFalse(_userOpSucceeded(logs), "userOp execution failed");
        bytes memory reason = _userOpRevertReason(logs);
        assertTrue(
            reason.length < 4 || bytes4(reason) != ApproveAndCCIPSendTokenHook.FEE_EXCEEDS_MAX.selector,
            "fee was under the cap: failure comes from the missing native balance"
        );
        assertEq(_ccipSends(logs).length, 0, "no CCIP message");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), AMOUNT, "tokens untouched");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "no dangling allowance");
    }

    /// @notice A real hook chained in front: ApproveERC20Hook reports `token` + its amount, and the CCIP hook
    ///         (usePrevHookAmount = true) bridges exactly that amount, not the amount in its own data
    function test_Fork_SmartAccount_CCIPSend_UsePrevHookAmount_FromRealHook() public {
        deal(_srcToken(), smartAccount, AMOUNT);
        uint256 prevAmount = 600e18;
        ApproveERC20Hook approveHook = new ApproveERC20Hook();

        ISuperExecutor.ExecutorEntry memory entry = _chainedEntry(
            address(approveHook),
            abi.encodePacked(uint256(0), address(0), _srcToken(), makeAddr("anySpender"), prevAmount, false),
            _hookData(AMOUNT, receiver, MAX_FEE, true)
        );
        _executeThroughEntrypoint(smartAccount, entry);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertTrue(_userOpSucceeded(logs), "userOp succeeded");

        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), AMOUNT - prevAmount, "only the prev amount left");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "router allowance reset");

        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.amount, prevAmount, "bridged the previous hook's amount");
        assertEq(s.tokenReceiver, receiver, "token receiver");
        assertEq(s.destToken, _dstToken(), "dest token");

        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(receiver), prevAmount, "receiver credited with the prev amount");
    }

    /// @notice A token with no CCIP pool on the lane: the on-chain quote in build() fails, nothing leaves the account
    function test_Fork_SmartAccount_CCIPSend_RevertIf_TokenNotSupportedOnLane() public {
        MockERC20 unsupported = new MockERC20("No Pool", "NOPOOL", 18);
        unsupported.mint(smartAccount, AMOUNT);

        bytes memory data = abi.encodePacked(
            uint256(0), address(0), address(unsupported), AMOUNT, _dstSelector(), receiver, MAX_FEE, false
        );
        _executeThroughEntrypoint(smartAccount, _entry(data));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // The CCIP OnRamp's error, bubbled up from the getFee quote in build()
        assertEq(
            _userOpRevertReason(logs),
            abi.encodeWithSignature("UnsupportedToken(address)", address(unsupported)),
            "router rejects the token"
        );
        assertEq(_ccipSends(logs).length, 0, "no CCIP message");
        assertEq(unsupported.balanceOf(smartAccount), AMOUNT, "tokens untouched");
        assertEq(unsupported.allowance(smartAccount, _srcRouter()), 0, "no allowance granted");
    }

    /// @notice The previous hook produced a different token: the CCIP hook refuses to bridge
    function test_Fork_SmartAccount_CCIPSend_RevertIf_PrevHookTokenMismatch() public {
        deal(_srcToken(), smartAccount, AMOUNT);
        ApproveERC20Hook approveHook = new ApproveERC20Hook();
        address otherToken = ICCIPRouterRamps(_srcRouter()).getWrappedNative();

        ISuperExecutor.ExecutorEntry memory entry = _chainedEntry(
            address(approveHook),
            abi.encodePacked(uint256(0), address(0), otherToken, makeAddr("anySpender"), uint256(600e18), false),
            _hookData(AMOUNT, receiver, MAX_FEE, true)
        );
        _executeThroughEntrypoint(smartAccount, entry);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(
            _userOpRevertReason(logs),
            abi.encodeWithSelector(ApproveAndCCIPSendTokenHook.TOKEN_MISMATCH.selector),
            "token mismatch"
        );
        assertEq(_ccipSends(logs).length, 0, "no CCIP message");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), AMOUNT, "tokens untouched");
    }

    /// @notice The cap is inclusive: `maxNativeFee == quote` sends, and the account pays exactly that
    function test_Fork_SmartAccount_CCIPSend_FeeCapEqualToQuote() public {
        deal(_srcToken(), smartAccount, AMOUNT);
        uint256 fee = _quote(AMOUNT, receiver);
        uint256 nativeBefore = smartAccount.balance + _deposit(smartAccount);

        _executeThroughEntrypoint(smartAccount, _entry(_hookData(AMOUNT, receiver, fee, false)));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertTrue(_userOpSucceeded(logs), "userOp succeeded");

        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), 0, "tokens left the account");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "router allowance reset");
        assertEq(nativeBefore - (smartAccount.balance + _deposit(smartAccount)), fee, "account paid exactly the cap");

        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.feeTokenAmount, fee, "fee");
        assertEq(s.amount, AMOUNT, "amount");

        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(receiver), AMOUNT, "receiver credited on destination");
    }

    /// @notice A real outflow in front: Redeem4626VaultHook measures what the redeem paid out and reports the vault
    ///         asset as its out token, and the CCIP hook (usePrevHookAmount = true) bridges exactly that, leaving
    ///         no dust
    /// @dev The executor nets any ledger fee out of the reported amount before the CCIP hook builds. These shares
    ///      carry no yield, so the fee is zero here; the asserts hold for either case
    function test_Fork_SmartAccount_CCIPSend_UsePrevHookAmount_AfterVaultRedeem() public {
        Mock4626Vault vault = new Mock4626Vault(_srcToken(), "CCIP Fork Vault", "vCCIP");
        deal(_srcToken(), smartAccount, AMOUNT);
        vm.startPrank(smartAccount);
        IERC20(_srcToken()).approve(address(vault), AMOUNT);
        vault.deposit(AMOUNT, smartAccount);
        vm.stopPrank();
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), 0, "precondition: everything is in the vault");

        address feeRecipient = makeAddr("feeRecipient");
        uint256 feeRecipientBefore = IERC20(_srcToken()).balanceOf(feeRecipient);

        bytes memory redeemData = abi.encodePacked(
            _getYieldSourceOracleId(bytes32(bytes(ERC4626_YIELD_SOURCE_ORACLE_KEY)), address(this)),
            address(vault),
            smartAccount,
            AMOUNT,
            false
        );
        // The amount in the CCIP hook's own data (1 wei) must be ignored
        _executeThroughEntrypoint(
            smartAccount, _chainedEntry(redeem4626Hook, redeemData, _hookData(1, receiver, MAX_FEE, true))
        );
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertTrue(_userOpSucceeded(logs), "userOp succeeded");

        uint256 ledgerFee = IERC20(_srcToken()).balanceOf(feeRecipient) - feeRecipientBefore;
        assertEq(vault.balanceOf(smartAccount), 0, "all shares redeemed");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), 0, "no dust left on the account");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "router allowance reset");

        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.amount, AMOUNT - ledgerFee, "bridged what the redeem left on the account");
        assertEq(s.sourceToken, _srcToken(), "source token");
        assertEq(s.tokenReceiver, receiver, "token receiver");

        _relay(logs);
        assertEq(
            IERC20(_dstToken()).balanceOf(receiver), AMOUNT - ledgerFee, "receiver credited with the redeemed amount"
        );
    }

    /// @notice The same chain with yield in the vault: the ledger takes its performance fee out of the redeemed
    ///         amount first, and the CCIP hook bridges the remainder, not the gross amount the redeem paid out
    function test_Fork_SmartAccount_CCIPSend_UsePrevHookAmount_AfterVaultRedeem_NetOfLedgerFee() public {
        CCIPYieldVault vault = new CCIPYieldVault(IERC20(_srcToken()));
        bytes32 oracleId = _getYieldSourceOracleId(bytes32(bytes(ERC4626_YIELD_SOURCE_ORACLE_KEY)), address(this));

        // Deposit through the executor so the ledger records the cost basis
        deal(_srcToken(), smartAccount, AMOUNT);
        vm.prank(smartAccount);
        IERC20(_srcToken()).approve(address(vault), AMOUNT);
        address[] memory hooks = new address[](1);
        hooks[0] = deposit4626Hook;
        bytes[] memory hooksData = new bytes[](1);
        hooksData[0] = abi.encodePacked(oracleId, address(vault), AMOUNT, false);
        _executeThroughEntrypoint(
            smartAccount, ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: hooksData })
        );
        uint256 shares = vault.balanceOf(smartAccount);
        assertGt(shares, 0, "precondition: deposited through the executor");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), 0, "precondition: everything is in the vault");

        // 10% yield: assets donated to the vault raise its share price
        deal(_srcToken(), address(vault), IERC20(_srcToken()).balanceOf(address(vault)) + AMOUNT / 10);
        uint256 redeemed = vault.previewRedeem(shares);
        assertGt(redeemed, AMOUNT, "precondition: the position carries yield");

        address feeRecipient = makeAddr("feeRecipient");
        uint256 feeRecipientBefore = IERC20(_srcToken()).balanceOf(feeRecipient);

        vm.recordLogs();
        bytes memory redeemData = abi.encodePacked(oracleId, address(vault), smartAccount, shares, false);
        _executeThroughEntrypoint(
            smartAccount, _chainedEntry(redeem4626Hook, redeemData, _hookData(1, receiver, MAX_FEE, true))
        );
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertTrue(_userOpSucceeded(logs), "userOp succeeded");

        uint256 ledgerFee = IERC20(_srcToken()).balanceOf(feeRecipient) - feeRecipientBefore;
        assertApproxEqAbs(ledgerFee, (redeemed - AMOUNT) / 100, 1e6, "1% performance fee on the yield");
        assertGt(ledgerFee, 0, "a fee was taken");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), 0, "no dust left on the account");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "router allowance reset");

        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.amount, redeemed - ledgerFee, "bridged the redeemed amount net of the ledger fee");

        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(receiver), redeemed - ledgerFee, "receiver credited net of fee");
    }

    /// @notice A send above the lane's outbound rate-limit capacity reverts in the token pool: nothing leaves
    function test_Fork_SmartAccount_CCIPSend_RevertIf_AboveOutboundRateLimit() public {
        address onRamp = ICCIPRouterRamps(_srcRouter()).getOnRamp(_dstSelector());
        address pool = ICCIPOnRampPools(onRamp).getPoolBySourceToken(_dstSelector(), _srcToken());
        ICCIPPoolRateLimit.TokenBucket memory bucket =
            ICCIPPoolRateLimit(pool).getCurrentOutboundRateLimiterState(_dstSelector());
        assertTrue(bucket.isEnabled, "test precondition: the lane is rate limited");

        uint256 amount = uint256(bucket.capacity) + 1;
        deal(_srcToken(), smartAccount, amount);
        uint256 poolBefore = IERC20(_srcToken()).balanceOf(pool);

        _executeThroughEntrypoint(smartAccount, _entry(_hookData(amount, receiver, MAX_FEE, false)));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(
            _userOpRevertReason(logs),
            abi.encodeWithSignature(
                "TokenMaxCapacityExceeded(uint256,uint256,address)", uint256(bucket.capacity), amount, _srcToken()
            ),
            "the pool's rate limiter rejects the send"
        );
        assertEq(_ccipSends(logs).length, 0, "no CCIP message");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), amount, "tokens untouched");
        assertEq(IERC20(_srcToken()).balanceOf(pool), poolBefore, "pool untouched");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "no dangling allowance");

        // Nothing to deliver
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(receiver), 0, "nothing credited on destination");
    }

    /// @notice The account holds less than `amount`: the router's pull fails, the approvals roll back with it
    function test_Fork_SmartAccount_CCIPSend_FailsIf_AmountAboveBalance() public {
        deal(_srcToken(), smartAccount, AMOUNT - 1);

        _executeThroughEntrypoint(smartAccount, _entry(_hookData(AMOUNT, receiver, MAX_FEE, false)));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertFalse(_userOpSucceeded(logs), "userOp execution failed");
        assertEq(_ccipSends(logs).length, 0, "no CCIP message");
        assertEq(IERC20(_srcToken()).balanceOf(smartAccount), AMOUNT - 1, "tokens untouched");
        assertEq(IERC20(_srcToken()).allowance(smartAccount, _srcRouter()), 0, "no dangling allowance");

        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(receiver), 0, "nothing credited on destination");
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev Delivers the CCIP sends in `logs` that the lane's own OnRamp emitted; leaves the destination fork selected
    function _relay(Vm.Log[] memory logs) internal {
        vm.selectFork(srcFork);
        address onRamp = ICCIPRouterRamps(_srcRouter()).getOnRamp(_dstSelector());
        _deliverCcip(logs, onRamp, dstFork, _dstRouter(), _dstSelector());
    }

    function _hookData(uint256 amount, address to, uint256 maxFee, bool usePrev) internal view returns (bytes memory) {
        return abi.encodePacked(uint256(0), address(0), _srcToken(), amount, _dstSelector(), to, maxFee, usePrev);
    }

    function _entry(bytes memory data) internal view returns (ISuperExecutor.ExecutorEntry memory) {
        address[] memory hooks = new address[](1);
        hooks[0] = address(ccipHook);
        bytes[] memory hooksData = new bytes[](1);
        hooksData[0] = data;
        return ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: hooksData });
    }

    function _chainedEntry(
        address firstHook,
        bytes memory firstData,
        bytes memory ccipData
    )
        internal
        view
        returns (ISuperExecutor.ExecutorEntry memory)
    {
        address[] memory hooks = new address[](2);
        hooks[0] = firstHook;
        hooks[1] = address(ccipHook);
        bytes[] memory hooksData = new bytes[](2);
        hooksData[0] = firstData;
        hooksData[1] = ccipData;
        return ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: hooksData });
    }

    /// @dev Revert reason of the (single) failed userOp in `logs`; reverts if none failed
    function _userOpRevertReason(Vm.Log[] memory logs) internal pure returns (bytes memory) {
        bytes32 topic = keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                (, bool success,,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
                require(!success, "userOp did not fail");
                return _getUserOpRevertReason(logs, logs[i].topics[1]);
            }
        }
        revert("no UserOperationEvent");
    }

    function _quote(uint256 amount, address to) internal view returns (uint256) {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({ token: _srcToken(), amount: amount });
        return IRouterClient(_srcRouter())
            .getFee(
                _dstSelector(),
                Client.EVM2AnyMessage({
                    receiver: abi.encode(to),
                    data: "",
                    tokenAmounts: tokenAmounts,
                    feeToken: address(0),
                    extraArgs: Client._argsToBytes(
                        Client.GenericExtraArgsV2({ gasLimit: 0, allowOutOfOrderExecution: true })
                    )
                })
            );
    }

    function _deposit(address account) internal view returns (uint256) {
        return IEntryPointDeposits(ENTRYPOINT_ADDR).balanceOf(account);
    }

    function _userOpSucceeded(Vm.Log[] memory logs) internal pure returns (bool) {
        bytes32 topic = keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                (, bool success,,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
                return success;
            }
        }
        revert("no UserOperationEvent");
    }
}

/// @notice Ethereum -> Base
contract CCIPSmartAccountEthToBaseFork is CCIPSmartAccountForkBase {
    function _srcRpcKey() internal pure override returns (string memory) {
        return ETHEREUM_RPC_URL_KEY;
    }

    function _srcBlock() internal pure override returns (uint256) {
        return ETH_FORK_BLOCK;
    }

    function _dstRpcKey() internal pure override returns (string memory) {
        return BASE_RPC_URL_KEY;
    }

    function _dstBlock() internal pure override returns (uint256) {
        return BASE_FORK_BLOCK;
    }

    function _srcRouter() internal pure override returns (address) {
        return CCIP_ROUTER_ETH;
    }

    function _dstRouter() internal pure override returns (address) {
        return CCIP_ROUTER_BASE;
    }

    function _srcToken() internal pure override returns (address) {
        return LINK_ETH;
    }

    function _dstToken() internal pure override returns (address) {
        return LINK_BASE;
    }

    function _srcSelector() internal pure override returns (uint64) {
        return CCIP_SELECTOR_ETH;
    }

    function _dstSelector() internal pure override returns (uint64) {
        return CCIP_SELECTOR_BASE;
    }
}

/// @notice Base -> Ethereum
contract CCIPSmartAccountBaseToEthFork is CCIPSmartAccountForkBase {
    function _srcRpcKey() internal pure override returns (string memory) {
        return BASE_RPC_URL_KEY;
    }

    function _srcBlock() internal pure override returns (uint256) {
        return BASE_FORK_BLOCK;
    }

    function _dstRpcKey() internal pure override returns (string memory) {
        return ETHEREUM_RPC_URL_KEY;
    }

    function _dstBlock() internal pure override returns (uint256) {
        return ETH_FORK_BLOCK;
    }

    function _srcRouter() internal pure override returns (address) {
        return CCIP_ROUTER_BASE;
    }

    function _dstRouter() internal pure override returns (address) {
        return CCIP_ROUTER_ETH;
    }

    function _srcToken() internal pure override returns (address) {
        return LINK_BASE;
    }

    function _dstToken() internal pure override returns (address) {
        return LINK_ETH;
    }

    function _srcSelector() internal pure override returns (uint64) {
        return CCIP_SELECTOR_BASE;
    }

    function _dstSelector() internal pure override returns (uint64) {
        return CCIP_SELECTOR_ETH;
    }
}
