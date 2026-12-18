// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import { BeaconProofsLib } from "./BeaconProofsLib.sol";
import { IBeaconProofs } from "../interfaces/IBeaconProofs.sol";
import { IBeaconProofsForkRouter } from "../interfaces/IBeaconProofsForkRouter.sol";

/**
 * @title Fork-aware beacon proof verifier selector.
 * @author Origin Protocol Inc
 * @dev Callers must use the returned verifier for every proof against the same
 * authenticated beacon block root, including proofs against its subtrees.
 * EIP-4788 stores the parent beacon root at the execution block timestamp.
 * Delay the switch to Gloas by one epoch to allow for missed slots at activation.
 * If a legacy parent survives the delay, Gloas block-root proofs still fail:
 * its BeaconState-relative validators and balances paths (358, 359) descend below the legacy
 * next_withdrawal_index leaf (89), and pending deposits (2957) descend below
 * deposit_requests_start_index (92). Both are uint64 SSZ leaves, so authenticating
 * a descendant would require a SHA-256 preimage or collision. This relies on
 * the Fulu and Gloas BeaconState layouts and must be reviewed if they change.
 */
contract BeaconProofsForkRouter is IBeaconProofsForkRouter {
    /// @dev Duration of a beacon chain slot in seconds.
    uint64 internal constant SLOT_DURATION = 12;
    /// @dev Delay of one epoch after Glamsterdam activation before accepting Gloas proofs.
    uint256 internal constant GLOAS_TRANSITION_DELAY = 32 * SLOT_DURATION;

    /// @notice Address of the verifier for the legacy Electra/Fulu SSZ proof format.
    address public immutable LEGACY_BEACON_PROOFS;
    /// @notice Address of the verifier for the Gloas progressive SSZ proof format.
    address public immutable GLOAS_BEACON_PROOFS;
    /// @notice Unix timestamp of the first Gloas slot on this network.
    uint256 public immutable GLAMSTERDAM_ACTIVATION_TIMESTAMP;

    /// @notice Configures the legacy and Gloas beacon proof verifiers and the fork activation time.
    /// @param legacyBeaconProofs Address of the legacy Electra/Fulu verifier.
    /// @param gloasBeaconProofs Address of the Gloas progressive SSZ verifier.
    /// @param glamsterdamActivationTimestamp Unix timestamp of the first Gloas slot.
    /// @param beaconGenesisTimestamp Beacon chain genesis timestamp used to validate slot alignment.
    constructor(
        address legacyBeaconProofs,
        address gloasBeaconProofs,
        uint256 glamsterdamActivationTimestamp,
        uint64 beaconGenesisTimestamp
    ) {
        require(legacyBeaconProofs.code.length != 0, "Invalid legacy proofs");
        require(gloasBeaconProofs.code.length != 0, "Invalid gloas proofs");

        LEGACY_BEACON_PROOFS = legacyBeaconProofs;
        GLOAS_BEACON_PROOFS = gloasBeaconProofs;
        GLAMSTERDAM_ACTIVATION_TIMESTAMP = glamsterdamActivationTimestamp;

        require(
            glamsterdamActivationTimestamp > beaconGenesisTimestamp,
            "Invalid activation timestamp"
        );
        uint256 elapsed = glamsterdamActivationTimestamp -
            beaconGenesisTimestamp;
        require(elapsed % SLOT_DURATION == 0, "Invalid activation timestamp");
    }

    /// @inheritdoc IBeaconProofsForkRouter
    function verifierForTimestamp(uint64 timestamp)
        external
        view
        returns (IBeaconProofs)
    {
        // A parent of the execution block in the activation slot still belongs
        // to the legacy fork.
        if (timestamp <= GLAMSTERDAM_ACTIVATION_TIMESTAMP) {
            return IBeaconProofs(LEGACY_BEACON_PROOFS);
        }

        // EIP-4788 returns the parent beacon block root, which can still belong
        // to the legacy fork if slots are missed at activation. Allow one epoch
        // for the transition before switching exclusively to the Gloas verifier.
        require(
            timestamp >=
                GLAMSTERDAM_ACTIVATION_TIMESTAMP + GLOAS_TRANSITION_DELAY,
            "Gloas transition delay"
        );

        return IBeaconProofs(GLOAS_BEACON_PROOFS);
    }

    /// @notice Computes the pending deposit root shared by both forks.
    /// @param pubKeyHash SSZ root of the validator's public key.
    /// @param withdrawalCredentials Withdrawal credentials of the deposit.
    /// @param amountGwei Deposit amount in Gwei.
    /// @param signature BLS deposit signature.
    /// @param slot Beacon slot of the pending deposit.
    /// @return Root of the SSZ pending-deposit container.
    function merkleizePendingDeposit(
        bytes32 pubKeyHash,
        bytes calldata withdrawalCredentials,
        uint64 amountGwei,
        bytes calldata signature,
        uint64 slot
    ) external pure returns (bytes32) {
        return
            BeaconProofsLib.merkleizePendingDeposit(
                pubKeyHash,
                withdrawalCredentials,
                amountGwei,
                signature,
                slot
            );
    }

    /// @notice Computes the signature root shared by both forks.
    /// @param signature BLS deposit signature.
    /// @return SSZ root of the signature.
    function merkleizeSignature(bytes calldata signature)
        external
        pure
        returns (bytes32)
    {
        return BeaconProofsLib.merkleizeSignature(signature);
    }
}
