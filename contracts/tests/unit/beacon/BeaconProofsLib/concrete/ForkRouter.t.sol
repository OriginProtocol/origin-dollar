// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {Base} from "tests/Base.t.sol";
import {Beacon} from "tests/utils/artifacts/Beacon.sol";
import {IBeaconProofs} from "contracts/interfaces/IBeaconProofs.sol";
import {IBeaconProofsForkRouter} from "contracts/interfaces/IBeaconProofsForkRouter.sol";

contract Unit_Concrete_BeaconProofsLib_ForkRouter_Test is Base {
    uint64 internal constant GENESIS = 1_000;
    uint64 internal constant ACTIVATION_TIMESTAMP = GENESIS + 12 * 100;
    uint64 internal constant TRANSITION_DELAY = 32 * 12;
    IBeaconProofs internal legacy;
    IBeaconProofs internal gloas;
    IBeaconProofsForkRouter internal router;

    function setUp() public override {
        super.setUp();
        legacy = IBeaconProofs(vm.deployCode(Beacon.PROOFS));
        gloas = IBeaconProofs(vm.deployCode(Beacon.GLOAS_PROOFS));
        router = IBeaconProofsForkRouter(
            vm.deployCode(
                Beacon.FORK_ROUTER, abi.encode(address(legacy), address(gloas), ACTIVATION_TIMESTAMP, GENESIS)
            )
        );

        vm.warp(ACTIVATION_TIMESTAMP + 48 * 12);
    }

    function test_verifierForTimestamp_historicalLegacyAfterActivation() public {
        assertEq(address(router.verifierForTimestamp(ACTIVATION_TIMESTAMP - 12)), address(legacy));
    }

    function test_verifierForTimestamp_activationBlockParentIsLegacy() public {
        assertEq(address(router.verifierForTimestamp(ACTIVATION_TIMESTAMP)), address(legacy));
    }

    function test_verifierForTimestamp_RevertWhen_firstSlotAfterActivation() public {
        vm.expectRevert("Gloas transition delay");
        router.verifierForTimestamp(ACTIVATION_TIMESTAMP + 12);
    }

    function test_verifierForTimestamp_RevertWhen_lastSlotBeforeTransitionEnds() public {
        vm.expectRevert("Gloas transition delay");
        router.verifierForTimestamp(ACTIVATION_TIMESTAMP + TRANSITION_DELAY - 12);
    }

    function test_verifierForTimestamp_afterTransitionDelay() public view {
        assertEq(address(router.verifierForTimestamp(ACTIVATION_TIMESTAMP + TRANSITION_DELAY)), address(gloas));
    }

    function test_verifierForTimestamp_laterGloasSlot() public view {
        assertEq(address(router.verifierForTimestamp(ACTIVATION_TIMESTAMP + TRANSITION_DELAY + 12)), address(gloas));
    }

    function test_merkleizePendingDeposit_matchesBothVerifiers() public view {
        bytes32 pubKeyHash = keccak256("pubkey");
        bytes memory withdrawalCredentials = abi.encodePacked(bytes32(uint256(123)));
        bytes memory signature = new bytes(96);
        uint64 amountGwei = 32_000_000_000;
        uint64 slot = 128;
        bytes32 root = IBeaconProofs(address(router))
            .merkleizePendingDeposit(pubKeyHash, withdrawalCredentials, amountGwei, signature, slot);
        assertEq(root, legacy.merkleizePendingDeposit(pubKeyHash, withdrawalCredentials, amountGwei, signature, slot));
        assertEq(root, gloas.merkleizePendingDeposit(pubKeyHash, withdrawalCredentials, amountGwei, signature, slot));
    }

    function test_merkleizeSignature_matchesBothVerifiers() public view {
        bytes memory signature = new bytes(96);
        bytes32 root = IBeaconProofs(address(router)).merkleizeSignature(signature);
        assertEq(root, legacy.merkleizeSignature(signature));
        assertEq(root, gloas.merkleizeSignature(signature));
    }

    function test_constructor_RevertWhen_legacyVerifierHasNoCode() public {
        vm.expectRevert("Invalid legacy proofs");
        vm.deployCode(Beacon.FORK_ROUTER, abi.encode(address(0), address(gloas), ACTIVATION_TIMESTAMP, GENESIS));
    }

    function test_constructor_RevertWhen_gloasVerifierHasNoCode() public {
        vm.expectRevert("Invalid gloas proofs");
        vm.deployCode(Beacon.FORK_ROUTER, abi.encode(address(legacy), address(0), ACTIVATION_TIMESTAMP, GENESIS));
    }

    function test_constructor_RevertWhen_activationNotAtSlotBoundary() public {
        vm.expectRevert("Invalid activation timestamp");
        vm.deployCode(
            Beacon.FORK_ROUTER, abi.encode(address(legacy), address(gloas), ACTIVATION_TIMESTAMP + 1, GENESIS)
        );
    }

    function test_constructor_RevertWhen_missingActivation() public {
        vm.expectRevert("Invalid activation timestamp");
        vm.deployCode(Beacon.FORK_ROUTER, abi.encode(address(legacy), address(gloas), uint256(0), GENESIS));
    }
}
