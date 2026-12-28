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
import { ISuperHook } from "../../src/interfaces/ISuperHook.sol";
import { HookSubTypes } from "../../src/libraries/HookSubTypes.sol";
import { INestComplianceProxy } from "../../src/vendor/vaults/nest/INestComplianceProxy.sol";
import { UpdateRedeemNestVaultHook } from "../../src/hooks/vaults/nest/UpdateRedeemNestVaultHook.sol";
import {
    ArcUsdcStandIn,
    INestVault,
    IArcSuperVaultStrategy,
    IArcSuperVaultAggregator,
    IPredicateRegistryLike
} from "./NestNopalAsyncRedeemArcFork.t.sol";
import { IArcGovernorRegistry, INestQuote } from "./NestArcStrategyLiveSmokeFork.t.sol";
import {
    IArcStrategyRedeem,
    IArcAggregatorPps,
    IArcGovernorPpsOracle,
    ISuperVaultRequest
} from "./SuperCircBtcArcCarryFork.t.sol";

/// @dev Nest's compliance proxy: the owner's pause switch
interface INestComplianceProxyPause {
    function owner() external view returns (address);
    function paused() external view returns (bool);
    function pause() external;
    function unpause() external;
}

/// @dev The getters every BaseHook exposes
interface IBaseHookView {
    function subtype() external view returns (bytes32);
    function hookType() external view returns (ISuperHook.HookType);
}

/// @dev The deployed SuperVaultStrategy's yield-source registry (v2-periphery ISuperVaultStrategy)
interface IArcStrategyYieldSources {
    struct YieldSourceInfo {
        address sourceAddress;
        address oracle;
    }

    /// @dev YieldSourceAction: 0 Add, 1 UpdateOracle, 2 Remove
    function manageYieldSource(address source, address oracle, uint8 actionType) external;
    function getYieldSourcesList() external view returns (YieldSourceInfo[] memory);
    function getYieldSourcesCount() external view returns (uint256);
}

/// @dev The yield-source oracle surface the PPS pricing reads
interface IYieldSourceOracleView {
    function getTVLByOwnerOfShares(address yieldSource, address ownerOfShares) external view returns (uint256);
    function getPricePerShare(address yieldSource) external view returns (uint256);
    function getAsyncStateBreakdown(
        address yieldSource,
        address ownerOfShares
    )
        external
        view
        returns (
            uint256 held,
            uint256 pendingRedeem,
            uint256 claimableRedeem,
            uint256 pendingDeposit,
            uint256 claimableDeposit
        );
}

/// @title NestArcDeployedHooksSuperVaultForkBase
/// @author Superform Labs
/// @notice The Nest hooks AS DEPLOYED on Arc prod, driven through a SuperVault: an LP deposits USDC, the Strategy
///         invests it in Nest nOPAL, the yield is published as PPS, the LP asks for everything back, the Strategy
///         exits Nest (request, partial fill, resize, fill, claim) and the LP withdraws its deposit plus the yield.
/// @dev Two fixtures run these flows:
///      - `NestArcDeployedHooksSuperVaultFork`: pinned AFTER both prod `registerHook` txs (blocks 36,833,064 and
///        36,833,078). The Nest hooks are the registered prod contracts; SuperGovernor is never impersonated.
///      - `NestArcDeployedHooksPreRegistrationFork`: the historical fixture, pinned between the deploy and the
///        registration, where `registerHook` is replayed by pranking the GOVERNOR_ROLE holder.
/// @dev Unlike `NestArcStrategyLiveSmokeFork` and `SuperCircBtcArcCarryFork`, nothing is deployed here: the
///      Nest hooks are the contracts at their prod addresses, checked byte for byte against
///      `script/locked-bytecode/`.
/// @dev APPROVE HOOK: THE REGISTERED ONE, NOT THE MANIFEST ONE. The exit's approve leg uses ApproveERC20Hook
///      0x1851...8d9E, the legacy deployment registered on Arc's prod SuperGovernor. `manifests/hooks.json` and
///      `script/output/prod/5042/Arc-latest.json` name 0x17Dd...9fA4 instead: different bytecode, NOT registered.
///      A route built from the manifest is refused with INVALID_HOOK
///      (`test_Deployed_ManifestApproveErc20Hook_RefusedByTheStrategy`). These flows therefore do NOT prove the
///      manifest route; manifest, registry and Merkle root have to be aligned before a pilot.
/// @dev LIVE ON ARC at the pinned block: both Nest hooks; Nest's nOPAL vault, compliance proxy and Predicate
///      registry (every attestation is validated by the live registry); the SuperVaultAggregator, SuperGovernor,
///      `createVault`, the root timelock, the SuperVault's deposit / requestRedeem / fulfil / withdraw;
///      ApproveERC20Hook 0x1851, RequestRedeem7540VaultHook and Redeem7540VaultHook, which are registered.
/// @dev FORK SETUP:
///      - TEST ATTESTER: Nest's signing key is not available, so the registry owner registers a test key. Caller
///        binding, expiry, single use and the signature are still checked by the live registry;
///      - USDC STAND-IN: Arc USDC is a facade over the native balance (a precompile revm lacks), so a plain
///        ERC-20 is etched over it and nOPAL's USDC liquidity is re-seeded on it;
///      - IMPERSONATED FULFILMENT: Nest's redemption fill is pranked from the authority-approved Safe;
///      - NOPAL YIELD: the rate does not move at a pinned block, so Nest's accountant is mocked;
///      - PPS: the validator update is replayed by pranking the live PPS oracle (`forwardPPS`).
/// @dev The fork vault has zero fees and default PPS limits. It is not a production configuration.
abstract contract NestArcDeployedHooksSuperVaultForkBase is Test {
    using Math for uint256;

    struct Attestation {
        string uuid;
        uint256 expiration;
        address attester;
        bytes signature;
    }

    /*//////////////////////////////////////////////////////////////
                              LIVE ARC
    //////////////////////////////////////////////////////////////*/

    /// @dev script/output/prod/5042/Arc-latest.json
    address internal constant NEST_DEPOSIT_HOOK = 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24;
    address internal constant NEST_UPDATE_HOOK = 0x76a508261872e611850Bc344388e01403045CA9D;

    address internal constant NEST_VAULT = 0xD258029cF5a177e3306E09Fbea63424543a505c0;
    address internal constant NOPAL = 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165;
    address internal constant ARC_USDC = 0x3600000000000000000000000000000000000000;
    address internal constant NEST_FULFILLER = 0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7;
    address internal constant NEST_COMPLIANCE_PROXY = 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1;
    address internal constant PREDICATE_REGISTRY = 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E;
    address internal constant PREDICATE_GATE = 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef;
    address internal constant NEST_ACCOUNTANT = 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e;

    /// @dev Already registered on Arc's SuperGovernor. The legacy ApproveERC20Hook, NOT the manifest's
    address internal constant APPROVE_ERC20_HOOK = 0x1851A98471ADE4a115B6FB7bd42934a200e58d9E;
    /// @dev The staging deployment (script/output/staging/5042/Arc-latest.json)
    address internal constant STAGING_NEST_DEPOSIT_HOOK = 0x143A9105E505e4403BB067a2672ac36d3944B6e1;
    address internal constant STAGING_NEST_UPDATE_HOOK = 0x0BdF3386Ec7028EbB575eD5C74045986c548F2fF;
    /// @dev The ApproveERC20Hook that manifests/hooks.json and Arc-latest.json name. Not registered on Arc prod
    address internal constant MANIFEST_APPROVE_ERC20_HOOK = 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4;
    address internal constant REQUEST_REDEEM_HOOK = 0x343Cd015339Be39d62d220313654600BbC24cd08;
    address internal constant REDEEM_HOOK = 0xAaBdD86B2cE655422F319C22765e26CfA6873943;

    /// @dev Deployed oracles on Arc prod (script/output/prod/5042/Arc-latest.json)
    address internal constant ERC7540_ORACLE = 0x24aEEB728814aF79aD57305Bec5E328DC10341a0;
    address internal constant ERC4626_ORACLE = 0x2412A5d7261995b49D1F3a731F8452641B916994;

    address internal constant SV_AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant SV_GOVERNOR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;
    address internal constant GOVERNOR_ROLE_HOLDER = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC;

    /*//////////////////////////////////////////////////////////////
                                PARAMS
    //////////////////////////////////////////////////////////////*/

    uint256 internal constant LEAF_DEPOSIT = 0;
    uint256 internal constant LEAF_APPROVE = 1;
    uint256 internal constant LEAF_REQUEST = 2;
    uint256 internal constant LEAF_UPDATE = 3;
    uint256 internal constant LEAF_REDEEM = 4;
    uint256 internal constant LEAF_APPROVE_MANIFEST = 5;

    uint256 internal constant LP_DEPOSIT = 10_000e6;
    uint256 internal constant YIELD_BPS = 10_050; // +0.50% nOPAL mark
    bytes32 internal constant UNUSED_ORACLE_ID = keccak256("nest deployed: the strategy books via PPS");

    /*//////////////////////////////////////////////////////////////
                                 STATE
    //////////////////////////////////////////////////////////////*/

    address internal superVault;
    address internal strategy;
    address internal manager = makeAddr("nestManager");
    address internal lp = makeAddr("nestLp");
    address internal attester;
    uint256 internal attesterKey;
    uint256 internal attestationNonce;
    bytes32[] internal leaves;

    /// @dev The Arc block the fixture is pinned at
    function _forkBlock() internal pure virtual returns (uint256);

    /// @dev Both Nest hooks registered on SuperGovernor: read from the chain, or replayed on the historical fork
    function _registerNestHooks() internal virtual;

    function setUp() public {
        vm.createSelectFork(vm.envString("ARC_RPC_URL"), _forkBlock());
        assertEq(block.chainid, 5042, "fork is Arc");

        // fork-only: USDC stand-in, and nOPAL's redemption liquidity re-seeded on it
        assertEq(INestVault(NEST_VAULT).asset(), ARC_USDC, "fixture drift: vault asset");
        vm.etch(ARC_USDC, address(new ArcUsdcStandIn()).code);
        deal(ARC_USDC, NOPAL, 10_000_000e6);

        _registerTestAttester();
        _createVaultAndRoot();
        _refreshPps();
    }

    /*//////////////////////////////////////////////////////////////
                             2. FULL FLOW
    //////////////////////////////////////////////////////////////*/

    /// @notice LP deposit -> Nest deposit -> yield published -> LP requests redeem -> Nest exit with a partial
    ///         fill, a resize of the rest, a second fill and one claim -> LP fulfilled and withdrawn.
    function test_FullFlow_LpDeposit_NestInvest_PartialFillResize_LpWithdrawsWithYield() public {
        _registerNestHooks();

        // ── 1. LP deposits USDC into the SuperVault; it lands on the Strategy
        uint256 shares = _lpDeposit(lp, LP_DEPOSIT);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), LP_DEPOSIT, "LP USDC on the strategy");
        console2.log("LP SuperVault shares:", shares);

        // ── 2. the Strategy invests everything in nOPAL through the deployed deposit hook
        uint256 quote = INestQuote(NEST_VAULT).previewDeposit(LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, quote);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);
        console2.log("nOPAL minted / quoted:", nopal, quote);
        assertEq(nopal, quote, "minted the previewDeposit quote");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "no idle USDC");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "no allowance left");

        // ── 3. a day of nOPAL yield, published by the validators
        vm.warp(block.timestamp + 1 days);
        _markNopal(YIELD_BPS);
        uint256 nav = _publishNavPps();
        console2.log("NAV after yield (USDC):", nav);
        assertGt(nav, LP_DEPOSIT, "the yield is in the NAV");

        // ── 4. the LP asks for everything; the Strategy has no USDC to pay it yet
        vm.prank(lp);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);
        uint256 owed = _theoreticalAssets(shares);
        console2.log("owed at the published PPS (USDC):", owed);
        // PPS has the share decimals (6), so it is truncated: the LP is owed at most supply / 1e6 units below NAV
        assertLe(nav - owed, _ppsRoundingBound(shares), "PPS truncation only");
        vm.prank(manager);
        vm.expectRevert(IArcStrategyRedeem.INSUFFICIENT_LIQUIDITY.selector);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));

        // ── 5. exit Nest: approve + request all nOPAL
        _approveAndRequest(nopal);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), nopal, "all pending at Nest");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "nOPAL escrowed by Nest");

        // ── 6. Nest fills 60%; the deployed update hook resizes the rest down to half of it
        uint256 fill1 = nopal * 60 / 100;
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, fill1);
        uint256 pending = INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy);
        uint256 target = pending / 2;
        _exec1(NEST_UPDATE_HOOK, _updateData(target, pending, fill1), LEAF_UPDATE, pending - target);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), target, "resized");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), fill1, "fill untouched");
        assertEq(IERC20(NOPAL).balanceOf(strategy), pending - target, "released nOPAL back");

        // the NAV is unchanged by the exit so far: every share is still counted once
        assertApproxEqAbs(_nav(), nav, 2, "NAV conserved through request, fill and resize");

        // ── 7. the released nOPAL is requested again; Nest fills everything left
        uint256 released = IERC20(NOPAL).balanceOf(strategy);
        _approveAndRequest(released);
        uint256 rest = INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy);
        assertEq(rest, target + released, "pending = resized + re-requested");
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, rest);
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), nopal, "every nOPAL share filled");

        // ── 8. one claim for all of it, floored at maxWithdraw
        uint256 claimQuote = INestVault(NEST_VAULT).maxWithdraw(strategy);
        _exec1(REDEEM_HOOK, _redeemData(nopal), LEAF_REDEEM, claimQuote);
        uint256 usdc = IERC20(ARC_USDC).balanceOf(strategy);
        console2.log("USDC claimed / maxWithdraw quote:", usdc, claimQuote);
        assertEq(usdc, claimQuote, "claim paid the quote");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), 0, "Nest position closed");
        assertApproxEqAbs(usdc, nav, 2, "the claim realised the published NAV");

        // ── 9. the LP is fulfilled at the published PPS and withdraws
        vm.prank(manager);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);
        console2.log("LP deposited / withdrew (USDC):", LP_DEPOSIT, owed);
        assertEq(IERC20(ARC_USDC).balanceOf(lp), owed, "LP paid");
        assertGt(owed, LP_DEPOSIT, "with the nOPAL yield");
        assertEq(IERC20(superVault).totalSupply(), 0, "every share burned");
        // what stays is the PPS truncation, owned by no share
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), usdc - owed, "the strategy keeps only the truncation");
        assertLe(usdc - owed, _ppsRoundingBound(shares), "bounded by supply / PPS precision");
    }

    /// @notice The deposit hook chained after a claim: proceeds from an exit go straight back into nOPAL in one
    ///         call, sized by the claim (usePrevHookAmount), with a second LP joining at the published PPS.
    function test_FullFlow_TwoLps_ClaimChainedIntoRedeposit() public {
        _registerNestHooks();

        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);

        _markNopal(YIELD_BPS);
        _publishNavPps();

        // a second LP joins at the published PPS
        address lp2 = makeAddr("nestLp2");
        uint256 lp2Shares = _lpDeposit(lp2, LP_DEPOSIT / 2);
        assertApproxEqAbs(IERC4626(superVault).convertToAssets(lp2Shares), LP_DEPOSIT / 2, 1, "priced at PPS");

        // half of the nOPAL is exited and filled; the claim is chained into a fresh Nest deposit with lp2's USDC
        uint256 half = nopal / 2;
        _approveAndRequest(half);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, half);
        uint256 claimQuote = INestVault(NEST_VAULT).maxWithdraw(strategy);
        uint256 idleBefore = IERC20(ARC_USDC).balanceOf(strategy);
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        uint256 previewedMint = INestQuote(NEST_VAULT).previewDeposit(claimQuote);
        assertEq(nopalBefore, nopal - half, "the unexited nOPAL is held");
        {
            address[] memory hooks = new address[](2);
            hooks[0] = REDEEM_HOOK;
            hooks[1] = NEST_DEPOSIT_HOOK;
            bytes[] memory datas = new bytes[](2);
            datas[0] = _redeemData(half);
            datas[1] = _depositDataChained(_signedAttestation());
            uint256[] memory idx = new uint256[](2);
            idx[0] = LEAF_REDEEM;
            idx[1] = LEAF_DEPOSIT;
            uint256[] memory floors = new uint256[](2);
            floors[0] = claimQuote;
            floors[1] = previewedMint;
            vm.prank(manager);
            IArcSuperVaultStrategy(strategy).executeHooks(_args(hooks, datas, idx, floors));
        }
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), idleBefore, "exactly the claim was redeposited");
        assertEq(IERC20(NOPAL).balanceOf(strategy) - nopalBefore, previewedMint, "minted exactly the previewed nOPAL");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), 0, "nothing left claimable");

        // NAV still covers both LPs at the published PPS
        uint256 supply = IERC20(superVault).totalSupply();
        uint256 owed = _theoreticalAssets(supply);
        uint256 navNow = _nav();
        console2.log("NAV / supply x PPS (USDC):", navNow, owed);
        assertLe(owed, navNow + 3, "NAV covers both LPs at the published PPS");
        assertLe(navNow, owed + _ppsRoundingBound(supply) + 3, "above it only by the PPS truncation");
    }

    /*//////////////////////////////////////////////////////////////
                    3. NOPAL YIELD SOURCE: ERC7540 ORACLE
    //////////////////////////////////////////////////////////////*/

    /// @notice nOPAL as a SuperVault yield source: the Nest vault is registered with the deployed
    ///         ERC7540YieldSourceOracle, and the PPS is published from what the oracle reports (idle USDC + the
    ///         oracle's TVL for every listed yield source, as the pricing service reads it). At every step of the
    ///         exit the oracle's value matches the strategy's balance sheet, each nOPAL share counted once:
    ///         held, pending at Nest, or claimable.
    function test_YieldSource_Erc7540Oracle_ValuesTheStrategyAtEveryStep() public {
        _registerNestHooks();
        _addNestYieldSource();

        // ── LP deposit: everything idle, the oracle reports nothing
        uint256 shares = _lpDeposit(lp, LP_DEPOSIT);
        _checkpoint("LP deposit (idle USDC)", 0, 0, 0);

        // ── Nest deposit: all held
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);
        _checkpoint("Nest deposit", nopal, 0, 0);

        // ── a day of yield; the PPS is published from the oracle's value
        vm.warp(block.timestamp + 1 days);
        _markNopal(YIELD_BPS);
        _checkpoint("+0.5% mark", nopal, 0, 0);
        uint256 nav = _publishOraclePps();
        assertGt(nav, LP_DEPOSIT, "the oracle sees the yield");

        // ── LP asks for everything; the strategy requests all nOPAL: all pending, still valued
        vm.prank(lp);
        ISuperVaultRequest(superVault).requestRedeem(shares, lp, lp);
        uint256 owed = _theoreticalAssets(shares);
        _approveAndRequest(nopal);
        _checkpoint("request (all pending at Nest)", 0, nopal, 0);
        assertApproxEqAbs(_oracleNav(), nav, 2, "request does not move the NAV");

        // ── 60% fill: pending + claimable
        uint256 fill1 = nopal * 60 / 100;
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, fill1);
        _checkpoint("60% fill", 0, nopal - fill1, fill1);
        assertApproxEqAbs(_oracleNav(), nav, 2, "fill does not move the NAV");

        // ── resize the rest to half: held + pending + claimable
        uint256 pending = nopal - fill1;
        uint256 target = pending / 2;
        _exec1(NEST_UPDATE_HOOK, _updateData(target, pending, fill1), LEAF_UPDATE, pending - target);
        _checkpoint("resize (half released)", pending - target, target, fill1);
        assertApproxEqAbs(_oracleNav(), nav, 2, "resize does not move the NAV");

        // ── re-request and fill everything: all claimable
        _approveAndRequest(pending - target);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, pending);
        _checkpoint("full fill (all claimable)", 0, 0, nopal);
        assertApproxEqAbs(_oracleNav(), nav, 2, "full fill does not move the NAV");

        // ── claim: the value moves from the oracle to idle USDC
        _exec1(REDEEM_HOOK, _redeemData(nopal), LEAF_REDEEM, INestVault(NEST_VAULT).maxWithdraw(strategy));
        _checkpoint("claim (all idle USDC)", 0, 0, 0);
        assertEq(_oracleTvl(), 0, "nothing left at Nest");
        assertApproxEqAbs(_oracleNav(), nav, 2, "the claim realised the oracle's NAV");

        // ── the LP is paid at the oracle-published PPS
        vm.prank(manager);
        IArcStrategyRedeem(strategy).fulfillRedeemRequests(_one(lp), _one(owed));
        vm.prank(lp);
        IERC4626(superVault).withdraw(owed, lp, lp);
        assertEq(IERC20(ARC_USDC).balanceOf(lp), owed, "LP paid at the oracle's PPS");
        assertGt(owed, LP_DEPOSIT, "with the yield");
        assertLe(IERC20(ARC_USDC).balanceOf(strategy), _ppsRoundingBound(shares), "only the PPS truncation left");
    }

    /// @notice Why nOPAL needs the 7540 oracle and not the 4626 one: once the strategy has requested a redeem,
    ///         its nOPAL sits with Nest. The 4626 oracle only reads the strategy's own balance, so it reports zero
    ///         for a position the 7540 oracle still values in full.
    function test_YieldSource_Erc4626OracleMissesTheRequestedNopal() public {
        _registerNestHooks();
        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);
        uint256 value = INestVault(NEST_VAULT).convertToAssets(nopal);
        assertGt(value, 0, "a position to value");

        // held: both oracles see it
        assertApproxEqAbs(
            IYieldSourceOracleView(ERC4626_ORACLE).getTVLByOwnerOfShares(NEST_VAULT, strategy), value, 1, "4626: held"
        );
        assertApproxEqAbs(
            IYieldSourceOracleView(ERC7540_ORACLE).getTVLByOwnerOfShares(NEST_VAULT, strategy), value, 1, "7540: held"
        );

        _approveAndRequest(nopal);

        // requested: the 4626 oracle answers (no revert) with zero, the 7540 oracle with the full value
        uint256 v4626 = IYieldSourceOracleView(ERC4626_ORACLE).getTVLByOwnerOfShares(NEST_VAULT, strategy);
        uint256 v7540 = IYieldSourceOracleView(ERC7540_ORACLE).getTVLByOwnerOfShares(NEST_VAULT, strategy);
        console2.log("4626 oracle / 7540 oracle after the request:", v4626, v7540);
        assertEq(v4626, 0, "4626: the requested nOPAL is invisible");
        assertApproxEqAbs(v7540, value, 1, "7540: pending valued in full");
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev The primary manager lists the Nest vault (not the nOPAL token) with the deployed 7540 oracle
    function _addNestYieldSource() internal {
        vm.prank(manager);
        IArcStrategyYieldSources(strategy).manageYieldSource(NEST_VAULT, ERC7540_ORACLE, 0);
        IArcStrategyYieldSources.YieldSourceInfo[] memory list =
            IArcStrategyYieldSources(strategy).getYieldSourcesList();
        assertEq(list.length, 1, "one yield source");
        assertEq(list[0].sourceAddress, NEST_VAULT, "the Nest vault");
        assertEq(list[0].oracle, ERC7540_ORACLE, "with the 7540 oracle");
    }

    /// @dev Sum of every listed yield source's oracle TVL for the strategy
    function _oracleTvl() internal view returns (uint256 tvl) {
        IArcStrategyYieldSources.YieldSourceInfo[] memory list =
            IArcStrategyYieldSources(strategy).getYieldSourcesList();
        for (uint256 i; i < list.length; ++i) {
            tvl += IYieldSourceOracleView(list[i].oracle).getTVLByOwnerOfShares(list[i].sourceAddress, strategy);
        }
    }

    /// @dev Strategy NAV as pricing builds it: idle asset + the yield sources' oracle TVL
    function _oracleNav() internal view returns (uint256) {
        return IERC20(ARC_USDC).balanceOf(strategy) + _oracleTvl();
    }

    function _publishOraclePps() internal returns (uint256 nav) {
        nav = _oracleNav();
        uint256 precision = 10 ** IERC20Metadata(superVault).decimals();
        _forwardPps(nav.mulDiv(precision, IERC20(superVault).totalSupply()));
    }

    /// @dev The oracle's breakdown is in the expected bucket (held and pending nOPAL at Nest's rate, claimable at
    ///      the payout locked by the fill), and its total matches the balance sheet built from Nest's own reads
    function _checkpoint(
        string memory tag,
        uint256 heldShares,
        uint256 pendingShares,
        uint256 claimableShares
    )
        internal
        view
    {
        (uint256 held, uint256 pend, uint256 claim, uint256 pendDep, uint256 claimDep) =
            IYieldSourceOracleView(ERC7540_ORACLE).getAsyncStateBreakdown(NEST_VAULT, strategy);
        console2.log(tag);
        console2.log("  oracle held / pending / claimable (USDC):", held, pend, claim);
        console2.log("  oracle NAV / balance-sheet NAV:", _oracleNav(), _nav());
        assertEq(pendDep + claimDep, 0, string.concat(tag, ": Nest deposits are sync"));
        assertApproxEqAbs(held, INestVault(NEST_VAULT).convertToAssets(heldShares), 1, string.concat(tag, ": held"));
        assertApproxEqAbs(
            pend, INestVault(NEST_VAULT).convertToAssets(pendingShares), 1, string.concat(tag, ": pending")
        );
        // a fill locks its payout: claimable shares are valued at what Nest will pay (`maxWithdraw`), which is
        // what the 7540 oracle reads, and not at the current rate
        assertEq(
            INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy),
            claimableShares,
            string.concat(tag, ": claimable shares")
        );
        assertEq(claim, INestVault(NEST_VAULT).maxWithdraw(strategy), string.concat(tag, ": claimable == maxWithdraw"));
        assertEq(
            held + pend + claim,
            IYieldSourceOracleView(ERC7540_ORACLE).getTVLByOwnerOfShares(NEST_VAULT, strategy),
            string.concat(tag, ": TVL == breakdown")
        );
        assertApproxEqAbs(_oracleNav(), _nav(), 2, string.concat(tag, ": oracle NAV == balance sheet"));
    }

    /*//////////////////////////////////////////////////////////////
                  4. THE REAL SETUP: WHICH SOURCE, WHICH ORACLE
    //////////////////////////////////////////////////////////////*/

    /// @notice The production listing, as the manager would send it: `manageYieldSource(NestVault, 7540 oracle,
    ///         Add)` from the primary manager. The listing is refused from anyone else, refused twice, and once in
    ///         place the oracle prices the vault, values a live position and matches the balance sheet.
    function test_RealSetup_ListNestVaultWith7540Oracle() public {
        IArcStrategyYieldSources sv = IArcStrategyYieldSources(strategy);
        assertEq(sv.getYieldSourcesCount(), 0, "fresh strategy lists nothing");

        // only the primary manager can list
        vm.prank(makeAddr("stranger"));
        vm.expectRevert();
        sv.manageYieldSource(NEST_VAULT, ERC7540_ORACLE, 0);

        _addNestYieldSource();

        // listing the same source twice is refused
        vm.prank(manager);
        vm.expectRevert(bytes4(keccak256("YIELD_SOURCE_ALREADY_EXISTS()")));
        sv.manageYieldSource(NEST_VAULT, ERC7540_ORACLE, 0);

        // the oracle prices the vault: 1 nOPAL in USDC, Nest's own rate
        uint256 pps = IYieldSourceOracleView(ERC7540_ORACLE).getPricePerShare(NEST_VAULT);
        console2.log("7540 oracle PPS of the Nest vault (USDC per nOPAL, 6 dp):", pps);
        assertEq(pps, INestVault(NEST_VAULT).convertToAssets(1e6), "PPS == Nest convertToAssets");

        // a live position, valued through the listing
        _registerNestHooks();
        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);
        _checkpoint("listed vault, nOPAL held", nopal, 0, 0);
        _approveAndRequest(nopal);
        _checkpoint("listed vault, nOPAL pending", 0, nopal, 0);
        assertApproxEqAbs(_oracleNav(), LP_DEPOSIT, 2, "the LP's deposit, valued through the listing");
    }

    /// @notice Listing the nOPAL TOKEN instead of the vault: the strategy accepts it (it does not check), but
    ///         the oracle cannot price it. While nOPAL is held the TVL read reverts (no PPS can be published); once
    ///         it is requested the read succeeds and reports ZERO, so a PPS published then would wipe the
    ///         position. The fix is Remove + Add with the vault.
    function test_RealSetup_NopalTokenAsSource_IsWrong_FixedByListingTheVault() public {
        _registerNestHooks();
        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);

        // the mistake: the share token listed as the yield source
        vm.prank(manager);
        IArcStrategyYieldSources(strategy).manageYieldSource(NOPAL, ERC7540_ORACLE, 0);

        // the token is not a vault: no price
        vm.expectRevert();
        IYieldSourceOracleView(ERC7540_ORACLE).getPricePerShare(NOPAL);

        // and the position is not valued correctly: while held, then after the request
        (bool okHeld, uint256 tvlHeld) = _tryTvl(NOPAL);
        console2.log("token as source, nOPAL held: ok / TVL:", okHeld ? 1 : 0, tvlHeld);
        _approveAndRequest(nopal);
        (bool okPending, uint256 tvlPending) = _tryTvl(NOPAL);
        console2.log("token as source, nOPAL pending: ok / TVL:", okPending ? 1 : 0, tvlPending);
        uint256 actual = INestVault(NEST_VAULT).convertToAssets(nopal);
        assertFalse(okHeld, "held: the TVL read reverts (the token has no convertToAssets), pricing fails closed");
        assertTrue(okPending, "pending: the read succeeds...");
        assertEq(tvlPending, 0, "...and reports zero for the requested nOPAL");
        assertGt(actual, 0, "while the strategy holds that much at Nest");

        // the fix: remove the token, list the vault
        vm.startPrank(manager);
        IArcStrategyYieldSources(strategy).manageYieldSource(NOPAL, address(0), 2);
        IArcStrategyYieldSources(strategy).manageYieldSource(NEST_VAULT, ERC7540_ORACLE, 0);
        vm.stopPrank();
        IArcStrategyYieldSources.YieldSourceInfo[] memory list =
            IArcStrategyYieldSources(strategy).getYieldSourcesList();
        assertEq(list.length, 1, "only the vault listed");
        assertEq(list[0].sourceAddress, NEST_VAULT, "the vault");
        _checkpoint("after the fix, nOPAL pending", 0, nopal, 0);
    }

    /// @notice The vault listed with the 4626 oracle by mistake: fine while nOPAL is held, but the first redeem
    ///         request makes the position vanish from the NAV (a PPS published then would crash the vault).
    ///         `UpdateOracle` switches to the 7540 oracle in place.
    function test_RealSetup_WrongOracle_FixedWithUpdateOracle() public {
        _registerNestHooks();
        vm.prank(manager);
        IArcStrategyYieldSources(strategy).manageYieldSource(NEST_VAULT, ERC4626_ORACLE, 0);

        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);
        uint256 navHeld = _nav();
        console2.log("4626 oracle, nOPAL held: oracle NAV / balance sheet:", _oracleNav(), navHeld);
        assertApproxEqAbs(navHeld, LP_DEPOSIT, 2, "held: the balance sheet is the LP's deposit");
        assertApproxEqAbs(_oracleNav(), navHeld, 1, "held: the 4626 oracle values the position");

        _approveAndRequest(nopal);
        uint256 wrongNav = _oracleNav();
        console2.log("4626 oracle, nOPAL pending: oracle NAV / balance sheet:", wrongNav, _nav());
        assertEq(wrongNav, 0, "the requested position is gone from the NAV");
        assertApproxEqAbs(_nav(), navHeld, 1, "while nothing was lost");

        // the fix, in place
        vm.prank(manager);
        IArcStrategyYieldSources(strategy).manageYieldSource(NEST_VAULT, ERC7540_ORACLE, 1);
        IArcStrategyYieldSources.YieldSourceInfo[] memory list =
            IArcStrategyYieldSources(strategy).getYieldSourcesList();
        assertEq(list.length, 1, "still one source");
        assertEq(list[0].oracle, ERC7540_ORACLE, "now the 7540 oracle");
        _checkpoint("after UpdateOracle, nOPAL pending", 0, nopal, 0);
    }

    function _tryTvl(address source) internal view returns (bool ok, uint256 tvl) {
        try IYieldSourceOracleView(ERC7540_ORACLE).getTVLByOwnerOfShares(source, strategy) returns (uint256 v) {
            return (true, v);
        } catch {
            return (false, 0);
        }
    }

    /*//////////////////////////////////////////////////////////////
                             SHARED HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev On-chain runtime == locked `deployedBytecode`, the immutable words masked; each holds `subType`
    function _assertLockedCode(address hook, string memory name, bytes32 subType) internal view {
        _assertLockedCode(hook, "locked-bytecode", name, subType);
    }

    function _assertLockedCode(address hook, string memory dir, string memory name, bytes32 subType) internal view {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/script/", dir, "/", name, ".json"));
        bytes memory locked = vm.parseJsonBytes(json, ".deployedBytecode.object");
        bytes memory live = hook.code;
        assertEq(live.length, locked.length, string.concat(name, ": code size"));

        string[] memory ids = vm.parseJsonKeys(json, ".deployedBytecode.immutableReferences");
        assertEq(ids.length, 1, string.concat(name, ": one immutable (SUB_TYPE)"));
        string memory refs = string.concat(".deployedBytecode.immutableReferences.", ids[0]);
        uint256 n;
        while (vm.keyExistsJson(json, string.concat(refs, "[", vm.toString(n), "]"))) {
            ++n;
        }
        assertEq(n, 2, string.concat(name, ": SUB_TYPE read in two places"));
        for (uint256 i; i < n; ++i) {
            bytes32 word;
            uint256 at = vm.parseJsonUint(json, string.concat(refs, "[", vm.toString(i), "].start"));
            assertEq(vm.parseJsonUint(json, string.concat(refs, "[", vm.toString(i), "].length")), 32, "word");
            assembly {
                word := mload(add(add(live, 32), at))
                mstore(add(add(live, 32), at), 0)
            }
            assertEq(word, subType, string.concat(name, ": immutable is the subtype"));
        }
        assertEq(keccak256(live), keccak256(locked), string.concat(name, ": code == locked bytecode"));
        assertEq(IBaseHookView(hook).subtype(), subType, string.concat(name, ": subtype()"));
    }

    function _lpDeposit(address who, uint256 amount) internal returns (uint256 shares) {
        deal(ARC_USDC, who, amount);
        vm.startPrank(who);
        IERC20(ARC_USDC).approve(superVault, amount);
        shares = IERC4626(superVault).deposit(amount, who);
        vm.stopPrank();
    }

    function _approveAndRequest(uint256 shares) internal {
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
        floors[1] = shares; // out = nOPAL handed to Nest
        vm.prank(manager);
        IArcSuperVaultStrategy(strategy).executeHooks(_args(hooks, datas, idx, floors));
    }

    /// @dev FORK STAND-IN for nOPAL yield: Nest's accountant at `bps` of the current rate
    function _markNopal(uint256 bps) internal {
        uint256 rate = INestVault(NEST_VAULT).convertToAssets(1e6);
        vm.mockCall(
            NEST_ACCOUNTANT,
            abi.encodeWithSignature("getRateInQuoteSafe(address)", ARC_USDC),
            abi.encode(rate * bps / 10_000)
        );
        assertEq(INestVault(NEST_VAULT).convertToAssets(1e6), rate * bps / 10_000, "mark applied");
    }

    /// @dev Strategy NAV in USDC: idle + nOPAL held and pending at Nest's rate + claimable assets
    function _nav() internal view returns (uint256) {
        uint256 nopalShares =
            IERC20(NOPAL).balanceOf(strategy) + INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy);
        return IERC20(ARC_USDC).balanceOf(strategy) + INestVault(NEST_VAULT).convertToAssets(nopalShares)
            + INestVault(NEST_VAULT).maxWithdraw(strategy);
    }

    /// @dev The validators' update: PPS = NAV / supply
    function _publishNavPps() internal returns (uint256 nav) {
        nav = _nav();
        uint256 precision = 10 ** IERC20Metadata(superVault).decimals();
        _forwardPps(nav.mulDiv(precision, IERC20(superVault).totalSupply()));
    }

    /// @dev Most a stored PPS can lose to truncation over `shares`: one PPS unit per share precision
    function _ppsRoundingBound(uint256 shares) internal view returns (uint256) {
        return shares.mulDiv(1, 10 ** IERC20Metadata(superVault).decimals(), Math.Rounding.Ceil);
    }

    function _theoreticalAssets(uint256 shares) internal view returns (uint256) {
        uint256 precision = 10 ** IERC20Metadata(superVault).decimals();
        return shares.mulDiv(IArcStrategyRedeem(strategy).getStoredPPS(), precision);
    }

    /// @dev Replays the validator network's PPS update from the live PPS oracle address
    function _forwardPps(uint256 pps) internal {
        IArcAggregatorPps agg = IArcAggregatorPps(SV_AGGREGATOR);
        if (agg.getLastUpdateTimestamp(strategy) >= block.timestamp) vm.warp(block.timestamp + 1);
        address ppsOracle = IArcGovernorPpsOracle(SV_GOVERNOR).getActivePPSOracle();
        uint256[] memory t = new uint256[](1);
        t[0] = block.timestamp;
        vm.prank(ppsOracle);
        agg.forwardPPS(
            IArcAggregatorPps.ForwardPPSArgs({
                strategies: _one(strategy), ppss: _one(pps), timestamps: t, updateAuthority: ppsOracle
            })
        );
        assertEq(agg.getPPS(strategy), pps, "PPS stored");
        assertFalse(agg.isPPSStale(strategy), "PPS fresh");
    }

    function _refreshPps() internal {
        _forwardPps(IArcAggregatorPps(SV_AGGREGATOR).getPPS(strategy));
    }

    function _registerTestAttester() internal {
        (attester, attesterKey) = makeAddrAndKey("forkOnlyNestAttester");
        IPredicateRegistryLike registry = IPredicateRegistryLike(PREDICATE_REGISTRY);
        vm.prank(registry.owner());
        registry.registerAttester(attester);
        assertTrue(registry.isAttesterRegistered(attester), "test attester registered");
    }

    /// @dev A USDC SuperVault through the live aggregator; the Nest leaves through propose / timelock / execute
    function _createVaultAndRoot() internal {
        (superVault, strategy,) = IArcSuperVaultAggregator(SV_AGGREGATOR)
            .createVault(
                IArcSuperVaultAggregator.VaultCreationParams({
                    asset: ARC_USDC,
                    name: "Nest Deployed Hooks Fork",
                    symbol: "svNEST",
                    mainManager: manager,
                    secondaryManagers: new address[](0),
                    minUpdateInterval: 0,
                    maxStaleness: IArcGovernorRegistry(SV_GOVERNOR).getMinStaleness() * 1000,
                    feeConfig: IArcSuperVaultAggregator.FeeConfig({
                            performanceFeeBps: 0, managementFeeBps: 0, recipient: makeAddr("nestFees")
                        })
                })
            );

        leaves.push(_leaf(NEST_DEPOSIT_HOOK, abi.encodePacked(NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, address(0))));
        leaves.push(_leaf(APPROVE_ERC20_HOOK, abi.encodePacked(NOPAL, NEST_VAULT)));
        leaves.push(_leaf(REQUEST_REDEEM_HOOK, abi.encodePacked(NEST_VAULT)));
        leaves.push(_leaf(NEST_UPDATE_HOOK, abi.encodePacked(NEST_VAULT)));
        leaves.push(_leaf(REDEEM_HOOK, abi.encodePacked(NEST_VAULT)));
        // the same approve leaf for the manifest's ApproveERC20Hook: committed, and still refused (not registered)
        leaves.push(_leaf(MANIFEST_APPROVE_ERC20_HOOK, abi.encodePacked(NOPAL, NEST_VAULT)));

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
        return _attestation(strategy, block.timestamp + 1 hours, attesterKey, attester);
    }

    /// @dev An attestation with every field chosen: the caller it is issued to, its expiry, the key that signs it
    ///      and the attester it names. Each call uses a new uuid
    function _attestation(
        address issuedTo,
        uint256 expiration,
        uint256 signerKey,
        address namedAttester
    )
        internal
        returns (bytes memory)
    {
        string memory uuid = string.concat("nest-deployed-", vm.toString(++attestationNonce));
        IPredicateRegistryLike registry = IPredicateRegistryLike(PREDICATE_REGISTRY);
        bytes32 digest = registry.hashStatementWithExpiry(
            IPredicateRegistryLike.Statement({
                uuid: uuid,
                msgSender: issuedTo,
                target: PREDICATE_GATE,
                msgValue: 0,
                encodedSigAndArgs: hex"d0e30db0",
                policy: registry.getPolicyID(PREDICATE_GATE),
                expiration: expiration
            })
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, digest);
        return abi.encode(
            Attestation({
                uuid: uuid, expiration: expiration, attester: namedAttester, signature: abi.encodePacked(r, s, v)
            })
        );
    }

    /// @dev The deposit hook's leg with `blob` is refused by the Strategy and nothing moves. Returns the reason
    ///      Nest's proxy gives for the same call made directly by the Strategy
    function _expectDepositRefused(bytes memory blob) internal returns (string memory reason) {
        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(strategy);
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        IArcSuperVaultStrategy.ExecuteArgs memory a =
            _args1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, blob), LEAF_DEPOSIT, 1);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.OPERATION_FAILED.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), usdcBefore, "refused: USDC untouched");
        assertEq(IERC20(NOPAL).balanceOf(strategy), nopalBefore, "refused: no nOPAL");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "refused: no allowance left");

        uint256 snap = vm.snapshotState();
        vm.startPrank(strategy);
        IERC20(ARC_USDC).approve(NEST_COMPLIANCE_PROXY, LP_DEPOSIT);
        (bool ok, bytes memory ret) = NEST_COMPLIANCE_PROXY.call(
            abi.encodeCall(INestComplianceProxy.deposit, (ARC_USDC, LP_DEPOSIT, strategy, NEST_VAULT, blob))
        );
        vm.stopPrank();
        assertFalse(ok, "the proxy refuses the same call");
        vm.revertToState(snap);
        if (ret.length >= 68 && bytes4(ret) == 0x08c379a0) {
            assembly {
                ret := add(ret, 4)
            }
            reason = abi.decode(ret, (string));
        } else {
            reason = vm.toString(ret);
        }
        console2.log("  proxy refusal:", reason);
    }

    /// @dev The same deposit with a good attestation executes: what was refused was the attestation
    function _depositControl() internal {
        uint256 quote = INestQuote(NEST_VAULT).previewDeposit(LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, quote);
        assertEq(IERC20(NOPAL).balanceOf(strategy), quote, "control: a valid attestation deposits");
    }

    /// @dev `name`'s address in manifests/hooks.json and in the aggregate latest.json of `env` (prod | staging)
    function _assertPublished(string memory env, string memory name, address expected) internal view {
        string memory root = vm.projectRoot();
        string memory manifest = vm.readFile(string.concat(root, "/manifests/hooks.json"));
        assertEq(
            vm.parseJsonAddress(manifest, string.concat(".hooks.", name, ".addresses.", env, "['5042']")),
            expected,
            string.concat(name, ": manifests/hooks.json ", env)
        );
        string memory latest = vm.readFile(string.concat(root, "/script/output/", env, "/latest.json"));
        assertEq(
            vm.parseJsonAddress(latest, string.concat(".networks.Arc.contracts.", name)),
            expected,
            string.concat(name, ": ", env, "/latest.json")
        );
        string memory chain = vm.readFile(string.concat(root, "/script/output/", env, "/5042/Arc-latest.json"));
        assertEq(
            vm.parseJsonAddress(chain, string.concat(".", name)), expected, string.concat(name, ": Arc-latest.json")
        );
    }

    function _depositData(uint256 amount, bytes memory blob) internal pure returns (bytes memory) {
        return abi.encodePacked(
            UNUSED_ORACLE_ID, NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, address(0), amount, false, blob.length, blob
        );
    }

    /// @dev Amount taken from the previous hook's out amount (usePrevHookAmount)
    function _depositDataChained(bytes memory blob) internal pure returns (bytes memory) {
        return abi.encodePacked(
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

    function _one(address a) internal pure returns (address[] memory arr) {
        arr = new address[](1);
        arr[0] = a;
    }

    function _one(uint256 x) internal pure returns (uint256[] memory arr) {
        arr = new uint256[](1);
        arr[0] = x;
    }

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
        return _args(hooks, datas, _one(leafIndex), _one(minOut));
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

    /// @dev Sorted-pair tree (OpenZeppelin `MerkleProof`); an odd node is carried up unhashed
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

/// @title NestArcDeployedHooksSuperVaultFork
/// @author Superform Labs
/// @notice POST-REGISTRATION fixture: every flow of the base runs against the Nest hooks as registered on Arc's
///         prod SuperGovernor. No `registerHook` is replayed and SuperGovernor is never impersonated.
contract NestArcDeployedHooksSuperVaultFork is NestArcDeployedHooksSuperVaultForkBase {
    /// @dev After both prod `registerHook` txs (36,833,064 and 36,833,078) and the staging deploy (36,813,424)
    function _forkBlock() internal pure override returns (uint256) {
        return 36_840_000;
    }

    /// @dev Nothing to do but check: the registration is on chain
    function _registerNestHooks() internal view override {
        IArcGovernorRegistry gov = IArcGovernorRegistry(SV_GOVERNOR);
        assertTrue(gov.isHookRegistered(NEST_DEPOSIT_HOOK), "deposit hook registered on prod");
        assertTrue(gov.isHookRegistered(NEST_UPDATE_HOOK), "update hook registered on prod");
    }

    /// @notice The code at both prod addresses is the locked build (identical except the two immutable words,
    ///         which hold the hook's subtype), the addresses are the ones in the deployment output, and both
    ///         hooks are registered.
    function test_Deployed_CodeMatchesLockedBytecode_Registered() public view {
        _assertPublished("prod", "ApproveAndDepositNestVaultHook", NEST_DEPOSIT_HOOK);
        _assertPublished("prod", "UpdateRedeemNestVaultHook", NEST_UPDATE_HOOK);

        _assertLockedCode(NEST_DEPOSIT_HOOK, "ApproveAndDepositNestVaultHook", HookSubTypes.ERC7540);
        _assertLockedCode(NEST_UPDATE_HOOK, "UpdateRedeemNestVaultHook", HookSubTypes.CANCEL_REDEEM_REQUEST);
        assertEq(uint8(IBaseHookView(NEST_DEPOSIT_HOOK).hookType()), uint8(ISuperHook.HookType.INFLOW), "INFLOW");
        assertEq(
            uint8(IBaseHookView(NEST_UPDATE_HOOK).hookType()), uint8(ISuperHook.HookType.NONACCOUNTING), "NONACCOUNTING"
        );

        _registerNestHooks();
        IArcGovernorRegistry gov = IArcGovernorRegistry(SV_GOVERNOR);
        assertTrue(gov.isHookRegistered(APPROVE_ERC20_HOOK), "ApproveERC20Hook 0x1851 registered");
        assertTrue(gov.isHookRegistered(REQUEST_REDEEM_HOOK), "RequestRedeem7540VaultHook registered");
        assertTrue(gov.isHookRegistered(REDEEM_HOOK), "Redeem7540VaultHook registered");
    }

    /// @notice The staging deployment (block 36,813,424): the same two addresses in manifests/hooks.json, the
    ///         staging latest.json and the staging Arc-latest.json, holding the dev locked build.
    function test_Staging_CodeMatchesLockedBytecodeDev_AddressesMatchTheManifest() public view {
        _assertPublished("staging", "ApproveAndDepositNestVaultHook", STAGING_NEST_DEPOSIT_HOOK);
        _assertPublished("staging", "UpdateRedeemNestVaultHook", STAGING_NEST_UPDATE_HOOK);
        _assertLockedCode(
            STAGING_NEST_DEPOSIT_HOOK, "locked-bytecode-dev", "ApproveAndDepositNestVaultHook", HookSubTypes.ERC7540
        );
        _assertLockedCode(
            STAGING_NEST_UPDATE_HOOK,
            "locked-bytecode-dev",
            "UpdateRedeemNestVaultHook",
            HookSubTypes.CANCEL_REDEEM_REQUEST
        );
    }

    /*//////////////////////////////////////////////////////////////
                    COMPLIANCE: WHAT THE DEPLOYED HOOK REFUSES
    //////////////////////////////////////////////////////////////*/

    /// @notice An attestation signed by a key the registry does not know, or naming the registered attester while
    ///         signed by another key, is refused. The same deposit with a good attestation executes.
    function test_Compliance_InvalidAttestation_Refused() public {
        _lpDeposit(lp, LP_DEPOSIT);
        (address stranger, uint256 strangerKey) = makeAddrAndKey("notAnAttester");

        string memory reason =
            _expectDepositRefused(_attestation(strategy, block.timestamp + 1 hours, strangerKey, stranger));
        assertEq(
            reason, "Predicate.validateAttestation: Attester is not a registered attester", "unregistered attester"
        );

        reason = _expectDepositRefused(_attestation(strategy, block.timestamp + 1 hours, strangerKey, attester));
        assertEq(reason, "Predicate.validateAttestation: Invalid signature", "forged signature");

        _depositControl();
    }

    /// @notice An attestation past its expiry is refused, whether it was issued expired or expired while waiting.
    function test_Compliance_ExpiredAttestation_Refused() public {
        _lpDeposit(lp, LP_DEPOSIT);

        string memory reason = _expectDepositRefused(_attestation(strategy, block.timestamp - 1, attesterKey, attester));
        assertEq(reason, "Predicate.validateAttestation: attestation expired", "issued expired");

        bytes memory blob = _signedAttestation(); // valid for one hour
        vm.warp(block.timestamp + 1 hours + 1);
        reason = _expectDepositRefused(blob);
        assertEq(reason, "Predicate.validateAttestation: attestation expired", "expired while waiting");

        _depositControl();
    }

    /// @notice An attestation is single use: the deposit that consumed it cannot be repeated with it.
    function test_Compliance_ReplayedAttestation_Refused() public {
        _lpDeposit(lp, 2 * LP_DEPOSIT);
        bytes memory blob = _signedAttestation();
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, blob), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);
        assertGt(nopal, 0, "first use deposits");

        string memory reason = _expectDepositRefused(blob);
        assertEq(reason, "Predicate.validateAttestation: statement UUID already used", "replay");

        // control: a fresh attestation deposits the second half
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        assertGt(IERC20(NOPAL).balanceOf(strategy), nopal, "control: a fresh attestation deposits");
    }

    /// @notice An attestation issued to another caller is refused for the Strategy.
    function test_Compliance_AttestationForAnotherCaller_Refused() public {
        _lpDeposit(lp, LP_DEPOSIT);
        string memory reason = _expectDepositRefused(
            _attestation(makeAddr("someOtherCaller"), block.timestamp + 1 hours, attesterKey, attester)
        );
        assertEq(reason, "Predicate.validateAttestation: Invalid signature", "caller binding");
        _depositControl();
    }

    /// @notice Nest pauses its compliance proxy: deposits are refused even with a valid attestation, the exit
    ///         (request, fill, claim) is unaffected, and the refused attestation is still usable after the unpause.
    function test_Compliance_ProxyPaused_DepositsRefused_ExitUnaffected() public {
        _lpDeposit(lp, 2 * LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);

        INestComplianceProxyPause proxy = INestComplianceProxyPause(NEST_COMPLIANCE_PROXY);
        assertFalse(proxy.paused(), "fixture drift: proxy paused");
        vm.prank(proxy.owner());
        proxy.pause();
        assertTrue(proxy.paused(), "paused by Nest");

        bytes memory blob = _signedAttestation();
        string memory reason = _expectDepositRefused(blob);
        assertEq(reason, vm.toString(abi.encodeWithSignature("EnforcedPause()")), "refused by the pause");

        // the exit does not go through the proxy
        _approveAndRequest(nopal);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, nopal);
        uint256 quote = INestVault(NEST_VAULT).maxWithdraw(strategy);
        _exec1(REDEEM_HOOK, _redeemData(nopal), LEAF_REDEEM, quote);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), LP_DEPOSIT + quote, "exit paid while the proxy is paused");

        vm.prank(proxy.owner());
        proxy.unpause();
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, blob), LEAF_DEPOSIT, 1);
        assertGt(IERC20(NOPAL).balanceOf(strategy), 0, "the refused attestation deposits after the unpause");
    }

    /*//////////////////////////////////////////////////////////////
                  DELAYED FILL: THE RATE MOVES BEFORE THE CLAIM
    //////////////////////////////////////////////////////////////*/

    /// @notice Nest locks the payout when it fills. If the rate rises between the fill and the claim, the claim
    ///         still pays the locked amount: the 7540 oracle and `maxWithdraw` report it, `convertToAssets` at the
    ///         new rate overstates it, and a claim floor taken from `convertToAssets` is refused.
    function test_DelayedFill_RateRisesBeforeClaim_ClaimPaysTheLockedAmount() public {
        _addNestYieldSource();
        (uint256 nopal, uint256 locked) = _depositRequestAndFillAll();

        vm.warp(block.timestamp + 1 days);
        _markNopal(10_200); // +2% after the fill
        uint256 repriced = INestVault(NEST_VAULT).convertToAssets(nopal);
        console2.log("locked at fill / convertToAssets after +2%:", locked, repriced);
        assertGt(repriced, locked, "the current rate overstates a filled request");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), locked, "maxWithdraw is still the locked payout");
        _checkpoint("filled, then +2%", 0, 0, nopal);
        assertEq(_oracleTvl(), locked, "the 7540 oracle values the locked payout");

        // a floor from convertToAssets at the new rate rejects a valid claim
        IArcSuperVaultStrategy.ExecuteArgs memory a = _args1(REDEEM_HOOK, _redeemData(nopal), LEAF_REDEEM, repriced);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(a);

        // the floor from maxWithdraw passes and pays exactly that
        _exec1(REDEEM_HOOK, _redeemData(nopal), LEAF_REDEEM, locked);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), locked, "claim paid the locked amount");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), 0, "Nest position closed");
    }

    /// @notice The rate falling after the fill does not reduce the claim either: the locked amount is paid.
    function test_DelayedFill_RateFallsBeforeClaim_ClaimPaysTheLockedAmount() public {
        _addNestYieldSource();
        (uint256 nopal, uint256 locked) = _depositRequestAndFillAll();

        vm.warp(block.timestamp + 1 days);
        _markNopal(9800); // -2% after the fill
        assertLt(INestVault(NEST_VAULT).convertToAssets(nopal), locked, "the current rate understates it");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), locked, "maxWithdraw is still the locked payout");
        _checkpoint("filled, then -2%", 0, 0, nopal);

        _exec1(REDEEM_HOOK, _redeemData(nopal), LEAF_REDEEM, locked);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), locked, "claim paid the locked amount");
    }

    /// @notice A partial fill, then the rate moves: the filled part keeps its locked payout while the part still
    ///         pending reprices, and the oracle reports each at its own value.
    function test_DelayedFill_PartialFillThenRateMoves_OnlyPendingReprices() public {
        _addNestYieldSource();
        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);
        _approveAndRequest(nopal);
        uint256 fill = nopal * 60 / 100;
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, fill);
        uint256 locked = INestVault(NEST_VAULT).maxWithdraw(strategy);
        uint256 pendingBefore = INestVault(NEST_VAULT).convertToAssets(nopal - fill);

        _markNopal(10_200);
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), locked, "the filled part is locked");
        uint256 pendingAfter = INestVault(NEST_VAULT).convertToAssets(nopal - fill);
        assertGt(pendingAfter, pendingBefore, "the pending part reprices");
        _checkpoint("60% filled, then +2%", 0, nopal - fill, fill);
        assertApproxEqAbs(_oracleTvl(), locked + pendingAfter, 1, "oracle: locked fill + repriced pending");

        // the fill is claimed at its locked payout while the rest stays pending
        _exec1(REDEEM_HOOK, _redeemData(fill), LEAF_REDEEM, locked);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), locked, "claim paid the locked amount");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), nopal - fill, "the rest still pending");
    }

    /// @dev LP deposit -> nOPAL -> request all -> Nest fills all. Returns the shares and the payout locked by the fill
    function _depositRequestAndFillAll() internal returns (uint256 nopal, uint256 locked) {
        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        nopal = IERC20(NOPAL).balanceOf(strategy);
        _approveAndRequest(nopal);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, nopal);
        locked = INestVault(NEST_VAULT).maxWithdraw(strategy);
        assertApproxEqAbs(locked, INestVault(NEST_VAULT).convertToAssets(nopal), 1, "locked at the fill's rate");
    }

    /// @notice THE MANIFEST'S ApproveERC20Hook IS NOT THE REGISTERED ONE. The deployment output names 0x17Dd,
    ///         which has code but is not registered on Arc's prod SuperGovernor: an approve built from the manifest
    ///         is refused with INVALID_HOOK even though its leaf is in the Strategy's root. The same calldata
    ///         through the registered legacy hook (0x1851) executes. Every flow in this file uses 0x1851.
    function test_Deployed_ManifestApproveErc20Hook_RefusedByTheStrategy() public {
        string memory out = vm.readFile(string.concat(vm.projectRoot(), "/script/output/prod/5042/Arc-latest.json"));
        assertEq(vm.parseJsonAddress(out, ".ApproveERC20Hook"), MANIFEST_APPROVE_ERC20_HOOK, "the output names 0x17Dd");
        assertGt(MANIFEST_APPROVE_ERC20_HOOK.code.length, 0, "0x17Dd is deployed");
        assertTrue(
            keccak256(MANIFEST_APPROVE_ERC20_HOOK.code) != keccak256(APPROVE_ERC20_HOOK.code), "different bytecode"
        );
        IArcGovernorRegistry gov = IArcGovernorRegistry(SV_GOVERNOR);
        assertFalse(gov.isHookRegistered(MANIFEST_APPROVE_ERC20_HOOK), "0x17Dd is NOT registered");
        assertTrue(gov.isHookRegistered(APPROVE_ERC20_HOOK), "0x1851 is registered");

        _lpDeposit(lp, LP_DEPOSIT);
        _exec1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        uint256 nopal = IERC20(NOPAL).balanceOf(strategy);

        IArcSuperVaultStrategy.ExecuteArgs memory a = _args1(
            MANIFEST_APPROVE_ERC20_HOOK,
            abi.encodePacked(bytes32(0), bytes20(0), NOPAL, NEST_VAULT, nopal, false),
            LEAF_APPROVE_MANIFEST,
            0
        );
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.INVALID_HOOK.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
        assertEq(IERC20(NOPAL).allowance(strategy, NEST_VAULT), 0, "no allowance given");

        // control: the registered hook, same approve
        _approveAndRequest(nopal);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), nopal, "0x1851 route executes");
    }
}

/// @title NestArcDeployedHooksPreRegistrationFork
/// @author Superform Labs
/// @notice HISTORICAL fixture, pinned after the Nest deploy and before the prod registration: the deployed hooks
///         are refused by the Strategy, and the base flows run with `registerHook` replayed by pranking the
///         GOVERNOR_ROLE holder. The post-registration fixture above is the one without impersonation.
contract NestArcDeployedHooksPreRegistrationFork is NestArcDeployedHooksSuperVaultForkBase {
    /// @dev After both Nest deploy txs (36,807,842 and 36,807,846), before `registerHook` (36,833,064)
    function _forkBlock() internal pure override returns (uint256) {
        return 36_810_000;
    }

    /// @dev The governance step that was still pending at this block, replayed by the live GOVERNOR_ROLE holder
    function _registerNestHooks() internal override {
        IArcGovernorRegistry gov = IArcGovernorRegistry(SV_GOVERNOR);
        assertTrue(gov.hasRole(keccak256("GOVERNOR_ROLE"), GOVERNOR_ROLE_HOLDER), "role holder drift");
        vm.startPrank(GOVERNOR_ROLE_HOLDER);
        gov.registerHook(NEST_DEPOSIT_HOOK);
        gov.registerHook(NEST_UPDATE_HOOK);
        vm.stopPrank();
        assertTrue(gov.isHookRegistered(NEST_DEPOSIT_HOOK), "deposit hook registered");
        assertTrue(gov.isHookRegistered(NEST_UPDATE_HOOK), "update hook registered");
    }

    /// @notice At this block the code is already the locked build and neither hook is registered.
    function test_Deployed_CodeMatchesLockedBytecode_NotRegisteredYet() public view {
        _assertLockedCode(NEST_DEPOSIT_HOOK, "ApproveAndDepositNestVaultHook", HookSubTypes.ERC7540);
        _assertLockedCode(NEST_UPDATE_HOOK, "UpdateRedeemNestVaultHook", HookSubTypes.CANCEL_REDEEM_REQUEST);

        IArcGovernorRegistry gov = IArcGovernorRegistry(SV_GOVERNOR);
        assertFalse(gov.isHookRegistered(NEST_DEPOSIT_HOOK), "deposit hook not registered yet");
        assertFalse(gov.isHookRegistered(NEST_UPDATE_HOOK), "update hook not registered yet");
    }

    /// @notice Before `registerHook`: a valid leaf for the deployed deposit hook is still refused by the Strategy,
    ///         and nothing moves.
    function test_Deployed_Unregistered_RefusedByTheStrategy() public {
        _lpDeposit(lp, LP_DEPOSIT);
        IArcSuperVaultStrategy.ExecuteArgs memory a =
            _args1(NEST_DEPOSIT_HOOK, _depositData(LP_DEPOSIT, _signedAttestation()), LEAF_DEPOSIT, 1);
        vm.prank(manager);
        vm.expectRevert(IArcSuperVaultStrategy.INVALID_HOOK.selector);
        IArcSuperVaultStrategy(strategy).executeHooks(a);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), LP_DEPOSIT, "USDC untouched");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "no nOPAL");
    }
}
