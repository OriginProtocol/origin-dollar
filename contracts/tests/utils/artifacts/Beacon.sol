// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

library Beacon {
    string internal constant PROOFS = "contracts/beacon/BeaconProofs.sol:BeaconProofs";
    string internal constant GLOAS_PROOFS = "contracts/beacon/BeaconProofsGloas.sol:BeaconProofsGloas";
    string internal constant FORK_ROUTER = "contracts/beacon/BeaconProofsForkRouter.sol:BeaconProofsForkRouter";
}
