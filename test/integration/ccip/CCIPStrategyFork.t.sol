// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { Vm } from "forge-std/Vm.sol";

import { ApproveAndCCIPSendTokenHook } from "../../../src/hooks/bridges/ccip/ApproveAndCCIPSendTokenHook.sol";
import { Client } from "../../../src/vendor/bridges/ccip/Client.sol";
import { IRouterClient } from "../../../src/vendor/bridges/ccip/IRouterClient.sol";
import { ApproveERC20Hook } from "../../../src/hooks/tokens/erc20/ApproveERC20Hook.sol";
import { CcipV2Helper } from "@pigeon/ccip-v2/CcipV2Helper.sol";
import { CCIPPigeonRelay, ICCIPRouterRamps } from "./CCIPPigeonRelay.sol";

/// @dev The deployed SuperVaultStrategy (v2-periphery), as far as these tests drive it
interface ICCIPForkStrategy {
    struct ExecuteArgs {
        address[] hooks;
        bytes[] hookCalldata;
        uint256[] expectedAssetsOrSharesOut;
        bytes32[][] globalProofs;
        bytes32[][] strategyProofs;
    }

    error HOOK_VALIDATION_FAILED();
    error MANAGER_NOT_AUTHORIZED();
    error OPERATION_FAILED();

    function executeHooks(ExecuteArgs calldata args) external payable;
}

/// @dev The deployed SuperVaultAggregator: vault creation and the strategy root lifecycle
interface ICCIPForkAggregator {
    struct FeeConfig {
        uint256 performanceFeeBps;
        uint256 managementFeeBps;
        address recipient;
    }

    struct VaultCreationParams {
        address asset;
        string name;
        string symbol;
        address mainManager;
        address[] secondaryManagers;
        uint256 minUpdateInterval;
        uint256 maxStaleness;
        FeeConfig feeConfig;
    }

    function createVault(VaultCreationParams calldata params)
        external
        returns (address superVault, address strategy, address escrow);
    function proposeStrategyHooksRoot(address strategy, bytes32 newRoot) external;
    function executeStrategyHooksRootUpdate(address strategy) external;
    function getHooksRootUpdateTimelock() external view returns (uint256);
    function getStrategyHooksRoot(address strategy) external view returns (bytes32);
}

/// @dev The deployed SuperGovernor, as far as hook registration goes
interface ICCIPForkGovernor {
    function isHookRegistered(address hook) external view returns (bool);
    function registerHook(address hook) external;
    function hasRole(bytes32 role, address account) external view returns (bool);
    function getMinStaleness() external view returns (uint256);
}

/// @title CCIPStrategyForkBase
/// @notice Fork e2e: a SuperVault strategy bridges idle assets to its peer strategy on another chain over CCIP
/// @dev LIVE on both forks: SuperGovernor, SuperVaultAggregator, the SuperVault/Strategy clones `createVault` makes,
///      hook registration (sent from the GOVERNOR_ROLE holder), the strategy root propose/timelock/execute, the CCIP
///      Router 1.2.0, OnRamp 2.0.0 and the token pool. Destination delivery is simulated by pigeon's CcipV2Helper
///      (see CCIPPigeonRelay)
abstract contract CCIPStrategyForkBase is CCIPPigeonRelay {
    uint256 internal constant ETH_FORK_BLOCK = 26_628_000;
    uint256 internal constant BASE_FORK_BLOCK = 70_330_000;

    address internal constant CCIP_ROUTER_ETH = 0x80226fc0Ee2b096224EeAc085Bb9a8cba1146f7D;
    address internal constant CCIP_ROUTER_BASE = 0x881e3A65B4d4a04dD529061dd0071cf975F58bCD;
    uint64 internal constant CCIP_SELECTOR_ETH = 5_009_297_550_715_157_269;
    uint64 internal constant CCIP_SELECTOR_BASE = 15_971_525_489_660_198_786;
    uint64 internal constant CCIP_SELECTOR_ARBITRUM = 4_949_039_107_694_359_620;

    /// @dev LINK, a CCIP-enabled token on both chains (addresses differ per chain)
    address internal constant LINK_ETH = 0x514910771AF9Ca656af840dff83E8264EcF986CA;
    address internal constant LINK_BASE = 0x88Fb150BDc53A65fe94Dea0c9BA0a6dAf8C6e196;

    /// @dev v2-periphery, same addresses on Ethereum and Base
    address internal constant SV_GOVERNOR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;
    address internal constant SV_AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant GOVERNOR_ROLE_HOLDER = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC;

    uint256 internal constant AMOUNT = 1000e18;
    uint256 internal constant MAX_FEE = 0.01 ether;
    uint256 internal constant FEE_BUFFER = 0.001 ether;

    uint256 internal srcFork;
    uint256 internal dstFork;

    ApproveAndCCIPSendTokenHook internal ccipHook;
    address internal manager;
    address internal lp;
    address internal srcVault;
    address internal srcStrategy;
    address internal dstStrategy;

    bytes32[] internal leaves;

    /*//////////////////////////////////////////////////////////////
                              LANE CONFIG
    //////////////////////////////////////////////////////////////*/
    function _srcRpcKey() internal pure virtual returns (string memory);
    function _srcBlock() internal pure virtual returns (uint256);
    function _dstRpcKey() internal pure virtual returns (string memory);
    function _dstBlock() internal pure virtual returns (uint256);
    function _srcRouter() internal pure virtual returns (address);
    function _dstRouter() internal pure virtual returns (address);
    function _srcToken() internal pure virtual returns (address);
    function _dstToken() internal pure virtual returns (address);
    function _srcSelector() internal pure virtual returns (uint64);
    function _dstSelector() internal pure virtual returns (uint64);

    function setUp() public {
        manager = makeAddr("manager");
        lp = makeAddr("lp");

        // Peer strategy on the destination chain
        dstFork = vm.createSelectFork(vm.envString(_dstRpcKey()), _dstBlock());
        _deployCcipHelper();
        (, dstStrategy) = _createVault(_dstToken());

        // Source strategy, its CCIP hook and root
        srcFork = vm.createSelectFork(vm.envString(_srcRpcKey()), _srcBlock());
        (srcVault, srcStrategy) = _createVault(_srcToken());

        ccipHook = new ApproveAndCCIPSendTokenHook(_srcRouter());
        _registerHook(address(ccipHook));

        leaves.push(_leaf(address(ccipHook), ccipHook.inspect(_hookData(AMOUNT, dstStrategy, _dstSelector(), MAX_FEE))));
        leaves.push(keccak256("unrelated leaf"));
        _proposeAndExecuteRoot(srcStrategy, _root(leaves));

        // An LP deposits into the source vault; the assets sit idle on the strategy
        deal(_srcToken(), lp, AMOUNT);
        vm.startPrank(lp);
        IERC20(_srcToken()).approve(srcVault, AMOUNT);
        IERC4626(srcVault).deposit(AMOUNT, lp);
        vm.stopPrank();
        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), AMOUNT, "idle assets on strategy");

        vm.deal(manager, 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                                 TESTS
    //////////////////////////////////////////////////////////////*/

    function test_Fork_Strategy_CCIPSend_ToPeerStrategy() public {
        uint256 fee = _quote(AMOUNT, dstStrategy);
        uint256 strategyNativeBefore = srcStrategy.balance;

        vm.recordLogs();
        _execute(_hookData(AMOUNT, dstStrategy, _dstSelector(), MAX_FEE), fee + FEE_BUFFER);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // Source side
        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), 0, "idle assets left the strategy");
        assertEq(IERC20(_srcToken()).allowance(srcStrategy, _srcRouter()), 0, "router allowance reset");
        assertEq(srcStrategy.balance - strategyNativeBefore, FEE_BUFFER, "hook paid exactly the quote, surplus stays");

        // Message
        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.sender, srcStrategy, "sender is the source strategy");
        assertEq(s.receiver, dstStrategy, "receiver is the peer strategy");
        assertEq(s.tokenReceiver, dstStrategy, "token receiver is the peer strategy");
        assertEq(s.sourceChainSelector, _srcSelector(), "source selector");
        assertEq(s.destChainSelector, _dstSelector(), "dest selector");
        assertEq(s.sourceToken, _srcToken(), "source token");
        assertEq(s.destToken, _dstToken(), "dest token");
        assertEq(s.amount, AMOUNT, "amount");
        assertEq(s.feeToken, ICCIPRouterRamps(_srcRouter()).getWrappedNative(), "native fee");
        assertEq(s.feeTokenAmount, fee, "fee");
        assertEq(s.data.length, 0, "no payload");
        assertEq(s.ccipReceiveGasLimit, 0, "no callback");

        // Destination side (simulated: pigeon credits tokenReceiver; the message checks above are the proof)
        uint256 peerBefore = _balanceOn(dstFork, _dstToken(), dstStrategy);
        _relay(logs);
        assertTrue(
            ICCIPRouterRamps(_dstRouter()).isOffRamp(_srcSelector(), s.offRamp),
            "message addressed to an OffRamp registered on the destination router"
        );
        assertEq(IERC20(_dstToken()).balanceOf(dstStrategy), peerBefore + AMOUNT, "peer strategy credited");
    }

    /// @notice The amount is not leaf material: a partial send under the same leaf works
    function test_Fork_Strategy_CCIPSend_PartialAmountSameLeaf() public {
        uint256 part = AMOUNT / 4;
        uint256 fee = _quote(part, dstStrategy);
        vm.recordLogs();
        _execute(_hookData(part, dstStrategy, _dstSelector(), MAX_FEE), fee);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), AMOUNT - part, "only the part left");
        assertEq(IERC20(_srcToken()).allowance(srcStrategy, _srcRouter()), 0, "router allowance reset");
        assertEq(_singleCcipSend(logs).amount, part, "message carries the part");

        uint256 peerBefore = _balanceOn(dstFork, _dstToken(), dstStrategy);
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(dstStrategy), peerBefore + part, "peer strategy credited the part");
    }

    function test_Fork_Strategy_CCIPSend_RevertIf_ReceiverNotInLeaf() public {
        bytes memory data = _hookData(AMOUNT, makeAddr("attacker"), _dstSelector(), MAX_FEE);
        vm.expectRevert(ICCIPForkStrategy.HOOK_VALIDATION_FAILED.selector);
        _execute(data, MAX_FEE);
        _assertNothingLeft();
    }

    function test_Fork_Strategy_CCIPSend_RevertIf_ChainNotInLeaf() public {
        bytes memory data = _hookData(AMOUNT, dstStrategy, CCIP_SELECTOR_ARBITRUM, MAX_FEE);
        vm.expectRevert(ICCIPForkStrategy.HOOK_VALIDATION_FAILED.selector);
        _execute(data, MAX_FEE);
        _assertNothingLeft();
    }

    function test_Fork_Strategy_CCIPSend_RevertIf_FeeAboveCap() public {
        uint256 fee = _quote(AMOUNT, dstStrategy);
        bytes memory data = _hookData(AMOUNT, dstStrategy, _dstSelector(), fee - 1);
        vm.expectRevert(abi.encodeWithSelector(ApproveAndCCIPSendTokenHook.FEE_EXCEEDS_MAX.selector, fee, fee - 1));
        _execute(data, fee);
        _assertNothingLeft();
    }

    function test_Fork_Strategy_CCIPSend_RevertIf_ValueBelowFee() public {
        uint256 fee = _quote(AMOUNT, dstStrategy);
        assertEq(srcStrategy.balance, 0, "precondition: no native float on the strategy");
        bytes memory data = _hookData(AMOUNT, dstStrategy, _dstSelector(), MAX_FEE);
        vm.expectRevert(ICCIPForkStrategy.OPERATION_FAILED.selector);
        _execute(data, fee - 1);
    }

    function test_Fork_Strategy_CCIPSend_RevertIf_NotManager() public {
        bytes memory data = _hookData(AMOUNT, dstStrategy, _dstSelector(), MAX_FEE);
        address stranger = makeAddr("stranger");
        vm.deal(stranger, 1 ether);
        vm.prank(stranger);
        vm.expectRevert(ICCIPForkStrategy.MANAGER_NOT_AUTHORIZED.selector);
        ICCIPForkStrategy(srcStrategy).executeHooks{ value: MAX_FEE }(_args(data));
    }

    /// @notice The token is leaf material: the same receiver and chain with another token is rejected
    function test_Fork_Strategy_CCIPSend_RevertIf_TokenNotInLeaf() public {
        address otherToken = ICCIPRouterRamps(_srcRouter()).getWrappedNative();
        bytes memory data =
            abi.encodePacked(uint256(0), address(0), otherToken, AMOUNT, _dstSelector(), dstStrategy, MAX_FEE, false);
        vm.expectRevert(ICCIPForkStrategy.HOOK_VALIDATION_FAILED.selector);
        _execute(data, MAX_FEE);
        _assertNothingLeft();
    }

    /// @notice The cap is inclusive, and with `msg.value == quote` the manager pays exactly the quote and no native
    ///         stays on the strategy
    function test_Fork_Strategy_CCIPSend_FeeCapEqualToQuote_ManagerPaysExactly() public {
        uint256 fee = _quote(AMOUNT, dstStrategy);
        uint256 managerBefore = manager.balance;

        vm.recordLogs();
        _execute(_hookData(AMOUNT, dstStrategy, _dstSelector(), fee), fee);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(managerBefore - manager.balance, fee, "manager paid exactly the quote");
        assertEq(srcStrategy.balance, 0, "no native left on the strategy");
        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), 0, "idle assets left the strategy");
        assertEq(_singleCcipSend(logs).feeTokenAmount, fee, "fee");

        uint256 peerBefore = _balanceOn(dstFork, _dstToken(), dstStrategy);
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(dstStrategy), peerBefore + AMOUNT, "peer strategy credited");
    }

    /// @notice Where an overpaid `msg.value` goes: it is not refunded to the manager, it stays on the strategy, and
    ///         the next send spends it (here with `msg.value == 0`)
    function test_Fork_Strategy_CCIPSend_SurplusStaysOnStrategyAndPaysNextSend() public {
        uint256 half = AMOUNT / 2;
        uint256 fee = _quote(half, dstStrategy);
        uint256 managerBefore = manager.balance;
        bytes memory data = _hookData(half, dstStrategy, _dstSelector(), MAX_FEE);

        vm.recordLogs();
        _execute(data, 2 * fee);
        assertEq(managerBefore - manager.balance, 2 * fee, "manager is not refunded the surplus");
        assertEq(srcStrategy.balance, fee, "surplus stays on the strategy");

        assertEq(_quote(half, dstStrategy), fee, "test precondition: same quote for the second half");
        _execute(data, 0);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(managerBefore - manager.balance, 2 * fee, "second send cost the manager nothing");
        assertEq(srcStrategy.balance, 0, "second send was paid from the strategy's native balance");
        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), 0, "both halves sent");
        assertEq(IERC20(_srcToken()).allowance(srcStrategy, _srcRouter()), 0, "router allowance reset");

        CcipV2Helper.Message[] memory sends = _ccipSends(logs);
        assertEq(sends.length, 2, "two CCIP messages");
        for (uint256 i; i < 2; ++i) {
            assertEq(sends[i].sender, srcStrategy, "sender is the source strategy");
            assertEq(sends[i].tokenReceiver, dstStrategy, "token receiver is the peer strategy");
            assertEq(sends[i].amount, half, "half per message");
            assertEq(sends[i].feeTokenAmount, fee, "each message paid its quote");
        }

        uint256 peerBefore = _balanceOn(dstFork, _dstToken(), dstStrategy);
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(dstStrategy), peerBefore + AMOUNT, "peer credited with both halves");
    }

    /// @notice Two hooks in one `executeHooks`, each proved against the strategy root: the CCIP hook bridges the
    ///         previous hook's amount, not the amount in its own data
    function test_Fork_Strategy_CCIPSend_UsePrevHookAmount_ChainedAfterApproveHook() public {
        uint256 prevAmount = 400e18;
        ICCIPForkStrategy.ExecuteArgs memory a = _chainedAfterApprove(_srcToken(), prevAmount);
        uint256 fee = _quote(prevAmount, dstStrategy);

        vm.recordLogs();
        vm.prank(manager);
        ICCIPForkStrategy(srcStrategy).executeHooks{ value: fee }(a);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), AMOUNT - prevAmount, "only the prev amount left");
        assertEq(IERC20(_srcToken()).allowance(srcStrategy, _srcRouter()), 0, "router allowance reset");
        assertEq(srcStrategy.balance, 0, "fee was the quote for the prev amount");

        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.amount, prevAmount, "bridged the previous hook's amount");
        assertEq(s.tokenReceiver, dstStrategy, "token receiver is the peer strategy");

        uint256 peerBefore = _balanceOn(dstFork, _dstToken(), dstStrategy);
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(dstStrategy), peerBefore + prevAmount, "peer credited the prev amount");
    }

    /// @notice The previous hook produced another token: the CCIP hook refuses, the whole call reverts
    function test_Fork_Strategy_CCIPSend_RevertIf_PrevHookTokenMismatch() public {
        ICCIPForkStrategy.ExecuteArgs memory a =
            _chainedAfterApprove(ICCIPRouterRamps(_srcRouter()).getWrappedNative(), 400e18);

        vm.prank(manager);
        vm.expectRevert(ApproveAndCCIPSendTokenHook.TOKEN_MISMATCH.selector);
        ICCIPForkStrategy(srcStrategy).executeHooks{ value: MAX_FEE }(a);
        _assertNothingLeft();
    }

    /// @notice Round trip: the source strategy bridges to its peer, and the peer strategy bridges the same amount
    ///         back through its own hook and root on the other chain
    function test_Fork_Strategy_CCIPSend_RoundTrip_PeerSendsBack() public {
        // Leg 1: source strategy -> peer strategy
        uint256 fee = _quote(AMOUNT, dstStrategy);
        vm.recordLogs();
        _execute(_hookData(AMOUNT, dstStrategy, _dstSelector(), MAX_FEE), fee);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), 0, "leg 1: idle assets left the source strategy");

        uint256 peerBefore = _balanceOn(dstFork, _dstToken(), dstStrategy);
        _relay(logs);
        assertEq(IERC20(_dstToken()).balanceOf(dstStrategy), peerBefore + AMOUNT, "leg 1: peer strategy credited");

        // Leg 2, on the peer's chain: its own hook (that chain's router), registration and strategy root
        ApproveAndCCIPSendTokenHook backHook = new ApproveAndCCIPSendTokenHook(_dstRouter());
        _registerHook(address(backHook));
        bytes memory backData = abi.encodePacked(
            uint256(0), address(0), _dstToken(), AMOUNT, _srcSelector(), srcStrategy, MAX_FEE, false
        );
        bytes32[] memory backLeaves = new bytes32[](2);
        backLeaves[0] = _leaf(address(backHook), backHook.inspect(backData));
        backLeaves[1] = keccak256("unrelated leaf");
        _proposeAndExecuteRoot(dstStrategy, _root(backLeaves));

        uint256 backFee = _quoteOn(_dstRouter(), _dstToken(), _srcSelector(), AMOUNT, srcStrategy);
        vm.deal(manager, backFee);
        vm.recordLogs();
        vm.prank(manager);
        ICCIPForkStrategy(dstStrategy).executeHooks{ value: backFee }(
            _singleArgs(address(backHook), backData, backLeaves[1])
        );
        logs = vm.getRecordedLogs();

        assertEq(IERC20(_dstToken()).balanceOf(dstStrategy), peerBefore, "leg 2: the amount left the peer strategy");
        assertEq(IERC20(_dstToken()).allowance(dstStrategy, _dstRouter()), 0, "leg 2: router allowance reset");
        assertEq(dstStrategy.balance, 0, "leg 2: hook paid exactly the quote");
        assertEq(manager.balance, 0, "leg 2: manager paid exactly the quote");

        CcipV2Helper.Message memory back = _singleCcipSend(logs);
        assertEq(back.sender, dstStrategy, "leg 2: sender is the peer strategy");
        assertEq(back.tokenReceiver, srcStrategy, "leg 2: token receiver is the source strategy");
        assertEq(back.sourceChainSelector, _dstSelector(), "leg 2: source selector");
        assertEq(back.destChainSelector, _srcSelector(), "leg 2: dest selector");
        assertEq(back.sourceToken, _dstToken(), "leg 2: source token");
        assertEq(back.destToken, _srcToken(), "leg 2: dest token");
        assertEq(back.amount, AMOUNT, "leg 2: amount");
        assertEq(back.feeTokenAmount, backFee, "leg 2: fee");

        address backOnRamp = ICCIPRouterRamps(_dstRouter()).getOnRamp(_srcSelector());
        _deliverCcip(logs, backOnRamp, srcFork, _srcRouter(), _srcSelector());
        assertEq(
            IERC20(_srcToken()).balanceOf(srcStrategy), AMOUNT, "round trip: source strategy holds the amount again"
        );
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    function _execute(bytes memory data, uint256 value) internal {
        vm.prank(manager);
        ICCIPForkStrategy(srcStrategy).executeHooks{ value: value }(_args(data));
    }

    /// @dev Delivers the CCIP sends in `logs` that the lane's own OnRamp emitted; leaves the destination fork selected
    function _relay(Vm.Log[] memory logs) internal {
        vm.selectFork(srcFork);
        address onRamp = ICCIPRouterRamps(_srcRouter()).getOnRamp(_dstSelector());
        _deliverCcip(logs, onRamp, dstFork, _dstRouter(), _dstSelector());
    }

    /// @dev After a reverted send: the idle assets, the allowance and the manager's native balance are untouched
    function _assertNothingLeft() internal view {
        assertEq(IERC20(_srcToken()).balanceOf(srcStrategy), AMOUNT, "idle assets untouched");
        assertEq(IERC20(_srcToken()).allowance(srcStrategy, _srcRouter()), 0, "no allowance granted");
        assertEq(srcStrategy.balance, 0, "no native left on the strategy");
        assertEq(manager.balance, 1 ether, "manager's native untouched");
    }

    /// @dev One hook, proved against a two-leaf root by its sibling leaf
    function _singleArgs(
        address hook,
        bytes memory data,
        bytes32 sibling
    )
        internal
        pure
        returns (ICCIPForkStrategy.ExecuteArgs memory a)
    {
        a.hooks = new address[](1);
        a.hooks[0] = hook;
        a.hookCalldata = new bytes[](1);
        a.hookCalldata[0] = data;
        a.expectedAssetsOrSharesOut = new uint256[](1);
        a.globalProofs = new bytes32[][](1);
        a.strategyProofs = new bytes32[][](1);
        a.strategyProofs[0] = new bytes32[](1);
        a.strategyProofs[0][0] = sibling;
    }

    /// @dev Installs a root that allows ApproveERC20Hook(`approveToken`) followed by the CCIP send to the peer, and
    ///      returns the two-hook call: the CCIP hook takes its amount from the approve hook (usePrevHookAmount)
    function _chainedAfterApprove(
        address approveToken,
        uint256 prevAmount
    )
        internal
        returns (ICCIPForkStrategy.ExecuteArgs memory a)
    {
        ApproveERC20Hook approveHook = new ApproveERC20Hook();
        _registerHook(address(approveHook));

        a.hooks = new address[](2);
        a.hooks[0] = address(approveHook);
        a.hooks[1] = address(ccipHook);
        a.hookCalldata = new bytes[](2);
        a.hookCalldata[0] =
            abi.encodePacked(uint256(0), address(0), approveToken, makeAddr("anySpender"), prevAmount, false);
        // The amount in the CCIP hook's own data (1 wei) must be ignored
        a.hookCalldata[1] = abi.encodePacked(
            uint256(0), address(0), _srcToken(), uint256(1), _dstSelector(), dstStrategy, MAX_FEE, true
        );

        bytes32[] memory l = new bytes32[](2);
        l[0] = _leaf(address(approveHook), approveHook.inspect(a.hookCalldata[0]));
        l[1] = _leaf(address(ccipHook), ccipHook.inspect(a.hookCalldata[1]));
        assertEq(l[1], leaves[0], "amount and usePrevHookAmount are not leaf material");
        _proposeAndExecuteRoot(srcStrategy, _root(l));

        a.expectedAssetsOrSharesOut = new uint256[](2);
        a.globalProofs = new bytes32[][](2);
        a.strategyProofs = new bytes32[][](2);
        a.strategyProofs[0] = new bytes32[](1);
        a.strategyProofs[0][0] = l[1];
        a.strategyProofs[1] = new bytes32[](1);
        a.strategyProofs[1][0] = l[0];
    }

    function _args(bytes memory data) internal view returns (ICCIPForkStrategy.ExecuteArgs memory) {
        return _singleArgs(address(ccipHook), data, leaves[1]);
    }

    function _hookData(
        uint256 amount,
        address to,
        uint64 selector,
        uint256 maxFee
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(uint256(0), address(0), _srcToken(), amount, selector, to, maxFee, false);
    }

    function _quote(uint256 amount, address to) internal view returns (uint256) {
        return _quoteOn(_srcRouter(), _srcToken(), _dstSelector(), amount, to);
    }

    /// @dev The router's quote for the message the hook builds, on the selected fork
    function _quoteOn(
        address router,
        address token,
        uint64 selector,
        uint256 amount,
        address to
    )
        internal
        view
        returns (uint256)
    {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({ token: token, amount: amount });
        return IRouterClient(router)
            .getFee(
                selector,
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

    function _balanceOn(uint256 fork, address token, address who) internal returns (uint256 bal) {
        uint256 active = vm.activeFork();
        vm.selectFork(fork);
        bal = IERC20(token).balanceOf(who);
        vm.selectFork(active);
    }

    function _createVault(address asset) internal returns (address vault, address strategy) {
        uint256 minStaleness = ICCIPForkGovernor(SV_GOVERNOR).getMinStaleness();
        (vault, strategy,) = ICCIPForkAggregator(SV_AGGREGATOR)
            .createVault(
                ICCIPForkAggregator.VaultCreationParams({
                    asset: asset,
                    name: "CCIP Fork Vault",
                    symbol: "svCCIP",
                    mainManager: manager,
                    secondaryManagers: new address[](0),
                    minUpdateInterval: 0,
                    maxStaleness: minStaleness > 1 days ? minStaleness : 1 days,
                    feeConfig: ICCIPForkAggregator.FeeConfig({
                        performanceFeeBps: 0, managementFeeBps: 0, recipient: makeAddr("fees")
                    })
                })
            );
    }

    /// @dev Hook registration as governance would do it, from the address holding GOVERNOR_ROLE
    function _registerHook(address hook) internal {
        ICCIPForkGovernor gov = ICCIPForkGovernor(SV_GOVERNOR);
        assertTrue(gov.hasRole(keccak256("GOVERNOR_ROLE"), GOVERNOR_ROLE_HOLDER), "role holder drift");
        vm.prank(GOVERNOR_ROLE_HOLDER);
        gov.registerHook(hook);
        assertTrue(gov.isHookRegistered(hook), "registered");
    }

    /// @dev The real root lifecycle on the selected fork: the manager proposes, the timelock passes, anyone executes
    function _proposeAndExecuteRoot(address strategy, bytes32 root) internal {
        ICCIPForkAggregator agg = ICCIPForkAggregator(SV_AGGREGATOR);
        vm.prank(manager);
        agg.proposeStrategyHooksRoot(strategy, root);
        vm.warp(block.timestamp + agg.getHooksRootUpdateTimelock() + 1);
        agg.executeStrategyHooksRootUpdate(strategy);
        assertEq(agg.getStrategyHooksRoot(strategy), root, "root installed");
    }

    /// @dev == SuperVaultAggregator._createLeaf
    function _leaf(address hook, bytes memory args) internal pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(hook, args))));
    }

    /// @dev Two-leaf sorted-pair root (OpenZeppelin MerkleProof)
    function _root(bytes32[] memory l) internal pure returns (bytes32) {
        return l[0] < l[1] ? keccak256(abi.encodePacked(l[0], l[1])) : keccak256(abi.encodePacked(l[1], l[0]));
    }
}

/// @notice Ethereum strategy -> Base peer strategy
contract CCIPStrategyEthToBaseFork is CCIPStrategyForkBase {
    function _srcRpcKey() internal pure override returns (string memory) {
        return "ETHEREUM_RPC_URL";
    }

    function _srcBlock() internal pure override returns (uint256) {
        return ETH_FORK_BLOCK;
    }

    function _dstRpcKey() internal pure override returns (string memory) {
        return "BASE_RPC_URL";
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

/// @notice Base strategy -> Ethereum peer strategy
contract CCIPStrategyBaseToEthFork is CCIPStrategyForkBase {
    function _srcRpcKey() internal pure override returns (string memory) {
        return "BASE_RPC_URL";
    }

    function _srcBlock() internal pure override returns (uint256) {
        return BASE_FORK_BLOCK;
    }

    function _dstRpcKey() internal pure override returns (string memory) {
        return "ETHEREUM_RPC_URL";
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
