// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {AbstractDeployScript} from "scripts/deploy/helpers/AbstractDeployScript.s.sol";
import {GovHelper} from "scripts/deploy/helpers/GovHelper.sol";
import {GovProposal, State} from "scripts/deploy/helpers/DeploymentTypes.sol";

import {BeaconProofsForkRouter} from "contracts/beacon/BeaconProofsForkRouter.sol";
import {BeaconProofsGloas} from "contracts/beacon/BeaconProofsGloas.sol";
import {
    InitializeGovernedUpgradeabilityProxy as Proxy
} from "contracts/proxies/InitializeGovernedUpgradeabilityProxy.sol";
import {CompoundingStakingStrategy} from "contracts/strategies/NativeStaking/CompoundingStakingStrategy.sol";
import {InitializableAbstractStrategy} from "contracts/utils/InitializableAbstractStrategy.sol";
import {Mainnet} from "tests/utils/Addresses.sol";

/// @notice Enable Glamsterdam beacon proofs on the active OETH compounding staking strategy.
contract $016_GlamsterdamStakingProofs is AbstractDeployScript("016_GlamsterdamStakingProofs") {
    using GovHelper for GovProposal;

    uint64 internal constant BEACON_GENESIS_TIMESTAMP = 1_606_824_023;

    // Provisional fork target for simulations only. Real deployments must use
    // the confirmed activation timestamp.
    uint256 internal constant PROVISIONAL_GLAMSTERDAM_TIMESTAMP = 1_800_974_423;

    function _activationTimestamp() internal view returns (uint256) {
        if (state == State.REAL_DEPLOYING) {
            return vm.envUint("MAINNET_GLAMSTERDAM_TIMESTAMP");
        }
        return vm.envOr("MAINNET_GLAMSTERDAM_TIMESTAMP", PROVISIONAL_GLAMSTERDAM_TIMESTAMP);
    }

    function _execute() internal override {
        require(block.chainid == 1, "Mainnet only");

        CompoundingStakingStrategy strategy =
            CompoundingStakingStrategy(payable(resolver.resolve("COMPOUNDING_STAKING_STRATEGY_PROXY")));
        address vault = resolver.resolve("OETH_VAULT_PROXY");
        address legacy = strategy.BEACON_PROOFS();
        require(legacy == Mainnet.BeaconProofs && legacy.code.length != 0, "Unexpected legacy verifier");
        require(strategy.governor() == Mainnet.Timelock, "Unexpected strategy governor");
        require(strategy.depositListLength() == 0 && !strategy.firstDeposit(), "Pending deposits");
        require(
            strategy.vaultAddress() == vault && strategy.platformAddress() == address(0), "Unexpected strategy config"
        );

        BeaconProofsGloas gloas = new BeaconProofsGloas();
        BeaconProofsForkRouter router =
            new BeaconProofsForkRouter(legacy, address(gloas), _activationTimestamp(), BEACON_GENESIS_TIMESTAMP);
        CompoundingStakingStrategy implementation = new CompoundingStakingStrategy(
            InitializableAbstractStrategy.BaseStrategyConfig({platformAddress: address(0), vaultAddress: vault}),
            Mainnet.WETH,
            Mainnet.beaconChainDepositContract,
            address(router),
            BEACON_GENESIS_TIMESTAMP
        );

        _recordDeployment("BEACON_PROOFS_GLOAS", address(gloas), type(BeaconProofsGloas).name);
        _recordDeployment("BEACON_PROOFS_ROUTER", address(router), type(BeaconProofsForkRouter).name);
        _recordDeployment(
            "COMPOUNDING_STAKING_STRATEGY_IMPL", address(implementation), type(CompoundingStakingStrategy).name
        );
    }

    function _buildGovernanceProposal() internal override {
        govProposal.setDescription(
            "Upgrade the OETH compounding staking strategy to verify Glamsterdam beacon proofs\n\n"
            "The upgrade requires an empty strategy deposit queue and staking resumes at Gloas activation. "
            "Balance proofs remain fork-aware and new validator and deposit proofs use the Gloas format."
        );
        govProposal.action(
            resolver.resolve("COMPOUNDING_STAKING_STRATEGY_PROXY"),
            "upgradeToAndCall(address,bytes)",
            abi.encode(
                resolver.resolve("COMPOUNDING_STAKING_STRATEGY_IMPL"),
                abi.encodeCall(CompoundingStakingStrategy.assertNoPendingDeposits, ())
            )
        );
    }

    function _fork() internal view override {
        address proxy = resolver.resolve("COMPOUNDING_STAKING_STRATEGY_PROXY");
        BeaconProofsForkRouter router = BeaconProofsForkRouter(resolver.resolve("BEACON_PROOFS_ROUTER"));
        CompoundingStakingStrategy strategy = CompoundingStakingStrategy(payable(proxy));

        require(
            Proxy(payable(proxy)).implementation() == resolver.resolve("COMPOUNDING_STAKING_STRATEGY_IMPL"),
            "Strategy implementation not updated"
        );
        require(strategy.BEACON_PROOFS() == address(router), "Unexpected strategy verifier");
        require(router.LEGACY_BEACON_PROOFS() == Mainnet.BeaconProofs, "Unexpected legacy verifier");
        require(router.GLOAS_BEACON_PROOFS() == resolver.resolve("BEACON_PROOFS_GLOAS"), "Unexpected Gloas verifier");
        require(router.GLAMSTERDAM_ACTIVATION_TIMESTAMP() == _activationTimestamp(), "Unexpected fork timestamp");
        require(strategy.vaultAddress() == resolver.resolve("OETH_VAULT_PROXY"), "Unexpected strategy vault");
        require(strategy.governor() == Mainnet.Timelock, "Unexpected strategy governor");
        require(strategy.depositListLength() == 0 && !strategy.firstDeposit(), "Pending deposits");
    }
}
