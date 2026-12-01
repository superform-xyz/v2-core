# Security Analysis Report

## Metadata
- **Target:** PR #1057 (`cosmin-hypercore-pm-lend-spot-oracle` → `dev`, rebased on the squash-merged #1056), re-run after the external reviews. Scope is the PR diff against `dev`: `src/hooks/hypercore/HyperCoreSetUnifiedAccountHook.sol` (from #1056), `HyperCoreSetPortfolioMarginAccountHook.sol`, `HyperCoreSetStandardAccountHook.sol`, `HyperCoreLendSupplyHook.sol`, `HyperCoreLendWithdrawHook.sol`, `BaseHyperCoreWriterHook.sol`, `src/vendor/hyperliquid/HyperCoreReadLib.sol`, `src/interfaces/accounting/IHyperCoreSpotSnapshot.sol`, `src/accounting/oracles/HyperCoreSpotOracle.sol`, deploy wiring in `script/DeployV2OtherHooks.s.sol` and `script/run/verify/verify_v2_staging_prod.sh`.
- **Mode:** review (inline scan + vulnerability database, coding standards and external research agents), plus the findings of the first external review on 6d3222b1.
- **Date:** 2026-12-01
- **Contract Types Detected:** general (ERC-7579 executor hooks emitting fire-and-forget CoreWriter actions; zero-storage read-only oracle over HyperCore read precompiles).
- **Files Analyzed:** 11
- **Vulnerability Database:** `superform-specs/guidelines/solidity/vulnerabilities.md`; `coding-rules.md`

## Summary
| Severity | Count | Blocks Merge |
|----------|-------|-------------|
| P0 Critical | 0 | Yes |
| P1 High | 0 | Yes |
| P2 Medium | 1 (fixed) | No |
| P3 Low | 5 external (4 fixed, 1 noted) + 7 internal residuals | No |

## Verdict
**PASS** after fixes. No P0 or P1. The one P2 code finding (fail-open lending snapshot) is fixed in this head.

## Inline critical-pattern scan
| # | Pattern | Result |
|---|---------|--------|
| 1/5 | Reentrancy / missing guards | PASS: no external calls except gas-capped `staticcall` to protocol precompiles; no state |
| 2 | Access control | PASS: every external function is `view`/`pure`; hooks execute as the account via SuperExecutor |
| 3 | Division before multiplication | PASS: no on-chain arithmetic on prices |
| 4 | Unchecked return values | PASS: every `staticcall` captures `(ok, ret)` and is length-checked; one documented lenient path |
| 6 | `abi.encodePacked` collisions | PASS: fixed-size prefixes only |
| 7 | `tx.origin` | PASS |
| 8 | Floating pragma | PASS: all `0.8.30` |
| 9 | Returnbomb / EIP-150 in try/catch | PASS: no try/catch; returndata bounded by the 500k cap |
| 10 | Trusted caller, untrusted params | PASS: `user` is always the executing account; mode/op are constants |

## P0 Findings
None found.

## P1 Findings
None found.

## P2 Findings

### P2-1 `getLendingSnapshot` failed open on an invalid token (external review, FIXED)
- **File:** `src/accounting/oracles/HyperCoreSpotOracle.sol`, `getLendingSnapshot`
- **Category:** Oracle
- **Description:** The lending loop only called `tryBorrowLendUserState`, so any 0x811 failure (no entry, unknown token, non-lendable token) became `hasEntry == false` with zero `borrowValue`. A typo or a testnet index reused on 999 would read as "no debt".
- **Fix applied:** each row now calls `HyperCoreReadLib.borrowLendReserveState(token)` (strict, 0x812) before the lenient read. Unknown and non-reserve tokens revert `PRECOMPILE_CALL_FAILED(0x812)`; `hasEntry == false` is reserved for a real reserve with no entry for the account. NatSpec aligned ("do not read the value fields when `hasEntry` is false"). Tests added: unknown token, non-reserve token (PURR), valid reserve with no entry, probe-precedes-read, fuzzed position of the failing token.
- **Cost:** one extra 256-byte read per lending row.

## P3 Findings

### P3-1 Quote token not pinned; `spotPx` passed through raw (external review, FIXED)
- `SpotQuery` gained `quoteToken`; `_spotRow` reverts `SPOT_QUOTE_MISMATCH` on a different quote and `SPOT_PX_ZERO` on a zero price. Docs say `spotPx` is last-trade and point to `getReserveState(token).oraclePx` as the robust price. The USDC-specific conversion test is labelled as such.

### P3-2 Lend `inspect` could not pin the token (external review, FIXED)
- Both lend leaves now return `abi.encodePacked(CORE_WRITER, token)`, so a root commits to one token index. Tests updated.

### P3-3 UserOp fixtures described a mode switch plus a dependent lend as an enrolment chain (external review, FIXED)
- Relabelled as encoding/order tests; the comment states that a mode leaf and a dependent leg must not share a user op in production.

### P3-4 Docs nits (external review, FIXED)
- PM leaf and lend-withdraw leaf now mark PM class-transfer refusal and "withdraw before `sendAsset`" as expected but unverified (Notion Q1/Q4). Property test bounds the positive spot index fixture to `uint32`. `BaseHyperCoreWriterHook.decodeAmounts` comment no longer claims `_pipeMode` is non-virtual. `SpotRow.entryNtl` notes the unit is undocumented.

### P3-5 Two oracles instead of one (external review, NOTED)
- The Notion spec asks for one `HyperCoreAccountOracle`; this PR ships `HyperCoreSpotOracle` next to the deployed perp oracle. Product decision, recorded for VN integration; not a merge blocker.

### P3-6 No on-chain flatness predicate on the Standard-account exit
- A margin-summary read would be block-construction stale, cost the 520k floor on every op and cover dex 0 only; HyperCore itself refuses a non-flat exit. Kept as a separately allow-listed leaf.

### P3-7 Reserve yield accrues outside SuperLedger accounting
- `supplyValue - supplyBasis` is the accrued interest; input to the G7 NAV design.

### P3-8 Per-row 500k burn in `getLendingSnapshot` on a no-entry token
- Self-inflicted only; consumers pass an allow-listed token set. About four no-entry rows fit a 3M small block.

### P3-9 Intent replay of a persistent mode change
- A late-executed intent with a mode leaf enables PM on an account whose operator no longer wants it. Policy: short deadlines on roots containing a mode leaf.

### P3-10 Mode-dependent silent refusals the hooks cannot observe (operational residual)
- **File:** mode and lend leaves
- **Description:** CoreWriter enqueues and never reports. PM can only be enabled on a flat account; disabling an abstracted mode is refused while positions/orders/TWAPs are open (observed for Unified); class transfer, `spotSend` and `usdSend` are rejected under Unified (expected for PM, unverified); PM falls back to non-PM behaviour at its caps; 50k actions/day. None of it is visible on the EVM.
- **Mitigation:** typed leaf per action, constant mode/op, exact data length, NatSpec on every leaf. Off-chain: a mode leaf gets its own user op; dependent legs are signed only after an info-API `userAbstraction` check.

### P3-11 Read-after-write staleness inside one user op (operational residual)
- Precompile values are HyperCore state as of block construction. Documented on the interface; consumers must not use a snapshot to confirm an action from the same op.

### P3-12 HyperCore-unit amounts on the write side (operational residual)
- `amountWei` is raw Core units (`weiDecimals` per token). Tamper-proof on-chain; intent builders derive it from `getTokenInfo(token).weiDecimals`.

## Attack Surface Summary
- **External entry points:** `build`/`preExecute`/`postExecute`/`inspect` on the five leaves (executed by the smart account through SuperExecutor); the five oracle views (permissionless, zero storage).
- **Value transfer points:** none on the EVM. Each leaf emits one `CoreWriter.sendRawAction`.
- **Oracle dependencies:** precompiles 0x801/0x808/0x80b/0x80c/0x810/0x811/0x812; state as of block construction; forbidden in ERC-4337 validation.
- **Cross-contract interactions:** hooks → CoreWriter (immutable); oracle → precompiles (constant addresses, 500k cap, 520k floor, fail closed except the lending try path behind a strict reserve probe).
- **Upgrade mechanisms:** none; locked bytecode, CREATE2 by key.

## Open items this scan cannot close
- Live capture of action 15/16 payloads.
- PM behaviour on testnet: class transfer refusal, exit refusal while non-flat, whether supply/withdraw are accepted under PM, partial withdraw under high utilisation, behaviour below the 10k USD floor (Notion Q1–Q11).
- One oracle vs two (P3-5).
