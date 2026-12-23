const { expect } = require("chai");
const { createServer } = require("http");
const { BigNumber, utils } = require("ethers");
const { getBeaconStateLists, hashPubKey } = require("../../utils/beacon");
const { logDeposits } = require("../validatorCompound");
const { ZERO_BYTES32 } = require("../../utils/constants");

const esmImport = new Function("specifier", "return import(specifier)");

describe("Staking strategy snapshot", () => {
  it("reads only the pinned Gloas state lists and finds a pending deposit event without a deployment receipt", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    const slot = 4647341n;
    const blockTag = 4267400;
    const stateRoot = "0x" + "12".repeat(32);
    const depositId = "0x" + "34".repeat(32);
    const deposit = ssz.gloas.PendingDeposit.defaultValue();
    deposit.pubkey[0] = 1;
    deposit.slot = Number(slot - 1n);
    deposit.amount = 1000000000;
    const pubKey = utils.hexlify(deposit.pubkey);
    const pubKeyHash = hashPubKey(pubKey);
    const withdrawal = ssz.gloas.PendingPartialWithdrawal.defaultValue();
    withdrawal.validatorIndex = 3;
    withdrawal.amount = 2000000000n;
    const base = "/eth/v1/beacon/states/";
    const rootPath = base + slot + "/root";
    const statePath = base + stateRoot;
    const metadata = { execution_optimistic: false, finalized: true };
    const routes = new Map([
      [rootPath, { ...metadata, data: { root: stateRoot } }],
      [
        statePath + "/pending_deposits",
        {
          ...metadata,
          version: "gloas",
          data: ssz.gloas.PendingDeposits.toJson([deposit]),
        },
      ],
      [
        statePath + "/pending_partial_withdrawals",
        {
          ...metadata,
          version: "gloas",
          data: ssz.gloas.PendingPartialWithdrawals.toJson([withdrawal]),
        },
      ],
      [statePath + "/validators", { ...metadata, data: [] }],
    ]);
    const paths = [];
    const server = createServer((request, response) => {
      const { pathname } = new URL(request.url, "http://localhost");
      paths.push(pathname);
      const body = routes.get(pathname);
      response.writeHead(body ? 200 : 404, {
        "Content-Type": "application/json",
        "Eth-Consensus-Version": "gloas",
      });
      response.end(JSON.stringify(body || { code: 404, message: "Not found" }));
    });

    await new Promise((resolve, reject) => {
      server.once("error", reject);
      server.listen(0, "127.0.0.1", resolve);
    });

    const previousProvider = process.env.BEACON_PROVIDER_URL;
    const previousLog = console.log;
    const output = [];
    process.env.BEACON_PROVIDER_URL =
      "http://127.0.0.1:" + server.address().port;
    console.log = (line) => output.push(line);

    try {
      const state = await getBeaconStateLists(slot);
      expect(state.stateId).to.equal(stateRoot);
      expect(state.pendingDeposits.length).to.equal(1);
      expect(
        utils.hexlify(state.pendingDeposits.get(0).hashTreeRoot())
      ).to.equal(utils.hexlify(ssz.gloas.PendingDeposit.hashTreeRoot(deposit)));
      expect(state.pendingPartialWithdrawals.get(0).amount).to.equal(
        withdrawal.amount
      );

      const eventTopic = utils.id("ETHStaked(bytes32,bytes32,bytes,uint256)");
      const filters = [];
      const strategy = {
        address: "0x" + "56".repeat(20),
        interface: {
          functions: { "canonicalPendingDepositRoots(bytes32)": true },
          getEventTopic: () => eventTopic,
          parseLog: () => ({ args: { pendingDepositRoot: depositId, pubKey } }),
        },
        depositListLength: async () => 1,
        depositList: async () => depositId,
        deposits: async () => ({
          pubKeyHash,
          amountGwei: BigNumber.from(deposit.amount),
          slot: deposit.slot,
        }),
        canonicalPendingDepositRoots: async () => ZERO_BYTES32,
        provider: {
          getLogs: async (filter) => {
            filters.push(filter);
            return [{}];
          },
        },
      };

      const total = await logDeposits(
        strategy,
        "CompoundingStakingStrategyProxy",
        "hoodi",
        blockTag,
        state
      );

      expect(total.toString()).to.equal(String(deposit.amount));
      expect(filters).to.deep.equal([
        {
          address: strategy.address,
          topics: [eventTopic, [pubKeyHash], [depositId]],
          fromBlock: blockTag - 9999,
          toBlock: blockTag,
        },
      ]);
      expect(output.join("\n")).to.include(pubKey);
      expect(paths).to.have.members([...routes.keys()]);
    } finally {
      console.log = previousLog;
      if (previousProvider === undefined)
        delete process.env.BEACON_PROVIDER_URL;
      else process.env.BEACON_PROVIDER_URL = previousProvider;
      await new Promise((resolve) => server.close(resolve));
    }
  });
});
