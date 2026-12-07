# Nest nOPAL async exit on Arc: fork run

Generic ERC-7540 hooks against the live Nest nOPAL vault on an Arc fork.

| | |
|---|---|
| When | 2026-12-07 13:56 EET |
| Command | `forge test --match-path test/integration/NestNopalAsyncRedeemArcFork.t.sol -vv` |
| forge | forge Version: 1.4.4-v1.4.4 |
| Branch | `feat/nopal-test` at `a2a40c54` |
| Arc fork block | 34,600,000 |
| Result | **22 passed, 0 failed** |

Addresses are the deployed Arc production contracts read off the fork, so drift between Arc and `src/` fails the run.

| Role | Address |
|---|---|
| ApproveERC20Hook | `0x17DdFE8988cF71BBd672e5daFc4f6D02Cf279fA4` |
| RequestRedeem7540VaultHook | `0x343Cd015339Be39d62d220313654600BbC24cd08` |
| Redeem7540VaultHook | `0xAaBdD86B2cE655422F319C22765e26CfA6873943` |
| Withdraw7540VaultHook | `0xdd4d3e33a2231f4062E1c7df0991BaE09b069E4e` |
| CancelRedeemRequest7540Hook | `0x60Fd46210DACA64d91b6bc6d6566238723514c8B` |
| ERC7540YieldSourceOracle | `0x24aEEB728814aF79aD57305Bec5E328DC10341a0` |
| Nest USDC NestVault | `0xD258029cF5a177e3306E09Fbea63424543a505c0` |
| nOPAL share token / BoringVault | `0x119Dd7dAFf816f29D7eE47596ae5E4bdC4299165` |

Two fork caveats. Arc USDC cannot move in a fork, so a plain ERC-20 is etched over the facade for the payout leg only. Fulfilment is Nest's own role-gated action, performed by pranking the Safe their RolesAuthority approves.

## Output

```
Ran 22 tests for test/integration/NestNopalAsyncRedeemArcFork.t.sol:NestNopalAsyncRedeemArcFork
[PASS] test_ApproveThenRequest_StrategyIsOwnerControllerReceiver() (gas: 579750)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0

[PASS] test_Claim_MoreThanFulfilled_Reverts() (gas: 922501)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest fulfils shares: 500000000
    after fulfil  | nOPAL / pending / claimable: 0 500000000 500000000
    after fulfil  | strategy USDC / maxWithdraw: 0 560732000
    exec hook: Redeem7540VaultHook
      userOp failed: true
    after exec   | nOPAL / pending / claimable: 0 500000000 500000000
    after exec   | strategy USDC / maxWithdraw: 0 560732000

[PASS] test_Claim_OnlyFulfilledUsdcReachesStrategy() (gas: 1004614)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest fulfils shares: 500000000
    after fulfil  | nOPAL / pending / claimable: 0 500000000 500000000
    after fulfil  | strategy USDC / maxWithdraw: 0 560732000
    exec hook: Redeem7540VaultHook
      userOp failed: false
    after exec   | nOPAL / pending / claimable: 0 500000000 0
    after exec   | strategy USDC / maxWithdraw: 560732000 0

[PASS] test_ClaimedUsdc_IsSpendable() (gas: 897800)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest fulfils shares: 1000000000
    after fulfil  | nOPAL / pending / claimable: 0 0 1000000000
    after fulfil  | strategy USDC / maxWithdraw: 0 1121464000
    exec hook: Redeem7540VaultHook
      userOp failed: false
    after exec   | nOPAL / pending / claimable: 0 0 0
    after exec   | strategy USDC / maxWithdraw: 1121464000 0
    claimed USDC available to repay: 1121464000

[PASS] test_DataLayout_HasNoReceiverField() (gas: 11355)
Logs:
    request data bytes: 85
    claim data bytes  : 85

[PASS] test_DeployedCancelHook_UnsupportedByNest() (gas: 754828)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    direct cancelRedeemRequest ok / revert bytes: false 0
    exec hook: CancelRedeemRequest7540Hook
      userOp failed: true
    after exec   | nOPAL / pending / claimable: 0 1000000000 0
    after exec   | strategy USDC / maxWithdraw: 0 0

[PASS] test_FullFulfilment_ClosesPositionInOneClaim() (gas: 940054)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest fulfils shares: 1000000000
    after fulfil  | nOPAL / pending / claimable: 0 0 1000000000
    after fulfil  | strategy USDC / maxWithdraw: 0 1121464000
    exec hook: Redeem7540VaultHook
      userOp failed: false
    after exec   | nOPAL / pending / claimable: 0 0 0
    after exec   | strategy USDC / maxWithdraw: 1121464000 0

[PASS] test_IdenticalResubmission_DoubleBooks() (gas: 841562)
Logs:
    approve+request shares: 500000000
    after request | nOPAL / pending / claimable: 500000000 500000000 0
    approve+request shares: 500000000
    after request | nOPAL / pending / claimable: 0 1000000000 0

[PASS] test_Inspect_CommitsTheNestVault() (gas: 40188)
Logs:
    request leaf: 0xd258029cf5a177e3306e09fbea63424543a505c0
    claim leaf  : 0xd258029cf5a177e3306e09fbea63424543a505c0
    approve leaf: 0x119dd7daff816f29d7ee47596ae5e4bdc4299165d258029cf5a177e3306e09fbea63424543a505c0

[PASS] test_MarkMovesBeforeClaim_OnlyPendingReprices() (gas: 1050777)
Logs:
    mark set (PPS 6dp): 1200000
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    mark set (PPS 6dp): 1250000
    Nest fulfils shares: 500000000
    after fulfil  | nOPAL / pending / claimable: 0 500000000 500000000
    after fulfil  | strategy USDC / maxWithdraw: 0 625000000
    mark set (PPS 6dp): 1150000
    exec hook: Redeem7540VaultHook
      userOp failed: false
    after exec   | nOPAL / pending / claimable: 0 500000000 0
    after exec   | strategy USDC / maxWithdraw: 625000000 0

[PASS] test_NestNativeCancel_ReturnsSharesButHasNoHook() (gas: 534179)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest native cancel: updateRedeem(0, controller, owner)
    after cancel | nOPAL / pending / claimable: 1000000000 0 0

[PASS] test_Oracle_ReadsLiveRateAndTvl() (gas: 92212)
Logs:
    live PPS: 1121464
    vault TVL: 365886086191
    share decimals: 6

[PASS] test_Oracle_ZeroForUnrelatedAccount() (gas: 83960)
Logs:
    stranger NAV: 0

[PASS] test_PartialFulfilment_OracleCountsEachBalanceOnce() (gas: 864068)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    oracle held / pending / claimable: 0 1121464000 0
    Nest fulfils shares: 500000000
    after fulfil  | nOPAL / pending / claimable: 0 500000000 500000000
    after fulfil  | strategy USDC / maxWithdraw: 0 560732000
    oracle held / pending / claimable: 0 560732000 560732000

[PASS] test_RequestRedeem_WithoutShareApproval_Reverts() (gas: 468437)
Logs:
    exec hook: RequestRedeem7540VaultHook
      userOp failed: true
    after exec   | nOPAL / pending / claimable: 1000000000 0 0
    after exec   | strategy USDC / maxWithdraw: 0 0

[PASS] test_Request_ConsumesAllowanceExactly() (gas: 569500)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    residual share allowance: 0

[PASS] test_SecondFulfilment_CompletesTheExit() (gas: 1214730)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest fulfils shares: 500000000
    after fulfil  | nOPAL / pending / claimable: 0 500000000 500000000
    after fulfil  | strategy USDC / maxWithdraw: 0 560732000
    exec hook: Redeem7540VaultHook
      userOp failed: false
    after exec   | nOPAL / pending / claimable: 0 500000000 0
    after exec   | strategy USDC / maxWithdraw: 560732000 0
    Nest fulfils shares: 500000000
    after fulfil  | nOPAL / pending / claimable: 0 0 500000000
    after fulfil  | strategy USDC / maxWithdraw: 560732000 560732000
    exec hook: Redeem7540VaultHook
      userOp failed: false
    after exec   | nOPAL / pending / claimable: 0 0 0
    after exec   | strategy USDC / maxWithdraw: 1121464000 0

[PASS] test_SequentialRequests_Accumulate() (gas: 921634)
Logs:
    approve+request shares: 500000000
    after request | nOPAL / pending / claimable: 500000000 500000000 0
    approve+request shares: 500000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest fulfils shares: 1000000000
    after fulfil  | nOPAL / pending / claimable: 0 0 1000000000
    after fulfil  | strategy USDC / maxWithdraw: 0 1121464000

[PASS] test_ShortApproval_RevertsTheRequest() (gas: 525767)
[PASS] test_SizingSurface_DecodeAndReplaceShareAmount() (gas: 38600)
Logs:
    decoded amount: 1000000000
    resized amount: 250000000

[PASS] test_WithdrawHook_ClaimsAssetsNotShares() (gas: 909980)
Logs:
    approve+request shares: 1000000000
    after request | nOPAL / pending / claimable: 0 1000000000 0
    Nest fulfils shares: 1000000000
    after fulfil  | nOPAL / pending / claimable: 0 0 1000000000
    after fulfil  | strategy USDC / maxWithdraw: 0 1121464000
    exec hook: Withdraw7540VaultHook
      userOp failed: false
    after exec   | nOPAL / pending / claimable: 0 0 0
    after exec   | strategy USDC / maxWithdraw: 1121464000 0

[PASS] test_ZeroShares_RefusedByHook() (gas: 359881)
Logs:
    exec hook: RequestRedeem7540VaultHook
      userOp failed: true
    after exec   | nOPAL / pending / claimable: 1000000000 0 0
    after exec   | strategy USDC / maxWithdraw: 0 0

Suite result: ok. 22 passed; 0 failed; 0 skipped; finished in 649.54ms (67.27ms CPU time)

Ran 1 test suite in 651.95ms (649.54ms CPU time): 22 tests passed, 0 failed, 0 skipped (22 total tests)
```
