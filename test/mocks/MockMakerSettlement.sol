// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @dev The head of a maker order, in the word order the BSC settlement contract and the LiquidMesh calldata use
struct MockMakerOrder {
    bytes32 id;
    uint256 expiry;
    address makerToken;
    address takerToken;
    address maker;
    uint256 makerAmount;
    uint256 takerAmount;
}

/// @title MockMakerSettlement
/// @notice Stand-in for the market-maker settlement contract behind LiquidMesh routes (BSC 0x8a03…3cE0), with
///         the SAME storage layout for the two things a test reads: the reentrancy guard in slot 0 and
///         `used[maker][orderId]` in the mapping at slot 1.
/// @dev Modes reproduce what a live route can do with a maker leg:
///      - HONEST: the order settles; its used flag goes 0 -> 1 and stays
///      - GUARD_ONLY: the call returns having written nothing but the reentrancy guard; no order settles
///      - REVERT_AFTER_MARKING: the used flag is written, then the leg reverts (`RFQ_Failed`)
contract MockMakerSettlement {
    enum Mode {
        HONEST,
        GUARD_ONLY,
        REVERT_AFTER_MARKING
    }

    uint256 private _guard = 1; // slot 0
    mapping(address maker => mapping(bytes32 orderId => uint256 used)) public used; // slot 1
    Mode public mode; // slot 2

    event OrderFilled(bytes32 indexed orderId, address indexed makerToken, address indexed takerToken);

    function setMode(Mode mode_) external {
        mode = mode_;
    }

    /// @notice The taker (`msg.sender`) pays `takerAmount` of `takerToken` and receives `makerAmount` of
    ///         `makerToken` from the maker
    function fill(MockMakerOrder calldata order) external {
        require(_guard == 1, "REENTRANCY");
        _guard = 2;
        if (mode != Mode.GUARD_ONLY) {
            require(used[order.maker][order.id] == 0, "RFQ_InvalidatedOrder");
            used[order.maker][order.id] = 1;
            emit OrderFilled(order.id, order.makerToken, order.takerToken);
            if (mode == Mode.REVERT_AFTER_MARKING) revert("RFQ_Failed");
            IERC20(order.takerToken).transferFrom(msg.sender, order.maker, order.takerAmount);
            IERC20(order.makerToken).transferFrom(order.maker, msg.sender, order.makerAmount);
        }
        _guard = 1;
    }
}

/// @title MockMakerRouter
/// @notice A router whose route is one maker leg with a pool behind it: the maker order is tried first and, if
///         that leg reverts or delivers nothing, the whole amount is filled from the pool. The caller is paid
///         either way, so a successful swap says nothing about which of the two filled it.
contract MockMakerRouter {
    MockMakerSettlement public immutable SETTLEMENT;
    /// @dev The "pool": holds output tokens and sells them 1:1
    address public immutable POOL;

    constructor(MockMakerSettlement settlement, address pool) {
        SETTLEMENT = settlement;
        POOL = pool;
    }

    function swap(MockMakerOrder calldata order) external returns (uint256 out) {
        IERC20 tokenIn = IERC20(order.takerToken);
        IERC20 tokenOut = IERC20(order.makerToken);
        tokenIn.transferFrom(msg.sender, address(this), order.takerAmount);

        tokenIn.approve(address(SETTLEMENT), order.takerAmount);
        try SETTLEMENT.fill(order) { } catch { }
        tokenIn.approve(address(SETTLEMENT), 0);

        out = tokenOut.balanceOf(address(this));
        if (out == 0) {
            // pool fallback
            tokenIn.transfer(POOL, order.takerAmount);
            tokenOut.transferFrom(POOL, address(this), order.makerAmount);
            out = order.makerAmount;
        }
        tokenOut.transfer(msg.sender, out);
    }
}
