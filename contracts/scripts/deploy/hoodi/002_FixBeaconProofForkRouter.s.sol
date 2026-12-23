// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {AbstractDeployScript} from "scripts/deploy/helpers/AbstractDeployScript.s.sol";
import {Logger} from "scripts/deploy/helpers/Logger.sol";
import {BeaconProofsGloas} from "contracts/beacon/BeaconProofsGloas.sol";
import {BeaconProofsForkRouter} from "contracts/beacon/BeaconProofsForkRouter.sol";
import {IBeaconProofs} from "contracts/interfaces/IBeaconProofs.sol";
import {
    InitializeGovernedUpgradeabilityProxy as Proxy
} from "contracts/proxies/InitializeGovernedUpgradeabilityProxy.sol";
import {CompoundingStakingStrategy} from "contracts/strategies/NativeStaking/CompoundingStakingStrategy.sol";
import {InitializableAbstractStrategy} from "contracts/utils/InitializableAbstractStrategy.sol";

/// @notice Upgrade the existing fresh Hoodi strategy to authenticate the proof format.
contract $002_FixBeaconProofForkRouter is AbstractDeployScript("002_FixBeaconProofForkRouter") {
    address internal constant WETH = 0x2387fD72C1DA19f6486B843F5da562679FbB4057;
    address internal constant DEPOSIT = 0x00000000219ab540356cBB839Cbe05303d7705Fa;
    uint64 internal constant GENESIS = 1_742_213_400;

    function skip() external view override returns (bool) {
        CompoundingStakingStrategy strategy =
            CompoundingStakingStrategy(payable(resolver.resolve("COMPOUNDING_STAKING_STRATEGY_PROXY")));
        // A fresh deployment using the repaired router does not need this upgrade.
        BeaconProofsForkRouter router = BeaconProofsForkRouter(strategy.BEACON_PROOFS());
        // The old router and strategy may already have been upgraded for ORGN5-01.
        try strategy.canonicalPendingDepositRoots(bytes32(0)) returns (bytes32) {}
        catch {
            return false;
        }
        try router.verifierForTimestamp(0) returns (IBeaconProofs legacy) {
            return address(legacy) == resolver.resolve("BEACON_PROOFS_LEGACY")
                && router.GLOAS_BEACON_PROOFS() == resolver.resolve("BEACON_PROOFS_GLOAS")
                && router.GLAMSTERDAM_ACTIVATION_TIMESTAMP() == vm.envUint("HOODI_GLAMSTERDAM_TIMESTAMP");
        } catch {
            return false;
        }
    }

    function _execute() internal override {
        require(block.chainid == 560048, "Hoodi only");
        address proxy = resolver.resolve("COMPOUNDING_STAKING_STRATEGY_PROXY");
        address vault = resolver.resolve("OETH_VAULT_PROXY");
        CompoundingStakingStrategy strategy = CompoundingStakingStrategy(payable(proxy));

        // Hoodi governance is held directly by the relayer after the handoff.
        require(strategy.governor() == vm.envAddress("HOODI_RELAYER_ADDRESS"), "Claim Hoodi governance first");
        require(strategy.depositListLength() == 0 && !strategy.firstDeposit(), "Pending deposits");
        require(strategy.BEACON_PROOFS() == resolver.resolve("BEACON_PROOFS_ROUTER"), "Unexpected router");
        require(
            strategy.vaultAddress() == vault && strategy.platformAddress() == address(0), "Unexpected strategy config"
        );

        BeaconProofsGloas gloas = new BeaconProofsGloas();
        BeaconProofsForkRouter router = new BeaconProofsForkRouter(
            resolver.resolve("BEACON_PROOFS_LEGACY"), address(gloas), vm.envUint("HOODI_GLAMSTERDAM_TIMESTAMP"), GENESIS
        );
        CompoundingStakingStrategy implementation = new CompoundingStakingStrategy(
            InitializableAbstractStrategy.BaseStrategyConfig({platformAddress: address(0), vaultAddress: vault}),
            WETH,
            DEPOSIT,
            address(router),
            GENESIS
        );
        // The bootstrap deployer and the KMS-backed governor are separate.
        // Publish the upgrade calldata for the manual Hoodi relayer action.
        Logger.logCalldata(
            log,
            proxy,
            abi.encodeCall(
                Proxy.upgradeToAndCall,
                (address(implementation), abi.encodeCall(CompoundingStakingStrategy.assertNoPendingDeposits, ()))
            )
        );

        _recordDeployment("BEACON_PROOFS_GLOAS", address(gloas), type(BeaconProofsGloas).name);
        _recordDeployment("BEACON_PROOFS_ROUTER", address(router), type(BeaconProofsForkRouter).name);
        _recordDeployment(
            "COMPOUNDING_STAKING_STRATEGY_IMPL", address(implementation), type(CompoundingStakingStrategy).name
        );
    }

    function _fork() internal override {
        address proxy = resolver.resolve("COMPOUNDING_STAKING_STRATEGY_PROXY");
        BeaconProofsForkRouter router = BeaconProofsForkRouter(resolver.resolve("BEACON_PROOFS_ROUTER"));
        address implementation = resolver.resolve("COMPOUNDING_STAKING_STRATEGY_IMPL");
        Proxy strategyProxy = Proxy(payable(proxy));
        address relayer = vm.envAddress("HOODI_RELAYER_ADDRESS");
        require(strategyProxy.governor() == relayer, "Claim Hoodi governance first");
        if (strategyProxy.implementation() != implementation) {
            vm.prank(relayer);
            strategyProxy.upgradeToAndCall(
                implementation, abi.encodeCall(CompoundingStakingStrategy.assertNoPendingDeposits, ())
            );
        }
        require(strategyProxy.implementation() == implementation, "Wrong implementation");
        require(CompoundingStakingStrategy(payable(proxy)).BEACON_PROOFS() == address(router), "Wrong router");
        require(
            router.GLAMSTERDAM_ACTIVATION_TIMESTAMP() == vm.envUint("HOODI_GLAMSTERDAM_TIMESTAMP"),
            "Wrong fork timestamp"
        );
        require(router.LEGACY_BEACON_PROOFS() == resolver.resolve("BEACON_PROOFS_LEGACY"), "Wrong legacy verifier");
        require(router.GLOAS_BEACON_PROOFS() == resolver.resolve("BEACON_PROOFS_GLOAS"), "Wrong Gloas verifier");
    }
}
