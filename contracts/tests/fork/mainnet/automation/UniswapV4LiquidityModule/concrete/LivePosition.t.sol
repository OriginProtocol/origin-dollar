// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {
    Fork_Mainnet_UniswapV4LiquidityModule_Shared_Test
} from "tests/fork/mainnet/automation/UniswapV4LiquidityModule/shared/Shared.t.sol";

// --- Project imports
import {IUniswapV4LiquidityModule} from "contracts/interfaces/automation/IUniswapV4LiquidityModule.sol";

contract Fork_Concrete_Mainnet_UniswapV4LiquidityModule_LivePosition_Test is
    Fork_Mainnet_UniswapV4LiquidityModule_Shared_Test
{
    /// @dev Takes over a five-tick Safe position: burn it to the Safe and mint ~20k OUSD on the
    ///      single tick [4, 5] (par - 4 bp). The position is the live [0, 5] one of module 008
    ///      until 2026-10-20, then the [5, 10] one seeded in setUp.
    function test_live_takeOverToOneTick() public {
        uint256 oldTokenId = tokenId;
        uint256 usdeBefore = usde.balanceOf(safe);

        uint256 newTokenId = _rebalance(4, ONE_TICK_LIQUIDITY);

        (int24 tickLower, int24 tickUpper) = _range(newTokenId);
        assertEq(tickLower, 4);
        assertEq(tickUpper, 5);
        assertEq(positionManager.ownerOf(newTokenId), safe);
        assertEq(positionManager.getPositionLiquidity(newTokenId), ONE_TICK_LIQUIDITY);
        // The old position is burned.
        vm.expectRevert(bytes("NOT_MINTED"));
        positionManager.ownerOf(oldTokenId);
        (, int24 tick) = _slot0();
        assertLe(tick, 4, "the pool sits at or below the range, so the position is OUSD only");
        // Whatever USDe the old position had bought lands in the Safe.
        assertGe(usde.balanceOf(safe), usdeBefore);
        assertEq(ousd.balanceOf(address(module)), 0);
        assertEq(usde.balanceOf(address(module)), 0);
    }

    /// @dev A seller fills the tick at par - 4 bp or better; the next rebalance pulls the USDe to
    ///      the Safe and re-arms the same tick. Sellers first buy out whatever sits below the tick
    ///      (third-party LPs, and Talos's live position, whose id the test cannot read), so the
    ///      measured sale only meets tick 4. Wide third-party ranges still cover the tick and take
    ///      their share of the sale, hence the 1% tolerance; the test skips when other liquidity
    ///      on the tick could take more than that.
    function test_live_fillThenPull() public {
        _rebalance(4, ONE_TICK_LIQUIDITY);
        _liftPriceTo(4);
        if (_liquidityAbove(4) - ONE_TICK_LIQUIDITY > ONE_TICK_LIQUIDITY / 100) {
            vm.skip(true, "Another position holds over 1% of tick 4; the module cannot take it over without its id");
        }
        uint256 ousdOut = _sellUsde(5_000e18);
        assertGt(ousdOut, 0);
        assertLe(ousdOut, (5_000e18 * 9996) / 10_000 + 1e18, "bought at par - 4 bp or better");

        uint256 usdeBefore = usde.balanceOf(safe);
        uint256 newTokenId = _rebalance(4, ONE_TICK_LIQUIDITY);

        assertApproxEqRel(usde.balanceOf(safe), usdeBefore + 5_000e18, 0.01e18);
        (int24 tickLower,) = _range(newTokenId);
        assertEq(tickLower, 4);
    }

    /// @dev During a depeg Talos moves the tick down the market: [30, 31] needs no reset, the
    ///      price is already below it.
    function test_live_followMarketDown() public {
        _rebalance(4, ONE_TICK_LIQUIDITY);
        uint256 newTokenId = _rebalance(30, ONE_TICK_LIQUIDITY);

        (int24 tickLower, int24 tickUpper) = _range(newTokenId);
        assertEq(tickLower, 30);
        assertEq(tickUpper, 31);
    }

    function test_live_RevertWhen_aboveMaxPerDay() public {
        vm.prank(safe);
        module.setMaxPerDay(address(ousd), 1_000e18);

        IUniswapV4LiquidityModule.RebalanceParams memory p;
        p.key = key;
        p.tickLower = 4;
        p.tickUpper = 5;
        p.liquidity = ONE_TICK_LIQUIDITY;
        p.amount0Max = uint128(AMOUNT0_MAX);
        // As Talos does: reset the price down to the range bottom when it sits above it, so the
        // mint is OUSD only and the revert comes from the cap.
        uint160 limit = _sqrtPriceAtTick(4);
        (uint160 price,) = _slot0();
        p.resetZeroForOne = true;
        p.resetAmountIn = price > limit ? RESET_AMOUNT : 0;
        p.sqrtPriceLimitX96 = limit;
        vm.prank(operator);
        vm.expectRevert("Above max per day");
        module.rebalance(p);
    }
}
