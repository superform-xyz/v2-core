// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// external
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { Test } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";

// Superform
import { INestComplianceProxy } from "../../src/vendor/vaults/nest/INestComplianceProxy.sol";
import { UpdateRedeemNestVaultHook } from "../../src/hooks/vaults/nest/UpdateRedeemNestVaultHook.sol";
import {
    ArcUsdcStandIn,
    INestVault,
    IArcSuperVaultStrategy,
    IArcSuperVaultAggregator
} from "./NestNopalAsyncRedeemArcFork.t.sol";
import { DeployV2OtherHooks } from "../../script/DeployV2OtherHooks.s.sol";

/// @dev The production deploy path, minus broadcasting and output files: same salts (PROD1.0.0), same
///      `script/locked-bytecode/`, same CREATE2 factory, so hooks land at their prod addresses.
contract ArcPilotDeployHarness is DeployV2OtherHooks {
    function deployPilotHooks() external {
        _setConfiguration(0, "");
        _deployNestHooks(ARC_CHAIN_ID, 0);
        _deployMorphoV2Hooks(ARC_CHAIN_ID, 0);
    }

    /// @dev The Morpho V2 carry hooks only: the Nest hooks are deployed on Arc and used as they are
    function deployMorphoHooks() external {
        _setConfiguration(0, "");
        _deployMorphoV2Hooks(ARC_CHAIN_ID, 0);
    }

    function deployedAt(string memory key) external view returns (address) {
        return _getContract(ARC_CHAIN_ID, key);
    }
}

/// @dev Morpho Blue position read.
interface IMorphoPosition {
    function position(
        bytes32 id,
        address user
    )
        external
        view
        returns (uint256 supplyShares, uint128 borrowShares, uint128 collateral);
}

/// @dev Deposit-side quotes on the Nest vault.
interface INestQuote {
    function previewDeposit(uint256 assets) external view returns (uint256);
    function convertToShares(uint256 assets) external view returns (uint256);
}

/// @dev The live SuperGovernor on Arc, as far as hook registration goes.
interface IArcGovernorRegistry {
    function isHookRegistered(address hook) external view returns (bool);
    function registerHook(address hook) external;
    function hasRole(bytes32 role, address account) external view returns (bool);
    function getMinStaleness() external view returns (uint256);
}

/// @title NestArcStrategyLiveSmokeFork
/// @author Superform Labs
/// @notice Pilot smoke test: a SuperVault Strategy runs the Nest nOPAL cycle on an Arc fork at the chain head,
///         with a REAL attestation fetched from Nest's compliance API for the Strategy's address.
/// @dev LIVE ON ARC (exercised as deployed, nothing stubbed):
///      - the Nest hooks, ApproveAndDepositNestVaultHook and UpdateRedeemNestVaultHook: the contracts DEPLOYED at
///        their prod addresses and REGISTERED on the prod SuperGovernor. Nothing is deployed or registered for
///        them here;
///      - Nest's nOPAL vault, its compliance proxy and the Predicate registry. The registry validates a REAL
///        attestation fetched from Nest's compliance API (`compliance-v2`, no `onBehalf`) for the Strategy's
///        address (no `validateAttestation` stub);
///      - Morpho Blue and the cirBTC/USDC market (oracle, IRM, LLTV as listed);
///      - the SuperVaultAggregator and SuperGovernor: `createVault`, the root's propose / timelock / execute,
///        and `executeHooks` on the resulting Strategy;
///      - RequestRedeem7540VaultHook and Redeem7540VaultHook, already deployed and registered on Arc.
/// @dev FORK SETUP (what this test does that has NOT happened on Arc yet, or cannot happen on a fork):
///      - MORPHO DEPLOYMENT REPLAY: the Morpho V2 carry hooks are not on Arc yet. They are deployed through
///        `DeployV2OtherHooks` (prod salts, locked bytecode, CREATE2 factory), so they sit at their prod
///        addresses;
///      - REGISTRATION REPLAY: the two Morpho hooks and the manifest's ApproveERC20Hook (0x17Dd, deployed but not
///        registered) are registered by pranking the address that holds `GOVERNOR_ROLE` on Arc. These three
///        `registerHook` calls are still pending. The Nest tests that do not need Morpho would also pass with
///        the registered legacy ApproveERC20Hook (0x1851); the manifest one is used because OMS builds leaves
///        for it;
///      - USDC STAND-IN: Arc USDC is a facade over the native balance whose transfer hits a precompile revm lacks,
///        so a plain ERC-20 is etched over it;
///      - SEEDED BALANCES: `deal` funds the Strategy's USDC and cirBTC, the nOPAL BoringVault's redemption
///        liquidity and Morpho's USDC liquidity on the stand-in. No LP deposits through the SuperVault;
///      - IMPERSONATED FULFILMENT: Nest's redemption fill is pranked from the Safe that Nest's RolesAuthority
///        approves; on Arc, Nest runs it;
///      - REPAYMENT TOP-UP: the carry test `deal`s 10 USDC to cover borrow interest and NAV rounding before
///        the full repay. In the pilot that comes from a separate reserve.
/// @dev The logged Strategy root is TEST-ONLY: it commits a fork-created Strategy and the fork's hook set. Do not
///      propose it for the pilot. The pilot root comes from the tree builder for the real Strategy.
/// @dev Opt-in: it forks the live head and calls Nest's API, so it only runs with `NEST_LIVE_SMOKE=1`. CI skips
///      it in `setUp`.
contract NestArcStrategyLiveSmokeFork is Test {
    struct Attestation {
        string uuid;
        uint256 expiration;
        address attester;
        bytes signature;
    }

    // ── live Nest nOPAL stack on Arc (chain 5042)
    address internal constant NEST_VAULT = 0xD258029cF5a177e3306E09Fbea63424543a505c0;
    address internal constant NOPAL = 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165;
    address internal constant ARC_USDC = 0x3600000000000000000000000000000000000000;
    address internal constant NEST_FULFILLER = 0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7;
    address internal constant NEST_COMPLIANCE_PROXY = 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1;
    address internal constant NEST_ATTESTER = 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7;

    // ── live Morpho Blue on Arc: the cirBTC/USDC market of the carry pilot
    address internal constant MORPHO = 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD;
    address internal constant CIRBTC = 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0; // 8 dp
    address internal constant MORPHO_ORACLE = 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab;
    address internal constant MORPHO_IRM = 0xF02615d094Fc02fC031C35fe705e175aA4653f20;
    uint256 internal constant MORPHO_LLTV = 0.86e18;
    bytes32 internal constant MORPHO_MARKET_ID = 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d;

    // ── live Superform contracts on Arc, as registered on the prod SuperGovernor
    address internal constant APPROVE_ERC20_HOOK_OLD_REGISTERED = 0x1851A98471ADE4a115B6FB7bd42934a200e58d9E;
    /// @dev The ApproveERC20Hook in script/output and manifests/hooks.json, i.e. the one OMS builds leaves for
    address internal constant APPROVE_ERC20_HOOK = 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4;
    address internal constant REQUEST_REDEEM_HOOK = 0x343Cd015339Be39d62d220313654600BbC24cd08;
    address internal constant REDEEM_HOOK = 0xAaBdD86B2cE655422F319C22765e26CfA6873943;
    /// @dev Deployed and registered on Arc prod (script/output/prod/5042/Arc-latest.json)
    address internal constant NEST_DEPOSIT_HOOK = 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24;
    address internal constant NEST_UPDATE_HOOK = 0x76a508261872e611850Bc344388e01403045CA9D;

    address internal constant SV_AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant SV_GOVERNOR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;
    address internal constant GOVERNOR_ROLE_HOLDER = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC; // periphery GOVERNOR

    uint256 internal constant LEAF_DEPOSIT = 0;
    uint256 internal constant LEAF_APPROVE = 1;
    uint256 internal constant LEAF_REQUEST = 2;
    uint256 internal constant LEAF_UPDATE = 3;
    uint256 internal constant LEAF_REDEEM = 4;
    uint256 internal constant LEAF_MORPHO_OPEN = 5;
    uint256 internal constant LEAF_MORPHO_CLOSE = 6;

    uint256 internal constant DEPOSIT = 1000e6;
    bytes32 internal constant UNUSED_ORACLE_ID = keccak256("smoke: the strategy books via its own accounting");

    address internal depositHook;
    address internal updateHook;
    address internal morphoOpenHook; // MorphoSupplyAndBorrowHookV2
    address internal morphoCloseHook; // MorphoRepayAndWithdrawHookV2
    address internal svStrategy;
    address internal svManager;
    bytes32[] internal leaves;

    function setUp() public {
        if (!vm.envOr("NEST_LIVE_SMOKE", false)) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(vm.envString("ARC_RPC_URL")); // chain head: the attestation is real-time
        console2.log("fork block / timestamp:", block.number, block.timestamp);
    }

    function test_LiveSmoke_StrategyRunsTheNestCycle_WithARealAttestation() public {
        _bootPilot();

        // ── 5. a real attestation for the Strategy's address
        bytes memory blob = _fetchAttestation(svStrategy);
        Attestation memory att = abi.decode(blob, (Attestation));
        console2.log("attestation uuid:", att.uuid);
        console2.log("attestation expiry / now:", att.expiration, block.timestamp);
        assertEq(blob.length, 384, "blob shape");
        assertEq(att.attester, NEST_ATTESTER, "signed by Nest's attester");
        assertGt(att.expiration, block.timestamp, "still valid on the fork");

        // ── 6. deposit: borrowed-USDC stand-in -> nOPAL, minted to the Strategy, checked by the live registry
        deal(ARC_USDC, svStrategy, 2 * DEPOSIT);
        _exec1(depositHook, _depositData(DEPOSIT, blob), LEAF_DEPOSIT, 1);
        uint256 minted = IERC20(NOPAL).balanceOf(svStrategy);
        console2.log("nOPAL minted to the strategy:", minted);
        assertGt(minted, 0, "minted");
        assertEq(IERC20(ARC_USDC).balanceOf(svStrategy), DEPOSIT, "one deposit pulled");
        assertEq(IERC20(ARC_USDC).allowance(svStrategy, NEST_COMPLIANCE_PROXY), 0, "no allowance left");

        // the same attestation cannot be used twice: the strategy wraps it, the proxy call shows the reason
        IArcSuperVaultStrategy.ExecuteArgs memory replay =
            _args1(depositHook, _depositData(DEPOSIT, blob), LEAF_DEPOSIT, 1);
        vm.prank(svManager);
        vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
        IArcSuperVaultStrategy(svStrategy).executeHooks(replay);
        _expectProxyRevert(blob, "Predicate.validateAttestation: statement UUID already used");

        // a real attestation issued to another address is refused for the strategy
        bytes memory foreign = _fetchAttestation(makeAddr("someOtherCaller"));
        vm.prank(svManager);
        vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
        IArcSuperVaultStrategy(svStrategy)
            .executeHooks(_args1(depositHook, _depositData(DEPOSIT, foreign), LEAF_DEPOSIT, 1));
        _expectProxyRevert(foreign, "Predicate.validateAttestation: Invalid signature");
        assertEq(IERC20(NOPAL).balanceOf(svStrategy), minted, "neither minted anything");
        assertEq(IERC20(ARC_USDC).balanceOf(svStrategy), DEPOSIT, "neither pulled USDC");

        // ── 7. exit: approve (registered canonical hook) + request, in one call
        _approveAndRequest(minted);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, svStrategy), minted, "all pending");
        assertEq(IERC20(NOPAL).balanceOf(svStrategy), 0, "shares escrowed by Nest");

        // ── 8. Nest fills 40%, the Strategy cancels the rest; the filled part stays claimable
        uint256 fill = (minted * 40) / 100;
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(svStrategy, fill);
        _exec1(updateHook, _updateData(0, minted - fill, fill), LEAF_UPDATE, 0);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, svStrategy), 0, "rest cancelled");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, svStrategy), fill, "fill untouched by the cancel");
        assertEq(IERC20(NOPAL).balanceOf(svStrategy), minted - fill, "unfilled shares back");

        // ── 9. claim the fill, with the floor OMS can read before sending (maxWithdraw)
        uint256 quote = INestVault(NEST_VAULT).maxWithdraw(svStrategy);
        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(svStrategy);
        _exec1(REDEEM_HOOK, _redeemData(fill), LEAF_REDEEM, quote);
        uint256 claimed = IERC20(ARC_USDC).balanceOf(svStrategy) - usdcBefore;
        console2.log("USDC claimed for the fill / maxWithdraw quote:", claimed, quote);
        assertEq(claimed, quote, "claim pays exactly the quote");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, svStrategy), 0, "nothing left claimable");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(svStrategy), 0, "position reconciled");
    }

    /// @notice What `expectedAssetsOrSharesOut` means at each step of the route, under the real Strategy check
    ///         (`getOutAmount(strategy) >= expected`, else MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET).
    /// @dev Deposit: out = nOPAL minted, synchronous, so a 4626-style non-zero floor works. Request: out = nOPAL
    ///      handed to Nest (no USDC yet). Claim: out = USDC received, quotable from `maxWithdraw` after the fill.
    function test_LiveSmoke_OutputFloors_DepositRequestClaim() public {
        _bootPilot();
        bytes memory blob = _fetchAttestation(svStrategy);
        deal(ARC_USDC, svStrategy, DEPOSIT);

        // ── deposit: quote the shares, a floor above the mint reverts, the quote itself passes
        uint256 quoteShares = _quoteShares(DEPOSIT);
        _expectFloorRevert(depositHook, _depositData(DEPOSIT, blob), LEAF_DEPOSIT, quoteShares + 1);
        // the refused call reverted whole, so the single-use attestation is still unused
        _exec1(depositHook, _depositData(DEPOSIT, blob), LEAF_DEPOSIT, quoteShares);
        uint256 minted = IERC20(NOPAL).balanceOf(svStrategy);
        console2.log("deposit: quoted / minted nOPAL:", quoteShares, minted);
        assertEq(minted, quoteShares, "sync deposit mints the quoted shares");

        // ── request (ApproveERC20 + RequestRedeem7540): out amount is the nOPAL escrowed, not USDC
        _expectFloorRevertApproveAndRequest(minted, minted + 1);
        _approveAndRequestWithFloor(minted, minted);
        console2.log("request: floor = shares passes; 0 is also accepted (no USDC at this step)");

        // ── claim: after the fill, maxWithdraw is the exact USDC out; +1 reverts
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(svStrategy, minted);
        uint256 quoteAssets = INestVault(NEST_VAULT).maxWithdraw(svStrategy);
        _expectFloorRevert(REDEEM_HOOK, _redeemData(minted), LEAF_REDEEM, quoteAssets + 1);
        uint256 before = IERC20(ARC_USDC).balanceOf(svStrategy);
        _exec1(REDEEM_HOOK, _redeemData(minted), LEAF_REDEEM, quoteAssets);
        console2.log(
            "claim: maxWithdraw quote / USDC received:", quoteAssets, IERC20(ARC_USDC).balanceOf(svStrategy) - before
        );
        assertEq(IERC20(ARC_USDC).balanceOf(svStrategy) - before, quoteAssets, "claim pays the quote");
    }

    /// @notice A fill landing between payload build and execution: the stale resize is refused, the payload
    ///         rebuilt from re-read pending AND claimable passes.
    function test_LiveSmoke_PartialFillBeforeResize_StaleRefused_RebuiltPasses() public {
        _bootPilot();
        uint256 minted = _liveDeposit();
        _approveAndRequest(minted);

        // OMS builds "resize to half" while nothing is filled yet
        bytes memory stale = _updateData(minted / 2, minted, 0);

        // a 30% fill lands first
        uint256 fill = (minted * 30) / 100;
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(svStrategy, fill);

        IArcSuperVaultStrategy.ExecuteArgs memory a = _args1(updateHook, stale, LEAF_UPDATE, 0);
        vm.prank(svManager);
        vm.expectRevert(
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, minted - fill, minted)
        );
        IArcSuperVaultStrategy(svStrategy).executeHooks(a);
        console2.log("stale resize refused: PENDING_REDEEM_MISMATCH");

        // rebuilt from the live reads
        uint256 pending = INestVault(NEST_VAULT).pendingRedeemRequest(0, svStrategy);
        uint256 claimable = INestVault(NEST_VAULT).claimableRedeemRequest(0, svStrategy);
        assertEq(pending, minted - fill, "pending after the fill");
        assertEq(claimable, fill, "claimable after the fill");
        uint256 target = pending / 2;
        _exec1(updateHook, _updateData(target, pending, claimable), LEAF_UPDATE, pending - target);
        console2.log("rebuilt resize: pending / claimable after:", target, claimable);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, svStrategy), target, "resized");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, svStrategy), fill, "fill untouched");
        assertEq(IERC20(NOPAL).balanceOf(svStrategy), pending - target, "released shares back");
    }

    /// @notice The whole carry through the Strategy, every hook at its prod address (the Nest hooks as deployed and
    ///         registered on Arc, the Morpho hooks and ApproveERC20Hook 0x17Dd through the replayed steps):
    ///         cirBTC collateral -> borrow USDC -> nOPAL (real attestation) in ONE call, then request -> Nest fill
    ///         -> claim -> repay from claim + reserve -> collateral back.
    function test_LiveSmoke_Carry_CirBtcBorrowUsdcIntoNopal_AndUnwind() public {
        _bootPilot();
        _logPilotLeaves();
        uint256 collateral = 1e8; // 1 cirBTC
        uint256 borrow = DEPOSIT; // 1,000 USDC
        deal(CIRBTC, svStrategy, collateral);

        // ── open: supply + borrow, borrowed USDC chained into the Nest deposit (usePrevHookAmount)
        bytes memory blob = _fetchAttestation(svStrategy);
        uint256 quoteShares = _quoteShares(borrow);
        {
            address[] memory hooks = new address[](2);
            hooks[0] = morphoOpenHook;
            hooks[1] = depositHook;
            bytes[] memory datas = new bytes[](2);
            datas[0] = _morphoData(collateral, borrow, false);
            datas[1] = abi.encodePacked(
                UNUSED_ORACLE_ID,
                NEST_VAULT,
                NEST_COMPLIANCE_PROXY,
                ARC_USDC,
                address(0),
                uint256(0),
                true,
                blob.length,
                blob
            );
            uint256[] memory idx = new uint256[](2);
            idx[0] = LEAF_MORPHO_OPEN;
            idx[1] = LEAF_DEPOSIT;
            uint256[] memory floors = new uint256[](2);
            floors[0] = borrow; // out = USDC borrowed
            floors[1] = quoteShares; // out = nOPAL minted
            vm.prank(svManager);
            IArcSuperVaultStrategy(svStrategy).executeHooks(_args(hooks, datas, idx, floors));
        }
        uint256 minted = IERC20(NOPAL).balanceOf(svStrategy);
        (, uint128 borrowShares, uint128 posCollateral) = IMorphoPosition(MORPHO).position(MORPHO_MARKET_ID, svStrategy);
        console2.log("open: cirBTC collateral / borrow shares:", posCollateral, borrowShares);
        console2.log("open: nOPAL minted / quoted:", minted, quoteShares);
        assertEq(posCollateral, collateral, "collateral posted");
        assertGt(borrowShares, 0, "debt opened");
        assertEq(minted, quoteShares, "all borrowed USDC went into nOPAL");
        assertEq(IERC20(ARC_USDC).balanceOf(svStrategy), 0, "no USDC idle");
        assertEq(IERC20(CIRBTC).balanceOf(svStrategy), 0, "no cirBTC idle");

        // ── exit: approve (manifest hook 0x17Dd) + request, Nest fills everything, claim with the maxWithdraw
        // floor
        _approveAndRequestWithFloor(minted, minted);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(svStrategy, minted);
        uint256 quoteAssets = INestVault(NEST_VAULT).maxWithdraw(svStrategy);
        _exec1(REDEEM_HOOK, _redeemData(minted), LEAF_REDEEM, quoteAssets);
        console2.log("exit: USDC claimed:", IERC20(ARC_USDC).balanceOf(svStrategy));

        // ── close: the separate repayment reserve tops up interest + the NAV rounding, then repay all, withdraw
        // all
        vm.warp(block.timestamp + 1 days);
        deal(ARC_USDC, svStrategy, IERC20(ARC_USDC).balanceOf(svStrategy) + 10e6);
        _exec1(morphoCloseHook, _morphoData(type(uint256).max, type(uint256).max, false), LEAF_MORPHO_CLOSE, collateral);
        (, borrowShares, posCollateral) = IMorphoPosition(MORPHO).position(MORPHO_MARKET_ID, svStrategy);
        console2.log("close: borrow shares / collateral left:", borrowShares, posCollateral);
        console2.log(
            "close: cirBTC back / USDC left from reserve:",
            IERC20(CIRBTC).balanceOf(svStrategy),
            IERC20(ARC_USDC).balanceOf(svStrategy)
        );
        assertEq(borrowShares, 0, "debt repaid in full");
        assertEq(posCollateral, 0, "collateral released");
        assertEq(IERC20(CIRBTC).balanceOf(svStrategy), collateral, "cirBTC back to the strategy");
    }

    /// @dev Live registry state (the Nest hooks deployed and registered), the still-pending Morpho and
    ///      ApproveERC20Hook steps replayed, a SuperVault with the pilot root.
    function _bootPilot() internal {
        IArcGovernorRegistry gov = IArcGovernorRegistry(SV_GOVERNOR);

        // ── 1. live registry state, as it is today
        assertTrue(gov.isHookRegistered(APPROVE_ERC20_HOOK_OLD_REGISTERED), "old fleet ApproveERC20Hook registered");
        assertTrue(gov.isHookRegistered(REQUEST_REDEEM_HOOK), "RequestRedeem7540VaultHook registered");
        assertTrue(gov.isHookRegistered(REDEEM_HOOK), "Redeem7540VaultHook registered");
        assertGt(NEST_DEPOSIT_HOOK.code.length, 0, "Nest deposit hook deployed on Arc");
        assertGt(NEST_UPDATE_HOOK.code.length, 0, "Nest update hook deployed on Arc");
        assertTrue(gov.isHookRegistered(NEST_DEPOSIT_HOOK), "Nest deposit hook registered on prod");
        assertTrue(gov.isHookRegistered(NEST_UPDATE_HOOK), "Nest update hook registered on prod");

        // ── 2. fork-only: USDC facade -> plain ERC-20; Nest pays redemptions out of the BoringVault
        assertEq(INestVault(NEST_VAULT).asset(), ARC_USDC, "fixture drift: vault asset");
        vm.etch(ARC_USDC, address(new ArcUsdcStandIn()).code);
        deal(ARC_USDC, NOPAL, 10_000_000e6);

        // fork-only: Morpho's USDC liquidity, carried over onto the stand-in
        deal(ARC_USDC, MORPHO, 10_000_000e6);

        // ── 3a. the Nest hooks are the deployed prod contracts, used as they are
        depositHook = NEST_DEPOSIT_HOOK;
        updateHook = NEST_UPDATE_HOOK;

        // ── 3b. the Morpho V2 carry hooks, through the prod deploy path, unless Arc already has them
        ArcPilotDeployHarness deployer = new ArcPilotDeployHarness();
        deployer.deployMorphoHooks();
        morphoOpenHook = deployer.deployedAt("MorphoSupplyAndBorrowHookV2");
        morphoCloseHook = deployer.deployedAt("MorphoRepayAndWithdrawHookV2");
        assertGt(morphoOpenHook.code.length, 0, "MorphoSupplyAndBorrowHookV2 deployed");
        assertGt(morphoCloseHook.code.length, 0, "MorphoRepayAndWithdrawHookV2 deployed");
        console2.log("prod address MorphoSupplyAndBorrowHookV2 :", morphoOpenHook);
        console2.log("prod address MorphoRepayAndWithdrawHookV2:", morphoCloseHook);

        // ── 3c. the governance registrations still pending, sent by the live GOVERNOR_ROLE holder
        assertTrue(gov.hasRole(keccak256("GOVERNOR_ROLE"), GOVERNOR_ROLE_HOLDER), "role holder drift");
        address[3] memory toRegister = [APPROVE_ERC20_HOOK, morphoOpenHook, morphoCloseHook];
        vm.startPrank(GOVERNOR_ROLE_HOLDER);
        for (uint256 i; i < toRegister.length; ++i) {
            if (!gov.isHookRegistered(toRegister[i])) gov.registerHook(toRegister[i]);
        }
        vm.stopPrank();
        for (uint256 i; i < toRegister.length; ++i) {
            assertTrue(gov.isHookRegistered(toRegister[i]), "registered");
        }

        // ── 4. a SuperVault through the live aggregator, root through propose / timelock / execute
        _createSuperVault(gov);
        _installRoot();
    }

    /// @notice Probe: what the API's `onBehalf` parameter does against the live proxy and registry.
    /// @dev Direct proxy calls from a plain caller; each case fetches its own real attestation.
    function test_LiveProbe_OnBehalf_RecipientBinding() public {
        vm.etch(ARC_USDC, address(new ArcUsdcStandIn()).code);
        address caller = makeAddr("probeCaller");
        address other = makeAddr("probeRecipient");
        deal(ARC_USDC, caller, 10 * DEPOSIT);

        _probe("A self recipient,  no onBehalf      ", caller, caller, _fetch(caller, address(0)));
        _probe("B other recipient, no onBehalf      ", caller, other, _fetch(caller, address(0)));
        _probe("C other recipient, onBehalf = other ", caller, other, _fetch(caller, other));
        _probe("D self recipient,  onBehalf = self  ", caller, caller, _fetch(caller, caller));
        _probe("E self recipient,  onBehalf = other ", caller, caller, _fetch(caller, other));
    }

    function _probe(string memory tag, address caller, address recipient, bytes memory blob) internal {
        uint256 before = IERC20(NOPAL).balanceOf(recipient);
        vm.startPrank(caller);
        IERC20(ARC_USDC).approve(NEST_COMPLIANCE_PROXY, DEPOSIT);
        (bool ok, bytes memory ret) = NEST_COMPLIANCE_PROXY.call(
            abi.encodeCall(INestComplianceProxy.deposit, (ARC_USDC, DEPOSIT, recipient, NEST_VAULT, blob))
        );
        IERC20(ARC_USDC).approve(NEST_COMPLIANCE_PROXY, 0);
        vm.stopPrank();
        if (ok) {
            console2.log(tag, "-> OK, minted", IERC20(NOPAL).balanceOf(recipient) - before);
        } else if (ret.length > 4) {
            bytes memory inner = new bytes(ret.length - 4);
            for (uint256 i; i < inner.length; ++i) {
                inner[i] = ret[i + 4];
            }
            console2.log(tag, "-> REVERT", abi.decode(inner, (string)));
        } else {
            console2.log(tag, "-> REVERT (no reason)");
        }
    }

    function _fetch(address caller, address onBehalf) internal returns (bytes memory) {
        string memory url = string.concat(
            "https://api.nest.credit/v1/user/",
            vm.toString(caller),
            "/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction",
            onBehalf == address(0) ? "" : string.concat("&onBehalf=", vm.toString(onBehalf))
        );
        string[] memory cmd = new string[](3);
        cmd[0] = "bash";
        cmd[1] = "-c";
        cmd[2] = string.concat(
            "curl -sf -m 30 '",
            url,
            "' | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"data\"][\"complianceData\"])'"
        );
        return vm.ffi(cmd);
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    function _createSuperVault(IArcGovernorRegistry gov) internal {
        svManager = makeAddr("pilotManager");
        (, svStrategy,) = IArcSuperVaultAggregator(SV_AGGREGATOR)
            .createVault(
                IArcSuperVaultAggregator.VaultCreationParams({
                    asset: ARC_USDC,
                    name: "Smoke SuperCircBTC",
                    symbol: "svSMOKE",
                    mainManager: svManager,
                    secondaryManagers: new address[](0),
                    minUpdateInterval: 0,
                    maxStaleness: gov.getMinStaleness() * 100,
                    feeConfig: IArcSuperVaultAggregator.FeeConfig({
                        performanceFeeBps: 0, managementFeeBps: 0, recipient: makeAddr("pilotFees")
                    })
                })
            );
        console2.log("strategy:", svStrategy);
    }

    /// @dev The pilot's Nest leaves, in `LEAF_*` order. These are what the tree builder must emit.
    function _installRoot() internal {
        leaves.push(_leaf(depositHook, abi.encodePacked(NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, address(0))));
        leaves.push(_leaf(APPROVE_ERC20_HOOK, abi.encodePacked(NOPAL, NEST_VAULT)));
        leaves.push(_leaf(REQUEST_REDEEM_HOOK, abi.encodePacked(NEST_VAULT)));
        leaves.push(_leaf(updateHook, abi.encodePacked(NEST_VAULT)));
        leaves.push(_leaf(REDEEM_HOOK, abi.encodePacked(NEST_VAULT)));
        leaves.push(_leaf(morphoOpenHook, _morphoInspect()));
        leaves.push(_leaf(morphoCloseHook, _morphoInspect()));

        IArcSuperVaultAggregator agg = IArcSuperVaultAggregator(SV_AGGREGATOR);
        bytes32 root = _root(leaves);
        vm.prank(svManager);
        agg.proposeStrategyHooksRoot(svStrategy, root);
        vm.warp(block.timestamp + agg.getHooksRootUpdateTimelock() + 1);
        agg.executeStrategyHooksRootUpdate(svStrategy);
        assertEq(agg.getStrategyHooksRoot(svStrategy), root, "root installed");
        console2.log("strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot):", vm.toString(root));
    }

    /// @dev Nest's compliance API, called for the Strategy as the caller.
    function _fetchAttestation(address caller) internal returns (bytes memory) {
        string memory url = string.concat(
            "https://api.nest.credit/v1/user/",
            vm.toString(caller),
            "/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction"
        );
        string[] memory cmd = new string[](3);
        cmd[0] = "bash";
        cmd[1] = "-c";
        cmd[2] = string.concat(
            "curl -sf -m 30 '",
            url,
            "' | python3 -c 'import json,sys; d=json.load(sys.stdin)[\"data\"]; ",
            "assert d[\"isCompliant\"], d.get(\"reason\"); print(d[\"complianceData\"])'"
        );
        return vm.ffi(cmd);
    }

    /// @dev The call the deposit hook builds, made directly from the strategy so the raw reason is visible.
    function _expectProxyRevert(bytes memory blob, string memory reason) internal {
        vm.startPrank(svStrategy);
        IERC20(ARC_USDC).approve(NEST_COMPLIANCE_PROXY, DEPOSIT);
        vm.expectRevert(bytes(reason));
        INestComplianceProxy(NEST_COMPLIANCE_PROXY).deposit(ARC_USDC, DEPOSIT, svStrategy, NEST_VAULT, blob);
        IERC20(ARC_USDC).approve(NEST_COMPLIANCE_PROXY, 0);
        vm.stopPrank();
    }

    /// @dev MorphoV2 inspect: market key, loan, collateral, oracle, irm, lltv
    function _morphoInspect() internal pure returns (bytes memory) {
        return abi.encodePacked(_marketKey(), ARC_USDC, CIRBTC, MORPHO_ORACLE, MORPHO_IRM, MORPHO_LLTV);
    }

    /// @dev Header pin: the market id truncated to an address
    function _marketKey() internal pure returns (address) {
        return address(uint160(uint256(MORPHO_MARKET_ID)));
    }

    /// @dev Morpho V2 open/close layout (230 bytes): header, market params, amount0, amount1, usePrev, lltv, reserved
    function _morphoData(uint256 amount0, uint256 amount1, bool usePrev) internal pure returns (bytes memory) {
        return abi.encodePacked(
            UNUSED_ORACLE_ID,
            _marketKey(),
            ARC_USDC,
            CIRBTC,
            MORPHO_ORACLE,
            MORPHO_IRM,
            amount0,
            amount1,
            usePrev,
            MORPHO_LLTV,
            bytes1(0)
        );
    }

    /// @dev The permission leaves the pilot Strategy root carries, with the hook each one binds.
    function _logPilotLeaves() internal view {
        address[7] memory hooks = [
            depositHook,
            APPROVE_ERC20_HOOK,
            REQUEST_REDEEM_HOOK,
            updateHook,
            REDEEM_HOOK,
            morphoOpenHook,
            morphoCloseHook
        ];
        string[7] memory names = [
            "ApproveAndDepositNestVaultHook",
            "ApproveERC20Hook             ",
            "RequestRedeem7540VaultHook    ",
            "UpdateRedeemNestVaultHook     ",
            "Redeem7540VaultHook           ",
            "MorphoSupplyAndBorrowHookV2   ",
            "MorphoRepayAndWithdrawHookV2  "
        ];
        for (uint256 i; i < hooks.length; ++i) {
            console2.log(names[i], hooks[i]);
            console2.log("    leaf", vm.toString(leaves[i]));
        }
    }

    function _depositData(uint256 amount, bytes memory blob) internal pure returns (bytes memory) {
        return abi.encodePacked(
            UNUSED_ORACLE_ID, NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, address(0), amount, false, blob.length, blob
        );
    }

    /// @dev UpdateRedeemNestVaultHook: placeholder, vault, newPending, expectedPending, expectedClaimable
    function _updateData(
        uint256 newPending,
        uint256 expPending,
        uint256 expClaimable
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(bytes32(0), NEST_VAULT, newPending, expPending, expClaimable);
    }

    /// @dev Redeem7540VaultHook: oracle id (unused by the strategy), vault, shares, usePrevHookAmount
    function _redeemData(uint256 shares) internal pure returns (bytes memory) {
        return abi.encodePacked(UNUSED_ORACLE_ID, NEST_VAULT, shares, false);
    }

    /// @dev The share quote OMS can read on-chain before a sync deposit (the vault is 4626-style on deposit).
    function _quoteShares(uint256 assets) internal view returns (uint256 shares) {
        try INestQuote(NEST_VAULT).previewDeposit(assets) returns (uint256 s) {
            console2.log("quote via previewDeposit");
            return s;
        } catch { }
        shares = INestQuote(NEST_VAULT).convertToShares(assets);
        console2.log("quote via convertToShares (previewDeposit unavailable)");
    }

    /// @dev Fetches a real attestation and deposits `DEPOSIT` for the strategy. Returns the shares minted.
    function _liveDeposit() internal returns (uint256 minted) {
        bytes memory blob = _fetchAttestation(svStrategy);
        deal(ARC_USDC, svStrategy, DEPOSIT);
        _exec1(depositHook, _depositData(DEPOSIT, blob), LEAF_DEPOSIT, 1);
        minted = IERC20(NOPAL).balanceOf(svStrategy);
        assertGt(minted, 0, "minted");
    }

    function _expectFloorRevert(address hook, bytes memory data, uint256 leafIndex, uint256 minOut) internal {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _args1(hook, data, leafIndex, minOut);
        vm.prank(svManager);
        vm.expectRevert(IArcSuperVaultStrategy.MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET.selector);
        IArcSuperVaultStrategy(svStrategy).executeHooks(a);
    }

    function _approveAndRequest(uint256 shares) internal {
        _approveAndRequestWithFloor(shares, 0);
    }

    function _approveAndRequestWithFloor(uint256 shares, uint256 requestFloor) internal {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _approveAndRequestArgs(shares, requestFloor);
        vm.prank(svManager);
        IArcSuperVaultStrategy(svStrategy).executeHooks(a);
    }

    function _expectFloorRevertApproveAndRequest(uint256 shares, uint256 requestFloor) internal {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _approveAndRequestArgs(shares, requestFloor);
        vm.prank(svManager);
        vm.expectRevert(IArcSuperVaultStrategy.MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET.selector);
        IArcSuperVaultStrategy(svStrategy).executeHooks(a);
    }

    function _approveAndRequestArgs(
        uint256 shares,
        uint256 requestFloor
    )
        internal
        view
        returns (IArcSuperVaultStrategy.ExecuteArgs memory)
    {
        address[] memory hooks = new address[](2);
        hooks[0] = APPROVE_ERC20_HOOK;
        hooks[1] = REQUEST_REDEEM_HOOK;
        bytes[] memory datas = new bytes[](2);
        datas[0] = abi.encodePacked(bytes32(0), bytes20(0), NOPAL, NEST_VAULT, shares, false);
        datas[1] = abi.encodePacked(bytes32(0), NEST_VAULT, shares, false);
        uint256[] memory idx = new uint256[](2);
        idx[0] = LEAF_APPROVE;
        idx[1] = LEAF_REQUEST;
        uint256[] memory floors = new uint256[](2);
        floors[1] = requestFloor;
        return _args(hooks, datas, idx, floors);
    }

    function _exec1(address hook, bytes memory data, uint256 leafIndex, uint256 minOut) internal {
        IArcSuperVaultStrategy.ExecuteArgs memory a = _args1(hook, data, leafIndex, minOut);
        vm.prank(svManager);
        IArcSuperVaultStrategy(svStrategy).executeHooks(a);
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
