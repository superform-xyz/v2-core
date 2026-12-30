// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { Test } from "forge-std/Test.sol";

import { MakerFillEvidence } from "../../../../integration/binance/MakerFillEvidence.sol";
import { BinanceAPIParser } from "../../../../utils/parsers/BinanceAPIParser.sol";
import { MockERC20 } from "../../../../mocks/MockERC20.sol";
import { MockMakerOrder, MockMakerRouter, MockMakerSettlement } from "../../../../mocks/MockMakerSettlement.sol";

/// @title BinanceMakerFillEvidenceTest
/// @notice Deterministic (no network): what the live bStocks suite accepts as proof that a market-maker leg
///         settled, and the swaps that look like a maker fill and are not. Runs in CI.
/// @dev The live suite used to accept "the settlement contract was written to during the swap". Both negative
///      cases below pass that old check (asserted here, so the tests keep showing why it was replaced) and are
///      refused by `MakerFillEvidence`.
contract BinanceMakerFillEvidenceTest is Test, MakerFillEvidence, BinanceAPIParser {
    /// @dev The mined maker-leg swap the fixture holds: AMDB -> USDT, BSC block 141193623
    string internal constant MINED_FIXTURE = "test/integration/binance/fixtures/mined_maker_sell_amdb_usdt.json";
    string internal constant POOLS_FIXTURE = "test/integration/binance/fixtures/quote_and_swap_pools.json";

    uint256 internal constant AMOUNT_IN = 1000e18;
    uint256 internal constant AMOUNT_OUT = 3e18;

    MockERC20 internal usdt;
    MockERC20 internal stock;
    MockMakerSettlement internal settlement;
    MockMakerRouter internal router;
    address internal maker = makeAddr("maker");
    address internal pool = makeAddr("pool");
    address internal taker = makeAddr("taker");

    function setUp() public {
        usdt = new MockERC20("USDT", "USDT", 18);
        stock = new MockERC20("AAPLB", "AAPLB", 18);
        settlement = new MockMakerSettlement();
        router = new MockMakerRouter(settlement, pool);

        stock.mint(maker, 100e18);
        vm.prank(maker);
        stock.approve(address(settlement), type(uint256).max);
        stock.mint(pool, 100e18);
        vm.prank(pool);
        stock.approve(address(router), type(uint256).max);

        usdt.mint(taker, 10 * AMOUNT_IN);
        vm.prank(taker);
        usdt.approve(address(router), type(uint256).max);
    }

    /*//////////////////////////////////////////////////////////////
                           CONTROL: A REAL FILL
    //////////////////////////////////////////////////////////////*/

    function test_HonestFill_IsACommittedMakerFill() public {
        (uint256 received, uint256 filled, uint256 settlementWrites) = _swapAndCount(_order("order-1"));
        assertEq(received, AMOUNT_OUT, "the taker was paid");
        assertEq(filled, 1, "the order went from unused to used");
        assertGt(settlementWrites, 0, "and the settlement contract was written to");
        assertEq(stock.balanceOf(maker), 100e18 - AMOUNT_OUT, "paid by the maker");
        assertEq(stock.balanceOf(pool), 100e18, "not by the pool");
    }

    /*//////////////////////////////////////////////////////////////
               NEGATIVE: LOOKS LIKE A MAKER FILL, IS NOT ONE
    //////////////////////////////////////////////////////////////*/

    /// @notice The settlement contract is called and returns, having written only its reentrancy guard; the
    ///         pool fills the swap. "A write to the settlement contract" is true here and proves nothing.
    function test_ReentrancyGuardWritesOnly_IsNotAMakerFill() public {
        settlement.setMode(MockMakerSettlement.Mode.GUARD_ONLY);
        (uint256 received, uint256 filled, uint256 settlementWrites) = _swapAndCount(_order("order-1"));
        assertEq(received, AMOUNT_OUT, "the swap succeeded and the taker was paid");
        assertGt(settlementWrites, 0, "the old check passes: the settlement contract was written to");
        assertEq(filled, 0, "no order was marked used: not a maker fill");
        assertEq(stock.balanceOf(pool), 100e18 - AMOUNT_OUT, "the pool paid");
        assertEq(vm.load(address(settlement), bytes32(0)), bytes32(uint256(1)), "the guard is back at rest");
    }

    /// @notice The maker leg marks its order used and then reverts; the router falls back to the pool and the
    ///         swap succeeds. The write happened and was rolled back.
    function test_RevertedMakerLeg_ThenPoolFallback_IsNotAMakerFill() public {
        settlement.setMode(MockMakerSettlement.Mode.REVERT_AFTER_MARKING);
        MockMakerOrder memory order = _order("order-1");
        (uint256 received, uint256 filled, uint256 settlementWrites) = _swapAndCount(order);
        assertEq(received, AMOUNT_OUT, "the swap succeeded and the taker was paid");
        assertGt(settlementWrites, 0, "the old check passes: the settlement contract was written to");
        assertEq(filled, 0, "the used flag was rolled back with the leg: not a maker fill");
        assertEq(settlement.used(maker, order.id), 0, "the order is still unused");
        assertEq(stock.balanceOf(pool), 100e18 - AMOUNT_OUT, "the pool paid");
        assertEq(stock.balanceOf(maker), 100e18, "the maker paid nothing");
    }

    /// @notice An order that was already used before the swap: its flag is set afterwards, but not by this swap
    function test_OrderUsedBeforeTheSwap_IsNotThisSwapsFill() public {
        MockMakerOrder memory order = _order("order-1");
        _swapAndCount(order); // the genuine first fill
        (uint256 received, uint256 filled,) = _swapAndCount(order); // same order again: leg reverts, pool fills
        assertEq(received, AMOUNT_OUT, "the second swap succeeded through the pool");
        assertEq(settlement.used(maker, order.id), 1, "the order is used");
        assertEq(filled, 0, "but it was used before this swap");
    }

    /*//////////////////////////////////////////////////////////////
          REGRESSION: PRE-EXISTING SETTLEMENT STATE IS PRESERVED
    //////////////////////////////////////////////////////////////*/

    /// @notice The live suite used to zero every non-guard slot the settlement contract had written since the
    ///         previous quote, which turned a pre-existing 7 into 0 and un-used real fills. Nothing in the
    ///         evidence path writes: an unrelated value and an earlier order's used flag both survive a probe,
    ///         a swap and the check.
    function test_PreExistingSettlementState_IsPreserved() public {
        bytes32 unrelatedSlot = keccak256("some other settlement state");
        vm.store(address(settlement), unrelatedSlot, bytes32(uint256(7)));
        MockMakerOrder memory earlier = _order("an earlier fill");
        bytes32 earlierSlot = _makerOrderUsedSlot(maker, earlier.id);
        vm.store(address(settlement), earlierSlot, bytes32(uint256(1)));

        (, uint256 filled,) = _swapAndCount(_order("order-1"));
        assertEq(filled, 1, "the new order settled");
        (, filled,) = _swapAndCount(_order("order-2"));
        assertEq(filled, 1, "and the next one");

        assertEq(vm.load(address(settlement), unrelatedSlot), bytes32(uint256(7)), "unrelated state untouched");
        assertEq(vm.load(address(settlement), earlierSlot), bytes32(uint256(1)), "the earlier fill is still used");
        assertEq(settlement.used(maker, earlier.id), 1, "as the contract itself reports");
    }

    /*//////////////////////////////////////////////////////////////
                    THE REAL CONTRACT'S LAYOUT AND CALLDATA
    //////////////////////////////////////////////////////////////*/

    /// @notice `used[maker][orderId]` of the mined fill sits in the slot the mainnet trace showed going 0 -> 1
    function test_UsedSlot_MatchesTheMinedFill() public view {
        string memory fx = vm.readFile(MINED_FIXTURE);
        assertEq(
            _makerOrderUsedSlot(vm.parseJsonAddress(fx, ".maker"), vm.parseJsonBytes32(fx, ".orderId")),
            vm.parseJsonBytes32(fx, ".orderUsedSlot"),
            "slot derivation"
        );
        // and the mock keeps its flag in the same place
        assertEq(
            _makerOrderUsedSlot(maker, keccak256("x")),
            keccak256(abi.encode(keccak256("x"), keccak256(abi.encode(maker, uint256(1))))),
            "mapping at slot 1"
        );
    }

    /// @notice The order is found in the calldata of the mined swap exactly as the settlement contract saw it
    function test_OrderScan_FindsTheOrderInMinedCalldata() public view {
        string memory fx = vm.readFile(MINED_FIXTURE);
        MakerOrder[] memory orders = _makerOrdersIn(
            vm.parseJsonBytes(fx, ".data"), vm.parseJsonAddress(fx, ".fromToken"), vm.parseJsonAddress(fx, ".toToken")
        );
        assertEq(orders.length, 1, "one maker order in the route");
        assertEq(orders[0].id, vm.parseJsonBytes32(fx, ".orderId"), "order id");
        assertEq(orders[0].maker, vm.parseJsonAddress(fx, ".maker"), "maker");
        assertEq(orders[0].expiry, vm.parseJsonUint(fx, ".orderExpiry"), "expiry");
        assertEq(orders[0].makerToken, vm.parseJsonAddress(fx, ".toToken"), "the maker pays the output token");
        assertEq(orders[0].takerToken, vm.parseJsonAddress(fx, ".fromToken"), "and is paid the input token");
    }

    /// @notice Pools-only calldata (a recorded API response) carries no maker order
    function test_OrderScan_FindsNothingInPoolsOnlyCalldata() public view {
        BinanceSwapTx memory q = binanceParseQuoteAndSwap(vm.readFile(POOLS_FIXTURE));
        assertFalse(q.makerLeg, "recorded as pools only");
        assertEq(
            _makerOrdersIn(
                q.data, 0x55d398326f99059fF775485246999027B3197955, 0x431a3BEE82E2ca41e49895CbECE5bB0F76A89b7A
            )
            .length,
            0,
            "no maker order"
        );
        assertEq(_makerOrdersIn(new bytes(100), address(1), address(2)).length, 0, "shorter than an order");
    }

    /// @notice An order for another pair is not this swap's: one of its tokens must be an end of the swap
    function test_OrderScan_IgnoresAnOrderForAnotherPair() public {
        MockMakerOrder memory order = _order("order-1");
        bytes memory data = abi.encodeCall(MockMakerRouter.swap, (order));
        assertEq(_makerOrdersIn(data, address(usdt), address(stock)).length, 1, "control: found for its own pair");
        assertEq(_makerOrdersIn(data, makeAddr("tokenX"), makeAddr("tokenY")).length, 0, "not for another pair");
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    function _order(string memory label) internal view returns (MockMakerOrder memory) {
        return MockMakerOrder({
            id: keccak256(bytes(label)),
            expiry: block.timestamp + 1_700_000_000,
            makerToken: address(stock),
            takerToken: address(usdt),
            maker: maker,
            makerAmount: AMOUNT_OUT,
            takerAmount: AMOUNT_IN
        });
    }

    /// @dev One swap the way the live suite verifies it: read the orders out of the calldata, note which are
    ///      used, swap, count the ones that became used. Also returns the old check's signal (storage writes to
    ///      the settlement contract during the swap).
    function _swapAndCount(MockMakerOrder memory order)
        internal
        returns (uint256 received, uint256 filled, uint256 settlementWrites)
    {
        bytes memory data = abi.encodeCall(MockMakerRouter.swap, (order));
        MakerOrder[] memory orders = _makerOrdersIn(data, address(usdt), address(stock));
        assertEq(orders.length, 1, "the calldata carries the maker order");
        bool[] memory usedBefore = _makerOrdersUsed(address(settlement), orders);

        uint256 before = IERC20(address(stock)).balanceOf(taker);
        vm.record();
        vm.prank(taker);
        (bool ok,) = address(router).call(data);
        assertTrue(ok, "swap executes");
        (, bytes32[] memory writes) = vm.accesses(address(settlement));

        received = IERC20(address(stock)).balanceOf(taker) - before;
        filled = _committedMakerFills(address(settlement), orders, usedBefore);
        settlementWrites = writes.length;
    }
}
