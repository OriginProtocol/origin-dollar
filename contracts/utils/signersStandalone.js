const ethers = require("ethers");
const { DirectKmsTransactionSigner } = require("@lastdotnet/purrikey");
const log = require("./logger")("utils:signers");

// New-org production EVM signing key (account 114563866192,
// alias talos-prod-evm-signer). Overridden by KMS_RELAYER_ID in prod.
const DEFAULT_KMS_RELAYER_ID = "f153abb3-12be-4fa4-be0d-bceeb796ff3e";
const AWS_KMS_REGION = "us-east-1";
const HOODI_CHAIN_ID = 560048;

// Task specific relayer overrides.
const TASK_KMS_RELAYER_ID_OVERRIDES = {};

let signerContext = {
  relayerId: undefined,
  taskName: undefined,
};

const hasAwsKmsCredentials = () => {
  // Static IAM user creds (legacy / local dev).
  if (process.env.AWS_ACCESS_KEY_ID && process.env.AWS_SECRET_ACCESS_KEY) {
    return true;
  }
  // ECS task role: the SDK fetches temporary creds from the task metadata
  // endpoint at this URL. Set automatically by Fargate when a task role
  // is attached, so its presence is a reliable "KMS is reachable from
  // this process" signal — we don't need to inject static keys.
  if (
    process.env.AWS_CONTAINER_CREDENTIALS_RELATIVE_URI ||
    process.env.AWS_CONTAINER_CREDENTIALS_FULL_URI
  ) {
    return true;
  }
  return false;
};

/** @param {{ relayerId?: string, taskName?: string, chainId?: number }} [context] */
const resolveKmsRelayerId = (context) => {
  const { chainId, relayerId, taskName } = { ...signerContext, ...context };
  if (Number(chainId) === HOODI_CHAIN_ID) {
    if (!process.env.HOODI_KMS_RELAYER_ID) {
      throw new Error("HOODI_KMS_RELAYER_ID is required for the Hoodi signer");
    }
    if (relayerId && relayerId !== process.env.HOODI_KMS_RELAYER_ID) {
      log(`Ignoring relayer-id "${relayerId}" on Hoodi`);
    }
    return process.env.HOODI_KMS_RELAYER_ID;
  }
  if (relayerId) {
    return relayerId;
  }
  if (taskName && TASK_KMS_RELAYER_ID_OVERRIDES[taskName] !== undefined) {
    return TASK_KMS_RELAYER_ID_OVERRIDES[taskName];
  }
  // Prefer the env-injected key id; the default is the new-org production key.
  return process.env.KMS_RELAYER_ID || DEFAULT_KMS_RELAYER_ID;
};

class UnavailableKmsSigner extends ethers.Signer {
  constructor(provider, reason) {
    super();
    ethers.utils.defineReadOnly(this, "provider", provider);
    this.reason = reason;
  }

  connect(provider) {
    return new UnavailableKmsSigner(provider, this.reason);
  }

  async getAddress() {
    throw new Error(this.reason);
  }

  async signMessage() {
    throw new Error(this.reason);
  }

  async signTransaction() {
    throw new Error(this.reason);
  }
}

/**
 * @param {{ relayerId?: string, taskName?: string, chainId?: number }} context
 * @returns {ethers.Signer}
 */
const createKmsSigner = (context, provider) => {
  try {
    return new DirectKmsTransactionSigner(
      resolveKmsRelayerId(context),
      provider,
      AWS_KMS_REGION
    );
  } catch (error) {
    if (Number(context.chainId) !== HOODI_CHAIN_ID) throw error;
    return new UnavailableKmsSigner(provider, error.message);
  }
};

const withTaskSignerContext = async (context, fn) => {
  const previousContext = signerContext;
  signerContext = {
    ...previousContext,
    ...context,
  };
  try {
    return await fn();
  } finally {
    signerContext = previousContext;
  }
};

const getKmsSigner = async (hre) => {
  const { chainId } = await hre.ethers.provider.getNetwork();
  return createKmsSigner({ ...signerContext, chainId }, hre.ethers.provider);
};

/**
 * Resolve the Ethereum address for a KMS key.
 * If relayerId is not provided, task context / defaults are used.
 * @param {object} params
 * @param {string} params.relayerId optional explicit relayer id / kms key id
 * @param {string} params.taskName optional task name for task-map resolution
 * @param {object} params.provider optional ethers provider for signer construction
 * @returns {Promise<string>} ethereum address
 */
const getKmsAddress = async ({ relayerId, taskName, provider } = {}) => {
  const chainId = provider ? (await provider.getNetwork()).chainId : undefined;
  const keyId = resolveKmsRelayerId({
    ...signerContext,
    chainId,
    relayerId,
    taskName,
  });
  const signer = new DirectKmsTransactionSigner(
    keyId,
    provider || ethers.getDefaultProvider(),
    AWS_KMS_REGION
  );
  const address = await signer.getAddress();

  log(`Resolved KMS Ethereum address ${address} from relayer-id "${keyId}"`);
  return address;
};

module.exports = {
  getKmsSigner,
  getKmsAddress,
  hasAwsKmsCredentials,
  withTaskSignerContext,
  resolveKmsRelayerId,
  createKmsSigner,
  DEFAULT_KMS_RELAYER_ID,
  AWS_KMS_REGION,
};
