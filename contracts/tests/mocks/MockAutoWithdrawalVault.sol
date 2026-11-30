// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {MockERC20} from "@solmate/test/utils/mocks/MockERC20.sol";

import {VaultStorage} from "contracts/vault/VaultStorage.sol";

/// @notice Minimal mock vault for AutoWithdrawalModule tests.
///         Exposes setters for withdrawal queue metadata and asset.
contract MockAutoWithdrawalVault {
    address public asset;
    address public oToken;
    uint256 public vaultBuffer;
    VaultStorage.WithdrawalQueueMetadata internal _queueMetadata;

    uint256 public availableLiquidity = type(uint256).max;

    function setAvailableLiquidity(uint256 amount) external {
        availableLiquidity = amount;
    }

    bool public withdrawFromStrategyCalled;
    address public lastWithdrawStrategy;
    uint256 public lastWithdrawAmount;

    constructor(address _asset) {
        asset = _asset;
    }

    function setQueueMetadata(uint128 queued, uint128 claimable) external {
        _queueMetadata.queued = queued;
        _queueMetadata.claimable = claimable;
    }

    function setBuffer(address token, uint256 buffer) external {
        oToken = token;
        vaultBuffer = buffer;
    }

    function setClaimed(uint128 claimed) external {
        _queueMetadata.claimed = claimed;
    }

    function withdrawalQueueMetadata() external view returns (VaultStorage.WithdrawalQueueMetadata memory) {
        return _queueMetadata;
    }

    function addWithdrawalQueueLiquidity() external {
        uint256 shortfall = _queueMetadata.queued - _queueMetadata.claimable;
        uint256 reserved = _queueMetadata.claimable - _queueMetadata.claimed;
        uint256 balance = MockERC20(asset).balanceOf(address(this));
        uint256 available = balance > reserved ? balance - reserved : 0;
        _queueMetadata.claimable += uint128(shortfall < available ? shortfall : available);
    }

    function withdrawFromStrategy(address _strategy, address[] calldata, uint256[] calldata _amounts) external {
        require(_amounts[0] <= availableLiquidity, "Insufficient available liquidity");
        availableLiquidity -= _amounts[0];
        withdrawFromStrategyCalled = true;
        lastWithdrawStrategy = _strategy;
        lastWithdrawAmount = _amounts[0];
        MockERC20(asset).mint(address(this), _amounts[0]);
        this.addWithdrawalQueueLiquidity();
    }
}
