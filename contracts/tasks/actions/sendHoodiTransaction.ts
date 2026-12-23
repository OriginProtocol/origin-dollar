import { ethers } from "ethers";
import { action, types } from "../lib/action";
import { logTxDetails } from "../../utils/txLogger";

action({
  name: "sendHoodiTransaction",
  chains: [560048],
  description: "Manually send a transaction on Hoodi using the relayer",
  params: (t) => {
    t.addParam("to", "Destination address", undefined, types.string);
    t.addParam(
      "data",
      "ABI-encoded transaction calldata (0x for empty calldata)",
      undefined,
      types.string
    );
    t.addOptionalParam("value", "ETH value to send", "0", types.string);
    t.addFlag("dryrun", "Estimate gas without sending the transaction");
  },
  run: async ({ signer, args, log }) => {
    const to = ethers.utils.getAddress(args.to);
    const data = args.data;
    if (typeof data !== "string" || ethers.utils.hexDataLength(data) === null) {
      throw new Error(
        "Invalid calldata: expected an even-length 0x-prefixed hex string"
      );
    }
    const value = ethers.utils.parseEther(args.value);
    if (value.lt(0)) throw new Error("Transaction value cannot be negative");

    const transaction = { to, data, value };
    const from = await signer.getAddress();
    const gas = await signer.estimateGas(transaction);
    log.info(
      `From ${from} to ${to}: data ${data}, value ${ethers.utils.formatEther(
        value
      )} ETH, estimated gas ${gas.toString()}`
    );
    if (args.dryrun) return;

    const tx = await signer.sendTransaction(transaction);
    await logTxDetails(tx, "sendHoodiTransaction");
    log.info(`Hoodi transaction confirmed: ${tx.hash}`);
  },
});
