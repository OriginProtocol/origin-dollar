const { expect } = require("chai");
const { BigNumber } = require("ethers");
const { mock } = require("node:test");
const { registry } = require("../lib/action");
const contracts = require("../lib/contracts");
const network = require("../lib/network");
const txLogger = require("../../utils/txLogger");

const {
  computeClaimableToAdd,
} = require("../actions/otokenAddWithdrawalQueueLiquidity");

// The action runs every 10 minutes and only sends addWithdrawalQueueLiquidity
// when this off-chain mirror of VaultCore._addWithdrawalQueueLiquidity returns
// a non-zero amount. A wrong zero silently leaves claims unfunded, so pin the
// edge cases that decide skip vs. send.
describe("Unit: otokenAddWithdrawalQueueLiquidity computeClaimableToAdd", () => {
  const compute = ({ queued, claimable, claimed, balance }) =>
    computeClaimableToAdd({
      queued: BigNumber.from(queued),
      claimable: BigNumber.from(claimable),
      claimed: BigNumber.from(claimed),
      balance: BigNumber.from(balance),
    });

  it("adds nothing when the queue is fully funded", () => {
    const { added, shortfall } = compute({
      queued: 100,
      claimable: 100,
      claimed: 40,
      balance: 1000,
    });
    expect(shortfall.toNumber()).to.equal(0);
    expect(added.toNumber()).to.equal(0);
  });

  it("adds nothing when the balance only covers already-allocated funds", () => {
    // allocated = claimable - claimed = 60
    const { added, allocated } = compute({
      queued: 200,
      claimable: 100,
      claimed: 40,
      balance: 50,
    });
    expect(allocated.toNumber()).to.equal(60);
    expect(added.toNumber()).to.equal(0);
  });

  it("adds nothing when the balance exactly equals the allocated funds", () => {
    const { added } = compute({
      queued: 200,
      claimable: 100,
      claimed: 40,
      balance: 60,
    });
    expect(added.toNumber()).to.equal(0);
  });

  it("adds the full shortfall when unallocated funds exceed it", () => {
    // shortfall = 100, unallocated = 500 - 60 = 440
    const { added } = compute({
      queued: 200,
      claimable: 100,
      claimed: 40,
      balance: 500,
    });
    expect(added.toNumber()).to.equal(100);
  });

  it("adds only the unallocated funds when they are below the shortfall", () => {
    // shortfall = 100, unallocated = 90 - 60 = 30
    const { added } = compute({
      queued: 200,
      claimable: 100,
      claimed: 40,
      balance: 90,
    });
    expect(added.toNumber()).to.equal(30);
  });
});

describe("otokenAddWithdrawalQueueLiquidity submission", () => {
  afterEach(() => mock.restoreAll());

  async function run(latestClaimable) {
    const blocks = [100, 101];
    const metadataBlocks = [];
    const balanceBlocks = [];
    const sent = [];
    mock.method(network, "getProvider", () => ({
      getBlockNumber: async () => blocks.shift(),
    }));
    const vault = {
      address: "vault",
      asset: async () => "asset",
      withdrawalQueueMetadata: async ({ blockTag }) => {
        metadataBlocks.push(blockTag);
        return {
          queued: BigNumber.from(100),
          claimable: BigNumber.from(blockTag === 100 ? 50 : latestClaimable),
          claimed: BigNumber.from(40),
        };
      },
      connect: () => vault,
      addWithdrawalQueueLiquidity: async (overrides) => sent.push(overrides),
    };
    mock.method(contracts, "getContract", async () => vault);
    mock.method(contracts, "getContractAt", async (abi) =>
      abi === "IVault"
        ? vault
        : {
            balanceOf: async (_address, { blockTag }) => {
              balanceBlocks.push(blockTag);
              return BigNumber.from(100);
            },
            decimals: async () => 18,
          }
    );
    mock.method(txLogger, "logTxDetails", async () => {});

    const { config } = registry.get("otokenAddWithdrawalQueueLiquidity");
    await config.run({
      chainId: 8453,
      networkName: "base",
      signer: {},
      args: {},
      log: { info() {} },
    });
    expect(metadataBlocks).to.deep.equal([100, 101]);
    expect(balanceBlocks).to.deep.equal(metadataBlocks);
    return sent;
  }

  it("skips sending if a newer block shows that the queue was funded", async () => {
    expect(await run(100)).to.be.empty;
  });

  it("sends if the newer block still shows claimable liquidity to add", async () => {
    expect(await run(75)).to.deep.equal([{ gasLimit: 400000 }]);
  });
});
