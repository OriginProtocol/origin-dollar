// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

/**
 * @title Interface for beacon chain deposit slot proofs.
 * @author Origin Protocol Inc
 */
interface IBeaconProofsDeposits {
    /// @dev The header fields have the same SSZ root as the beacon block.
    /// @param slot The child beacon block's slot.
    /// @param proposerIndex The child beacon block's proposer index.
    /// @param parentRoot The parent beacon block root.
    /// @param stateRoot The child beacon state root.
    /// @param bodyRoot The child beacon block body root.
    struct BeaconBlockHeader {
        uint64 slot;
        uint64 proposerIndex;
        bytes32 parentRoot;
        bytes32 stateRoot;
        bytes32 bodyRoot;
    }

    /// @dev Authenticates the child of a beacon block whose execution payload contained a deposit.
    /// @param childHeader The beacon block header of the child that applied the request.
    /// @param depositDataRoot SSZ root of the four deposit data fields.
    /// @param parentSlotProof Proof of the execution slot against the child's parent root.
    /// @param historicalSummaryIndex Historical summary index when authenticating an older child.
    /// @param childRootProof Proof against a later Gloas state's block roots or historical summaries.
    /// Empty when the authenticated root is the child itself.
    struct DepositSlotProof {
        BeaconBlockHeader childHeader;
        bytes32 depositDataRoot;
        bytes parentSlotProof;
        uint32 historicalSummaryIndex;
        bytes childRootProof;
    }

    /// @notice Verifies the Gloas child slot and returns the canonical pending deposit root.
    /// @dev Callers must establish that the deposit succeeded in the canonical execution chain
    /// at executionSlot and authenticate beaconBlockRoot against the same chain.
    /// @param beaconBlockRoot The authenticated beacon block root (child or later block).
    /// @param depositId The strategy's original deposit root, computed at execution time.
    /// @param executionSlot The slot of the execution block containing the deposit.
    /// @param proof The child header, its authentication proof and the parent slot proof.
    /// @return The pending deposit root using the proven child slot.
    function verifyDepositSlot(
        bytes32 beaconBlockRoot,
        bytes32 depositId,
        uint64 executionSlot,
        DepositSlotProof calldata proof
    ) external view returns (bytes32);
}
