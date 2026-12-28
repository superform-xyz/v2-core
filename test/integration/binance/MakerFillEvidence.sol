// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { CommonBase } from "forge-std/Base.sol";

/// @title MakerFillEvidence
/// @author Superform Labs
/// @notice On-chain proof that a swap's market-maker leg SETTLED: the maker order carried by the swap calldata
///         went from unused to used in the settlement contract, and the change is still there after the swap.
/// @dev The route label in the API response (`Rfq <maker>`) only says a maker leg was QUOTED. Two things can
///      look like a fill and are not, and both are refused here:
///      - a write to the settlement contract: every call toggles its reentrancy guard (slot 0, 1 -> 2 -> 1),
///        whether or not an order settles;
///      - a maker leg that reverts, after which the router fills from a pool: the order's used flag was written
///        inside the reverted call and is gone.
///      Storage layout of the settlement contract 0x8a03…3cE0 on BSC, read from the trace of the mined fill
///      0xb8e1f781…5e2f (block 141193623) and pinned by `test_Pinned_MinedMakerSell_*`:
///        slot 0                                         reentrancy guard
///        keccak256(orderId . keccak256(maker . 1))      `used[maker][orderId]`, 0 -> 1 when the order settles
///      A used order cannot settle again (`RFQ_InvalidatedOrder`).
///      Read-only: nothing here writes to any contract.
abstract contract MakerFillEvidence is CommonBase {
    /// @dev The head of a maker order as it sits in the router calldata: five consecutive words
    struct MakerOrder {
        bytes32 id;
        uint256 expiry;
        address makerToken;
        address takerToken;
        address maker;
    }

    /// @dev Unix seconds, 2020-09-13 .. 2100-01-01: what an order expiry can be
    uint256 private constant EXPIRY_MIN = 1_600_000_000;
    uint256 private constant EXPIRY_MAX = 4_102_444_800;
    /// @dev An address word: fits in 160 bits and is not a small number (an ABI offset, an amount of a few wei)
    uint256 private constant ADDRESS_MIN = 1 << 64;
    uint256 private constant ADDRESS_MAX = type(uint160).max;

    /// @notice The storage slot of `used[maker][orderId]` in the settlement contract
    function _makerOrderUsedSlot(address maker, bytes32 orderId) internal pure returns (bytes32) {
        return keccak256(abi.encode(orderId, keccak256(abi.encode(maker, uint256(1)))));
    }

    function _makerOrderUsed(address settlement, MakerOrder memory order) internal view returns (bool) {
        return vm.load(settlement, _makerOrderUsedSlot(order.maker, order.id)) != bytes32(0);
    }

    /// @notice Every maker order in `txData` that trades towards `tokenOut` or away from `tokenIn`.
    /// @dev An order is `[id][expiry][makerToken][takerToken][maker]`. It is nested in the route's bytes, so it
    ///      is not word-aligned to the start of the calldata and every byte offset is tried. A window is an
    ///      order only if all five words have the right shape AND one of its tokens is an end of this swap:
    ///      the maker pays `tokenOut`, or is paid `tokenIn`.
    function _makerOrdersIn(
        bytes memory txData,
        address tokenIn,
        address tokenOut
    )
        internal
        pure
        returns (MakerOrder[] memory orders)
    {
        if (txData.length < 160) return orders;
        MakerOrder[] memory found = new MakerOrder[](8);
        uint256 count;
        uint256 last = txData.length - 160;
        for (uint256 p; p <= last && count < found.length; ++p) {
            uint256 id;
            uint256 expiry;
            uint256 makerToken;
            uint256 takerToken;
            uint256 maker;
            assembly {
                let at := add(add(txData, 0x20), p)
                id := mload(at)
                expiry := mload(add(at, 0x20))
                makerToken := mload(add(at, 0x40))
                takerToken := mload(add(at, 0x60))
                maker := mload(add(at, 0x80))
            }
            if (id == 0 || expiry < EXPIRY_MIN || expiry > EXPIRY_MAX) continue;
            if (!_isAddressWord(makerToken) || !_isAddressWord(takerToken) || !_isAddressWord(maker)) continue;
            if (makerToken == takerToken) continue;
            if (makerToken != uint256(uint160(tokenOut)) && takerToken != uint256(uint160(tokenIn))) continue;
            found[count++] = MakerOrder({
                id: bytes32(id),
                expiry: expiry,
                makerToken: address(uint160(makerToken)),
                takerToken: address(uint160(takerToken)),
                maker: address(uint160(maker))
            });
        }
        orders = new MakerOrder[](count);
        for (uint256 i; i < count; ++i) {
            orders[i] = found[i];
        }
    }

    /// @notice Call BEFORE the swap: which of the orders are already used
    function _makerOrdersUsed(
        address settlement,
        MakerOrder[] memory orders
    )
        internal
        view
        returns (bool[] memory used)
    {
        used = new bool[](orders.length);
        for (uint256 i; i < orders.length; ++i) {
            used[i] = _makerOrderUsed(settlement, orders[i]);
        }
    }

    /// @notice Call AFTER the swap: how many orders were unused before it and are used now.
    /// @dev Reads committed storage, so a flag written inside a reverted maker leg does not count, and neither
    ///      does an order that was already used before the swap (that fill is not this swap's).
    function _committedMakerFills(
        address settlement,
        MakerOrder[] memory orders,
        bool[] memory usedBefore
    )
        internal
        view
        returns (uint256 filled)
    {
        for (uint256 i; i < orders.length; ++i) {
            if (!usedBefore[i] && _makerOrderUsed(settlement, orders[i])) ++filled;
        }
    }

    function _isAddressWord(uint256 word) private pure returns (bool) {
        return word >= ADDRESS_MIN && word <= ADDRESS_MAX;
    }
}
