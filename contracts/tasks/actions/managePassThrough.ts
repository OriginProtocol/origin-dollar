import { transferTokens } from "../../utils/managePassThrough";
import { action, types } from "../lib/action";
import { mainnetGasPriceOverrides } from "../lib/mainnetGasPrice";

action({
  name: "managePassThrough",
  description: "Transfer tokens via pass-through mechanism",
  chains: [1],
  params: (t) => {
    t.addOptionalParam(
      "maxGasPrice",
      "Maximum Ethereum gas price in whole gwei",
      10,
      types.int
    );
  },
  run: async ({ signer, log, args }) => {
    await transferTokens({
      signer,
      getTxOverrides: () => mainnetGasPriceOverrides(args.maxGasPrice, log),
    });
  },
});
