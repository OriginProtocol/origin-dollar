const { expect } = require("chai");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const ts = require("typescript");

const GOVERNOR = "0x000000000000000000000000000000000000cafe";
const OTHER = "0x00000000000000000000000000000000000a11ce";
const ZERO = "0x0000000000000000000000000000000000000000";
const ACTIVATION = 1797361944;
const IMPLEMENTATION = "0x00000000000000000000000000000000000001aa";

function loadAction() {
  let activeImplementation = "old-implementation";
  let activeRouter = "old-router";
  const upgrades = [];
  const strategy = {
    address: "strategy-proxy",
    governor: async () => GOVERNOR,
    vaultAddress: async () => "vault",
    platformAddress: async () => ZERO,
    implementation: async () => activeImplementation,
    BEACON_PROOFS: async () => activeRouter,
    connect: () => strategy,
    upgradeToAndCall: async (implementation, data) => {
      expect(data).to.equal(
        require("ethers")
          .ethers.utils.id("assertNoPendingDeposits()")
          .slice(0, 10)
      );
      upgrades.push(implementation);
      activeImplementation = implementation;
      activeRouter = "router";
      return {};
    },
  };
  const candidate = {
    address: IMPLEMENTATION,
    vaultAddress: async () => "vault",
    platformAddress: async () => ZERO,
    BEACON_PROOFS: async () => "router",
  };
  const router = {
    address: "router",
    GLAMSTERDAM_ACTIVATION_TIMESTAMP: async () => ({
      eq: (value) => value === ACTIVATION,
    }),
    LEGACY_BEACON_PROOFS: async () => "legacy",
    GLOAS_BEACON_PROOFS: async () => "gloas",
    verifierForTimestamp: async (timestamp) => {
      if (timestamp <= ACTIVATION) return "legacy";
      if (timestamp < ACTIVATION + 384)
        throw new Error("Gloas transition delay");
      return "gloas";
    },
  };
  const byName = {
    CompoundingStakingStrategyProxy: strategy,
    CompoundingStakingStrategy: candidate,
    BeaconProofsForkRouter: router,
    BeaconProofs: { address: "legacy" },
    OETHVaultProxy: { address: "vault" },
  };
  const source = fs.readFileSync(
    path.join(__dirname, "../actions/upgradeHoodiBeaconProofRouter.ts"),
    "utf8"
  );
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS },
  }).outputText;
  let action;
  vm.runInNewContext(js, {
    exports: {},
    require: (name) => {
      if (name === "ethers") return require("ethers");
      if (name === "../lib/action")
        return {
          action: (a) => {
            action = a;
          },
          types: { string: { name: "string" } },
        };
      if (name === "../lib/contracts") {
        return {
          getContract: async (name) => byName[name],
          getContractAt: async (_, address) =>
            Object.values(byName).find((c) => c.address === address),
        };
      }
      if (name === "../../utils/txLogger")
        return { logTxDetails: async () => {} };
      throw new Error(name);
    },
  });
  return { action, upgrades, candidate, router };
}

const context = {
  signer: { getAddress: async () => GOVERNOR },
  args: { implementation: IMPLEMENTATION },
  log: { info() {} },
};

async function expectFailure(action, ctx, message) {
  let error;
  try {
    await action.run(ctx);
  } catch (e) {
    error = e;
  }
  expect(error.message).to.include(message);
}

describe("Hoodi fork router upgrade", () => {
  it("uses the governor to upgrade the given implementation once", async () => {
    const { action, upgrades } = loadAction();
    expect(action.chains).to.deep.equal([560048]);
    await action.run(context);
    await action.run(context);
    expect(upgrades).to.deep.equal([IMPLEMENTATION]);
  });

  it("requires the implementation flag", () => {
    const { action } = loadAction();
    const params = [];
    action.params({
      addParam: (...p) => params.push(p),
      addOptionalParam: (...p) => params.push(p),
    });
    expect(params.map(([name]) => name)).to.deep.equal(["implementation"]);
    expect(params[0][2]).to.equal(undefined);
  });

  it("rejects an invalid implementation address", async () => {
    const { action, upgrades } = loadAction();
    await expectFailure(
      action,
      { ...context, args: { implementation: "implementation" } },
      "Invalid implementation address"
    );
    expect(upgrades).to.deep.equal([]);
  });

  it("rejects a router whose Gloas verifier is the legacy verifier", async () => {
    const { action, upgrades, router } = loadAction();
    router.GLOAS_BEACON_PROOFS = async () => "legacy";
    await expectFailure(
      action,
      context,
      "Unexpected Hoodi proof router configuration"
    );
    expect(upgrades).to.deep.equal([]);
  });

  it("rejects a signer that is not the governor", async () => {
    const { action, upgrades } = loadAction();
    await expectFailure(
      action,
      { ...context, signer: { getAddress: async () => OTHER } },
      "not the strategy governor"
    );
    expect(upgrades).to.deep.equal([]);
  });

  it("rejects an implementation wired to a different vault", async () => {
    const { action, upgrades, candidate } = loadAction();
    candidate.vaultAddress = async () => "other-vault";
    await expectFailure(
      action,
      context,
      "Unexpected Hoodi strategy configuration"
    );
    expect(upgrades).to.deep.equal([]);
  });

  it("rejects a router that switches to Gloas before activation", async () => {
    const { action, upgrades, router } = loadAction();
    router.verifierForTimestamp = async (timestamp) =>
      timestamp === 0 ? "legacy" : "gloas";
    await expectFailure(
      action,
      context,
      "Unexpected Hoodi proof router configuration"
    );
    expect(upgrades).to.deep.equal([]);
  });

  it("rejects a router without the transition delay", async () => {
    const { action, upgrades, router } = loadAction();
    router.verifierForTimestamp = async (timestamp) =>
      timestamp <= ACTIVATION ? "legacy" : "gloas";
    await expectFailure(
      action,
      context,
      "Unexpected Hoodi proof router configuration"
    );
    expect(upgrades).to.deep.equal([]);
  });

  it("rejects an incorrect fork activation timestamp", async () => {
    const { action, upgrades, router } = loadAction();
    router.GLAMSTERDAM_ACTIVATION_TIMESTAMP = async () => ({ eq: () => false });
    await expectFailure(
      action,
      context,
      "Unexpected Hoodi proof router configuration"
    );
    expect(upgrades).to.deep.equal([]);
  });
});
