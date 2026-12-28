# include .env file and export its env vars
# (-include to ignore error if it does not exist)
-include .env

# only export these env vars if ENVIRONMENT = local
ifeq ($(ENVIRONMENT), local)
	export ETHEREUM_RPC_URL = $(shell op read op://5ylebqljbh3x6zomdxi3qd7tsa/ETHEREUM_RPC_URL/credential)
	export OPTIMISM_RPC_URL := $(shell op read op://5ylebqljbh3x6zomdxi3qd7tsa/OPTIMISM_RPC_URL/credential)
	export BASE_RPC_URL := $(shell op read op://5ylebqljbh3x6zomdxi3qd7tsa/BASE_RPC_URL/credential)
	export ONE_INCH_API_KEY := $(shell op read op://5ylebqljbh3x6zomdxi3qd7tsa/OneInch/credential)
	export SEPOLIA_RPC_URL := $(shell op read op://5ylebqljbh3x6zomdxi3qd7tsa/SEPOLIA_RPC_URL/credential)
	export BASE_SEPOLIA_RPC_URL := $(shell op read op://5ylebqljbh3x6zomdxi3qd7tsa/BASE_SEPOLIA_RPC_URL/credential)
	export FUJI_RPC_URL := $(shell op read op://5ylebqljbh3x6zomdxi3qd7tsa/FUJI_RPC_URL/credential)
endif


build :; forge build && $(MAKE) generate && $(MAKE) manifest

forge-script :; forge script $(SCRIPT) $(ARGS)

forge-test :; forge test --match-test $(TEST) $(ARGS)

forge-test-contract :; forge test --match-contract $(TEST-CONTRACT) $(ARGS)

ftest :; forge test

# Flare-mainnet fork suites excluded from CI only (their Flare RPC endpoint is unreliable under the
# parallel fork load and times out). They still run locally via `make ftest`. Re-include once a
# reliable Flare archive RPC is wired into the FLARE_RPC_URL CI secret.
# ERC20YieldSourceOracleBSCFork excluded for the same reason: it falls back to the public
# rate-limited BSC dataseed node when BSC_RPC_URL is unset. Re-include once a BSC_RPC_URL CI
# secret exists. BinanceHookTxCapResetE2E (second contract in BinanceHookE2E.t.sol) is excluded
# alongside BinanceHookE2E: the `--no-match-contract` regex is matched against contract names, so
# the sibling never matched and kept failing CI on BSC endpoint TLS errors (PR #1038, 2026-10-27).
# BStocksSuperVaultLiveFork excluded too: live Binance quote-and-swap API (rate-limited), unpinned BSC fork and
# market-dependent pool depth. Opt-in: `make test-bstocks-live` (BSC_RPC_URL + BINANCE_WEB3_API_KEY /
# BINANCE_WEB3_SECRET_KEY). BStocksSuperVaultPinnedFork (recorded quotes and a mined maker fill replayed at pinned
# blocks) is deterministic but needs an ARCHIVE BSC node: `make test-bstocks-pinned`. What CI does run for the
# bStocks path, with no network: BinanceQuoteParserTest and BinanceMakerFillEvidenceTest (test/unit).
# Both HyperCorePerpPositionOracle fork suites excluded as well: they read live HyperCore state through the
# public HyperEVM RPC (vm.rpc eth_calls, unthrottled by --compute-units-per-second) and assert on a live
# market-maker vault; the live variant also shells out to the Hyperliquid info API with ffi curl. Both run
# locally via `make ftest`; the mocked unit suites (HyperCoreReadLibTest, HyperCorePerpPositionOracleTest,
# HyperCoreDeploymentTest) cover CI.
# CCIPSmartAccountEthToLineaFork excluded too: its destination fork runs at the latest Linea block and, with no
# LINEA_RPC_URL CI secret, on the public Linea RPC. The Ethereum<->Base CCIP suites (pinned blocks) cover CI.
FLARE_FORK_TESTS := BStocksSuperVaultLiveFork|BStocksSuperVaultPinnedFork|FirelightHooksE2E|FirelightOracleFork|FlareWrappedNativeHookE2E|FlareRFLRHooksE2E|FlareClaimRFLRV2E2E|AlgebraIntegralFlareE2E|SpectraMetaVaultOracleFlare|ERC20YieldSourceOracleBSCFork|BinanceHookE2E|BinanceHookTxCapResetE2E|HyperCorePerpPositionOracleFork|HyperCorePerpPositionOracleLiveFork|GyldBondKatanaFork|GyldRfqStrategyKatanaFork|SushiSwapKatanaFork|SushiSwapKatanaDestinationFork|SushiSwapKatanaRelayE2E|EverlongKatanaFork|EverlongKatanaRelayE2E|EverlongKatanaChainsE2E|CCIPSmartAccountEthToLineaFork

ftest-ci :; forge test -vvv --jobs 10 --compute-units-per-second 150 --no-match-contract "$(FLARE_FORK_TESTS)"

coverage :; FOUNDRY_PROFILE=coverage forge coverage --jobs 10 --ir-minimum --report lcov

coverage-genhtml :; FOUNDRY_PROFILE=coverage forge coverage --jobs 10 --ir-minimum --report lcov && genhtml lcov.info --branch-coverage --output-dir coverage --ignore-errors inconsistent,corrupt --exclude 'src/hooks/claim/gearbox/*' --exclude 'src/hooks/claim/yearn/*' --exclude 'src/hooks/claim/fluid/*' --exclude 'src/hooks/loan/morpho/*' --exclude 'src/hooks/stake/*' --exclude 'src/hooks/swappers/spectra/*' --exclude 'src/hooks/swappers/uniswap-v4/*' --exclude 'src/hooks/vaults/vault-bank/*' --exclude 'src/vendor/*' --exclude 'test/*'

coverage-genhtml-fullsrc :; FOUNDRY_PROFILE=coverage forge coverage --jobs 10 --ir-minimum --report lcov && genhtml lcov.info --branch-coverage --output-dir coverage --ignore-errors inconsistent,corrupt --exclude 'src/vendor/*' --exclude 'test/*'

# bStocks / LiquidMesh acceptance run (live API + BSC fork at the chain head). BSTOCKS_LIVE_REQUIRED turns a missing
# RPC or credential into a failure: without it the suite skips every test and forge exits 0. Prints the head SHA the
# run belongs to; each test logs its fork block and timestamp, and every skip carries its reason.
.PHONY: test-bstocks-live test-bstocks-pinned record-bstocks-fixture
test-bstocks-live:
	@echo "head: $$(git rev-parse HEAD)$$(git diff --quiet HEAD || echo ' (uncommitted changes)')"
	@echo "started (UTC): $$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	BSTOCKS_LIVE_REQUIRED=true forge test --match-contract "BStocksSuperVaultLiveFork" -vv

# Deterministic replays at pinned BSC blocks (archive node; no API, no credentials)
test-bstocks-pinned:
	BSTOCKS_LIVE_REQUIRED=true forge test --match-contract "BStocksSuperVaultPinnedFork" -vv

# Re-record the full-cycle fixture from a live pools-only run (outside US market hours)
record-bstocks-fixture:
	BSTOCKS_LIVE_REQUIRED=true BSTOCKS_RECORD_FIXTURE=test/integration/binance/fixtures/full_cycle_pools_only.json \
		forge test --match-contract "BStocksSuperVaultLiveForkRfqOff" --match-test "test_Live_FullCycle" -vv

test-vvv :; forge test --match-contract CrosschainTestsCentrifuge -vvv --jobs 10

test-integration :; forge test --match-test test_BASE_to_ETH_And_7540RequestDeposit -vvv --jobs 10

test-gas-report-user :; forge test --match-test test_gasReport --gas-report --jobs 10
test-gas-report-2vaults :; forge test --match-test test_gasReport_TwoVaults --gas-report --jobs 10
test-gas-report-3vaults :; forge test --match-test test_gasReport_ThreeVaults --gas-report --jobs 10

.PHONY: manifest
manifest:
	python3 tooling/generate_hook_manifest.py
	python3 tooling/lint_hook_manifest.py

.PHONY: generate
generate:
	rm -rf contract_bindings/*
	./script/run/tooling/retrieve-abis.sh
	./script/run/tooling/generate-contract-bindings.sh
	