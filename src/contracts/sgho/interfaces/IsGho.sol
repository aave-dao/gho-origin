// SPDX-License-Identifier: agpl-3
pragma solidity ^0.8.19;

/**
 * @title IsGho
 * @notice Interface for sGHO
 */
interface IsGho {
  /**
   * @notice Struct for signature parameters.
   * @param v The recovery ID of the signature.
   * @param r The R component of the signature.
   * @param s The S component of the signature.
   */
  struct SignatureParams {
    uint8 v;
    bytes32 r;
    bytes32 s;
  }

  /**
   * @notice Emitted when the yield index and the target rate are set at initialization.
   * @param yieldIndex The initial yield index, expressed in RAY.
   * @param targetRate The initial target rate, in basis points.
   * @param timestamp The timestamp of the initial yield index. It is never in the future.
   */
  event YieldInitialized(uint256 yieldIndex, uint256 targetRate, uint256 timestamp);

  /**
   * @notice Emitted when a target rate update is scheduled.
   * @param newRate The scheduled target rate, in basis points.
   * @param effectiveAt The timestamp at which the new rate takes effect.
   */
  event TargetRateScheduled(uint256 newRate, uint256 effectiveAt);

  /**
   * @notice Emitted when the yield index is updated.
   * @param timestamp The timestamp of the yield index, which can be earlier than the block timestamp.
   * @param yieldIndex The yield index, expressed in RAY.
   */
  event YieldIndexUpdated(uint256 timestamp, uint256 yieldIndex);

  /**
   * @notice Emitted when the target rate is updated.
   * @dev A scheduled update emits it when it is applied, which can be after `effectiveAt`.
   * @param newRate The new target rate, in basis points.
   * @param effectiveAt The timestamp from which the new rate applies. It is never in the future.
   */
  event TargetRateUpdated(uint256 newRate, uint256 effectiveAt);

  /**
   * @notice Emitted when a scheduled target rate update is cancelled or replaced.
   * @param rate The cancelled target rate.
   * @param effectiveAt The timestamp at which the cancelled rate would have taken effect.
   */
  event PendingTargetRateCancelled(uint256 rate, uint256 effectiveAt);

  /**
   * @notice Emitted when the supply cap is updated.
   * @param newSupplyCap The new supply cap.
   */
  event SupplyCapUpdated(uint256 newSupplyCap);

  /**
   * @notice Thrown when the target rate is set to a value greater than the max rate.
   */
  error MaxRateExceeded();

  /**
   * @notice Thrown when a zero address is provided for a critical parameter during initialization.
   */
  error ZeroAddressNotAllowed();

  /**
   * @notice Thrown when the yield accrued since the last checkpoint exceeds the supported range.
   */
  error YieldIndexOverflow();

  /**
   * @notice Thrown when the underlying asset does not have the same decimals as the vault.
   */
  error InvalidDecimals();

  /**
   * @notice Thrown when a target rate update is scheduled with an effective timestamp in the past.
   */
  error EffectiveTimestampInPast();

  /**
   * @notice Thrown when the initial checkpoint timestamp is in the future.
   */
  error LastUpdateInFuture();

  /**
   * @notice Thrown when the initial yield index is below RAY.
   */
  error YieldIndexTooLow();

  /**
   * @notice Thrown when there is no scheduled update to cancel, or it is already effective.
   */
  error NoPendingTargetRate();

  /**
   * @notice Deposits GHO into the vault using permit and mints sGHO shares to the receiver.
   * @dev A failed permit call is ignored.
   * @param assets The amount of GHO to deposit.
   * @param receiver The address that will receive the sGHO shares.
   * @param deadline The timestamp until which the signature is valid.
   * @param sig The signature of the caller.
   * @return The amount of sGHO shares minted.
   */
  function depositWithPermit(
    uint256 assets,
    address receiver,
    uint256 deadline,
    SignatureParams memory sig
  ) external returns (uint256);

  /**
   * @notice Pauses the contract.
   * @dev Only callable by `PAUSE_GUARDIAN_ROLE`.
   */
  function pause() external;

  /**
   * @notice Unpauses the contract.
   * @dev Only callable by `PAUSE_GUARDIAN_ROLE`.
   */
  function unpause() external;

  /**
   * @notice Schedules a target rate update that takes effect at `effectiveAt`.
   * @dev Only callable by `YIELD_MANAGER_ROLE`.
   * @dev Reverts if the new rate exceeds `MAX_SAFE_RATE`.
   * @dev Overwrites a scheduled update that is not yet effective.
   * @dev The yield index is checkpointed at `effectiveAt`, not at execution time.
   * @param newRate The new annual rate, in basis points.
   * @param effectiveAt The timestamp at which the new rate takes effect.
   */
  function setTargetRate(uint16 newRate, uint40 effectiveAt) external;

  /**
   * @notice Cancels the scheduled target rate update.
   * @dev Only callable by `YIELD_MANAGER_ROLE`.
   * @dev Reverts with `NoPendingTargetRate` if no update is scheduled or it is already effective.
   */
  function cancelPendingTargetRate() external;

  /**
   * @notice Sets the supply cap for the vault.
   * @dev Only callable by `YIELD_MANAGER_ROLE`.
   * @dev Supply cap is in whole assets (not scaled by decimals).
   * @param newSupplyCap The new supply cap.
   */
  function setSupplyCap(uint256 newSupplyCap) external;

  /**
   * @notice Returns the address of the GHO token used as the underlying asset in the vault.
   * @return The address of the GHO token.
   */
  function GHO() external view returns (address);

  /**
   * @notice Returns the timestamp of the last time the yield index was updated.
   * @dev Accounts for a scheduled update once it is effective.
   * @return The Unix timestamp of the last update.
   */
  function lastUpdate() external view returns (uint256);

  /**
   * @notice Returns the total supply cap of the vault.
   * @dev Supply cap is in whole assets (not scaled by decimals).
   * @return The total supply cap.
   */
  function supplyCap() external view returns (uint256);

  /**
   * @notice Returns the current target rate for yield generation.
   * @dev Annual rate in basis points, compounded every second.
   * @dev Accounts for a scheduled update once it is effective.
   * @return The target rate in basis points.
   */
  function targetRate() external view returns (uint16);

  /**
   * @notice Returns the yield index at the last checkpoint.
   * @dev Use `convertToAssets(RAY)` to calculate the current index, including yield accrued since the last checkpoint.
   * @dev Accounts for a scheduled update once it is effective.
   * @return The yield index at the last checkpoint, expressed in RAY.
   */
  function yieldIndex() external view returns (uint256);

  /**
   * @notice Returns the scheduled target rate update, if any.
   * @dev Returns zeros if there is no scheduled update or if it is already effective.
   * @return newRate The scheduled target rate in basis points.
   * @return effectiveAt The timestamp at which the scheduled rate takes effect.
   */
  function pendingTargetRate() external view returns (uint16 newRate, uint40 effectiveAt);

  /**
   * @notice Returns the maximum safe rate for the vault.
   * @dev Maximum annual rate in basis points, compounded every second.
   * @return The maximum safe rate.
   */
  function MAX_SAFE_RATE() external view returns (uint16);

  /**
   * @notice Returns the identifier of the Pause Guardian role.
   * @dev This role can pause and unpause the contract.
   * @return The role identifier.
   */
  function PAUSE_GUARDIAN_ROLE() external view returns (bytes32);

  /**
   * @notice Returns the identifier of the Token Rescuer role.
   * @dev This role can rescue tokens held by the contract.
   * @return The role identifier.
   */
  function TOKEN_RESCUER_ROLE() external view returns (bytes32);

  /**
   * @notice Returns the identifier of the Yield Manager role.
   * @dev This role can update the target rate and the supply cap.
   * @return The role identifier.
   */
  function YIELD_MANAGER_ROLE() external view returns (bytes32);
}
