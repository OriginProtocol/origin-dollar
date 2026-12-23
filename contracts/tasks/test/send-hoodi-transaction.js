const assert = require("node:assert/strict");
const { ethers } = require("ethers");
const { registry } = require("../lib/action");
require("../actions/sendHoodiTransaction");

const { config } = registry.get("sendHoodiTransaction");
const to = "0x0E51B3272e5a8ed70fFb3b992a2d715D211BF837";
const data = "0x4c84e6f8";

function mockContext(args = {}) {
  const sent = [];
  const estimated = [];
  const signer = {
    getAddress: async () => "0x0B2d420bcb47E9996fF40E0CEd8e1E93a5a678ca",
    estimateGas: async (tx) => {
      estimated.push(tx);
      return ethers.BigNumber.from(25000);
    },
    sendTransaction: async (tx) => {
      sent.push(tx);
      return {
        hash: "0xtest",
        wait: async () => ({
          status: 1,
          blockNumber: 1,
          gasUsed: ethers.BigNumber.from(25000),
        }),
      };
    },
  };
  return {
    ctx: {
      signer,
      args: { to, data, value: "0", dryrun: false, ...args },
      log: { info() {} },
    },
    sent,
    estimated,
  };
}

describe("Manual Hoodi transactions", () => {
  it("registers a Hoodi-only action and sends the estimated transaction", async () => {
    assert.deepEqual(config.chains, [560048]);
    const { ctx, sent, estimated } = mockContext({ value: "0.1" });
    await config.run(ctx);
    assert.deepEqual(sent, estimated);
    assert.equal(sent.length, 1);
    assert.equal(sent[0].to, to);
    assert.equal(sent[0].data, data);
    assert(sent[0].value.eq(ethers.utils.parseEther("0.1")));
  });

  it("estimates without sending in a dry run", async () => {
    const { ctx, sent, estimated } = mockContext({ dryrun: true });
    await config.run(ctx);
    assert.equal(estimated.length, 1);
    assert.equal(sent.length, 0);
  });

  it("does not send when gas estimation fails", async () => {
    const { ctx, sent } = mockContext();
    ctx.signer.estimateGas = async () => {
      throw new Error("execution reverted");
    };
    await assert.rejects(config.run(ctx), /execution reverted/);
    assert.equal(sent.length, 0);
  });

  it("rejects invalid calldata before estimating or sending", async () => {
    const { ctx, sent, estimated } = mockContext({ data: "0x123" });
    await assert.rejects(config.run(ctx), /Invalid calldata/);
    assert.equal(estimated.length, 0);
    assert.equal(sent.length, 0);
  });
});
