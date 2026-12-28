#!/usr/bin/env bash
###################################################################################
# Globally pause the VERSION 7 SuperSponsorshipPaymaster
###################################################################################
# Description:
#   For every chain in the environment, calls setGlobalPause(true) on the retired v7
#   paymaster (DEFAULT_ADMIN_ROLE). Uses cast only (no forge script).
#
#   What the pause does on v7:
#     - _validatePaymasterUserOp reverts GLOBAL_PAUSED: v7 sponsors no UserOp at all,
#       for any strategy, including strategies created later.
#     - withdrawStrategyFundsAsManager reverts GLOBAL_PAUSED (managers cannot self-exit).
#   What it does NOT touch:
#     - per-strategy `paused` flags and budgets (pauseStrategy/unpauseStrategy state)
#     - the SuperVault strategies themselves and the VERSION 8 paymaster
#     - admin exits: withdrawStrategyFunds (FUNDING_ROLE), emergencyWithdrawFromEntryPoint,
#       sweepETH and reconcile (DEFAULT_ADMIN_ROLE) keep working, so the remaining
#       deposit can still be recovered.
#   Reversible with setGlobalPause(false).
#
#   Per chain, the script:
#     1. skips the chain if v7 has no code
#     2. prints globalPaused, EntryPoint deposit and totalAllocated
#     3. skips the chain if v7 is already paused
#     4. checks the signer holds DEFAULT_ADMIN_ROLE on v7
#     5. sends setGlobalPause(true) and reads globalPaused back
#
# Usage:
#   ./script/run/config/pause_sponsorship_paymaster_v7.sh <environment> <mode> <account> [options]
#
# Arguments:
#   environment - staging or prod
#   mode        - check (read-only), simulate (eth_call) or execute (send)
#   account     - Foundry keystore holding DEFAULT_ADMIN_ROLE on v7 (v2-deployer); unused by check/simulate
#
# Options:
#   --chains "1 8453"  - only these chain ids (default: every chain in the environment)
#
#   RPC per chain, first found wins: RPC_<id>, 1Password (load_rpc_urls), the <CHAIN>_RPC_URL
#   name from .env, then a public RPC where one is known. A chain with no RPC at all is
#   reported as FAILED (never silently skipped), so the run exits non-zero until every chain
#   has been checked.
#   --legacy           - send legacy transactions (Flare always does)
#
# Environment overrides:
#   PAYMASTER   - paymaster address (default: VERSION 7 deployment below)
#   ADMIN       - expected DEFAULT_ADMIN_ROLE holder (default: deployer admin below)
#   RPC_<id>    - RPC URL for chain <id>, used instead of the 1Password one (e.g. RPC_4663)
#
# Requirements: cast, op (1Password CLI, signed in)
###################################################################################

set -eo pipefail
unset ETH_PASSWORD # a password file here would make read-only cast calls demand a keystore

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'
CYAN='\033[0;36m'; WHITE='\033[1;37m'; NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PAYMASTER="${PAYMASTER:-0xBdf571ce14e228B370Bf6B4e5fd4cD19013e7Ef9}"
ADMIN="${ADMIN:-0x22BC97cFac64D6d9BCaDF5dC36e4D01Db9e929c5}"
ENTRY_POINT="0x0000000071727De22E5E9d8BAf0edAc6f37da032"
DEFAULT_ADMIN_ROLE="0x0000000000000000000000000000000000000000000000000000000000000000"

# ===== ARGUMENTS =====

if [ $# -lt 3 ]; then
    echo -e "${YELLOW}Usage: $0 <staging|prod> <check|simulate|execute> <account> [--chains \"1 8453\"] [--legacy]${NC}"
    exit 1
fi

ENVIRONMENT=$1
MODE=$2
ACCOUNT=$3
shift 3

ONLY_CHAINS=""
LEGACY_FLAG=""
while [ $# -gt 0 ]; do
    case "$1" in
        --chains) ONLY_CHAINS="$2"; shift 2 ;;
        --legacy) LEGACY_FLAG="--legacy"; shift ;;
        *) echo -e "${RED}Unknown option: $1${NC}"; exit 1 ;;
    esac
done

case "$MODE" in
    check|simulate|execute) ;;
    *) echo -e "${RED}Invalid mode: $MODE (check, simulate or execute)${NC}"; exit 1 ;;
esac

if [ "$ENVIRONMENT" = "staging" ]; then
    source "$SCRIPT_DIR/../utils/networks-staging.sh"
elif [ "$ENVIRONMENT" = "prod" ]; then
    source "$SCRIPT_DIR/../utils/networks-production.sh"
else
    echo -e "${RED}Invalid environment: $ENVIRONMENT (staging or prod)${NC}"
    exit 1
fi

# ===== SIGNER =====

if [ "$MODE" = "execute" ]; then
    # Prompt once and keep the password in a private temp file, deleted on exit. It is passed
    # only to the commands that sign (--password-file): exporting ETH_PASSWORD would make every
    # cast command, even `cast call`, demand a keystore.
    read -r -s -p "Keystore password for '$ACCOUNT': " KEYSTORE_PASSWORD
    echo ""
    PASSWORD_FILE="$(umask 077; mktemp)"
    trap 'rm -f "$PASSWORD_FILE"' EXIT
    printf '%s' "$KEYSTORE_PASSWORD" > "$PASSWORD_FILE"
    unset KEYSTORE_PASSWORD
    SIGNER="$(cast wallet address --account "$ACCOUNT" --password-file "$PASSWORD_FILE")"
    if [ "$(echo "$SIGNER" | tr 'A-F' 'a-f')" != "$(echo "$ADMIN" | tr 'A-F' 'a-f')" ]; then
        echo -e "${RED}Account '$ACCOUNT' is $SIGNER, expected ADMIN $ADMIN${NC}"
        exit 1
    fi
fi

echo -e "${BLUE}Loading RPC URLs...${NC}"
load_rpc_urls || echo -e "${YELLOW}Some 1Password RPC URLs failed to load; falling back to .env and public RPCs${NC}"

# Fallbacks for chains 1Password did not provide: the repo's .env names, then public RPCs.
ENV_FILE="$SCRIPT_DIR/../../../.env"
# Only the *_RPC_URL lines: sourcing the whole .env would overwrite this script's variables.
if [ -f "$ENV_FILE" ]; then
    while IFS= read -r line; do export "${line?}"; done < <(grep -E '^[A-Z0-9_]+_RPC_URL=' "$ENV_FILE" | sed -E 's/^([A-Z0-9_]+)="?([^"]*)"?$/\1=\2/')
fi
fallback_rpc() { # chain id -> .env url (or public), then public; one per line
    fallback_rpc_env "$1"
    fallback_rpc_env "$1" public
}
fallback_rpc_env() { # chain id [public] -> url or empty
    if [ "$2" = "public" ]; then
        # Re-evaluate with the .env names unset, so only the public default is printed.
        ( unset ETHEREUM_RPC_URL BASE_RPC_URL BSC_RPC_URL ARBITRUM_RPC_URL OPTIMISM_RPC_URL POLYGON_RPC_URL \
            UNICHAIN_RPC_URL AVALANCHE_RPC_URL LINEA_RPC_URL BERACHAIN_RPC_URL SONIC_RPC_URL GNOSIS_RPC_URL \
            WORLDCHAIN_RPC_URL HYPEREVM_RPC_URL FLARE_RPC_URL STABLE_RPC_URL RH_RPC_URL ARC_RPC_URL KATANA_RPC_URL
          fallback_rpc_env "$1" )
        return
    fi
    case "$1" in
        1) echo "${ETHEREUM_RPC_URL:-https://ethereum-rpc.publicnode.com}" ;;
        8453) echo "${BASE_RPC_URL:-https://mainnet.base.org}" ;;
        56) echo "${BSC_RPC_URL:-https://bsc-dataseed.bnbchain.org}" ;;
        42161) echo "${ARBITRUM_RPC_URL:-https://arb1.arbitrum.io/rpc}" ;;
        10) echo "${OPTIMISM_RPC_URL:-https://mainnet.optimism.io}" ;;
        137) echo "${POLYGON_RPC_URL:-https://polygon-bor-rpc.publicnode.com}" ;;
        130) echo "${UNICHAIN_RPC_URL:-https://mainnet.unichain.org}" ;;
        43114) echo "${AVALANCHE_RPC_URL:-https://api.avax.network/ext/bc/C/rpc}" ;;
        59144) echo "${LINEA_RPC_URL:-https://rpc.linea.build}" ;;
        80094) echo "${BERACHAIN_RPC_URL:-https://rpc.berachain.com}" ;;
        146) echo "${SONIC_RPC_URL:-https://rpc.soniclabs.com}" ;;
        100) echo "${GNOSIS_RPC_URL:-https://rpc.gnosischain.com}" ;;
        480) echo "${WORLDCHAIN_RPC_URL:-https://worldchain-mainnet.g.alchemy.com/public}" ;;
        999) echo "${HYPEREVM_RPC_URL:-https://rpc.hyperliquid.xyz/evm}" ;;
        14) echo "${FLARE_RPC_URL:-https://flare-api.flare.network/ext/C/rpc}" ;;
        988) echo "${STABLE_RPC_URL:-https://rpc.stable.xyz}" ;;
        4663) echo "${RH_RPC_URL:-}" ;;
        5042) echo "${ARC_RPC_URL:-}" ;;
        747474) echo "${KATANA_RPC_URL:-https://rpc.katana.network}" ;;
    esac
}

echo ""
echo -e "${CYAN}Environment:  ${WHITE}$ENVIRONMENT${NC}"
echo -e "${CYAN}Mode:         ${WHITE}$MODE${NC}"
echo -e "${CYAN}Paymaster v7: ${WHITE}$PAYMASTER${NC}"
echo -e "${CYAN}Admin:        ${WHITE}$ADMIN${NC}"
echo ""

if [ "$MODE" = "execute" ]; then
    read -r -p "Send setGlobalPause(true) on v7 on all listed chains? (yes/no): " CONFIRM
    [ "$CONFIRM" = "yes" ] || { echo "Aborted."; exit 1; }
fi

# ===== PER CHAIN =====

declare -a DONE=() SKIPPED=() FAILED=()

process_chain() { # id name rpc
    local id=$1 name=$2 rpc=$3

    if [ "$(cast codesize "$PAYMASTER" --rpc-url "$rpc")" = "0" ]; then
        echo -e "${YELLOW}  v7 not deployed - skipping${NC}"; SKIPPED+=("$name ($id): no v7"); return 0
    fi

    local paused deposit allocated
    paused="$(cast call "$PAYMASTER" "globalPaused()(bool)" --rpc-url "$rpc")" || return 1
    deposit="$(cast call "$ENTRY_POINT" "balanceOf(address)(uint256)" "$PAYMASTER" --rpc-url "$rpc" | awk '{print $1}')" || return 1
    allocated="$(cast call "$PAYMASTER" "totalAllocated()(uint256)" --rpc-url "$rpc" | awk '{print $1}')" || return 1
    echo "  globalPaused=$paused deposit=$(cast from-wei "$deposit") totalAllocated=$(cast from-wei "$allocated")"

    if [ "$paused" = "true" ]; then
        echo -e "${GREEN}  already paused${NC}"; DONE+=("$name ($id): already paused"); return 0
    fi

    if [ "$(cast call "$PAYMASTER" "hasRole(bytes32,address)(bool)" "$DEFAULT_ADMIN_ROLE" "$ADMIN" --rpc-url "$rpc")" != "true" ]; then
        echo -e "${RED}  ADMIN does not hold DEFAULT_ADMIN_ROLE on v7 - pause from the current admin by hand${NC}"
        FAILED+=("$name ($id): ADMIN lacks DEFAULT_ADMIN_ROLE"); return 0
    fi

    case "$MODE" in
        check)
            SKIPPED+=("$name ($id): needs pause") ;;
        simulate)
            cast call "$PAYMASTER" "setGlobalPause(bool)" true --from "$ADMIN" --rpc-url "$rpc" >/dev/null || return 1
            DONE+=("$name ($id): simulated OK") ;;
        execute)
            local legacy="$LEGACY_FLAG"
            [ "$id" = "14" ] && legacy="--legacy" # Flare: legacy transactions, as in the other config scripts
            echo -e "  ${CYAN}setGlobalPause(true)${NC}"
            cast send "$PAYMASTER" "setGlobalPause(bool)" true --account "$ACCOUNT" --password-file "$PASSWORD_FILE" --rpc-url "$rpc" $legacy >/dev/null || return 1
            if [ "$(cast call "$PAYMASTER" "globalPaused()(bool)" --rpc-url "$rpc")" = "true" ]; then
                echo -e "${GREEN}  paused${NC}"; DONE+=("$name ($id): paused")
            else
                FAILED+=("$name ($id): globalPaused still false after send")
            fi ;;
    esac
}

for network_def in "${NETWORKS[@]}"; do
    IFS=':' read -r id name rpc_var <<< "$network_def"
    if [ -n "$ONLY_CHAINS" ] && ! echo " $ONLY_CHAINS " | grep -q " $id "; then
        continue
    fi

    echo -e "${BLUE}== $name ($id)${NC}"
    override_var="RPC_$id"
    # First candidate that answers eth_chainId with the right id wins.
    rpc=""
    while read -r cand; do
        [ -z "$cand" ] && continue
        if [ "$(cast chain-id --rpc-url "$cand" 2>/dev/null)" = "$id" ]; then rpc="$cand"; break; fi
        echo -e "${YELLOW}  RPC candidate did not answer for chain $id - trying the next${NC}"
    done < <(printf '%s\n' "${!override_var:-}" "${!rpc_var:-}"; fallback_rpc "$id")
    if [ -z "$rpc" ]; then
        echo -e "${RED}  no RPC URL ($rpc_var, RPC_$id) - set one and re-run${NC}"; FAILED+=("$name ($id): no RPC"); continue
    fi

    if ! process_chain "$id" "$name" "$rpc"; then
        echo -e "${RED}  failed${NC}"; FAILED+=("$name ($id): call failed")
    fi
done

# ===== SUMMARY =====

echo ""
echo -e "${WHITE}Summary ($MODE)${NC}"
for s in "${DONE[@]}"; do echo -e "  ${GREEN}$s${NC}"; done
for s in "${SKIPPED[@]}"; do echo -e "  ${YELLOW}$s${NC}"; done
for s in "${FAILED[@]}"; do echo -e "  ${RED}$s${NC}"; done
[ ${#FAILED[@]} -eq 0 ]
