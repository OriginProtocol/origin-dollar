// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {Unit_AutoWithdrawalModule_Shared_Test} from "tests/unit/automation/AutoWithdrawalModule/shared/Shared.t.sol";

contract Unit_Concrete_AutoWithdrawalModule_ViewFunctions_Test is Unit_AutoWithdrawalModule_Shared_Test {
    //////////////////////////////////////////////////////
    /// --- LIQUIDITY SHORTFALL
    //////////////////////////////////////////////////////

    function test_liquidityShortfall_subtractsExistingVaultCash() public {
        mockVault.setQueueMetadata(200e18, 50e18);
        assetToken.mint(address(mockVault), 80e18);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 120e18);
        assertEq(mockVault.withdrawalQueueMetadata().claimable, 50e18);
    }

    function test_liquidityShortfall_returnsZeroWhenFullyFunded() public {
        mockVault.setQueueMetadata(100e18, 100e18);
        assetToken.mint(address(mockVault), 100e18);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 0);
    }
}
