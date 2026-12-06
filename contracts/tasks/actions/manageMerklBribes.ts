import { action, types } from "../lib/action";
import {
  DEFAULT_MAX_GAS_PRICE_GWEI,
  mainnetGasPriceOverrides,
} from "../lib/mainnetGasPrice";
import { manageMerklBribes } from "../merklPoolBooster";

action({
  name: "manageMerklBribes",
  description:
    "Calls bribeAll on the MerklPoolBoosterBribesModule through the Gnosis Safe",
  chains: [1, 8453],
  params: (t) => {
    t.addOptionalParam(
      "maxGasPrice",
      "Maximum gas price in whole gwei, for Ethereum mainnet only",
      DEFAULT_MAX_GAS_PRICE_GWEI,
      types.int
    );
    t.addOptionalParam(
      "exclusionList",
      "Comma-separated list of pool booster addresses to exclude",
      "",
      types.string
    );
  },
  run: async ({ signer, chainId, log, args }) => {
    const exclusionList = args.exclusionList
      ? args.exclusionList.split(",").map((s: string) => s.trim())
      : [];

    log.info(
      `Calling bribeAll with exclusion list: [${exclusionList.join(", ")}]`
    );
    await manageMerklBribes({
      provider: signer.provider!,
      signer,
      exclusionList,
      getTxOverrides:
        chainId === 1
          ? () => mainnetGasPriceOverrides(args.maxGasPrice, log)
          : undefined,
    });
  },
});
