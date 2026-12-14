// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {BaseSmoke} from "tests/smoke/BaseSmoke.t.sol";

// --- Test utilities
import {Mainnet} from "tests/utils/Addresses.sol";

// --- External libraries
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// --- Project imports
import {IOToken} from "contracts/interfaces/IOToken.sol";
import {IVault} from "contracts/interfaces/IVault.sol";

abstract contract Smoke_OETH_Shared_Test is BaseSmoke {
    IOToken internal oeth;
    IVault internal oethVault;

    //////////////////////////////////////////////////////
    /// --- SETUP
    //////////////////////////////////////////////////////

    function setUp() public virtual override {
        super.setUp();
        _createAndSelectForkMainnet();
        _igniteDeployManager();
        _fetchContracts();
        _resolveActors();
        _labelContracts();
    }

    function _fetchContracts() internal virtual {
        // Sanity check to ensure resolver is properly initialized on the fork
        require(address(resolver).code.length > 0, "Resolver not initialized on fork");

        // Fetch the latest implementations
        oeth = IOToken(resolver.resolve("OETH_PROXY"));
        oethVault = IVault(resolver.resolve("OETH_VAULT_PROXY"));
        weth = IERC20(Mainnet.WETH);
    }

    function _resolveActors() internal virtual {
        governor = oethVault.governor();
        strategist = oethVault.strategistAddr();
    }

    function _labelContracts() internal virtual {
        vm.label(address(oeth), "OETH");
        vm.label(address(oethVault), "OETHVault");
        vm.label(address(weth), "WETH");
    }

    //////////////////////////////////////////////////////
    /// --- HELPERS
    //////////////////////////////////////////////////////

    /// @dev Deal WETH, approve vault, and mint OETH for a user
    function _mintOETH(address user, uint256 wethAmount) internal {
        deal(address(weth), user, wethAmount);
        vm.startPrank(user);
        weth.approve(address(oethVault), wethAmount);
        oethVault.mint(wethAmount);
        vm.stopPrank();
    }

    /// @dev Deal WETH to vault as yield, warp 1 second, then call vault.rebase()
    function _rebase(uint256 yieldWETH) internal {
        deal(address(weth), address(oethVault), weth.balanceOf(address(oethVault)) + yieldWETH);
        vm.warp(vm.getBlockTimestamp() + 1);
        vm.prank(governor);
        oethVault.rebase();
    }

    /// @dev Assert the supply invariant: rebasingSupply + nonRebasingSupply ≈ totalSupply
    function _assertSupplyInvariant() internal view {
        uint256 calculatedSupply =
            (oeth.rebasingCreditsHighres() * 1e18) / oeth.rebasingCreditsPerTokenHighres() + oeth.nonRebasingSupply();
        assertApproxEqRel(calculatedSupply, oeth.totalSupply(), 1e14); // 0.01% tolerance
    }

    /// @dev Cover the withdrawal queue shortfall (queued - claimable) with a real mint. The mint raises
    ///      the OETH supply and the vault's backing together, so claims still pass the vault's
    ///      backing check; dealing WETH straight to the vault would create value from nothing.
    ///      No-op when the queue is already funded.
    function _fundWithdrawalQueue() internal {
        uint256 queued = oethVault.withdrawalQueueMetadata().queued;
        uint256 claimable = oethVault.withdrawalQueueMetadata().claimable;
        if (queued == claimable) return;
        // The vault adds newly minted WETH to the withdrawal queue before anything else.
        _mintOETH(makeAddr("QueueFunder"), queued - claimable);
        assertEq(oethVault.withdrawalQueueMetadata().claimable, queued, "queue not funded");
    }
}
