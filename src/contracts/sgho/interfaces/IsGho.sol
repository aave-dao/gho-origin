// SPDX-License-Identifier: agpl-3
pragma solidity ^0.8.19;

/**
 * @title IsGho
 * @notice Interface for sGHO
 */
interface IsGho {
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
   * @notice Emitted when the target rate is updated.
   * @param newRate The new target rate.
   */
  event TargetRateUpdated(uint256 newRate);

  /**
   * @notice Emitted when the timestamp and yield index are updated.
   * @param timestamp The timestamp of the update.
   * @param currentRate The current yield index.
   */
  event ExchangeRateUpdated(uint256 timestamp, uint256 currentRate);

  /**
   * @notice Emitted when the supply cap is updated.
   * @param newSupplyCap The new supply cap.
   */
  event SupplyCapUpdated(uint256 newSupplyCap);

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
   * @notice Sets the target rate for yield generation.
   * @dev Only callable by `YIELD_MANAGER_ROLE`.
   * @dev Reverts if the new rate exceeds `MAX_SAFE_RATE`.
   * @param newRate The new annual rate in basis points, compounded every second.
   */
  function setTargetRate(uint16 newRate) external;

  /**
   * @notice Sets the supply cap for the vault.
   * @dev Only callable by `YIELD_MANAGER_ROLE`.
   * @dev Supply cap is in whole assets (not scaled by decimals).
   * @param newSupplyCap The new supply cap.
   */
  function setSupplyCap(uint256 newSupplyCap) external;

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

  /**
   * @notice Returns the address of the GHO token used as the underlying asset in the vault.
   * @return The address of the GHO token.
   */
  function GHO() external view returns (address);

  /**
   * @notice Returns the timestamp of the last time the yield index was updated.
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
   * @return The target rate in basis points.
   */
  function targetRate() external view returns (uint16);

  /**
   * @notice Returns the yield index at the last checkpoint.
   * @dev Use `convertToAssets(RAY)` to calculate the current index, including yield accrued since the last checkpoint.
   * @return The yield index at the last checkpoint, expressed in RAY.
   */
  function yieldIndex() external view returns (uint256);
}
