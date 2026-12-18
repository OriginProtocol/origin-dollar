// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import { IBeaconProofsDeposits } from "../IBeaconProofsDeposits.sol";
import { CompoundingBalanceProofs } from "./CompoundingStakingTypes.sol";
import { CompoundingValidatorState } from "./CompoundingStakingTypes.sol";
import { CompoundingValidatorStakeData } from "./CompoundingStakingTypes.sol";
import { CompoundingPendingDepositProofs } from "./CompoundingStakingTypes.sol";
import { CompoundingStrategyValidatorProofData } from "./CompoundingStakingTypes.sol";
import { CompoundingFirstPendingDepositSlotProofData } from "./CompoundingStakingTypes.sol";

interface ICompoundingStakingStrategy {
    // Errors (from CompoundingStakingStrategy)
    error NotRegistratorOrGovernor(); // 0xbf454a2d
    error NotRegistrator(); // 0x929df920
    error NoFirstDeposit(); // 0x30e60c37
    error InvalidFirstDepositAmount(); // 0x29829bdd
    error UnsupportedAsset(); // 0x24a01144
    error UnsupportedFunction(); // 0xea1c702e

    // Events (from InitializableAbstractStrategy)
    event Deposit(address indexed _asset, address _pToken, uint256 _amount);
    event Withdrawal(address indexed _asset, address _pToken, uint256 _amount);
    event RewardTokenCollected(
        address recipient,
        address rewardToken,
        uint256 amount
    );
    event PTokenAdded(address indexed _asset, address _pToken);
    event PTokenRemoved(address indexed _asset, address _pToken);
    event RewardTokenAddressesUpdated(
        address[] _oldAddresses,
        address[] _newAddresses
    );
    event HarvesterAddressesUpdated(
        address _oldHarvesterAddress,
        address _newHarvesterAddress
    );

    // Events (from CompoundingStakingStrategy)
    event RegistratorChanged(address indexed newAddress);
    event FirstDepositReset();
    event ETHStaked(
        bytes32 indexed pubKeyHash,
        bytes32 indexed pendingDepositRoot,
        bytes pubKey,
        uint256 amountWei
    );
    event ValidatorVerified(
        bytes32 indexed pubKeyHash,
        uint40 indexed validatorIndex
    );
    event ValidatorInvalid(bytes32 indexed pubKeyHash);
    event DepositVerified(
        bytes32 indexed pendingDepositRoot,
        uint256 amountWei
    );
    event ValidatorWithdraw(bytes32 indexed pubKeyHash, uint256 amountWei);
    event BalancesSnapped(bytes32 indexed blockRoot, uint256 ethBalance);
    event BalancesVerified(
        uint64 indexed timestamp,
        uint256 totalDepositsWei,
        uint256 totalValidatorBalance,
        uint256 ethBalance
    );

    // IStrategy functions
    function deposit(address _asset, uint256 _amount) external;

    function depositAll() external;

    function withdraw(
        address _recipient,
        address _asset,
        uint256 _amount
    ) external;

    function withdrawAll() external;

    function checkBalance(address _asset)
        external
        view
        returns (uint256 balance);

    function supportsAsset(address _asset) external view returns (bool);

    function collectRewardTokens() external;

    function getRewardTokenAddresses() external view returns (address[] memory);

    function harvesterAddress() external view returns (address);

    function transferToken(address token, uint256 amount) external;

    function setRewardTokenAddresses(address[] calldata _rewardTokenAddresses)
        external;

    // InitializableAbstractStrategy functions
    function platformAddress() external view returns (address);

    function vaultAddress() external view returns (address);

    function setHarvesterAddress(address _harvesterAddress) external;

    function safeApproveAllTokens() external;

    function rewardTokenAddresses(uint256 _index)
        external
        view
        returns (address);

    function setPTokenAddress(address _asset, address _pToken) external;

    function removePToken(uint256 _index) external;

    // Governable
    function governor() external view returns (address);

    function isGovernor() external view returns (bool);

    // CompoundingStakingStrategy-specific
    function initialize(
        address[] calldata _rewardTokenAddresses,
        address[] calldata _assets,
        address[] calldata _pTokens,
        uint256 _initialDepositAmountWei
    ) external;

    function depositedWethAccountedFor() external view returns (uint256);

    function validatorRegistrator() external view returns (address);

    function setRegistrator(address _address) external;

    function assertNoPendingDeposits() external view;

    function pause() external;

    function paused() external view returns (bool);

    function unPause() external;

    function resetFirstDeposit() external;

    function firstDeposit() external view returns (bool);

    function initialDepositAmountWei() external view returns (uint256);

    function setInitialDepositAmount(uint256 amountWei) external;

    function stakeEth(
        CompoundingValidatorStakeData calldata stakeData,
        uint64 amountGwei
    ) external;

    function verifyValidator(
        uint64 nextBlockTimestamp,
        uint40 validatorIndex,
        bytes32 pubKeyHash,
        bytes32 withdrawalCredentials,
        bytes calldata validatorFieldsProof
    ) external;

    function canonicalPendingDepositRoots(bytes32 depositId)
        external
        view
        returns (bytes32);

    function verifyDepositSlot(
        bytes32 depositId,
        uint64 timestamp,
        IBeaconProofsDeposits.DepositSlotProof calldata proof
    ) external;

    function verifyDeposit(
        bytes32 pendingDepositRoot,
        uint64 processedSlot,
        CompoundingFirstPendingDepositSlotProofData calldata firstPending,
        CompoundingStrategyValidatorProofData calldata strategyValidator
    ) external;

    function snapBalances() external;

    function verifyBalances(
        CompoundingBalanceProofs calldata balanceProofs,
        CompoundingPendingDepositProofs calldata pendingDepositProofs
    ) external;

    function validatorWithdrawal(bytes calldata publicKey, uint64 amountGwei)
        external
        payable;

    function validator(bytes32 pubKeyHash)
        external
        view
        returns (CompoundingValidatorState, uint40);

    function verifiedValidatorsLength() external view returns (uint256);

    function depositListLength() external view returns (uint256);

    function depositList(uint256 index) external view returns (bytes32);

    function deposits(bytes32 pendingDepositRoot)
        external
        view
        returns (
            bytes32 pubKeyHash,
            uint64 depositAmount,
            uint64 depositSlot,
            uint32 depositIndex,
            uint8 status
        );

    function snappedBalance()
        external
        view
        returns (
            bytes32 blockRoot,
            uint64 timestamp,
            uint128 ethBalance
        );

    function lastVerifiedEthBalance() external view returns (uint256);

    function lastVerifiedBalanceTimestamp() external view returns (uint64);
}
