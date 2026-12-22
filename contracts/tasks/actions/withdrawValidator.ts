import { action, types } from "../lib/action";

const { withdrawValidator } = require("../validatorCompound");

action({
  name: "withdrawValidator",
  chains: [1, 560048],
  description:
    "Requests a partial withdrawal or full exit from a Compounding Staking Strategy validator",
  params: (t) => {
    t.addParam(
      "pubkey",
      "The validator's public key in hex format with a 0x prefix",
      undefined,
      types.string
    );
    // Preserve the decimal input so a tiny amount can never round to a full exit.
    t.addParam(
      "amount",
      "Amount of ETH to withdraw. Use 0 only to request a full validator exit.",
      undefined,
      types.string
    );
    t.addFlag("dryrun", "Simulate the withdrawal request without broadcasting");
  },
  run: async ({ signer, args }) => {
    await withdrawValidator({ ...args, signer });
  },
});
