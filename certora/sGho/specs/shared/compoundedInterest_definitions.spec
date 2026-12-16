// Shared by compoundedInterest.spec and compoundedInterestFloor.spec.

methods {
    function calculateCompoundedInterest(uint256, uint40, uint256) external returns (uint256) envfree;
}

definition RAY() returns mathint = 10 ^ 27;
definition SECONDS_PER_YEAR() returns mathint = 365 * 24 * 3600;
definition MAX_ACCRUAL_EXPONENT() returns mathint = 21;
