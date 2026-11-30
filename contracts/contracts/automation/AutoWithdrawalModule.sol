// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import { AbstractSafeModule } from "./AbstractSafeModule.sol";

import { IVault } from "../interfaces/IVault.sol";
import { VaultStorage } from "../vault/VaultStorage.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { StableMath } from "../utils/StableMath.sol";
import { IStrategy } from "../interfaces/IStrategy.sol";

/**
 * @title Auto Withdrawal Module
 * @notice A Gnosis Safe module that automates funding the OUSD (or OETH) vault's
 *         withdrawal queue and idle buffer by pulling liquidity from a configured strategy.
 *
 * @dev The Safe (Guardian multisig) must:
 *      1. Deploy this module
 *      2. Call `safe.enableModule(address(this))` to authorize it
 *
 *      An off-chain operator calls `fundWithdrawals(includeBuffer)`
 *      periodically. The module:
 *        - First tries to satisfy the queue from idle vault funds
 *        - Withdraws the remaining queue shortfall plus any idle buffer deficit
 *          from the configured strategy (up to what the strategy holds)
 *
 *      The Safe retains full override control via `setStrategy`.
 */
contract AutoWithdrawalModule is AbstractSafeModule {
    using StableMath for uint256;

    // ───────────────────────────────────────────────────────── Immutables ──

    /// @notice The vault whose withdrawal queue is being funded.
    IVault public immutable vault;

    /// @notice The vault's base asset (e.g. USDC for OUSD, WETH for OETH).
    ///         Stored as an address to match IStrategy.checkBalance() signature.
    address public immutable asset;

    /// @notice Decimals used to match the vault's buffer calculation.
    uint8 public immutable assetDecimals;

    // ────────────────────────────────────────────────────── Mutable config ──

    /// @notice The strategy from which liquidity is pulled to fill the queue.
    address public strategy;

    // ─────────────────────────────────────────────────────────── Events ──

    /// @notice Emitted when liquidity is successfully moved from strategy to vault.
    /// @param remainingShortfall Remaining combined queue and buffer deficit.
    event LiquidityWithdrawn(
        address indexed strategy,
        uint256 amount,
        uint256 remainingShortfall
    );

    /// @notice Emitted when the strategy is empty and cannot cover the shortfall.
    ///         Partial withdrawals are otherwise attempted.
    event InsufficientStrategyLiquidity(
        address indexed strategy,
        uint256 shortfall,
        uint256 available
    );

    /// @notice Emitted when the Safe exec call to withdrawFromStrategy fails.
    event WithdrawalFailed(address indexed strategy, uint256 attemptedAmount);

    /// @notice Emitted when the strategy address is updated.
    event StrategyUpdated(address oldStrategy, address newStrategy);

    // ─────────────────────────────────────────────────────── Constructor ──

    /**
     * @param _safeContract Address of the Gnosis Safe (Guardian multisig).
     * @param _operator     Address of the off-chain operator.
     * @param _vault        Address of the OUSD/OETH vault.
     * @param _strategy     Initial strategy to pull liquidity from.
     */
    constructor(
        address _safeContract,
        address _operator,
        address _vault,
        address _strategy
    ) AbstractSafeModule(_safeContract) {
        require(_vault != address(0), "Invalid vault");
        require(_strategy != address(0), "Invalid strategy");

        vault = IVault(_vault);
        asset = IVault(_vault).asset();
        assetDecimals = IERC20Metadata(asset).decimals();

        _setStrategy(_strategy);

        _grantRole(OPERATOR_ROLE, _operator);
    }

    // ──────────────────────────────────────────────────── Core automation ──

    /**
     * @notice Fund the vault's withdrawal queue and optionally its idle buffer.
     *         Called periodically by an off-chain operator.
     *
     * Steps:
     *   1. Ask the vault to absorb any idle asset it already holds.
     *   2. Compute the queue deficit, optionally including the idle buffer.
     *   3. Pull up to that amount from the strategy via the Safe.
     *
     * This function never reverts on "soft" failures (strategy underfunded,
     * Safe exec failure). It emits a descriptive event instead so off-chain
     * monitoring can alert the team without breaking the automation action.
     */
    /// @param includeBuffer Whether to replenish the idle buffer as well as the queue.
    /// @return success True if no withdrawal is needed or the Safe withdrawal succeeds.
    ///         False on a soft failure, allowing off-chain simulation to try queue-only funding.
    function fundWithdrawals(bool includeBuffer)
        external
        onlyOperator
        returns (bool success)
    {
        // Step 1: Let the vault absorb any asset it already holds idle.
        // This is a permissionless call; no Safe exec needed.
        vault.addWithdrawalQueueLiquidity();

        // Step 2: Reserve all outstanding withdrawals, then target the idle buffer.
        uint256 shortfall = _liquidityShortfall(includeBuffer);

        if (shortfall == 0) {
            // The selected target is fully funded — nothing to do.
            return true;
        }

        // Step 3: Read available balance from the strategy.
        uint256 strategyBalance = IStrategy(strategy).checkBalance(asset);

        // Withdraw the lesser of the shortfall and what the strategy holds.
        uint256 toWithdraw = shortfall < strategyBalance
            ? shortfall
            : strategyBalance;

        if (toWithdraw == 0) {
            emit InsufficientStrategyLiquidity(
                strategy,
                shortfall,
                strategyBalance
            );
            return false;
        }

        // Step 4: Execute withdrawal via the Safe (which holds the Strategist role).
        address[] memory assets = new address[](1);
        assets[0] = asset;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = toWithdraw;

        success = safeContract.execTransactionFromModule(
            address(vault),
            0,
            abi.encodeWithSelector(
                IVault.withdrawFromStrategy.selector,
                strategy,
                assets,
                amounts
            ),
            0 // Call (not delegatecall)
        );

        if (!success) {
            emit WithdrawalFailed(strategy, toWithdraw);
            return false;
        }

        emit LiquidityWithdrawn(strategy, toWithdraw, liquidityShortfall());
        return true;
    }

    // ─────────────────────────────────────────────────────── Guardian controls ──

    /**
     * @notice Change the strategy from which liquidity is pulled.
     * @param _strategy New strategy address. Must not be zero.
     */
    function setStrategy(address _strategy) external onlySafe {
        _setStrategy(_strategy);
    }

    function _setStrategy(address _strategy) internal {
        require(_strategy != address(0), "Invalid strategy");
        emit StrategyUpdated(strategy, _strategy);
        strategy = _strategy;
    }

    // ──────────────────────────────────────────────────────── View helpers ──

    /**
     * @notice Target idle asset balance, excluding outstanding withdrawals.
     * @dev Uses the same supply, percentage and rounding as VaultCore._allocate().
     * @return Target in base asset units.
     */
    function targetBuffer() public view returns (uint256) {
        return
            IERC20Metadata(vault.oToken())
                .totalSupply()
                .mulTruncate(vault.vaultBuffer())
                .scaleBy(assetDecimals, 18);
    }

    /**
     * @notice Asset needed to fund all outstanding withdrawals and the idle buffer.
     * @dev Counts claimed withdrawals as settled and subtracts the vault's actual
     *      asset balance, including funds already reserved for claimable withdrawals.
     * @return Shortfall in base asset units.
     */
    function liquidityShortfall() public view returns (uint256) {
        return _liquidityShortfall(true);
    }

    function _liquidityShortfall(bool includeBuffer)
        internal
        view
        returns (uint256)
    {
        VaultStorage.WithdrawalQueueMetadata memory meta = vault
            .withdrawalQueueMetadata();
        uint256 required = uint256(meta.queued) -
            uint256(meta.claimed) +
            (includeBuffer ? targetBuffer() : 0);
        uint256 balance = IERC20Metadata(asset).balanceOf(address(vault));
        return required > balance ? required - balance : 0;
    }
}
