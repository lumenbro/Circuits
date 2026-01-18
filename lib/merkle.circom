pragma circom 2.1.0;

include "./poseidon.circom";
include "../node_modules/circomlib/circuits/mux1.circom";
include "../node_modules/circomlib/circuits/comparators.circom";
include "../node_modules/circomlib/circuits/bitify.circom";

/**
 * MerkleProof - Verify a leaf exists in a Merkle tree
 *
 * @param levels - Depth of the Merkle tree
 *
 * Inputs:
 *   - leaf: The leaf value to verify
 *   - pathElements[levels]: Sibling hashes along the path
 *   - pathIndices[levels]: 0 if leaf is left child, 1 if right child
 *   - root: Expected Merkle root
 *
 * Outputs:
 *   - valid: 1 if proof is valid, 0 otherwise (implicit via constraint)
 */
template MerkleProof(levels) {
    signal input leaf;
    signal input pathElements[levels];
    signal input pathIndices[levels];
    signal input root;

    component hashers[levels];
    component mux[levels][2];

    signal levelHashes[levels + 1];
    levelHashes[0] <== leaf;

    for (var i = 0; i < levels; i++) {
        // pathIndices[i] must be 0 or 1
        pathIndices[i] * (1 - pathIndices[i]) === 0;

        // Select left and right children based on path index
        mux[i][0] = Mux1();
        mux[i][0].c[0] <== levelHashes[i];
        mux[i][0].c[1] <== pathElements[i];
        mux[i][0].s <== pathIndices[i];

        mux[i][1] = Mux1();
        mux[i][1].c[0] <== pathElements[i];
        mux[i][1].c[1] <== levelHashes[i];
        mux[i][1].s <== pathIndices[i];

        // Hash the pair
        hashers[i] = HashLeftRight();
        hashers[i].left <== mux[i][0].out;
        hashers[i].right <== mux[i][1].out;

        levelHashes[i + 1] <== hashers[i].hash;
    }

    // Verify computed root matches expected root
    root === levelHashes[levels];
}

/**
 * MerkleUpdate - Compute new root after updating a leaf
 *
 * @param levels - Depth of the Merkle tree
 *
 * Inputs:
 *   - oldLeaf: Current leaf value
 *   - newLeaf: New leaf value
 *   - pathElements[levels]: Sibling hashes
 *   - pathIndices[levels]: Path direction (0=left, 1=right)
 *
 * Outputs:
 *   - oldRoot: Root before update
 *   - newRoot: Root after update
 */
template MerkleUpdate(levels) {
    signal input oldLeaf;
    signal input newLeaf;
    signal input pathElements[levels];
    signal input pathIndices[levels];

    signal output oldRoot;
    signal output newRoot;

    component oldHashers[levels];
    component newHashers[levels];
    component oldMux[levels][2];
    component newMux[levels][2];

    signal oldLevelHashes[levels + 1];
    signal newLevelHashes[levels + 1];

    oldLevelHashes[0] <== oldLeaf;
    newLevelHashes[0] <== newLeaf;

    for (var i = 0; i < levels; i++) {
        // pathIndices[i] must be 0 or 1
        pathIndices[i] * (1 - pathIndices[i]) === 0;

        // Old tree computation
        oldMux[i][0] = Mux1();
        oldMux[i][0].c[0] <== oldLevelHashes[i];
        oldMux[i][0].c[1] <== pathElements[i];
        oldMux[i][0].s <== pathIndices[i];

        oldMux[i][1] = Mux1();
        oldMux[i][1].c[0] <== pathElements[i];
        oldMux[i][1].c[1] <== oldLevelHashes[i];
        oldMux[i][1].s <== pathIndices[i];

        oldHashers[i] = HashLeftRight();
        oldHashers[i].left <== oldMux[i][0].out;
        oldHashers[i].right <== oldMux[i][1].out;

        oldLevelHashes[i + 1] <== oldHashers[i].hash;

        // New tree computation (same path, different leaf)
        newMux[i][0] = Mux1();
        newMux[i][0].c[0] <== newLevelHashes[i];
        newMux[i][0].c[1] <== pathElements[i];
        newMux[i][0].s <== pathIndices[i];

        newMux[i][1] = Mux1();
        newMux[i][1].c[0] <== pathElements[i];
        newMux[i][1].c[1] <== newLevelHashes[i];
        newMux[i][1].s <== pathIndices[i];

        newHashers[i] = HashLeftRight();
        newHashers[i].left <== newMux[i][0].out;
        newHashers[i].right <== newMux[i][1].out;

        newLevelHashes[i + 1] <== newHashers[i].hash;
    }

    oldRoot <== oldLevelHashes[levels];
    newRoot <== newLevelHashes[levels];
}

/**
 * MerkleMultiUpdate - Update multiple leaves and compute new root
 * Used for batch settlements where multiple UTXOs change
 *
 * @param levels - Depth of the Merkle tree
 * @param numLeaves - Number of leaves to update
 *
 * Note: For simplicity, this processes updates sequentially.
 * Each update uses the intermediate root from the previous update.
 */
template MerkleMultiUpdate(levels, numLeaves) {
    signal input oldLeaves[numLeaves];
    signal input newLeaves[numLeaves];
    signal input pathElements[numLeaves][levels];
    signal input pathIndices[numLeaves][levels];

    signal output oldRoot;
    signal output newRoot;

    component updates[numLeaves];
    signal intermediateRoots[numLeaves + 1];

    // First update uses the actual old root
    updates[0] = MerkleUpdate(levels);
    updates[0].oldLeaf <== oldLeaves[0];
    updates[0].newLeaf <== newLeaves[0];
    for (var j = 0; j < levels; j++) {
        updates[0].pathElements[j] <== pathElements[0][j];
        updates[0].pathIndices[j] <== pathIndices[0][j];
    }

    intermediateRoots[0] <== updates[0].oldRoot;
    intermediateRoots[1] <== updates[0].newRoot;

    // Subsequent updates chain from previous
    for (var i = 1; i < numLeaves; i++) {
        updates[i] = MerkleUpdate(levels);
        updates[i].oldLeaf <== oldLeaves[i];
        updates[i].newLeaf <== newLeaves[i];
        for (var j = 0; j < levels; j++) {
            updates[i].pathElements[j] <== pathElements[i][j];
            updates[i].pathIndices[j] <== pathIndices[i][j];
        }

        // Verify the old root of this update matches new root of previous
        // This ensures all path elements are consistent
        intermediateRoots[i] === updates[i].oldRoot;
        intermediateRoots[i + 1] <== updates[i].newRoot;
    }

    oldRoot <== intermediateRoots[0];
    newRoot <== intermediateRoots[numLeaves];
}

/**
 * LeafIndex - Convert path indices to leaf index
 * @param levels - Number of levels in path
 */
template LeafIndex(levels) {
    signal input pathIndices[levels];
    signal output index;

    signal acc[levels + 1];
    acc[0] <== 0;

    for (var i = 0; i < levels; i++) {
        acc[i + 1] <== acc[i] * 2 + pathIndices[i];
    }

    index <== acc[levels];
}
