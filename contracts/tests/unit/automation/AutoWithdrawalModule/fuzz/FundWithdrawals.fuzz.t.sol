// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {Unit_AutoWithdrawalModule_Shared_Test} from "tests/unit/automation/AutoWithdrawalModule/shared/Shared.t.sol";

contract Unit_Fuzz_AutoWithdrawalModule_FundWithdrawals_Test is Unit_AutoWithdrawalModule_Shared_Test {
    /// @notice Property: toWithdraw == min(shortfall, strategyBalance)
    ///         When both shortfall and strategyBalance are > 0, the vault
    ///         should record lastWithdrawAmount == min(shortfall, strategyBalance).
    function testFuzz_fundWithdrawals_withdrawsMinOfShortfallAndStrategyBalance(
        uint128 queued,
        uint128 claimable,
        uint256 strategyBalance
    ) public {
        // Ensure queued >= claimable to avoid underflow
        queued = uint128(bound(queued, 0, type(uint128).max));
        claimable = uint128(bound(claimable, 0, queued));
        strategyBalance = bound(strategyBalance, 0, type(uint128).max);

        uint256 shortfall = uint256(queued) - uint256(claimable);

        // Set mock state
        mockVault.setQueueMetadata(queued, claimable);
        assetToken.mint(address(mockVault), claimable);
        mockStrategy.setNextBalance(strategyBalance);

        // Call fundWithdrawals as operator
        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(true);

        uint256 expectedWithdraw = shortfall < strategyBalance ? shortfall : strategyBalance;

        if (expectedWithdraw == 0) {
            // No withdrawal should have been attempted
            assertFalse(mockVault.withdrawFromStrategyCalled());
        } else {
            assertTrue(mockVault.withdrawFromStrategyCalled());
            assertEq(mockVault.lastWithdrawAmount(), expectedWithdraw);
        }
    }

    /// @notice Funded withdrawals remain reserved; all remaining cash meets the buffer
    ///         whenever the strategy can cover the deficit, for 6- and 18-decimal assets.
    function testFuzz_fundWithdrawals_reservesQueueAndReplenishesBuffer(
        uint256 supply,
        uint256 buffer,
        uint128 queued,
        uint128 claimed,
        uint256 idle,
        uint256 strategyBalance,
        bool usdc,
        bool includeBuffer
    ) public {
        _deployModule(usdc ? 6 : 18);
        uint256 unit = usdc ? 1e6 : 1e18;
        supply = bound(supply, 0, 1e12 * 1e18);
        buffer = bound(buffer, 0, 1e18);
        queued = uint128(bound(queued, 0, 1e12 * unit));
        claimed = uint128(bound(claimed, 0, queued));
        idle = bound(idle, 0, 1e12 * unit);
        strategyBalance = bound(strategyBalance, 0, 1e12 * unit);
        oToken.mint(josh, supply);
        mockVault.setBuffer(address(oToken), buffer);
        mockVault.setQueueMetadata(queued, claimed);
        mockVault.setClaimed(claimed);
        assetToken.mint(address(mockVault), idle);
        mockStrategy.setNextBalance(strategyBalance);

        uint256 target = (supply * buffer / 1e18) / (usdc ? 1e12 : 1);
        uint256 required = uint256(queued) - claimed + (includeBuffer ? target : 0);
        uint256 deficit = required > idle ? required - idle : 0;
        uint256 expected = deficit < strategyBalance ? deficit : strategyBalance;

        vm.prank(operator);
        autoWithdrawalModule.fundWithdrawals(includeBuffer);

        assertEq(mockVault.lastWithdrawAmount(), expected);
        assertEq(autoWithdrawalModule.targetBuffer(), target);
        uint256 combinedRequired = uint256(queued) - claimed + target;
        uint256 finalBalance = idle + expected;
        assertEq(
            autoWithdrawalModule.liquidityShortfall(),
            combinedRequired > finalBalance ? combinedRequired - finalBalance : 0
        );
        uint256 balance = assetToken.balanceOf(address(mockVault));
        uint256 reserved = mockVault.withdrawalQueueMetadata().claimable - claimed;
        assertLe(reserved, balance);
        if (strategyBalance >= deficit) {
            assertEq(mockVault.withdrawalQueueMetadata().queued - mockVault.withdrawalQueueMetadata().claimable, 0);
            if (includeBuffer) assertGe(balance - reserved, target);
        }
    }
}
