// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// external
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { console2 } from "forge-std/console2.sol";

// Superform
import {
    BStocksSuperVaultCycle,
    BStocksSuperVaultHarness,
    IBscSuperVaultStrategy
} from "./BStocksSuperVaultHarness.sol";

/// @title BStocksSuperVaultPinnedForkFullCycle
/// @author Superform Labs
/// @notice DETERMINISTIC FIXTURE, not a live test. The buy-all / sell-all / mark / redeem cycle of
///         `BStocksSuperVaultLiveFork`, replayed on a BSC fork PINNED to the block a live run was taken at, with
///         the quotes that run executed (`fixtures/full_cycle_pools_only.json`). Same state, same calldata:
///         the same result on every run, at any hour, with no API and no credentials.
/// @dev Exists because the live cycle cannot be relied on in US market hours: from a test's third trade on the
///      venue can refuse routes on a fork that no longer matches the real chain, and the live test then skips
///      (after demonstrating exactly that). This fixture is the full-cycle coverage that does not depend on it.
///      WHAT IT IS: this revision's hook (deployed from source by the harness), the deployed aggregator,
///      Strategy implementation, router and pools as they were at the pinned block, 14 recorded pools-only
///      swaps. WHAT IT IS NOT: evidence about today's liquidity, routes or API behaviour.
///      Needs `BSC_RPC_URL` pointing at an ARCHIVE node (state at the pinned block); skips without it.
///      Re-record: `make record-bstocks-fixture` (live API, outside US market hours so routes are pools only).
contract BStocksSuperVaultPinnedForkFullCycle is BStocksSuperVaultCycle {
    string internal constant FIXTURE = "test/integration/binance/fixtures/full_cycle_pools_only.json";

    address[] internal fxFrom;
    address[] internal fxTo;
    uint256[] internal fxAmountIn;
    uint256[] internal fxMinOut;
    bytes[] internal fxData;
    uint256[] internal fxTimestamp;
    uint256[] internal fxBlock;
    uint256 internal next;

    function _forkBlock() internal view override returns (uint256) {
        return vm.parseJsonUint(vm.readFile(FIXTURE), ".forkBlock");
    }

    function _prerequisitesPresent() internal pure override returns (bool) {
        return true;
    }

    function setUp() public override {
        super.setUp();
        string memory fx = vm.readFile(FIXTURE);
        fxFrom = vm.parseJsonAddressArray(fx, ".from");
        fxTo = vm.parseJsonAddressArray(fx, ".to");
        fxAmountIn = vm.parseJsonUintArray(fx, ".amountIn");
        fxMinOut = vm.parseJsonUintArray(fx, ".minReceiveAmount");
        fxData = vm.parseJsonBytesArray(fx, ".data");
        fxTimestamp = vm.parseJsonUintArray(fx, ".timestamp");
        fxBlock = vm.parseJsonUintArray(fx, ".blockNumber");
    }

    /// @notice The recorded cycle: seven buys, seven sells, the PPS mark and the LP's redeem
    function test_Pinned_FullCycle_BuyMag7_SellAll_LpRedeems() public {
        _requireLive();
        assertFalse(vm.parseJsonBool(vm.readFile(FIXTURE), ".enableRFQ"), "recorded with pools-only routes");
        assertEq(forkBlock, _forkBlock(), "forked at the recorded block");
        assertEq(fxData.length, 14, "seven buys and seven sells recorded");
        _fullCycle();
        assertEq(next, 14, "every recorded swap was replayed");
    }

    /// @dev The next recorded swap. It must be the swap the cycle asks for, amount included (a sell's amount is
    ///      what the replayed buy delivered, so equality is the determinism check), and it must execute: a
    ///      refusal fails the test, there is no retry and no skip
    function _swap(address from, address to, uint256 amountIn, uint256 leafIndex) internal override returns (uint256) {
        uint256 k = next++;
        assertLt(k, fxData.length, "the cycle asks for more swaps than were recorded");
        assertEq(from, fxFrom[k], "recorded input token");
        assertEq(to, fxTo[k], "recorded output token");
        assertEq(amountIn, fxAmountIn[k], "recorded amount: the replay reproduced the recorded state");
        if (fxTimestamp[k] > block.timestamp) vm.warp(fxTimestamp[k]);
        if (fxBlock[k] > block.number) vm.roll(fxBlock[k]);

        BinanceSwapTx memory q = BinanceSwapTx({
            to: LIQUIDMESH_ROUTER, data: fxData[k], value: 0, minReceiveAmount: fxMinOut[k], makerLeg: false
        });
        (bool ok, bytes memory reason, uint256 out) = _executeQuote(from, to, amountIn, leafIndex, q);
        if (!ok) revert(string.concat("recorded swap ", vm.toString(k), " refused: ", vm.toString(reason)));
        return out;
    }
}

/// @title BStocksSuperVaultPinnedForkMakerFill
/// @author Superform Labs
/// @notice DETERMINISTIC FIXTURE, not a live test. A market-maker leg that really settled on BSC, replayed
///         through a SuperVault Strategy and this revision's hook: the calldata of the mined swap
///         0xb8e1f781…5e2f (AMDB -> USDT, block 141193623, one maker order, no pool in the route), executed on
///         a fork pinned to the block before it.
/// @dev What the live `MakerLeg` tests can only do in US market hours, at any hour: the maker order goes from
///      unused to used in the REAL settlement contract, which is the evidence `MakerFillEvidence` reads, and
///      the same order cannot settle twice. Also pins the settlement contract's storage layout the evidence
///      relies on (`fixtures/mined_maker_sell_amdb_usdt.json` holds the slot the mainnet trace showed).
///      Needs `BSC_RPC_URL` pointing at an ARCHIVE node; skips without it.
contract BStocksSuperVaultPinnedForkMakerFill is BStocksSuperVaultHarness {
    string internal constant FIXTURE = "test/integration/binance/fixtures/mined_maker_sell_amdb_usdt.json";
    /// @dev AMDB is `extraStock`: leaf 14 buys it, leaf 15 sells it
    uint256 internal constant SELL_AMDB_LEAF = 15;

    constructor() {
        extraStock = AMDB;
    }

    function _forkBlock() internal view override returns (uint256) {
        return vm.parseJsonUint(vm.readFile(FIXTURE), ".blockNumber") - 1;
    }

    function _prerequisitesPresent() internal pure override returns (bool) {
        return true;
    }

    /// @notice The mined maker-leg sell settles through the Strategy and its order goes unused -> used
    function test_Pinned_MinedMakerSell_ThroughTheStrategy_SettlesTheMakerOrder() public {
        _requireLive();
        (BinanceSwapTx memory q, uint256 amountIn) = _minedSwap();

        MakerOrder[] memory orders = _makerOrdersIn(q.data, AMDB, USDT);
        assertEq(orders.length, 1, "one maker order in the mined calldata");
        bool[] memory usedBefore = _makerOrdersUsed(MAKER_SETTLEMENT, orders);
        assertFalse(usedBefore[0], "unused before the swap");

        deal(AMDB, strategy, amountIn);
        (bool ok, bytes memory reason, uint256 out) = _executeQuote(AMDB, USDT, amountIn, SELL_AMDB_LEAF, q);
        if (!ok) revert(string.concat("mined maker-leg sell refused: ", vm.toString(reason)));
        console2.log("AMDB sold through the mined maker order for USDT:", out);

        assertEq(_committedMakerFills(MAKER_SETTLEMENT, orders, usedBefore), 1, "the maker order settled");
        assertEq(
            vm.load(MAKER_SETTLEMENT, vm.parseJsonBytes32(vm.readFile(FIXTURE), ".orderUsedSlot")),
            bytes32(uint256(1)),
            "the slot the mainnet trace showed going 0 -> 1"
        );
        assertEq(IERC20(AMDB).balanceOf(strategy), 0, "position sold");
        assertEq(IERC20(USDT).balanceOf(strategy), LP_DEPOSIT + out, "proceeds are in the Strategy");
        // the maker paid: its order names it as the source of the USDT
        assertEq(orders[0].makerToken, USDT, "the maker pays USDT");
    }

    /// @notice NEGATIVE on the real contracts: a used order does not settle again. The route has no pool to fall
    ///         back to, so the batch is refused, and nothing counts as a new maker fill
    function test_Pinned_UsedMakerOrder_DoesNotSettleAgain() public {
        _requireLive();
        (BinanceSwapTx memory q, uint256 amountIn) = _minedSwap();
        MakerOrder[] memory orders = _makerOrdersIn(q.data, AMDB, USDT);

        deal(AMDB, strategy, 2 * amountIn);
        (bool ok,,) = _executeQuote(AMDB, USDT, amountIn, SELL_AMDB_LEAF, q);
        assertTrue(ok, "control: the first use settles");

        bool[] memory usedBefore = _makerOrdersUsed(MAKER_SETTLEMENT, orders);
        assertTrue(usedBefore[0], "used by the first swap");
        bytes memory reason;
        (ok, reason,) = _executeQuote(AMDB, USDT, amountIn, SELL_AMDB_LEAF, q);
        assertFalse(ok, "the same order cannot settle twice");
        assertEq(bytes4(reason), IBscSuperVaultStrategy.OPERATION_FAILED.selector, "refused inside the batch");
        assertEq(_committedMakerFills(MAKER_SETTLEMENT, orders, usedBefore), 0, "no new maker fill");
        assertEq(IERC20(AMDB).balanceOf(strategy), amountIn, "the second amount was not sold");
    }

    /// @notice REGRESSION on the real settlement contract: a pre-existing value survives the swap and the
    ///         evidence check untouched (a helper of the live suite used to turn such a 7 into 0)
    function test_Pinned_PreExistingSettlementState_IsPreserved() public {
        _requireLive();
        bytes32 marker = keccak256("bstocks.suite.regression.marker");
        vm.store(MAKER_SETTLEMENT, marker, bytes32(uint256(7)));

        (BinanceSwapTx memory q, uint256 amountIn) = _minedSwap();
        MakerOrder[] memory orders = _makerOrdersIn(q.data, AMDB, USDT);
        bool[] memory usedBefore = _makerOrdersUsed(MAKER_SETTLEMENT, orders);
        deal(AMDB, strategy, amountIn);
        (bool ok,,) = _executeQuote(AMDB, USDT, amountIn, SELL_AMDB_LEAF, q);
        assertTrue(ok, "the mined swap executes");
        assertEq(_committedMakerFills(MAKER_SETTLEMENT, orders, usedBefore), 1, "and settles its order");

        assertEq(vm.load(MAKER_SETTLEMENT, marker), bytes32(uint256(7)), "pre-existing state preserved");
        assertEq(vm.load(MAKER_SETTLEMENT, bytes32(0)), bytes32(uint256(1)), "reentrancy guard back at rest");
    }

    /// @dev The mined swap as a quote, with the fork's clock set to the block it was mined in (the maker order
    ///      expires one second later)
    function _minedSwap() internal returns (BinanceSwapTx memory q, uint256 amountIn) {
        string memory fx = vm.readFile(FIXTURE);
        vm.warp(vm.parseJsonUint(fx, ".timestamp"));
        vm.roll(vm.parseJsonUint(fx, ".blockNumber"));
        amountIn = vm.parseJsonUint(fx, ".amountIn");
        q = BinanceSwapTx({
            to: LIQUIDMESH_ROUTER,
            data: vm.parseJsonBytes(fx, ".data"),
            value: 0,
            minReceiveAmount: vm.parseJsonUint(fx, ".minReceiveAmount"),
            makerLeg: true
        });
    }
}
