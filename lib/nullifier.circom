pragma circom 2.1.0;

include "./poseidon.circom";
include "./commitment.circom";
include "./merkle.circom";

/**
 * Nullifier - Compute nullifier for a UTXO
 *
 * nullifier = Poseidon(privkey, commitment)
 *
 * Properties:
 * - Unique per UTXO (commitment is unique due to nonce)
 * - Cannot be computed without private key
 * - Reveals nothing about the UTXO contents
 * - Used to prevent double-spending
 */
template Nullifier() {
    signal input privkey;
    signal input commitment;

    signal output nullifier;

    component hasher = Hash2();
    hasher.in[0] <== privkey;
    hasher.in[1] <== commitment;

    nullifier <== hasher.out;
}

/**
 * NullifierCheck - Verify nullifier is correctly computed
 *
 * Proves: I know the private key that generates this nullifier for this commitment
 */
template NullifierCheck() {
    signal input privkey;
    signal input commitment;
    signal input nullifier;

    // Compute expected nullifier
    component computed = Nullifier();
    computed.privkey <== privkey;
    computed.commitment <== commitment;

    // Verify it matches
    nullifier === computed.nullifier;
}

/**
 * NullifierWithPubkey - Compute nullifier and verify pubkey derivation
 *
 * Combined check that:
 * 1. pubkey = Poseidon(privkey)
 * 2. nullifier = Poseidon(privkey, commitment)
 */
template NullifierWithPubkey() {
    signal input privkey;
    signal input commitment;

    signal output pubkey;
    signal output nullifier;

    // Derive public key
    component pk = PublicKey();
    pk.privkey <== privkey;
    pubkey <== pk.pubkey;

    // Compute nullifier
    component nf = Nullifier();
    nf.privkey <== privkey;
    nf.commitment <== commitment;
    nullifier <== nf.nullifier;
}

/**
 * NullifierAccumulator - Hash multiple nullifiers into accumulator
 *
 * Used for batch settlement where multiple UTXOs are spent.
 * accumulator = Poseidon(Poseidon(...Poseidon(0, n0), n1), ..., nk)
 *
 * @param count - Number of nullifiers to accumulate
 */
template NullifierAccumulator(count) {
    signal input nullifiers[count];
    signal output accumulator;

    signal acc[count + 1];
    acc[0] <== 0;

    component hashers[count];

    for (var i = 0; i < count; i++) {
        hashers[i] = Hash2();
        hashers[i].in[0] <== acc[i];
        hashers[i].in[1] <== nullifiers[i];
        acc[i + 1] <== hashers[i].out;
    }

    accumulator <== acc[count];
}

/**
 * NullifierTreeUpdate - Update nullifier Merkle tree
 *
 * For efficient on-chain verification, nullifiers are stored in a
 * Merkle tree (accumulator). This template computes the new root
 * after inserting a nullifier.
 *
 * @param levels - Merkle tree depth
 */
template NullifierTreeUpdate(levels) {
    signal input nullifier;
    signal input pathElements[levels];
    signal input pathIndices[levels];
    signal input oldRoot;

    signal output newRoot;

    // Import from merkle.circom
    component update = MerkleUpdate(levels);
    update.oldLeaf <== 0; // Empty slot (nullifier not present)
    update.newLeaf <== nullifier; // Insert nullifier
    for (var i = 0; i < levels; i++) {
        update.pathElements[i] <== pathElements[i];
        update.pathIndices[i] <== pathIndices[i];
    }

    // Verify old root
    oldRoot === update.oldRoot;

    // Output new root
    newRoot <== update.newRoot;
}
