const { toHex } = require("../utils/units");
const { concatProof } = require("../utils/beacon");
const { formatUnits } = require("ethers/lib/utils");
const { MAX_UINT64 } = require("./constants");

const log = require("../utils/logger")("task:proof");
const esmImport = new Function("specifier", "return import(specifier)");

// Create a single proof from a block or state tree using its SSZ path.
async function createSszProof(tree, gindex) {
  const { createProof, ProofType } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );
  return toHex(
    concatProof(createProof(tree.rootNode, { type: ProofType.single, gindex }))
  );
}

async function generateDepositSlotProof({ parent, child, depositId }) {
  const { ssz } = await esmImport("@lodestar/types");
  // Recover the deposit data from the child's requests. The strategy ID
  // authenticates these fields, so no request inclusion proof is needed.
  const requests = child.body.parentExecutionRequests.deposits;
  for (let i = 0; i < requests.length; ++i) {
    const { pubkey, withdrawalCredentials, amount, signature } = requests
      .get(i)
      .toValue();
    const depositData = { pubkey, withdrawalCredentials, amount, signature };
    const originalRoot = toHex(
      ssz.gloas.PendingDeposit.hashTreeRoot({
        ...depositData,
        slot: parent.slot,
      })
    );
    if (originalRoot !== depositId) continue;

    const canonicalRoot = toHex(
      ssz.gloas.PendingDeposit.hashTreeRoot({
        ...depositData,
        slot: child.slot,
      })
    );
    const proof = {
      childHeader: {
        slot: child.slot,
        proposerIndex: child.proposerIndex,
        parentRoot: toHex(child.parentRoot),
        stateRoot: toHex(child.stateRoot),
        bodyRoot: toHex(child.body.hashTreeRoot()),
      },
      depositDataRoot: toHex(ssz.gloas.DepositData.hashTreeRoot(depositData)),
      parentSlotProof: await createSszProof(
        parent.tree,
        parent.type.getPropertyGindex("slot")
      ),
      historicalSummaryIndex: 0,
      childRootProof: "0x",
    };
    return { proof, canonicalRoot };
  }
  throw new Error(`Deposit ${depositId} not found in child slot ${child.slot}`);
}

// Authenticate a child which may have no direct EIP-4788 entry. For an older child,
// reconstruct the historical block roots vector from the last block in its period.
async function generateChildRootProof({
  child,
  anchor,
  getBlock,
  getBlockView,
}) {
  const { concatGindices } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );
  const { blockView, blockTree, stateView } = anchor;
  const childRoot = toHex(child.hashTreeRoot());
  if (childRoot === toHex(blockTree.root))
    return { historicalSummaryIndex: 0, childRootProof: "0x" };
  if (child.slot >= blockView.slot)
    throw new Error(
      "Deposit child is newer than the authenticated beacon root"
    );
  const blockIndex = child.slot % 8192;
  const stateGindex = blockView.type.getPropertyGindex("stateRoot");
  if (toHex(stateView.blockRoots.get(blockIndex)) === childRoot) {
    return {
      historicalSummaryIndex: 0,
      childRootProof: await createSszProof(
        blockTree,
        concatGindices([
          stateGindex,
          stateView.type.getPathInfo(["blockRoots", blockIndex]).gindex,
        ])
      ),
    };
  }

  const periodEnd = child.slot - blockIndex + 8192;
  if (blockView.slot < periodEnd)
    throw new Error("Deposit child is absent from recent block roots");
  let lastSlot = periodEnd - 1;
  while (lastSlot > child.slot && !(await getBlockView(lastSlot))) --lastSlot;
  const last = await getBlock(lastSlot);
  const roots = last.stateView.blockRoots;
  const lastRoot = last.blockView.hashTreeRoot();
  for (let slot = lastSlot; slot < periodEnd; ++slot)
    roots.set(slot % 8192, lastRoot);
  if (toHex(roots.get(blockIndex)) !== childRoot)
    throw new Error("Deposit child is absent from historical block roots");
  const summaryRoot = toHex(roots.hashTreeRoot());
  let historicalSummaryIndex = -1;
  for (let i = 0; i < stateView.historicalSummaries.length; ++i) {
    if (
      toHex(stateView.historicalSummaries.get(i).blockSummaryRoot) ===
      summaryRoot
    ) {
      historicalSummaryIndex = i;
      break;
    }
  }
  if (historicalSummaryIndex === -1)
    throw new Error("Historical block roots summary is absent");
  const vectorProof = await createSszProof(
    roots.tree,
    roots.type.getPathInfo([blockIndex]).gindex
  );
  const summaryProof = await createSszProof(
    blockTree,
    concatGindices([
      stateGindex,
      stateView.type.getPathInfo([
        "historicalSummaries",
        historicalSummaryIndex,
        "blockSummaryRoot",
      ]).gindex,
    ])
  );
  return {
    historicalSummaryIndex,
    childRootProof: vectorProof + summaryProof.slice(2),
  };
}

// BeaconBlock.state.PendingDeposits[0].slot
async function generateFirstPendingDepositSlotProof({
  blockView,
  blockTree,
  stateView,
  test,
}) {
  // Have to dynamically import the Lodestar API client as its an ESM module
  const { concatGindices, createProof, ProofType, toGindex } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );

  const isEmpty = stateView.pendingDeposits.length === 0;
  const stateRootGindex = blockView.type.getPathInfo(["stateRoot"]).gindex;
  const isProgressiveList =
    stateView.type.fields.pendingDeposits.constructor.name ===
    "ProgressiveListCompositeType";

  log(`There are ${stateView.pendingDeposits.length} pending deposits`);
  let generalizedIndex;
  if (isEmpty && isProgressiveList) {
    // An empty progressive list has no element at index zero. Prove its
    // length, the right child of the list root.
    generalizedIndex = concatGindices([
      stateRootGindex,
      stateView.type.getPathInfo(["pendingDeposits"]).gindex,
      3n,
    ]);
  } else {
    generalizedIndex = concatGindices([
      stateRootGindex,
      stateView.type.getPathInfo(["pendingDeposits", 0]).gindex,
    ]);
    if (!isEmpty) {
      // depth 3, field index 4 for the slot in a PendingDeposit.
      generalizedIndex = concatGindices([generalizedIndex, toGindex(3, 4n)]);
    }
  }
  log(
    `Generalized index for the first pending deposit slot or empty queue: ${generalizedIndex}`
  );
  let firstPendingDepositSlot = 1;
  let firstPendingDepositPubKey = "0x";
  if (isEmpty) {
    log("No deposits in the deposit queue");
  } else {
    const firstPendingDeposit = stateView.pendingDeposits.get(0);
    firstPendingDepositSlot = firstPendingDeposit.slot;
    firstPendingDepositPubKey = toHex(firstPendingDeposit.pubkey);
    log(
      `First pending deposit has slot ${
        firstPendingDeposit.slot
      }, withdrawal credential ${toHex(
        firstPendingDeposit.withdrawalCredentials
      )} and public key ${firstPendingDepositPubKey}`
    );
  }

  log(
    `Generating first pending deposit or empty queue proof to beacon block root ${toHex(
      blockTree.root
    )}`
  );
  const proofObj = createProof(blockTree.rootNode, {
    type: ProofType.single,
    gindex: generalizedIndex,
  });
  log(`First pending deposit or empty queue leaf: ${toHex(proofObj.leaf)}`);
  const proofBytes = toHex(concatProof(proofObj));
  log(
    `First pending deposit or empty queue proof of depth ${proofObj.witnesses.length} in bytes:\n${proofBytes}`
  );

  if (test && !isEmpty) {
    // Generate the proof of the slot within the first pending deposit
    const subTreeGeneralizedIndex = concatGindices([
      blockView.type.getPathInfo(["stateRoot"]).gindex,
      stateView.type.getPathInfo(["pendingDeposits", 0]).gindex,
      toGindex(1, 1n), // depth 1, index 1 for slot = 3
    ]);
    // Generate the slot proof in the first pending deposit
    const subTree = blockTree.getSubtree(subTreeGeneralizedIndex);
    log(`Sub tree root: ${toHex(subTree.root)}`);
    const subTreeProofObj = createProof(subTree.rootNode, {
      type: ProofType.single,
      // depth 2, index 0 for slot = 4
      gindex: toGindex(2, 0n),
    });
    log(
      `First pending deposit slot ${firstPendingDepositSlot} has leaf: ${toHex(
        subTreeProofObj.leaf
      )}`
    );
    const subTreeProofBytes = toHex(concatProof(subTreeProofObj));
    log(
      `First pending deposit slot proof of depth ${subTreeProofObj.witnesses.length} in bytes:\n${subTreeProofBytes}`
    );
  }

  return {
    proof: proofBytes,
    generalizedIndex,
    root: toHex(blockTree.root),
    leaf: toHex(proofObj.leaf),
    slot: firstPendingDepositSlot,
    isEmpty,
  };
}

async function generateValidatorWithdrawableEpochProof({
  blockView,
  blockTree,
  stateView,
  validatorIndex,
}) {
  // Have to dynamically import the Lodestar API client as its an ESM module
  const { concatGindices, createProof, ProofType, toGindex } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );

  const validator = stateView.validators.get(validatorIndex);
  if (
    !validator ||
    toHex(validator.node.root) ==
      "0x0000000000000000000000000000000000000000000000000000000000000000"
  ) {
    throw new Error(
      `Validator with index ${validatorIndex} not found in the state at slot ${blockView.slot}.`
    );
  }
  const withdrawableEpoch =
    validator.withdrawableEpoch == Infinity
      ? MAX_UINT64
      : validator.withdrawableEpoch;
  log(
    `Validator ${validatorIndex} has withdrawable epoch ${withdrawableEpoch} and public key ${toHex(
      validator.pubkey
    )}`
  );
  log(`${stateView.validators.length} validators at slot ${blockView.slot}.`);

  const generalizedIndexValidatorContainer = concatGindices([
    // 715n,
    // (2n ^ 41n) + BigInt(validatorIndex),
    blockView.type.getPathInfo(["stateRoot"]).gindex,
    stateView.type.getPathInfo(["validators", validatorIndex]).gindex,
  ]);
  const generalizedIndexWithdrawableEpoch = concatGindices([
    generalizedIndexValidatorContainer,
    toGindex(3, 7n), // depth 3, withdrawableEpoch index 7 = 2 ^ 3 + 7 = 15
  ]);

  log(
    `Gen index for withdrawableEpoch of validator ${validatorIndex} in beacon block: ${generalizedIndexWithdrawableEpoch}`
  );

  log(
    `Generating validator withdrawableEpoch proof to beacon block root ${toHex(
      blockTree.root
    )}`
  );
  const proofObj = createProof(blockTree.rootNode, {
    type: ProofType.single,
    gindex: generalizedIndexWithdrawableEpoch,
  });
  log(`Validator withdrawableEpoch leaf (hash): ${toHex(proofObj.leaf)}`);
  const proofBytes = toHex(concatProof(proofObj));
  const depth = proofObj.witnesses.length;
  log(`Withdrawable epoch proof of depth ${depth} in bytes:\n${proofBytes}`);

  return {
    proof: proofBytes,
    generalizedIndexWithdrawableEpoch,
    root: toHex(blockTree.root),
    leaf: toHex(proofObj.leaf),
    withdrawableEpoch,
  };
}

// BeaconBlock.state.validators[validatorIndex].pubkey
async function generateValidatorPubKeyProof({
  validatorIndex,
  blockView,
  blockTree,
  stateView,
}) {
  // Have to dynamically import the Lodestar API client as its an ESM module
  const { concatGindices, createProof, ProofType, toGindex } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );

  const validatorDetails = stateView.validators.get(validatorIndex);
  if (
    !validatorDetails ||
    toHex(validatorDetails.node.root) ==
      "0x0000000000000000000000000000000000000000000000000000000000000000"
  ) {
    throw new Error(
      `Validator with index ${validatorIndex} not found in the state at slot ${blockView.slot}.`
    );
  }
  log(
    `Validator public key for validator ${validatorIndex}: ${toHex(
      validatorDetails.pubkey
    )}`
  );

  const generalizedIndex = concatGindices([
    blockView.type.getPathInfo(["stateRoot"]).gindex,
    stateView.type.getPathInfo(["validators", validatorIndex]).gindex,
    toGindex(3, 0n), // depth 3, index 0 for pubkey = 8
  ]);
  log(
    `gen index for pubkey of validator ${validatorIndex} in beacon block: ${generalizedIndex}`
  );

  log(
    `Generating validator pubkey proof to beacon block root ${toHex(
      blockTree.root
    )}`
  );
  const proofObj = createProof(blockTree.rootNode, {
    type: ProofType.single,
    gindex: generalizedIndex,
  });
  log(`Validator public key leaf (hash): ${toHex(proofObj.leaf)}`);
  const proofBytes = toHex(concatProof(proofObj));
  const depth = proofObj.witnesses.length;
  log(`Public key proof of depth ${depth} in bytes:\n${proofBytes}`);

  return {
    proof: proofBytes,
    generalizedIndex,
    root: toHex(blockTree.root),
    leaf: toHex(proofObj.leaf),
    pubKey: toHex(validatorDetails.pubkey),
  };
}

// BeaconBlock.state.pendingDeposits
async function generatePendingDepositsContainerProof({
  blockView,
  blockTree,
  stateView,
}) {
  // Have to dynamically import the Lodestar API client as its an ESM module
  const { concatGindices, createProof, ProofType } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );

  const generalizedIndex = concatGindices([
    blockView.type.getPathInfo(["stateRoot"]).gindex,
    stateView.type.getPathInfo(["pendingDeposits"]).gindex,
  ]);
  log(
    `gen index for pending deposits container in beacon block: ${generalizedIndex}`
  );

  log(
    `Generating pending deposits container proof to beacon block root ${toHex(
      blockTree.root
    )}`
  );
  const proofObj = createProof(blockTree.rootNode, {
    type: ProofType.single,
    gindex: generalizedIndex,
  });
  log(`Pending deposits container leaf: ${toHex(proofObj.leaf)}`);

  const proofBytes = toHex(concatProof(proofObj));
  const depth = proofObj.witnesses.length;
  log(
    `Pending deposits container proof of depth ${depth} in bytes:\n${proofBytes}`
  );

  return {
    proof: proofBytes,
    generalizedIndex,
    root: toHex(blockTree.root),
    leaf: toHex(proofObj.leaf),
  };
}

// BeaconBlock.state.pendingDeposits[depositIndex]
// Generates a proof in the Pending Deposits container rather than the whole beacon block
async function generatePendingDepositProof({
  blockView,
  blockTree,
  stateView,
  depositIndex,
}) {
  // Have to dynamically import the Lodestar API client as its an ESM module
  const { concatGindices, createProof, ProofType } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );

  // Read the pending deposit from the state
  depositIndex = Number(depositIndex);

  const pendingDeposit = stateView.pendingDeposits.get(depositIndex);
  log(`Pending deposit ${depositIndex}:`);
  log(`  pubkey : ${toHex(pendingDeposit.pubkey)}`);
  log(`  cred   : ${toHex(pendingDeposit.withdrawalCredentials)}`);
  log(`  amount : ${formatUnits(pendingDeposit.amount, 9)}`);
  log(`  slot   : ${pendingDeposit.slot}`);

  // BeaconBlock.state.pendingDeposits
  const genIndexPendingDepositsContainer = concatGindices([
    blockView.type.getPathInfo(["stateRoot"]).gindex,
    stateView.type.getPathInfo(["pendingDeposits"]).gindex,
  ]);
  log(
    `gen index for pending deposits container in beacon block: ${genIndexPendingDepositsContainer}`
  );
  const pendingDepositsTree = blockTree.getSubtree(
    genIndexPendingDepositsContainer
  );

  // BeaconBlock.state.pendingDeposits[depositIndex]
  const genIndexPendingDepositContainer =
    stateView.pendingDeposits.type.getPropertyGindex(depositIndex);
  log(
    `index for pending deposit in pending deposits container: ${genIndexPendingDepositContainer}`
  );

  log(
    `Generating pending deposit proof to pending deposits container root ${toHex(
      pendingDepositsTree.root
    )}`
  );
  const proofObj = createProof(pendingDepositsTree.rootNode, {
    type: ProofType.single,
    gindex: genIndexPendingDepositContainer,
  });
  log(`Pending deposit leaf: ${toHex(proofObj.leaf)}`);

  const proofBytes = toHex(concatProof(proofObj));
  const depth = proofObj.witnesses.length;
  log(
    `pending deposit ${depositIndex} proof of depth ${depth} in Pending Deposits container in bytes:\n${proofBytes}`
  );

  return {
    proof: proofBytes,
    generalizedIndex: genIndexPendingDepositContainer,
    root: toHex(pendingDepositsTree.root),
    leaf: toHex(proofObj.leaf),
    depth,
    pendingDeposit,
  };
}

// BeaconBlock.state.balances
async function generateBalancesContainerProof({
  blockView,
  blockTree,
  stateView,
}) {
  // Have to dynamically import the Lodestar API client as its an ESM module
  const { concatGindices, createProof, ProofType } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );

  const generalizedIndex = concatGindices([
    blockView.type.getPathInfo(["stateRoot"]).gindex,
    stateView.type.getPathInfo(["balances"]).gindex,
  ]);
  log(`gen index for balances container in beacon block: ${generalizedIndex}`);

  log(
    `Generating balances container proof to beacon block root ${toHex(
      blockTree.root
    )}`
  );
  const proofObj = createProof(blockTree.rootNode, {
    type: ProofType.single,
    gindex: generalizedIndex,
  });
  log(`Balances container leaf: ${toHex(proofObj.leaf)}`);

  const proofBytes = toHex(concatProof(proofObj));
  const depth = proofObj.witnesses.length;
  log(`Balances container proof of depth ${depth} in bytes:\n${proofBytes}`);

  return {
    proof: proofBytes,
    generalizedIndex,
    root: toHex(blockTree.root),
    leaf: toHex(proofObj.leaf),
  };
}

// BeaconBlock.state.balances[validatorIndex]
// Generates a proof in the Balances container rather than the whole beacon block
async function generateBalanceProof({
  blockView,
  blockTree,
  stateView,
  validatorIndex,
}) {
  // Have to dynamically import the Lodestar API client as its an ESM module
  const { concatGindices, createProof, ProofType } = await esmImport(
    "@chainsafe/persistent-merkle-tree"
  );

  validatorIndex = Number(validatorIndex);

  // Read the validator's balance from the state
  const validatorBalance = stateView.balances.get(validatorIndex);
  log(
    `Validator ${validatorIndex} balance: ${formatUnits(validatorBalance, 9)}`
  );

  // BeaconBlock.state.balances
  const genIndexBalancesContainer = concatGindices([
    blockView.type.getPathInfo(["stateRoot"]).gindex,
    stateView.type.getPathInfo(["balances"]).gindex,
  ]);
  log(
    `gen index for balances container in beacon block: ${genIndexBalancesContainer}`
  );
  const balancesTree = blockTree.getSubtree(genIndexBalancesContainer);

  // BeaconBlock.state.balances[validatorIndex]
  // There are 4 balances per leaf, so we need to divide by 4 which is right shift by 2.
  const balanceIndex = validatorIndex >> 2;
  log(`Balance index in the balances container: ${balanceIndex}`);
  const genIndexBalanceContainer =
    stateView.balances.type.getPropertyGindex(validatorIndex);
  log(`index for balance in balances container: ${genIndexBalanceContainer}`);

  log(`Balances sub tree root: ${toHex(balancesTree.root)}`);

  log(
    `Generating balance in balances container proof to balances container root ${toHex(
      balancesTree.root
    )}`
  );
  const proofObj = createProof(balancesTree.rootNode, {
    type: ProofType.single,
    gindex: genIndexBalanceContainer,
  });
  log(`Balances container leaf: ${toHex(proofObj.leaf)}`);

  const proofBytes = toHex(concatProof(proofObj));
  const depth = proofObj.witnesses.length;
  log(
    `Validator ${validatorIndex} balance proof of depth ${depth} in Balances container in bytes:\n${proofBytes}`
  );

  return {
    proof: proofBytes,
    generalizedIndex: genIndexBalancesContainer,
    root: toHex(balancesTree.root),
    leaf: toHex(proofObj.leaf),
    depth,
    balance: validatorBalance,
  };
}

module.exports = {
  generateDepositSlotProof,
  generateChildRootProof,
  generateFirstPendingDepositSlotProof,
  generateValidatorWithdrawableEpochProof,
  generateValidatorPubKeyProof,
  generatePendingDepositsContainerProof,
  generatePendingDepositProof,
  generateBalancesContainerProof,
  generateBalanceProof,
};
