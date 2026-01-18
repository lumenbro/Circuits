/**
 * Real Transfer Test
 *
 * Tests a complete transfer flow:
 * 1. Create L2 wallets (BN254 keys)
 * 2. Initialize state with UTXOs (simulating deposits)
 * 3. Generate transfer proof
 * 4. Verify locally
 *
 * Run with: node test/real-transfer.test.js
 */

const { buildPoseidon } = require("circomlibjs");
const snarkjs = require("snarkjs");
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const BUILD_DIR = path.join(__dirname, "..", "build");
const KEYS_DIR = path.join(__dirname, "..", "keys");
const TEST_DIR = path.join(__dirname);

// Circuit parameters
const MERKLE_DEPTH = 20;

let poseidon;
let F;

async function initPoseidon() {
    poseidon = await buildPoseidon();
    F = poseidon.F;
}

function hash(inputs) {
    const h = poseidon(inputs.map(x => BigInt(x)));
    return F.toString(h);
}

// ============================================
// L2 WALLET
// ============================================

class L2Wallet {
    constructor(privkey) {
        // Private key is a BN254 scalar (field element)
        this.privkey = privkey;
        // Public key is Poseidon(privkey)
        this.pubkey = hash([privkey]);
    }

    static generate() {
        // Generate random 31-byte number (to stay within BN254 scalar field)
        const bytes = crypto.randomBytes(31);
        const privkey = BigInt('0x' + bytes.toString('hex')).toString();
        return new L2Wallet(privkey);
    }

    static fromSeed(seed) {
        // Deterministic key from seed (for reproducible tests)
        const h = crypto.createHash('sha256').update(seed).digest();
        // Take first 31 bytes to stay in field
        const privkey = BigInt('0x' + h.slice(0, 31).toString('hex')).toString();
        return new L2Wallet(privkey);
    }

    toString() {
        return `L2Wallet(pubkey=${this.pubkey.substring(0, 20)}...)`;
    }
}

// ============================================
// UTXO
// ============================================

class UTXO {
    constructor(owner, balance, assetId, nonce) {
        this.ownerPubkey = owner.pubkey;
        this.balance = balance.toString();
        this.assetId = assetId.toString();
        this.nonce = nonce.toString();
        // Commitment = Poseidon(ownerPubkey, balance, assetId, nonce)
        this.commitment = hash([this.ownerPubkey, this.balance, this.assetId, this.nonce]);
    }

    toString() {
        return `UTXO(balance=${this.balance}, commitment=${this.commitment.substring(0, 16)}...)`;
    }
}

// ============================================
// SPARSE MERKLE TREE
// ============================================

class SparseMerkleTree {
    constructor(depth) {
        this.depth = depth;
        this.leaves = new Map();
        this.zeroHashes = this._computeZeroHashes();
    }

    _computeZeroHashes() {
        const zeros = ["0"];
        for (let i = 1; i <= this.depth; i++) {
            zeros[i] = hash([zeros[i - 1], zeros[i - 1]]);
        }
        return zeros;
    }

    getLeaf(index) {
        return this.leaves.get(index) || "0";
    }

    setLeaf(index, value) {
        this.leaves.set(index, value);
    }

    getRoot() {
        return this._computeNode(0, 0);
    }

    _computeNode(level, index) {
        if (level === this.depth) {
            return this.getLeaf(index);
        }
        const left = this._computeNode(level + 1, index * 2);
        const right = this._computeNode(level + 1, index * 2 + 1);
        if (left === this.zeroHashes[this.depth - level - 1] &&
            right === this.zeroHashes[this.depth - level - 1]) {
            return this.zeroHashes[this.depth - level];
        }
        return hash([left, right]);
    }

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
}

// ============================================
// L2 STATE MANAGER
// ============================================

class L2State {
    constructor() {
        this.tree = new SparseMerkleTree(MERKLE_DEPTH);
        this.utxos = new Map(); // index -> UTXO
        this.nextIndex = 0;
    }

    // Simulate a deposit by adding a UTXO
    deposit(wallet, amount, assetId = 0) {
        const utxo = new UTXO(wallet, amount, assetId, this.nextIndex);
        const index = this.nextIndex++;
        this.tree.setLeaf(index, utxo.commitment);
        this.utxos.set(index, utxo);
        console.log(`  Deposited ${amount} to ${wallet.toString()} at index ${index}`);
        return { utxo, index };
    }

    getRoot() {
        return this.tree.getRoot();
    }

    getProof(index) {
        return this.tree.getProof(index);
    }

    getUTXO(index) {
        return this.utxos.get(index);
    }
}

// ============================================
// TRANSFER PROOF GENERATOR
// ============================================

async function generateTransferProof(
    state,
    sender,
    senderUtxoIndex,
    recipient,
    recipientUtxoIndex,
    amount
) {
    const wasmPath = path.join(BUILD_DIR, "transfer_js", "transfer.wasm");
    const zkeyPath = path.join(KEYS_DIR, "transfer_final.zkey");

    if (!fs.existsSync(wasmPath) || !fs.existsSync(zkeyPath)) {
        throw new Error("Circuit not compiled or setup not done");
    }

    // Get sender and recipient UTXOs
    const senderUtxo = state.getUTXO(senderUtxoIndex);
    const recipientUtxo = state.getUTXO(recipientUtxoIndex);

    if (BigInt(senderUtxo.balance) < BigInt(amount)) {
        throw new Error("Insufficient balance");
    }

    // Compute nullifier
    const nullifier = hash([sender.privkey, senderUtxo.commitment]);

    // Get Merkle proofs
    const senderProof = state.getProof(senderUtxoIndex);
    const oldStateRoot = state.getRoot();

    // Create new UTXOs
    const senderNewBalance = (BigInt(senderUtxo.balance) - BigInt(amount)).toString();
    const recipientNewBalance = (BigInt(recipientUtxo.balance) + BigInt(amount)).toString();

    const senderNewUtxo = new UTXO(
        { pubkey: sender.pubkey },
        senderNewBalance,
        senderUtxo.assetId,
        BigInt(senderUtxo.nonce) + 1n
    );

    const recipientNewUtxo = new UTXO(
        { pubkey: recipient.pubkey },
        recipientNewBalance,
        recipientUtxo.assetId,
        BigInt(recipientUtxo.nonce) + 1n
    );

    // Update state for intermediate proof
    state.tree.setLeaf(senderUtxoIndex, senderNewUtxo.commitment);
    const recipientProof = state.getProof(recipientUtxoIndex);

    // Update recipient
    state.tree.setLeaf(recipientUtxoIndex, recipientNewUtxo.commitment);
    const newStateRoot = state.getRoot();

    // Build circuit input
    const input = {
        oldStateRoot,
        newStateRoot,
        nullifier,
        senderCommitmentNew: senderNewUtxo.commitment,
        recipientCommitment: recipientNewUtxo.commitment,

        senderPrivkey: sender.privkey,
        senderBalance: senderUtxo.balance,
        senderAssetId: senderUtxo.assetId,
        senderNonce: senderUtxo.nonce,
        senderPathElements: senderProof.pathElements,
        senderPathIndices: senderProof.pathIndices,

        recipientPubkey: recipient.pubkey,
        recipientBalance: recipientUtxo.balance,
        recipientAssetId: recipientUtxo.assetId,
        recipientNonce: recipientUtxo.nonce,
        recipientPathElements: recipientProof.pathElements,
        recipientPathIndices: recipientProof.pathIndices,

        amount: amount.toString()
    };

    // Generate witness
    const wtnsPath = path.join(TEST_DIR, "transfer_real.wtns");
    await snarkjs.wtns.calculate(input, wasmPath, wtnsPath);

    // Generate proof
    const { proof, publicSignals } = await snarkjs.groth16.prove(zkeyPath, wtnsPath);

    return {
        proof,
        publicSignals,
        nullifier,
        senderNewUtxo,
        recipientNewUtxo,
        oldStateRoot,
        newStateRoot
    };
}

// ============================================
// MAIN TEST
// ============================================

async function main() {
    console.log("=== Real Transfer Test ===\n");

    await initPoseidon();

    // 1. Create L2 wallets
    console.log("1. Creating L2 wallets...");
    const alice = L2Wallet.fromSeed("alice-stellar-l2-wallet");
    const bob = L2Wallet.fromSeed("bob-stellar-l2-wallet");
    console.log(`   Alice: ${alice.toString()}`);
    console.log(`   Bob: ${bob.toString()}`);

    // 2. Initialize state with deposits
    console.log("\n2. Simulating deposits (L1 -> L2)...");
    const state = new L2State();
    const { index: aliceIndex } = state.deposit(alice, 1000000000, 0); // 1000 XLM in stroops
    const { index: bobIndex } = state.deposit(bob, 500000000, 0);      // 500 XLM

    console.log(`   Initial state root: ${state.getRoot().substring(0, 30)}...`);

    // 3. Generate transfer proof: Alice sends 100 XLM to Bob
    console.log("\n3. Generating transfer proof (Alice -> Bob, 100 XLM)...");
    const transferAmount = 100000000; // 100 XLM in stroops

    const startTime = Date.now();
    const result = await generateTransferProof(
        state,
        alice, aliceIndex,
        bob, bobIndex,
        transferAmount
    );
    const proofTime = Date.now() - startTime;

    console.log(`   Proof generated in ${proofTime}ms`);
    console.log(`   Nullifier: ${result.nullifier.substring(0, 30)}...`);
    console.log(`   Old state root: ${result.oldStateRoot.substring(0, 30)}...`);
    console.log(`   New state root: ${result.newStateRoot.substring(0, 30)}...`);

    // 4. Verify proof locally
    console.log("\n4. Verifying proof locally...");
    const vkeyPath = path.join(KEYS_DIR, "transfer_vkey.json");
    const vkey = JSON.parse(fs.readFileSync(vkeyPath, "utf8"));

    const isValid = await snarkjs.groth16.verify(vkey, result.publicSignals, result.proof);
    console.log(`   Proof valid: ${isValid ? "✓ YES" : "✗ NO"}`);

    // 5. Summary
    console.log("\n=== Transfer Summary ===");
    console.log(`From: Alice (pubkey: ${alice.pubkey.substring(0, 20)}...)`);
    console.log(`To: Bob (pubkey: ${bob.pubkey.substring(0, 20)}...)`);
    console.log(`Amount: ${transferAmount / 10000000} XLM`);
    console.log(`Alice balance: 1000 -> ${(1000000000 - transferAmount) / 10000000} XLM`);
    console.log(`Bob balance: 500 -> ${(500000000 + transferAmount) / 10000000} XLM`);
    console.log(`Proof time: ${proofTime}ms`);
    console.log(`Proof size: ${JSON.stringify(result.proof).length} bytes`);

    // Save for contract submission
    const outputPath = path.join(TEST_DIR, "real_transfer_proof.json");
    fs.writeFileSync(outputPath, JSON.stringify({
        proof: result.proof,
        publicSignals: result.publicSignals,
        transfer: {
            from: alice.pubkey,
            to: bob.pubkey,
            amount: transferAmount
        }
    }, null, 2));
    console.log(`\nProof saved to: ${outputPath}`);

    if (isValid) {
        console.log("\n✓ Real transfer proof generation successful!");
        console.log("  This proof could be submitted to the settlement contract.");
    } else {
        console.log("\n✗ Proof verification failed!");
        process.exit(1);
    }
}

main().catch(console.error);
