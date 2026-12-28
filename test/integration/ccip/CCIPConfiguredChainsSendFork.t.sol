// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { Execution } from "modulekit/accounts/common/interfaces/IERC7579Account.sol";
import { Vm } from "forge-std/Vm.sol";
import { CcipV2Helper } from "@pigeon/ccip-v2/CcipV2Helper.sol";

import { ApproveAndCCIPSendTokenHook } from "../../../src/hooks/bridges/ccip/ApproveAndCCIPSendTokenHook.sol";
import { Client } from "../../../src/vendor/bridges/ccip/Client.sol";
import { IRouterClient } from "../../../src/vendor/bridges/ccip/IRouterClient.sol";
import { CCIPPigeonRelay, ICCIPRouterRamps } from "./CCIPPigeonRelay.sol";
import { CCIPRouterConfigHarness } from "./CCIPRouterConfigFork.t.sol";

/// @title CCIPConfiguredChainsSendFork
/// @notice An executed send through ApproveAndCCIPSendTokenHook from each chain the deploy config enables and the
///         Ethereum <-> Base suites do not start from: Arbitrum, Avalanche and Gnosis. Each sends GHO to Ethereum
///         and to Base through the router the deploy script would give the hook
/// @dev The account runs the hook's own executions (pre, approve 0, approve, ccipSend, approve 0, post), so the
///      Router, OnRamp and GHO token pool of each chain are real. No smart account or strategy is involved: those
///      paths do not depend on the chain and are covered by the Ethereum <-> Base suites. Nothing is delivered
///      here; the message the OnRamp emitted is checked instead, including the destination token the lane maps
///      GHO to.
///      Forks run at the latest block, like CCIPRouterConfigFork: the point is that a send works on these lanes
///      NOW. An unset or unreachable RPC env var falls back to a public RPC
contract CCIPConfiguredChainsSendFork is CCIPPigeonRelay {
    uint256 internal constant ENV_PROD = 0;
    uint256 internal constant AMOUNT = 1000e18;

    uint64 internal constant CCIP_SELECTOR_ETH = 5_009_297_550_715_157_269;
    uint64 internal constant CCIP_SELECTOR_BASE = 15_971_525_489_660_198_786;
    address internal constant GHO_ETH = 0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f;
    address internal constant GHO_BASE = 0x6Bb7a212910682DCFdbd5BCBb3e28FB4E8da10Ee;

    struct Source {
        string name;
        uint64 chainId;
        uint64 selector;
        string rpcEnv;
        string publicRpc;
        address gho;
    }

    CCIPRouterConfigHarness internal harness;
    address internal account = makeAddr("account");
    address internal receiver = makeAddr("dstReceiver");

    function setUp() public {
        harness = new CCIPRouterConfigHarness();
        harness.loadConfiguration(ENV_PROD);
    }

    function test_Fork_CCIPSend_FromArbitrum_ToEthereumAndBase() public {
        _sendFrom(
            Source({
                name: "Arbitrum",
                chainId: 42_161,
                selector: 4_949_039_107_694_359_620,
                rpcEnv: "ARBITRUM_RPC_URL",
                publicRpc: "https://arb1.arbitrum.io/rpc",
                gho: 0x7dfF72693f6A4149b17e7C6314655f6A9F7c8B33
            })
        );
    }

    function test_Fork_CCIPSend_FromAvalanche_ToEthereumAndBase() public {
        _sendFrom(
            Source({
                name: "Avalanche",
                chainId: 43_114,
                selector: 6_433_500_567_565_415_381,
                rpcEnv: "AVALANCHE_RPC_URL",
                publicRpc: "https://api.avax.network/ext/bc/C/rpc",
                gho: 0xfc421aD3C883Bf9E7C4f42dE845C4e4405799e73
            })
        );
    }

    function test_Fork_CCIPSend_FromGnosis_ToEthereumAndBase() public {
        _sendFrom(
            Source({
                name: "Gnosis",
                chainId: 100,
                selector: 465_200_170_687_744_372,
                rpcEnv: "GNOSIS_RPC_URL",
                publicRpc: "https://rpc.gnosischain.com",
                gho: 0xfc421aD3C883Bf9E7C4f42dE845C4e4405799e73
            })
        );
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/
    function _sendFrom(Source memory src) internal {
        // Read the table before switching forks: the harness only exists on the starting fork
        address router = harness.ccipRouter(src.chainId);
        assertTrue(router != address(0), string.concat(src.name, ": router configured"));

        _selectFork(src);
        assertEq(block.chainid, src.chainId, string.concat(src.name, ": RPC is the right chain"));
        _deployCcipHelper();

        deal(src.gho, account, 2 * AMOUNT);
        _send(src, router, CCIP_SELECTOR_ETH, GHO_ETH);
        _send(src, router, CCIP_SELECTOR_BASE, GHO_BASE);
        assertEq(IERC20(src.gho).balanceOf(account), 0, string.concat(src.name, ": both sends left the account"));
    }

    /// @dev One hook per send: outside an executor nothing resets the hook's per-transaction execution state, and
    ///      a whole test is one transaction
    function _send(Source memory src, address router, uint64 dstSelector, address dstToken) internal {
        ApproveAndCCIPSendTokenHook hook = new ApproveAndCCIPSendTokenHook(router);
        uint256 fee = _quote(router, src.gho, dstSelector);
        assertGt(fee, 0, string.concat(src.name, ": fee quoted"));
        vm.deal(account, fee);

        // A cap one wei under the quote refuses the send before anything moves
        vm.expectRevert(abi.encodeWithSelector(ApproveAndCCIPSendTokenHook.FEE_EXCEEDS_MAX.selector, fee, fee - 1));
        hook.build(address(0), account, _hookData(src.gho, dstSelector, fee - 1));

        uint256 tokenBefore = IERC20(src.gho).balanceOf(account);
        Execution[] memory executions = hook.build(address(0), account, _hookData(src.gho, dstSelector, fee));
        vm.recordLogs();
        for (uint256 i; i < executions.length; ++i) {
            vm.prank(account);
            (bool ok,) = executions[i].target.call{ value: executions[i].value }(executions[i].callData);
            assertTrue(ok, string.concat(src.name, ": execution succeeded"));
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(tokenBefore - IERC20(src.gho).balanceOf(account), AMOUNT, string.concat(src.name, ": GHO sent"));
        assertEq(IERC20(src.gho).allowance(account, router), 0, string.concat(src.name, ": router allowance reset"));
        assertEq(account.balance, 0, string.concat(src.name, ": paid exactly the quoted fee"));

        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.sourceChainSelector, src.selector, string.concat(src.name, ": source selector"));
        assertEq(s.destChainSelector, dstSelector, string.concat(src.name, ": destination selector"));
        assertEq(s.sender, account, string.concat(src.name, ": sender"));
        assertEq(s.tokenReceiver, receiver, string.concat(src.name, ": token receiver"));
        assertEq(s.sourceToken, src.gho, string.concat(src.name, ": source token"));
        assertEq(s.destToken, dstToken, string.concat(src.name, ": the lane maps GHO to the destination GHO"));
        assertEq(s.amount, AMOUNT, string.concat(src.name, ": amount"));
        assertEq(s.feeTokenAmount, fee, string.concat(src.name, ": message paid its quote"));
        assertTrue(
            _emittedBy(logs, ICCIPRouterRamps(router).getOnRamp(dstSelector)),
            string.concat(src.name, ": emitted by the lane's OnRamp")
        );
    }

    function _emittedBy(Vm.Log[] memory logs, address onRamp) internal view returns (bool) {
        bytes32 topic = ccipHelper.CCIP_MESSAGE_SENT_SELECTOR();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) return logs[i].emitter == onRamp;
        }
        return false;
    }

    function _hookData(address token, uint64 dstSelector, uint256 maxFee) internal view returns (bytes memory) {
        return abi.encodePacked(uint256(0), address(0), token, AMOUNT, dstSelector, receiver, maxFee, false);
    }

    /// @dev The router's quote for the message the hook builds, on the selected fork
    function _quote(address router, address token, uint64 dstSelector) internal view returns (uint256) {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({ token: token, amount: AMOUNT });
        return IRouterClient(router)
            .getFee(
                dstSelector,
                Client.EVM2AnyMessage({
                    receiver: abi.encode(receiver),
                    data: "",
                    tokenAmounts: tokenAmounts,
                    feeToken: address(0),
                    extraArgs: Client._argsToBytes(
                        Client.GenericExtraArgsV2({ gasLimit: 0, allowOutOfOrderExecution: true })
                    )
                })
            );
    }

    /// @dev Forks the chain through the configured RPC and falls back to the public one when that endpoint is unset
    ///      or cannot be reached. The chain id assert that follows guards either source
    function _selectFork(Source memory src) internal {
        string memory configured = vm.envOr(src.rpcEnv, string(""));
        if (bytes(configured).length == 0) {
            vm.createSelectFork(src.publicRpc);
            return;
        }
        try vm.createSelectFork(configured) returns (uint256) { }
        catch {
            vm.createSelectFork(src.publicRpc);
        }
    }
}
