/**
 * Local Proof Generation Test
 *
 * Tests the full ZK proof generation flow using snarkjs:
 * 1. Build mock Merkle tree state
 * 2. Create valid circuit inputs
 * 3. Generate witness
 * 4. Generate Groth16 proof
 * 5. Verify proof locally
 *
 * Run with: node test/proof-gen.test.js
 */

const { buildPoseidon } = require("circomlibjs");
const snarkjs = require("snarkjs");
const fs = require("fs");
const path = require("path");

const BUILD_DIR = path.join(__dirname, "..", "build");
const KEYS_DIR = path.join(__dirname, "..", "keys");
const TEST_DIR = path.join(__dirname, "..", "test");

// Circuit parameters
const MERKLE_DEPTH = 20;
const BALANCE_BITS = 64;

let poseidon;
let F; // Finite field

/**
 * Initialize Poseidon hasher
 */
async function initPoseidon() {
    poseidon = await buildPoseidon();
    F = poseidon.F;
}

/**
 * Poseidon hash helper
 */
function hash(inputs) {
    const h = poseidon(inputs.map(x => BigInt(x)));
    return F.toString(h);
}

/**
 * Compute UTXO commitment: Poseidon(ownerPubkey, balance, assetId, nonce)
 */
function computeCommitment(ownerPubkey, balance, assetId, nonce) {
    return hash([ownerPubkey, balance, assetId, nonce]);
}

/**
 * Compute nullifier: Poseidon(privkey, commitment)
 */
function computeNullifier(privkey, commitment) {
    return hash([privkey, commitment]);
}

/**
 * Derive public key from private key: Poseidon(privkey)
 */
function derivePubkey(privkey) {
    return hash([privkey]);
}

/**
 * Simple sparse Merkle tree for testing
 */
class SparseMerkleTree {
    constructor(depth) {
        this.depth = depth;
        this.leaves = new Map(); // index -> value
        this.zeroHashes = this._computeZeroHashes();
    }

    _computeZeroHashes() {
        const zeros = ["0"]; // Empty leaf = 0
        for (let i = 1; i <= this.depth; i++) {
            zeros[i] = hash([zeros[i - 1], zeros[i - 1]]);
        }
        return zeros;
    }

    /**
     * Get leaf at index (0 if not set)
     */
    getLeaf(index) {
        return this.leaves.get(index) || "0";
    }

    /**
     * Set leaf at index
     */
    setLeaf(index, value) {
        this.leaves.set(index, value);
    }

    /**
     * Compute root from current leaves
     */
    getRoot() {
        return this._computeNode(0, 0);
    }

    _computeNode(level, index) {
        if (level === this.depth) {
            return this.getLeaf(index);
        }

        const leftChild = this._computeNode(level + 1, index * 2);
        const rightChild = this._computeNode(level + 1, index * 2 + 1);

        // If both children are zero, use precomputed zero hash
        if (leftChild === this.zeroHashes[this.depth - level - 1] &&
            rightChild === this.zeroHashes[this.depth - level - 1]) {
            return this.zeroHashes[this.depth - level];
        }

        return hash([leftChild, rightChild]);
    }

    /**
     * Get Merkle proof for leaf at index
     */
    getProof(index) {
        const pathElements = [];
        const pathIndices = [];

        let currentIndex = index;
        for (let level = this.depth - 1; level >= 0; level--) {
            const isRight = currentIndex % 2;
            const siblingIndex = isRight ? currentIndex - 1 : currentIndex + 1;

            pathIndices.push(isRight ? 1 : 0);
            pathElements.push(this._computeNode(level + 1, siblingIndex));

            currentIndex = Math.floor(currentIndex / 2);
        }

        return { pathElements, pathIndices };
    }

    /**
     * Verify a Merkle proof
     */
    verifyProof(leaf, index, pathElements, pathIndices) {
        let current = leaf;
        for (let i = 0; i < this.depth; i++) {
            if (pathIndices[i] === 0) {
                current = hash([current, pathElements[i]]);
            } else {
                current = hash([pathElements[i], current]);
            }
        }
        return current === this.getRoot();
    }
}

/**
 * Create a mock wallet
 */
function createWallet(privkeyNum) {
    const privkey = privkeyNum.toString();
    const pubkey = derivePubkey(privkey);
    return { privkey, pubkey };
}

/**
 * Create a UTXO
 */
function createUTXO(ownerPubkey, balance, assetId, nonce) {
    const commitment = computeCommitment(ownerPubkey, balance, assetId, nonce);
    return { ownerPubkey, balance, assetId, nonce, commitment };
}

/**
 * Test: Generate and verify a transfer proof
 */
async function testTransferProof() {
    console.log("=== Transfer Proof Generation Test ===\n");

    // Check required files
    const wasmPath = path.join(BUILD_DIR, "transfer_js", "transfer.wasm");
    const zkeyPath = path.join(KEYS_DIR, "transfer_final.zkey");
    const vkeyPath = path.join(KEYS_DIR, "transfer_vkey.json");

    if (!fs.existsSync(wasmPath)) {
        console.error("ERROR: transfer.wasm not found. Run compile.sh first.");
        return false;
    }
    if (!fs.existsSync(zkeyPath)) {
        console.error("ERROR: transfer_final.zkey not found. Run setup.sh first.");
        return false;
    }

    // Create wallets
    console.log("1. Creating mock wallets...");
    const alice = createWallet(111111111);
    const bob = createWallet(222222222);
    console.log(`   Alice pubkey: ${alice.pubkey.substring(0, 20)}...`);
    console.log(`   Bob pubkey: ${bob.pubkey.substring(0, 20)}...`);

    // Create initial state
    console.log("\n2. Building initial Merkle tree state...");
    const tree = new SparseMerkleTree(MERKLE_DEPTH);

    // Alice has 1000 tokens at index 0
    const aliceUTXO = createUTXO(alice.pubkey, "1000", "0", "1");
    tree.setLeaf(0, aliceUTXO.commitment);
    console.log(`   Alice UTXO (idx 0): balance=1000, commitment=${aliceUTXO.commitment.substring(0, 20)}...`);

    // Bob has 500 tokens at index 1
    const bobUTXO = createUTXO(bob.pubkey, "500", "0", "1");
    tree.setLeaf(1, bobUTXO.commitment);
    console.log(`   Bob UTXO (idx 1): balance=500, commitment=${bobUTXO.commitment.substring(0, 20)}...`);

    const oldStateRoot = tree.getRoot();
    console.log(`   Old state root: ${oldStateRoot.substring(0, 20)}...`);

    // Transfer: Alice sends 100 to Bob
    console.log("\n3. Preparing transfer: Alice -> Bob, amount=100...");
    const amount = "100";

    // Compute new UTXOs
    const aliceNewBalance = (BigInt(aliceUTXO.balance) - BigInt(amount)).toString();
    const bobNewBalance = (BigInt(bobUTXO.balance) + BigInt(amount)).toString();

    const aliceNewUTXO = createUTXO(alice.pubkey, aliceNewBalance, "0", "2");
    const bobNewUTXO = createUTXO(bob.pubkey, bobNewBalance, "0", "2");

    console.log(`   Alice new balance: ${aliceNewBalance}`);
    console.log(`   Bob new balance: ${bobNewBalance}`);

    // Compute nullifier
    const nullifier = computeNullifier(alice.privkey, aliceUTXO.commitment);
    console.log(`   Nullifier: ${nullifier.substring(0, 20)}...`);

    // Get Merkle proofs for old state
    const aliceProof = tree.getProof(0);
    const bobProof = tree.getProof(1);

    // Update tree to get new state root
    // First update Alice's leaf
    tree.setLeaf(0, aliceNewUTXO.commitment);
    const intermediateRoot = tree.getRoot();

    // Then update Bob's leaf
    tree.setLeaf(1, bobNewUTXO.commitment);
    const newStateRoot = tree.getRoot();
    console.log(`   New state root: ${newStateRoot.substring(0, 20)}...`);

    // We need to get Bob's proof AFTER Alice's update for the circuit
    // Reset and redo to get correct intermediate proofs
    tree.setLeaf(0, aliceUTXO.commitment);
    tree.setLeaf(1, bobUTXO.commitment);

    // Get Alice's proof from old state
    const senderProofOld = tree.getProof(0);

    // Update Alice, get Bob's proof from intermediate state
    tree.setLeaf(0, aliceNewUTXO.commitment);
    const recipientProofIntermediate = tree.getProof(1);

    // Update Bob to get final state
    tree.setLeaf(1, bobNewUTXO.commitment);
    const finalRoot = tree.getRoot();

    console.log("\n4. Building circuit inputs...");

    // Build circuit input
    const input = {
        // Public inputs
        oldStateRoot: oldStateRoot,
        newStateRoot: finalRoot,
        nullifier: nullifier,
        senderCommitmentNew: aliceNewUTXO.commitment,
        recipientCommitment: bobNewUTXO.commitment,

        // Private inputs - sender
        senderPrivkey: alice.privkey,
        senderBalance: aliceUTXO.balance,
        senderAssetId: aliceUTXO.assetId,
        senderNonce: aliceUTXO.nonce,
        senderPathElements: senderProofOld.pathElements,
        senderPathIndices: senderProofOld.pathIndices,

        // Private inputs - recipient
        recipientPubkey: bob.pubkey,
        recipientBalance: bobUTXO.balance,
        recipientAssetId: bobUTXO.assetId,
        recipientNonce: bobUTXO.nonce,
        recipientPathElements: recipientProofIntermediate.pathElements,
        recipientPathIndices: recipientProofIntermediate.pathIndices,

        // Transfer amount
        amount: amount
    };

    // Save input for debugging
    const inputPath = path.join(TEST_DIR, "transfer_input_real.json");
    fs.writeFileSync(inputPath, JSON.stringify(input, null, 2));
    console.log(`   Saved input to: ${inputPath}`);

    // Generate witness
    console.log("\n5. Generating witness...");
    const startWitness = Date.now();

    const wtnsPath = path.join(TEST_DIR, "transfer.wtns");
    try {
        await snarkjs.wtns.calculate(input, wasmPath, wtnsPath);
        console.log(`   Witness generated in ${Date.now() - startWitness}ms`);
        console.log(`   Saved witness to: ${wtnsPath}`);
    } catch (e) {
        console.error(`   ERROR generating witness: ${e.message}`);
        console.error("   This usually means the circuit constraints are not satisfied.");
        console.error("   Check that Merkle proofs and commitments are computed correctly.");
        return false;
    }

    // Generate proof
    console.log("\n6. Generating Groth16 proof...");
    const startProof = Date.now();

    let proof, publicSignals;
    try {
        const result = await snarkjs.groth16.prove(zkeyPath, wtnsPath);
        proof = result.proof;
        publicSignals = result.publicSignals;
        console.log(`   Proof generated in ${Date.now() - startProof}ms`);
    } catch (e) {
        console.error(`   ERROR generating proof: ${e.message}`);
        return false;
    }

    // Save proof
    const proofPath = path.join(TEST_DIR, "transfer_proof.json");
    const publicPath = path.join(TEST_DIR, "transfer_public.json");
    fs.writeFileSync(proofPath, JSON.stringify(proof, null, 2));
    fs.writeFileSync(publicPath, JSON.stringify(publicSignals, null, 2));
    console.log(`   Saved proof to: ${proofPath}`);
    console.log(`   Saved public signals to: ${publicPath}`);

    // Display public signals
    console.log("\n7. Public signals:");
    console.log(`   [0] oldStateRoot: ${publicSignals[0].substring(0, 20)}...`);
    console.log(`   [1] newStateRoot: ${publicSignals[1].substring(0, 20)}...`);
    console.log(`   [2] nullifier: ${publicSignals[2].substring(0, 20)}...`);
    console.log(`   [3] senderCommitmentNew: ${publicSignals[3].substring(0, 20)}...`);
    console.log(`   [4] recipientCommitment: ${publicSignals[4].substring(0, 20)}...`);

    // Verify proof
    console.log("\n8. Verifying proof locally...");
    const vkey = JSON.parse(fs.readFileSync(vkeyPath, "utf8"));

    const startVerify = Date.now();
    const isValid = await snarkjs.groth16.verify(vkey, publicSignals, proof);
    console.log(`   Verification completed in ${Date.now() - startVerify}ms`);

    if (isValid) {
        console.log("\n   ✓ PROOF VALID!\n");
    } else {
        console.log("\n   ✗ PROOF INVALID!\n");
        return false;
    }

    // Summary
    console.log("=== Summary ===");
    console.log(`Transfer: Alice (1000) -> Bob (500), amount=100`);
    console.log(`Result: Alice (900), Bob (600)`);
    console.log(`Witness generation: ${Date.now() - startWitness}ms`);
    console.log(`Proof generation: ${Date.now() - startProof}ms`);
    console.log(`Proof size: ${JSON.stringify(proof).length} bytes`);
    console.log("");

    return true;
}

/**
 * Main
 */
async function main() {
    console.log("Initializing Poseidon hasher...\n");
    await initPoseidon();

    const success = await testTransferProof();

    if (success) {
        console.log("=== All tests passed! ===");
        console.log("\nThe ZK circuit and proof generation are working correctly.");
        console.log("Next step: Format proof for Soroban contract submission.");
    } else {
        console.log("=== Tests failed ===");
        process.exit(1);
    }
}

main().catch(console.error);
