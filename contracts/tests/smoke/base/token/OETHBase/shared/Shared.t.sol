// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {BaseSmoke} from "tests/smoke/BaseSmoke.t.sol";

// --- Test utilities
import {Base as BaseAddresses} from "tests/utils/Addresses.sol";

// --- External libraries
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// --- Project imports
import {IOToken} from "contracts/interfaces/IOToken.sol";
import {IVault} from "contracts/interfaces/IVault.sol";

abstract contract Smoke_OETHBase_Shared_Test is BaseSmoke {
    IOToken internal oethBase;
    IVault internal oethBaseVault;

    //////////////////////////////////////////////////////
    /// --- SETUP
    //////////////////////////////////////////////////////

    function setUp() public virtual override {
        super.setUp();
        _createAndSelectForkBase();
        _igniteDeployManager();
        _fetchContracts();
        _resolveActors();
        _labelContracts();
    }

    function _fetchContracts() internal virtual {
        // Sanity check to ensure resolver is properly initialized on the fork
        require(address(resolver).code.length > 0, "Resolver not initialized on fork");

        // Fetch the latest implementations
        oethBase = IOToken(resolver.resolve("OETHBASE_PROXY"));
        oethBaseVault = IVault(resolver.resolve("OETHBASE_VAULT_PROXY"));
        weth = IERC20(BaseAddresses.WETH);
    }

    function _resolveActors() internal virtual {
        governor = oethBaseVault.governor();
        strategist = oethBaseVault.strategistAddr();
    }

    function _labelContracts() internal virtual {
        vm.label(address(oethBase), "OETHBase");
        vm.label(address(oethBaseVault), "OETHBaseVault");
        vm.label(address(weth), "WETH");
    }

    //////////////////////////////////////////////////////
    /// --- HELPERS
    //////////////////////////////////////////////////////

    /// @dev Deal WETH, approve vault, and mint OETHBase for a user
    function _mintOETHBase(address user, uint256 wethAmount) internal {
        deal(address(weth), user, wethAmount);
        vm.startPrank(user);
        weth.approve(address(oethBaseVault), wethAmount);
        oethBaseVault.mint(wethAmount);
        vm.stopPrank();
    }

    /// @dev Deal WETH to vault as yield, warp 1 second, then call vault.rebase()
    function _rebase(uint256 yieldWETH) internal {
        deal(address(weth), address(oethBaseVault), weth.balanceOf(address(oethBaseVault)) + yieldWETH);
        vm.warp(vm.getBlockTimestamp() + 1);
        vm.prank(governor);
        oethBaseVault.rebase();
    }

    /// @dev Assert the supply invariant: rebasingSupply + nonRebasingSupply ≈ totalSupply
    function _assertSupplyInvariant() internal view {
        uint256 calculatedSupply = (oethBase.rebasingCreditsHighres() * 1e18)
            / oethBase.rebasingCreditsPerTokenHighres() + oethBase.nonRebasingSupply();
        assertApproxEqRel(calculatedSupply, oethBase.totalSupply(), 1e14); // 0.01% tolerance
    }

    /// @dev Ensure the vault has enough WETH liquidity to cover the withdrawal queue plus an extra amount.
    /// Deals WETH to the vault and widens maxSupplyDiff to accommodate the artificial
    /// totalValue increase that `deal` introduces (the drip-limited rebase cannot
    /// close the gap in a single block).
    function _ensureVaultLiquidity(uint256 extraWETH) internal {
        uint256 queued = oethBaseVault.withdrawalQueueMetadata().queued;
        uint256 claimable = oethBaseVault.withdrawalQueueMetadata().claimable;
        uint256 shortfall = queued > claimable ? queued - claimable : 0;
        uint256 needed = shortfall + extraWETH;
        deal(address(weth), address(oethBaseVault), weth.balanceOf(address(oethBaseVault)) + needed);

        // Widen the backing tolerance so the artificial WETH injection doesn't trip
        // the _postRedeem check during claimWithdrawal.
        vm.prank(governor);
        oethBaseVault.setMaxSupplyDiff(0.1e18); // 10% — test-only, accommodates artificial deal

        oethBaseVault.addWithdrawalQueueLiquidity();
    }
}
