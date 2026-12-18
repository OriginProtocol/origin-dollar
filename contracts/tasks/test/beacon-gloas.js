const { expect } = require("chai");

const { assertGloasProgressiveSsz } = require("../../utils/beacon");
const {
  generateDepositSlotProof,
  generateChildRootProof,
  generateFirstPendingDepositSlotProof,
} = require("../../utils/proofs");
const { toHex } = require("../../utils/units");
const { createHash } = require("crypto");
const esmImport = new Function("specifier", "return import(specifier)");

describe("Glamsterdam beacon proof support", () => {
  it("uses Lodestar Gloas Progressive SSZ types for strategy proof paths", async () => {
    await assertGloasProgressiveSsz();

    const { ssz } = await esmImport("@lodestar/types");
    const fields = ssz.gloas.BeaconState.fields;

    expect(fields.validators.constructor.name).to.equal(
      "ProgressiveListCompositeType"
    );
    expect(fields.balances.constructor.name).to.equal(
      "ProgressiveListBasicType"
    );
    expect(fields.pendingDeposits.constructor.name).to.equal(
      "ProgressiveListCompositeType"
    );
  });

  it("anchors Gloas block-root proof paths below scalar Fulu leaves", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    const { Tree } = await esmImport("@chainsafe/persistent-merkle-tree");
    const fulu = ssz.fulu.BeaconState;
    const gloas = ssz.gloas.BeaconState;

    expect(ssz.fulu.BeaconBlock.getPropertyGindex("stateRoot")).to.equal(11n);
    expect(ssz.gloas.BeaconBlock.getPropertyGindex("stateRoot")).to.equal(11n);

    // The router relies on these exact layouts to reject a lingering Fulu root
    // after the transition delay. The Gloas paths descend below uint64 leaves
    // in the Fulu tree, where there can be no Merkle children.
    expect(fulu.getPropertyGindex("nextWithdrawalIndex")).to.equal(89n);
    expect(fulu.fields.nextWithdrawalIndex.isBasic).to.equal(true);
    expect(fulu.fields.nextWithdrawalIndex.fixedSize).to.equal(8);
    expect(gloas.getPropertyGindex("validators")).to.equal(358n);
    expect(gloas.getPropertyGindex("balances")).to.equal(359n);
    expect(gloas.getPropertyGindex("validators") >> 2n).to.equal(89n);
    expect(gloas.getPropertyGindex("balances") >> 2n).to.equal(89n);

    expect(fulu.getPropertyGindex("depositRequestsStartIndex")).to.equal(92n);
    expect(fulu.fields.depositRequestsStartIndex.isBasic).to.equal(true);
    expect(fulu.fields.depositRequestsStartIndex.fixedSize).to.equal(8);
    expect(gloas.getPropertyGindex("pendingDeposits")).to.equal(2957n);
    expect(gloas.getPropertyGindex("pendingDeposits") >> 5n).to.equal(92n);

    const state = fulu.defaultViewDU();
    state.nextWithdrawalIndex = 123;
    state.depositRequestsStartIndex = 456n;
    state.commit();
    const tree = new Tree(state.node);
    expect(tree.getNode(89n).isLeaf()).to.equal(true);
    expect(tree.getNode(92n).isLeaf()).to.equal(true);
    for (const field of ["validators", "balances", "pendingDeposits"]) {
      expect(() => tree.getNode(gloas.getPropertyGindex(field))).to.throw(
        "found leaf"
      );
    }
  });

  it("derives the validator and pending deposit paths used by strategy tests", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    const { concatGindices, toGindex } = await esmImport(
      "@chainsafe/persistent-merkle-tree"
    );
    const state = ssz.gloas.BeaconState;
    const stateRoot = ssz.gloas.BeaconBlock.getPropertyGindex("stateRoot");
    // Lodestar's optimized node-struct types expose the container root, so
    // compose the field path from their fixed field order and depth.
    const fieldGindex = (type, name) =>
      toGindex(type.depth, BigInt(Object.keys(type.fields).indexOf(name)));

    expect(
      concatGindices([
        stateRoot,
        state.getPathInfo(["validators", 1]).gindex,
        fieldGindex(ssz.gloas.Validator, "pubkey"),
      ])
    ).to.equal(747072n);
    expect(
      concatGindices([
        stateRoot,
        state.getPathInfo(["validators", 1]).gindex,
        fieldGindex(ssz.gloas.Validator, "withdrawableEpoch"),
      ])
    ).to.equal(747079n);
    expect(
      concatGindices([
        stateRoot,
        state.getPathInfo(["pendingDeposits", 0]).gindex,
        fieldGindex(ssz.gloas.PendingDeposit, "slot"),
      ])
    ).to.equal(749988n);
  });

  it("gets list-relative generalized indices from Lodestar list types", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    const fields = ssz.gloas.BeaconState.fields;

    expect(fields.validators.getPropertyGindex(100).toString()).to.equal(
      "24079"
    );
    expect(fields.balances.getPropertyGindex(100).toString()).to.equal("2948");
    expect(fields.pendingDeposits.getPropertyGindex(100).toString()).to.equal(
      "24079"
    );
  });

  it("proves empty Gloas queue length and preserves the legacy empty entry proof", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    for (const [fork, expectedGindex, expectedWitnesses] of [
      ["gloas", 46875n, 15],
      ["fulu", 198105366528n, 37],
    ]) {
      const { BeaconState, BeaconBlock } = ssz[fork];
      const stateView = BeaconState.defaultView();
      const block = BeaconBlock.defaultValue();
      block.stateRoot = stateView.hashTreeRoot();
      const blockView = BeaconBlock.toView(block);
      const blockTree = blockView.tree.clone();
      blockTree.setNode(11n, stateView.node);
      const proof = await generateFirstPendingDepositSlotProof({
        blockView,
        blockTree,
        stateView,
        test: true,
      });
      expect(proof.isEmpty).to.equal(true);
      expect(proof.slot).to.equal(1);
      expect(proof.generalizedIndex).to.equal(expectedGindex);
      expect(proof.leaf).to.equal(toHex(new Uint8Array(32)));
      expect((proof.proof.length - 2) / 64).to.equal(expectedWitnesses);
      expect(proof.root).to.equal(toHex(blockView.hashTreeRoot()));
    }
  });

  it("proves the first pending deposit slot for a nonempty Gloas queue", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    const { BeaconState, BeaconBlock, PendingDeposit } = ssz.gloas;
    const state = BeaconState.defaultValue();
    const deposit = PendingDeposit.defaultValue();
    deposit.slot = 123456;
    state.pendingDeposits = [deposit];
    const stateView = BeaconState.toView(state);
    const block = BeaconBlock.defaultValue();
    block.stateRoot = stateView.hashTreeRoot();
    const blockView = BeaconBlock.toView(block);
    const blockTree = blockView.tree.clone();
    blockTree.setNode(11n, stateView.node);

    const proof = await generateFirstPendingDepositSlotProof({
      blockView,
      blockTree,
      stateView,
    });
    expect(proof.isEmpty).to.equal(false);
    expect(proof.slot).to.equal(deposit.slot);
    expect(proof.generalizedIndex).to.equal(749988n);
    expect((proof.proof.length - 2) / 64).to.equal(19);
    const slotRoot = Buffer.alloc(32);
    slotRoot.writeBigUInt64LE(BigInt(deposit.slot));
    expect(proof.leaf).to.equal(toHex(slotRoot));
  });

  it("proves the parent and child slots from Lodestar data after missed slots", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    const parentValue = ssz.gloas.BeaconBlock.defaultValue();
    parentValue.slot = 100_000;
    const parent = ssz.gloas.BeaconBlock.toView(parentValue);
    const childValue = ssz.gloas.BeaconBlock.defaultValue();
    childValue.slot = parent.slot + 3;
    childValue.parentRoot = parent.hashTreeRoot();
    const deposit = ssz.gloas.DepositRequest.defaultValue();
    deposit.pubkey[0] = 1;
    deposit.amount = 32_000_000_000;
    deposit.index = 12345n;
    // Recover the matching deposit data even when there are other requests.
    childValue.body.parentExecutionRequests.deposits = [
      ssz.gloas.DepositRequest.defaultValue(),
      deposit,
    ];
    const child = ssz.gloas.BeaconBlock.toView(childValue);
    const depositId = toHex(
      ssz.gloas.PendingDeposit.hashTreeRoot({ ...deposit, slot: parent.slot })
    );
    const { proof, canonicalRoot } = await generateDepositSlotProof({
      parent,
      child,
      depositId,
    });
    expect(proof.childHeader.slot).to.equal(parent.slot + 3);
    expect(canonicalRoot).to.equal(
      toHex(
        ssz.gloas.PendingDeposit.hashTreeRoot({ ...deposit, slot: child.slot })
      )
    );

    const rootFromProof = (leaf, proof, gindex) => {
      const witnesses = Buffer.from(proof.slice(2), "hex");
      for (let i = 0; i < witnesses.length; i += 32) {
        const sibling = witnesses.subarray(i, i + 32);
        const pair = gindex & 1n ? [sibling, leaf] : [leaf, sibling];
        leaf = createHash("sha256").update(Buffer.concat(pair)).digest();
        gindex >>= 1n;
      }
      expect(gindex).to.equal(1n);
      return toHex(leaf);
    };
    const { childHeader } = proof;
    const headerRoot = ssz.gloas.BeaconBlockHeader.hashTreeRoot({
      ...childHeader,
      parentRoot: Buffer.from(childHeader.parentRoot.slice(2), "hex"),
      stateRoot: Buffer.from(childHeader.stateRoot.slice(2), "hex"),
      bodyRoot: Buffer.from(childHeader.bodyRoot.slice(2), "hex"),
    });
    expect(toHex(headerRoot)).to.equal(toHex(child.hashTreeRoot()));
    expect(proof.depositDataRoot).to.equal(
      toHex(ssz.gloas.DepositData.hashTreeRoot(deposit))
    );
    const parentSlotRoot = Buffer.alloc(32);
    parentSlotRoot.writeBigUInt64LE(BigInt(parent.slot));
    expect(rootFromProof(parentSlotRoot, proof.parentSlotProof, 8n)).to.equal(
      toHex(parent.hashTreeRoot())
    );
  });

  it("generates child inclusion proofs from recent block roots and historical summaries", async () => {
    const { ssz } = await esmImport("@lodestar/types");
    const { concatGindices } = await esmImport(
      "@chainsafe/persistent-merkle-tree"
    );
    const childValue = ssz.gloas.BeaconBlock.defaultValue();
    childValue.slot = 100_000;
    const child = ssz.gloas.BeaconBlock.toView(childValue);
    const childRoot = child.hashTreeRoot();
    const blockIndex = child.slot % 8192;
    const makeAnchor = (slot, stateView) => {
      const value = ssz.gloas.BeaconBlock.defaultValue();
      value.slot = slot;
      value.stateRoot = stateView.hashTreeRoot();
      const blockView = ssz.gloas.BeaconBlock.toView(value);
      const blockTree = blockView.tree.clone();
      blockTree.setNode(11n, stateView.node);
      return { blockView, blockTree, stateView };
    };
    const direct = await generateChildRootProof({
      child,
      anchor: { blockView: child, blockTree: child.tree },
    });
    expect(direct.childRootProof).to.equal("0x");
    const recentState = ssz.gloas.BeaconState.defaultView();
    recentState.blockRoots.set(blockIndex, childRoot);
    const recent = makeAnchor(child.slot + 3, recentState);
    const recentProof = await generateChildRootProof({ child, anchor: recent });
    expect((recentProof.childRootProof.length - 2) / 64).to.equal(24);

    // Reconstruct a historical vector whose last two slots were missed.
    const periodEnd = child.slot - blockIndex + 8192;
    const lastSlot = periodEnd - 3;
    const lastState = ssz.gloas.BeaconState.defaultView();
    lastState.blockRoots.set(blockIndex, childRoot);
    const last = makeAnchor(lastSlot, lastState);
    const expectedRoots = lastState.blockRoots.clone();
    for (let slot = lastSlot; slot < periodEnd; slot++)
      expectedRoots.set(slot % 8192, last.blockView.hashTreeRoot());
    const historyState = ssz.gloas.BeaconState.defaultView();
    historyState.historicalSummaries.push(
      ssz.gloas.HistoricalSummary.toView({
        blockSummaryRoot: expectedRoots.hashTreeRoot(),
        stateSummaryRoot: new Uint8Array(32),
      })
    );
    const history = makeAnchor(periodEnd + 8192, historyState);
    const historicalProof = await generateChildRootProof({
      child,
      anchor: history,
      getBlockView: async (slot) => (slot === lastSlot ? last : null),
      getBlock: async () => last,
    });
    expect(historicalProof.historicalSummaryIndex).to.equal(0);
    const historicalGindex = concatGindices([
      11n,
      historyState.type.getPathInfo([
        "historicalSummaries",
        0,
        "blockSummaryRoot",
      ]).gindex,
      BigInt(8192 + blockIndex),
    ]);
    expect((historicalProof.childRootProof.length - 2) / 64).to.equal(
      historicalGindex.toString(2).length - 1
    );
  });
});
