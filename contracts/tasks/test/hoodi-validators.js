const assert = require("node:assert/strict");
const { BigNumber, VoidSigner, constants, utils } = require("ethers");
const { registry } = require("../lib/action");
const { parseCli, coerceActionParams } = require("../lib/command");
const { initNetwork, setSigner } = require("../lib/network");
const { requestValidatorWithdraw } = require("../beacon");
const addresses = require("../../utils/addresses");
const beacon = require("../../utils/beacon");
require("../actions/stakeValidator");
require("../actions/withdrawValidator");

const stake = registry.get("stakeValidator");
const withdraw = registry.get("withdrawValidator");

// Independent Lodestar vectors for one disposable validator, 1 ETH, and the
// respective proxy's 0x02 credentials. Only the fork differs in otherDomainSig.
const vectors = {
  pubkey:
    "0xa45b87e64335ef114ceb1d5f545d31e3be6409ae70fb9973aeff34509b7e593b4c4fd5f898f5d8e02a94e223ea55d1cb",
  hoodi: {
    sig: "0xa02266b1c307a4b0092b7d9e31ca628fc96a558fbd9aed08ceed462f6db5c182b7756e861f8f513ed6de0e250082197209eb0c9e86acc3b4061d0e8df5b29a7c1b5a32c33641bf6326c8492304576038c7f18d2e4532b988623bedf3a2eadf0d",
    otherDomainSig:
      "0x9892387a4ba9995bb4b6d3a7d37ae6464fe72920c9cfd48fc823fc08baee9fe469b881b9b7e967f8fbed2f25a318c9cf009f745d3ee0eb4e262169008a99ba41eaf18e55fa4034b5a4b5aeac269507ff9fb098715cedb8ff9d3870242a79c223",
    depositMessageRoot:
      "0x2d42983e815a79268172c632b4f6a096f39f7f37d7d3453ae93f8ed2656bc6db",
    depositDataRoot:
      "0x177a50ab87f002111356843997701aa78dcd85716608096c6303ed5c1b8cb8e7",
  },
  mainnet: {
    sig: "0xa801e4db0f41a6d9476c3c6a586a4fcdffc8a1df6ca9640a122a60b9ef0795f615fc9af3ce828f8f517af54280aa26cb197d7ed1636ef20e119adb4f7630c0946a617c6039685bd6d4db1445c01930e41cb915d8f5838f457b3494926a6cf4e0",
    otherDomainSig:
      "0xae4ca7b03089be4e9a1d5691f4e1efbf22373e11ef8a248af6ab198252cba495a661a4fdd231c8f0970cdad7e72819c01089cb8d47c28e12ade55c019c7e9d1a9f73a3da57066d3cd446c1b5906fb56f66bf97e65875d9fc4e8c6370bd001d21",
    depositMessageRoot:
      "0x4be4d2e659ca8b3deddddc59a8a8d8e7ab1bfba3840a268b9c8b874589c23f6d",
    depositDataRoot:
      "0xfd18d8db950c162edffc14f2d968b905ccb84ffe7e12ae58053ef86b08a79a5e",
  },
};
const { pubkey } = vectors;
const feeWord = (value) =>
  utils.hexZeroPad(BigNumber.from(value).toHexString(), 32);

for (const network of ["hoodi", "mainnet"]) {
  describe(network + " manual validator actions", () => {
    const contracts = "../../deployments/" + network + "/";
    const { address: proxy } = require(contracts +
      "CompoundingStakingStrategyProxy.json");
    const { address: vault } = require(contracts + "OETHVaultProxy.json");
    const strategy = new utils.Interface(
      require(contracts + "CompoundingStakingStrategy.json").abi
    );
    const { sig, otherDomainSig, depositMessageRoot, depositDataRoot } =
      vectors[network];
    const first = { pubkey, amount: "1", sig, depositMessageRoot };
    const rpc =
      network === "hoodi" ? "HOODI_PROVIDER_URL" : "MAINNET_PROVIDER_URL";
    const feeContract = addresses[network].beaconChainWithdrawRequest;
    let previousRpc,
      originalBalance,
      signer,
      views,
      sent,
      simulations,
      quote,
      revert,
      chainId;

    before(() => {
      previousRpc = process.env[rpc];
      process.env[rpc] = "http://127.0.0.1:1";
      originalBalance = beacon.getValidatorBalance;
      beacon.getValidatorBalance = async (key) => {
        assert.equal(network, "mainnet");
        assert.equal(key, pubkey);
        return "40000000000";
      };
    });
    after(() => {
      setSigner(undefined);
      beacon.getValidatorBalance = originalBalance;
      if (previousRpc === undefined) delete process.env[rpc];
      else process.env[rpc] = previousRpc;
    });
    beforeEach(() => {
      chainId = initNetwork(network).chainId;
      signer = new VoidSigner(addresses[network].validatorRegistrator);
      setSigner(signer);
      views = {
        validatorRegistrator: [signer.address],
        vaultAddress: [vault],
        initialDepositAmountWei: [utils.parseEther("1")],
        validator: [0, 0],
      };
      quote = feeWord(17);
      revert = false;
      sent = [];
      simulations = [];
      signer.call = async (tx) => {
        if (tx.to === feeContract) {
          if (tx.data === "0x") return quote;
        } else {
          assert.equal(tx.to, proxy);
          const { name, args } = strategy.parseTransaction(tx);
          if (name === "validator")
            assert.equal(args[0], beacon.hashPubKey(pubkey));
          if (views[name])
            return strategy.encodeFunctionResult(name, views[name]);
        }
        simulations.push(tx);
        if (revert) throw Error("Simulation reverted");
        return "0x";
      };
      signer.sendTransaction = async (tx) => {
        assert.deepEqual(
          tx,
          simulations.at(-1),
          "send must match the last simulation"
        );
        sent.push(tx);
        const logs = [];
        if (tx.to === proxy) {
          const { name, args } = strategy.parseTransaction(tx);
          if (name === "stakeEth") {
            const event = strategy.encodeEventLog(
              strategy.getEvent("ETHStaked"),
              [
                constants.HashZero,
                constants.HashZero,
                args[0].pubkey,
                args[1].mul(1e9),
              ]
            );
            logs.push({ address: proxy, ...event });
          }
        }
        return {
          wait: async () => ({ status: 1, gasUsed: BigNumber.from(1), logs }),
        };
      };
    });

    function run(entry, args) {
      return entry.config.run({ chainId, signer, args });
    }

    it("requires a string amount and declares the dry-run flag on both networks", () => {
      for (const entry of [stake, withdraw]) {
        assert.deepEqual(entry.config.chains, [1, 560048]);
        const amount = entry.params.find((p) => p.name === "amount");
        assert.equal(amount.isOptional, false);
        assert.equal(amount.type, "string");
        assert(entry.params.find((p) => p.name === "dryrun").isFlag);
      }
    });

    it("simulates and sends the signed first deposit for this network", async () => {
      await run(stake, first);
      assert.equal(sent.length, 1);
      const { name, args } = strategy.parseTransaction(sent[0]);
      assert.equal(name, "stakeEth");
      assert.equal(args[0].pubkey, pubkey);
      assert.equal(args[0].signature, sig);
      assert.equal(args[0].depositDataRoot, depositDataRoot);
      assert.equal(args[1].toString(), "1000000000");
    });

    it("rejects incorrect deposit data, signatures, domains and amounts before simulation", async () => {
      for (const [change, expected] of [
        [{ sig: otherDomainSig }, /BLS signature is invalid/],
        [{ depositMessageRoot: constants.HashZero }, /Deposit message root/],
        [{ sig: undefined }, /--sig/],
        [{ depositMessageRoot: undefined }, /--deposit-message-root/],
        [{ amount: "0.5" }, /at least 1 ETH/],
        [{ amount: "2" }, /cap/],
        [{ pubkey: "0x00" }, /48-byte/],
        [{ withdrawalCredentials: constants.HashZero }, /credentials/],
        [{ forkVersion: "0xffffffff" }, /fork version/],
      ])
        await assert.rejects(run(stake, { ...first, ...change }), expected);
      assert.deepEqual(simulations, []);
      assert.deepEqual(sent, []);
    });

    it("rejects signed retries and either first-deposit field on verified and active top-ups", async () => {
      for (const state of [3, 4]) {
        views.validator = [state, 1];
        for (const fields of [
          { sig },
          { depositMessageRoot },
          { sig, depositMessageRoot },
          { sig: "" },
        ]) {
          await assert.rejects(
            run(stake, { pubkey, amount: "1", ...fields }),
            /Top-ups must omit/
          );
        }
      }
      assert.deepEqual(simulations, []);
      assert.deepEqual(sent, []);
    });

    it("allows top-ups only in verified or active state and preserves exact Gwei", async () => {
      for (const state of [1, 2, 5, 6, 7, 8]) {
        views.validator = [state, 1];
        await assert.rejects(
          run(stake, { pubkey, amount: "31" }),
          /verified or active/
        );
      }
      assert.deepEqual(sent, []);
      for (const state of [3, 4]) {
        views.validator = [state, 1];
        await run(stake, { pubkey, amount: "31.000000001" });
        assert.equal(
          strategy.parseTransaction(sent.at(-1)).args[1].toString(),
          "31000000001"
        );
      }
      assert.equal(sent.length, 2);
    });

    it("accepts only explicit decimal ETH inputs with up to 9 fractional digits", async () => {
      views.validator = [4, 1];
      for (const amount of [
        undefined,
        "",
        "-1",
        "1e-400",
        "1e1",
        "0.0000000001",
        "1.00000000000000001",
        "0x10",
        "18446744073.709551616",
        1,
        0,
      ]) {
        for (const entry of [stake, withdraw])
          await assert.rejects(run(entry, { pubkey, amount }), /--amount/);
      }
      assert.deepEqual(sent, []);
      assert.deepEqual(simulations, []);
    });

    it("quotes each withdrawal, pays the simulated fee and preserves partial and full exit amounts", async () => {
      for (const [state, amount, expected, fee] of [
        [4, "0.250000001", "250000001", 17],
        [4, "0.000000001", "1", 1],
        [5, "0", "0", 1000],
      ]) {
        views.validator = [state, 1];
        quote = feeWord(fee);
        await run(withdraw, { pubkey, amount });
        const tx = sent.at(-1);
        const { name, args } = strategy.parseTransaction(tx);
        assert.equal(name, "validatorWithdrawal");
        assert.equal(args[0], pubkey);
        assert.equal(args[1].toString(), expected);
        assert.equal(tx.value.toString(), String(fee));
      }
      assert.equal(sent.length, 3);
    });

    it("rejects malformed, zero and excessive fee quotes before simulating", async () => {
      views.validator = [4, 1];
      for (quote of ["0x", "0x01", feeWord(0), feeWord(1001)]) {
        await assert.rejects(
          run(withdraw, { pubkey, amount: "0" }),
          /withdrawal fee/
        );
      }
      assert.deepEqual(simulations, []);
      assert.deepEqual(sent, []);
    });

    it("rejects withdrawal requests for validators that are not active or exiting", async () => {
      for (const state of [0, 1, 2, 3, 6, 7, 8]) {
        views.validator = [state, 1];
        await assert.rejects(
          run(withdraw, { pubkey, amount: "0" }),
          /active or exiting/
        );
      }
      assert.deepEqual(sent, []);
    });

    it("simulates without broadcasting for bare and equals dry runs, including a full exit", async () => {
      for (const [entry, amount] of [
        [stake, "1"],
        [withdraw, "0"],
        [withdraw, "1.1"],
      ]) {
        views.validator = [4, 1];
        for (const flag of ["--dryrun", "--dryrun=true"]) {
          const { flags } = parseCli([
            entry.config.name,
            "--network",
            network,
            "--pubkey",
            pubkey,
            "--amount",
            amount,
            flag,
          ]);
          await run(entry, coerceActionParams(entry.params, flags));
        }
      }
      assert.equal(simulations.length, 6);
      assert.deepEqual(sent, []);
    });

    it("never sends after a failed simulation", async () => {
      views.validator = [4, 1];
      revert = true;
      for (const entry of [stake, withdraw]) {
        await assert.rejects(
          run(entry, { pubkey, amount: "1" }),
          /Simulation reverted/
        );
      }
      assert.equal(simulations.length, 2);
      assert.deepEqual(sent, []);
    });

    it("checks the signer and the Vault even for dry runs", async () => {
      for (const entry of [stake, withdraw]) {
        views.validatorRegistrator = [constants.AddressZero];
        await assert.rejects(
          run(entry, { ...first, dryrun: true }),
          /registrator/
        );
        views.validatorRegistrator = [signer.address];
        views.vaultAddress = [constants.AddressZero];
        await assert.rejects(run(entry, first), /different Vault/);
      }
      assert.deepEqual(sent, []);
      assert.deepEqual(simulations, []);
    });

    it("applies fee and dry-run checks to the direct ops withdrawal path", async () => {
      await requestValidatorWithdraw({
        pubkey,
        amount: "0",
        signer,
        dryrun: true,
      });
      assert.equal(sent.length, 0);
      assert.equal(simulations[0].to, feeContract);
      assert.equal(simulations[0].value.toString(), "17");
      await requestValidatorWithdraw({ pubkey, amount: "0.000000001", signer });
      assert.equal(sent[0].data, pubkey + "0000000000000001");
      assert.equal(sent[0].value.toString(), "17");
    });
  });
}
