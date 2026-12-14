// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

// external
import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

// Superform
import { ApproveAndTradeGyldBondHook } from "../../../src/hooks/swappers/gyld/ApproveAndTradeGyldBondHook.sol";
import { GyldTradeGuardHook } from "../../../src/hooks/swappers/gyld/GyldTradeGuardHook.sol";
import { GyldBondRegistry } from "../../../src/accounting/oracles/GyldBondRegistry.sol";
import { GyldBondYieldSourceOracle } from "../../../src/accounting/oracles/GyldBondYieldSourceOracle.sol";
import { GyldTradePolicy } from "../../../src/accounting/oracles/GyldTradePolicy.sol";
import { IGyldTradePolicy } from "../../../src/interfaces/accounting/IGyldTradePolicy.sol";
import { SuperLedgerConfiguration } from "../../../src/accounting/SuperLedgerConfiguration.sol";
import { MockERC20 } from "../../mocks/MockERC20.sol";
import { MockGyldSettlement } from "../../mocks/gyld/MockGyldSettlement.sol";
import { MockGyldNavFeed } from "../../mocks/gyld/MockGyldNavFeed.sol";

/// @dev The deployed SuperVaultStrategy (v2-periphery), as far as these tests drive it.
interface IKatanaSuperVaultStrategy {
    struct ExecuteArgs {
        address[] hooks;
        bytes[] hookCalldata;
        uint256[] expectedAssetsOrSharesOut;
        bytes32[][] globalProofs;
        bytes32[][] strategyProofs;
    }

    error INVALID_HOOK();
    error HOOK_VALIDATION_FAILED();
    error MANAGER_NOT_AUTHORIZED();
    error MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET();
    error OPERATION_FAILED();
    error INSUFFICIENT_LIQUIDITY();

    function executeHooks(ExecuteArgs calldata args) external payable;
    function fulfillRedeemRequests(address[] calldata controllers, uint256[] calldata totalAssetsOut) external;
    function getStoredPPS() external view returns (uint256);
}

/// @dev The deployed SuperVault's ERC-7540 redeem request (deposits and claims are plain ERC-4626)
interface IKatanaSuperVault {
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256);
}

/// @dev The deployed SuperVaultAggregator on Katana: vault creation, root lifecycle, PPS state, pause.
interface IKatanaSuperVaultAggregator {
    struct FeeConfig {
        uint256 performanceFeeBps;
        uint256 managementFeeBps;
        address recipient;
    }

    struct VaultCreationParams {
        address asset;
        string name;
        string symbol;
        address mainManager;
        address[] secondaryManagers;
        uint256 minUpdateInterval;
        uint256 maxStaleness;
        FeeConfig feeConfig;
    }

    function createVault(VaultCreationParams calldata params)
        external
        returns (address superVault, address strategy, address escrow);
    function proposeStrategyHooksRoot(address strategy, bytes32 newRoot) external;
    function executeStrategyHooksRootUpdate(address strategy) external;
    function getHooksRootUpdateTimelock() external view returns (uint256);
    function getStrategyHooksRoot(address strategy) external view returns (bytes32);
    function getPPS(address strategy) external view returns (uint256);
    function pauseStrategy(address strategy) external;
    function addSecondaryManager(address strategy, address manager) external;
    function unpauseStrategy(address strategy) external;
    function isStrategyPaused(address strategy) external view returns (bool);
    function isPPSStale(address strategy) external view returns (bool);
    function getLastUpdateTimestamp(address strategy) external view returns (uint256);

    struct ForwardPPSArgs {
        address[] strategies;
        uint256[] ppss;
        uint256[] timestamps;
        address updateAuthority;
    }

    function forwardPPS(ForwardPPSArgs calldata args) external;
}

/// @dev The deployed SuperGovernor on Katana, as far as hook registration goes.
interface IKatanaSuperGovernor {
    function isHookRegistered(address hook) external view returns (bool);
    function registerHook(address hook) external;
    function hasRole(bytes32 role, address account) external view returns (bool);
    function getMinStaleness() external view returns (uint256);
    function getActivePPSOracle() external view returns (address);
}

/// @dev The slice of `BaseHook` a hostile venue could try to reach mid-leg
interface IKatanaHookLifecycle {
    function setExecutionContext(address caller) external;
    function postExecute(address prevHook, address account, bytes calldata data) external;
}

/// @dev A settlement venue that can misbehave in every way the hook's post-trade reconciliation must catch.
///      The venue is the untrusted party: the root commits the PAIR, never the venue's behaviour, so each mode
///      is something a compromised or malicious venue could do with a validly-rooted leg.
///      - HONEST: pull the input, deliver the quote (the control).
///      - DEPOSIT_MID_LEG: pull the input, deposit all but 1 bp of it into the strategy's own SuperVault (the
///        asset lands back in the strategy, the shares go to the venue), deliver dust. Measured spend collapses
///        to 1 bp, so the price floor is met; only the vault-supply pin can see it.
///      - TAKE_NOTHING: deliver without pulling.          - GIFT_INPUT: send input back instead of pulling.
///      - BURN_OUTPUT: pull, then burn the taker's output token instead of delivering.
///      - OVER_DELIVER: deliver 1% more than quoted.       - REENTER_STRATEGY: call `executeHooks` mid-leg.
///      - ROTATE_HOOK_CONTEXT / CALL_HOOK_POST_EXECUTE: poke the hook's lifecycle mid-leg.
contract HostileVenue {
    enum Mode {
        HONEST,
        DEPOSIT_MID_LEG,
        TAKE_NOTHING,
        GIFT_INPUT,
        BURN_OUTPUT,
        OVER_DELIVER,
        REENTER_STRATEGY,
        ROTATE_HOOK_CONTEXT,
        CALL_HOOK_POST_EXECUTE
    }

    Mode public mode;
    address public vault;
    address public hook;
    bytes public hookData;

    function setVault(address vault_) external {
        vault = vault_;
    }

    function setMode(Mode mode_) external {
        mode = mode_;
    }

    function setHook(address hook_, bytes calldata hookData_) external {
        hook = hook_;
        hookData = hookData_;
    }

    function fill(
        bytes32,
        address taker,
        address inputToken,
        address outputToken,
        uint256 inputAmount,
        uint256 outputAmount,
        uint256
    )
        external
    {
        require(taker == msg.sender, "TAKER_MISMATCH");
        Mode m = mode;
        if (m == Mode.GIFT_INPUT) {
            IERC20(inputToken).transfer(taker, 1);
        } else if (m != Mode.TAKE_NOTHING) {
            IERC20(inputToken).transferFrom(taker, address(this), inputAmount);
        }

        if (m == Mode.DEPOSIT_MID_LEG) {
            uint256 back = inputAmount * 9999 / 10_000;
            IERC20(inputToken).approve(vault, back);
            IERC4626(vault).deposit(back, address(this));
            MockERC20(outputToken).mint(taker, outputAmount / 1000);
            return;
        }
        if (m == Mode.BURN_OUTPUT) {
            MockERC20(outputToken).burn(taker, 1);
            return;
        }
        if (m == Mode.REENTER_STRATEGY) {
            IKatanaSuperVaultStrategy.ExecuteArgs memory none;
            IKatanaSuperVaultStrategy(taker).executeHooks(none);
        } else if (m == Mode.ROTATE_HOOK_CONTEXT) {
            IKatanaHookLifecycle(hook).setExecutionContext(taker);
        } else if (m == Mode.CALL_HOOK_POST_EXECUTE) {
            IKatanaHookLifecycle(hook).postExecute(address(0), taker, hookData);
        }
        MockERC20(outputToken).mint(taker, m == Mode.OVER_DELIVER ? outputAmount + outputAmount / 100 : outputAmount);
    }

    function encodeFill(
        bytes32 quoteId,
        address taker,
        address inputToken,
        address outputToken,
        uint256 inputAmount,
        uint256 outputAmount,
        uint256 expiry
    )
        external
        pure
        returns (bytes memory)
    {
        return abi.encodeCall(
            HostileVenue.fill, (quoteId, taker, inputToken, outputToken, inputAmount, outputAmount, expiry)
        );
    }
}

/// @title GyldRfqStrategyKatanaFork
/// @author Superform Labs
/// @notice The Gyld RFQ route driven through a REAL SuperVault Strategy on a Katana mainnet fork: buy and sell
///         legs, expired quotes, every minimum-output layer, and post-trade reconciliation of the book.
/// @dev What is live and what is not:
///      - LIVE: SuperVaultAggregator, SuperGovernor, the Strategy and SuperVault clones `createVault` makes, the
///        root's propose / timelock / execute, hook registration (sent from the address holding GOVERNOR_ROLE
///        on Katana), an LP's deposit through the SuperVault, and vbUSDC as the cash token.
///      - The trade policy is pointed at the LIVE aggregator, so its pause / PPS checks and its vault-supply
///        pin read the real Strategy instead of `MockSuperVaultStrategyState`.
///      - MOCKED: Gyld's settlement contract, NAV feed and bond token. Gyld has deployed none of them anywhere,
///        so these are the same mocks the rest of the suite uses.
///      - The Gyld contracts themselves are deployed with `new`, not the prod deploy path: `gyldOracleEnabled`
///        is off for Katana and there is no settlement address to configure.
/// @dev Revert surfaces through the Strategy. `build` runs in the Strategy's own frame, so a header or deadline
///      error bubbles RAW. Everything after that (`preExecute`, the venue call, `postExecute`) is an execution
///      the Strategy makes with a low-level call, so the policy, the hook's min-out and the venue's own errors
///      all surface as `OPERATION_FAILED`. Each of those tests pairs the refused call with a control that differs
///      in that one parameter and passes, so the refusal cannot come from somewhere else.
/// @dev Runs against KATANA_RPC_URL, defaulting to the public RPC; skips without connectivity. Excluded from
///      `ftest-ci` with the other Katana forks.
contract GyldRfqStrategyKatanaFork is Test {
    /*//////////////////////////////////////////////////////////////
                           LIVE KATANA ADDRESSES
    //////////////////////////////////////////////////////////////*/

    address internal constant VB_USDC = 0x203A662b0BD271A6ed5a60EdFbd04bFce608FD36; // 6 dp
    address internal constant SV_AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant SV_GOVERNOR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;
    address internal constant GOVERNOR_ROLE_HOLDER = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC; // periphery GOVERNOR

    /*//////////////////////////////////////////////////////////////
                                CONSTANTS
    //////////////////////////////////////////////////////////////*/

    uint256 internal constant LEAF_GUARD = 0;
    uint256 internal constant LEAF_BUY = 1;
    uint256 internal constant LEAF_SELL = 2;
    /// @dev A BUY instance bound to `HostileVenue`: the venue is the untrusted party, so the root can
    ///      only commit the pair, never the venue's behaviour
    uint256 internal constant LEAF_BUY_HOSTILE = 3;

    /// @dev NAV is cash-denominated (8-dp feed): 1.00e8 = one vbUSDC per whole bond, so prices are exact
    uint256 internal constant NAV_AT_ENTRY = 1.0e8;
    uint256 internal constant NAV_AFTER_COUPON = 1.02e8;
    uint16 internal constant ENTRY_PREMIUM_BPS = 200;
    uint16 internal constant EXIT_DISCOUNT_BPS = 200;

    uint256 internal constant CASH_CAP = 1_000_000e6;
    uint256 internal constant BOND_CAP = 1_000_000e18;
    uint256 internal constant LEAF_OBS_AGE = 2 days;
    uint256 internal constant LEAF_PUB_AGE = 1 days;

    uint256 internal constant LP_DEPOSIT = 10_000e6;
    uint256 internal constant TICKET = 1000e6;
    uint256 internal constant TICKET_BONDS = 1000e18;

    /*//////////////////////////////////////////////////////////////
                                 STATE
    //////////////////////////////////////////////////////////////*/

    ApproveAndTradeGyldBondHook internal buyHook;
    ApproveAndTradeGyldBondHook internal sellHook;
    GyldTradeGuardHook internal guardHook;
    ApproveAndTradeGyldBondHook internal hostileBuyHook;
    HostileVenue internal hostileVenue;
    GyldBondRegistry internal registry;
    GyldBondYieldSourceOracle internal oracle;
    GyldTradePolicy internal tradePolicy;
    MockGyldSettlement internal settlement;
    MockGyldNavFeed internal navFeed;
    MockERC20 internal bond;

    address internal superVault;
    address internal strategy;
    address internal manager;
    address internal admin = makeAddr("gyldAdmin");
    address internal lp = makeAddr("lp");
    bytes32[] internal leaves;
    bool internal forked;

    /// @dev The strategy's book, as reconciliation reads it
    struct Book {
        uint256 cash;
        uint256 bonds;
        uint256 bondValue; // oracle mark of the bonds, in cash units
        uint256 supply; // SuperVault share supply
        uint256 pps; // aggregator PPS
    }

    function setUp() public {
        string memory rpc = vm.envOr("KATANA_RPC_URL", string("https://rpc.katana.network"));
        try vm.createSelectFork(rpc) {
            forked = true;
        } catch {
            vm.skip(true);
            return;
        }
        assertEq(block.chainid, 747_474, "fork is Katana mainnet");

        _deployGyld();
        _registerHooks();
        _createVault();
        _installRoot();

        // The NAV is published after the root timelock, so every test starts with a fresh observation.
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);

        // A real LP deposit through the SuperVault funds the strategy.
        deal(VB_USDC, lp, LP_DEPOSIT);
        vm.startPrank(lp);
        IERC20(VB_USDC).approve(superVault, LP_DEPOSIT);
        IERC4626(superVault).deposit(LP_DEPOSIT, lp);
        vm.stopPrank();
        assertEq(IERC20(VB_USDC).balanceOf(strategy), LP_DEPOSIT, "LP cash reached the strategy");
        assertGt(IERC20(superVault).totalSupply(), 0, "LP holds shares");
    }

    /*//////////////////////////////////////////////////////////////
                               BUY AND SELL
    //////////////////////////////////////////////////////////////*/

    /// @notice Guard + buy through `executeHooks`: cash out, bonds in, book reconciles to the unit.
    function test_Buy_ThroughTheStrategy_Reconciles() public {
        Book memory b0 = _book();

        _execArgs(_guardedBuy(_buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours)));

        Book memory b1 = _book();
        _assertBuyReconciles(b0, b1, TICKET, TICKET_BONDS);
        assertEq(b1.bondValue, TICKET, "bought at NAV: the mark equals the cash paid");
        assertTrue(settlement.quoteUsed(keccak256("buy-1")), "the venue consumed the quote");
    }

    /// @notice Buy, coupon accrues, sell everything back: realised P&L is the coupon and the bond book is empty.
    function test_Sell_ThroughTheStrategy_AfterCouponAccrual_Reconciles() public {
        _execArgs(_guardedBuy(_buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours)));

        navFeed.setFreshNav(address(bond), NAV_AFTER_COUPON);
        assertEq(oracle.getTVLByOwnerOfShares(address(bond), strategy), 1020e6, "mark includes the coupon");

        uint256 cashBack = 1020e6;
        deal(VB_USDC, address(settlement), cashBack); // the venue is the cash counterparty
        Book memory b0 = _book();

        _execArgs(_guardedSell(_sellData("sell-1", TICKET_BONDS, cashBack, cashBack, block.timestamp + 1 hours)));

        Book memory b1 = _book();
        _assertSellReconciles(b0, b1, TICKET_BONDS, cashBack);
        assertEq(b1.bonds, 0, "bond book empty");
        assertEq(b1.bondValue, 0, "nothing left to mark");
        assertEq(b1.cash, LP_DEPOSIT + 20e6, "round trip realised the coupon");
    }

    /// @notice A buy and a sell of the same instrument in one `executeHooks` call, both legs reconciled.
    function test_BuyThenSell_OneExecuteHooksCall() public {
        deal(VB_USDC, address(settlement), TICKET);
        Book memory b0 = _book();

        address[] memory hooks = new address[](2);
        hooks[0] = address(buyHook);
        hooks[1] = address(sellHook);
        bytes[] memory datas = new bytes[](2);
        datas[0] = _buyData("buy-2", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours);
        datas[1] = _sellData("sell-2", TICKET_BONDS / 2, TICKET / 2, TICKET / 2, block.timestamp + 1 hours);
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_BUY;
        idx[1] = LEAF_SELL;
        uint256[] memory floors = new uint256[](2);
        floors[0] = TICKET_BONDS;
        floors[1] = TICKET / 2;
        _execArgs(_args(hooks, datas, idx, floors));

        Book memory b1 = _book();
        assertEq(b0.cash - b1.cash, TICKET / 2, "net cash out = buy - sell");
        assertEq(b1.bonds, TICKET_BONDS / 2, "half the bonds kept");
        assertEq(b1.cash + b1.bondValue, b0.cash, "both legs at NAV: book value unchanged");
        _assertNoResidue();
    }

    /*//////////////////////////////////////////////////////////////
                              EXPIRED QUOTES
    //////////////////////////////////////////////////////////////*/

    /// @notice A buy with an expired deadline is refused in `build`, before any approval exists.
    function test_Expired_Buy_RefusedBeforeAnyApproval() public {
        Book memory b0 = _book();
        bytes memory data = _buyData("expired-buy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp - 1);

        IKatanaSuperVaultStrategy.ExecuteArgs memory a1 = _args1(address(buyHook), data, LEAF_BUY, 0);
        vm.expectRevert(ApproveAndTradeGyldBondHook.QUOTE_EXPIRED.selector);
        _execArgs(a1);

        _assertUntouched(b0);
        assertFalse(settlement.quoteUsed(keccak256("expired-buy")), "quote never reached the venue");
    }

    /// @notice A sell quote that was valid when built and expired before it landed is refused.
    function test_Expired_Sell_QuoteThatAgedOut_Refused() public {
        _execArgs(_guardedBuy(_buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours)));
        bytes memory data = _sellData("aged-sell", TICKET_BONDS, TICKET, TICKET, block.timestamp + 60);
        deal(VB_USDC, address(settlement), TICKET);

        vm.warp(block.timestamp + 61);
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory a2 = _args1(address(sellHook), data, LEAF_SELL, 0);
        vm.expectRevert(ApproveAndTradeGyldBondHook.QUOTE_EXPIRED.selector);
        _execArgs(a2);
        _assertUntouched(b0);
    }

    /// @notice The deadline is inclusive: a quote expiring in this very block still fills.
    function test_Expired_DeadlineEqualToNow_StillFills() public {
        Book memory b0 = _book();
        _exec1(address(buyHook), _buyData("edge", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp), LEAF_BUY, 0);
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice The venue enforces its own signed expiry even when the caller's deadline copy says "fresh".
    function test_Expired_AtTheVenue_EvenWithAFreshCallerDeadline() public {
        Book memory b0 = _book();
        bytes memory venue = settlement.encodeFill(
            keccak256("venue-expired"), strategy, VB_USDC, address(bond), TICKET, TICKET_BONDS, block.timestamp - 1
        );
        bytes memory data =
            _swapData(VB_USDC, address(bond), TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours, venue);

        IKatanaSuperVaultStrategy.ExecuteArgs memory a3 = _args1(address(buyHook), data, LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a3);
        _assertUntouched(b0);

        // Control: the same quote with a live venue expiry fills.
        _exec1(
            address(buyHook),
            _buyData("venue-live", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice A filled quote cannot be replayed through the strategy, and the refused replay moves nothing.
    function test_Expired_ReplayOfAFilledQuote_RefusedByTheVenue() public {
        bytes memory data = _buyData("once", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours);
        _exec1(address(buyHook), data, LEAF_BUY, 0);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory a4 = _args1(address(buyHook), data, LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a4);
        _assertUntouched(b0);
    }

    /*//////////////////////////////////////////////////////////////
                              MINIMUM OUTPUT
    //////////////////////////////////////////////////////////////*/

    /// @notice Strategy floor on a buy: `expectedAssetsOrSharesOut` = bonds received passes, +1 is refused.
    function test_MinOut_StrategyFloor_Buy() public {
        Book memory b0 = _book();
        bytes memory refused = _buyData("floor-buy-x", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours);
        IKatanaSuperVaultStrategy.ExecuteArgs memory a5 = _args1(address(buyHook), refused, LEAF_BUY, TICKET_BONDS + 1);
        vm.expectRevert(IKatanaSuperVaultStrategy.MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET.selector);
        _execArgs(a5);
        _assertUntouched(b0);

        bytes memory ok = _buyData("floor-buy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours);
        _exec1(address(buyHook), ok, LEAF_BUY, TICKET_BONDS);
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice Strategy floor on a sell: `expectedAssetsOrSharesOut` = cash received passes, +1 is refused.
    function test_MinOut_StrategyFloor_Sell() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        deal(VB_USDC, address(settlement), TICKET);
        Book memory b0 = _book();

        bytes memory refused = _sellData("floor-sell-x", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours);
        IKatanaSuperVaultStrategy.ExecuteArgs memory a6 = _args1(address(sellHook), refused, LEAF_SELL, TICKET + 1);
        vm.expectRevert(IKatanaSuperVaultStrategy.MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET.selector);
        _execArgs(a6);
        _assertUntouched(b0);

        _exec1(
            address(sellHook),
            _sellData("floor-sell", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours),
            LEAF_SELL,
            TICKET
        );
        _assertSellReconciles(b0, _book(), TICKET_BONDS, TICKET);
    }

    /// @notice Hook `outputMin`: the venue under-delivers by 1 bp; outputMin at the quote refuses, outputMin at
    ///         the delivered amount passes and the book reconciles against what was DELIVERED, not quoted.
    function test_MinOut_HookOutputMin_UnderDelivery() public {
        settlement.setUnderDeliverBps(1);
        uint256 delivered = TICKET_BONDS - TICKET_BONDS / 10_000;
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory a7 = _args1(
            address(buyHook),
            _buyData("short-x", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a7);
        _assertUntouched(b0);

        _exec1(
            address(buyHook),
            _buyData("short", TICKET, TICKET_BONDS, delivered, block.timestamp + 1 hours),
            LEAF_BUY,
            delivered
        );
        _assertBuyReconciles(b0, _book(), TICKET, delivered);
    }

    /// @notice Policy floor on a buy (entry premium 200 bps): at the floor passes, one unit below is refused
    ///         even with `outputMin = 1` and a zero strategy floor. This is the bound on a compromised key.
    function test_MinOut_PolicyFloor_Buy_EntryPremiumCeiling() public {
        uint256 floor_ = Math.mulDiv(TICKET_BONDS, 10_000, 10_000 + ENTRY_PREMIUM_BPS);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory a8 =
            _args1(address(buyHook), _buyData("prem-x", TICKET, floor_ - 1, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a8);
        _assertUntouched(b0);

        _exec1(address(buyHook), _buyData("prem", TICKET, floor_, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        Book memory b1 = _book();
        _assertBuyReconciles(b0, b1, TICKET, floor_);
        // The mark shortfall is exactly the premium the policy allows, never more.
        assertApproxEqAbs(
            b0.cash + b0.bondValue - (b1.cash + b1.bondValue), TICKET - Math.mulDiv(TICKET, 10_000, 10_200), 1
        );
    }

    /// @notice Policy floor on a sell (exit discount 200 bps): 980 vbUSDC for 1000 bonds passes, 1 unit less fails.
    function test_MinOut_PolicyFloor_Sell_ExitDiscount() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        uint256 floor_ = Math.mulDiv(TICKET, 10_000 - EXIT_DISCOUNT_BPS, 10_000);
        assertEq(floor_, 980e6);
        deal(VB_USDC, address(settlement), TICKET);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory a9 = _args1(
            address(sellHook), _sellData("disc-x", TICKET_BONDS, floor_ - 1, 1, block.timestamp + 1 hours), LEAF_SELL, 0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a9);
        _assertUntouched(b0);

        _exec1(address(sellHook), _sellData("disc", TICKET_BONDS, floor_, 1, block.timestamp + 1 hours), LEAF_SELL, 0);
        _assertSellReconciles(b0, _book(), TICKET_BONDS, floor_);
    }

    /// @notice Header sanity is refused in `build`: a zero `outputMin` and a quote below the min.
    function test_MinOut_ZeroMinAndQuoteBelowMin_RefusedInBuild() public {
        IKatanaSuperVaultStrategy.ExecuteArgs memory a10 = _args1(
            address(buyHook), _buyData("zero-min", TICKET, TICKET_BONDS, 0, block.timestamp + 1 hours), LEAF_BUY, 0
        );
        vm.expectRevert(ApproveAndTradeGyldBondHook.MIN_OUT_NOT_VALID.selector);
        _execArgs(a10);

        bytes memory venue = settlement.encodeFill(
            keccak256("quote-low"), strategy, VB_USDC, address(bond), TICKET, TICKET_BONDS, block.timestamp + 1 hours
        );
        bytes memory data =
            _swapData(VB_USDC, address(bond), TICKET, TICKET_BONDS - 1, TICKET_BONDS, block.timestamp + 1 hours, venue);
        IKatanaSuperVaultStrategy.ExecuteArgs memory a11 = _args1(address(buyHook), data, LEAF_BUY, 0);
        vm.expectRevert(ApproveAndTradeGyldBondHook.QUOTE_BELOW_MIN.selector);
        _execArgs(a11);
    }

    /*//////////////////////////////////////////////////////////////
                         POST-TRADE RECONCILIATION
    //////////////////////////////////////////////////////////////*/

    /// @notice The header `inputAmount` is an allowance ceiling, not the spend: the venue takes less, the book
    ///         moves by the measured spend and the leftover allowance is cleared.
    function test_Reconcile_VenueSpendsLessThanAuthorised() public {
        uint256 authorised = 1500e6;
        bytes memory venue = settlement.encodeFill(
            keccak256("partial"), strategy, VB_USDC, address(bond), TICKET, TICKET_BONDS, block.timestamp + 1 hours
        );
        bytes memory data =
            _swapData(VB_USDC, address(bond), authorised, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours, venue);
        Book memory b0 = _book();

        _exec1(address(buyHook), data, LEAF_BUY, TICKET_BONDS);

        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice A venue that tries to pull more than authorised fails the leg and nothing moves.
    function test_Reconcile_VenueOverPull_Refused() public {
        settlement.setOverPullBps(1);
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a12 = _args1(
            address(buyHook),
            _buyData("over", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a12);
        _assertUntouched(b0);
    }

    /// @notice A venue that takes the cash and delivers nothing fails the leg and nothing moves.
    function test_Reconcile_VenueDeliversNothing_Refused() public {
        settlement.setDeliverNothing(true);
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a13 = _args1(
            address(buyHook),
            _buyData("nothing", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a13);
        _assertUntouched(b0);
    }

    /// @notice LP accounting is untouched by trading: share supply, PPS and the LP's claim do not move, and the
    ///         strategy's marked value is conserved across a round trip at NAV.
    function test_Reconcile_LpAccountingUntouchedByARoundTrip() public {
        uint256 lpShares = IERC20(superVault).balanceOf(lp);
        uint256 lpAssets = IERC4626(superVault).convertToAssets(lpShares);
        Book memory b0 = _book();

        _exec1(
            address(buyHook),
            _buyData("rt-buy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        deal(VB_USDC, address(settlement), TICKET);
        _exec1(
            address(sellHook),
            _sellData("rt-sell", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );

        Book memory b1 = _book();
        assertEq(b1.cash, b0.cash, "cash back to the unit");
        assertEq(b1.bonds, 0, "no bonds left");
        assertEq(IERC20(superVault).balanceOf(lp), lpShares, "LP shares unchanged");
        assertEq(IERC4626(superVault).convertToAssets(lpShares), lpAssets, "LP claim unchanged");
        assertEq(b1.supply, b0.supply, "supply unchanged");
        assertEq(b1.pps, b0.pps, "PPS unchanged");
    }

    /*//////////////////////////////////////////////////////////////
                         STRATEGY-LEVEL PERMISSIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice The leaf commits direction: the SELL instance cannot run a cash->bond pair, and neither hook can
    ///         run a pair outside the root.
    function test_Leaf_DirectionAndPairAreCommitted() public {
        bytes memory buyPairOnSellHook =
            _buyData("wrong-dir", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours);
        IKatanaSuperVaultStrategy.ExecuteArgs memory a14 = _args1(address(sellHook), buyPairOnSellHook, LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector);
        _execArgs(a14);

        MockERC20 otherBond = new MockERC20("Other Bond", "OB", 18);
        bytes memory venue = settlement.encodeFill(
            keccak256("other"), strategy, VB_USDC, address(otherBond), TICKET, TICKET_BONDS, block.timestamp + 1 hours
        );
        bytes memory otherPair = _swapData(
            VB_USDC, address(otherBond), TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours, venue
        );
        IKatanaSuperVaultStrategy.ExecuteArgs memory a15 = _args1(address(buyHook), otherPair, LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector);
        _execArgs(a15);
    }

    /// @notice Only a manager can execute, and a paused strategy cannot trade (the policy reads the LIVE pause).
    function test_Strategy_NonManagerAndPausedStrategy_Refused() public {
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(buyHook), _buyData("p", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours), LEAF_BUY, 0
        );

        vm.prank(makeAddr("stranger"));
        vm.expectRevert(IKatanaSuperVaultStrategy.MANAGER_NOT_AUTHORIZED.selector);
        IKatanaSuperVaultStrategy(strategy).executeHooks(a);

        vm.prank(manager);
        IKatanaSuperVaultAggregator(SV_AGGREGATOR).pauseStrategy(strategy);
        assertTrue(IKatanaSuperVaultAggregator(SV_AGGREGATOR).isStrategyPaused(strategy));
        assertGt(
            tradePolicy.previewTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond)),
            0,
            "preview flags the pause"
        );

        Book memory b0 = _book();
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);
    }

    /// @notice A guard leaf with a tight publication bound stops the batch before the trade's approval.
    function test_Guard_StaleNav_StopsTheBatchBeforeTheTrade() public {
        vm.warp(block.timestamp + LEAF_PUB_AGE + 1);
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a16 =
            _guardedBuyArgs(_buyData("stale", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours), 0);
        vm.expectRevert(GyldTradeGuardHook.NAV_PUBLICATION_STALE.selector);
        _execArgs(a16);
        _assertUntouched(b0);
    }

    /*//////////////////////////////////////////////////////////////
                              PER-TRANSACTION CAP
    //////////////////////////////////////////////////////////////*/

    /// @notice The cap is inclusive: exactly `CASH_CAP` fills, one unit over is refused in `build`.
    function test_Cap_InputAtCapFills_OneOverRefusedInBuild() public {
        deal(VB_USDC, strategy, CASH_CAP + 1);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory over = _args1(
            address(buyHook),
            _buyData("cap-x", CASH_CAP + 1, CASH_CAP * 1e12, CASH_CAP * 1e12, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(ApproveAndTradeGyldBondHook.INPUT_EXCEEDS_CAP.selector);
        _execArgs(over);
        _assertUntouched(b0);

        _exec1(
            address(buyHook),
            _buyData("cap", CASH_CAP, CASH_CAP * 1e12, CASH_CAP * 1e12, block.timestamp + 1 hours),
            LEAF_BUY,
            CASH_CAP * 1e12
        );
        _assertBuyReconciles(b0, _book(), CASH_CAP, CASH_CAP * 1e12);
    }

    /// @notice The cap is per TRANSACTION, not per leg: two legs that each fit but together exceed it are refused
    ///         (in the second leg's `preExecute`), and two legs that sum to exactly the cap fill.
    function test_Cap_AccumulatesAcrossLegsOfOneExecuteHooksCall() public {
        deal(VB_USDC, strategy, CASH_CAP);
        uint256 leg = 600_000e6;
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory tooMuch = _twoBuys("acc-1", leg, "acc-2", leg);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(tooMuch);
        _assertUntouched(b0);
        assertFalse(settlement.quoteUsed(keccak256("acc-1")), "first leg rolled back with the second");

        _execArgs(_twoBuys("fit-1", leg, "fit-2", CASH_CAP - leg));
        _assertBuyReconciles(b0, _book(), CASH_CAP, CASH_CAP * 1e12);
    }

    /*//////////////////////////////////////////////////////////////
                    POLICY GATES, READ LIVE THROUGH THE STRATEGY
    //////////////////////////////////////////////////////////////*/

    /// @notice The policy reads the registry live: tightening the entry premium to 50 bps refuses a fill the
    ///         200 bps setting accepted, with no redeploy and no new root.
    function test_Policy_TradeFloorsRetunedLive() public {
        uint256 oldFloor = Math.mulDiv(TICKET_BONDS, 10_000, 10_000 + ENTRY_PREMIUM_BPS);
        uint256 newFloor = Math.mulDiv(TICKET_BONDS, 10_000, 10_050);
        vm.prank(admin);
        registry.setTradeFloors(address(bond), 50, 50);

        vm.expectRevert(abi.encodeWithSelector(GyldTradePolicy.PRICE_OUTSIDE_POLICY.selector, oldFloor, newFloor));
        tradePolicy.validateFill(_fill(IGyldTradePolicy.TradeSide.BUY, TICKET, oldFloor));

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a =
            _args1(address(buyHook), _buyData("tight-x", TICKET, oldFloor, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        _exec1(address(buyHook), _buyData("tight", TICKET, newFloor, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        _assertBuyReconciles(b0, _book(), TICKET, newFloor);
    }

    /// @notice The incident switch: a suspended NAV refuses the buy (`NAV_SUSPENDED`) and the sell
    ///         (`NO_EXIT_MARK`) through the strategy, and lifting it restores the exit.
    function test_Policy_NavSuspended_BothSidesRefused_UntilLifted() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        deal(VB_USDC, address(settlement), TICKET);
        vm.prank(admin);
        registry.setNavSuspended(address(bond), true);

        vm.expectRevert(GyldTradePolicy.NAV_SUSPENDED.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond), "");
        vm.expectRevert(GyldTradePolicy.NO_EXIT_MARK.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.SELL, address(bond), VB_USDC, "");

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory buy_ = _args1(
            address(buyHook),
            _buyData("susp-buy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(buy_);
        IKatanaSuperVaultStrategy.ExecuteArgs memory sell_ = _args1(
            address(sellHook),
            _sellData("susp-sell", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(sell_);
        _assertUntouched(b0);

        vm.prank(admin);
        registry.setNavSuspended(address(bond), false);
        b0 = _book();
        _exec1(
            address(sellHook),
            _sellData("unsusp-sell", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        _assertSellReconciles(b0, _book(), TICKET_BONDS, TICKET);
    }

    /// @notice A governance recovery mark (0.50 per bond, after the 2-day timelock) outranks a feed that still
    ///         says 1.00: buys are refused, and sells are floored against the MARK less the exit discount.
    function test_Policy_RecoveryMark_BuyRefused_SellFlooredAgainstTheMark() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        uint256 mark = 0.5e6; // cash units per whole bond
        vm.startPrank(admin);
        registry.proposeRecoveryNav(address(bond), mark);
        vm.warp(block.timestamp + registry.DEREGISTER_DELAY());
        registry.executeRecoveryNav(address(bond));
        vm.stopPrank();
        _refreshPps();
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);

        assertEq(oracle.getTVLByOwnerOfShares(address(bond), strategy), 500e6, "book marked at the recovery value");
        vm.expectRevert(GyldTradePolicy.RECOVERY_MARK_SET.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond), "");

        uint256 floor_ = Math.mulDiv(500e6, 10_000 - EXIT_DISCOUNT_BPS, 10_000);
        assertEq(floor_, 490e6);
        deal(VB_USDC, address(settlement), 500e6);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory buy_ = _args1(
            address(buyHook),
            _buyData("rec-buy", TICKET, 2 * TICKET_BONDS, 2 * TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(buy_);
        IKatanaSuperVaultStrategy.ExecuteArgs memory low = _args1(
            address(sellHook), _sellData("rec-x", TICKET_BONDS, floor_ - 1, 1, block.timestamp + 1 hours), LEAF_SELL, 0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(low);
        _assertUntouched(b0);

        _exec1(address(sellHook), _sellData("rec", TICKET_BONDS, floor_, 1, block.timestamp + 1 hours), LEAF_SELL, 0);
        _assertSellReconciles(b0, _book(), TICKET_BONDS, floor_);
    }

    /// @notice The bounded exit grace: with a NAV 8 days old (past the 7-day bound, inside a 10-day grace at
    ///         500 bps) a SELL prices against the late NAV at the WIDER discount, a BUY is never graced, the
    ///         tighter guard leaf still stops the sell, and past the window the sell is refused too.
    function test_Policy_ExitGrace_SellPricesAgainstALateNav_BuyNeverGraced() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.prank(admin);
        registry.setEmergencyExit(address(bond), 10 days, 500);
        vm.warp(block.timestamp + 8 days);
        _refreshPps();

        vm.expectRevert(GyldTradePolicy.NAV_PUBLICATION_STALE.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond), "");
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.SELL, address(bond), VB_USDC, "");

        uint256 graceFloor = Math.mulDiv(TICKET, 10_000 - 500, 10_000);
        assertEq(graceFloor, 950e6);
        deal(VB_USDC, address(settlement), TICKET);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory buy_ = _args1(
            address(buyHook),
            _buyData("grace-buy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(buy_);
        IKatanaSuperVaultStrategy.ExecuteArgs memory guarded =
            _guardedSell(_sellData("grace-guarded", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours));
        vm.expectRevert(GyldTradeGuardHook.NAV_PUBLICATION_STALE.selector);
        _execArgs(guarded);
        IKatanaSuperVaultStrategy.ExecuteArgs memory low = _args1(
            address(sellHook),
            _sellData("grace-x", TICKET_BONDS, graceFloor - 1, 1, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(low);
        _assertUntouched(b0);

        // Past the window the exit is refused with the real feed error, not silently permitted.
        uint256 snap = vm.snapshotState();
        vm.warp(block.timestamp + 3 days);
        _refreshPps();
        vm.expectRevert(GyldTradePolicy.NAV_PUBLICATION_STALE.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.SELL, address(bond), VB_USDC, "");
        vm.revertToState(snap);

        _exec1(
            address(sellHook), _sellData("grace", TICKET_BONDS, graceFloor, 1, block.timestamp + 1 hours), LEAF_SELL, 0
        );
        Book memory b1 = _book();
        assertEq(b0.bonds - b1.bonds, TICKET_BONDS, "bonds out");
        assertEq(b1.cash - b0.cash, graceFloor, "cash in at the graced floor");
        _assertLpSideUnchanged(b0, b1);
        _assertNoResidue();
    }

    /// @notice STALE_PPS from the LIVE aggregator: pause then unpause leaves the PPS flagged stale, trades are
    ///         refused, and the first fresh PPS forwarded by the live PPS oracle re-opens them.
    function test_Policy_StalePpsAfterUnpause_RefusedUntilAFreshPpsLands() public {
        IKatanaSuperVaultAggregator agg = IKatanaSuperVaultAggregator(SV_AGGREGATOR);
        vm.startPrank(manager);
        agg.pauseStrategy(strategy);
        agg.unpauseStrategy(strategy);
        vm.stopPrank();
        assertFalse(agg.isStrategyPaused(strategy), "unpaused");
        assertTrue(agg.isPPSStale(strategy), "but the PPS is still stale");

        vm.expectRevert(GyldTradePolicy.STALE_PPS.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond), "");

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(buyHook),
            _buyData("stale-pps", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        vm.warp(block.timestamp + 1); // a post-unpause signature must be strictly newer than the unpause
        _refreshPps();
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);
        _exec1(
            address(buyHook),
            _buyData("fresh-pps", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice `maxPpsAge` is read live from the registry: tightened to one hour, a PPS older than that refuses
    ///         the trade (`PPS_EXPIRED`) until a fresh PPS is forwarded.
    function test_Policy_PpsAgeTightenedLive_ExpiredUntilRefreshed() public {
        vm.prank(admin);
        registry.setMaxPpsAge(1 hours);
        _refreshPps();
        vm.warp(block.timestamp + 1 hours + 1);
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);

        vm.expectRevert(GyldTradePolicy.PPS_EXPIRED.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond), "");

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(buyHook),
            _buyData("old-pps", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        _refreshPps();
        _exec1(
            address(buyHook),
            _buyData("new-pps", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice Without a guard leaf the policy is still the backstop: a NAV published 7 days + 1 s ago refuses
    ///         a buy through the strategy, and a fresh publication re-opens it.
    function test_Policy_StaleNav_RefusedWithoutAGuardLeaf() public {
        vm.warp(block.timestamp + 7 days + 1);
        _refreshPps();

        vm.expectRevert(GyldTradePolicy.NAV_PUBLICATION_STALE.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond), "");

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(buyHook),
            _buyData("stale-nav", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);
        _exec1(
            address(buyHook),
            _buyData("fresh-nav", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /*//////////////////////////////////////////////////////////////
                           VENUE MISBEHAVIOUR
    //////////////////////////////////////////////////////////////*/

    /// @notice The measured-delta attack against the LIVE SuperVault: the venue deposits the strategy's own cash
    ///         back into its vault mid-leg, so the measured spend is 1 bp and the price floor is met with dust.
    ///         The hook's vault-supply pin refuses it; the same venue without the deposit fills.
    function test_Venue_MidLegVaultDeposit_RefusedBySupplyPin() public {
        hostileVenue.setMode(HostileVenue.Mode.DEPOSIT_MID_LEG);
        // What the policy alone would see: 0.1 vbUSDC spent for 1 bond clears the 2% floor.
        tradePolicy.validateFill(_fill(IGyldTradePolicy.TradeSide.BUY, TICKET / 10_000, TICKET_BONDS / 1000));

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(hostileBuyHook), _hostileData("deposit", TICKET_BONDS, TICKET_BONDS / 1000), LEAF_BUY_HOSTILE, 0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);
        assertEq(IERC20(superVault).balanceOf(address(hostileVenue)), 0, "venue minted no shares");

        hostileVenue.setMode(HostileVenue.Mode.HONEST);
        _exec1(
            address(hostileBuyHook), _hostileData("honest", TICKET_BONDS, TICKET_BONDS), LEAF_BUY_HOSTILE, TICKET_BONDS
        );
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice A quote signed for another taker cannot be filled by this strategy.
    function test_Venue_QuoteForAnotherTaker_Refused() public {
        bytes memory venue = settlement.encodeFill(
            keccak256("not-mine"), lp, VB_USDC, address(bond), TICKET, TICKET_BONDS, block.timestamp + 1 hours
        );
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(buyHook),
            _swapData(VB_USDC, address(bond), TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours, venue),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);
        assertFalse(settlement.quoteUsed(keccak256("not-mine")), "quote still live for its real taker");
    }

    /// @notice A paused venue fails the leg; nothing moves and the quote stays unconsumed.
    function test_Venue_Paused_NothingMoves() public {
        settlement.setPaused(true);
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(buyHook),
            _buyData("paused", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        settlement.setPaused(false);
        _execArgs(a);
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice An issuer-style seize of extra bonds during a sell is caught (`INPUT_OVERSPENT`): the allowance
    ///         was scoped, but the balance still fell by more than authorised.
    function test_Venue_SellSeizesExtraBonds_Refused() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        deal(VB_USDC, address(settlement), TICKET);
        settlement.setSeizeExtra(1);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(sellHook),
            _sellData("seize", TICKET_BONDS / 2, TICKET / 2, TICKET / 2, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        settlement.setSeizeExtra(0);
        _execArgs(a);
        _assertSellReconciles(b0, _book(), TICKET_BONDS / 2, TICKET / 2);
    }

    /// @notice On a sell, too, the header amount is a ceiling: 1500 bonds authorised, 1000 taken, the book moves
    ///         by 1000 and 500 stay held.
    function test_Reconcile_SellSpendsLessThanAuthorised() public {
        deal(VB_USDC, strategy, LP_DEPOSIT + 500e6);
        _exec1(address(buyHook), _buyData("buy-15", 1500e6, 1500e18, 1500e18, block.timestamp + 1 hours), LEAF_BUY, 0);
        deal(VB_USDC, address(settlement), TICKET);
        bytes memory venue = settlement.encodeFill(
            keccak256("partial-sell"), strategy, address(bond), VB_USDC, TICKET_BONDS, TICKET, block.timestamp + 1 hours
        );
        Book memory b0 = _book();

        _exec1(
            address(sellHook),
            _swapData(address(bond), VB_USDC, 1500e18, TICKET, TICKET, block.timestamp + 1 hours, venue),
            LEAF_SELL,
            TICKET
        );

        _assertSellReconciles(b0, _book(), TICKET_BONDS, TICKET);
        assertEq(bond.balanceOf(strategy), 500e18, "the unspent authorisation stays as bonds");
    }

    /*//////////////////////////////////////////////////////////////
                         BATCH ATOMICITY AND BUILD
    //////////////////////////////////////////////////////////////*/

    /// @notice Guard + buy + sell in one call where only the SELL breaches the policy: the whole batch reverts,
    ///         the buy is rolled back with it and its quote stays unconsumed.
    function test_Batch_LastLegFails_EarlierLegsRolledBack() public {
        deal(VB_USDC, address(settlement), TICKET);
        Book memory b0 = _book();

        address[] memory hooks = new address[](3);
        hooks[0] = address(guardHook);
        hooks[1] = address(buyHook);
        hooks[2] = address(sellHook);
        bytes[] memory datas = new bytes[](3);
        datas[0] = _guardData();
        datas[1] = _buyData("atomic-buy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours);
        datas[2] = _sellData("atomic-sell", TICKET_BONDS, 979e6, 1, block.timestamp + 1 hours); // under 980 floor
        uint256[] memory idx = new uint256[](3);
        idx[0] = LEAF_GUARD;
        idx[1] = LEAF_BUY;
        idx[2] = LEAF_SELL;
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args(hooks, datas, idx, new uint256[](3));

        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);
        assertFalse(settlement.quoteUsed(keccak256("atomic-buy")), "buy rolled back");
        assertFalse(settlement.quoteUsed(keccak256("atomic-sell")), "sell never landed");
    }

    /// @notice `usePrevHookAmount` is refused in `build` (a signed quote cannot absorb a resized amount), and so
    ///         is a zero deadline. The leaf does not commit either, so the hook is the only line.
    function test_Build_UsePrevAndZeroDeadlineRefused() public {
        bytes memory venue = settlement.encodeFill(
            keccak256("prev"), strategy, VB_USDC, address(bond), TICKET, TICKET_BONDS, block.timestamp + 1 hours
        );
        IKatanaSuperVaultStrategy.ExecuteArgs memory prev = _args1(
            address(buyHook),
            _swapDataFull(
                VB_USDC, address(bond), TICKET, TICKET_BONDS, TICKET_BONDS, true, block.timestamp + 1 hours, venue
            ),
            LEAF_BUY,
            0
        );
        vm.expectRevert(ApproveAndTradeGyldBondHook.USE_PREV_HOOK_NOT_SUPPORTED.selector);
        _execArgs(prev);

        IKatanaSuperVaultStrategy.ExecuteArgs memory zero = _args1(
            address(buyHook),
            _swapData(VB_USDC, address(bond), TICKET, TICKET_BONDS, TICKET_BONDS, 0, venue),
            LEAF_BUY,
            0
        );
        vm.expectRevert(ApproveAndTradeGyldBondHook.QUOTE_EXPIRED.selector);
        _execArgs(zero);
    }

    /*//////////////////////////////////////////////////////////////
                                 GUARD
    //////////////////////////////////////////////////////////////*/

    /// @notice The guard's 2-day observation bound is tighter than the registry's 7 days: a NAV observed 2 days
    ///         + 1 s ago (published now) stops the guarded batch, while the unguarded leg still fills.
    function test_Guard_ObservationStale_StopsTheBatch_PolicyAloneWouldFill() public {
        navFeed.setNav(address(bond), NAV_AT_ENTRY, block.timestamp - LEAF_OBS_AGE - 1, block.timestamp);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory a =
            _guardedBuy(_buyData("obs", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours));
        vm.expectRevert(GyldTradeGuardHook.NAV_OBSERVATION_STALE.selector);
        _execArgs(a);
        _assertUntouched(b0);

        _exec1(
            address(buyHook),
            _buyData("obs-unguarded", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice The guard leaf commits its staleness bounds: an operator cannot loosen them in calldata.
    function test_Guard_LeafCommitsItsBounds() public {
        address[] memory hooks = new address[](2);
        hooks[0] = address(guardHook);
        hooks[1] = address(buyHook);
        bytes[] memory datas = new bytes[](2);
        datas[0] =
            abi.encodePacked(bytes32(0), bytes20(address(bond)), bytes20(VB_USDC), uint256(7 days), uint256(7 days));
        datas[1] = _buyData("loose", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours);
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_GUARD;
        idx[1] = LEAF_BUY;
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args(hooks, datas, idx, new uint256[](2));

        vm.expectRevert(IKatanaSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector);
        _execArgs(a);
    }

    /*//////////////////////////////////////////////////////////////
                                  FUZZ
    //////////////////////////////////////////////////////////////*/

    /// @notice Any buy size and any fill between the policy floor and fair value lands and reconciles; one unit
    ///         under the floor is always refused.
    /// forge-config: default.fuzz.runs = 32
    function testFuzz_Buy_AnyFillInsideThePolicyReconciles(uint256 cashIn, uint256 bondsOut) public {
        cashIn = bound(cashIn, 1e6, LP_DEPOSIT);
        uint256 fair = cashIn * 1e12; // NAV 1.00
        uint256 floor_ = Math.mulDiv(fair, 10_000, 10_000 + ENTRY_PREMIUM_BPS);
        bondsOut = bound(bondsOut, floor_, fair);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory low =
            _args1(address(buyHook), _buyData("fz-x", cashIn, floor_ - 1, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(low);

        _exec1(
            address(buyHook), _buyData("fz", cashIn, bondsOut, bondsOut, block.timestamp + 1 hours), LEAF_BUY, bondsOut
        );
        _assertBuyReconciles(b0, _book(), cashIn, bondsOut);
    }

    /// @notice Any NAV in [0.50, 2.00] and any sell fill between the discount floor and fair value lands and
    ///         reconciles; one unit under the floor is always refused.
    /// forge-config: default.fuzz.runs = 32
    function testFuzz_Sell_AnyNavAnyFillInsideThePolicyReconciles(uint256 navCash, uint256 cashOut) public {
        navCash = bound(navCash, 0.5e6, 2e6); // cash units per whole bond
        navFeed.setFreshNav(address(bond), navCash * 100); // 8-dp feed
        uint256 fair = Math.mulDiv(TICKET_BONDS, navCash, 1e18);
        _exec1(
            address(buyHook),
            _buyData("fz-buy", fair, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );

        uint256 floor_ = Math.mulDiv(fair, 10_000 - EXIT_DISCOUNT_BPS, 10_000);
        cashOut = bound(cashOut, floor_, fair);
        deal(VB_USDC, address(settlement), fair);
        Book memory b0 = _book();

        IKatanaSuperVaultStrategy.ExecuteArgs memory low = _args1(
            address(sellHook), _sellData("fz-x", TICKET_BONDS, floor_ - 1, 1, block.timestamp + 1 hours), LEAF_SELL, 0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(low);

        _exec1(
            address(sellHook),
            _sellData("fz", TICKET_BONDS, cashOut, cashOut, block.timestamp + 1 hours),
            LEAF_SELL,
            cashOut
        );
        _assertSellReconciles(b0, _book(), TICKET_BONDS, cashOut);
        assertEq(bond.balanceOf(strategy), 0, "bond book empty");
    }

    /*//////////////////////////////////////////////////////////////
                  END TO END: THE LP GETS OUT THROUGH THE BONDS
    //////////////////////////////////////////////////////////////*/

    /// @notice 90% of the vault in bonds, the LP asks for everything back: fulfilment is refused for lack of
    ///         cash, the manager sells the bonds through the RFQ route, fulfilment lands and the LP withdraws
    ///         every unit it deposited.
    function test_E2E_LpExit_FundedBySellingTheBonds() public {
        uint256 deployed = 9000e6;
        _exec1(
            address(buyHook), _buyData("e2e-buy", deployed, 9000e18, 9000e18, block.timestamp + 1 hours), LEAF_BUY, 0
        );

        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        IKatanaSuperVault(superVault).requestRedeem(shares, lp, lp);
        uint256 owed = _theoreticalAssets(shares);
        assertEq(owed, LP_DEPOSIT, "flat NAV: the LP is owed what it put in");

        address[] memory controllers = new address[](1);
        controllers[0] = lp;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = owed;
        vm.prank(manager);
        vm.expectRevert(IKatanaSuperVaultStrategy.INSUFFICIENT_LIQUIDITY.selector);
        IKatanaSuperVaultStrategy(strategy).fulfillRedeemRequests(controllers, amounts);

        deal(VB_USDC, address(settlement), deployed);
        Book memory b0 = _book();
        _exec1(
            address(sellHook),
            _sellData("e2e-sell", 9000e18, deployed, deployed, block.timestamp + 1 hours),
            LEAF_SELL,
            deployed
        );
        _assertSellReconciles(b0, _book(), 9000e18, deployed);

        vm.prank(manager);
        IKatanaSuperVaultStrategy(strategy).fulfillRedeemRequests(controllers, amounts);
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);

        assertEq(IERC20(VB_USDC).balanceOf(lp), LP_DEPOSIT, "LP made whole");
        assertEq(IERC20(superVault).totalSupply(), 0, "every share burned");
        assertEq(IERC20(VB_USDC).balanceOf(strategy), 0, "strategy fully unwound");
        assertEq(bond.balanceOf(strategy), 0, "no bonds left behind");
    }

    /// @notice The coupon reaches the LP: NAV 1.00 -> 1.01 on 9,000 of bonds, the validator PPS reflects it, and
    ///         the LP exits with 10,090 after the bonds are sold at the new NAV.
    function test_E2E_CouponReachesTheLp() public {
        _exec1(address(buyHook), _buyData("cp-buy", 9000e6, 9000e18, 9000e18, block.timestamp + 1 hours), LEAF_BUY, 0);
        navFeed.setFreshNav(address(bond), 1.01e8);
        Book memory marked = _book();
        assertEq(marked.cash + marked.bondValue, 10_090e6, "book value after the coupon");

        uint256 pps0 = IKatanaSuperVaultAggregator(SV_AGGREGATOR).getPPS(strategy);
        vm.warp(block.timestamp + 1);
        _forwardPps(Math.mulDiv(pps0, 10_090e6, LP_DEPOSIT));
        navFeed.setFreshNav(address(bond), 1.01e8);

        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        IKatanaSuperVault(superVault).requestRedeem(shares, lp, lp);
        uint256 owed = _theoreticalAssets(shares);
        assertApproxEqAbs(owed, 10_090e6, 1, "owed the coupon");

        deal(VB_USDC, address(settlement), 9090e6);
        _exec1(
            address(sellHook),
            _sellData("cp-sell", 9000e18, 9090e6, 9090e6, block.timestamp + 1 hours),
            LEAF_SELL,
            9090e6
        );

        address[] memory controllers = new address[](1);
        controllers[0] = lp;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = owed;
        vm.prank(manager);
        IKatanaSuperVaultStrategy(strategy).fulfillRedeemRequests(controllers, amounts);
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);

        assertApproxEqAbs(IERC20(VB_USDC).balanceOf(lp), 10_090e6, 1, "LP received deposit + coupon");
        assertLe(IERC20(VB_USDC).balanceOf(strategy), 1, "at most rounding dust stays");
    }

    /*//////////////////////////////////////////////////////////////
                         MORE VENUE MISBEHAVIOUR
    //////////////////////////////////////////////////////////////*/

    /// @notice A venue that delivers without taking anything is not a trade (`NO_INPUT_SPENT`).
    function test_Venue_TakesNothing_Refused() public {
        _assertHostileRefused(HostileVenue.Mode.TAKE_NOTHING);
    }

    /// @notice A venue that pushes input back to the strategy makes the over-spend check meaningless, so it is
    ///         refused by name (`INPUT_BALANCE_INCREASED`) rather than skipped.
    function test_Venue_GiftsInputBack_Refused() public {
        deal(VB_USDC, address(hostileVenue), 1);
        _assertHostileRefused(HostileVenue.Mode.GIFT_INPUT);
    }

    /// @notice A venue (or an issuer with burn powers) that shrinks the strategy's existing bond position
    ///         instead of delivering is refused (`OUTPUT_BALANCE_DECREASED`), not an arithmetic panic.
    function test_Venue_BurnsHeldBonds_Refused() public {
        _exec1(
            address(buyHook),
            _buyData("held", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        _assertHostileRefused(HostileVenue.Mode.BURN_OUTPUT);
    }

    /// @notice A venue cannot re-enter `executeHooks` mid-leg: the strategy's guard refuses it and nothing moves.
    function test_Venue_ReentersTheStrategy_Refused() public {
        _assertHostileRefused(HostileVenue.Mode.REENTER_STRATEGY);
    }

    /// @notice A venue that rotates the hook's execution context mid-leg orphans the leg's snapshot; the hook
    ///         fails closed instead of comparing against a foreign one.
    function test_Venue_RotatesHookContext_FailsClosed() public {
        hostileVenue.setHook(address(hostileBuyHook), "");
        _assertHostileRefused(HostileVenue.Mode.ROTATE_HOOK_CONTEXT);
    }

    /// @notice A venue cannot call the hook's `postExecute` for the strategy: only the account may.
    function test_Venue_CallsHookPostExecute_Refused() public {
        hostileVenue.setHook(address(hostileBuyHook), _hostileData("ignored", TICKET_BONDS, TICKET_BONDS));
        _assertHostileRefused(HostileVenue.Mode.CALL_HOOK_POST_EXECUTE);
    }

    /// @notice Price improvement is fine: the venue delivers 1% more than quoted and the book records what
    ///         ARRIVED.
    function test_Venue_OverDelivers_BookTakesWhatArrived() public {
        hostileVenue.setMode(HostileVenue.Mode.OVER_DELIVER);
        Book memory b0 = _book();
        _exec1(address(hostileBuyHook), _hostileData("better", TICKET_BONDS, TICKET_BONDS), LEAF_BUY_HOSTILE, 1010e18);
        _assertBuyReconciles(b0, _book(), TICKET, 1010e18);
    }

    /*//////////////////////////////////////////////////////////////
                        REGISTRY LIFECYCLE, LIVE
    //////////////////////////////////////////////////////////////*/

    /// @notice Deregistering an instrument the strategy still holds closes BOTH directions: the bonds can no
    ///         longer be sold through this route. Operators must exit before deregistering.
    function test_Registry_DeregisteredWhileHeld_ExitIsClosed() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.startPrank(admin);
        registry.proposeDeregisterInstrument(address(bond));
        vm.warp(block.timestamp + registry.DEREGISTER_DELAY());
        registry.executeDeregisterInstrument(address(bond));
        vm.stopPrank();
        _refreshPps();
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);

        vm.expectRevert(GyldTradePolicy.INSTRUMENT_NOT_REGISTERED.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.SELL, address(bond), VB_USDC, "");

        deal(VB_USDC, address(settlement), TICKET);
        Book memory b0 = _book();
        assertEq(b0.bondValue, 0, "the oracle can no longer mark the position");
        IKatanaSuperVaultStrategy.ExecuteArgs memory sell_ = _args1(
            address(sellHook),
            _sellData("dereg-sell", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(sell_);
        IKatanaSuperVaultStrategy.ExecuteArgs memory buy_ = _args1(
            address(buyHook),
            _buyData("dereg-buy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(buy_);
        _assertUntouched(b0);
        assertEq(bond.balanceOf(strategy), TICKET_BONDS, "position stranded");
    }

    /// @notice A feed change is timelocked and lands SUSPENDED: while pending, trades still price against the
    ///         old feed; once executed nothing trades until governance lifts the suspension; then fills are
    ///         floored against the NEW feed (1.05).
    function test_Registry_FeedChange_PendingThenSuspendedThenNewPrice() public {
        MockGyldNavFeed newFeed = new MockGyldNavFeed(8);
        uint256 newFloor = Math.mulDiv(Math.mulDiv(TICKET, 1e18, 1.05e6), 10_000, 10_000 + ENTRY_PREMIUM_BPS); // 933.7
        // bonds
        uint8 kind = registry.FEED_KIND_GYLD_NATIVE();
        vm.prank(admin);
        registry.proposeFeedChange(address(bond), address(newFeed), kind, 0, 0);

        // Pending: the old feed (1.00) still rules, so the new-feed floor is under the live one.
        IKatanaSuperVaultStrategy.ExecuteArgs memory early =
            _args1(address(buyHook), _buyData("fc-early", TICKET, newFloor, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(early);

        vm.warp(block.timestamp + registry.DEREGISTER_DELAY());
        vm.prank(admin);
        registry.executeFeedChange(address(bond));
        _refreshPps();
        newFeed.setFreshNav(address(bond), 1.05e8);

        vm.expectRevert(GyldTradePolicy.NAV_SUSPENDED.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond), "");

        vm.prank(admin);
        registry.setNavSuspended(address(bond), false);
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory low =
            _args1(address(buyHook), _buyData("fc-x", TICKET, newFloor - 1, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(low);
        _exec1(address(buyHook), _buyData("fc", TICKET, newFloor, 1, block.timestamp + 1 hours), LEAF_BUY, 0);
        _assertBuyReconciles(b0, _book(), TICKET, newFloor);
        assertEq(oracle.getPricePerShare(address(bond)), 1.05e6, "marked on the new feed");
    }

    /// @notice A ZERO recovery mark (total loss) leaves a sell with no price floor, only the hook's non-zero
    ///         `outputMin`, by design; clearing the mark through its own timelock re-opens buys.
    function test_Registry_TotalLossMark_ExitAtAnyPrice_ThenCleared() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.startPrank(admin);
        registry.proposeRecoveryNav(address(bond), 0);
        vm.warp(block.timestamp + registry.DEREGISTER_DELAY());
        registry.executeRecoveryNav(address(bond));
        vm.stopPrank();
        _refreshPps();
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);
        assertEq(oracle.getTVLByOwnerOfShares(address(bond), strategy), 0, "written off");

        deal(VB_USDC, address(settlement), 1);
        Book memory b0 = _book();
        _exec1(address(sellHook), _sellData("salvage", TICKET_BONDS, 1, 1, block.timestamp + 1 hours), LEAF_SELL, 1);
        Book memory b1 = _book();
        assertEq(b1.cash - b0.cash, 1, "salvage of one unit accepted");
        assertEq(b1.bonds, 0, "written-off position exited");
        _assertLpSideUnchanged(b0, b1);
        _assertNoResidue();

        vm.startPrank(admin);
        registry.proposeClearRecoveryNav(address(bond));
        vm.warp(block.timestamp + registry.DEREGISTER_DELAY());
        registry.executeClearRecoveryNav(address(bond));
        vm.stopPrank();
        _refreshPps();
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);
        b0 = _book();
        _exec1(
            address(buyHook),
            _buyData("rebuy", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice The exit grace bounds BOTH clocks when the instrument requires observation time: a republished
    ///         (8-day-old) quote of an 11-day-old observation is outside a 10-day grace and the sell is refused.
    function test_Registry_ExitGrace_ObservationClockAlsoBounded() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        vm.prank(admin);
        registry.setEmergencyExit(address(bond), 10 days, 500);
        navFeed.setNav(address(bond), NAV_AT_ENTRY, block.timestamp - 11 days, block.timestamp - 8 days);

        // Both clocks are past the normal 7 days; the oracle reports the publication clock first, and the
        // policy surfaces that real feed error once the grace declines (the observation is outside it).
        vm.expectRevert(GyldTradePolicy.NAV_PUBLICATION_STALE.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.SELL, address(bond), VB_USDC, "");

        deal(VB_USDC, address(settlement), TICKET);
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(sellHook),
            _sellData("old-obs", TICKET_BONDS, TICKET, TICKET, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        // Same publication age with the observation inside the window: graced.
        navFeed.setNav(address(bond), NAV_AT_ENTRY, block.timestamp - 9 days, block.timestamp - 8 days);
        _execArgs(a);
        assertEq(bond.balanceOf(strategy), 0, "graced exit filled");
    }

    /*//////////////////////////////////////////////////////////////
                      ROOT, REGISTRATION AND MANAGERS
    //////////////////////////////////////////////////////////////*/

    /// @notice Root rotation runs on the live timelock: a proposed root that drops the SELL leaf changes
    ///         nothing until executed; afterwards the old sell proof is dead and the buy works on the new tree.
    function test_Root_RotationRetiresALeafOnlyAfterTheTimelock() public {
        _exec1(
            address(buyHook),
            _buyData("buy-1", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            LEAF_BUY,
            0
        );
        deal(VB_USDC, address(settlement), TICKET);

        bytes32[] memory next = new bytes32[](2);
        next[0] = leaves[LEAF_GUARD];
        next[1] = leaves[LEAF_BUY];
        IKatanaSuperVaultAggregator agg = IKatanaSuperVaultAggregator(SV_AGGREGATOR);
        vm.prank(manager);
        agg.proposeStrategyHooksRoot(strategy, _root(next));

        // Pending: the old tree still rules.
        IKatanaSuperVaultStrategy.ExecuteArgs memory sellHalf = _args1(
            address(sellHook),
            _sellData("pending", TICKET_BONDS / 2, TICKET / 2, TICKET / 2, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        _execArgs(sellHalf);

        vm.warp(block.timestamp + agg.getHooksRootUpdateTimelock() + 1);
        agg.executeStrategyHooksRootUpdate(strategy);
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);

        IKatanaSuperVaultStrategy.ExecuteArgs memory retired = _args1(
            address(sellHook),
            _sellData("retired", TICKET_BONDS / 2, TICKET / 2, TICKET / 2, block.timestamp + 1 hours),
            LEAF_SELL,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector);
        _execArgs(retired);

        delete leaves;
        leaves.push(next[0]);
        leaves.push(next[1]);
        Book memory b0 = _book();
        _execArgs(_guardedBuy(_buyData("new-tree", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours)));
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @notice A hook in the strategy's root but NOT registered with the SuperGovernor is refused
    ///         (`INVALID_HOOK`): the governance registration is a separate, necessary gate.
    function test_Root_UnregisteredHookInTheRoot_Refused() public {
        ApproveAndTradeGyldBondHook rogue = new ApproveAndTradeGyldBondHook(
            address(settlement), CASH_CAP, address(tradePolicy), IGyldTradePolicy.TradeSide.BUY
        );
        bytes32[] memory extra = new bytes32[](1);
        extra[0] = _leaf(address(rogue), abi.encodePacked(VB_USDC, address(bond)));
        _extendRoot(extra);
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);

        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(rogue),
            _buyData("rogue", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours),
            leaves.length - 1,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.INVALID_HOOK.selector);
        _execArgs(a);
    }

    /// @notice A secondary manager added on the live aggregator can run the route.
    function test_Manager_SecondaryManagerCanTrade() public {
        address second = makeAddr("secondManager");
        vm.prank(manager);
        IKatanaSuperVaultAggregator(SV_AGGREGATOR).addSecondaryManager(strategy, second);

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a =
            _guardedBuy(_buyData("second", TICKET, TICKET_BONDS, TICKET_BONDS, block.timestamp + 1 hours));
        vm.prank(second);
        IKatanaSuperVaultStrategy(strategy).executeHooks(a);
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /*//////////////////////////////////////////////////////////////
                            SECOND INSTRUMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Two instruments in one batch, each priced on its own NAV (1.00 and 1.25), both reconciled.
    function test_MultiInstrument_TwoBondsOneBatch() public {
        MockERC20 bond2 = new MockERC20("Gyld Bond 2032", "GB32", 18);
        _registerBond(address(bond2), VB_USDC);
        bytes32[] memory extra = new bytes32[](1);
        extra[0] = _leaf(address(buyHook), abi.encodePacked(VB_USDC, address(bond2)));
        _extendRoot(extra);
        navFeed.setFreshNav(address(bond), NAV_AT_ENTRY);
        navFeed.setFreshNav(address(bond2), 1.25e8);

        address[] memory hooks = new address[](2);
        hooks[0] = address(buyHook);
        hooks[1] = address(buyHook);
        bytes[] memory datas = new bytes[](2);
        datas[0] = _quote("mi-1", VB_USDC, address(bond), TICKET, TICKET_BONDS, TICKET_BONDS);
        datas[1] = _quote("mi-2", VB_USDC, address(bond2), 1250e6, TICKET_BONDS, TICKET_BONDS);
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_BUY;
        idx[1] = leaves.length - 1;
        uint256 cash0 = IERC20(VB_USDC).balanceOf(strategy);
        _execArgs(_args(hooks, datas, idx, new uint256[](2)));

        assertEq(cash0 - IERC20(VB_USDC).balanceOf(strategy), 2250e6, "cash out for both");
        assertEq(bond.balanceOf(strategy), TICKET_BONDS, "bond 1 in");
        assertEq(bond2.balanceOf(strategy), TICKET_BONDS, "bond 2 in");
        assertEq(oracle.getTVLByOwnerOfShares(address(bond2), strategy), 1250e6, "bond 2 marked at its own NAV");
        _assertNoResidue();
        assertEq(bond2.allowance(strategy, address(settlement)), 0, "no bond-2 allowance");
    }

    /// @notice A bond priced against a DIFFERENT cash token cannot be bought with vbUSDC even when the root
    ///         author put that pair in the tree: the policy refuses `CASH_DENOMINATION_MISMATCH`.
    function test_MultiInstrument_CashDenominationMismatch_Refused() public {
        MockERC20 otherCash = new MockERC20("Other USD", "oUSD", 6);
        MockERC20 bond3 = new MockERC20("Gyld Bond oUSD", "GBO", 18);
        _registerBond(address(bond3), address(otherCash));
        bytes32[] memory extra = new bytes32[](1);
        extra[0] = _leaf(address(buyHook), abi.encodePacked(VB_USDC, address(bond3)));
        _extendRoot(extra);
        navFeed.setFreshNav(address(bond3), NAV_AT_ENTRY);

        vm.expectRevert(GyldTradePolicy.CASH_DENOMINATION_MISMATCH.selector);
        tradePolicy.validateTrade(strategy, IGyldTradePolicy.TradeSide.BUY, VB_USDC, address(bond3), "");

        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(buyHook),
            _quote("mismatch", VB_USDC, address(bond3), TICKET, TICKET_BONDS, TICKET_BONDS),
            leaves.length - 1,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);
    }

    /*//////////////////////////////////////////////////////////////
                               ROUND-TRIP FUZZ
    //////////////////////////////////////////////////////////////*/

    /// @notice Buy anywhere inside the premium, sell back everything anywhere inside the discount: the worst
    ///         round-trip loss is bounded by premium and discount together (~3.92% at 2% / 2%), and the LP's
    ///         share supply and stored PPS never move.
    /// forge-config: default.fuzz.runs = 32
    function testFuzz_RoundTrip_LossBoundedByPremiumPlusDiscount(
        uint256 cashIn,
        uint256 buyBps,
        uint256 sellBps
    )
        public
    {
        cashIn = bound(cashIn, 1e6, LP_DEPOSIT);
        uint256 fairBonds = cashIn * 1e12;
        uint256 buyFloor = Math.mulDiv(fairBonds, 10_000, 10_000 + ENTRY_PREMIUM_BPS);
        uint256 bondsOut = bound(buyBps, buyFloor, fairBonds);
        Book memory b0 = _book();
        _exec1(address(buyHook), _buyData("rt-b", cashIn, bondsOut, bondsOut, block.timestamp + 1 hours), LEAF_BUY, 0);

        uint256 fairCash = bondsOut / 1e12;
        uint256 sellFloor = Math.mulDiv(fairCash, 10_000 - EXIT_DISCOUNT_BPS, 10_000) + 1; // past mulDiv truncation
        uint256 cashBack = bound(sellBps, sellFloor, fairCash);
        deal(VB_USDC, address(settlement), cashBack);
        _exec1(
            address(sellHook), _sellData("rt-s", bondsOut, cashBack, cashBack, block.timestamp + 1 hours), LEAF_SELL, 0
        );

        Book memory b1 = _book();
        uint256 worst = cashIn
            - Math.mulDiv(Math.mulDiv(cashIn, 10_000, 10_000 + ENTRY_PREMIUM_BPS), 10_000 - EXIT_DISCOUNT_BPS, 10_000);
        assertLe(b0.cash - b1.cash, worst + 2, "round-trip loss within premium + discount");
        assertEq(b1.bonds, 0, "fully unwound");
        _assertLpSideUnchanged(b0, b1);
        _assertNoResidue();
    }

    /*//////////////////////////////////////////////////////////////
                                  SETUP
    //////////////////////////////////////////////////////////////*/

    function _deployGyld() internal {
        bond = new MockERC20("Gyld Bond 2030", "GB30", 18);
        navFeed = new MockGyldNavFeed(8);
        settlement = new MockGyldSettlement();
        registry = new GyldBondRegistry(admin);
        oracle = new GyldBondYieldSourceOracle(address(new SuperLedgerConfiguration()), address(registry));
        tradePolicy = new GyldTradePolicy(address(registry), address(oracle), SV_AGGREGATOR);

        vm.prank(admin);
        registry.setMaxPpsAge(1 days);
        _registerBond(address(bond), VB_USDC);

        guardHook = new GyldTradeGuardHook(address(oracle));
        buyHook = new ApproveAndTradeGyldBondHook(
            address(settlement), CASH_CAP, address(tradePolicy), IGyldTradePolicy.TradeSide.BUY
        );
        sellHook = new ApproveAndTradeGyldBondHook(
            address(settlement), BOND_CAP, address(tradePolicy), IGyldTradePolicy.TradeSide.SELL
        );
        hostileVenue = new HostileVenue();
        hostileBuyHook = new ApproveAndTradeGyldBondHook(
            address(hostileVenue), CASH_CAP, address(tradePolicy), IGyldTradePolicy.TradeSide.BUY
        );
    }

    /// @dev The instrument as Katana would list it: cash-denominated Gyld-native feed, 2% each way, 7-day clocks
    function _registerBond(address bondToken, address cashToken) internal {
        GyldBondRegistry.InstrumentConfig memory cfg;
        cfg.bondToken = bondToken;
        cfg.navFeed = address(navFeed);
        cfg.navFeedKind = registry.FEED_KIND_GYLD_NATIVE();
        cfg.cashToken = cashToken;
        cfg.maxEntryPremiumBps = ENTRY_PREMIUM_BPS;
        cfg.maxExitDiscountBps = EXIT_DISCOUNT_BPS;
        cfg.maxObservationAge = 7 days;
        cfg.maxPublicationAge = 7 days;
        cfg.requiresObservationTime = true;
        vm.prank(admin);
        registry.registerInstrument(cfg);
    }

    /// @dev The pending governance step, replayed from the address that holds GOVERNOR_ROLE on Katana
    function _registerHooks() internal {
        IKatanaSuperGovernor gov = IKatanaSuperGovernor(SV_GOVERNOR);
        assertTrue(gov.hasRole(keccak256("GOVERNOR_ROLE"), GOVERNOR_ROLE_HOLDER), "role holder drift");
        address[4] memory hooks = [address(guardHook), address(buyHook), address(sellHook), address(hostileBuyHook)];
        vm.startPrank(GOVERNOR_ROLE_HOLDER);
        for (uint256 i; i < hooks.length; ++i) {
            gov.registerHook(hooks[i]);
        }
        vm.stopPrank();
        for (uint256 i; i < hooks.length; ++i) {
            assertTrue(gov.isHookRegistered(hooks[i]), "registered");
        }
    }

    function _createVault() internal {
        manager = makeAddr("gyldManager");
        (superVault, strategy,) = IKatanaSuperVaultAggregator(SV_AGGREGATOR)
            .createVault(
                IKatanaSuperVaultAggregator.VaultCreationParams({
                    asset: VB_USDC,
                    name: "Gyld RFQ Fork",
                    symbol: "svGYLD",
                    mainManager: manager,
                    secondaryManagers: new address[](0),
                    minUpdateInterval: 0,
                    maxStaleness: IKatanaSuperGovernor(SV_GOVERNOR).getMinStaleness() * 100,
                    feeConfig: IKatanaSuperVaultAggregator.FeeConfig({
                            performanceFeeBps: 0, managementFeeBps: 0, recipient: makeAddr("gyldFees")
                        })
                })
            );
        hostileVenue.setVault(superVault);
    }

    /// @dev The RFQ route's leaves, in `LEAF_*` order: what the tree builder must emit for one instrument
    function _installRoot() internal {
        leaves.push(_leaf(address(guardHook), abi.encodePacked(address(bond), VB_USDC, LEAF_OBS_AGE, LEAF_PUB_AGE)));
        leaves.push(_leaf(address(buyHook), abi.encodePacked(VB_USDC, address(bond))));
        leaves.push(_leaf(address(sellHook), abi.encodePacked(address(bond), VB_USDC)));
        leaves.push(_leaf(address(hostileBuyHook), abi.encodePacked(VB_USDC, address(bond))));

        _proposeAndExecuteRoot(_root(leaves));
    }

    function _proposeAndExecuteRoot(bytes32 root) internal {
        IKatanaSuperVaultAggregator agg = IKatanaSuperVaultAggregator(SV_AGGREGATOR);
        vm.prank(manager);
        agg.proposeStrategyHooksRoot(strategy, root);
        vm.warp(block.timestamp + agg.getHooksRootUpdateTimelock() + 1);
        agg.executeStrategyHooksRootUpdate(strategy);
        assertEq(agg.getStrategyHooksRoot(strategy), root, "root installed");
    }

    /// @dev Appends leaves to the live tree and rotates the root through the real timelock
    function _extendRoot(bytes32[] memory extra) internal {
        for (uint256 i; i < extra.length; ++i) {
            leaves.push(extra[i]);
        }
        _proposeAndExecuteRoot(_root(leaves));
    }

    /*//////////////////////////////////////////////////////////////
                              RECONCILIATION
    //////////////////////////////////////////////////////////////*/

    function _book() internal view returns (Book memory b) {
        b.cash = IERC20(VB_USDC).balanceOf(strategy);
        b.bonds = bond.balanceOf(strategy);
        // An unusable feed (suspended, or stale past every window) cannot mark the book; the tests that
        // drive one only compare balances, so the mark is left at zero there instead of reverting here.
        try oracle.getTVLByOwnerOfShares(address(bond), strategy) returns (uint256 v) {
            b.bondValue = v;
        } catch { }
        b.supply = IERC20(superVault).totalSupply();
        b.pps = IKatanaSuperVaultAggregator(SV_AGGREGATOR).getPPS(strategy);
    }

    function _assertBuyReconciles(Book memory b0, Book memory b1, uint256 cashSpent, uint256 bondsIn) internal view {
        assertEq(b0.cash - b1.cash, cashSpent, "cash out = measured spend");
        assertEq(b1.bonds - b0.bonds, bondsIn, "bonds in = delivered");
        assertEq(
            b1.bondValue, Math.mulDiv(b1.bonds, oracle.getPricePerShare(address(bond)), 1e18), "mark = bonds x NAV"
        );
        // The marked book can fall by at most the entry premium the policy allows on this spend.
        uint256 before_ = b0.cash + b0.bondValue;
        uint256 after_ = b1.cash + b1.bondValue;
        if (after_ < before_) {
            assertLe(
                before_ - after_,
                cashSpent - Math.mulDiv(cashSpent, 10_000, 10_000 + ENTRY_PREMIUM_BPS) + 1,
                "loss <= premium"
            );
        }
        _assertLpSideUnchanged(b0, b1);
        _assertNoResidue();
    }

    function _assertSellReconciles(Book memory b0, Book memory b1, uint256 bondsOut, uint256 cashIn) internal view {
        assertEq(b0.bonds - b1.bonds, bondsOut, "bonds out = measured spend");
        assertEq(b1.cash - b0.cash, cashIn, "cash in = delivered");
        uint256 soldValue = Math.mulDiv(bondsOut, oracle.getPricePerShare(address(bond)), 1e18);
        uint256 before_ = b0.cash + b0.bondValue;
        uint256 after_ = b1.cash + b1.bondValue;
        if (after_ < before_) {
            assertLe(before_ - after_, Math.mulDiv(soldValue, EXIT_DISCOUNT_BPS, 10_000) + 1, "loss <= discount");
        }
        _assertLpSideUnchanged(b0, b1);
        _assertNoResidue();
    }

    function _assertLpSideUnchanged(Book memory b0, Book memory b1) internal pure {
        assertEq(b1.supply, b0.supply, "trading never mints or burns vault shares");
        assertEq(b1.pps, b0.pps, "trading never moves the stored PPS");
    }

    /// @dev No allowance survives, and neither hook nor venue-side approval holds anything for the strategy
    function _assertNoResidue() internal view {
        assertEq(IERC20(VB_USDC).allowance(strategy, address(settlement)), 0, "no standing cash allowance");
        assertEq(bond.allowance(strategy, address(settlement)), 0, "no standing bond allowance");
        assertEq(IERC20(VB_USDC).allowance(strategy, address(hostileVenue)), 0, "no standing venue allowance");
        address[4] memory hooks = [address(guardHook), address(buyHook), address(sellHook), address(hostileBuyHook)];
        for (uint256 i; i < hooks.length; ++i) {
            assertEq(IERC20(VB_USDC).balanceOf(hooks[i]), 0, "hook holds no cash");
            assertEq(bond.balanceOf(hooks[i]), 0, "hook holds no bonds");
        }
    }

    function _assertUntouched(Book memory b0) internal view {
        Book memory b1 = _book();
        assertEq(b1.cash, b0.cash, "cash untouched");
        assertEq(b1.bonds, b0.bonds, "bonds untouched");
        _assertLpSideUnchanged(b0, b1);
        _assertNoResidue();
    }

    /*//////////////////////////////////////////////////////////////
                                CALLDATA
    //////////////////////////////////////////////////////////////*/

    /// @dev Any pair on the main settlement: the venue quote and the header agree, deadline one hour out
    function _quote(
        string memory id,
        address inputToken,
        address outputToken,
        uint256 inputAmount,
        uint256 outputAmount,
        uint256 outputMin
    )
        internal
        view
        returns (bytes memory)
    {
        bytes memory venue = settlement.encodeFill(
            keccak256(bytes(id)),
            strategy,
            inputToken,
            outputToken,
            inputAmount,
            outputAmount,
            block.timestamp + 1 hours
        );
        return
            _swapData(inputToken, outputToken, inputAmount, outputAmount, outputMin, block.timestamp + 1 hours, venue);
    }

    function _buyData(
        string memory id,
        uint256 cashIn,
        uint256 bondsOut,
        uint256 outputMin,
        uint256 deadline
    )
        internal
        view
        returns (bytes memory)
    {
        bytes memory venue =
            settlement.encodeFill(keccak256(bytes(id)), strategy, VB_USDC, address(bond), cashIn, bondsOut, deadline);
        return _swapData(VB_USDC, address(bond), cashIn, bondsOut, outputMin, deadline, venue);
    }

    function _sellData(
        string memory id,
        uint256 bondsIn,
        uint256 cashOut,
        uint256 outputMin,
        uint256 deadline
    )
        internal
        view
        returns (bytes memory)
    {
        bytes memory venue =
            settlement.encodeFill(keccak256(bytes(id)), strategy, address(bond), VB_USDC, bondsIn, cashOut, deadline);
        return _swapData(address(bond), VB_USDC, bondsIn, cashOut, outputMin, deadline, venue);
    }

    /// @dev Standard swap layout: 52-byte header, pair, amounts, usePrev, then abi.encode(deadline, venueCalldata)
    function _swapData(
        address inputToken,
        address outputToken,
        uint256 inputAmount,
        uint256 outputQuote,
        uint256 outputMin,
        uint256 deadline,
        bytes memory venue
    )
        internal
        pure
        returns (bytes memory)
    {
        return _swapDataFull(inputToken, outputToken, inputAmount, outputQuote, outputMin, false, deadline, venue);
    }

    function _swapDataFull(
        address inputToken,
        address outputToken,
        uint256 inputAmount,
        uint256 outputQuote,
        uint256 outputMin,
        bool usePrev,
        uint256 deadline,
        bytes memory venue
    )
        internal
        pure
        returns (bytes memory)
    {
        bytes memory payload = abi.encode(deadline, venue);
        return bytes.concat(
            abi.encodePacked(
                bytes32(0),
                bytes20(address(0)),
                bytes20(inputToken),
                bytes20(outputToken),
                inputAmount,
                outputQuote,
                outputMin,
                usePrev,
                payload.length
            ),
            payload
        );
    }

    function _guardData() internal view returns (bytes memory) {
        return abi.encodePacked(bytes32(0), bytes20(address(bond)), bytes20(VB_USDC), LEAF_OBS_AGE, LEAF_PUB_AGE);
    }

    function _guardedBuy(bytes memory tradeData) internal view returns (IKatanaSuperVaultStrategy.ExecuteArgs memory) {
        return _guardedBuyArgs(tradeData, 0);
    }

    function _guardedBuyArgs(
        bytes memory tradeData,
        uint256 floor_
    )
        internal
        view
        returns (IKatanaSuperVaultStrategy.ExecuteArgs memory)
    {
        return _guardedPair(address(buyHook), tradeData, LEAF_BUY, floor_);
    }

    function _guardedSell(bytes memory tradeData) internal view returns (IKatanaSuperVaultStrategy.ExecuteArgs memory) {
        return _guardedPair(address(sellHook), tradeData, LEAF_SELL, 0);
    }

    /// @dev The guard runs FIRST, so a bad NAV stops the batch before any approval is granted
    function _guardedPair(
        address hook,
        bytes memory tradeData,
        uint256 leafIndex,
        uint256 floor_
    )
        internal
        view
        returns (IKatanaSuperVaultStrategy.ExecuteArgs memory)
    {
        address[] memory hooks = new address[](2);
        hooks[0] = address(guardHook);
        hooks[1] = hook;
        bytes[] memory datas = new bytes[](2);
        datas[0] = _guardData();
        datas[1] = tradeData;
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_GUARD;
        idx[1] = leafIndex;
        uint256[] memory floors = new uint256[](2);
        floors[1] = floor_;
        return _args(hooks, datas, idx, floors);
    }

    /*//////////////////////////////////////////////////////////////
                              EXECUTION
    //////////////////////////////////////////////////////////////*/

    function _exec1(address hook, bytes memory data, uint256 leafIndex, uint256 minOut) internal {
        _execArgs(_args1(hook, data, leafIndex, minOut));
    }

    function _execArgs(IKatanaSuperVaultStrategy.ExecuteArgs memory a) internal {
        vm.prank(manager);
        IKatanaSuperVaultStrategy(strategy).executeHooks(a);
    }

    function _args1(
        address hook,
        bytes memory data,
        uint256 leafIndex,
        uint256 minOut
    )
        internal
        view
        returns (IKatanaSuperVaultStrategy.ExecuteArgs memory)
    {
        address[] memory hooks = new address[](1);
        hooks[0] = hook;
        bytes[] memory datas = new bytes[](1);
        datas[0] = data;
        uint256[] memory idx = new uint256[](1);
        idx[0] = leafIndex;
        uint256[] memory out = new uint256[](1);
        out[0] = minOut;
        return _args(hooks, datas, idx, out);
    }

    function _args(
        address[] memory hooks,
        bytes[] memory datas,
        uint256[] memory leafIndex,
        uint256[] memory minOut
    )
        internal
        view
        returns (IKatanaSuperVaultStrategy.ExecuteArgs memory a)
    {
        a.hooks = hooks;
        a.hookCalldata = datas;
        a.expectedAssetsOrSharesOut = minOut;
        a.globalProofs = new bytes32[][](hooks.length);
        a.strategyProofs = new bytes32[][](hooks.length);
        for (uint256 i; i < hooks.length; ++i) {
            a.globalProofs[i] = new bytes32[](0);
            a.strategyProofs[i] = _proof(leafIndex[i]);
        }
    }

    function _hostileData(
        string memory id,
        uint256 quotedBonds,
        uint256 outputMin
    )
        internal
        view
        returns (bytes memory)
    {
        bytes memory venue = hostileVenue.encodeFill(
            keccak256(bytes(id)), strategy, VB_USDC, address(bond), TICKET, quotedBonds, block.timestamp + 1 hours
        );
        return _swapData(VB_USDC, address(bond), TICKET, outputMin, outputMin, block.timestamp + 1 hours, venue);
    }

    function _twoBuys(
        string memory id1,
        uint256 cash1,
        string memory id2,
        uint256 cash2
    )
        internal
        view
        returns (IKatanaSuperVaultStrategy.ExecuteArgs memory)
    {
        address[] memory hooks = new address[](2);
        hooks[0] = address(buyHook);
        hooks[1] = address(buyHook);
        bytes[] memory datas = new bytes[](2);
        datas[0] = _buyData(id1, cash1, cash1 * 1e12, cash1 * 1e12, block.timestamp + 1 hours);
        datas[1] = _buyData(id2, cash2, cash2 * 1e12, cash2 * 1e12, block.timestamp + 1 hours);
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_BUY;
        idx[1] = LEAF_BUY;
        return _args(hooks, datas, idx, new uint256[](2));
    }

    function _fill(
        IGyldTradePolicy.TradeSide side,
        uint256 inputSpent,
        uint256 received
    )
        internal
        view
        returns (IGyldTradePolicy.FillArgs memory)
    {
        bool buy_ = side == IGyldTradePolicy.TradeSide.BUY;
        return IGyldTradePolicy.FillArgs({
            account: strategy,
            side: side,
            inputToken: buy_ ? VB_USDC : address(bond),
            outputToken: buy_ ? address(bond) : VB_USDC,
            inputSpent: inputSpent,
            received: received
        });
    }

    /// @dev Forwards the strategy's current PPS at `block.timestamp` from the LIVE PPS oracle address, the way
    ///      the validator network does. Upkeep cost resolves to zero on Katana, so the update is exempt.
    function _refreshPps() internal {
        _forwardPps(IKatanaSuperVaultAggregator(SV_AGGREGATOR).getPPS(strategy));
    }

    function _forwardPps(uint256 pps) internal {
        IKatanaSuperVaultAggregator agg = IKatanaSuperVaultAggregator(SV_AGGREGATOR);
        address ppsOracle = IKatanaSuperGovernor(SV_GOVERNOR).getActivePPSOracle();
        address[] memory s = new address[](1);
        s[0] = strategy;
        uint256[] memory p = new uint256[](1);
        p[0] = pps;
        uint256[] memory t = new uint256[](1);
        t[0] = block.timestamp;
        vm.prank(ppsOracle);
        agg.forwardPPS(
            IKatanaSuperVaultAggregator.ForwardPPSArgs({
                strategies: s, ppss: p, timestamps: t, updateAuthority: ppsOracle
            })
        );
        assertEq(agg.getLastUpdateTimestamp(strategy), block.timestamp, "PPS refreshed");
        assertFalse(agg.isPPSStale(strategy), "PPS no longer stale");
        assertEq(agg.getPPS(strategy), pps, "PPS stored");
    }

    /// @dev Runs one hostile-venue buy in `mode` and asserts the leg is refused and the book untouched
    function _assertHostileRefused(HostileVenue.Mode mode) internal {
        hostileVenue.setMode(mode);
        Book memory b0 = _book();
        IKatanaSuperVaultStrategy.ExecuteArgs memory a = _args1(
            address(hostileBuyHook),
            _hostileData(vm.toString(uint256(mode)), TICKET_BONDS, TICKET_BONDS),
            LEAF_BUY_HOSTILE,
            0
        );
        vm.expectRevert(IKatanaSuperVaultStrategy.OPERATION_FAILED.selector);
        _execArgs(a);
        _assertUntouched(b0);

        // Control: the same leg against the honest venue fills.
        hostileVenue.setMode(HostileVenue.Mode.HONEST);
        _execArgs(a);
        _assertBuyReconciles(b0, _book(), TICKET, TICKET_BONDS);
    }

    /// @dev What `fulfillRedeemRequests` will accept at most for `shares`, at the stored PPS
    function _theoreticalAssets(uint256 shares) internal view returns (uint256) {
        uint256 precision = 10 ** IERC20Metadata(superVault).decimals();
        return Math.mulDiv(shares, IKatanaSuperVaultStrategy(strategy).getStoredPPS(), precision);
    }

    /*//////////////////////////////////////////////////////////////
                                  MERKLE
    //////////////////////////////////////////////////////////////*/

    /// @dev == SuperVaultAggregator._createLeaf
    function _leaf(address hook, bytes memory args) internal pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(hook, args))));
    }

    /// @dev Sorted-pair tree (OpenZeppelin `MerkleProof`); an odd node is carried up unhashed.
    function _root(bytes32[] memory layer) internal pure returns (bytes32) {
        while (layer.length > 1) {
            layer = _next(layer);
        }
        return layer[0];
    }

    function _next(bytes32[] memory layer) internal pure returns (bytes32[] memory n) {
        n = new bytes32[]((layer.length + 1) / 2);
        for (uint256 i; i < n.length; ++i) {
            uint256 l = 2 * i;
            if (l + 1 < layer.length) {
                (bytes32 a, bytes32 b) = layer[l] < layer[l + 1] ? (layer[l], layer[l + 1]) : (layer[l + 1], layer[l]);
                n[i] = keccak256(abi.encodePacked(a, b));
            } else {
                n[i] = layer[l];
            }
        }
    }

    function _proof(uint256 index) internal view returns (bytes32[] memory proof) {
        bytes32[] memory layer = leaves;
        bytes32[] memory buf = new bytes32[](16);
        uint256 k;
        while (layer.length > 1) {
            uint256 sibling = index ^ 1;
            if (sibling < layer.length) buf[k++] = layer[sibling];
            layer = _next(layer);
            index /= 2;
        }
        proof = new bytes32[](k);
        for (uint256 i; i < k; ++i) {
            proof[i] = buf[i];
        }
    }
}
