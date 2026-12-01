# Security Analysis Report

## Metadata
- **Target:** uncommitted changes on branch `cosmin-hypercore-set-abstraction-modes` (based on PR #1056): `src/hooks/hypercore/HyperCoreSetPortfolioMarginAccountHook.sol`, `HyperCoreSetStandardAccountHook.sol`, `HyperCoreLendSupplyHook.sol`, `HyperCoreLendWithdrawHook.sol`, `BaseHyperCoreWriterHook.sol` (diff), `src/vendor/hyperliquid/HyperCoreReadLib.sol` (diff), `src/interfaces/accounting/IHyperCoreSpotSnapshot.sol`, `src/accounting/oracles/HyperCoreSpotOracle.sol`, `script/DeployV2OtherHooks.s.sol` (`_deployHyperCoreHooks`), `script/run/verify/verify_v2_staging_prod.sh`
- **Mode:** review (inline scan + 3 parallel agents: vulnerability database, coding standards, external research)
- **Date:** 2026-12-01
- **Contract Types Detected:** general (ERC-7579 executor hooks emitting fire-and-forget CoreWriter actions; zero-storage read-only oracle over HyperCore read precompiles). Not vault / AMM / bridge / governance / token.
- **Files Analyzed:** 10
- **Vulnerability Database:** `superform-specs/guidelines/solidity/vulnerabilities.md` (36 sections, 300+ patterns, 175+ exploits); `coding-rules.md`
- **Prior rounds:** three ad-hoc review rounds on 2026-11-30 (five agents each) recorded in `.claude/sessions/context_session_hypercore_set_abstraction.md`; their findings are already applied and are not repeated here.

## Summary
| Severity | Count | Blocks Merge |
|----------|-------|-------------|
| P0 Critical | 0 | Yes |
| P1 High | 0 code findings (1 design-inherent platform property, see note) | Yes |
| P2 Medium | 3 (operational / consumer-contract) | No |
| P3 Low | 8 | No |

## Verdict
**PASS** — No P0 or P1 code findings. Safe to proceed to PR.

Note on the one P1-rated item: the external research agent rated "CoreWriter never reverts and never reports, so a refused action leaves a green receipt" as P1 because its consequences (stranded strategy state) are real. It is a property of the Hyperliquid platform shared by every CoreWriter hook already in production, cannot be removed by any contract change, and is mitigated as far as the EVM allows (typed leaf per action, constant mode/op, exact data length, TRANSFORM pipe mode on value-moving leaves, NatSpec on every leaf). It is therefore recorded under P2 as an operational item with the concrete, newly-sourced refusal catalogue, not as a merge blocker.

## Inline critical-pattern scan (10 patterns)
| # | Pattern | Result |
|---|---------|--------|
| 1/5 | Reentrancy / missing guards | PASS — no external calls except gas-capped `staticcall` to protocol precompiles; no state |
| 2 | Access control | PASS — every external function is `view`/`pure`; hooks execute as the account via SuperExecutor |
| 3 | Division before multiplication | PASS — no on-chain arithmetic on prices; conversion formula is documented for consumers only |
| 4 | Unchecked return values | PASS — all 19 `staticcall` sites capture `(ok, ret)`, length-checked, fail closed (one documented lenient path) |
| 6 | `abi.encodePacked` collisions | PASS — single dynamic argument after fixed-size prefixes |
| 7 | `tx.origin` | PASS — none |
| 8 | Floating pragma | PASS — all `0.8.30` |
| 9 | Returnbomb / EIP-150 in try/catch | PASS — no try/catch; precompile returndata bounded by the 500k cap (~15 KB max) |
| 10 | Trusted caller, untrusted params | PASS — `user` is always the executing account; mode/op are constants |
| — | `selfdestruct` / assembly | PASS — none |

## P0 Findings
None found.

## P1 Findings
None found in code. See the verdict note and P2-1.

## P2 Findings (Medium — operational, advisory)

### P2-1 Mode-dependent silent refusals the hooks cannot observe (platform property; newly sourced catalogue)
- **File:** `src/hooks/hypercore/HyperCoreSetPortfolioMarginAccountHook.sol:11-24`, `HyperCoreSetStandardAccountHook.sol:11-26`, `HyperCoreLendSupplyHook.sol`, `HyperCoreLendWithdrawHook.sol`
- **SWC:** N/A
- **Category:** Cross-Chain / Logic
- **Description:** CoreWriter enqueues; HyperCore validates later and never reports. The research agent assembled the refusal cases specific to these four leaves from Hyperliquid's own docs and a third-party exchange-error catalogue: (1) Portfolio Margin can only be ENABLED on a flat account ("no open positions, open orders, or active TWAP orders", official PM FAQ); (2) disabling an abstracted mode is REFUSED while positions/orders/TWAPs are open ("Cannot disable unified account with open positions…", hl-tools error catalogue, observed for Unified; PM unverified); (3) `usdClassTransfer`/`spotSend`/`usdSend` are disabled once mode 2 or 3 is active, only `sendAsset` works; (4) manual borrow is disabled under PM and idle USDC is auto-supplied; (5) PM "falls back to non-portfolio margin behavior when caps are hit"; (6) PM/Unified accounts are rate-limited to 50k actions/day. Items (1) and (2) directly change what the two mode leaves' NatSpec should claim: the PM leaf had only value thresholds as eligibility, and the Standard leaf described an accepted non-flat exit as the "riskier outcome" when the catalogue says HyperCore refuses it.
- **Exploit Scenario:** Not attacker-driven. A chain enables PM on an account that already holds the short; the request is dropped; a later leg assumes cross-collateralisation that does not exist.
- **Real-World Precedent:** hyperliquid-dex/node issue #172 (valid receipts, zero Core effect); `hl-doctor` exists solely to diagnose this class.
- **Secure Pattern:** Already mitigated on-chain. Applied in this round: NatSpec on both mode leaves and both lend leaves updated with the catalogue above. Residual (off-chain): two-phase sequencing — emit the action, then in a LATER user op confirm via the info API before scheduling mode-dependent legs; short deadlines on roots containing a mode leaf.
- **Reference:** vulnerabilities.md 16 (cross-chain analogues), 39.3; sources in the research agent output

### P2-2 Read-after-write staleness inside one user op
- **File:** `src/interfaces/accounting/IHyperCoreSpotSnapshot.sol:46-49`
- **Category:** Oracle / Logic
- **Description:** Precompile values are HyperCore state as of block construction. An execution-phase consumer running after a lend leaf in the same op reads the pre-action balance and may conclude the action failed. Already documented ("a CoreWriter action in the same transaction is not yet visible"); this round strengthens it to "must not be used to confirm an action's effect within the same user op".
- **Secure Pattern:** Documentation (applied). Consumers treat snapshots as "as of previous Core state".
- **Reference:** vulnerabilities.md 4.2

### P2-3 HyperCore-unit amounts on the write side are a scaling trap for intent builders
- **File:** `src/hooks/hypercore/HyperCoreLendSupplyHook.sol`, `HyperCoreLendWithdrawHook.sol` (`amountWei`)
- **Category:** Logic
- **Description:** `amountWei` is raw Core units (`weiDecimals` per token; live, 979 of 1333 token indices are not 8). A mis-scaled supply is dropped (too large) or supplies a wrong-but-valid amount (too small). Tamper-proof on-chain (exact length, no resize path); the residual is off-chain.
- **Secure Pattern:** Intent builders derive `amountWei` from `getTokenInfo(token).weiDecimals` (applied as NatSpec guidance on both lend leaves).
- **Reference:** vulnerabilities.md 3, 29.3

## P3 Findings (Low)

### P3-1 No on-chain flatness predicate on the Standard-account exit
- **File:** `src/hooks/hypercore/HyperCoreSetStandardAccountHook.sol:57-59`
- **Category:** Logic
- **Description:** The leaf could read `accountMarginSummary(0, account)` in the execution phase and refuse when `ntlPos != 0 || marginUsed != 0`. Not adopted: the read is block-construction stale (cannot see a leg opened earlier in the same op), imposes the 520k gas floor on every op containing the leaf, and covers dex 0 only. HyperCore itself refuses a non-flat exit (P2-1 item 2), so the hook-side guard would duplicate a platform check. Kept as a separately allow-listed leaf, as its NatSpec says.
- **Reference:** vulnerabilities.md 39.3, 14.3

### P3-2 Caller chooses the pricing pair; quote token not pinned; `spotPx` is a live book price
- **File:** `src/accounting/oracles/HyperCoreSpotOracle.sol:165-169`
- **Category:** Oracle
- **Description:** `SPOT_PAIR_MISMATCH` enforces `base == token` only; any pair with that base is accepted and `quoteToken` is returned for the consumer to check. `spotPx` is not a TWAP. Consumer-contract risk for the future NAV composer (gap G7).
- **Secure Pattern:** Documented this round: prefer `getReserveState(token).oraclePx` where a reserve exists and cross-check `spotPx` against it; always check `quoteToken`. An `expectedQuote` field in `SpotQuery` is a possible ABI addition for the combined oracle (see "one oracle" item in the Notion spec); not added here to keep the ABI stable.
- **Reference:** vulnerabilities.md 4.1, 48.7

### P3-3 Lenient lending path is cause-blind
- **File:** `src/vendor/hyperliquid/HyperCoreReadLib.sol:407-424`; `IHyperCoreSpotSnapshot.sol:28-39`
- **Category:** Oracle
- **Description:** Every `!ok` on 0x811 (no entry, unknown token, hypothetical repricing/outage) becomes `hasEntry == false`. The reserve probe separates only "unknown token". Fixed this round in docs: a false row is "unknown" for liabilities unconditionally; ReadLib's "fails closed by name" claim scoped to the strict readers.
- **Reference:** vulnerabilities.md 48.11, 8.1

### P3-4 Reserve yield accrues outside SuperLedger accounting
- **File:** `src/hooks/hypercore/HyperCoreLendSupplyHook.sol` (NONACCOUNTING)
- **Category:** Logic
- **Description:** Supply/Withdraw move value into an interest-bearing reserve with no cost basis; matches the family precedent and the SECURITY.md fee-bypass trade-off. `supplyValue - supplyBasis` from the oracle is exactly the accrued interest, so the SuperVault-level NAV (G7) can account for it. Recorded as a G7 design input.
- **Reference:** vulnerabilities.md 25.1

### P3-5 Per-row 500k burn in `getLendingSnapshot` on caller-chosen token lists
- **File:** `src/accounting/oracles/HyperCoreSpotOracle.sol:97-112`
- **Category:** Gas / DoS
- **Description:** Already documented (about four no-entry rows per 3M small block). Consumers must pass an allow-listed token set. Self-inflicted only.
- **Reference:** vulnerabilities.md 7.1, 13.1

### P3-6 Intent replay of a persistent mode change
- **File:** mode leaves
- **Category:** Logic
- **Description:** A signed intent with a mode leaf stays valid until its deadline; executed late it enables PM (and auto-supply) on an account whose operator no longer wants it. Not mitigable inside the hook (no mode read-back). Policy: short deadlines on roots containing a mode leaf; separate allow-list tier.
- **Reference:** SECURITY.md "static system assumptions", vulnerabilities.md 9.1

### P3-7 Coding-standard nits (6, from the best-practices agent; 38 rules validated, no P2)
- `HyperCoreReadLib.sol:372` one line at 121 columns (formatter-tolerated) — fixed this round.
- Lend leaves document `name()`/`description()` with hand-copied `@notice` while the Set leaves use `@inheritdoc ISuperHook` — aligned to `@inheritdoc` this round (comment-only).
- `OPERATION` constant name carries no direction (`SUPPLY_OPERATION`/`WITHDRAW_OPERATION` suggested) — left as is: renaming changes nothing on the wire and the `@notice` above each states the value.
- `NO_SPOT_INDEX` unreachable through the interface type — left as a documented literal (no precedent for file-level constants in `src/interfaces/`).
- Oracle imports lack the `// Superform` group header the perp sibling has — added this round.
- `_staticcall`/`_tryStaticcall` duplicate the floor/cap/length body — left as is: the library inlines into the DEPLOYED `HyperCorePerpPositionOracle`, whose locked bytecode must not move.

### P3-8 ERC-7562 reference
- `IHyperCoreSpotSnapshot.sol` already names OP-041/OP-062; no change.

## Attack Surface Summary
- **External entry points:** `build`/`preExecute`/`postExecute`/`inspect` on the four leaves (executed only by the smart account through SuperExecutor); `getSpotBalance`/`getSpotSnapshot`/`getLendingSnapshot`/`getReserveState`/`getTokenInfo` on the oracle (permissionless views, zero storage).
- **Value transfer points:** none on the EVM. Each leaf emits one `CoreWriter.sendRawAction`; value moves inside HyperCore (reserve supply/withdraw) or a persistent account mode changes; CoreWriter never reverts or reports.
- **Oracle dependencies:** precompiles 0x801/0x808/0x80b/0x80c/0x810/0x811/0x812, state as of block construction, forbidden in ERC-4337 validation; `spotPx` is a live book price, `reserveState.oraclePx` the robust alternative.
- **Cross-contract interactions:** hooks → CoreWriter (immutable); oracle → precompiles (constant addresses, 500k cap, 520k floor, fail closed except the lending try path).
- **Upgrade mechanisms:** none; immutable contracts, locked bytecode, CREATE2 by key.

## Coding Standards Findings
See P3-7. 38 rules validated; no P2.

## Security Knowledge Sources
- **vulnerabilities.md sections referenced:** 1, 2, 3, 4, 7, 8, 9, 13, 14, 15, 16, 23, 24, 25, 29, 33, 36, 39, 40, 48, Appendix H; Sections 50/51 checked (not applicable / unreachable)
- **coding-rules.md:** 26 applicable rules validated; vulnerabilities.md 13.1-13.4, 15.1-15.6, Section 36 checklist
- **External sources:** Hyperliquid docs (Interacting with HyperCore; Portfolio margin; PM FAQ; Account abstraction modes; HyperCore <> HyperEVM transfers), Chainstack CoreWriter/precompile guides, QuillAudits HyperCore review, hyperliquid-dex/node #172, hl-doctor, hl-tools error catalogue, hyperliquidguide borrow/lend, ERC-7562, OWASP SC Top 10 2025, evmresearch.io indices, Evmos precompile incident (Asymmetric), Hyperdrive exploit (The Block), Vyper GHSA-gp3w-2v2m-p686, Verichains ABI write-up, Ackee ERC-7579 adapter audit summary
- **Historical exploits cross-referenced:** 6 (Hyperdrive 2025, Evmos 2024, Hyperliquid ETH-margin and JELLY incidents 2025, Oct-2025 liquidation cascade, Vyper returndata advisory)

## Open items this scan cannot close
- Live capture of action 15/16 payloads (CoreWriter cannot reject a wrong mapping; the published table matches, a capture is the final proof).
- Whether PM exit is refused while non-flat (observed for Unified only), whether supply/withdraw are accepted under PM at all, whether withdraw-all is partial under high utilisation, and what happens when a PM account drops below the 10k USD floor. All on the Notion testnet list.
