import { getAddress } from "ethers/lib/utils";
import addresses from "../../utils/addresses";
import * as vaultTasks from "../vault";
import { type ActionContext, type ParamBuilder, types } from "./action";
import { getContract, getContractAt } from "./contracts";
import { parseUnsignedValue } from "./vaultStrategyMoves";

export function strategyMoveParams(t: ParamBuilder) {
  t.addParam(
    "amount",
    "Positive amount in WETH, e.g. 40 or 0.5",
    undefined,
    types.string
  );
  t.addFlag("dryrun", "Simulate without broadcasting");
}

export async function moveHoodiWeth(
  { signer, args, log }: ActionContext,
  method: "depositToStrategy" | "withdrawFromStrategy"
) {
  const amount = parseUnsignedValue(args.amount, "--amount");
  if (amount.isZero()) throw new Error("--amount must be greater than zero");

  const [vaultProxy, strategyProxy, token] = await Promise.all([
    getContract("OETHVaultProxy"),
    getContract("CompoundingStakingStrategyProxy"),
    getContract("OETHProxy"),
  ]);
  const vault = (await getContractAt("IVault", vaultProxy.address)).connect(
    signer
  );
  const strategy = await getContractAt(
    ["function vaultAddress() view returns (address)"],
    strategyProxy.address
  );
  const [account, governor, strategist, asset, oToken, strategyVault, status] =
    await Promise.all([
      signer.getAddress(),
      vault.governor(),
      vault.strategistAddr(),
      vault.asset(),
      vault.oToken(),
      strategy.vaultAddress(),
      vault.strategies(strategy.address),
    ]);
  if (![governor, strategist].includes(getAddress(account))) {
    throw new Error(
      `Hoodi signer ${account} must be the Vault governor or strategist`
    );
  }
  if (asset !== addresses.hoodi.WETH || oToken !== token.address) {
    throw new Error("Hoodi Vault asset or OETH token mismatch");
  }
  if (strategyVault !== vault.address || !status.isSupported) {
    throw new Error(
      "Hoodi staking strategy must belong to and be approved by the Vault"
    );
  }

  log.info(
    `${method} ${args.amount} WETH, Vault ${vault.address}, strategy ${strategy.address}`
  );
  const tx = await vaultTasks[method]({
    vault,
    strategy: strategy.address,
    assetAddresses: [asset],
    amountUnits: [amount],
    preflight: true,
    dryrun: args.dryrun,
  });
  log.info(
    args.dryrun ? "Dry run succeeded" : `${method} confirmed in ${tx.hash}`
  );
}
