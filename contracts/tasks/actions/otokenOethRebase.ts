import { action, types } from "../lib/action";
import { getContract, getContractAt } from "../lib/contracts";
import { mainnetGasPriceOverrides } from "../lib/mainnetGasPrice";
import { logTxDetails } from "../../utils/txLogger";

const GAS_MULTIPLIER = 1.1;

action({
  name: "otokenOethRebase",
  description: "Allocate idle OETH assets and rebase OETH on mainnet",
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
    const oethVaultProxy = await getContract("OETHVaultProxy");
    const oethVault = await getContractAt("IVault", oethVaultProxy.address);
    const oethVaultWithSigner = oethVault.connect(signer);

    log.info("Estimating gas for OETH allocation");
    const allocateGas = await oethVaultWithSigner.estimateGas.allocate();
    const allocateGasLimit = allocateGas
      .mul(Math.floor(GAS_MULTIPLIER * 100))
      .div(100);
    const allocateFees = await mainnetGasPriceOverrides(args.maxGasPrice, log);
    if (!allocateFees) return;

    const allocateTx = await oethVaultWithSigner.allocate({
      ...allocateFees,
      gasLimit: allocateGasLimit,
    });
    await logTxDetails(
      allocateTx,
      `allocate (gasLimit: ${allocateGasLimit.toString()})`
    );

    log.info("Estimating gas for OETH rebase");
    const gas = await oethVaultWithSigner.estimateGas.rebase();
    const gasLimit = gas.mul(Math.floor(GAS_MULTIPLIER * 100)).div(100);
    const rebaseFees = await mainnetGasPriceOverrides(args.maxGasPrice, log);
    if (!rebaseFees) return;

    const tx = await oethVaultWithSigner.rebase({ ...rebaseFees, gasLimit });
    await logTxDetails(tx, `rebase (gasLimit: ${gasLimit.toString()})`);
  },
});
