import { action, types } from "../lib/action";
import { mainnetGasPriceOverrides } from "../lib/mainnetGasPrice";

const { snapBalances } = require("../validatorCompound");

action({
  name: "snapBalances",
  chains: [1],
  description: "Takes a snapshot of the staking strategy's balance",
  params: (t) => {
    t.addOptionalParam(
      "maxGasPrice",
      "Maximum Ethereum gas price in whole gwei",
      10,
      types.int
    );
  },
  run: async ({ signer, log, args }) => {
    const txOverrides = await mainnetGasPriceOverrides(args.maxGasPrice, log);
    if (!txOverrides) return;

    await snapBalances({ signer, txOverrides });
  },
});
