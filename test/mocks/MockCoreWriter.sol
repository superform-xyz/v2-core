// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { ICoreWriter } from "../../src/vendor/hyperliquid/ICoreWriter.sol";

/// @notice Records every raw action it receives, with the sender. Stands in for Hyperliquid's CoreWriter system
///         contract (which never reverts and never reports) so a test can assert the exact bytes that reached it.
contract MockCoreWriter is ICoreWriter {
    address public lastSender;
    bytes public lastData;
    uint256 public count;
    bytes[] internal all;

    function sendRawAction(bytes calldata data) external override {
        lastSender = msg.sender;
        lastData = data;
        all.push(data);
        ++count;
    }

    function actionAt(uint256 i) external view returns (bytes memory) {
        return all[i];
    }
}
