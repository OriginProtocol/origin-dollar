// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {BaseSmoke} from "tests/smoke/BaseSmoke.t.sol";

// --- Test utilities
import {CrossChain, Mainnet} from "tests/utils/Addresses.sol";

// --- Project imports
import {IUniswapV4LiquidityModule} from "contracts/interfaces/automation/IUniswapV4LiquidityModule.sol";
import {IPoolManager, PoolKey} from "contracts/interfaces/uniswap/v4/IPoolManager.sol";
import {IPositionManager} from "contracts/interfaces/uniswap/v4/IPositionManager.sol";

/// @dev Runs the deployed module against the live OUSD v4 liquidity Safe and OUSD/USDe pool. The
///      Safe and the pool only exist from block 26181117, so the suite skips on older fork pins.
abstract contract Smoke_UniswapV4LiquidityModule_Shared_Test is BaseSmoke {
    /// @dev `pools` mapping slot of the PoolManager (v4-core StateLibrary).
    uint256 internal constant POOLS_SLOT = 6;
    /// @dev OUSD the reset swap may sell to bring the price down to a new range.
    uint128 internal constant RESET_AMOUNT = 1_000e18;

    IUniswapV4LiquidityModule internal module;
    IPositionManager internal positionManager;
    address internal safe;
    PoolKey internal key;

    function setUp() public virtual override {
        super.setUp();
        _createAndSelectForkMainnet();

        positionManager = IPositionManager(Mainnet.uniswapV4PositionManager);
        if (
            Mainnet.ousdV4LiquiditySafe.code.length == 0
                || positionManager.nextTokenId() <= Mainnet.ousdUsdeV4PositionId
        ) {
            vm.skip(true);
        }

        _igniteDeployManager();
        require(address(resolver).code.length > 0, "Resolver not initialized on fork");

        module = IUniswapV4LiquidityModule(resolver.resolve("UNISWAP_V4_LIQUIDITY_MODULE"));
        safe = Mainnet.ousdV4LiquiditySafe;
        key =
            PoolKey({currency0: Mainnet.OUSDProxy, currency1: Mainnet.USDe, fee: 0, tickSpacing: 1, hooks: address(0)});

        vm.label(address(module), "UniswapV4LiquidityModule");
        vm.label(safe, "OUSDv4LiquiditySafe");
        vm.label(CrossChain.talosRelayer, "TalosRelayer");
    }

    /// @dev What Talos adds to a rebalance: when the pool price sits above the new range, sell
    ///      OUSD down to its bottom so the position is minted OUSD only.
    function _resetDownTo(IUniswapV4LiquidityModule.RebalanceParams memory p) internal view {
        uint160 limit = _sqrtPriceAtTick(p.tickLower);
        bytes32 poolId = keccak256(abi.encode(p.key));
        uint160 price =
            uint160(uint256(IPoolManager(module.poolManager()).extsload(keccak256(abi.encode(poolId, POOLS_SLOT)))));
        p.resetZeroForOne = true;
        p.resetAmountIn = price > limit ? RESET_AMOUNT : 0;
        p.sqrtPriceLimitX96 = limit;
    }

    /// @dev sqrt(1.0001^tick) * 2^96 for small positive ticks (exact to well under a tick).
    function _sqrtPriceAtTick(int24 tick) internal pure returns (uint160) {
        uint256 r = 79228162514264337593543950336;
        // sqrt(1.0001) in Q96, applied `tick` times.
        for (int24 i = 0; i < tick; i++) {
            r = (r * 79232123823359799118286999568) >> 96;
        }
        return uint160(r);
    }
}
