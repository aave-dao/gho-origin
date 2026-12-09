# sGHO

## Overview

sGHO is an [ERC-4626](https://eips.ethereum.org/EIPS/eip-4626) vault over GHO. Its share price follows a yield index set by governance, not the GHO the vault holds. The DAO funds the yield by sending GHO to the vault.

## Yield

- The index compounds every second at `targetRate`, an annual rate in basis points capped at `MAX_SAFE_RATE`: `index * (1 + targetRate / year) ^ elapsed` from the last checkpoint, rounding down at every step.
- Growth over a period depends only on its length and the rate, not on how often users interact.
- The index is checkpointed only when a rate change takes effect, as of that change's timestamp. `yieldIndex()` and `lastUpdate()` return that checkpoint, while `convertToAssets` returns the current value.

## Multi-chain synchronization

sGHO can run on several chains with an identical yield index, as long as every checkpoint happens at the same timestamp on every chain.

- `setTargetRate(newRate, effectiveAt)` schedules a rate change at an absolute timestamp. A multi-chain AIP passes the same `effectiveAt` on every chain, so the rate switches at the same instant everywhere even though the payload executes at different times.
- A scheduled update takes effect at `effectiveAt` without a transaction, and views account for it from then on. The next rate update, deposit or withdrawal writes it to storage, checkpointed at `effectiveAt`. Transfers do not.
- To keep chains in sync, every scheduled update should be mirrored on all of them. A pending update can be overwritten by the next `setTargetRate` or dropped by `cancelPendingTargetRate`. To stay in sync, do either before the pending `effectiveAt` on every chain.
- `effectiveAt == now` applies the update immediately at the chain-local time, for single-chain deployments.
- A new chain is initialized from a live chain's `yieldIndex()`, `lastUpdate()` and `targetRate()`, with `lastUpdate` possibly in the past. A pending update on the source chain is not carried over and has to be scheduled on the new chain too. There is no function to overwrite the checkpoint after initialization.

## Supply cap

`supplyCap` is in whole assets (not scaled by decimals), stored as `uint40`. `maxDeposit` and `maxMint` stop at the cap, with the current assets rounded up. `maxDeposit` returns 0 when the remaining assets convert to zero shares.

## Events

| Event                        | Emitted when                                                                 |
| :--------------------------- | :--------------------------------------------------------------------------- |
| `TargetRateScheduled`        | `setTargetRate` is called, including with `effectiveAt == now`               |
| `YieldUpdated`               | The yield index and the target rate are updated, including at initialization |
| `PendingTargetRateCancelled` | A scheduled update is cancelled or replaced by a new one                     |

A scheduled update takes effect at `effectiveAt`. `YieldUpdated` is emitted by the first rate update, deposit or withdrawal at or after `effectiveAt`. It carries `effectiveAt`, not the block timestamp.

## Roles

| Role                  | Can                                                    |
| :-------------------- | :----------------------------------------------------- |
| `PAUSE_GUARDIAN_ROLE` | Pause and unpause deposits, withdrawals and transfers  |
| `TOKEN_RESCUER_ROLE`  | Rescue tokens sent to the vault by mistake, except GHO |
| `YIELD_MANAGER_ROLE`  | Set or schedule the target rate, set the supply cap    |
| `RATE_CANCELLER_ROLE` | Cancel a scheduled target rate update                  |

## Integrator notes

- **Pricing**: use `convertToAssets` or `previewRedeem`. `yieldIndex()` can be months old.
- **Withdrawals**: first come, first served. `maxWithdraw` and `maxRedeem` are limited by the GHO the vault holds, which can be below `totalAssets` until the DAO funds it.
- **Zero shares**: `deposit`, `mint`, `withdraw` and `redeem` revert with `InvalidShares` when the shares minted or burned are zero. That includes a deposit too small to mint one share.
- **Pausing**: blocks deposits, withdrawals and transfers. The `max*` functions return 0 while paused.
