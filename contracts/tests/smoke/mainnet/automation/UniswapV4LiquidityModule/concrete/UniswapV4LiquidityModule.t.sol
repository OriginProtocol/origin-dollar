// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {
    Smoke_UniswapV4LiquidityModule_Shared_Test
} from "tests/smoke/mainnet/automation/UniswapV4LiquidityModule/shared/Shared.t.sol";

// --- Test utilities
import {CrossChain, Mainnet} from "tests/utils/Addresses.sol";

// --- Project imports
import {IOToken} from "contracts/interfaces/IOToken.sol";
import {IUniswapV4LiquidityModule} from "contracts/interfaces/automation/IUniswapV4LiquidityModule.sol";

interface ISafeModules {
    function isModuleEnabled(address module) external view returns (bool);
}

contract Smoke_Concrete_UniswapV4LiquidityModule_Test is Smoke_UniswapV4LiquidityModule_Shared_Test {
    //////////////////////////////////////////////////////
    /// --- WIRING
    //////////////////////////////////////////////////////

    function test_operatorRole_isTalosRelayer() public view {
        assertTrue(module.hasRole(module.OPERATOR_ROLE(), CrossChain.talosRelayer));
    }

    function test_module_isEnabledOnTheLiquiditySafe() public view {
        assertEq(module.safeContract(), safe);
        assertTrue(ISafeModules(safe).isModuleEnabled(address(module)));
    }

    function test_module_capsOusdOnly() public view {
        assertEq(module.maxPerDay(Mainnet.OUSDProxy), 200_000e18);
        assertEq(module.maxPerDay(Mainnet.USDe), 0);
    }

    //////////////////////////////////////////////////////
    /// --- LIVE MOVE
    //////////////////////////////////////////////////////

    /// @dev Take a Safe position over: burn it and mint OUSD only on [4, 5]. The live [0, 5]
    ///      position of module 008 (457273) was taken over on chain on 2026-10-20, and the module
    ///      exposes no getter for the position Talos holds now, so the test first posts a five-tick
    ///      position through the module (no burn), then takes it over. The Safe has spent its
    ///      OUSD on USDe, so the OUSD is minted here; in production it comes from redeeming the USDe
    ///      and minting OUSD at the Vault. Like Talos, each move first resets the price down to the
    ///      new range when it sits above it.
    function test_rebalance_takesTheLivePositionOver() public {
        IOToken ousd = IOToken(Mainnet.OUSDProxy);
        vm.prank(ousd.vaultAddress());
        ousd.mint(safe, 40_000e18);

        IUniswapV4LiquidityModule.RebalanceParams memory p;
        p.key = key;
        p.tickLower = 5;
        p.tickUpper = 10;
        p.liquidity = Mainnet.ousdUsdeV4PositionLiquidity;
        p.amount0Max = 30_000e18;
        _resetDownTo(p);
        vm.prank(CrossChain.talosRelayer);
        uint256 oldTokenId = module.rebalance(p);
        assertEq(positionManager.ownerOf(oldTokenId), safe);

        p.tokenId = oldTokenId;
        p.tickLower = 4;
        p.tickUpper = 5;
        p.liquidity = 100_000_000e18;
        p.amount0Max = 100_000e18;
        _resetDownTo(p);

        vm.prank(CrossChain.talosRelayer);
        uint256 newTokenId = module.rebalance(p);

        assertEq(positionManager.ownerOf(newTokenId), safe);
        assertEq(positionManager.getPositionLiquidity(newTokenId), 100_000_000e18);
        vm.expectRevert(bytes("NOT_MINTED"));
        positionManager.ownerOf(oldTokenId);
    }
}
