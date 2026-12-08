// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// external
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { MODULE_TYPE_EXECUTOR } from "modulekit/accounts/kernel/types/Constants.sol";
import { RhinestoneModuleKit, ModuleKitHelpers, AccountInstance, UserOpData } from "modulekit/ModuleKit.sol";
import { ExecutionReturnData } from "modulekit/test/RhinestoneModuleKit.sol";
import { console2 } from "forge-std/console2.sol";

// Superform
import { ISuperExecutor } from "../../src/interfaces/ISuperExecutor.sol";
import { ISuperLedgerConfiguration } from "../../src/interfaces/accounting/ISuperLedgerConfiguration.sol";
import { ISuperNativePaymaster } from "../../src/interfaces/ISuperNativePaymaster.sol";
import { ISuperHookInspector, ISuperHookInflowOutflow, ISuperHookOutflow } from "../../src/interfaces/ISuperHook.sol";
import { SuperLedgerConfiguration } from "../../src/accounting/SuperLedgerConfiguration.sol";
import { SuperLedger } from "../../src/accounting/SuperLedger.sol";
import { SuperExecutor } from "../../src/executors/SuperExecutor.sol";
import { SuperNativePaymaster } from "../../src/paymaster/SuperNativePaymaster.sol";
import { ERC4626YieldSourceOracle } from "../../src/accounting/oracles/ERC4626YieldSourceOracle.sol";
import { AaveV4ReserveRegistryV2 } from "../../src/accounting/oracles/AaveV4ReserveRegistryV2.sol";
import { IAaveV4Spoke } from "../../src/vendor/aave-v4/IAaveV4Spoke.sol";
import { Helpers } from "../utils/Helpers.sol";
import { InternalHelpers } from "../utils/InternalHelpers.sol";

/// @title AaveV4TokenizationSpokeBaseFork
/// @author Superform Labs
/// @notice SUP-22096: the USDC TokenizationSpoke route for SuperStocksUSDC, on a Base fork.
/// @dev Proves supply -> NAV/PPS -> withdraw -> LP redemption through the DEPLOYED Base hooks and oracle, at
///      normal and at high Hub utilisation.
/// @dev THE POINT OF THE FILE: position value and withdrawable USDC are different numbers. At normal utilisation
///      they agree. Under load the Hub lends the liquidity out and only `maxWithdraw` falls; the oracle's NAV,
///      which is `convertToAssets`, does not. Each test records both.
/// @dev The ERC-4626 route is used because native MAG7 is blocked in a fork, not by preference: the equity
///      tokens are node-native, so a standard EVM cannot execute them. `test_NativeMag7_BlockedInFork` pins it.
/// @dev High utilisation is created by a REAL borrow from a live whale against collateral already on chain.
///      Lowering the Hub's USDC balance with `deal` does NOT work: the Hub keeps its own accounting, so
///      `maxWithdraw` goes on reporting liquidity that is not there and the test would prove the opposite.
contract AaveV4TokenizationSpokeBaseFork is Helpers, RhinestoneModuleKit, InternalHelpers {
    using ModuleKitHelpers for AccountInstance;

    uint256 internal constant FORK_BLOCK = 51_778_000;

    // ── live Aave V4 equities deployment on Base (aave-address-book AaveV4Base) ──
    address internal constant MAG7_SPOKE = 0x17905Db0e4A3514467539956c084180616AE7B8D;
    address internal constant EQUITIES_HUB = 0xa4d5947Eb727A052bae69C593FfC84247EC9864E;
    address internal constant TOKENIZATION_SPOKE = 0x7081CE7EB1282c53CF38EA9B622f6269cb8FeFDc; // waEquitiesUSDC
    address internal constant USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address internal constant AAPLc = 0xb200000000000000000000C2e324d24d7eEcd1fb;
    address internal constant WHALE = 0x9e3787f9f7f0fF7Eea9e36628BecA431B61AE647; // equity collateral, no debt
    uint256 internal constant USDC_RESERVE_ID = 7;

    // ── deployed Superform contracts on Base
    // ────────────────────────────────────
    address internal constant APPROVE_AND_DEPOSIT_HOOK = 0xba687c9D5113a3B2692fd87b0F389dD5fF402808;
    address internal constant REDEEM_HOOK = 0x95C61fE513885E23Bd7DA1f27B1ad9B16AE29f81;
    address internal constant DEPLOYED_4626_ORACLE = 0x2412A5d7261995b49D1F3a731F8452641B916994;

    bytes32 internal constant ORACLE_SALT = bytes32("ERC4626YieldSourceOracle");
    uint256 internal constant SUPPLY = 100_000e6; // the cap conversation starts near this size

    AccountInstance internal instance;
    address internal strategy;
    ISuperExecutor internal superExecutor;
    ISuperLedgerConfiguration internal ledgerConfig;
    SuperLedger internal ledger;
    ISuperNativePaymaster internal superNativePaymaster;
    ERC4626YieldSourceOracle internal oracle;
    bytes32 internal oracleId;

    function setUp() public {
        vm.createSelectFork(vm.envString(BASE_RPC_URL_KEY), FORK_BLOCK);

        assertGt(APPROVE_AND_DEPOSIT_HOOK.code.length, 0, "ApproveAndDeposit4626VaultHook missing on Base");
        assertGt(REDEEM_HOOK.code.length, 0, "Redeem4626VaultHook missing on Base");
        assertGt(DEPLOYED_4626_ORACLE.code.length, 0, "ERC4626YieldSourceOracle missing on Base");
        oracle = ERC4626YieldSourceOracle(DEPLOYED_4626_ORACLE);

        ledgerConfig = ISuperLedgerConfiguration(address(new SuperLedgerConfiguration()));
        instance = makeAccountInstance(keccak256("superstocks-usdc-strategy"));
        strategy = instance.account;
        superExecutor = ISuperExecutor(new SuperExecutor(address(ledgerConfig)));
        instance.installModule({ moduleTypeId: MODULE_TYPE_EXECUTOR, module: address(superExecutor), data: "" });

        address[] memory allowedExecutors = new address[](1);
        allowedExecutors[0] = address(superExecutor);
        ledger = new SuperLedger(address(ledgerConfig), allowedExecutors);

        ISuperLedgerConfiguration.YieldSourceOracleConfigArgs[] memory configs =
            new ISuperLedgerConfiguration.YieldSourceOracleConfigArgs[](1);
        configs[0] = ISuperLedgerConfiguration.YieldSourceOracleConfigArgs({
            yieldSourceOracle: address(oracle),
            feePercent: 0,
            feeRecipient: makeAddr("feeRecipient"),
            ledger: address(ledger)
        });
        bytes32[] memory salts = new bytes32[](1);
        salts[0] = ORACLE_SALT;
        ledgerConfig.setYieldSourceOracles(salts, configs);
        oracleId = _getYieldSourceOracleId(ORACLE_SALT, address(this));

        superNativePaymaster = ISuperNativePaymaster(new SuperNativePaymaster(IEntryPoint(ENTRYPOINT_ADDR)));

        deal(USDC, strategy, SUPPLY);
        assertEq(IERC4626(TOKENIZATION_SPOKE).asset(), USDC, "fixture drift: spoke is not a USDC wrapper");
    }

    receive() external payable { }

    /*//////////////////////////////////////////////////////////////
                        WHY THIS ROUTE AT ALL
    //////////////////////////////////////////////////////////////*/

    /// @notice Native MAG7 is the concrete blocker: the equity tokens cannot execute in a fork.
    /// @dev Their account code on Base is a single 0xEF byte, reserved by EIP-3541, so the live node answers
    ///      ERC-20 calls but a standard EVM cannot. The ERC-4626 USDC route is therefore the testable one.
    function test_NativeMag7_BlockedInFork() public {
        assertEq(AAPLc.code.length, 1, "node-native token carries one byte");
        assertEq(AAPLc.code[0], bytes1(0xEF), "0xEF is not executable");

        (bool ok,) = AAPLc.staticcall(abi.encodeWithSignature("decimals()"));
        assertFalse(ok, "any direct equity token call reverts in-fork");

        // whereas the USDC leg is an ordinary contract and fully executable
        assertGt(USDC.code.length, 1, "USDC is a normal contract");
        assertEq(IERC4626(TOKENIZATION_SPOKE).asset(), USDC);
    }

    /*//////////////////////////////////////////////////////////////
                   SUPPLY THROUGH THE DEPLOYED HOOKS
    //////////////////////////////////////////////////////////////*/

    /// @notice Supply lands through the deployed hook, executed as the Strategy, and the oracle sees it.
    function test_Supply_ThroughDeployedHook() public {
        uint256 tvlBefore = oracle.getTVL(TOKENIZATION_SPOKE);
        ExecutionReturnData memory ret = _supply(SUPPLY);
        assertFalse(_userOpFailed(ret), "supply must not revert");

        uint256 shares = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        assertGt(shares, 0, "shares minted to the Strategy");
        assertEq(IERC20(USDC).balanceOf(strategy), 0, "all USDC supplied");
        assertEq(oracle.getBalanceOfOwner(TOKENIZATION_SPOKE, strategy), shares, "oracle sees the position");
        assertApproxEqAbs(oracle.getTVL(TOKENIZATION_SPOKE), tvlBefore + SUPPLY, 1, "reserve TVL grew by the supply");
        _record("after supply");
    }

    /// @notice Hook permissions: both legs commit the vault through `inspect()`, so a leaf pins the route.
    /// @dev A signed root authorising this strategy cannot be replayed against another ERC-4626.
    function test_HookPermissions_InspectCommitsTheRoute() public view {
        assertEq(
            ISuperHookInspector(APPROVE_AND_DEPOSIT_HOOK).inspect(_supplyData(SUPPLY)),
            abi.encodePacked(TOKENIZATION_SPOKE, USDC),
            "supply leaf commits vault and asset"
        );
        assertEq(
            ISuperHookInspector(REDEEM_HOOK).inspect(_redeemData(1e6)),
            abi.encodePacked(TOKENIZATION_SPOKE, strategy),
            "redeem leaf commits vault and owner"
        );
    }

    /*//////////////////////////////////////////////////////////////
                    NAV AND PPS AT NORMAL UTILISATION
    //////////////////////////////////////////////////////////////*/

    /// @notice At normal utilisation position value and withdrawable agree, and the oracle matches the vault.
    function test_Nav_AtNormalUtilisation_ValueEqualsWithdrawable() public {
        assertLt(_utilisationBps(), 1000, "precondition: Hub is not loaded at this block");
        _supply(SUPPLY);

        uint256 shares = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        uint256 positionValue = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        uint256 withdrawable = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);

        assertEq(oracle.getPricePerShare(TOKENIZATION_SPOKE), IERC4626(TOKENIZATION_SPOKE).convertToAssets(1e6));
        assertEq(oracle.decimals(TOKENIZATION_SPOKE), 6, "USDC denominated");
        assertApproxEqAbs(positionValue, SUPPLY, 1, "position value is the supply at 1:1");
        assertEq(positionValue, IERC4626(TOKENIZATION_SPOKE).convertToAssets(shares), "oracle NAV == convertToAssets");
        assertEq(withdrawable, positionValue, "at normal utilisation the two numbers agree");
        _record("normal utilisation");
    }

    /// @notice Withdraw returns the whole position at normal utilisation, through the deployed redeem hook.
    function test_Withdraw_FullAtNormalUtilisation() public {
        _supply(SUPPLY);
        uint256 shares = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        uint256 expected = IERC4626(TOKENIZATION_SPOKE).convertToAssets(shares);

        ExecutionReturnData memory ret = _redeem(shares);
        assertFalse(_userOpFailed(ret), "redeem must not revert");

        assertApproxEqAbs(IERC20(USDC).balanceOf(strategy), expected, 1, "whole position returned as USDC");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), 0, "no shares left");
        assertEq(oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy), 0, "position closed");
        _record("after full withdraw");
    }

    /*//////////////////////////////////////////////////////////////
          HIGH UTILISATION: VALUE AND WITHDRAWABLE DIVERGE
    //////////////////////////////////////////////////////////////*/

    /// @notice Under load the position keeps its value while the withdrawable amount collapses to Hub liquidity.
    /// @dev The cap and the idle buffer are set from this number. NAV is not a liquidity signal.
    function test_HighUtilisation_PositionValueExceedsWithdrawable() public {
        _supply(SUPPLY);
        uint256 valueBefore = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);

        _driveUtilisationHigh();

        uint256 positionValue = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        uint256 withdrawable = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
        uint256 hubLiquidity = IERC20(USDC).balanceOf(EQUITIES_HUB);

        assertApproxEqAbs(positionValue, valueBefore, 1, "borrowing does not change the position's value");
        assertLt(withdrawable, positionValue, "withdrawable is strictly less than value");
        assertEq(withdrawable, hubLiquidity, "withdrawable is exactly the Hub's remaining USDC");
        _record("high utilisation");
        console2.log("  stranded (value - withdrawable):", positionValue - withdrawable);
    }

    /// @notice A withdraw at high utilisation succeeds for exactly `maxWithdraw` and reverts one unit above it.
    function test_HighUtilisation_WithdrawCapsAtLiquidity() public {
        _supply(SUPPLY);
        _driveUtilisationHigh();

        uint256 withdrawable = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
        uint256 positionValue = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);

        uint256 snap = vm.snapshotState();
        vm.prank(strategy);
        (bool ok,) = TOKENIZATION_SPOKE.call(
            abi.encodeWithSelector(IERC4626.withdraw.selector, withdrawable + 1, strategy, strategy)
        );
        assertFalse(ok, "one unit above the cap must fail");
        vm.revertToState(snap);

        vm.prank(strategy);
        IERC4626(TOKENIZATION_SPOKE).withdraw(withdrawable, strategy, strategy);
        assertEq(IERC20(USDC).balanceOf(strategy), withdrawable, "received exactly the cap");

        uint256 residual = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        assertApproxEqAbs(residual, positionValue - withdrawable, 2, "the rest stays as a valued but stuck position");
        assertGt(residual, 0, "LP redemption cannot be completed at this utilisation");
        _record("after capped withdraw");
    }

    /// @notice LP redemption completes only once the borrower repays and liquidity returns.
    /// @dev The sequencing the cap decision needs: a redemption request larger than Hub liquidity is served in
    ///      two parts, and the second part waits on a repayment, not on us.
    /// @dev Both tranches run through the DEPLOYED Redeem4626VaultHook, executed as the Strategy. The first is
    ///      sized the way the OMS has to size it: from `maxRedeem(strategy)`, the currently redeemable shares,
    ///      not from the position's value. It pays only the USDC the Hub actually holds and leaves the rest of
    ///      the shares in place, pending, until liquidity returns.
    function test_HighUtilisation_LpRedemptionCompletesAfterRepay() public {
        _supply(SUPPLY);
        uint256 borrowed = _driveUtilisationHigh();

        uint256 sharesBefore = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        uint256 positionValue = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        uint256 hubLiquidity = IERC20(USDC).balanceOf(EQUITIES_HUB);

        // part one: size the hook from the redeemable shares, not from the position
        uint256 redeemableShares = IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy);
        uint256 redeemableAssets = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
        assertLt(redeemableShares, sharesBefore, "precondition: queue demand exceeds Hub liquidity");

        // a hook sized from the position (NAV) instead of from maxRedeem is refused outright; nothing is paid,
        // nothing is burnt. (Not "+1 share": one share more can still round to the same asset amount.)
        uint256 snap = vm.snapshotState();
        ExecutionReturnData memory tooLarge = _redeem(sharesBefore);
        assertTrue(_userOpFailed(tooLarge), "a hook sized from the position must fail through the hook");
        assertEq(IERC20(USDC).balanceOf(strategy), 0, "no partial payout on a refused tranche");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), sharesBefore, "no shares burnt on a refused tranche");
        vm.revertToState(snap);

        ExecutionReturnData memory first = _redeem(redeemableShares);
        assertFalse(_userOpFailed(first), "the capped first tranche must execute through the hook");

        uint256 firstTranche = IERC20(USDC).balanceOf(strategy);
        assertApproxEqAbs(
            firstTranche,
            IERC4626(TOKENIZATION_SPOKE).convertToAssets(redeemableShares),
            1,
            "paid the converted value of the redeemed shares"
        );
        assertLe(firstTranche, redeemableAssets, "paid no more than maxWithdraw");
        assertLe(firstTranche, hubLiquidity, "paid only USDC the Hub actually held");
        assertLt(firstTranche, positionValue, "the first tranche is less than the position's value");
        assertEq(
            IERC20(TOKENIZATION_SPOKE).balanceOf(strategy),
            sharesBefore - redeemableShares,
            "the unredeemable shares stay held, pending"
        );
        assertLe(IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy), 1, "only rounding dust can be taken right now");
        assertGt(oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy), 0, "still owed");
        _record("after first tranche (hook, sized from maxRedeem)");

        // the borrower repays
        deal(USDC, WHALE, borrowed);
        vm.startPrank(WHALE);
        IERC20(USDC).approve(MAG7_SPOKE, borrowed);
        IAaveV4Spoke(MAG7_SPOKE).repay(USDC_RESERVE_ID, borrowed, WHALE);
        vm.stopPrank();
        _record("after repay");

        // part two: the pending shares are now redeemable, through the same hook
        uint256 remaining = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        assertEq(remaining, sharesBefore - redeemableShares, "the pending shares are exactly what tranche one left");
        assertEq(
            IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy), remaining, "liquidity is back: all of them redeemable"
        );
        ExecutionReturnData memory ret = _redeem(remaining);
        assertFalse(_userOpFailed(ret), "the rest redeems once liquidity is back");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), 0, "position fully unwound");
        assertApproxEqAbs(IERC20(USDC).balanceOf(strategy), SUPPLY, 2, "LP made whole across the two tranches");
        _record("after full redemption");
    }

    /*//////////////////////////////////////////////////////////////
                 HOOK SIZING UNDER A LIQUIDITY CAP
    //////////////////////////////////////////////////////////////*/

    /// @notice Resizing a NAV-sized redeem payload down to `maxRedeem` through the hook's own sizing interface
    ///         leaves the Merkle leaf untouched, so the signed root still authorises the resized hook.
    /// @dev This is the OMS path: the leaf pins vault and owner, the share amount is a runtime field. A block
    ///      sized from position value is cut to the redeemable shares without touching what was signed.
    function test_HookSizing_ResizeToMaxRedeemKeepsTheLeaf() public {
        _supply(SUPPLY);
        _driveUtilisationHigh();

        uint256 held = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        uint256 redeemable = IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy);
        assertLt(redeemable, held, "precondition: the cap bites");

        bytes memory navSized = _redeemData(held);
        uint256[] memory sized = new uint256[](1);
        sized[0] = redeemable;
        bytes memory resized = ISuperHookOutflow(REDEEM_HOOK).replaceCalldataAmounts(navSized, sized);

        // the sizing interface round-trips and only the amount moved
        assertEq(ISuperHookInflowOutflow(REDEEM_HOOK).decodeAmounts(navSized)[0], held, "decodes the NAV size");
        assertEq(ISuperHookInflowOutflow(REDEEM_HOOK).decodeAmounts(resized)[0], redeemable, "decodes the cap");
        assertEq(resized.length, navSized.length, "same layout");
        ISuperHookInflowOutflow.AmountMeta[] memory roles = ISuperHookInflowOutflow(REDEEM_HOOK).amountRoles(resized);
        assertEq(uint256(roles[0].dir), uint256(ISuperHookInflowOutflow.Direction.IN), "amount flows in");
        assertEq(uint256(roles[0].denom), uint256(ISuperHookInflowOutflow.Denomination.SHARES), "in shares");

        // the leaf is identical, so no new signature is needed to shrink the block
        assertEq(
            ISuperHookInspector(REDEEM_HOOK).inspect(resized),
            ISuperHookInspector(REDEEM_HOOK).inspect(navSized),
            "resizing must not change the leaf"
        );

        // and the resized payload executes where the NAV-sized one is refused
        ExecutionReturnData memory ret = _exec1(REDEEM_HOOK, resized);
        assertFalse(_userOpFailed(ret), "resized hook executes");
        assertApproxEqAbs(
            IERC20(USDC).balanceOf(strategy),
            IERC4626(TOKENIZATION_SPOKE).convertToAssets(redeemable),
            1,
            "paid the cap"
        );
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), held - redeemable, "the rest is pending");
    }

    /// @notice With zero Hub liquidity `maxRedeem` is zero and the hook refuses a zero-sized block before
    ///         the vault is touched. The position keeps its value throughout.
    /// @dev The signal the strategy engine must honour: exit liquidity zero means skip the block, not fall back
    ///      to NAV. The whale borrows the Hub dry to get there.
    function test_ZeroLiquidity_MaxRedeemIsZeroAndTheHookRefusesZero() public {
        _supply(SUPPLY);
        uint256 value = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);

        uint256 everything = IERC20(USDC).balanceOf(EQUITIES_HUB);
        vm.prank(WHALE);
        IAaveV4Spoke(MAG7_SPOKE).borrow(USDC_RESERVE_ID, everything, WHALE);
        assertEq(IERC20(USDC).balanceOf(EQUITIES_HUB), 0, "the Hub is dry");

        assertEq(IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy), 0, "no shares are redeemable");
        assertEq(IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy), 0, "no USDC is withdrawable");
        assertApproxEqAbs(oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy), value, 1, "value is intact");

        uint256 sharesBefore = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        ExecutionReturnData memory ret = _redeem(IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy));
        assertTrue(_userOpFailed(ret), "a zero-sized redeem is refused by the hook");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), sharesBefore, "no shares touched");
        assertEq(IERC20(USDC).balanceOf(strategy), 0, "nothing paid");
        _record("hub borrowed dry");
    }

    /// @notice A partial repayment unlocks exactly what came back: each tranche through the hook pays the USDC
    ///         the Hub holds at that moment and the remainder stays pending until the next repayment.
    /// @dev Three tranches: liquidity cap, then a third of the debt repaid, then the rest. The LP is made whole
    ///      only at the end and never over-paid in between.
    function test_HighUtilisation_PartialRepay_UnlocksOnlyWhatReturned() public {
        _supply(SUPPLY);
        uint256 borrowed = _driveUtilisationHigh();
        uint256 held = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);

        // tranche one: the liquidity cap
        uint256 t1Shares = IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy);
        assertFalse(_userOpFailed(_redeem(t1Shares)), "tranche one");
        uint256 paidAfterT1 = IERC20(USDC).balanceOf(strategy);
        assertLe(IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy), 1, "drained to dust");

        // the borrower repays a third
        uint256 thirdOfDebt = borrowed / 3;
        deal(USDC, WHALE, thirdOfDebt);
        vm.startPrank(WHALE);
        IERC20(USDC).approve(MAG7_SPOKE, thirdOfDebt);
        IAaveV4Spoke(MAG7_SPOKE).repay(USDC_RESERVE_ID, thirdOfDebt, WHALE);
        vm.stopPrank();

        uint256 hubAfterPartial = IERC20(USDC).balanceOf(EQUITIES_HUB);
        uint256 t2Shares = IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy);
        assertGt(t2Shares, 0, "some shares became redeemable");
        assertLt(t2Shares, held - t1Shares, "but not all of the pending ones");
        assertApproxEqAbs(IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy), hubAfterPartial, 1, "cap = Hub cash");

        // tranche two: exactly what came back
        assertFalse(_userOpFailed(_redeem(t2Shares)), "tranche two");
        uint256 paidT2 = IERC20(USDC).balanceOf(strategy) - paidAfterT1;
        assertApproxEqAbs(paidT2, hubAfterPartial, 1, "tranche two is the repaid liquidity, no more");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), held - t1Shares - t2Shares, "rest still pending");
        assertGt(oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy), 0, "still owed");
        _record("after partial repay + tranche two");

        // the borrower clears the rest, tranche three completes
        _repayAll();
        uint256 t3Shares = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        assertEq(IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy), t3Shares, "everything redeemable again");
        assertFalse(_userOpFailed(_redeem(t3Shares)), "tranche three");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), 0, "fully unwound");
        assertApproxEqAbs(IERC20(USDC).balanceOf(strategy), SUPPLY, 3, "made whole across three tranches");
    }

    /// @notice Shares left pending by a capped tranche keep earning: the borrow that strands them is what pays
    ///         them, so the LP ends above their supply once the second tranche clears.
    /// @dev Pending is not loss. NAV of the pending shares rises while they wait, and the hook pays that value.
    function test_HighUtilisation_PendingSharesKeepAccruingWhileStuck() public {
        _supply(SUPPLY);
        _driveUtilisationHigh();

        uint256 t1Shares = IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy);
        assertFalse(_userOpFailed(_redeem(t1Shares)), "tranche one");
        uint256 paidT1 = IERC20(USDC).balanceOf(strategy);
        uint256 pendingShares = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);
        uint256 pendingValueBefore = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);

        vm.warp(block.timestamp + 90 days);

        uint256 pendingValueAfter = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        assertGt(pendingValueAfter, pendingValueBefore, "pending shares accrued while stuck");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), pendingShares, "no shares moved");
        assertLe(IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy), 1, "still no liquidity, only value");

        _repayAll();
        assertFalse(_userOpFailed(_redeem(pendingShares)), "tranche two after repay");
        uint256 total = IERC20(USDC).balanceOf(strategy);
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), 0, "fully unwound");
        assertApproxEqAbs(total - paidT1, pendingValueAfter, 2, "tranche two paid the accrued value");
        assertGt(total, SUPPLY, "the LP ends above their supply");
        console2.log("  90d stuck | supply:", SUPPLY, " total received:", total);
    }

    /// @notice The redeem leaf pins the share owner: a hook over another LP's shares is refused without their
    ///         allowance and, once allowed, pays the Strategy as receiver. Owner is permission, not a free field.
    function test_HookPermissions_OwnerFieldGatesWhoseSharesAreRedeemed() public {
        address otherLp = makeAddr("otherLp");
        uint256 fresh = 50_000e6;
        deal(USDC, otherLp, fresh);
        vm.startPrank(otherLp);
        IERC20(USDC).approve(TOKENIZATION_SPOKE, fresh);
        IERC4626(TOKENIZATION_SPOKE).deposit(fresh, otherLp);
        vm.stopPrank();
        uint256 otherShares = IERC20(TOKENIZATION_SPOKE).balanceOf(otherLp);

        bytes memory overOther = abi.encodePacked(oracleId, TOKENIZATION_SPOKE, otherLp, otherShares, false);

        // the leaf differs from the Strategy's own redeem leaf: the owner is pinned
        assertTrue(
            keccak256(ISuperHookInspector(REDEEM_HOOK).inspect(overOther))
                != keccak256(ISuperHookInspector(REDEEM_HOOK).inspect(_redeemData(otherShares))),
            "a different owner is a different leaf"
        );
        assertEq(ISuperHookInspector(REDEEM_HOOK).inspect(overOther), abi.encodePacked(TOKENIZATION_SPOKE, otherLp));

        // without allowance the Strategy cannot redeem someone else's shares
        ExecutionReturnData memory denied = _exec1(REDEEM_HOOK, overOther);
        assertTrue(_userOpFailed(denied), "no allowance, no redeem");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(otherLp), otherShares, "the other LP's shares are intact");
        assertEq(IERC20(USDC).balanceOf(strategy), SUPPLY, "the Strategy's USDC is unchanged");

        // with allowance it works, and the receiver is the executing account, not the owner
        vm.prank(otherLp);
        IERC20(TOKENIZATION_SPOKE).approve(strategy, otherShares);
        ExecutionReturnData memory allowed = _exec1(REDEEM_HOOK, overOther);
        assertFalse(_userOpFailed(allowed), "allowance granted, redeem executes");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(otherLp), 0, "the other LP's shares were redeemed");
        assertApproxEqAbs(IERC20(USDC).balanceOf(strategy), SUPPLY + fresh, 1, "paid to the Strategy as receiver");
        assertEq(IERC20(USDC).balanceOf(otherLp), 0, "the owner received nothing");
    }

    /// @notice The oracle reports value, never liquidity. Nothing may read its NAV as withdrawable.
    function test_Oracle_NavIsNotAWithdrawableSignal() public {
        _supply(SUPPLY);
        _driveUtilisationHigh();

        uint256 nav = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        uint256 withdrawable = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
        assertGt(nav, withdrawable, "NAV overstates what can be taken out right now");
        assertEq(nav, IERC4626(TOKENIZATION_SPOKE).convertToAssets(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy)));
        // reserve-level TVL is also a value, not a liquidity figure
        assertGt(oracle.getTVL(TOKENIZATION_SPOKE), IERC20(USDC).balanceOf(EQUITIES_HUB), "TVL exceeds cash on hand");
    }

    /*//////////////////////////////////////////////////////////////
                      NAV OVER TIME AND SHARE MATHS
    //////////////////////////////////////////////////////////////*/

    /// @notice Borrowing is what pays the LP: with the Hub loaded, PPS and position value rise over a year.
    /// @dev At the pinned block utilisation is 5 bps, so idle supply earns almost nothing. The quoted APR has to
    ///      come from a loaded Hub, not from this block's state.
    function test_Nav_AccruesInterestWhenHubIsBorrowed() public {
        _supply(SUPPLY);
        uint256 shares = IERC20(TOKENIZATION_SPOKE).balanceOf(strategy);

        vm.prank(WHALE);
        IAaveV4Spoke(MAG7_SPOKE).borrow(USDC_RESERVE_ID, 60_000e6, WHALE);

        uint256 ppsBefore = IERC4626(TOKENIZATION_SPOKE).convertToAssets(1e6);
        uint256 valueBefore = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        vm.warp(block.timestamp + 365 days);
        uint256 ppsAfter = IERC4626(TOKENIZATION_SPOKE).convertToAssets(1e6);
        uint256 valueAfter = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);

        assertGt(ppsAfter, ppsBefore, "PPS rises with accrued interest");
        assertGt(valueAfter, valueBefore, "so does the position value");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), shares, "shares are unchanged; only PPS moved");
        console2.log("  1y accrual | pps:", ppsBefore, "->", ppsAfter);
        console2.log("  1y accrual | value:", valueBefore, "->", valueAfter);
    }

    /// @notice `maxRedeem` and `maxWithdraw` describe the same cap in shares and in assets.
    /// @dev Rounding favours the vault: converting the share cap gives at most the asset cap, never more.
    function test_MaxRedeemAndMaxWithdraw_AgreeAtHighUtilisation() public {
        _supply(SUPPLY);
        _driveUtilisationHigh();

        uint256 maxAssets = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
        uint256 maxShares = IERC4626(TOKENIZATION_SPOKE).maxRedeem(strategy);
        uint256 asAssets = IERC4626(TOKENIZATION_SPOKE).convertToAssets(maxShares);

        assertLt(maxShares, IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), "the share cap bites too");
        assertApproxEqAbs(asAssets, maxAssets, 1, "the two caps describe one limit");
        assertLe(asAssets, maxAssets, "rounding must never overstate the asset cap");

        // and redeeming the share cap is executable
        vm.prank(strategy);
        IERC4626(TOKENIZATION_SPOKE).redeem(maxShares, strategy, strategy);
        assertApproxEqAbs(IERC20(USDC).balanceOf(strategy), asAssets, 1, "paid the converted amount");
    }

    /// @notice A partial withdraw leaves a proportional position behind, not a rounded-away one.
    function test_PartialWithdraw_LeavesProportionalPosition() public {
        _supply(SUPPLY);
        uint256 value = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
        uint256 quarter = value / 4;

        vm.prank(strategy);
        IERC4626(TOKENIZATION_SPOKE).withdraw(quarter, strategy, strategy);

        assertEq(IERC20(USDC).balanceOf(strategy), quarter, "took a quarter");
        assertApproxEqAbs(
            oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy), value - quarter, 2, "three quarters remain"
        );
        _record("after quarter withdraw");
    }

    /*//////////////////////////////////////////////////////////////
              WHAT THE CAP AND THE IDLE BUFFER HANG ON
    //////////////////////////////////////////////////////////////*/

    /// @notice A fresh deposit from anyone restores withdrawability for an LP who was stuck.
    /// @dev This is why an idle buffer works at all. Redemptions are paid from whatever USDC the Hub holds,
    ///      deposits that arrived after the position was opened included.
    function test_FreshSupply_RestoresWithdrawabilityForAStuckLp() public {
        _supply(SUPPLY);
        _driveUtilisationHigh();

        uint256 stuckBefore = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
        assertLt(stuckBefore, SUPPLY, "precondition: the Strategy is capped");

        address newLender = makeAddr("newLender");
        uint256 fresh = 50_000e6;
        deal(USDC, newLender, fresh);
        vm.startPrank(newLender);
        IERC20(USDC).approve(TOKENIZATION_SPOKE, fresh);
        IERC4626(TOKENIZATION_SPOKE).deposit(fresh, newLender);
        vm.stopPrank();

        assertEq(
            IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy),
            stuckBefore + fresh,
            "the new deposit is immediately redeemable by the older position"
        );
        console2.log("  withdrawable | before:", stuckBefore, " after a 50k deposit:", stuckBefore + fresh);
    }

    /// @notice The same mechanism is a hazard: an earlier LP can take a later depositor's money and leave them
    ///         unable to withdraw anything.
    /// @dev Redemption is first come, first served against shared liquidity. A cap that assumes each depositor
    ///      can exit their own supply is wrong.
    function test_CompetingLps_EarlierLpCanConsumeALaterDeposit() public {
        _supply(SUPPLY);
        _driveUtilisationHigh();

        address newLender = makeAddr("newLender");
        uint256 fresh = 50_000e6;
        deal(USDC, newLender, fresh);
        vm.startPrank(newLender);
        IERC20(USDC).approve(TOKENIZATION_SPOKE, fresh);
        IERC4626(TOKENIZATION_SPOKE).deposit(fresh, newLender);
        vm.stopPrank();

        uint256 newLenderValue =
            IERC4626(TOKENIZATION_SPOKE).convertToAssets(IERC20(TOKENIZATION_SPOKE).balanceOf(newLender));

        // the Strategy redeems first and takes everything available, the new deposit included
        uint256 taken = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
        vm.prank(strategy);
        IERC4626(TOKENIZATION_SPOKE).withdraw(taken, strategy, strategy);

        assertGt(taken, fresh, "the earlier LP drew more than the Hub held before the new deposit");
        assertEq(IERC4626(TOKENIZATION_SPOKE).maxWithdraw(newLender), 0, "the new depositor can take nothing");
        assertApproxEqAbs(
            IERC4626(TOKENIZATION_SPOKE).convertToAssets(IERC20(TOKENIZATION_SPOKE).balanceOf(newLender)),
            newLenderValue,
            2,
            "their value is intact, only their liquidity is gone"
        );
    }

    /// @notice Redeemable fraction of a 100k position across borrow levels, as evidence for the cap.
    /// @dev Each row is an independent fork state. The fraction is what an LP could actually take out at that
    ///      moment, not what the position was worth.
    function test_UtilisationSweep_RedeemableFraction() public {
        uint256[5] memory borrows = [uint256(0), 50_000e6, 100_000e6, 150_000e6, 180_000e6];
        console2.log("  borrowed | utilBps | value | withdrawable | redeemable bps");
        for (uint256 i; i < borrows.length; ++i) {
            uint256 snap = vm.snapshotState();
            _supply(SUPPLY);
            if (borrows[i] > 0) {
                vm.prank(WHALE);
                IAaveV4Spoke(MAG7_SPOKE).borrow(USDC_RESERVE_ID, borrows[i], WHALE);
            }
            uint256 value = oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy);
            uint256 withdrawable = IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy);
            console2.log("   ", borrows[i], _utilisationBps(), value);
            console2.log("        withdrawable:", withdrawable, " bps of value:", (withdrawable * 10_000) / value);
            assertLe(withdrawable, value, "withdrawable can never exceed value");
            vm.revertToState(snap);
        }
    }

    /*//////////////////////////////////////////////////////////////
                        HOOK SURFACE
    //////////////////////////////////////////////////////////////*/

    /// @notice A zero-amount supply is refused by the hook before it reaches the vault.
    function test_Supply_ZeroAmountRefused() public {
        ExecutionReturnData memory ret = _supply(0);
        assertTrue(_userOpFailed(ret), "zero supply must be refused");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), 0, "no shares minted");
        assertEq(IERC20(USDC).balanceOf(strategy), SUPPLY, "USDC untouched");
    }

    /// @notice Supply and redeem chain in one user op, the redeem consuming the shares the supply just minted.
    function test_ChainedSupplyThenRedeem_RoundTripsInOneOp() public {
        address[] memory hooks = new address[](2);
        hooks[0] = APPROVE_AND_DEPOSIT_HOOK;
        hooks[1] = REDEEM_HOOK;
        bytes[] memory datas = new bytes[](2);
        datas[0] = _supplyData(SUPPLY);
        datas[1] = abi.encodePacked(oracleId, TOKENIZATION_SPOKE, strategy, uint256(0), true); // usePrevHookAmount

        ISuperExecutor.ExecutorEntry memory entry =
            ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: datas });
        UserOpData memory userOpData = _getExecOps(instance, superExecutor, abi.encode(entry));
        ExecutionReturnData memory ret = executeOpsThroughPaymaster(userOpData, superNativePaymaster, 1e18);

        assertFalse(_userOpFailed(ret), "the round trip must execute");
        assertEq(IERC20(TOKENIZATION_SPOKE).balanceOf(strategy), 0, "shares minted then redeemed");
        assertApproxEqAbs(IERC20(USDC).balanceOf(strategy), SUPPLY, 2, "USDC back, minus rounding");
    }

    /*//////////////////////////////////////////////////////////////
                             HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev Both figures the issue asks to keep apart, on one line per step.
    function _record(string memory tag) internal view {
        console2.log(
            string.concat("  ", tag, " | value / withdrawable / utilBps:"),
            oracle.getTVLByOwnerOfShares(TOKENIZATION_SPOKE, strategy),
            IERC4626(TOKENIZATION_SPOKE).maxWithdraw(strategy),
            _utilisationBps()
        );
    }

    function _utilisationBps() internal view returns (uint256) {
        uint256 supplied = IAaveV4Spoke(MAG7_SPOKE).getReserveSuppliedAssets(USDC_RESERVE_ID);
        (uint256 debt,) = IAaveV4Spoke(MAG7_SPOKE).getReserveDebt(USDC_RESERVE_ID);
        return supplied == 0 ? 0 : (debt * 10_000) / supplied;
    }

    /// @dev A real borrow by a live whale against collateral already on chain, sized to leave the Hub holding
    ///      less USDC than the Strategy's position. Returns the amount drawn.
    function _driveUtilisationHigh() internal returns (uint256 borrowed) {
        borrowed = 150_000e6;
        vm.prank(WHALE);
        IAaveV4Spoke(MAG7_SPOKE).borrow(USDC_RESERVE_ID, borrowed, WHALE);
        assertLt(IERC20(USDC).balanceOf(EQUITIES_HUB), SUPPLY, "the borrow must outrun our position");
    }

    /// @dev The whale clears its whole USDC debt, interest included, so the Hub holds the full supply again.
    function _repayAll() internal {
        (uint256 drawn, uint256 premium) = IAaveV4Spoke(MAG7_SPOKE).getUserDebt(USDC_RESERVE_ID, WHALE);
        uint256 owed = drawn + premium;
        deal(USDC, WHALE, owed * 2);
        vm.startPrank(WHALE);
        IERC20(USDC).approve(MAG7_SPOKE, type(uint256).max);
        IAaveV4Spoke(MAG7_SPOKE).repay(USDC_RESERVE_ID, type(uint256).max, WHALE);
        vm.stopPrank();
        (drawn, premium) = IAaveV4Spoke(MAG7_SPOKE).getUserDebt(USDC_RESERVE_ID, WHALE);
        assertEq(drawn + premium, 0, "the whale must be debt free");
    }

    /// @dev ApproveAndDeposit4626VaultHook: oracleId(0) vault(32) token(52) amount(72) usePrev(104)
    function _supplyData(uint256 amount) internal view returns (bytes memory) {
        return abi.encodePacked(oracleId, TOKENIZATION_SPOKE, USDC, amount, false);
    }

    /// @dev Redeem4626VaultHook: oracleId(0) vault(32) owner(52) shares(72) usePrev(104)
    function _redeemData(uint256 shares) internal view returns (bytes memory) {
        return abi.encodePacked(oracleId, TOKENIZATION_SPOKE, strategy, shares, false);
    }

    function _supply(uint256 amount) internal returns (ExecutionReturnData memory) {
        return _exec1(APPROVE_AND_DEPOSIT_HOOK, _supplyData(amount));
    }

    function _redeem(uint256 shares) internal returns (ExecutionReturnData memory) {
        return _exec1(REDEEM_HOOK, _redeemData(shares));
    }

    function _exec1(address hook, bytes memory data) internal returns (ExecutionReturnData memory) {
        address[] memory hooks = new address[](1);
        hooks[0] = hook;
        bytes[] memory datas = new bytes[](1);
        datas[0] = data;
        ISuperExecutor.ExecutorEntry memory entry =
            ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: datas });
        UserOpData memory userOpData = _getExecOps(instance, superExecutor, abi.encode(entry));
        return executeOpsThroughPaymaster(userOpData, superNativePaymaster, 1e18);
    }

    /// @dev Reads the EntryPoint's own success flag; an empty revert emits no reason event.
    function _userOpFailed(ExecutionReturnData memory ret) internal pure returns (bool) {
        bytes32 topic = keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        for (uint256 i; i < ret.logs.length; ++i) {
            if (ret.logs[i].topics.length == 0 || ret.logs[i].topics[0] != topic) continue;
            (, bool success,,) = abi.decode(ret.logs[i].data, (uint256, bool, uint256, uint256));
            if (!success) return true;
        }
        return false;
    }
}
