const assert = require("node:assert/strict");
const { utils } = require("ethers");

const taskPath = require.resolve("../autoWithdrawal");
const dependencies = {
  contracts: require.resolve("../lib/contracts"),
  signers: require.resolve("../../utils/signers"),
  logger: require.resolve("../../utils/txLogger"),
};

describe("OUSD auto withdrawal action", () => {
  let saved;
  let originalLog;
  let lines;
  let resolutions;
  let calls;
  let task;

  beforeEach(() => {
    saved = new Map();
    lines = [];
    resolutions = [];
    calls = [];
    originalLog = console.log;
    console.log = (...args) => lines.push(args.join(" "));
    let reads = 0;
    const module = {
      address: "0x0000000000000000000000000000000000000011",
      asset: async () => "0x0000000000000000000000000000000000000022",
      strategy: async () => "0x0000000000000000000000000000000000000033",
      liquidityShortfall: async () =>
        utils.parseUnits(reads++ ? "0" : "50000", 6),
      targetBuffer: async () => utils.parseUnits("56551", 6),
      connect: () => module,
      fundWithdrawals: async (options) => {
        calls.push(options);
        return {};
      },
    };
    const mocks = {
      contracts: {
        getContractAt: async (name, address) => {
          resolutions.push({ name, address });
          return name === "AutoWithdrawalModule"
            ? module
            : { decimals: async () => 6, symbol: async () => "USDC" };
        },
      },
      signers: {
        getSigner: async () => ({ getAddress: async () => module.address }),
      },
      logger: { logTxDetails: async () => ({ events: [] }) },
    };
    for (const [key, path] of Object.entries(dependencies)) {
      saved.set(path, require.cache[path]);
      require.cache[path] = {
        id: path,
        filename: path,
        loaded: true,
        exports: mocks[key],
      };
    }
    delete require.cache[taskPath];
    task = require(taskPath);
  });

  afterEach(() => {
    console.log = originalLog;
    delete require.cache[taskPath];
    for (const [path, value] of saved) {
      if (value) require.cache[path] = value;
      else delete require.cache[path];
    }
  });

  it("uses the descriptor address with the curated module ABI and reports buffer deficits", async () => {
    await task.fundWithdrawals({ gasLimit: 4000000 });
    assert.deepEqual(resolutions[0], {
      name: "AutoWithdrawalModule",
      address: require("../../deployments/mainnet/AutoWithdrawalModule.json")
        .address,
    });
    assert.deepEqual(calls, [{ gasLimit: 4000000 }]);
    assert(
      lines.some((line) => line.includes("Target idle buffer  : 56551.0 USDC"))
    );
    assert(
      lines.some((line) => line.includes("Liquidity shortfall : 50000.0 USDC"))
    );
    assert(
      lines.some((line) => line.includes("Remaining shortfall : 0.0 USDC"))
    );
  });

  it("respects an explicit replacement module address", async () => {
    const module = "0x0000000000000000000000000000000000000044";
    await task.fundWithdrawals({ module });
    assert.equal(resolutions[0].address, module);
    assert.deepEqual(calls, [{}]);
  });

  it("rejects invalid module addresses before sending a transaction", async () => {
    await assert.rejects(
      task.fundWithdrawals({ module: "invalid" }),
      /Invalid module address/
    );
    assert.equal(calls.length, 0);
  });

  it("ships the buffer views and funding call in the curated ABI", () => {
    const abi = new utils.Interface(
      require("../../abi/AutoWithdrawalModule.json")
    );
    assert.equal(abi.getFunction("targetBuffer").stateMutability, "view");
    assert.equal(abi.getFunction("liquidityShortfall").stateMutability, "view");
    assert.equal(abi.getFunction("fundWithdrawals").inputs.length, 0);
  });
});
