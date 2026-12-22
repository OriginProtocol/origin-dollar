const { expect } = require("chai");
const { DirectKmsTransactionSigner } = require("@lastdotnet/purrikey");
const {
  createKmsSigner,
  resolveKmsRelayerId,
} = require("../../utils/signersStandalone");

const provider = { _isProvider: true };

describe("Dedicated Hoodi signer", () => {
  let previous;
  beforeEach(() => {
    previous = process.env.HOODI_KMS_RELAYER_ID;
  });
  afterEach(() => {
    if (previous === undefined) delete process.env.HOODI_KMS_RELAYER_ID;
    else process.env.HOODI_KMS_RELAYER_ID = previous;
  });
  it("fails closed without the testnet key", () => {
    delete process.env.HOODI_KMS_RELAYER_ID;
    expect(() => resolveKmsRelayerId({ chainId: 560048 })).to.throw(
      "HOODI_KMS_RELAYER_ID"
    );
  });
  it("uses the testnet key even when a production override is supplied", () => {
    process.env.HOODI_KMS_RELAYER_ID = "hoodi-test-key";
    expect(
      resolveKmsRelayerId({ chainId: 560048, relayerId: "production-key" })
    ).to.equal("hoodi-test-key");
  });
  it("keeps other chains on their existing signer", () => {
    process.env.HOODI_KMS_RELAYER_ID = "hoodi-test-key";
    expect(
      resolveKmsRelayerId({ chainId: 1, relayerId: "production-key" })
    ).to.equal("production-key");
  });
  it("defers the missing testnet key error until something signs", async () => {
    delete process.env.HOODI_KMS_RELAYER_ID;
    const signer = createKmsSigner({ chainId: 560048 }, provider);
    expect(signer.provider).to.equal(provider);
    let error;
    try {
      await signer.getAddress();
    } catch (e) {
      error = e;
    }
    expect(error.message).to.include("HOODI_KMS_RELAYER_ID");
  });
  it("builds a KMS signer once the testnet key is set", () => {
    process.env.HOODI_KMS_RELAYER_ID = "hoodi-test-key";
    expect(createKmsSigner({ chainId: 560048 }, provider)).to.be.instanceOf(
      DirectKmsTransactionSigner
    );
  });
});

describe("Hoodi signer routing through the KMS branch", () => {
  const keys = [
    "AWS_ACCESS_KEY_ID",
    "AWS_SECRET_ACCESS_KEY",
    "DATABASE_URL",
    "HOODI_KMS_RELAYER_ID",
    "HOODI_PROVIDER_URL",
    "KMS_RELAYER_ID",
    "MAINNET_PROVIDER_URL",
  ];
  const getAddress = DirectKmsTransactionSigner.prototype.getAddress;
  let saved;
  let usedKeys;
  let initNetwork;
  let getSigner;
  let getDigestSigner;

  before(() => {
    ({ initNetwork } = require("../lib/network"));
    ({ getSigner, getDigestSigner } = require("../lib/signer"));
  });
  beforeEach(() => {
    saved = Object.fromEntries(keys.map((k) => [k, process.env[k]]));
    delete process.env.DATABASE_URL;
    process.env.AWS_ACCESS_KEY_ID = "test";
    process.env.AWS_SECRET_ACCESS_KEY = "test";
    process.env.KMS_RELAYER_ID = "production-key";
    process.env.HOODI_KMS_RELAYER_ID = "hoodi-test-key";
    process.env.HOODI_PROVIDER_URL = "http://127.0.0.1:1";
    process.env.MAINNET_PROVIDER_URL = "http://127.0.0.1:1";
    usedKeys = [];
    DirectKmsTransactionSigner.prototype.getAddress = async function () {
      usedKeys.push(this.kmsKeyId);
      return "0x000000000000000000000000000000000000cafe";
    };
  });
  afterEach(() => {
    DirectKmsTransactionSigner.prototype.getAddress = getAddress;
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  });

  it("getSigner uses the testnet key on Hoodi", async () => {
    initNetwork("hoodi");
    await (await getSigner({ relayerId: "production-key" })).getAddress();
    expect(usedKeys).to.deep.equal(["hoodi-test-key"]);
  });
  it("getSigner keeps the production key off Hoodi", async () => {
    initNetwork("mainnet");
    await (await getSigner()).getAddress();
    expect(usedKeys).to.deep.equal(["production-key"]);
  });
  it("getSigner refuses to sign on Hoodi without the testnet key", async () => {
    delete process.env.HOODI_KMS_RELAYER_ID;
    initNetwork("hoodi");
    const signer = await getSigner();
    let error;
    try {
      await signer.getAddress();
    } catch (e) {
      error = e;
    }
    expect(error.message).to.include("HOODI_KMS_RELAYER_ID");
    expect(usedKeys).to.deep.equal([]);
  });
  it("getDigestSigner uses the testnet key on Hoodi", async () => {
    initNetwork("hoodi");
    await getDigestSigner();
    expect(usedKeys).to.deep.equal(["hoodi-test-key"]);
  });
  it("getDigestSigner refuses Hoodi without the testnet key", async () => {
    delete process.env.HOODI_KMS_RELAYER_ID;
    initNetwork("hoodi");
    let error;
    try {
      await getDigestSigner();
    } catch (e) {
      error = e;
    }
    expect(error.message).to.include("HOODI_KMS_RELAYER_ID");
    expect(usedKeys).to.deep.equal([]);
  });
});
