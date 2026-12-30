## Overview

These contracts each control different parameters related to GHO and its facilitators. They allow the Aave DAO and an approved Risk Council to change these parameters, according to set rules and configurations.

Each Steward is designed to have a specific set of segregated responsibilities in an effort to avoid having to redeploy the entire original Steward. Instead, only the specific steward whose responsibilities are affected will have to be redeployed.

The bucket, CCIP, GSM and [sGHO](/docs/sGhoSteward.md) Stewards share the same rules:

- For each parameter, the Aave DAO sets a maximum change per update (a percentage of the current value for caps and limits, a fixed amount for fees, CCIP rate limits and the sGHO rate), and a minimum and maximum value. It also sets a minimum delay between updates, shared by the parameters that are updated together. A parameter without these limits, or with a delay of 0, can't be updated. The checks are in [ParamLimits](/src/contracts/misc/libraries/ParamLimits.sol).
- If a cap or a limit is 0, only the Aave DAO can change it, except for the CCIP rate limits, where 0 means disabled.
- Access is managed with roles: the Aave DAO is the admin, the Risk Council updates the parameters, and the pause guardian can pause the updates. The Risk Council role is in [GhoStewardBase](/src/contracts/misc/GhoStewardBase.sol), the admin and the pause are in [PausableACL](/src/contracts/misc/PausableACL.sol).

### [GhoAaveSteward](/src/contracts/misc/GhoAaveSteward.sol)

This Steward manages parameters related to the GHO token. Specifically, it allows the Risk Council to change the following parameters:

- Borrow Rate
- Borrow Cap
- Supply Cap

In addition, the Aave DAO is allowed to change the configuration for the GHO Borrow Rate. This puts restrictions on how much the Risk Council is allowed to change parameters related to the borrow rate. There are 4 parameters that comprise the borrow rate:

- `optimalUsageRatio`
- `baseVariableBorrowRate`
- `variableRateSlope1`
- `variableRateSlope2`

For example, the Aave DAO can specify that the optimalUsageRatio variable may only be changed by 3% at a time.

### [GhoBucketSteward](/src/contracts/misc/GhoBucketSteward.sol)

This Steward allows the Risk Council to update the bucket capacities of the facilitators. The limits are set per facilitator.

### [GhoCcipSteward](/src/contracts/misc/GhoCcipSteward.sol)

This Steward allows the Risk Council to update the following parameters of the GHO CCIP token pool:

- Bridge limit, on Ethereum only
- Capacity and refill rate of the rate limits of each lane, in both directions

The bridge limit is shared by all lanes. The limits of the rate limits are set per lane, so a new chain can have lower maximums than a trusted one. They are the same in both directions, and the capacity and rate of both directions share the same delay. The Risk Council can enable a disabled rate limit, within the same limits, but can't disable one.

### [GhoGsmSteward](/src/contracts/misc/GhoGsmSteward.sol)

This Steward allows the Risk Council to update the following parameters of a GSM:

- Exposure cap
- Buy and sell fees

The limits are set per GSM, and both fees share the same delay. Unlike the exposure cap, a fee can be updated from 0.

Only the Aave DAO sets how much GHO a GSM can use from its `GhoReserve`. This limit should be above the value in GHO of the maximum exposure cap, or it blocks swaps first.

### [RiskCouncilControlled](/src/contracts/misc/RiskCouncilControlled.sol)

This is a helper contract to define the approved Risk Council and enforce its authority to call permissioned functions. Only `GhoAaveSteward` uses it.
