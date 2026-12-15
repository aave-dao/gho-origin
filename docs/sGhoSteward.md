# sGhoSteward

## Overview

`sGhoSteward` lets the risk council update the `targetRate` and `supplyCap` of `sGHO`, and fund `sGHO` with GHO from the collector, without a governance vote. `sGHO` enforces its own limits, such as `MAX_SAFE_RATE`.

## Roles

| Role                      | Can                                                          |
| :------------------------ | :----------------------------------------------------------- |
| `DEFAULT_ADMIN_ROLE`      | Grant and revoke every role, rescue tokens and native tokens |
| `RATE_MANAGER_ROLE`       | Set, schedule or cancel the `targetRate`                     |
| `SUPPLY_CAP_MANAGER_ROLE` | Set the `supplyCap`                                          |
| `FUNDING_MANAGER_ROLE`    | Fund `sGHO` from the collector                               |

The constructor grants only `DEFAULT_ADMIN_ROLE`, to the owner. The admin grants every other role afterwards. The steward needs `YIELD_MANAGER_ROLE` and `RATE_CANCELLER_ROLE` on `sGHO`, and `FUNDS_ADMIN_ROLE` on the collector.

## Target rate

- `setTargetRate(targetRate, effectiveAt)` sets the rate that applies from `effectiveAt`. It reverts with `RateUnchanged` if `targetRate` is already the current rate, and overwrites any scheduled update.
- `effectiveAt` must be at least `MINIMUM_RATE_DELAY` (five days) ahead, so the steward cannot change the rate at once. Until then, any `RATE_CANCELLER_ROLE` holder on `sGHO` can cancel the update.
- `cancelTargetRate()` drops a scheduled update that is not yet effective.
- Passing the same `targetRate` and `effectiveAt` to the stewards of every chain keeps the yield indexes in sync.

## Supply cap

`setSupplyCap(supplyCap)` takes whole assets (not scaled by decimals). It reverts with `SupplyCapUnchanged` if the value is already set, and above `uint40`.

Every update is limited in two ways:

- At most one update per `MINIMUM_SUPPLY_CAP_DELAY` (36 hours).
- The change is at most `MAX_SUPPLY_CAP_PERCENT_CHANGE` (100%) of the current supply cap, up or down. A supply cap of 0 is allowed, and the steward cannot raise it afterwards.

## Funding

`sGHO` pays yield out of the GHO it holds, so the DAO keeps it funded. The steward sends GHO from the collector to `sGHO`, from one of three sources:

- `fundSGho(ghoAmount)`: GHO held by the collector.
- `fundSGhoFromAToken(aToken, ghoAmount)`: GHO withdrawn from an Aave v3 pool, using a GHO aToken held by the collector. `aToken` must be the GHO aToken of its own pool.
- `fundSGhoFromVault(vault, ghoAmount)`: GHO withdrawn from an ERC-4626 vault with GHO as its `asset`, such as a static aToken, using shares held by the collector. `vault` cannot be `sGHO` itself. Shares the vault does not burn go back to the collector.

Only the unused part of what a funding pulls from the collector is returned. Any balance the steward held beforehand is unaffected, and `DEFAULT_ADMIN_ROLE` can recover it with `emergencyTokenTransfer`, or `emergencyEtherTransfer` for the native token.

Every funding is limited in two ways:

- At most one funding per `MINIMUM_FUNDING_DELAY` (one day), from any source.
- At most `getMaxFundingAmount()` per funding. It is set at deployment, and only `DEFAULT_ADMIN_ROLE` can change it.

A funding reverts if `sGHO` receives less GHO than `ghoAmount`, or if the aToken or vault burns more than the collector sent to the steward.
