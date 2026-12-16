// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// external
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { Test } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";

// Superform
import { IMorpho, MarketParams } from "../../src/vendor/morpho/IMorpho.sol";
import { MorphoBalancesLib } from "../../src/vendor/morpho/MorphoBalancesLib.sol";
import { MorphoHealthCheckHook } from "../../src/hooks/loan/morpho/MorphoHealthCheckHook.sol";
import {
    ArcUsdcStandIn,
    INestVault,
    IArcSuperVaultStrategy,
    IArcSuperVaultAggregator,
    IPredicateRegistryLike
} from "./NestNopalAsyncRedeemArcFork.t.sol";
import {
    ArcPilotDeployHarness,
    IArcGovernorRegistry,
    IMorphoPosition,
    INestQuote
} from "./NestArcStrategyLiveSmokeFork.t.sol";

/// @dev The deployed SuperVaultStrategy's redeem fulfilment and stored PPS (v2-periphery)
interface IArcStrategyRedeem {
    error INSUFFICIENT_LIQUIDITY();

    function fulfillRedeemRequests(address[] calldata controllers, uint256[] calldata totalAssetsOut) external;
    error BOUNDS_EXCEEDED(uint256 minAllowed, uint256 maxAllowed, uint256 actual);

    function setRedeemSlippage(uint16 slippageBps) external;
    function getStoredPPS() external view returns (uint256);
    function ppsExpiration() external view returns (uint256);
}

/// @dev The aggregator's PPS surface: the validator path the PPS oracle drives
interface IArcAggregatorPps {
    struct ForwardPPSArgs {
        address[] strategies;
        uint256[] ppss;
        uint256[] timestamps;
        address updateAuthority;
    }

    function forwardPPS(ForwardPPSArgs calldata args) external;
    function getPPS(address strategy) external view returns (uint256);
    function getLastUpdateTimestamp(address strategy) external view returns (uint256);
    function isPPSStale(address strategy) external view returns (bool);
}

interface IArcGovernorPpsOracle {
    function getActivePPSOracle() external view returns (address);
}

/// @dev The SuperVault's ERC-7540 redeem request (deposit and claim are plain ERC-4626)
interface ISuperVaultRequest {
    error PPS_EXPIRED();

    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256);
}

interface IMorphoOracleLike {
    function price() external view returns (uint256);
}

/// @title SuperCircBtcArcCarryFork
/// @author Superform Labs
/// @notice SuperCircBTC as a product, on an Arc fork: an LP's round trip through a cirBTC-denominated SuperVault,
///         the carry's risks (target LTV, a BTC drawdown, liquidation, interest against the reserve, collateral
///         lock), and the accounting the validators' PPS must reproduce.
/// @dev The carry: the LP deposits cirBTC; the Strategy posts it on Morpho Blue (cirBTC/USDC, LLTV 86%), borrows
///      USDC at the pilot's 50% LTV, deposits 90% of it into Nest nOPAL and keeps 10% as a USDC reserve. The exit
///      runs backwards: redeem nOPAL, repay from proceeds + reserve, withdraw the cirBTC, fulfil the LP.
/// @dev ASSUMPTION: the SuperVault's asset is cirBTC (LPs bring BTC, get BTC back), so BTC moves never reach the
///      PPS. The product note "accounting asset must be USDC" is read as the SuperLedger yield-source accounting
///      of the nOPAL leg, which these tests do not exercise (the hooks carry an unused oracle id). The #1066
///      smoke test's USDC vault is a fork vehicle, not this decision.
/// @dev LIVE ON ARC at the pinned block: Nest's nOPAL vault, compliance proxy and Predicate registry (the
///      registry validates every attestation itself, nothing stubbed); Morpho Blue and the market's oracle and
///      IRM; the SuperVaultAggregator, SuperGovernor and the Strategy/SuperVault `createVault` makes, root
///      timelock, LP deposit / request / fulfil / withdraw; the already-registered ApproveERC20Hook (0x1851),
///      RequestRedeem7540VaultHook and Redeem7540VaultHook.
/// @dev FORK SETUP:
///      - DEPLOYMENT AND REGISTRATION REPLAY: the Nest deposit hook and the Morpho V2 hooks are deployed through
///        `DeployV2OtherHooks` at their prod addresses and registered by pranking the GOVERNOR_ROLE holder;
///      - TEST ATTESTER: Nest's signing key is not available, so the registry owner registers a test key and the
///        attestations are signed with it. Caller binding, expiry, single use and the signature are then checked
///        by the live registry;
///      - USDC STAND-IN: Arc USDC is a facade over the native balance (a precompile revm lacks), so a plain
///        ERC-20 is etched over it and Morpho's and nOPAL's USDC liquidity is re-seeded on the stand-in;
///      - IMPERSONATED FULFILMENT: Nest's redemption fill is pranked from the authority-approved Safe;
///      - PPS: the validator network's update is replayed by pranking the live PPS oracle (`forwardPPS`);
///      - PRICE SHOCKS: the BTC drawdown and rally tests mock the market oracle's `price()`;
///      - NOPAL MARK: the rate does not move at a pinned block, so yield and mark-downs mock Nest's accountant;
///      - SWAP: the pilot's leaf set has no USDC <-> cirBTC swap, so where an exit needs one the balances are
///        dealt at the oracle price (labelled in the test);
///      - NEST LIQUIDITY: `setUp` deals 10M USDC to nOPAL's vault so fills can pay. Live, Nest funds each fill.
/// @dev The fork vault has zero fees and default PPS limits. It is not the production configuration.
/// @dev Runs against ARC_RPC_URL at a pinned block.
contract SuperCircBtcArcCarryFork is Test {
    using Math for uint256;

    struct Attestation {
        string uuid;
        uint256 expiration;
        address attester;
        bytes signature;
    }

    /// @dev The Strategy's book, in the units the carry is managed in
    struct Book {
        uint256 cirBtcIdle;
        uint256 collateral;
        uint256 debt; // USDC, interest accrued to now
        uint256 usdcIdle;
        uint256 nopalShares; // held + pending at Nest
        uint256 nopalValue; // USDC: held + pending at Nest's rate, plus claimable assets
        uint256 price; // Morpho oracle, 1e36-scaled USDC units per cirBTC unit
    }

    /*//////////////////////////////////////////////////////////////
                              LIVE ARC
    //////////////////////////////////////////////////////////////*/

    uint256 internal constant ARC_FORK_BLOCK = 36_298_000;

    address internal constant NEST_VAULT = 0xD258029cF5a177e3306E09Fbea63424543a505c0;
    address internal constant NOPAL = 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165;
    address internal constant ARC_USDC = 0x3600000000000000000000000000000000000000;
    address internal constant NEST_FULFILLER = 0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7;
    address internal constant NEST_COMPLIANCE_PROXY = 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1;
    address internal constant PREDICATE_REGISTRY = 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E;
    address internal constant PREDICATE_GATE = 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef;
    address internal constant NEST_ACCOUNTANT = 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e;

    address internal constant MORPHO = 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD;
    address internal constant CIRBTC = 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0; // 8 dp
    address internal constant MORPHO_ORACLE = 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab;
    address internal constant MORPHO_IRM = 0xF02615d094Fc02fC031C35fe705e175aA4653f20;
    uint256 internal constant MORPHO_LLTV = 0.86e18;
    bytes32 internal constant MORPHO_MARKET_ID = 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d;

    /// @dev The approve hook ALREADY registered on Arc, so the pilot needs no registration for it
    address internal constant APPROVE_ERC20_HOOK = 0x1851A98471ADE4a115B6FB7bd42934a200e58d9E;
    address internal constant REQUEST_REDEEM_HOOK = 0x343Cd015339Be39d62d220313654600BbC24cd08;
    address internal constant REDEEM_HOOK = 0xAaBdD86B2cE655422F319C22765e26CfA6873943;

    address internal constant SV_AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant SV_GOVERNOR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;
    address internal constant GOVERNOR_ROLE_HOLDER = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC;

    /*//////////////////////////////////////////////////////////////
                               PILOT PARAMS
    //////////////////////////////////////////////////////////////*/

    uint256 internal constant LEAF_DEPOSIT = 0;
    uint256 internal constant LEAF_APPROVE = 1;
    uint256 internal constant LEAF_REQUEST = 2;
    uint256 internal constant LEAF_REDEEM = 3;
    uint256 internal constant LEAF_OPEN = 4;
    uint256 internal constant LEAF_CLOSE = 5;
    uint256 internal constant LEAF_HEALTH = 6;
    uint256 internal constant LEAF_WITHDRAW_COLLATERAL = 7;
    uint256 internal constant LEAF_BORROW = 8;

    uint256 internal constant LP_DEPOSIT = 1e8; // 1 cirBTC
    uint256 internal constant TARGET_LTV_BPS = 5000; // the pilot's 50%
    uint256 internal constant RESERVE_BPS = 1000; // 10% of the borrow kept in USDC
    /// @dev Committed in the health-check leaf: 0.86 / 1.6 = 53.75% max LTV, so 50% passes with room and
    ///      anything materially above is refused in the same batch that opens it
    uint256 internal constant MIN_HEALTH_FACTOR = 1.6e18;
    bytes32 internal constant UNUSED_ORACLE_ID = keccak256("carry: the strategy books via its own accounting");

    /*//////////////////////////////////////////////////////////////
                                  STATE
    //////////////////////////////////////////////////////////////*/

    address internal depositHook;
    address internal openHook; // MorphoSupplyAndBorrowHookV2
    address internal closeHook; // MorphoRepayAndWithdrawHookV2
    address internal healthHook; // MorphoHealthCheckHook
    address internal withdrawCollateralHook; // MorphoWithdrawCollateralHookV2
    address internal borrowHook; // MorphoBorrowHookV2

    address internal superVault;
    address internal strategy;
    address internal manager = makeAddr("circManager");
    address internal lp = makeAddr("circLp");
    address internal attester;
    uint256 internal attesterKey;
    uint256 internal attestationNonce;
    bytes32[] internal leaves;

    function setUp() public {
        vm.createSelectFork(vm.envString("ARC_RPC_URL"), ARC_FORK_BLOCK);
        assertEq(block.chainid, 5042, "fork is Arc");

        // fork-only: USDC stand-in, re-seeding the USDC liquidity Morpho and nOPAL hold on Arc
        vm.etch(ARC_USDC, address(new ArcUsdcStandIn()).code);
        deal(ARC_USDC, NOPAL, 10_000_000e6);
        deal(ARC_USDC, MORPHO, 10_000_000e6);

        _deployAndRegister();
        _registerTestAttester();
        _createVaultAndRoot();
        _refreshPps(); // a first validator PPS, so the vault is open for business

        // the LP's deposit through the SuperVault
        deal(CIRBTC, lp, LP_DEPOSIT);
        vm.startPrank(lp);
        IERC20(CIRBTC).approve(superVault, LP_DEPOSIT);
        IERC4626(superVault).deposit(LP_DEPOSIT, lp);
        vm.stopPrank();
        assertEq(IERC20(CIRBTC).balanceOf(strategy), LP_DEPOSIT, "LP cirBTC reached the strategy");
    }

    /*//////////////////////////////////////////////////////////////
                           1. LP ROUND TRIP
    //////////////////////////////////////////////////////////////*/

    /// @notice The whole product, once: LP deposits 1 cirBTC, the Strategy opens the carry at 50% LTV, the LP asks
    ///         for everything back, fulfilment is refused while the cirBTC is posted as collateral, the manager
    ///         unwinds (nOPAL redeem -> repay -> collateral back), the validators publish the NAV and the LP
    ///         withdraws its deposit plus the carry's profit.
    /// @dev A day of nOPAL yield is a +0.10% accountant mark (fork stand-in). The profit lands in USDC, so paying
    ///      it to the LP in cirBTC needs a swap, which the pilot's leaf set does not have (stand-in, labelled).
    function test_LP_RoundTrip_DepositCarryUnwindWithdraw() public {
        (uint256 borrowed,) = _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        Book memory open_ = _book();
        _logBook("after open", open_);
        assertEq(open_.collateral, LP_DEPOSIT, "all the LP's cirBTC is collateral");
        assertEq(open_.cirBtcIdle, 0, "no idle cirBTC");
        assertApproxEqAbs(_ltvBps(open_), TARGET_LTV_BPS, 1, "opened at the target LTV");

        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);

        vm.prank(manager);
        vm.expectRevert(IArcStrategyRedeem.INSUFFICIENT_LIQUIDITY.selector);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(LP_DEPOSIT));

        vm.warp(block.timestamp + 1 days);
        _markNopal(10_010);
        _exitNest();
        Book memory exited = _book();
        console2.log("USDC on hand / debt after 1 day:", exited.usdcIdle, exited.debt);
        assertGt(exited.usdcIdle, exited.debt, "the day's nOPAL yield beat the day's interest");
        _exec1(closeHook, _morphoData(type(uint256).max, type(uint256).max), LEAF_CLOSE, LP_DEPOSIT);
        Book memory closed = _book();
        _logBook("after unwind", closed);
        assertEq(closed.collateral, 0, "collateral released");
        assertEq(closed.debt, 0, "debt repaid");
        assertEq(closed.cirBtcIdle, LP_DEPOSIT, "every unit of cirBTC back");
        assertEq(closed.nopalShares, 0, "nOPAL fully redeemed");
        assertEq(closed.usdcIdle, exited.usdcIdle - exited.debt, "the profit is in USDC");

        uint256 nav = _publishNavPps();
        uint256 owed = _theoreticalAssets(shares);
        assertApproxEqAbs(owed, nav, 1, "owed the published NAV");
        assertGt(owed, LP_DEPOSIT, "more than deposited");

        vm.prank(manager);
        vm.expectRevert(IArcStrategyRedeem.INSUFFICIENT_LIQUIDITY.selector);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));

        _swapUsdcToCirBtcStandIn();
        vm.prank(manager);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);

        console2.log("USDC borrowed / LP profit in cirBTC units:", borrowed, owed - LP_DEPOSIT);
        assertEq(IERC20(CIRBTC).balanceOf(lp), owed, "LP got its cirBTC and the profit");
        assertEq(IERC20(superVault).totalSupply(), 0, "every share burned");
        assertLe(IERC20(CIRBTC).balanceOf(strategy), 2, "only rounding dust left");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "no USDC left");
    }

    /// @notice Deposits price at the STORED PPS. If nOPAL has gained 2% and the validators have not published it
    ///         yet, a second LP buys in cheap: once the NAV is published the first LP's claim is below what it
    ///         was worth before the deposit, and the newcomer's is above what it paid.
    function test_LP_DepositBeforeGainIsPublished_DilutesTheFirstLp() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 firstShares = IERC20(superVault).balanceOf(lp);
        _markNopal(10_200);
        uint256 navBefore = _navCirBtc(_book());
        assertGt(navBefore, LP_DEPOSIT, "unpublished gain, all of it the first LP's");

        address lp2 = makeAddr("circLp2");
        uint256 amount = LP_DEPOSIT / 2;
        deal(CIRBTC, lp2, amount);
        vm.startPrank(lp2);
        IERC20(CIRBTC).approve(superVault, amount);
        uint256 minted = IERC4626(superVault).deposit(amount, lp2);
        vm.stopPrank();
        assertEq(IERC4626(superVault).convertToAssets(minted), amount, "priced at the stored PPS");
        assertEq(IERC20(CIRBTC).balanceOf(strategy), amount, "new cirBTC sits idle until the manager deploys it");

        _publishNavPps();
        uint256 firstClaim = IERC4626(superVault).convertToAssets(firstShares);
        uint256 secondClaim = IERC4626(superVault).convertToAssets(minted);
        console2.log("first LP: worth before the deposit / claim after publishing:", navBefore, firstClaim);
        console2.log("second LP: paid / claim after publishing:", amount, secondClaim);
        assertLt(firstClaim, navBefore, "the first LP shared its gain with the newcomer");
        assertGt(secondClaim, amount, "the newcomer got part of a gain it did not fund");
        assertApproxEqAbs(firstClaim + secondClaim, navBefore + amount, 2, "value conserved");
    }

    /*//////////////////////////////////////////////////////////////
                              2. CARRY RISK
    //////////////////////////////////////////////////////////////*/

    /// @notice The health-check leaf commits a minimum health factor of 1.6 (max ~53.75% LTV). Opening at 55% in
    ///         a batch that carries it is refused whole; 50% passes. The floor only applies when the leaf is in
    ///         the batch (see `test_Risk_HealthFloor_NotEnforcedWithoutTheLeaf`).
    function test_Risk_HealthCheckLeaf_RefusesOpeningAboveTargetLtv() public {
        uint256 snap = vm.snapshotState();
        IArcSuperVaultStrategy.ExecuteArgs memory tooHigh = _openArgs(5500, RESERVE_BPS);
        vm.prank(manager);
        vm.expectPartialRevert(MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(tooHigh);
        Book memory b = _book();
        assertEq(b.collateral, 0, "nothing posted");
        assertEq(b.debt, 0, "nothing borrowed");
        assertEq(b.nopalShares, 0, "nothing deposited");
        vm.revertToState(snap);

        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        console2.log("health factor at 50% LTV:", hf);
        assertApproxEqRel(hf, 1.72e18, 0.001e18, "0.86 / 0.50");
    }

    /// @notice A 20% BTC drawdown: the position is still safe from liquidation (HF ~1.38) but below the committed
    ///         1.6, so a batch carrying the health leaf is refused. A 45% drawdown makes it liquidatable. Seizing
    ///         half the collateral leaves it still liquidatable, and a full liquidation costs the LPs ~4% of NAV.
    function test_Risk_BtcDrawdown_HealthCheckBlocks_ThenLiquidationSeizesCollateral() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 price0 = IMorphoOracleLike(MORPHO_ORACLE).price();

        _mockPrice(price0 * 80 / 100);
        uint256 hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        console2.log("health factor after a 20% drop:", hf);
        assertGt(hf, 1e18, "not liquidatable yet");
        assertLt(hf, MIN_HEALTH_FACTOR, "but below the committed minimum");
        IArcSuperVaultStrategy.ExecuteArgs memory check = _args1(healthHook, _healthData(), LEAF_HEALTH, 0);
        vm.prank(manager);
        vm.expectPartialRevert(MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(check);

        _mockPrice(price0 * 55 / 100);
        hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        console2.log("health factor after a 45% drop:", hf);
        assertLt(hf, 1e18, "liquidatable");

        Book memory before_ = _book();
        address liquidator = makeAddr("liquidator");
        deal(ARC_USDC, liquidator, before_.debt * 2);
        vm.startPrank(liquidator);
        IERC20(ARC_USDC).approve(MORPHO, before_.debt * 2);
        (uint256 seized, uint256 repaid) =
            IMorpho(MORPHO).liquidate(_marketParams(), strategy, before_.collateral / 2, 0, "");
        vm.stopPrank();

        Book memory half = _book();
        console2.log("half liquidation: cirBTC seized / USDC repaid:", seized, repaid);
        assertEq(before_.collateral - half.collateral, seized, "collateral seized from the strategy");
        assertApproxEqAbs(before_.debt - half.debt, repaid, 2, "debt reduced by the liquidator's repayment");
        hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        assertLt(hf, 1e18, "still liquidatable after half the collateral is gone");

        (, uint128 borrowShares,) = IMorphoPosition(MORPHO).position(MORPHO_MARKET_ID, strategy);
        vm.prank(liquidator);
        IMorpho(MORPHO).liquidate(_marketParams(), strategy, 0, borrowShares, "");
        Book memory after_ = _book();
        uint256 navBefore = _navCirBtc(before_);
        uint256 navAfter = _navCirBtc(after_);
        console2.log(
            "full liquidation: collateral left / NAV before / NAV after:", after_.collateral, navBefore, navAfter
        );
        assertEq(after_.debt, 0, "debt fully liquidated");
        assertGt(after_.collateral, 0, "a sliver of collateral survives");
        assertApproxEqRel(navAfter, navBefore * 96 / 100, 0.005e18, "the liquidation incentive costs LPs ~4% of NAV");
    }

    /// @notice The USDC reserve is BORROWED money, so it cannot pay interest: after the nOPAL exit the Strategy
    ///         holds exactly what it borrowed (proceeds + reserve), the debt is that plus interest, and a full
    ///         repay fails, with or without a reserve. Most of the collateral can still come out under the health
    ///         leaf; what stays locked is the buffer for the residual debt, which only nOPAL yield above the
    ///         borrow cost, outside USDC or a cirBTC -> USDC swap clears.
    /// @dev The break-even uses the SPOT borrow rate (one day of accrual). The 60-day figure is logged too but
    ///      understates it: on a fork nobody reacts, so Morpho's adaptive rate decays over the warp.
    function test_Risk_InterestAccrual_ReserveCannotPayInterest() public {
        uint256[2] memory reserves = [uint256(0), RESERVE_BPS];
        for (uint256 i; i < reserves.length; ++i) {
            uint256 snap = vm.snapshotState();
            (uint256 borrowed,) = _openCarry(TARGET_LTV_BPS, reserves[i]);
            uint256 spotAprBps = _spotBorrowAprBps();
            vm.warp(block.timestamp + 60 days);
            _exitNest();
            Book memory b = _book();
            console2.log("reserve bps / USDC on hand / debt after 60 days:", reserves[i], b.usdcIdle, b.debt);
            assertApproxEqAbs(
                b.usdcIdle, borrowed, 2, "on hand == borrowed (Nest rounds down): reserve is part of the borrow"
            );
            assertGt(b.debt, borrowed, "interest accrued");

            IArcSuperVaultStrategy.ExecuteArgs memory close_ =
                _args1(closeHook, _morphoData(type(uint256).max, type(uint256).max), LEAF_CLOSE, 0);
            vm.prank(manager);
            vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
            IArcSuperVaultStrategy(strategy).executeHooks(close_);

            if (reserves[i] == RESERVE_BPS) {
                uint256 frozenAprBps = (b.debt - borrowed) * 365 days * 10_000 / (60 days) / borrowed;
                // nOPAL holds (1 - reserve) of the borrow, so it must out-earn the borrow rate by 1 / (1 - reserve)
                uint256 breakEvenBps = spotAprBps * 10_000 / (10_000 - RESERVE_BPS);
                console2.log("spot borrow APR bps / break-even nOPAL APR bps:", spotAprBps, breakEvenBps);
                console2.log("60-day APR bps on the frozen fork market (understated):", frozenAprBps);
                assertApproxEqAbs(spotAprBps, 97, 8, "spot borrow rate at the pinned block is ~0.97%");
                assertLt(frozenAprBps, spotAprBps, "the warp decays the rate");

                // Not everything is locked: repay what is on hand and release all but the residual debt's buffer.
                uint256 residual = b.debt - b.usdcIdle;
                uint256 buffer = (residual * MIN_HEALTH_FACTOR / MORPHO_LLTV).mulDiv(1e36, b.price) + 1000;
                vm.prank(manager);
                IArcSuperVaultStrategy(strategy).executeHooks(_repayAndReleaseArgs(b.usdcIdle, LP_DEPOSIT - buffer));
                Book memory partial_ = _book();
                console2.log("residual debt (USDC units) / collateral it keeps locked (sats):", residual, buffer);
                assertEq(partial_.collateral, buffer, "only the buffer stays posted");
                assertEq(partial_.cirBtcIdle, LP_DEPOSIT - buffer, "the rest is back");
                assertApproxEqAbs(partial_.debt, residual, 2, "the interest is still owed");
                assertEq(partial_.usdcIdle, 0, "and there is no USDC to pay it");

                _coverInterestShortfall();
                _exec1(closeHook, _morphoData(type(uint256).max, type(uint256).max), LEAF_CLOSE, buffer);
                assertEq(_book().debt, 0, "repaid once the interest is covered");
                assertEq(_book().cirBtcIdle, LP_DEPOSIT, "collateral back");
            }
            vm.revertToState(snap);
        }
    }

    /// @notice Morpho releases collateral while debt is open, up to the LLTV: 10% of it leaves (LTV 50% -> ~55.6%)
    ///         with nothing in the way. Only chaining the health-check leaf after it holds the 1.6 floor, and
    ///         Morpho itself refuses a release that would cross 86%.
    function test_Risk_CollateralRelease_BoundedByLltv_AndHealthLeaf() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 tenth = LP_DEPOSIT / 10;

        uint256 snap = vm.snapshotState();
        _exec1(withdrawCollateralHook, _morphoData(tenth, 0), LEAF_WITHDRAW_COLLATERAL, tenth);
        Book memory b = _book();
        console2.log("LTV bps after releasing 10% with debt open:", _ltvBps(b));
        assertEq(b.collateral, LP_DEPOSIT - tenth, "released with no guard");
        assertEq(b.cirBtcIdle, tenth, "cirBTC back in the strategy");
        vm.revertToState(snap);

        address[] memory hooks = new address[](2);
        hooks[0] = withdrawCollateralHook;
        hooks[1] = healthHook;
        bytes[] memory datas = new bytes[](2);
        datas[0] = _morphoData(tenth, 0);
        datas[1] = _healthData();
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_WITHDRAW_COLLATERAL;
        idx[1] = LEAF_HEALTH;
        IArcSuperVaultStrategy.ExecuteArgs memory guarded = _args(hooks, datas, idx, new uint256[](2));
        vm.prank(manager);
        vm.expectPartialRevert(MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(guarded);

        IArcSuperVaultStrategy.ExecuteArgs memory pastLltv =
            _args1(withdrawCollateralHook, _morphoData(LP_DEPOSIT / 2, 0), LEAF_WITHDRAW_COLLATERAL, 0);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(pastLltv);
        assertEq(_book().collateral, LP_DEPOSIT, "nothing released");
    }

    /*//////////////////////////////////////////////////////////////
                              3. ACCOUNTING
    //////////////////////////////////////////////////////////////*/

    /// @notice What the validators' PPS must reproduce: NAV in cirBTC = collateral + idle cirBTC + (USDC + nOPAL
    ///         value - debt) / BTC price. At open the USDC legs net to ~zero, so NAV ~ 1 cirBTC whatever BTC does.
    ///         Once nOPAL has gained, that gain is USDC: it is worth less cirBTC after a rally and more after a
    ///         drop. Interest erodes NAV; forwarding the computed PPS moves the LP's claim to match.
    function test_Accounting_NavInCirBtc_TracksTheCarry() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        Book memory b = _book();
        uint256 nav0 = _navCirBtc(b);
        console2.log("NAV (cirBTC units) at open:", nav0);
        assertApproxEqRel(nav0, LP_DEPOSIT, 0.0001e18, "NAV ~ the LP's deposit at open (within 1 bp)");

        uint256 price0 = b.price;
        _markNopal(10_200);
        uint256 navGain = _navCirBtc(_book());
        _mockPrice(price0 * 120 / 100);
        uint256 navUp = _navCirBtc(_book());
        _mockPrice(price0 * 80 / 100);
        uint256 navDown = _navCirBtc(_book());
        vm.clearMockedCalls();
        console2.log("NAV with nOPAL +2%: flat BTC / BTC +20% / BTC -20%:", navGain, navUp, navDown);
        assertGt(navGain, nav0, "the nOPAL gain raises NAV");
        assertLt(navUp, navGain, "a USDC gain is worth less cirBTC after a rally");
        assertGt(navDown, navGain, "and more after a drop");
        assertGt(navUp, nav0, "but it stays a gain");

        vm.warp(block.timestamp + 30 days);
        uint256 nav30 = _navCirBtc(_book());
        console2.log("NAV after 30 days of interest, nOPAL flat (frozen-market rate, understated):", nav30);
        assertLt(nav30, nav0, "interest erodes NAV when nOPAL does not move");

        // The validators publish NAV / supply; the LP's claim follows it.
        assertEq(_publishNavPps(), nav30, "published the NAV");
        assertApproxEqAbs(
            IERC4626(superVault).convertToAssets(IERC20(superVault).balanceOf(lp)), nav30, 1, "LP claim = NAV"
        );
    }

    /*//////////////////////////////////////////////////////////////
                              4. EDGE CASES
    //////////////////////////////////////////////////////////////*/

    /// @notice The open is one batch, so a bad Nest attestation (wrong caller, expired) undoes the borrow too:
    ///         no debt is left without its nOPAL leg. An attestation is single use, so putting the reserve into
    ///         nOPAL later needs a fresh one.
    function test_Edge_OpenIsAtomic_BadAttestationLeavesNothingBorrowed() public {
        uint256 expiry = block.timestamp + 1 hours;
        _expectOpenRefused(
            _openArgsFor(LP_DEPOSIT, TARGET_LTV_BPS, RESERVE_BPS, _attestation(lp, expiry)),
            IArcSuperVaultStrategy.OPERATION_FAILED.selector
        );

        IArcSuperVaultStrategy.ExecuteArgs memory expired =
            _openArgsFor(LP_DEPOSIT, TARGET_LTV_BPS, RESERVE_BPS, _attestation(strategy, expiry));
        vm.warp(expiry + 1);
        _expectOpenRefused(expired, IArcSuperVaultStrategy.OPERATION_FAILED.selector);

        bytes memory blob = _signedAttestation();
        IArcSuperVaultStrategy.ExecuteArgs memory good = _openArgsFor(LP_DEPOSIT, TARGET_LTV_BPS, RESERVE_BPS, blob);
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(good);
        uint256 reserve = IERC20(ARC_USDC).balanceOf(strategy);
        uint256 sharesBefore = IERC20(NOPAL).balanceOf(strategy);
        assertGt(reserve, 0, "reserve held");

        uint256 floor = INestQuote(NEST_VAULT).previewDeposit(reserve);
        IArcSuperVaultStrategy.ExecuteArgs memory reuse =
            _args1(depositHook, _depositData(reserve, blob), LEAF_DEPOSIT, floor);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(reuse);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), reserve, "reserve untouched by the replay");

        _exec1(depositHook, _depositData(reserve, _signedAttestation()), LEAF_DEPOSIT, floor);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "reserve deployed with a fresh attestation");
        assertEq(IERC20(NOPAL).balanceOf(strategy) - sharesBefore, floor, "minted the quote");
    }

    /// @notice The nOPAL leg's output floor is enforced inside the open: one share above the quote refuses the
    ///         whole batch, borrow included.
    function test_Edge_OpenIsAtomic_NestFloorAboveQuoteRefusesTheBorrow() public {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _openArgs(TARGET_LTV_BPS, RESERVE_BPS);
        a.expectedAssetsOrSharesOut[2] += 1;
        _expectOpenRefused(a, IArcSuperVaultStrategy.MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET.selector);
    }

    /// @notice The committed 1.6 floor is a ~53.75% LTV ceiling: 53.70% opens, 53.80% is refused.
    function test_Edge_HealthFloorBoundary_53_70Opens_53_80Refused() public {
        _expectOpenRefused(_openArgs(5380, RESERVE_BPS), MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        _openCarry(5370, RESERVE_BPS);
        uint256 hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        assertGe(hf, MIN_HEALTH_FACTOR, "just inside the floor");
        assertLt(hf, 1.61e18, "and only just");
    }

    /// @notice Only the manager runs the carry, and only on the committed leaves: a weaker health floor, another
    ///         oracle on the market, or another vault on the redeem do not prove against the root.
    function test_Edge_OnlyManager_AndLeavesPinFloorMarketAndVault() public {
        IArcSuperVaultStrategy.ExecuteArgs memory open_ = _openArgs(TARGET_LTV_BPS, RESERVE_BPS);
        vm.prank(lp);
        vm.expectRevert(IArcSuperVaultStrategy.MANAGER_NOT_AUTHORIZED.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(open_);

        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        bytes memory weakFloor = abi.encodePacked(
            UNUSED_ORACLE_ID, _marketKey(), ARC_USDC, CIRBTC, MORPHO_ORACLE, MORPHO_IRM, MORPHO_LLTV, uint256(1e18)
        );
        _expectLeafRefused(healthHook, weakFloor, LEAF_HEALTH);

        bytes memory otherOracle = abi.encodePacked(
            UNUSED_ORACLE_ID,
            _marketKey(),
            ARC_USDC,
            CIRBTC,
            makeAddr("otherOracle"),
            MORPHO_IRM,
            LP_DEPOSIT / 10,
            uint256(0),
            false,
            MORPHO_LLTV,
            bytes1(0)
        );
        _expectLeafRefused(withdrawCollateralHook, otherOracle, LEAF_WITHDRAW_COLLATERAL);

        bytes memory otherVault = abi.encodePacked(UNUSED_ORACLE_ID, makeAddr("otherVault"), uint256(1), false);
        _expectLeafRefused(REDEEM_HOOK, otherVault, LEAF_REDEEM);
        assertEq(_book().collateral, LP_DEPOSIT, "position untouched");
    }

    /// @notice A small LP exit while the carry is open: 5% of the collateral is released under the health leaf
    ///         (LTV 50% -> ~52.6%) and pays the LP without touching nOPAL. A further 5% would cross the floor,
    ///         so a larger exit needs a deleverage first.
    function test_Edge_PartialLpExit_PaidFromCollateralUnderHealthLeaf() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 nopalBefore = _book().nopalShares;
        uint256 allShares = IERC20(superVault).balanceOf(lp);
        uint256 shares = allShares / 20;
        vm.prank(lp);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);
        uint256 owed = _theoreticalAssets(shares);
        assertEq(owed, LP_DEPOSIT / 20, "5% of the deposit owed");

        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(_releaseUnderHealthArgs(owed));
        Book memory b = _book();
        console2.log("LTV bps after releasing 5% for the LP:", _ltvBps(b));
        assertEq(b.collateral, LP_DEPOSIT - owed, "5% released");
        assertEq(b.nopalShares, nopalBefore, "nOPAL leg untouched");

        _refreshPps();
        vm.prank(manager);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);
        assertEq(IERC20(CIRBTC).balanceOf(lp), owed, "LP paid in cirBTC");
        assertEq(IERC20(superVault).balanceOf(lp), allShares - shares, "the rest stays invested");
        assertEq(IERC20(CIRBTC).balanceOf(strategy), 0, "nothing idle");

        IArcSuperVaultStrategy.ExecuteArgs memory again = _releaseUnderHealthArgs(owed);
        vm.prank(manager);
        vm.expectPartialRevert(MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(again);
    }

    /// @notice A second LP's cirBTC is deployed on top of the open carry at the same 50%: the position grows and
    ///         the LTV does not move.
    function test_Edge_TopUp_SecondLpCapitalDeployedAtTarget() public {
        (uint256 borrowed, uint256 reserve) = _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        address lp2 = makeAddr("circLp2");
        uint256 amount = LP_DEPOSIT / 2;
        deal(CIRBTC, lp2, amount);
        vm.startPrank(lp2);
        IERC20(CIRBTC).approve(superVault, amount);
        IERC4626(superVault).deposit(amount, lp2);
        vm.stopPrank();

        uint256 borrow2 = _borrowFor(amount, TARGET_LTV_BPS);
        IArcSuperVaultStrategy.ExecuteArgs memory topUp =
            _openArgsFor(amount, TARGET_LTV_BPS, RESERVE_BPS, _signedAttestation());
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(topUp);

        Book memory b = _book();
        assertEq(b.collateral, LP_DEPOSIT + amount, "both deposits posted");
        assertEq(b.cirBtcIdle, 0, "nothing idle");
        assertApproxEqAbs(b.debt, borrowed + borrow2, 2, "debt grew by the second borrow");
        assertApproxEqAbs(_ltvBps(b), TARGET_LTV_BPS, 1, "still at the target LTV");
        assertEq(b.usdcIdle, reserve + borrow2 - _nestAmount(borrow2, RESERVE_BPS), "both reserves held");
    }

    /// @notice Nest fills only half of the exit: the USDC on hand cannot clear the debt, so the full close is
    ///         refused. Repaying what is on hand and releasing 40% of the collateral passes the health leaf;
    ///         releasing 60% against the same repayment does not.
    function test_Edge_NestPartialFill_PartialRepayReleasesOnlyWhatHealthAllows() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 shares = IERC20(NOPAL).balanceOf(strategy);
        _requestNestExit(shares);
        uint256 filled = shares / 2;
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, filled);
        uint256 quote = INestVault(NEST_VAULT).maxWithdraw(strategy);
        _exec1(REDEEM_HOOK, abi.encodePacked(UNUSED_ORACLE_ID, NEST_VAULT, filled, false), LEAF_REDEEM, quote);

        Book memory b = _book();
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), shares - filled, "half still pending");
        assertLt(b.usdcIdle, b.debt, "on hand does not clear the debt");

        IArcSuperVaultStrategy.ExecuteArgs memory full =
            _args1(closeHook, _morphoData(type(uint256).max, type(uint256).max), LEAF_CLOSE, 0);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(full);

        IArcSuperVaultStrategy.ExecuteArgs memory greedy = _repayAndReleaseArgs(b.usdcIdle, LP_DEPOSIT * 60 / 100);
        vm.prank(manager);
        vm.expectPartialRevert(MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(greedy);

        uint256 release = LP_DEPOSIT * 40 / 100;
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(_repayAndReleaseArgs(b.usdcIdle, release));
        Book memory after_ = _book();
        console2.log("LTV bps after the partial repay and 40% release:", _ltvBps(after_));
        assertEq(after_.collateral, LP_DEPOSIT - release, "40% released");
        assertEq(after_.cirBtcIdle, release, "cirBTC back in the strategy");
        assertEq(after_.usdcIdle, 0, "all USDC on hand went to the repayment");
        assertApproxEqAbs(after_.debt, b.debt - b.usdcIdle, 2, "debt down by the repayment");
        assertEq(after_.nopalShares, shares - filled, "the unfilled half is still an asset");
    }

    /// @notice Once the PPS is older than the Strategy's `ppsExpiration` (1 day by default), LP flows stop:
    ///         deposit, redeem request and fulfilment all revert PPS_EXPIRED until the validators publish again.
    ///         The manager's hooks are not gated, so the carry can still be opened or unwound in the meantime.
    function test_Edge_ExpiredPps_BlocksLpFlowsNotTheManager() public {
        IArcAggregatorPps agg = IArcAggregatorPps(SV_AGGREGATOR);
        uint256 expiration = IArcStrategyRedeem(strategy).ppsExpiration();
        assertEq(expiration, 1 days, "default expiry");
        uint256 last = agg.getLastUpdateTimestamp(strategy);
        address lp2 = makeAddr("circLp2");
        uint256 amount = LP_DEPOSIT / 4;
        deal(CIRBTC, lp2, amount * 3);
        vm.prank(lp2);
        IERC20(CIRBTC).approve(superVault, amount * 3);

        vm.warp(last + expiration);
        vm.prank(lp2);
        IERC4626(superVault).deposit(amount, lp2); // last valid second

        vm.warp(last + expiration + 1);
        vm.prank(lp2);
        vm.expectRevert(ISuperVaultRequest.PPS_EXPIRED.selector);
        IERC4626(superVault).deposit(amount, lp2);
        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        vm.expectRevert(ISuperVaultRequest.PPS_EXPIRED.selector);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);
        vm.prank(manager);
        vm.expectRevert(ISuperVaultRequest.PPS_EXPIRED.selector);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(LP_DEPOSIT));

        _openCarry(TARGET_LTV_BPS, RESERVE_BPS); // the manager is not gated by the PPS age
        assertEq(_book().collateral, LP_DEPOSIT, "carry opened on an expired PPS");

        _refreshPps();
        vm.prank(lp2);
        IERC4626(superVault).deposit(amount, lp2);
        vm.prank(lp);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);
        assertEq(IERC20(superVault).balanceOf(lp), 0, "LP's shares are in the redeem queue");
    }

    /// @notice A liquidation's loss reaches the LP through the PPS: after a 45% drop and a full liquidation the
    ///         validators publish the lower NAV (~0.96) and the LP's full exit pays that, not the deposit. Only
    ///         the unseized sliver comes back as cirBTC; the rest of the value is USDC, so paying the LP needs a
    ///         USDC -> cirBTC swap (stand-in, labelled).
    function test_Edge_LpExitAfterLiquidation_PaidAtReducedPps() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        _mockPrice(IMorphoOracleLike(MORPHO_ORACLE).price() * 55 / 100);
        Book memory before_ = _book();
        (, uint128 borrowShares,) = IMorphoPosition(MORPHO).position(MORPHO_MARKET_ID, strategy);
        address liquidator = makeAddr("liquidator");
        deal(ARC_USDC, liquidator, before_.debt * 2);
        vm.startPrank(liquidator);
        IERC20(ARC_USDC).approve(MORPHO, before_.debt * 2);
        IMorpho(MORPHO).liquidate(_marketParams(), strategy, 0, borrowShares, "");
        vm.stopPrank();
        Book memory liquidated = _book();
        assertEq(liquidated.debt, 0, "fully liquidated");

        uint256 nav = _publishNavPps();
        assertLt(nav, LP_DEPOSIT * 97 / 100, "the liquidation cost the LP more than 3%");
        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);
        uint256 owed = _theoreticalAssets(shares);
        assertApproxEqAbs(owed, nav, 1, "owed the reduced NAV");

        _exitNest();
        _exec1(closeHook, _morphoData(type(uint256).max, type(uint256).max), LEAF_CLOSE, liquidated.collateral);
        Book memory closed = _book();
        _logBook("after unwind", closed);
        assertEq(closed.cirBtcIdle, liquidated.collateral, "only the unseized sliver comes back as cirBTC");
        assertLt(closed.cirBtcIdle, LP_DEPOSIT / 10, "under a tenth of the deposit");
        assertGt(closed.usdcIdle, 0, "the rest of the value is USDC");

        vm.prank(manager);
        vm.expectRevert(IArcStrategyRedeem.INSUFFICIENT_LIQUIDITY.selector);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));

        _swapUsdcToCirBtcStandIn();
        vm.prank(manager);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);
        console2.log("LP deposited / received (cirBTC units):", LP_DEPOSIT, owed);
        assertEq(IERC20(CIRBTC).balanceOf(lp), owed, "LP paid the reduced NAV");
        assertEq(IERC20(superVault).totalSupply(), 0, "every share burned");
    }

    /// @notice A 25% BTC rally drops the LTV to 40%, and the borrow-only leaf can bring it back to 50% at the new
    ///         price with more USDC into nOPAL. If the rally then retraces, the same debt sits at ~62.5%: still
    ///         safe from liquidation, but below the committed floor, so re-levering into a rally adds that risk.
    function test_Edge_BtcRally_ReleverToTarget_ThenRetraceBreaksTheFloor() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 price0 = IMorphoOracleLike(MORPHO_ORACLE).price();
        _mockPrice(price0 * 125 / 100);
        Book memory rallied = _book();
        assertApproxEqAbs(_ltvBps(rallied), 4000, 1, "rally: LTV 50% -> 40%");

        uint256 extra = _borrowFor(LP_DEPOSIT, TARGET_LTV_BPS) - rallied.debt;
        IArcSuperVaultStrategy.ExecuteArgs memory tooMuch = _releverArgs(extra * 2);
        vm.prank(manager);
        vm.expectPartialRevert(MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(tooMuch);

        IArcSuperVaultStrategy.ExecuteArgs memory relever = _releverArgs(extra);
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(relever);
        Book memory relevered = _book();
        assertApproxEqAbs(_ltvBps(relevered), TARGET_LTV_BPS, 1, "back at the target LTV");
        assertApproxEqAbs(relevered.debt, rallied.debt + extra, 2, "debt grew by the extra borrow");
        assertEq(relevered.collateral, LP_DEPOSIT, "no new collateral");

        _mockPrice(price0);
        uint256 hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        console2.log("LTV bps / health factor after the rally retraces:", _ltvBps(_book()), hf);
        assertGt(hf, 1e18, "not liquidatable");
        assertLt(hf, MIN_HEALTH_FACTOR, "but below the committed floor");
    }

    /// @notice The 1.6 floor is NOT a property of the root: every leaf proves on its own. Without the health leaf
    ///         in the batch the manager opens at 80% LTV, and the bare borrow leaf then takes it to ~85.5%, just
    ///         under Morpho's 86%. Funds cannot leave the Strategy, but the position is one tick from
    ///         liquidation. Holding the floor is the OMS's job (always chain the health leaf).
    function test_Risk_HealthFloor_NotEnforcedWithoutTheLeaf() public {
        uint256 borrow = _borrowFor(LP_DEPOSIT, 8000);
        uint256 toNest = _nestAmount(borrow, RESERVE_BPS);
        address[] memory hooks = new address[](2);
        hooks[0] = openHook;
        hooks[1] = depositHook;
        bytes[] memory datas = new bytes[](2);
        datas[0] = _morphoData(LP_DEPOSIT, borrow);
        datas[1] = _depositData(toNest, _signedAttestation());
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_OPEN;
        idx[1] = LEAF_DEPOSIT;
        uint256[] memory floors = new uint256[](2);
        floors[0] = borrow;
        floors[1] = INestQuote(NEST_VAULT).previewDeposit(toNest);
        IArcSuperVaultStrategy.ExecuteArgs memory open80 = _args(hooks, datas, idx, floors);
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(open80);
        assertApproxEqAbs(_ltvBps(_book()), 8000, 1, "opened at 80% with no health leaf");

        uint256 extra = _borrowFor(LP_DEPOSIT, 8550) - _book().debt;
        _exec1(borrowHook, _morphoData(extra, 0), LEAF_BORROW, extra);
        uint256 hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        console2.log("LTV bps / health factor reached without the health leaf:", _ltvBps(_book()), hf);
        assertApproxEqAbs(_ltvBps(_book()), 8550, 2, "levered to ~85.5%");
        assertLt(hf, 1.01e18, "within 1% of liquidation");
    }

    /// @notice The reserve is the only instant deleverage: after a 10% BTC drop, repaying it restores the 1.6
    ///         floor. After a 20% drop it does not (HF ~1.53), so the batch is refused and the manager is left
    ///         waiting on Nest's async redeem. The repay leaf must release collateral, so 1 sat comes out.
    function test_Risk_ReserveAsDeleverageBuffer_CoversMinus10NotMinus20() public {
        (, uint256 reserve) = _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 price0 = IMorphoOracleLike(MORPHO_ORACLE).price();

        _mockPrice(price0 * 80 / 100);
        IArcSuperVaultStrategy.ExecuteArgs memory deleverage = _repayAndReleaseArgs(reserve, 1);
        vm.prank(manager);
        vm.expectPartialRevert(MorphoHealthCheckHook.HEALTH_FACTOR_BELOW_MINIMUM.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(deleverage);

        _mockPrice(price0 * 90 / 100);
        uint256 hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        assertLt(hf, MIN_HEALTH_FACTOR, "below the floor after a 10% drop");
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(deleverage);
        hf = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);
        console2.log("health factor after repaying the reserve at BTC -10%:", hf);
        assertGe(hf, MIN_HEALTH_FACTOR, "floor restored");
        assertEq(_book().usdcIdle, 0, "the whole reserve is spent");
        assertEq(_book().collateral, LP_DEPOSIT - 1, "1 sat released with the repay");
    }

    /// @notice A 5% nOPAL mark-down is a loss the health factor cannot see: Morpho only looks at collateral and
    ///         debt, so HF stays ~1.72 while NAV falls ~2.2%. The exit then comes back short of the debt, so the
    ///         position cannot be closed from its own USDC.
    function test_Risk_NopalMarkDown_HitsNavNotHealth_AndLeavesTheExitShort() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 nav0 = _navCirBtc(_book());
        uint256 hf0 = MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy);

        _markNopal(9500);
        uint256 nav = _navCirBtc(_book());
        console2.log("NAV before / after a 5% nOPAL mark-down:", nav0, nav);
        assertApproxEqRel(nav, nav0 * 9775 / 10_000, 0.001e18, "5% of the 45% in nOPAL ~ 2.25% of NAV");
        assertEq(MorphoHealthCheckHook(healthHook).previewHealthFactor(_healthData(), strategy), hf0, "HF unmoved");

        _exitNest();
        Book memory b = _book();
        console2.log("USDC on hand / debt after exiting at the lower mark:", b.usdcIdle, b.debt);
        assertLt(b.usdcIdle, b.debt, "the exit does not cover the debt");
        IArcSuperVaultStrategy.ExecuteArgs memory close_ =
            _args1(closeHook, _morphoData(type(uint256).max, type(uint256).max), LEAF_CLOSE, 0);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(close_);
    }

    /// @notice A redeem queued BEFORE the PPS falls is bounded by the LP's slippage (50 bps by default). After a
    ///         2.1% drop the manager cannot fulfil it at any amount until the LP widens the bound (or cancels).
    function test_Edge_RedeemQueuedBeforePpsDrop_NeedsTheLpToWidenSlippage() public {
        uint256 shares = IERC20(superVault).balanceOf(lp);
        vm.prank(lp);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);

        _forwardPps(IArcStrategyRedeem(strategy).getStoredPPS() * 979 / 1000);
        uint256 owed = _theoreticalAssets(shares);
        assertEq(owed, LP_DEPOSIT * 979 / 1000, "owed at the new PPS");

        vm.prank(manager);
        vm.expectPartialRevert(IArcStrategyRedeem.BOUNDS_EXCEEDED.selector);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));
        vm.prank(manager);
        vm.expectPartialRevert(IArcStrategyRedeem.BOUNDS_EXCEEDED.selector);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(LP_DEPOSIT));

        vm.prank(lp);
        IArcStrategyRedeem(strategy).setRedeemSlippage(300);
        vm.prank(manager);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);
        assertEq(IERC20(CIRBTC).balanceOf(lp), owed, "paid once the LP accepted 3%");
    }

    /// @notice Nest's fill pays out of its vault's USDC. With that vault empty (it holds ~1 USDC on Arc today) the
    ///         fill itself reverts and the request stays pending: an exit is only as fast as Nest funds it.
    ///         Every other test relies on the 10M USDC `setUp` deals there.
    function test_Edge_NestFill_RevertsUntilNestFundsIt() public {
        _openCarry(TARGET_LTV_BPS, RESERVE_BPS);
        uint256 shares = IERC20(NOPAL).balanceOf(strategy);
        _requestNestExit(shares);

        deal(ARC_USDC, NOPAL, 0);
        vm.prank(NEST_FULFILLER);
        vm.expectRevert();
        INestVault(NEST_VAULT).fulfillRedeem(strategy, shares);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), shares, "still pending");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), 0, "nothing claimable");

        deal(ARC_USDC, NOPAL, 10_000_000e6);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, shares);
        assertGt(INestVault(NEST_VAULT).maxWithdraw(strategy), 0, "claimable once funded");
    }

    /// @notice Chaining the nOPAL deposit to the borrow with `usePrevHookAmount` deposits the WHOLE borrow: the
    ///         calldata amount is ignored and no reserve is kept. The reserve only exists if the OMS sizes the
    ///         deposit explicitly.
    function test_Edge_ChainedDeposit_UsePrevSendsTheWholeBorrowToNest() public {
        uint256 borrow = _borrowFor(LP_DEPOSIT, TARGET_LTV_BPS);
        bytes memory blob = _signedAttestation();
        IArcSuperVaultStrategy.ExecuteArgs memory a = _openArgs(TARGET_LTV_BPS, RESERVE_BPS);
        a.hookCalldata[2] = abi.encodePacked(
            UNUSED_ORACLE_ID,
            NEST_VAULT,
            NEST_COMPLIANCE_PROXY,
            ARC_USDC,
            address(0),
            _nestAmount(borrow, RESERVE_BPS),
            true,
            blob.length,
            blob
        );
        a.expectedAssetsOrSharesOut[2] = 0;
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(a);

        Book memory b = _book();
        console2.log("borrow / idle USDC / nOPAL value:", borrow, b.usdcIdle, b.nopalValue);
        assertEq(b.usdcIdle, 0, "no reserve kept");
        assertApproxEqAbs(b.nopalValue, borrow, 2, "the whole borrow is in nOPAL");
    }

    /*//////////////////////////////////////////////////////////////
                               OPERATIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Borrow `extra` against the posted collateral, health check, deposit (100% - reserve) of it into nOPAL
    function _releverArgs(uint256 extra) internal returns (IArcSuperVaultStrategy.ExecuteArgs memory) {
        uint256 toNest = _nestAmount(extra, RESERVE_BPS);
        address[] memory hooks = new address[](3);
        hooks[0] = borrowHook;
        hooks[1] = healthHook;
        hooks[2] = depositHook;
        bytes[] memory datas = new bytes[](3);
        datas[0] = _morphoData(extra, 0);
        datas[1] = _healthData();
        datas[2] = _depositData(toNest, _signedAttestation());
        uint256[] memory idx = new uint256[](3);
        idx[0] = LEAF_BORROW;
        idx[1] = LEAF_HEALTH;
        idx[2] = LEAF_DEPOSIT;
        uint256[] memory floors = new uint256[](3);
        floors[0] = extra;
        floors[2] = INestQuote(NEST_VAULT).previewDeposit(toNest);
        return _args(hooks, datas, idx, floors);
    }

    /// @dev The batch is refused with `selector` and leaves no collateral, debt or nOPAL behind
    function _expectOpenRefused(IArcSuperVaultStrategy.ExecuteArgs memory a, bytes4 selector) internal {
        vm.prank(manager);
        vm.expectPartialRevert(selector);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
        Book memory b = _book();
        assertEq(b.collateral, 0, "nothing posted");
        assertEq(b.debt, 0, "nothing borrowed");
        assertEq(b.nopalShares, 0, "nothing deposited");
        assertEq(b.cirBtcIdle, LP_DEPOSIT, "cirBTC still idle");
    }

    function _expectLeafRefused(address hook, bytes memory data, uint256 leafIndex) internal {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _args1(hook, data, leafIndex, 0);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.HOOK_VALIDATION_FAILED.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
    }

    /// @dev Release `amount` of collateral, then the health check, in one batch
    function _releaseUnderHealthArgs(uint256 amount) internal view returns (IArcSuperVaultStrategy.ExecuteArgs memory) {
        return _withHealthArgs(withdrawCollateralHook, _morphoData(amount, 0), LEAF_WITHDRAW_COLLATERAL, amount);
    }

    /// @dev Repay up to `repayCap`, release `collateral`, then the health check, in one batch
    function _repayAndReleaseArgs(
        uint256 repayCap,
        uint256 collateral
    )
        internal
        view
        returns (IArcSuperVaultStrategy.ExecuteArgs memory)
    {
        return _withHealthArgs(closeHook, _morphoData(repayCap, collateral), LEAF_CLOSE, collateral);
    }

    function _withHealthArgs(
        address hook,
        bytes memory data,
        uint256 leafIndex,
        uint256 minOut
    )
        internal
        view
        returns (IArcSuperVaultStrategy.ExecuteArgs memory)
    {
        address[] memory hooks = new address[](2);
        hooks[0] = hook;
        hooks[1] = healthHook;
        bytes[] memory datas = new bytes[](2);
        datas[0] = data;
        datas[1] = _healthData();
        uint256[] memory idx = new uint256[](2);
        idx[0] = leafIndex;
        idx[1] = LEAF_HEALTH;
        uint256[] memory floors = new uint256[](2);
        floors[0] = minOut;
        return _args(hooks, datas, idx, floors);
    }

    /// @dev Open in ONE call: post all idle cirBTC + borrow at `ltvBps`, health check, deposit (100% - reserve)
    ///      of the borrow into nOPAL with a fresh attestation
    function _openCarry(uint256 ltvBps, uint256 reserveBps) internal returns (uint256 borrowed, uint256 reserve) {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _openArgs(ltvBps, reserveBps);
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
        borrowed = _borrowFor(LP_DEPOSIT, ltvBps);
        reserve = borrowed - _nestAmount(borrowed, reserveBps);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), reserve, "only the reserve stays in USDC");
    }

    function _openArgs(uint256 ltvBps, uint256 reserveBps)
        internal
        returns (IArcSuperVaultStrategy.ExecuteArgs memory)
    {
        return _openArgsFor(LP_DEPOSIT, ltvBps, reserveBps, _signedAttestation());
    }

    /// @dev Post `collateral` + borrow at `ltvBps` against it, health check, deposit into nOPAL with `attestation`
    function _openArgsFor(
        uint256 collateral,
        uint256 ltvBps,
        uint256 reserveBps,
        bytes memory attestation
    )
        internal
        view
        returns (IArcSuperVaultStrategy.ExecuteArgs memory)
    {
        uint256 borrow = _borrowFor(collateral, ltvBps);
        uint256 toNest = _nestAmount(borrow, reserveBps);
        address[] memory hooks = new address[](3);
        hooks[0] = openHook;
        hooks[1] = healthHook;
        hooks[2] = depositHook;
        bytes[] memory datas = new bytes[](3);
        datas[0] = _morphoData(collateral, borrow);
        datas[1] = _healthData();
        datas[2] = _depositData(toNest, attestation);
        uint256[] memory idx = new uint256[](3);
        idx[0] = LEAF_OPEN;
        idx[1] = LEAF_HEALTH;
        idx[2] = LEAF_DEPOSIT;
        uint256[] memory floors = new uint256[](3);
        floors[0] = borrow;
        floors[2] = INestQuote(NEST_VAULT).previewDeposit(toNest);
        return _args(hooks, datas, idx, floors);
    }

    /// @dev Approve + request every nOPAL share, Nest fills all, claim at the maxWithdraw quote
    function _exitNest() internal {
        uint256 shares = IERC20(NOPAL).balanceOf(strategy);
        _requestNestExit(shares);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, shares);
        uint256 quote = INestVault(NEST_VAULT).maxWithdraw(strategy);
        _exec1(REDEEM_HOOK, abi.encodePacked(UNUSED_ORACLE_ID, NEST_VAULT, shares, false), LEAF_REDEEM, quote);
    }

    /// @dev Approve + request `shares` of nOPAL; nothing is filled yet
    function _requestNestExit(uint256 shares) internal {
        address[] memory hooks = new address[](2);
        hooks[0] = APPROVE_ERC20_HOOK;
        hooks[1] = REQUEST_REDEEM_HOOK;
        bytes[] memory datas = new bytes[](2);
        datas[0] = abi.encodePacked(bytes32(0), bytes20(0), NOPAL, NEST_VAULT, shares, false);
        datas[1] = abi.encodePacked(bytes32(0), NEST_VAULT, shares, false);
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_APPROVE;
        idx[1] = LEAF_REQUEST;
        IArcSuperVaultStrategy.ExecuteArgs memory a = _args(hooks, datas, idx, new uint256[](2));
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
    }

    /// @dev FORK STAND-IN for nOPAL yield or a mark-down: the rate does not move at a pinned block, so Nest's
    ///      accountant is mocked to `bps` of the current rate (10_000 = unchanged)
    function _markNopal(uint256 bps) internal {
        uint256 rate = INestVault(NEST_VAULT).convertToAssets(1e6);
        vm.mockCall(
            NEST_ACCOUNTANT,
            abi.encodeWithSignature("getRateInQuoteSafe(address)", ARC_USDC),
            abi.encode(rate * bps / 10_000)
        );
        assertEq(INestVault(NEST_VAULT).convertToAssets(1e6), rate * bps / 10_000, "mark applied");
    }

    /// @dev FORK STAND-IN for a USDC -> cirBTC swap at the Morpho oracle price: the pilot's leaf set has no swap
    ///      hook, so the Strategy's USDC is replaced by the cirBTC it would buy
    function _swapUsdcToCirBtcStandIn() internal {
        uint256 usdc = IERC20(ARC_USDC).balanceOf(strategy);
        uint256 bought = usdc.mulDiv(1e36, IMorphoOracleLike(MORPHO_ORACLE).price());
        deal(ARC_USDC, strategy, 0);
        deal(CIRBTC, strategy, IERC20(CIRBTC).balanceOf(strategy) + bought);
    }

    /// @dev The validators' update: forwards PPS = NAV / supply and returns the NAV
    function _publishNavPps() internal returns (uint256 nav) {
        nav = _navCirBtc(_book());
        uint256 precision = 10 ** IERC20Metadata(superVault).decimals();
        _forwardPps(nav.mulDiv(precision, IERC20(superVault).totalSupply()));
    }

    /// @dev Spot borrow APR in bps: one day of accrual on the open debt, then the day is undone
    function _spotBorrowAprBps() internal returns (uint256 aprBps) {
        uint256 snap = vm.snapshotState();
        uint256 d0 = MorphoBalancesLib.expectedBorrowAssets(IMorpho(MORPHO), _marketParams(), strategy);
        vm.warp(block.timestamp + 1 days);
        uint256 d1 = MorphoBalancesLib.expectedBorrowAssets(IMorpho(MORPHO), _marketParams(), strategy);
        aprBps = (d1 - d0) * 365 * 10_000 / d0;
        vm.revertToState(snap);
    }

    /// @dev FORK STAND-IN for outside USDC: the interest the debt accrued above the USDC on hand is dealt in.
    ///      Returns the amount (0 if none was needed).
    function _coverInterestShortfall() internal returns (uint256 shortfall) {
        Book memory b = _book();
        if (b.debt <= b.usdcIdle) return 0;
        shortfall = b.debt - b.usdcIdle;
        deal(ARC_USDC, strategy, b.debt);
    }

    /*//////////////////////////////////////////////////////////////
                               ACCOUNTING
    //////////////////////////////////////////////////////////////*/

    function _book() internal view returns (Book memory b) {
        b.cirBtcIdle = IERC20(CIRBTC).balanceOf(strategy);
        (,, uint128 collateral) = IMorphoPosition(MORPHO).position(MORPHO_MARKET_ID, strategy);
        b.collateral = collateral;
        b.debt = MorphoBalancesLib.expectedBorrowAssets(IMorpho(MORPHO), _marketParams(), strategy);
        b.usdcIdle = IERC20(ARC_USDC).balanceOf(strategy);
        uint256 pending = INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy);
        b.nopalShares = IERC20(NOPAL).balanceOf(strategy) + pending;
        b.nopalValue =
            INestVault(NEST_VAULT).convertToAssets(b.nopalShares) + INestVault(NEST_VAULT).maxWithdraw(strategy);
        b.price = IMorphoOracleLike(MORPHO_ORACLE).price();
    }

    /// @dev NAV in cirBTC units: collateral + idle cirBTC + (USDC legs) / price, floored at zero
    function _navCirBtc(Book memory b) internal pure returns (uint256) {
        uint256 btc = b.collateral + b.cirBtcIdle;
        uint256 usdIn = b.usdcIdle + b.nopalValue;
        if (usdIn >= b.debt) return btc + (usdIn - b.debt).mulDiv(1e36, b.price);
        uint256 short_ = (b.debt - usdIn).mulDiv(1e36, b.price);
        return short_ >= btc ? 0 : btc - short_;
    }

    function _ltvBps(Book memory b) internal pure returns (uint256) {
        return b.debt.mulDiv(10_000 * 1e36, b.collateral * b.price);
    }

    function _logBook(string memory tag, Book memory b) internal pure {
        console2.log(tag);
        console2.log("  collateral / idle cirBTC:", b.collateral, b.cirBtcIdle);
        console2.log("  debt / idle USDC:", b.debt, b.usdcIdle);
        console2.log("  nOPAL shares / value (USDC):", b.nopalShares, b.nopalValue);
    }

    function _borrowFor(uint256 collateral, uint256 ltvBps) internal view returns (uint256) {
        return collateral.mulDiv(IMorphoOracleLike(MORPHO_ORACLE).price(), 1e36).mulDiv(ltvBps, 10_000);
    }

    function _nestAmount(uint256 borrow, uint256 reserveBps) internal pure returns (uint256) {
        return borrow.mulDiv(10_000 - reserveBps, 10_000);
    }

    function _theoreticalAssets(uint256 shares) internal view returns (uint256) {
        uint256 precision = 10 ** IERC20Metadata(superVault).decimals();
        return shares.mulDiv(IArcStrategyRedeem(strategy).getStoredPPS(), precision);
    }

    function _mockPrice(uint256 price) internal {
        vm.mockCall(MORPHO_ORACLE, abi.encodeWithSelector(IMorphoOracleLike.price.selector), abi.encode(price));
    }

    /// @dev Replays the validator network's PPS update from the live PPS oracle address (upkeep cost resolves to
    ///      zero on Arc, so the update is exempt)
    function _forwardPps(uint256 pps) internal {
        IArcAggregatorPps agg = IArcAggregatorPps(SV_AGGREGATOR);
        if (agg.getLastUpdateTimestamp(strategy) >= block.timestamp) vm.warp(block.timestamp + 1);
        address ppsOracle = IArcGovernorPpsOracle(SV_GOVERNOR).getActivePPSOracle();
        address[] memory s = new address[](1);
        s[0] = strategy;
        uint256[] memory p = new uint256[](1);
        p[0] = pps;
        uint256[] memory t = new uint256[](1);
        t[0] = block.timestamp;
        vm.prank(ppsOracle);
        agg.forwardPPS(
            IArcAggregatorPps.ForwardPPSArgs({ strategies: s, ppss: p, timestamps: t, updateAuthority: ppsOracle })
        );
        assertEq(agg.getLastUpdateTimestamp(strategy), block.timestamp, "PPS forwarded");
        assertEq(agg.getPPS(strategy), pps, "PPS stored");
        assertFalse(agg.isPPSStale(strategy), "PPS fresh");
    }

    function _refreshPps() internal {
        _forwardPps(IArcAggregatorPps(SV_AGGREGATOR).getPPS(strategy));
    }

    /*//////////////////////////////////////////////////////////////
                                  SETUP
    //////////////////////////////////////////////////////////////*/

    function _deployAndRegister() internal {
        IArcGovernorRegistry gov = IArcGovernorRegistry(SV_GOVERNOR);
        assertTrue(gov.isHookRegistered(APPROVE_ERC20_HOOK), "0x1851 ApproveERC20Hook already registered");
        assertTrue(gov.isHookRegistered(REQUEST_REDEEM_HOOK), "RequestRedeem7540VaultHook registered");
        assertTrue(gov.isHookRegistered(REDEEM_HOOK), "Redeem7540VaultHook registered");

        ArcPilotDeployHarness deployer = new ArcPilotDeployHarness();
        deployer.deployPilotHooks();
        depositHook = deployer.deployedAt("ApproveAndDepositNestVaultHook");
        openHook = deployer.deployedAt("MorphoSupplyAndBorrowHookV2");
        closeHook = deployer.deployedAt("MorphoRepayAndWithdrawHookV2");
        healthHook = deployer.deployedAt("MorphoHealthCheckHook");
        withdrawCollateralHook = deployer.deployedAt("MorphoWithdrawCollateralHookV2");
        borrowHook = deployer.deployedAt("MorphoBorrowHookV2");

        address[6] memory toRegister =
            [depositHook, openHook, closeHook, healthHook, withdrawCollateralHook, borrowHook];
        assertTrue(gov.hasRole(keccak256("GOVERNOR_ROLE"), GOVERNOR_ROLE_HOLDER), "role holder drift");
        vm.startPrank(GOVERNOR_ROLE_HOLDER);
        for (uint256 i; i < toRegister.length; ++i) {
            assertGt(toRegister[i].code.length, 0, "deployed");
            gov.registerHook(toRegister[i]);
        }
        vm.stopPrank();
    }

    function _registerTestAttester() internal {
        (attester, attesterKey) = makeAddrAndKey("forkOnlyNestAttester");
        IPredicateRegistryLike registry = IPredicateRegistryLike(PREDICATE_REGISTRY);
        vm.prank(registry.owner());
        registry.registerAttester(attester);
        assertTrue(registry.isAttesterRegistered(attester), "test attester registered");
    }

    function _createVaultAndRoot() internal {
        (superVault, strategy,) = IArcSuperVaultAggregator(SV_AGGREGATOR)
            .createVault(
                IArcSuperVaultAggregator.VaultCreationParams({
                    asset: CIRBTC,
                    name: "SuperCircBTC Fork",
                    symbol: "svCircBTC",
                    mainManager: manager,
                    secondaryManagers: new address[](0),
                    minUpdateInterval: 0,
                    maxStaleness: IArcGovernorRegistry(SV_GOVERNOR).getMinStaleness() * 1000,
                    feeConfig: IArcSuperVaultAggregator.FeeConfig({
                            performanceFeeBps: 0, managementFeeBps: 0, recipient: makeAddr("circFees")
                        })
                })
            );

        bytes memory morphoInspect =
            abi.encodePacked(_marketKey(), ARC_USDC, CIRBTC, MORPHO_ORACLE, MORPHO_IRM, MORPHO_LLTV);
        leaves.push(_leaf(depositHook, abi.encodePacked(NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, address(0))));
        leaves.push(_leaf(APPROVE_ERC20_HOOK, abi.encodePacked(NOPAL, NEST_VAULT)));
        leaves.push(_leaf(REQUEST_REDEEM_HOOK, abi.encodePacked(NEST_VAULT)));
        leaves.push(_leaf(REDEEM_HOOK, abi.encodePacked(NEST_VAULT)));
        leaves.push(_leaf(openHook, morphoInspect));
        leaves.push(_leaf(closeHook, morphoInspect));
        leaves.push(_leaf(healthHook, abi.encodePacked(morphoInspect, MIN_HEALTH_FACTOR)));
        leaves.push(_leaf(withdrawCollateralHook, morphoInspect));
        leaves.push(_leaf(borrowHook, morphoInspect));

        IArcSuperVaultAggregator agg = IArcSuperVaultAggregator(SV_AGGREGATOR);
        bytes32 root = _root(leaves);
        vm.prank(manager);
        agg.proposeStrategyHooksRoot(strategy, root);
        vm.warp(block.timestamp + agg.getHooksRootUpdateTimelock() + 1);
        agg.executeStrategyHooksRootUpdate(strategy);
        assertEq(agg.getStrategyHooksRoot(strategy), root, "root installed");
    }

    /*//////////////////////////////////////////////////////////////
                                CALLDATA
    //////////////////////////////////////////////////////////////*/

    /// @dev A Nest attestation for the Strategy, signed by the registered test attester, valid for one hour
    function _signedAttestation() internal returns (bytes memory) {
        return _attestation(strategy, block.timestamp + 1 hours);
    }

    function _attestation(address sender, uint256 expiration) internal returns (bytes memory) {
        string memory uuid = string.concat("carry-", vm.toString(++attestationNonce));
        IPredicateRegistryLike registry = IPredicateRegistryLike(PREDICATE_REGISTRY);
        bytes32 digest = registry.hashStatementWithExpiry(
            IPredicateRegistryLike.Statement({
                uuid: uuid,
                msgSender: sender,
                target: PREDICATE_GATE,
                msgValue: 0,
                encodedSigAndArgs: hex"d0e30db0",
                policy: registry.getPolicyID(PREDICATE_GATE),
                expiration: expiration
            })
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(attesterKey, digest);
        return abi.encode(
            Attestation({
                uuid: uuid, expiration: expiration, attester: attester, signature: abi.encodePacked(r, s, v)
            })
        );
    }

    function _depositData(uint256 amount, bytes memory blob) internal pure returns (bytes memory) {
        return abi.encodePacked(
            UNUSED_ORACLE_ID, NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, address(0), amount, false, blob.length, blob
        );
    }

    /// @dev Morpho V2 layout (230 bytes): header, market key, params, amount1, amount2, usePrev, lltv, reserved
    function _morphoData(uint256 amount1, uint256 amount2) internal pure returns (bytes memory) {
        return abi.encodePacked(
            UNUSED_ORACLE_ID,
            _marketKey(),
            ARC_USDC,
            CIRBTC,
            MORPHO_ORACLE,
            MORPHO_IRM,
            amount1,
            amount2,
            false,
            MORPHO_LLTV,
            bytes1(0)
        );
    }

    /// @dev MorphoHealthCheckHook layout (196 bytes): header, market key, params, lltv, min health factor
    function _healthData() internal pure returns (bytes memory) {
        return abi.encodePacked(
            UNUSED_ORACLE_ID, _marketKey(), ARC_USDC, CIRBTC, MORPHO_ORACLE, MORPHO_IRM, MORPHO_LLTV, MIN_HEALTH_FACTOR
        );
    }

    function _marketKey() internal pure returns (address) {
        return address(uint160(uint256(MORPHO_MARKET_ID)));
    }

    function _marketParams() internal pure returns (MarketParams memory) {
        return MarketParams({
            loanToken: ARC_USDC, collateralToken: CIRBTC, oracle: MORPHO_ORACLE, irm: MORPHO_IRM, lltv: MORPHO_LLTV
        });
    }

    function _one(address a) internal pure returns (address[] memory arr) {
        arr = new address[](1);
        arr[0] = a;
    }

    function _one(uint256 x) internal pure returns (uint256[] memory arr) {
        arr = new uint256[](1);
        arr[0] = x;
    }

    /*//////////////////////////////////////////////////////////////
                               EXECUTION
    //////////////////////////////////////////////////////////////*/

    function _exec1(address hook, bytes memory data, uint256 leafIndex, uint256 minOut) internal {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _args1(hook, data, leafIndex, minOut);
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
    }

    function _args1(
        address hook,
        bytes memory data,
        uint256 leafIndex,
        uint256 minOut
    )
        internal
        view
        returns (IArcSuperVaultStrategy.ExecuteArgs memory)
    {
        address[] memory hooks = new address[](1);
        hooks[0] = hook;
        bytes[] memory datas = new bytes[](1);
        datas[0] = data;
        uint256[] memory idx = new uint256[](1);
        idx[0] = leafIndex;
        return _args(hooks, datas, idx, _one(minOut));
    }

    function _args(
        address[] memory hooks,
        bytes[] memory datas,
        uint256[] memory leafIndex,
        uint256[] memory minOut
    )
        internal
        view
        returns (IArcSuperVaultStrategy.ExecuteArgs memory a)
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

    /*//////////////////////////////////////////////////////////////
                                 MERKLE
    //////////////////////////////////////////////////////////////*/

    /// @dev == SuperVaultAggregator._createLeaf
    function _leaf(address hook, bytes memory args) internal pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(hook, args))));
    }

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
