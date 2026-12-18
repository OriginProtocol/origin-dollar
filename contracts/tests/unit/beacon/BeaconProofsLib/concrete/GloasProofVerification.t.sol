// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {Unit_BeaconProofsLib_Shared_Test} from "tests/unit/beacon/BeaconProofsLib/shared/Shared.t.sol";

// --- Project imports
import {Endian} from "contracts/beacon/Endian.sol";

contract Unit_Concrete_BeaconProofsLib_GloasProofVerification_Test is Unit_BeaconProofsLib_Shared_Test {
    function test_verifyValidator_acceptsGloasProgressivePath() public view {
        uint40 validatorIndex = 100;
        bytes32 pubKeyHash = keccak256("pubkey");
        bytes32 withdrawalCredentials = keccak256("withdrawalCredentials");
        uint256 gindex = beaconProofs.gloasValidatorFieldGindex(validatorIndex, 0);
        bytes memory proof = _makeProofForIndex(gindex, withdrawalCredentials);
        bytes32 beaconRoot = _rootFromProof(proof, pubKeyHash, gindex);

        gloasBeaconProofs.verifyValidator(beaconRoot, pubKeyHash, proof, validatorIndex, withdrawalCredentials);
    }

    function test_verifyValidatorWithdrawable_acceptsGloasProgressivePath() public view {
        uint40 validatorIndex = 1_000;
        uint64 withdrawableEpoch = 123456;
        uint256 gindex = beaconProofs.gloasValidatorFieldGindex(validatorIndex, 7);
        bytes memory proof = _makeProofForIndex(gindex, keccak256("firstWitness"));
        bytes32 beaconRoot = _rootFromProof(proof, Endian.toLittleEndianUint64(withdrawableEpoch), gindex);

        gloasBeaconProofs.verifyValidatorWithdrawable(beaconRoot, validatorIndex, withdrawableEpoch, proof);
    }

    function test_verifyBalancesContainer_acceptsGloasProgressivePath() public view {
        bytes32 balancesRoot = keccak256("balancesRoot");
        uint256 gindex = beaconProofs.gloasBalancesContainerGindex();
        bytes memory proof = _makeProofForIndex(gindex, keccak256("firstWitness"));
        bytes32 beaconRoot = _rootFromProof(proof, balancesRoot, gindex);

        gloasBeaconProofs.verifyBalancesContainer(beaconRoot, balancesRoot, proof);
    }

    function test_verifyValidatorBalance_acceptsGloasProgressivePath() public view {
        uint40 validatorIndex = 401;
        uint64 balance = 42_000_000_000;
        bytes32 balanceLeaf = bytes32(uint256(_reverseBytes64(balance)) << 128);
        uint256 gindex = beaconProofs.gloasProgressiveListElementGindex(validatorIndex / 4);
        bytes memory proof = _makeListProof(gindex, keccak256("firstWitness"), validatorIndex + 1);
        bytes32 balancesRoot = _rootFromProof(proof, balanceLeaf, gindex);

        uint256 balanceGwei = gloasBeaconProofs.verifyValidatorBalance(balancesRoot, balanceLeaf, proof, validatorIndex);

        assertEq(balanceGwei, balance);
    }

    function test_verifyValidatorBalance_RevertWhen_indexIsPaddingWithinLastChunk() public {
        // Two real balances share a chunk with two padded zeroes.
        // The second validator's actual balance is zero and remains valid.
        bytes32 balanceLeaf = Endian.toLittleEndianUint64(33_000_000_000);
        bytes memory proof = abi.encodePacked(bytes32(0), Endian.toLittleEndianUint64(2));
        uint256 gindex = beaconProofs.gloasProgressiveListElementGindex(0);
        bytes32 balancesRoot = _rootFromProof(proof, balanceLeaf, gindex);
        assertEq(gloasBeaconProofs.verifyValidatorBalance(balancesRoot, balanceLeaf, proof, 0), 33_000_000_000);
        assertEq(gloasBeaconProofs.verifyValidatorBalance(balancesRoot, balanceLeaf, proof, 1), 0);

        vm.expectRevert("Invalid validator index");
        gloasBeaconProofs.verifyValidatorBalance(balancesRoot, balanceLeaf, proof, 2);
    }

    function test_verifyValidatorBalance_RevertWhen_listLengthIsForged() public {
        bytes32 balanceLeaf = Endian.toLittleEndianUint64(33_000_000_000);
        uint256 gindex = beaconProofs.gloasProgressiveListElementGindex(0);
        bytes memory proof = abi.encodePacked(bytes32(0), Endian.toLittleEndianUint64(1));
        bytes32 balancesRoot = _rootFromProof(proof, balanceLeaf, gindex);
        bytes memory forgedProof = abi.encodePacked(bytes32(0), Endian.toLittleEndianUint64(2));

        vm.expectRevert("Invalid balance proof");
        gloasBeaconProofs.verifyValidatorBalance(balancesRoot, balanceLeaf, forgedProof, 1);
    }

    function test_verifyPendingDepositsContainer_acceptsGloasProgressivePath() public view {
        bytes32 pendingDepositsRoot = keccak256("pendingDepositsRoot");
        uint256 gindex = beaconProofs.gloasPendingDepositsContainerGindex();
        bytes memory proof = _makeProofForIndex(gindex, keccak256("firstWitness"));
        bytes32 beaconRoot = _rootFromProof(proof, pendingDepositsRoot, gindex);

        gloasBeaconProofs.verifyPendingDepositsContainer(beaconRoot, pendingDepositsRoot, proof);
    }

    function test_verifyPendingDeposit_acceptsGloasProgressivePath() public view {
        uint32 pendingDepositIndex = 100;
        bytes32 pendingDepositRoot = keccak256("pendingDepositRoot");
        uint256 gindex = beaconProofs.gloasProgressiveListElementGindex(pendingDepositIndex);
        bytes memory proof = _makeListProof(gindex, keccak256("firstWitness"), pendingDepositIndex + 1);
        bytes32 pendingDepositsRoot = _rootFromProof(proof, pendingDepositRoot, gindex);

        gloasBeaconProofs.verifyPendingDeposit(pendingDepositsRoot, pendingDepositRoot, proof, pendingDepositIndex);
    }

    function test_verifyPendingDeposit_RevertWhen_indexIsPaddingWithinLastSubtree() public {
        // A two-element ProgressiveList uses one leaf in the second subtree,
        // with its remaining three entries zero-padded.
        bytes32 firstDeposit = keccak256("first deposit");
        bytes32 secondDeposit = keccak256("second deposit");
        bytes32 zeroPair = sha256(abi.encodePacked(bytes32(0), bytes32(0)));
        bytes32 length = Endian.toLittleEndianUint64(2);
        bytes memory proof = abi.encodePacked(bytes32(0), zeroPair, bytes32(0), firstDeposit, length);
        uint256 gindex = beaconProofs.gloasProgressiveListElementGindex(1);
        bytes32 depositsRoot = _rootFromProof(proof, secondDeposit, gindex);

        gloasBeaconProofs.verifyPendingDeposit(depositsRoot, secondDeposit, proof, 1);

        bytes memory paddingProof = abi.encodePacked(secondDeposit, zeroPair, bytes32(0), firstDeposit, length);
        uint256 paddingGindex = beaconProofs.gloasProgressiveListElementGindex(2);
        assertEq(_rootFromProof(paddingProof, bytes32(0), paddingGindex), depositsRoot);
        vm.expectRevert("Invalid deposit index");
        gloasBeaconProofs.verifyPendingDeposit(depositsRoot, bytes32(0), paddingProof, 2);
    }

    function test_verifyFirstPendingDeposit_acceptsGloasSlotPath() public view {
        uint64 slot = 987654;
        uint256 gindex = beaconProofs.gloasPendingDepositGindex(0);
        gindex = beaconProofs.concatGenIndices(gindex, 3, 4);
        bytes memory proof = _makeProofForIndex(gindex, keccak256("firstWitness"));
        bytes32 beaconRoot = _rootFromProof(proof, Endian.toLittleEndianUint64(slot), gindex);

        bool isEmpty = gloasBeaconProofs.verifyFirstPendingDeposit(beaconRoot, slot, proof);

        assertFalse(isEmpty);
    }

    function test_verifyFirstPendingDeposit_acceptsGloasEmptyQueueLength() public view {
        // SSZ ProgressiveList length mix-in is the right child of pending_deposits.
        uint256 lengthGindex = 46875;
        bytes memory proof = _makeProofForIndex(lengthGindex, bytes32(0));
        assertEq(proof.length, 15 * 32);
        bytes32 beaconRoot = _rootFromProof(proof, bytes32(0), lengthGindex);

        bool isEmpty = gloasBeaconProofs.verifyFirstPendingDeposit(beaconRoot, 0, proof);

        assertTrue(isEmpty);
    }

    function test_verifyFirstPendingDeposit_RevertWhen_gloasQueueLengthIsNonzero() public {
        uint256 lengthGindex = 46875;
        bytes memory proof = _makeProofForIndex(lengthGindex, keccak256("nonempty data root"));
        bytes32 beaconRoot = _rootFromProof(proof, Endian.toLittleEndianUint64(1), lengthGindex);

        vm.expectRevert("Invalid empty deposits proof");
        gloasBeaconProofs.verifyFirstPendingDeposit(beaconRoot, 1, proof);
    }

    function test_verifyFirstPendingDeposit_RevertWhen_proofTargetsNonexistentFirstEntry() public {
        // The old 16-witness proof describes a tree with an artificial first entry.
        uint256 gindex = beaconProofs.gloasPendingDepositGindex(0);
        bytes memory proof = _makeProofForIndex(gindex, bytes32(0));
        assertEq(proof.length, 16 * 32);
        bytes32 beaconRoot = _rootFromProof(proof, bytes32(0), gindex);

        vm.expectRevert("Invalid deposit slot proof");
        gloasBeaconProofs.verifyFirstPendingDeposit(beaconRoot, 1, proof);
    }

    function test_verifyValidator_RevertWhen_invalidGloasProof() public {
        uint40 validatorIndex = 100;
        bytes32 pubKeyHash = keccak256("pubkey");
        bytes32 withdrawalCredentials = keccak256("withdrawalCredentials");
        uint256 gindex = beaconProofs.gloasValidatorFieldGindex(validatorIndex, 0);
        bytes memory proof = _makeProofForIndex(gindex, withdrawalCredentials);

        vm.expectRevert("Invalid validator proof");
        gloasBeaconProofs.verifyValidator(
            keccak256("wrongRoot"), pubKeyHash, proof, validatorIndex, withdrawalCredentials
        );
    }

    function _makeListProof(uint256 gindex, bytes32 firstWitness, uint64 length)
        internal
        pure
        returns (bytes memory proof)
    {
        proof = _makeProofForIndex(gindex, firstWitness);
        bytes32 lengthWitness = Endian.toLittleEndianUint64(length);
        assembly {
            mstore(add(proof, mload(proof)), lengthWitness)
        }
    }

    function _reverseBytes64(uint64 v) internal pure returns (uint64) {
        return (v >> 56) | ((0x00FF000000000000 & v) >> 40) | ((0x0000FF0000000000 & v) >> 24)
            | ((0x000000FF00000000 & v) >> 8) | ((0x00000000FF000000 & v) << 8) | ((0x0000000000FF0000 & v) << 24)
            | ((0x000000000000FF00 & v) << 40) | ((0x00000000000000FF & v) << 56);
    }
}
