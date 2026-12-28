// SPDX-License-Identifier: Apache-2.0
pragma solidity >=0.8.30;

import { DeployV2Base } from "./DeployV2Base.s.sol";
import { ConfigOtherHooks } from "./utils/ConfigOtherHooks.sol";

import { Strings } from "openzeppelin-contracts/contracts/utils/Strings.sol";
import { console2 } from "forge-std/console2.sol";

contract DeployV2OtherHooks is DeployV2Base, ConfigOtherHooks {
    struct MorphoHookAddresses {
        address morphoSupplyAndBorrowHook;
        address morphoBorrowHook;
        address morphoRepayHook;
        address morphoRepayAndWithdrawHook;
        address morphoSupplyHook;
        address morphoWithdrawHook;
        address morphoLendHook;
        address metaMorphoReallocateHook;
        address forceDeallocateMorphoHook;
        address forceDeallocateMorphoVaultHook;
        address forceRedeemMorphoVaultHook;
    }

    struct AaveV4HookAddresses {
        address aaveV4SupplyHook;
        address aaveV4WithdrawHook;
        address aaveV4BorrowHook;
        address aaveV4RepayHook;
        address aaveV4SupplyAndBorrowHook;
        address aaveV4RepayAndWithdrawHook;
    }

    struct AaveV3HookAddresses {
        address aaveV3SupplyHook;
        address aaveV3WithdrawHook;
        address aaveV3BorrowHook;
        address aaveV3RepayHook;
        address aaveV3SupplyAndBorrowHook;
        address aaveV3RepayAndWithdrawHook;
        address aaveV3RepayWithATokensHook;
    }

    struct MorphoV2HookAddresses {
        address morphoSupplyAndBorrowHookV2;
        address morphoRepayHookV2;
        address morphoRepayAndWithdrawHookV2;
        address morphoSupplyHookV2;
        address morphoBorrowHookV2;
        address morphoWithdrawCollateralHookV2;
        address morphoHealthCheckHook;
    }

    struct AaveV3V2HookAddresses {
        address aaveV3SupplyAndBorrowHookV2;
        address aaveV3RepayHookV2;
        address aaveV3RepayAndWithdrawHookV2;
    }

    struct AaveV4V2HookAddresses {
        address aaveV4SupplyAndBorrowHookV2;
        address aaveV4RepayHookV2;
        address aaveV4RepayAndWithdrawHookV2;
    }

    struct AaveV4V2StandaloneHookAddresses {
        address aaveV4SupplyHookV2;
        address aaveV4BorrowHookV2;
        address aaveV4WithdrawHookV2;
        address aaveV4HealthCheckHook;
    }

    struct AaveV4IdleHookAddresses {
        address aaveV4LendHook;
        address aaveV4RedeemHook;
    }

    struct EulerHookAddresses {
        address eulerDepositCollateralAndBorrowHook;
        address eulerRepayHook;
        address eulerRepayAndWithdrawHook;
    }

    struct FirelightHookAddresses {
        address redeemFirelightVaultHook;
        address claimWithdrawFirelightVaultHook;
    }

    struct AlgebraIntegralHookAddresses {
        address swapAlgebraIntegralHook;
        address approveAndSwapAlgebraIntegralHook;
    }

    struct HyperCoreHookAddresses {
        address hyperCoreAddApiWalletHook;
        address hyperCoreUsdClassTransferHook;
        address hyperCoreSendAssetHook;
        address hyperCoreApproveBuilderFeeHook;
        address approveAndHyperCoreDepositUsdcPerpHook;
        address hyperCorePerpPositionOracle;
        address hyperCoreGasTopUpHook;
        address hyperCoreSetUnifiedAccountHook;
        address hyperCoreSetPortfolioMarginAccountHook;
        address hyperCoreSetStandardAccountHook;
        address hyperCoreLendSupplyHook;
        address hyperCoreLendWithdrawHook;
        address hyperCoreSpotOracle;
        address approveAndHyperCoreDepositUsdcSpotHook;
    }

    struct GyldHookAddresses {
        address gyldBondRegistry;
        address gyldBondYieldSourceOracle;
        address gyldTradeGuardHook;
        address gyldTradePolicy;
        address approveAndTradeGyldBondCashInHook;
        address approveAndTradeGyldBondBondInHook;
    }

    struct DETHHookAddresses {
        address requestRedeemDETHHook;
        address approveAndRequestRedeemDETHHook;
        address claimAssetsDETHHook;
    }

    struct SponsorshipAddresses {
        address nativeFeeSponsorship;
        address fetchNativeFeeHook;
    }

    struct RFLRHookAddresses {
        address claimRFLRHook;
        address claimRFLRV2Hook;
        address claimRFLRV3Hook;
        address withdrawRFLRHook;
        address withdrawVestedRFLRHook;
    }

    struct RFLRHookV2Addresses {
        address withdrawRFLRHookV2;
        address withdrawVestedRFLRHookV2;
    }

    struct OdosV3HookAddresses {
        address swapOdosV3Hook;
        address approveAndSwapOdosV3Hook;
    }

    struct BinanceHookAddresses {
        address approveAndSwapBinanceHook;
    }

    struct SushiSwapHookAddresses {
        address swapSushiSwapHook;
        address approveAndSwapSushiSwapHook;
    }

    struct EverlongHookAddresses {
        address swapEverlongHook;
        address approveAndSwapEverlongHook;
    }

    struct CCIPHookAddresses {
        address approveAndCCIPSendTokenHook;
    }

    struct NestHookAddresses {
        address approveAndDepositNestVaultHook;
        address updateRedeemNestVaultHook;
    }

    struct SpectraExchangeHookAddresses {
        address spectraExchangeDepositHook;
        address spectraExchangeRedeemHook;
    }

    struct WrappedNativeHookAddress {
        address wrappedNativeHook;
    }

    struct HookDeployment {
        string name;
        string saltOverride; // Optional custom salt (empty = use name for salt)
        bytes creationCode;
    }

    /// @notice Sets up complete configuration for hook deployment
    /// @param env_ Environment (0/2 = production, 1 = test)
    /// @param saltNamespace_ Salt namespace for deployment (if empty, uses production default)
    function _setConfiguration(uint256 env_, string memory saltNamespace_) internal {
        _setBaseConfiguration(env_, saltNamespace_);
        _setOtherHooksConfiguration();
    }

    function run(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        _deployAllHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function run(uint256 env, uint64 chainId, string memory saltNamespace) public broadcast(env) {
        _setConfiguration(env, saltNamespace);
        _deployAllHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runFirelight(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying Firelight Hooks on chainId: ", chainId);

        _deployFirelightHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runHyperCore(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        // Same gate as _deployAllHooks: CoreWriter must be configured for this chain (HyperEVM only)
        require(otherHooksConfiguration.coreWriters[chainId] != address(0), "CoreWriter not configured for chain");
        console2.log("Deploying HyperCore Hooks on chainId: ", chainId);

        _deployHyperCoreHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runAlgebraIntegral(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying Algebra Integral Hooks on chainId: ", chainId);

        _deployAlgebraIntegralHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Targeted Gyld deploy. Use `TARGET_FAMILY=Gyld` with the shell wrapper.
    /// @dev STILL GATED on `gyldOracleEnabled[chainId]`, exactly like the generic `run` path. A targeted
    ///      family run executes on EVERY configured network, so an ungated entrypoint here would ship the
    ///      registry, oracle and guard to every chain in the networks file the moment anyone targeted the
    ///      family. The gate lives inside `_deployGyldHooks` so both callers get it.
    function runGyld(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        _deployGyldHooks(chainId, env, true);
        _writeExportedContracts(chainId);
    }

    function runDETH(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying DETH Hooks on chainId: ", chainId);

        _deployDETHHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runSponsorship(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying Sponsorship contracts on chainId: ", chainId);

        _deploySponsorshipContracts(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runFeeSplitting(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying FeeSplittingHook on chainId: ", chainId);

        _deployFeeSplittingHook(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runRFLR(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying rFLR Hooks on chainId: ", chainId);

        _deployRFLRHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runRFLRV2(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying rFLR V2 Hooks on chainId: ", chainId);

        _deployRFLRV2Hooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runSuperVaultCapBridgeHooks(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying SuperVault cap-bridge hooks on chainId: ", chainId);

        _deploySuperVaultCapBridgeHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Deploys the V2 (versioned) loan hook sets under the same chain gates as their V1
    ///         counterparts: Morpho V2 where the Morpho singleton is configured, Aave V3 V2 where
    ///         an Aave V3 pool is configured, Aave V4 V2 on every network (Spoke from calldata)
    function runLoanHooksV2(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying V2 loan hooks on chainId: ", chainId);

        if (otherHooksConfiguration.morphos[chainId] != address(0)) {
            console2.log("Deploying Morpho V2 Hooks on chainId: ", chainId);
            _deployMorphoV2Hooks(chainId, env);
        }
        if (otherHooksConfiguration.aaveV3Pools[chainId] != address(0)) {
            console2.log("Deploying Aave V3 V2 Hooks on chainId: ", chainId);
            _deployAaveV3V2Hooks(chainId, env);
        }
        // Aave V4 V2: chain-agnostic bytecode (Spoke from calldata), deployed on every network
        console2.log("Deploying Aave V4 V2 Hooks on chainId: ", chainId);
        _deployAaveV4V2Hooks(chainId, env);

        _writeExportedContracts(chainId);
    }

    /// @notice Deploys the standalone Aave V4 V2 loan hooks — PLEDGE / BORROW / RELEASE (SUP-21141).
    ///         No constructor args (the Spoke comes from calldata): deployed on every network.
    function runAaveV4V2Standalone(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying Aave V4 V2 standalone Hooks on chainId: ", chainId);

        _deployAaveV4V2StandaloneHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Deploys the idle Aave V4 MONEY_MARKET lend / redeem hooks (SUP-21142, reshaped by
    ///         SUP-21263). Deployed on every network, now with ONE constructor arg (the
    ///         AaveV4ReserveRegistryV2 address, derived — see `_deployAaveV4IdleHooksSet`), so
    ///         `DeployV2Core` MUST have run on this chain first or the deploy reverts.
    /// @dev MARKET-keyed accounting: the MARKET (not merely the reserve) must be registered in
    ///      AaveV4ReserveRegistryV2 before these hooks are used, and the oracle id must be registered in
    ///      SuperLedgerConfiguration with feePercent = 0. Since SUP-21263 an unregistered market fails at
    ///      BUILD time (`MARKET_NOT_REGISTERED`) rather than inside SuperLedger.
    ///      Ops precondition beyond registration: designate exactly ONE registered market key per
    ///      (spoke, reserveId) as that reserve's idle settlement key — a reserve that is the borrow leg of
    ///      N markets can otherwise settle under any of them. `ConfigureAaveV4ReserveRegistry.runCheckAll`
    ///      prints the ambiguity.
    function runAaveV4Idle(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying Aave V4 idle Hooks on chainId: ", chainId);

        _deployAaveV4IdleHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Deploys the Euler EVK loan hooks. The canonical EVC and eVaultFactory are
    ///         constructor-pinned per chain (from ConfigOtherHooks); vault addresses remain hook
    ///         calldata but must be factory-verified proxies. Base only for now (Clearstar).
    function runEulerHooks(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        require(otherHooksConfiguration.eulerEvcs[chainId] != address(0), "Euler hooks not gated for chain");
        console2.log("Deploying Euler EVK Hooks on chainId: ", chainId);

        _deployEulerHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runOdosV3(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying Odos V3 Hooks on chainId: ", chainId);

        _deployOdosV3Hooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runBinance(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        require(otherHooksConfiguration.binanceRouters[chainId] != address(0), "Binance hooks not gated for chain");
        console2.log("Deploying Binance Hooks on chainId: ", chainId);

        _deployBinanceHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice SushiSwap v7 hooks (SUP-21826) — Katana only today; gated on BOTH venue rows for the chain
    function runSushiSwap(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        require(_sushiConfigured(chainId), "SushiSwap hooks not gated for chain");
        console2.log("Deploying SushiSwap Hooks on chainId: ", chainId);

        _deploySushiSwapHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Everlong Router hooks (SUP-21826) — Katana only today; gated on BOTH router rows for the chain
    function runEverlong(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        require(_everlongConfigured(chainId), "Everlong hooks not gated for chain");
        console2.log("Deploying Everlong Hooks on chainId: ", chainId);

        _deployEverlongHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Chainlink CCIP token-transfer hook; gated on the chain's CCIP Router row
    function runCCIP(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        require(otherHooksConfiguration.ccipRouters[chainId] != address(0), "CCIP hooks not gated for chain");
        console2.log("Deploying CCIP Hooks on chainId: ", chainId);

        _deployCCIPHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Nest hooks (SUP-22110): the compliance-gated deposit and the pending-redeem resize/cancel.
    /// @dev Gated on an explicit chain allowlist (`_nestEnabled`), Arc only today. The hooks take no constructor
    ///      arguments, so there is no venue row to gate on; the allowlist stops a targeted run, which executes on
    ///      every configured network, from shipping them to chains without Nest.
    function runNest(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        require(_nestEnabled(chainId), "Nest hooks not gated for chain");
        console2.log("Deploying Nest Hooks on chainId: ", chainId);

        _deployNestHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runSpectraExchange(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying Spectra Exchange Hooks on chainId: ", chainId);

        _deploySpectraExchangeHooks(chainId, env);
        _writeExportedContracts(chainId);
    }

    function runWrappedNative(uint256 env, uint64 chainId) public broadcast(env) {
        _setConfiguration(env, "");
        console2.log("Deploying WrappedNativeHook on chainId: ", chainId);

        _deployWrappedNativeHook(chainId, env);
        _writeExportedContracts(chainId);
    }

    /// @notice Deploy all applicable hooks for the given chain
    function _deployAllHooks(uint64 chainId, uint256 env) internal {
        // FeeSplittingHook — chain-agnostic (native-token sentinel constructor arg)
        _deployFeeSplittingHook(chainId, env);

        // Morpho hooks — only on chains where Morpho is deployed
        if (otherHooksConfiguration.morphos[chainId] != address(0)) {
            console2.log("Deploying Morpho Hooks on chainId: ", chainId);
            _deployMorphoHooks(chainId, env);
            console2.log("Deploying Morpho V2 Hooks on chainId: ", chainId);
            _deployMorphoV2Hooks(chainId, env);
        }

        // Aave V4 V1 hooks — Ethereum mainnet only (legacy set; new roots select the V2 sets)
        if (chainId == MAINNET_CHAIN_ID) {
            console2.log("Deploying Aave V4 Hooks on chainId: ", chainId);
            _deployAaveV4Hooks(chainId, env);
        }

        // Aave V4 V2 composite (OPEN / REPAY / CLOSE) and standalone V2 (SUP-21141) sets — no constructor
        // args (the Spoke comes from calldata), so the bytecode is chain-agnostic and is deployed on every
        // configured network for uniform addresses. Inert on chains without an Aave V4 spoke; usable once a
        // spoke, its oracles and the reserve registry exist.
        console2.log("Deploying Aave V4 V2 Hooks on chainId: ", chainId);
        _deployAaveV4V2Hooks(chainId, env);
        console2.log("Deploying Aave V4 V2 standalone Hooks on chainId: ", chainId);
        _deployAaveV4V2StandaloneHooks(chainId, env);

        // The idle MONEY_MARKET pair (SUP-21142) is the ONE family here with a hard external precondition:
        // since SUP-21263 it takes the AaveV4ReserveRegistryV2 address as a constructor argument, so
        // `DeployV2Core` must have run on this chain first. GATED, not asserted, deliberately — the
        // targeted `runAaveV4Idle` reverts loudly on a missing registry, but in the deploy-everything path a
        // revert here would lose every OTHER hook family on the chain too, which is the wrong trade for a
        // new-chain bring-up where other-hooks may legitimately run first.
        address idleRegistry = __computeContractAddress(AAVE_V4_RESERVE_REGISTRY_V2_KEY, abi.encode(DEPLOYER), env);
        if (idleRegistry.code.length > 0) {
            console2.log("Deploying Aave V4 idle Hooks on chainId: ", chainId);
            _deployAaveV4IdleHooks(chainId, env);
        } else {
            console2.log("SKIPPED Aave V4 idle Hooks: AaveV4ReserveRegistryV2 not deployed on chainId", chainId);
            console2.log("  run DeployV2Core first, then: --sig 'runAaveV4Idle(uint256,uint64)'");
        }

        // HyperCore hooks — only on HyperEVM, where CoreWriter exists
        if (otherHooksConfiguration.coreWriters[chainId] != address(0)) {
            console2.log("Deploying HyperCore Hooks on chainId: ", chainId);
            _deployHyperCoreHooks(chainId, env);
        }

        // Gyld bond contracts — gated inside `_deployGyldHooks` on `gyldOracleEnabled`, so the generic path
        // and `runGyld` cannot diverge. Both config tables are empty today, so this is skipped on every
        // chain; see the rationale in ConfigOtherHooks.
        // THE LEDGER-CONFIG CHECK IS GATED HERE, NOT LEFT TO REVERT, for the same reason the Aave V4 idle
        // family gates its registry check at the call site: in the deploy-everything path a revert inside
        // the family would lose every LATER hook family on the chain too, which is the wrong trade for a
        // new-chain bring-up. `runGyld` keeps the hard revert, where failing loudly is correct.
        if (
            otherHooksConfiguration.gyldOracleEnabled[chainId]
                && __computeContractAddress(SUPER_LEDGER_CONFIGURATION_KEY, "", env).code.length == 0
        ) {
            console2.log("SKIPPED Gyld Bond contracts: SuperLedgerConfiguration not deployed on chainId", chainId);
        } else {
            _deployGyldHooks(chainId, env, false);
        }

        // Aave V3 hooks — only on chains where Aave V3 is deployed
        if (otherHooksConfiguration.aaveV3Pools[chainId] != address(0)) {
            console2.log("Deploying Aave V3 Hooks on chainId: ", chainId);
            _deployAaveV3Hooks(chainId, env);
            console2.log("Deploying Aave V3 V2 Hooks on chainId: ", chainId);
            _deployAaveV3V2Hooks(chainId, env);
        }

        // Euler EVK hooks — Base only for now (Clearstar); EVC/eVaultFactory constructor-pinned
        if (otherHooksConfiguration.eulerEvcs[chainId] != address(0)) {
            console2.log("Deploying Euler EVK Hooks on chainId: ", chainId);
            _deployEulerHooks(chainId, env);
        }

        // Firelight hooks — only on Flare
        if (chainId == FLARE_CHAIN_ID) {
            console2.log("Deploying Firelight Hooks on chainId: ", chainId);
            _deployFirelightHooks(chainId, env);
        }

        // Algebra Integral hooks — only on chains with configured swap routers
        if (otherHooksConfiguration.algebraSwapRouters[chainId] != address(0)) {
            console2.log("Deploying Algebra Integral Hooks on chainId: ", chainId);
            _deployAlgebraIntegralHooks(chainId, env);
        }

        // DETH hooks — only on Ethereum mainnet (DETH/Machine vault is mainnet-only)
        if (chainId == MAINNET_CHAIN_ID) {
            console2.log("Deploying DETH Hooks on chainId: ", chainId);
            _deployDETHHooks(chainId, env);
        }

        // Native Fee Sponsorship — all chains (paymaster is deployed everywhere)
        console2.log("Deploying Sponsorship contracts on chainId: ", chainId);
        _deploySponsorshipContracts(chainId, env);

        // rFLR hooks — only on Flare
        if (chainId == FLARE_CHAIN_ID) {
            console2.log("Deploying rFLR Hooks on chainId: ", chainId);
            _deployRFLRHooks(chainId, env);
            console2.log("Deploying rFLR V2 Hooks on chainId: ", chainId);
            _deployRFLRV2Hooks(chainId, env);
            console2.log("Deploying WrappedNativeHook on chainId: ", chainId);
            _deployWrappedNativeHook(chainId, env);
        }

        // Spectra Exchange hooks — on chains where Spectra Router is deployed
        if (otherHooksConfiguration.spectraRouters[chainId] != address(0)) {
            console2.log("Deploying Spectra Exchange Hooks on chainId: ", chainId);
            _deploySpectraExchangeHooks(chainId, env);
        }

        // Odos V3 hooks — on chains where Odos V3 router is deployed
        if (otherHooksConfiguration.odosRouterV3s[chainId] != address(0)) {
            console2.log("Deploying Odos V3 Hooks on chainId: ", chainId);
            _deployOdosV3Hooks(chainId, env);
        }

        // Binance DEX router hook — BSC only; gated on the configured router
        if (otherHooksConfiguration.binanceRouters[chainId] != address(0)) {
            console2.log("Deploying Binance Hooks on chainId: ", chainId);
            _deployBinanceHooks(chainId, env);
        }

        // SushiSwap v7 hooks — gated on BOTH the RedSnwapper and the pinned RouteProcessor for the chain
        if (_sushiConfigured(chainId)) {
            console2.log("Deploying SushiSwap Hooks on chainId: ", chainId);
            _deploySushiSwapHooks(chainId, env);
        }

        // Everlong Router hooks — gated on BOTH the router and its WETH9 for the chain
        if (_everlongConfigured(chainId)) {
            console2.log("Deploying Everlong Hooks on chainId: ", chainId);
            _deployEverlongHooks(chainId, env);
        }

        // CCIP hook — gated on the configured CCIP Router
        if (otherHooksConfiguration.ccipRouters[chainId] != address(0)) {
            console2.log("Deploying CCIP Hooks on chainId: ", chainId);
            _deployCCIPHooks(chainId, env);
        }

        // Nest hooks — explicit chain allowlist (Arc only today); no constructor args
        if (_nestEnabled(chainId)) {
            console2.log("Deploying Nest Hooks on chainId: ", chainId);
            _deployNestHooks(chainId, env);
        }

        // SuperVault cap-bridge hooks — self-gated on superVaultGovernors (skips until configured)
        _deploySuperVaultCapBridgeHooks(chainId, env);
    }

    /// @notice Get bytecode directory based on environment
    function __getOtherHooksBytecodeDirectory(uint256) internal pure returns (string memory) {
        return "script/locked-bytecode/";
    }

    /// @notice Get bytecode from environment-specific artifacts
    function __getOtherHooksBytecode(string memory contractName, uint256 env) internal view returns (bytes memory) {
        string memory artifactPath =
            string(abi.encodePacked(__getOtherHooksBytecodeDirectory(env), contractName, ".json"));
        return vm.getCode(artifactPath);
    }

    /*//////////////////////////////////////////////////////////////
                        MORPHO HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    function _deployMorphoHooks(uint64 chainId, uint256 env) internal {
        _deployMorphoHooksSet(chainId, env);
    }

    function _deployMorphoHooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (MorphoHookAddresses memory hookAddresses)
    {
        uint256 len = 11;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory morphoArg = abi.encode(otherHooksConfiguration.morphos[chainId]);

        // Borrower-side hooks
        hooks[0] = HookDeployment(
            MORPHO_SUPPLY_AND_BORROW_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoSupplyAndBorrowHook", env), morphoArg)
        );
        hooks[1] = HookDeployment(
            MORPHO_BORROW_ONLY_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoBorrowHook", env), morphoArg)
        );
        hooks[2] = HookDeployment(
            MORPHO_REPAY_HOOK_KEY, "", abi.encodePacked(__getOtherHooksBytecode("MorphoRepayHook", env), morphoArg)
        );
        hooks[3] = HookDeployment(
            MORPHO_REPAY_AND_WITHDRAW_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoRepayAndWithdrawHook", env), morphoArg)
        );
        hooks[4] = HookDeployment(
            MORPHO_SUPPLY_HOOK_KEY, "", abi.encodePacked(__getOtherHooksBytecode("MorphoSupplyHook", env), morphoArg)
        );
        hooks[5] = HookDeployment(
            MORPHO_WITHDRAW_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoWithdrawHook", env), morphoArg)
        );

        // Lender-side hook
        hooks[6] = HookDeployment(
            MORPHO_LEND_HOOK_KEY, "", abi.encodePacked(__getOtherHooksBytecode("MorphoLendHook", env), morphoArg)
        );

        // MetaMorpho reallocate hook (no constructor args)
        hooks[7] = HookDeployment(
            META_MORPHO_REALLOCATE_HOOK_KEY, "", __getOtherHooksBytecode("MetaMorphoReallocateHook", env)
        );

        // Morpho Vault V2 single-market force deallocate. No constructor args since SUP-21849 dropped the
        // deploy-time penalty ceiling: the bound is the leaf-committed `maxPenaltyWad` in the hook data.
        hooks[8] = HookDeployment(
            FORCE_DEALLOCATE_MORPHO_HOOK_KEY, "", __getOtherHooksBytecode("ForceDeallocateMorphoHook", env)
        );

        // SUP-21799 vault-level sibling. One constructor word: Morpho Blue is pinned as an immutable so a
        // curator-registered adapter cannot redirect this hook's market reads. `morphos[chainId]` is the
        // same mapping that gates this whole set, so the address differs per chain.
        hooks[9] = HookDeployment(
            FORCE_DEALLOCATE_MORPHO_VAULT_HOOK_KEY,
            "",
            abi.encodePacked(
                __getOtherHooksBytecode("ForceDeallocateMorphoVaultHook", env),
                abi.encode(otherHooksConfiguration.morphos[chainId])
            )
        );

        // SUP-21799 follow-up, reshaped by SUP-21849: the deallocate-and-REDEEM variant, sized in shares; its
        // measured outAmount is what the caller's expectedAssetsOrSharesOut floors. Same constructor word as hooks[9].
        hooks[10] = HookDeployment(
            FORCE_REDEEM_MORPHO_VAULT_HOOK_KEY,
            "",
            abi.encodePacked(
                __getOtherHooksBytecode("ForceRedeemMorphoVaultHook", env),
                abi.encode(otherHooksConfiguration.morphos[chainId])
            )
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        // Assign hook addresses
        hookAddresses.morphoSupplyAndBorrowHook =
            Strings.equal(hooks[0].name, MORPHO_SUPPLY_AND_BORROW_HOOK_KEY) ? addresses[0] : address(0);
        hookAddresses.morphoBorrowHook =
            Strings.equal(hooks[1].name, MORPHO_BORROW_ONLY_HOOK_KEY) ? addresses[1] : address(0);
        hookAddresses.morphoRepayHook = Strings.equal(hooks[2].name, MORPHO_REPAY_HOOK_KEY) ? addresses[2] : address(0);
        hookAddresses.morphoRepayAndWithdrawHook =
            Strings.equal(hooks[3].name, MORPHO_REPAY_AND_WITHDRAW_HOOK_KEY) ? addresses[3] : address(0);
        hookAddresses.morphoSupplyHook =
            Strings.equal(hooks[4].name, MORPHO_SUPPLY_HOOK_KEY) ? addresses[4] : address(0);
        hookAddresses.morphoWithdrawHook =
            Strings.equal(hooks[5].name, MORPHO_WITHDRAW_HOOK_KEY) ? addresses[5] : address(0);
        hookAddresses.morphoLendHook = Strings.equal(hooks[6].name, MORPHO_LEND_HOOK_KEY) ? addresses[6] : address(0);
        hookAddresses.metaMorphoReallocateHook =
            Strings.equal(hooks[7].name, META_MORPHO_REALLOCATE_HOOK_KEY) ? addresses[7] : address(0);
        hookAddresses.forceDeallocateMorphoHook =
            Strings.equal(hooks[8].name, FORCE_DEALLOCATE_MORPHO_HOOK_KEY) ? addresses[8] : address(0);
        hookAddresses.forceDeallocateMorphoVaultHook =
            Strings.equal(hooks[9].name, FORCE_DEALLOCATE_MORPHO_VAULT_HOOK_KEY) ? addresses[9] : address(0);
        hookAddresses.forceRedeemMorphoVaultHook =
            Strings.equal(hooks[10].name, FORCE_REDEEM_MORPHO_VAULT_HOOK_KEY) ? addresses[10] : address(0);

        // Verify no hooks were assigned address(0)
        require(hookAddresses.morphoSupplyAndBorrowHook != address(0), "MorphoSupplyAndBorrowHook not assigned");
        require(hookAddresses.morphoBorrowHook != address(0), "MorphoBorrowHook not assigned");
        require(hookAddresses.morphoRepayHook != address(0), "MorphoRepayHook not assigned");
        require(hookAddresses.morphoRepayAndWithdrawHook != address(0), "MorphoRepayAndWithdrawHook not assigned");
        require(hookAddresses.morphoSupplyHook != address(0), "MorphoSupplyHook not assigned");
        require(hookAddresses.morphoWithdrawHook != address(0), "MorphoWithdrawHook not assigned");
        require(hookAddresses.morphoLendHook != address(0), "MorphoLendHook not assigned");
        require(hookAddresses.metaMorphoReallocateHook != address(0), "MetaMorphoReallocateHook not assigned");
        require(hookAddresses.forceDeallocateMorphoHook != address(0), "ForceDeallocateMorphoHook not assigned");
        require(
            hookAddresses.forceDeallocateMorphoVaultHook != address(0), "ForceDeallocateMorphoVaultHook not assigned"
        );
        require(hookAddresses.forceRedeemMorphoVaultHook != address(0), "ForceRedeemMorphoVaultHook not assigned");

        console2.log("All Morpho hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                    V2 LOAN HOOKS DEPLOYMENT (SUP-20796)
    //////////////////////////////////////////////////////////////*/

    function _deployMorphoV2Hooks(uint64 chainId, uint256 env) internal {
        _deployMorphoV2HooksSet(chainId, env);
    }

    /// @notice Deploy the 6 Morpho V2 loan hooks + the Morpho health-check guard (constructor arg: Morpho singleton)
    function _deployMorphoV2HooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (MorphoV2HookAddresses memory hookAddresses)
    {
        uint256 len = 7;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory morphoArg = abi.encode(otherHooksConfiguration.morphos[chainId]);

        hooks[0] = HookDeployment(
            MORPHO_SUPPLY_AND_BORROW_HOOK_V2_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoSupplyAndBorrowHookV2", env), morphoArg)
        );
        hooks[1] = HookDeployment(
            MORPHO_REPAY_HOOK_V2_KEY, "", abi.encodePacked(__getOtherHooksBytecode("MorphoRepayHookV2", env), morphoArg)
        );
        hooks[2] = HookDeployment(
            MORPHO_REPAY_AND_WITHDRAW_HOOK_V2_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoRepayAndWithdrawHookV2", env), morphoArg)
        );
        hooks[3] = HookDeployment(
            MORPHO_SUPPLY_HOOK_V2_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoSupplyHookV2", env), morphoArg)
        );
        hooks[4] = HookDeployment(
            MORPHO_BORROW_HOOK_V2_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoBorrowHookV2", env), morphoArg)
        );
        hooks[5] = HookDeployment(
            MORPHO_WITHDRAW_COLLATERAL_HOOK_V2_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoWithdrawCollateralHookV2", env), morphoArg)
        );
        hooks[6] = HookDeployment(
            MORPHO_HEALTH_CHECK_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("MorphoHealthCheckHook", env), morphoArg)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.morphoSupplyAndBorrowHookV2 = addresses[0];
        hookAddresses.morphoRepayHookV2 = addresses[1];
        hookAddresses.morphoRepayAndWithdrawHookV2 = addresses[2];
        hookAddresses.morphoSupplyHookV2 = addresses[3];
        hookAddresses.morphoBorrowHookV2 = addresses[4];
        hookAddresses.morphoWithdrawCollateralHookV2 = addresses[5];
        hookAddresses.morphoHealthCheckHook = addresses[6];

        require(hookAddresses.morphoSupplyAndBorrowHookV2 != address(0), "MorphoSupplyAndBorrowHookV2 not assigned");
        require(hookAddresses.morphoRepayHookV2 != address(0), "MorphoRepayHookV2 not assigned");
        require(hookAddresses.morphoRepayAndWithdrawHookV2 != address(0), "MorphoRepayAndWithdrawHookV2 not assigned");
        require(hookAddresses.morphoSupplyHookV2 != address(0), "MorphoSupplyHookV2 not assigned");
        require(hookAddresses.morphoBorrowHookV2 != address(0), "MorphoBorrowHookV2 not assigned");
        require(
            hookAddresses.morphoWithdrawCollateralHookV2 != address(0), "MorphoWithdrawCollateralHookV2 not assigned"
        );
        require(hookAddresses.morphoHealthCheckHook != address(0), "MorphoHealthCheckHook not assigned");

        console2.log("All Morpho V2 hooks deployed and validated successfully.");

        return hookAddresses;
    }

    function _deployAaveV3V2Hooks(uint64 chainId, uint256 env) internal {
        _deployAaveV3V2HooksSet(chainId, env);
    }

    /// @notice Deploy the 3 Aave V3 V2 loan hooks (no constructor args — Pool comes from calldata)
    function _deployAaveV3V2HooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (AaveV3V2HookAddresses memory hookAddresses)
    {
        uint256 len = 3;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        hooks[0] = HookDeployment(
            AAVE_V3_SUPPLY_AND_BORROW_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV3SupplyAndBorrowHookV2", env)
        );
        hooks[1] = HookDeployment(AAVE_V3_REPAY_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV3RepayHookV2", env));
        hooks[2] = HookDeployment(
            AAVE_V3_REPAY_AND_WITHDRAW_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV3RepayAndWithdrawHookV2", env)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.aaveV3SupplyAndBorrowHookV2 = addresses[0];
        hookAddresses.aaveV3RepayHookV2 = addresses[1];
        hookAddresses.aaveV3RepayAndWithdrawHookV2 = addresses[2];

        require(hookAddresses.aaveV3SupplyAndBorrowHookV2 != address(0), "AaveV3SupplyAndBorrowHookV2 not assigned");
        require(hookAddresses.aaveV3RepayHookV2 != address(0), "AaveV3RepayHookV2 not assigned");
        require(hookAddresses.aaveV3RepayAndWithdrawHookV2 != address(0), "AaveV3RepayAndWithdrawHookV2 not assigned");

        console2.log("All Aave V3 V2 hooks deployed and validated successfully.");

        return hookAddresses;
    }

    function _deployAaveV4V2Hooks(uint64 chainId, uint256 env) internal {
        _deployAaveV4V2HooksSet(chainId, env);
    }

    /// @notice Deploy the 3 Aave V4 V2 loan hooks (no constructor args — Spoke comes from calldata)
    function _deployAaveV4V2HooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (AaveV4V2HookAddresses memory hookAddresses)
    {
        uint256 len = 3;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        hooks[0] = HookDeployment(
            AAVE_V4_SUPPLY_AND_BORROW_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV4SupplyAndBorrowHookV2", env)
        );
        hooks[1] = HookDeployment(AAVE_V4_REPAY_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV4RepayHookV2", env));
        hooks[2] = HookDeployment(
            AAVE_V4_REPAY_AND_WITHDRAW_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV4RepayAndWithdrawHookV2", env)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.aaveV4SupplyAndBorrowHookV2 = addresses[0];
        hookAddresses.aaveV4RepayHookV2 = addresses[1];
        hookAddresses.aaveV4RepayAndWithdrawHookV2 = addresses[2];

        require(hookAddresses.aaveV4SupplyAndBorrowHookV2 != address(0), "AaveV4SupplyAndBorrowHookV2 not assigned");
        require(hookAddresses.aaveV4RepayHookV2 != address(0), "AaveV4RepayHookV2 not assigned");
        require(hookAddresses.aaveV4RepayAndWithdrawHookV2 != address(0), "AaveV4RepayAndWithdrawHookV2 not assigned");

        console2.log("All Aave V4 V2 hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
     AAVE V4 STANDALONE V2 + IDLE HOOKS DEPLOYMENT (SUP-21141 / 21142)
    //////////////////////////////////////////////////////////////*/

    function _deployAaveV4V2StandaloneHooks(uint64 chainId, uint256 env) internal {
        _deployAaveV4V2StandaloneHooksSet(chainId, env);
    }

    /// @notice Deploy the 3 standalone Aave V4 V2 loan hooks (no constructor args — Spoke comes from calldata)
    function _deployAaveV4V2StandaloneHooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (AaveV4V2StandaloneHookAddresses memory hookAddresses)
    {
        uint256 len = 4;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        hooks[0] = HookDeployment(AAVE_V4_SUPPLY_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV4SupplyHookV2", env));
        hooks[1] = HookDeployment(AAVE_V4_BORROW_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV4BorrowHookV2", env));
        hooks[2] =
            HookDeployment(AAVE_V4_WITHDRAW_HOOK_V2_KEY, "", __getOtherHooksBytecode("AaveV4WithdrawHookV2", env));
        hooks[3] =
            HookDeployment(AAVE_V4_HEALTH_CHECK_HOOK_KEY, "", __getOtherHooksBytecode("AaveV4HealthCheckHook", env));

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.aaveV4SupplyHookV2 = addresses[0];
        hookAddresses.aaveV4BorrowHookV2 = addresses[1];
        hookAddresses.aaveV4WithdrawHookV2 = addresses[2];
        hookAddresses.aaveV4HealthCheckHook = addresses[3];

        require(hookAddresses.aaveV4SupplyHookV2 != address(0), "AaveV4SupplyHookV2 not assigned");
        require(hookAddresses.aaveV4BorrowHookV2 != address(0), "AaveV4BorrowHookV2 not assigned");
        require(hookAddresses.aaveV4WithdrawHookV2 != address(0), "AaveV4WithdrawHookV2 not assigned");
        require(hookAddresses.aaveV4HealthCheckHook != address(0), "AaveV4HealthCheckHook not assigned");

        console2.log("All Aave V4 V2 standalone hooks deployed and validated successfully.");

        return hookAddresses;
    }

    function _deployAaveV4IdleHooks(uint64 chainId, uint256 env) internal {
        _deployAaveV4IdleHooksSet(chainId, env);
    }

    /// @notice Deploy the 2 idle Aave V4 MONEY_MARKET hooks. ONE constructor arg since SUP-21263: the
    ///         AaveV4ReserveRegistryV2 the hooks resolve a market key's two legs through. The Spoke still
    ///         comes from calldata.
    /// @dev THE REGISTRY ADDRESS IS DERIVED, NOT CONFIGURED — deliberately. `__computeContractAddress`
    ///      reproduces the CREATE2 address `DeployV2Core` deployed the registry at (same salt namespace,
    ///      same `abi.encode(DEPLOYER)` argument), which is identical on every chain within an environment.
    ///      That keeps the two idle hooks at one address per env across all chains, needs no new
    ///      `ConfigOtherHooks` mapping or `Constants` key, and cannot drift from the real registry.
    ///      NOTE THE DELIBERATE ASYMMETRY: `__getOtherHooksBytecode` reads `locked-bytecode/` for EVERY
    ///      env, while `__computeContractAddress(..., env)` reads the env-specific directory
    ///      (`locked-bytecode-dev/` for env 1/2). That is correct and must not be "fixed": the registry was
    ///      deployed by `DeployV2Core` from the env-specific artifact, so only the env-aware lookup is
    ///      guaranteed to reproduce its live address. (In practice the three artifact directories are
    ///      byte-identical today, so what actually separates the prod and staging registry addresses is
    ///      `saltNamespace`; the env-aware read is what keeps this correct if they ever diverge.)
    ///      `__computeContractAddress` calls `vm.getCode`, which reverts inside the cheatcode if the
    ///      artifact is missing — that failure precedes the `require` below.
    function _deployAaveV4IdleHooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (AaveV4IdleHookAddresses memory hookAddresses)
    {
        uint256 len = 2;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        address registryAddr = __computeContractAddress(AAVE_V4_RESERVE_REGISTRY_V2_KEY, abi.encode(DEPLOYER), env);
        // Fail loudly rather than deploy an idle hook whose every op would revert on a codeless registry.
        // One check, not two: CREATE2 cannot yield the zero address, so a zero-address guard is unreachable.
        require(registryAddr.code.length > 0, "AAVE_V4_REGISTRY_NOT_DEPLOYED: run DeployV2Core first");
        console2.log("Aave V4 idle hooks will bind registry:", registryAddr);
        bytes memory registryArg = abi.encode(registryAddr);

        hooks[0] = HookDeployment(
            AAVE_V4_LEND_HOOK_KEY, "", abi.encodePacked(__getOtherHooksBytecode("AaveV4LendHook", env), registryArg)
        );
        hooks[1] = HookDeployment(
            AAVE_V4_REDEEM_HOOK_KEY, "", abi.encodePacked(__getOtherHooksBytecode("AaveV4RedeemHook", env), registryArg)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.aaveV4LendHook = addresses[0];
        hookAddresses.aaveV4RedeemHook = addresses[1];

        require(hookAddresses.aaveV4LendHook != address(0), "AaveV4LendHook not assigned");
        require(hookAddresses.aaveV4RedeemHook != address(0), "AaveV4RedeemHook not assigned");

        console2.log("All Aave V4 idle hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                    EULER EVK HOOKS DEPLOYMENT (SUP-20797)
    //////////////////////////////////////////////////////////////*/

    function _deployEulerHooks(uint64 chainId, uint256 env) internal {
        _deployEulerHooksSet(chainId, env);
    }

    /// @notice Deploy the 3 Euler EVK loan hooks (constructor args: canonical EVC + eVaultFactory
    ///         per chain; vaults remain hook calldata but must be factory-verified proxies)
    function _deployEulerHooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (EulerHookAddresses memory hookAddresses)
    {
        uint256 len = 3;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory eulerArgs = abi.encode(
            otherHooksConfiguration.eulerEvcs[chainId], otherHooksConfiguration.eulerEVaultFactories[chainId]
        );

        hooks[0] = HookDeployment(
            EULER_DEPOSIT_COLLATERAL_AND_BORROW_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("EulerDepositCollateralAndBorrowHook", env), eulerArgs)
        );
        hooks[1] = HookDeployment(
            EULER_REPAY_HOOK_KEY, "", abi.encodePacked(__getOtherHooksBytecode("EulerRepayHook", env), eulerArgs)
        );
        hooks[2] = HookDeployment(
            EULER_REPAY_AND_WITHDRAW_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("EulerRepayAndWithdrawHook", env), eulerArgs)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.eulerDepositCollateralAndBorrowHook = addresses[0];
        hookAddresses.eulerRepayHook = addresses[1];
        hookAddresses.eulerRepayAndWithdrawHook = addresses[2];

        require(
            hookAddresses.eulerDepositCollateralAndBorrowHook != address(0),
            "EulerDepositCollateralAndBorrowHook not assigned"
        );
        require(hookAddresses.eulerRepayHook != address(0), "EulerRepayHook not assigned");
        require(hookAddresses.eulerRepayAndWithdrawHook != address(0), "EulerRepayAndWithdrawHook not assigned");

        console2.log("All Euler EVK hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                        AAVE V4 HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    function _deployAaveV4Hooks(uint64 chainId, uint256 env) internal {
        _deployAaveV4HooksSet(chainId, env);
    }

    /// @notice Deploy all 6 Aave V4 hooks (no constructor args — Spoke comes from calldata)
    function _deployAaveV4HooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (AaveV4HookAddresses memory hookAddresses)
    {
        uint256 len = 6;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        // Aave V4 hooks have no constructor args
        hooks[0] = HookDeployment(AAVE_V4_SUPPLY_HOOK_KEY, "", __getOtherHooksBytecode("AaveV4SupplyHook", env));
        hooks[1] = HookDeployment(AAVE_V4_WITHDRAW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV4WithdrawHook", env));
        hooks[2] = HookDeployment(AAVE_V4_BORROW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV4BorrowHook", env));
        hooks[3] = HookDeployment(AAVE_V4_REPAY_HOOK_KEY, "", __getOtherHooksBytecode("AaveV4RepayHook", env));
        hooks[4] = HookDeployment(
            AAVE_V4_SUPPLY_AND_BORROW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV4SupplyAndBorrowHook", env)
        );
        hooks[5] = HookDeployment(
            AAVE_V4_REPAY_AND_WITHDRAW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV4RepayAndWithdrawHook", env)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.aaveV4SupplyHook = addresses[0];
        hookAddresses.aaveV4WithdrawHook = addresses[1];
        hookAddresses.aaveV4BorrowHook = addresses[2];
        hookAddresses.aaveV4RepayHook = addresses[3];
        hookAddresses.aaveV4SupplyAndBorrowHook = addresses[4];
        hookAddresses.aaveV4RepayAndWithdrawHook = addresses[5];

        // Verify no hooks were assigned address(0)
        require(hookAddresses.aaveV4SupplyHook != address(0), "AaveV4SupplyHook not assigned");
        require(hookAddresses.aaveV4WithdrawHook != address(0), "AaveV4WithdrawHook not assigned");
        require(hookAddresses.aaveV4BorrowHook != address(0), "AaveV4BorrowHook not assigned");
        require(hookAddresses.aaveV4RepayHook != address(0), "AaveV4RepayHook not assigned");
        require(hookAddresses.aaveV4SupplyAndBorrowHook != address(0), "AaveV4SupplyAndBorrowHook not assigned");
        require(hookAddresses.aaveV4RepayAndWithdrawHook != address(0), "AaveV4RepayAndWithdrawHook not assigned");

        console2.log("All Aave V4 hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                        AAVE V3 HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    function _deployAaveV3Hooks(uint64 chainId, uint256 env) internal {
        _deployAaveV3HooksSet(chainId, env);
    }

    /// @notice Deploy all 7 Aave V3 hooks (no constructor args — Pool comes from calldata)
    function _deployAaveV3HooksSet(
        uint64 chainId,
        uint256 env
    )
        private
        returns (AaveV3HookAddresses memory hookAddresses)
    {
        uint256 len = 7;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        // Aave V3 hooks have no constructor args
        hooks[0] = HookDeployment(AAVE_V3_SUPPLY_HOOK_KEY, "", __getOtherHooksBytecode("AaveV3SupplyHook", env));
        hooks[1] = HookDeployment(AAVE_V3_WITHDRAW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV3WithdrawHook", env));
        hooks[2] = HookDeployment(AAVE_V3_BORROW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV3BorrowHook", env));
        hooks[3] = HookDeployment(AAVE_V3_REPAY_HOOK_KEY, "", __getOtherHooksBytecode("AaveV3RepayHook", env));
        hooks[4] = HookDeployment(
            AAVE_V3_SUPPLY_AND_BORROW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV3SupplyAndBorrowHook", env)
        );
        hooks[5] = HookDeployment(
            AAVE_V3_REPAY_AND_WITHDRAW_HOOK_KEY, "", __getOtherHooksBytecode("AaveV3RepayAndWithdrawHook", env)
        );
        hooks[6] = HookDeployment(
            AAVE_V3_REPAY_WITH_ATOKENS_HOOK_KEY, "", __getOtherHooksBytecode("AaveV3RepayWithATokensHook", env)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.aaveV3SupplyHook = addresses[0];
        hookAddresses.aaveV3WithdrawHook = addresses[1];
        hookAddresses.aaveV3BorrowHook = addresses[2];
        hookAddresses.aaveV3RepayHook = addresses[3];
        hookAddresses.aaveV3SupplyAndBorrowHook = addresses[4];
        hookAddresses.aaveV3RepayAndWithdrawHook = addresses[5];
        hookAddresses.aaveV3RepayWithATokensHook = addresses[6];

        require(hookAddresses.aaveV3SupplyHook != address(0), "AaveV3SupplyHook not assigned");
        require(hookAddresses.aaveV3WithdrawHook != address(0), "AaveV3WithdrawHook not assigned");
        require(hookAddresses.aaveV3BorrowHook != address(0), "AaveV3BorrowHook not assigned");
        require(hookAddresses.aaveV3RepayHook != address(0), "AaveV3RepayHook not assigned");
        require(hookAddresses.aaveV3SupplyAndBorrowHook != address(0), "AaveV3SupplyAndBorrowHook not assigned");
        require(hookAddresses.aaveV3RepayAndWithdrawHook != address(0), "AaveV3RepayAndWithdrawHook not assigned");
        require(hookAddresses.aaveV3RepayWithATokensHook != address(0), "AaveV3RepayWithATokensHook not assigned");

        console2.log("All Aave V3 hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                      FIRELIGHT HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    function _deployFirelightHooks(uint64 chainId, uint256 env) internal returns (FirelightHookAddresses memory) {
        uint256 len = 2;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        // Firelight hooks have no constructor args
        hooks[0] = HookDeployment(
            REDEEM_FIRELIGHT_VAULT_HOOK_KEY, "", __getOtherHooksBytecode("RedeemFirelightVaultHook", env)
        );
        hooks[1] = HookDeployment(
            CLAIM_WITHDRAW_FIRELIGHT_VAULT_HOOK_KEY, "", __getOtherHooksBytecode("ClaimWithdrawFirelightVaultHook", env)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        FirelightHookAddresses memory hookAddresses;
        hookAddresses.redeemFirelightVaultHook = addresses[0];
        hookAddresses.claimWithdrawFirelightVaultHook = addresses[1];

        require(hookAddresses.redeemFirelightVaultHook != address(0), "RedeemFirelightVaultHook not assigned");
        require(
            hookAddresses.claimWithdrawFirelightVaultHook != address(0), "ClaimWithdrawFirelightVaultHook not assigned"
        );

        console2.log("All Firelight hooks deployed and validated successfully.");

        return hookAddresses;
    }

    function _deployAlgebraIntegralHooks(
        uint64 chainId,
        uint256 env
    )
        internal
        returns (AlgebraIntegralHookAddresses memory)
    {
        uint256 len = 2;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory routerArg = abi.encode(otherHooksConfiguration.algebraSwapRouters[chainId]);

        hooks[0] = HookDeployment(
            SWAP_ALGEBRA_INTEGRAL_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("SwapAlgebraIntegralHook", env), routerArg)
        );
        hooks[1] = HookDeployment(
            APPROVE_AND_SWAP_ALGEBRA_INTEGRAL_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndSwapAlgebraIntegralHook", env), routerArg)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        AlgebraIntegralHookAddresses memory hookAddresses;
        hookAddresses.swapAlgebraIntegralHook = addresses[0];
        hookAddresses.approveAndSwapAlgebraIntegralHook = addresses[1];

        require(hookAddresses.swapAlgebraIntegralHook != address(0), "SwapAlgebraIntegralHook not assigned");
        require(
            hookAddresses.approveAndSwapAlgebraIntegralHook != address(0),
            "ApproveAndSwapAlgebraIntegralHook not assigned"
        );

        console2.log("All Algebra Integral hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                        BINANCE HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploys ApproveAndSwapBinanceHook (SUP-21203). No plain Swap variant exists by design:
    ///         the router calldata is opaque, so the allowance must be scoped to each execution.
    function _sushiConfigured(uint64 chainId) internal view returns (bool) {
        return otherHooksConfiguration.sushiRedSnwappers[chainId] != address(0)
            && otherHooksConfiguration.sushiRouteProcessors[chainId] != address(0);
    }

    function _everlongConfigured(uint64 chainId) internal view returns (bool) {
        return otherHooksConfiguration.everlongRouters[chainId] != address(0)
            && otherHooksConfiguration.everlongWeth9s[chainId] != address(0);
    }

    /// @dev Both Sushi instances pin RedSnwapper (spender + target) and the chain's RouteProcessor (the only
    ///      executor accepted in the calldata) as immutables, plus the native sentinel.
    function _deploySushiSwapHooks(
        uint64 chainId,
        uint256 env
    )
        internal
        returns (SushiSwapHookAddresses memory hookAddresses)
    {
        address redSnwapper = otherHooksConfiguration.sushiRedSnwappers[chainId];
        address routeProcessor = otherHooksConfiguration.sushiRouteProcessors[chainId];
        // A codeless venue would deploy two hooks whose every swap reverts with no named reason.
        require(redSnwapper.code.length > 0, "SUSHISWAP_RED_SNWAPPER_NOT_DEPLOYED");
        require(routeProcessor.code.length > 0, "SUSHISWAP_ROUTE_PROCESSOR_NOT_DEPLOYED");
        bytes memory args = abi.encode(redSnwapper, routeProcessor, NATIVE_TOKEN_DEFAULT);

        hookAddresses.swapSushiSwapHook = __deployContract(
            SWAP_SUSHISWAP_HOOK_KEY,
            chainId,
            __getSalt(SWAP_SUSHISWAP_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("SwapSushiSwapHook", env), args)
        );
        hookAddresses.approveAndSwapSushiSwapHook = __deployContract(
            APPROVE_AND_SWAP_SUSHISWAP_HOOK_KEY,
            chainId,
            __getSalt(APPROVE_AND_SWAP_SUSHISWAP_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndSwapSushiSwapHook", env), args)
        );
        require(hookAddresses.swapSushiSwapHook != address(0), "SwapSushiSwapHook not assigned");
        require(hookAddresses.approveAndSwapSushiSwapHook != address(0), "ApproveAndSwapSushiSwapHook not assigned");
        console2.log("All SushiSwap hooks deployed and validated successfully.");
    }

    /// @dev Both Everlong instances pin the router (canonical SwapRouter02), its WETH9 and the native sentinel.
    function _deployEverlongHooks(
        uint64 chainId,
        uint256 env
    )
        internal
        returns (EverlongHookAddresses memory hookAddresses)
    {
        address router = otherHooksConfiguration.everlongRouters[chainId];
        address weth9 = otherHooksConfiguration.everlongWeth9s[chainId];
        require(router.code.length > 0, "EVERLONG_ROUTER_NOT_DEPLOYED");
        require(weth9.code.length > 0, "EVERLONG_WETH9_NOT_DEPLOYED");
        bytes memory args = abi.encode(router, weth9, NATIVE_TOKEN_DEFAULT);

        hookAddresses.swapEverlongHook = __deployContract(
            SWAP_EVERLONG_HOOK_KEY,
            chainId,
            __getSalt(SWAP_EVERLONG_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("SwapEverlongHook", env), args)
        );
        hookAddresses.approveAndSwapEverlongHook = __deployContract(
            APPROVE_AND_SWAP_EVERLONG_HOOK_KEY,
            chainId,
            __getSalt(APPROVE_AND_SWAP_EVERLONG_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndSwapEverlongHook", env), args)
        );
        require(hookAddresses.swapEverlongHook != address(0), "SwapEverlongHook not assigned");
        require(hookAddresses.approveAndSwapEverlongHook != address(0), "ApproveAndSwapEverlongHook not assigned");
        console2.log("All Everlong hooks deployed and validated successfully.");
    }

    /// @dev The hook pins the chain's CCIP Router (approval spender + ccipSend target) as its only immutable
    function _deployCCIPHooks(uint64 chainId, uint256 env) internal returns (CCIPHookAddresses memory hookAddresses) {
        address router = otherHooksConfiguration.ccipRouters[chainId];
        // A codeless router would deploy a hook whose every send reverts with no named reason.
        require(router.code.length > 0, "CCIP_ROUTER_NOT_DEPLOYED");

        hookAddresses.approveAndCCIPSendTokenHook = __deployContract(
            APPROVE_AND_CCIP_SEND_TOKEN_HOOK_KEY,
            chainId,
            __getSalt(APPROVE_AND_CCIP_SEND_TOKEN_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndCCIPSendTokenHook", env), abi.encode(router))
        );
        require(hookAddresses.approveAndCCIPSendTokenHook != address(0), "ApproveAndCCIPSendTokenHook not assigned");
        console2.log("All CCIP hooks deployed and validated successfully.");
    }

    /// @dev Chains where Nest vaults the hooks target are live. Arc (5042): nOPAL NestVault + ComplianceProxy V2.
    function _nestEnabled(uint64 chainId) internal pure returns (bool) {
        return chainId == ARC_CHAIN_ID;
    }

    /// @dev Neither hook has constructor args: the vault, compliance proxy and token all come from calldata
    function _deployNestHooks(uint64 chainId, uint256 env) internal returns (NestHookAddresses memory hookAddresses) {
        hookAddresses.approveAndDepositNestVaultHook = __deployContract(
            APPROVE_AND_DEPOSIT_NEST_VAULT_HOOK_KEY,
            chainId,
            __getSalt(APPROVE_AND_DEPOSIT_NEST_VAULT_HOOK_KEY),
            __getOtherHooksBytecode("ApproveAndDepositNestVaultHook", env)
        );
        hookAddresses.updateRedeemNestVaultHook = __deployContract(
            UPDATE_REDEEM_NEST_VAULT_HOOK_KEY,
            chainId,
            __getSalt(UPDATE_REDEEM_NEST_VAULT_HOOK_KEY),
            __getOtherHooksBytecode("UpdateRedeemNestVaultHook", env)
        );
        require(
            hookAddresses.approveAndDepositNestVaultHook != address(0), "ApproveAndDepositNestVaultHook not assigned"
        );
        require(hookAddresses.updateRedeemNestVaultHook != address(0), "UpdateRedeemNestVaultHook not assigned");
        console2.log("All Nest hooks deployed and validated successfully.");
    }

    function _deployBinanceHooks(
        uint64 chainId,
        uint256 env
    )
        internal
        returns (BinanceHookAddresses memory hookAddresses)
    {
        address router = otherHooksConfiguration.binanceRouters[chainId];
        uint256 cap = otherHooksConfiguration.binanceMaxInputAmounts[chainId];
        require(router.code.length > 0, "BINANCE_ROUTER_NOT_DEPLOYED");
        require(cap != 0, "BINANCE_MAX_INPUT_AMOUNT_NOT_SET");

        hookAddresses.approveAndSwapBinanceHook = __deployContract(
            APPROVE_AND_SWAP_BINANCE_HOOK_KEY,
            chainId,
            __getSalt(APPROVE_AND_SWAP_BINANCE_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndSwapBinanceHook", env), abi.encode(router, cap))
        );
        require(hookAddresses.approveAndSwapBinanceHook != address(0), "ApproveAndSwapBinanceHook not assigned");

        console2.log("ApproveAndSwapBinanceHook deployed at:", hookAddresses.approveAndSwapBinanceHook);
    }

    /*//////////////////////////////////////////////////////////////
                    SPECTRA EXCHANGE HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    function _deploySpectraExchangeHooks(
        uint64 chainId,
        uint256 env
    )
        internal
        returns (SpectraExchangeHookAddresses memory)
    {
        uint256 len = 2;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory routerArg = abi.encode(otherHooksConfiguration.spectraRouters[chainId]);

        hooks[0] = HookDeployment(
            SPECTRA_EXCHANGE_DEPOSIT_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("SpectraExchangeDepositHook", env), routerArg)
        );
        hooks[1] = HookDeployment(
            SPECTRA_EXCHANGE_REDEEM_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("SpectraExchangeRedeemHook", env), routerArg)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        SpectraExchangeHookAddresses memory hookAddresses;
        hookAddresses.spectraExchangeDepositHook = addresses[0];
        hookAddresses.spectraExchangeRedeemHook = addresses[1];

        require(hookAddresses.spectraExchangeDepositHook != address(0), "SpectraExchangeDepositHook not assigned");
        require(hookAddresses.spectraExchangeRedeemHook != address(0), "SpectraExchangeRedeemHook not assigned");

        console2.log("All Spectra Exchange hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                          DETH HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploy all 3 DETH hooks (no constructor args — AsyncRedeemer/Machine come from calldata)
    function _deployDETHHooks(uint64 chainId, uint256 env) internal returns (DETHHookAddresses memory) {
        uint256 len = 3;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        // DETH hooks have no constructor args
        hooks[0] =
            HookDeployment(REQUEST_REDEEM_DETH_HOOK_KEY, "", __getOtherHooksBytecode("RequestRedeemDETHHook", env));
        hooks[1] = HookDeployment(
            APPROVE_AND_REQUEST_REDEEM_DETH_HOOK_KEY,
            "",
            __getOtherHooksBytecode("ApproveAndRequestRedeemDETHHook", env)
        );
        hooks[2] = HookDeployment(CLAIM_ASSETS_DETH_HOOK_KEY, "", __getOtherHooksBytecode("ClaimAssetsDETHHook", env));

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        DETHHookAddresses memory hookAddresses;
        hookAddresses.requestRedeemDETHHook = addresses[0];
        hookAddresses.approveAndRequestRedeemDETHHook = addresses[1];
        hookAddresses.claimAssetsDETHHook = addresses[2];

        require(hookAddresses.requestRedeemDETHHook != address(0), "RequestRedeemDETHHook not assigned");
        require(
            hookAddresses.approveAndRequestRedeemDETHHook != address(0), "ApproveAndRequestRedeemDETHHook not assigned"
        );
        require(hookAddresses.claimAssetsDETHHook != address(0), "ClaimAssetsDETHHook not assigned");

        console2.log("All DETH hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                SUPERVAULT CAP-BRIDGE HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploy the SuperVault cap-bridge hooks (Across / deBridge / Stargate senders with a
    ///         SuperGovernor-managed outflow cap; PRs #987/#993/#995).
    /// @dev Family-gated on otherHooksConfiguration.superVaultGovernors: SuperGovernor is a
    ///      v2-periphery deployment that has not reached staging/prod yet, so the gate table is
    ///      empty and this family is skipped on every chain until governance addresses are
    ///      configured (see ConfigOtherHooks). Each hook additionally gates on its bridge
    ///      endpoint; the SuperValidator address is read from the chain's deployment output.
    function _deploySuperVaultCapBridgeHooks(uint64 chainId, uint256 env) internal {
        address superGovernor = otherHooksConfiguration.superVaultGovernors[chainId];
        if (superGovernor == address(0)) {
            console2.log("SuperVault cap-bridge hooks skipped (no SuperGovernor configured) on chainId: ", chainId);
            return;
        }

        address validator = _readDeployedCoreAddress(chainId, env, SUPER_VALIDATOR_KEY);
        require(validator != address(0), "CAP_BRIDGE_SUPER_VALIDATOR_NOT_FOUND");

        address acrossSpokePool = configuration.acrossSpokePoolV3s[chainId];
        if (acrossSpokePool != address(0)) {
            address hook = __deployContract(
                SUPERVAULT_ACROSS_CAP_BRIDGE_HOOK_KEY,
                chainId,
                __getSalt(SUPERVAULT_ACROSS_CAP_BRIDGE_HOOK_KEY),
                abi.encodePacked(
                    __getOtherHooksBytecode("SuperVaultAcrossCapBridgeHook", env),
                    abi.encode(acrossSpokePool, validator, superGovernor)
                )
            );
            require(hook != address(0), "SuperVaultAcrossCapBridgeHook not assigned");
        }

        address dlnSource = configuration.debridgeSrcDln[chainId];
        if (dlnSource != address(0)) {
            address hook = __deployContract(
                SUPERVAULT_DEBRIDGE_CAP_BRIDGE_HOOK_KEY,
                chainId,
                __getSalt(SUPERVAULT_DEBRIDGE_CAP_BRIDGE_HOOK_KEY),
                abi.encodePacked(
                    __getOtherHooksBytecode("SuperVaultDeBridgeCapBridgeHook", env),
                    abi.encode(dlnSource, validator, superGovernor)
                )
            );
            require(hook != address(0), "SuperVaultDeBridgeCapBridgeHook not assigned");
        }

        if (
            configuration.lzEndpointV2s[chainId] != address(0)
                && configuration.stargateTokenMessagings[chainId] != address(0)
        ) {
            address hook = __deployContract(
                SUPERVAULT_STARGATE_CAP_BRIDGE_HOOK_KEY,
                chainId,
                __getSalt(SUPERVAULT_STARGATE_CAP_BRIDGE_HOOK_KEY),
                abi.encodePacked(
                    __getOtherHooksBytecode("SuperVaultStargateCapBridgeHook", env),
                    abi.encode(validator, superGovernor)
                )
            );
            require(hook != address(0), "SuperVaultStargateCapBridgeHook not assigned");
        }

        console2.log("SuperVault cap-bridge hooks deployed on chainId: ", chainId);
    }

    /// @notice Read a deployed core contract address from the environment output file
    /// @dev Only prod (0) and staging (2) have canonical output dirs; returns address(0) when the
    ///      file or key is absent so callers decide the fallback
    function _readDeployedCoreAddress(uint64 chainId, uint256 env, string memory key) internal view returns (address) {
        if (env != 0 && env != 2) return address(0);
        string memory root = vm.envOr("SUPERFORM_PROJECT_ROOT", vm.projectRoot());
        string memory outputPath = string(
            abi.encodePacked(
                root,
                "/script/output/",
                env == 0 ? "prod" : "staging",
                "/",
                vm.toString(uint256(chainId)),
                "/",
                chainNames[chainId],
                "-latest.json"
            )
        );
        if (!vm.exists(outputPath)) return address(0);
        try vm.parseJsonAddress(vm.readFile(outputPath), string.concat(".", key)) returns (address addr) {
            return addr;
        } catch {
            return address(0);
        }
    }

    /*//////////////////////////////////////////////////////////////
                    FEE SPLITTING HOOK DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploy FeeSplittingHook (takes the canonical native-token sentinel as its only
    ///         constructor arg; chain-uniform per ConfigCore's nativeTokens mapping)
    function _deployFeeSplittingHook(uint64 chainId, uint256 env) internal returns (address feeSplittingHook) {
        feeSplittingHook = __deployContract(
            FEE_SPLITTING_HOOK_KEY,
            chainId,
            __getSalt(FEE_SPLITTING_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("FeeSplittingHook", env), abi.encode(NATIVE_TOKEN_DEFAULT))
        );

        require(feeSplittingHook != address(0), "FeeSplittingHook not assigned");
        console2.log("FeeSplittingHook deployed:", feeSplittingHook);
    }

    /*//////////////////////////////////////////////////////////////
                    SPONSORSHIP CONTRACTS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploy NativeFeeSponsorship (no constructor args) and FetchNativeFeeHook (takes sponsorship address)
    function _deploySponsorshipContracts(uint64 chainId, uint256 env) internal returns (SponsorshipAddresses memory) {
        // First deploy NativeFeeSponsorship (no constructor args)
        address sponsorship = __deployContract(
            NATIVE_FEE_SPONSORSHIP_KEY,
            chainId,
            __getSalt(NATIVE_FEE_SPONSORSHIP_KEY),
            __getOtherHooksBytecode("NativeFeeSponsorship", env)
        );

        // Then deploy FetchNativeFeeHook with sponsorship address as constructor arg
        bytes memory sponsorshipArg = abi.encode(sponsorship);
        address fetchHook = __deployContract(
            FETCH_NATIVE_FEE_HOOK_KEY,
            chainId,
            __getSalt(FETCH_NATIVE_FEE_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("FetchNativeFeeHook", env), sponsorshipArg)
        );

        SponsorshipAddresses memory addresses;
        addresses.nativeFeeSponsorship = sponsorship;
        addresses.fetchNativeFeeHook = fetchHook;

        require(addresses.nativeFeeSponsorship != address(0), "NativeFeeSponsorship not assigned");
        require(addresses.fetchNativeFeeHook != address(0), "FetchNativeFeeHook not assigned");

        console2.log("All Sponsorship contracts deployed and validated successfully.");

        return addresses;
    }

    /*//////////////////////////////////////////////////////////////
                        RFLR HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploy 5 rFLR hooks (constructor args: RNAT address, and RNAT+WFLR for withdraw hooks)
    function _deployRFLRHooks(uint64 chainId, uint256 env) internal returns (RFLRHookAddresses memory) {
        uint256 len = 5;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        hooks[0] = HookDeployment(
            CLAIM_RFLR_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("ClaimRFLRHook", env), abi.encode(RNAT_FLARE))
        );
        hooks[1] = HookDeployment(
            CLAIM_RFLRV2_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("ClaimRFLRV2Hook", env), abi.encode(RNAT_FLARE))
        );
        hooks[2] = HookDeployment(
            CLAIM_RFLRV3_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("ClaimRFLRV3Hook", env), abi.encode(RNAT_FLARE))
        );
        hooks[3] = HookDeployment(
            WITHDRAW_RFLR_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("WithdrawRFLRHook", env), abi.encode(RNAT_FLARE, WFLR_FLARE))
        );
        hooks[4] = HookDeployment(
            WITHDRAW_VESTED_RFLR_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("WithdrawVestedRFLRHook", env), abi.encode(RNAT_FLARE, WFLR_FLARE))
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        RFLRHookAddresses memory hookAddresses;
        hookAddresses.claimRFLRHook = addresses[0];
        hookAddresses.claimRFLRV2Hook = addresses[1];
        hookAddresses.claimRFLRV3Hook = addresses[2];
        hookAddresses.withdrawRFLRHook = addresses[3];
        hookAddresses.withdrawVestedRFLRHook = addresses[4];

        require(hookAddresses.claimRFLRHook != address(0), "ClaimRFLRHook not assigned");
        require(hookAddresses.claimRFLRV2Hook != address(0), "ClaimRFLRV2Hook not assigned");
        require(hookAddresses.claimRFLRV3Hook != address(0), "ClaimRFLRV3Hook not assigned");
        require(hookAddresses.withdrawRFLRHook != address(0), "WithdrawRFLRHook not assigned");
        require(hookAddresses.withdrawVestedRFLRHook != address(0), "WithdrawVestedRFLRHook not assigned");

        console2.log("All rFLR hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /// @notice Deploy 2 rFLR V2 withdraw hooks (WithdrawRFLRHookV2 + WithdrawVestedRFLRHookV2)
    function _deployRFLRV2Hooks(uint64 chainId, uint256 env) internal returns (RFLRHookV2Addresses memory) {
        uint256 len = 2;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory rnatWflrArgs = abi.encode(RNAT_FLARE, WFLR_FLARE);

        hooks[0] = HookDeployment(
            WITHDRAW_RFLR_HOOK_V2_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("WithdrawRFLRHookV2", env), rnatWflrArgs)
        );
        hooks[1] = HookDeployment(
            WITHDRAW_VESTED_RFLR_HOOK_V2_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("WithdrawVestedRFLRHookV2", env), rnatWflrArgs)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        RFLRHookV2Addresses memory hookAddresses;
        hookAddresses.withdrawRFLRHookV2 = addresses[0];
        hookAddresses.withdrawVestedRFLRHookV2 = addresses[1];

        require(hookAddresses.withdrawRFLRHookV2 != address(0), "WithdrawRFLRHookV2 not assigned");
        require(hookAddresses.withdrawVestedRFLRHookV2 != address(0), "WithdrawVestedRFLRHookV2 not assigned");

        console2.log("All rFLR V2 hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                      ODOS V3 HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    function _deployOdosV3Hooks(uint64 chainId, uint256 env) internal returns (OdosV3HookAddresses memory) {
        uint256 len = 2;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory routerArg = abi.encode(otherHooksConfiguration.odosRouterV3s[chainId]);

        hooks[0] = HookDeployment(
            SWAP_ODOSV3_HOOK_KEY, "", abi.encodePacked(__getOtherHooksBytecode("SwapOdosV3Hook", env), routerArg)
        );
        hooks[1] = HookDeployment(
            APPROVE_AND_SWAP_ODOSV3_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndSwapOdosV3Hook", env), routerArg)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        OdosV3HookAddresses memory hookAddresses;
        hookAddresses.swapOdosV3Hook = addresses[0];
        hookAddresses.approveAndSwapOdosV3Hook = addresses[1];

        require(hookAddresses.swapOdosV3Hook != address(0), "SwapOdosV3Hook not assigned");
        require(hookAddresses.approveAndSwapOdosV3Hook != address(0), "ApproveAndSwapOdosV3Hook not assigned");

        console2.log("All Odos V3 hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
              WRAPPED NATIVE HOOK DEPLOYMENT (ETHEREUM + FLARE)
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploy WrappedNativeHook with chain-specific wrapped native address
    /// @dev Ethereum → WETH, Flare → WFLR (same ABI for deposit/withdraw)
    function _deployWrappedNativeHook(uint64 chainId, uint256 env) internal returns (WrappedNativeHookAddress memory) {
        address wrappedNativeToken = chainId == MAINNET_CHAIN_ID ? WETH_ETHEREUM : WFLR_FLARE;
        bytes memory wflrArg = abi.encode(wrappedNativeToken);

        address wrappedNativeHook = __deployContract(
            WRAPPED_NATIVE_HOOK_KEY,
            chainId,
            __getSalt(WRAPPED_NATIVE_HOOK_KEY),
            abi.encodePacked(__getOtherHooksBytecode("WrappedNativeHook", env), wflrArg)
        );

        require(wrappedNativeHook != address(0), "WrappedNativeHook not assigned");

        console2.log("WrappedNativeHook deployed and validated successfully at:", wrappedNativeHook);

        WrappedNativeHookAddress memory hookAddress;
        hookAddress.wrappedNativeHook = wrappedNativeHook;
        return hookAddress;
    }

    /*//////////////////////////////////////////////////////////////
                        HYPERCORE HOOKS DEPLOYMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploys the Hyperliquid CoreWriter hooks, deposit and gas funding hooks, and read-only perp oracle
    /// @dev Gated on CoreWriter being configured for the chain, so this is HyperEVM-only.
    ///      The CoreWriter leaves share a writer address; the deposit hook is not a
    ///      CoreWriter hook and pins its token, gateway and undocumented uint32 as immutables. The
    ///      oracle is the read side of the same family (HyperCore read precompiles, which exist only
    ///      where CoreWriter does): no constructor args, zero storage, not an IYieldSourceOracle, so
    ///      it is NOT registered with the SuperLedger, and not an ISuperHook, so it is deliberately
    ///      absent from script/run/others/register_hypercore_hooks.sh (SuperGovernor hook set).
    function _deployHyperCoreHooks(uint64 chainId, uint256 env) internal returns (HyperCoreHookAddresses memory) {
        HyperCoreHookAddresses memory hookAddresses;

        uint256 len = 14;
        HookDeployment[] memory hooks = new HookDeployment[](len);
        address[] memory addresses = new address[](len);

        bytes memory coreWriterArg = abi.encode(otherHooksConfiguration.coreWriters[chainId]);
        bytes memory builderFeeArgs =
            abi.encode(otherHooksConfiguration.coreWriters[chainId], HYPERCORE_MAX_BUILDER_FEE_RATE_PERPS);
        bytes memory depositArgs = _hyperCoreDepositArgsForChain(chainId, HYPERCORE_DESTINATION_DEX_PERP);
        bytes memory depositSpotArgs = _hyperCoreDepositArgsForChain(chainId, HYPERCORE_DESTINATION_DEX_SPOT);

        hooks[0] = HookDeployment(
            HYPERCORE_ADD_API_WALLET_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreAddApiWalletHook", env), coreWriterArg)
        );
        hooks[1] = HookDeployment(
            HYPERCORE_USD_CLASS_TRANSFER_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreUsdClassTransferHook", env), coreWriterArg)
        );
        hooks[2] = HookDeployment(
            HYPERCORE_SEND_ASSET_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreSendAssetHook", env), coreWriterArg)
        );
        hooks[3] = HookDeployment(
            HYPERCORE_APPROVE_BUILDER_FEE_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreApproveBuilderFeeHook", env), builderFeeArgs)
        );
        hooks[4] = HookDeployment(
            APPROVE_AND_HYPERCORE_DEPOSIT_USDC_PERP_HOOK_KEY,
            "",
            // The key names the instance; the bytecode lookup names the contract. They differ here
            // because one contract ships once per (token, destinationDex) pair — see the key's
            // rationale in ConstantsOtherHooks.
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndHyperCoreDepositHook", env), depositArgs)
        );
        hooks[5] = HookDeployment(
            HYPERCORE_PERP_POSITION_ORACLE_KEY,
            "",
            // No constructor args: the read precompile addresses are protocol constants on 999/998.
            __getOtherHooksBytecode("HyperCorePerpPositionOracle", env)
        );
        hooks[6] = HookDeployment(
            HYPERCORE_GAS_TOP_UP_HOOK_KEY,
            "",
            // Fixed protocol recipient; no caller-selected constructor dependency.
            __getOtherHooksBytecode("HyperCoreGasTopUpHook", env)
        );
        hooks[7] = HookDeployment(
            HYPERCORE_SET_UNIFIED_ACCOUNT_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreSetUnifiedAccountHook", env), coreWriterArg)
        );
        hooks[8] = HookDeployment(
            HYPERCORE_SET_PORTFOLIO_MARGIN_ACCOUNT_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreSetPortfolioMarginAccountHook", env), coreWriterArg)
        );
        hooks[9] = HookDeployment(
            HYPERCORE_SET_STANDARD_ACCOUNT_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreSetStandardAccountHook", env), coreWriterArg)
        );
        hooks[10] = HookDeployment(
            HYPERCORE_LEND_SUPPLY_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreLendSupplyHook", env), coreWriterArg)
        );
        hooks[11] = HookDeployment(
            HYPERCORE_LEND_WITHDRAW_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("HyperCoreLendWithdrawHook", env), coreWriterArg)
        );
        // Read-only spot oracle: no constructor args (precompile addresses are protocol constants).
        hooks[12] = HookDeployment(HYPERCORE_SPOT_ORACLE_KEY, "", __getOtherHooksBytecode("HyperCoreSpotOracle", env));
        // Second instance of the deposit contract, same token and gateway, spot destination.
        hooks[13] = HookDeployment(
            APPROVE_AND_HYPERCORE_DEPOSIT_USDC_SPOT_HOOK_KEY,
            "",
            abi.encodePacked(__getOtherHooksBytecode("ApproveAndHyperCoreDepositHook", env), depositSpotArgs)
        );

        for (uint256 i = 0; i < len; ++i) {
            HookDeployment memory hook = hooks[i];
            string memory saltName = bytes(hook.saltOverride).length > 0 ? hook.saltOverride : hook.name;
            addresses[i] = __deployContract(hook.name, chainId, __getSalt(saltName), hook.creationCode);
        }

        hookAddresses.hyperCoreAddApiWalletHook = addresses[0];
        hookAddresses.hyperCoreUsdClassTransferHook = addresses[1];
        hookAddresses.hyperCoreSendAssetHook = addresses[2];
        hookAddresses.hyperCoreApproveBuilderFeeHook = addresses[3];
        hookAddresses.approveAndHyperCoreDepositUsdcPerpHook = addresses[4];
        hookAddresses.hyperCorePerpPositionOracle = addresses[5];
        hookAddresses.hyperCoreGasTopUpHook = addresses[6];
        hookAddresses.hyperCoreSetUnifiedAccountHook = addresses[7];
        hookAddresses.hyperCoreSetPortfolioMarginAccountHook = addresses[8];
        hookAddresses.hyperCoreSetStandardAccountHook = addresses[9];
        hookAddresses.hyperCoreLendSupplyHook = addresses[10];
        hookAddresses.hyperCoreLendWithdrawHook = addresses[11];
        hookAddresses.hyperCoreSpotOracle = addresses[12];
        hookAddresses.approveAndHyperCoreDepositUsdcSpotHook = addresses[13];

        require(hookAddresses.hyperCoreAddApiWalletHook != address(0), "HyperCoreAddApiWalletHook not assigned");
        require(hookAddresses.hyperCoreUsdClassTransferHook != address(0), "HyperCoreUsdClassTransferHook not assigned");
        require(hookAddresses.hyperCoreSendAssetHook != address(0), "HyperCoreSendAssetHook not assigned");
        require(
            hookAddresses.hyperCoreApproveBuilderFeeHook != address(0), "HyperCoreApproveBuilderFeeHook not assigned"
        );
        require(
            hookAddresses.approveAndHyperCoreDepositUsdcPerpHook != address(0),
            "ApproveAndHyperCoreDepositUsdcPerpHook not assigned"
        );
        require(hookAddresses.hyperCorePerpPositionOracle != address(0), "HyperCorePerpPositionOracle not assigned");
        require(hookAddresses.hyperCoreGasTopUpHook != address(0), "HyperCoreGasTopUpHook not assigned");
        require(
            hookAddresses.hyperCoreSetUnifiedAccountHook != address(0), "HyperCoreSetUnifiedAccountHook not assigned"
        );
        require(
            hookAddresses.hyperCoreSetPortfolioMarginAccountHook != address(0),
            "HyperCoreSetPortfolioMarginAccountHook not assigned"
        );
        require(
            hookAddresses.hyperCoreSetStandardAccountHook != address(0), "HyperCoreSetStandardAccountHook not assigned"
        );
        require(hookAddresses.hyperCoreLendSupplyHook != address(0), "HyperCoreLendSupplyHook not assigned");
        require(hookAddresses.hyperCoreLendWithdrawHook != address(0), "HyperCoreLendWithdrawHook not assigned");
        require(hookAddresses.hyperCoreSpotOracle != address(0), "HyperCoreSpotOracle not assigned");
        require(
            hookAddresses.approveAndHyperCoreDepositUsdcSpotHook != address(0),
            "ApproveAndHyperCoreDepositUsdcSpotHook not assigned"
        );

        console2.log("All HyperCore hooks deployed and validated successfully.");

        return hookAddresses;
    }

    /*//////////////////////////////////////////////////////////////
                              GYLD BONDS
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploys the Gyld tokenized-bond contracts in dependency order.
    /// @dev A CHAIN OF DEPENDENCIES, which is why this family is not a flat hook list like the others: the
    ///      oracle takes the registry and the guard takes the oracle. Each is deployed and its ACTUAL address
    ///      fed to the next, rather than derived with `__computeContractAddress` as the Aave V4 idle hooks
    ///      do, because they ship together here and a derived address would only add a way to drift.
    /// @dev THE TWO TRADE INSTANCES TAKE THE VENUE, THEIR CAP, THE POLICY AND A SIDE. They still read no
    ///      instrument configuration themselves — everything Gyld-specific sits behind `IGyldTradePolicy` —
    ///      but tradability IS enforced on their own execution path, because each one calls
    ///      `GyldTradePolicy` from its `preExecute` and `postExecute`. So they depend on the policy this
    ///      function deploys, which in turn depends on the registry and oracle above it.
    /// @dev The earlier text here said tradability was enforced by `GyldTradeGuardHook`, "which every Gyld
    ///      leaf must include". That was review finding F1 and it was false: the strategy authorises each
    ///      leaf independently, so a leaf could simply omit the guard. The guard is now an OPTIONAL
    ///      per-leaf freshness tightener.
    /// @dev THE LEDGER CONFIGURATION ADDRESS IS DERIVED, the same way the Aave V4 idle hooks derive their
    ///      registry: `DeployV2Core` deployed it at a CREATE2 address that is identical on every chain
    ///      within an environment. Note the same deliberate asymmetry documented there —
    ///      `__getOtherHooksBytecode` reads `locked-bytecode/` for every env while
    ///      `__computeContractAddress(..., env)` reads the env-specific directory, which is correct because
    ///      the ledger configuration was deployed from the env-specific artifact.
    /// @dev THE ORACLE IS NOT REGISTERED IN `SuperLedgerConfiguration` BY THIS SCRIPT. It must be registered
    ///      with `feePercent = 0` and never against `FlatFeeLedger`, because a bond's coupon accrual is not
    ///      performance yield. That is a governance action with a value this script must not choose; see
    ///      `AddToSuperLedgerConfiguration`.
    /// @dev THE REGISTRY IS BORN WITH `DEPLOYER` AS ITS ADMIN and holds no instruments, so it is inert until
    ///      governance registers one. Hand it over with `TransferGyldBondRegistryRoles` before registering.
    /// @param chainId The chain being deployed to
    /// @param env The deployment environment, which selects the bytecode artifact directory
    /// @param verbose When true (`runGyld`), log the three valuation addresses and say explicitly that the
    ///        trade instances were skipped, so a targeted run of the valuation half reads as a deliberate
    ///        outcome rather than a silent partial deploy. The skip rule itself is the same either way:
    ///        the trade instances ship only when a settlement address is configured.
    function _deployGyldHooks(
        uint64 chainId,
        uint256 env,
        bool verbose
    )
        internal
        returns (GyldHookAddresses memory hookAddresses)
    {
        // The per-chain enable, checked here so the generic path and the targeted entrypoint behave
        // identically. Empty table today, so this returns on every chain.
        if (!otherHooksConfiguration.gyldOracleEnabled[chainId]) {
            console2.log("SKIPPED Gyld Bond contracts: family not enabled on chainId", chainId);
            return hookAddresses;
        }
        console2.log("Deploying Gyld Bond contracts on chainId: ", chainId);

        address ledgerConfig = __computeContractAddress(SUPER_LEDGER_CONFIGURATION_KEY, "", env);
        // Fail loudly rather than ship an oracle pinned to a codeless ledger configuration.
        require(ledgerConfig.code.length > 0, "SUPER_LEDGER_CONFIGURATION_NOT_DEPLOYED: run DeployV2Core first");

        // ---- 1. The approved-instrument list, admin = DEPLOYER until the role transfer ----
        hookAddresses.gyldBondRegistry = __deployContract(
            GYLD_BOND_REGISTRY_KEY,
            chainId,
            __getSalt(GYLD_BOND_REGISTRY_KEY),
            abi.encodePacked(__getOtherHooksBytecode("GyldBondRegistry", env), abi.encode(DEPLOYER))
        );
        require(hookAddresses.gyldBondRegistry != address(0), "GyldBondRegistry not assigned");

        // ---- 2. The oracle, over that registry ----
        hookAddresses.gyldBondYieldSourceOracle = __deployContract(
            GYLD_BOND_YIELD_SOURCE_ORACLE_KEY,
            chainId,
            __getSalt(GYLD_BOND_YIELD_SOURCE_ORACLE_KEY),
            abi.encodePacked(
                __getOtherHooksBytecode("GyldBondYieldSourceOracle", env),
                abi.encode(ledgerConfig, hookAddresses.gyldBondRegistry)
            )
        );
        require(hookAddresses.gyldBondYieldSourceOracle != address(0), "GyldBondYieldSourceOracle not assigned");

        // ---- 3. The guard, over that oracle ----
        hookAddresses.gyldTradeGuardHook = __deployContract(
            GYLD_TRADE_GUARD_HOOK_KEY,
            chainId,
            __getSalt(GYLD_TRADE_GUARD_HOOK_KEY),
            abi.encodePacked(
                __getOtherHooksBytecode("GyldTradeGuardHook", env), abi.encode(hookAddresses.gyldBondYieldSourceOracle)
            )
        );
        require(hookAddresses.gyldTradeGuardHook != address(0), "GyldTradeGuardHook not assigned");

        // ---- 3b. The trade policy, over that registry and oracle (F1) ----
        // Both trade instances pin this in an immutable, so it must exist before them. The aggregator is
        // the SuperVault strategy-state source; zero disables the pause/PPS checks, which is why the deploy
        // refuses to ship that silently below.
        // Env-SELECTED, not shared. The config function takes no `env`, so reading one table for both
        // environments would pin the production aggregator into a staging policy, and the code check below
        // would pass because that address has code. Staging has no entry today, which is correct: there is
        // no staging SuperVault deployment on Katana to point at, so a staging Gyld run deploys the policy
        // with a zero aggregator and warns, rather than silently cross-wiring to prod.
        address aggregator = env == 0
            ? otherHooksConfiguration.superVaultAggregators[chainId]
            : otherHooksConfiguration.superVaultAggregatorsStaging[chainId];
        // A CONFIGURED but codeless aggregator is worse than none: the policy's registration probe calls
        // `getPPS`, and a call to a codeless address returns empty data which Solidity cannot decode and
        // cannot catch, so every trade would revert with NO named reason. Zero is a valid choice; a typo
        // is not.
        if (aggregator != address(0)) {
            require(aggregator.code.length > 0, "GYLD_AGGREGATOR_NOT_DEPLOYED");
        }
        hookAddresses.gyldTradePolicy = __deployContract(
            GYLD_TRADE_POLICY_KEY,
            chainId,
            __getSalt(GYLD_TRADE_POLICY_KEY),
            abi.encodePacked(
                __getOtherHooksBytecode("GyldTradePolicy", env),
                abi.encode(hookAddresses.gyldBondRegistry, hookAddresses.gyldBondYieldSourceOracle, aggregator)
            )
        );
        require(hookAddresses.gyldTradePolicy != address(0), "GyldTradePolicy not assigned");
        // F1: with a zero aggregator a PAUSED strategy can still trade. Permitted only when the chain has
        // no SuperVault aggregator at all, and announced loudly either way.
        if (aggregator == address(0) && verbose) {
            console2.log("  WARNING: Gyld policy has NO aggregator; strategy pause and PPS are UNCHECKED");
        } else if (verbose) {
            // The policy reads this from the registry and REFUSES to trade while it is zero, so it is a
            // required post-deploy step rather than a nicety.
            console2.log("  TODO post-deploy: registry.setMaxPpsAge(GYLD_MAX_PPS_AGE) =", GYLD_MAX_PPS_AGE);
        }

        // ---- 4. The two trade instances, one per direction ----
        address settlement = otherHooksConfiguration.gyldSettlements[chainId];
        if (settlement != address(0)) {
            // Matches `_deployBinanceHooks`' router check. Both trade instances pin this address in an
            // immutable, so a typo or a testnet address costs a redeploy at two new CREATE2 addresses plus
            // re-registration. The only published Gyld settlement addresses are on Bokuto testnet and two
            // sources disagree on them, so this is the field most likely to be pasted wrong.
            require(settlement.code.length > 0, "GYLD_SETTLEMENT_NOT_DEPLOYED");
        }
        if (settlement == address(0)) {
            if (verbose) {
                console2.log("Gyld registry:", hookAddresses.gyldBondRegistry);
                console2.log("Gyld oracle:  ", hookAddresses.gyldBondYieldSourceOracle);
                console2.log("Gyld guard:   ", hookAddresses.gyldTradeGuardHook);
                console2.log("SKIPPED Gyld trade hooks: no settlement address configured for chainId", chainId);
            }
            return hookAddresses;
        }

        uint256 cashCap = otherHooksConfiguration.gyldMaxCashInputAmounts[chainId];
        uint256 bondCap = otherHooksConfiguration.gyldMaxBondInputAmounts[chainId];
        // A zero cap reverts in the hook's constructor anyway; this names the configuration mistake.
        require(cashCap != 0, "GYLD_CASH_CAP_NOT_CONFIGURED");
        require(bondCap != 0, "GYLD_BOND_CAP_NOT_CONFIGURED");
        // The two caps are denominated in tokens whose decimals differ, so an equal pair is almost certainly
        // one value copied twice, which would make one of the two directions unusable or its cap vacuous.
        require(cashCap != bondCap, "GYLD_CAPS_IDENTICAL: each direction's cap is in ITS OWN input token");
        // The bond leg is denominated in a higher-decimal token than the cash leg, so its raw cap must be
        // the larger number. If it is not, the two config entries have been swapped: `!=` above passes,
        // both hooks deploy, and the cash leg ends up with a cap orders of magnitude above the cash token's
        // entire supply while the bond leg is capped below one whole bond.
        require(bondCap > cashCap, "GYLD_CAPS_LOOK_SWAPPED: the bond cap must exceed the cash cap");

        hookAddresses.approveAndTradeGyldBondCashInHook = __deployContract(
            APPROVE_AND_TRADE_GYLD_BOND_CASH_IN_HOOK_KEY,
            chainId,
            __getSalt(APPROVE_AND_TRADE_GYLD_BOND_CASH_IN_HOOK_KEY),
            // The key names the instance; the bytecode lookup names the contract. They differ because one
            // contract ships twice, once per direction, each with its own cap.
            abi.encodePacked(
                __getOtherHooksBytecode("ApproveAndTradeGyldBondHook", env),
                abi.encode(settlement, cashCap, hookAddresses.gyldTradePolicy, uint8(0))
            )
        );
        hookAddresses.approveAndTradeGyldBondBondInHook = __deployContract(
            APPROVE_AND_TRADE_GYLD_BOND_BOND_IN_HOOK_KEY,
            chainId,
            __getSalt(APPROVE_AND_TRADE_GYLD_BOND_BOND_IN_HOOK_KEY),
            abi.encodePacked(
                __getOtherHooksBytecode("ApproveAndTradeGyldBondHook", env),
                abi.encode(settlement, bondCap, hookAddresses.gyldTradePolicy, uint8(1))
            )
        );
        require(
            hookAddresses.approveAndTradeGyldBondCashInHook != address(0),
            "ApproveAndTradeGyldBondCashInHook not assigned"
        );
        require(
            hookAddresses.approveAndTradeGyldBondBondInHook != address(0),
            "ApproveAndTradeGyldBondBondInHook not assigned"
        );
        // Two instances of one contract must not collide, or the second direction silently reuses the
        // first's cap. Distinct keys give distinct salts, and this asserts the result rather than the intent.
        require(
            hookAddresses.approveAndTradeGyldBondCashInHook != hookAddresses.approveAndTradeGyldBondBondInHook,
            "GYLD_TRADE_HOOKS_COLLIDED: one address for both directions"
        );

        console2.log("All Gyld Bond contracts deployed and validated successfully.");

        return hookAddresses;
    }

    /// @notice Builds the deposit hook's constructor args for a chain's shipping configuration
    /// @dev The wiring the deploy path actually uses: USDC, its gateway, and a perp destinationDex
    ///      so deposits land straight in perp margin. Separate from the guard below so a test can
    ///      assert the wiring itself, not a copy of it — flipping this to SPOT would otherwise
    ///      silently move where user deposits land and reinstate the usdClassTransfer leg.
    function _hyperCoreDepositArgsForChain(uint64 chainId, uint32 dex) internal view returns (bytes memory) {
        return _hyperCoreDepositArgs(
            otherHooksConfiguration.hyperCoreUsdcs[chainId], otherHooksConfiguration.hyperCoreUsdcGateways[chainId], dex
        );
    }

    /// @notice Validates a (token, destinationDex) pairing and encodes the deposit hook's args
    /// @dev A destinationDex only credits the asset its dex is quoted in. Pairing a token with a dex
    ///      not quoted in it emits a CoreWriter action 13 HyperCore will not credit — and CoreWriter
    ///      cannot revert, so the EVM receipt is green and the funds are simply stranded.
    /// @dev Only dex 0 and spot are accepted. Dex 0's quote asset is known to be USDC, so that
    ///      pairing is enforced. Every other perp dex is rejected rather than guessed at: under
    ///      HIP-3 a builder-deployed dex picks its own collateral asset, so "not spot" does not imply
    ///      "quoted in USDC". Inferring it would both reject a legitimate non-USDC pairing on a dex
    ///      quoted in that token and accept USDC on a dex that is not — the exact stranding this
    ///      guard exists to prevent. Supporting a HIP-3 dex is a decision someone must come back and
    ///      make explicitly.
    /// @dev Passing both halves means a caller that uses this function cannot skip the check.
    ///      Nothing forces a future call site to use it — that is convention, not enforcement.
    /// @param token The ERC-20 the instance will deposit
    /// @param gateway That token's HyperCore deposit gateway
    /// @param dex HYPERCORE_DESTINATION_DEX_PERP (dex 0) or HYPERCORE_DESTINATION_DEX_SPOT
    function _hyperCoreDepositArgs(address token, address gateway, uint32 dex) internal pure returns (bytes memory) {
        require(
            dex == HYPERCORE_DESTINATION_DEX_PERP || dex == HYPERCORE_DESTINATION_DEX_SPOT,
            "HyperCore deposit: unsupported destinationDex"
        );
        if (dex == HYPERCORE_DESTINATION_DEX_PERP) {
            require(token == HYPERCORE_USDC_HYPEREVM, "HyperCore deposit: perp destinationDex requires the quote asset");
        }
        return abi.encode(token, gateway, dex);
    }
}
