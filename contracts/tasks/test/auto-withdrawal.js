const assert = require("node:assert/strict");
const { utils } = require("ethers");

const usdc = (value) => utils.parseUnits(value, 6);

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
  let simulations;
  let simulationResults;
  let state;
  let task;

  beforeEach(() => {
    saved = new Map();
    lines = [];
    resolutions = [];
    calls = [];
    simulations = [];
    simulationResults = [true];
    state = {
      shortfall: usdc("50000"),
      targetBuffer: usdc("56551"),
      strategyBalance: usdc("1000000"),
      moduleEnabled: true,
      activationError: undefined,
      activationChecks: [],
      bufferReads: 0,
    };
    originalLog = console.log;
    console.log = (...args) => lines.push(args.join(" "));
    let reads = 0;
    const module = {
      address: "0x0000000000000000000000000000000000000011",
      safeContract: async () => "0x0000000000000000000000000000000000000055",
      asset: async () => "0x0000000000000000000000000000000000000022",
      strategy: async () => "0x0000000000000000000000000000000000000033",
      liquidityShortfall: async () => {
        state.bufferReads++;
        return reads++ ? usdc("0") : state.shortfall;
      },
      targetBuffer: async () => {
        state.bufferReads++;
        return state.targetBuffer;
      },
      connect: () => module,
      callStatic: {
        fundWithdrawals: async (includeBuffer, options) => {
          simulations.push({ includeBuffer, options });
          const result = simulationResults.shift();
          if (result instanceof Error) throw result;
          return result;
        },
      },
      fundWithdrawals: async (includeBuffer, options) => {
        calls.push({ includeBuffer, options });
        return {};
      },
    };
    const mocks = {
      contracts: {
        getContractAt: async (name, address) => {
          resolutions.push({ name, address });
          if (name === "AutoWithdrawalModule") return module;
          if (Array.isArray(name)) {
            assert.deepEqual(name, [
              "function isModuleEnabled(address module) view returns (bool)",
            ]);
            assert.equal(address, await module.safeContract());
            return {
              isModuleEnabled: async (moduleAddress) => {
                state.activationChecks.push(moduleAddress);
                if (state.activationError) throw state.activationError;
                return state.moduleEnabled;
              },
            };
          }
          if (name === "IStrategy") {
            return {
              checkBalance: async (asset) => {
                assert.equal(asset, await module.asset());
                return state.strategyBalance;
              },
            };
          }
          return { decimals: async () => 6, symbol: async () => "USDC" };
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
    assert.deepEqual(simulations, [
      { includeBuffer: true, options: { gasLimit: 4000000 } },
    ]);
    assert.deepEqual(calls, [
      { includeBuffer: true, options: { gasLimit: 4000000 } },
    ]);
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

  it("checks activation on the module's own Safe before reading buffer views", async () => {
    await task.fundWithdrawals({});
    assert.deepEqual(state.activationChecks, [
      "0x0000000000000000000000000000000000000011",
    ]);
    assert.equal(
      resolutions[1].address,
      "0x0000000000000000000000000000000000000055"
    );
    assert.equal(calls.length, 1);
  });

  it("fails clearly when the module is disabled without reading new views or simulating", async () => {
    state.moduleEnabled = false;
    await assert.rejects(task.fundWithdrawals({}), (error) => {
      assert.match(
        error.message,
        /AutoWithdrawalModule 0x0000000000000000000000000000000000000011 is not enabled on Safe 0x0000000000000000000000000000000000000055/
      );
      assert.match(
        error.message,
        /Enable the replacement module before resuming otokenOusdAutoWithdrawal/
      );
      return true;
    });
    assert.equal(state.bufferReads, 0);
    assert.equal(resolutions.length, 2);
    assert.equal(simulations.length, 0);
    assert.equal(calls.length, 0);
  });

  it("propagates an activation-check failure without reading buffer views or sending", async () => {
    state.activationError = new Error("Safe RPC unavailable");
    await assert.rejects(task.fundWithdrawals({}), /Safe RPC unavailable/);
    assert.equal(state.bufferReads, 0);
    assert.equal(simulations.length, 0);
    assert.equal(calls.length, 0);
  });

  it("respects an explicit replacement module address", async () => {
    const module = "0x0000000000000000000000000000000000000044";
    await task.fundWithdrawals({ module });
    assert.equal(resolutions[0].address, module);
    assert.deepEqual(calls, [{ includeBuffer: true, options: {} }]);
  });

  it("rejects invalid module addresses before sending a transaction", async () => {
    await assert.rejects(
      task.fundWithdrawals({ module: "invalid" }),
      /Invalid module address/
    );
    assert.equal(calls.length, 0);
  });

  for (const failure of [
    false,
    new Error("Insufficient available liquidity"),
  ]) {
    it(`falls back to one queue-only transaction when combined simulation ${
      failure === false ? "returns false" : "reverts"
    }`, async () => {
      state.shortfall = state.targetBuffer.add(usdc("50000"));
      simulationResults = [failure, true];
      await task.fundWithdrawals({ gasLimit: 4000000 });
      assert.deepEqual(simulations, [
        { includeBuffer: true, options: { gasLimit: 4000000 } },
        { includeBuffer: false, options: { gasLimit: 4000000 } },
      ]);
      assert.deepEqual(calls, [
        { includeBuffer: false, options: { gasLimit: 4000000 } },
      ]);
    });
  }

  for (const results of [
    [false, false],
    [new Error("combined failed"), new Error("queue failed")],
    [false, new Error("queue failed")],
  ]) {
    it(`sends no transaction when both simulations fail (${results
      .map((r) => (r === false ? "false" : "revert"))
      .join(", ")})`, async () => {
      state.shortfall = state.targetBuffer.add(usdc("50000"));
      simulationResults = results;
      await task.fundWithdrawals({});
      assert.deepEqual(
        simulations.map((s) => s.includeBuffer),
        [true, false]
      );
      assert.equal(calls.length, 0);
      assert(lines.some((line) => line.includes("skipping transaction")));
    });
  }

  it("does not try another transaction when broadcasting fails", async () => {
    // A failed broadcast is not a simulation failure and must not trigger a second send.
    const taskModule = await require("../lib/contracts").getContractAt(
      "AutoWithdrawalModule",
      "unused"
    );
    taskModule.fundWithdrawals = async () => {
      calls.push(true);
      throw new Error("broadcast failed");
    };
    await assert.rejects(task.fundWithdrawals({}), /broadcast failed/);
    assert.equal(simulations.length, 1);
    assert.equal(calls.length, 1);
  });

  it("uses the default 1% of target threshold for direct handler calls", async () => {
    state.shortfall = usdc("565.50");
    await task.fundWithdrawals({});
    assert.equal(simulations.length, 0);
    assert.equal(calls.length, 0);
    assert(
      lines.some((line) =>
        line.includes("Buffer threshold    : 565.51 USDC (100 bps of target)")
      )
    );
    assert(
      lines.some((line) =>
        line.includes("Buffer deficit is below the threshold")
      )
    );
    assert(!resolutions.some((r) => r.name === "IStrategy"));
  });

  for (const gap of ["565.51", "565.52"]) {
    it(`tops up a buffer deficit of ${gap} USDC at or above the threshold`, async () => {
      state.shortfall = usdc(gap);
      await task.fundWithdrawals({});
      assert.deepEqual(simulations, [{ includeBuffer: true, options: {} }]);
      assert.deepEqual(calls, [{ includeBuffer: true, options: {} }]);
    });
  }

  for (const [gap, expectedCalls] of [
    ["0.000001", 0],
    ["0.000002", 1],
  ]) {
    it(`rounds a fractional base-unit minimum up for a ${gap} USDC gap`, async () => {
      state.targetBuffer = usdc("0.000101");
      state.shortfall = usdc(gap);
      await task.fundWithdrawals({});
      assert.equal(calls.length, expectedCalls);
      assert.equal(simulations.length, expectedCalls);
      assert(
        lines.some((line) =>
          line.includes("Buffer threshold    : 0.000002 USDC")
        )
      );
    });
  }

  for (const [bps, gap, expectedCalls] of [
    [1, "5.655099", 0],
    [1, "5.6551", 1],
    [500, "2827.54", 0],
    [500, "2827.55", 1],
    [10000, "56550.99", 0],
    [10000, "56551", 1],
  ]) {
    it(`applies a configurable ${bps} bps minimum to a ${gap} USDC gap`, async () => {
      state.shortfall = usdc(gap);
      await task.fundWithdrawals({ bufferThreshold: bps });
      assert.equal(calls.length, expectedCalls);
      assert.equal(simulations.length, expectedCalls);
    });
  }

  for (const [balance, expectedCalls] of [
    ["565.509999", 0],
    ["565.51", 1],
    ["0", 0],
  ]) {
    it(`checks the capped buffer withdrawal with ${balance} USDC in the strategy`, async () => {
      state.strategyBalance = usdc(balance);
      await task.fundWithdrawals({});
      assert.equal(calls.length, expectedCalls);
      assert.equal(simulations.length, expectedCalls);
      if (!expectedCalls)
        assert(
          lines.some((line) =>
            line.includes(
              "Strategy-capped buffer withdrawal is below the threshold"
            )
          )
        );
    });
  }

  it("funds a one-base-unit queue deficit regardless of the threshold or strategy cap", async () => {
    state.shortfall = state.targetBuffer.add(1);
    state.strategyBalance = usdc("0.000001");
    await task.fundWithdrawals({ bufferThreshold: 10000 });
    assert.deepEqual(calls, [{ includeBuffer: true, options: {} }]);
    assert(!resolutions.some((r) => r.name === "IStrategy"));
  });

  it("preserves queue-only fallback for a one-base-unit queue deficit", async () => {
    state.shortfall = state.targetBuffer.add(1);
    simulationResults = [false, true];
    await task.fundWithdrawals({ bufferThreshold: 10000 });
    assert.deepEqual(
      simulations.map((entry) => entry.includeBuffer),
      [true, false]
    );
    assert.deepEqual(calls, [{ includeBuffer: false, options: {} }]);
  });

  for (const failure of [false, new Error("Insufficient buffer liquidity")]) {
    it(`skips a failed buffer-only simulation without queue-only fallback (${
      failure === false ? "false" : "revert"
    })`, async () => {
      simulationResults = [failure, true];
      await task.fundWithdrawals({});
      assert.deepEqual(simulations, [{ includeBuffer: true, options: {} }]);
      assert.equal(calls.length, 0);
    });
  }

  for (const target of ["56551", "0"]) {
    it(`skips a fully funded target of ${target} USDC without a simulation`, async () => {
      state.shortfall = usdc("0");
      state.targetBuffer = usdc(target);
      await task.fundWithdrawals({});
      assert.equal(simulations.length, 0);
      assert.equal(calls.length, 0);
      assert(!resolutions.some((r) => r.name === "IStrategy"));
      assert(
        lines.some((line) =>
          line.includes("fully funded; skipping transaction")
        )
      );
    });
  }

  it("funds the queue with a zero buffer target", async () => {
    state.targetBuffer = usdc("0");
    state.shortfall = usdc("0.000001");
    await task.fundWithdrawals({});
    assert.deepEqual(calls, [{ includeBuffer: true, options: {} }]);
  });

  for (const invalid of [0, -1, 10001, 1.5, NaN, Infinity, "100", null]) {
    it(`rejects invalid bufferThreshold ${String(
      invalid
    )} before resolving contracts`, async () => {
      await assert.rejects(
        task.fundWithdrawals({ bufferThreshold: invalid }),
        /bufferThreshold must be an integer between 1 and 10000/
      );
      assert.equal(resolutions.length, 0);
      assert.equal(simulations.length, 0);
      assert.equal(calls.length, 0);
    });
  }

  it("ships the buffer views and funding call in the curated ABI", () => {
    const abi = new utils.Interface(
      require("../../abi/AutoWithdrawalModule.json")
    );
    assert.equal(abi.getFunction("targetBuffer").stateMutability, "view");
    assert.equal(abi.getFunction("liquidityShortfall").stateMutability, "view");
    assert.equal(abi.getFunction("fundWithdrawals").inputs[0].type, "bool");
    assert.equal(abi.getFunction("fundWithdrawals").outputs[0].type, "bool");
  });
});
