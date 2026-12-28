#!/usr/bin/env bash
#
# disable_sponsorship_paymaster_v7_senders.sh
#
# Retires the v7 SuperSponsorshipPaymaster (0xBdf571ce14e228B370Bf6B4e5fd4cD19013e7Ef9) as a sponsor:
# sets `allowedSender[strategy]` to a dead address for every strategy the aggregator lists, so the
# paymaster rejects every UserOp for them (UNAUTHORIZED_SENDER) even if someone funds a budget again.
#
#   setAllowedSender(strategy, 0x000000000000000000000000000000000000dEaD)   on v7   (MANAGER_ROLE)
#
# Why this sticks: `setAllowedSender` also marks the strategy as configured, so a later
# `fundStrategy` no longer applies DEFAULT_ALLOWED_SENDER (our executor) over it.
#
# WHAT IT DOES NOT COVER. A strategy the aggregator does not list yet (created after this run) is
# still unconfigured on v7: funding it applies the default sender and v7 would sponsor it. Only the
# global pause closes that. GLOBAL_PAUSE=yes also sends `setGlobalPause(true)` (DEFAULT_ADMIN_ROLE),
# which rejects every UserOp but also blocks `withdrawStrategyFundsAsManager` on v7; the
# FUNDING_ROLE withdrawal keeps working.
#
# Usage:
#   NETWORK=flare ./script/run/config/disable_sponsorship_paymaster_v7_senders.sh               # DRY RUN
#   NETWORK=flare CONFIRM=yes ./script/run/config/disable_sponsorship_paymaster_v7_senders.sh   # broadcast
#   NETWORK=all   ./script/run/config/disable_sponsorship_paymaster_v7_senders.sh               # dry run, every chain
#
# Env:
#   NETWORK       "all", one chain name from the table below, or a comma-separated list
#                 (e.g. NETWORK=flare,base,katana,bsc). REQUIRED, no default.
#   CONFIRM       "yes" to broadcast (default: unset = dry run; a dry run asks for no password)
#   ACCOUNT       keystore account name (default: v2-deployer = 0x22BC…29c5, the MANAGER_ROLE holder)
#   GLOBAL_PAUSE  "yes" to also call setGlobalPause(true) on v7 (default: unset)
#   SKIP          comma-separated chain names to leave out under NETWORK=all (e.g. SKIP=ethereum)
#   DEAD_SENDER   the sender to set (default: 0x…dEaD). Must have no code on the chain.
#   <CHAIN>_RPC_URL  read from the environment, then .env, then 1Password (`op read`). Chains without
#                 one are skipped under NETWORK=all and fatal when named explicitly.
#
# Safe to re-run: a strategy already pointing at DEAD_SENDER is skipped.

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
cd "$PROJECT_ROOT"

OLD_PAYMASTER=0xBdf571ce14e228B370Bf6B4e5fd4cD19013e7Ef9
PAYMASTER_ADMIN=0x22BC97cFac64D6d9BCaDF5dC36e4D01Db9e929c5
MANAGER_ROLE=0x241ecf16d79d0f8dbfb92cbc07fe17840425976cf0667f022fe9877caa831b08
DEFAULT_ADMIN_ROLE=0x0000000000000000000000000000000000000000000000000000000000000000

ACCOUNT="${ACCOUNT:-v2-deployer}"
CONFIRM="${CONFIRM:-}"
GLOBAL_PAUSE="${GLOBAL_PAUSE:-}"
DEAD_SENDER="${DEAD_SENDER:-0x000000000000000000000000000000000000dEaD}"

# name:chainId:RPC env var:native token label
CHAINS=(
    "ethereum:1:ETHEREUM_RPC_URL:ETH"
    "optimism:10:OPTIMISM_RPC_URL:ETH"
    "flare:14:FLARE_RPC_URL:FLR"
    "bsc:56:BSC_RPC_URL:BNB"
    "gnosis:100:GNOSIS_RPC_URL:xDAI"
    "unichain:130:UNICHAIN_RPC_URL:ETH"
    "polygon:137:POLYGON_RPC_URL:POL"
    "sonic:146:SONIC_RPC_URL:S"
    "worldchain:480:WORLDCHAIN_RPC_URL:ETH"
    "stable:988:STABLE_RPC_URL:USDT"
    "hyperevm:999:HYPEREVM_RPC_URL:HYPE"
    "robinhood:4663:RH_RPC_URL:ETH"
    "arc:5042:ARC_RPC_URL:USDC"
    "base:8453:BASE_RPC_URL:ETH"
    "arbitrum:42161:ARBITRUM_RPC_URL:ETH"
    "avalanche:43114:AVALANCHE_RPC_URL:AVAX"
    "linea:59144:LINEA_RPC_URL:ETH"
    "berachain:80094:BERACHAIN_RPC_URL:BERA"
    "katana:747474:KATANA_RPC_URL:ETH"
)

RED=$'\033[0;31m'; GRN=$'\033[0;32m'; YEL=$'\033[1;33m'; BLU=$'\033[0;34m'; NC=$'\033[0m'
info()  { echo "${BLU}ℹ️  $*${NC}"; }
ok()    { echo "${GRN}✅ $*${NC}"; }
warn()  { echo "${YEL}⚠️  $*${NC}"; }
die()   { echo "${RED}❌ $*${NC}" >&2; exit 1; }

py()      { python3 -c "$1"; }
lower()   { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
fmt_eth() { py "print('%.6f' % (int('$1') / 1e18))"; }

# NETWORK, not CHAIN: Foundry reads CHAIN from the environment as `--chain` and rejects our names.
NETWORK="$(lower "${NETWORK:-${CHAIN:-}}")"
unset CHAIN
[[ -n "$NETWORK" ]] || die "NETWORK is required: a chain name or 'all'. Chains: $(printf '%s ' "${CHAINS[@]%%:*}")"
[[ "$DEAD_SENDER" =~ ^0x[0-9a-fA-F]{40}$ ]] || die "DEAD_SENDER is not an address"
command -v cast >/dev/null || die "cast not found on PATH"
command -v python3 >/dev/null || die "python3 not found on PATH"

# ===== signer =====
# A dry run needs no password: it plans as PAYMASTER_ADMIN (override with SIGNER=0x…).
PW=""
if [[ "$CONFIRM" == "yes" ]]; then
    # ETH_PASSWORD is a password FILE PATH to cast, so the secret is passed with --password.
    read -r -s -p "Keystore password for '$ACCOUNT': " PW; echo
    [[ -n "$PW" ]] || die "empty password"
    SIGNER="$(cast wallet address --account "$ACCOUNT" --password "$PW" 2>/dev/null)" \
        || die "could not unlock keystore account '$ACCOUNT'"
    ok "signer: $SIGNER (keystore '$ACCOUNT')"
else
    SIGNER="${SIGNER:-$PAYMASTER_ADMIN}"
    warn "DRY RUN as $SIGNER. Nothing will be sent. Re-run with CONFIRM=yes to broadcast."
fi

SKIPPED=()
SUMMARY=()

# A FAILED READ IS NOT "ALREADY DISABLED": fail loudly rather than skip a strategy.
allowed_sender() {  # <strategy>
    # Retried: one dropped request should not abort a 70-strategy run. cast's error text embeds the
    # RPC URL (and its API key), so it is never printed.
    local raw i
    for i in 1 2 3; do
        if raw="$(cast call "$OLD_PAYMASTER" 'allowedSender(address)(address)' "$1" "${R[@]}" 2>/dev/null)"; then
            printf '%s' "$raw" | tr -d ' '
            return 0
        fi
        sleep 2
    done
    die "could not read allowedSender of $1 after 3 attempts (RPC error; details hidden because they contain the RPC URL)"
}

disable_chain() {  # <name> <chainId> <rpcVar> <native> <explicit:yes|no>
    local name="$1" chain_id="$2" rpc_var="$3" native="$4" explicit="$5"
    echo
    echo "================================ $name ($chain_id) ================================"

    # ----- RPC -----
    local rpc_url="${!rpc_var:-}"
    if [[ -z "$rpc_url" && -f .env ]]; then
        rpc_url="$(grep -E "^${rpc_var}=" .env | head -1 | cut -d= -f2- | tr -d '"' || true)"
    fi
    # Same 1Password vault the deploy scripts read their RPCs from (networks-production.sh).
    if [[ -z "$rpc_url" ]] && command -v op >/dev/null; then
        rpc_url="$(op read "op://5ylebqljbh3x6zomdxi3qd7tsa/${rpc_var}/credential" 2>/dev/null | tr -d '\n' || true)"
    fi
    if [[ -z "$rpc_url" ]]; then
        [[ "$explicit" == "yes" ]] && die "$rpc_var is not set, is not in .env and could not be read from 1Password"
        warn "$rpc_var is not set; skipping $name"
        SKIPPED+=("$name (no $rpc_var)"); return 0
    fi
    R=(--rpc-url "$rpc_url")
    # Ask the RPC which chain it is on rather than trusting the variable name.
    local got
    got="$(cast chain-id "${R[@]}" 2>/dev/null)" || die "could not reach the $name RPC in $rpc_var"
    [[ "$got" == "$chain_id" ]] || die "$rpc_var points at chain $got, not $name ($chain_id)"

    # ----- contracts -----
    if [[ "$(cast code "$OLD_PAYMASTER" "${R[@]}")" == "0x" ]]; then
        info "no v7 paymaster on $name; nothing to do"; SUMMARY+=("$name: no v7 paymaster"); return 0
    fi
    [[ "$(cast call "$OLD_PAYMASTER" 'VERSION()(uint256)' "${R[@]}" | sed 's/\[.*//' | tr -d ' ')" == "7" ]] \
        || die "$OLD_PAYMASTER on $name is not VERSION 7; refusing to touch it"
    # A sender with code could one day send UserOps. The dead address must stay dead.
    [[ "$(cast code "$DEAD_SENDER" "${R[@]}")" == "0x" ]] || die "DEAD_SENDER $DEAD_SENDER has code on $name"

    # ----- plan -----
    local agg strategies=() todo=() s cur paused
    agg="$(cast call "$OLD_PAYMASTER" 'SUPER_VAULT_AGGREGATOR()(address)' "${R[@]}")"
    # Chains where v7 was deployed without the SuperVault stack have no aggregator, so no strategies.
    if [[ "$(cast code "$agg" "${R[@]}")" == "0x" ]]; then
        info "no aggregator on $name, so v7 has no strategies to disable"
        SUMMARY+=("$name: no aggregator, nothing to disable"); return 0
    fi
    # while-read, not mapfile: macOS's stock bash 3.2 has no mapfile.
    local listed
    listed="$(cast call "$agg" 'getAllSuperVaultStrategies()(address[])' "${R[@]}")" \
        || die "could not list strategies from the aggregator on $name"
    while IFS= read -r s; do
        [[ -n "$s" ]] && strategies+=("$s")
    done < <(printf '%s' "$listed" | tr -d '[]' | tr ',' '\n' | tr -d ' ' | grep -E '^0x[0-9a-fA-F]{40}$' || true)
    info "${#strategies[@]} strategies registered; reading allowedSender on v7"
    for s in ${strategies[@]+"${strategies[@]}"}; do
        cur="$(allowed_sender "$s")"
        [[ "$(lower "$cur")" == "$(lower "$DEAD_SENDER")" ]] || todo+=("$s")
    done
    paused="$(cast call "$OLD_PAYMASTER" 'globalPaused()(bool)' "${R[@]}")"
    local want_pause=no
    [[ "$GLOBAL_PAUSE" == "yes" && "$paused" == "false" ]] && want_pause=yes

    echo "  strategies to disable : ${#todo[@]} of ${#strategies[@]}"
    echo "  v7 globalPaused       : $paused$([[ "$want_pause" == "yes" ]] && echo "  -> will be set to true")"
    if (( ${#todo[@]} == 0 )) && [[ "$want_pause" == "no" ]]; then
        ok "nothing to do on $name"
        SUMMARY+=("$name: already disabled (${#strategies[@]} strategies, globalPaused=$paused)"); return 0
    fi

    # ----- roles and gas -----
    if (( ${#todo[@]} > 0 )); then
        [[ "$(cast call "$OLD_PAYMASTER" 'hasRole(bytes32,address)(bool)' "$MANAGER_ROLE" "$SIGNER" "${R[@]}")" == "true" ]] \
            || die "$SIGNER does not hold MANAGER_ROLE on the v7 paymaster on $name; setAllowedSender would revert"
    fi
    if [[ "$want_pause" == "yes" ]]; then
        [[ "$(cast call "$OLD_PAYMASTER" 'hasRole(bytes32,address)(bool)' "$DEFAULT_ADMIN_ROLE" "$SIGNER" "${R[@]}")" == "true" ]] \
            || die "$SIGNER does not hold DEFAULT_ADMIN_ROLE on the v7 paymaster on $name; setGlobalPause would revert"
    fi
    local txs gas_price signer_bal gas_cost
    txs=$(( ${#todo[@]} + $([[ "$want_pause" == "yes" ]] && echo 1 || echo 0) ))
    gas_price="$(cast gas-price "${R[@]}")"
    signer_bal="$(cast balance "$SIGNER" "${R[@]}")"
    # ~60k per setAllowedSender (two fresh storage slots), 30% price headroom.
    gas_cost="$(py "print(60000 * $txs * int('$gas_price') * 130 // 100)")"
    echo "  est. gas cost         : $(fmt_eth "$gas_cost") $native for $txs transactions"
    echo "  signer balance        : $(fmt_eth "$signer_bal") $native"
    py "import sys; sys.exit(0 if int('$signer_bal') >= int('$gas_cost') else 1)" \
        || die "signer holds $(fmt_eth "$signer_bal") $native on $name but needs about $(fmt_eth "$gas_cost") for gas"

    if [[ "$CONFIRM" != "yes" ]]; then
        # No `$( [[ … ]] && echo … )` inside an assignment: when the test is false the substitution
        # exits 1, the assignment takes that status, and `set -e` ends the whole run without a word.
        local note=""
        if [[ "$want_pause" == "yes" ]]; then note=" and pause v7"; fi
        SUMMARY+=("$name: DRY RUN, would disable ${#todo[@]} strategies$note")
        return 0
    fi

    # ----- execute -----
    local send=(--account "$ACCOUNT" --password "$PW" "${R[@]}")
    local i=0 n done_count=0
    for s in ${todo[@]+"${todo[@]}"}; do
        i=$((i + 1))
        # Re-read: an interrupted earlier run may already have set it.
        if [[ "$(lower "$(allowed_sender "$s")")" == "$(lower "$DEAD_SENDER")" ]]; then continue; fi
        info "[$i/${#todo[@]}] setAllowedSender($s, dead)"
        cast send "$OLD_PAYMASTER" 'setAllowedSender(address,address)' "$s" "$DEAD_SENDER" "${send[@]}" >/dev/null
        # A load-balanced RPC can serve a stale view straight after a send, so wait for it.
        for n in $(seq 1 30); do
            [[ "$(lower "$(allowed_sender "$s")")" == "$(lower "$DEAD_SENDER")" ]] && break
            sleep 2
        done
        [[ "$(lower "$(allowed_sender "$s")")" == "$(lower "$DEAD_SENDER")" ]] \
            || die "setAllowedSender sent for $s but allowedSender did not change; stopping"
        done_count=$((done_count + 1))
    done
    ok "disabled $done_count strategies on $name"

    if [[ "$want_pause" == "yes" ]]; then
        info "setGlobalPause(true)"
        cast send "$OLD_PAYMASTER" 'setGlobalPause(bool)' true "${send[@]}" >/dev/null
        for n in $(seq 1 30); do
            [[ "$(cast call "$OLD_PAYMASTER" 'globalPaused()(bool)' "${R[@]}")" == "true" ]] && break
            sleep 2
        done
        [[ "$(cast call "$OLD_PAYMASTER" 'globalPaused()(bool)' "${R[@]}")" == "true" ]] \
            || die "setGlobalPause sent but v7 is not paused on $name; stopping"
        ok "v7 is globally paused on $name"
    fi
    local paused_note=""
    if [[ "$want_pause" == "yes" ]]; then paused_note=", v7 paused"; fi
    SUMMARY+=("$name: disabled $done_count strategies$paused_note")
}

# ===== run =====
# NETWORK is "all" or a comma-separated list of chain names (e.g. flare,base,katana,bsc).
KNOWN=",$(printf '%s,' "${CHAINS[@]%%:*}")"
if [[ "$NETWORK" != "all" ]]; then
    for want in $(printf '%s' "$NETWORK" | tr ',' ' '); do
        [[ "$KNOWN" == *",$want,"* ]] || die "unknown network '$want'. Chains: $(printf '%s ' "${CHAINS[@]%%:*}")or all"
    done
fi
for entry in "${CHAINS[@]}"; do
    IFS=: read -r c_name c_id c_rpc c_native <<< "$entry"
    if [[ "$NETWORK" == "all" ]]; then
        if [[ ",$(lower "${SKIP:-}")," == *",$c_name,"* ]]; then
            SUMMARY+=("$c_name: skipped (SKIP)"); continue
        fi
        disable_chain "$c_name" "$c_id" "$c_rpc" "$c_native" no
    elif [[ ",$NETWORK," == *",$c_name,"* ]]; then
        # Named explicitly: a missing RPC is fatal rather than a silent skip.
        disable_chain "$c_name" "$c_id" "$c_rpc" "$c_native" yes
    fi
done

echo
echo "================================ SUMMARY ================================"
for line in "${SUMMARY[@]:-}"; do [[ -n "$line" ]] && echo "  $line"; done
if (( ${#SKIPPED[@]} > 0 )); then
    warn "not checked: ${SKIPPED[*]}"
fi
[[ "$GLOBAL_PAUSE" == "yes" ]] || warn "strategies created after this run are not covered; GLOBAL_PAUSE=yes closes that."
[[ "$CONFIRM" == "yes" ]] || warn "DRY RUN. Nothing was sent."
