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
import { ApproveAndDepositNestVaultHook } from "../../src/hooks/vaults/nest/ApproveAndDepositNestVaultHook.sol";
import { UpdateRedeemNestVaultHook } from "../../src/hooks/vaults/nest/UpdateRedeemNestVaultHook.sol";
import { INestComplianceProxy } from "../../src/vendor/vaults/nest/INestComplianceProxy.sol";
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

/// @dev The Predicate registry behind Nest's compliance gate. Unverified on Arc: the `Statement` shape was read
///      off a trace of `validateAttestation`, and `hashStatementWithExpiry` returns the exact digest the registry
///      hands to `ecrecover` (checked against the trace at the pinned block).
interface IPredicateRegistryLike {
    struct Statement {
        string uuid;
        address msgSender;
        address target;
        uint256 msgValue;
        bytes encodedSigAndArgs;
        string policy;
        uint256 expiration;
    }

    function hashStatementWithExpiry(Statement calldata statement) external view returns (bytes32);
    function getPolicyID(address client) external view returns (string memory);
    function registerAttester(address attester) external;
    function isAttesterRegistered(address attester) external view returns (bool);
    function owner() external view returns (address);
}

interface INestVault {
    function fulfillRedeem(address owner, uint256 shares) external;
    function updateRedeem(uint256 shares, address controller, address owner) external;
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256);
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
/// @dev The two Nest-specific hooks, deposit and update-redeem, are not deployed on Arc yet and are created here.
contract NestNopalAsyncRedeemArcFork is Helpers, RhinestoneModuleKit, InternalHelpers {
    using ModuleKitHelpers for AccountInstance;

    /// @dev The shape of the blob Nest's compliance API returns, as decoded from live deposits.
    struct Attestation {
        string uuid;
        uint256 expiration;
        address attester;
        bytes signature;
    }

    uint256 internal constant ARC_FORK_BLOCK = 34_600_000;

    // ── live Nest nOPAL stack on Arc (chain 5042)
    // ───────────────────────────────
    address internal constant NEST_VAULT = 0xD258029cF5a177e3306E09Fbea63424543a505c0; // USDC entrypoint, ERC-7540
    address internal constant NOPAL = 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165; // BoringVault + share token
    address internal constant ARC_USDC = 0x3600000000000000000000000000000000000000; // native-USDC facade
    address internal constant NOPAL_WHALE = 0xEfdD463EE1081f17Cd3A23D2D947c5cD09a1DE76; // ~244k nOPAL
    address internal constant NEST_FULFILLER = 0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7; // authority-approved
    address internal constant NEST_ACCOUNTANT = 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e; // supplies the PPS
    address internal constant NEST_COMPLIANCE_PROXY = 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1; // deposit gate
    address internal constant PREDICATE_REGISTRY = 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E; // checks attestations
    address internal constant NEST_ATTESTER = 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7;
    bytes4 internal constant VALIDATE_ATTESTATION = 0x244ddbb3; // the registry's verdict, the only thing stubbed
    address internal constant PREDICATE_GATE = 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef; // proxy -> gate -> registry
    bytes4 internal constant ECDSA_INVALID_SIGNATURE = 0xf645eedf; // OZ `ECDSAInvalidSignature()`

    // ── deployed Superform contracts on Arc
    // ─────────────────────────────────────
    address internal constant APPROVE_ERC20_HOOK = 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4;
    address internal constant REQUEST_REDEEM_HOOK = 0x343Cd015339Be39d62d220313654600BbC24cd08;
    address internal constant REDEEM_HOOK = 0xAaBdD86B2cE655422F319C22765e26CfA6873943;
    address internal constant DEPLOYED_7540_ORACLE = 0x24aEEB728814aF79aD57305Bec5E328DC10341a0;
    address internal constant WITHDRAW_HOOK = 0xdd4d3e33a2231f4062E1c7df0991BaE09b069E4e;
    address internal constant CANCEL_REDEEM_HOOK = 0x60Fd46210DACA64d91b6bc6d6566238723514c8B;

    bytes32 internal constant ORACLE_SALT = bytes32("ERC7540YieldSourceOracle");
    bytes32 internal constant FEE_ORACLE_SALT = bytes32("ERC7540YieldSourceOracle-fee");
    uint256 internal constant FEE_BPS = 1000; // 10% performance fee, used by the fee test only
    string internal constant ATTESTATION_UUID = "0a1b2c3d-0000-4000-8000-00000000abcd";
    uint256 internal constant SHARES = 1000e6; // 1,000 nOPAL (6 dp)
    uint256 internal constant DEPOSIT = 1000e6; // 1,000 USDC (6 dp)

    AccountInstance internal instance;
    address internal strategy;
    ISuperExecutor internal superExecutor;
    ISuperLedgerConfiguration internal ledgerConfig;
    SuperLedger internal ledger;
    ISuperNativePaymaster internal superNativePaymaster;
    ERC7540YieldSourceOracle internal oracle;
    bytes32 internal oracleId;
    ApproveAndDepositNestVaultHook internal depositHook;
    UpdateRedeemNestVaultHook internal updateRedeemHook;

    function setUp() public {
        vm.createSelectFork(vm.envString("ARC_RPC_URL"), ARC_FORK_BLOCK);
        _substituteUsdc();

        // fail loudly if the deployed addresses are not on this fork
        assertGt(APPROVE_ERC20_HOOK.code.length, 0, "ApproveERC20Hook missing on Arc");
        assertGt(REQUEST_REDEEM_HOOK.code.length, 0, "RequestRedeem7540VaultHook missing on Arc");
        assertGt(REDEEM_HOOK.code.length, 0, "Redeem7540VaultHook missing on Arc");
        assertGt(DEPLOYED_7540_ORACLE.code.length, 0, "ERC7540YieldSourceOracle missing on Arc");
        assertGt(NEST_COMPLIANCE_PROXY.code.length, 0, "Nest ComplianceProxy missing on Arc");
        assertGt(PREDICATE_REGISTRY.code.length, 0, "Predicate registry missing on Arc");
        oracle = ERC7540YieldSourceOracle(DEPLOYED_7540_ORACLE);

        depositHook = new ApproveAndDepositNestVaultHook();
        updateRedeemHook = new UpdateRedeemNestVaultHook();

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

    /// @notice A fresh user op with the same payload accumulates: pending becomes twice the intended size.
    /// @dev Not replay of the original op, the 4337 nonce blocks that. This is the OMS rebuilding the same
    ///      intent, which is a new valid request Nest sums in.
    /// @dev So an uncertain submission must be reconciled against the original receipt before retrying.
    function test_FreshUserOpWithSamePayload_Accumulates() public {
        _approveAndRequest(SHARES / 2);
        uint256 intended = INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy);

        _approveAndRequest(SHARES / 2); // same payload, fresh op, as a blind rebuild would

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
          CANCELLATION: THE GENERIC HOOK IS NOT REUSABLE
    //////////////////////////////////////////////////////////////*/

    /// @notice `CancelRedeemRequest7540Hook` does not work: Nest implements no `cancelRedeemRequest`.
    /// @dev It reverts with empty returndata. Nest uses `updateRedeem(0, …)`, which no generic hook emits.
    /// @dev `UpdateRedeemNestVaultHook` is the Nest-specific cancel path, covered further down.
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
    /// @dev The raw vault call, as a baseline for the hook tests below.
    function test_NestNativeCancel_ReturnsShares() public {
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
            UPDATE REDEEM: THE NEST-SPECIFIC RESIZE AND CANCEL
    //////////////////////////////////////////////////////////////*/

    /// @notice Cancel through the hook returns every pending share to the Strategy.
    function test_UpdateRedeem_CancelToZero_ReturnsAllShares() public {
        _approveAndRequest(SHARES);

        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(0, 0));
        assertFalse(_sawUserOpRevert(ret), "cancel must not revert");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "request withdrawn");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "shares returned to the Strategy");
        assertEq(IERC20(NOPAL).balanceOf(NEST_VAULT), 0, "nothing left in escrow");
    }

    /// @notice A resize sets the new pending total and returns the difference at once.
    function test_UpdateRedeem_ResizeDown_ReturnsTheDelta() public {
        _approveAndRequest(SHARES);

        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(400e6, SHARES));
        assertFalse(_sawUserOpRevert(ret), "resize must not revert");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 400e6, "pending is the new total");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 600e6, "the difference is back with the Strategy");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 0, "nothing became claimable");
    }

    /// @notice The fresh-op double booking, undone: 2 x 500 pending 1,000, resized back to the intended 500.
    function test_UpdateRedeem_UndoesAnAccumulatedRequest() public {
        _approveAndRequest(SHARES / 2);
        _approveAndRequest(SHARES / 2);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "precondition: doubled");

        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(SHARES / 2, SHARES));
        _assertOpSucceeded(ret, "the resize");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES / 2, "back to the intended size");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES / 2, "the excess is returned");
    }

    /// @notice A fill lands before the resize: the stale intent is refused, the reconciled one reduces only the
    ///         remaining pending shares and leaves the claimable amount exactly as it was.
    /// @dev 1,000 requested, intent "exit 500 in total", Nest fulfils 400 first. Sized against the old pending,
    ///      `updateRedeem(500)` would leave 500 pending on top of 400 claimable, a 900 exit. Nest accepts that
    ///      call, so the hook is what refuses it.
    function test_UpdateRedeem_PartialFillBeforeResize() public {
        _approveAndRequest(SHARES);
        _fulfil(400e6);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 600e6, "precondition: 600 pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 400e6, "precondition: 400 claimable");
        uint256 claimableAssets = INestVault(NEST_VAULT).maxWithdraw(strategy);
        assertGt(claimableAssets, 0, "precondition: the fill is claimable in assets");

        // Nest itself takes the stale target; shown on a snapshot so the state below is untouched
        uint256 snapshot = vm.snapshotState();
        vm.prank(strategy);
        INestVault(NEST_VAULT).updateRedeem(500e6, strategy, strategy);
        assertEq(
            INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy) + INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy),
            900e6,
            "unguarded, the stale target exits 900 instead of 500"
        );
        vm.revertToState(snapshot);

        // the same stale intent through the hook is refused and nothing moves
        ExecutionReturnData memory stale = _exec1(address(updateRedeemHook), _updateRedeemData(500e6, SHARES));
        assertTrue(
            _revertedWithSelector(stale, UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector),
            "expected PENDING_REDEEM_MISMATCH"
        );
        // the arguments too: live pending first, the stale expectation second
        assertEq(
            _revertReason(stale),
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, 600e6, 1000e6),
            "PENDING_REDEEM_MISMATCH(pending 600, expected 1000)"
        );
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 600e6, "pending untouched by the stale op");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "no shares returned by the stale op");

        // reconciled: 400 already exits, so 100 more pending keeps the total at 500
        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(100e6, 600e6, 400e6));
        assertFalse(_sawUserOpRevert(ret), "reconciled resize must not revert");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 100e6, "only pending was reduced");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 400e6, "claimable shares unchanged");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), claimableAssets, "claimable assets unchanged");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 500e6, "500 shares returned");

        // and the fill is still fully claimable afterwards
        uint256 usdcBefore = IERC20(ARC_USDC).balanceOf(strategy);
        _exec1(REDEEM_HOOK, _redeemData(400e6));
        assertApproxEqAbs(
            IERC20(ARC_USDC).balanceOf(strategy) - usdcBefore, claimableAssets, 1, "the fill pays out in full"
        );
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 100e6, "the resized request stays open");
    }

    /// @notice A cancel after a partial fill returns what is still pending and leaves the fill claimable.
    /// @dev A cancel does not need the pending amount it was sized against, so a stale value does not block it.
    function test_UpdateRedeem_CancelAfterPartialFill_LeavesClaimable() public {
        _approveAndRequest(SHARES);
        _fulfil(400e6);
        uint256 claimableAssets = INestVault(NEST_VAULT).maxWithdraw(strategy);

        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(0, SHARES));
        assertFalse(_sawUserOpRevert(ret), "cancel must not revert");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "nothing pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 400e6, "claimable shares unchanged");
        assertEq(INestVault(NEST_VAULT).maxWithdraw(strategy), claimableAssets, "claimable assets unchanged");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 600e6, "the unfilled 600 returned");
    }

    /// @notice The hook refuses a target that is not a reduction, and an op with nothing pending.
    function test_UpdateRedeem_RefusesIncreaseNoOpAndNothingPending() public {
        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(0, 0));
        assertTrue(
            _revertedWithSelector(ret, UpdateRedeemNestVaultHook.NO_PENDING_REDEEM.selector), "expected NO_PENDING_REDEEM"
        );

        _approveAndRequest(SHARES / 2);

        ret = _exec1(address(updateRedeemHook), _updateRedeemData(SHARES, SHARES / 2));
        assertTrue(_revertedWithSelector(ret, BaseHook.AMOUNT_NOT_VALID.selector), "an increase is refused");

        ret = _exec1(address(updateRedeemHook), _updateRedeemData(SHARES / 2, SHARES / 2));
        assertTrue(_revertedWithSelector(ret, BaseHook.AMOUNT_NOT_VALID.selector), "the same value is refused");

        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES / 2, "request unchanged");
    }

    /// @notice Any nOPAL holder can add to the Strategy's pending request, and that does not block a resize
    ///         signed against the old pending: the guard only refuses a fall in pending.
    /// @dev Nest lets a share holder call `requestRedeem(shares, controller, owner)` naming another controller.
    ///      The extra unit is returned to the Strategy with the reduction, so the griefer only loses it.
    function test_UpdateRedeem_ThirdPartyDustDoesNotBlockResize() public {
        _approveAndRequest(SHARES);
        uint256 whaleBefore = IERC20(NOPAL).balanceOf(NOPAL_WHALE);

        vm.startPrank(NOPAL_WHALE);
        IERC20(NOPAL).approve(NEST_VAULT, 1);
        INestVault(NEST_VAULT).requestRedeem(1, strategy, NOPAL_WHALE);
        vm.stopPrank();
        _snap("after a third party adds 1 unit");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES + 1, "Strategy pending rose by 1");
        assertEq(IERC20(NOPAL).balanceOf(NOPAL_WHALE), whaleBefore - 1, "paid for by the third party");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, NOPAL_WHALE), 0, "and not pending for the third party");

        // the resize signed against the pre-dust pending goes through
        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(400e6, SHARES));
        _assertOpSucceeded(ret, "the resize signed before the dust");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 400e6, "pending is the signed total");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 600e6 + 1, "the reduction and the dust are returned");
        assertEq(updateRedeemHook.getOutAmount(strategy), 600e6 + 1, "and the hook reports all of it");
        assertEq(IERC20(NOPAL).balanceOf(NOPAL_WHALE), whaleBefore - 1, "the third party does not get it back");

        // a cancel is unaffected as well
        ret = _exec1(address(updateRedeemHook), _updateRedeemData(0, 0));
        _assertOpSucceeded(ret, "the cancel");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "request withdrawn");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES + 1, "the Strategy has its shares and the dust");
    }

    /// @notice A fill followed by a new request that lands on the same pending number is caught by the
    ///         claimable check.
    /// @dev 1,000 requested and the intent "leave 500 pending" signed against it, a 500 exit in total. Nest
    ///      fills 400, the Strategy requests 400 more, pending is 1,000 again. Unguarded, the stale resize would
    ///      leave 500 pending on top of 400 claimable, a 900 exit. Claimable moved from 0 to 400, so it is refused.
    function test_UpdateRedeem_FillThenReRequestToTheSamePending_IsRefused() public {
        _approveAndRequest(SHARES);
        _fulfil(400e6);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 600e6, "precondition: 600 pending");

        vm.prank(NOPAL_WHALE);
        IERC20(NOPAL).transfer(strategy, 400e6);
        _assertOpSucceeded(_approveAndRequest(400e6), "the second request");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "pending is back at 1,000");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 400e6, "with 400 already claimable");

        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(500e6, SHARES, 0));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.CLAIMABLE_REDEEM_MISMATCH.selector, 400e6, 0),
            "CLAIMABLE_REDEEM_MISMATCH(claimable 400, expected 0)"
        );
        assertTrue(_sawUserOpRevert(ret), "the stale resize failed");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "pending untouched");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "nothing returned");

        // reconciled against both values: 400 already exits, so 100 left pending is a 500 exit in total
        ret = _exec1(address(updateRedeemHook), _updateRedeemData(100e6, SHARES, 400e6));
        _assertOpSucceeded(ret, "the reconciled resize");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 100e6, "100 left pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 400e6, "400 still claimable");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 900e6, "900 returned");
    }

    /// @notice The hook's out amount chains: cancel, approve and request again in one user op, the last two
    ///         sized by `usePrevHookAmount`.
    /// @dev `ApproveERC20Hook` is PASSTHROUGH when its flag is set, so the cancel's out amount reaches the
    ///      request through it. Both downstream amount fields are zero: only the piped value can size them.
    /// @dev The Strategy holds 500 extra nOPAL, so a request sized by its balance would be 1,500, not 1,000.
    function test_UpdateRedeem_CancelOutputChainsIntoApproveAndRequest() public {
        _approveAndRequest(SHARES);
        vm.prank(NOPAL_WHALE);
        IERC20(NOPAL).transfer(strategy, 500e6);

        address[] memory hooks = new address[](3);
        hooks[0] = address(updateRedeemHook);
        hooks[1] = APPROVE_ERC20_HOOK;
        hooks[2] = REQUEST_REDEEM_HOOK;
        bytes[] memory datas = new bytes[](3);
        datas[0] = _updateRedeemData(0, 0);
        datas[1] = abi.encodePacked(bytes32(0), bytes20(0), NOPAL, NEST_VAULT, uint256(0), true);
        datas[2] = abi.encodePacked(bytes32(0), NEST_VAULT, uint256(0), true);

        // a cancel followed by an equal request leaves pending where it was, so pin the calls themselves
        vm.expectCall(NEST_VAULT, abi.encodeCall(INestVault.updateRedeem, (0, strategy, strategy)), 1);
        vm.expectCall(NOPAL, abi.encodeCall(IERC20.approve, (NEST_VAULT, SHARES)), 1);
        vm.expectCall(NEST_VAULT, abi.encodeCall(INestVault.requestRedeem, (SHARES, strategy, strategy)), 1);
        console2.log("  cancel -> approve(prev) -> request(prev)");
        ExecutionReturnData memory ret = _exec(hooks, datas);
        _assertOpSucceeded(ret, "cancel, approve, request");
        _snap("after chain  ");

        assertEq(updateRedeemHook.getOutAmount(strategy), SHARES, "the cancel reported the shares it returned");
        assertEq(
            INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "new pending is exactly what it returned"
        );
        assertEq(IERC20(NOPAL).balanceOf(strategy), 500e6, "the extra 500 were not swept into the request");
        assertEq(IERC20(NOPAL).allowance(strategy, NEST_VAULT), 0, "the piped allowance was consumed exactly");
    }

    /// @notice Two update hooks in one user op: the second is built against the pending the first left.
    /// @dev First, a second resize still signed against 1,000 is refused with the live 400, and the op is
    ///      atomic so the first resize is undone too. Then resize to 400 followed by a cancel: the cancel
    ///      returns the remaining 400, and everything is back with the Strategy.
    function test_UpdateRedeem_TwoUpdatesInOneOp_SecondSeesTheNewPending() public {
        _approveAndRequest(SHARES);

        address[] memory hooks = new address[](2);
        hooks[0] = address(updateRedeemHook);
        hooks[1] = address(updateRedeemHook);
        bytes[] memory datas = new bytes[](2);
        datas[0] = _updateRedeemData(400e6, SHARES);
        datas[1] = _updateRedeemData(100e6, SHARES); // stale: pending is 400 by the time this one is built

        console2.log("  resize(400, expected 1000) -> resize(100, expected 1000)");
        ExecutionReturnData memory ret = _exec(hooks, datas);
        assertEq(
            _revertReason(ret),
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, 400e6, SHARES),
            "the second hook saw pending 400, not 1,000"
        );
        assertTrue(_sawUserOpRevert(ret), "the op failed");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "and the first resize was undone");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "nothing returned");

        datas[1] = _updateRedeemData(0, 0);
        vm.expectCall(NEST_VAULT, abi.encodeCall(INestVault.updateRedeem, (400e6, strategy, strategy)), 1);
        vm.expectCall(NEST_VAULT, abi.encodeCall(INestVault.updateRedeem, (0, strategy, strategy)), 1);
        console2.log("  resize(400, expected 1000) -> cancel");
        ret = _exec(hooks, datas);
        _assertOpSucceeded(ret, "resize then cancel");
        _snap("after resize + cancel");

        assertEq(updateRedeemHook.getOutAmount(strategy), 400e6, "the cancel returned the 400 the resize left");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "nothing pending");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "everything is back with the Strategy");
        assertEq(IERC20(NOPAL).balanceOf(NEST_VAULT), 0, "nothing left in escrow");
    }

    /// @notice Controller and owner are the account: the leaf carries the vault only.
    function test_UpdateRedeem_Inspect_CommitsTheNestVault() public view {
        assertEq(updateRedeemHook.inspect(_updateRedeemData(400e6, SHARES)), abi.encodePacked(NEST_VAULT));
        assertEq(_updateRedeemData(400e6, SHARES).length, 148, "no controller or owner field");
    }

    /// @notice A partial claim between sizing and execution lowers the live claimable, so the resize is refused
    ///         by the claimable check; one sized against the post-claim state goes through.
    /// @dev Confirms on the live vault that claiming through `Redeem7540VaultHook` lowers
    ///      `claimableRedeemRequest`, which the guard relies on.
    function test_UpdateRedeem_PartialClaimBeforeResize_IsRefusedByClaimable() public {
        _approveAndRequest(SHARES);
        _fulfil(400e6);
        // the intent is sized here: 600 pending, 400 claimable, leave 100 pending

        _assertOpSucceeded(_exec1(REDEEM_HOOK, _redeemData(200e6)), "the partial claim");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 200e6, "the claim lowered claimable");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 600e6, "and left pending alone");

        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(100e6, 600e6, 400e6));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.CLAIMABLE_REDEEM_MISMATCH.selector, 200e6, 400e6),
            "CLAIMABLE_REDEEM_MISMATCH(claimable 200, expected 400)"
        );
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 600e6, "pending untouched");

        ret = _exec1(address(updateRedeemHook), _updateRedeemData(100e6, 600e6, 200e6));
        _assertOpSucceeded(ret, "the resize sized after the claim");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 100e6, "100 left pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 200e6, "claimable unchanged");
        assertEq(IERC20(NOPAL).balanceOf(strategy) - nopalBefore, 500e6, "500 returned");
        assertEq(updateRedeemHook.getOutAmount(strategy), 500e6, "and reported");
    }

    /// @notice Third-party dust and a fill together: the fill is still caught, and a resize reconciled against
    ///         the fill (but not the dust) goes through and returns the dust as well.
    function test_UpdateRedeem_DustAndFill_FillIsCaught_DustIsReturned() public {
        _approveAndRequest(SHARES);
        vm.startPrank(NOPAL_WHALE);
        IERC20(NOPAL).approve(NEST_VAULT, 1);
        INestVault(NEST_VAULT).requestRedeem(1, strategy, NOPAL_WHALE);
        vm.stopPrank();
        _fulfil(400e6);
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 600e6 + 1, "precondition: 600 + dust");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 400e6, "precondition: 400 claimable");

        // sized before the fill: the dust does not hide it
        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(500e6, SHARES, 0));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.PENDING_REDEEM_MISMATCH.selector, 600e6 + 1, SHARES),
            "PENDING_REDEEM_MISMATCH(pending 600 + 1, expected 1000)"
        );

        // sized after the fill, before the dust
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        ret = _exec1(address(updateRedeemHook), _updateRedeemData(100e6, 600e6, 400e6));
        _assertOpSucceeded(ret, "the reconciled resize");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 100e6, "100 left pending");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 400e6, "claimable unchanged");
        assertEq(IERC20(NOPAL).balanceOf(strategy) - nopalBefore, 500e6 + 1, "500 and the dust returned");
    }

    /// @notice Data in the pre-fix 116-byte layout is refused through the executor before anything moves
    function test_UpdateRedeem_OldLayoutData_IsRefused() public {
        _approveAndRequest(SHARES);

        bytes memory old = abi.encodePacked(bytes32(0), NEST_VAULT, uint256(400e6), SHARES);
        assertEq(old.length, 116);
        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), old);
        assertEq(
            _revertReason(ret),
            abi.encodeWithSelector(UpdateRedeemNestVaultHook.INVALID_DATA_LENGTH.selector),
            "INVALID_DATA_LENGTH"
        );
        assertTrue(_sawUserOpRevert(ret), "the op failed");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), SHARES, "pending untouched");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "nothing returned");
    }

    /// @notice Pending that a third party created for the Strategy, with no request of its own, can be cancelled
    ///         by the Strategy, and the shares land with the Strategy, not back with the third party.
    /// @dev The hook is NONACCOUNTING, so the shares arrive without a ledger entry.
    function test_UpdateRedeem_StrangerOnlyPending_CancelSendsTheSharesToTheStrategy() public {
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "precondition: nothing pending");
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        uint256 whaleBefore = IERC20(NOPAL).balanceOf(NOPAL_WHALE);

        vm.startPrank(NOPAL_WHALE);
        IERC20(NOPAL).approve(NEST_VAULT, 50e6);
        INestVault(NEST_VAULT).requestRedeem(50e6, strategy, NOPAL_WHALE);
        vm.stopPrank();
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 50e6, "pending for the Strategy");

        ExecutionReturnData memory ret = _exec1(address(updateRedeemHook), _updateRedeemData(0, 0));
        _assertOpSucceeded(ret, "the cancel");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "request withdrawn");
        assertEq(IERC20(NOPAL).balanceOf(strategy) - nopalBefore, 50e6, "the shares land with the Strategy");
        assertEq(IERC20(NOPAL).balanceOf(NOPAL_WHALE), whaleBefore - 50e6, "not back with the third party");
        assertEq(updateRedeemHook.getOutAmount(strategy), 50e6, "and the hook reports them");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "nothing booked");
    }

    /*//////////////////////////////////////////////////////////////
               DEPOSIT THROUGH THE COMPLIANCE PROXY
    //////////////////////////////////////////////////////////////*/

    /// @notice The deposit runs through the live proxy and mints nOPAL straight to the Strategy.
    /// @dev Only the Predicate registry's verdict is stubbed. See `_acceptAttestation`.
    /// @dev The calldata the account sends is pinned, and the registry must actually be consulted: if it were
    ///      not, the stub would not be what lets the deposit through and the test would prove nothing.
    /// @dev The ledger is the durable check of the hook's out amount: the executor books exactly
    ///      `getOutAmount` under the key `extractYieldSource()` gives. The direct `getOutAmount` read works
    ///      only because a Foundry test is one transaction, so transient storage outlives the user op.
    function test_Deposit_ThroughProxy_MintsNopalToStrategy() public {
        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        uint256 vaultUsdcBefore = IERC20(ARC_USDC).balanceOf(NOPAL);
        bytes memory blob = _attestation();

        // approve(0), approve(amount), deposit, approve(0): spender is the proxy, the vault is only an argument
        vm.expectCall(ARC_USDC, abi.encodeCall(IERC20.approve, (NEST_COMPLIANCE_PROXY, DEPOSIT)), 1);
        vm.expectCall(ARC_USDC, abi.encodeCall(IERC20.approve, (NEST_COMPLIANCE_PROXY, 0)), 2);
        vm.expectCall(
            NEST_COMPLIANCE_PROXY,
            abi.encodeCall(INestComplianceProxy.deposit, (ARC_USDC, DEPOSIT, strategy, NEST_VAULT, blob)),
            1
        );
        vm.expectCall(PREDICATE_REGISTRY, abi.encodeWithSelector(VALIDATE_ATTESTATION));

        ExecutionReturnData memory ret = _exec1(address(depositHook), _depositData(address(0), DEPOSIT, blob));
        _assertOpSucceeded(ret, "the deposit");

        uint256 minted = IERC20(NOPAL).balanceOf(strategy) - nopalBefore;
        console2.log("  nOPAL minted for 1,000 USDC:", minted);
        assertGt(minted, 0, "nOPAL minted to the Strategy");
        assertLt(minted, DEPOSIT, "the live rate is above 1: a 1:1 mint would be a mocked vault");
        assertApproxEqAbs(
            INestVault(NEST_VAULT).convertToAssets(minted), DEPOSIT, 2, "minted at the vault rate, no deposit fee"
        );

        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "USDC left the Strategy");
        assertEq(IERC20(ARC_USDC).balanceOf(NOPAL) - vaultUsdcBefore, DEPOSIT, "and reached the BoringVault");
        assertEq(IERC20(ARC_USDC).balanceOf(NEST_COMPLIANCE_PROXY), 0, "the proxy keeps nothing");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "proxy allowance reset");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_VAULT), 0, "the vault is never approved");

        // what the hook reported, and what the ledger booked from it
        console2.log(
            "  hook out amount / out token:", depositHook.getOutAmount(strategy), depositHook.getOutToken(strategy)
        );
        assertEq(depositHook.getOutAmount(strategy), minted, "out amount is the minted shares, not the USDC paid");
        assertEq(depositHook.getOutToken(strategy), NOPAL, "out token is the BoringVault share, not the Nest vault");
        _logLedger("after deposit");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "ledger shares under the Nest vault");
        assertEq(
            ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT),
            (minted * oracle.getPricePerShare(NEST_VAULT)) / 1e6,
            "cost basis is the minted shares at the oracle price"
        );
        assertApproxEqAbs(
            ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT), DEPOSIT, 2, "which is the USDC deposited"
        );
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_COMPLIANCE_PROXY), 0, "nothing keyed on the proxy");
        assertEq(ledger.usersAccumulatorShares(strategy, NOPAL), 0, "nothing keyed on the share token");
    }

    /// @notice Without an attestation the registry accepts, the live proxy refuses the deposit, and it is the
    ///         registry that refuses: the revert is `ECDSAInvalidSignature()` from the 65 zero-byte signature.
    /// @dev The control is the same op with only the registry's verdict stubbed. It goes through, so the
    ///      attestation is the one thing standing between this payload and a mint.
    function test_Deposit_WithoutValidAttestation_Reverts() public {
        deal(ARC_USDC, strategy, DEPOSIT);
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        bytes memory data = _depositData(address(0), DEPOSIT, _attestation());

        ExecutionReturnData memory ret = _exec1(address(depositHook), data);
        assertTrue(_sawUserOpRevert(ret), "an unsigned attestation must be refused");
        console2.log("  revert reason without a valid attestation:", vm.toString(_revertReason(ret)));
        assertEq(bytes4(keccak256("ECDSAInvalidSignature()")), ECDSA_INVALID_SIGNATURE, "selector constant");
        assertTrue(_revertedWithSelector(ret, ECDSA_INVALID_SIGNATURE), "must fail in the registry's signature check");
        assertEq(_revertReason(ret).length, 4, "bare custom error, no arguments");

        assertEq(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, "USDC did not move");
        assertEq(IERC20(NOPAL).balanceOf(strategy), nopalBefore, "nothing minted");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "no allowance left behind");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "nothing booked");

        // control: byte-identical hook data, registry verdict stubbed
        _acceptAttestation();
        ret = _exec1(address(depositHook), data);
        _assertOpSucceeded(ret, "the identical op with the verdict stubbed");
        assertGt(IERC20(NOPAL).balanceOf(strategy), nopalBefore, "control: the same payload mints");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "control: and the USDC is pulled");
    }

    /// @notice The attestation is checked before the USDC pull.
    /// @dev An unfunded Strategy with no stub fails on the signature, not on the transfer. With the verdict
    ///      stubbed the same unfunded op gets one step further and fails on the pull instead. So a missing
    ///      attestation can never be mistaken for a funding problem, and the other way round.
    function test_Deposit_AttestationIsCheckedBeforeTheUsdcPull() public {
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "precondition: the Strategy holds no USDC");
        bytes memory data = _depositData(address(0), DEPOSIT, _attestation());

        ExecutionReturnData memory ret = _exec1(address(depositHook), data);
        console2.log("  unfunded, no stub  :", vm.toString(_revertReason(ret)));
        assertTrue(_revertedWithSelector(ret, ECDSA_INVALID_SIGNATURE), "unfunded and unattested: signature first");
        assertFalse(_revertedWith(ret, "TRANSFER_FROM_FAILED"), "the pull was never reached");

        _acceptAttestation();
        ret = _exec1(address(depositHook), data);
        console2.log("  unfunded, with stub:", vm.toString(_revertReason(ret)));
        assertTrue(_revertedWith(ret, "TRANSFER_FROM_FAILED"), "past the attestation, the missing USDC is what fails");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "nothing minted either way");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "no allowance left behind");
    }

    /// @notice Past `ecrecover`: a well-formed signature over the registry's own digest, by a key that is not a
    ///         registered attester, is refused by the live registry. Nothing is stubbed in this test.
    /// @dev The digest comes from the registry's `hashStatementWithExpiry`, so the signature recovers to the
    ///      signer named in the blob. What fails is the attester registration, not the signature maths.
    /// @dev Two more refusals from the same live code: a signature that does not recover to the named attester,
    ///      and an expired statement.
    function test_Deposit_SignedByNonAttester_RefusedByLiveRegistry() public {
        deal(ARC_USDC, strategy, DEPOSIT);
        (address signer, uint256 key) = makeAddrAndKey("notANestAttester");
        assertFalse(
            IPredicateRegistryLike(PREDICATE_REGISTRY).isAttesterRegistered(signer), "precondition: not an attester"
        );
        assertTrue(
            IPredicateRegistryLike(PREDICATE_REGISTRY).isAttesterRegistered(NEST_ATTESTER),
            "precondition: Nest's attester is registered"
        );
        uint256 expiry = block.timestamp + 1 hours;

        // correctly signed, signer named as the attester
        ExecutionReturnData memory ret =
            _exec1(address(depositHook), _depositData(address(0), DEPOSIT, _signedAttestation(expiry, signer, key)));
        console2.log("  signed by a non-attester      :", _revertString(ret));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSignature(
                "Error(string)", "Predicate.validateAttestation: Attester is not a registered attester"
            ),
            "a valid signature from an unregistered key is refused"
        );

        // same signature, Nest's attester named: does not recover to it
        ret = _exec1(
            address(depositHook), _depositData(address(0), DEPOSIT, _signedAttestation(expiry, NEST_ATTESTER, key))
        );
        console2.log("  signer is not the named one   :", _revertString(ret));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSignature("Error(string)", "Predicate.validateAttestation: Invalid signature"),
            "naming the real attester does not help"
        );

        // correctly signed but already expired
        ret = _exec1(
            address(depositHook),
            _depositData(address(0), DEPOSIT, _signedAttestation(block.timestamp - 1, signer, key))
        );
        console2.log("  expired statement             :", _revertString(ret));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSignature("Error(string)", "Predicate.validateAttestation: attestation expired"),
            "expiry is enforced by the live registry"
        );

        assertEq(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, "USDC never moved");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "nothing minted");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "nothing booked");
    }

    /// @notice The whole deposit with nothing stubbed: the live registry validates the attestation itself.
    /// @dev The one fork-only step is the registry owner registering a test key as an attester, since Nest's
    ///      key is not available. Expiry, uuid, caller binding and the signature are then checked for real.
    /// @dev The second half shows the single-use rule the stub hides: the same blob cannot be used twice.
    function test_Deposit_LiveRegistryValidation_NoStub_AndSingleUse() public {
        (address attester, uint256 key) = makeAddrAndKey("forkOnlyAttester");
        vm.prank(IPredicateRegistryLike(PREDICATE_REGISTRY).owner());
        IPredicateRegistryLike(PREDICATE_REGISTRY).registerAttester(attester);
        assertTrue(IPredicateRegistryLike(PREDICATE_REGISTRY).isAttesterRegistered(attester), "attester registered");

        deal(ARC_USDC, strategy, 2 * DEPOSIT);
        bytes memory data =
            _depositData(address(0), DEPOSIT, _signedAttestation(block.timestamp + 1 hours, attester, key));

        ExecutionReturnData memory ret = _exec1(address(depositHook), data);
        _assertOpSucceeded(ret, "the deposit against the unstubbed registry");
        uint256 minted = IERC20(NOPAL).balanceOf(strategy) - SHARES;
        console2.log("  nOPAL minted with no stub:", minted);
        assertGt(minted, 0, "minted through the real compliance check");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "and booked");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, "one deposit pulled");

        // the same attestation again: single use
        ret = _exec1(address(depositHook), data);
        console2.log("  replaying the attestation:", _revertString(ret));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSignature("Error(string)", "Predicate.validateAttestation: statement UUID already used"),
            "an attestation is single use"
        );
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, "the replay pulled nothing");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "and booked nothing");
    }

    /// @notice What the stub does not hide: the proxy and the gate still decode the blob, so a malformed one
    ///         reverts even with the registry's verdict forced to true.
    /// @dev What it does hide: with the stub on, expiry, the attester, the uuid and the signature are not
    ///      checked at all. Tests using `_acceptAttestation` prove the deposit mechanics, not compliance.
    function test_Deposit_StubOn_MalformedBlobStillReverts() public {
        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();

        ExecutionReturnData memory ret = _exec1(address(depositHook), _depositData(address(0), DEPOSIT, hex"c0ffee"));
        assertTrue(_sawUserOpRevert(ret), "a blob that does not decode must fail");
        console2.log("  revert bytes for a malformed blob:", _revertReason(ret).length);
        assertEq(_revertReason(ret).length, 0, "an ABI decode failure: empty revert data");

        assertEq(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, "USDC did not move");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "nothing minted");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "no allowance left behind");

        // with the stub on, an expired attestation naming nobody passes: the stub is the whole compliance check
        bytes memory junk = abi.encode(
            Attestation({ uuid: "", expiration: block.timestamp - 1, attester: address(0), signature: "" })
        );
        ret = _exec1(address(depositHook), _depositData(address(0), DEPOSIT, junk));
        _assertOpSucceeded(ret, "a well-formed but meaningless attestation, stub on");
        assertGt(IERC20(NOPAL).balanceOf(strategy), SHARES, "the stub lets it mint");
    }

    /// @notice A zero deposit is refused by the hook with `AMOUNT_NOT_VALID`, and by nothing else.
    /// @dev The same zero amount sent straight to the live proxy succeeds and mints nothing, so the hook's
    ///      guard is the only one. Without it a zero would book a zero-share inflow and hand zero to the next
    ///      hook in a chain.
    function test_Deposit_ZeroAmount_OnlyTheHookRefuses() public {
        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();

        ExecutionReturnData memory ret = _exec1(address(depositHook), _depositData(address(0), 0, _attestation()));
        assertTrue(_revertedWithSelector(ret, BaseHook.AMOUNT_NOT_VALID.selector), "expected AMOUNT_NOT_VALID");
        assertEq(_revertReason(ret).length, 4, "bare custom error");

        // the proxy itself takes it
        vm.prank(strategy);
        uint256 shares =
            INestComplianceProxy(NEST_COMPLIANCE_PROXY).deposit(ARC_USDC, 0, strategy, NEST_VAULT, _attestation());
        console2.log("  direct proxy.deposit(0) returned shares:", shares);
        assertEq(shares, 0, "the live proxy accepts a zero deposit and mints nothing");

        assertEq(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, "USDC did not move");
        assertEq(IERC20(NOPAL).balanceOf(strategy), SHARES, "nothing minted");
    }

    /// @notice The attestation does not bind the recipient: the live proxy mints to whoever is named.
    /// @dev This is why the recipient is part of the leaf. The Strategy pays and holds nothing afterwards.
    /// @dev The ledger books a zero-share inflow: the Strategy's shares and cost basis do not move, so the USDC
    ///      it paid is not tracked anywhere.
    function test_Deposit_ThirdPartyRecipient_MintsAwayFromTheStrategy() public {
        address third = makeAddr("third");
        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        bytes memory blob = _attestation();

        vm.expectCall(
            NEST_COMPLIANCE_PROXY,
            abi.encodeCall(INestComplianceProxy.deposit, (ARC_USDC, DEPOSIT, third, NEST_VAULT, blob)),
            1
        );
        ExecutionReturnData memory ret = _exec1(address(depositHook), _depositData(third, DEPOSIT, blob));
        _assertOpSucceeded(ret, "the proxy does not object to a third-party recipient");

        console2.log("  nOPAL minted to the third party:", IERC20(NOPAL).balanceOf(third));
        assertGt(IERC20(NOPAL).balanceOf(third), 0, "shares minted to the third party");
        assertApproxEqAbs(
            INestVault(NEST_VAULT).convertToAssets(IERC20(NOPAL).balanceOf(third)),
            DEPOSIT,
            2,
            "the full deposit's worth"
        );
        assertEq(IERC20(NOPAL).balanceOf(strategy), nopalBefore, "none to the Strategy");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "the Strategy still paid");

        _logLedger("after third-party deposit");
        assertEq(depositHook.getOutAmount(strategy), 0, "the hook reports zero shares out");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "Strategy ledger shares unchanged");
        assertEq(ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT), 0, "Strategy cost basis unchanged");
        assertEq(ledger.usersAccumulatorShares(third, NEST_VAULT), 0, "and nothing is booked for the recipient");
    }

    /// @notice The leaf carries vault, proxy, token and recipient. The attestation and the amount stay out.
    function test_Deposit_Inspect_ExcludesTheAttestationAndAmount() public {
        address third = makeAddr("third");
        bytes memory self = depositHook.inspect(_depositData(address(0), DEPOSIT, _attestation()));
        assertEq(self, abi.encodePacked(NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, address(0)));

        assertEq(self, depositHook.inspect(_depositData(address(0), 1, hex"c0ffee")), "blob and amount are not in the leaf");
        assertNotEq(
            keccak256(self),
            keccak256(depositHook.inspect(_depositData(third, DEPOSIT, _attestation()))),
            "the recipient is"
        );
    }

    /// @notice Deposit then exit: the shares the new hook mints leave through the deployed generic pair.
    /// @dev The ledger follows the position: the minted shares after the deposit, nothing after the full claim.
    function test_Deposit_ThenRequestAndClaim_RoundTrips() public {
        // start from an empty share balance so the round trip is the deposit's alone
        vm.prank(strategy);
        IERC20(NOPAL).transfer(NOPAL_WHALE, SHARES);

        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();
        ExecutionReturnData memory ret = _exec1(address(depositHook), _depositData(address(0), DEPOSIT, _attestation()));
        _assertOpSucceeded(ret, "the deposit");
        uint256 minted = IERC20(NOPAL).balanceOf(strategy);
        assertGt(minted, 0, "the deposit minted");
        _logLedger("after deposit");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "ledger shares are the minted shares");

        _assertOpSucceeded(_approveAndRequest(minted), "approve and request");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), minted, "all of it pending");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "a request is not an outflow yet");
        _fulfil(minted);
        uint256 claimableAssets = INestVault(NEST_VAULT).maxWithdraw(strategy);
        ret = _exec1(REDEEM_HOOK, _redeemData(minted));
        _assertOpSucceeded(ret, "the claim");

        assertApproxEqAbs(IERC20(ARC_USDC).balanceOf(strategy), claimableAssets, 1, "claim pays the fulfilled amount");
        assertApproxEqAbs(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, 2, "which is the deposit back, no fee");
        assertEq(oracle.getTVLByOwnerOfShares(NEST_VAULT, strategy), 0, "position fully closed");
        _logLedger("after claim");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "ledger shares consumed by the claim");
        assertEq(ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT), 0, "and the cost basis with them");
    }

    /// @notice A gain between deposit and fulfilment is charged the performance fee at the claim.
    /// @dev This is what proves the deposit hook books under the key and in the share units the generic
    ///      `Redeem7540VaultHook` consumes. Booked under another key, or in assets, the claim would find no
    ///      matching shares, the ledger would cap the used shares and no fee would be taken.
    /// @dev Uses a second oracle id with a 10% fee. The fee-less one from `setUp` is untouched.
    function test_Deposit_ThenExitAtAHigherMark_ChargesPerformanceFee() public {
        address feeRecipient = makeAddr("nestFeeRecipient");
        bytes32 feeOracleId = _registerFeeOracle(feeRecipient);
        vm.prank(strategy);
        IERC20(NOPAL).transfer(NOPAL_WHALE, SHARES);

        _setMark(1_100_000); // deposit mark
        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();
        ExecutionReturnData memory ret =
            _exec1(address(depositHook), _depositDataFor(feeOracleId, address(0), DEPOSIT, false, _attestation()));
        _assertOpSucceeded(ret, "the deposit");
        uint256 minted = IERC20(NOPAL).balanceOf(strategy);
        uint256 costBasis = ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT);
        _logLedger("after deposit at 1.10");
        assertApproxEqAbs(minted, (DEPOSIT * 1e6) / 1_100_000, 1, "minted at the deposit mark");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "ledger shares are the minted shares");
        assertApproxEqAbs(costBasis, DEPOSIT, 2, "cost basis is the USDC deposited");

        _setMark(1_210_000); // +10% before the exit is fulfilled
        _assertOpSucceeded(_approveAndRequest(minted), "approve and request");
        _fulfil(minted);
        uint256 gross = INestVault(NEST_VAULT).maxWithdraw(strategy);
        assertApproxEqAbs(gross, _assets(minted, 1_210_000), 1, "claimable locked at the higher mark");

        uint256 expectedFee = ((gross - costBasis) * FEE_BPS) / 10_000;
        console2.log("  gross claim / cost basis / expected fee:", gross, costBasis, expectedFee);
        assertApproxEqAbs(expectedFee, 10e6, 2, "10% of a 100 USDC gain");

        ret = _exec1(REDEEM_HOOK, _redeemDataFor(feeOracleId, minted));
        _assertOpSucceeded(ret, "the claim");

        console2.log("  fee recipient USDC:", IERC20(ARC_USDC).balanceOf(feeRecipient));
        assertEq(IERC20(ARC_USDC).balanceOf(feeRecipient), expectedFee, "fee charged on the gain only");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), gross - expectedFee, "Strategy keeps the rest");
        _logLedger("after claim");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "ledger shares fully consumed");
        assertEq(ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT), 0, "cost basis fully consumed");
    }

    /// @notice Claim then deposit in one user op: the deposit hook takes exactly the claim's proceeds.
    /// @dev `usePrevHookAmount` reads `Redeem7540VaultHook`'s out amount, which is USDC. The hook's own amount
    ///      field is zero here, so a hook that ignored the flag would revert `AMOUNT_NOT_VALID`.
    function test_Deposit_ChainedAfterClaim_DepositsExactlyTheProceeds() public {
        _approveAndRequest(SHARES);
        _fulfil(SHARES);
        uint256 proceeds = INestVault(NEST_VAULT).maxWithdraw(strategy);
        uint256 vaultUsdcBefore = IERC20(ARC_USDC).balanceOf(NOPAL);
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "precondition: no USDC besides the claim");
        assertEq(IERC20(NOPAL).balanceOf(strategy), 0, "precondition: no shares besides the deposit");
        _acceptAttestation();
        bytes memory blob = _attestation();

        address[] memory hooks = new address[](2);
        hooks[0] = REDEEM_HOOK;
        hooks[1] = address(depositHook);
        bytes[] memory datas = new bytes[](2);
        datas[0] = _redeemData(SHARES);
        datas[1] = _depositDataFor(oracleId, address(0), 0, true, blob);

        // the amount on the wire is the claim's proceeds, to the unit
        vm.expectCall(
            NEST_COMPLIANCE_PROXY,
            abi.encodeCall(INestComplianceProxy.deposit, (ARC_USDC, proceeds, strategy, NEST_VAULT, blob)),
            1
        );
        console2.log("  claim -> deposit, proceeds:", proceeds);
        ExecutionReturnData memory ret = _exec(hooks, datas);
        _assertOpSucceeded(ret, "claim then deposit");
        _snap("after chain  ");
        _snapUsdc("after chain  ");

        uint256 minted = IERC20(NOPAL).balanceOf(strategy);
        assertGt(minted, 0, "nOPAL minted from the proceeds");
        assertApproxEqAbs(INestVault(NEST_VAULT).convertToAssets(minted), proceeds, 2, "at the vault rate");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), 0, "every unit of the proceeds was deposited");
        // the claim is paid from USDC that left the BoringVault at fulfilment, so the deposit is a clean delta
        assertEq(IERC20(ARC_USDC).balanceOf(NOPAL) - vaultUsdcBefore, proceeds, "the BoringVault received them");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "proxy allowance reset");
        assertEq(INestVault(NEST_VAULT).claimableRedeemRequest(0, strategy), 0, "claim consumed");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "the re-deposit is booked");
    }

    /// @notice If the proxy takes the call but mints nothing to the Strategy, the op reverts with
    ///         NO_SHARES_MINTED and the USDC stays with the Strategy.
    /// @dev The proxy is stubbed to return without pulling or minting, standing in for an upgraded or broken proxy.
    function test_Deposit_ProxyMintsNothing_RevertsWithNoSharesMinted() public {
        deal(ARC_USDC, strategy, DEPOSIT);
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);
        vm.mockCall(
            NEST_COMPLIANCE_PROXY, abi.encodeWithSelector(INestComplianceProxy.deposit.selector), abi.encode(uint256(0))
        );

        ExecutionReturnData memory ret = _exec1(address(depositHook), _depositData(address(0), DEPOSIT, _attestation()));
        assertEq(
            _revertReason(ret),
            abi.encodeWithSelector(ApproveAndDepositNestVaultHook.NO_SHARES_MINTED.selector),
            "NO_SHARES_MINTED"
        );
        assertTrue(_sawUserOpRevert(ret), "the op failed");
        assertEq(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, "the USDC stayed with the Strategy");
        assertEq(IERC20(NOPAL).balanceOf(strategy), nopalBefore, "no shares");
        assertEq(IERC20(ARC_USDC).allowance(strategy, NEST_COMPLIANCE_PROXY), 0, "no allowance left behind");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "nothing booked");
    }

    /// @notice Naming the Strategy as recipient explicitly behaves like the zero recipient: same mint, same
    ///         booking. Only the leaf differs, so the two are separate signed intents.
    function test_Deposit_ExplicitSelfRecipient_BooksLikeZeroRecipient() public {
        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();
        uint256 nopalBefore = IERC20(NOPAL).balanceOf(strategy);

        bytes memory data = _depositData(strategy, DEPOSIT, _attestation());
        _assertOpSucceeded(_exec1(address(depositHook), data), "the deposit");

        uint256 minted = IERC20(NOPAL).balanceOf(strategy) - nopalBefore;
        assertGt(minted, 0, "shares minted to the Strategy");
        assertEq(depositHook.getOutAmount(strategy), minted, "out amount is the minted shares");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "booked under the Nest vault");
        assertNotEq(
            depositHook.inspect(data),
            depositHook.inspect(_depositData(address(0), DEPOSIT, _attestation())),
            "a different leaf from the zero recipient"
        );
    }

    /// @notice Deposit, request, cancel, then a full exit. The cancel is NONACCOUNTING: the ledger keeps the
    ///         deposit's shares and cost basis through it, and the later claim consumes both in full.
    function test_Deposit_RequestCancelThenExit_LedgerFollowsThePosition() public {
        // start from an empty share balance so the position is the deposit's alone
        vm.prank(strategy);
        IERC20(NOPAL).transfer(NOPAL_WHALE, SHARES);

        deal(ARC_USDC, strategy, DEPOSIT);
        _acceptAttestation();
        ExecutionReturnData memory ret = _exec1(address(depositHook), _depositData(address(0), DEPOSIT, _attestation()));
        _assertOpSucceeded(ret, "the deposit");
        uint256 minted = IERC20(NOPAL).balanceOf(strategy);
        uint256 costBasis = ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT);
        assertGt(minted, 0, "the deposit minted");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "ledger shares are the minted shares");

        _assertOpSucceeded(_approveAndRequest(minted), "approve and request");
        ret = _exec1(address(updateRedeemHook), _updateRedeemData(0, 0));
        _assertOpSucceeded(ret, "the cancel");
        _logLedger("after cancel");
        assertEq(INestVault(NEST_VAULT).pendingRedeemRequest(0, strategy), 0, "request withdrawn");
        assertEq(IERC20(NOPAL).balanceOf(strategy), minted, "every share is back");
        assertEq(updateRedeemHook.getOutAmount(strategy), minted, "and reported");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), minted, "the cancel books nothing");
        assertEq(ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT), costBasis, "cost basis unchanged");

        _assertOpSucceeded(_approveAndRequest(minted), "request again");
        _fulfil(minted);
        _assertOpSucceeded(_exec1(REDEEM_HOOK, _redeemData(minted)), "the claim");
        _logLedger("after claim");
        assertApproxEqAbs(IERC20(ARC_USDC).balanceOf(strategy), DEPOSIT, 2, "the deposit back, no fee");
        assertEq(ledger.usersAccumulatorShares(strategy, NEST_VAULT), 0, "ledger shares consumed by the claim");
        assertEq(ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT), 0, "and the cost basis with them");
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

    /// @dev UpdateRedeemNestVaultHook: placeholder(32) yieldSource(20) newPendingShares(32) expectedPendingShares(32)
    ///      expectedClaimableShares(32)
    function _updateRedeemData(
        uint256 newPending,
        uint256 expectedPending,
        uint256 expectedClaimable
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(bytes32(0), NEST_VAULT, newPending, expectedPending, expectedClaimable);
    }

    /// @dev For a Strategy with nothing claimable
    function _updateRedeemData(uint256 newPending, uint256 expectedPending) internal pure returns (bytes memory) {
        return _updateRedeemData(newPending, expectedPending, 0);
    }

    /// @dev ApproveAndDepositNestVaultHook: oracleId(32) yieldSource(20) proxy(20) token(20) recipient(20)
    ///      amount(32) usePrevHookAmount(1) blobLength(32) blob
    function _depositData(address recipient, uint256 amount, bytes memory blob) internal view returns (bytes memory) {
        return _depositDataFor(oracleId, recipient, amount, false, blob);
    }

    /// @dev Same layout with the oracle id and `usePrevHookAmount` open, for the fee and the chained tests.
    function _depositDataFor(
        bytes32 id,
        address recipient,
        uint256 amount,
        bool usePrevHookAmount,
        bytes memory blob
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(
            id, NEST_VAULT, NEST_COMPLIANCE_PROXY, ARC_USDC, recipient, amount, usePrevHookAmount, blob.length, blob
        );
    }

    /// @dev The claim leg under another oracle id.
    function _redeemDataFor(bytes32 id, uint256 shares) internal pure returns (bytes memory) {
        return abi.encodePacked(id, NEST_VAULT, shares, false);
    }

    /// @dev A second ledger config on the same oracle and ledger, with a performance fee. Registered on demand
    ///      so every other test keeps running against the fee-less id from `setUp`.
    function _registerFeeOracle(address feeRecipient) internal returns (bytes32) {
        ISuperLedgerConfiguration.YieldSourceOracleConfigArgs[] memory configs =
            new ISuperLedgerConfiguration.YieldSourceOracleConfigArgs[](1);
        configs[0] = ISuperLedgerConfiguration.YieldSourceOracleConfigArgs({
            yieldSourceOracle: address(oracle), feePercent: FEE_BPS, feeRecipient: feeRecipient, ledger: address(ledger)
        });
        bytes32[] memory salts = new bytes32[](1);
        salts[0] = FEE_ORACLE_SALT;
        ledgerConfig.setYieldSourceOracles(salts, configs);
        return _getYieldSourceOracleId(FEE_ORACLE_SALT, address(this));
    }

    /// @dev The Strategy's ledger position under the Nest vault key.
    function _logLedger(string memory tag) internal view {
        console2.log(
            string.concat("  ", tag, " | ledger shares / cost basis:"),
            ledger.usersAccumulatorShares(strategy, NEST_VAULT),
            ledger.usersAccumulatorCostBasis(strategy, NEST_VAULT)
        );
    }

    /// @dev An attestation for the Strategy's deposit, really signed by `key` over the digest the live registry
    ///      computes for the statement the gate builds: uuid, caller, gate, zero value, the gate's fixed
    ///      `deposit()` tag, the gate's policy id and the expiry.
    function _signedAttestation(uint256 expiration, address attester, uint256 key)
        internal
        view
        returns (bytes memory)
    {
        IPredicateRegistryLike registry = IPredicateRegistryLike(PREDICATE_REGISTRY);
        bytes32 digest = registry.hashStatementWithExpiry(
            IPredicateRegistryLike.Statement({
                uuid: ATTESTATION_UUID,
                msgSender: strategy,
                target: PREDICATE_GATE,
                msgValue: 0,
                encodedSigAndArgs: hex"d0e30db0",
                policy: registry.getPolicyID(PREDICATE_GATE),
                expiration: expiration
            })
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encode(
            Attestation({
                uuid: ATTESTATION_UUID, expiration: expiration, attester: attester, signature: abi.encodePacked(r, s, v)
            })
        );
    }

    /// @dev A well-formed attestation, 384 bytes like the live ones. The signature is filler: a real one is
    ///      single use, expires within the hour and is bound to its caller, so none can be replayed on a fork.
    function _attestation() internal view returns (bytes memory) {
        return abi.encode(
            Attestation({
                uuid: ATTESTATION_UUID,
                expiration: block.timestamp + 1 hours,
                attester: NEST_ATTESTER,
                signature: new bytes(65)
            })
        );
    }

    /// @dev Stubs only the registry's verdict. The proxy, the gate, the vault, the USDC pull and the mint run
    ///      for real.
    function _acceptAttestation() internal {
        vm.mockCall(PREDICATE_REGISTRY, abi.encodeWithSelector(VALIDATE_ATTESTATION), abi.encode(true));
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
    function _hookName(address hook) internal view returns (string memory) {
        if (hook == REQUEST_REDEEM_HOOK) return "RequestRedeem7540VaultHook";
        if (hook == REDEEM_HOOK) return "Redeem7540VaultHook";
        if (hook == WITHDRAW_HOOK) return "Withdraw7540VaultHook";
        if (hook == CANCEL_REDEEM_HOOK) return "CancelRedeemRequest7540Hook";
        if (hook == APPROVE_ERC20_HOOK) return "ApproveERC20Hook";
        if (hook == address(depositHook)) return "ApproveAndDepositNestVaultHook";
        if (hook == address(updateRedeemHook)) return "UpdateRedeemNestVaultHook";
        return "unknown";
    }

    function _exec(address[] memory hooks, bytes[] memory datas) internal returns (ExecutionReturnData memory) {
        ISuperExecutor.ExecutorEntry memory entry =
            ISuperExecutor.ExecutorEntry({ hooksAddresses: hooks, hooksData: datas });
        UserOpData memory userOpData = _getExecOps(instance, superExecutor, abi.encode(entry));
        return executeOpsThroughPaymaster(userOpData, superNativePaymaster, 1e18);
    }

    /// @dev The inner revert bytes of the failed op, decoded from `UserOperationRevertReason(nonce, reason)`.
    /// @dev Empty when no such event was emitted, which is also what an empty revert looks like. Pair it with
    ///      `_sawUserOpRevert` when empty is the expectation.
    /// @dev In this harness reasons arrive unwrapped: a hook's custom error is its bare selector plus
    ///      arguments, a `require` string is a plain `Error(string)`.
    function _revertReason(ExecutionReturnData memory ret) internal pure returns (bytes memory reason) {
        bytes32 topic = keccak256("UserOperationRevertReason(bytes32,address,uint256,bytes)");
        for (uint256 i; i < ret.logs.length; ++i) {
            if (ret.logs[i].topics.length == 0 || ret.logs[i].topics[0] != topic) continue;
            (, reason) = abi.decode(ret.logs[i].data, (uint256, bytes));
            return reason;
        }
    }

    /// @dev The message of an `Error(string)` revert, or empty for anything else. For log lines.
    function _revertString(ExecutionReturnData memory ret) internal pure returns (string memory) {
        bytes memory reason = _revertReason(ret);
        if (reason.length < 4 || bytes4(reason) != bytes4(0x08c379a0)) return "";
        bytes memory body = new bytes(reason.length - 4);
        for (uint256 i; i < body.length; ++i) {
            body[i] = reason[i + 4];
        }
        return abi.decode(body, (string));
    }

    /// @dev The op failed AND its revert data starts with exactly this selector.
    /// @dev Not a substring search: a selector that merely occurs somewhere in the data does not count.
    function _revertedWithSelector(ExecutionReturnData memory ret, bytes4 sel) internal pure returns (bool) {
        if (!_sawUserOpRevert(ret)) return false;
        bytes memory reason = _revertReason(ret);
        return reason.length >= 4 && bytes4(reason) == sel;
    }

    /// @dev The op failed AND its revert is an `Error(string)` whose message contains `needle`, so a test
    ///      cannot pass on an unrelated failure.
    function _revertedWith(ExecutionReturnData memory ret, string memory needle) internal pure returns (bool) {
        if (!_sawUserOpRevert(ret)) return false;
        bytes memory message = bytes(_revertString(ret));
        bytes memory n = bytes(needle);
        if (n.length == 0) return false;
        for (uint256 j; j + n.length <= message.length; ++j) {
            bool hit = true;
            for (uint256 k; k < n.length; ++k) {
                if (message[j + k] != n[k]) {
                    hit = false;
                    break;
                }
            }
            if (hit) return true;
        }
        return false;
    }

    /// @dev Requires proof of success: exactly one `UserOperationEvent`, with `success == true`, and no revert
    ///      reason. `assertFalse(_sawUserOpRevert(ret))` alone also passes when the event is missing.
    function _assertOpSucceeded(ExecutionReturnData memory ret, string memory what) internal pure {
        bytes32 opEvent = keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        bytes32 reasonEvent = keccak256("UserOperationRevertReason(bytes32,address,uint256,bytes)");
        uint256 succeeded;
        uint256 failed;
        uint256 reasons;
        for (uint256 i; i < ret.logs.length; ++i) {
            if (ret.logs[i].topics.length == 0) continue;
            if (ret.logs[i].topics[0] == reasonEvent) ++reasons;
            if (ret.logs[i].topics[0] != opEvent) continue;
            (, bool success,,) = abi.decode(ret.logs[i].data, (uint256, bool, uint256, uint256));
            if (success) ++succeeded;
            else ++failed;
        }
        assertEq(succeeded, 1, string.concat(what, ": expected one successful UserOperationEvent"));
        assertEq(failed, 0, string.concat(what, ": a user op failed"));
        assertEq(reasons, 0, string.concat(what, ": a revert reason was emitted"));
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
