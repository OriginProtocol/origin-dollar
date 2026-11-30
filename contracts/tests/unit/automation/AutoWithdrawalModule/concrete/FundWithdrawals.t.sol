// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {Unit_AutoWithdrawalModule_Shared_Test} from "tests/unit/automation/AutoWithdrawalModule/shared/Shared.t.sol";

// --- Project imports
import {IAutoWithdrawalModule} from "contracts/interfaces/automation/IAutoWithdrawalModule.sol";

contract Unit_Concrete_AutoWithdrawalModule_FundWithdrawals_Test is Unit_AutoWithdrawalModule_Shared_Test {
    //////////////////////////////////////////////////////
    /// --- PASSING TESTS
    //////////////////////////////////////////////////////

    function test_fundWithdrawals_noopWhenShortfallIsZero() public {
        // queued == claimable => shortfall = 0
        mockVault.setQueueMetadata(100e18, 100e18);
        assetToken.mint(address(mockVault), 100e18);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        // No withdrawal should have been attempted
        assertFalse(mockVault.withdrawFromStrategyCalled());
    }

    function test_fundWithdrawals_emitsInsufficientStrategyLiquidityWhenStrategyEmpty() public {
        // shortfall = 100e18, strategy balance = 0
        mockVault.setQueueMetadata(100e18, 0);
        mockStrategy.setNextBalance(0);

        vm.expectEmit(true, false, false, true, address(autoWithdrawalModule));
        emit IAutoWithdrawalModule.InsufficientStrategyLiquidity(address(mockStrategy), 100e18, 0);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        // No withdrawal should have been attempted
        assertFalse(mockVault.withdrawFromStrategyCalled());
    }

    function test_fundWithdrawals_exactShortfallWithdrawal() public {
        uint256 shortfall = 100e18;
        // queued=100, claimable=0 => shortfall=100
        mockVault.setQueueMetadata(uint128(shortfall), 0);
        // Strategy has enough to cover full shortfall
        mockStrategy.setNextBalance(shortfall);

        vm.expectEmit(true, false, false, true, address(autoWithdrawalModule));
        emit IAutoWithdrawalModule.LiquidityWithdrawn(address(mockStrategy), shortfall, 0);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        assertTrue(mockVault.withdrawFromStrategyCalled());
        assertEq(mockVault.lastWithdrawStrategy(), address(mockStrategy));
        assertEq(mockVault.lastWithdrawAmount(), shortfall);
    }

    function test_fundWithdrawals_partialWithdrawal() public {
        uint256 shortfall = 100e18;
        uint256 strategyBalance = 60e18;
        // queued=100, claimable=0 => shortfall=100
        mockVault.setQueueMetadata(uint128(shortfall), 0);
        // Strategy has less than shortfall
        mockStrategy.setNextBalance(strategyBalance);

        vm.expectEmit(true, false, false, true, address(autoWithdrawalModule));
        emit IAutoWithdrawalModule.LiquidityWithdrawn(
            address(mockStrategy), strategyBalance, shortfall - strategyBalance
        );

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        assertTrue(mockVault.withdrawFromStrategyCalled());
        assertEq(mockVault.lastWithdrawAmount(), strategyBalance);
    }

    function test_fundWithdrawals_emitsWithdrawalFailedWhenSafeExecFails() public {
        uint256 shortfall = 100e18;
        mockVault.setQueueMetadata(uint128(shortfall), 0);
        mockStrategy.setNextBalance(shortfall);

        // Make safe exec fail
        mockSafe.setShouldFail(true);

        vm.expectEmit(true, false, false, true, address(autoWithdrawalModule));
        emit IAutoWithdrawalModule.WithdrawalFailed(address(mockStrategy), shortfall);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        // withdrawFromStrategy was never actually called on the vault since safe failed
        assertFalse(mockVault.withdrawFromStrategyCalled());
    }

    function test_fundWithdrawals_replenishesUsdcBufferWithoutQueuedWithdrawals() public {
        _deployModule(6);
        oToken.mint(josh, 5_655_120e18);
        mockVault.setBuffer(address(oToken), 1e16);
        mockStrategy.setNextBalance(100_000e6);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        assertEq(mockVault.lastWithdrawAmount(), 56_551_200_000);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 0);
        assertEq(assetToken.balanceOf(address(mockVault)), autoWithdrawalModule.targetBuffer());

        // Repeated runs must not withdraw more once the target is met.
        mockStrategy.setNextBalance(0);
        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);
        assertEq(assetToken.balanceOf(address(mockVault)), autoWithdrawalModule.targetBuffer());
    }

    function test_fundWithdrawals_fundsQueueAndBufferExcludingClaimedWithdrawals() public {
        _deployModule(6);
        oToken.mint(josh, 5_000_000e18);
        mockVault.setBuffer(address(oToken), 1e16);
        mockVault.setQueueMetadata(200_000e6, 80_000e6);
        mockVault.setClaimed(30_000e6);
        assetToken.mint(address(mockVault), 70_000e6);
        mockStrategy.setNextBalance(1_000_000e6);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        assertEq(mockVault.lastWithdrawAmount(), 150_000e6);
        assertEq(mockVault.withdrawalQueueMetadata().claimable, 200_000e6);
        assertEq(assetToken.balanceOf(address(mockVault)), 220_000e6);
        assertEq(mockVault.withdrawalQueueMetadata().queued - mockVault.withdrawalQueueMetadata().claimable, 0);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 0);
    }

    function test_fundWithdrawals_usesExistingIdleBeforePullingForBuffer() public {
        oToken.mint(josh, 10_000e18);
        mockVault.setBuffer(address(oToken), 1e16);
        mockVault.setQueueMetadata(200e18, 0);
        assetToken.mint(address(mockVault), 250e18);
        mockStrategy.setNextBalance(1000e18);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        assertEq(mockVault.lastWithdrawAmount(), 50e18);
        assertEq(mockVault.withdrawalQueueMetadata().queued - mockVault.withdrawalQueueMetadata().claimable, 0);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 0);
    }

    function test_fundWithdrawals_doesNotWithdrawWhenAboveBuffer() public {
        oToken.mint(josh, 10_000e18);
        mockVault.setBuffer(address(oToken), 1e16);
        assetToken.mint(address(mockVault), 101e18);

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        assertFalse(mockVault.withdrawFromStrategyCalled());
    }

    function test_fundWithdrawals_partialLiquidityFundsQueueBeforeBuffer() public {
        oToken.mint(josh, 10_000e18);
        mockVault.setBuffer(address(oToken), 1e16);
        mockVault.setQueueMetadata(200e18, 0);
        mockStrategy.setNextBalance(150e18);

        vm.expectEmit(true, false, false, true, address(autoWithdrawalModule));
        emit IAutoWithdrawalModule.LiquidityWithdrawn(address(mockStrategy), 150e18, 150e18);
        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        assertEq(mockVault.withdrawalQueueMetadata().claimable, 150e18);
        assertEq(mockVault.withdrawalQueueMetadata().queued - mockVault.withdrawalQueueMetadata().claimable, 50e18);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 150e18);
    }

    function test_fundWithdrawals_tracksBufferAndSupplyChanges() public {
        oToken.mint(josh, 10_000e18);
        mockVault.setBuffer(address(oToken), 1e16);
        mockStrategy.setNextBalance(1000e18);
        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);
        assertEq(mockVault.lastWithdrawAmount(), 100e18);

        oToken.mint(josh, 10_000e18);
        mockVault.setBuffer(address(oToken), 2e16);
        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);
        assertEq(mockVault.lastWithdrawAmount(), 300e18);
        assertEq(assetToken.balanceOf(address(mockVault)), 400e18);

        mockVault.setBuffer(address(oToken), 0);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 0);
    }

    function test_fundWithdrawals_queueOnlySucceedsWhenCombinedExceedsAvailableLiquidity() public {
        _deployModule(6);
        oToken.mint(josh, 56_000_000e18);
        mockVault.setBuffer(address(oToken), 1e16);
        mockVault.setQueueMetadata(50_000e6, 0);
        mockStrategy.setNextBalance(1_000_000e6);
        mockVault.setAvailableLiquidity(300_000e6);

        vm.expectEmit(true, false, false, true, address(autoWithdrawalModule));
        emit IAutoWithdrawalModule.WithdrawalFailed(address(mockStrategy), 610_000e6);
        vm.prank(operator);
        assertFalse(autoWithdrawalModule.fundWithdrawals(true));
        assertFalse(mockVault.withdrawFromStrategyCalled());
        assertEq(mockVault.withdrawalQueueMetadata().claimable, 0);

        vm.expectEmit(true, false, false, true, address(autoWithdrawalModule));
        emit IAutoWithdrawalModule.LiquidityWithdrawn(address(mockStrategy), 50_000e6, 560_000e6);
        vm.prank(operator);
        assertTrue(autoWithdrawalModule.fundWithdrawals(false));
        assertEq(mockVault.lastWithdrawAmount(), 50_000e6);
        assertEq(mockVault.withdrawalQueueMetadata().claimable, 50_000e6);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 560_000e6);
    }

    function test_fundWithdrawals_queueOnlyReturnsFalseWhenQueueExceedsAvailableLiquidity() public {
        mockVault.setQueueMetadata(100e18, 0);
        mockStrategy.setNextBalance(1000e18);
        mockVault.setAvailableLiquidity(50e18);
        vm.prank(operator);
        assertFalse(autoWithdrawalModule.fundWithdrawals(false));
        assertFalse(mockVault.withdrawFromStrategyCalled());
        assertEq(mockVault.withdrawalQueueMetadata().claimable, 0);
    }

    function test_fundWithdrawals_queueOnlyUsesExistingCashAndExcludesClaimedWithdrawals() public {
        oToken.mint(josh, 10_000e18);
        mockVault.setBuffer(address(oToken), 1e16);
        mockVault.setQueueMetadata(200e18, 80e18);
        mockVault.setClaimed(30e18);
        assetToken.mint(address(mockVault), 70e18);
        mockStrategy.setNextBalance(1000e18);
        vm.prank(operator);
        assertTrue(autoWithdrawalModule.fundWithdrawals(false));
        assertEq(mockVault.lastWithdrawAmount(), 100e18);
        assertEq(mockVault.withdrawalQueueMetadata().claimable, 200e18);
        assertEq(autoWithdrawalModule.liquidityShortfall(), 100e18);
    }

    //////////////////////////////////////////////////////
    /// --- REVERTING TESTS
    //////////////////////////////////////////////////////

    function test_fundWithdrawals_RevertWhen_notOperator() public {
        vm.expectRevert("Caller is not an operator");
        vm.prank(josh);
        autoWithdrawalModule.fundWithdrawals(true);
    }
}
