// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {BaseFork} from "tests/fork/BaseFork.t.sol";

// --- Test utilities
import {Mainnet} from "tests/utils/Addresses.sol";

// --- Project imports
import {MockBeaconRoots} from "contracts/mocks/beacon/MockBeaconRoots.sol";

abstract contract Fork_BeaconRoots_Shared_Test is BaseFork {
    MockBeaconRoots internal beaconRoots;

    function setUp() public virtual override {
        super.setUp();

        _createAndSelectForkMainnet();

        // This suite mirrors the legacy test's live-mainnet behavior.
        // If the repo env pins mainnet globally, roll the selected fork forward here.
        if (vm.envExists("FORK_BLOCK_NUMBER_MAINNET")) {
            vm.rollFork(forkIdMainnet, _latestMainnetBlockNumber());
        }

        // Use the deployed wrapper contract on mainnet, matching the legacy test.
        beaconRoots = MockBeaconRoots(Mainnet.mockBeaconRoots);

        vm.label(address(beaconRoots), "BeaconRoots");
    }

    /// @dev Fork the block to read its timestamp, then switch back to the suite's fork.
    function _blockTimestamp(uint256 blockNumber) internal returns (uint64) {
        uint256 activeFork = vm.activeFork();
        vm.createSelectFork("mainnet", blockNumber);
        uint64 timestamp = uint64(vm.getBlockTimestamp());
        vm.selectFork(activeFork);
        return timestamp;
    }

    function _latestMainnetBlockNumber() internal returns (uint256) {
        // `eth_blockNumber` returns a hex quantity, which `vm.rpc` hands back as raw bytes.
        return vm.parseUint(vm.toString(vm.rpc("mainnet", "eth_blockNumber", "[]")));
    }
}
