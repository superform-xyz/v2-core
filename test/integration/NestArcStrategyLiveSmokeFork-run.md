# PR #1066: live Arc fork run of `NestArcStrategyLiveSmokeFork`

This is the verbose output (`-vvvv`, full call traces) from the fork run summarized on Slack. Attestation payloads, signatures and ids are redacted, and no RPC URL or other credential is included.

## Run

| | |
|---|---|
| Commit | `b77ff6e9e6d23709a9476383582349025d4d6493` (PR head). The working tree also has the requested header and root-label edit, which changes comments and one log string only. |
| Chain / fork | Arc mainnet (5042), forked at the chain head |
| Arc fork block | **36297921** (block timestamp 1797240347) |
| Run at | 2026-12-14 09:25 UTC |
| Toolchain | forge 1.4.4 (CI-pinned) |
| Command | `NEST_LIVE_SMOKE=1 ARC_RPC_URL=<arc rpc> forge test --mc NestArcStrategyLiveSmokeFork -vvvv` |
| **Result** | **5 passed, 0 failed, 0 skipped** |

| Test | Result |
|---|---|
| `test_LiveSmoke_StrategyRunsTheNestCycle_WithARealAttestation` | PASS |
| `test_LiveSmoke_OutputFloors_DepositRequestClaim` | PASS |
| `test_LiveSmoke_PartialFillBeforeResize_StaleRefused_RebuiltPasses` | PASS |
| `test_LiveSmoke_Carry_CirBtcBorrowUsdcIntoNopal_AndUnwind` | PASS |
| `test_LiveProbe_OnBehalf_RecipientBinding` | PASS |

## Why CI does not cover this

The [regular CI job](https://github.com/superform-xyz/v2-core/actions/runs/48792855613/job/150011972131) ran at the same commit (`b77ff6e9`) and passed overall, but this suite skips in `setUp` without `NEST_LIVE_SMOKE=1`:

```
Ran 1 test for test/integration/NestArcStrategyLiveSmokeFork.t.sol:NestArcStrategyLiveSmokeFork
[SKIP: skipped] setUp() (gas: 0)
Suite result: ok. 0 passed; 0 failed; 1 skipped
```

The suite is opt-in because it forks Arc at the live head and fetches a real-time attestation from Nest's compliance API. This run is the only verification of it.

## What the run shows

- **Carry, end to end.** The Strategy posts 1 cirBTC as collateral, borrows USDC, deposits it into nOPAL (minted equals the quote: 889256448 raw units), requests the redeem, has it fulfilled, claims 999.999999 USDC, repays in full and withdraws all collateral. Borrow shares and collateral both end at 0.
- **Real attestation.** The Predicate registry validates a Nest attestation fetched for the Strategy's address, with no stub.
- **`onBehalf` probe.** Attestations fetched without `onBehalf` (cases A and B) succeed. With `onBehalf` (cases C, D and E), the proxy rejects them with `Predicate.validateAttestation: Invalid signature`. OMS must therefore fetch attestations without `onBehalf`.
- **Hook addresses.** The Nest and Morpho V2 hooks land at their prod CREATE2 addresses through the prod deploy path.
- **Fork setup**, as described in the updated test header:
  - the deployment and the five `registerHook` calls are replayed;
  - a USDC stand-in replaces Arc USDC;
  - balances are seeded;
  - Nest's fulfilment is impersonated;
  - 10 USDC is added before the repay.
- **The logged root is test-only.** `0x7b90…c1c2` commits a fork-created Strategy. Do not propose it for the pilot.

## Test summary (console logs)

These are the console logs each test prints, from the same run as the full trace below (`-vvv` level).

### `test_LiveSmoke_StrategyRunsTheNestCycle_WithARealAttestation`: PASS

```text
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  attestation uuid: <uuid redacted>
  attestation expiry / now: 1797243951 1797241248
  nOPAL minted to the strategy: 889256448
  USDC claimed for the fill / maxWithdraw quote: 399999999 399999999
```

### `test_LiveSmoke_OutputFloors_DepositRequestClaim`: PASS

```text
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  quote via previewDeposit
  deposit: quoted / minted nOPAL: 889256448 889256448
  request: floor = shares passes; 0 is also accepted (no USDC at this step)
  claim: maxWithdraw quote / USDC received: 999999999 999999999
```

### `test_LiveSmoke_PartialFillBeforeResize_StaleRefused_RebuiltPasses`: PASS

```text
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  stale resize refused: PENDING_REDEEM_MISMATCH
  rebuilt resize: pending / claimable after: 311239757 266776934
```

### `test_LiveSmoke_Carry_CirBtcBorrowUsdcIntoNopal_AndUnwind`: PASS

```text
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  ApproveAndDepositNestVaultHook 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
      leaf 0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c
  ApproveERC20Hook              0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4
      leaf 0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5
  RequestRedeem7540VaultHook     0x343Cd015339Be39d62d220313654600BbC24cd08
      leaf 0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df
  UpdateRedeemNestVaultHook      0x76a508261872e611850Bc344388e01403045CA9D
      leaf 0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e
  Redeem7540VaultHook            0xAaBdD86B2cE655422F319C22765e26CfA6873943
      leaf 0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba
  MorphoSupplyAndBorrowHookV2    0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
      leaf 0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c
  MorphoRepayAndWithdrawHookV2   0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
      leaf 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b
  quote via previewDeposit
  open: cirBTC collateral / borrow shares: 100000000 993497825373207
  open: nOPAL minted / quoted: 889256448 889256448
  exit: USDC claimed: 999999999
  close: borrow shares / collateral left: 0 0
  close: cirBTC back / USDC left from reserve: 100000000 9973940
```

### `test_LiveProbe_OnBehalf_RecipientBinding`: PASS

```text
  fork block / timestamp: 36297921 1797240347
  A self recipient,  no onBehalf       -> OK, minted 889256448
  B other recipient, no onBehalf       -> OK, minted 889256448
  C other recipient, onBehalf = other  -> REVERT Predicate.validateAttestation: Invalid signature
  D self recipient,  onBehalf = self   -> REVERT Predicate.validateAttestation: Invalid signature
  E self recipient,  onBehalf = other  -> REVERT Predicate.validateAttestation: Invalid signature
```

## Verbose output (`-vvvv`, full call traces, sanitized)

How the output was sanitized:
- Every hex value longer than 65 bytes is shortened to its first 4 bytes plus `…<N bytes redacted>`. That covers attestation signatures, hook calldata that embeds the attestation, and contract bytecode.
- Attestation UUIDs are replaced with `<uuid redacted>`.
- Nothing else was changed.
- The only URL is Nest's public compliance endpoint, which the test calls and which is in the test source.

```text
Ran 5 tests for test/integration/NestArcStrategyLiveSmokeFork.t.sol:NestArcStrategyLiveSmokeFork
[PASS] test_LiveProbe_OnBehalf_RecipientBinding() (gas: 1073443)
Logs:
  fork block / timestamp: 36297921 1797240347
  A self recipient,  no onBehalf       -> OK, minted 889256448
  B other recipient, no onBehalf       -> OK, minted 889256448
  C other recipient, onBehalf = other  -> REVERT Predicate.validateAttestation: Invalid signature
  D self recipient,  onBehalf = self   -> REVERT Predicate.validateAttestation: Invalid signature
  E self recipient,  onBehalf = other  -> REVERT Predicate.validateAttestation: Invalid signature

Traces:
  [1347069] NestArcStrategyLiveSmokeFork::test_LiveProbe_OnBehalf_RecipientBinding()
    ├─ [211049] → new ArcUsdcStandIn@0x5615dEB798BB3E4dFa0139dFa1b3D433Cc23b72f
    │   └─ ← [Return] 1054 bytes of code
    ├─ [0] VM::etch(0x3600000000000000000000000000000000000000, 0x60806040…<1054 bytes redacted>)
    │   └─ ← [Return]
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]
    ├─ [0] VM::label(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], "probeCaller")
    │   └─ ← [Return]
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]
    ├─ [0] VM::label(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], "probeRecipient")
    │   └─ ← [Return]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 8453097582930632373056873203512159035160217547481051864825853728078334435247 [8.453e75])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf, slot: 8453097582930632373056873203512159035160217547481051864825853728078334435247 [8.453e75])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x12b0489f783c79750b374e37872ad65c5c62d80933b0c029d6c87837842a9faf, 0x00000000000000000000000000000000000000000000000000000002540be400)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] 10000000000 [1e10]
    ├─ [0] VM::toString(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] "0x64b191060Ab5A53d31D8D4231046158B41bB9789"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x64b191060Ab5A53d31D8D4231046158B41bB9789/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction' | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"data\"][\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [7917] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::startPrank(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789])
    │   └─ ← [Return]
    ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   └─ ← [Return] true
    ├─ [328970] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   ├─ [324021] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   ├─ [2893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [77869] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [72920] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [7343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [47307] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243949 [1.797e9]), ("<uuid redacted>", 1797243949 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x15486976…<65 bytes redacted>))
    │   │   │   │   │   ├─ [42090] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243949 [1.797e9]), ("<uuid redacted>", 1797243949 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x15486976…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xff4963d7d9b3006039fdb6d5adc63e0bd500c6c5044af587e351953472fddf74, 28, 9626510675504293775521186066838718910262690053886551114866907736920462308304, 10612906980438428762665041193916772782128204815420086719031619091217330275713) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7
    │   │   │   │   │   │   ├─ emit StatementValidated(param0: probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], param1: 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, param2: 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, param3: 0, param4: "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", param5: "<uuid redacted>", param6: 1797243949 [1.797e9])
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [23757] 0x3600000000000000000000000000000000000000::transferFrom(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [175361] 0xD258029cF5a177e3306E09Fbea63424543a505c0::deposit(1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789])
    │   │   │   ├─ [170508] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::deposit(1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [delegatecall]
    │   │   │   │   ├─ [7781] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   │   │   ├─ [2931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x6e553f65) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [130088] 0x75258e4991d7b7bbb3F25fD07E47816A62BdDFeA::7904fa13(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f100000000000000000000000064b191060ab5a53d31d8d4231046158b41bb9789000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000036000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001) [delegatecall]
    │   │   │   │   │   ├─ [354] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::711ec802(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c2000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [26607] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9aca00) [delegatecall]
    │   │   │   │   │   │   ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9aca00
    │   │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ [69616] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::56a527a2(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003b9aca0000000000000000000000000064b191060ab5a53d31d8d4231046158b41bb9789000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [64932] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 889256448 [8.892e8])
    │   │   │   │   │   │   │   ├─ [64564] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x39d6ba32) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   │   ├─ [23757] 0x3600000000000000000000000000000000000000::transferFrom(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x0000000000000000000000000000000000000000, to: probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   ├─ emit Enter(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 1000000000 [1e9], param3: probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], param4: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0)
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ emit Deposit(sender: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, owner: probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], assets: 1000000000 [1e9], shares: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─  emit topic 0: 0x8d919ce55dbd0ee9422db60f9a1133c5646440fabbc596eef82456394f9c7df3
    │   │   │        topic 1: 0x00000000000000000000000064b191060ab5a53d31d8d4231046158b41bb9789
    │   │   │        topic 2: 0x0000000000000000000000003600000000000000000000000000000000000000
    │   │   │           data: 0x00000000…<128 bytes redacted>
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   └─ ← [Return] true
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] console::log("A self recipient,  no onBehalf      ", "-> OK, minted", 889256448 [8.892e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] "0x64b191060Ab5A53d31D8D4231046158B41bB9789"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x64b191060Ab5A53d31D8D4231046158B41bB9789/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction' | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"data\"][\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [staticcall]
    │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::startPrank(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789])
    │   └─ ← [Return]
    ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   └─ ← [Return] true
    ├─ [195070] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   ├─ [194621] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [48369] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [47920] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [40807] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xa01e3a27…<65 bytes redacted>))
    │   │   │   │   │   ├─ [40090] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xa01e3a27…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xa10e10e2bb11ba5d8e834bd8be461c249a3d32a91f95dfcd234151d96f74203d, 28, 72423462561051214497467922029456329876229397001493648214535333136783462558013, 36068212290347091509596499071076597649773540772320883199406548033934166895724) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7
    │   │   │   │   │   │   ├─ emit StatementValidated(param0: probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], param1: 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, param2: 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, param3: 0, param4: "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", param5: "<uuid redacted>", param6: 1797243951 [1.797e9])
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [95061] 0xD258029cF5a177e3306E09Fbea63424543a505c0::deposit(1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA])
    │   │   │   ├─ [94708] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::deposit(1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [delegatecall]
    │   │   │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   ├─ [1343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x6e553f65) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [86288] 0x75258e4991d7b7bbb3F25fD07E47816A62BdDFeA::7904fa13(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000faa1fdd5d85a89c45e0f96b61ec3f152aca6b4ba000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000036000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001) [delegatecall]
    │   │   │   │   │   ├─ [354] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::711ec802(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c2000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [24607] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9aca00) [delegatecall]
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9aca00
    │   │   │   │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ [34916] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::56a527a2(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000faa1fdd5d85a89c45e0f96b61ec3f152aca6b4ba000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [30232] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], 889256448 [8.892e8])
    │   │   │   │   │   │   │   ├─ [29864] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [1343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x39d6ba32) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   │   ├─ [1857] 0x3600000000000000000000000000000000000000::transferFrom(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x0000000000000000000000000000000000000000, to: probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   ├─ emit Enter(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 1000000000 [1e9], param3: probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], param4: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0)
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ emit Deposit(sender: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, owner: probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], assets: 1000000000 [1e9], shares: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─  emit topic 0: 0x8d919ce55dbd0ee9422db60f9a1133c5646440fabbc596eef82456394f9c7df3
    │   │   │        topic 1: 0x000000000000000000000000faa1fdd5d85a89c45e0f96b61ec3f152aca6b4ba
    │   │   │        topic 2: 0x0000000000000000000000003600000000000000000000000000000000000000
    │   │   │           data: 0x00000000…<128 bytes redacted>
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   └─ ← [Return] true
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] console::log("B other recipient, no onBehalf      ", "-> OK, minted", 889256448 [8.892e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] "0x64b191060Ab5A53d31D8D4231046158B41bB9789"
    ├─ [0] VM::toString(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [staticcall]
    │   └─ ← [Return] "0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x64b191060Ab5A53d31D8D4231046158B41bB9789/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction&onBehalf=0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA' | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"data\"][\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] VM::startPrank(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789])
    │   └─ ← [Return]
    ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   └─ ← [Return] true
    ├─ [24670] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   ├─ [24208] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [20569] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [20107] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [13256] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x0747ef42…<65 bytes redacted>))
    │   │   │   │   │   ├─ [12526] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x0747ef42…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0x8ef64c30daa10b80db61ec970752753fcce58c4b4c606154fb4ed7590203cb91, 28, 3293287390196053167913829899592579939434746845175810381955700050398685949700, 52412987867610714444193939652155967497873446186458700938777760743593886641578) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x965634b3A3f453e86EE9E792f51dBf747c9b9257
    │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   └─ ← [Return] true
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [0] console::log("C other recipient, onBehalf = other ", "-> REVERT", "Predicate.validateAttestation: Invalid signature") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] "0x64b191060Ab5A53d31D8D4231046158B41bB9789"
    ├─ [0] VM::toString(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] "0x64b191060Ab5A53d31D8D4231046158B41bB9789"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x64b191060Ab5A53d31D8D4231046158B41bB9789/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction&onBehalf=0x64b191060Ab5A53d31D8D4231046158B41bB9789' | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"data\"][\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] VM::startPrank(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789])
    │   └─ ← [Return]
    ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   └─ ← [Return] true
    ├─ [24670] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   ├─ [24208] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [20569] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [20107] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [13256] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243952 [1.797e9]), ("<uuid redacted>", 1797243952 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x4ad25a2f…<65 bytes redacted>))
    │   │   │   │   │   ├─ [12526] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243952 [1.797e9]), ("<uuid redacted>", 1797243952 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x4ad25a2f…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xb23c84b5f6c53a74fb4bed243394cd6b786240b4db4abc672da89768cb9b910c, 28, 33842811128472403774802576361557382631052870051207662526437353578124340561818, 28224803432065707491242656129558998737652519455098663335009002974300694499323) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x639dF298a9FC5fC7A4fea8A42058a386BE5530d7
    │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   └─ ← [Return] true
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [0] console::log("D self recipient,  onBehalf = self  ", "-> REVERT", "Predicate.validateAttestation: Invalid signature") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   └─ ← [Return] "0x64b191060Ab5A53d31D8D4231046158B41bB9789"
    ├─ [0] VM::toString(probeRecipient: [0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA]) [staticcall]
    │   └─ ← [Return] "0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x64b191060Ab5A53d31D8D4231046158B41bB9789/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction&onBehalf=0xfAA1fDd5d85a89C45e0f96B61eC3f152aCa6B4BA' | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"data\"][\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789]) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] VM::startPrank(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789])
    │   └─ ← [Return]
    ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   └─ ← [Return] true
    ├─ [24670] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   ├─ [24208] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [20569] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [20107] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(probeCaller: [0x64b191060Ab5A53d31D8D4231046158B41bB9789], 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [13256] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243953 [1.797e9]), ("<uuid redacted>", 1797243953 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x8a1b61fc…<65 bytes redacted>))
    │   │   │   │   │   ├─ [12526] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x64b191060Ab5A53d31D8D4231046158B41bB9789, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243953 [1.797e9]), ("<uuid redacted>", 1797243953 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x8a1b61fc…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xb26901f10cb020d72fe8d139401ea6369d59f956f09f9707f34bbcf25fe8534b, 27, 62467554264782903715795044771444721721792286335519603230398758864174640274488, 6449104056109646843452270868691289841433785331977171080116708051171935669930) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x11a5546Cb3a8CD14cEc195a07A9a9F688670AA6E
    │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   └─ ← [Return] true
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [0] console::log("E self recipient,  onBehalf = other ", "-> REVERT", "Predicate.validateAttestation: Invalid signature") [staticcall]
    │   └─ ← [Stop]
    └─ ← [Stop]

[PASS] test_LiveSmoke_Carry_CirBtcBorrowUsdcIntoNopal_AndUnwind() (gas: 38822954)
Logs:
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  ApproveAndDepositNestVaultHook 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
      leaf 0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c
  ApproveERC20Hook              0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4
      leaf 0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5
  RequestRedeem7540VaultHook     0x343Cd015339Be39d62d220313654600BbC24cd08
      leaf 0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df
  UpdateRedeemNestVaultHook      0x76a508261872e611850Bc344388e01403045CA9D
      leaf 0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e
  Redeem7540VaultHook            0xAaBdD86B2cE655422F319C22765e26CfA6873943
      leaf 0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba
  MorphoSupplyAndBorrowHookV2    0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
      leaf 0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c
  MorphoRepayAndWithdrawHookV2   0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
      leaf 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b
  quote via previewDeposit
  open: cirBTC collateral / borrow shares: 100000000 993497825373207
  open: nOPAL minted / quoted: 889256448 889256448
  exit: USDC claimed: 999999999
  close: borrow shares / collateral left: 0 0
  close: cirBTC back / USDC left from reserve: 100000000 9973940

Traces:
  [39564854] NestArcStrategyLiveSmokeFork::test_LiveSmoke_Carry_CirBtcBorrowUsdcIntoNopal_AndUnwind()
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x1851A98471ADE4a115B6FB7bd42934a200e58d9E) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "old fleet ApproveERC20Hook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] false
    ├─ [0] VM::assertFalse(false, "manifest ApproveERC20Hook not registered yet") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "RequestRedeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "Redeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest deposit hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest update hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [7710] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   ├─ [2863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    ├─ [0] VM::assertEq(0x3600000000000000000000000000000000000000, 0x3600000000000000000000000000000000000000, "fixture drift: vault asset") [staticcall]
    │   └─ ← [Return]
    ├─ [211049] → new ArcUsdcStandIn@0x5615dEB798BB3E4dFa0139dFa1b3D433Cc23b72f
    │   └─ ← [Return] 1054 bytes of code
    ├─ [0] VM::etch(0x3600000000000000000000000000000000000000, 0x60806040…<1054 bytes redacted>)
    │   └─ ← [Return]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [16101722] → new ArcPilotDeployHarness@0x2e234DAe75C793f67A35089C9d99245E1C58470b
    │   └─ ← [Return] 80261 bytes of code
    ├─ [19107052] ArcPilotDeployHarness::deployPilotHooks()
    │   ├─ [0] VM::getCode("script/locked-bytecode/ApproveAndDepositNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<7745 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "ApproveAndDepositNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x4c377adcb7887629b5112eaafe530389494bc5cda540bfdedc616fb941acc2b6, 0x62b1f27048fbaebaf04a0bc7ed5510adb4ab13b03c0e561f0cd270440cad8e89, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    │   ├─ [1583416] Create2Deployer::create2()
    │   │   ├─ [1547818] → new ApproveAndDepositNestVaultHook@0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
    │   │   │   └─ ← [Return] 7620 bytes of code
    │   │   └─ ← [Return] 0x94a20afffa0ce7257445a1ec644043a6be0d3c24
    │   ├─ [0] console::log("  [+] %s deployed at:", "ApproveAndDepositNestVaultHook", ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "ApproveAndDepositNestVaultHook", 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\"}"
    │   ├─ [0] VM::getCode("script/locked-bytecode/UpdateRedeemNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<5961 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "UpdateRedeemNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xedbe62ca2e432e41deaf06b274acc8886d39d9e47e2355e8a8ef0e96f92da7f5, 0xf41d56ad18fa43f596a12d34d603bd399bebc08f92d0b0d85bb491de3fc04650, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    │   ├─ [1201684] Create2Deployer::create2()
    │   │   ├─ [1166917] → new UpdateRedeemNestVaultHook@0x76a508261872e611850Bc344388e01403045CA9D
    │   │   │   └─ ← [Return] 5817 bytes of code
    │   │   └─ ← [Return] 0x76a508261872e611850bc344388e01403045ca9d
    │   ├─ [0] console::log("  [+] %s deployed at:", "UpdateRedeemNestVaultHook", UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "UpdateRedeemNestVaultHook", 0x76a508261872e611850Bc344388e01403045CA9D)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Nest hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyAndBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<9373 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<10669 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayAndWithdrawHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<11543 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8785 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8191 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoWithdrawCollateralHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8518 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoHealthCheckHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<7666 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyAndBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xd74f25d1b8c6d751fad4cd8ee6648eac810e9d9347a0445ec9c0bd08abd90ab8, 0x5b7d159fc7360a2a2404da97002d1ecf954562c4731aa233f5986abe9fe58e7a, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    │   ├─ [1852568] Create2Deployer::create2()
    │   │   ├─ [1816203] → new MorphoSupplyAndBorrowHookV2@0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
    │   │   │   └─ ← [Return] 9058 bytes of code
    │   │   └─ ← [Return] 0xd39b112fa30a955c4ac9601f50b33c6fe102705f
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyAndBorrowHookV2", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyAndBorrowHookV2", 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x90594f9458f45e48f69585dbb09b171708745a2f1352f8b19fc7084422674285, 0x5817124e6a12c3f6c265766f94b679b48536d62c421b756dff18f475f4f43407, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]
    │   ├─ [2108903] Create2Deployer::create2()
    │   │   ├─ [2071913] → new MorphoRepayHookV2@0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
    │   │   │   └─ ← [Return] 10335 bytes of code
    │   │   └─ ← [Return] 0xa8ad6ded40b1183f2515135a117a6c499fbe2ae9
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayHookV2", MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayHookV2", 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayAndWithdrawHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x945ad10419f49a8a2efd18f31bd56e9191788b2654fbab06bfa5884b0c1f2980, 0x0a21957b1222f386db5d7a94d72898c255ed788efc4fdb2578e3ab99e34cd1cb, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    │   ├─ [2281545] Create2Deployer::create2()
    │   │   ├─ [2244141] → new MorphoRepayAndWithdrawHookV2@0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
    │   │   │   └─ ← [Return] 11195 bytes of code
    │   │   └─ ← [Return] 0xc5c6d59f11c8f77cb36cae0d1ffce80c08bb3b31
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayAndWithdrawHookV2", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayAndWithdrawHookV2", 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x6a02ae80f91c9c8ca63c8d2e2020394c2323b1b437315ba24260b10049bbe9ca, 0x7ac726c44dfd8cb1f651140910e405ba38bc46e5bea1c56d6673d0af89a7015e, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]
    │   ├─ [1734960] Create2Deployer::create2()
    │   │   ├─ [1698867] → new MorphoSupplyHookV2@0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
    │   │   │   └─ ← [Return] 8472 bytes of code
    │   │   └─ ← [Return] 0x9e0b43bac18ee80324f52e69d277fb9628ee3d09
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyHookV2", MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyHookV2", 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x71d02b21cac7d9e316c8f4bfd8cf5cefa04ea3c2d4e4639622a404e64936ce8c, 0xeab3a127f604182cecc3e348556a21394b56e69a2eb0982f06661b39848132b8, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]
    │   ├─ [1619904] Create2Deployer::create2()
    │   │   ├─ [1584096] → new MorphoBorrowHookV2@0x6D577aAc204B59E507805a2255BE94620dA85D84
    │   │   │   └─ ← [Return] 7899 bytes of code
    │   │   └─ ← [Return] 0x6d577aac204b59e507805a2255be94620da85d84
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoBorrowHookV2", MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoBorrowHookV2", 0x6D577aAc204B59E507805a2255BE94620dA85D84)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoWithdrawCollateralHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x5fd1516a9ff270fedd407889e6c4c8eebd812768fef09ca47e40f019c844447d, 0xad1eec14b0ed89c9cf3a21d417bdd33f65559249123cc176a293aa666c36c5a1, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]
    │   ├─ [1684154] Create2Deployer::create2()
    │   │   ├─ [1648181] → new MorphoWithdrawCollateralHookV2@0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
    │   │   │   └─ ← [Return] 8219 bytes of code
    │   │   └─ ← [Return] 0xe27bc3b3b707fb303ea91712d45926ed42e55e6c
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoWithdrawCollateralHookV2", MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoWithdrawCollateralHookV2", 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoHealthCheckHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x23b74859d0380243c7765eab9b98abcf4615f8fb93c81ea1a4723e6828dc570f, 0x378cd8c388f3d551d896984bb8fb8c46e257ab95abaee52c536a52b31eb49a63, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]
    │   ├─ [1515339] Create2Deployer::create2()
    │   │   ├─ [1479771] → new MorphoHealthCheckHook@0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
    │   │   │   └─ ← [Return] 7378 bytes of code
    │   │   └─ ← [Return] 0x5d01b52b4acc8f78fd595addb6ba0a748c5aaee6
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoHealthCheckHook", MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoHealthCheckHook", 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoHealthCheckHook\":\"0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Morpho V2 hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   └─ ← [Stop]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("ApproveAndDepositNestVaultHook") [staticcall]
    │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("UpdateRedeemNestVaultHook") [staticcall]
    │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoSupplyAndBorrowHookV2") [staticcall]
    │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoRepayAndWithdrawHookV2") [staticcall]
    │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    ├─ [0] VM::assertEq(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], "Nest deposit hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], "Nest update hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(9058, 0, "MorphoSupplyAndBorrowHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(11195 [1.119e4], 0, "MorphoRepayAndWithdrawHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] console::log("prod address MorphoSupplyAndBorrowHookV2 :", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("prod address MorphoRepayAndWithdrawHookV2:", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Stop]
    ├─ [2804] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::hasRole(0x7935bd0ae54bc31f548c14dba4d37c5c64b3f8ca900cb468fb8abd54d5894f55, 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "role holder drift") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::startPrank(0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC)
    │   └─ ← [Return]
    ├─ [51765] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   ├─ emit HookApproved(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   ├─ emit HookApproved(hook: UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   └─ ← [Stop]
    ├─ [44965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   ├─ emit HookApproved(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   ├─ emit HookApproved(hook: MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   ├─ emit HookApproved(hook: MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   └─ ← [Stop]
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06]
    ├─ [0] VM::label(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], "pilotManager")
    │   └─ ← [Return]
    ├─ [2359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   └─ ← [Return] 300
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485]
    ├─ [0] VM::label(pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485], "pilotFees")
    │   └─ ← [Return]
    ├─ [955084] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::createVault(VaultCreationParams({ asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", mainManager: 0xAE99aC95367787682B1235841C72EA887ADEaA06, secondaryManagers: [], minUpdateInterval: 0, maxStaleness: 30000 [3e4], feeConfig: FeeConfig({ performanceFeeBps: 0, managementFeeBps: 0, recipient: 0x48553E47Eb1447B103228B33dBACE844396b9485 }) }))
    │   ├─ [9031] → new <unknown>@0xC3076B994ca117EfC35891dC19a73b6A61b4B92a
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x13710157e777b27e0781E40766c713A790C68b2C
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [260895] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   ├─ [258178] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C) [delegatecall]
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(asset: 0x3600000000000000000000000000000000000000, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [26497] 0x13710157e777b27e0781E40766c713A790C68b2C::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   ├─ [23828] 0x8982cf48eaB6616f2892888410afad9b0CD2BC9B::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a) [delegatecall]
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [192842] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485))
    │   │   ├─ [190155] 0x770abd170404B8ed8182c04f380E567e647b457D::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485)) [delegatecall]
    │   │   │   ├─ [575] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::asset() [staticcall]
    │   │   │   │   ├─ [409] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [523] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::decimals() [staticcall]
    │   │   │   │   ├─ [357] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   └─ ← [Return] 6
    │   ├─ [359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   │   └─ ← [Return] 300
    │   ├─ emit VaultDeployed(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C, asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", nonce: 0)
    │   ├─ emit PPSUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, pps: 1000000 [1e6], timestamp: 1797240347 [1.797e9])
    │   └─ ← [Return] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C
    ├─ [0] console::log("strategy:", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [49685] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::proposeStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   ├─ emit StrategyHooksRootUpdateProposed(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, proposer: pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], root: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, effectiveTime: 1797241247 [1.797e9])
    │   └─ ← [Stop]
    ├─ [413] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getHooksRootUpdateTimelock() [staticcall]
    │   └─ ← [Return] 900
    ├─ [0] VM::warp(1797241248 [1.797e9])
    │   └─ ← [Return]
    ├─ [25270] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::executeStrategyHooksRootUpdate(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   ├─ emit StrategyHooksRootUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, oldRoot: 0x0000000000000000000000000000000000000000000000000000000000000000, newRoot: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   └─ ← [Stop]
    ├─ [656] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
    ├─ [0] VM::assertEq(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, "root installed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::toString(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2) [staticcall]
    │   └─ ← [Return] "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2"
    ├─ [0] console::log("strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot):", "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("ApproveAndDepositNestVaultHook", ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c) [staticcall]
    │   └─ ← [Return] "0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c"
    ├─ [0] console::log("    leaf", "0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("ApproveERC20Hook             ", 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5) [staticcall]
    │   └─ ← [Return] "0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5"
    ├─ [0] console::log("    leaf", "0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("RequestRedeem7540VaultHook    ", 0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df) [staticcall]
    │   └─ ← [Return] "0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df"
    ├─ [0] console::log("    leaf", "0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("UpdateRedeemNestVaultHook     ", UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e) [staticcall]
    │   └─ ← [Return] "0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e"
    ├─ [0] console::log("    leaf", "0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("Redeem7540VaultHook           ", 0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba) [staticcall]
    │   └─ ← [Return] "0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba"
    ├─ [0] console::log("    leaf", "0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("MorphoSupplyAndBorrowHookV2   ", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c) [staticcall]
    │   └─ ← [Return] "0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c"
    ├─ [0] console::log("    leaf", "0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("MorphoRepayAndWithdrawHookV2  ", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b) [staticcall]
    │   └─ ← [Return] "0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b"
    ├─ [0] console::log("    leaf", "0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b") [staticcall]
    │   └─ ← [Stop]
    ├─ [9750] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x171A4217b86A807A64eB94757Db6849fb4bDbAA0)
    │   └─ ← [Return] [0x10d6a54a4754c8869d6886b5f5d7fbfa5b4522237ea5c60d11bc4e7a1ff9390b, 0x7050c9e0f4ca769c69bd3a8ef740bc37934f8e2c036e5a723fd8ee048ed3f8c3, 0x227dc958c13ccb3c3f1accc11faa8d8e0b48111f3938e4c5f39f04a88d776ea7], []
    ├─ [0] VM::load(0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, 0x227dc958c13ccb3c3f1accc11faa8d8e0b48111f3938e4c5f39f04a88d776ea7) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, slot: 15600882378769648305456276190400986829528168634666775861137020688401155190439 [1.56e76])
    ├─ [0] VM::load(0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, 0x227dc958c13ccb3c3f1accc11faa8d8e0b48111f3938e4c5f39f04a88d776ea7) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, 0x227dc958c13ccb3c3f1accc11faa8d8e0b48111f3938e4c5f39f04a88d776ea7, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 57896044618658097711785492504343953926634992332820282019728792003956564819967 [5.789e76]
    │   └─ ← [Return] 57896044618658097711785492504343953926634992332820282019728792003956564819967 [5.789e76]
    ├─ [0] VM::store(0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, 0x227dc958c13ccb3c3f1accc11faa8d8e0b48111f3938e4c5f39f04a88d776ea7, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, fsig: 0x70a08231, keysHash: 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, slot: 15600882378769648305456276190400986829528168634666775861137020688401155190439 [1.56e76])
    ├─ [0] VM::load(0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, 0x227dc958c13ccb3c3f1accc11faa8d8e0b48111f3938e4c5f39f04a88d776ea7) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, 0x227dc958c13ccb3c3f1accc11faa8d8e0b48111f3938e4c5f39f04a88d776ea7, 0x0000000000000000000000000000000000000000000000000000000005f5e100)
    │   └─ ← [Return]
    ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 100000000 [1e8]
    │   └─ ← [Return] 100000000 [1e8]
    ├─ [0] VM::toString(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] "0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction' | python3 -c 'import json,sys; d=json.load(sys.stdin)[\"data\"]; assert d[\"isCompliant\"], d.get(\"reason\"); print(d[\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [30768] 0xD258029cF5a177e3306E09Fbea63424543a505c0::previewDeposit(1000000000 [1e9]) [staticcall]
    │   ├─ [30418] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::previewDeposit(1000000000 [1e9]) [delegatecall]
    │   │   ├─ [7781] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   ├─ [2931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   ├─ [5372] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   └─ ← [Return] 6
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] console::log("quote via previewDeposit") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [666770] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F, 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<230 bytes redacted>, 0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1000000000 [1e9], 889256448 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e], [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [666246] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F, 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<230 bytes redacted>, 0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1000000000 [1e9], 889256448 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e], [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [2645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [3715] MorphoSupplyAndBorrowHookV2::inspect(0x955449be…<230 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0x1b09f15f…<132 bytes redacted>
    │   │   ├─ [8497] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F, hookArgs: 0x1b09f15f…<132 bytes redacted>, globalProof: [], strategyProof: [0x08893e3251dd99c8aef8c49373d2dcd86c2ccf78498cdd142873a67220ade0ba, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [992] MorphoSupplyAndBorrowHookV2::decodeUsePrevHookAmount(0x955449be…<230 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1506] MorphoSupplyAndBorrowHookV2::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [14492] MorphoSupplyAndBorrowHookV2::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<230 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F, value: 0, callData: 0x2ae2fe3d…<388 bytes redacted> }), Execution({ target: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 0, callData: 0x238d6579…<292 bytes redacted> }), Execution({ target: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 0, callData: 0x50d8cd4b…<292 bytes redacted> }), Execution({ target: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F, value: 0, callData: 0x05b4fe91…<388 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [11075] MorphoSupplyAndBorrowHookV2::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<230 bytes redacted>)
    │   │   │   ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 0
    │   │   │   ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 100000000 [1e8]
    │   │   │   │   └─ ← [Return] 100000000 [1e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7441] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 0)
    │   │   │   ├─ [6773] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 0) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 0)
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [23241] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 100000000 [1e8])
    │   │   │   ├─ [22573] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 100000000 [1e8]) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 100000000 [1e8])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [41095] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::supplyCollateral(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }), 100000000 [1e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x)
    │   │   │   ├─  emit topic 0: 0xa3b9472a1399e17e123f3c2e6586c23e504184d504de59cdaa2b375e880c6184
    │   │   │   │        topic 1: 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d
    │   │   │   │        topic 2: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │        topic 3: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │           data: 0x0000000000000000000000000000000000000000000000000000000005f5e100
    │   │   │   ├─ [11228] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 100000000 [1e8])
    │   │   │   │   ├─ [10554] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 100000000 [1e8]) [delegatecall]
    │   │   │   │   │   ├─ emit Transfer(from: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, to: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 100000000 [1e8])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [88627] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::borrow(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }), 1000000000 [1e9], 0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [10139] 0xF02615d094Fc02fC031C35fe705e175aA4653f20::borrowRate(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }), Market({ totalSupplyAssets: 150305357496518 [1.503e14], totalSupplyShares: 149466792484396124534 [1.494e20], totalBorrowAssets: 72680103329584 [7.268e13], totalBorrowShares: 72207545490484306394 [7.22e19], lastUpdate: 1797240319 [1.797e9], fee: 0 }))
    │   │   │   │   ├─  emit topic 0: 0x7120161a7b3d31251e01294ab351ef15a41b91659a36032e4641bb89b121e321
    │   │   │   │   │        topic 1: 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d
    │   │   │   │   │           data: 0x00000000000000000000000000000000000000000000000000000000128e9ad0000000000000000000000000000000000000000000000000000000001c6908ae
    │   │   │   │   └─ ← [Return] 311335632 [3.113e8]
    │   │   │   ├─  emit topic 0: 0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87
    │   │   │   │        topic 1: 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d
    │   │   │   │           data: 0x00000000…<96 bytes redacted>
    │   │   │   ├─ [22716] 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab::price() [staticcall]
    │   │   │   │   ├─ [18454] 0x7777547914e03BCbB04Ae034942765a0dbb26aE3::latestRoundData() [staticcall]
    │   │   │   │   │   ├─ [10221] 0x733FE1bA02ea9003C3CFbf5dcc41cf685fF64362::latestRoundData() [staticcall]
    │   │   │   │   │   │   └─ ← [Return] 22546 [2.254e4], 4691339550345 [4.691e12], 1797240327 [1.797e9], 1797240341 [1.797e9], 22546 [2.254e4]
    │   │   │   │   │   └─ ← [Return] 36893488147419125778 [3.689e19], 4691339550345 [4.691e12], 1797240327 [1.797e9], 1797240341 [1.797e9], 36893488147419125778 [3.689e19]
    │   │   │   │   └─ ← [Return] 469133955034500000000000000000000000000 [4.691e38]
    │   │   │   ├─ emit Borrow(param0: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c, param1: 0x1b09F15F78856A36A21B90cC7e1aBBc29225815d, param2: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param3: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param4: 1000000000 [1e9], param5: 993497825373207 [9.934e14])
    │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 1000000000 [1e9])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] 1000000000 [1e9], 993497825373207 [9.934e14]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [3341] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 0)
    │   │   │   ├─ [2673] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 0) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 0)
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7563] MorphoSupplyAndBorrowHookV2::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<230 bytes redacted>)
    │   │   │   ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2485] MorphoSupplyAndBorrowHookV2::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1148] MorphoSupplyAndBorrowHookV2::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   ├─ emit HookExecuted(hook: MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F], prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0x1b09F15F78856A36A21B90cC7e1aBBc29225815d, usePrevHookAmount: false, hookCalldata: 0x955449be…<230 bytes redacted>)
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2708] ApproveAndDepositNestVaultHook::inspect(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029c…<80 bytes redacted>
    │   │   ├─ [4474] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, hookArgs: 0xd258029c…<80 bytes redacted>, globalProof: [], strategyProof: [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [986] ApproveAndDepositNestVaultHook::decodeUsePrevHookAmount(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [1528] ApproveAndDepositNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [14538] ApproveAndDepositNestVaultHook::build(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   ├─ [1148] MorphoSupplyAndBorrowHookV2::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   └─ ← [Return] [Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x2ae2fe3d…<708 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, value: 0, callData: 0x16c730be…<580 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x05b4fe91…<708 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9555] ApproveAndDepositNestVaultHook::preExecute(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2786] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [281070] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [276121] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [2893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [77869] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   │   │   ├─ [72920] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   │   │   ├─ [7343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [47307] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x46ad4e51…<65 bytes redacted>))
    │   │   │   │   │   │   │   ├─ [42090] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x46ad4e51…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0x413d0ec99c07088180df938c4af80f517ffda633e0f0a72c72ff9eb4e2e353d5, 27, 31968104478239315732526878136679364583165755385397381864736726329755142982700, 11789033030471317861428472161813971502782722245820683455255730622707396120633) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7
    │   │   │   │   │   │   │   │   ├─ emit StatementValidated(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, param2: 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, param3: 0, param4: "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", param5: "<uuid redacted>", param6: 1797243950 [1.797e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [23757] 0x3600000000000000000000000000000000000000::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [129961] 0xD258029cF5a177e3306E09Fbea63424543a505c0::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   │   │   ├─ [129608] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   │   │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x6e553f65) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [108188] 0x75258e4991d7b7bbb3F25fD07E47816A62BdDFeA::7904fa13(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f100000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000036000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001) [delegatecall]
    │   │   │   │   │   │   │   ├─ [354] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::711ec802(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c2000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ [26607] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9aca00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9aca00
    │   │   │   │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ [47716] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::56a527a2(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003b9aca0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [43032] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   ├─ [42664] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x39d6ba32) [staticcall]
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   │   │   │   ├─ [1857] 0x3600000000000000000000000000000000000000::transferFrom(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x0000000000000000000000000000000000000000, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   ├─ emit Enter(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 1000000000 [1e9], param3: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param4: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0)
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ emit Deposit(sender: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 1000000000 [1e9], shares: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─  emit topic 0: 0x8d919ce55dbd0ee9422db60f9a1133c5646440fabbc596eef82456394f9c7df3
    │   │   │   │   │        topic 1: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │   │        topic 2: 0x0000000000000000000000003600000000000000000000000000000000000000
    │   │   │   │   │           data: 0x00000000…<128 bytes redacted>
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9309] ApproveAndDepositNestVaultHook::postExecute(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] ApproveAndDepositNestVaultHook::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] ApproveAndDepositNestVaultHook::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], prevHook: MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F], targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: true, hookCalldata: 0x955449be…<561 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F, 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [3045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 993497825373207 [9.934e14], collateral: 100000000 [1e8] })
    ├─ [0] console::log("open: cirBTC collateral / borrow shares:", 100000000 [1e8], 993497825373207 [9.934e14]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("open: nOPAL minted / quoted:", 889256448 [8.892e8], 889256448 [8.892e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::assertEq(100000000 [1e8], 100000000 [1e8], "collateral posted") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(993497825373207 [9.934e14], 0, "debt opened") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(889256448 [8.892e8], 889256448 [8.892e8], "all borrowed USDC went into nOPAL") [staticcall]
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::assertEq(0, 0, "no USDC idle") [staticcall]
    │   └─ ← [Return]
    ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::assertEq(0, 0, "no cirBTC idle") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [287639] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 889256448 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [287233] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 889256448 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1576] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::inspect(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4461] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, hookArgs: 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [923] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::decodeUsePrevHookAmount(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [7439] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x2ae2fe3d…<260 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x05b4fe91…<260 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4113] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4913] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   ├─ [4560] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0)
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [22713] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   ├─ [22360] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1875] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0x0000000000000000000000000000000000000000, usePrevHookAmount: false, hookCalldata: 0x00000000…<125 bytes redacted>)
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1279] 0x343Cd015339Be39d62d220313654600BbC24cd08::inspect(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4451] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x343Cd015339Be39d62d220313654600BbC24cd08, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [895] 0x343Cd015339Be39d62d220313654600BbC24cd08::decodeUsePrevHookAmount(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1550] 0x343Cd015339Be39d62d220313654600BbC24cd08::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5955] 0x343Cd015339Be39d62d220313654600BbC24cd08::build(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0x7d41c86e…<100 bytes redacted> }), Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7158] 0x343Cd015339Be39d62d220313654600BbC24cd08::preExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [131230] 0xD258029cF5a177e3306E09Fbea63424543a505c0::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [130871] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x7d41c86e) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [40600] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   ├─ [33998] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [33639] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [4645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, to: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003500fa00
    │   │   │   │   ├─ [81522] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::28a99b80(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   ├─ [741] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f1ea5e79(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [32155] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::increaseTotalPendingShares(889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [31808] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::increaseTotalPendingShares(889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x3e1bc6f3) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 0, : 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ emit RedeemRequest(controller: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, requestId: 0, sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Return] 0
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [8897] 0x343Cd015339Be39d62d220313654600BbC24cd08::postExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] 0x343Cd015339Be39d62d220313654600BbC24cd08::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] 0x343Cd015339Be39d62d220313654600BbC24cd08::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x343Cd015339Be39d62d220313654600BbC24cd08, prevHook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x00000000…<85 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [0] VM::prank(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7)
    │   └─ ← [Return]
    ├─ [116735] 0xD258029cF5a177e3306E09Fbea63424543a505c0::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8])
    │   ├─ [116382] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8]) [delegatecall]
    │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x36ac15ef) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   ├─ [104037] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::9298f117(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165000000000000000000000000360000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001128b7) [delegatecall]
    │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [614] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::9d56ffbb(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000000000000000000000000000000000003b9ac9ff) [delegatecall]
    │   │   │   │   └─ ← [Stop]
    │   │   │   ├─ [39884] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::dff2ab13(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9ac9ff000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   ├─ [36785] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 999999999 [9.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   │   │   ├─ [36417] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 999999999 [9.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x18457e61) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [2645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   ├─ emit Transfer(from: 0xD258029cF5a177e3306E09Fbea63424543a505c0, to: 0x0000000000000000000000000000000000000000, value: 889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0xD258029cF5a177e3306E09Fbea63424543a505c0, 999999999 [9.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ emit Exit(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 999999999 [9.999e8], param3: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param4: 889256448 [8.892e8])
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   └─ ← [Return]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   ├─ [8324] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::decreaseTotalPendingShares(889256448 [8.892e8])
    │   │   │   │   ├─ [7977] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::decreaseTotalPendingShares(889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x41769a43) [staticcall]
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 889256448 [8.892e8], : 0)
    │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   └─ ← [Return]
    │   │   │   ├─ emit RedeemFulfilled(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 889256448 [8.892e8], param2: 999999999 [9.999e8], param3: 999999999 [9.999e8])
    │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    ├─ [2564] 0xD258029cF5a177e3306E09Fbea63424543a505c0::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2214] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 999999999 [9.999e8]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [112089] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [999999999 [9.999e8]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] }))
    │   ├─ [111775] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [999999999 [9.999e8]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1257] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::inspect(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4449] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [917] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::decodeUsePrevHookAmount(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5933] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0xba087652…<100 bytes redacted> }), Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [12321] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [1210] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   │   │   │   ├─ [863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 0
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [36336] 0xD258029cF5a177e3306E09Fbea63424543a505c0::redeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [35977] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::redeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0xba087652) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [29629] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::e8d62f74(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c0000000000000000000000003600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   ├─ [971] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f356b38f(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [23954] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9ac9ff) [delegatecall]
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 999999999 [9.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   │   │   ├─ emit Withdraw(sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, receiver: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 999999999 [9.999e8], shares: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9442] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   ├─ emit HookExecuted(hook: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x955449be…<85 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] console::log("exit: USDC claimed:", 999999999 [9.999e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::warp(1797327648 [1.797e9])
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x000000000000000000000000000000000000000000000000000000003b9ac9ff)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, slot: 32170841929692439001875353452459537651038122818907666907080734104086316531300 [3.217e76])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x000000000000000000000000000000000000000000000000000000003c33607f)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 1009999999 [1.009e9]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [199271] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31], hookCalldata: [0x955449be…<230 bytes redacted>], expectedAssetsOrSharesOut: [100000000 [1e8]], globalProofs: [[]], strategyProofs: [[0xa1ef132a7178f574d9da3361c487e313be3b477109567164e2205a7483c5380d, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] }))
    │   ├─ [198933] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31], hookCalldata: [0x955449be…<230 bytes redacted>], expectedAssetsOrSharesOut: [100000000 [1e8]], globalProofs: [[]], strategyProofs: [[0xa1ef132a7178f574d9da3361c487e313be3b477109567164e2205a7483c5380d, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [3739] MorphoRepayAndWithdrawHookV2::inspect(0x955449be…<230 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0x1b09f15f…<132 bytes redacted>
    │   │   ├─ [4243] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31, hookArgs: 0x1b09f15f…<132 bytes redacted>, globalProof: [], strategyProof: [0xa1ef132a7178f574d9da3361c487e313be3b477109567164e2205a7483c5380d, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [1028] MorphoRepayAndWithdrawHookV2::decodeUsePrevHookAmount(0x955449be…<230 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1506] MorphoRepayAndWithdrawHookV2::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [29177] MorphoRepayAndWithdrawHookV2::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<230 bytes redacted>) [staticcall]
    │   │   │   ├─ [1045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 993497825373207 [9.934e14], collateral: 100000000 [1e8] })
    │   │   │   ├─ [929] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::market(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d) [staticcall]
    │   │   │   │   └─ ← [Return] Market({ totalSupplyAssets: 150305378517845 [1.503e14], totalSupplyShares: 149466792484396124534 [1.494e20], totalBorrowAssets: 72681124350911 [7.268e13], totalBorrowShares: 72208538988309679601 [7.22e19], lastUpdate: 1797241248 [1.797e9], fee: 0 })
    │   │   │   ├─ [3356] 0xF02615d094Fc02fC031C35fe705e175aA4653f20::borrowRateView(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }), Market({ totalSupplyAssets: 150305378517845 [1.503e14], totalSupplyShares: 149466792484396124534 [1.494e20], totalBorrowAssets: 72681124350911 [7.268e13], totalBorrowShares: 72208538988309679601 [7.22e19], lastUpdate: 1797241248 [1.797e9], fee: 0 })) [staticcall]
    │   │   │   │   └─ ← [Return] 301602849 [3.016e8]
    │   │   │   ├─ [1045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 993497825373207 [9.934e14], collateral: 100000000 [1e8] })
    │   │   │   ├─ [1045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 993497825373207 [9.934e14], collateral: 100000000 [1e8] })
    │   │   │   └─ ← [Return] [Execution({ target: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31, value: 0, callData: 0x2ae2fe3d…<388 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 0, callData: 0x20b76e81…<324 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, value: 0, callData: 0x8720316d…<260 bytes redacted> }), Execution({ target: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31, value: 0, callData: 0x05b4fe91…<388 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [31327] MorphoRepayAndWithdrawHookV2::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<230 bytes redacted>)
    │   │   │   ├─ [12148] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::accrueInterest(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }))
    │   │   │   │   ├─ [5339] 0xF02615d094Fc02fC031C35fe705e175aA4653f20::borrowRate(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }), Market({ totalSupplyAssets: 150305378517845 [1.503e14], totalSupplyShares: 149466792484396124534 [1.494e20], totalBorrowAssets: 72681124350911 [7.268e13], totalBorrowShares: 72208538988309679601 [7.22e19], lastUpdate: 1797241248 [1.797e9], fee: 0 }))
    │   │   │   │   │   ├─  emit topic 0: 0x7120161a7b3d31251e01294ab351ef15a41b91659a36032e4641bb89b121e321
    │   │   │   │   │   │        topic 1: 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d
    │   │   │   │   │   │           data: 0x0000000000000000000000000000000000000000000000000000000011fa1821000000000000000000000000000000000000000000000000000000001aaaa37b
    │   │   │   │   │   └─ ← [Return] 301602849 [3.016e8]
    │   │   │   │   ├─  emit topic 0: 0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87
    │   │   │   │   │        topic 1: 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d
    │   │   │   │   │           data: 0x00000000…<96 bytes redacted>
    │   │   │   │   └─ ← [Return]
    │   │   │   ├─ [1045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 993497825373207 [9.934e14], collateral: 100000000 [1e8] })
    │   │   │   ├─ [929] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::market(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d) [staticcall]
    │   │   │   │   └─ ← [Return] Market({ totalSupplyAssets: 150307272502594 [1.503e14], totalSupplyShares: 149466792484396124534 [1.494e20], totalBorrowAssets: 72683018335660 [7.268e13], totalBorrowShares: 72208538988309679601 [7.22e19], lastUpdate: 1797327648 [1.797e9], fee: 0 })
    │   │   │   ├─ [1045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 993497825373207 [9.934e14], collateral: 100000000 [1e8] })
    │   │   │   ├─ [1045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 993497825373207 [9.934e14], collateral: 100000000 [1e8] })
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 1009999999 [1.009e9]
    │   │   │   ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2786] 0x3600000000000000000000000000000000000000::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 1000026059 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [10397] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::repay(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }), 0, 993497825373207 [9.934e14], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x)
    │   │   │   ├─  emit topic 0: 0x52acb05cebbd3cd39715469f22afbf5a17496295ef3bc9bb5944056c63ccaa09
    │   │   │   │        topic 1: 0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d
    │   │   │   │        topic 2: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │        topic 3: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │           data: 0x000000000000000000000000000000000000000000000000000000003b9b2fcb00000000000000000000000000000000000000000000000000038794bcf76c17
    │   │   │   ├─ [1857] 0x3600000000000000000000000000000000000000::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 1000026059 [1e9])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] 1000026059 [1e9], 993497825373207 [9.934e14]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [32811] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::withdrawCollateral(MarketParams({ loanToken: 0x3600000000000000000000000000000000000000, collateralToken: 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0, oracle: 0x2AA87fF48933Ce6aBA240BEE916Fc2e6Ec1e51Ab, irm: 0xF02615d094Fc02fC031C35fe705e175aA4653f20, lltv: 860000000000000000 [8.6e17] }), 100000000 [1e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ emit WithdrawCollateral(param0: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c, param1: 0x1b09F15F78856A36A21B90cC7e1aBBc29225815d, param2: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param3: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param4: 100000000 [1e8])
    │   │   │   ├─ [25263] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 100000000 [1e8])
    │   │   │   │   ├─ [24563] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 100000000 [1e8]) [delegatecall]
    │   │   │   │   │   ├─ emit Transfer(from: 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 100000000 [1e8])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7587] MorphoRepayAndWithdrawHookV2::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<230 bytes redacted>)
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 9973940 [9.973e6]
    │   │   │   ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 100000000 [1e8]
    │   │   │   │   └─ ← [Return] 100000000 [1e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2485] MorphoRepayAndWithdrawHookV2::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1148] MorphoRepayAndWithdrawHookV2::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 100000000 [1e8]
    │   │   ├─ emit HookExecuted(hook: MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31], prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0x1b09F15F78856A36A21B90cC7e1aBBc29225815d, usePrevHookAmount: false, hookCalldata: 0x955449be…<230 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [1045] 0x34CD04070dD72b14E241112F6d83812Df5Af7fCD::position(0xc2db905f174e5defcce01d321b09f15f78856a36a21b90cc7e1abbc29225815d, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] Position({ supplyShares: 0, borrowShares: 0, collateral: 0 })
    ├─ [0] console::log("close: borrow shares / collateral left:", 0, 0) [staticcall]
    │   └─ ← [Stop]
    ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 100000000 [1e8]
    │   └─ ← [Return] 100000000 [1e8]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 9973940 [9.973e6]
    ├─ [0] console::log("close: cirBTC back / USDC left from reserve:", 100000000 [1e8], 9973940 [9.973e6]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::assertEq(0, 0, "debt repaid in full") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "collateral released") [staticcall]
    │   └─ ← [Return]
    ├─ [1250] 0x171A4217b86A807A64eB94757Db6849fb4bDbAA0::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [553] 0xC6061272419BB754a6C0386D1DF81ddb3Fe5cF3c::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 100000000 [1e8]
    │   └─ ← [Return] 100000000 [1e8]
    ├─ [0] VM::assertEq(100000000 [1e8], 100000000 [1e8], "cirBTC back to the strategy") [staticcall]
    │   └─ ← [Return]
    └─ ← [Stop]

[PASS] test_LiveSmoke_OutputFloors_DepositRequestClaim() (gas: 39096469)
Logs:
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  quote via previewDeposit
  deposit: quoted / minted nOPAL: 889256448 889256448
  request: floor = shares passes; 0 is also accepted (no USDC at this step)
  claim: maxWithdraw quote / USDC received: 999999999 999999999

Traces:
  [39676369] NestArcStrategyLiveSmokeFork::test_LiveSmoke_OutputFloors_DepositRequestClaim()
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x1851A98471ADE4a115B6FB7bd42934a200e58d9E) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "old fleet ApproveERC20Hook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] false
    ├─ [0] VM::assertFalse(false, "manifest ApproveERC20Hook not registered yet") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "RequestRedeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "Redeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest deposit hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest update hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [7710] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   ├─ [2863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    ├─ [0] VM::assertEq(0x3600000000000000000000000000000000000000, 0x3600000000000000000000000000000000000000, "fixture drift: vault asset") [staticcall]
    │   └─ ← [Return]
    ├─ [211049] → new ArcUsdcStandIn@0x5615dEB798BB3E4dFa0139dFa1b3D433Cc23b72f
    │   └─ ← [Return] 1054 bytes of code
    ├─ [0] VM::etch(0x3600000000000000000000000000000000000000, 0x60806040…<1054 bytes redacted>)
    │   └─ ← [Return]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [16101722] → new ArcPilotDeployHarness@0x2e234DAe75C793f67A35089C9d99245E1C58470b
    │   └─ ← [Return] 80261 bytes of code
    ├─ [19107052] ArcPilotDeployHarness::deployPilotHooks()
    │   ├─ [0] VM::getCode("script/locked-bytecode/ApproveAndDepositNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<7745 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "ApproveAndDepositNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x4c377adcb7887629b5112eaafe530389494bc5cda540bfdedc616fb941acc2b6, 0x62b1f27048fbaebaf04a0bc7ed5510adb4ab13b03c0e561f0cd270440cad8e89, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    │   ├─ [1583416] Create2Deployer::create2()
    │   │   ├─ [1547818] → new ApproveAndDepositNestVaultHook@0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
    │   │   │   └─ ← [Return] 7620 bytes of code
    │   │   └─ ← [Return] 0x94a20afffa0ce7257445a1ec644043a6be0d3c24
    │   ├─ [0] console::log("  [+] %s deployed at:", "ApproveAndDepositNestVaultHook", ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "ApproveAndDepositNestVaultHook", 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\"}"
    │   ├─ [0] VM::getCode("script/locked-bytecode/UpdateRedeemNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<5961 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "UpdateRedeemNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xedbe62ca2e432e41deaf06b274acc8886d39d9e47e2355e8a8ef0e96f92da7f5, 0xf41d56ad18fa43f596a12d34d603bd399bebc08f92d0b0d85bb491de3fc04650, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    │   ├─ [1201684] Create2Deployer::create2()
    │   │   ├─ [1166917] → new UpdateRedeemNestVaultHook@0x76a508261872e611850Bc344388e01403045CA9D
    │   │   │   └─ ← [Return] 5817 bytes of code
    │   │   └─ ← [Return] 0x76a508261872e611850bc344388e01403045ca9d
    │   ├─ [0] console::log("  [+] %s deployed at:", "UpdateRedeemNestVaultHook", UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "UpdateRedeemNestVaultHook", 0x76a508261872e611850Bc344388e01403045CA9D)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Nest hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyAndBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<9373 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<10669 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayAndWithdrawHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<11543 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8785 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8191 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoWithdrawCollateralHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8518 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoHealthCheckHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<7666 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyAndBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xd74f25d1b8c6d751fad4cd8ee6648eac810e9d9347a0445ec9c0bd08abd90ab8, 0x5b7d159fc7360a2a2404da97002d1ecf954562c4731aa233f5986abe9fe58e7a, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    │   ├─ [1852568] Create2Deployer::create2()
    │   │   ├─ [1816203] → new MorphoSupplyAndBorrowHookV2@0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
    │   │   │   └─ ← [Return] 9058 bytes of code
    │   │   └─ ← [Return] 0xd39b112fa30a955c4ac9601f50b33c6fe102705f
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyAndBorrowHookV2", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyAndBorrowHookV2", 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x90594f9458f45e48f69585dbb09b171708745a2f1352f8b19fc7084422674285, 0x5817124e6a12c3f6c265766f94b679b48536d62c421b756dff18f475f4f43407, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]
    │   ├─ [2108903] Create2Deployer::create2()
    │   │   ├─ [2071913] → new MorphoRepayHookV2@0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
    │   │   │   └─ ← [Return] 10335 bytes of code
    │   │   └─ ← [Return] 0xa8ad6ded40b1183f2515135a117a6c499fbe2ae9
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayHookV2", MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayHookV2", 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayAndWithdrawHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x945ad10419f49a8a2efd18f31bd56e9191788b2654fbab06bfa5884b0c1f2980, 0x0a21957b1222f386db5d7a94d72898c255ed788efc4fdb2578e3ab99e34cd1cb, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    │   ├─ [2281545] Create2Deployer::create2()
    │   │   ├─ [2244141] → new MorphoRepayAndWithdrawHookV2@0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
    │   │   │   └─ ← [Return] 11195 bytes of code
    │   │   └─ ← [Return] 0xc5c6d59f11c8f77cb36cae0d1ffce80c08bb3b31
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayAndWithdrawHookV2", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayAndWithdrawHookV2", 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x6a02ae80f91c9c8ca63c8d2e2020394c2323b1b437315ba24260b10049bbe9ca, 0x7ac726c44dfd8cb1f651140910e405ba38bc46e5bea1c56d6673d0af89a7015e, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]
    │   ├─ [1734960] Create2Deployer::create2()
    │   │   ├─ [1698867] → new MorphoSupplyHookV2@0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
    │   │   │   └─ ← [Return] 8472 bytes of code
    │   │   └─ ← [Return] 0x9e0b43bac18ee80324f52e69d277fb9628ee3d09
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyHookV2", MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyHookV2", 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x71d02b21cac7d9e316c8f4bfd8cf5cefa04ea3c2d4e4639622a404e64936ce8c, 0xeab3a127f604182cecc3e348556a21394b56e69a2eb0982f06661b39848132b8, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]
    │   ├─ [1619904] Create2Deployer::create2()
    │   │   ├─ [1584096] → new MorphoBorrowHookV2@0x6D577aAc204B59E507805a2255BE94620dA85D84
    │   │   │   └─ ← [Return] 7899 bytes of code
    │   │   └─ ← [Return] 0x6d577aac204b59e507805a2255be94620da85d84
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoBorrowHookV2", MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoBorrowHookV2", 0x6D577aAc204B59E507805a2255BE94620dA85D84)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoWithdrawCollateralHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x5fd1516a9ff270fedd407889e6c4c8eebd812768fef09ca47e40f019c844447d, 0xad1eec14b0ed89c9cf3a21d417bdd33f65559249123cc176a293aa666c36c5a1, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]
    │   ├─ [1684154] Create2Deployer::create2()
    │   │   ├─ [1648181] → new MorphoWithdrawCollateralHookV2@0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
    │   │   │   └─ ← [Return] 8219 bytes of code
    │   │   └─ ← [Return] 0xe27bc3b3b707fb303ea91712d45926ed42e55e6c
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoWithdrawCollateralHookV2", MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoWithdrawCollateralHookV2", 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoHealthCheckHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x23b74859d0380243c7765eab9b98abcf4615f8fb93c81ea1a4723e6828dc570f, 0x378cd8c388f3d551d896984bb8fb8c46e257ab95abaee52c536a52b31eb49a63, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]
    │   ├─ [1515339] Create2Deployer::create2()
    │   │   ├─ [1479771] → new MorphoHealthCheckHook@0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
    │   │   │   └─ ← [Return] 7378 bytes of code
    │   │   └─ ← [Return] 0x5d01b52b4acc8f78fd595addb6ba0a748c5aaee6
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoHealthCheckHook", MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoHealthCheckHook", 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoHealthCheckHook\":\"0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Morpho V2 hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   └─ ← [Stop]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("ApproveAndDepositNestVaultHook") [staticcall]
    │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("UpdateRedeemNestVaultHook") [staticcall]
    │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoSupplyAndBorrowHookV2") [staticcall]
    │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoRepayAndWithdrawHookV2") [staticcall]
    │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    ├─ [0] VM::assertEq(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], "Nest deposit hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], "Nest update hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(9058, 0, "MorphoSupplyAndBorrowHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(11195 [1.119e4], 0, "MorphoRepayAndWithdrawHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] console::log("prod address MorphoSupplyAndBorrowHookV2 :", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("prod address MorphoRepayAndWithdrawHookV2:", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Stop]
    ├─ [2804] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::hasRole(0x7935bd0ae54bc31f548c14dba4d37c5c64b3f8ca900cb468fb8abd54d5894f55, 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "role holder drift") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::startPrank(0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC)
    │   └─ ← [Return]
    ├─ [51765] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   ├─ emit HookApproved(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   ├─ emit HookApproved(hook: UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   └─ ← [Stop]
    ├─ [44965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   ├─ emit HookApproved(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   ├─ emit HookApproved(hook: MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   ├─ emit HookApproved(hook: MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   └─ ← [Stop]
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06]
    ├─ [0] VM::label(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], "pilotManager")
    │   └─ ← [Return]
    ├─ [2359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   └─ ← [Return] 300
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485]
    ├─ [0] VM::label(pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485], "pilotFees")
    │   └─ ← [Return]
    ├─ [955084] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::createVault(VaultCreationParams({ asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", mainManager: 0xAE99aC95367787682B1235841C72EA887ADEaA06, secondaryManagers: [], minUpdateInterval: 0, maxStaleness: 30000 [3e4], feeConfig: FeeConfig({ performanceFeeBps: 0, managementFeeBps: 0, recipient: 0x48553E47Eb1447B103228B33dBACE844396b9485 }) }))
    │   ├─ [9031] → new <unknown>@0xC3076B994ca117EfC35891dC19a73b6A61b4B92a
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x13710157e777b27e0781E40766c713A790C68b2C
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [260895] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   ├─ [258178] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C) [delegatecall]
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(asset: 0x3600000000000000000000000000000000000000, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [26497] 0x13710157e777b27e0781E40766c713A790C68b2C::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   ├─ [23828] 0x8982cf48eaB6616f2892888410afad9b0CD2BC9B::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a) [delegatecall]
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [192842] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485))
    │   │   ├─ [190155] 0x770abd170404B8ed8182c04f380E567e647b457D::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485)) [delegatecall]
    │   │   │   ├─ [575] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::asset() [staticcall]
    │   │   │   │   ├─ [409] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [523] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::decimals() [staticcall]
    │   │   │   │   ├─ [357] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   └─ ← [Return] 6
    │   ├─ [359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   │   └─ ← [Return] 300
    │   ├─ emit VaultDeployed(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C, asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", nonce: 0)
    │   ├─ emit PPSUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, pps: 1000000 [1e6], timestamp: 1797240347 [1.797e9])
    │   └─ ← [Return] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C
    ├─ [0] console::log("strategy:", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [49685] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::proposeStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   ├─ emit StrategyHooksRootUpdateProposed(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, proposer: pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], root: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, effectiveTime: 1797241247 [1.797e9])
    │   └─ ← [Stop]
    ├─ [413] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getHooksRootUpdateTimelock() [staticcall]
    │   └─ ← [Return] 900
    ├─ [0] VM::warp(1797241248 [1.797e9])
    │   └─ ← [Return]
    ├─ [25270] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::executeStrategyHooksRootUpdate(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   ├─ emit StrategyHooksRootUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, oldRoot: 0x0000000000000000000000000000000000000000000000000000000000000000, newRoot: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   └─ ← [Stop]
    ├─ [656] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
    ├─ [0] VM::assertEq(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, "root installed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::toString(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2) [staticcall]
    │   └─ ← [Return] "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2"
    ├─ [0] console::log("strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot):", "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] "0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction' | python3 -c 'import json,sys; d=json.load(sys.stdin)[\"data\"]; assert d[\"isCompliant\"], d.get(\"reason\"); print(d[\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 32170841929692439001875353452459537651038122818907666907080734104086316531300 [3.217e76])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, slot: 32170841929692439001875353452459537651038122818907666907080734104086316531300 [3.217e76])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x000000000000000000000000000000000000000000000000000000003b9aca00)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 1000000000 [1e9]
    ├─ [30768] 0xD258029cF5a177e3306E09Fbea63424543a505c0::previewDeposit(1000000000 [1e9]) [staticcall]
    │   ├─ [30418] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::previewDeposit(1000000000 [1e9]) [delegatecall]
    │   │   ├─ [7781] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   ├─ [2931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   ├─ [5372] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   └─ ← [Return] 6
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] console::log("quote via previewDeposit") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [0] VM::expectRevert(custom error 0xc31eb0e0: 7bfed4a400000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ [398509] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [889256449 [8.892e8]], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [398101] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [889256449 [8.892e8]], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [2645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2708] ApproveAndDepositNestVaultHook::inspect(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029c…<80 bytes redacted>
    │   │   ├─ [8474] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, hookArgs: 0xd258029c…<80 bytes redacted>, globalProof: [], strategyProof: [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [986] ApproveAndDepositNestVaultHook::decodeUsePrevHookAmount(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] ApproveAndDepositNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [13017] ApproveAndDepositNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x2ae2fe3d…<708 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, value: 0, callData: 0x16c730be…<580 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x05b4fe91…<708 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9555] ApproveAndDepositNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2786] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [281070] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [276121] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [2893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [77869] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   │   │   ├─ [72920] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   │   │   ├─ [7343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [47307] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xfc1a3228…<65 bytes redacted>))
    │   │   │   │   │   │   │   ├─ [42090] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xfc1a3228…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xd998eadf67ae6e0010e491a51529e03e6c760ba96dcf4619c9793598d9e56f25, 27, 114029122056508681477436500711326772118093587693482304427570512299947649539263, 41409342028334954188735269921928694597530396326012806317030258884526656948853) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7
    │   │   │   │   │   │   │   │   ├─ emit StatementValidated(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, param2: 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, param3: 0, param4: "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", param5: "<uuid redacted>", param6: 1797243950 [1.797e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [23757] 0x3600000000000000000000000000000000000000::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [129961] 0xD258029cF5a177e3306E09Fbea63424543a505c0::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   │   │   ├─ [129608] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   │   │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x6e553f65) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [108188] 0x75258e4991d7b7bbb3F25fD07E47816A62BdDFeA::7904fa13(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f100000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000036000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001) [delegatecall]
    │   │   │   │   │   │   │   ├─ [354] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::711ec802(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c2000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ [26607] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9aca00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9aca00
    │   │   │   │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ [47716] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::56a527a2(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003b9aca0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [43032] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   ├─ [42664] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x39d6ba32) [staticcall]
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   │   │   │   ├─ [1857] 0x3600000000000000000000000000000000000000::transferFrom(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x0000000000000000000000000000000000000000, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   ├─ emit Enter(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 1000000000 [1e9], param3: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param4: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0)
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ emit Deposit(sender: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 1000000000 [1e9], shares: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─  emit topic 0: 0x8d919ce55dbd0ee9422db60f9a1133c5646440fabbc596eef82456394f9c7df3
    │   │   │   │   │        topic 1: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │   │        topic 2: 0x0000000000000000000000003600000000000000000000000000000000000000
    │   │   │   │   │           data: 0x00000000…<128 bytes redacted>
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9309] ApproveAndDepositNestVaultHook::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] ApproveAndDepositNestVaultHook::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] ApproveAndDepositNestVaultHook::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   └─ ← [Revert] MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET()
    │   └─ ← [Revert] MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET()
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [408430] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [889256448 [8.892e8]], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [408024] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [889256448 [8.892e8]], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [2645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2708] ApproveAndDepositNestVaultHook::inspect(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029c…<80 bytes redacted>
    │   │   ├─ [8474] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, hookArgs: 0xd258029c…<80 bytes redacted>, globalProof: [], strategyProof: [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [986] ApproveAndDepositNestVaultHook::decodeUsePrevHookAmount(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] ApproveAndDepositNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [13017] ApproveAndDepositNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x2ae2fe3d…<708 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, value: 0, callData: 0x16c730be…<580 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x05b4fe91…<708 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9555] ApproveAndDepositNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2786] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [281070] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [276121] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [2893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [77869] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   │   │   ├─ [72920] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   │   │   ├─ [7343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [47307] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xfc1a3228…<65 bytes redacted>))
    │   │   │   │   │   │   │   ├─ [42090] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xfc1a3228…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xd998eadf67ae6e0010e491a51529e03e6c760ba96dcf4619c9793598d9e56f25, 27, 114029122056508681477436500711326772118093587693482304427570512299947649539263, 41409342028334954188735269921928694597530396326012806317030258884526656948853) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7
    │   │   │   │   │   │   │   │   ├─ emit StatementValidated(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, param2: 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, param3: 0, param4: "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", param5: "<uuid redacted>", param6: 1797243950 [1.797e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [23757] 0x3600000000000000000000000000000000000000::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [129961] 0xD258029cF5a177e3306E09Fbea63424543a505c0::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   │   │   ├─ [129608] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   │   │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x6e553f65) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [108188] 0x75258e4991d7b7bbb3F25fD07E47816A62BdDFeA::7904fa13(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f100000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000036000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001) [delegatecall]
    │   │   │   │   │   │   │   ├─ [354] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::711ec802(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c2000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ [26607] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9aca00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9aca00
    │   │   │   │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ [47716] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::56a527a2(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003b9aca0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [43032] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   ├─ [42664] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x39d6ba32) [staticcall]
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   │   │   │   ├─ [1857] 0x3600000000000000000000000000000000000000::transferFrom(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x0000000000000000000000000000000000000000, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   ├─ emit Enter(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 1000000000 [1e9], param3: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param4: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0)
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ emit Deposit(sender: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 1000000000 [1e9], shares: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─  emit topic 0: 0x8d919ce55dbd0ee9422db60f9a1133c5646440fabbc596eef82456394f9c7df3
    │   │   │   │   │        topic 1: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │   │        topic 2: 0x0000000000000000000000003600000000000000000000000000000000000000
    │   │   │   │   │           data: 0x00000000…<128 bytes redacted>
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9309] ApproveAndDepositNestVaultHook::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] ApproveAndDepositNestVaultHook::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] ApproveAndDepositNestVaultHook::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x955449be…<561 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] console::log("deposit: quoted / minted nOPAL:", 889256448 [8.892e8], 889256448 [8.892e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::assertEq(889256448 [8.892e8], 889256448 [8.892e8], "sync deposit mints the quoted shares") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [0] VM::expectRevert(custom error 0xc31eb0e0: 7bfed4a400000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ [281174] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 889256449 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [280766] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 889256449 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1576] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::inspect(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4461] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, hookArgs: 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [923] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::decodeUsePrevHookAmount(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [7439] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x2ae2fe3d…<260 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x05b4fe91…<260 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4113] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4913] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   ├─ [4560] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0)
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [22713] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   ├─ [22360] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1875] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0x0000000000000000000000000000000000000000, usePrevHookAmount: false, hookCalldata: 0x00000000…<125 bytes redacted>)
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1279] 0x343Cd015339Be39d62d220313654600BbC24cd08::inspect(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4451] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x343Cd015339Be39d62d220313654600BbC24cd08, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [895] 0x343Cd015339Be39d62d220313654600BbC24cd08::decodeUsePrevHookAmount(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1550] 0x343Cd015339Be39d62d220313654600BbC24cd08::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5955] 0x343Cd015339Be39d62d220313654600BbC24cd08::build(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0x7d41c86e…<100 bytes redacted> }), Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7158] 0x343Cd015339Be39d62d220313654600BbC24cd08::preExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [131230] 0xD258029cF5a177e3306E09Fbea63424543a505c0::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [130871] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x7d41c86e) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [40600] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   ├─ [33998] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [33639] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [4645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, to: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003500fa00
    │   │   │   │   ├─ [81522] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::28a99b80(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   ├─ [741] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f1ea5e79(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [32155] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::increaseTotalPendingShares(889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [31808] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::increaseTotalPendingShares(889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x3e1bc6f3) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 0, : 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ emit RedeemRequest(controller: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, requestId: 0, sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Return] 0
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [8897] 0x343Cd015339Be39d62d220313654600BbC24cd08::postExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] 0x343Cd015339Be39d62d220313654600BbC24cd08::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] 0x343Cd015339Be39d62d220313654600BbC24cd08::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   └─ ← [Revert] MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET()
    │   └─ ← [Revert] MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET()
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [287639] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 889256448 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [287233] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 889256448 [8.892e8]], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1576] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::inspect(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4461] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, hookArgs: 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [923] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::decodeUsePrevHookAmount(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [7439] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x2ae2fe3d…<260 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x05b4fe91…<260 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4113] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4913] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   ├─ [4560] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0)
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [22713] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   ├─ [22360] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1875] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0x0000000000000000000000000000000000000000, usePrevHookAmount: false, hookCalldata: 0x00000000…<125 bytes redacted>)
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1279] 0x343Cd015339Be39d62d220313654600BbC24cd08::inspect(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4451] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x343Cd015339Be39d62d220313654600BbC24cd08, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [895] 0x343Cd015339Be39d62d220313654600BbC24cd08::decodeUsePrevHookAmount(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1550] 0x343Cd015339Be39d62d220313654600BbC24cd08::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5955] 0x343Cd015339Be39d62d220313654600BbC24cd08::build(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0x7d41c86e…<100 bytes redacted> }), Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7158] 0x343Cd015339Be39d62d220313654600BbC24cd08::preExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [131230] 0xD258029cF5a177e3306E09Fbea63424543a505c0::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [130871] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x7d41c86e) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [40600] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   ├─ [33998] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [33639] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [4645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, to: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003500fa00
    │   │   │   │   ├─ [81522] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::28a99b80(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   ├─ [741] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f1ea5e79(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [32155] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::increaseTotalPendingShares(889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [31808] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::increaseTotalPendingShares(889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x3e1bc6f3) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 0, : 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ emit RedeemRequest(controller: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, requestId: 0, sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Return] 0
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [8897] 0x343Cd015339Be39d62d220313654600BbC24cd08::postExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] 0x343Cd015339Be39d62d220313654600BbC24cd08::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] 0x343Cd015339Be39d62d220313654600BbC24cd08::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x343Cd015339Be39d62d220313654600BbC24cd08, prevHook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x00000000…<85 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [0] console::log("request: floor = shares passes; 0 is also accepted (no USDC at this step)") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::prank(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7)
    │   └─ ← [Return]
    ├─ [116735] 0xD258029cF5a177e3306E09Fbea63424543a505c0::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8])
    │   ├─ [116382] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8]) [delegatecall]
    │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x36ac15ef) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   ├─ [104037] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::9298f117(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165000000000000000000000000360000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001128b7) [delegatecall]
    │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [614] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::9d56ffbb(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000000000000000000000000000000000003b9ac9ff) [delegatecall]
    │   │   │   │   └─ ← [Stop]
    │   │   │   ├─ [39884] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::dff2ab13(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9ac9ff000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   ├─ [36785] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 999999999 [9.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   │   │   ├─ [36417] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 999999999 [9.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x18457e61) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [2645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   ├─ emit Transfer(from: 0xD258029cF5a177e3306E09Fbea63424543a505c0, to: 0x0000000000000000000000000000000000000000, value: 889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0xD258029cF5a177e3306E09Fbea63424543a505c0, 999999999 [9.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ emit Exit(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 999999999 [9.999e8], param3: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param4: 889256448 [8.892e8])
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   └─ ← [Return]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   ├─ [8324] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::decreaseTotalPendingShares(889256448 [8.892e8])
    │   │   │   │   ├─ [7977] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::decreaseTotalPendingShares(889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x41769a43) [staticcall]
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 889256448 [8.892e8], : 0)
    │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   └─ ← [Return]
    │   │   │   ├─ emit RedeemFulfilled(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 889256448 [8.892e8], param2: 999999999 [9.999e8], param3: 999999999 [9.999e8])
    │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    ├─ [2564] 0xD258029cF5a177e3306E09Fbea63424543a505c0::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2214] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 999999999 [9.999e8]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [0] VM::expectRevert(custom error 0xc31eb0e0: 7bfed4a400000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ [106053] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [1000000000 [1e9]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] }))
    │   ├─ [105737] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [1000000000 [1e9]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1257] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::inspect(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4449] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [917] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::decodeUsePrevHookAmount(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5933] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0xba087652…<100 bytes redacted> }), Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [12321] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [1210] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   │   │   │   ├─ [863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 0
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [36336] 0xD258029cF5a177e3306E09Fbea63424543a505c0::redeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [35977] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::redeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0xba087652) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [29629] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::e8d62f74(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c0000000000000000000000003600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   ├─ [971] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f356b38f(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [23954] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9ac9ff) [delegatecall]
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 999999999 [9.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   │   │   ├─ emit Withdraw(sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, receiver: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 999999999 [9.999e8], shares: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9442] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   └─ ← [Revert] MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET()
    │   └─ ← [Revert] MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET()
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [112089] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [999999999 [9.999e8]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] }))
    │   ├─ [111775] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [999999999 [9.999e8]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1257] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::inspect(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4449] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [917] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::decodeUsePrevHookAmount(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5933] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0xba087652…<100 bytes redacted> }), Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [12321] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [1210] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   │   │   │   ├─ [863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 0
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [36336] 0xD258029cF5a177e3306E09Fbea63424543a505c0::redeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [35977] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::redeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0xba087652) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [29629] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::e8d62f74(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c0000000000000000000000003600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   ├─ [971] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f356b38f(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [23954] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9ac9ff) [delegatecall]
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 999999999 [9.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   │   │   ├─ emit Withdraw(sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, receiver: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 999999999 [9.999e8], shares: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9ac9ff
    │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9442] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 999999999 [9.999e8]
    │   │   ├─ emit HookExecuted(hook: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x955449be…<85 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] console::log("claim: maxWithdraw quote / USDC received:", 999999999 [9.999e8], 999999999 [9.999e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 999999999 [9.999e8]
    ├─ [0] VM::assertEq(999999999 [9.999e8], 999999999 [9.999e8], "claim pays the quote") [staticcall]
    │   └─ ← [Return]
    └─ ← [Stop]

[PASS] test_LiveSmoke_PartialFillBeforeResize_StaleRefused_RebuiltPasses() (gas: 38449496)
Logs:
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  stale resize refused: PENDING_REDEEM_MISMATCH
  rebuilt resize: pending / claimable after: 311239757 266776934

Traces:
  [38887296] NestArcStrategyLiveSmokeFork::test_LiveSmoke_PartialFillBeforeResize_StaleRefused_RebuiltPasses()
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x1851A98471ADE4a115B6FB7bd42934a200e58d9E) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "old fleet ApproveERC20Hook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] false
    ├─ [0] VM::assertFalse(false, "manifest ApproveERC20Hook not registered yet") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "RequestRedeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "Redeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest deposit hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest update hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [7710] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   ├─ [2863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    ├─ [0] VM::assertEq(0x3600000000000000000000000000000000000000, 0x3600000000000000000000000000000000000000, "fixture drift: vault asset") [staticcall]
    │   └─ ← [Return]
    ├─ [211049] → new ArcUsdcStandIn@0x5615dEB798BB3E4dFa0139dFa1b3D433Cc23b72f
    │   └─ ← [Return] 1054 bytes of code
    ├─ [0] VM::etch(0x3600000000000000000000000000000000000000, 0x60806040…<1054 bytes redacted>)
    │   └─ ← [Return]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [16101722] → new ArcPilotDeployHarness@0x2e234DAe75C793f67A35089C9d99245E1C58470b
    │   └─ ← [Return] 80261 bytes of code
    ├─ [19107052] ArcPilotDeployHarness::deployPilotHooks()
    │   ├─ [0] VM::getCode("script/locked-bytecode/ApproveAndDepositNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<7745 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "ApproveAndDepositNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x4c377adcb7887629b5112eaafe530389494bc5cda540bfdedc616fb941acc2b6, 0x62b1f27048fbaebaf04a0bc7ed5510adb4ab13b03c0e561f0cd270440cad8e89, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    │   ├─ [1583416] Create2Deployer::create2()
    │   │   ├─ [1547818] → new ApproveAndDepositNestVaultHook@0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
    │   │   │   └─ ← [Return] 7620 bytes of code
    │   │   └─ ← [Return] 0x94a20afffa0ce7257445a1ec644043a6be0d3c24
    │   ├─ [0] console::log("  [+] %s deployed at:", "ApproveAndDepositNestVaultHook", ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "ApproveAndDepositNestVaultHook", 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\"}"
    │   ├─ [0] VM::getCode("script/locked-bytecode/UpdateRedeemNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<5961 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "UpdateRedeemNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xedbe62ca2e432e41deaf06b274acc8886d39d9e47e2355e8a8ef0e96f92da7f5, 0xf41d56ad18fa43f596a12d34d603bd399bebc08f92d0b0d85bb491de3fc04650, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    │   ├─ [1201684] Create2Deployer::create2()
    │   │   ├─ [1166917] → new UpdateRedeemNestVaultHook@0x76a508261872e611850Bc344388e01403045CA9D
    │   │   │   └─ ← [Return] 5817 bytes of code
    │   │   └─ ← [Return] 0x76a508261872e611850bc344388e01403045ca9d
    │   ├─ [0] console::log("  [+] %s deployed at:", "UpdateRedeemNestVaultHook", UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "UpdateRedeemNestVaultHook", 0x76a508261872e611850Bc344388e01403045CA9D)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Nest hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyAndBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<9373 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<10669 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayAndWithdrawHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<11543 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8785 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8191 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoWithdrawCollateralHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8518 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoHealthCheckHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<7666 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyAndBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xd74f25d1b8c6d751fad4cd8ee6648eac810e9d9347a0445ec9c0bd08abd90ab8, 0x5b7d159fc7360a2a2404da97002d1ecf954562c4731aa233f5986abe9fe58e7a, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    │   ├─ [1852568] Create2Deployer::create2()
    │   │   ├─ [1816203] → new MorphoSupplyAndBorrowHookV2@0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
    │   │   │   └─ ← [Return] 9058 bytes of code
    │   │   └─ ← [Return] 0xd39b112fa30a955c4ac9601f50b33c6fe102705f
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyAndBorrowHookV2", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyAndBorrowHookV2", 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x90594f9458f45e48f69585dbb09b171708745a2f1352f8b19fc7084422674285, 0x5817124e6a12c3f6c265766f94b679b48536d62c421b756dff18f475f4f43407, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]
    │   ├─ [2108903] Create2Deployer::create2()
    │   │   ├─ [2071913] → new MorphoRepayHookV2@0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
    │   │   │   └─ ← [Return] 10335 bytes of code
    │   │   └─ ← [Return] 0xa8ad6ded40b1183f2515135a117a6c499fbe2ae9
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayHookV2", MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayHookV2", 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayAndWithdrawHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x945ad10419f49a8a2efd18f31bd56e9191788b2654fbab06bfa5884b0c1f2980, 0x0a21957b1222f386db5d7a94d72898c255ed788efc4fdb2578e3ab99e34cd1cb, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    │   ├─ [2281545] Create2Deployer::create2()
    │   │   ├─ [2244141] → new MorphoRepayAndWithdrawHookV2@0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
    │   │   │   └─ ← [Return] 11195 bytes of code
    │   │   └─ ← [Return] 0xc5c6d59f11c8f77cb36cae0d1ffce80c08bb3b31
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayAndWithdrawHookV2", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayAndWithdrawHookV2", 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x6a02ae80f91c9c8ca63c8d2e2020394c2323b1b437315ba24260b10049bbe9ca, 0x7ac726c44dfd8cb1f651140910e405ba38bc46e5bea1c56d6673d0af89a7015e, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]
    │   ├─ [1734960] Create2Deployer::create2()
    │   │   ├─ [1698867] → new MorphoSupplyHookV2@0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
    │   │   │   └─ ← [Return] 8472 bytes of code
    │   │   └─ ← [Return] 0x9e0b43bac18ee80324f52e69d277fb9628ee3d09
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyHookV2", MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyHookV2", 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x71d02b21cac7d9e316c8f4bfd8cf5cefa04ea3c2d4e4639622a404e64936ce8c, 0xeab3a127f604182cecc3e348556a21394b56e69a2eb0982f06661b39848132b8, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]
    │   ├─ [1619904] Create2Deployer::create2()
    │   │   ├─ [1584096] → new MorphoBorrowHookV2@0x6D577aAc204B59E507805a2255BE94620dA85D84
    │   │   │   └─ ← [Return] 7899 bytes of code
    │   │   └─ ← [Return] 0x6d577aac204b59e507805a2255be94620da85d84
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoBorrowHookV2", MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoBorrowHookV2", 0x6D577aAc204B59E507805a2255BE94620dA85D84)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoWithdrawCollateralHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x5fd1516a9ff270fedd407889e6c4c8eebd812768fef09ca47e40f019c844447d, 0xad1eec14b0ed89c9cf3a21d417bdd33f65559249123cc176a293aa666c36c5a1, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]
    │   ├─ [1684154] Create2Deployer::create2()
    │   │   ├─ [1648181] → new MorphoWithdrawCollateralHookV2@0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
    │   │   │   └─ ← [Return] 8219 bytes of code
    │   │   └─ ← [Return] 0xe27bc3b3b707fb303ea91712d45926ed42e55e6c
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoWithdrawCollateralHookV2", MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoWithdrawCollateralHookV2", 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoHealthCheckHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x23b74859d0380243c7765eab9b98abcf4615f8fb93c81ea1a4723e6828dc570f, 0x378cd8c388f3d551d896984bb8fb8c46e257ab95abaee52c536a52b31eb49a63, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]
    │   ├─ [1515339] Create2Deployer::create2()
    │   │   ├─ [1479771] → new MorphoHealthCheckHook@0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
    │   │   │   └─ ← [Return] 7378 bytes of code
    │   │   └─ ← [Return] 0x5d01b52b4acc8f78fd595addb6ba0a748c5aaee6
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoHealthCheckHook", MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoHealthCheckHook", 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoHealthCheckHook\":\"0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Morpho V2 hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   └─ ← [Stop]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("ApproveAndDepositNestVaultHook") [staticcall]
    │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("UpdateRedeemNestVaultHook") [staticcall]
    │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoSupplyAndBorrowHookV2") [staticcall]
    │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoRepayAndWithdrawHookV2") [staticcall]
    │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    ├─ [0] VM::assertEq(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], "Nest deposit hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], "Nest update hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(9058, 0, "MorphoSupplyAndBorrowHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(11195 [1.119e4], 0, "MorphoRepayAndWithdrawHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] console::log("prod address MorphoSupplyAndBorrowHookV2 :", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("prod address MorphoRepayAndWithdrawHookV2:", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Stop]
    ├─ [2804] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::hasRole(0x7935bd0ae54bc31f548c14dba4d37c5c64b3f8ca900cb468fb8abd54d5894f55, 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "role holder drift") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::startPrank(0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC)
    │   └─ ← [Return]
    ├─ [51765] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   ├─ emit HookApproved(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   ├─ emit HookApproved(hook: UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   └─ ← [Stop]
    ├─ [44965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   ├─ emit HookApproved(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   ├─ emit HookApproved(hook: MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   ├─ emit HookApproved(hook: MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   └─ ← [Stop]
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06]
    ├─ [0] VM::label(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], "pilotManager")
    │   └─ ← [Return]
    ├─ [2359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   └─ ← [Return] 300
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485]
    ├─ [0] VM::label(pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485], "pilotFees")
    │   └─ ← [Return]
    ├─ [955084] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::createVault(VaultCreationParams({ asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", mainManager: 0xAE99aC95367787682B1235841C72EA887ADEaA06, secondaryManagers: [], minUpdateInterval: 0, maxStaleness: 30000 [3e4], feeConfig: FeeConfig({ performanceFeeBps: 0, managementFeeBps: 0, recipient: 0x48553E47Eb1447B103228B33dBACE844396b9485 }) }))
    │   ├─ [9031] → new <unknown>@0xC3076B994ca117EfC35891dC19a73b6A61b4B92a
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x13710157e777b27e0781E40766c713A790C68b2C
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [260895] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   ├─ [258178] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C) [delegatecall]
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(asset: 0x3600000000000000000000000000000000000000, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [26497] 0x13710157e777b27e0781E40766c713A790C68b2C::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   ├─ [23828] 0x8982cf48eaB6616f2892888410afad9b0CD2BC9B::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a) [delegatecall]
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [192842] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485))
    │   │   ├─ [190155] 0x770abd170404B8ed8182c04f380E567e647b457D::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485)) [delegatecall]
    │   │   │   ├─ [575] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::asset() [staticcall]
    │   │   │   │   ├─ [409] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [523] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::decimals() [staticcall]
    │   │   │   │   ├─ [357] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   └─ ← [Return] 6
    │   ├─ [359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   │   └─ ← [Return] 300
    │   ├─ emit VaultDeployed(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C, asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", nonce: 0)
    │   ├─ emit PPSUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, pps: 1000000 [1e6], timestamp: 1797240347 [1.797e9])
    │   └─ ← [Return] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C
    ├─ [0] console::log("strategy:", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [49685] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::proposeStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   ├─ emit StrategyHooksRootUpdateProposed(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, proposer: pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], root: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, effectiveTime: 1797241247 [1.797e9])
    │   └─ ← [Stop]
    ├─ [413] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getHooksRootUpdateTimelock() [staticcall]
    │   └─ ← [Return] 900
    ├─ [0] VM::warp(1797241248 [1.797e9])
    │   └─ ← [Return]
    ├─ [25270] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::executeStrategyHooksRootUpdate(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   ├─ emit StrategyHooksRootUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, oldRoot: 0x0000000000000000000000000000000000000000000000000000000000000000, newRoot: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   └─ ← [Stop]
    ├─ [656] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
    ├─ [0] VM::assertEq(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, "root installed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::toString(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2) [staticcall]
    │   └─ ← [Return] "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2"
    ├─ [0] console::log("strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot):", "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] "0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction' | python3 -c 'import json,sys; d=json.load(sys.stdin)[\"data\"]; assert d[\"isCompliant\"], d.get(\"reason\"); print(d[\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 32170841929692439001875353452459537651038122818907666907080734104086316531300 [3.217e76])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, slot: 32170841929692439001875353452459537651038122818907666907080734104086316531300 [3.217e76])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x000000000000000000000000000000000000000000000000000000003b9aca00)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 1000000000 [1e9]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [432430] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [432024] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [2645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2708] ApproveAndDepositNestVaultHook::inspect(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029c…<80 bytes redacted>
    │   │   ├─ [8474] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, hookArgs: 0xd258029c…<80 bytes redacted>, globalProof: [], strategyProof: [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [986] ApproveAndDepositNestVaultHook::decodeUsePrevHookAmount(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] ApproveAndDepositNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [13017] ApproveAndDepositNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x2ae2fe3d…<708 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, value: 0, callData: 0x16c730be…<580 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x05b4fe91…<708 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [16555] ApproveAndDepositNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [7917] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2786] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [298070] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [293121] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [2893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [77869] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   │   │   ├─ [72920] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   │   │   ├─ [7343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [47307] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x925b3ed5…<65 bytes redacted>))
    │   │   │   │   │   │   │   ├─ [42090] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243950 [1.797e9]), ("<uuid redacted>", 1797243950 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x925b3ed5…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0x3be4e810cc39358300f4a186504cf9fb84c8fa0458f93802934cd5e5a1da549a, 27, 66198892646915980101398676954606289903792773390625427134392809153690917903694, 51894228581865200350861248385082630968641099957580183718343924702405700342770) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7
    │   │   │   │   │   │   │   │   ├─ emit StatementValidated(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, param2: 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, param3: 0, param4: "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", param5: "<uuid redacted>", param6: 1797243950 [1.797e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [23757] 0x3600000000000000000000000000000000000000::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [146961] 0xD258029cF5a177e3306E09Fbea63424543a505c0::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   │   │   ├─ [146608] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   ├─ [7781] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   │   │   │   │   ├─ [2931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x6e553f65) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [108188] 0x75258e4991d7b7bbb3F25fD07E47816A62BdDFeA::7904fa13(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f100000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000036000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001) [delegatecall]
    │   │   │   │   │   │   │   ├─ [354] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::711ec802(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c2000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ [26607] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9aca00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9aca00
    │   │   │   │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ [47716] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::56a527a2(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003b9aca0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [43032] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   ├─ [42664] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x39d6ba32) [staticcall]
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   │   │   │   ├─ [1857] 0x3600000000000000000000000000000000000000::transferFrom(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x0000000000000000000000000000000000000000, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   ├─ emit Enter(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 1000000000 [1e9], param3: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param4: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0)
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ emit Deposit(sender: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 1000000000 [1e9], shares: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─  emit topic 0: 0x8d919ce55dbd0ee9422db60f9a1133c5646440fabbc596eef82456394f9c7df3
    │   │   │   │   │        topic 1: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │   │        topic 2: 0x0000000000000000000000003600000000000000000000000000000000000000
    │   │   │   │   │           data: 0x00000000…<128 bytes redacted>
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9309] ApproveAndDepositNestVaultHook::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] ApproveAndDepositNestVaultHook::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] ApproveAndDepositNestVaultHook::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x955449be…<561 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] VM::assertGt(889256448 [8.892e8], 0, "minted") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [287639] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 0], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [287233] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 0], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1576] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::inspect(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4461] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, hookArgs: 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [923] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::decodeUsePrevHookAmount(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [7439] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x2ae2fe3d…<260 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x05b4fe91…<260 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4113] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4913] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   ├─ [4560] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0)
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [22713] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   ├─ [22360] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1875] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0x0000000000000000000000000000000000000000, usePrevHookAmount: false, hookCalldata: 0x00000000…<125 bytes redacted>)
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1279] 0x343Cd015339Be39d62d220313654600BbC24cd08::inspect(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4451] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x343Cd015339Be39d62d220313654600BbC24cd08, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [895] 0x343Cd015339Be39d62d220313654600BbC24cd08::decodeUsePrevHookAmount(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1550] 0x343Cd015339Be39d62d220313654600BbC24cd08::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5955] 0x343Cd015339Be39d62d220313654600BbC24cd08::build(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0x7d41c86e…<100 bytes redacted> }), Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7158] 0x343Cd015339Be39d62d220313654600BbC24cd08::preExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [131230] 0xD258029cF5a177e3306E09Fbea63424543a505c0::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [130871] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x7d41c86e) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [40600] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   ├─ [33998] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [33639] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [4645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, to: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003500fa00
    │   │   │   │   ├─ [81522] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::28a99b80(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   ├─ [741] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f1ea5e79(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [32155] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::increaseTotalPendingShares(889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [31808] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::increaseTotalPendingShares(889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x3e1bc6f3) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 0, : 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ emit RedeemRequest(controller: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, requestId: 0, sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Return] 0
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [8897] 0x343Cd015339Be39d62d220313654600BbC24cd08::postExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] 0x343Cd015339Be39d62d220313654600BbC24cd08::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] 0x343Cd015339Be39d62d220313654600BbC24cd08::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x343Cd015339Be39d62d220313654600BbC24cd08, prevHook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x00000000…<85 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [0] VM::prank(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7)
    │   └─ ← [Return]
    ├─ [116735] 0xD258029cF5a177e3306E09Fbea63424543a505c0::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 266776934 [2.667e8])
    │   ├─ [116382] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 266776934 [2.667e8]) [delegatecall]
    │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x36ac15ef) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   ├─ [104037] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::9298f117(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000000fe6b166000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165000000000000000000000000360000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001128b7) [delegatecall]
    │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [614] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::9d56ffbb(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000000fe6b1660000000000000000000000000000000000000000000000000000000011e1a2ff) [delegatecall]
    │   │   │   │   └─ ← [Stop]
    │   │   │   ├─ [39884] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::dff2ab13(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c00000000000000000000000000000000000000000000000000000000011e1a2ff000000000000000000000000000000000000000000000000000000000fe6b166) [delegatecall]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   ├─ [36785] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 299999999 [2.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 266776934 [2.667e8])
    │   │   │   │   │   ├─ [36417] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 299999999 [2.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 266776934 [2.667e8]) [delegatecall]
    │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x18457e61) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [2645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   ├─ emit Transfer(from: 0xD258029cF5a177e3306E09Fbea63424543a505c0, to: 0x0000000000000000000000000000000000000000, value: 266776934 [2.667e8])
    │   │   │   │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0xD258029cF5a177e3306E09Fbea63424543a505c0, 299999999 [2.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ emit Exit(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 299999999 [2.999e8], param3: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param4: 266776934 [2.667e8])
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   └─ ← [Return]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 299999999 [2.999e8]
    │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000011e1a2ff
    │   │   │   ├─ [8324] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::decreaseTotalPendingShares(266776934 [2.667e8])
    │   │   │   │   ├─ [7977] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::decreaseTotalPendingShares(266776934 [2.667e8]) [delegatecall]
    │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x41769a43) [staticcall]
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 889256448 [8.892e8], : 622479514 [6.224e8])
    │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   └─ ← [Return]
    │   │   │   ├─ emit RedeemFulfilled(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 266776934 [2.667e8], param2: 299999999 [2.999e8], param3: 299999999 [2.999e8])
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000011e1a2ff
    │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000011e1a2ff
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000011e1a2ff
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [0] VM::expectRevert(custom error 0xf28dceb3: 000000000000000000000000000000000000000000000000000000000000002000000000000000000000000000000000000000000000000000000000000000448a62ffc000000000000000000000000000000000000000000000000000000000251a489a000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ [28341] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x76a508261872e611850Bc344388e01403045CA9D], hookCalldata: [0x00000000…<148 bytes redacted>], expectedAssetsOrSharesOut: [0], globalProofs: [[]], strategyProofs: [[0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [28007] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x76a508261872e611850Bc344388e01403045CA9D], hookCalldata: [0x00000000…<148 bytes redacted>], expectedAssetsOrSharesOut: [0], globalProofs: [[]], strategyProofs: [[0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1291] UpdateRedeemNestVaultHook::inspect(0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4450] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x76a508261872e611850Bc344388e01403045CA9D, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [254] UpdateRedeemNestVaultHook::decodeUsePrevHookAmount(0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Revert] unrecognized function selector 0xe7745517 for contract 0x76a508261872e611850Bc344388e01403045CA9D, which has no fallback function.
    │   │   ├─ [1528] UpdateRedeemNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5187] UpdateRedeemNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   ├─ [2767] 0xD258029cF5a177e3306E09Fbea63424543a505c0::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2414] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 622479514 [6.224e8]
    │   │   │   │   └─ ← [Return] 622479514 [6.224e8]
    │   │   │   └─ ← [Revert] PENDING_REDEEM_MISMATCH(622479514 [6.224e8], 889256448 [8.892e8])
    │   │   └─ ← [Revert] PENDING_REDEEM_MISMATCH(622479514 [6.224e8], 889256448 [8.892e8])
    │   └─ ← [Revert] PENDING_REDEEM_MISMATCH(622479514 [6.224e8], 889256448 [8.892e8])
    ├─ [0] console::log("stale resize refused: PENDING_REDEEM_MISMATCH") [staticcall]
    │   └─ ← [Stop]
    ├─ [2767] 0xD258029cF5a177e3306E09Fbea63424543a505c0::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2414] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 622479514 [6.224e8]
    │   └─ ← [Return] 622479514 [6.224e8]
    ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 266776934 [2.667e8]
    │   └─ ← [Return] 266776934 [2.667e8]
    ├─ [0] VM::assertEq(622479514 [6.224e8], 622479514 [6.224e8], "pending after the fill") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(266776934 [2.667e8], 266776934 [2.667e8], "claimable after the fill") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [119816] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x76a508261872e611850Bc344388e01403045CA9D], hookCalldata: [0x00000000…<148 bytes redacted>], expectedAssetsOrSharesOut: [311239757 [3.112e8]], globalProofs: [[]], strategyProofs: [[0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [119490] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x76a508261872e611850Bc344388e01403045CA9D], hookCalldata: [0x00000000…<148 bytes redacted>], expectedAssetsOrSharesOut: [311239757 [3.112e8]], globalProofs: [[]], strategyProofs: [[0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1291] UpdateRedeemNestVaultHook::inspect(0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4450] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x76a508261872e611850Bc344388e01403045CA9D, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [254] UpdateRedeemNestVaultHook::decodeUsePrevHookAmount(0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Revert] unrecognized function selector 0xe7745517 for contract 0x76a508261872e611850Bc344388e01403045CA9D, which has no fallback function.
    │   │   ├─ [1528] UpdateRedeemNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [12723] UpdateRedeemNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   ├─ [2767] 0xD258029cF5a177e3306E09Fbea63424543a505c0::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2414] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 622479514 [6.224e8]
    │   │   │   │   └─ ← [Return] 622479514 [6.224e8]
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 266776934 [2.667e8]
    │   │   │   │   └─ ← [Return] 266776934 [2.667e8]
    │   │   │   └─ ← [Return] [Execution({ target: 0x76a508261872e611850Bc344388e01403045CA9D, value: 0, callData: 0x2ae2fe3d…<292 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0x2df1360c…<100 bytes redacted> }), Execution({ target: 0x76a508261872e611850Bc344388e01403045CA9D, value: 0, callData: 0x05b4fe91…<292 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7485] UpdateRedeemNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<148 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [45468] 0xD258029cF5a177e3306E09Fbea63424543a505c0::updateRedeem(311239757 [3.112e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [45112] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::updateRedeem(311239757 [3.112e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2df1360c) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [39968] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::1797c6ad(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000000000000000000000000000000000000128d244d00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   ├─ [703] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::e2c0155b(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000000000000000000000000000000000000128d244d00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000000000000000000000000000000000000251a489a) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [4324] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::decreaseTotalPendingShares(311239757 [3.112e8])
    │   │   │   │   │   │   ├─ [3977] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::decreaseTotalPendingShares(311239757 [3.112e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [1343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x41769a43) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 622479514 [6.224e8], : 311239757 [3.112e8])
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ [29967] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000000000000000000000000000000000000128d244d) [delegatecall]
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [25396] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 311239757 [3.112e8])
    │   │   │   │   │   │   │   ├─ [25043] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 311239757 [3.112e8]) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0xD258029cF5a177e3306E09Fbea63424543a505c0, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 311239757 [3.112e8])
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 311239757 [3.112e8]
    │   │   │   │   │   │   │   └─ ← [Return] 311239757 [3.112e8]
    │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000128d244d
    │   │   │   │   │   ├─ emit RedeemUpdated(: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, : 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, : 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, : 622479514 [6.224e8], : 311239757 [3.112e8])
    │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   └─ ← [Return]
    │   │   │   └─ ← [Return]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [8750] UpdateRedeemNestVaultHook::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<148 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 311239757 [3.112e8]
    │   │   │   │   └─ ← [Return] 311239757 [3.112e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2484] UpdateRedeemNestVaultHook::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] UpdateRedeemNestVaultHook::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 311239757 [3.112e8]
    │   │   ├─ emit HookExecuted(hook: UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x00000000…<148 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [0] console::log("rebuilt resize: pending / claimable after:", 311239757 [3.112e8], 266776934 [2.667e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [2767] 0xD258029cF5a177e3306E09Fbea63424543a505c0::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2414] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 311239757 [3.112e8]
    │   └─ ← [Return] 311239757 [3.112e8]
    ├─ [0] VM::assertEq(311239757 [3.112e8], 311239757 [3.112e8], "resized") [staticcall]
    │   └─ ← [Return]
    ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 266776934 [2.667e8]
    │   └─ ← [Return] 266776934 [2.667e8]
    ├─ [0] VM::assertEq(266776934 [2.667e8], 266776934 [2.667e8], "fill untouched") [staticcall]
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 311239757 [3.112e8]
    │   └─ ← [Return] 311239757 [3.112e8]
    ├─ [0] VM::assertEq(311239757 [3.112e8], 311239757 [3.112e8], "released shares back") [staticcall]
    │   └─ ← [Return]
    └─ ← [Stop]

[PASS] test_LiveSmoke_StrategyRunsTheNestCycle_WithARealAttestation() (gas: 38707642)
Logs:
  fork block / timestamp: 36297921 1797240347
  [!] Deploying ApproveAndDepositNestVaultHook...
    [+] ApproveAndDepositNestVaultHook deployed at: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
  [!] Deploying UpdateRedeemNestVaultHook...
    [+] UpdateRedeemNestVaultHook deployed at: 0x76a508261872e611850Bc344388e01403045CA9D
  All Nest hooks deployed and validated successfully.
  [!] Deploying MorphoSupplyAndBorrowHookV2...
    [+] MorphoSupplyAndBorrowHookV2 deployed at: 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  [!] Deploying MorphoRepayHookV2...
    [+] MorphoRepayHookV2 deployed at: 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
  [!] Deploying MorphoRepayAndWithdrawHookV2...
    [+] MorphoRepayAndWithdrawHookV2 deployed at: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  [!] Deploying MorphoSupplyHookV2...
    [+] MorphoSupplyHookV2 deployed at: 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
  [!] Deploying MorphoBorrowHookV2...
    [+] MorphoBorrowHookV2 deployed at: 0x6D577aAc204B59E507805a2255BE94620dA85D84
  [!] Deploying MorphoWithdrawCollateralHookV2...
    [+] MorphoWithdrawCollateralHookV2 deployed at: 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
  [!] Deploying MorphoHealthCheckHook...
    [+] MorphoHealthCheckHook deployed at: 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
  All Morpho V2 hooks deployed and validated successfully.
  prod address MorphoSupplyAndBorrowHookV2 : 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
  prod address MorphoRepayAndWithdrawHookV2: 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
  strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
  strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot): 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
  attestation uuid: <uuid redacted>
  attestation expiry / now: 1797243951 1797241248
  nOPAL minted to the strategy: 889256448
  USDC claimed for the fill / maxWithdraw quote: 399999999 399999999

Traces:
  [39304642] NestArcStrategyLiveSmokeFork::test_LiveSmoke_StrategyRunsTheNestCycle_WithARealAttestation()
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x1851A98471ADE4a115B6FB7bd42934a200e58d9E) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "old fleet ApproveERC20Hook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] false
    ├─ [0] VM::assertFalse(false, "manifest ApproveERC20Hook not registered yet") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "RequestRedeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [2677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "Redeem7540VaultHook registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest deposit hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0, 0, "Nest update hook not deployed on Arc yet") [staticcall]
    │   └─ ← [Return]
    ├─ [7710] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   ├─ [2863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    ├─ [0] VM::assertEq(0x3600000000000000000000000000000000000000, 0x3600000000000000000000000000000000000000, "fixture drift: vault asset") [staticcall]
    │   └─ ← [Return]
    ├─ [211049] → new ArcUsdcStandIn@0x5615dEB798BB3E4dFa0139dFa1b3D433Cc23b72f
    │   └─ ← [Return] 1054 bytes of code
    ├─ [0] VM::etch(0x3600000000000000000000000000000000000000, 0x60806040…<1054 bytes redacted>)
    │   └─ ← [Return]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, slot: 100812750481934656727616861692781502539744762658312038750858442057017834360935 [1.008e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xdee1fea58d96de89d20ab32302e7f472cbe7bfb07d7da5d5fa0bc3b262645067, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, slot: 113317460936554753028501505505883301907148227664893798666953609868313098910564 [1.133e77])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0xfa8768f6dc8b96c2a60d2a31c60bdd7e148b056ab8d8e23d2cdd3af4578afb64, 0x000000000000000000000000000000000000000000000000000009184e72a000)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x34CD04070dD72b14E241112F6d83812Df5Af7fCD) [staticcall]
    │   └─ ← [Return] 10000000000000 [1e13]
    ├─ [16101722] → new ArcPilotDeployHarness@0x2e234DAe75C793f67A35089C9d99245E1C58470b
    │   └─ ← [Return] 80261 bytes of code
    ├─ [19107052] ArcPilotDeployHarness::deployPilotHooks()
    │   ├─ [0] VM::getCode("script/locked-bytecode/ApproveAndDepositNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<7745 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "ApproveAndDepositNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x4c377adcb7887629b5112eaafe530389494bc5cda540bfdedc616fb941acc2b6, 0x62b1f27048fbaebaf04a0bc7ed5510adb4ab13b03c0e561f0cd270440cad8e89, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    │   ├─ [1583416] Create2Deployer::create2()
    │   │   ├─ [1547818] → new ApproveAndDepositNestVaultHook@0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24
    │   │   │   └─ ← [Return] 7620 bytes of code
    │   │   └─ ← [Return] 0x94a20afffa0ce7257445a1ec644043a6be0d3c24
    │   ├─ [0] console::log("  [+] %s deployed at:", "ApproveAndDepositNestVaultHook", ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "ApproveAndDepositNestVaultHook", 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\"}"
    │   ├─ [0] VM::getCode("script/locked-bytecode/UpdateRedeemNestVaultHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60a06040…<5961 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "UpdateRedeemNestVaultHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xedbe62ca2e432e41deaf06b274acc8886d39d9e47e2355e8a8ef0e96f92da7f5, 0xf41d56ad18fa43f596a12d34d603bd399bebc08f92d0b0d85bb491de3fc04650, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    │   ├─ [1201684] Create2Deployer::create2()
    │   │   ├─ [1166917] → new UpdateRedeemNestVaultHook@0x76a508261872e611850Bc344388e01403045CA9D
    │   │   │   └─ ← [Return] 5817 bytes of code
    │   │   └─ ← [Return] 0x76a508261872e611850bc344388e01403045ca9d
    │   ├─ [0] console::log("  [+] %s deployed at:", "UpdateRedeemNestVaultHook", UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "UpdateRedeemNestVaultHook", 0x76a508261872e611850Bc344388e01403045CA9D)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Nest hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyAndBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<9373 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<10669 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoRepayAndWithdrawHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<11543 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoSupplyHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8785 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoBorrowHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8191 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoWithdrawCollateralHookV2.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<8518 bytes redacted>
    │   ├─ [0] VM::getCode("script/locked-bytecode/MorphoHealthCheckHook.json") [staticcall]
    │   │   └─ ← [Return] 0x60e06040…<7666 bytes redacted>
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyAndBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0xd74f25d1b8c6d751fad4cd8ee6648eac810e9d9347a0445ec9c0bd08abd90ab8, 0x5b7d159fc7360a2a2404da97002d1ecf954562c4731aa233f5986abe9fe58e7a, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    │   ├─ [1852568] Create2Deployer::create2()
    │   │   ├─ [1816203] → new MorphoSupplyAndBorrowHookV2@0xd39B112Fa30A955c4aC9601F50B33C6fE102705F
    │   │   │   └─ ← [Return] 9058 bytes of code
    │   │   └─ ← [Return] 0xd39b112fa30a955c4ac9601f50b33c6fe102705f
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyAndBorrowHookV2", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyAndBorrowHookV2", 0xd39B112Fa30A955c4aC9601F50B33C6fE102705F)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x90594f9458f45e48f69585dbb09b171708745a2f1352f8b19fc7084422674285, 0x5817124e6a12c3f6c265766f94b679b48536d62c421b756dff18f475f4f43407, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]
    │   ├─ [2108903] Create2Deployer::create2()
    │   │   ├─ [2071913] → new MorphoRepayHookV2@0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9
    │   │   │   └─ ← [Return] 10335 bytes of code
    │   │   └─ ← [Return] 0xa8ad6ded40b1183f2515135a117a6c499fbe2ae9
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayHookV2", MorphoRepayHookV2: [0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayHookV2", 0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoRepayAndWithdrawHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x945ad10419f49a8a2efd18f31bd56e9191788b2654fbab06bfa5884b0c1f2980, 0x0a21957b1222f386db5d7a94d72898c255ed788efc4fdb2578e3ab99e34cd1cb, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    │   ├─ [2281545] Create2Deployer::create2()
    │   │   ├─ [2244141] → new MorphoRepayAndWithdrawHookV2@0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31
    │   │   │   └─ ← [Return] 11195 bytes of code
    │   │   └─ ← [Return] 0xc5c6d59f11c8f77cb36cae0d1ffce80c08bb3b31
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoRepayAndWithdrawHookV2", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoRepayAndWithdrawHookV2", 0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoSupplyHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x6a02ae80f91c9c8ca63c8d2e2020394c2323b1b437315ba24260b10049bbe9ca, 0x7ac726c44dfd8cb1f651140910e405ba38bc46e5bea1c56d6673d0af89a7015e, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]
    │   ├─ [1734960] Create2Deployer::create2()
    │   │   ├─ [1698867] → new MorphoSupplyHookV2@0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09
    │   │   │   └─ ← [Return] 8472 bytes of code
    │   │   └─ ← [Return] 0x9e0b43bac18ee80324f52e69d277fb9628ee3d09
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoSupplyHookV2", MorphoSupplyHookV2: [0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoSupplyHookV2", 0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoBorrowHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x71d02b21cac7d9e316c8f4bfd8cf5cefa04ea3c2d4e4639622a404e64936ce8c, 0xeab3a127f604182cecc3e348556a21394b56e69a2eb0982f06661b39848132b8, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]
    │   ├─ [1619904] Create2Deployer::create2()
    │   │   ├─ [1584096] → new MorphoBorrowHookV2@0x6D577aAc204B59E507805a2255BE94620dA85D84
    │   │   │   └─ ← [Return] 7899 bytes of code
    │   │   └─ ← [Return] 0x6d577aac204b59e507805a2255be94620da85d84
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoBorrowHookV2", MorphoBorrowHookV2: [0x6D577aAc204B59E507805a2255BE94620dA85D84]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoBorrowHookV2", 0x6D577aAc204B59E507805a2255BE94620dA85D84)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoWithdrawCollateralHookV2") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x5fd1516a9ff270fedd407889e6c4c8eebd812768fef09ca47e40f019c844447d, 0xad1eec14b0ed89c9cf3a21d417bdd33f65559249123cc176a293aa666c36c5a1, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]
    │   ├─ [1684154] Create2Deployer::create2()
    │   │   ├─ [1648181] → new MorphoWithdrawCollateralHookV2@0xe27bC3B3B707FB303ea91712D45926ed42e55e6C
    │   │   │   └─ ← [Return] 8219 bytes of code
    │   │   └─ ← [Return] 0xe27bc3b3b707fb303ea91712d45926ed42e55e6c
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoWithdrawCollateralHookV2", MorphoWithdrawCollateralHookV2: [0xe27bC3B3B707FB303ea91712D45926ed42e55e6C]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoWithdrawCollateralHookV2", 0xe27bC3B3B707FB303ea91712D45926ed42e55e6C)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("[!] Deploying %s...", "MorphoHealthCheckHook") [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::computeCreate2Address(0x23b74859d0380243c7765eab9b98abcf4615f8fb93c81ea1a4723e6828dc570f, 0x378cd8c388f3d551d896984bb8fb8c46e257ab95abaee52c536a52b31eb49a63, Create2Deployer: [0x4e59b44847b379578588920cA78FbF26c0B4956C]) [staticcall]
    │   │   └─ ← [Return] MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]
    │   ├─ [1515339] Create2Deployer::create2()
    │   │   ├─ [1479771] → new MorphoHealthCheckHook@0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6
    │   │   │   └─ ← [Return] 7378 bytes of code
    │   │   └─ ← [Return] 0x5d01b52b4acc8f78fd595addb6ba0a748c5aaee6
    │   ├─ [0] console::log("  [+] %s deployed at:", "MorphoHealthCheckHook", MorphoHealthCheckHook: [0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6]) [staticcall]
    │   │   └─ ← [Stop]
    │   ├─ [0] VM::toString(5042) [staticcall]
    │   │   └─ ← [Return] "5042"
    │   ├─ [0] VM::serializeAddress("<stringified JSON>", "MorphoHealthCheckHook", 0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6)
    │   │   └─ ← [Return] "{\"ApproveAndDepositNestVaultHook\":\"0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24\",\"MorphoBorrowHookV2\":\"0x6D577aAc204B59E507805a2255BE94620dA85D84\",\"MorphoHealthCheckHook\":\"0x5d01B52B4ACC8f78FD595ADDb6Ba0A748c5AaEe6\",\"MorphoRepayAndWithdrawHookV2\":\"0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31\",\"MorphoRepayHookV2\":\"0xA8ad6dEd40b1183f2515135a117a6C499fbe2Ae9\",\"MorphoSupplyAndBorrowHookV2\":\"0xd39B112Fa30A955c4aC9601F50B33C6fE102705F\",\"MorphoSupplyHookV2\":\"0x9e0B43Bac18EE80324F52e69D277Fb9628eE3d09\",\"MorphoWithdrawCollateralHookV2\":\"0xe27bC3B3B707FB303ea91712D45926ed42e55e6C\",\"UpdateRedeemNestVaultHook\":\"0x76a508261872e611850Bc344388e01403045CA9D\"}"
    │   ├─ [0] console::log("All Morpho V2 hooks deployed and validated successfully.") [staticcall]
    │   │   └─ ← [Stop]
    │   └─ ← [Stop]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("ApproveAndDepositNestVaultHook") [staticcall]
    │   └─ ← [Return] ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("UpdateRedeemNestVaultHook") [staticcall]
    │   └─ ← [Return] UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoSupplyAndBorrowHookV2") [staticcall]
    │   └─ ← [Return] MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]
    ├─ [1294] ArcPilotDeployHarness::deployedAt("MorphoRepayAndWithdrawHookV2") [staticcall]
    │   └─ ← [Return] MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]
    ├─ [0] VM::assertEq(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], "Nest deposit hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], "Nest update hook at its prod address") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(9058, 0, "MorphoSupplyAndBorrowHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(11195 [1.119e4], 0, "MorphoRepayAndWithdrawHookV2 deployed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] console::log("prod address MorphoSupplyAndBorrowHookV2 :", MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("prod address MorphoRepayAndWithdrawHookV2:", MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Stop]
    ├─ [2804] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::hasRole(0x7935bd0ae54bc31f548c14dba4d37c5c64b3f8ca900cb468fb8abd54d5894f55, 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "role holder drift") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::startPrank(0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC)
    │   └─ ← [Return]
    ├─ [51765] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   ├─ emit HookApproved(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   ├─ emit HookApproved(hook: UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   └─ ← [Stop]
    ├─ [44965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   ├─ emit HookApproved(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4)
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   ├─ emit HookApproved(hook: MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F])
    │   └─ ← [Stop]
    ├─ [46965] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::registerHook(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   ├─ emit HookApproved(hook: MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31])
    │   └─ ← [Stop]
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoSupplyAndBorrowHookV2: [0xd39B112Fa30A955c4aC9601F50B33C6fE102705F]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(MorphoRepayAndWithdrawHookV2: [0xC5c6D59F11C8f77Cb36CAE0d1FfcE80c08bB3B31]) [staticcall]
    │   └─ ← [Return] true
    ├─ [0] VM::assertTrue(true, "registered") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06]
    ├─ [0] VM::label(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], "pilotManager")
    │   └─ ← [Return]
    ├─ [2359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   └─ ← [Return] 300
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485]
    ├─ [0] VM::label(pilotFees: [0x48553E47Eb1447B103228B33dBACE844396b9485], "pilotFees")
    │   └─ ← [Return]
    ├─ [955084] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::createVault(VaultCreationParams({ asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", mainManager: 0xAE99aC95367787682B1235841C72EA887ADEaA06, secondaryManagers: [], minUpdateInterval: 0, maxStaleness: 30000 [3e4], feeConfig: FeeConfig({ performanceFeeBps: 0, managementFeeBps: 0, recipient: 0x48553E47Eb1447B103228B33dBACE844396b9485 }) }))
    │   ├─ [9031] → new <unknown>@0xC3076B994ca117EfC35891dC19a73b6A61b4B92a
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x13710157e777b27e0781E40766c713A790C68b2C
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [9031] → new <unknown>@0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c
    │   │   └─ ← [Return] 45 bytes of code
    │   ├─ [260895] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   ├─ [258178] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::initialize(0x3600000000000000000000000000000000000000, "Smoke SuperCircBTC", "svSMOKE", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C) [delegatecall]
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(asset: 0x3600000000000000000000000000000000000000, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [26497] 0x13710157e777b27e0781E40766c713A790C68b2C::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   ├─ [23828] 0x8982cf48eaB6616f2892888410afad9b0CD2BC9B::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a) [delegatecall]
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [192842] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485))
    │   │   ├─ [190155] 0x770abd170404B8ed8182c04f380E567e647b457D::initialize(0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, (0, 0, 0x48553E47Eb1447B103228B33dBACE844396b9485)) [delegatecall]
    │   │   │   ├─ [575] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::asset() [staticcall]
    │   │   │   │   ├─ [409] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [523] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a::decimals() [staticcall]
    │   │   │   │   ├─ [357] 0x303834cd8681BD6Bd31ce7508822b12E2f38D9f2::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ emit Initialized(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a)
    │   │   │   ├─ emit Initialized(version: 1)
    │   │   │   └─ ← [Stop]
    │   │   └─ ← [Return]
    │   ├─ [176] 0x3600000000000000000000000000000000000000::decimals() [staticcall]
    │   │   └─ ← [Return] 6
    │   ├─ [359] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getMinStaleness() [staticcall]
    │   │   └─ ← [Return] 300
    │   ├─ emit VaultDeployed(vault: 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, escrow: 0x13710157e777b27e0781E40766c713A790C68b2C, asset: 0x3600000000000000000000000000000000000000, name: "Smoke SuperCircBTC", symbol: "svSMOKE", nonce: 0)
    │   ├─ emit PPSUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, pps: 1000000 [1e6], timestamp: 1797240347 [1.797e9])
    │   └─ ← [Return] 0xC3076B994ca117EfC35891dC19a73b6A61b4B92a, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x13710157e777b27e0781E40766c713A790C68b2C
    ├─ [0] console::log("strategy:", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [49685] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::proposeStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   ├─ emit StrategyHooksRootUpdateProposed(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, proposer: pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], root: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, effectiveTime: 1797241247 [1.797e9])
    │   └─ ← [Stop]
    ├─ [413] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getHooksRootUpdateTimelock() [staticcall]
    │   └─ ← [Return] 900
    ├─ [0] VM::warp(1797241248 [1.797e9])
    │   └─ ← [Return]
    ├─ [25270] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::executeStrategyHooksRootUpdate(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   ├─ emit StrategyHooksRootUpdated(strategy: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, oldRoot: 0x0000000000000000000000000000000000000000000000000000000000000000, newRoot: 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2)
    │   └─ ← [Stop]
    ├─ [656] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::getStrategyHooksRoot(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2
    ├─ [0] VM::assertEq(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, 0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2, "root installed") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::toString(0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2) [staticcall]
    │   └─ ← [Return] "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2"
    ├─ [0] console::log("strategy root (TEST-ONLY, fork Strategy, do not propose for the pilot):", "0x7b90467287a458a6f90c8488f57527dae9188269b96e4e346436cc7429f0c1c2") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::toString(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] "0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction' | python3 -c 'import json,sys; d=json.load(sys.stdin)[\"data\"]; assert d[\"isCompliant\"], d.get(\"reason\"); print(d[\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [0] console::log("attestation uuid:", "<uuid redacted>") [staticcall]
    │   └─ ← [Stop]
    ├─ [0] console::log("attestation expiry / now:", 1797243951 [1.797e9], 1797241248 [1.797e9]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::assertEq(384, 384, "blob shape") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertEq(0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, "signed by Nest's attester") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::assertGt(1797243951 [1.797e9], 1797241248 [1.797e9], "still valid on the fork") [staticcall]
    │   └─ ← [Return]
    ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::record()
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::accesses(0x3600000000000000000000000000000000000000)
    │   └─ ← [Return] [0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64], []
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ emit WARNING_UninitedSlot(who: 0x3600000000000000000000000000000000000000, slot: 32170841929692439001875353452459537651038122818907666907080734104086316531300 [3.217e76])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 115792089237316195423570985008687907853269984665640564039457584007913129639935 [1.157e77]
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x0000000000000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ emit SlotFound(who: 0x3600000000000000000000000000000000000000, fsig: 0x70a08231, keysHash: 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, slot: 32170841929692439001875353452459537651038122818907666907080734104086316531300 [3.217e76])
    ├─ [0] VM::load(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64) [staticcall]
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    ├─ [0] VM::store(0x3600000000000000000000000000000000000000, 0x47200d1f95864227ed6025fddf829f8bfdc0fbd178cf40170ced9f1a4f2f3e64, 0x0000000000000000000000000000000000000000000000000000000077359400)
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 2000000000 [2e9]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [432430] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [432024] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [2645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2708] ApproveAndDepositNestVaultHook::inspect(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029c…<80 bytes redacted>
    │   │   ├─ [8474] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, hookArgs: 0xd258029c…<80 bytes redacted>, globalProof: [], strategyProof: [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [986] ApproveAndDepositNestVaultHook::decodeUsePrevHookAmount(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] ApproveAndDepositNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [13017] ApproveAndDepositNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x2ae2fe3d…<708 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, value: 0, callData: 0x16c730be…<580 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x05b4fe91…<708 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [16555] ApproveAndDepositNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [7917] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2786] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [298070] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [293121] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [2893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [77869] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   │   │   ├─ [72920] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   │   │   ├─ [7343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [47307] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x6da3eeec…<65 bytes redacted>))
    │   │   │   │   │   │   │   ├─ [42090] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x6da3eeec…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0x336d96415f1200f87c9cad8a64c5c586c675dc91c1bb4939d1a9d1760ba9d26e, 27, 49591745558482326021788362459289034687837154387725656428693404836267357873719, 19697291487214841890778722594002714466396972656197635236782047137170474760472) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7
    │   │   │   │   │   │   │   │   ├─ emit StatementValidated(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, param2: 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, param3: 0, param4: "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", param5: "<uuid redacted>", param6: 1797243951 [1.797e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [23757] 0x3600000000000000000000000000000000000000::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─ [146961] 0xD258029cF5a177e3306E09Fbea63424543a505c0::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   │   │   ├─ [146608] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::deposit(1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   ├─ [7781] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   │   │   │   │   ├─ [2931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x6e553f65) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [108188] 0x75258e4991d7b7bbb3F25fD07E47816A62BdDFeA::7904fa13(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f100000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000036000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001) [delegatecall]
    │   │   │   │   │   │   │   ├─ [354] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::711ec802(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c2000000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ [26607] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000b65b65cff0ca1f3cc12fe58a13110e43dfa999f1000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003b9aca00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [2541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [21757] 0x3600000000000000000000000000000000000000::transferFrom(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003b9aca00
    │   │   │   │   │   │   │   ├─ [22686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ [47716] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::56a527a2(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003b9aca0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   │   ├─ [43032] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   ├─ [42664] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::enter(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x39d6ba32) [staticcall]
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   │   │   │   ├─ [1857] 0x3600000000000000000000000000000000000000::transferFrom(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 1000000000 [1e9])
    │   │   │   │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x0000000000000000000000000000000000000000, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   ├─ emit Enter(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 1000000000 [1e9], param3: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param4: 889256448 [8.892e8])
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0)
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   ├─ emit Deposit(sender: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 1000000000 [1e9], shares: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   ├─  emit topic 0: 0x8d919ce55dbd0ee9422db60f9a1133c5646440fabbc596eef82456394f9c7df3
    │   │   │   │   │        topic 1: 0x00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c
    │   │   │   │   │        topic 2: 0x0000000000000000000000003600000000000000000000000000000000000000
    │   │   │   │   │           data: 0x00000000…<128 bytes redacted>
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9309] ApproveAndDepositNestVaultHook::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] ApproveAndDepositNestVaultHook::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] ApproveAndDepositNestVaultHook::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x955449be…<561 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] console::log("nOPAL minted to the strategy:", 889256448 [8.892e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::assertGt(889256448 [8.892e8], 0, "minted") [staticcall]
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 1000000000 [1e9]
    ├─ [0] VM::assertEq(1000000000 [1e9], 1000000000 [1e9], "one deposit pulled") [staticcall]
    │   └─ ← [Return]
    ├─ [777] 0x3600000000000000000000000000000000000000::allowance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1) [staticcall]
    │   └─ ← [Return] 0
    ├─ [0] VM::assertEq(0, 0, "no allowance left") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [0] VM::expectRevert(custom error 0xc31eb0e0: dc8d807e00000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ [98890] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [98482] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2708] ApproveAndDepositNestVaultHook::inspect(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029c…<80 bytes redacted>
    │   │   ├─ [4474] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, hookArgs: 0xd258029c…<80 bytes redacted>, globalProof: [], strategyProof: [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [986] ApproveAndDepositNestVaultHook::decodeUsePrevHookAmount(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] ApproveAndDepositNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [13017] ApproveAndDepositNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x2ae2fe3d…<708 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, value: 0, callData: 0x16c730be…<580 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x05b4fe91…<708 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7555] ApproveAndDepositNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [13759] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [13297] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [9658] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   │   │   ├─ [9196] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [2345] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x6da3eeec…<65 bytes redacted>))
    │   │   │   │   │   │   │   ├─ [1615] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x6da3eeec…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   └─ ← [Revert] OPERATION_FAILED()
    │   └─ ← [Revert] OPERATION_FAILED()
    ├─ [0] VM::startPrank(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   └─ ← [Return]
    ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   └─ ← [Return] true
    ├─ [0] VM::expectRevert(custom error 0xf28dceb3:  :Predicate.validateAttestation: statement UUID already used)
    │   └─ ← [Return]
    ├─ [13759] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   ├─ [13297] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [9658] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [9196] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [2345] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x6da3eeec…<65 bytes redacted>))
    │   │   │   │   │   ├─ [1615] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0x6da3eeec…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    │   └─ ← [Revert] Predicate.validateAttestation: statement UUID already used
    ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   └─ ← [Return] true
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [0] VM::addr(<pk>) [staticcall]
    │   └─ ← [Return] someOtherCaller: [0xE451a92f2C48a19420bCCB6A839843290d411Faf]
    ├─ [0] VM::label(someOtherCaller: [0xE451a92f2C48a19420bCCB6A839843290d411Faf], "someOtherCaller")
    │   └─ ← [Return]
    ├─ [0] VM::toString(someOtherCaller: [0xE451a92f2C48a19420bCCB6A839843290d411Faf]) [staticcall]
    │   └─ ← [Return] "0xE451a92f2C48a19420bCCB6A839843290d411Faf"
    ├─ [0] VM::ffi(["bash", "-c", "curl -sf -m 30 'https://api.nest.credit/v1/user/0xE451a92f2C48a19420bCCB6A839843290d411Faf/compliance-v2?vault=nest-opal-vault&chainId=5042&flow=deposit&purpose=transaction' | python3 -c 'import json,sys; d=json.load(sys.stdin)[\"data\"]; assert d[\"isCompliant\"], d.get(\"reason\"); print(d[\"complianceData\"])'"])
    │   └─ ← [Return] 0x00000000…<384 bytes redacted>
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [0] VM::expectRevert(custom error 0xc31eb0e0: dc8d807e00000000000000000000000000000000000000000000000000000000)
    │   └─ ← [Return]
    ├─ [109801] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [109393] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24], hookCalldata: [0x955449be…<561 bytes redacted>], expectedAssetsOrSharesOut: [1], globalProofs: [[]], strategyProofs: [[0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(ApproveAndDepositNestVaultHook: [0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [2708] ApproveAndDepositNestVaultHook::inspect(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029c…<80 bytes redacted>
    │   │   ├─ [4474] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, hookArgs: 0xd258029c…<80 bytes redacted>, globalProof: [], strategyProof: [0xd96dafa30244f36864a7e77e84565fbd643cf5f095a4ded35cf92455dce5ede5, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [986] ApproveAndDepositNestVaultHook::decodeUsePrevHookAmount(0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] ApproveAndDepositNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [13017] ApproveAndDepositNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x2ae2fe3d…<708 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, value: 0, callData: 0x16c730be…<580 bytes redacted> }), Execution({ target: 0x3600000000000000000000000000000000000000, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x94A20AFfFa0cE7257445a1eC644043A6Be0d3C24, value: 0, callData: 0x05b4fe91…<708 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7555] ApproveAndDepositNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<561 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [24670] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [24208] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [20569] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   │   │   ├─ [20107] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [13256] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xd1a764dd…<65 bytes redacted>))
    │   │   │   │   │   │   │   ├─ [12526] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xd1a764dd…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xe7cb3e74724b016ed7a7e07f1111a9d653d5735c24285b705fd01c13f06bae51, 28, 94829144967303321956802439934833109848302047933904588550117769390483388860826, 31338160306173446507011182515639646499147078474049143872401275815571403552702) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Return] 0xFfbAc871e88FEB2282c32E0952d83939E7709173
    │   │   │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   └─ ← [Revert] OPERATION_FAILED()
    │   └─ ← [Revert] OPERATION_FAILED()
    ├─ [0] VM::startPrank(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   └─ ← [Return]
    ├─ [20586] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 1000000000 [1e9])
    │   └─ ← [Return] true
    ├─ [0] VM::expectRevert(custom error 0xf28dceb3:  0Predicate.validateAttestation: Invalid signature)
    │   └─ ← [Return]
    ├─ [24670] 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>)
    │   ├─ [24208] 0x72b11E718c9735fcb23A17aFc21e124ca9B3a471::deposit(0x3600000000000000000000000000000000000000, 1000000000 [1e9], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   ├─ [893] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0x16c730be) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [20569] 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>)
    │   │   │   ├─ [20107] 0x41cF43F698634AF576d8a8877e2e1bF68aD9D384::checkCompliance(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xd0e30db0, 0x00000000…<384 bytes redacted>) [delegatecall]
    │   │   │   │   ├─ [1343] 0x93786916e1EE5913A45662a5986559f5785a5BA4::canCall(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0x37e4af0a) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [13256] 0xe15a8Ca5BD8464283818088c1760d8f23B6a216E::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xd1a764dd…<65 bytes redacted>))
    │   │   │   │   │   ├─ [12526] 0x76fE371Cce9da65818F17131a1cfFbC52652994c::validateAttestation(("<uuid redacted>", 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xAc002355Fe37C73e9E53BE8296D4A75eeCC257ef, 0, 0xd0e30db0, "x-managed-policy-8a45c2ae80a41dac8475d7b73a432c95", 1797243951 [1.797e9]), ("<uuid redacted>", 1797243951 [1.797e9], 0x7F3b43C77D47Ff77aC0F8C16bDc11523Ec6aA1e7, 0xd1a764dd…<65 bytes redacted>)) [delegatecall]
    │   │   │   │   │   │   ├─ [3000] PRECOMPILES::ecrecover(0xe7cb3e74724b016ed7a7e07f1111a9d653d5735c24285b705fd01c13f06bae51, 28, 94829144967303321956802439934833109848302047933904588550117769390483388860826, 31338160306173446507011182515639646499147078474049143872401275815571403552702) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0xFfbAc871e88FEB2282c32E0952d83939E7709173
    │   │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    │   └─ ← [Revert] Predicate.validateAttestation: Invalid signature
    ├─ [686] 0x3600000000000000000000000000000000000000::approve(0xB65B65CfF0CA1f3cc12fe58a13110E43DfA999F1, 0)
    │   └─ ← [Return] true
    ├─ [0] VM::stopPrank()
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] VM::assertEq(889256448 [8.892e8], 889256448 [8.892e8], "neither minted anything") [staticcall]
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 1000000000 [1e9]
    ├─ [0] VM::assertEq(1000000000 [1e9], 1000000000 [1e9], "neither pulled USDC") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [287639] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 0], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [287233] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08], hookCalldata: [0x00000000…<125 bytes redacted>, 0x00000000…<85 bytes redacted>], expectedAssetsOrSharesOut: [0, 0], globalProofs: [[], []], strategyProofs: [[0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697], [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1576] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::inspect(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4461] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, hookArgs: 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x555a06a7bb1595c85c5878cd9fd6b7d2a515063b7b8499582af6f08a4cd6d57c, 0x85822a1cae154a54bc7494f5f67d15f665f82e18df24227609f8dd9356336cd3, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [923] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::decodeUsePrevHookAmount(0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [7439] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x2ae2fe3d…<260 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, value: 0, callData: 0x095ea7b3…<68 bytes redacted> }), Execution({ target: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, value: 0, callData: 0x05b4fe91…<260 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4113] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [4913] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0)
    │   │   │   ├─ [4560] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0)
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [22713] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   ├─ [22360] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::approve(0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   ├─ emit Approval(owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, spender: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   └─ ← [Return] true
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1875] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<125 bytes redacted>)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0x0000000000000000000000000000000000000000, usePrevHookAmount: false, hookCalldata: 0x00000000…<125 bytes redacted>)
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0x343Cd015339Be39d62d220313654600BbC24cd08) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1279] 0x343Cd015339Be39d62d220313654600BbC24cd08::inspect(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4451] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x343Cd015339Be39d62d220313654600BbC24cd08, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xfc2f1a072e91b8aa2bd287c8684bef189ec29427a4e59aa5ecc91b9c3221778e, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [895] 0x343Cd015339Be39d62d220313654600BbC24cd08::decodeUsePrevHookAmount(0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1550] 0x343Cd015339Be39d62d220313654600BbC24cd08::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5955] 0x343Cd015339Be39d62d220313654600BbC24cd08::build(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0x7d41c86e…<100 bytes redacted> }), Execution({ target: 0x343Cd015339Be39d62d220313654600BbC24cd08, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7158] 0x343Cd015339Be39d62d220313654600BbC24cd08::preExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [131230] 0xD258029cF5a177e3306E09Fbea63424543a505c0::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [130871] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::requestRedeem(889256448 [8.892e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x7d41c86e) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [40600] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc429916500000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c0000000000000000000000000000000000000000000000000000000003500fa00) [delegatecall]
    │   │   │   │   │   ├─ [3417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [3067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   ├─ [33998] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [33639] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::transferFrom(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [4645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   ├─ emit Transfer(from: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, to: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [delegatecall]
    │   │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000003500fa00
    │   │   │   │   ├─ [81522] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::28a99b80(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   ├─ [741] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f1ea5e79(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000003500fa0000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [32155] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::increaseTotalPendingShares(889256448 [8.892e8])
    │   │   │   │   │   │   ├─ [31808] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::increaseTotalPendingShares(889256448 [8.892e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x3e1bc6f3) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 0, : 889256448 [8.892e8])
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ emit RedeemRequest(controller: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, requestId: 0, sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 889256448 [8.892e8])
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Return] 0
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [8897] 0x343Cd015339Be39d62d220313654600BbC24cd08::postExecute(0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<85 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2418] 0x343Cd015339Be39d62d220313654600BbC24cd08::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] 0x343Cd015339Be39d62d220313654600BbC24cd08::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 889256448 [8.892e8]
    │   │   ├─ emit HookExecuted(hook: 0x343Cd015339Be39d62d220313654600BbC24cd08, prevHook: 0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x00000000…<85 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4, 0x343Cd015339Be39d62d220313654600BbC24cd08])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [2767] 0xD258029cF5a177e3306E09Fbea63424543a505c0::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2414] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 889256448 [8.892e8]
    │   └─ ← [Return] 889256448 [8.892e8]
    ├─ [0] VM::assertEq(889256448 [8.892e8], 889256448 [8.892e8], "all pending") [staticcall]
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::assertEq(0, 0, "shares escrowed by Nest") [staticcall]
    │   └─ ← [Return]
    ├─ [0] VM::prank(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7)
    │   └─ ← [Return]
    ├─ [116735] 0xD258029cF5a177e3306E09Fbea63424543a505c0::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 355702579 [3.557e8])
    │   ├─ [116382] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::fulfillRedeem(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 355702579 [3.557e8]) [delegatecall]
    │   │   ├─ [7343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x4371e7eC29BbB60872E15C5123C3CaC948967Eb7, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x36ac15ef) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [1281] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [staticcall]
    │   │   │   ├─ [931] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::getRateInQuoteSafe(0x3600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   │   └─ ← [Return] 0x00000000000000000000000000000000000000000000000000000000001128b7
    │   │   ├─ [104037] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::9298f117(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c0000000000000000000000000000000000000000000000000000000015339733000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165000000000000000000000000360000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001128b7) [delegatecall]
    │   │   │   ├─ [872] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::decimals() [staticcall]
    │   │   │   │   ├─ [525] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::decimals() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 6
    │   │   │   │   └─ ← [Return] 6
    │   │   │   ├─ [614] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::9d56ffbb(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c20000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000000000000000000000000000000000000153397330000000000000000000000000000000000000000000000000000000017d783ff) [delegatecall]
    │   │   │   │   └─ ← [Stop]
    │   │   │   ├─ [39884] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::dff2ab13(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc42991650000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c00000000000000000000000000000000000000000000000000000000017d783ff0000000000000000000000000000000000000000000000000000000015339733) [delegatecall]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   ├─ [36785] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 399999999 [3.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 355702579 [3.557e8])
    │   │   │   │   │   ├─ [36417] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::exit(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x3600000000000000000000000000000000000000, 399999999 [3.999e8], 0xD258029cF5a177e3306E09Fbea63424543a505c0, 355702579 [3.557e8]) [delegatecall]
    │   │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165, 0x18457e61) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   ├─ [2645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   ├─ emit Transfer(from: 0xD258029cF5a177e3306E09Fbea63424543a505c0, to: 0x0000000000000000000000000000000000000000, value: 355702579 [3.557e8])
    │   │   │   │   │   │   ├─ [21135] 0x3600000000000000000000000000000000000000::transfer(0xD258029cF5a177e3306E09Fbea63424543a505c0, 399999999 [3.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ emit Exit(param0: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param1: 0x3600000000000000000000000000000000000000, param2: 399999999 [3.999e8], param3: 0xD258029cF5a177e3306E09Fbea63424543a505c0, param4: 355702579 [3.557e8])
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   └─ ← [Return]
    │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   └─ ← [Return] 399999999 [3.999e8]
    │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000017d783ff
    │   │   │   ├─ [8324] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::decreaseTotalPendingShares(355702579 [3.557e8])
    │   │   │   │   ├─ [7977] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::decreaseTotalPendingShares(355702579 [3.557e8]) [delegatecall]
    │   │   │   │   │   ├─ [5343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x41769a43) [staticcall]
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 889256448 [8.892e8], : 533553869 [5.335e8])
    │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   └─ ← [Return]
    │   │   │   ├─ emit RedeemFulfilled(param0: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, param1: 355702579 [3.557e8], param2: 399999999 [3.999e8], param3: 399999999 [3.999e8])
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000017d783ff
    │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000017d783ff
    │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000017d783ff
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [115941] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0x76a508261872e611850Bc344388e01403045CA9D], hookCalldata: [0x00000000…<148 bytes redacted>], expectedAssetsOrSharesOut: [0], globalProofs: [[]], strategyProofs: [[0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] }))
    │   ├─ [115615] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0x76a508261872e611850Bc344388e01403045CA9D], hookCalldata: [0x00000000…<148 bytes redacted>], expectedAssetsOrSharesOut: [0], globalProofs: [[]], strategyProofs: [[0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D]) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1291] UpdateRedeemNestVaultHook::inspect(0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4450] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0x76a508261872e611850Bc344388e01403045CA9D, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0x3bd6d967386b3c03920e9f3e9f3462bf3c30d82836cbe52bde9d26eecf7633df, 0xfdae52c05f0bf0d78f0cfb9dc8b0d15948ac840227980235b73da86f2b29b758, 0x5238e1f10346d8e0baaa0e63adb521472f2094e0a068385e5bba74cac38fe697] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [254] UpdateRedeemNestVaultHook::decodeUsePrevHookAmount(0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Revert] unrecognized function selector 0xe7745517 for contract 0x76a508261872e611850Bc344388e01403045CA9D, which has no fallback function.
    │   │   ├─ [1528] UpdateRedeemNestVaultHook::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [8848] UpdateRedeemNestVaultHook::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<148 bytes redacted>) [staticcall]
    │   │   │   ├─ [2767] 0xD258029cF5a177e3306E09Fbea63424543a505c0::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2414] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 533553869 [5.335e8]
    │   │   │   │   └─ ← [Return] 533553869 [5.335e8]
    │   │   │   └─ ← [Return] [Execution({ target: 0x76a508261872e611850Bc344388e01403045CA9D, value: 0, callData: 0x2ae2fe3d…<292 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0x2df1360c…<100 bytes redacted> }), Execution({ target: 0x76a508261872e611850Bc344388e01403045CA9D, value: 0, callData: 0x05b4fe91…<292 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [7485] UpdateRedeemNestVaultHook::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<148 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [45468] 0xD258029cF5a177e3306E09Fbea63424543a505c0::updateRedeem(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [45112] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::updateRedeem(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2df1360c) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [39968] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::1797c6ad(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000000000000000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165) [delegatecall]
    │   │   │   │   │   ├─ [703] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::e2c0155b(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000000000000000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000001fcd62cd) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [4324] 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e::decreaseTotalPendingShares(533553869 [5.335e8])
    │   │   │   │   │   │   ├─ [3977] 0x91151c0eFE0cd5b91e48639C2094Fb4FAC058b92::decreaseTotalPendingShares(533553869 [5.335e8]) [delegatecall]
    │   │   │   │   │   │   │   ├─ [1343] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0xD258029cF5a177e3306E09Fbea63424543a505c0, 0x2afa49257C960dB6d9D7114EEb085c2db1CCD98e, 0x41769a43) [staticcall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   │   │   │   ├─ emit TotalPendingSharesUpdated(: 533553869 [5.335e8], : 0)
    │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   └─ ← [Return]
    │   │   │   │   │   ├─ [29967] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(000000000000000000000000119dd7daff816f29d7ee47596ae5e4bdc4299165000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c000000000000000000000000000000000000000000000000000000001fcd62cd) [delegatecall]
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   │   │   ├─ [25396] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 533553869 [5.335e8])
    │   │   │   │   │   │   │   ├─ [25043] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 533553869 [5.335e8]) [delegatecall]
    │   │   │   │   │   │   │   │   ├─ [645] 0x7bc28c4085933bC3fc84DDBebE1C4009DdDE96F4::beforeTransfer(0xD258029cF5a177e3306E09Fbea63424543a505c0) [staticcall]
    │   │   │   │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   │   │   │   ├─ emit Transfer(from: 0xD258029cF5a177e3306E09Fbea63424543a505c0, to: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, value: 533553869 [5.335e8])
    │   │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   │   │   │   └─ ← [Return] 533553869 [5.335e8]
    │   │   │   │   │   │   │   └─ ← [Return] 533553869 [5.335e8]
    │   │   │   │   │   │   └─ ← [Return] 0x000000000000000000000000000000000000000000000000000000001fcd62cd
    │   │   │   │   │   ├─ emit RedeemUpdated(: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, : 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, : 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, : 533553869 [5.335e8], : 0)
    │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   └─ ← [Return]
    │   │   │   └─ ← [Return]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [8750] UpdateRedeemNestVaultHook::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x00000000…<148 bytes redacted>)
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 533553869 [5.335e8]
    │   │   │   │   └─ ← [Return] 533553869 [5.335e8]
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2484] UpdateRedeemNestVaultHook::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1158] UpdateRedeemNestVaultHook::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 533553869 [5.335e8]
    │   │   ├─ emit HookExecuted(hook: UpdateRedeemNestVaultHook: [0x76a508261872e611850Bc344388e01403045CA9D], prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x00000000…<148 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0x76a508261872e611850Bc344388e01403045CA9D])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [2767] 0xD258029cF5a177e3306E09Fbea63424543a505c0::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2414] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::pendingRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::assertEq(0, 0, "rest cancelled") [staticcall]
    │   └─ ← [Return]
    ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 355702579 [3.557e8]
    │   └─ ← [Return] 355702579 [3.557e8]
    ├─ [0] VM::assertEq(355702579 [3.557e8], 355702579 [3.557e8], "fill untouched by the cancel") [staticcall]
    │   └─ ← [Return]
    ├─ [1417] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [1067] 0x28206C5694f6Dc228ef040990aab10e30bdf8758::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 533553869 [5.335e8]
    │   └─ ← [Return] 533553869 [5.335e8]
    ├─ [0] VM::assertEq(533553869 [5.335e8], 533553869 [5.335e8], "unfilled shares back") [staticcall]
    │   └─ ← [Return]
    ├─ [2564] 0xD258029cF5a177e3306E09Fbea63424543a505c0::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2214] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 399999999 [3.999e8]
    │   └─ ← [Return] 399999999 [3.999e8]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 1000000000 [1e9]
    ├─ [0] VM::prank(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06])
    │   └─ ← [Return]
    ├─ [92189] 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [399999999 [3.999e8]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] }))
    │   ├─ [91875] 0x770abd170404B8ed8182c04f380E567e647b457D::executeHooks(ExecuteArgs({ hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943], hookCalldata: [0x955449be…<85 bytes redacted>], expectedAssetsOrSharesOut: [399999999 [3.999e8]], globalProofs: [[]], strategyProofs: [[0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e]] })) [delegatecall]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [853] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::isAnyManager(pilotManager: [0xAE99aC95367787682B1235841C72EA887ADEaA06], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   ├─ [677] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::isHookRegistered(0xAaBdD86B2cE655422F319C22765e26CfA6873943) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [1257] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::inspect(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] 0xd258029cf5a177e3306e09fbea63424543a505c0
    │   │   ├─ [4449] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698::validateHook(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, ValidateHookArgs({ hookAddress: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, hookArgs: 0xd258029cf5a177e3306e09fbea63424543a505c0, globalProof: [], strategyProof: [0xff0b4b6ba816f1f1f6937e9a94e63c7d3030b77a9a24ad933020db344190836c, 0x3f06a7c905f1ec9de96e79645cf75ae337133821299dc29afa84ee88c1587e4b, 0x2ae369c90d7f72b897f0f8cd506900f54699e90dae22cd351c75bccaea066f3e] })) [staticcall]
    │   │   │   └─ ← [Return] true
    │   │   ├─ [917] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::decodeUsePrevHookAmount(0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] false
    │   │   ├─ [1528] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::setExecutionContext(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [5933] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::build(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>) [staticcall]
    │   │   │   └─ ← [Return] [Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x2ae2fe3d…<228 bytes redacted> }), Execution({ target: 0xD258029cF5a177e3306E09Fbea63424543a505c0, value: 0, callData: 0xba087652…<100 bytes redacted> }), Execution({ target: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, value: 0, callData: 0x05b4fe91…<228 bytes redacted> })]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [12321] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::preExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [1210] 0xD258029cF5a177e3306E09Fbea63424543a505c0::asset() [staticcall]
    │   │   │   │   ├─ [863] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::asset() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   │   └─ ← [Return] 0x3600000000000000000000000000000000000000
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 355702579 [3.557e8]
    │   │   │   │   └─ ← [Return] 355702579 [3.557e8]
    │   │   │   ├─ [1877] 0xD258029cF5a177e3306E09Fbea63424543a505c0::share() [staticcall]
    │   │   │   │   ├─ [1530] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::share() [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   │   └─ ← [Return] 0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165
    │   │   │   └─ ← [Stop]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [16436] 0xD258029cF5a177e3306E09Fbea63424543a505c0::redeem(355702579 [3.557e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   ├─ [16077] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::redeem(355702579 [3.557e8], 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   ├─ [2893] 0x4e9be1e46366e0F255ca7578467e3e0BBE7514DE::canCall(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0xD258029cF5a177e3306E09Fbea63424543a505c0, 0xba087652) [staticcall]
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000000000001
    │   │   │   │   ├─ [9729] 0x4aBbeDEf694143DA297f6d18B019Da7b1870140C::e8d62f74(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000001533973300000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c0000000000000000000000003600000000000000000000000000000000000000) [delegatecall]
    │   │   │   │   │   ├─ [971] 0x7167a414E6E71C3bc6b37dd8aC0F93933D118Fff::f356b38f(8d327cc9157d67bbcdfb7458a8210f70aaa0f2cbd2dc6f3d23140e557560c200000000000000000000000000000000000000000000000000000000001533973300000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c00000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c) [delegatecall]
    │   │   │   │   │   │   └─ ← [Stop]
    │   │   │   │   │   ├─ [4054] 0x6403f298Dbf3fcaBA1B91Cb87Bb08A7802A24cE3::9729bb1e(0000000000000000000000003600000000000000000000000000000000000000000000000000000000000000d258029cf5a177e3306e09fbea63424543a505c000000000000000000000000048ff8982b6162bf7da6348061ce9964acfc8c71c0000000000000000000000000000000000000000000000000000000017d783ff) [delegatecall]
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 1000000000 [1e9]
    │   │   │   │   │   │   ├─ [1235] 0x3600000000000000000000000000000000000000::transfer(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 399999999 [3.999e8])
    │   │   │   │   │   │   │   └─ ← [Return] true
    │   │   │   │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   │   │   │   └─ ← [Return] 1399999999 [1.399e9]
    │   │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000017d783ff
    │   │   │   │   │   ├─ emit Withdraw(sender: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, receiver: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, owner: 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, assets: 399999999 [3.999e8], shares: 355702579 [3.557e8])
    │   │   │   │   │   └─ ← [Return] 0x0000000000000000000000000000000000000000000000000000000017d783ff
    │   │   │   │   └─ ← [Return] 399999999 [3.999e8]
    │   │   │   └─ ← [Return] 399999999 [3.999e8]
    │   │   ├─ [378] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::SUPER_VAULT_AGGREGATOR() [staticcall]
    │   │   │   └─ ← [Return] 0x8d6397E5a9F93fa166F00aBff1df87D842B30928
    │   │   ├─ [645] 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4::getAddress(0x8e28a5743fae4fd410640cf08d6397e5a9f93fa166f00abff1df87d842b30928) [staticcall]
    │   │   │   └─ ← [Return] 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698
    │   │   ├─ [9442] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::postExecute(0x0000000000000000000000000000000000000000, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c, 0x955449be…<85 bytes redacted>)
    │   │   │   ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   └─ ← [Return] 1399999999 [1.399e9]
    │   │   │   ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   │   │   │   └─ ← [Return] 0
    │   │   │   │   └─ ← [Return] 0
    │   │   │   └─ ← [Stop]
    │   │   ├─ [2440] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::resetExecutionState(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c)
    │   │   │   └─ ← [Stop]
    │   │   ├─ [1136] 0xAaBdD86B2cE655422F319C22765e26CfA6873943::getOutAmount(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   │   │   └─ ← [Return] 399999999 [3.999e8]
    │   │   ├─ emit HookExecuted(hook: 0xAaBdD86B2cE655422F319C22765e26CfA6873943, prevHook: 0x0000000000000000000000000000000000000000, targetedYieldSource: 0xD258029cF5a177e3306E09Fbea63424543a505c0, usePrevHookAmount: false, hookCalldata: 0x955449be…<85 bytes redacted>)
    │   │   ├─ emit HooksExecuted(hooks: [0xAaBdD86B2cE655422F319C22765e26CfA6873943])
    │   │   └─ ← [Stop]
    │   └─ ← [Return]
    ├─ [541] 0x3600000000000000000000000000000000000000::balanceOf(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   └─ ← [Return] 1399999999 [1.399e9]
    ├─ [0] console::log("USDC claimed for the fill / maxWithdraw quote:", 399999999 [3.999e8], 399999999 [3.999e8]) [staticcall]
    │   └─ ← [Stop]
    ├─ [0] VM::assertEq(399999999 [3.999e8], 399999999 [3.999e8], "claim pays exactly the quote") [staticcall]
    │   └─ ← [Return]
    ├─ [2727] 0xD258029cF5a177e3306E09Fbea63424543a505c0::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2374] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::claimableRedeemRequest(0, 0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::assertEq(0, 0, "nothing left claimable") [staticcall]
    │   └─ ← [Return]
    ├─ [2564] 0xD258029cF5a177e3306E09Fbea63424543a505c0::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [staticcall]
    │   ├─ [2214] 0xa6efF53E3B0FDD8c2Dde6574aEa51b49c69E15Fc::maxWithdraw(0x48FF8982b6162BF7DA6348061CE9964ACFc8C71c) [delegatecall]
    │   │   └─ ← [Return] 0
    │   └─ ← [Return] 0
    ├─ [0] VM::assertEq(0, 0, "position reconciled") [staticcall]
    │   └─ ← [Return]
    └─ ← [Stop]

Suite result: ok. 5 passed; 0 failed; 0 skipped; finished in 5.79s (21.07s CPU time)

Ran 1 test suite in 6.25s (5.79s CPU time): 5 tests passed, 0 failed, 0 skipped (5 total tests)
```
