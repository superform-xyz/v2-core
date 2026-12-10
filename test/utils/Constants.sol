// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @dev File-level twins of the Morpho Blue identity constants so helpers that do not inherit
///      `Constants` (e.g. InternalHelpers) can share one source of truth. A contract's `constant`
///      state variables are not reachable through the contract type, but free constants import by name.
address constant MORPHO_BLUE = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
bytes32 constant MORPHO_BLUE_YS_ORACLE_ID = keccak256("SUPERFORM_MORPHO_BLUE_YS");
/// @dev Opaque Superform Aave V4 supply-YS oracle id for LOAN-hook headers (identity only; real ids are salt-derived)
bytes32 constant AAVE_V4_SUPPLY_YS_ORACLE_ID = keccak256("SUPERFORM_AAVE_V4_YS");

abstract contract Constants {
    // amounts
    uint256 public constant SMALL = 1 ether;
    uint256 public constant MEDIUM = 5 ether;
    uint256 public constant LARGE = 20 ether;
    uint256 public constant EXTRA_LARGE = 100 ether;

    // keys
    uint256 public constant USER1_KEY = 0x1;
    uint256 public constant USER2_KEY = 0x2;
    uint256 public constant MANAGER_KEY = 0x3;
    uint256 public constant ACROSS_RELAYER_KEY = 0x4;
    uint256 public constant STRATEGIST_KEY = 0x5;
    uint256 public constant FEE_RECIPIENT_KEY = 0x7;
    uint256 public constant TREASURY_KEY = 0x8;
    uint256 public constant SUPER_BUNDLER_KEY = 0x9;
    uint256 public constant BANK_MANAGER_KEY = 0x10;
    uint256 public constant VALIDATOR_KEY = 0x11;

    // RBAC ids
    bytes32 public constant ROLES_ID = keccak256("ROLES");

    // chains
    string public constant ETHEREUM_KEY = "Ethereum";
    string public constant OPTIMISM_KEY = "Optimism";
    string public constant BASE_KEY = "Base";

    uint64 public constant ETH = 1;
    uint64 public constant OP = 10;
    uint64 public constant BASE = 8453;
    uint64 public constant BNB = 56;

    uint256 public constant ETH_BLOCK = 21_929_476;
    /// @dev Header timestamp of `ETH_BLOCK`. CI (forge 1.4.4, `--jobs 10`) intermittently forks `ETH_BLOCK` with an
    ///      earlier `block.timestamp` than the block's own, which underflows `block.timestamp - lastUpdate` style
    ///      reads (Chainlink, Morpho, Aave). Suites forking `ETH_BLOCK` warp up to this value; see
    ///      `MorphoBlueMarketFork` for the same guard on its Base fork.
    uint256 public constant ETH_BLOCK_TIMESTAMP = 1_740_560_471;
    /// @dev Pin for suites that exercise the LIVE SuperUSDC strategy / aggregator (deployed after ETH_BLOCK)
    uint256 public constant ETH_BLOCK_SUPERVAULT = 26_000_000;
    uint256 public constant OP_BLOCK = 132_481_010;
    uint256 public constant BASE_BLOCK = 26_885_730;

    uint256 public constant ACCOUNT_COUNT = 30; //should be divisible by 2

    address public constant ENTRYPOINT_ADDR = 0x0000000071727De22E5E9d8BAf0edAc6f37da032;
    address public constant SAFE_REGISTRY_ADDR = 0x000000000069E2a187AEFFb852bF3cCdC95151B2;

    // rpc
    string public constant ETHEREUM_RPC_URL_KEY = "ETHEREUM_RPC_URL"; // Native token: ETH
    string public constant OPTIMISM_RPC_URL_KEY = "OPTIMISM_RPC_URL"; // Native token: ETH
    string public constant BASE_RPC_URL_KEY = "BASE_RPC_URL"; // Native token: ETH
    string public constant BSC_RPC_URL_KEY = "BSC_RPC_URL"; // Native token: BNB

    // api keys
    string public constant ONE_INCH_API_KEY = "ONE_INCH_API_KEY";

    // hooks
    string public constant SWAP_ODOSV2_HOOK_KEY = "SwapOdosV2Hook";
    string public constant MOCK_SWAP_ODOS_HOOK_KEY = "MockSwapOdosHook";
    string public constant MOCK_APPROVE_AND_SWAP_ODOS_HOOK_KEY = "MockApproveAndSwapOdosHook";
    string public constant APPROVE_ERC20_HOOK_KEY = "ApproveERC20Hook";
    string public constant APPROVE_AND_DEPOSIT_4626_VAULT_HOOK_KEY = "ApproveAndDeposit4626VaultHook";
    string public constant DEPOSIT_4626_VAULT_HOOK_KEY = "Deposit4626VaultHook";
    string public constant REDEEM_4626_VAULT_HOOK_KEY = "Redeem4626VaultHook";
    string public constant TRANSFER_ERC20_HOOK_KEY = "TransferERC20Hook";
    string public constant APPROVE_AND_DEPOSIT_5115_VAULT_HOOK_KEY = "ApproveAndDeposit5115VaultHook";
    string public constant DEPOSIT_5115_VAULT_HOOK_KEY = "Deposit5115VaultHook";
    string public constant REDEEM_5115_VAULT_HOOK_KEY = "Redeem5115VaultHook";
    string public constant REQUEST_DEPOSIT_7540_VAULT_HOOK_KEY = "RequestDeposit7540VaultHook";
    string public constant REQUEST_REDEEM_7540_VAULT_HOOK_KEY = "RequestRedeem7540VaultHook";
    string public constant DEPOSIT_7540_VAULT_HOOK_KEY = "Deposit7540VaultHook";
    string public constant WITHDRAW_7540_VAULT_HOOK_KEY = "Withdraw7540VaultHook";
    string public constant REDEEM_7540_VAULT_HOOK_KEY = "Redeem7540VaultHook";
    string public constant CANCEL_DEPOSIT_REQUEST_7540_HOOK_KEY = "CancelDepositRequest7540Hook";
    string public constant CANCEL_REDEEM_REQUEST_7540_HOOK_KEY = "CancelRedeemRequest7540Hook";
    string public constant CLAIM_CANCEL_DEPOSIT_REQUEST_7540_HOOK_KEY = "ClaimCancelDepositRequest7540Hook";
    string public constant CLAIM_CANCEL_REDEEM_REQUEST_7540_HOOK_KEY = "ClaimCancelRedeemRequest7540Hook";
    string public constant APPROVE_WITH_PERMIT2_HOOK_KEY = "ApproveWithPermit2Hook";
    string public constant PERMIT_WITH_PERMIT2_HOOK_KEY = "PermitWithPermit2Hook";
    string public constant BATCH_TRANSFER_FROM_HOOK_KEY = "BatchTransferFromHook";
    string public constant OFFRAMP_TOKENS_HOOK_KEY = "OfframpTokensHook";
    string public constant MINT_SUPERPOSITIONS_HOOK_KEY = "MintSuperPositionsHook";
    string public constant SWAP_1INCH_HOOK_KEY = "Swap1InchHook";
    string public constant ACROSS_SEND_FUNDS_AND_EXECUTE_ON_DST_HOOK_KEY = "AcrossSendFundsAndExecuteOnDstHook";
    string public constant APPROVE_AND_ACROSS_SEND_FUNDS_AND_EXECUTE_ON_DST_HOOK_KEY =
        "ApproveAndAcrossSendFundsAndExecuteOnDstHook";
    string public constant GEARBOX_STAKE_HOOK_KEY = "GearboxStakeHook";
    string public constant GEARBOX_UNSTAKE_HOOK_KEY = "GearboxUnstakeHook";
    string public constant GEARBOX_CLAIM_REWARD_HOOK_KEY = "GearboxClaimRewardHook";
    string public constant FLUID_CLAIM_REWARD_HOOK_KEY = "FluidClaimRewardHook";
    string public constant FLUID_STAKE_HOOK_KEY = "FluidStakeHook";
    string public constant FLUID_UNSTAKE_HOOK_KEY = "FluidUnstakeHook";
    string public constant SOMELIER_STAKE_HOOK_KEY = "SomelierStakeHook";
    string public constant SOMELIER_UNBOND_ALL_HOOK_KEY = "SomelierUnbondAllHook";
    string public constant SOMELIER_UNBOND_HOOK_KEY = "SomelierUnbondHook";
    string public constant SOMELIER_UNSTAKE_ALL_HOOK_KEY = "SomelierUnstakeAllHook";
    string public constant SOMELIER_UNSTAKE_HOOK_KEY = "SomelierUnstakeHook";
    string public constant YEARN_CLAIM_ONE_REWARD_HOOK_KEY = "YearnClaimOneRewardHook";
    string public constant YEARN_CLAIM_ALL_REWARDS_HOOK_KEY = "YearnClaimAllRewardsHook";
    string public constant GEARBOX_APPROVE_AND_STAKE_HOOK_KEY = "GearboxApproveAndStakeHook";
    string public constant APPROVE_AND_SWAP_ODOSV2_HOOK_KEY = "ApproveAndSwapOdosV2Hook";
    string public constant APPROVE_AND_FLUID_STAKE_HOOK_KEY = "ApproveAndFluidStakeHook";
    string public constant APPROVE_AND_REQUEST_DEPOSIT_7540_VAULT_HOOK_KEY = "ApproveAndRequestDeposit7540VaultHook";
    string public constant ETHENA_COOLDOWN_SHARES_HOOK_KEY = "EthenaCooldownSharesHook";
    string public constant ETHENA_UNSTAKE_HOOK_KEY = "EthenaUnstakeHook";
    string public constant SPECTRA_EXCHANGE_DEPOSIT_HOOK_KEY = "SpectraExchangeDepositHook";
    string public constant SPECTRA_EXCHANGE_REDEEM_HOOK_KEY = "SpectraExchangeRedeemHook";
    string public constant PENDLE_ROUTER_SWAP_HOOK_KEY = "PendleRouterSwapHook";
    string public constant PENDLE_ROUTER_REDEEM_HOOK_KEY = "PendleRouterRedeemHook";
    string public constant MORPHO_BORROW_HOOK_KEY = "MorphoSupplyAndBorrowHook";
    string public constant MORPHO_REPAY_HOOK_KEY = "MorphoRepayHook";
    string public constant MORPHO_REPAY_AND_WITHDRAW_HOOK_KEY = "MorphoRepayAndWithdrawHook";
    string public constant MARK_ROOT_AS_USED_HOOK_KEY = "MarkAsUsedHook";
    string public constant MERKL_CLAIM_REWARD_HOOK_KEY = "MerklClaimRewardHook";
    string public constant SWAP_UNISWAP_V4_HOOK_KEY = "SwapUniswapV4Hook";
    string public constant SWAP_UNISWAP_V4_MULTI_HOP_HOOK_KEY = "SwapUniswapV4MultiHopHook";
    string public constant SWAP_UNISWAP_V3_HOOK_KEY = "SwapUniswapV3Hook";
    string public constant APPROVE_AND_SWAP_UNISWAP_V3_HOOK_KEY = "ApproveAndSwapUniswapV3Hook";
    string public constant SWAP_ALGEBRA_INTEGRAL_HOOK_KEY = "SwapAlgebraIntegralHook";
    string public constant APPROVE_AND_SWAP_ALGEBRA_INTEGRAL_HOOK_KEY = "ApproveAndSwapAlgebraIntegralHook";
    string public constant SWAP_OPENOCEAN_HOOK_KEY = "SwapOpenOceanHook";
    string public constant APPROVE_AND_SWAP_OPENOCEAN_HOOK_KEY = "ApproveAndSwapOpenOceanHook";

    // Algebra Integral / SparkDEX V4 addresses on Flare
    address public constant FLARE_ALGEBRA_INTEGRAL_SWAP_ROUTER = 0x69D57B9D705eaD73a5d2f2476C30c55bD755cc2F;
    address public constant FLARE_ALGEBRA_POOL_DEPLOYER = 0x59a662Ed724F19AD019307126CbEBdcF4b57d6B1;

    // Flare tokens
    address public constant FLARE_RNAT = 0x26d460c3Cf931Fb2014FA436a49e3Af08619810e;
    address public constant FLARE_WFLR = 0x1D80c49BbBCd1C0911346656B529DF9E5c2F783d;
    address public constant FLARE_SFLR = 0x12e605bc104e93B45e1aD99F9e555f659051c2BB;
    address public constant FLARE_SPRK = 0x657097cC15fdEc9e383dB8628B57eA4a763F2ba0;

    // contracts
    string public constant ACROSS_V3_HELPER_KEY = "AcrossV3Helper";
    string public constant DEBRIDGE_HELPER_KEY = "DebridgeHelper";
    string public constant DEBRIDGE_DLN_HELPER_KEY = "DebridgeDlnHelper";
    string public constant DEBRIDGE_SEND_ORDER_AND_EXECUTE_ON_DST_HOOK_KEY = "DeBridgeSendOrderAndExecuteOnDstHook";
    string public constant DEBRIDGE_CANCEL_ORDER_HOOK_KEY = "DeBridgeCancelOrderHook";
    string public constant SUPER_DESTINATION_EXECUTOR_KEY = "SuperDestinationExecutor";
    string public constant SUPER_SENDER_CREATOR_KEY = "SuperSenderCreator";
    string public constant SUPER_7702_SENDER_CREATOR_KEY = "Super7702SenderCreator";
    string public constant SUPER_LEDGER_KEY = "SuperLedger";
    string public constant ERC1155_LEDGER_KEY = "ERC5115Ledger";
    string public constant SUPER_LEDGER_CONFIGURATION_KEY = "SuperLedgerConfiguration";
    string public constant SUPER_EXECUTOR_KEY = "SuperExecutor";
    string public constant MOCK_TARGET_EXECUTOR_KEY = "MockTargetExecutor";
    string public constant ACROSS_V3_ADAPTER_KEY = "AcrossV3Adapter";
    string public constant DEBRIDGE_ADAPTER_KEY = "DebridgeAdapter";
    string public constant SUPER_MERKLE_VALIDATOR_KEY = "SuperValidator";
    string public constant SUPER_DESTINATION_VALIDATOR_KEY = "SuperDestinationValidator";
    string public constant ERC4626_YIELD_SOURCE_ORACLE_KEY = "ERC4626YieldSourceOracle";
    string public constant ERC5115_YIELD_SOURCE_ORACLE_KEY = "ERC5115YieldSourceOracle";
    string public constant ERC7540_YIELD_SOURCE_ORACLE_KEY = "ERC7540YieldSourceOracle";
    string public constant STAKING_YIELD_SOURCE_ORACLE_KEY = "StakingYieldSourceOracle";
    string public constant SUPER_NATIVE_PAYMASTER_KEY = "SuperNativePaymaster";

    // tokens
    string public constant DAI_KEY = "DAI";
    string public constant USDC_KEY = "USDC";
    string public constant WETH_KEY = "WETH";
    string public constant SUSDE_KEY = "SUSDe";
    string public constant USDE_KEY = "USDe";
    string public constant USDCE_KEY = "USDCe";
    string public constant GEAR_KEY = "GEAR";
    string public constant WST_ETH_KEY = "wstETH";

    address public constant CHAIN_1_WBTC = 0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599;

    address public constant CHAIN_1_DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;
    address public constant CHAIN_1_USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address public constant CHAIN_1_WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address public constant CHAIN_1_SUSDE = 0x9D39A5DE30e57443BfF2A8307A4256c8797A3497;
    address public constant CHAIN_1_USDE = 0x4c9EDD5852cd905f086C759E8383e09bff1E68B3;
    address public constant CHAIN_1_GEAR = 0xBa3335588D9403515223F109EdC4eB7269a9Ab5D;
    address public constant CHAIN_1_WST_ETH = 0x7f39C581F595B53c5cb19bD0b3f8dA6c935E2Ca0;

    address public constant CHAIN_10_DAI = 0xDA10009cBd5D07dd0CeCc66161FC93D7c9000da1;
    address public constant CHAIN_10_USDC = 0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85;
    address public constant CHAIN_10_WETH = 0x4200000000000000000000000000000000000006;
    address public constant CHAIN_10_USDCE = 0x7F5c764cBc14f9669B88837ca1490cCa17c31607;

    address public constant CHAIN_8453_DAI = 0x50c5725949A6F0c72E6C4a641F24049A917DB0Cb;
    address public constant CHAIN_8453_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    address public constant CHAIN_8453_WETH = 0x4200000000000000000000000000000000000006;

    // BSC (chain 56) — SuperMAG7 / Binance DEX router hook
    // Binance-Peg BSC-USD (Tether USD), 18 dec
    address public constant CHAIN_56_USDT = 0x55d398326f99059fF775485246999027B3197955;
    address public constant CHAIN_56_AAPLB = 0x431a3BEE82E2ca41e49895CbECE5bB0F76A89b7A; // bStock, 18 dec
    address public constant CHAIN_56_NVDAB = 0x02Fca66C1D1aFB4E2A7884261eB00F63598a7436; // bStock, 18 dec
    // LiquidMesh router (EIP-2535 diamond). Confirmed on-chain 2026-10-12: executes USDT<->bStock swaps
    // (see ConstantsOtherHooks.BINANCE_DEX_ROUTER_BNB for the evidence).
    address public constant CHAIN_56_BINANCE_LIQUIDMESH_ROUTER = 0xB44446b0c8E56988c34f7Ff73Ae904982b5FdDA5;

    // permit2
    address public constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;

    // 1inch
    address public constant ONE_INCH_ROUTER = 0x111111125421cA6dc452d289314280a0f8842A65;

    // odos
    address public constant CHAIN_1_ODOS_ROUTER = 0xCf5540fFFCdC3d510B18bFcA6d2b9987b0772559;
    address public constant CHAIN_10_ODOS_ROUTER = 0xCa423977156BB05b13A2BA3b76Bc5419E2fE9680;
    address public constant CHAIN_8453_ODOS_ROUTER = 0x19cEeAd7105607Cd444F5ad10dd51356436095a1;

    // odos v3 (same CREATE2 address on all EVM chains)
    address public constant ODOS_ROUTER_V3 = 0x0D05a7D3448512B78fa8A9e46c4872C88C4a0D05;

    // uniswap v2
    address public constant MAINNET_V2_SWAP_ROUTER = 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D;

    // uniswap v3
    address public constant MAINNET_V3_SWAP_ROUTER = 0xE592427A0AEce92De3Edee1F18E0157C05861564;
    address public constant MAINNET_V3_SWAP_ROUTER_02 = 0x68b3465833fb72A70ecDF485E0e4C7bD8665Fc45;

    // uniswap v4
    address public constant MAINNET_V4_POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;
    address public constant MAINNET_V4_POSITION_MANAGER = 0xbD216513d74C8cf14cf4747E6AaA6420FF64ee9e;

    // morpho
    string public constant MORPHO_KEY = "Morpho";
    address public constant MORPHO = MORPHO_BLUE;

    /// @dev Superform Morpho Blue yield-source oracle id carried in the 52-byte hook header (offset 0).
    ///      The yield source (offset 32) is the Morpho Blue singleton `MORPHO`.
    bytes32 public constant MORPHO_YS_ORACLE_ID = MORPHO_BLUE_YS_ORACLE_ID;
    /// @dev Aave V4 LOAN-hook header: this id is carried at offset 0 (must be nonzero; otherwise identity only).
    ///      Offset 32 depends on the hook family: the six V2 LOAN hooks carry
    ///      `AaveV4ReserveKey.computeMarketKey(spoke, supplyReserveId, borrowReserveId)` (SUP-21239), while the
    ///      V1 six keep `computeReserveKey(spoke, reserveId)`. The idle MONEY_MARKET pair moved to the
    ///      market key too (SUP-21254) and its body is 189 bytes.
    bytes32 public constant AAVE_V4_YS_ORACLE_ID = AAVE_V4_SUPPLY_YS_ORACLE_ID;

    // Base USDC-WETH Market Constants
    address public constant MORPHO_IRM = 0x46415998764C29aB2a25CbeA6254146D50D22687;
    address public constant MORPHO_ORACLE = 0xD09048c8B568Dbf5f189302beA26c9edABFC4858;

    // merkl
    address public constant MERKL_DISTRIBUTOR = 0x3Ef3D8bA38EBe18DB133cEc108f4D14CE00Dd9Ae;

    // vaults
    string public constant ERC4626_VAULT_KEY = "ERC4626";
    string public constant ERC5115_VAULT_KEY = "ERC5115";
    string public constant AAVE_VAULT_KEY = "AaveVault";
    string public constant ALOE_USDC_VAULT_KEY = "AloeUSDC";
    string public constant FLUID_VAULT_KEY = "FluidVault";
    string public constant EULER_VAULT_KEY = "EulerVault";
    string public constant GEARBOX_VAULT_KEY = "GearboxVault";

    string public constant MORPHO_VAULT_KEY = "MorphoVault";
    string public constant CENTRIFUGE_USDC_VAULT_KEY = "CentrifugeUSDC";
    string public constant MORPHO_GAUNTLET_USDC_PRIME_KEY = "MorphoGauntletUSDCPrime";
    string public constant MORPHO_GAUNTLET_WETH_CORE_KEY = "MorphoGauntletWETHCore";
    string public constant SPARK_USDC_VAULT_KEY = "SparkUSDCVault";
    string public constant AAVE_BASE_WETH = "AaveBaseWeth";
    string public constant ERC7540_FULLY_ASYNC_KEY = "ERC7540FullyAsync";
    string public constant PENDLE_ETHENA_KEY = "PendleEthena";

    string public constant SUPER_COLLECTIVE_VAULT_KEY = "SUPER_COLLECTIVE_VAULT_KEY";

    string public constant SUPER_GAS_TANK_ID = "SUPER_GAS_TANK_ID";

    address public constant CHAIN_1_AAVE_VAULT = 0x73edDFa87C71ADdC275c2b9890f5c3a8480bC9E6;
    address public constant CHAIN_1_FLUID_VAULT = 0x490681095ed277B45377d28cA15Ac41d64583048;
    address public constant CHAIN_1_EULER_VAULT = 0x797DD80692c3b2dAdabCe8e30C07fDE5307D48a9;
    address public constant CHAIN_1_MORPHO_VAULT = 0xdd0f28e19C1780eb6396170735D45153D261490d;
    address public constant CHAIN_1_CENTRIFUGE_USDC = 0x1d01Ef1997d44206d839b78bA6813f60F1B3A970;
    address public constant CHAIN_1_YEARN_VAULT = 0x028eC7330ff87667b6dfb0D94b954c820195336c;
    address public constant CHAIN_1_PENDLE_ETHENA = 0x3Ee118EFC826d30A29645eAf3b2EaaC9E8320185;
    address public constant CHAIN_1_GEARBOX_VAULT = 0xda00000035fef4082F78dEF6A8903bee419FbF8E;
    address public constant CHAIN_1_PENDLE_ROUTER = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address public constant CHAIN_1_CUSDO = 0xaD55aebc9b8c03FC43cd9f62260391c13c23e7c0;
    address public constant CHAIN_1_USDO = 0x8238884Ec9668Ef77B90C6dfF4D1a9F4F4823BFe;
    address public constant CHAIN_1_PENDLE_SWAP = 0x313e7Ef7d52f5C10aC04ebaa4d33CDc68634c212;
    address public constant CHAIN_1_SPECTRA_ROUTER = 0xD733e545C65d539f588d7c3793147B497403F0d2;
    address public constant CHAIN_1_SPECTRA_PTT_TOKEN = 0x3b660B2f136FddF98A081439De483D8712c16ca4; // PT-cUSDO
    address public constant CHAIN_1_SPECTRA_PT_IPOR_USDC = 0xf2C5E30fD95A7363583BCAa932Dbe493765BF74f; // PT-IPOR-USDC
    address public constant CHAIN_10_ALOE_USDC = 0x462654Cc90C9124A406080EadaF0bA349eaA4AF9;
    address public constant CHAIN_10_PENDLE_ROUTER = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address public constant CHAIN_10_PENDLE_SWAP = 0x313e7Ef7d52f5C10aC04ebaa4d33CDc68634c212;
    address public constant CHAIN_10_SPECTRA_ROUTER = 0x7dcDeA738C2765398BaF66e4DbBcD2769F4C00Dc;

    address public constant CHAIN_8453_SPARK_USDC_VAULT = 0x7BfA7C4f149E7415b73bdeDfe609237e29CBF34A;
    address public constant CHAIN_8453_SUPER_USDC_VAULT = 0xe9F2a5F9f3c846f29066d7fB3564F8E6B6b2D65b;
    address public constant CHAIN_8453_MORPHO_GAUNTLET_USDC_PRIME = 0xeE8F4eC5672F09119b96Ab6fB59C27E1b7e44b61;
    address public constant CHAIN_8453_MORPHO_GAUNTLET_WETH_CORE = 0x6b13c060F13Af1fdB319F52315BbbF3fb1D88844;
    address public constant CHAIN_8453_AAVE_BASE_WETH = 0x468973e3264F2aEba0417A8f2cD0Ec397E738898;
    address public constant CHAIN_8453_PENDLE_ROUTER = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address public constant CHAIN_8453_PENDLE_SWAP = 0x313e7Ef7d52f5C10aC04ebaa4d33CDc68634c212;
    address public constant CHAIN_8453_SPECTRA_ROUTER = 0x0FC2fbd3E8391744426C8bE5228b668481C59532;

    // Spark PSM (Base)
    address public constant CHAIN_8453_SPARK_PSM3 = 0x1601843c5E9bC251A3272907010AFa41Fa18347E;
    address public constant CHAIN_8453_USDS = 0x820C137fa70C8691f0e44Dc420a5e53c168921Dc;
    address public constant CHAIN_8453_SUSDS = 0x5875eEE11Cf8398102FdAd704C9E96607675467a;

    // Yo Protocol vaults (Base)
    address public constant CHAIN_8453_YO_ETH_VAULT = 0x3A43AEC53490CB9Fa922847385D82fe25d0E9De7;
    address public constant CHAIN_8453_YO_BTC_VAULT = 0xbCbc8cb4D1e8ED048a6276a5E94A3e952660BcbC;
    address public constant CHAIN_8453_YO_USD_VAULT = 0x0000000f2eB9f69274678c76222B35eEc7588a65;

    // aave v4
    address public constant AAVE_V4_MAIN_SPOKE = 0x94e7A5dCbE816e498b89aB752661904E2F56c485;
    address public constant AAVE_V4_CORE_HUB = 0xCca852Bc40e560adC3b1Cc58CA5b55638ce826c9;
    uint256 public constant AAVE_V4_WETH_RESERVE_ID = 0;
    uint256 public constant AAVE_V4_WSTETH_RESERVE_ID = 1;
    uint256 public constant AAVE_V4_WBTC_RESERVE_ID = 3;
    uint256 public constant AAVE_V4_USDC_RESERVE_ID = 7;
    uint256 public constant AAVE_V4_USDT_RESERVE_ID = 8;
    uint256 public constant AAVE_V4_BLOCK = 24_884_274;

    // staking protocols

    address public constant MORPHO_ORACLE_WBTC_USDC = 0xDddd770BADd886dF3864029e4B377B5F6a2B6b83;
    address public constant MORPHO_IRM_WBTC_USDC = 0x870aC11D48B15DB9a138Cf899d20F13F79Ba00BC;

    string public constant GEARBOX_STAKING_KEY = "GearboxStaking";

    address public constant CHAIN_1_GEARBOX_STAKING = 0x9ef444a6d7F4A5adcd68FD5329aA5240C90E14d2;

    // bridges

    address public constant CHAIN_1_SPOKE_POOL_V3_ADDRESS = 0x5c7BCd6E7De5423a257D81B442095A1a6ced35C5;

    address public constant CHAIN_10_SPOKE_POOL_V3_ADDRESS = 0x6f26Bf09B1C792e3228e5467807a900A503c0281;

    address public constant CHAIN_8453_SPOKE_POOL_V3_ADDRESS = 0x09aea4b2242abC8bb4BB78D537A67a245A7bEC64;

    address public constant DEBRIDGE_DLN_SOURCE_ADDRESS = 0xeF4fB24aD0916217251F553c0596F8Edc630EB66;
    address public constant DEBRIDGE_DLN_DST = 0xE7351Fd770A37282b91D153Ee690B63579D6dd7f;

    // Nexus
    string public constant NEXUS_ACCOUNT_IMPLEMENTATION_ID = "biconomy.nexus.1.0.0";
    bytes1 constant MODE_VALIDATION = 0x00;

    address public constant CHAIN_1_NEXUS_BOOTSTRAP = 0x000000F5b753Fdd20C5CA2D7c1210b3Ab1EA5903;
    address public constant CHAIN_10_NEXUS_BOOTSTRAP = 0x000000F5b753Fdd20C5CA2D7c1210b3Ab1EA5903;
    address public constant CHAIN_8453_NEXUS_BOOTSTRAP = 0x000000F5b753Fdd20C5CA2D7c1210b3Ab1EA5903;

    address public constant CHAIN_1_NEXUS_FACTORY = 0x000000226cada0d8b36034F5D5c06855F59F6F3A;
    address public constant CHAIN_10_NEXUS_FACTORY = 0x000000226cada0d8b36034F5D5c06855F59F6F3A;
    address public constant CHAIN_8453_NEXUS_FACTORY = 0x000000226cada0d8b36034F5D5c06855F59F6F3A;
}
