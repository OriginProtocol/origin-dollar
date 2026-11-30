const { constants } = require("ethers");
const { formatUnits } = require("ethers/lib/utils");

const { getContractAt } = require("./lib/contracts");
const { getSigner } = require("../utils/signers");
const { logTxDetails } = require("../utils/txLogger");
const { ethereumAddress } = require("../utils/regex");

const log = require("../utils/logger")("task:autoWithdrawal");

async function resolveAutoWithdrawalModule(moduleAddress) {
  if (moduleAddress) {
    if (!moduleAddress.match(ethereumAddress)) {
      throw new Error(`Invalid module address: ${moduleAddress}`);
    }

    return await getContractAt("AutoWithdrawalModule", moduleAddress);
  }

  // Descriptors supply addresses; the curated ABI also includes buffer views.
  const {
    address,
  } = require("../deployments/mainnet/AutoWithdrawalModule.json");
  return await getContractAt("AutoWithdrawalModule", address);
}

async function fundWithdrawals({ gasLimit, module, bufferThreshold = 100 }) {
  if (
    !Number.isInteger(bufferThreshold) ||
    bufferThreshold < 1 ||
    bufferThreshold > 10000
  ) {
    throw new Error("bufferThreshold must be an integer between 1 and 10000");
  }
  const signer = await getSigner();
  const signerAddress = await signer.getAddress();
  const autoWithdrawalModule = await resolveAutoWithdrawalModule(module);

  const safeAddress = await autoWithdrawalModule.safeContract();
  const safe = await getContractAt(
    ["function isModuleEnabled(address module) view returns (bool)"],
    safeAddress
  );
  if (!(await safe.isModuleEnabled(autoWithdrawalModule.address))) {
    throw new Error(
      `AutoWithdrawalModule ${autoWithdrawalModule.address} is not enabled on Safe ${safeAddress}. Enable the replacement module before resuming otokenOusdAutoWithdrawal.`
    );
  }

  const assetAddress = await autoWithdrawalModule.asset();
  const asset = await getContractAt("IBasicToken", assetAddress);
  const assetDecimals = await asset.decimals();
  const assetSymbol = await asset.symbol();
  const strategy = await autoWithdrawalModule.strategy();
  const shortfallBefore = await autoWithdrawalModule.liquidityShortfall();
  const targetBuffer = await autoWithdrawalModule.targetBuffer();

  log(
    `Calling fundWithdrawals(includeBuffer) on AutoWithdrawalModule ${autoWithdrawalModule.address} from ${signerAddress}`
  );
  console.log(`Module              : ${autoWithdrawalModule.address}`);
  console.log(`Strategy            : ${strategy}`);
  console.log(`Asset               : ${assetSymbol} (${assetAddress})`);
  console.log(
    `Liquidity shortfall : ${formatUnits(
      shortfallBefore,
      assetDecimals
    )} ${assetSymbol}, ${shortfallBefore} wei`
  );

  console.log(
    `Target idle buffer  : ${formatUnits(
      targetBuffer,
      assetDecimals
    )} ${assetSymbol}`
  );

  const minBufferTopUp = targetBuffer.mul(bufferThreshold).add(9999).div(10000);
  const queueDeficit = shortfallBefore.gt(targetBuffer)
    ? shortfallBefore.sub(targetBuffer)
    : constants.Zero;
  const bufferDeficit = shortfallBefore.lt(targetBuffer)
    ? shortfallBefore
    : targetBuffer;
  const needsQueueFunding = !queueDeficit.isZero();
  console.log(
    `Buffer threshold    : ${formatUnits(
      minBufferTopUp,
      assetDecimals
    )} ${assetSymbol} (${bufferThreshold} bps of target)`
  );

  const txOptions = {};
  if (gasLimit !== undefined) {
    if (gasLimit <= 0) {
      throw new Error("Gas limit must be greater than zero");
    }

    txOptions.gasLimit = gasLimit;
    console.log(`Gas limit           : ${gasLimit}`);
  }

  if (shortfallBefore.isZero()) {
    console.log("Queue and buffer are fully funded; skipping transaction");
    return;
  }

  if (!needsQueueFunding) {
    if (bufferDeficit.lt(minBufferTopUp)) {
      console.log(
        "Buffer deficit is below the threshold; skipping transaction"
      );
      return;
    }
    const strategyContract = await getContractAt("IStrategy", strategy);
    const strategyBalance = await strategyContract.checkBalance(assetAddress);
    const cappedAmount = bufferDeficit.lt(strategyBalance)
      ? bufferDeficit
      : strategyBalance;
    if (cappedAmount.lt(minBufferTopUp)) {
      console.log(
        "Strategy-capped buffer withdrawal is below the threshold; skipping transaction"
      );
      return;
    }
  }

  const moduleWithSigner = autoWithdrawalModule.connect(signer);
  let includeBuffer;
  for (const candidate of needsQueueFunding ? [true, false] : [true]) {
    const mode = candidate ? "queue and buffer" : "queue only";
    try {
      const success = await moduleWithSigner.callStatic.fundWithdrawals(
        candidate,
        txOptions
      );
      if (success) {
        includeBuffer = candidate;
        console.log(`Funding mode        : ${mode}`);
        break;
      }
      console.log(`Simulation failed   : ${mode} (withdrawal unavailable)`);
    } catch (error) {
      console.log(
        `Simulation failed   : ${mode} (${error.reason || error.message})`
      );
    }
  }

  if (includeBuffer === undefined) {
    console.log("No funding simulation succeeded; skipping transaction");
    return;
  }

  const tx = await moduleWithSigner.fundWithdrawals(includeBuffer, txOptions);
  const receipt = await logTxDetails(tx, "fundWithdrawals");
  const shortfallAfter = await autoWithdrawalModule.liquidityShortfall();

  console.log(
    `Remaining shortfall : ${formatUnits(
      shortfallAfter,
      assetDecimals
    )} ${assetSymbol}, ${shortfallAfter} wei`
  );

  const relevantEvents = (receipt.events || []).filter((event) =>
    [
      "LiquidityWithdrawn",
      "InsufficientStrategyLiquidity",
      "WithdrawalFailed",
    ].includes(event.event)
  );

  for (const event of relevantEvents) {
    console.log(`${event.event}:`, event.args);
  }
}

module.exports = {
  fundWithdrawals,
};
