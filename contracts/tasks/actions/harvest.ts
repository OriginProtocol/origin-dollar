import { claimStrategyRewards } from "../../utils/harvest";
import { action, types } from "../lib/action";
import {
  DEFAULT_MAX_GAS_PRICE_GWEI,
  mainnetGasPriceOverrides,
} from "../lib/mainnetGasPrice";

action({
  name: "harvest",
  description: "Claim strategy rewards through the Safe module",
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
    const txOverrides = await mainnetGasPriceOverrides(args.maxGasPrice, log);
    if (!txOverrides) return;

    log.info("Claiming strategy rewards through the Safe module");
    await claimStrategyRewards(signer, txOverrides);
  },
});
