// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {AbstractDeployScript} from "scripts/deploy/helpers/AbstractDeployScript.s.sol";
import {AutoWithdrawalModule} from "contracts/automation/AutoWithdrawalModule.sol";
import {IAutoWithdrawalModule} from "contracts/interfaces/automation/IAutoWithdrawalModule.sol";
import {IVault} from "contracts/interfaces/IVault.sol";
import {CrossChain} from "tests/utils/Addresses.sol";

/// @notice Replace the non-upgradeable withdrawal module with queue + buffer funding.
/// @dev Deploys only AutoWithdrawalModule; no Vault or token upgrade and no governance proposal.
///      REQUIRED ROLLOUT (manual steps; only the Safe transactions are simulated in _fork):
///      1. Pause otokenOusdAutoWithdrawal in Talos and let any in-flight run finish BEFORE
///         releasing the updated action. The old module does not implement the new views/API.
///      2. Deploy through make deploy-mainnet; it refreshes AutoWithdrawalModule.json locally.
///      3. The Safe enables the replacement, disables OLD_MODULE (using its predecessor), and
///         calls OUSD Vault.setVaultBuffer(1e16) for the 1% idle target.
///      4. Verify replacement enabled / old disabled, Safe, strategy, operator role and buffer;
///         then release the updated Talos runner with the new descriptor and curated module ABI.
///         Replace any explicit --module override. No action address-registry change is needed.
///      5. Verify the runner resolves the replacement and its funding simulation succeeds, then
///         resume the schedule and trigger a manual run. If verification fails, keep it paused.
///      The action's isModuleEnabled preflight diagnoses missing Safe activation; it does not
///      provide legacy-module fallback or remove the need for this coordinated rollout.
contract $016_AutoWithdrawalBuffer is AbstractDeployScript("016_AutoWithdrawalBuffer") {
    // Retiring deployment. Keep this address fixed after the resolver/descriptor points at its replacement.
    address internal constant OLD_MODULE = 0x90d588fc0eC3DB9c4b417dB4537fE08e063D2ae5;
    uint256 internal constant VAULT_BUFFER = 1e16;

    function _execute() internal override {
        IAutoWithdrawalModule oldModule = IAutoWithdrawalModule(OLD_MODULE);
        address vault = resolver.resolve("OUSD_VAULT_PROXY");
        address safe = address(oldModule.safeContract());
        require(oldModule.vault() == vault, "Wrong vault");
        require(safe == IVault(vault).strategistAddr(), "Safe is not strategist");

        AutoWithdrawalModule module =
            new AutoWithdrawalModule(safe, CrossChain.talosRelayer, vault, oldModule.strategy());
        _recordDeployment("AUTO_WITHDRAWAL_MODULE", address(module), type(AutoWithdrawalModule).name);
    }

    function _fork() internal override {
        IAutoWithdrawalModule module = IAutoWithdrawalModule(resolver.resolve("AUTO_WITHDRAWAL_MODULE"));
        IWithdrawalSafeModuleManager safe = IWithdrawalSafeModuleManager(address(module.safeContract()));
        IVault vault = IVault(module.vault());
        require(module.vault() == resolver.resolve("OUSD_VAULT_PROXY"), "Wrong vault");
        require(address(safe) == vault.strategistAddr(), "Safe is not strategist");
        require(module.hasRole(module.OPERATOR_ROLE(), CrossChain.talosRelayer), "Missing operator");

        if (!safe.isModuleEnabled(address(module))) {
            vm.prank(address(safe));
            safe.enableModule(address(module));
        }
        if (safe.isModuleEnabled(OLD_MODULE)) {
            // Safe modules form a linked list rooted at the 0x1 sentinel.
            address previous = address(0x1);
            address next = previous;
            while (true) {
                (address[] memory modules, address cursor) = safe.getModulesPaginated(next, 50);
                bool found;
                for (uint256 i; i < modules.length; ++i) {
                    if (modules[i] == OLD_MODULE) {
                        found = true;
                        break;
                    }
                    previous = modules[i];
                }
                if (found) {
                    vm.prank(address(safe));
                    safe.disableModule(previous, OLD_MODULE);
                    break;
                }
                require(cursor != address(0x1), "Old module missing from list");
                next = cursor;
            }
        }
        vm.prank(address(safe));
        vault.setVaultBuffer(VAULT_BUFFER);
        require(safe.isModuleEnabled(address(module)), "Replacement not enabled");
        require(!safe.isModuleEnabled(OLD_MODULE), "Old module still enabled");
        require(vault.vaultBuffer() == VAULT_BUFFER, "Wrong buffer");
    }
}

interface IWithdrawalSafeModuleManager {
    function enableModule(address module) external;
    function disableModule(address prevModule, address module) external;
    function isModuleEnabled(address module) external view returns (bool);
    function getModulesPaginated(address start, uint256 pageSize)
        external
        view
        returns (address[] memory modules, address next);
}
