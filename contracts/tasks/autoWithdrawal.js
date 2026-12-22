const { formatUnits } = require("ethers/lib/utils");

const { getContract, getContractAt } = require("./lib/contracts");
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

  return await getContract("AutoWithdrawalModule");
}

async function fundWithdrawals({
  gasLimit,
  module,
  signer: taskSigner,
  getTxOverrides,
}) {
  const signer = taskSigner || (await getSigner());
  const autoWithdrawalModule = await resolveAutoWithdrawalModule(module);
  const shortfallBefore = await autoWithdrawalModule.pendingShortfall();
  if (shortfallBefore.isZero()) {
    console.log(
      "Skipping fundWithdrawals because the pending shortfall is zero"
    );
    return;
  }

  const txOverrides = getTxOverrides ? await getTxOverrides() : {};
  if (!txOverrides) return;

  const assetAddress = await autoWithdrawalModule.asset();
  const asset = await getContractAt("IBasicToken", assetAddress);
  const assetDecimals = await asset.decimals();
  const assetSymbol = await asset.symbol();
  const shortfall = formatUnits(shortfallBefore, assetDecimals);
  const signerAddress = await signer.getAddress();
  const strategy = await autoWithdrawalModule.strategy();
  log(
    `Calling fundWithdrawals() on AutoWithdrawalModule ${autoWithdrawalModule.address} from ${signerAddress}`
  );
  console.log(`Module              : ${autoWithdrawalModule.address}`);
  console.log(`Strategy            : ${strategy}`);
  console.log(`Asset               : ${assetSymbol} (${assetAddress})`);
  console.log(
    `Pending shortfall   : ${shortfall} ${assetSymbol}, ${shortfallBefore} wei`
  );

  const txOptions = { ...txOverrides };
  if (gasLimit !== undefined) {
    if (gasLimit <= 0) {
      throw new Error("Gas limit must be greater than zero");
    }

    txOptions.gasLimit = gasLimit;
    console.log(`Gas limit           : ${gasLimit}`);
  }

  const tx = await autoWithdrawalModule
    .connect(signer)
    .fundWithdrawals(txOptions);
  const receipt = await logTxDetails(tx, "fundWithdrawals");
  const shortfallAfter = await autoWithdrawalModule.pendingShortfall();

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
