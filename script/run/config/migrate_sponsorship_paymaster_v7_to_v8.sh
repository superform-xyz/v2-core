#!/usr/bin/env bash
#
# migrate_sponsorship_paymaster_v7_to_v8.sh
#
# Moves every strategy's sponsorship budget from the v7 SuperSponsorshipPaymaster to the v8 one.
#
#   FROM  0xBdf571ce14e228B370Bf6B4e5fd4cD19013e7Ef9  (v7)
#   TO    0xC4391FB17be1141dc160d41746494c4d893CcAB6  (v8)
#
# Per strategy, in one sequential pass:
#   1. withdrawStrategyFunds(strategy, SIGNER, amount)  on v7  (FUNDING_ROLE)
#   2. fundStrategy(strategy) with that amount          on v8  (permissionless)
#
# WHEN THE v7 DEPOSIT IS SHORT. `withdrawStrategyFunds` reverts when the amount exceeds the
# paymaster's EntryPoint deposit. Where the deposit is below the sum of the budgets, each
# strategy gets its pro-rata share of what is actually there:
#     amount = balance * deposit / sum(balances)      (rounded down)
# so the whole remaining deposit moves and no strategy is favoured by its position in the list.
# The unbacked remainder stays as a balance on v7; this script does not write it off.
#
# Usage:
#   NETWORK=flare ./script/run/config/migrate_sponsorship_paymaster_v7_to_v8.sh               # DRY RUN
#   NETWORK=flare CONFIRM=yes ./script/run/config/migrate_sponsorship_paymaster_v7_to_v8.sh   # broadcast
#   NETWORK=all   ./script/run/config/migrate_sponsorship_paymaster_v7_to_v8.sh               # dry run, every chain
#
# Env:
#   NETWORK       a chain name from the table below, or "all". REQUIRED, no default.
#   CONFIRM       "yes" to broadcast (default: unset = dry run; a dry run asks for no password)
#   ACCOUNT       keystore account name (default: v2-deployer = 0x22BC…29c5, the FUNDING_ROLE holder)
#   RETAIN_PCT    percent of each withdrawal kept on the signer (default: 0)
#   EXCLUDE       comma-separated strategy addresses to leave on v7 (default: none)
#   FORCE         "yes" to migrate a chain even when the gas costs more than the amount moved
#   <CHAIN>_RPC_URL  read from the environment, then .env, then 1Password (`op read`, the vault the
#                 deploy scripts use). Chains without one are skipped under NETWORK=all and fatal
#                 when named explicitly.
#
# Safe to re-run: amounts are recomputed from live state, a strategy at zero is skipped, and an
# interrupted run leaves at most one withdrawal on the signer (the script says which).
#
# Every wei value is handled in Python. Bash `(( ))` is 64-bit signed and FLR budgets exceed 2^63.

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
cd "$PROJECT_ROOT"

OLD_PAYMASTER=0xBdf571ce14e228B370Bf6B4e5fd4cD19013e7Ef9
NEW_PAYMASTER=0xC4391FB17be1141dc160d41746494c4d893CcAB6
ENTRYPOINT=0x0000000071727De22E5E9d8BAf0edAc6f37da032
PAYMASTER_ADMIN=0x22BC97cFac64D6d9BCaDF5dC36e4D01Db9e929c5
FUNDING_ROLE=0x39b2bc593170a470d7d1acf171dc293a49be46c39f27a26e75cbfe9e17828cca
BUDGET_SIG='getStrategyBudget(address)((uint256,uint256,uint128,bool))'

ACCOUNT="${ACCOUNT:-v2-deployer}"
RETAIN_PCT="${RETAIN_PCT:-0}"
CONFIRM="${CONFIRM:-}"
EXCLUDE="${EXCLUDE:-}"
FORCE="${FORCE:-}"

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
uint()    { sed 's/\[.*//' | tr -d ' '; }                       # strip cast's "123 [1.23e2]" annotation
fmt_eth() { py "print('%.6f' % (int('$1') / 1e18))"; }
wei_gt_zero() { py "import sys; sys.exit(0 if int('$1') > 0 else 1)"; }
keep_pct()    { py "print(int('$1') * (100 - int('$RETAIN_PCT')) // 100)"; }

# NETWORK, not CHAIN: Foundry reads CHAIN from the environment as `--chain` and rejects our names.
NETWORK="$(lower "${NETWORK:-${CHAIN:-}}")"
unset CHAIN
[[ -n "$NETWORK" ]] || die "NETWORK is required: a chain name or 'all'. Chains: $(printf '%s ' "${CHAINS[@]%%:*}")"
[[ "$RETAIN_PCT" =~ ^[0-9]+$ ]] && (( RETAIN_PCT <= 100 )) || die "RETAIN_PCT must be an integer 0-100"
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

# A FAILED READ IS NOT A ZERO BALANCE: an empty result would be treated as "nothing to migrate".
budget_balance() {  # <paymaster> <strategy>
    local raw
    # cast's error text embeds the RPC URL (and its API key), so it is not printed.
    raw="$(cast call "$1" "$BUDGET_SIG" "$2" "${R[@]}" 2>/dev/null)" \
        || die "could not read the budget of $2 on $1 (RPC error; details hidden because they contain the RPC URL)"
    printf '%s' "$raw" | tr -d '()' | cut -d, -f1 | uint
}
ep_deposit() { cast call "$ENTRYPOINT" 'balanceOf(address)(uint256)' "$1" "${R[@]}" | uint; }

# A load-balanced RPC can serve a stale view straight after a send, so wait for the state to move.
await_change() {  # <command printing a value> <value before>
    local i
    for i in $(seq 1 30); do
        [[ "$(eval "$1")" != "$2" ]] && return 0
        sleep 2
    done
    return 1
}

migrate_chain() {  # <name> <chainId> <rpcVar> <native> <explicit:yes|no>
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
    [[ "$(cast code "$NEW_PAYMASTER" "${R[@]}")" != "0x" ]] || die "no code at the v8 paymaster on $name"
    [[ "$(cast call "$NEW_PAYMASTER" 'VERSION()(uint256)' "${R[@]}" | uint)" == "8" ]] \
        || die "$NEW_PAYMASTER on $name is not VERSION 8"
    local p ep
    for p in "$OLD_PAYMASTER" "$NEW_PAYMASTER"; do
        ep="$(cast call "$p" 'entryPoint()(address)' "${R[@]}")"
        [[ "$(lower "$ep")" == "$(lower "$ENTRYPOINT")" ]] || die "$p uses EntryPoint $ep, expected $ENTRYPOINT"
    done
    local agg agg_new
    agg="$(cast call "$OLD_PAYMASTER" 'SUPER_VAULT_AGGREGATOR()(address)' "${R[@]}")"
    agg_new="$(cast call "$NEW_PAYMASTER" 'SUPER_VAULT_AGGREGATOR()(address)' "${R[@]}")"
    [[ "$agg" == "$agg_new" ]] || die "the paymasters use different aggregators ($agg vs $agg_new)"
    # A paused v8 would accept funds that no UserOp can spend.
    [[ "$(cast call "$NEW_PAYMASTER" 'globalPaused()(bool)' "${R[@]}")" == "false" ]] \
        || die "the v8 paymaster on $name is globalPaused; funding it would strand the $native"

    # ----- plan -----
    local deposit allocated
    deposit="$(ep_deposit "$OLD_PAYMASTER")"
    allocated="$(cast call "$OLD_PAYMASTER" 'totalAllocated()(uint256)' "${R[@]}" | uint)"
    if ! wei_gt_zero "$deposit"; then
        ok "v7 EntryPoint deposit is zero on $name; nothing to move (v7 totalAllocated: $allocated wei)"
        SUMMARY+=("$name: nothing to move (v7 deposit 0, totalAllocated $(fmt_eth "$allocated") $native)"); return 0
    fi

    local strategies=()
    mapfile -t strategies < <(
        cast call "$agg" 'getAllSuperVaultStrategies()(address[])' "${R[@]}" \
            | tr -d '[]' | tr ',' '\n' | tr -d ' ' | grep -E '^0x[0-9a-fA-F]{40}$' || true
    )
    (( ${#strategies[@]} > 0 )) || die "the aggregator on $name returned no strategies"
    info "${#strategies[@]} strategies registered; reading v7 budgets"

    local balances s b excluded
    balances="$(mktemp)"
    excluded=",$(lower "$EXCLUDE"),"
    for s in "${strategies[@]}"; do
        if [[ "$excluded" == *",$(lower "$s"),"* ]]; then warn "excluded: $s"; continue; fi
        b="$(budget_balance "$OLD_PAYMASTER" "$s")"
        [[ -n "$b" && "$b" != "0" ]] && echo "$s $b" >> "$balances"
    done
    if [[ ! -s "$balances" ]]; then
        rm -f "$balances"
        warn "no listed strategy holds a v7 budget on $name, but the deposit is $deposit wei"
        SUMMARY+=("$name: deposit $(fmt_eth "$deposit") $native with no strategy budget; not moved"); return 0
    fi

    # plan lines: <strategy> <v7 balance> <withdraw amount>; pro rata when the deposit is short
    local plan total_bal total_move
    plan="$(mktemp)"
    py "
rows = [l.split() for l in open('$balances')]
dep = int('$deposit'); total = sum(int(b) for _, b in rows)
with open('$plan', 'w') as f:
    for s, b in rows:
        amt = int(b) if dep >= total else int(b) * dep // total
        f.write('%s %s %d\n' % (s, b, amt))
"
    rm -f "$balances"
    total_bal="$(py "print(sum(int(l.split()[1]) for l in open('$plan')))")"
    total_move="$(py "print(sum(int(l.split()[2]) for l in open('$plan')))")"
    local count; count="$(wc -l < "$plan" | tr -d ' ')"

    echo
    printf '%-44s %24s %24s\n' "STRATEGY" "v7 BALANCE (wei)" "MOVE (wei)"
    while read -r s b a; do printf '%-44s %24s %24s\n' "$s" "$b" "$a"; done < "$plan"
    printf '%-44s %24s %24s\n' "TOTAL ($count strategies)" "$total_bal" "$total_move"
    echo
    echo "  v7 EntryPoint deposit : $deposit wei ($(fmt_eth "$deposit") $native)"
    echo "  v7 totalAllocated     : $allocated wei ($(fmt_eth "$allocated") $native)"
    echo "  moved to v8           : $(keep_pct "$total_move") wei ($(fmt_eth "$(keep_pct "$total_move")") $native), ${RETAIN_PCT}% retained"
    if py "import sys; sys.exit(0 if int('$deposit') < int('$total_bal') else 1)"; then
        warn "v7 deposit is SHORT of the budgets by $(fmt_eth "$(py "print(int('$total_bal') - int('$deposit'))")") $native:"
        warn "each strategy gets its pro-rata share; the rest stays as an unbacked balance on v7."
    fi
    if [[ "$total_bal" != "$allocated" ]]; then
        warn "listed budgets ($total_bal) differ from totalAllocated ($allocated): some budget is held by"
        warn "a strategy this run does not cover (excluded, or not listed by the aggregator)."
    fi

    # ----- role and gas -----
    [[ "$(cast call "$OLD_PAYMASTER" 'hasRole(bytes32,address)(bool)' "$FUNDING_ROLE" "$SIGNER" "${R[@]}")" == "true" ]] \
        || die "$SIGNER does not hold FUNDING_ROLE on the v7 paymaster on $name; every withdraw would revert"
    local gas_price signer_bal gas_cost
    gas_price="$(cast gas-price "${R[@]}")"
    signer_bal="$(cast balance "$SIGNER" "${R[@]}")"
    # ~120k withdraw + ~150k fund per strategy, 30% price headroom.
    gas_cost="$(py "print(270000 * $count * int('$gas_price') * 130 // 100)")"
    echo "  est. gas cost         : $gas_cost wei ($(fmt_eth "$gas_cost") $native) for $((count * 2)) transactions"
    echo "  signer balance        : $signer_bal wei ($(fmt_eth "$signer_bal") $native)"
    if py "import sys; sys.exit(0 if int('$gas_cost') >= int('$total_move') else 1)" && [[ "$FORCE" != "yes" ]]; then
        rm -f "$plan"
        warn "moving $(fmt_eth "$total_move") $native would cost about $(fmt_eth "$gas_cost") in gas; skipping $name (FORCE=yes to override)"
        SUMMARY+=("$name: skipped, $(fmt_eth "$total_move") $native is worth less than the gas"); return 0
    fi
    py "import sys; sys.exit(0 if int('$signer_bal') >= int('$gas_cost') else 1)" \
        || die "signer holds $(fmt_eth "$signer_bal") $native on $name but needs about $(fmt_eth "$gas_cost") for gas"

    if [[ "$CONFIRM" != "yes" ]]; then
        rm -f "$plan"
        SUMMARY+=("$name: DRY RUN, would move $(fmt_eth "$(keep_pct "$total_move")") $native across $count strategies")
        return 0
    fi

    # ----- execute -----
    local send=(--account "$ACCOUNT" --password "$PW" "${R[@]}")
    local i=0 cur dep_now amt fund before moved=0
    # Plan is read on FD 3 so nothing inside the loop can eat its remaining lines from stdin.
    while read -r -u 3 s b amt; do
        i=$((i + 1))
        echo
        echo "---------- [$i/$count] $s ----------"
        cur="$(budget_balance "$OLD_PAYMASTER" "$s")"
        dep_now="$(ep_deposit "$OLD_PAYMASTER")"
        # Never ask for more than the live balance or the live deposit.
        amt="$(py "print(min(int('$amt'), int('$cur'), int('$dep_now')))")"
        if ! wei_gt_zero "$amt"; then info "nothing withdrawable, skipping"; continue; fi
        fund="$(keep_pct "$amt")"

        cast call "$OLD_PAYMASTER" 'withdrawStrategyFunds(address,address,uint256)' "$s" "$SIGNER" "$amt" \
            --from "$SIGNER" "${R[@]}" >/dev/null || die "withdraw simulation reverted for $s; nothing sent"
        info "withdrawing $amt wei from v7"
        cast send "$OLD_PAYMASTER" 'withdrawStrategyFunds(address,address,uint256)' "$s" "$SIGNER" "$amt" "${send[@]}" >/dev/null
        await_change "budget_balance $OLD_PAYMASTER $s" "$cur" \
            || die "withdraw sent but the v7 budget of $s did not move; stopping"
        ok "withdrew $amt wei to the signer"

        if ! wei_gt_zero "$fund"; then warn "nothing to forward for $s"; continue; fi
        cast call "$NEW_PAYMASTER" 'fundStrategy(address)' "$s" --value "$fund" --from "$SIGNER" "${R[@]}" >/dev/null \
            || die "fundStrategy simulation reverted for $s; $amt wei withdrawn for it is on $SIGNER"
        before="$(budget_balance "$NEW_PAYMASTER" "$s")"
        info "funding $fund wei on v8"
        cast send "$NEW_PAYMASTER" 'fundStrategy(address)' "$s" --value "$fund" "${send[@]}" >/dev/null
        await_change "budget_balance $NEW_PAYMASTER $s" "$before" \
            || die "fundStrategy sent but the v8 budget of $s did not move; $amt wei withdrawn for it may be on $SIGNER"
        ok "v8 budget $before -> $(budget_balance "$NEW_PAYMASTER" "$s")"
        moved="$(py "print(int('$moved') + int('$fund'))")"
    done 3< "$plan"
    rm -f "$plan"

    echo
    echo "  v7 deposit / totalAllocated : $(ep_deposit "$OLD_PAYMASTER") / $(cast call "$OLD_PAYMASTER" 'totalAllocated()(uint256)' "${R[@]}" | uint)"
    echo "  v8 deposit / totalAllocated : $(ep_deposit "$NEW_PAYMASTER") / $(cast call "$NEW_PAYMASTER" 'totalAllocated()(uint256)' "${R[@]}" | uint)"
    SUMMARY+=("$name: moved $(fmt_eth "$moved") $native to v8")
}

# ===== run =====
FOUND=no
for entry in "${CHAINS[@]}"; do
    IFS=: read -r c_name c_id c_rpc c_native <<< "$entry"
    if [[ "$NETWORK" == "all" ]]; then
        FOUND=yes; migrate_chain "$c_name" "$c_id" "$c_rpc" "$c_native" no
    elif [[ "$NETWORK" == "$c_name" ]]; then
        FOUND=yes; migrate_chain "$c_name" "$c_id" "$c_rpc" "$c_native" yes
    fi
done
[[ "$FOUND" == "yes" ]] || die "unknown network '$NETWORK'. Chains: $(printf '%s ' "${CHAINS[@]%%:*}")or all"

echo
echo "================================ SUMMARY ================================"
for line in "${SUMMARY[@]:-}"; do [[ -n "$line" ]] && echo "  $line"; done
if (( ${#SKIPPED[@]} > 0 )); then
    warn "not checked: ${SKIPPED[*]}"
fi
[[ "$CONFIRM" == "yes" ]] || warn "DRY RUN. Nothing was sent."
