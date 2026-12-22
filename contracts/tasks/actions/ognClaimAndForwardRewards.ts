import { action, types } from "../lib/action";
import { getContract } from "../lib/contracts";
import {
  DEFAULT_MAX_GAS_PRICE_GWEI,
  mainnetGasPriceOverrides,
} from "../lib/mainnetGasPrice";
import { logTxDetails } from "../../utils/txLogger";

const MODULE_DEPLOYMENTS = [
  "CollectXOGNRewardsModule1",
  "CollectXOGNRewardsModule2",
  "CollectXOGNRewardsModule3",
  "CollectXOGNRewardsModule4",
  "CollectXOGNRewardsModule5",
  "CollectXOGNRewardsModule6",
] as const;

action({
  name: "ognClaimAndForwardRewards",
  description: "Claim and forward OGN rewards from all modules",
  chains: [1],
  params: (t) => {
    t.addOptionalParam(
      "maxGasPrice",
      "Maximum Ethereum gas price in whole gwei",
      DEFAULT_MAX_GAS_PRICE_GWEI,
      types.int
    );
  },
  run: async ({ signer, log, args }) => {
    for (const deploymentName of MODULE_DEPLOYMENTS) {
      const fees = await mainnetGasPriceOverrides(args.maxGasPrice, log);
      if (!fees) return;

      const module = await getContract(deploymentName);
      log.info(
        `Calling collectRewards on ${deploymentName} at ${module.address}`
      );
      const tx = await module.connect(signer).collectRewards({
        ...fees,
        gasLimit: 500000,
      });
      await logTxDetails(tx, `collectRewards on ${deploymentName}`);
    }
  },
});
