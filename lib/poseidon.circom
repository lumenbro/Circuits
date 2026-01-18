pragma circom 2.1.0;

// Poseidon hash wrappers for the settlement circuit
// Uses circomlib's optimized Poseidon implementation

include "../node_modules/circomlib/circuits/poseidon.circom";

/**
 * Hash2 - Poseidon hash with 2 inputs
 * Standard 2-to-1 compression function
 */
template Hash2() {
    signal input in[2];
    signal output out;

    component hasher = Poseidon(2);
    hasher.inputs[0] <== in[0];
    hasher.inputs[1] <== in[1];

    out <== hasher.out;
}

/**
 * Hash3 - Poseidon hash with 3 inputs
 * Used for commitments: Poseidon(a, b, c)
 */
template Hash3() {
    signal input in[3];
    signal output out;

    component hasher = Poseidon(3);
    hasher.inputs[0] <== in[0];
    hasher.inputs[1] <== in[1];
    hasher.inputs[2] <== in[2];

    out <== hasher.out;
}

/**
 * Hash4 - Poseidon hash with 4 inputs
 * Used for UTXO commitments: Poseidon(pubkey, balance, asset_id, nonce)
 */
template Hash4() {
    signal input in[4];
    signal output out;

    component hasher = Poseidon(4);
    hasher.inputs[0] <== in[0];
    hasher.inputs[1] <== in[1];
    hasher.inputs[2] <== in[2];
    hasher.inputs[3] <== in[3];

    out <== hasher.out;
}

/**
 * Hash5 - Poseidon hash with 5 inputs
 * Used for extended commitments or batch hashing
 */
template Hash5() {
    signal input in[5];
    signal output out;

    component hasher = Poseidon(5);
    for (var i = 0; i < 5; i++) {
        hasher.inputs[i] <== in[i];
    }

    out <== hasher.out;
}

/**
 * HashLeftRight - Standard Merkle node hash
 * Used for Merkle tree construction
 */
template HashLeftRight() {
    signal input left;
    signal input right;
    signal output hash;

    component hasher = Poseidon(2);
    hasher.inputs[0] <== left;
    hasher.inputs[1] <== right;

    hash <== hasher.out;
}

/**
 * HashChain - Hash a chain of values iteratively
 * out = Hash(Hash(...Hash(in[0], in[1]), in[2])..., in[n-1])
 */
template HashChain(n) {
    signal input in[n];
    signal output out;

    component hashers[n-1];

    hashers[0] = Hash2();
    hashers[0].in[0] <== in[0];
    hashers[0].in[1] <== in[1];

    for (var i = 1; i < n-1; i++) {
        hashers[i] = Hash2();
        hashers[i].in[0] <== hashers[i-1].out;
        hashers[i].in[1] <== in[i+1];
    }

    out <== hashers[n-2].out;
}
