import { BigNumber, ethers } from "ethers";
import type { Logger } from "./action";
import { getProvider } from "./network";

const GAS_CAP_ENV = "NONCE_QUEUE_MAX_GAS_PRICE_GWEI_CHAIN_1";
const PRIORITY_CAP_ENV = "NONCE_QUEUE_MAX_PRIORITY_FEE_GWEI_CHAIN_1";
const MIN_PRIORITY_FEE = ethers.utils.parseUnits("0.1", "gwei");
export const DEFAULT_MAX_GAS_PRICE_GWEI = 2;

export async function mainnetGasPriceOverrides(
  maxGasPrice: number,
  log: Logger
): Promise<
  { maxFeePerGas: BigNumber; maxPriorityFeePerGas: BigNumber } | undefined
> {
  if (!Number.isSafeInteger(maxGasPrice) || maxGasPrice <= 0) {
    throw new Error("--max-gas-price must be a positive whole number in gwei");
  }

  const runnerCap = Number(process.env[GAS_CAP_ENV]);
  const capGwei =
    Number.isInteger(runnerCap) && runnerCap > 0
      ? Math.min(runnerCap, maxGasPrice)
      : maxGasPrice;
  const cap = ethers.utils.parseUnits(String(capGwei), "gwei");

  const provider = getProvider();
  const { baseFeePerGas: baseFee } = await provider.getBlock("latest");
  if (baseFee == null) throw new Error("Mainnet block is missing its base fee");

  // Ethers v5 getFeeData() hardcodes a 1.5 gwei tip. Use the RPC quote.
  const quotedTip = BigNumber.from(
    await provider.send("eth_maxPriorityFeePerGas", []).catch(async () => {
      return (await provider.getGasPrice()).sub(baseFee);
    })
  );
  let tip = quotedTip.gte(MIN_PRIORITY_FEE) ? quotedTip : MIN_PRIORITY_FEE;
  const priorityCap = Number(process.env[PRIORITY_CAP_ENV]);
  if (
    priorityCap > 0 &&
    priorityCap < Number(ethers.utils.formatUnits(tip, "gwei"))
  ) {
    tip = BigNumber.from(Math.max(1, Math.round(priorityCap * 1e9)));
  }

  const estimatedPrice = baseFee.add(tip);
  if (estimatedPrice.gt(cap)) {
    log.info(
      `Skipping transaction: estimated gas price ${ethers.utils.formatUnits(
        estimatedPrice,
        "gwei"
      )} gwei exceeds the ${capGwei} gwei limit`
    );
    return;
  }

  // Talos runs each action in its own process. The queue reads this cap on
  // each send, including retries, while the explicit fees cap the first send.
  process.env[GAS_CAP_ENV] = String(capGwei);
  const maxFee = baseFee.mul(2).add(tip);
  return {
    maxFeePerGas: maxFee.lte(cap) ? maxFee : cap,
    maxPriorityFeePerGas: tip,
  };
}
