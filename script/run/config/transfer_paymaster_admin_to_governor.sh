#!/usr/bin/env bash
###################################################################################
# Transfer SuperSponsorshipPaymaster admin to GOVERNOR
###################################################################################
# Description:
#   For every chain in the environment, moves the roles the deployer admin holds on
#   the SuperSponsorshipPaymaster (DEFAULT_ADMIN_ROLE, MANAGER_ROLE, FUNDING_ROLE) to
#   GOVERNOR, then revokes them from the deployer admin. DEFAULT_ADMIN_ROLE is revoked
#   last. Uses cast only (no forge script).
#
#   Per chain, the script:
#     1. skips the chain if the paymaster has no code
#     2. skips the chain if the deployer admin holds no role and GOVERNOR holds admin (done)
#     3. grants each role GOVERNOR lacks, then checks GOVERNOR holds all three
#     4. revokes each role the deployer admin still holds (FUNDING, MANAGER, then ADMIN)
#
# Usage:
#   ./script/run/config/transfer_paymaster_admin_to_governor.sh <environment> <mode> <account> [options]
#
# Arguments:
#   environment - staging or prod
#   mode        - check (read-only), simulate (eth_call every tx) or execute (send)
#   account     - Foundry keystore of the deployer admin PAYMASTER_ADMIN (v2-deployer); unused by check/simulate
#
#   GOVERNOR is a Fireblocks EOA, so it has no code on any chain: the script notes this and goes on.
#
# Options:
#   --chains "1 8453"  - only these chain ids (default: every chain in the environment)
#   --legacy           - send legacy transactions
#
# Environment overrides:
#   PAYMASTER   - paymaster address (default: VERSION 8 deployment below)
#   GOVERNOR    - new admin (default below)
#   RPC_<id>    - RPC URL for chain <id>, used instead of the 1Password one (e.g. RPC_4663)
#
# Requirements: cast, op (1Password CLI, signed in), python3
###################################################################################

set -eo pipefail
unset ETH_PASSWORD # a password file here would make read-only cast calls demand a keystore

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'
CYAN='\033[0;36m'; WHITE='\033[1;37m'; NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PAYMASTER="${PAYMASTER:-0xC4391FB17be1141dc160d41746494c4d893CcAB6}"
GOVERNOR="${GOVERNOR:-0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC}"
PAYMASTER_ADMIN="0x22BC97cFac64D6d9BCaDF5dC36e4D01Db9e929c5"

DEFAULT_ADMIN_ROLE="0x0000000000000000000000000000000000000000000000000000000000000000"
MANAGER_ROLE="$(cast keccak "MANAGER_ROLE")"
FUNDING_ROLE="$(cast keccak "FUNDING_ROLE")"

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

# simulate uses eth_call from PAYMASTER_ADMIN and needs no key; execute signs with the keystore.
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
    if [ "$(echo "$SIGNER" | tr 'A-F' 'a-f')" != "$(echo "$PAYMASTER_ADMIN" | tr 'A-F' 'a-f')" ]; then
        echo -e "${RED}Account '$ACCOUNT' is $SIGNER, expected PAYMASTER_ADMIN $PAYMASTER_ADMIN${NC}"
        exit 1
    fi
fi

echo -e "${BLUE}Loading RPC URLs...${NC}"
load_rpc_urls || echo -e "${YELLOW}Some RPC URLs failed to load; those chains are skipped unless RPC_<id> is set${NC}"

echo ""
echo -e "${CYAN}Environment:     ${WHITE}$ENVIRONMENT${NC}"
echo -e "${CYAN}Mode:            ${WHITE}$MODE${NC}"
echo -e "${CYAN}Paymaster:       ${WHITE}$PAYMASTER${NC}"
echo -e "${CYAN}From (admin):    ${WHITE}$PAYMASTER_ADMIN${NC}"
echo -e "${CYAN}To (GOVERNOR):   ${WHITE}$GOVERNOR${NC}"
echo ""

if [ "$MODE" = "execute" ]; then
    read -r -p "Send role transfer transactions on all listed chains? (yes/no): " CONFIRM
    [ "$CONFIRM" = "yes" ] || { echo "Aborted."; exit 1; }
fi

# ===== HELPERS =====

has_role() { # rpc role account -> true|false (exits the script if the call fails)
    cast call "$PAYMASTER" "hasRole(bytes32,address)(bool)" "$2" "$3" --rpc-url "$1" || { echo "hasRole call failed" >&2; echo error; }
}

role_name() {
    case "$1" in
        "$DEFAULT_ADMIN_ROLE") echo "DEFAULT_ADMIN_ROLE" ;;
        "$MANAGER_ROLE") echo "MANAGER_ROLE" ;;
        "$FUNDING_ROLE") echo "FUNDING_ROLE" ;;
    esac
}

# send rpc signature args... : eth_call in simulate mode, transaction in execute mode
send() {
    local rpc=$1; shift
    if [ "$MODE" = "simulate" ]; then
        cast call "$PAYMASTER" "$@" --from "$PAYMASTER_ADMIN" --rpc-url "$rpc" >/dev/null
    else
        local legacy="$LEGACY_FLAG"
        [ "$CUR_CHAIN" = "14" ] && legacy="--legacy" # Flare: legacy transactions, as in the other config scripts
        cast send "$PAYMASTER" "$@" --account "$ACCOUNT" --password-file "$PASSWORD_FILE" --rpc-url "$rpc" $legacy >/dev/null
    fi
}

print_roles() { # rpc
    local r
    for r in "$DEFAULT_ADMIN_ROLE" "$MANAGER_ROLE" "$FUNDING_ROLE"; do
        printf "    %-19s admin=%-5s governor=%s\n" "$(role_name "$r")" \
            "$(has_role "$1" "$r" "$PAYMASTER_ADMIN")" "$(has_role "$1" "$r" "$GOVERNOR")"
    done
}

# ===== PER CHAIN =====

declare -a DONE=() SKIPPED=() FAILED=()

process_chain() { # id name rpc
    local id=$1 name=$2 rpc=$3 r

    if [ "$(cast codesize "$PAYMASTER" --rpc-url "$rpc")" = "0" ]; then
        echo -e "${YELLOW}  paymaster not deployed - skipping${NC}"; SKIPPED+=("$name ($id): no paymaster"); return 0
    fi
    if [ "$(cast codesize "$GOVERNOR" --rpc-url "$rpc")" = "0" ]; then
        echo -e "${YELLOW}  note: GOVERNOR is an EOA on this chain${NC}"
    fi

    print_roles "$rpc"

    local admin_has_any=false
    for r in "$DEFAULT_ADMIN_ROLE" "$MANAGER_ROLE" "$FUNDING_ROLE"; do
        [ "$(has_role "$rpc" "$r" "$PAYMASTER_ADMIN")" = "true" ] && admin_has_any=true
    done
    if [ "$admin_has_any" = false ] && [ "$(has_role "$rpc" "$DEFAULT_ADMIN_ROLE" "$GOVERNOR")" = "true" ]; then
        echo -e "${GREEN}  already transferred${NC}"; DONE+=("$name ($id): already transferred"); return 0
    fi
    if [ "$(has_role "$rpc" "$DEFAULT_ADMIN_ROLE" "$PAYMASTER_ADMIN")" != "true" ]; then
        echo -e "${RED}  PAYMASTER_ADMIN is not admin and GOVERNOR is not either - check by hand${NC}"
        FAILED+=("$name ($id): unexpected role state"); return 0
    fi

    [ "$MODE" = "check" ] && { SKIPPED+=("$name ($id): needs transfer"); return 0; }

    # Grant first, so the paymaster is never left without an admin.
    for r in "$DEFAULT_ADMIN_ROLE" "$MANAGER_ROLE" "$FUNDING_ROLE"; do
        if [ "$(has_role "$rpc" "$r" "$GOVERNOR")" != "true" ]; then
            echo -e "  ${CYAN}grantRole($(role_name "$r"), GOVERNOR)${NC}"
            send "$rpc" "grantRole(bytes32,address)" "$r" "$GOVERNOR" || return 1
        fi
    done

    if [ "$MODE" = "execute" ]; then
        for r in "$DEFAULT_ADMIN_ROLE" "$MANAGER_ROLE" "$FUNDING_ROLE"; do
            if [ "$(has_role "$rpc" "$r" "$GOVERNOR")" != "true" ]; then
                echo -e "${RED}  GOVERNOR missing $(role_name "$r") after grant - not revoking${NC}"
                FAILED+=("$name ($id): grant did not land"); return 0
            fi
        done
    fi

    # Revoke from the deployer admin; DEFAULT_ADMIN_ROLE last.
    for r in "$FUNDING_ROLE" "$MANAGER_ROLE" "$DEFAULT_ADMIN_ROLE"; do
        if [ "$(has_role "$rpc" "$r" "$PAYMASTER_ADMIN")" = "true" ]; then
            echo -e "  ${CYAN}revokeRole($(role_name "$r"), PAYMASTER_ADMIN)${NC}"
            send "$rpc" "revokeRole(bytes32,address)" "$r" "$PAYMASTER_ADMIN" || return 1
        fi
    done

    if [ "$MODE" = "execute" ]; then
        echo "  final:"; print_roles "$rpc"
        DONE+=("$name ($id): transferred")
    else
        DONE+=("$name ($id): simulated OK")
    fi
}

for network_def in "${NETWORKS[@]}"; do
    IFS=':' read -r id name rpc_var <<< "$network_def"
    if [ -n "$ONLY_CHAINS" ] && ! echo " $ONLY_CHAINS " | grep -q " $id "; then
        continue
    fi

    echo -e "${BLUE}== $name ($id)${NC}"
    CUR_CHAIN="$id"
    override_var="RPC_$id"
    rpc="${!override_var:-${!rpc_var:-}}"
    if [ -z "$rpc" ]; then
        echo -e "${YELLOW}  no RPC URL ($rpc_var) - skipping${NC}"; SKIPPED+=("$name ($id): no RPC"); continue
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
