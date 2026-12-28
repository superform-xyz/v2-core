// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { CCIPSmartAccountForkBase } from "./CCIPSmartAccountFork.t.sol";

interface ICCIPRouterVersion {
    function typeAndVersion() external view returns (string memory);
}

/// @notice Ethereum -> Linea: the smart-account suite on a third lane, with a destination router and token the
///         Ethereum <-> Base suites never touch
/// @dev The hook is lane-agnostic (the lane is the selector in the hook data), so this runs the whole inherited
///      suite. LINK's Ethereum pool has no lane to Arbitrum, Avalanche or Gnosis, which is why the extra lane is
///      Linea. The destination fork runs at the latest block and falls back to a public RPC when LINEA_RPC_URL is
///      unset; the source side stays pinned
contract CCIPSmartAccountEthToLineaFork is CCIPSmartAccountForkBase {
    address internal constant CCIP_ROUTER_LINEA = 0x549FEB73F2348F6cD99b9fc8c69252034897f06C;
    uint64 internal constant CCIP_SELECTOR_LINEA = 4_627_098_889_531_055_414;
    address internal constant LINK_LINEA = 0xa18152629128738a5c081eb226335FEd4B9C95e9;

    function _createDstFork() internal override returns (uint256 fork) {
        fork = vm.createSelectFork(vm.envOr("LINEA_RPC_URL", string("https://rpc.linea.build")));
        assertEq(block.chainid, 59_144, "RPC is Linea");
        assertEq(ICCIPRouterVersion(CCIP_ROUTER_LINEA).typeAndVersion(), "Router 1.2.0", "Linea CCIP router");
    }

    function _srcRpcKey() internal pure override returns (string memory) {
        return ETHEREUM_RPC_URL_KEY;
    }

    function _srcBlock() internal pure override returns (uint256) {
        return ETH_FORK_BLOCK;
    }

    /// @dev Unused: `_createDstFork` is overridden
    function _dstRpcKey() internal pure override returns (string memory) {
        return "LINEA_RPC_URL";
    }

    /// @dev Unused: the destination fork runs at the latest block
    function _dstBlock() internal pure override returns (uint256) {
        return 0;
    }

    function _srcRouter() internal pure override returns (address) {
        return CCIP_ROUTER_ETH;
    }

    function _dstRouter() internal pure override returns (address) {
        return CCIP_ROUTER_LINEA;
    }

    function _srcToken() internal pure override returns (address) {
        return LINK_ETH;
    }

    function _dstToken() internal pure override returns (address) {
        return LINK_LINEA;
    }

    function _srcSelector() internal pure override returns (uint64) {
        return CCIP_SELECTOR_ETH;
    }

    function _dstSelector() internal pure override returns (uint64) {
        return CCIP_SELECTOR_LINEA;
    }
}
