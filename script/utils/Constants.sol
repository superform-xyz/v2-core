// SPDX-License-Identifier: Apache-2.0
pragma solidity >=0.8.30;

abstract contract Constants {
    address internal constant ENTRY_POINT = 0x0000000071727De22E5E9d8BAf0edAc6f37da032; // 0.7

    // chain names
    string internal constant ETHEREUM_KEY = "Ethereum";
    string internal constant BASE_KEY = "Base";
    string internal constant OPTIMISM_KEY = "Optimism";
    string internal constant ARBITRUM_KEY = "Arbitrum";
    string internal constant BNB_KEY = "BNB";
    string internal constant AVALANCHE_KEY = "Avalanche";
    string internal constant POLYGON_KEY = "Polygon";
    string internal constant UNICHAIN_KEY = "Unichain";
    string internal constant LINEA_KEY = "Linea";
    string internal constant BERACHAIN_KEY = "Berachain";
    string internal constant SONIC_KEY = "Sonic";
    string internal constant GNOSIS_KEY = "Gnosis";
    string internal constant WORLDCHAIN_KEY = "Worldchain";
    string internal constant HYPEREVM_KEY = "HyperEVM";
    string internal constant FLARE_KEY = "Flare";
    string internal constant STABLE_KEY = "Stable";
    string internal constant ROBINHOOD_KEY = "RH";
    string internal constant ARC_KEY = "Arc";
    string internal constant KATANA_KEY = "Katana";
    string internal constant SEPOLIA_KEY = "Sepolia";
    string internal constant PLATABERGET_KEY = "Plataberget";
    string internal constant ARB_SEPOLIA_KEY = "Arbitrum_Sepolia";
    string internal constant BASE_SEPOLIA_KEY = "Base_Sepolia";
    string internal constant OP_SEPOLIA_KEY = "OP_Sepolia";

    // keys
    string internal constant SUPER_GOVERNOR_KEY = "SuperGovernor";
    string internal constant SUPER_EXECUTOR_KEY = "SuperExecutor";
    string internal constant SUPER_DESTINATION_EXECUTOR_KEY = "SuperDestinationExecutor";
    string internal constant ACROSS_V3_ADAPTER_V2_KEY = "AcrossV3AdapterV2";
    string internal constant RELAY_ADAPTER_KEY = "RelayAdapter";
    string internal constant CCTP_ADAPTER_KEY = "CCTPAdapter";
    string internal constant CIRCLE_GATEWAY_ADAPTER_KEY = "CircleGatewayAdapter";
    string internal constant RELAY_ADAPTER_V2_KEY = "RelayAdapterV2";
    string internal constant DEBRIDGE_ADAPTER_KEY = "DebridgeAdapter";
    string internal constant STARGATE_ADAPTER_KEY = "StargateAdapter";
    string internal constant STARGATE_ADAPTER_V2_KEY = "StargateAdapterV2";
    string internal constant SUPER_LEDGER_KEY = "SuperLedger";
    string internal constant ERC1155_LEDGER_KEY = "ERC1155Ledger";
    string internal constant FLAT_FEE_LEDGER_KEY = "FlatFeeLedger";
    string internal constant SUPER_LEDGER_CONFIGURATION_KEY = "SuperLedgerConfiguration";
    string internal constant SUPER_POSITION_KEY = "SuperPosition";
    string internal constant DEBRIDGE_RECEIVE_FUNDS_AND_EXECUTE_GATEWAY_KEY = "DeBridgeReceiveFundsAndExecuteGateway";
    string internal constant SUPER_NATIVE_PAYMASTER_KEY = "SuperNativePaymaster";
    string internal constant SUPER_SPONSORSHIP_PAYMASTER_KEY = "SuperSponsorshipPaymaster";
    string internal constant SUPER_SENDER_CREATOR_KEY = "SuperSenderCreator";

    string internal constant SUPER_BUNDLER_ID = "SUPER_BUNDLER_ID";
    string internal constant TREASURY_ID = "TREASURY_ID";
    string internal constant DEBRIDGE_RECEIVE_FUNDS_AND_EXECUTE_GATEWAY_ID =
        "DEBRIDGE_RECEIVE_FUNDS_AND_EXECUTE_GATEWAY_ID";
    // mainnets
    uint64 internal constant MAINNET_CHAIN_ID = 1;
    uint64 internal constant BASE_CHAIN_ID = 8453;
    uint64 internal constant OPTIMISM_CHAIN_ID = 10;
    uint64 internal constant ARBITRUM_CHAIN_ID = 42_161;
    uint64 internal constant BNB_CHAIN_ID = 56;
    uint64 internal constant POLYGON_CHAIN_ID = 137;
    uint64 internal constant AVALANCHE_CHAIN_ID = 43_114;
    uint64 internal constant UNICHAIN_CHAIN_ID = 130;
    uint64 internal constant LINEA_CHAIN_ID = 59_144;
    uint64 internal constant BERACHAIN_CHAIN_ID = 80_094;
    uint64 internal constant SONIC_CHAIN_ID = 146;
    uint64 internal constant GNOSIS_CHAIN_ID = 100;
    uint64 internal constant WORLDCHAIN_CHAIN_ID = 480;
    uint64 internal constant HYPEREVM_CHAIN_ID = 999;
    uint64 internal constant FLARE_CHAIN_ID = 14;
    uint64 internal constant STABLE_CHAIN_ID = 988;
    uint64 internal constant ROBINHOOD_CHAIN_ID = 4663; // Robinhood Chain (Arbitrum Orbit L2)
    uint64 internal constant ARC_CHAIN_ID = 5042; // Circle Arc L1 (USDC-native gas); testnet is 5_042_002
    uint64 internal constant KATANA_CHAIN_ID = 747_474; // Katana (Polygon CDK L2, ETH gas, 2**24 per-tx gas cap)
    // testnets
    uint64 internal constant SEPOLIA_CHAIN_ID = 11_155_111;
    uint64 internal constant PLATABERGET_CHAIN_ID = 7_091_047_534; // Glamsterdam devnet-class testnet
    uint64 internal constant ARB_SEPOLIA_CHAIN_ID = 421_613;
    uint64 internal constant BASE_SEPOLIA_CHAIN_ID = 84_532;
    uint64 internal constant OP_SEPOLIA_CHAIN_ID = 11_155_420;

    // Across Spoke Pool addresses per chain
    address internal constant ACROSS_SPOKE_POOL_MAINNET = 0x5c7BCd6E7De5423a257D81B442095A1a6ced35C5;
    address internal constant ACROSS_SPOKE_POOL_BASE = 0x09aea4b2242abC8bb4BB78D537A67a245A7bEC64;
    address internal constant ACROSS_SPOKE_POOL_OPTIMISM = 0x6f26Bf09B1C792e3228e5467807a900A503c0281;
    address internal constant ACROSS_SPOKE_POOL_ARBITRUM = 0xe35e9842fceaCA96570B734083f4a58e8F7C5f2A;
    address internal constant ACROSS_SPOKE_POOL_ROBINHOOD = 0xD29C85F15DF544bA632C9E25829fd29d767d7978;
    address internal constant ACROSS_SPOKE_POOL_BNB = 0x4e8E101924eDE233C13e2D8622DC8aED2872d505;
    address internal constant ACROSS_SPOKE_POOL_POLYGON = 0x9295ee1d8C5b022Be115A2AD3c30C72E34e7F096;
    address internal constant ACROSS_SPOKE_POOL_UNICHAIN = 0x09aea4b2242abC8bb4BB78D537A67a245A7bEC64;
    address internal constant ACROSS_SPOKE_POOL_LINEA = 0x7E63A5f1a8F0B4d0934B2f2327DAED3F6bb2ee75;
    address internal constant ACROSS_SPOKE_POOL_ARC = 0x9b4A302A548c7e313c2b74C461db7b84d3074A84;
    address internal constant ACROSS_SPOKE_POOL_AVALANCHE = 0xFE9D541c92E4e90437C7152A00244886dE37a658;
    address internal constant ACROSS_SPOKE_POOL_WORLDCHAIN = 0x09aea4b2242abC8bb4BB78D537A67a245A7bEC64;
    address internal constant ACROSS_SPOKE_POOL_HYPEREVM = 0x35E63eA3eb0fb7A3bc543C71FB66412e1F6B0E04;

    // Note: Berachain Across spoke pool not found - may not be deployed yet
    // Note: Gnosis Across spoke pool not found - may not be deployed yet

    // Relay Protocol depository addresses per chain
    // Canonical CREATE2 address on most EVM chains — NOT universal: verify each new chain against
    // github.com/relayprotocol/relay-depository deployments/addresses.prod.json before enabling
    // (e.g. Cronos/Metis/Mantle/Linea/Taiko/zkEVM use 0x59916dA825d2d2EC1bF878d71c88826F6633EcCA)
    address internal constant RELAY_DEPOSITORY_CANONICAL = 0x4cD00E387622C35bDDB9b4c962C136462338BC31;
    // Non-canonical deployment shared by Cronos/Metis/Mantle/Linea/Taiko/zkEVM
    address internal constant RELAY_DEPOSITORY_LINEA = 0x59916DA825D2D2eC1BF878D71c88826F6633ecca;

    // DeBridge Gate addresses per chain
    address internal constant DEBRIDGE_DLN_SRC = 0xeF4fB24aD0916217251F553c0596F8Edc630EB66;
    address internal constant DEBRIDGE_DLN_DST = 0xE7351Fd770A37282b91D153Ee690B63579D6dd7f;

    // LayerZero V2 EndpointV2 addresses
    // Standard address used on most chains (Ethereum, Base, BNB, Arbitrum, Optimism, Polygon, Linea, Avalanche,
    // Gnosis, Flare)
    address internal constant LZ_ENDPOINT_V2 = 0x1a44076050125825900e736c501f859c50fE728c;
    // Newer deployments (Unichain, Berachain, Sonic, Worldchain, Stable)
    address internal constant LZ_ENDPOINT_V2_ALT = 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;
    // HyperEVM-specific deployment
    address internal constant LZ_ENDPOINT_V2_HYPEREVM = 0x3A73033C0b1407574C76BdBAc67f126f6b4a9AA9;

    // 1inch Aggregation Router addresses per chain
    // https://portal.1inch.dev/documentation/contracts/aggregation-protocol/aggregation-introduction
    address internal constant AGGREGATION_ROUTER = 0x111111125421cA6dc452d289314280a0f8842A65;

    // Aerodrome Universal Router on Base, pinned to the audited runtime used by the live application
    address internal constant AERODROME_UNIVERSAL_ROUTER_BASE = 0xcAF22ce31298CF2BF1D152862F80216478ad7c67;
    bytes32 internal constant AERODROME_UNIVERSAL_ROUTER_BASE_RUNTIME_HASH =
        0xa11d1a13950f5b70dd0d7822e4e3b575778d8614e897c7810d7e6e9f310c017d;
    address internal constant AERODROME_UNIVERSAL_ROUTER_BASE_WETH = 0x4200000000000000000000000000000000000006;
    address internal constant AERODROME_UNIVERSAL_ROUTER_BASE_PERMIT2 = 0x494bbD8A3302AcA833D307D11838f18DbAdA9C25;

    // Odos Router addresses per chain
    address internal constant ODOS_ROUTER_MAINNET = 0xCf5540fFFCdC3d510B18bFcA6d2b9987b0772559;
    address internal constant ODOS_ROUTER_BASE = 0x19cEeAd7105607Cd444F5ad10dd51356436095a1;
    address internal constant ODOS_ROUTER_OPTIMISM = 0xCa423977156BB05b13A2BA3b76Bc5419E2fE9680;
    address internal constant ODOS_ROUTER_ARBITRUM = 0xa669e7A0d4b3e4Fa48af2dE86BD4CD7126Be4e13;
    address internal constant ODOS_ROUTER_BNB = 0x89b8AA89FDd0507a99d334CBe3C808fAFC7d850E;
    address internal constant ODOS_ROUTER_POLYGON = 0x4E3288c9ca110bCC82bf38F09A7b425c095d92Bf;
    address internal constant ODOS_ROUTER_AVALANCHE = 0x88de50B233052e4Fb783d4F6db78Cc34fEa3e9FC;
    address internal constant ODOS_ROUTER_UNICHAIN = 0x6409722F3a1C4486A3b1FE566cBDd5e9D946A1f3;
    address internal constant ODOS_ROUTER_SONIC = 0xaC041Df48dF9791B0654f1Dbbf2CC8450C5f2e9D;
    address internal constant ODOS_ROUTER_LINEA = 0x2d8879046f1559E53eb052E949e9544bCB72f414;

    // KyberSwap Router and ScaleHelper addresses (same address across all chains)
    // https://docs.kyberswap.com/kyberswap-solutions/kyberswap-aggregator/contracts
    address internal constant KYBER_ROUTER = 0x6131B5fae19EA4f9D964eAc0408E4408b66337b5;
    address internal constant KYBER_SCALE_HELPER = 0x2f577A41BeC1BE1152AeEA12e73b7391d15f655D;

    // OpenOcean V4 routing on Flare
    address internal constant OPENOCEAN_ROUTER = 0x6352a56caadC4F1E25CD6c75970Fa768A3304e64;
    address internal constant OPENOCEAN_REFERRER_FLARE = 0x0E24b0F342F034446Ec814281AD1a7653cBd85e9;

    // PancakeSwap aggregator router (the on-chain, synchronous surface behind "PancakeSwap X").
    // Same canonical router on Ethereum/Base/Arc; Robinhood (4663) uses a distinct router.
    address internal constant PANCAKESWAP_ROUTER = 0x2f68417A18dA681589F4eA64B9Cc9839209acfF7;
    address internal constant PANCAKESWAP_ROUTER_RH = 0x6AF306Cd8Be7CEfd38edf4cB7D6FE83A6E29661B;
    // PancakeSwap's Arc calldata uses this native-token placeholder instead of 0xEeee… / address(0).
    address internal constant PANCAKESWAP_NATIVE_ARC = 0x3600000000000000000000000000000000000000;

    // SushiSwap v7: RedSnwapper is the approval spender + execution target (source verified on Katanascan; same
    // address on Katana and most chains, Arc differs and is left unconfigured). The nested RouteProcessor executor
    // is pinned PER CHAIN: the Katana one is byte-identical to Base's and exposes
    // processRoute(address,uint256,address,uint256,address,bytes,bool,uint32); Ethereum's executor has a different
    // ABI and is NOT compatible with the hooks (see src/vendor/sushiswap/IRouteProcessor7.sol).
    address internal constant SUSHISWAP_RED_SNWAPPER = 0xAC4c6e212A361c968F1725b4d055b47E63F80b75;
    address internal constant SUSHISWAP_ROUTE_PROCESSOR_KATANA = 0xC10eE9031F2a0B84766A86B55a8D90F357910fb4;

    // Everlong Router (router.foreverlong.io) on Katana = VERIFIED canonical Uniswap SwapRouter02 (solc 0.7.6):
    // approval spender + call target. WETH9 is the router's immutable (vbETH on Katana). Both are per-chain
    // constructor args; the hooks accept only the exact-input V3 + sweep/unwrap + refundETH subset (see
    // src/vendor/everlong/ISwapRouter02.sol). Live calldata charges a 4 bps output fee although the docs say
    // "zero fees"; the deadline is fixed at quote + 600 s.
    address internal constant EVERLONG_ROUTER_KATANA = 0x42eF97FaE7AD46d98bAf99A0e505b43B7e1C00e9;
    address internal constant EVERLONG_WETH9_KATANA = 0xEE7D8BCFb72bC1880D0Cf19822eB0A2e6577aB62;

    // Chainlink CCIP Router 1.2.0 per chain: approval spender + ccipSend target of ApproveAndCCIPSendTokenHook.
    // Verified on-chain 2026-12-14 (`typeAndVersion()` == "Router 1.2.0"; chain selectors via `isChainSupported`).
    address internal constant CCIP_ROUTER_MAINNET = 0x80226fc0Ee2b096224EeAc085Bb9a8cba1146f7D;
    address internal constant CCIP_ROUTER_BASE = 0x881e3A65B4d4a04dD529061dd0071cf975F58bCD;
    address internal constant CCIP_ROUTER_ARBITRUM = 0x141fa059441E0ca23ce184B6A78bafD2A517DdE8;
    address internal constant CCIP_ROUTER_AVALANCHE = 0xF4c7E640EdA248ef95972845a62bdC74237805dB;
    address internal constant CCIP_ROUTER_GNOSIS = 0x4aAD6071085df840abD9Baf1697d5D5992bDadce;

    // Pendle Router addresses per chain
    address internal constant PENDLE_ROUTER_MAINNET = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address internal constant PENDLE_ROUTER_BASE = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address internal constant PENDLE_ROUTER_OPTIMISM = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address internal constant PENDLE_ROUTER_ARBITRUM = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address internal constant PENDLE_ROUTER_BNB = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address internal constant PENDLE_ROUTER_BERACHAIN = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address internal constant PENDLE_ROUTER_SONIC = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address internal constant PENDLE_ROUTER_HYPEREVM = 0x888888888889758F76e7103c6CbF23ABbF58F946;

    // Spectra Router addresses per chain
    address internal constant SPECTRA_ROUTER_MAINNET = 0xC03309DE321A4D3df734F5609B80cC731ae28e6D;
    address internal constant SPECTRA_ROUTER_BASE = 0xC03309DE321A4D3df734F5609B80cC731ae28e6D;
    address internal constant SPECTRA_ROUTER_ARBITRUM = 0x38b9B4884a5581E96eD3882AA2f7449BC321786C;
    address internal constant SPECTRA_ROUTER_OPTIMISM = 0x8A92294ffCFe469a3DF4A85c76a0B0d2B3292119;
    address internal constant SPECTRA_ROUTER_BNB = 0x8A92294ffCFe469a3DF4A85c76a0B0d2B3292119;
    address internal constant SPECTRA_ROUTER_SONIC = 0x3322664deE30345024F62066145427A8e4e67703;
    address internal constant SPECTRA_ROUTER_AVALANCHE = 0x8A92294ffCFe469a3DF4A85c76a0B0d2B3292119;
    address internal constant SPECTRA_ROUTER_HYPEREVM = 0xb827E91C5cd4d6aCa2FC0cD93A07dB61896Af40B;

    // Merkl Distributor addresses per chain
    address internal constant MERKL_DISTRIBUTOR = 0x3Ef3D8bA38EBe18DB133cEc108f4D14CE00Dd9Ae;
    // Native tokens representation
    // https://github.com/d-xo/weird-erc20?tab=readme-ov-file#erc-20-representation-of-native-currency
    address internal constant NATIVE_TOKEN_DEFAULT = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;

    // Permit2 addresses per chain (Universal standard address)
    address internal constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;

    // Circle Gateway addresses (Universal across all chains)
    address internal constant GATEWAY_WALLET = 0x77777777Dcc4d5A8B6E418Fd04D8997ef11000eE;
    address internal constant GATEWAY_MINTER = 0x2222222d7164433c4C09B0b0D809a9b52C04C205;

    // Odos V3 Router (same CREATE2 address on all EVM chains)
    address internal constant ODOS_ROUTER_V3 = 0x0D05a7D3448512B78fa8A9e46c4872C88C4a0D05;

    // SparkDex V2 Router (Uniswap V2 fork on Flare)
    address internal constant SPARKDEX_V2_ROUTER_FLARE = 0x4a1E5A90e9943467FAd1acea1E7F0e5e88472a1e;

    // SparkDEX V4 / Algebra Integral Router on Flare
    address internal constant ALGEBRA_INTEGRAL_SWAP_ROUTER_FLARE = 0x69D57B9D705eaD73a5d2f2476C30c55bD755cc2F;

    // Hook Keys
    string internal constant ACROSS_SEND_FUNDS_AND_EXECUTE_ON_DST_HOOK_V2_KEY = "AcrossSendFundsAndExecuteOnDstHookV2";
    string internal constant APPROVE_AND_ACROSS_SEND_FUNDS_AND_EXECUTE_ON_DST_HOOK_V2_KEY =
        "ApproveAndAcrossSendFundsAndExecuteOnDstHookV2";
    string internal constant RELAY_SEND_FUNDS_AND_EXECUTE_ON_DST_HOOK_KEY = "RelaySendFundsAndExecuteOnDstHook";
    string internal constant APPROVE_AND_RELAY_SEND_FUNDS_AND_EXECUTE_ON_DST_HOOK_KEY =
        "ApproveAndRelaySendFundsAndExecuteOnDstHook";
    string internal constant FLUID_CLAIM_REWARD_HOOK_KEY = "FluidClaimRewardHook";
    string internal constant GEARBOX_CLAIM_REWARD_HOOK_KEY = "GearboxClaimRewardHook";
    string internal constant YEARN_CLAIM_ALL_REWARDS_HOOK_KEY = "YearnClaimAllRewardsHook";
    string internal constant YEARN_CLAIM_ONE_REWARD_HOOK_KEY = "YearnClaimOneRewardHook";
    string internal constant APPROVE_ERC20_HOOK_KEY = "ApproveERC20Hook";
    string internal constant TRANSFER_ERC20_HOOK_KEY = "TransferERC20Hook";
    string internal constant TRANSFER_HOOK_KEY = "TransferHook";
    string internal constant BATCH_TRANSFER_HOOK_KEY = "BatchTransferHook";
    string internal constant BATCH_TRANSFER_FROM_HOOK_KEY = "BatchTransferFromHook";
    string internal constant NATIVE_TRANSFER_HOOK_KEY = "NativeTransferHook";
    string internal constant OFFRAMP_TOKENS_HOOK_KEY = "OfframpTokensHook";
    string internal constant MINT_SUPERPOSITIONS_HOOK_KEY = "MintSuperPositionsHook";
    string internal constant DEPOSIT_4626_VAULT_HOOK_KEY = "Deposit4626VaultHook";
    string internal constant REDEEM_4626_VAULT_HOOK_KEY = "Redeem4626VaultHook";
    string internal constant DEPOSIT_5115_VAULT_HOOK_KEY = "Deposit5115VaultHook";
    string internal constant REDEEM_5115_VAULT_HOOK_KEY = "Redeem5115VaultHook";
    string internal constant REQUEST_DEPOSIT_7540_VAULT_HOOK_KEY = "RequestDeposit7540VaultHook";
    string internal constant REDEEM_7540_VAULT_HOOK_KEY = "Redeem7540VaultHook";
    string internal constant REQUEST_REDEEM_7540_VAULT_HOOK_KEY = "RequestRedeem7540VaultHook";
    string internal constant SET_OPERATOR_7540_HOOK_KEY = "SetOperator7540Hook";
    string internal constant SET_SLIPPAGE_HOOK_KEY = "SetSlippageHook";
    string internal constant GEARBOX_STAKE_HOOK_KEY = "GearboxStakeHook";
    string internal constant GEARBOX_UNSTAKE_HOOK_KEY = "GearboxUnstakeHook";
    string internal constant FLUID_STAKE_HOOK_KEY = "FluidStakeHook";
    string internal constant FLUID_UNSTAKE_HOOK_KEY = "FluidUnstakeHook";
    string internal constant SWAP_1INCH_HOOK_KEY = "Swap1InchHook";
    string internal constant SWAP_ODOSV2_HOOK_KEY = "SwapOdosV2Hook";
    string internal constant SWAP_ODOSV3_HOOK_KEY = "SwapOdosV3Hook";
    string internal constant APPROVE_AND_SWAP_ODOSV3_HOOK_KEY = "ApproveAndSwapOdosV3Hook";
    string internal constant SWAP_UNISWAPV4_HOOK_KEY = "SwapUniswapV4Hook";
    string internal constant SWAP_UNISWAPV3_HOOK_KEY = "SwapUniswapV3Hook";
    string internal constant APPROVE_AND_SWAP_UNISWAPV3_HOOK_KEY = "ApproveAndSwapUniswapV3Hook";
    string internal constant SWAP_UNISWAPV3_ROUTER02_HOOK_KEY = "SwapUniswapV3Router02Hook";
    string internal constant APPROVE_AND_SWAP_UNISWAPV3_ROUTER02_HOOK_KEY = "ApproveAndSwapUniswapV3Router02Hook";
    string internal constant SWAP_ALGEBRA_INTEGRAL_HOOK_KEY = "SwapAlgebraIntegralHook";
    string internal constant APPROVE_AND_SWAP_ALGEBRA_INTEGRAL_HOOK_KEY = "ApproveAndSwapAlgebraIntegralHook";
    string internal constant SWAP_SPARK_PSM_EXACT_IN_HOOK_KEY = "SwapSparkPSMExactInHook";
    string internal constant APPROVE_AND_SWAP_SPARK_PSM_EXACT_IN_HOOK_KEY = "ApproveAndSwapSparkPSMExactInHook";
    string internal constant SWAP_SPARK_PSM_EXACT_OUT_HOOK_KEY = "SwapSparkPSMExactOutHook";
    string internal constant APPROVE_AND_SWAP_SPARK_PSM_EXACT_OUT_HOOK_KEY = "ApproveAndSwapSparkPSMExactOutHook";
    string internal constant PENDLE_ROUTER_SWAP_HOOK_KEY = "PendleRouterSwapHook";
    string internal constant PENDLE_ROUTER_REDEEM_HOOK_KEY = "PendleRouterRedeemHook";
    string internal constant PENDLE_UNIFIED_HOOK_KEY = "PendleUnifiedHook";
    string internal constant PENDLE_PT_HOOK_KEY = "PendlePTHook";
    string internal constant RECORD_PURCHASE_PENDLE_PT_AMORTIZED_ORACLE_HOOK_KEY =
        "RecordPurchasePendlePTAmortizedOracleHook";
    string internal constant RECORD_REDEMPTION_PENDLE_PT_AMORTIZED_ORACLE_HOOK_KEY =
        "RecordRedemptionPendlePTAmortizedOracleHook";
    string internal constant RECORD_PURCHASE_PENDLE_PT_AMORTIZED_ORACLE_HOOK_V2_KEY =
        "RecordPurchasePendlePTAmortizedOracleHookV2";
    string internal constant RECORD_REDEMPTION_PENDLE_PT_AMORTIZED_ORACLE_HOOK_V2_KEY =
        "RecordRedemptionPendlePTAmortizedOracleHookV2";
    string internal constant RECORD_PURCHASE_PENDLE_PT_HOOK_KEY = "RecordPurchasePendlePTHook";
    string internal constant RECORD_REDEMPTION_PENDLE_PT_HOOK_KEY = "RecordRedemptionPendlePTHook";
    string internal constant APPROVE_AND_DEPOSIT_4626_VAULT_HOOK_KEY = "ApproveAndDeposit4626VaultHook";
    string internal constant APPROVE_AND_SWAP_ODOSV2_HOOK_KEY = "ApproveAndSwapOdosV2Hook";
    string internal constant SWAP_KYBERSWAP_HOOK_KEY = "SwapKyberSwapHook";
    string internal constant APPROVE_AND_SWAP_KYBERSWAP_HOOK_KEY = "ApproveAndSwapKyberSwapHook";
    string internal constant SWAP_OPENOCEAN_HOOK_KEY = "SwapOpenOceanHook";
    string internal constant APPROVE_AND_SWAP_OPENOCEAN_HOOK_KEY = "ApproveAndSwapOpenOceanHook";
    string internal constant SWAP_PANCAKESWAP_HOOK_KEY = "SwapPancakeSwapHook";
    string internal constant APPROVE_AND_SWAP_PANCAKESWAP_HOOK_KEY = "ApproveAndSwapPancakeSwapHook";
    string internal constant SWAP_SUSHISWAP_HOOK_KEY = "SwapSushiSwapHook";
    string internal constant APPROVE_AND_SWAP_SUSHISWAP_HOOK_KEY = "ApproveAndSwapSushiSwapHook";
    string internal constant SWAP_EVERLONG_HOOK_KEY = "SwapEverlongHook";
    string internal constant APPROVE_AND_SWAP_EVERLONG_HOOK_KEY = "ApproveAndSwapEverlongHook";
    string internal constant SWAP_AERODROME_UNIVERSAL_ROUTER_HOOK_KEY = "SwapAerodromeUniversalRouterHook";
    string internal constant APPROVE_AND_SWAP_AERODROME_UNIVERSAL_ROUTER_HOOK_KEY =
        "ApproveAndSwapAerodromeUniversalRouterHook";
    string internal constant SWAP_UNISWAPV2_HOOK_KEY = "SwapUniswapV2Hook";
    string internal constant APPROVE_AND_SWAP_UNISWAPV2_HOOK_KEY = "ApproveAndSwapUniswapV2Hook";
    string internal constant APPROVE_AND_FLUID_STAKE_HOOK_KEY = "ApproveAndFluidStakeHook";
    string internal constant APPROVE_AND_REQUEST_DEPOSIT_7540_VAULT_HOOK_KEY = "ApproveAndRequestDeposit7540VaultHook";
    string internal constant APPROVE_AND_DEPOSIT_5115_VAULT_HOOK_KEY = "ApproveAndDeposit5115VaultHook";
    string internal constant GEARBOX_APPROVE_AND_STAKE_HOOK_KEY = "GearboxApproveAndStakeHook";
    string internal constant DEPOSIT_7540_VAULT_HOOK_KEY = "Deposit7540VaultHook";
    string internal constant WITHDRAW_7540_VAULT_HOOK_KEY = "Withdraw7540VaultHook";
    string internal constant DEBRIDGE_SEND_ORDER_AND_EXECUTE_ON_DST_HOOK_KEY = "DeBridgeSendOrderAndExecuteOnDstHook";
    string public constant DEBRIDGE_CANCEL_ORDER_HOOK_KEY = "DeBridgeCancelOrderHook";
    string internal constant ETHENA_COOLDOWN_SHARES_HOOK_KEY = "EthenaCooldownSharesHook";
    string internal constant ETHENA_UNSTAKE_HOOK_KEY = "EthenaUnstakeHook";

    string internal constant MORPHO_BORROW_HOOK_KEY = "MorphoBorrowHook";
    string internal constant MORPHO_REPAY_HOOK_KEY = "MorphoRepayHook";
    string internal constant MORPHO_REPAY_AND_WITHDRAW_HOOK_KEY = "MorphoRepayAndWithdrawHook";
    string internal constant MORPHO_BORROW_ONLY_HOOK_KEY = "MorphoBorrowHook";
    string internal constant MORPHO_SUPPLY_AND_BORROW_HOOK_KEY = "MorphoSupplyAndBorrowHook";
    string internal constant MORPHO_SUPPLY_HOOK_KEY = "MorphoSupplyHook";
    string internal constant MORPHO_WITHDRAW_HOOK_KEY = "MorphoWithdrawHook";
    string internal constant MORPHO_LEND_HOOK_KEY = "MorphoLendHook";
    string internal constant META_MORPHO_REALLOCATE_HOOK_KEY = "MetaMorphoReallocateHook";
    string internal constant FORCE_DEALLOCATE_MORPHO_HOOK_KEY = "ForceDeallocateMorphoHook";
    /// @notice SUP-21799. The vault-level sibling; both are deployed and registered simultaneously.
    string internal constant FORCE_DEALLOCATE_MORPHO_VAULT_HOOK_KEY = "ForceDeallocateMorphoVaultHook";
    /// @notice The deallocate-and-withdraw variant. A THIRD hook, not a replacement: the two deallocate
    ///         hooks stop at the vault's idle balance, this one completes the exit in the same call.
    string internal constant FORCE_REDEEM_MORPHO_VAULT_HOOK_KEY = "ForceRedeemMorphoVaultHook";
    // SUP-21849 REMOVED `FORCE_DEALLOCATE_MAX_PENALTY_WAD`. The force hooks no longer take a deploy-time
    // penalty ceiling: the 25 bps immutable failed honest SuperStocks exits the day cbAssets moved its adapter
    // to 30 bps, and any fixed number repeats that. The two deallocate-only hooks carry a leaf-committed
    // `maxPenaltyWad` in their hook data instead; `ForceRedeemMorphoVaultHook` needs none because its measured
    // outAmount is what the caller's `expectedAssetsOrSharesOut` floors.

    // Aave V4 Hook Keys
    string internal constant AAVE_V4_SUPPLY_HOOK_KEY = "AaveV4SupplyHook";
    string internal constant AAVE_V4_WITHDRAW_HOOK_KEY = "AaveV4WithdrawHook";
    string internal constant AAVE_V4_BORROW_HOOK_KEY = "AaveV4BorrowHook";
    string internal constant AAVE_V4_REPAY_HOOK_KEY = "AaveV4RepayHook";
    string internal constant AAVE_V4_SUPPLY_AND_BORROW_HOOK_KEY = "AaveV4SupplyAndBorrowHook";
    string internal constant AAVE_V4_REPAY_AND_WITHDRAW_HOOK_KEY = "AaveV4RepayAndWithdrawHook";
    // Aave V4 idle MONEY_MARKET lend / redeem hooks (SUP-21142) — vault-main accounted, reserve-keyed
    string internal constant AAVE_V4_LEND_HOOK_KEY = "AaveV4LendHook";
    string internal constant AAVE_V4_REDEEM_HOOK_KEY = "AaveV4RedeemHook";

    string internal constant AAVE_V3_SUPPLY_HOOK_KEY = "AaveV3SupplyHook";
    string internal constant AAVE_V3_WITHDRAW_HOOK_KEY = "AaveV3WithdrawHook";
    string internal constant AAVE_V3_BORROW_HOOK_KEY = "AaveV3BorrowHook";
    string internal constant AAVE_V3_REPAY_HOOK_KEY = "AaveV3RepayHook";
    string internal constant AAVE_V3_SUPPLY_AND_BORROW_HOOK_KEY = "AaveV3SupplyAndBorrowHook";
    string internal constant AAVE_V3_REPAY_AND_WITHDRAW_HOOK_KEY = "AaveV3RepayAndWithdrawHook";
    string internal constant AAVE_V3_REPAY_WITH_ATOKENS_HOOK_KEY = "AaveV3RepayWithATokensHook";

    // V2 (versioned) loan hook keys — standardized position hooks (SUP-20796)
    string internal constant MORPHO_SUPPLY_AND_BORROW_HOOK_V2_KEY = "MorphoSupplyAndBorrowHookV2";
    string internal constant MORPHO_REPAY_HOOK_V2_KEY = "MorphoRepayHookV2";
    string internal constant MORPHO_REPAY_AND_WITHDRAW_HOOK_V2_KEY = "MorphoRepayAndWithdrawHookV2";
    string internal constant MORPHO_SUPPLY_HOOK_V2_KEY = "MorphoSupplyHookV2";
    string internal constant MORPHO_BORROW_HOOK_V2_KEY = "MorphoBorrowHookV2";
    string internal constant MORPHO_WITHDRAW_COLLATERAL_HOOK_V2_KEY = "MorphoWithdrawCollateralHookV2";
    string internal constant MORPHO_HEALTH_CHECK_HOOK_KEY = "MorphoHealthCheckHook";
    string internal constant AAVE_V3_SUPPLY_AND_BORROW_HOOK_V2_KEY = "AaveV3SupplyAndBorrowHookV2";
    string internal constant AAVE_V3_REPAY_HOOK_V2_KEY = "AaveV3RepayHookV2";
    string internal constant AAVE_V3_REPAY_AND_WITHDRAW_HOOK_V2_KEY = "AaveV3RepayAndWithdrawHookV2";
    string internal constant AAVE_V4_SUPPLY_AND_BORROW_HOOK_V2_KEY = "AaveV4SupplyAndBorrowHookV2";
    string internal constant AAVE_V4_REPAY_HOOK_V2_KEY = "AaveV4RepayHookV2";
    string internal constant AAVE_V4_REPAY_AND_WITHDRAW_HOOK_V2_KEY = "AaveV4RepayAndWithdrawHookV2";
    // Aave V4 standalone V2 loan hooks — PLEDGE / BORROW / RELEASE (SUP-21141)
    string internal constant AAVE_V4_SUPPLY_HOOK_V2_KEY = "AaveV4SupplyHookV2";
    string internal constant AAVE_V4_BORROW_HOOK_V2_KEY = "AaveV4BorrowHookV2";
    string internal constant AAVE_V4_WITHDRAW_HOOK_V2_KEY = "AaveV4WithdrawHookV2";
    string internal constant AAVE_V4_HEALTH_CHECK_HOOK_KEY = "AaveV4HealthCheckHook";

    // Euler EVK loan hook keys (SUP-20797) — protocol-labelled, no V2 suffix
    string internal constant EULER_DEPOSIT_COLLATERAL_AND_BORROW_HOOK_KEY = "EulerDepositCollateralAndBorrowHook";
    string internal constant EULER_REPAY_HOOK_KEY = "EulerRepayHook";
    string internal constant EULER_REPAY_AND_WITHDRAW_HOOK_KEY = "EulerRepayAndWithdrawHook";

    string internal constant CANCEL_DEPOSIT_REQUEST_7540_HOOK_KEY = "CancelDepositRequest7540Hook";
    string internal constant CANCEL_REDEEM_REQUEST_7540_HOOK_KEY = "CancelRedeemRequest7540Hook";
    string internal constant CLAIM_CANCEL_DEPOSIT_REQUEST_7540_HOOK_KEY = "ClaimCancelDepositRequest7540Hook";
    string internal constant CLAIM_CANCEL_REDEEM_REQUEST_7540_HOOK_KEY = "ClaimCancelRedeemRequest7540Hook";

    // ERC-7540 WithId Hook Keys (non-zero requestId support)
    string internal constant CANCEL_DEPOSIT_REQUEST_WITH_ID_7540_HOOK_KEY = "CancelDepositRequestWithId7540Hook";
    string internal constant CANCEL_REDEEM_REQUEST_WITH_ID_7540_HOOK_KEY = "CancelRedeemRequestWithId7540Hook";
    string internal constant CLAIM_CANCEL_DEPOSIT_REQUEST_WITH_ID_7540_HOOK_KEY =
        "ClaimCancelDepositRequestWithId7540Hook";
    string internal constant CLAIM_CANCEL_REDEEM_REQUEST_WITH_ID_7540_HOOK_KEY =
        "ClaimCancelRedeemRequestWithId7540Hook";
    string internal constant REDEEM_WITH_ID_7540_VAULT_HOOK_KEY = "RedeemWithId7540VaultHook";
    string internal constant WITHDRAW_WITH_ID_7540_VAULT_HOOK_KEY = "WithdrawWithId7540VaultHook";
    string internal constant CANCEL_REDEEM_HOOK_KEY = "CancelRedeemHook";
    string internal constant MARK_ROOT_AS_USED_HOOK_KEY = "MarkRootAsUsedHook";
    string internal constant MERKL_CLAIM_REWARD_HOOK_KEY = "MerklClaimRewardHook";

    // Circle Gateway Hook Keys
    string internal constant CIRCLE_GATEWAY_WALLET_HOOK_KEY = "CircleGatewayWalletHook";
    string internal constant CIRCLE_GATEWAY_MINTER_HOOK_KEY = "CircleGatewayMinterHook";
    string internal constant CIRCLE_GATEWAY_ADD_DELEGATE_HOOK_KEY = "CircleGatewayAddDelegateHook";
    string internal constant CIRCLE_GATEWAY_REMOVE_DELEGATE_HOOK_KEY = "CircleGatewayRemoveDelegateHook";

    // Stargate Hook Keys
    string internal constant STARGATE_SEND_HOOK_KEY = "StargateSendHook";
    string internal constant APPROVE_AND_STARGATE_SEND_HOOK_KEY = "ApproveAndStargateSendHook";
    string internal constant STARGATE_SEND_HOOK_V2_KEY = "StargateSendHookV2";
    string internal constant APPROVE_AND_STARGATE_SEND_HOOK_V2_KEY = "ApproveAndStargateSendHookV2";
    string internal constant CLAIM_FAILED_TRANSFER_HOOK_KEY = "ClaimFailedTransferHook";

    // CCTP V2 Hook Keys
    string internal constant CCTP_SEND_HOOK_KEY = "CCTPSendHook";
    string internal constant APPROVE_AND_CCTP_SEND_HOOK_KEY = "ApproveAndCCTPSendHook";

    // CCTP V2 Token Messenger (same address on all EVM chains via CREATE2)
    address internal constant CCTP_V2_TOKEN_MESSENGER = 0x28b5a0e9C621a5BadaA536219b3a228C8168cf5d;
    /// @dev Circle CCTP domain ids (NOT EVM chain ids) for the canonical USDC pairs the deploy sanity check uses
    uint32 internal constant CCTP_DOMAIN_ETHEREUM = 0;
    uint32 internal constant CCTP_DOMAIN_BASE = 6;

    // CCTP V2 Message Transmitter (same address on all EVM chains via CREATE2)
    address internal constant CCTP_V2_MESSAGE_TRANSMITTER = 0x81D40F21F12A8F0E3252Bccb954D722d4c464B64;

    // Firelight Hook Keys
    string internal constant REDEEM_FIRELIGHT_VAULT_HOOK_KEY = "RedeemFirelightVaultHook";
    string internal constant CLAIM_WITHDRAW_FIRELIGHT_VAULT_HOOK_KEY = "ClaimWithdrawFirelightVaultHook";

    // Mock hooks (dev environment only)
    string internal constant MOCK_DEX_KEY = "MockDex";
    string internal constant MOCK_DEX_HOOK_KEY = "MockDexHook";

    string internal constant SUPER_VAULT_AGGREGATOR_KEY = "SuperVaultAggregator";
    string internal constant SUPER_VAULT_REGISTRY_KEY = "SuperAssetRegistry";
    string internal constant SUPER_VAULT_FACTORY_KEY = "SuperVaultFactory";
    string internal constant HOOK_FACTORY_KEY = "HookRegistry";
    string internal constant SUPER_VALIDATOR_KEY = "SuperValidator";
    string internal constant SUPER_DESTINATION_VALIDATOR_KEY = "SuperDestinationValidator";
    /// @dev SUP-17924. A SEPARATE deploy name, which is the whole mechanism: the CREATE2 salt is
    ///      `keccak256("SuperformV2" || namespace || name || "v2.0")` and depends on the NAME, not on the
    ///      bytecode, so a new name is the only way to get a new address. `SuperValidator` keeps its own
    ///      name, salt, address and bytecode untouched.
    string internal constant SUPER_VALIDATOR_V2_KEY = "SuperValidatorV2";
    string internal constant ECDSAPPS_ORACLE_KEY = "ECDSAPPSOracle";
    string internal constant SUPER_YIELD_SOURCE_ORACLE_KEY = "SuperYieldSourceOracle";
    string internal constant SUPER_ORACLE_KEY = "SuperOracle";

    // oracle keys
    string internal constant ERC4626_YIELD_SOURCE_ORACLE_KEY = "ERC4626YieldSourceOracle";
    string internal constant ERC5115_YIELD_SOURCE_ORACLE_KEY = "ERC5115YieldSourceOracle";
    string internal constant PENDLE_PT_YIELD_SOURCE_ORACLE_KEY = "PendlePTYieldSourceOracle";
    string internal constant SPECTRA_PT_YIELD_SOURCE_ORACLE_KEY = "SpectraPTYieldSourceOracle";
    string internal constant STAKING_YIELD_SOURCE_ORACLE_KEY = "StakingYieldSourceOracle";
    string internal constant SUPER_VAULT_YIELD_SOURCE_ORACLE_KEY = "SuperVaultYieldSourceOracle";
    string internal constant YO_YIELD_SOURCE_ORACLE_KEY = "YoYieldSourceOracle";
    string internal constant PENDLE_PT_AMORTIZED_ORACLE_KEY = "PendlePTAmortizedOracle";
    string internal constant PENDLE_PT_AMORTIZED_ORACLE_V2_KEY = "PendlePTAmortizedOracleV2";
    string internal constant FIRELIGHT_YIELD_SOURCE_ORACLE_KEY = "FirelightYieldSourceOracle";
    string internal constant DETH_YIELD_SOURCE_ORACLE_KEY = "DETHYieldSourceOracle";
    string internal constant ERC7540_YIELD_SOURCE_ORACLE_KEY = "ERC7540YieldSourceOracle";
    string internal constant SPECTRA_META_VAULT_ORACLE_KEY = "SpectraMetaVaultOracle";
    string internal constant MORPHO_BLUE_MARKET_REGISTRY_KEY = "MorphoBlueMarketRegistry";
    string internal constant MORPHO_BLUE_YIELD_SOURCE_ORACLE_KEY = "MorphoBlueYieldSourceOracle";
    string internal constant UNIV3_CLP_REGISTRY_KEY = "UniV3CLPRegistry";
    string internal constant UNIV3_CLP_YIELD_SOURCE_ORACLE_KEY = "UniV3CLPYieldSourceOracle";
    string internal constant EULER_DEBT_ORACLE_KEY = "EulerDebtOracle";
    string internal constant MORPHO_BLUE_DEBT_ORACLE_KEY = "MorphoBlueDebtOracle";
    string internal constant ERC20_YIELD_SOURCE_ORACLE_KEY = "ERC20YieldSourceOracle";
    string internal constant AAVE_V4_RESERVE_REGISTRY_V2_KEY = "AaveV4ReserveRegistryV2";
    string internal constant AAVE_V4_RESERVE_ORACLE_KEY = "AaveV4ReserveOracle";

    // SuperLedgerConfigs Salts
    string internal constant ERC4626_YIELD_SOURCE_ORACLE_SALT = "ERC4626YieldSourceOracle_v1.0.1";
    string internal constant ERC5115_YIELD_SOURCE_ORACLE_SALT = "ERC5115YieldSourceOracle_v1.0.1";
    string internal constant STAKING_YIELD_SOURCE_ORACLE_SALT = "StakingYieldSourceOracle_v1.0.1";
    string internal constant SUPERVAULT_YIELD_SOURCE_ORACLE_SALT = "SuperVaultYieldSourceOracle_v1.0";
    string internal constant PENDLE_PT_YIELD_SOURCE_ORACLE_SALT = "PendlePTYieldSourceOracle_v1.0";
    string internal constant FIRELIGHT_YIELD_SOURCE_ORACLE_SALT = "FirelightYieldSourceOracle_v1.0";

    // Hook Deployment Salts
    string internal constant MERKL_CLAIM_REWARD_HOOK_SALT = "MerklClaimRewardHook_v02";
}
