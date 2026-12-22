const assert = require("node:assert/strict");
const { BigNumber, VoidSigner, constants, utils } = require("ethers");
const { registry } = require("../lib/action");
const { parseCli, coerceActionParams } = require("../lib/command");
const { initNetwork, setSigner } = require("../lib/network");
const { hoodi } = require("../../utils/addresses");
const {
  address: vault,
} = require("../../deployments/hoodi/OETHVaultProxy.json");
const { address: token } = require("../../deployments/hoodi/OETHProxy.json");
const {
  address: strategy,
} = require("../../deployments/hoodi/CompoundingStakingStrategyProxy.json");
require("../actions/depositToHoodiStakingStrategy");
require("../actions/withdrawFromHoodiStakingStrategy");

const abi = new utils.Interface([
  ...require("../../abi/IVault.json"),
  "function vaultAddress() view returns (address)",
]);
const deposit = registry.get("depositToHoodiStakingStrategy");
const withdraw = registry.get("withdrawFromHoodiStakingStrategy");

describe("Hoodi Vault and staking strategy transfers", () => {
  const previousRpc = process.env.HOODI_PROVIDER_URL;
  let signer, views, simulations, sent;

  before(() => {
    process.env.HOODI_PROVIDER_URL = "http://127.0.0.1:1";
    initNetwork("hoodi");
  });
  after(() => {
    setSigner(undefined);
    if (previousRpc === undefined) delete process.env.HOODI_PROVIDER_URL;
    else process.env.HOODI_PROVIDER_URL = previousRpc;
  });

  beforeEach(() => {
    signer = new VoidSigner(hoodi.validatorRegistrator);
    setSigner(signer);
    views = {
      governor: [constants.AddressZero],
      strategistAddr: [signer.address],
      asset: [hoodi.WETH],
      oToken: [token],
      vaultAddress: [vault],
      strategies: [[true, 0]],
    };
    simulations = [];
    sent = [];
    signer.call = async (tx) => {
      const { name } = abi.parseTransaction(tx);
      assert.equal(tx.to, name === "vaultAddress" ? strategy : vault);
      if (views[name]) return abi.encodeFunctionResult(name, views[name]);
      simulations.push(tx.data);
      return "0x";
    };
    signer.sendTransaction = async (tx) => {
      assert.equal(tx.to, vault);
      sent.push(tx.data);
      return {
        wait: async () => ({ status: 1, logs: [], gasUsed: BigNumber.from(1) }),
      };
    };
  });

  function run(entry, args) {
    return entry.config.run({
      signer,
      chainId: 560048,
      args,
      log: { info() {} },
    });
  }

  for (const [entry, method] of [
    [deposit, "depositToStrategy"],
    [withdraw, "withdrawFromStrategy"],
  ]) {
    it(`simulates then sends the exact Hoodi ${method} call`, async () => {
      assert.deepEqual(entry.config.chains, [560048]);
      const amount = entry.params.find((param) => param.name === "amount");
      assert.equal(amount.type, "string");
      assert.equal(amount.isOptional, false);
      await run(entry, { amount: "40.000000000000000001" });
      const expected = abi.encodeFunctionData(method, [
        strategy,
        [hoodi.WETH],
        ["40000000000000000001"],
      ]);
      assert.deepEqual(simulations, [expected]);
      assert.deepEqual(sent, [expected]);
    });

    it(`allows the governor to dry-run ${method} without sending`, async () => {
      views.strategistAddr = [constants.AddressZero];
      views.governor = [signer.address];
      for (const options of [
        ["--dryrun"],
        ["--dryrun", "true"],
        ["--dryrun=true"],
      ]) {
        const { flags } = parseCli([
          entry.config.name,
          "--network=hoodi",
          "--amount=0.5",
          ...options,
        ]);
        await run(entry, coerceActionParams(entry.params, flags));
      }
      assert.equal(simulations.length, 3);
      assert.deepEqual(sent, []);
    });

    it(`rejects ambiguous CLI options before ${method}`, () => {
      for (const options of [
        ["--dryrun", "1"],
        ["--dryrun=True"],
        ["--dryrun="],
        ["--dry-run"],
        ["--dryrun", "--dryrun=false"],
        ["--network=mainnet"],
        ["--amount", "50"],
        ["--dryrun=true", "extra"],
      ]) {
        assert.throws(() => {
          const { flags } = parseCli([
            entry.config.name,
            "--network",
            "hoodi",
            "--amount",
            "1",
            ...options,
          ]);
          coerceActionParams(entry.params, flags);
        }, /must be true or false|Unknown option|repeated|Unexpected positional/);
      }
    });

    it(`does not send when the ${method} simulation fails`, async () => {
      const call = signer.call;
      signer.call = async (tx) => {
        if (abi.parseTransaction(tx).name === method) {
          throw new Error("Vault simulation reverted");
        }
        return call(tx);
      };
      await assert.rejects(
        run(entry, { amount: "1" }),
        /Vault simulation reverted/
      );
      assert.deepEqual(sent, []);
    });
  }

  it("rejects missing, zero, malformed and sub-wei amounts", async () => {
    for (const amount of [
      undefined,
      "0",
      "-1",
      "1e3",
      "0.0000000000000000001",
    ]) {
      await assert.rejects(
        run(deposit, { amount }),
        /--amount|fractional component/
      );
    }
    assert.deepEqual(sent, []);
  });

  it("rejects an unauthorized signer or mismatched strategy before simulation", async () => {
    views.strategistAddr = [constants.AddressZero];
    await assert.rejects(
      run(deposit, { amount: "1" }),
      /governor or strategist/
    );
    views.strategistAddr = [signer.address];
    views.vaultAddress = [constants.AddressZero];
    await assert.rejects(run(withdraw, { amount: "1" }), /staking strategy/);
    assert.deepEqual(simulations, []);
    assert.deepEqual(sent, []);
  });
});
