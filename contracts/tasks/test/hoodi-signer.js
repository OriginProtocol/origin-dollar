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
