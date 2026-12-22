import { action, types } from "../lib/action";

const { stakeValidator } = require("../validatorCompound");

action({
  name: "stakeValidator",
  chains: [1, 560048],
  description:
    "Converts WETH to ETH and deposits to a validator from the Compounding Staking Strategy",
  params: (t) => {
    t.addParam(
      "pubkey",
      "The validator's public key in hex format with a 0x prefix",
      undefined,
      types.string
    );
    t.addOptionalParam(
      "sig",
      "Deposit signature with a 0x prefix, required for the first deposit",
      undefined,
      types.string
    );
    t.addParam(
      "amount",
      "Amount in ETH, at least 1 with at most 9 decimal places.",
      undefined,
      types.string
    );
    t.addOptionalParam(
      "depositMessageRoot",
      "Operator's deposit message root, required for the first deposit",
      undefined,
      types.string
    );
    t.addFlag("dryrun", "Simulate the deposit without broadcasting");
  },
  run: async ({ signer, args }) => {
    await stakeValidator({ ...args, signer });
  },
});
