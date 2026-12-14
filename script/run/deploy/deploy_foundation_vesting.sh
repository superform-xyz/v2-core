#!/usr/bin/env bash

###################################################################################
# Deploy SuperformFoundationVesting (Ethereum mainnet only)
###################################################################################
# Description:
#   Deploys SuperformFoundationVesting on Ethereum (chain 1) with deterministic CREATE2,
#   from locked bytecode. Prod and staging use different salt namespaces
#   (PROD1.0.0 / STAGING1.0.0), so they land at different addresses. Skips the deploy
#   if the contract is already at the computed address. Loads the Ethereum RPC and the
#   Etherscan V2 key from 1Password and signs with a Foundry keystore account.
#
# Usage:
#   ./script/run/deploy/deploy_foundation_vesting.sh <environment> <mode> <account> [--slow] [--resume]
#
# Arguments:
#   environment  - staging or prod
#   mode         - simulate or deploy
#   account      - Foundry keystore account name (e.g. v2, deployer)
#
# Optional Flags:
#   --slow       - Send transactions one at a time, waiting for confirmation
#   --resume     - Resume from previous broadcast (use after interruption)
#
# Examples:
#   ./script/run/deploy/deploy_foundation_vesting.sh staging simulate v2
#   ./script/run/deploy/deploy_foundation_vesting.sh prod deploy deployer
#
# Notes:
#   - The contract has no constructor arguments: token, recipient (also the initial owner),
#     treasury and schedule are constants. A staging instance therefore has the same owner
#     and payees as prod; it is inert until funded. Fund only the PROD address.
#   - The forge script merges the address into script/output/<env>/1/Ethereum-latest.json,
#     in simulate mode too. Discard that change after a simulation.
#
# Requirements:
#   - forge v1.4.4 (the CI pin), cast, op (1Password CLI, signed in)
#   - script/locked-bytecode/SuperformFoundationVesting.json (prod) or
#     script/locked-bytecode-dev/SuperformFoundationVesting.json (staging)
###################################################################################

set -eo pipefail

# Script execution gas limit (see deploy_super_sponsorship_paymaster.sh for why it is not u64::MAX)
SCRIPT_GAS_LIMIT="${SCRIPT_GAS_LIMIT:-1000000000}"

CHAIN_ID=1
CONTRACT_NAME="SuperformFoundationVesting"
SCRIPT="script/DeployFoundationVesting.s.sol:DeployFoundationVesting"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
NC='\033[0m'

print_separator() {
    echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

echo -e "${CYAN}╔══════════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║${WHITE}        SuperformFoundationVesting Deployment (Ethereum only)                ${CYAN}║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════════════════════════════════╝${NC}"

# ===== ARGUMENTS =====

if [ $# -lt 3 ]; then
    echo -e "${RED}Error: Missing required arguments${NC}"
    echo -e "${YELLOW}Usage: $0 <staging|prod> <simulate|deploy> <account> [--slow] [--resume]${NC}"
    echo -e "${CYAN}Available accounts: $(cast wallet list 2>/dev/null | sed 's/ (Local)//' | tr '\n' ' ')${NC}"
    exit 1
fi

ENVIRONMENT=$1
MODE=$2
ACCOUNT=$3

SLOW_FLAGS=""
RESUME_FLAG=""
for arg in "${@:4}"; do
    case "$arg" in
        --slow)
            SLOW_FLAGS="--slow --batch-size 1"
            echo -e "${YELLOW}Slow mode enabled${NC}"
            ;;
        --resume)
            RESUME_FLAG="--resume"
            echo -e "${YELLOW}Resume mode enabled${NC}"
            ;;
        *)
            echo -e "${RED}Unknown flag: $arg${NC}"
            exit 1
            ;;
    esac
done

if [ "$ENVIRONMENT" = "prod" ]; then
    FORGE_ENV=0
    LOCKED_BYTECODE="$PROJECT_ROOT/script/locked-bytecode/${CONTRACT_NAME}.json"
    source "$SCRIPT_DIR/../utils/networks-production.sh"
elif [ "$ENVIRONMENT" = "staging" ]; then
    FORGE_ENV=2
    LOCKED_BYTECODE="$PROJECT_ROOT/script/locked-bytecode-dev/${CONTRACT_NAME}.json"
    source "$SCRIPT_DIR/../utils/networks-staging.sh"
else
    echo -e "${RED}Invalid environment: $ENVIRONMENT (staging or prod)${NC}"
    exit 1
fi

BROADCAST_FLAGS=""
if [ "$MODE" = "simulate" ]; then
    echo -e "${YELLOW}Simulation mode (no broadcast)${NC}"
elif [ "$MODE" = "deploy" ]; then
    echo -e "${GREEN}Deployment mode (will broadcast and verify)${NC}"
    BROADCAST_FLAGS="--broadcast"
else
    echo -e "${RED}Invalid mode: $MODE (simulate or deploy)${NC}"
    exit 1
fi

if ! cast wallet list 2>/dev/null | sed 's/ (Local)//' | grep -q "^$ACCOUNT$"; then
    echo -e "${RED}Account '$ACCOUNT' not found in foundry wallet list${NC}"
    cast wallet list 2>/dev/null | sed 's/ (Local)//' | sed 's/^/  • /'
    exit 1
fi

if [ ! -f "$LOCKED_BYTECODE" ]; then
    echo -e "${RED}Locked bytecode missing: $LOCKED_BYTECODE${NC}"
    echo -e "${YELLOW}Run ./script/run/tooling/regenerate_bytecode.sh ${CONTRACT_NAME} and copy it into the locked folder${NC}"
    exit 1
fi

# ===== CREDENTIALS =====

print_separator
echo -e "${CYAN}Loading Ethereum RPC from 1Password...${NC}"
ETH_RPC="$(op_read_rpc ETHEREUM_RPC_URL)"
if [[ -z "$ETH_RPC" ]]; then
    echo -e "${RED}Failed to load ETHEREUM_RPC_URL (is 1Password signed in? op whoami)${NC}"
    exit 1
fi

rpc_chain_id="$(cast chain-id --rpc-url "$ETH_RPC")"
if [ "$rpc_chain_id" != "$CHAIN_ID" ]; then
    echo -e "${RED}RPC chain id is $rpc_chain_id, expected $CHAIN_ID${NC}"
    exit 1
fi

VERIFY_FLAGS=""
if [ "$MODE" = "deploy" ]; then
    echo -e "${CYAN}Loading Etherscan V2 API key...${NC}"
    if load_etherscan_api_key && [[ -n "${ETHERSCANV2_API_KEY:-}" ]]; then
        VERIFY_FLAGS="--verify --etherscan-api-key ${ETHERSCANV2_API_KEY} --verifier etherscan --verifier-url https://api.etherscan.io/v2/api?chainid=${CHAIN_ID} --retries 10 --delay 20"
        # Etherscan can take a minute to index a fresh CREATE2 contract ("Unable to locate ContractCode"),
        # so give the verifier more time than forge's default
    else
        echo -e "${YELLOW}No Etherscan key: deploying unverified (verify afterwards)${NC}"
    fi
fi

export CI=true
export GITHUB_REF_NAME="$ENVIRONMENT"
export SUPERFORM_PROJECT_ROOT="$PROJECT_ROOT"
cd "$PROJECT_ROOT"
mkdir -p "$PROJECT_ROOT/script/output/$ENVIRONMENT/$CHAIN_ID"

# ===== STATUS =====

print_separator
echo -e "${BLUE}Checking deployment status on Ethereum ($ENVIRONMENT)...${NC}"
check_output=$(forge script "$SCRIPT" \
    --sig "runCheck(uint256,uint64)" "$FORGE_ENV" "$CHAIN_ID" \
    --rpc-url "$ETH_RPC" --chain "$CHAIN_ID" -vv 2>&1) || {
    echo "$check_output"
    echo -e "${RED}Status check failed${NC}"
    exit 1
}
echo "$check_output" | grep -E "Computed address|Is deployed|Owner|Total released|Exited" || true

if echo "$check_output" | grep -q "Is deployed: true"; then
    echo -e "${GREEN}Already deployed on Ethereum ($ENVIRONMENT). Nothing to do.${NC}"
    exit 0
fi

# ===== SIGNING =====

echo -e "${WHITE}Enter keystore password for account '$ACCOUNT':${NC}"
read -r -s KEYSTORE_PASSWORD
echo ""
if [[ -z "$KEYSTORE_PASSWORD" ]]; then
    echo -e "${RED}Empty password${NC}"
    exit 1
fi
if ! DEPLOYER=$(cast wallet address --account "$ACCOUNT" --password "$KEYSTORE_PASSWORD" 2>/dev/null); then
    echo -e "${RED}Invalid password for account '$ACCOUNT'${NC}"
    exit 1
fi
trap 'unset KEYSTORE_PASSWORD' EXIT
echo -e "${CYAN}Deployer: ${WHITE}$DEPLOYER${NC} (balance $(cast balance "$DEPLOYER" --ether --rpc-url "$ETH_RPC") ETH)"

if [ "$MODE" = "deploy" ]; then
    print_separator
    echo -e "${WHITE}Deploy ${CONTRACT_NAME} to Ethereum ($ENVIRONMENT)? (y/n): ${NC}"
    read -r confirm
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
        echo -e "${YELLOW}Cancelled${NC}"
        exit 0
    fi
fi

# ===== DEPLOY =====

print_separator
# shellcheck disable=SC2086
forge script "$SCRIPT" \
    --sig "run(uint256,uint64)" "$FORGE_ENV" "$CHAIN_ID" \
    --gas-limit "$SCRIPT_GAS_LIMIT" \
    --account "$ACCOUNT" \
    --password "$KEYSTORE_PASSWORD" \
    --rpc-url "$ETH_RPC" \
    --chain "$CHAIN_ID" \
    $BROADCAST_FLAGS \
    $VERIFY_FLAGS \
    $SLOW_FLAGS \
    $RESUME_FLAG \
    --timeout 300 \
    -vv

print_separator
if [ "$MODE" = "simulate" ]; then
    echo -e "${YELLOW}Simulation done. Discard the change to script/output/$ENVIRONMENT/$CHAIN_ID/Ethereum-latest.json.${NC}"
else
    echo -e "${GREEN}${CONTRACT_NAME} deployed on Ethereum ($ENVIRONMENT). Commit script/output/$ENVIRONMENT/$CHAIN_ID/Ethereum-latest.json.${NC}"
fi
