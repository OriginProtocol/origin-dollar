const { expect } = require("chai");

const { assertGloasProgressiveSsz } = require("../../utils/beacon");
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
});
