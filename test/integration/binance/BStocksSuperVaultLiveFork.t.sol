// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// external
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { console2 } from "forge-std/console2.sol";

// Superform
import { ApproveAndSwapBinanceHook } from "../../../src/hooks/swappers/binance/ApproveAndSwapBinanceHook.sol";
import {
    BStocksSuperVaultCycle,
    IBscSuperVaultAggregator,
    IBscSuperVaultStrategy,
    ISuperVaultRedeemRequest
} from "./BStocksSuperVaultHarness.sol";

/// @dev A contract a malicious manager would like the Strategy to approve instead of the router
contract BStocksAllowanceThief {
    function take(address token, uint256 amount) external {
        IERC20(token).transferFrom(msg.sender, address(this), amount);
    }
}

/// @title BStocksSuperVaultLiveFork
/// @author Superform Labs
/// @notice A SuperVault created on a BSC fork at the chain head trades USDT into the seven MAG7 bStocks and back
///         through THIS REVISION's `ApproveAndSwapBinanceHook`, with LIVE LiquidMesh quotes requested for the
///         Strategy's own address, and an LP then exits through the real redeem path.
/// @dev LIVE ON BSC (exercised as deployed, nothing stubbed):
///      - SuperVaultAggregator / SuperGovernor and the SuperVault + Strategy `createVault` makes
///      - the LiquidMesh router diamond, the DEX pools and market makers it routes through, Binance-Peg USDT and
///        the bStock tokens with their compliance and pause checks
///      - the Binance Web3 `quote-and-swap` API (HMAC-signed through `vm.ffi`)
///      The hook is deployed from this repo's source in `setUp` (see `BStocksSuperVaultHarness`); the prod
///      deployment 0x7759…327b is compared with it, not executed. Fork-only pranks are listed in the harness.
///      Skips without `BSC_RPC_URL` or `BINANCE_WEB3_API_KEY` / `BINANCE_WEB3_SECRET_KEY`, unless
///      `BSTOCKS_LIVE_REQUIRED=true` (`make test-bstocks-live`), which fails instead. Quotes are live, so the
///      fork cannot be pinned to a block. Run with `--ffi`.
///      ROUTES: the suite runs twice, as `BStocksSuperVaultLiveForkRfqOff` (`enableRFQ=false`: pools only,
///      asserted on EVERY quote; calldata lives 500 s, thin at size: 60k into AMZNB lost ~37%) and as
///      `BStocksSuperVaultLiveForkRfqOn` (`enableRFQ=true`: still a standard swap, but in US market hours the
///      route adds market-maker legs that fill size at ~0.3% and expire ~5 s after the quote). The `MakerLeg`
///      tests require such a leg, prove it SETTLED (`MakerFillEvidence`) and skip only when no quote carries one.
///      WHEN A SWAP IS REFUSED (`_trade`): the FIRST trade a test makes on its fork must execute, and a refusal
///      FAILS the test. A later trade can be refused because the venue prices against the real chain, where
///      this fork's earlier trades never happened; that is accepted only when DEMONSTRATED, by filling the same
///      request through a fresh Strategy on an untouched fork at the chain head. Then the test skips, with the
///      reason; otherwise it fails. Sell-side coverage does not depend on that: `test_Live_SellFirst_*` sells
///      prefunded positions as first trades.
///      NOT REPLAYABLE LIVE, COVERED BY FIXTURES (`BStocksSuperVaultPinnedFork.t.sol`): the buy-all / sell-all
///      full cycle when the venue refuses later trades, and a maker-leg fill at a pinned block.
///      The fork's state is never edited to make a route replayable: nothing here writes to the settlement
///      contract or to any venue.
///      The API rejects identical requests in the same second (40103) and rate-limits (42900); `_quote` waits
///      and retries on exactly those status codes.
abstract contract BStocksSuperVaultLiveForkBase is BStocksSuperVaultCycle {
    uint256 internal constant MAX_RETRIES = 5;
    uint256 internal constant MAX_QUOTE_RETRIES = 12;
    string internal constant SLIPPAGE_PERCENT = "1";

    /// @dev A maker order the settlement contract marked used on the real chain: the fill mined in
    ///      0xb8e1f781…5e2f (block 141193623). Pre-existing settlement state the suite must leave alone
    address internal constant MINED_FILL_MAKER = 0xE2588c219697F520757b82f5B0119D72bDDC0e13;
    bytes32 internal constant MINED_FILL_ORDER_ID = 0xc88402549cc02e30fb9ee0d28fc1d14af1ab75a5cf85938e0000000000000001;

    /// @dev Swaps this test has executed on its fork. Zero: as far as trading goes, the fork still is the
    ///      chain the venue quotes against
    uint256 internal tradesOnFork;

    /// @dev Executed swaps, kept only while `BSTOCKS_RECORD_FIXTURE` names a file to write them to
    address[] internal recFrom;
    address[] internal recTo;
    uint256[] internal recAmountIn;
    uint256[] internal recMinOut;
    bytes[] internal recData;
    uint256[] internal recTimestamp;
    uint256[] internal recBlock;

    /// @dev The `enableRFQ` value every quote in the suite is requested with, unless a test passes its own
    function _enableRFQ() internal pure virtual returns (bool);

    function _prerequisitesPresent() internal view override returns (bool) {
        return binanceCredentialsPresent();
    }

    /*//////////////////////////////////////////////////////////////
                                  TESTS
    //////////////////////////////////////////////////////////////*/

    /// @notice The whole life of a position: the LP's USDT buys all seven bStocks, every one is sold back, the
    ///         PPS oracle marks the vault at what is left, and the LP redeems it.
    /// @dev With `BSTOCKS_RECORD_FIXTURE=<file>` the executed quotes are written out for the pinned replay
    function test_Live_FullCycle_BuyMag7_SellAll_LpRedeems() public {
        _requireLive();
        _fullCycle();
        _writeFixture();
    }

    /// @notice THE SELL PATH ON ITS OWN. Each bStock is prefunded into a Strategy and sold for USDT as the first
    ///         trade on its own fork, taken at the chain head seconds earlier, so neither an earlier trade nor
    ///         the fork's age can excuse a refusal: a broken sell path fails here, for every stock, whatever
    ///         the full cycle does.
    function test_Live_SellFirst_PrefundedBStock_EveryStock() public {
        _requireLive();
        for (uint256 i; i < 7; ++i) {
            if (i != 0) _isolatedFork(); // the first stock uses the fork `setUp` just took
            uint256 held = _prefund(stocks[i], PER_STOCK);
            assertEq(tradesOnFork, 0, "a first trade");
            uint256 out = _swap(stocks[i], USDT, held, 2 * i + 1);
            console2.log(symbols[i], "prefunded position sold for USDT:", out);
            _assertHeld(stocks[i], 0, "position closed");
            assertEq(IERC20(USDT).balanceOf(strategy), LP_DEPOSIT + out, "proceeds are in the Strategy");
            // sized from a buy quote of PER_STOCK; thin pre-market pools take a few percent on the way back
            assertGt(out, PER_STOCK * 90 / 100, "sold near the price it was sized at");
        }
    }

    /// @notice The prod deployment is byte-identical to the hook this suite deploys from source and runs, and
    ///         carries the constructor arguments the suite uses. Fails when prod is not this revision (for
    ///         example on a branch that changes the hook, until it is redeployed and the address updated).
    function test_Live_ProdHookIsTheRevisionUnderTest() public {
        _requireLive();
        assertGt(PROD_BINANCE_HOOK.code.length, 0, "prod hook deployed");
        assertEq(ApproveAndSwapBinanceHook(PROD_BINANCE_HOOK).BINANCE_ROUTER(), LIQUIDMESH_ROUTER, "pinned router");
        assertEq(ApproveAndSwapBinanceHook(PROD_BINANCE_HOOK).MAX_INPUT_AMOUNT(), PROD_MAX_INPUT_AMOUNT, "10M cap");
        assertEq(ApproveAndSwapBinanceHook(hook).BINANCE_ROUTER(), LIQUIDMESH_ROUTER, "same router under test");
        assertEq(keccak256(PROD_BINANCE_HOOK.code), keccak256(hook.code), "prod runtime bytecode == this revision");
    }

    /// @notice REGRESSION: the suite does not rewrite the settlement contract's state. A maker order the real
    ///         chain marked used stays used, and an unrelated value stays what it was, across quotes and a
    ///         trade. (A helper used to zero the contract's recently written slots before every quote.)
    function test_Live_SettlementState_IsLeftAlone() public {
        _requireLive();
        bytes32 minedFill = _makerOrderUsedSlot(MINED_FILL_MAKER, MINED_FILL_ORDER_ID);
        assertEq(vm.load(MAKER_SETTLEMENT, minedFill), bytes32(uint256(1)), "the mined fill is marked used");
        // The reviewer's case: a pre-existing 7 must not become 0
        bytes32 marker = keccak256("bstocks.suite.regression.marker");
        vm.store(MAKER_SETTLEMENT, marker, bytes32(uint256(7)));

        _quote(USDT, AAPLB, 1000e18, strategy);
        _swap(USDT, AAPLB, 1000e18, 0);
        _quote(AAPLB, USDT, 1e18, strategy);
        _quote(USDT, TSLAB, 1000e18, strategy, true);

        assertEq(vm.load(MAKER_SETTLEMENT, minedFill), bytes32(uint256(1)), "the mined fill is still used");
        assertEq(vm.load(MAKER_SETTLEMENT, marker), bytes32(uint256(7)), "pre-existing state preserved");
    }

    /// @notice A pair that is not a leaf of the Strategy's root cannot be traded, whatever the calldata says
    function test_Live_UncommittedBStock_Refused() public {
        _requireLive();
        BinanceSwapTx memory q = _directlyFillableQuote(USDT, AMDB, 1000e18);
        assertEq(q.to, LIQUIDMESH_ROUTER, "API targets the pinned router");

        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AMDB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, 0);
        vm.prank(manager);
        vm.expectRevert(IBscSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        assertEq(IERC20(USDT).balanceOf(strategy), LP_DEPOSIT, "nothing spent");
    }

    /// @notice The router pays its CALLER: calldata quoted for another wallet, executed by the Strategy, still
    ///         delivers the bStock to the Strategy. `userWalletAddress` in a quote is therefore not a way to
    ///         point the vault's output somewhere else; were it ever to be, the hook's balance check on the
    ///         executing account (`MIN_OUT_NOT_MET`) is what stops the batch.
    function test_Live_QuoteForAnotherWallet_StillPaysTheStrategy() public {
        _requireLive();
        address other = makeAddr("someoneElse");
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0, other, SLIPPAGE_PERCENT);

        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        assertGe(IERC20(AAPLB).balanceOf(strategy), q.minReceiveAmount, "the Strategy received the bStock");
        assertEq(IERC20(AAPLB).balanceOf(other), 0, "the quoted wallet received nothing");
        _assertHeld(USDT, LP_DEPOSIT - 1000e18, "the header amount spent, less route dust at most");
        assertEq(IERC20(USDT).allowance(strategy, LIQUIDMESH_ROUTER), 0, "no allowance left");
    }

    /// @notice Only the vault's manager can trade
    function test_Live_NonManager_Refused() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, 0);
        vm.prank(lp);
        vm.expectRevert(IBscSuperVaultStrategy.MANAGER_NOT_AUTHORIZED.selector);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
    }

    /// @notice What the API quotes at growing size, per bStock: the depth the vault can actually trade against.
    ///         Informational (logged), the only assertion is that the route stays on the pinned router.
    function test_Live_SizeLadder_QuotedPriceImpact() public {
        _requireLive();
        uint256[3] memory sizes = [uint256(1000e18), 25_000e18, 250_000e18];
        for (uint256 i; i < 7; ++i) {
            uint256 unit; // bStock per USDT (1e18) at the smallest size
            for (uint256 s; s < sizes.length; ++s) {
                BinanceSwapTx memory q = _quote(USDT, stocks[i], sizes[s], strategy);
                assertEq(q.to, LIQUIDMESH_ROUTER, "API targets the pinned router");
                uint256 perUsdt = q.minReceiveAmount * 1e18 / sizes[s];
                if (s == 0) unit = perUsdt;
                uint256 worseBps = perUsdt >= unit ? 0 : (unit - perUsdt) * 10_000 / unit;
                console2.log(symbols[i], sizes[s] / 1e18, "USDT -> worse than 1k quote (bps):", worseBps);
            }
        }
    }

    /*//////////////////////////////////////////////////////////////
                    ADVERSARIAL: the leaf is the boundary
    //////////////////////////////////////////////////////////////*/

    /// @notice Header and proof say USDT -> AAPLB (committed), the calldata really buys TSLAB (also committed).
    ///         The hook measures the HEADER's output token on the Strategy, sees no AAPLB arrive and refuses.
    function test_Break_HeaderAAPLB_CalldataBuysTSLAB() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, TSLAB, 1000e18, 12);
        bytes4 sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, q.to, q.data), 0, 0));
        assertEq(sel, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "no AAPLB arrived: batch fails");

        // Control: the SAME calldata under its true header and leaf goes through, so the refusal above was the
        // header mismatch and not a bad quote
        IBscSuperVaultStrategy.ExecuteArgs memory honest =
            _args(_hookData(USDT, TSLAB, 1000e18, q.minReceiveAmount, q.to, q.data), 12, q.minReceiveAmount);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(honest);
        assertGe(IERC20(TSLAB).balanceOf(strategy), q.minReceiveAmount, "control: honest header executes");
    }

    /// @notice Same, with calldata that buys a bStock that is in NO leaf: the committed AAPLB leaf cannot be used
    ///         to acquire an uncommitted asset
    function test_Break_HeaderAAPLB_CalldataBuysUncommittedAMDB() public {
        _requireLive();
        BinanceSwapTx memory q = _directlyFillableQuote(USDT, AMDB, 1000e18);
        bytes4 sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, q.to, q.data), 0, 0));
        assertEq(sel, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "no AAPLB arrived: batch fails");
        assertEq(IERC20(AMDB).balanceOf(strategy), 0, "no uncommitted bStock acquired");
    }

    /// @notice Holding AAPLB already does not satisfy the check: the hook measures the DELTA, so an existing
    ///         position cannot be passed off as the output of calldata that buys something else
    function test_Break_ExistingPositionCannotFakeOutput() public {
        _requireLive();
        _swap(USDT, AAPLB, 5000e18, 0);
        BinanceSwapTx memory q = _directlyFillableQuote(USDT, AMDB, 1000e18);
        bytes4 sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, q.to, q.data), 0, 0));
        assertEq(sel, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "the delta is measured, not the balance");
        assertEq(IERC20(AMDB).balanceOf(strategy), 0, "no uncommitted bStock acquired");
    }

    /// @notice A proof for one leaf does not authorise another pair or the other direction
    function test_Break_ProofForAnotherLeaf() public {
        _requireLive();
        bytes memory junk = new bytes(68);
        // sell-AAPLB data with the buy-AAPLB proof
        bytes4 a = _expectRefused(_args(_hookData(AAPLB, USDT, 1e18, 1, LIQUIDMESH_ROUTER, junk), 0, 0));
        assertEq(a, IBscSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector, "direction is committed");
        // buy-TSLAB data with the buy-AAPLB proof
        bytes4 b = _expectRefused(_args(_hookData(USDT, TSLAB, 1e18, 1, LIQUIDMESH_ROUTER, junk), 0, 0));
        assertEq(b, IBscSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector, "pair is committed");
        // USDT -> USDT and bStock -> bStock are in no leaf
        bytes4 c = _expectRefused(_args(_hookData(AAPLB, TSLAB, 1e18, 1, LIQUIDMESH_ROUTER, junk), 0, 0));
        assertEq(c, IBscSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector, "bStock -> bStock not committed");

        // Control: the same two batches with their OWN leaf's proof get past validation and only fail later, in
        // the router, on the junk calldata. The refusals above were the proof and nothing else
        a = _expectRefused(_args(_hookData(AAPLB, USDT, 1e18, 1, LIQUIDMESH_ROUTER, junk), 1, 0));
        assertEq(a, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "control: own proof passes validation");
        b = _expectRefused(_args(_hookData(USDT, TSLAB, 1e18, 1, LIQUIDMESH_ROUTER, junk), 12, 0));
        assertEq(b, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "control: own proof passes validation");
    }

    /// @notice The payload's target is not the pinned router: a manager cannot route the approval to their own
    ///         contract, even with a committed pair
    function test_Break_PayloadTargetsAnotherContract() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        address thief = address(new BStocksAllowanceThief());
        bytes memory steal = abi.encodeCall(BStocksAllowanceThief.take, (USDT, 1000e18));
        bytes4 sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, thief, steal), 0, 0));
        assertEq(sel, ApproveAndSwapBinanceHook.ROUTER_MISMATCH.selector, "router is pinned");
        // and the genuine calldata aimed at a different address is refused the same way
        sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, thief, q.data), 0, 0));
        assertEq(sel, ApproveAndSwapBinanceHook.ROUTER_MISMATCH.selector, "router is pinned");
    }

    /*//////////////////////////////////////////////////////////////
                  ADVERSARIAL: header vs calldata amounts
    //////////////////////////////////////////////////////////////*/

    /// @notice Calldata that wants 10x the header amount cannot pull it: the approval is the header amount
    function test_Break_CalldataPullsMoreThanHeader() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 10_000e18, 0);
        bytes4 sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, q.to, q.data), 0, 0));
        assertEq(sel, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "the router cannot pull past the approval");

        // Control: the same calldata with the matching 10k header executes
        IBscSuperVaultStrategy.ExecuteArgs memory honest =
            _args(_hookData(USDT, AAPLB, 10_000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(honest);
        _assertHeld(USDT, LP_DEPOSIT - 10_000e18, "control: matching header executes");
    }

    /// @notice A header larger than the calldata's amount: only the calldata amount moves and the surplus
    ///         approval does not survive the batch
    function test_Break_HeaderLargerThanCalldata_NoResidualAllowance() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 10_000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        _assertHeld(USDT, LP_DEPOSIT - 1000e18, "only the calldata amount was spent");
        assertGe(IERC20(AAPLB).balanceOf(strategy), q.minReceiveAmount, "output arrived");
        assertEq(IERC20(USDT).allowance(strategy, LIQUIDMESH_ROUTER), 0, "the 9k surplus approval was cleared");
    }

    /// @notice Selling more bStock than the Strategy holds. The position is prefunded, so the control (selling
    ///         exactly what is held) is the first trade on the fork and must execute
    function test_Break_SellMoreThanHeld() public {
        _requireLive();
        uint256 held = _prefund(AAPLB, 5000e18);
        BinanceSwapTx memory q = _quote(AAPLB, USDT, held * 2, strategy);
        bytes4 sel = _expectRefused(_args(_hookData(AAPLB, USDT, held * 2, 1, q.to, q.data), 1, 0));
        assertEq(sel, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "cannot sell what is not held");
        assertEq(IERC20(AAPLB).balanceOf(strategy), held, "position untouched");

        // Control: the amount that IS held sells
        _swap(AAPLB, USDT, held, 1);
        _assertHeld(AAPLB, 0, "control: the held amount sells");
    }

    /// @notice Garbage and truncated calldata sent to the real router
    function test_Break_GarbageCalldata() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        bytes memory truncated = new bytes(q.data.length / 2);
        for (uint256 i; i < truncated.length; ++i) {
            truncated[i] = q.data[i];
        }
        assertEq(
            _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, q.to, truncated), 0, 0)),
            IBscSuperVaultStrategy.OPERATION_FAILED.selector,
            "truncated calldata fails in the router"
        );
        bytes memory junk = new bytes(68);
        assertEq(
            _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, q.to, junk), 0, 0)),
            IBscSuperVaultStrategy.OPERATION_FAILED.selector,
            "unknown selector fails in the router"
        );
        bytes memory tiny = new bytes(3);
        assertEq(
            _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, q.to, tiny), 0, 0)),
            ApproveAndSwapBinanceHook.INVALID_HOOK_DATA.selector,
            "shorter than a selector: refused at build"
        );
    }

    /// @notice Header-level guards, reached through the real Strategy
    function test_Break_HeaderGuards() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);

        // outputMin == 0
        bytes4 sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 0, q.to, q.data), 0, 0));
        assertEq(sel, ApproveAndSwapBinanceHook.MIN_OUT_NOT_VALID.selector, "zero minimum refused");

        // inputAmount == 0
        assertEq(
            _expectRefused(_args(_hookData(USDT, AAPLB, 0, 1, q.to, q.data), 0, 0)),
            bytes4(keccak256("AMOUNT_NOT_VALID()")),
            "zero input refused"
        );

        // above the 10M per-transaction cap (refused before any approval; the Strategy does not hold it anyway)
        sel = _expectRefused(_args(_hookData(USDT, AAPLB, 10_000_000e18 + 1, 1, q.to, q.data), 0, 0));
        assertEq(sel, ApproveAndSwapBinanceHook.INPUT_EXCEEDS_CAP.selector, "cap");

        // usePrevHookAmount = true
        bytes memory payload = abi.encode(q.to, q.data);
        bytes memory usePrev = abi.encodePacked(
            bytes32(0), bytes20(0), USDT, AAPLB, uint256(1000e18), uint256(0), uint256(1), true, payload.length, payload
        );
        sel = _expectRefused(_args(usePrev, 0, 0));
        assertEq(sel, ApproveAndSwapBinanceHook.USE_PREV_HOOK_NOT_SUPPORTED.selector, "no prev-hook sizing");

        // minimum above what the pool can give: the hook's post-check fails inside the batch, which the
        // Strategy reports as OPERATION_FAILED
        sel = _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount * 2, q.to, q.data), 0, 0));
        assertEq(sel, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "hook slippage check");
    }

    /// @notice The Strategy's own `expectedAssetsOrSharesOut` binds a swap hook's output too: a second,
    ///         independent minimum on top of the hook's `outputMin`
    function test_Break_StrategyExpectedOutAboveReceived() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount * 2);
        bytes4 sel = _expectRefused(args);
        assertEq(sel, IBscSuperVaultStrategy.MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET.selector, "Strategy minimum");
    }

    /*//////////////////////////////////////////////////////////////
                    ADVERSARIAL: time, replay, issuer
    //////////////////////////////////////////////////////////////*/

    /// @notice The calldata carries no nonce: the same quote can be executed again while its deadline and its
    ///         own minimum still hold. Each use is bound by that minimum, so a replay cannot get a price the
    ///         quote did not allow; only the manager can submit it
    function test_Break_ReplaySameQuote() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        uint256 first = IERC20(AAPLB).balanceOf(strategy);
        (bool ok,) = _tryExec(args);
        console2.log("replay executed:", ok);
        if (ok) {
            uint256 second = IERC20(AAPLB).balanceOf(strategy) - first;
            assertGe(second, q.minReceiveAmount, "a replay is still bound by the quote's minimum");
            assertLe(second, first, "and gets a worse or equal price");
        }
    }

    /// @notice Quotes expire: the calldata carries a deadline. Observed 2026-12-21: still good after 5 minutes,
    ///         dead by 30. Only the 2-hour and 2-day cases are asserted
    function test_Break_StaleQuote() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount);
        uint256[4] memory ages = [uint256(5 minutes), 30 minutes, 2 hours, 2 days];
        for (uint256 i; i < ages.length; ++i) {
            uint256 snap = vm.snapshotState();
            vm.warp(block.timestamp + ages[i]);
            (bool ok, bytes4 sel) = _tryExec(args);
            console2.log("quote age (s):", ages[i], "executed:", ok);
            if (ages[i] >= 2 hours) {
                assertFalse(ok, "an old quote is dead");
                assertEq(sel, IBscSuperVaultStrategy.OPERATION_FAILED.selector, "refused by the router");
            }
            vm.revertToState(snap);
        }
    }

    /// @notice The issuer pauses the bStock: buying and selling both fail closed, nothing moves. The position is
    ///         prefunded so both controls and the sale after the unpause are first trades on the fork
    function test_Break_BStockPaused() public {
        _requireLive();
        uint256 held = _prefund(AAPLB, 5000e18);
        BinanceSwapTx memory buy = _executableQuote(USDT, AAPLB, 1000e18, 0);
        BinanceSwapTx memory sell = _executableQuote(AAPLB, USDT, held, 1);

        vm.mockCall(AAPLB_PAUSE_MANAGER, abi.encodeWithSignature("isTokenPaused(address)", AAPLB), abi.encode(true));
        assertEq(
            _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, buy.to, buy.data), 0, 0)),
            IBscSuperVaultStrategy.OPERATION_FAILED.selector,
            "paused: buy fails closed"
        );
        assertEq(
            _expectRefused(_args(_hookData(AAPLB, USDT, held, 1, sell.to, sell.data), 1, 0)),
            IBscSuperVaultStrategy.OPERATION_FAILED.selector,
            "paused: sell fails closed"
        );
        vm.clearMockedCalls();

        // unpaused, the position can be sold again
        _swap(AAPLB, USDT, held, 1);
        _assertHeld(AAPLB, 0, "sold after the unpause");
    }

    /// @notice The Strategy lands on the issuer's sanctions list: it can neither buy nor sell. The position is
    ///         stuck (not lost) until the issuer clears it
    function test_Break_StrategySanctioned() public {
        _requireLive();
        uint256 held = _prefund(AAPLB, 5000e18);
        BinanceSwapTx memory buy = _executableQuote(USDT, AAPLB, 1000e18, 0);
        BinanceSwapTx memory sell = _executableQuote(AAPLB, USDT, held, 1);

        // Control: sanctioning an unrelated account does not stop the Strategy
        bytes4 check = bytes4(keccak256("checkIsCompliant(address,address)"));
        uint256 snap = vm.snapshotState();
        vm.mockCallRevert(
            AAPLB_COMPLIANCE, abi.encodeWithSelector(check, AAPLB, makeAddr("someSanctionedStranger")), "SANCTIONED"
        );
        (bool ok,) = _tryExec(_args(_hookData(USDT, AAPLB, 1000e18, 1, buy.to, buy.data), 0, 0));
        assertTrue(ok, "an unrelated sanction does not block the Strategy");
        vm.revertToState(snap);

        // The token asks compliance about (token, account) for both ends of every transfer
        vm.mockCallRevert(AAPLB_COMPLIANCE, abi.encodeWithSelector(check, AAPLB, strategy), "SANCTIONED");
        assertEq(
            _expectRefused(_args(_hookData(USDT, AAPLB, 1000e18, 1, buy.to, buy.data), 0, 0)),
            IBscSuperVaultStrategy.OPERATION_FAILED.selector,
            "sanctioned: buy fails closed"
        );
        assertEq(
            _expectRefused(_args(_hookData(AAPLB, USDT, held, 1, sell.to, sell.data), 1, 0)),
            IBscSuperVaultStrategy.OPERATION_FAILED.selector,
            "sanctioned: sell fails closed"
        );
        assertEq(IERC20(AAPLB).balanceOf(strategy), held, "position intact but frozen");
    }

    /*//////////////////////////////////////////////////////////////
                 ADVERSARIAL: what the leaf does NOT bound
    //////////////////////////////////////////////////////////////*/

    /// @notice PRICE IS NOT ON-CHAIN. A manager (or a compromised manager key) holding a committed leaf can take
    ///         any price the calldata allows: here 60k USDT goes into the thin AMZNB pools in one clip with a
    ///         99% slippage quote, `outputMin = 1` and no Strategy minimum. The swap EXECUTES (observed
    ///         2026-12-21: ~37% of the value lost). The PPS oracle's next mark pauses the Strategy only past its
    ///         deviation threshold, which `createVault` defaults to 50%, and a pause does not stop `executeHooks`
    ///         anyway (see `test_Break_PausedStrategyStillTrades`). The loss figure is market-dependent and is
    ///         logged, not asserted.
    function test_Break_ManagerTakesAnyPrice_NoOnChainBrake() public {
        _requireLive();
        BinanceSwapTx memory small = _quoteAt(USDT, AMZNB, 1000e18, "1");
        uint256 fairPerUsdt = small.minReceiveAmount * 1e18 / 1000e18; // 1% under the 1k price

        BinanceSwapTx memory big = _executableQuote(USDT, AMZNB, 60_000e18, 8, strategy, "99");
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AMZNB, 60_000e18, 1, big.to, big.data), 8, 0);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        _assertHeld(USDT, LP_DEPOSIT - 60_000e18, "the full clip was spent");

        uint256 got = IERC20(AMZNB).balanceOf(strategy);
        uint256 fair = fairPerUsdt * 60_000e18 / 1e18;
        uint256 lossBps = got >= fair ? 0 : (fair - got) * 10_000 / fair;
        console2.log("60k USDT -> AMZNB in one clip, value lost vs the 1k price (bps):", lossBps);

        // NAV in USDT at the small-size price, marked by the oracle
        uint256 nav = (LP_DEPOSIT - 60_000e18) + got * 1e18 / fairPerUsdt;
        uint256 pps = nav * 1e18 / IERC20(superVault).totalSupply();
        IBscSuperVaultAggregator agg = IBscSuperVaultAggregator(SV_AGGREGATOR);
        uint256 threshold = agg.getDeviationThreshold(strategy);
        assertEq(threshold, 0.5e18, "createVault's default deviation threshold is 50%");
        console2.log("marked PPS after the trade:", pps);

        _forwardPpsRaw(pps);
        bool paused = agg.isStrategyPaused(strategy);
        console2.log("strategy paused by the mark:", paused);
        uint256 drop = pps >= 1e18 ? 0 : 1e18 - pps;
        assertEq(paused, drop > threshold, "the mark pauses only past the deviation threshold");
    }

    /// @notice A PAUSE DOES NOT STOP TRADING. `executeHooks` does not check the pause flag: deposits are refused
    ///         while the manager keeps trading. Useful to unwind during an upkeep pause; it also means the PPS
    ///         auto-pause is not a brake on the manager. Only a hooks-root veto is.
    function test_Break_PausedStrategyStillTrades() public {
        _requireLive();
        vm.prank(manager);
        IBscSuperVaultAggregator(SV_AGGREGATOR).pauseStrategy(strategy);
        assertTrue(IBscSuperVaultAggregator(SV_AGGREGATOR).isStrategyPaused(strategy), "paused");

        address lp2 = makeAddr("bStocksLp2");
        deal(USDT, lp2, 1000e18);
        vm.startPrank(lp2);
        IERC20(USDT).approve(superVault, 1000e18);
        vm.expectRevert(bytes4(keccak256("STRATEGY_PAUSED()")));
        IERC4626(superVault).deposit(1000e18, lp2);
        vm.stopPrank();

        uint256 got = _swap(USDT, AAPLB, 1000e18, 0);
        assertGt(got, 0, "the paused Strategy still bought AAPLB");
    }

    /// @notice A REDEEM REQUEST GETS STUCK WHEN PPS FALLS. Fulfilment must pay at least the request-time PPS less
    ///         the controller's redeem slippage (default 0.5%) and at most the current PPS. After a 1% drop,
    ///         an ordinary day for an equity book, no amount satisfies both, until the LP widens their slippage.
    function test_Break_RedeemRequestStuckAfterPpsDrop() public {
        _requireLive();
        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        ISuperVaultRedeemRequest(superVault).requestRedeem(shares, lp, lp);

        _forwardPps(0.99e18);
        uint256 atCurrent = shares * 0.99e18 / 1e18;
        uint256 atRequest = shares * 0.995e18 / 1e18;
        vm.startPrank(manager);
        vm.expectPartialRevert(IBscSuperVaultStrategy.BOUNDS_EXCEEDED.selector);
        IBscSuperVaultStrategy(strategy).fulfillRedeemRequests(_one(lp), _oneUint(atCurrent));
        vm.expectPartialRevert(IBscSuperVaultStrategy.BOUNDS_EXCEEDED.selector);
        IBscSuperVaultStrategy(strategy).fulfillRedeemRequests(_one(lp), _oneUint(atRequest));
        vm.stopPrank();

        // The LP's way out: accept 2% and the same request can be fulfilled at the current PPS
        vm.prank(lp);
        IBscSuperVaultStrategy(strategy).setRedeemSlippage(200);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).fulfillRedeemRequests(_one(lp), _oneUint(atCurrent));
        assertEq(IERC4626(superVault).maxWithdraw(lp), atCurrent, "claimable at the current PPS");
    }

    /// @notice An LP asks to leave while everything is in bStocks: the manager cannot fulfil until it sells
    function test_Break_RedeemWhileFullyInvested() public {
        _requireLive();
        for (uint256 i; i < 7; ++i) {
            _swap(USDT, stocks[i], PER_STOCK, 2 * i);
        }
        _assertHeld(USDT, 0, "fully invested");
        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        ISuperVaultRedeemRequest(superVault).requestRedeem(shares, lp, lp);

        vm.prank(manager);
        (bool ok, bytes memory reason) = strategy.call(
            abi.encodeCall(IBscSuperVaultStrategy.fulfillRedeemRequests, (_one(lp), _oneUint(LP_DEPOSIT)))
        );
        assertFalse(ok, "cannot fulfil with no USDT");
        assertEq(bytes4(reason), IBscSuperVaultStrategy.INSUFFICIENT_LIQUIDITY.selector, "no USDT to pay out");
    }

    /// @notice Two committed leaves in ONE `executeHooks` batch
    function test_Break_TwoSwapsOneBatch() public {
        _requireLive();
        BinanceSwapTx memory a = _executableQuote(USDT, AAPLB, 2000e18, 0);
        BinanceSwapTx memory b = _executableQuote(USDT, TSLAB, 3000e18, 12);
        IBscSuperVaultStrategy.ExecuteArgs memory args;
        args.hooks = new address[](2);
        args.hooks[0] = hook;
        args.hooks[1] = hook;
        args.hookCalldata = new bytes[](2);
        args.hookCalldata[0] = _hookData(USDT, AAPLB, 2000e18, a.minReceiveAmount, a.to, a.data);
        args.hookCalldata[1] = _hookData(USDT, TSLAB, 3000e18, b.minReceiveAmount, b.to, b.data);
        args.expectedAssetsOrSharesOut = new uint256[](2);
        args.expectedAssetsOrSharesOut[0] = a.minReceiveAmount;
        args.expectedAssetsOrSharesOut[1] = b.minReceiveAmount;
        args.globalProofs = new bytes32[][](2);
        args.strategyProofs = new bytes32[][](2);
        args.strategyProofs[0] = _proof(0);
        args.strategyProofs[1] = _proof(12);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        assertGe(IERC20(AAPLB).balanceOf(strategy), a.minReceiveAmount, "AAPLB bought");
        assertGe(IERC20(TSLAB).balanceOf(strategy), b.minReceiveAmount, "TSLAB bought");
        _assertHeld(USDT, LP_DEPOSIT - 5000e18, "both header amounts spent");
        assertEq(IERC20(USDT).allowance(strategy, LIQUIDMESH_ROUTER), 0, "no allowance left");
        // The cap accumulator sums the whole transaction (transient: a test body is one transaction)
        assertEq(ApproveAndSwapBinanceHook(hook).txSpent(strategy), 5000e18, "cap counts both swaps");
    }

    /*//////////////////////////////////////////////////////////////
                  GOVERNANCE, ROOT LIFECYCLE AND UPKEEP
    //////////////////////////////////////////////////////////////*/

    /// @notice The guardian's veto of the Strategy's hooks root is the on-chain stop for a manager: with the root
    ///         vetoed no leaf validates, and lifting the veto restores trading. (Fork: the veto is sent from the
    ///         SuperGovernor's address, which is how the guardian's call reaches the aggregator.)
    function test_Break_GuardianVetoStopsTrading() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount);

        vm.prank(SV_GOVERNOR);
        IBscSuperVaultAggregator(SV_AGGREGATOR).setStrategyHooksRootVetoStatus(strategy, true);
        bytes4 sel = _expectRefused(args);
        assertEq(sel, IBscSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector, "vetoed root validates nothing");

        vm.prank(SV_GOVERNOR);
        IBscSuperVaultAggregator(SV_AGGREGATOR).setStrategyHooksRootVetoStatus(strategy, false);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        assertGe(IERC20(AAPLB).balanceOf(strategy), q.minReceiveAmount, "trading restored");
    }

    /// @notice Retiring a leaf: a new root without the AMZNB pair. Until the timelock passes the OLD root still
    ///         authorises AMZNB; once the new root is executed the old proof is dead and the kept leaves need
    ///         proofs against the new tree.
    function test_Break_RootRotationRetiresALeaf() public {
        _requireLive();
        IBscSuperVaultAggregator agg = IBscSuperVaultAggregator(SV_AGGREGATOR);
        bytes32[] memory oldAmznProof = _proof(8);
        bytes32[] memory oldAaplProof = _proof(0);

        // new tree: drop leaves 8 (buy AMZNB) and 9 (sell AMZNB)
        bytes32[] memory kept = new bytes32[](12);
        uint256 k;
        for (uint256 i; i < 14; ++i) {
            if (i != 8 && i != 9) kept[k++] = leaves[i];
        }
        uint256 t0 = block.timestamp;
        vm.prank(manager);
        agg.proposeStrategyHooksRoot(strategy, _root(kept));

        // during the timelock the old root is still live
        BinanceSwapTx memory q = _executableQuote(USDT, AMZNB, 1000e18, 8);
        IBscSuperVaultStrategy.ExecuteArgs memory amzn =
            _args(_hookData(USDT, AMZNB, 1000e18, q.minReceiveAmount, q.to, q.data), 8, q.minReceiveAmount);
        amzn.strategyProofs[0] = oldAmznProof;
        uint256 snap = vm.snapshotState();
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(amzn);
        assertGe(IERC20(AMZNB).balanceOf(strategy), q.minReceiveAmount, "old root still authorises during timelock");
        vm.revertToState(snap);

        vm.warp(t0 + agg.getHooksRootUpdateTimelock() + 1);
        agg.executeStrategyHooksRootUpdate(strategy);
        vm.warp(t0);
        leaves = kept;

        assertEq(_expectRefused(amzn), IBscSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector, "AMZNB retired");

        BinanceSwapTx memory a = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory aapl =
            _args(_hookData(USDT, AAPLB, 1000e18, a.minReceiveAmount, a.to, a.data), 0, a.minReceiveAmount);
        bytes32[] memory newProof = aapl.strategyProofs[0];
        aapl.strategyProofs[0] = oldAaplProof;
        assertEq(_expectRefused(aapl), IBscSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector, "old-tree proof dead");
        aapl.strategyProofs[0] = newProof;
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).executeHooks(aapl);
        assertGe(IERC20(AAPLB).balanceOf(strategy), a.minReceiveAmount, "kept leaf works with a new-tree proof");
    }

    /// @notice A secondary manager (the keeper / session-key path) can trade; once removed it cannot
    function test_Live_SecondaryManagerTrades() public {
        _requireLive();
        address keeper = makeAddr("bStocksKeeper");
        IBscSuperVaultAggregator agg = IBscSuperVaultAggregator(SV_AGGREGATOR);
        vm.prank(manager);
        agg.addSecondaryManager(strategy, keeper);

        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount);
        uint256 snap = vm.snapshotState();
        vm.prank(keeper);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
        assertGe(IERC20(AAPLB).balanceOf(strategy), q.minReceiveAmount, "keeper traded");
        vm.revertToState(snap);

        vm.prank(manager);
        agg.removeSecondaryManager(strategy, keeper);
        vm.prank(keeper);
        vm.expectRevert(IBscSuperVaultStrategy.MANAGER_NOT_AUTHORIZED.selector);
        IBscSuperVaultStrategy(strategy).executeHooks(args);
    }

    /// @notice A vault whose upkeep was never funded: the first PPS update pauses it and marks the PPS stale.
    ///         The manager can still unwind the position; deposits stay shut until upkeep is funded, the
    ///         Strategy is unpaused and a fresh mark lands.
    function test_Break_UnfundedUpkeep_FirstMarkPauses_ManagerUnwinds() public {
        _requireLive();
        IBscSuperVaultAggregator agg = IBscSuperVaultAggregator(SV_AGGREGATOR);
        delete leaves;
        _createVaultAndRoot(); // a second vault; `superVault` / `strategy` now point at it. No _fundUpkeep.
        _deposit(lp, 10_000e18);

        uint256 held = _swap(USDT, AAPLB, 5000e18, 0);
        _forwardPpsRaw(1e18);
        assertTrue(agg.isStrategyPaused(strategy), "no upkeep: the first mark pauses the Strategy");

        deal(USDT, lp, 1000e18);
        vm.startPrank(lp);
        IERC20(USDT).approve(superVault, 1000e18);
        vm.expectRevert(bytes4(keccak256("STRATEGY_PAUSED()")));
        IERC4626(superVault).deposit(1000e18, lp);
        vm.stopPrank();

        _swap(AAPLB, USDT, held, 1);
        _assertHeld(AAPLB, 0, "manager unwound while paused");

        _fundUpkeep();
        vm.prank(manager);
        agg.unpauseStrategy(strategy);
        uint256 pps = IERC20(USDT).balanceOf(strategy) * 1e18 / IERC20(superVault).totalSupply();
        vm.warp(block.timestamp + 2); // a mark must be newer than the unpause
        _forwardPps(pps);
        assertFalse(agg.isStrategyPaused(strategy), "funded and unpaused: the mark lands");
        _deposit(lp, 1000e18);
    }

    /*//////////////////////////////////////////////////////////////
                         SEVERAL LPS, STALE MARKS
    //////////////////////////////////////////////////////////////*/

    /// @notice Two LPs, one trade, one mark: both leave pro rata at the marked PPS
    function test_Live_TwoLps_ExitProRata() public {
        _requireLive();
        address lp2 = makeAddr("bStocksLp2");
        _deposit(lp2, 30_000e18);

        uint256 held = _swap(USDT, NVDAB, 10_000e18, 4);
        _swap(NVDAB, USDT, held, 5);
        uint256 usdtLeft = IERC20(USDT).balanceOf(strategy);
        uint256 pps = usdtLeft * 1e18 / IERC20(superVault).totalSupply();
        _forwardPps(pps);

        uint256 s1 = IERC20(superVault).balanceOf(lp);
        uint256 s2 = IERC20(superVault).balanceOf(lp2);
        vm.prank(lp);
        ISuperVaultRedeemRequest(superVault).requestRedeem(s1, lp, lp);
        vm.prank(lp2);
        ISuperVaultRedeemRequest(superVault).requestRedeem(s2, lp2, lp2);

        // controllers must be sorted ascending
        (address a, uint256 sa, address b, uint256 sb) = lp < lp2 ? (lp, s1, lp2, s2) : (lp2, s2, lp, s1);
        address[] memory who = new address[](2);
        who[0] = a;
        who[1] = b;
        uint256[] memory owed = new uint256[](2);
        owed[0] = sa * pps / 1e18;
        owed[1] = sb * pps / 1e18;
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).fulfillRedeemRequests(who, owed);

        assertEq(IERC4626(superVault).maxWithdraw(lp), s1 * pps / 1e18, "LP 1 claimable");
        assertEq(IERC4626(superVault).maxWithdraw(lp2), s2 * pps / 1e18, "LP 2 claimable");
        // 70k : 30k
        assertApproxEqRel(
            IERC4626(superVault).maxWithdraw(lp) * 3, IERC4626(superVault).maxWithdraw(lp2) * 7, 1e12, "pro rata"
        );
        assertLe(owed[0] + owed[1], usdtLeft, "the Strategy can pay both");
    }

    /// @notice DEPOSITS PRICE AT THE STORED PPS. Between a losing trade and the oracle's next mark a new LP buys
    ///         shares at the old price and takes a share of a loss that happened before they arrived.
    function test_Break_DepositBetweenLossAndMark_SharesTheLoss() public {
        _requireLive();
        BinanceSwapTx memory small = _quoteAt(USDT, AMZNB, 1000e18, "1");
        uint256 fairPerUsdt = small.minReceiveAmount * 100 / 99 * 1e18 / 1000e18; // the 1k quote itself
        BinanceSwapTx memory big = _executableQuote(USDT, AMZNB, 60_000e18, 8, strategy, "99");
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy)
            .executeHooks(_args(_hookData(USDT, AMZNB, 60_000e18, 1, big.to, big.data), 8, 0));
        uint256 nav = (LP_DEPOSIT - 60_000e18) + IERC20(AMZNB).balanceOf(strategy) * 1e18 / fairPerUsdt;
        console2.log("NAV of the 70k vault after the trade:", nav / 1e18);
        // Only meaningful when the clip lost value. In US market hours makers absorb 60k at ~0.3% and this skips.
        if (nav >= LP_DEPOSIT * 98 / 100) {
            vm.skip(true, "the 60k clip lost under 2% (deep market): no loss for a newcomer to share");
        }

        address lp2 = makeAddr("bStocksLp2");
        uint256 minted = _deposit(lp2, 30_000e18);
        assertEq(minted, 30_000e18, "priced at the stale PPS of 1.0");

        uint256 pps = (nav + 30_000e18) * 1e18 / IERC20(superVault).totalSupply();
        _forwardPps(pps);
        uint256 lp2Value = minted * pps / 1e18;
        console2.log("new LP paid 30000, worth after the mark:", lp2Value / 1e18);
        assertLt(lp2Value, 30_000e18 * 995 / 1000, "the newcomer absorbed part of the earlier loss");
    }

    /*//////////////////////////////////////////////////////////////
                       WHAT THE API'S CALLDATA CARRIES
    //////////////////////////////////////////////////////////////*/

    /// @notice The opaque calldata, as far as it can be read: the swap selector and the words that carry the
    ///         request (from, amount, to, minimum, quoted output). An OMS should assert the same before signing.
    ///         Also watches the address in word 7, which the router names as the positive-slippage recipient.
    function test_Live_CalldataEmbedsTheRequest() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0);
        assertEq(bytes4(q.data), bytes4(0xad43f73d), "LiquidMesh swap selector");
        assertEq(address(uint160(_word(q.data, 3))), USDT, "word 3: fromToken");
        assertEq(_word(q.data, 4), 1000e18, "word 4: amount");
        assertEq(address(uint160(_word(q.data, 5))), AAPLB, "word 5: toToken");
        assertEq(_word(q.data, 6), q.minReceiveAmount, "word 6: minimum == API minReceiveAmount");
        uint256 quoted = _word(q.data, 8);
        assertEq(q.minReceiveAmount, quoted * 99 / 100, "minimum is the quote less the 1% slippage asked for");

        address surplusTo = address(uint160(_word(q.data, 7)));
        uint256 surplusBefore = IERC20(AAPLB).balanceOf(surplusTo);
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy)
            .executeHooks(
                _args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, q.minReceiveAmount)
            );
        uint256 got = IERC20(AAPLB).balanceOf(strategy);
        console2.log("quoted:", quoted, "received:", got);
        console2.log("positive-slippage recipient gained:", IERC20(AAPLB).balanceOf(surplusTo) - surplusBefore);
        assertGe(got, q.minReceiveAmount, "received >= minimum");
    }

    /// @notice `slippagePercent = 100` returns a minimum of 1 wei, not 0: the hook's zero-minimum guard does not
    ///         catch a quote that accepts anything. The minimum the manager signs must come from its own
    ///         reference price.
    function test_Break_Slippage100QuotePassesTheZeroGuard() public {
        _requireLive();
        BinanceSwapTx memory q = _executableQuote(USDT, AAPLB, 1000e18, 0, strategy, "100");
        assertEq(q.minReceiveAmount, 1, "API minimum at 100% slippage is 1 wei");
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy)
            .executeHooks(_args(_hookData(USDT, AAPLB, 1000e18, q.minReceiveAmount, q.to, q.data), 0, 0));
        assertGt(IERC20(AAPLB).balanceOf(strategy), 0, "executed with a 1 wei minimum");
    }

    /// @notice Dust-sized trades
    function test_Break_DustTrade() public {
        _requireLive();
        BinanceSwapTx memory q = _quote(USDT, AAPLB, 1e15, strategy); // 0.001 USDT
        console2.log("dust quote minimum:", q.minReceiveAmount);
        (bool ok, bytes4 sel) = _tryExec(
            _args(_hookData(USDT, AAPLB, 1e15, q.minReceiveAmount == 0 ? 1 : q.minReceiveAmount, q.to, q.data), 0, 0)
        );
        console2.log("dust trade executed:", ok);
        console2.logBytes4(sel);
        assertEq(IERC20(USDT).allowance(strategy, LIQUIDMESH_ROUTER), 0, "no allowance left either way");
    }

    /*//////////////////////////////////////////////////////////////
                    MARKET-MAKER LEGS IN STANDARD SWAP MODE
    //////////////////////////////////////////////////////////////*/

    /// @dev One swap whose maker leg SETTLES, through `executeHooks`, as the first trade on the fork. For a
    ///      buy, `index` is `type(uint256).max` and the seven stocks are tried in turn; for a sell it is the
    ///      stock held. A maker leg is valid for a few seconds, so an attempt that does not settle one is rolled
    ///      back and re-quoted. Returns the stock index and the amount received.
    ///      PROOF OF THE FILL (`MakerFillEvidence`): the maker order is read out of the quote's calldata, must
    ///      be unused in the settlement contract before the swap and used after it. The API's route label, a
    ///      write to the settlement contract or a successful swap are not accepted: a maker leg that reverts
    ///      and is replaced by a pool passes all three.
    ///      Skips ONLY when no quote carried a maker leg. If quotes did and none settled, the test fails.
    function _swapWithMakerLeg(bool buy, uint256 amountIn, uint256 index) internal returns (uint256 i, uint256 out) {
        assertEq(tradesOnFork, 0, "a maker-leg swap is the first trade on its fork");
        uint256 makerQuotes;
        uint256 filledWithoutMaker;
        bytes memory lastReason;
        for (uint256 attempt; attempt < 3 * MAX_RETRIES; ++attempt) {
            i = buy ? attempt % 7 : index;
            MakerAttempt result;
            bytes memory reason;
            (result, out, reason) = buy
                ? _makerLegAttempt(USDT, stocks[i], amountIn, 2 * i)
                : _makerLegAttempt(stocks[i], USDT, amountIn, 2 * i + 1);
            if (result == MakerAttempt.NO_MAKER_LEG_QUOTED) continue;
            ++makerQuotes;
            if (result == MakerAttempt.MAKER_ORDER_SETTLED) {
                ++tradesOnFork;
                return (i, out);
            }
            if (result == MakerAttempt.EXECUTED_WITHOUT_MAKER) {
                ++filledWithoutMaker;
                console2.log("swap executed but no maker order settled (pool fallback), re-quoting:", attempt);
            } else {
                lastReason = reason;
                console2.log("maker-leg attempt refused, re-quoting:", attempt);
                console2.logBytes(reason);
            }
        }
        if (makerQuotes == 0) vm.skip(true, "no quote carried a market-maker leg (outside US market hours?)");
        revert(
            string.concat(
                "quotes carried a market-maker leg (",
                vm.toString(makerQuotes),
                ") but no maker order settled; executed without one: ",
                vm.toString(filledWithoutMaker),
                "; last revert: ",
                vm.toString(lastReason)
            )
        );
    }

    enum MakerAttempt {
        NO_MAKER_LEG_QUOTED,
        MAKER_ORDER_SETTLED,
        EXECUTED_WITHOUT_MAKER,
        REFUSED
    }

    /// @dev One quote with market makers allowed and, if its route carries a maker leg, one execution. Anything
    ///      but a settled maker order is rolled back
    function _makerLegAttempt(
        address from,
        address to,
        uint256 amountIn,
        uint256 leafIndex
    )
        internal
        returns (MakerAttempt result, uint256 out, bytes memory reason)
    {
        BinanceSwapTx memory q = _quote(from, to, amountIn, strategy, true);
        if (!q.makerLeg) return (MakerAttempt.NO_MAKER_LEG_QUOTED, 0, "");

        MakerOrder[] memory orders = _makerOrdersIn(q.data, from, to);
        assertGt(orders.length, 0, "a route labelled with a maker leg carries a maker order in its calldata");
        bool[] memory usedBefore = _makerOrdersUsed(MAKER_SETTLEMENT, orders);

        uint256 snap = vm.snapshotState();
        bool ok;
        (ok, reason, out) = _executeQuote(from, to, amountIn, leafIndex, q);
        if (ok && _committedMakerFills(MAKER_SETTLEMENT, orders, usedBefore) != 0) {
            _logSettledOrders(orders, usedBefore);
            return (MakerAttempt.MAKER_ORDER_SETTLED, out, "");
        }
        vm.revertToState(snap);
        return (ok ? MakerAttempt.EXECUTED_WITHOUT_MAKER : MakerAttempt.REFUSED, 0, reason);
    }

    function _logSettledOrders(MakerOrder[] memory orders, bool[] memory usedBefore) internal view {
        for (uint256 k; k < orders.length; ++k) {
            if (usedBefore[k] || !_makerOrderUsed(MAKER_SETTLEMENT, orders[k])) continue;
            console2.log("maker order settled (unused -> used), maker:", orders[k].maker);
            console2.logBytes32(orders[k].id);
        }
    }

    /*//////////////////////////////////////////////////////////////
                                  SWAP
    //////////////////////////////////////////////////////////////*/

    function _swap(address from, address to, uint256 amountIn, uint256 leafIndex) internal override returns (uint256) {
        return _swap(from, to, amountIn, leafIndex, _enableRFQ());
    }

    /// @dev One live swap through `executeHooks`, kept. See `_trade` for what a refusal means
    function _swap(
        address from,
        address to,
        uint256 amountIn,
        uint256 leafIndex,
        bool enableRFQ
    )
        internal
        returns (uint256 out)
    {
        BinanceSwapTx memory q;
        (q, out) = _trade(
            TradeRequest({
                from: from,
                to: to,
                amountIn: amountIn,
                leafIndex: leafIndex,
                wallet: strategy,
                slippage: SLIPPAGE_PERCENT,
                enableRFQ: enableRFQ
            }),
            true
        );
        ++tradesOnFork;
        _record(from, to, amountIn, q);
    }

    /// @dev A quote PROVEN executable on this fork, in the suite's own mode: it went through `executeHooks` with
    ///      its own leaf and filled, and the fork was rolled back to where it was. What a test then does with
    ///      it (execute it, or bend one field and expect a refusal) starts from a quote known to be good, so a
    ///      refusal is the bent field and not a quote the venue would have refused anyway. This is the positive
    ///      control of every negative test that uses it.
    function _executableQuote(
        address from,
        address to,
        uint256 amountIn,
        uint256 leafIndex
    )
        internal
        returns (BinanceSwapTx memory)
    {
        return _executableQuote(from, to, amountIn, leafIndex, strategy, SLIPPAGE_PERCENT);
    }

    /// @dev Same, requested for `wallet` (the router pays its caller whoever the quote names) at `slippage`
    function _executableQuote(
        address from,
        address to,
        uint256 amountIn,
        uint256 leafIndex,
        address wallet,
        string memory slippage
    )
        internal
        returns (BinanceSwapTx memory q)
    {
        (q,) = _trade(
            TradeRequest({
                from: from,
                to: to,
                amountIn: amountIn,
                leafIndex: leafIndex,
                wallet: wallet,
                slippage: slippage,
                enableRFQ: _enableRFQ()
            }),
            false
        );
    }

    struct TradeRequest {
        address from;
        address to;
        uint256 amountIn;
        uint256 leafIndex;
        address wallet;
        string slippage;
        bool enableRFQ;
    }

    /// @dev Quote, execute through `executeHooks`, and either keep the result (`keep`) or roll the fork back
    ///      and return the quote that filled. A venue can refuse a quote on a fork for reasons of its own (a
    ///      pool moved since the fork's block, a maker's few-second validity, a price feed newer than the
    ///      fork), so a refused attempt is re-quoted, `MAX_RETRIES` times.
    ///      If every attempt is refused the test does NOT pass and is NOT silently skipped. The same request is
    ///      run through a fresh Strategy on an untouched fork at the chain head (`_fillsOnUntouchedFork`), and:
    ///      - first trade on this fork (`tradesOnFork == 0`): FAIL, whatever the control says. Nothing this test
    ///        traded can explain it; the message carries the control's result (path broken, or a fork that went
    ///        stale before its first trade: routes are priced against the chain head and a fork ages in seconds).
    ///      - a later trade, refused on the untouched fork as well: FAIL, the path is broken.
    ///      - a later trade, filled on the untouched fork: the refusal is this fork's divergence from the chain
    ///        the venue quotes against (its own earlier trades and its age), which cannot be replayed here.
    ///        The test SKIPS with that reason. Seen in US market hours from the third trade of a test on.
    function _trade(TradeRequest memory r, bool keep) internal returns (BinanceSwapTx memory q, uint256 out) {
        bytes memory lastReason;
        for (uint256 attempt; attempt < MAX_RETRIES; ++attempt) {
            q = _quote(r.from, r.to, r.amountIn, r.wallet, r.slippage, r.enableRFQ);
            uint256 snap = vm.snapshotState();
            bool ok;
            (ok, lastReason, out) = _executeQuote(r.from, r.to, r.amountIn, r.leafIndex, q);
            if (ok) {
                if (!keep) vm.revertToState(snap);
                return (q, out);
            }
            console2.log("attempt refused, re-quoting:", attempt);
            console2.logBytes(lastReason);
        }
        // Refused on this fork every time. Is it this fork, or is the path broken? Ask an untouched fork
        bool controlFilled = _fillsOnUntouchedFork(r);
        if (tradesOnFork == 0) {
            revert(
                string.concat(
                    "swap refused on every attempt as the FIRST trade on this fork (never skipped). ",
                    controlFilled
                        ? "The same request FILLED on an untouched fork: this fork went stale before its first trade"
                        : "The same request was REFUSED on an untouched fork too: the path is broken",
                    "; last revert: ",
                    vm.toString(lastReason)
                )
            );
        }
        if (!controlFilled) {
            revert(
                string.concat(
                    "swap refused on every attempt, on this fork AND on an untouched one: the path is broken",
                    "; last revert: ",
                    vm.toString(lastReason)
                )
            );
        }
        vm.skip(
            true,
            "venue refused a trade on a fork carrying this test's earlier trades; the same request filled on an untouched fork"
        );
    }

    /// @dev A quote for calldata the Strategy must REFUSE (an uncommitted pair), proven good on its own: sent to
    ///      the router by an ordinary funded wallet it fills and pays its minimum. Rolled back. Re-quoted when
    ///      the venue refuses it; fails if none fills
    function _directlyFillableQuote(
        address from,
        address to,
        uint256 amountIn
    )
        internal
        returns (BinanceSwapTx memory q)
    {
        address wallet = makeAddr("bStocksControlWallet");
        bytes memory lastReason;
        for (uint256 attempt; attempt < MAX_RETRIES; ++attempt) {
            q = _quote(from, to, amountIn, strategy);
            uint256 snap = vm.snapshotState();
            deal(from, wallet, amountIn);
            vm.startPrank(wallet);
            IERC20(from).approve(q.to, amountIn);
            bool ok;
            (ok, lastReason) = q.to.call(q.data);
            vm.stopPrank();
            bool paid = ok && IERC20(to).balanceOf(wallet) >= q.minReceiveAmount;
            vm.revertToState(snap);
            if (paid) return q;
        }
        revert(
            string.concat("no quote filled when sent to the router directly; last revert: ", vm.toString(lastReason))
        );
    }

    /// @dev CONTROL for a refused trade: is it this fork, or is the path broken? A second fork is taken at the
    ///      chain head, the hook, vault and root are set up on it exactly as in `setUp`, the Strategy is handed
    ///      `amountIn` of `from`, and the same request is quoted and executed there as that fork's first trade.
    ///      The fork under test is not touched and is selected again before returning.
    function _fillsOnUntouchedFork(TradeRequest memory r) internal returns (bool filled) {
        // The test contract's storage is shared by every fork: keep this fork's deployment, put it back after
        address homeHook = hook;
        address homeVault = superVault;
        address homeStrategy = strategy;
        bytes32[] memory homeLeaves = leaves;
        uint256 homeForkBlock = forkBlock;
        uint256 homeForkTimestamp = forkTimestamp;
        uint256 home = vm.activeFork();

        console2.log("control on an untouched fork:");
        _forkAndSetUp(0);
        filled = _fillsAsFirstTrade(r);
        console2.log("control filled:", filled);

        vm.selectFork(home);
        hook = homeHook;
        superVault = homeVault;
        strategy = homeStrategy;
        leaves = homeLeaves;
        forkBlock = homeForkBlock;
        forkTimestamp = homeForkTimestamp;
    }

    /// @dev On the active fork: hand its Strategy the input and run the request, two quotes at most
    function _fillsAsFirstTrade(TradeRequest memory r) private returns (bool filled) {
        deal(r.from, strategy, r.amountIn);
        for (uint256 attempt; attempt < 2 && !filled; ++attempt) {
            BinanceSwapTx memory q = _quote(r.from, r.to, r.amountIn, strategy, r.slippage, r.enableRFQ);
            (filled,,) = _executeQuote(r.from, r.to, r.amountIn, r.leafIndex, q);
        }
    }

    /// @dev Moves the test to a new fork at the chain head with the whole setup on it: untouched and seconds old
    function _isolatedFork() internal {
        _forkAndSetUp(0);
        tradesOnFork = 0;
    }

    /// @dev Hands the Strategy a position without trading for it, so that what the test does next is the first
    ///      trade on the fork. Sized as what `usdtWorth` buys right now (a quote, nothing is executed)
    function _prefund(address stock, uint256 usdtWorth) internal returns (uint256 held) {
        held = _quote(USDT, stock, usdtWorth, strategy).minReceiveAmount;
        deal(stock, strategy, held);
        assertEq(IERC20(stock).balanceOf(strategy), held, "prefunded position");
    }

    /*//////////////////////////////////////////////////////////////
                                 QUOTES
    //////////////////////////////////////////////////////////////*/

    /// @dev A quote in the suite's own mode (`_enableRFQ`): what every test uses unless it says otherwise
    function _quote(address from, address to, uint256 amountIn, address wallet)
        internal
        returns (BinanceSwapTx memory)
    {
        return _quote(from, to, amountIn, wallet, SLIPPAGE_PERCENT, _enableRFQ());
    }

    function _quote(
        address from,
        address to,
        uint256 amountIn,
        address wallet,
        bool enableRFQ
    )
        internal
        returns (BinanceSwapTx memory)
    {
        return _quote(from, to, amountIn, wallet, SLIPPAGE_PERCENT, enableRFQ);
    }

    /// @dev A quote for the Strategy at a caller-chosen slippage
    function _quoteAt(
        address from,
        address to,
        uint256 amountIn,
        string memory slippage
    )
        internal
        returns (BinanceSwapTx memory)
    {
        return _quote(from, to, amountIn, strategy, slippage, _enableRFQ());
    }

    /// @dev Every quote of the suite comes through here. With `enableRFQ == false` the route must be pools
    ///      only, asserted on each one: a misspelled flag makes bStock pairs default to RFQ on
    function _quote(
        address from,
        address to,
        uint256 amountIn,
        address wallet,
        string memory slippage,
        bool enableRFQ
    )
        internal
        returns (BinanceSwapTx memory)
    {
        _syncClock(enableRFQ);
        for (uint256 i; i < MAX_QUOTE_RETRIES; ++i) {
            try this.quoteExternal(from, to, amountIn, wallet, slippage, enableRFQ) returns (BinanceSwapTx memory r) {
                _syncClock(enableRFQ); // the quote is signed 'now': never execute before it
                if (!enableRFQ) assertFalse(r.makerLeg, "enableRFQ=false: no route may carry a market-maker leg");
                return r;
            } catch (bytes memory reason) {
                // Only a duplicate request, the rate limit and a transient server error are retried; any other
                // status, a changed response shape or a parse problem fails the test
                if (!binanceIsThrottle(reason)) {
                    assembly {
                        revert(add(reason, 0x20), mload(reason))
                    }
                }
                vm.sleep(1500 + 500 * i);
            }
        }
        revert("Binance API still throttling after all retries");
    }

    /// @dev External so the API call can be try/caught
    function quoteExternal(
        address from,
        address to,
        uint256 amountIn,
        address wallet,
        string memory slippage,
        bool enableRFQ
    )
        external
        returns (BinanceSwapTx memory)
    {
        return binanceQuoteAndSwap(56, from, to, amountIn, wallet, slippage, enableRFQ);
    }

    /// @dev Chain time and block number := the real chain's, never backwards. The fork is taken once in
    ///      `setUp`; quotes are issued against real time and maker legs are only valid for a few seconds.
    ///      Only for quotes that may carry maker legs. Pools-only calldata lives 500 s and one venue
    ///      (0xf0f0…5f73) prices from an on-chain feed refreshed every few seconds: moving the fork's clock
    ///      past the feed's last update makes it quote zero and the route reverts `ExecutionFailed`.
    function _syncClock(bool makerLegsPossible) internal {
        if (!makerLegsPossible) return;
        uint256 nowTs = vm.unixTime() / 1000;
        if (nowTs > block.timestamp) vm.warp(nowTs);
        // block NUMBER too: maker legs are also bound to a narrow block window around the real head
        bytes memory raw = vm.rpc("eth_blockNumber", "[]");
        uint256 head;
        for (uint256 i; i < raw.length; ++i) {
            head = (head << 8) | uint8(raw[i]);
        }
        if (head > block.number) vm.roll(head);
    }

    /*//////////////////////////////////////////////////////////////
                           RECORDING A FIXTURE
    //////////////////////////////////////////////////////////////*/

    function _record(address from, address to, uint256 amountIn, BinanceSwapTx memory q) internal {
        if (bytes(vm.envOr("BSTOCKS_RECORD_FIXTURE", string(""))).length == 0) return;
        recFrom.push(from);
        recTo.push(to);
        recAmountIn.push(amountIn);
        recMinOut.push(q.minReceiveAmount);
        recData.push(q.data);
        recTimestamp.push(block.timestamp);
        recBlock.push(block.number);
    }

    /// @dev Writes the swaps this test executed, in order, with the block the fork was taken at. Replayed on a
    ///      fork pinned to that block by `BStocksSuperVaultPinnedForkFullCycle`: same state, same calldata,
    ///      same result
    function _writeFixture() internal {
        string memory path = vm.envOr("BSTOCKS_RECORD_FIXTURE", string(""));
        if (bytes(path).length == 0) return;
        string memory o = "bStocksFullCycle";
        vm.serializeUint(o, "forkBlock", forkBlock);
        vm.serializeUint(o, "forkTimestamp", forkTimestamp);
        vm.serializeBool(o, "enableRFQ", _enableRFQ());
        vm.serializeAddress(o, "from", recFrom);
        vm.serializeAddress(o, "to", recTo);
        vm.serializeUint(o, "amountIn", recAmountIn);
        vm.serializeUint(o, "minReceiveAmount", recMinOut);
        vm.serializeUint(o, "timestamp", recTimestamp);
        vm.serializeUint(o, "blockNumber", recBlock);
        vm.writeJson(vm.serializeBytes(o, "data", recData), path);
        console2.log("fixture written:", path);
    }
}

/// @title BStocksSuperVaultLiveForkRfqOff
/// @notice The whole suite with `enableRFQ=false`: every route is pools only
contract BStocksSuperVaultLiveForkRfqOff is BStocksSuperVaultLiveForkBase {
    function _enableRFQ() internal pure override returns (bool) {
        return false;
    }

    /// @notice With `enableRFQ=false` no route carries a market-maker leg. Pins the flag's spelling: the API
    ///         ignores any other casing, and bStock pairs then default to RFQ on
    function test_Live_RfqOff_NoRouteCarriesAMakerLeg() public {
        _requireLive();
        for (uint256 i; i < 7; ++i) {
            BinanceSwapTx memory q = _quote(USDT, stocks[i], PER_STOCK, strategy, false);
            assertFalse(q.makerLeg, string.concat(symbols[i], ": pools only when RFQ is off"));
        }
    }
}

/// @title BStocksSuperVaultLiveForkRfqOn
/// @notice The whole suite with `enableRFQ=true`: the API still returns standard swaps, and in US market hours
///         their routes may carry market-maker legs. Adds the tests that REQUIRE a maker leg
contract BStocksSuperVaultLiveForkRfqOn is BStocksSuperVaultLiveForkBase {
    function _enableRFQ() internal pure override returns (bool) {
        return true;
    }

    /// @notice With `enableRFQ=true` the API still answers with a standard swap (the parser reverts on anything
    ///         else), and a route with a market-maker leg buys a bStock through the Strategy with no signature
    ///         from the Strategy. Skips when no quote carries a maker leg (outside US market hours)
    function test_Live_MakerLeg_Buy_ThroughTheStrategy() public {
        _requireLive();
        (uint256 i, uint256 out) = _swapWithMakerLeg(true, PER_STOCK, type(uint256).max);
        console2.log(symbols[i], "bought through a maker leg (1e18):", out);
        assertEq(IERC20(stocks[i]).balanceOf(strategy), out, "bStock is held by the Strategy");
        _assertHeld(USDT, LP_DEPOSIT - PER_STOCK, "the header amount spent, less route dust at most");
    }

    /// @notice A settled maker order stays settled: quoting again does not un-use it. (The suite used to clear
    ///         the settlement contract's freshly written slots before every quote, which erased exactly this.)
    function test_Live_MakerLeg_SettledOrderStaysUsedAcrossQuotes() public {
        _requireLive();
        BinanceSwapTx memory q;
        uint256 i;
        for (; i < 7; ++i) {
            q = _quote(USDT, stocks[i], PER_STOCK, strategy, true);
            if (q.makerLeg) break;
        }
        if (i == 7) vm.skip(true, "no quote carried a market-maker leg (outside US market hours?)");

        MakerOrder[] memory orders = _makerOrdersIn(q.data, USDT, stocks[i]);
        bool[] memory usedBefore = _makerOrdersUsed(MAKER_SETTLEMENT, orders);
        (bool ok, bytes memory reason,) = _executeQuote(USDT, stocks[i], PER_STOCK, 2 * i, q);
        if (!ok) revert(string.concat("maker-leg buy refused as the first trade: ", vm.toString(reason)));
        uint256 filled = _committedMakerFills(MAKER_SETTLEMENT, orders, usedBefore);
        if (filled == 0) vm.skip(true, "the route fell back to a pool: no settled maker order to watch");

        _quote(USDT, stocks[i], PER_STOCK, strategy, true);
        _quote(stocks[i], USDT, 1e18, strategy, true);
        assertEq(_committedMakerFills(MAKER_SETTLEMENT, orders, usedBefore), filled, "still used after more quotes");
    }

    /// @notice The sell side. The position is PREFUNDED, so the maker-leg sale is the first trade on the fork:
    ///         the sell route must carry a market-maker leg and its order must settle through the Strategy
    function test_Live_MakerLeg_Sell_ThroughTheStrategy() public {
        _requireLive();
        // Find a bStock whose sell quote carries a maker leg; nothing is executed while looking
        uint256 pick = type(uint256).max;
        uint256 held;
        for (uint256 i; i < 7 && pick == type(uint256).max; ++i) {
            held = _quote(USDT, stocks[i], PER_STOCK, strategy, false).minReceiveAmount;
            if (_quote(stocks[i], USDT, held, strategy, true).makerLeg) pick = i;
        }
        if (pick == type(uint256).max) {
            vm.skip(true, "no sell quote carries a market-maker leg right now (outside US market hours?)");
        }

        deal(stocks[pick], strategy, held);
        (, uint256 out) = _swapWithMakerLeg(false, held, pick);
        console2.log(symbols[pick], "sold through a maker leg for USDT:", out);
        _assertHeld(stocks[pick], 0, "position closed");
        assertEq(IERC20(USDT).balanceOf(strategy), LP_DEPOSIT + out, "proceeds are in the Strategy");
        assertGt(out, PER_STOCK * 90 / 100, "sold near the price it was sized at");
    }

    /// @notice What RFQ adds at size: the same 60k USDT buy quoted with market makers allowed and with pools only.
    ///         Quotes only, nothing is executed. Logs the two minimums; asserts only that allowing makers never
    ///         quotes materially worse
    function test_Live_MakerLeg_QuotedDepth_RfqOnVsOff() public {
        _requireLive();
        uint256 size = 60_000e18;
        for (uint256 i; i < 7; ++i) {
            BinanceSwapTx memory off = _quote(USDT, stocks[i], size, strategy, false);
            BinanceSwapTx memory on = _quote(USDT, stocks[i], size, strategy, true);
            assertFalse(off.makerLeg, "pools only when RFQ is off");
            console2.log(symbols[i], on.makerLeg ? "maker leg: yes" : "maker leg: no");
            console2.log("   min out, RFQ off / on (1e18):", off.minReceiveAmount, on.minReceiveAmount);
            // Two quotes a second apart differ by pool movement; 1% is far outside that
            assertGe(on.minReceiveAmount, off.minReceiveAmount * 99 / 100, "RFQ on is not materially worse");
        }
    }
}
