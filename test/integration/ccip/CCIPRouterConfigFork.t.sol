// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { DeployV2OtherHooks } from "../../../script/DeployV2OtherHooks.s.sol";

/// @dev The CCIP Router 1.2.0 views these checks use
interface ICCIPRouterView {
    function typeAndVersion() external view returns (string memory);
    function getWrappedNative() external view returns (address);
    function isChainSupported(uint64 chainSelector) external view returns (bool);
}

/// @notice Reads the deploy script's own CCIP router table, so the test checks what would actually be deployed
contract CCIPRouterConfigHarness is DeployV2OtherHooks {
    function loadConfiguration(uint256 env) external {
        _setConfiguration(env, "");
    }

    function ccipRouter(uint64 chainId) external view returns (address) {
        return otherHooksConfiguration.ccipRouters[chainId];
    }
}

/// @title CCIPRouterConfigFork
/// @notice For every chain the deploy config enables ApproveAndCCIPSendTokenHook on, the configured router (the hook's
///         constructor immutable) is a live CCIP Router 1.2.0 with a wrapped native token, and supports a lane to every
///         other enabled chain
/// @dev Forks run at the latest block on purpose: this checks that the configured routers are valid NOW, and fails as
///      soon as Chainlink retires a router or a lane. An unset or unreachable RPC env var falls back to a public RPC.
contract CCIPRouterConfigFork is Test {
    uint256 internal constant ENV_PROD = 0;

    struct ChainCase {
        string name;
        uint64 chainId;
        uint64 ccipSelector;
        string rpcEnv;
        string publicRpc;
    }

    CCIPRouterConfigHarness internal harness;

    function setUp() public {
        harness = new CCIPRouterConfigHarness();
        harness.loadConfiguration(ENV_PROD);
    }

    function test_Fork_CCIPRouters_ConfiguredForEveryEnabledChain() public {
        ChainCase[] memory chains = _chains();

        // Read the table before switching forks: the harness only exists on the starting fork
        address[] memory routers = new address[](chains.length);
        for (uint256 i; i < chains.length; ++i) {
            routers[i] = harness.ccipRouter(chains[i].chainId);
            assertTrue(routers[i] != address(0), string.concat(chains[i].name, ": router configured"));
        }

        for (uint256 i; i < chains.length; ++i) {
            ChainCase memory c = chains[i];
            _selectFork(c);
            assertEq(block.chainid, c.chainId, string.concat(c.name, ": RPC is the right chain"));

            ICCIPRouterView router = ICCIPRouterView(routers[i]);
            assertGt(address(router).code.length, 0, string.concat(c.name, ": router has code"));
            assertEq(router.typeAndVersion(), "Router 1.2.0", string.concat(c.name, ": Router 1.2.0"));
            assertGt(router.getWrappedNative().code.length, 0, string.concat(c.name, ": wrapped native token"));

            for (uint256 j; j < chains.length; ++j) {
                if (i == j) continue;
                assertTrue(
                    router.isChainSupported(chains[j].ccipSelector),
                    string.concat(c.name, " -> ", chains[j].name, ": lane supported")
                );
            }
        }
    }

    /// @dev Forks the chain through the configured RPC and falls back to the public one when that endpoint cannot be
    ///      reached, so a provider outage on one chain does not fail the router check. The chain id assert that
    ///      follows guards either source.
    function _selectFork(ChainCase memory c) internal {
        string memory configured = vm.envOr(c.rpcEnv, string(""));
        if (bytes(configured).length == 0) {
            vm.createSelectFork(c.publicRpc);
            return;
        }
        try vm.createSelectFork(configured) returns (uint256) { }
        catch {
            vm.createSelectFork(c.publicRpc);
        }
    }

    /// @dev Exactly the chains the config enables; a new row there should be added here too
    function test_CCIPRouters_OnlyTheListedChainsAreEnabled() public view {
        ChainCase[] memory chains = _chains();
        uint64[6] memory others = [uint64(10), 56, 137, 146, 4663, 747_474]; // OP, BNB, Polygon, Sonic, RH, Katana
        for (uint256 i; i < others.length; ++i) {
            assertEq(harness.ccipRouter(others[i]), address(0), "chain without a configured CCIP router");
        }
        assertEq(chains.length, 5);
    }

    function _chains() internal pure returns (ChainCase[] memory c) {
        c = new ChainCase[](5);
        c[0] = ChainCase(
            "Ethereum", 1, 5_009_297_550_715_157_269, "ETHEREUM_RPC_URL", "https://ethereum-rpc.publicnode.com"
        );
        c[1] = ChainCase("Base", 8453, 15_971_525_489_660_198_786, "BASE_RPC_URL", "https://mainnet.base.org");
        c[2] = ChainCase(
            "Arbitrum", 42_161, 4_949_039_107_694_359_620, "ARBITRUM_RPC_URL", "https://arb1.arbitrum.io/rpc"
        );
        c[3] = ChainCase(
            "Avalanche", 43_114, 6_433_500_567_565_415_381, "AVALANCHE_RPC_URL", "https://api.avax.network/ext/bc/C/rpc"
        );
        c[4] = ChainCase("Gnosis", 100, 465_200_170_687_744_372, "GNOSIS_RPC_URL", "https://rpc.gnosischain.com");
    }
}
