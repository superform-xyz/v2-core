// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// external
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { MODULE_TYPE_EXECUTOR } from "modulekit/accounts/kernel/types/Constants.sol";
import { RhinestoneModuleKit, ModuleKitHelpers, AccountInstance, UserOpData } from "modulekit/ModuleKit.sol";
import { ExecutionReturnData } from "modulekit/test/RhinestoneModuleKit.sol";
import { VmSafe } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

// Superform
import { ISuperExecutor } from "../../src/interfaces/ISuperExecutor.sol";
import { ISuperLedgerConfiguration } from "../../src/interfaces/accounting/ISuperLedgerConfiguration.sol";
import { ISuperNativePaymaster } from "../../src/interfaces/ISuperNativePaymaster.sol";
import { SuperLedgerConfiguration } from "../../src/accounting/SuperLedgerConfiguration.sol";
import { SuperLedger } from "../../src/accounting/SuperLedger.sol";
import { SuperExecutor } from "../../src/executors/SuperExecutor.sol";
import { SuperNativePaymaster } from "../../src/paymaster/SuperNativePaymaster.sol";
import { ERC7540YieldSourceOracle } from "../../src/accounting/oracles/ERC7540YieldSourceOracle.sol";
import { ISuperHookInspector, ISuperHookInflowOutflow, ISuperHookOutflow } from "../../src/interfaces/ISuperHook.sol";
import { BaseHook } from "../../src/hooks/BaseHook.sol";
import { Helpers } from "../utils/Helpers.sol";
import { InternalHelpers } from "../utils/InternalHelpers.sol";

/// @dev Stands in for Arc's native-USDC facade. See `_substituteUsdc`.
contract ArcUsdcStandIn {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;

    function decimals() external pure returns (uint8) {
        return 6;
    }

    function symbol() external pure returns (string memory) {
        return "USDC";
    }

    function name() external pure returns (string memory) {
        return "USD Coin";
    }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transferFrom(address f, address t, uint256 a) external returns (bool) {
        if (f != msg.sender) allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[t] += a;
        return true;
    }
}

interface INestVault {
    function fulfillRedeem(address owner, uint256 shares) external;
    function updateRedeem(uint256 shares, address controller, address owner) external;
    function maxWithdraw(address owner) external view returns (uint256);
    function pendingRedeemRequest(uint256, address) external view returns (uint256);
    function claimableRedeemRequest(uint256, address) external view returns (uint256);
    function convertToAssets(uint256) external view returns (uint256);
    function share() external view returns (address);
    function asset() external view returns (address);
}

/// @title NestNopalAsyncRedeemArcFork
/// @author Superform Labs
/// @notice The generic ERC-7540 pair against the live Nest nOPAL vault on Arc, Strategy as owner and receiver.
/// @dev Nest uses the standard selectors, so no Nest-specific redeem hook should be needed. This is the proof.
/// @dev Hooks and oracle are the deployed Arc addresses, read off the fork. Only the ledger stack is fresh.
/// @dev Arc USDC cannot move in a fork: its transfer hits a system precompile revm lacks. See `_substituteUsdc`.
/// @dev Fulfilment is Nest's, gated to `NEST_FULFILLER`. Tests prank it and pick the amount per case.
contract NestNopalAsyncRedeemArcFork is Helpers, RhinestoneModuleKit, InternalHelpers {
    using ModuleKitHelpers for AccountInstance;

    uint256 internal constant ARC_FORK_BLOCK = 34_600_000;

    // ── live Nest nOPAL stack on Arc (chain 5042)
    // ───────────────────────────────
    address internal constant NEST_VAULT = 0xD258029cF5a177e3306E09Fbea63424543a505c0; // USDC entrypoint, ERC-7540
    address internal constant NOPAL = 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165; // BoringVault + share token
    address internal constant ARC_USDC = 0x3600000000000000000000000000000000000000; // native-USDC facade
    address internal constant NOPAL_WHALE = 0xEfdD463EE1081f17Cd3A23D2D947c5cD09a1DE76; // ~244k nOPAL
    address internal constant NEST_FULFILLER = 0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7; // authority-approved
    address internal constant NEST_ACCOUNTANT = 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e; // supplies the PPS

    // ── deployed Superform contracts on Arc
    // ─────────────────────────────────────
    address internal constant APPROVE_ERC20_HOOK = 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4;
    address internal constant REQUEST_REDEEM_HOOK = 0x343Cd015339Be39d62d220313654600BbC24cd08;
    address internal constant REDEEM_HOOK = 0xAaBdD86B2cE655422F319C22765e26CfA6873943;
    address internal constant DEPLOYED_7540_ORACLE = 0x24aEEB728814aF79aD57305Bec5E328DC10341a0;
    address internal constant WITHDRAW_HOOK = 0xdd4d3e33a2231f4062E1c7df0991BaE09b069E4e;
    address internal constant CANCEL_REDEEM_HOOK = 0x60Fd46210DACA64d91b6bc6d6566238723514c8B;

    bytes32 internal constant ORACLE_SALT = bytes32("ERC7540YieldSourceOracle");
    uint256 internal constant SHARES = 1000e6; // 1,000 nOPAL (6 dp)

    AccountInstance internal instance;
    address internal strategy;
    ISuperExecutor internal superExecutor;
    ISuperLedgerConfiguration internal ledgerConfig;
    SuperLedger internal ledger;
    ISuperNativePaymaster internal superNativePaymaster;
    ERC7540YieldSourceOracle internal oracle;
    bytes32 internal oracleId;

    function setUp() public {
        vm.createSelectFork(vm.envString("ARC_RPC_URL"), ARC_FORK_BLOCK);
        _substituteUsdc();

        // fail loudly if the deployed addresses are not on this fork
        assertGt(APPROVE_ERC20_HOOK.code.length, 0, "ApproveERC20Hook missing on Arc");
        assertGt(REQUEST_REDEEM_HOOK.code.length, 0, "RequestRedeem7540VaultHook missing on Arc");
        assertGt(REDEEM_HOOK.code.length, 0, "Redeem7540VaultHook missing on Arc");
        assertGt(DEPLOYED_7540_ORACLE.code.length, 0, "ERC7540YieldSourceOracle missing on Arc");
        oracle = ERC7540YieldSourceOracle(DEPLOYED_7540_ORACLE);

        ledgerConfig = ISuperLedgerConfiguration(address(new SuperLedgerConfiguration()));
        instance = makeAccountInstance(keccak256("nest-nopal-arc-strategy"));
        strategy = instance.account;
        superExecutor = ISuperExecutor(new SuperExecutor(address(ledgerConfig)));
        instance.installModule({ moduleTypeId: MODULE_TYPE_EXECUTOR, module: address(superExecutor), data: "" });

        address[] memory allowedExecutors = new address[](1);
        allowedExecutors[0] = address(superExecutor);
        ledger = new SuperLedger(address(ledgerConfig), allowedExecutors);

        // Redeem7540VaultHook is OUTFLOW: without a resolvable oracle id every execution reverts MANAGER_NOT_SET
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

        // real nOPAL from a live holder
        vm.prank(NOPAL_WHALE);
        IERC20(NOPAL).transfer(strategy, SHARES);
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "strategy not funded with nOPAL");
    }

    receive() external payable { }

    /*//////////////////////////////////////////////////////////////
                        THE APPROVAL IS MANDATORY
    //////////////////////////////////////////////////////////////*/

    /// @notice Nest pulls shares with `transferFrom`, so the request needs a share approval first.
    /// @dev The one gap in reusing the generic pair: the chain is APPROVE then REQUEST, not REQUEST alone.
    /// @dev All 11 historical nOPAL redeemers on Arc approved the vault for their exact amount first.
    function test_RequestRedeem_WithoutShareApproval_Reverts() public {
        assertEq(IERC20(NOPAL).allowance(strategy, NEST_VAULT), 0, "precondition: no allowance");
        ExecutionReturnData memory ret = _exec1(REQUEST_REDEEM_HOOK, _requestRedeemData(SHARES));
        // must be the share pull failing, not some unrelated revert
        assertTrue(_revertedWith(ret, "TRANSFER_FROM_FAILED"), "must fail on the share transferFrom, not elsewhere");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "nothing may be pending");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "shares must not have moved");
    }

    /// @notice Approve then request in one user op, Strategy as owner, controller and receiver.
    function test_ApproveThenRequest_StrategyIsOwnerControllerReceiver() public {
        ExecutionReturnData memory ret = _approveAndRequest(SHARES);
        assertFalse(_sawUserOpRevert(ret), "control: the approved chain must not revert");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "pending must be the Strategy's");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "shares leave the Strategy into vault escrow");
        assertEq(IERC20(NOPAL).balanceOf(NEST_VAULT), SHARES, "vault escrows the shares");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 0, "not claimable until fulfilled");
    }

    /*//////////////////////////////////////////////////////////////
                  PARTIAL FULFILMENT: NAV COUNTS ONCE
    //////////////////////////////////////////////////////////////*/

    /// @notice Half fulfilled splits the position across pending and claimable; each must be valued once.
    /// @dev Double counting is plausible because shares leave `balanceOf` into escrow and reappear as pending.
    /// @dev Checked both ways: per-component breakdown, and total NAV unchanged at a constant rate.
    function test_PartialFulfilment_OracleCountsEachBalanceOnce() public {
        uint256 navBefore = oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy);
        assertApproxEqAbs(navBefore, INestVault(NEST_VAULT).convertToAssets(SHARES), 1, "held value at rate");

        _approveAndRequest(SHARES);

        // all pending, nothing held, nothing claimable
        (uint256 held, uint256 pending, uint256 claimable,,) = oracle.getAsyncStateBreakdown(NEST_VAULT, strategy);
        console2.log("  oracle held / pending / claimable:", held, pending, claimable);
        assertEq(held, 0, "no held value once escrowed");
        assertGt(pending, 0, "pending carries the whole position");
        assertEq(claimable, 0, "nothing claimable yet");
        assertApproxEqAbs(
            oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy), navBefore, 2, "request must not change NAV"
        );

        _fulfil(SHARES / 2);

        (held, pending, claimable,,) = oracle.getAsyncStateBreakdown(NEST_VAULT, strategy);
        console2.log("  oracle held / pending / claimable:", held, pending, claimable);
        assertEq(held, 0, "still nothing held");
        assertApproxEqAbs(pending, INestVault(NEST_VAULT).convertToAssets(SHARES / 2), 1, "half still pending");
        assertApproxEqAbs(claimable, INestVault(NEST_VAULT).convertToAssets(SHARES / 2), 1, "half now claimable");
        assertApproxEqAbs(
            oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy), navBefore, 2, "partial fulfil must not change NAV"
        );

        // vault agrees on the split, in shares
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES / 2, "vault pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), SHARES / 2, "vault claimable");
    }

    /*//////////////////////////////////////////////////////////////
            ONLY USDC ACTUALLY RECEIVED IS SPENDABLE
    //////////////////////////////////////////////////////////////*/

    /// @notice A partial claim pays only the fulfilled half; the rest stays pending and unspendable.
    /// @dev The deleverage question: an unwind needs USDC in hand, and pending is NAV, not liquidity.
    function test_Claim_OnlyFulfilledUsdcReachesStrategy() public {
        _approveAndRequest(SHARES);
        _fulfil(SHARES / 2);

        uint256 claimableShares = INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy);
        uint256 expectedAssets = INestVault(NEST_VAULT).convertToAssets(claimableShares);
        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(strategy);

        _exec1(REDEEM_HOOK, _redeemData(claimableShares));

        uint256 received = IERC20(ARC_USDC).balanceOf(strategy) - usdcBefore;
        assertApproxEqAbs(received, expectedAssets, 1, "received must equal the fulfilled half at the vault rate");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 0, "claimable consumed");

        // the rest is a claim on Nest, not cash
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES / 2, "half remains pending");
        (, uint256 pending, uint256 claimable,,) = oracle.getAsyncStateBreakdown(NEST_VAULT, strategy);
        assertGt(pending, 0, "pending still carries value");
        assertEq(claimable, 0, "and none of it is claimable");
        assertEq(
            IERC20(ARC_USDC).balanceOf(strategy),
            usdcBefore + received,
            "no USDC beyond the fulfilled half is available for repayment"
        );
    }

    /// @notice A second fulfilment makes the remainder claimable and closes the position.
    function test_SecondFulfilment_CompletesTheExit() public {
        _approveAndRequest(SHARES);
        _fulfil(SHARES / 2);
        _exec1(REDEEM_HOOK, _redeemData(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy)));

        _fulfil(SHARES / 2);
        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(strategy);
        uint256 rest = INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy);
        _exec1(REDEEM_HOOK, _redeemData(rest));

        assertGt(IERC20(ARC_USDC).balanceOf(strategy) - usdcBefore, 0, "second claim pays out");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "nothing pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 0, "nothing claimable");
        assertEq(oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy), 0, "position fully closed");
    }

    /// @notice Over-claiming a partial fulfilment is refused.
    function test_Claim_MoreThanFulfilled_Reverts() public {
        _approveAndRequest(SHARES);
        _fulfil(SHARES / 2);
        ExecutionReturnData memory ret = _exec1(REDEEM_HOOK, _redeemData(SHARES));
        assertTrue(_sawUserOpRevert(ret), "over-claim must fail");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), SHARES / 2, "claimable untouched");
    }

    /*//////////////////////////////////////////////////////////////
                        MERKLE LEAF SURFACE
    //////////////////////////////////////////////////////////////*/

    /// @notice `inspect()` commits the vault, so a signed leaf pins which vault the Strategy may exit.
    function test_Inspect_CommitsTheNestVault() public view {
        console2.log(
            "  request leaf:", vm.toString(ISuperHookInspector(REQUEST_REDEEM_HOOK).inspect(_requestRedeemData(SHARES)))
        );
        console2.log("  claim leaf  :", vm.toString(ISuperHookInspector(REDEEM_HOOK).inspect(_redeemData(SHARES))));
        console2.log(
            "  approve leaf:", vm.toString(ISuperHookInspector(APPROVE_ERC20_HOOK).inspect(_approveData(SHARES)))
        );
        assertEq(
            ISuperHookInspector(REQUEST_REDEEM_HOOK).inspect(_requestRedeemData(SHARES)),
            abi.encodePacked(NEST_VAULT),
            "request hook must commit the vault"
        );
        assertEq(
            ISuperHookInspector(REDEEM_HOOK).inspect(_redeemData(SHARES)),
            abi.encodePacked(NEST_VAULT),
            "redeem hook must commit the vault"
        );
        assertEq(
            ISuperHookInspector(APPROVE_ERC20_HOOK).inspect(_approveData(SHARES)),
            abi.encodePacked(NOPAL, NEST_VAULT),
            "approve hook must commit share token and spender"
        );
    }

    /*//////////////////////////////////////////////////////////////
                        FULL EXIT, NO PARTIAL
    //////////////////////////////////////////////////////////////*/

    /// @notice The pilot baseline: request all, fulfil all, one claim closes the position.
    function test_FullFulfilment_ClosesPositionInOneClaim() public {
        uint256 navBefore = oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy);
        _approveAndRequest(SHARES);
        _fulfil(SHARES);

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "nothing left pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), SHARES, "all claimable");

        uint256 expected = INestVault(NEST_VAULT).convertToAssets(SHARES);
        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(strategy);
        _exec1(REDEEM_HOOK, _redeemData(SHARES));

        assertApproxEqAbs(IERC20(ARC_USDC).balanceOf(strategy) - usdcBefore, expected, 1, "full payout at rate");
        assertApproxEqAbs(expected, navBefore, 2, "payout matches the NAV the oracle reported before the exit");
        assertEq(oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy), 0, "position closed");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "no shares left");
    }

    /*//////////////////////////////////////////////////////////////
                    APPROVAL SIZING AND HYGIENE
    //////////////////////////////////////////////////////////////*/

    /// @notice A short allowance fails the request the same way as none at all.
    /// @dev The OMS sizes the two legs separately; a mismatched resize reverts rather than half-executing.
    function test_ShortApproval_RevertsTheRequest() public {
        address[] memory hooks = new address[](2);
        hooks[0] = APPROVE_ERC20_HOOK;
        hooks[1] = REQUEST_REDEEM_HOOK;
        bytes[] memory datas = new bytes[](2);
        datas[0] = _approveData(SHARES / 2); // approves half
        datas[1] = _requestRedeemData(SHARES); // asks for all
        ExecutionReturnData memory ret = _exec(hooks, datas);

        assertTrue(_revertedWith(ret, "TRANSFER_FROM_FAILED"), "short allowance must fail the share pull");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "nothing pending");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "shares untouched");
    }

    /// @notice A request consumes the allowance exactly, leaving no standing approval.
    /// @dev A dangling allowance would let the vault pull more shares without a new signed intent.
    function test_Request_ConsumesAllowanceExactly() public {
        _approveAndRequest(SHARES);
        console2.log("  residual share allowance:", IERC20(NOPAL).allowance(strategy, NEST_VAULT));
        assertEq(IERC20(NOPAL).allowance(strategy, NEST_VAULT), 0, "no standing share approval may remain");
    }

    /*//////////////////////////////////////////////////////////////
                      SEQUENTIAL REQUESTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Two requests accumulate into one pending total; the second does not replace the first.
    /// @dev ERC-7540 requires this for `requestId == 0`: the Vault must use purely the controller to
    ///      discriminate request state, so there is no per-request identity to overwrite.
    /// @dev Asserted against the live vault because a staged unwind depends on it.
    function test_SequentialRequests_Accumulate() public {
        _approveAndRequest(SHARES / 2);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES / 2, "first request");

        _approveAndRequest(SHARES / 2);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "second accumulates, not replaces");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "both tranches escrowed");

        // Nest can fulfil the combined pending balance in one batch
        _fulfil(SHARES);
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), SHARES, "combined request fulfilled");
    }

    /// @notice An identical resubmission double-books: pending becomes twice the intended size.
    /// @dev The flip side of accumulation. An uncertain submission must never be retried blind; confirm the
    ///      original receipt first, because there is no request id to make the retry idempotent.
    function test_IdenticalResubmission_DoubleBooks() public {
        _approveAndRequest(SHARES / 2);
        uint256 intended = INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy);

        _approveAndRequest(SHARES / 2); // same payload again, as a blind retry would

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), intended * 2, "retry doubles the request");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "and escrows shares the operator did not mean to commit");
    }

    /*//////////////////////////////////////////////////////////////
            MARK MOVES BETWEEN FULFILMENT AND CLAIM
    //////////////////////////////////////////////////////////////*/

    /// @notice Fulfilment locks the claimable amount in assets; only the unfilled remainder follows the mark.
    /// @dev At a constant mark this is indistinguishable from repricing the filled shares, so the mark is moved
    ///      three times: before the request, before the fulfilment, and again before the claim.
    /// @dev The oracle must value claimable from `maxWithdraw`, not `convertToAssets(claimableShares)`. After a
    ///      drop the two differ, and only the first matches what the vault will actually pay.
    function test_MarkMovesBeforeClaim_OnlyPendingReprices() public {
        _setMark(1_200_000); // t0
        _approveAndRequest(SHARES);

        _setMark(1_250_000); // t1, realized gain while pending
        assertEq(
            oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy), _assets(SHARES, 1_250_000), "pending follows the mark"
        );

        // snapshot across the fulfilment itself: Nest marks the request claimable, it does not pay out
        uint256 usdcAtFill = IERC20(ARC_USDC).balanceOf(strategy);
        _fulfil(SHARES / 2); // t2, half filled at 1.25
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), usdcAtFill, "fulfilment must not move USDC to the Strategy");

        uint256 lockedAssets = INestVault(NEST_VAULT).maxWithdraw(strategy);
        assertEq(lockedAssets, _assets(SHARES / 2, 1_250_000), "claimable locked at the fulfilment mark");

        _setMark(1_150_000); // t3, realized loss after the fill, before the claim
        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(strategy);

        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), SHARES / 2, "claimable shares unchanged");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), lockedAssets, "claimable assets stay locked");
        assertEq(
            INestVault(NEST_VAULT).convertToAssets(SHARES / 2),
            _assets(SHARES / 2, 1_150_000),
            "the same shares priced at the new mark are worth less"
        );
        assertLt(_assets(SHARES / 2, 1_150_000), lockedAssets, "so a repricing oracle would under-report");

        (, uint256 pendingValue, uint256 claimableValue,,) = oracle.getAsyncStateBreakdown(NEST_VAULT, strategy);
        assertEq(claimableValue, lockedAssets, "oracle reports the locked amount, not the repriced one");
        assertEq(pendingValue, _assets(SHARES / 2, 1_150_000), "oracle reprices only the remainder");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), usdcBefore, "no USDC arrives before the claim");

        // compare the real delta against maxWithdraw read just before claiming, not against a derived figure
        uint256 withdrawableAtClaim = INestVault(NEST_VAULT).maxWithdraw(strategy);
        _exec1(REDEEM_HOOK, _redeemData(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy)));
        assertEq(IERC20(ARC_USDC).balanceOf(strategy) - usdcBefore, withdrawableAtClaim, "paid exactly what was locked");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES / 2, "remainder still pending");
    }

    /*//////////////////////////////////////////////////////////////
          ASSETS-DENOMINATED CLAIM (SIZING A REPAYMENT)
    //////////////////////////////////////////////////////////////*/

    /// @notice `Withdraw7540VaultHook` also works, and claims assets rather than shares.
    /// @dev Better shape for the unwind: a Morpho repayment is in USDC, so no off-chain share conversion.
    function test_WithdrawHook_ClaimsAssetsNotShares() public {
        _approveAndRequest(SHARES);
        _fulfil(SHARES);

        uint256 withdrawable = INestVault(NEST_VAULT).maxWithdraw(strategy);
        assertApproxEqAbs(withdrawable, INestVault(NEST_VAULT).convertToAssets(SHARES), 1, "maxWithdraw at rate");

        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(strategy);
        _exec1(WITHDRAW_HOOK, _redeemData(withdrawable)); // same layout, amount is ASSETS here

        assertEq(IERC20(ARC_USDC).balanceOf(strategy) - usdcBefore, withdrawable, "exact USDC amount claimed");
        assertEq(oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy), 0, "position closed");
    }

    /*//////////////////////////////////////////////////////////////
                   CANCELLATION IS NOT REUSABLE
    //////////////////////////////////////////////////////////////*/

    /// @notice `CancelRedeemRequest7540Hook` does not work: Nest implements no `cancelRedeemRequest`.
    /// @dev It reverts with empty returndata. Nest uses `updateRedeem(0, …)`, which no generic hook emits.
    /// @dev So a cancel path, if the pilot needs one, is the only other Nest-specific hook.
    function test_DeployedCancelHook_UnsupportedByNest() public {
        _approveAndRequest(SHARES);

        // the selector is absent, so the revert carries no data at all; assert that directly
        vm.prank(strategy);
        (bool ok, bytes memory ret) =
            NEST_VAULT.call(abi.encodeWithSignature("cancelRedeemRequest(uint256,address)", 0, strategy));
        console2.log("  direct cancelRedeemRequest ok / revert bytes:", ok, ret.length);
        assertFalse(ok, "cancelRedeemRequest must not succeed");
        assertEq(ret.length, 0, "no selector and no revert reason: the function does not exist");

        // and through the hook, the user op fails
        assertTrue(_sawUserOpRevert(_exec1(CANCEL_REDEEM_HOOK, _cancelData())), "hook path fails too");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "request still open");
    }

    /// @notice Nest's own cancel works directly: `updateRedeem(0, …)` returns the escrowed shares.
    /// @dev The capability exists on the vault; only the hook is missing.
    function test_NestNativeCancel_ReturnsSharesButHasNoHook() public {
        _approveAndRequest(SHARES);
        console2.log("  Nest native cancel: updateRedeem(0, controller, owner)");
        vm.prank(strategy);
        INestVault(NEST_VAULT).updateRedeem(0, strategy, strategy);
        _snap("after cancel");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "request withdrawn");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "shares returned to the Strategy");
    }

    /*//////////////////////////////////////////////////////////////
                   HOOK-LEVEL VALIDATION AND LAYOUT
    //////////////////////////////////////////////////////////////*/

    /// @notice A zero-share request is refused by the hook with `AMOUNT_NOT_VALID`, before reaching Nest.
    function test_ZeroShares_RefusedByHook() public {
        ExecutionReturnData memory ret = _exec1(REQUEST_REDEEM_HOOK, _requestRedeemData(0));
        assertTrue(_revertedWithSelector(ret, BaseHook.AMOUNT_NOT_VALID.selector), "expected AMOUNT_NOT_VALID");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "nothing pending");
    }

    /// @notice No receiver or controller field, so a signed exit cannot be pointed at a third party.
    /// @dev The length is pinned, so adding such a field breaks this test instead of widening a leaf quietly.
    function test_DataLayout_HasNoReceiverField() public view {
        console2.log("  request data bytes:", _requestRedeemData(SHARES).length);
        console2.log("  claim data bytes  :", _redeemData(SHARES).length);
        assertEq(_requestRedeemData(SHARES).length, 85, "header(32) + vault(20) + shares(32) + flag(1)");
        assertEq(_redeemData(SHARES).length, 85, "same shape for the claim leg");
    }

    /// @notice The OMS sizing surface reads and rewrites the share amount in place.
    function test_SizingSurface_DecodeAndReplaceShareAmount() public view {
        bytes memory data = _redeemData(SHARES);
        assertEq(ISuperHookInflowOutflow(REDEEM_HOOK).decodeAmounts(data)[0], SHARES, "decode reads the amount");

        console2.log("  decoded amount:", ISuperHookInflowOutflow(REDEEM_HOOK).decodeAmounts(data)[0]);
        uint256[] memory resized = new uint256[](1);
        resized[0] = SHARES / 4;
        bytes memory rewritten = ISuperHookOutflow(REDEEM_HOOK).replaceCalldataAmounts(data, resized);
        console2.log("  resized amount:", ISuperHookInflowOutflow(REDEEM_HOOK).decodeAmounts(rewritten)[0]);
        assertEq(ISuperHookInflowOutflow(REDEEM_HOOK).decodeAmounts(rewritten)[0], SHARES / 4, "resize applied");
        assertEq(rewritten.length, data.length, "resize must not change the layout");
        assertEq(
            ISuperHookInspector(REDEEM_HOOK).inspect(rewritten),
            abi.encodePacked(NEST_VAULT),
            "resizing must not move the committed vault"
        );
    }

    /*//////////////////////////////////////////////////////////////
                        ORACLE SANITY
    //////////////////////////////////////////////////////////////*/

    /// @notice No position, no value: an unrelated address cannot inflate NAV.
    function test_Oracle_ZeroForUnrelatedAccount() public view {
        address stranger = address(0xDEAD);
        console2.log("  stranger NAV:", oracle.getTVLByOwnerOfShares(NEST_VAULT, stranger));
        assertEq(oracle.getTVLByOwnerOfShares(NEST_VAULT, stranger), 0, "no position, no value");
        (uint256 held, uint256 pending, uint256 claimable,,) = oracle.getAsyncStateBreakdown(NEST_VAULT, stranger);
        assertEq(held + pending + claimable, 0, "every component zero");
    }

    /// @notice Rate, TVL and decimals stay readable on live Arc state. This is what the VN consumes.
    function test_Oracle_ReadsLiveRateAndTvl() public view {
        console2.log("  live PPS:", oracle.getPricePerShare(NEST_VAULT));
        console2.log("  vault TVL:", oracle.getTVL(NEST_VAULT));
        console2.log("  share decimals:", oracle.decimals(NEST_VAULT));
        assertEq(oracle.getPricePerShare(NEST_VAULT), INestVault(NEST_VAULT).convertToAssets(1e6), "rate matches");
        assertGt(oracle.getTVL(NEST_VAULT), 0, "vault TVL readable");
        assertEq(oracle.decimals(NEST_VAULT), 6, "nOPAL is 6 dp");
    }

    /// @notice Claimed USDC is actually spendable, which is what a Morpho repayment needs.
    function test_ClaimedUsdc_IsSpendable() public {
        _approveAndRequest(SHARES);
        _fulfil(SHARES);
        _exec1(REDEEM_HOOK, _redeemData(SHARES));

        uint256 held = IERC20(ARC_USDC).balanceOf(strategy);
        console2.log("  claimed USDC available to repay:", held);
        assertGt(held, 0, "claim landed");
        address sink = makeAddr("morphoRepaymentSink");
        vm.prank(strategy);
        IERC20(ARC_USDC).transfer(sink, held);
        assertEq(IERC20(ARC_USDC).balanceOf(sink), held, "claimed USDC can be moved onward");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "and leaves the Strategy");
    }

    /*//////////////////////////////////////////////////////////////
                             HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev One line of Strategy state, so a `-vv` run reads as evidence rather than just PASS lines.
    function _snap(string memory tag) internal view {
        console2.log(
            string.concat("  ", tag, " | nOPAL / pending / claimable:"),
            IERC20(NOPAL).balanceOf(strategy),
            INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy),
            INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy)
        );
    }

    /// @dev USDC held by the Strategy, the only balance that can fund a Morpho repayment.
    function _snapUsdc(string memory tag) internal view {
        console2.log(
            string.concat("  ", tag, " | strategy USDC / maxWithdraw:"),
            IERC20(ARC_USDC).balanceOf(strategy),
            INestVault(NEST_VAULT).maxWithdraw(strategy)
        );
    }

    /// @dev Arc USDC is the gas token behind a facade whose transfer path a forked EVM cannot execute.
    /// @dev Etch a plain ERC-20 so the payout leg runs. Nothing else about the vault changes.
    function _substituteUsdc() internal {
        assertEq(INestVault(NEST_VAULT).asset(), ARC_USDC, "fixture drift: vault asset is not Arc USDC");
        vm.etch(ARC_USDC, address(new ArcUsdcStandIn()).code);
        // Nest pays redemptions out of the BoringVault's USDC
        deal(ARC_USDC, NOPAL, 10_000_000e6);
    }

    /// @dev Overrides the PPS the vault reads. The accountant's rate is the vault's `convertToAssets(1e6)`.
    function _setMark(uint256 ratePerShare) internal {
        vm.mockCall(
            NEST_ACCOUNTANT, abi.encodeWithSignature("getRateInQuoteSafe(address)", ARC_USDC), abi.encode(ratePerShare)
        );
        assertEq(INestVault(NEST_VAULT).convertToAssets(1e6), ratePerShare, "mark override did not take");
        console2.log("  mark set (PPS 6dp):", ratePerShare);
    }

    /// @dev Assets for `shares` at `ratePerShare`, both 6 dp.
    function _assets(uint256 shares, uint256 ratePerShare) internal pure returns (uint256) {
        return (shares * ratePerShare) / 1e6;
    }

    /// @dev Role-gated to the Safe Nest's RolesAuthority approves.
    function _fulfil(uint256 shares) internal {
        console2.log("  Nest fulfils shares:", shares);
        vm.prank(NEST_FULFILLER);
        INestVault(NEST_VAULT).fulfillRedeem(strategy, shares);
        _snap("after fulfil ");
        _snapUsdc("after fulfil ");
    }

    function _approveAndRequest(uint256 shares) internal returns (ExecutionReturnData memory) {
        address[] memory hooks = new address[](2);
        hooks[0] = APPROVE_ERC20_HOOK;
        hooks[1] = REQUEST_REDEEM_HOOK;
        bytes[] memory datas = new bytes[](2);
        datas[0] = _approveData(shares);
        datas[1] = _requestRedeemData(shares);
        console2.log("  approve+request shares:", shares);
        ExecutionReturnData memory ret = _exec(hooks, datas);
        _snap("after request");
        return ret;
    }

    /// @dev ApproveERC20Hook: token(52) spender(72) amount(92) usePrevHookAmount(124)
    function _approveData(uint256 amount) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), bytes20(0), NOPAL, NEST_VAULT, amount, false);
    }

    /// @dev NONACCOUNTING hook: header slot 0 is an unused placeholder.
    function _requestRedeemData(uint256 shares) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), NEST_VAULT, shares, false);
    }

    /// @dev OUTFLOW hook: header slot 0 is the yield-source oracle id.
    function _redeemData(uint256 shares) internal view returns (bytes memory) {
        return abi.encodePacked(oracleId, NEST_VAULT, shares, false);
    }

    /// @dev CancelRedeemRequest7540Hook: placeholder(32) + yieldSource(20) only.
    function _cancelData() internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), NEST_VAULT);
    }

    function _exec1(address hook, bytes memory data) internal returns (ExecutionReturnData memory) {
        address[] memory hooks = new address[](1);
        hooks[0] = hook;
        bytes[] memory datas = new bytes[](1);
        datas[0] = data;
        console2.log("  exec hook:", _hookName(hook));
        ExecutionReturnData memory ret = _exec(hooks, datas);
        console2.log("    userOp failed:", _sawUserOpRevert(ret));
        _snap("after exec  ");
        _snapUsdc("after exec  ");
        return ret;
    }

    /// @dev Readable name for the deployed hook under test.
    function _hookName(address hook) internal pure returns (string memory) {
        if (hook == REQUEST_REDEEM_HOOK) return "RequestRedeem7540VaultHook";
        if (hook == REDEEM_HOOK) return "Redeem7540VaultHook";
        if (hook == WITHDRAW_HOOK) return "Withdraw7540VaultHook";
        if (hook == CANCEL_REDEEM_HOOK) return "CancelRedeemRequest7540Hook";
        if (hook == APPROVE_ERC20_HOOK) return "ApproveERC20Hook";
        return "unknown";
    }

    function _exec(address[] memory hooks, bytes[] memory datas) internal returns (ExecutionReturnData memory) {
        ISuperExecutor.ExecutorEntry memory entry =
            ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: datas });
        UserOpData memory userOpData = _getExecOps(instance, superExecutor, abi.encode(entry));
        return executeOpsThroughPaymaster(userOpData, superNativePaymaster, 1e18);
    }

    /// @dev Reverted with a blob containing this 4-byte selector.
    function _revertedWithSelector(ExecutionReturnData memory ret, bytes4 sel) internal pure returns (bool) {
        bytes32 topic = keccak256("UserOperationRevertReason(bytes32,address,uint256,bytes)");
        for (uint256 i; i < ret.logs.length; ++i) {
            if (ret.logs[i].topics.length == 0 || ret.logs[i].topics[0] != topic) continue;
            bytes memory blob = ret.logs[i].data;
            for (uint256 j; j + 4 <= blob.length; ++j) {
                if (blob[j] == sel[0] && blob[j + 1] == sel[1] && blob[j + 2] == sel[2] && blob[j + 3] == sel[3]) {
                    return true;
                }
            }
        }
        return false;
    }

    /// @dev Reverted AND the blob contains `needle`, so a test cannot pass on an unrelated failure.
    function _revertedWith(ExecutionReturnData memory ret, string memory needle) internal pure returns (bool) {
        bytes32 topic = keccak256("UserOperationRevertReason(bytes32,address,uint256,bytes)");
        bytes memory n = bytes(needle);
        for (uint256 i; i < ret.logs.length; ++i) {
            if (ret.logs[i].topics.length == 0 || ret.logs[i].topics[0] != topic) continue;
            bytes memory blob = ret.logs[i].data;
            for (uint256 j; j + n.length <= blob.length; ++j) {
                bool hit = true;
                for (uint256 k; k < n.length; ++k) {
                    if (blob[j + k] != n[k]) hit = false;
                    break;
                }
                if (hit) return true;
            }
        }
        return false;
    }

    /// @dev Reads the EntryPoint's `success` flag, not the revert-reason event.
    /// @dev An empty revert, e.g. calling a function the target lacks, emits no reason event at all.
    function _sawUserOpRevert(ExecutionReturnData memory ret) internal pure returns (bool) {
        bytes32 opEvent = keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        for (uint256 i; i < ret.logs.length; ++i) {
            if (ret.logs[i].topics.length == 0 || ret.logs[i].topics[0] != opEvent) continue;
            // data = (nonce, success, actualGasCost, actualGasUsed)
            (, bool success,,) = abi.decode(ret.logs[i].data, (uint256, bool, uint256, uint256));
            if (!success) return true;
        }
        return false;
    }
}
