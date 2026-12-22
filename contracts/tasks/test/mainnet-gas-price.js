const assert = require("node:assert/strict");
const { utils } = require("ethers");
const { mainnetGasPriceOverrides } = require("../lib/mainnetGasPrice");
const { initNetwork } = require("../lib/network");

const gasCapEnv = "NONCE_QUEUE_MAX_GAS_PRICE_GWEI_CHAIN_1";
const priorityCapEnv = "NONCE_QUEUE_MAX_PRIORITY_FEE_GWEI_CHAIN_1";
const gwei = (value) => utils.parseUnits(value, "gwei");

describe("Mainnet action gas-price limits", () => {
  const envKeys = ["MAINNET_PROVIDER_URL", gasCapEnv, priorityCapEnv];
  let provider;
  let messages;
  let originalEnv;

  beforeEach(() => {
    originalEnv = envKeys.map((key) => process.env[key]);
    process.env.MAINNET_PROVIDER_URL = "http://127.0.0.1:8545";
    delete process.env[gasCapEnv];
    delete process.env[priorityCapEnv];
    ({ provider } = initNetwork("mainnet"));
    messages = [];
    provider.send = async () => gwei("0.1").toHexString();
    provider.getBlock = async () => ({ baseFeePerGas: gwei("1.5") });
  });

  afterEach(() => {
    for (const [index, key] of envKeys.entries()) {
      const value = originalEnv[index];
      if (value === undefined) delete process.env[key];
      else process.env[key] = value;
    }
  });

  function check(maxGasPrice) {
    return mainnetGasPriceOverrides(maxGasPrice, {
      info: (message) => messages.push(message),
    });
  }

  it("caps the initial fee and gives the nonce queue the same replacement cap", async () => {
    const fees = await check(2);
    assert(fees.maxFeePerGas.eq(gwei("2")));
    assert(fees.maxPriorityFeePerGas.eq(gwei("0.1")));
    assert.equal(process.env[gasCapEnv], "2");
  });

  it("skips a transaction when the current base fee plus tip exceeds the limit", async () => {
    provider.getBlock = async () => ({ baseFeePerGas: gwei("1.95") });
    const fees = await check(2);
    assert.equal(fees, undefined);
    assert.equal(process.env[gasCapEnv], undefined);
    assert.match(messages[0], /2\.05 gwei exceeds the 2 gwei limit/);
  });

  it("honors a stricter runner cap and its priority fee cap", async () => {
    provider.getBlock = async () => ({ baseFeePerGas: gwei("0.6") });
    process.env[gasCapEnv] = "1";
    process.env[priorityCapEnv] = "0.05";
    const fees = await check(5);
    assert(fees.maxFeePerGas.eq(gwei("1")));
    assert(fees.maxPriorityFeePerGas.eq(gwei("0.05")));
    assert.equal(process.env[gasCapEnv], "1");
  });

  it("rejects a zero cap before it can disable the nonce-queue cap", async () => {
    await assert.rejects(check(0), /positive whole number/);
    assert.equal(process.env[gasCapEnv], undefined);
  });
});
