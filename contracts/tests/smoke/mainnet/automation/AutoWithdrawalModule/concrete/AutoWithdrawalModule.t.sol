// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {
    Smoke_AutoWithdrawalModule_Shared_Test
} from "tests/smoke/mainnet/automation/AutoWithdrawalModule/shared/Shared.t.sol";

// --- Test utilities
import {Mainnet} from "tests/utils/Addresses.sol";
import {IVault} from "contracts/interfaces/IVault.sol";
import {IOToken} from "contracts/interfaces/IOToken.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface ISafeModules {
    function isModuleEnabled(address module) external view returns (bool);
}

contract Smoke_Concrete_AutoWithdrawalModule_Test is Smoke_AutoWithdrawalModule_Shared_Test {
    function test_vault() public view {
        assertEq(address(autoWithdrawalModule.vault()), Mainnet.VaultProxy);
    }

    function test_asset() public view {
        // OUSD vault uses USDC as its base asset
        assertEq(autoWithdrawalModule.asset(), Mainnet.USDC);
    }

    function test_strategy() public view {
        assertNotEq(autoWithdrawalModule.strategy(), address(0));
    }

    function test_safeContract() public view {
        assertNotEq(address(autoWithdrawalModule.safeContract()), address(0));
    }

    function test_moduleEnabled() public view {
        address safe = address(autoWithdrawalModule.safeContract());
        // Pending Safe activation is simulated by DeployManager before these checks.
        assertTrue(ISafeModules(safe).isModuleEnabled(address(autoWithdrawalModule)), "Module must be enabled on Safe");
    }

    function test_operatorRole() public view {
        bytes32 operatorRole = autoWithdrawalModule.OPERATOR_ROLE();
        // validatorRegistrator should be operator or some operator should exist
        assertTrue(
            autoWithdrawalModule.hasRole(operatorRole, Mainnet.validatorRegistrator)
                || autoWithdrawalModule.getRoleMemberCount(operatorRole) > 0
        );
    }

    function test_targetBuffer_matchesVaultAllocation() public view {
        IVault vault = IVault(autoWithdrawalModule.vault());
        uint256 supply = IOToken(vault.oToken()).totalSupply();
        assertEq(autoWithdrawalModule.targetBuffer(), supply * vault.vaultBuffer() / 1e18 / 1e12);
    }

    function test_fundWithdrawals_replenishesBufferFromLiveStrategy() public {
        IVault vault = IVault(autoWithdrawalModule.vault());
        uint256 target = autoWithdrawalModule.targetBuffer();
        // Keep exactly the funds already reserved for the queue, making the idle buffer empty.
        uint256 reserved = vault.withdrawalQueueMetadata().claimable - vault.withdrawalQueueMetadata().claimed;
        deal(Mainnet.USDC, address(vault), reserved);
        assertGe(autoWithdrawalModule.liquidityShortfall(), target);

        bytes32 role = autoWithdrawalModule.OPERATOR_ROLE();
        vm.prank(autoWithdrawalModule.getRoleMember(role, 0));
        assertTrue(autoWithdrawalModule.fundWithdrawals(true));

        assertEq(autoWithdrawalModule.liquidityShortfall(), 0, "Queue and buffer must be funded");
        assertEq(vault.withdrawalQueueMetadata().claimable, vault.withdrawalQueueMetadata().queued);
        uint256 outstanding = vault.withdrawalQueueMetadata().queued - vault.withdrawalQueueMetadata().claimed;
        assertGe(IERC20(Mainnet.USDC).balanceOf(address(vault)) - outstanding, target);
    }

    function test_fundWithdrawals() public {
        bytes32 operatorRole = autoWithdrawalModule.OPERATOR_ROLE();
        address operator = autoWithdrawalModule.getRoleMember(operatorRole, 0);

        uint256 shortfallBefore = autoWithdrawalModule.liquidityShortfall();

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        uint256 shortfallAfter = autoWithdrawalModule.liquidityShortfall();
        assertLe(shortfallAfter, shortfallBefore, "Shortfall should not increase");
    }
}
