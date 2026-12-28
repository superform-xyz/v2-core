// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";
import { CcipV2Helper } from "@pigeon/ccip-v2/CcipV2Helper.sol";

/// @dev The CCIP Router 1.2.0 views the relay helpers use
interface ICCIPRouterRamps {
    function getOnRamp(uint64 destChainSelector) external view returns (address);
    function isOffRamp(uint64 sourceChainSelector, address offRamp) external view returns (bool);
    function getWrappedNative() external view returns (address);
}

/// @title CCIPPigeonRelay
/// @notice Test mixin around pigeon's `CcipV2Helper`: decodes the CCIP 2.0 sends in recorded logs and delivers them on
///         a destination fork
/// @dev Delivery is simulated by pigeon: it credits `tokenReceiver` with `deal` (converted to destination decimals)
///      and, only for messages with a payload or a callback gas limit, pranks the message's OffRamp into
///      `Router.routeMessage`. It does NOT run the destination OffRamp, verifiers, RMN or the token pool's
///      releaseOrMint/rate limits. The source side (Router, OnRamp, token pool lockOrBurn) is real.
abstract contract CCIPPigeonRelay is Test {
    CcipV2Helper internal ccipHelper;

    /// @dev Call with a fork selected; the helper makes itself persistent, so it survives fork switches
    function _deployCcipHelper() internal {
        ccipHelper = new CcipV2Helper();
    }

    /// @notice Every CCIP 2.0 send found in `logs`, decoded
    function _ccipSends(Vm.Log[] memory logs) internal view returns (CcipV2Helper.Message[] memory sends) {
        bytes32 topic = ccipHelper.CCIP_MESSAGE_SENT_SELECTOR();
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) ++count;
        }
        sends = new CcipV2Helper.Message[](count);
        uint256 j;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                sends[j++] = ccipHelper.decodeLog(logs[i].topics, logs[i].data);
            }
        }
    }

    /// @notice The single CCIP 2.0 send found in `logs`; reverts if there is not exactly one
    function _singleCcipSend(Vm.Log[] memory logs) internal view returns (CcipV2Helper.Message memory) {
        CcipV2Helper.Message[] memory sends = _ccipSends(logs);
        require(sends.length == 1, "CCIPPigeonRelay: expected exactly one CCIP 2.0 send");
        return sends[0];
    }

    /// @notice Delivers every not-yet-delivered CCIP send in `logs` that `srcOnRamp` emitted for `dstSelector`;
    ///         leaves `dstFork` selected
    /// @dev `srcOnRamp` and `dstSelector` are explicit on purpose: a send from another emitter or to another chain
    ///      is not delivered, so a destination balance assert fails instead of passing on a mis-routed message
    function _deliverCcip(
        Vm.Log[] memory logs,
        address srcOnRamp,
        uint256 dstFork,
        address dstRouter,
        uint64 dstSelector
    )
        internal
    {
        require(srcOnRamp != address(0) && dstSelector != 0, "CCIPPigeonRelay: explicit filters only");
        ccipHelper.help(
            CcipV2Helper.HelpArgs({
                dstForkId: dstFork,
                dstRouter: dstRouter,
                expDstChainSelector: dstSelector,
                srcOnRamp: srcOnRamp,
                logs: logs
            })
        );
        vm.selectFork(dstFork);
    }
}
