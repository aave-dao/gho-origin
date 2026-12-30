# sGhoSteward

## Overview

`sGhoSteward` lets the risk council update the `targetRate` and `supplyCap` of `sGHO`, and a funding manager fund `sGHO` with GHO from the collector, without a governance vote, within limits set by the Aave DAO. The rules shared with the other stewards are in [GHO Stewards](/docs/gho-stewards.md). `sGHO` enforces its own limits, such as `MAX_SAFE_RATE`.

## Roles

| Role                   | Can                                                                          |
| :--------------------- | :--------------------------------------------------------------------------- |
| `DEFAULT_ADMIN_ROLE`   | Set the limits, grant and revoke every role, rescue tokens and native tokens |
| `PAUSE_GUARDIAN_ROLE`  | Pause and unpause the updates and fundings                                   |
| `RISK_COUNCIL_ROLE`    | Schedule or cancel the `targetRate`, set the `supplyCap`                     |
| `FUNDING_MANAGER_ROLE` | Fund `sGHO` from the collector                                               |

The constructor grants every role except `FUNDING_MANAGER_ROLE`, which the admin grants afterwards. The admin is also a pause guardian. The steward needs `YIELD_MANAGER_ROLE` and `RATE_CANCELLER_ROLE` on `sGHO`, and `FUNDS_ADMIN_ROLE` on the collector.

## Target rate

- `updateTargetRate(newTargetRate, effectiveAt)` sets the rate that applies from `effectiveAt`. It reverts with `NoChange` if `newTargetRate` is already the current rate, and overwrites any scheduled update.
- `effectiveAt` must be at least `MINIMUM_RATE_DELAY` (five days) ahead, so the steward cannot change the rate at once. Until then, any `RATE_CANCELLER_ROLE` holder on `sGHO` can cancel the update.
- `cancelTargetRate()` drops a scheduled update that is not yet effective, even when the steward is paused. Pausing the steward does not cancel it.
- `setTargetRateConfig` sets the limits: a minimum delay between two updates, a maximum change from the current rate, and a range. A scheduled rate can be cancelled at once but only replaced after the delay, so the delay should be short.
- Passing the same `newTargetRate` and `effectiveAt` to the stewards of every chain keeps the yield indexes in sync. Their limits should be the same too, so that they all accept the update.

## Supply cap

`updateSupplyCap(newSupplyCap)` takes whole assets (not scaled by decimals). It reverts with `NoChange` if the value is already set, and above `uint40`.

`setSupplyCapConfig` sets the limits:

- A minimum delay between two updates.
- A maximum change, as a percentage of the current supply cap, up or down.
- A range. A supply cap of 0 is allowed if the range includes it, and the steward cannot raise it afterwards.

## Funding

`sGHO` pays yield out of the GHO it holds, so the DAO keeps it funded. The steward sends GHO from the collector to `sGHO`, from one of three sources:

- `fundSGho(ghoAmount)`: GHO held by the collector.
- `fundSGhoFromAToken(aToken, ghoAmount)`: GHO withdrawn from an Aave v3 pool, using a GHO aToken held by the collector. `aToken` must be the GHO aToken of its own pool.
- `fundSGhoFromVault(vault, ghoAmount)`: GHO withdrawn from an ERC-4626 vault with GHO as its `asset`, such as a static aToken, using shares held by the collector. `vault` cannot be `sGHO` itself. Shares the vault does not burn go back to the collector.

Only the unused part of what a funding pulls from the collector is returned. Any balance the steward held beforehand is unaffected, and `DEFAULT_ADMIN_ROLE` can recover it with `emergencyTokenTransfer`, or `emergencyEtherTransfer` for the native token.

`setFundingConfig` sets the limits:

- A minimum delay between two fundings, from any source.
- A minimum and maximum amount per funding.

A funding reverts if `sGHO` receives less GHO than `ghoAmount`, or if the aToken or vault burns more than the collector sent to the steward.
