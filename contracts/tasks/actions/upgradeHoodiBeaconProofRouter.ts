import { ethers } from "ethers";
import { action } from "../lib/action";
import { getContract, getContractAt } from "../lib/contracts";
import { logTxDetails } from "../../utils/txLogger";

const HOODI_GLAMSTERDAM_TIMESTAMP = 1797361944;
const GLOAS_TRANSITION_DELAY = 32 * 12;

const strategyAbi = [
  "function BEACON_PROOFS() view returns (address)",
  "function vaultAddress() view returns (address)",
  "function platformAddress() view returns (address)",
];
const proxyAbi = [
  ...strategyAbi,
  "function governor() view returns (address)",
  "function implementation() view returns (address)",
  "function upgradeToAndCall(address implementation, bytes data)",
];
const routerAbi = [
  "function GLAMSTERDAM_ACTIVATION_TIMESTAMP() view returns (uint256)",
  "function LEGACY_BEACON_PROOFS() view returns (address)",
  "function GLOAS_BEACON_PROOFS() view returns (address)",
  "function verifierForTimestamp(uint64 timestamp) view returns (address)",
];

action({
  name: "upgradeHoodiBeaconProofRouter",
  chains: [560048],
  description:
    "Upgrade the fresh Hoodi staking strategy to the deployed fork-safe proof router",
  run: async ({ signer, log }) => {
    const [proxy, implementation, router, legacy, gloas, vault] =
      await Promise.all([
        getContract("CompoundingStakingStrategyProxy"),
        getContract("CompoundingStakingStrategy"),
        getContract("BeaconProofsForkRouter"),
        getContract("BeaconProofs"),
        getContract("BeaconProofsGloas"),
        getContract("OETHVaultProxy"),
      ]);
    const strategy = await getContractAt(proxyAbi, proxy.address);
    const candidate = await getContractAt(strategyAbi, implementation.address);
    const selector = await getContractAt(routerAbi, router.address);
    const governor = (await signer.getAddress()).toLowerCase();

    if ((await strategy.governor()).toLowerCase() !== governor) {
      throw new Error("Hoodi signer is not the strategy governor");
    }
    if (
      (await strategy.vaultAddress()).toLowerCase() !==
        vault.address.toLowerCase() ||
      (await candidate.vaultAddress()).toLowerCase() !==
        vault.address.toLowerCase() ||
      (await strategy.platformAddress()) !== ethers.constants.AddressZero ||
      (await candidate.platformAddress()) !== ethers.constants.AddressZero ||
      (await candidate.BEACON_PROOFS()).toLowerCase() !==
        router.address.toLowerCase()
    ) {
      throw new Error("Unexpected Hoodi strategy configuration");
    }
    if (
      !(await selector.GLAMSTERDAM_ACTIVATION_TIMESTAMP()).eq(
        HOODI_GLAMSTERDAM_TIMESTAMP
      ) ||
      (await selector.LEGACY_BEACON_PROOFS()).toLowerCase() !==
        legacy.address.toLowerCase() ||
      (await selector.GLOAS_BEACON_PROOFS()).toLowerCase() !==
        gloas.address.toLowerCase() ||
      (await selector.verifierForTimestamp(0)).toLowerCase() !==
        legacy.address.toLowerCase() ||
      (
        await selector.verifierForTimestamp(
          HOODI_GLAMSTERDAM_TIMESTAMP + GLOAS_TRANSITION_DELAY
        )
      ).toLowerCase() !== gloas.address.toLowerCase()
    ) {
      throw new Error("Unexpected Hoodi proof router configuration");
    }

    if (
      (await strategy.implementation()).toLowerCase() !==
      implementation.address.toLowerCase()
    ) {
      const tx = await strategy
        .connect(signer)
        .upgradeToAndCall(
          implementation.address,
          ethers.utils.id("assertNoPendingDeposits()").slice(0, 10)
        );
      await logTxDetails(tx, "upgradeHoodiBeaconProofRouter");
    }

    if (
      (await strategy.implementation()).toLowerCase() !==
        implementation.address.toLowerCase() ||
      (await strategy.BEACON_PROOFS()).toLowerCase() !==
        router.address.toLowerCase()
    ) {
      throw new Error("Hoodi strategy upgrade incomplete");
    }
    log.info(`Hoodi staking strategy now uses proof router ${router.address}`);
  },
});
