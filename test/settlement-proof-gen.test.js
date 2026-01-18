/**
 * Settlement Circuit Proof Generation Test
 *
 * Generates a valid settlement proof with minimal operations
 * (all transfers/deposits/withdrawals disabled) to test the contract.
 *
 * Run with: node test/settlement-proof-gen.test.js
 */

const { buildPoseidon } = require("circomlibjs");
const snarkjs = require("snarkjs");
const fs = require("fs");
const path = require("path");

const BUILD_DIR = path.join(__dirname, "..", "build");
const KEYS_DIR = path.join(__dirname, "..", "keys");
const TEST_DIR = path.join(__dirname);

// Circuit parameters (must match settlement.circom)
const MERKLE_DEPTH = 20;
const MAX_TRANSFERS = 4;
const MAX_DEPOSITS = 2;
const MAX_WITHDRAWALS = 2;
const BALANCE_BITS = 64;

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

/**
 * Compute empty tree root for given depth
 */
function computeEmptyTreeRoot(depth) {
    let current = "0";
    for (let i = 0; i < depth; i++) {
        current = hash([current, current]);
    }
    return current;
}

/**
 * Generate zero array of given length
 */
function zeroArray(length) {
    return Array(length).fill("0");
}

/**
 * Generate 2D zero array
 */
function zeroArray2D(rows, cols) {
    return Array(rows).fill(null).map(() => Array(cols).fill("0"));
}

/**
 * Generate minimal settlement proof (all operations disabled)
 */
async function generateMinimalSettlementProof() {
    console.log("=== Settlement Proof Generation Test ===\n");

    // Check required files
    const wasmPath = path.join(BUILD_DIR, "settlement_js", "settlement.wasm");
    const zkeyPath = path.join(KEYS_DIR, "settlement_final.zkey");
    const vkeyPath = path.join(KEYS_DIR, "settlement_vkey.json");

    if (!fs.existsSync(wasmPath)) {
        console.error("ERROR: settlement.wasm not found. Run compile.sh first.");
        return null;
    }
    if (!fs.existsSync(zkeyPath)) {
        console.error("ERROR: settlement_final.zkey not found. Run setup.sh first.");
        return null;
    }

    // Compute empty tree roots
    console.log("1. Computing empty tree roots...");
    const emptyStateRoot = computeEmptyTreeRoot(MERKLE_DEPTH);
    const emptyNullifierRoot = computeEmptyTreeRoot(MERKLE_DEPTH);
    console.log(`   Empty state root: ${emptyStateRoot.substring(0, 30)}...`);
    console.log(`   Empty nullifier root: ${emptyNullifierRoot.substring(0, 30)}...`);

    // For a no-op batch: old roots = new roots, all operations disabled
    // Deposit hash for empty deposits = hash chain starting from 0
    console.log("\n2. Computing deposit hash (empty)...");
    let depositHash = "0";
    for (let d = 0; d < MAX_DEPOSITS; d++) {
        // Hash(acc, 0) since depositEnabled=0 means commitment*0=0
        depositHash = hash([depositHash, "0"]);
    }
    console.log(`   Deposit hash: ${depositHash.substring(0, 30)}...`);

    console.log("\n3. Building circuit inputs (all operations disabled)...");

    // Build input with all operations disabled
    const input = {
        // PUBLIC INPUTS
        oldStateRoot: emptyStateRoot,
        newStateRoot: emptyStateRoot,  // Same because no operations
        oldNullifierRoot: emptyNullifierRoot,
        newNullifierRoot: emptyNullifierRoot,  // Same because no operations
        depositHash: depositHash,
        withdrawalNullifiers: zeroArray(MAX_WITHDRAWALS),

        // PRIVATE INPUTS - Transfers (all disabled)
        transferEnabled: zeroArray(MAX_TRANSFERS),
        senderPrivkeys: zeroArray(MAX_TRANSFERS),
        senderBalances: zeroArray(MAX_TRANSFERS),
        senderAssetIds: zeroArray(MAX_TRANSFERS),
        senderNonces: zeroArray(MAX_TRANSFERS),
        senderPathElements: zeroArray2D(MAX_TRANSFERS, MERKLE_DEPTH),
        senderPathIndices: zeroArray2D(MAX_TRANSFERS, MERKLE_DEPTH),
        recipientPubkeys: zeroArray(MAX_TRANSFERS),
        recipientBalances: zeroArray(MAX_TRANSFERS),
        recipientAssetIds: zeroArray(MAX_TRANSFERS),
        recipientNonces: zeroArray(MAX_TRANSFERS),
        recipientPathElements: zeroArray2D(MAX_TRANSFERS, MERKLE_DEPTH),
        recipientPathIndices: zeroArray2D(MAX_TRANSFERS, MERKLE_DEPTH),
        amounts: zeroArray(MAX_TRANSFERS),

        // PRIVATE INPUTS - Deposits (all disabled)
        depositEnabled: zeroArray(MAX_DEPOSITS),
        depositAmounts: zeroArray(MAX_DEPOSITS),
        depositAssetIds: zeroArray(MAX_DEPOSITS),
        depositRecipientPubkeys: zeroArray(MAX_DEPOSITS),
        depositNonces: zeroArray(MAX_DEPOSITS),
        depositPathElements: zeroArray2D(MAX_DEPOSITS, MERKLE_DEPTH),
        depositPathIndices: zeroArray2D(MAX_DEPOSITS, MERKLE_DEPTH),

        // PRIVATE INPUTS - Withdrawals (all disabled)
        withdrawalEnabled: zeroArray(MAX_WITHDRAWALS),
        withdrawalPrivkeys: zeroArray(MAX_WITHDRAWALS),
        withdrawalBalances: zeroArray(MAX_WITHDRAWALS),
        withdrawalAssetIds: zeroArray(MAX_WITHDRAWALS),
        withdrawalNonces: zeroArray(MAX_WITHDRAWALS),
        withdrawalPathElements: zeroArray2D(MAX_WITHDRAWALS, MERKLE_DEPTH),
        withdrawalPathIndices: zeroArray2D(MAX_WITHDRAWALS, MERKLE_DEPTH),
        withdrawalAmounts: zeroArray(MAX_WITHDRAWALS),
        nullifierPathElements: zeroArray2D(MAX_WITHDRAWALS, MERKLE_DEPTH),
        nullifierPathIndices: zeroArray2D(MAX_WITHDRAWALS, MERKLE_DEPTH),
    };

    // Save input
    const inputPath = path.join(TEST_DIR, "settlement_input_minimal.json");
    fs.writeFileSync(inputPath, JSON.stringify(input, null, 2));
    console.log(`   Saved input to: ${inputPath}`);

    // Generate witness
    console.log("\n4. Generating witness (this may take a while)...");
    const wtnsPath = path.join(TEST_DIR, "settlement.wtns");
    const startWitness = Date.now();

    try {
        await snarkjs.wtns.calculate(input, wasmPath, wtnsPath);
        console.log(`   Witness generated in ${Date.now() - startWitness}ms`);
    } catch (e) {
        console.error(`   ERROR generating witness: ${e.message}`);
        return null;
    }

    // Generate proof
    console.log("\n5. Generating Groth16 proof (this will take longer)...");
    const startProof = Date.now();

    let proof, publicSignals;
    try {
        const result = await snarkjs.groth16.prove(zkeyPath, wtnsPath);
        proof = result.proof;
        publicSignals = result.publicSignals;
        console.log(`   Proof generated in ${Date.now() - startProof}ms`);
    } catch (e) {
        console.error(`   ERROR generating proof: ${e.message}`);
        return null;
    }

    // Save proof and public signals
    const proofPath = path.join(TEST_DIR, "settlement_proof.json");
    const publicPath = path.join(TEST_DIR, "settlement_public.json");
    fs.writeFileSync(proofPath, JSON.stringify(proof, null, 2));
    fs.writeFileSync(publicPath, JSON.stringify(publicSignals, null, 2));
    console.log(`   Saved proof to: ${proofPath}`);
    console.log(`   Saved public signals to: ${publicPath}`);

    // Display public signals
    console.log("\n6. Public signals:");
    const signalNames = [
        "oldStateRoot",
        "newStateRoot",
        "oldNullifierRoot",
        "newNullifierRoot",
        "depositHash",
        ...Array(MAX_WITHDRAWALS).fill(0).map((_, i) => `withdrawalNullifiers[${i}]`)
    ];
    publicSignals.forEach((signal, i) => {
        const name = signalNames[i] || `unknown[${i}]`;
        console.log(`   [${i}] ${name}: ${signal.substring(0, 30)}...`);
    });

    // Verify proof locally
    console.log("\n7. Verifying proof locally...");
    const vkey = JSON.parse(fs.readFileSync(vkeyPath, "utf8"));
    const startVerify = Date.now();
    const isValid = await snarkjs.groth16.verify(vkey, publicSignals, proof);
    console.log(`   Verification completed in ${Date.now() - startVerify}ms`);

    if (isValid) {
        console.log("\n   ✓ PROOF VALID!\n");
    } else {
        console.log("\n   ✗ PROOF INVALID!\n");
        return null;
    }

    // Format for Soroban
    console.log("8. Formatting for Soroban...");
    const formatter = require("../scripts/soroban-formatter.js");
    const sorobanData = formatter.formatForSoroban(proofPath, publicPath);

    const sorobanPath = path.join(TEST_DIR, "settlement_proof_soroban.json");
    fs.writeFileSync(sorobanPath, JSON.stringify(sorobanData, null, 2));
    console.log(`   Saved Soroban-formatted proof to: ${sorobanPath}`);

    // Summary
    console.log("\n=== Summary ===");
    console.log(`Batch type: Empty (no-op)`);
    console.log(`Transfers: 0, Deposits: 0, Withdrawals: 0`);
    console.log(`Witness time: ${Date.now() - startWitness}ms`);
    console.log(`Proof time: ${Date.now() - startProof}ms`);
    console.log(`Proof size: ${sorobanData.sizes.total} bytes`);
    console.log("");

    return {
        proof,
        publicSignals,
        sorobanData,
        stateRoot: emptyStateRoot,
        nullifierRoot: emptyNullifierRoot
    };
}

async function main() {
    console.log("Initializing Poseidon hasher...\n");
    await initPoseidon();

    const result = await generateMinimalSettlementProof();

    if (result) {
        console.log("=== Settlement proof generation successful! ===");
        console.log("\nReady for contract integration.");
        console.log("\nTo initialize contract:");
        console.log(`  State root: ${result.stateRoot.substring(0, 40)}...`);
        console.log(`  Nullifier root: ${result.nullifierRoot.substring(0, 40)}...`);
    } else {
        console.log("=== Settlement proof generation failed ===");
        process.exit(1);
    }
}

main().catch(console.error);
