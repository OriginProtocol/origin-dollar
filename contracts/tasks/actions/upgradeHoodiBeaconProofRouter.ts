import { ethers } from "ethers";
import { action, types } from "../lib/action";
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

const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

const reverts = async (call: Promise<unknown>) => {
  try {
    await call;
    return false;
  } catch {
    return true;
  }
};

action({
  name: "upgradeHoodiBeaconProofRouter",
  chains: [560048],
  description:
    "Upgrade the fresh Hoodi staking strategy to a fork-safe proof router implementation",
  params: (t) => {
    t.addParam(
      "implementation",
      "CompoundingStakingStrategy implementation deployed by 002_FixBeaconProofForkRouter",
      undefined,
      types.string
    );
  },
  run: async ({ signer, args, log }) => {
    const implementation = String(args.implementation ?? "");
    if (!ethers.utils.isAddress(implementation)) {
      throw new Error(`Invalid implementation address: ${implementation}`);
    }
    const [proxy, legacy, vault] = await Promise.all([
      getContract("CompoundingStakingStrategyProxy"),
      getContract("BeaconProofs"),
      getContract("OETHVaultProxy"),
    ]);
    const strategy = await getContractAt(proxyAbi, proxy.address);
    const candidate = await getContractAt(strategyAbi, implementation);
    const router = await candidate.BEACON_PROOFS();
    const selector = await getContractAt(routerAbi, router);
    const gloas = await selector.GLOAS_BEACON_PROOFS();
    const governor = await signer.getAddress();

    if (!same(await strategy.governor(), governor)) {
      throw new Error("Hoodi signer is not the strategy governor");
    }
    if (
      !same(await strategy.vaultAddress(), vault.address) ||
      !same(await candidate.vaultAddress(), vault.address) ||
      (await strategy.platformAddress()) !== ethers.constants.AddressZero ||
      (await candidate.platformAddress()) !== ethers.constants.AddressZero
    ) {
      throw new Error("Unexpected Hoodi strategy configuration");
    }
    if (
      !(await selector.GLAMSTERDAM_ACTIVATION_TIMESTAMP()).eq(
        HOODI_GLAMSTERDAM_TIMESTAMP
      ) ||
      !same(await selector.LEGACY_BEACON_PROOFS(), legacy.address) ||
      same(gloas, legacy.address) ||
      !same(await selector.verifierForTimestamp(0), legacy.address) ||
      !same(
        await selector.verifierForTimestamp(HOODI_GLAMSTERDAM_TIMESTAMP),
        legacy.address
      ) ||
      !(await reverts(
        selector.verifierForTimestamp(HOODI_GLAMSTERDAM_TIMESTAMP + 1)
      )) ||
      !same(
        await selector.verifierForTimestamp(
          HOODI_GLAMSTERDAM_TIMESTAMP + GLOAS_TRANSITION_DELAY
        ),
        gloas
      )
    ) {
      throw new Error("Unexpected Hoodi proof router configuration");
    }

    if (!same(await strategy.implementation(), implementation)) {
      const tx = await strategy
        .connect(signer)
        .upgradeToAndCall(
          implementation,
          ethers.utils.id("assertNoPendingDeposits()").slice(0, 10)
        );
      await logTxDetails(tx, "upgradeHoodiBeaconProofRouter");
    }

    if (
      !same(await strategy.implementation(), implementation) ||
      !same(await strategy.BEACON_PROOFS(), router)
    ) {
      throw new Error("Hoodi strategy upgrade incomplete");
    }
    log.info(`Hoodi staking strategy now uses proof router ${router}`);
  },
});
