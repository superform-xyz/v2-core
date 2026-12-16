#!/usr/bin/env python3
"""Check which prod hooks are registered in SuperGovernor on every SuperVault chain.

For each chain below, reads the hooks deployed in `script/output/prod/<chainId>/*-latest.json` (every entry whose
name ends in `Hook`) and compares them with `SuperGovernor.getRegisteredHooks()` on that chain.

Fails (exit 1) only on an INCONSISTENCY: a hook that is registered on at least one chain but NOT registered on
another chain where it is also deployed. Everything else is reported, never fatal:
  - hooks deployed but registered on no chain at all (e.g. superseded versions never registered)
  - registered addresses that are not the current deployment of any hook in the output (stale registrations)
  - chains that could not be queried (missing RPC, RPC error) — they are SKIPPED and excluded from the rule

Usage:
  python3 script/run/tooling/check_hook_registration.py [--summary FILE] [--json FILE]

RPCs come from env vars (see CHAINS). An unset or empty var falls back to the public RPC when one is listed.
Writes a Markdown report to stdout, and also to --summary (e.g. $GITHUB_STEP_SUMMARY) when given.
Standard library only.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import sys
import unicodedata
import urllib.request
from dataclasses import dataclass, field

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
OUTPUT_DIR = os.path.join(REPO_ROOT, "script", "output", "prod")

# SuperGovernor addresses come from v2-periphery `script/output/prod/<chainId>/*-latest.json`.
# Keep this list in sync with the chains v2-periphery deploys SuperVaults to.
SUPER_GOVERNOR = "0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4"


@dataclass(frozen=True)
class Chain:
    chain_id: int
    name: str
    rpc_env: str
    public_rpc: str | None = None
    super_governor: str = SUPER_GOVERNOR


CHAINS = [
    Chain(1, "Ethereum", "ETHEREUM_RPC_URL"),
    Chain(8453, "Base", "BASE_RPC_URL"),
    Chain(56, "BNB", "BSC_RPC_URL", "https://bsc-dataseed.binance.org"),
    Chain(14, "Flare", "FLARE_RPC_URL", "https://flare-api.flare.network/ext/C/rpc"),
    Chain(747474, "Katana", "KATANA_RPC_URL", "https://rpc.katana.network"),
    Chain(999, "HyperEVM", "HYPEREVM_RPC_URL", "https://rpc.hyperliquid.xyz/evm"),
    Chain(5042, "Arc", "ARC_RPC_URL"),
    Chain(4663, "Robinhood", "RH_RPC_URL"),
]

GET_REGISTERED_HOOKS = "0x841b0175"  # getRegisteredHooks()


@dataclass
class ChainResult:
    chain: Chain
    deployed: dict[str, str] = field(default_factory=dict)  # hook name -> lowercase address
    registered: set[str] = field(default_factory=set)  # lowercase addresses
    error: str | None = None

    @property
    def ok(self) -> bool:
        return self.error is None


def _rpc(url: str, method: str, params: list) -> object:
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json", "User-Agent": "hook-registration-check"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        payload = json.load(resp)
    if "error" in payload:
        raise RuntimeError(payload["error"].get("message", str(payload["error"])))
    return payload["result"]


def _decode_address_array(hexdata: str) -> list[str]:
    data = bytes.fromhex(hexdata[2:] if hexdata.startswith("0x") else hexdata)
    if len(data) < 64:
        raise ValueError("return data too short for address[]")
    offset = int.from_bytes(data[0:32], "big")
    length = int.from_bytes(data[offset : offset + 32], "big")
    start = offset + 32
    if len(data) < start + 32 * length:
        raise ValueError("return data truncated")
    return ["0x" + data[start + 32 * i + 12 : start + 32 * (i + 1)].hex() for i in range(length)]


def _load_deployed(chain_id: int) -> dict[str, str]:
    files = glob.glob(os.path.join(OUTPUT_DIR, str(chain_id), "*-latest.json"))
    if len(files) != 1:
        raise FileNotFoundError(f"expected one *-latest.json in script/output/prod/{chain_id}, found {len(files)}")
    with open(files[0]) as fh:
        data = json.load(fh)
    return {k: v.lower() for k, v in data.items() if k.endswith("Hook") and isinstance(v, str) and v.startswith("0x")}


def query_chain(chain: Chain) -> ChainResult:
    result = ChainResult(chain)
    try:
        result.deployed = _load_deployed(chain.chain_id)
    except (OSError, ValueError) as exc:
        result.error = f"deployment output: {exc}"
        return result

    url = (os.environ.get(chain.rpc_env) or "").strip() or chain.public_rpc
    if not url:
        result.error = f"no RPC (set {chain.rpc_env})"
        return result
    try:
        actual_id = int(_rpc(url, "eth_chainId", []), 16)
        if actual_id != chain.chain_id:
            raise RuntimeError(f"RPC is chain {actual_id}, expected {chain.chain_id}")
        if _rpc(url, "eth_getCode", [chain.super_governor, "latest"]) in ("0x", "0x0", None):
            raise RuntimeError(f"no code at SuperGovernor {chain.super_governor}")
        raw = _rpc(url, "eth_call", [{"to": chain.super_governor, "data": GET_REGISTERED_HOOKS}, "latest"])
        result.registered = {a.lower() for a in _decode_address_array(raw)}
    except Exception as exc:  # network errors, bad responses: skip the chain, report it
        result.error = f"RPC: {type(exc).__name__}: {exc}"
    return result


def analyse(results: list[ChainResult]) -> tuple[list[dict], list[str], dict[int, list[str]]]:
    """Returns (inconsistencies, unregistered-everywhere hook names, stale registrations per chain)."""
    live = [r for r in results if r.ok]
    names = sorted({n for r in live for n in r.deployed})
    inconsistencies, nowhere = [], []
    for name in names:
        deployed_on = [r for r in live if name in r.deployed]
        registered_on = [r for r in deployed_on if r.deployed[name] in r.registered]
        if not registered_on:
            nowhere.append(name)
        elif len(registered_on) < len(deployed_on):
            missing = [r for r in deployed_on if r not in registered_on]
            inconsistencies.append(
                {
                    "hook": name,
                    "registered_on": [r.chain.name for r in registered_on],
                    "missing_on": [(r.chain.name, r.deployed[name]) for r in missing],
                }
            )
    stale = {}
    for r in live:
        current = set(r.deployed.values())
        extra = sorted(a for a in r.registered if a not in current)
        if extra:
            stale[r.chain.chain_id] = extra
    return inconsistencies, nowhere, stale


SHORT = {1: "ETH", 8453: "BASE", 56: "BNB", 14: "FLR", 747474: "KAT", 999: "HYPE", 5042: "ARC", 4663: "RH"}
LEGEND = "`yes` registered, `NO` deployed but not registered, `-` not deployed, `?` chain skipped"


def _short(addr: str) -> str:
    return f"{addr[:6]}..{addr[-4:]}"


def _cell(r: ChainResult, name: str) -> str:
    if name not in r.deployed:
        return "-"
    if not r.ok:
        return "?"
    return "yes" if r.deployed[name] in r.registered else "NO"


def _matrix(results: list[ChainResult], names: list[str]) -> list[str]:
    """One row per hook, one narrow column per chain. The address column is shown once when it is the same everywhere."""
    out = [
        "| Hook | Address | " + " | ".join(SHORT.get(r.chain.chain_id, r.chain.name) for r in results) + " |",
        "|---|---|" + ":-:|" * len(results),
    ]
    for name in names:
        addrs = {r.deployed[name] for r in results if name in r.deployed}
        addr = f"`{_short(next(iter(addrs)))}`" if len(addrs) == 1 else "differs per chain"
        out.append(f"| `{name}` | {addr} | " + " | ".join(_cell(r, name) for r in results) + " |")
    return out


def _width(text: str) -> int:
    """Monospace display width: emoji such as ✅ and ❌ take two columns, variation selectors none."""
    return sum(0 if unicodedata.combining(ch) or ch == "\ufe0f" else 2 if unicodedata.east_asian_width(ch) in "WF" else 1 for ch in text)


def _align_tables(lines: list[str]) -> list[str]:
    """Pads every Markdown table so its columns line up in the raw text too (logs, plain editors)."""
    out, block = [], []

    def flush() -> None:
        if not block:
            return
        rows = [[c.strip() for c in line.strip()[1:-1].split("|")] for line in block]
        sep = rows[1]
        widths = [max(3, *(_width(r[i]) for j, r in enumerate(rows) if j != 1)) for i in range(len(sep))]
        for j, r in enumerate(rows):
            if j == 1:
                cells = []
                for c, w in zip(sep, widths):
                    left, right = c.startswith(":"), c.endswith(":")
                    cells.append((":" if left else "-") + "-" * (w - 2) + (":" if right else "-"))
            else:
                cells = []
                for c, w, a in zip(r, widths, sep):
                    pad = w - _width(c)
                    if a.startswith(":") and a.endswith(":"):
                        cells.append(" " * (pad // 2) + c + " " * (pad - pad // 2))
                    elif a.endswith(":"):
                        cells.append(" " * pad + c)
                    else:
                        cells.append(c + " " * pad)
            out.append("| " + " | ".join(cells) + " |")
        block.clear()

    for line in lines:
        if line.startswith("|"):
            block.append(line)
        else:
            flush()
            out.append(line)
    flush()
    return out


def render(results: list[ChainResult], inconsistencies, nowhere, stale) -> str:
    to_decide = {i["hook"] for i in inconsistencies}
    skipped = [r for r in results if not r.ok]

    out = ["# Hook registration in prod SuperGovernor", ""]
    if inconsistencies:
        out.append(f"**{len(inconsistencies)} hooks need a decision**: registered on some chains but not on others where they are deployed.")
    else:
        out.append("**No inconsistencies.** Every hook registered on one chain is registered everywhere it is deployed.")
    if skipped:
        out.append("")
        out.append("Skipped: " + "; ".join(f"{r.chain.name}: {r.error}" for r in skipped))
    out.append("")

    # 1. Overview
    out += [
        "## Overview",
        "",
        "| Chain | Deployed | Registered | Not registered | Of which need a decision | Old addresses still registered |",
        "|---|--:|--:|--:|--:|--:|",
    ]
    for r in results:
        label = f"{r.chain.name} ({r.chain.chain_id})"
        if not r.ok:
            out.append(f"| {label} | {len(r.deployed) or '-'} | skipped | | | |")
            continue
        missing = [n for n, a in r.deployed.items() if a not in r.registered]
        out.append(
            f"| {label} | {len(r.deployed)} | {len(r.deployed) - len(missing)} | {len(missing)} | "
            f"{sum(1 for n in missing if n in to_decide)} | {len(stale.get(r.chain.chain_id, []))} |"
        )
    out.append("")

    # 2. The hooks that fail the check, as a compact matrix
    if inconsistencies:
        out += [f"## Needs a decision ({len(inconsistencies)})", "", LEGEND, ""]
        out += _matrix(results, sorted(to_decide))
        out.append("")

        # 3. Per chain: exactly what to register to make it consistent, full addresses
        out += ["## To register, per chain", "", "Only the hooks above. Full addresses, ready for `registerHook`.", ""]
        for r in results:
            if not r.ok:
                continue
            rows = sorted((n, a) for n, a in r.deployed.items() if n in to_decide and a not in r.registered)
            if not rows:
                continue
            out.append(f"<details><summary><b>{r.chain.name} ({r.chain.chain_id})</b>: {len(rows)} hooks</summary>\n")
            out += ["| Hook | Address |", "|---|---|"] + [f"| `{n}` | `{a}` |" for n, a in rows]
            out.append("\n</details>\n")

    # 4. Everything else, collapsed
    out += ["## Reference", ""]
    all_names = sorted({n for r in results for n in r.deployed})
    out.append(f"<details><summary>All deployed hooks ({len(all_names)}), every chain</summary>\n")
    out += [LEGEND, ""] + _matrix(results, all_names)
    out.append("\n</details>\n")

    out.append(f"<details><summary>Deployed but registered on no chain ({len(nowhere)})</summary>\n")
    out += _matrix(results, nowhere) if nowhere else ["None."]
    out.append("\n</details>\n")

    names = {r.chain.chain_id: r.chain.name for r in results}
    total_stale = sum(len(v) for v in stale.values())
    out.append(f"<details><summary>Old addresses still registered ({total_stale}): not the current deployment of any hook</summary>\n")
    for cid, addrs in stale.items():
        out.append(f"**{names[cid]} ({cid})**, {len(addrs)}:\n")
        out += [f"- `{a}`" for a in addrs]
        out.append("")
    if not stale:
        out.append("None.")
    out.append("\n</details>")
    return "\n".join(_align_tables(out)) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--summary", help="also append the Markdown report to this file (e.g. $GITHUB_STEP_SUMMARY)")
    parser.add_argument("--json", help="write the raw result as JSON to this file")
    args = parser.parse_args()

    results = [query_chain(c) for c in CHAINS]
    inconsistencies, nowhere, stale = analyse(results)
    report = render(results, inconsistencies, nowhere, stale)

    sys.stdout.write(report)
    if args.summary:
        with open(args.summary, "a") as fh:
            fh.write(report)
    if args.json:
        with open(args.json, "w") as fh:
            json.dump(
                {
                    "chains": {
                        r.chain.chain_id: {"name": r.chain.name, "error": r.error, "deployed": r.deployed, "registered": sorted(r.registered)}
                        for r in results
                    },
                    "inconsistencies": inconsistencies,
                    "registered_nowhere": nowhere,
                    "stale_registrations": stale,
                },
                fh,
                indent=2,
            )

    for r in results:
        if not r.ok:
            print(f"::warning::{r.chain.name} ({r.chain.chain_id}) skipped: {r.error}", file=sys.stderr)
    if inconsistencies:
        print(f"::error::{len(inconsistencies)} hook(s) registered on some chains but not on others where deployed", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
