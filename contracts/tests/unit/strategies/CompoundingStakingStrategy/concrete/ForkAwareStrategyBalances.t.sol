// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {
    Unit_CompoundingStakingStrategy_Shared_Test
} from "tests/unit/strategies/CompoundingStakingStrategy/shared/Shared.t.sol";
import {Beacon} from "tests/utils/artifacts/Beacon.sol";
import {IBeaconProofs} from "contracts/interfaces/IBeaconProofs.sol";
import {
    CompoundingBalanceProofs as BalanceProofs,
    CompoundingPendingDepositProofs as PendingDepositProofs,
    CompoundingFirstPendingDepositSlotProofData as FirstPendingDepositSlotProofData,
    CompoundingStrategyValidatorProofData as StrategyValidatorProofData,
    CompoundingValidatorState as ValidatorState
} from "contracts/interfaces/strategies/CompoundingStakingTypes.sol";
import {Endian} from "contracts/beacon/Endian.sol";

contract Unit_Concrete_CompoundingStakingStrategy_ForkAwareStrategyBalances_Test is
    Unit_CompoundingStakingStrategy_Shared_Test
{
    uint64 internal constant ACTIVATION_SLOT = 200_000;
    uint64 internal constant VALIDATOR_BALANCE_GWEI = 33_000_000_000;
    IBeaconProofs internal gloas;

    // Gloas BeaconBlock-relative generalized indices for the synthetic proofs,
    // independently derived from the Lodestar SSZ layout.
    uint256 private constant VALIDATOR_1_PUBKEY_GINDEX = 747072;
    uint256 private constant VALIDATOR_1_WITHDRAWABLE_GINDEX = 747079;
    uint256 private constant FIRST_PENDING_DEPOSIT_SLOT_GINDEX = 749988;
    uint256 private constant BALANCES_CONTAINER_GINDEX = 2919;
    uint256 private constant PENDING_DEPOSITS_CONTAINER_GINDEX = 23437;

    struct Branch {
        uint256 index;
        uint256 depth;
        bytes32 node;
    }

    function setUp() public override {
        super.setUp();
        // Set up the existing validator and deposit accounting before upgrading the verifier.
        _processValidator(0, 0);
        address legacy = vm.deployCode(Beacon.PROOFS);
        gloas = IBeaconProofs(vm.deployCode(Beacon.GLOAS_PROOFS));
        address router = vm.deployCode(
            Beacon.FORK_ROUTER,
            abi.encode(
                legacy, address(gloas), BEACON_GENESIS_TIMESTAMP + 12 * ACTIVATION_SLOT, BEACON_GENESIS_TIMESTAMP
            )
        );
        address implementation = _deployStrategy(router);
        vm.etch(address(compoundingStakingStrategy), implementation.code);
    }

    function test_constructor_RevertWhen_verifierIsNotRouter() public {
        vm.expectRevert("Invalid beacon proofs router");
        _deployStrategy(address(mockBeaconProofs));
    }

    function test_constructor_RevertWhen_routerReturnsVerifierWithNoCode() public {
        vm.mockCall(
            address(mockBeaconProofs),
            abi.encodeWithSignature("verifierForTimestamp(uint64)", uint64(0)),
            abi.encode(address(0))
        );
        vm.expectRevert("Invalid beacon proofs router");
        _deployStrategy(address(mockBeaconProofs));
    }

    function test_constructor_RevertWhen_routerHasNoCode() public {
        vm.expectRevert("Invalid beacon proofs router");
        _deployStrategy(address(0));
    }

    function test_verifyBalances_RevertWhen_mixedProofFormats() public {
        (bytes32 blockRoot, BalanceProofs memory balanceProofs) = _snapshotProofs(ACTIVATION_SLOT - 1, false);

        // At Gloas index 0 the path ends 37 levels earlier than the legacy path.
        // That node is a genuine internal hash in the legacy tree.
        bytes memory legacyProof = balanceProofs.validatorBalanceProofs[0];
        bytes32 internalNode = balanceProofs.validatorBalanceLeaves[0];
        for (uint256 i = 0; i < 37; ++i) {
            internalNode = sha256(abi.encodePacked(internalNode, _witness(legacyProof, i)));
        }
        bytes memory shallowProof = abi.encodePacked(_witness(legacyProof, 37), _witness(legacyProof, 38));
        assertGt(
            gloas.verifyValidatorBalance(balanceProofs.balancesContainerRoot, internalNode, shallowProof, 0),
            VALIDATOR_BALANCE_GWEI
        );

        bytes32 realLeaf = balanceProofs.validatorBalanceLeaves[0];
        balanceProofs.validatorBalanceLeaves[0] = internalNode;
        balanceProofs.validatorBalanceProofs[0] = shallowProof;

        // The activation block references a legacy parent. Verify the snapshot
        // after activation to ensure the current timestamp cannot change its fork.
        vm.warp(BEACON_GENESIS_TIMESTAMP + 12 * ACTIVATION_SLOT);
        mockBeaconRootsContract.setBeaconRoot(block.timestamp, blockRoot);
        uint64 timestamp = _snapBalances();
        vm.warp(block.timestamp + 12);
        uint256 previousBalance = compoundingStakingStrategy.lastVerifiedEthBalance();

        vm.expectRevert("Invalid balance proof");
        compoundingStakingStrategy.verifyBalances(balanceProofs, _emptyPendingDepositProofs(0));
        assertEq(compoundingStakingStrategy.lastVerifiedEthBalance(), previousBalance);
        (, uint64 snapTimestamp,) = compoundingStakingStrategy.snappedBalance();
        assertEq(snapTimestamp, timestamp);

        balanceProofs.validatorBalanceLeaves[0] = realLeaf;
        balanceProofs.validatorBalanceProofs[0] = legacyProof;
        compoundingStakingStrategy.verifyBalances(balanceProofs, _emptyPendingDepositProofs(0));
        assertEq(compoundingStakingStrategy.lastVerifiedEthBalance(), uint256(VALIDATOR_BALANCE_GWEI) * 1 gwei);
    }

    function test_verifyBalances_firstGloasSlotAfterDelay() public {
        (bytes32 blockRoot, BalanceProofs memory balanceProofs) = _snapshotProofs(ACTIVATION_SLOT + 31, true);
        vm.warp(BEACON_GENESIS_TIMESTAMP + 12 * (ACTIVATION_SLOT + 32));
        mockBeaconRootsContract.setBeaconRoot(block.timestamp, blockRoot);
        _snapBalances();
        compoundingStakingStrategy.verifyBalances(balanceProofs, _emptyPendingDepositProofs(0));
        assertEq(compoundingStakingStrategy.lastVerifiedEthBalance(), uint256(VALIDATOR_BALANCE_GWEI) * 1 gwei);
    }

    function test_verifyBalances_RevertWhen_transitionDelay() public {
        (bytes32 blockRoot, BalanceProofs memory balanceProofs) = _snapshotProofs(ACTIVATION_SLOT, true);
        vm.warp(BEACON_GENESIS_TIMESTAMP + 12 * (ACTIVATION_SLOT + 1));
        mockBeaconRootsContract.setBeaconRoot(block.timestamp, blockRoot);
        _snapBalances();

        vm.expectRevert("Gloas transition delay");
        compoundingStakingStrategy.verifyBalances(balanceProofs, _emptyPendingDepositProofs(0));
    }

    function test_verifyBalances_RevertWhen_legacyParentPersistsAfterDelay() public {
        (bytes32 blockRoot, BalanceProofs memory balanceProofs) = _snapshotProofs(ACTIVATION_SLOT - 1, false);
        // Every slot during the transition could be missed. The first execution
        // block after the delay can still authenticate a legacy beacon parent.
        vm.warp(BEACON_GENESIS_TIMESTAMP + 12 * (ACTIVATION_SLOT + 32));
        mockBeaconRootsContract.setBeaconRoot(block.timestamp, blockRoot);
        _snapBalances();

        vm.expectRevert("Invalid balance container proof");
        compoundingStakingStrategy.verifyBalances(balanceProofs, _emptyPendingDepositProofs(0));

        // Supplying the Gloas proof length cannot authenticate the legacy
        // balances root at the Gloas generalized index either.
        balanceProofs.balancesContainerProof =
            bytes.concat(bytes32(0), bytes32(0), balanceProofs.balancesContainerProof);
        vm.expectRevert("Invalid balance container proof");
        compoundingStakingStrategy.verifyBalances(balanceProofs, _emptyPendingDepositProofs(0));
    }

    function test_verifyValidator_usesGloasProofAfterDelay() public {
        _stakeAndVerifyGloasValidator();
        (ValidatorState state, uint40 index) = compoundingStakingStrategy.validator(testValidators[1].publicKeyHash);
        assertEq(uint256(state), uint256(ValidatorState.VERIFIED));
        assertEq(index, 1);
    }

    function test_verifyDeposit_usesGloasForBothProofs() public {
        bytes32 pendingRoot = _stakeAndVerifyGloasValidator();
        uint64 processedSlot = ACTIVATION_SLOT + 96;
        uint64 firstPendingSlot = processedSlot - 1;
        uint64 withdrawableEpoch = type(uint64).max;

        (bytes32 blockRoot, bytes memory firstPendingSlotProof, bytes memory withdrawableProof) = _pairedProofs(
            FIRST_PENDING_DEPOSIT_SLOT_GINDEX,
            Endian.toLittleEndianUint64(firstPendingSlot),
            VALIDATOR_1_WITHDRAWABLE_GINDEX,
            Endian.toLittleEndianUint64(withdrawableEpoch)
        );

        uint64 timestamp = BEACON_GENESIS_TIMESTAMP + 12 * (processedSlot + 1);
        vm.warp(timestamp);
        mockBeaconRootsContract.setBeaconRoot(timestamp, blockRoot);
        FirstPendingDepositSlotProofData memory firstPending =
            FirstPendingDepositSlotProofData(firstPendingSlot, firstPendingSlotProof);
        StrategyValidatorProofData memory validatorData =
            StrategyValidatorProofData(withdrawableEpoch, new bytes(53 * 32));

        // A valid Gloas pending-deposit proof cannot be paired with a legacy
        // withdrawable-epoch proof for the same beacon block.
        vm.expectRevert("Invalid withdrawable proof");
        compoundingStakingStrategy.verifyDeposit(pendingRoot, processedSlot, firstPending, validatorData);
        assertEq(compoundingStakingStrategy.depositListLength(), 1);

        validatorData.withdrawableEpochProof = withdrawableProof;
        compoundingStakingStrategy.verifyDeposit(pendingRoot, processedSlot, firstPending, validatorData);
        assertEq(compoundingStakingStrategy.depositListLength(), 0);
    }

    function test_verifyBalances_usesGloasForPendingDepositAndBalanceProofs() public {
        vm.warp(BEACON_GENESIS_TIMESTAMP + 12 * (ACTIVATION_SLOT + 32));
        // The first validator is already verified and the second has a pending deposit.
        bytes32 pendingRoot = _stakeNewValidator(1);

        BalanceProofs memory balanceProofs = _emptyBalanceProofs(1);
        balanceProofs.validatorBalanceLeaves[0] = Endian.toLittleEndianUint64(VALIDATOR_BALANCE_GWEI);
        (balanceProofs.balancesContainerRoot, balanceProofs.validatorBalanceProofs[0]) =
            _singleElementGloasList(balanceProofs.validatorBalanceLeaves[0]);

        PendingDepositProofs memory depositProofs = _emptyPendingDepositProofs(1);
        (depositProofs.pendingDepositContainerRoot, depositProofs.pendingDepositProofs[0]) =
            _singleElementGloasList(pendingRoot);

        bytes32 blockRoot;
        (blockRoot, balanceProofs.balancesContainerProof, depositProofs.pendingDepositContainerProof) = _pairedProofs(
            BALANCES_CONTAINER_GINDEX,
            balanceProofs.balancesContainerRoot,
            PENDING_DEPOSITS_CONTAINER_GINDEX,
            depositProofs.pendingDepositContainerRoot
        );
        mockBeaconRootsContract.setBeaconRoot(block.timestamp, blockRoot);
        _snapBalances();

        bytes memory validDepositProof = depositProofs.pendingDepositProofs[0];
        depositProofs.pendingDepositProofs[0] = new bytes(28 * 32);
        vm.expectRevert("Invalid deposit proof");
        compoundingStakingStrategy.verifyBalances(balanceProofs, depositProofs);

        depositProofs.pendingDepositProofs[0] = validDepositProof;
        compoundingStakingStrategy.verifyBalances(balanceProofs, depositProofs);
        assertEq(
            compoundingStakingStrategy.lastVerifiedEthBalance(), uint256(VALIDATOR_BALANCE_GWEI) * 1 gwei + 1 ether
        );
    }

    function _stakeAndVerifyGloasValidator() internal returns (bytes32 pendingRoot) {
        uint64 timestamp = BEACON_GENESIS_TIMESTAMP + 12 * (ACTIVATION_SLOT + 32);
        vm.warp(timestamp);
        pendingRoot = _stakeNewValidator(1);
        bytes32 pubKeyHash = testValidators[1].publicKeyHash;
        bytes32 withdrawalCredentials = _withdrawalCredentialsBytes32();

        bytes memory proof = new bytes(_depth(VALIDATOR_1_PUBKEY_GINDEX) * 32);
        _setWitness(proof, 0, withdrawalCredentials);
        bytes32 blockRoot = _rootFromProof(VALIDATOR_1_PUBKEY_GINDEX, pubKeyHash, proof);
        mockBeaconRootsContract.setBeaconRoot(timestamp, blockRoot);

        // The verifier must reject a proof using the legacy depth, despite
        // the correct public key and withdrawal credentials.
        vm.expectRevert("Invalid validator proof");
        compoundingStakingStrategy.verifyValidator(timestamp, 1, pubKeyHash, withdrawalCredentials, new bytes(53 * 32));
        compoundingStakingStrategy.verifyValidator(timestamp, 1, pubKeyHash, withdrawalCredentials, proof);
    }

    /// @dev Builds the 2-level progressive-list proof for one element at index zero.
    function _singleElementGloasList(bytes32 leaf) internal pure returns (bytes32 root, bytes memory proof) {
        bytes32 length = Endian.toLittleEndianUint64(1);
        proof = abi.encodePacked(bytes32(0), length);
        root = _rootFromProof(4, leaf, proof);
    }

    /// @dev Constructs two branches of a sparse synthetic tree. Zero-fill the
    /// siblings except where the two paths join, so both authenticate one root.
    function _pairedProofs(uint256 firstIndex, bytes32 firstLeaf, uint256 secondIndex, bytes32 secondLeaf)
        internal
        pure
        returns (bytes32 root, bytes memory firstProof, bytes memory secondProof)
    {
        firstProof = new bytes(_depth(firstIndex) * 32);
        secondProof = new bytes(_depth(secondIndex) * 32);
        Branch memory first = Branch(firstIndex, 0, firstLeaf);
        Branch memory second = Branch(secondIndex, 0, secondLeaf);

        while (first.index / 2 != second.index / 2) {
            if (first.index > second.index) {
                _ascend(first);
            } else {
                _ascend(second);
            }
        }

        assert(first.index ^ 1 == second.index);
        _setWitness(firstProof, first.depth, second.node);
        _setWitness(secondProof, second.depth, first.node);
        root = _rootFromProof(firstIndex, firstLeaf, firstProof);
        assert(root == _rootFromProof(secondIndex, secondLeaf, secondProof));
    }

    function _ascend(Branch memory branch) internal pure {
        branch.node = _hashWithSibling(branch.index, branch.node, bytes32(0));
        branch.index >>= 1;
        ++branch.depth;
    }

    function _rootFromProof(uint256 index, bytes32 leaf, bytes memory proof) internal pure returns (bytes32) {
        for (uint256 i = 0; i < proof.length / 32; ++i) {
            leaf = _hashWithSibling(index, leaf, _witness(proof, i));
            index >>= 1;
        }
        return leaf;
    }

    function _hashWithSibling(uint256 index, bytes32 node, bytes32 sibling) internal pure returns (bytes32) {
        return index & 1 == 0 ? sha256(abi.encodePacked(node, sibling)) : sha256(abi.encodePacked(sibling, node));
    }

    function _depth(uint256 index) internal pure returns (uint256 depth) {
        while (index > 1) {
            index >>= 1;
            ++depth;
        }
    }

    function _snapshotProofs(uint64 slot, bool isGloas)
        internal
        pure
        returns (bytes32 blockRoot, BalanceProofs memory balanceProofs)
    {
        balanceProofs = _emptyBalanceProofs(1);
        {
            bytes32 leaf = Endian.toLittleEndianUint64(VALIDATOR_BALANCE_GWEI);
            // A single nonzero balance followed by zero padding and the list length mix-in.
            uint256 depth = isGloas ? 2 : 39;
            bytes memory proof = new bytes(depth * 32);
            bytes32 zeroHash;
            bytes32 balancesRoot = leaf;
            for (uint256 i = 0; i < depth - 1; ++i) {
                _setWitness(proof, i, zeroHash);
                balancesRoot = sha256(abi.encodePacked(balancesRoot, zeroHash));
                zeroHash = sha256(abi.encodePacked(zeroHash, zeroHash));
            }
            bytes32 length = Endian.toLittleEndianUint64(1);
            _setWitness(proof, depth - 1, length);
            balancesRoot = sha256(abi.encodePacked(balancesRoot, length));
            balanceProofs.balancesContainerRoot = balancesRoot;
            balanceProofs.validatorBalanceLeaves[0] = leaf;
            balanceProofs.validatorBalanceProofs[0] = proof;
        }

        // Bind both the balances container and the slot to the same block root.
        uint256 stateGindex = isGloas ? 359 : 76;
        bytes memory stateProof = new bytes(isGloas ? 256 : 192);
        bytes32 stateRoot = balanceProofs.balancesContainerRoot;
        for (uint256 i = 0; i < stateProof.length / 32; ++i) {
            stateRoot = stateGindex & 1 == 0
                ? sha256(abi.encodePacked(stateRoot, bytes32(0)))
                : sha256(abi.encodePacked(bytes32(0), stateRoot));
            stateGindex >>= 1;
        }
        bytes32 slotPair = sha256(abi.encodePacked(Endian.toLittleEndianUint64(slot), bytes32(0)));
        bytes32 statePair = sha256(abi.encodePacked(bytes32(0), stateRoot));
        blockRoot = sha256(abi.encodePacked(sha256(abi.encodePacked(slotPair, statePair)), bytes32(0)));
        balanceProofs.balancesContainerProof = bytes.concat(stateProof, bytes32(0), slotPair, bytes32(0));
    }

    function _witness(bytes memory proof, uint256 index) internal pure returns (bytes32 witness) {
        assembly {
            witness := mload(add(add(proof, 32), mul(index, 32)))
        }
    }

    function _setWitness(bytes memory proof, uint256 index, bytes32 witness) internal pure {
        assembly {
            mstore(add(add(proof, 32), mul(index, 32)), witness)
        }
    }
}
