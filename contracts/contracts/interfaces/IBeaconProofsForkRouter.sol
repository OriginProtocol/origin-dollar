// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import { IBeaconProofs } from "./IBeaconProofs.sol";

/**
 * @title Interface for the fork-aware beacon proof verifier selector.
 * @author Origin Protocol Inc
 */
interface IBeaconProofsForkRouter {
    /// @notice Unix timestamp of the first Gloas slot.
    function GLAMSTERDAM_ACTIVATION_TIMESTAMP() external view returns (uint256);

    /// @notice Selects the sole verifier for the parent beacon block referenced
    /// by an authenticated execution block timestamp.
    /// @param timestamp Execution block timestamp used to authenticate the parent beacon root.
    /// @return The verifier for the corresponding fork.
    function verifierForTimestamp(uint64 timestamp)
        external
        view
        returns (IBeaconProofs);
}
