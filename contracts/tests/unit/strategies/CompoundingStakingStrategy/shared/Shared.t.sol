// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

// --- Test base
import {Base} from "tests/Base.t.sol";

// --- Test utilities
import {Proxies} from "tests/utils/artifacts/Proxies.sol";
import {Strategies} from "tests/utils/artifacts/Strategies.sol";
import {Beacon} from "tests/utils/artifacts/Beacon.sol";
import {Tokens} from "tests/utils/artifacts/Tokens.sol";
import {Vaults} from "tests/utils/artifacts/Vaults.sol";

// --- External libraries
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {stdJson} from "forge-std/StdJson.sol";

// --- Project imports
import {
    CompoundingBalanceProofs as BalanceProofs,
    CompoundingFirstPendingDepositSlotProofData as FirstPendingDepositSlotProofData,
    CompoundingPendingDepositProofs as PendingDepositProofs,
    CompoundingStrategyValidatorProofData as StrategyValidatorProofData,
    CompoundingValidatorStakeData as ValidatorStakeData
} from "contracts/interfaces/strategies/CompoundingStakingTypes.sol";
import {CompoundingStakingStrategyView} from "contracts/strategies/NativeStaking/CompoundingStakingView.sol";
import {ICompoundingStakingStrategy} from "contracts/interfaces/strategies/ICompoundingStakingStrategy.sol";
import {IOToken} from "contracts/interfaces/IOToken.sol";
import {IBeaconProofs} from "contracts/interfaces/IBeaconProofs.sol";
import {IBeaconProofsDeposits} from "contracts/interfaces/IBeaconProofsDeposits.sol";
import {IBeaconProofsForkRouter} from "contracts/interfaces/IBeaconProofsForkRouter.sol";
import {IProxy} from "contracts/interfaces/IProxy.sol";
import {IVault} from "contracts/interfaces/IVault.sol";
import {MockBeaconProofs} from "contracts/mocks/beacon/MockBeaconProofs.sol";
import {MockBeaconRoots} from "tests/mocks/MockBeaconRoots.sol";
import {MockDepositContract} from "contracts/mocks/MockDepositContract.sol";
import {MockDAI} from "contracts/mocks/MockDAI.sol";
import {MockWETH} from "contracts/mocks/MockWETH.sol";
import {MockWithdrawalRequest} from "tests/mocks/MockWithdrawalRequest.sol";

abstract contract Unit_CompoundingStakingStrategy_Shared_Test is Base {
    using stdJson for string;

    //////////////////////////////////////////////////////
    /// --- CONTRACTS & PROXIES
    //////////////////////////////////////////////////////

    MockWETH internal mockWeth;
    MockDAI internal unsupportedToken;
    MockDepositContract internal mockDepositContract;
    MockBeaconProofs internal mockBeaconProofs;
    IBeaconProofs internal beaconProofsRouter;
    bool internal mockDepositSlots = true;
    IOToken internal oeth;
    IVault internal oethVault;
    IProxy internal oethProxy;
    IProxy internal oethVaultProxy;
    ICompoundingStakingStrategy internal compoundingStakingStrategy;
    CompoundingStakingStrategyView internal compoundingStakingView;

    //////////////////////////////////////////////////////
    /// --- CONSTANTS
    //////////////////////////////////////////////////////

    bytes32 internal constant GOVERNOR_SLOT = 0x7bea13895fa79d2831e0a9e28edede30099005a50d652d8957cf8a607ee6ca4a;

    /// @dev ETH required for the first deposit to a new validator. Must be within
    ///      [1 ether, 2048 ether]; matches the legacy fixture.
    uint256 internal constant INITIAL_DEPOSIT_AMOUNT = 1 ether;

    // Beacon chain constants
    uint64 internal constant BEACON_GENESIS_TIMESTAMP = 1_600_000_000;
    uint64 internal constant SLOT_DURATION = 12;
    uint64 internal constant SLOTS_PER_EPOCH = 32;

    // Path to JSON test data (relative to project root)
    string internal constant VALIDATORS_JSON_PATH =
        "tests/unit/strategies/CompoundingStakingStrategy/fixtures/validators.json";

    //////////////////////////////////////////////////////
    /// --- VALIDATOR DATA (loaded from JSON)
    //////////////////////////////////////////////////////

    /// @dev Parsed validator data from JSON
    struct TestValidator {
        bytes publicKey;
        bytes32 publicKeyHash;
        uint256 index;
        uint64[] operatorIds;
        bytes sharesData;
        bytes signature;
        bytes32 depositDataRoot;
    }

    TestValidator[] internal testValidators;

    // Mock contracts for precompiles
    MockBeaconRoots internal mockBeaconRootsContract;
    MockWithdrawalRequest internal mockWithdrawalRequest;

    //////////////////////////////////////////////////////
    /// --- SETUP
    //////////////////////////////////////////////////////

    function setUp() public virtual override {
        super.setUp();

        // Set block timestamp well after beacon genesis
        vm.warp(BEACON_GENESIS_TIMESTAMP + 1_000_000);

        _loadValidatorData();
        _deployContracts();
        _labelContracts();
    }

    function _loadValidatorData() internal {
        string memory json = vm.readFile(VALIDATORS_JSON_PATH);

        uint256 count = 21; // Known count from JSON file

        for (uint256 i = 0; i < count; i++) {
            string memory base = string.concat(".testValidators[", vm.toString(i), "]");

            bytes memory publicKey = abi.decode(json.parseRaw(string.concat(base, ".publicKey")), (bytes));
            bytes32 publicKeyHash = abi.decode(json.parseRaw(string.concat(base, ".publicKeyHash")), (bytes32));
            uint256 index = abi.decode(json.parseRaw(string.concat(base, ".index")), (uint256));
            uint64[] memory opIds = abi.decode(json.parseRaw(string.concat(base, ".operatorIds")), (uint64[]));
            bytes memory sharesData = abi.decode(json.parseRaw(string.concat(base, ".sharesData")), (bytes));
            bytes memory signature = abi.decode(json.parseRaw(string.concat(base, ".signature")), (bytes));
            bytes32 depositDataRoot =
                abi.decode(json.parseRaw(string.concat(base, ".depositProof.depositDataRoot")), (bytes32));

            testValidators.push(
                TestValidator({
                    publicKey: publicKey,
                    publicKeyHash: publicKeyHash,
                    index: index,
                    operatorIds: opIds,
                    sharesData: sharesData,
                    signature: signature,
                    depositDataRoot: depositDataRoot
                })
            );
        }
    }

    function _deployContracts() internal {
        // Deploy mocks
        mockWeth = new MockWETH();
        unsupportedToken = new MockDAI();
        mockDepositContract = new MockDepositContract();
        address legacyBeaconProofs = _deployBeaconProofs();
        // Unit fixtures use a test verifier for both proof formats. The fork-aware
        // suite separately exercises the real Gloas and Fulu verifiers.
        beaconProofsRouter = IBeaconProofs(
            vm.deployCode(
                Beacon.FORK_ROUTER,
                abi.encode(
                    legacyBeaconProofs,
                    legacyBeaconProofs,
                    BEACON_GENESIS_TIMESTAMP + SLOT_DURATION,
                    BEACON_GENESIS_TIMESTAMP
                )
            )
        );

        // Deploy and etch MockBeaconRoots at EIP-4788 address
        mockBeaconRootsContract = new MockBeaconRoots();
        vm.etch(0x000F3df6D732807Ef1319fB7B8bB8522d0Beac02, address(mockBeaconRootsContract).code);
        mockBeaconRootsContract = MockBeaconRoots(payable(0x000F3df6D732807Ef1319fB7B8bB8522d0Beac02));

        // Deploy and etch MockWithdrawalRequest at EIP-7002 address
        mockWithdrawalRequest = new MockWithdrawalRequest();
        vm.etch(0x00000961Ef480Eb55e80D19ad83579A64c007002, address(mockWithdrawalRequest).code);
        mockWithdrawalRequest = MockWithdrawalRequest(payable(0x00000961Ef480Eb55e80D19ad83579A64c007002));

        // Deploy OETH + OETHVault through proxies
        vm.startPrank(deployer);

        IOToken oethImpl = IOToken(vm.deployCode(Tokens.OETH));
        address oethVaultImpl = vm.deployCode(Vaults.OETH, abi.encode(address(mockWeth)));

        oethProxy = IProxy(vm.deployCode(Proxies.IG_PROXY));
        oethVaultProxy = IProxy(vm.deployCode(Proxies.IG_PROXY));

        oethProxy.initialize(
            address(oethImpl),
            governor,
            abi.encodeWithSignature("initialize(address,uint256)", address(oethVaultProxy), 1e27)
        );

        oethVaultProxy.initialize(
            address(oethVaultImpl), governor, abi.encodeWithSignature("initialize(address)", address(oethProxy))
        );

        vm.stopPrank();

        oeth = IOToken(address(oethProxy));
        oethVault = IVault(address(oethVaultProxy));

        // Configure vault
        vm.startPrank(governor);
        oethVault.unpauseCapital();
        oethVault.setStrategistAddr(strategist);
        oethVault.setMaxSupplyDiff(5e16);
        oethVault.setDripDuration(0);
        oethVault.setRebaseRateMax(200e18);
        vm.stopPrank();

        // Deploy CompoundingStakingStrategy
        compoundingStakingStrategy = ICompoundingStakingStrategy(_deployStrategy(address(beaconProofsRouter)));

        // Set governor via storage slot (constructor sets it to address(0))
        vm.store(address(compoundingStakingStrategy), GOVERNOR_SLOT, bytes32(uint256(uint160(governor))));

        // Initialize and configure
        vm.startPrank(governor);

        address[] memory emptyAddresses = new address[](0);
        // Matches the legacy fixture's initial validator deposit amount.
        compoundingStakingStrategy.initialize(emptyAddresses, emptyAddresses, emptyAddresses, INITIAL_DEPOSIT_AMOUNT);
        oethVault.approveStrategy(address(compoundingStakingStrategy));

        compoundingStakingStrategy.setRegistrator(governor);
        compoundingStakingStrategy.setHarvesterAddress(nick);

        vm.stopPrank();

        // Deploy view contract
        compoundingStakingView = new CompoundingStakingStrategyView(address(compoundingStakingStrategy));

        // Assign weth
        weth = IERC20(address(mockWeth));

        // Fund josh with WETH by depositing ETH (ensures totalSupply is correct)
        vm.deal(josh, 10_000 ether);
        vm.prank(josh);
        mockWeth.deposit{value: 10_000 ether}();
    }

    function _deployBeaconProofs() internal virtual returns (address beaconProofsAddress) {
        mockBeaconProofs = new MockBeaconProofs();
        beaconProofsAddress = address(mockBeaconProofs);
    }

    function _deployStrategy(address beaconProofsAddress) internal virtual returns (address strategyAddress) {
        strategyAddress = vm.deployCode(
            Strategies.COMPOUNDING_STAKING_STRATEGY,
            abi.encode(
                address(0), // platformAddress
                address(oethVault), // vaultAddress
                address(mockWeth),
                address(mockDepositContract),
                beaconProofsAddress,
                BEACON_GENESIS_TIMESTAMP
            )
        );
    }

    function _labelContracts() internal {
        vm.label(address(compoundingStakingStrategy), "CompoundingStakingStrategy");
        vm.label(address(compoundingStakingView), "CompoundingStakingView");
        vm.label(address(mockWeth), "MockWETH");
        vm.label(address(unsupportedToken), "Unsupported Token");
        vm.label(address(mockDepositContract), "MockDepositContract");
        vm.label(address(mockBeaconProofs), "MockBeaconProofs");
        vm.label(address(oeth), "OETH");
        vm.label(address(oethVault), "OETHVault");
        vm.label(0x000F3df6D732807Ef1319fB7B8bB8522d0Beac02, "BeaconRoots");
        vm.label(0x00000961Ef480Eb55e80D19ad83579A64c007002, "WithdrawalRequest");
    }

    //////////////////////////////////////////////////////
    /// --- HELPERS
    //////////////////////////////////////////////////////

    /// @dev Hash a public key using beacon chain format
    function _hashPubKey(bytes memory pubKey) internal pure returns (bytes32) {
        return sha256(abi.encodePacked(pubKey, bytes16(0)));
    }

    /// @dev Get withdrawal credentials for this strategy (0x02 type)
    function _withdrawalCredentials() internal view returns (bytes memory) {
        return abi.encodePacked(bytes1(0x02), bytes11(0), address(compoundingStakingStrategy));
    }

    /// @dev Get withdrawal credentials as bytes32
    function _withdrawalCredentialsBytes32() internal view returns (bytes32) {
        return bytes32(abi.encodePacked(bytes1(0x02), bytes11(0), address(compoundingStakingStrategy)));
    }

    /// @dev Calculate slot from timestamp
    function _calcSlot(uint256 timestamp) internal pure returns (uint64) {
        return uint64((timestamp - BEACON_GENESIS_TIMESTAMP) / SLOT_DURATION);
    }

    /// @dev Calculate next block timestamp from slot
    function _calcNextBlockTimestamp(uint64 slot) internal pure returns (uint64) {
        return SLOT_DURATION * slot + BEACON_GENESIS_TIMESTAMP + SLOT_DURATION;
    }

    /// @dev Transfer WETH from josh to strategy (simulating vault deposit)
    function _depositToStrategy(uint256 amount) internal {
        vm.prank(josh);
        weth.transfer(address(compoundingStakingStrategy), amount);
        vm.prank(address(oethVault));
        compoundingStakingStrategy.deposit(address(mockWeth), amount);
    }

    /// @dev Stake the first deposit to a new validator using JSON data
    function _stakeFirstDeposit(uint256 index) internal returns (bytes32 pendingDepositRoot) {
        TestValidator storage v = testValidators[index];
        _depositToStrategy(1 ether);

        ValidatorStakeData memory stakeData =
            ValidatorStakeData({pubkey: v.publicKey, signature: v.signature, depositDataRoot: v.depositDataRoot});

        vm.prank(governor);
        compoundingStakingStrategy.stakeEth(stakeData, uint64(1 ether / 1 gwei));

        // Get the pending deposit root
        uint256 listLen = compoundingStakingStrategy.depositListLength();
        pendingDepositRoot = compoundingStakingStrategy.depositList(listLen - 1);
        if (mockDepositSlots) _confirmMockDeposit(pendingDepositRoot);
    }

    /// @dev Confirm a deposit using the unit fixture's mocked deposit slot verifier.
    function _confirmMockDeposit(bytes32 depositId) internal {
        (,, uint64 slot,,) = compoundingStakingStrategy.deposits(depositId);
        IBeaconProofsDeposits.DepositSlotProof memory proof;
        proof.childHeader.slot = slot + 1;
        uint64 timestamp = _calcNextBlockTimestamp(proof.childHeader.slot);
        address verifier = address(IBeaconProofsForkRouter(address(beaconProofsRouter)).verifierForTimestamp(timestamp));
        vm.mockCall(
            verifier, abi.encodeWithSelector(IBeaconProofsDeposits.verifyDepositSlot.selector), abi.encode(depositId)
        );
        compoundingStakingStrategy.verifyDepositSlot(depositId, timestamp, proof);
    }

    function _confirmLastMockDeposit() internal {
        _confirmMockDeposit(compoundingStakingStrategy.depositList(compoundingStakingStrategy.depositListLength() - 1));
    }

    /// @dev Stake the first deposit
    function _stakeNewValidator(uint256 index) internal returns (bytes32 pendingDepositRoot) {
        pendingDepositRoot = _stakeFirstDeposit(index);
    }

    /// @dev Verify a staked validator (mock - always passes)
    function _verifyValidator(uint256 index, uint40 validatorIndex) internal {
        TestValidator storage v = testValidators[index];
        bytes32 pubKeyHash = _hashPubKey(v.publicKey);
        uint64 nextBlockTimestamp = uint64(vm.getBlockTimestamp());

        compoundingStakingStrategy.verifyValidator(
            nextBlockTimestamp, validatorIndex, pubKeyHash, _withdrawalCredentialsBytes32(), hex"00"
        );
    }

    /// @dev Verify a deposit as processed (mock - always passes with empty queue)
    function _verifyDeposit(bytes32 pendingDepositRoot) internal {
        (,, uint64 depositSlot,,) = compoundingStakingStrategy.deposits(pendingDepositRoot);
        uint64 processedSlot = depositSlot + 10_000;

        // Empty deposit queue proof (37 * 32 = 1184 bytes)
        bytes memory emptyQueueProof = new bytes(1184);

        FirstPendingDepositSlotProofData memory firstPending =
            FirstPendingDepositSlotProofData({slot: 1, proof: emptyQueueProof});

        StrategyValidatorProofData memory strategyValidator =
            StrategyValidatorProofData({withdrawableEpoch: type(uint64).max, withdrawableEpochProof: hex"00"});

        compoundingStakingStrategy.verifyDeposit(pendingDepositRoot, processedSlot, firstPending, strategyValidator);
    }

    /// @dev Full flow: stake -> verify validator -> verify deposit
    function _processValidator(uint256 index, uint40 validatorIndex) internal returns (bytes32 pendingDepositRoot) {
        pendingDepositRoot = _stakeNewValidator(index);
        _verifyValidator(index, validatorIndex);
        _verifyDeposit(pendingDepositRoot);
    }

    /// @dev Snap balances as an arbitrary caller
    function _snapBalances() internal returns (uint64 snapTimestamp) {
        snapTimestamp = uint64(vm.getBlockTimestamp());
        vm.prank(alice);
        compoundingStakingStrategy.snapBalances();
    }

    /// @dev Empty balance proofs for verifyBalances
    function _emptyBalanceProofs(uint256 validatorCount) internal pure returns (BalanceProofs memory) {
        bytes32[] memory leaves = new bytes32[](validatorCount);
        bytes[] memory proofs = new bytes[](validatorCount);
        for (uint256 i = 0; i < validatorCount; i++) {
            leaves[i] = bytes32(0);
            proofs[i] = hex"00";
        }
        return BalanceProofs({
            balancesContainerRoot: bytes32(0),
            balancesContainerProof: hex"00",
            validatorBalanceLeaves: leaves,
            validatorBalanceProofs: proofs
        });
    }

    /// @dev Empty pending deposit proofs for verifyBalances
    function _emptyPendingDepositProofs(uint256 depositCount) internal pure returns (PendingDepositProofs memory) {
        uint32[] memory indexes = new uint32[](depositCount);
        bytes[] memory proofs = new bytes[](depositCount);
        for (uint256 i = 0; i < depositCount; i++) {
            indexes[i] = uint32(i);
            proofs[i] = hex"00";
        }
        return PendingDepositProofs({
            pendingDepositContainerRoot: bytes32(0),
            pendingDepositContainerProof: hex"00",
            pendingDepositIndexes: indexes,
            pendingDepositProofs: proofs
        });
    }

    /// @dev Verify balances as an arbitrary caller
    function _verifyBalances(BalanceProofs memory balanceProofs, PendingDepositProofs memory pendingDepositProofs)
        internal
    {
        vm.prank(alice);
        compoundingStakingStrategy.verifyBalances(balanceProofs, pendingDepositProofs);
    }

    /// @dev Allow test contract to receive ETH
    receive() external payable {}
}
