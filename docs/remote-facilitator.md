## Overview

The following section explains how remote facilitators for GHO operate and outlines the contracts involved in the setup.

### [GhoDirectFacilitator](/src/contracts/facilitators/gsm/GhoDirectFacilitator.sol)

A minimal facilitator contract with minting and burning capabilities, controlled by a single entity. It must be granted the `Facilitator` role on the GHO token with a defined bucket capacity.

This contract can represent a remote minting strategy: it can mint any amount of GHO liquidity on Ethereum, which is then bridged to a remote chain for future use.

### [GhoReserve](/src/contracts/facilitators/gsm/GhoReserve.sol)

It holds GHO liquidity and allows authorized entities to use it up to a defined limit. It is intended for use on remote chains, where GHO is bridged from Ethereum, locked in this reserve, and later distributed by authorized entities through various strategies.

Instead of granting facilitator rights directly on the GHO token to remote facilitators, they are registered as entities in the `GhoReserve`. This indirection is necessary because GHO can only be minted on Ethereum.

A single `GhoReserve` instance can be shared across multiple remote facilitators, or each remote facilitator can have a dedicated one. Both setups are functionally equivalent, though the shared approach is simpler.

### [GhoCcipGateway](/src/contracts/facilitators/gsm/GhoCcipGateway.sol) and [GhoCcipRemoteGateway](/src/contracts/facilitators/gsm/GhoCcipRemoteGateway.sol)

They move unused GHO between the `GhoReserve` of Ethereum and the `GhoReserve` of a remote chain, through CCIP. The GHO in circulation does not change: CCIP locks the GHO on Ethereum and mints it on the remote chain, and burns and unlocks it on the way back.

- `GhoCcipGateway`, on Ethereum, sends GHO to the remote `GhoReserve`. Each remote chain has its own.
- `GhoCcipRemoteGateway`, on the remote chain, sends GHO back to the `GhoCcipGateway`, which restores it to the Ethereum `GhoReserve` on reception. GHO sent to a `GhoCcipGateway` by anyone else stays in it, until the Aave DAO returns it.

Each gateway must be registered as an entity in the `GhoReserve` of its chain. The limit of a `GhoCcipGateway` caps the GHO given to its remote chain: sending GHO uses the limit, and GHO that comes back frees it. The limit of a `GhoCcipRemoteGateway` caps the total amount sent back, as it is never freed.

The Aave DAO also sets a minimum and maximum amount per send, and a minimum delay between two sends. Within these limits, any address with the `SENDER_ROLE` role, such as the Risk Council or a job, can move GHO without a governance proposal. The admin and the pause are the same as for the [stewards](/docs/gho-stewards.md). The pause only blocks sending, never the reception of GHO.

The gateways must hold tokens to pay the CCIP fees.

The two gateways of a remote chain have each other's address, which can't be changed, so they are replaced together. [GhoCcipGatewayProcedure](/src/deployments/contracts/procedures/GhoCcipGatewayProcedure.sol) deploys both at the same address, predicted from the deployer, the CCIP selector of the remote chain and a version.

### Remote Facilitators

Remote facilitators function similarly to those on Ethereum, but the way GHO is brought into circulation differs (since GHO can only be minted on Ethereum). Existing minting strategies such as `GhoDirectMinter` (for distribution via Aave V3 Pools) and GSM (for swapping GHO with exogenous assets) can be adapted as remote facilitators using the following setup:

[On Ethereum]

1. A `GhoDirectFacilitator` contract is deployed to represent the minting strategy on the remote chain. It is granted the `Facilitator` role on the Ethereum `GhoToken` contract, with a defined bucket capacity of X.
2. An amount X of GHO is minted via the `GhoDirectFacilitator` and bridged to the remote chain (typically via `CCIP`).

Alternatively, a `GhoCcipGateway` can fund the remote chain with unused GHO from the Ethereum `GhoReserve`, without a dedicated `GhoDirectFacilitator`.

[On the Remote Chain]

1. A `GhoReserve` contract is deployed to hold the X GHO bridged from Ethereum. The remote minting strategy is registered as an entity in the `GhoReserve`, granting it permission to use and restore GHO liquidity.
2. The strategy operates using GHO from the `GhoReserve`, following its internal logic and collateralization rules.
3. Unused GHO remains in the `GhoReserve`. If the strategy is deprecated or idle for an extended period, the GHO can be transferred out and bridged back to Ethereum, to be burned or, with a `GhoCcipRemoteGateway`, restored to the Ethereum `GhoReserve`.

Note: A `GhoReserve` can support multiple minting strategies concurrently. It's up to the configuration whether to deploy a dedicated `GhoReserve` per strategy or share a single instance among several.
