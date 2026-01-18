/**
 * Contract Integration Script
 *
 * Generates Stellar CLI commands for:
 * 1. Initializing the settlement contract with VK
 * 2. Submitting settlement proofs
 *
 * Usage: node scripts/contract-integration.js [init|settle]
 */

const fs = require("fs");
const path = require("path");

const KEYS_DIR = path.join(__dirname, "..", "keys");
const TEST_DIR = path.join(__dirname, "..", "test");

// Contract configuration
const CONTRACT_ID = "CBTUW7B3TEJOJESMSOVZIXQXW6ISGV3KYB2BL4UGPZA5EBMP2LHTM67L";
const NETWORK = "testnet";
const SOURCE_ACCOUNT = "deployer"; // Use configured identity

/**
 * Convert decimal string to 32-byte hex (little-endian for Soroban)
 */
function decimalToBytes32LE(decStr) {
    const bn = BigInt(decStr);
    let hex = bn.toString(16).padStart(64, '0');
    // Convert to little-endian (reverse byte order)
    const bytes = [];
    for (let i = hex.length - 2; i >= 0; i -= 2) {
        bytes.push(hex.substr(i, 2));
    }
    return bytes.join('');
}

/**
 * Convert decimal to 32-byte hex (big-endian, for CAP-0074)
 */
function decimalToBytes32BE(decStr) {
    const bn = BigInt(decStr);
    return bn.toString(16).padStart(64, '0');
}

/**
 * Load and format verification key
 */
function loadVerificationKey() {
    const vkPath = path.join(KEYS_DIR, "settlement_vkey_soroban.json");
    const vk = JSON.parse(fs.readFileSync(vkPath, 'utf8'));
    return vk;
}

/**
 * Load settlement proof and public signals
 */
function loadSettlementProof() {
    const proofPath = path.join(TEST_DIR, "settlement_proof_soroban.json");
    const publicPath = path.join(TEST_DIR, "settlement_public.json");

    if (!fs.existsSync(proofPath)) {
        throw new Error("settlement_proof_soroban.json not found. Run settlement-proof-gen.test.js first.");
    }

    const sorobanProof = JSON.parse(fs.readFileSync(proofPath, 'utf8'));
    const publicSignals = JSON.parse(fs.readFileSync(publicPath, 'utf8'));

    return { sorobanProof, publicSignals };
}

/**
 * Generate initialize command
 */
function generateInitializeCommand() {
    console.log("=== Generate Initialize Command ===\n");

    const vk = loadVerificationKey();
    const { publicSignals } = loadSettlementProof();

    // Initial state root and nullifier root (from proof generation)
    const initialStateRoot = decimalToBytes32BE(publicSignals[0]);
    const initialNullifierRoot = decimalToBytes32BE(publicSignals[2]);

    console.log("Verification Key loaded:");
    console.log(`  Alpha (G1): ${vk.alpha.substring(0, 40)}...`);
    console.log(`  Beta (G2): ${vk.beta.substring(0, 40)}...`);
    console.log(`  IC points: ${vk.ic.length}`);
    console.log("");

    console.log("Initial state:");
    console.log(`  State root: ${initialStateRoot.substring(0, 40)}...`);
    console.log(`  Nullifier root: ${initialNullifierRoot.substring(0, 40)}...`);
    console.log("");

    // Build IC array for Soroban
    const icArray = vk.ic.map(ic => `--ic '{"bytes":"${ic}"}'`).join(' \\\n    ');

    // Generate the stellar CLI command
    const cmd = `
# Initialize ZK L2 Settlement Contract
# Contract: ${CONTRACT_ID}

stellar contract invoke \\
    --network ${NETWORK} \\
    --source ${SOURCE_ACCOUNT} \\
    --id ${CONTRACT_ID} \\
    -- \\
    initialize \\
    --admin ${SOURCE_ACCOUNT} \\
    --bridge ${SOURCE_ACCOUNT} \\
    --initial_state_root '{"bytes":"${initialStateRoot}"}' \\
    --initial_nullifier_root '{"bytes":"${initialNullifierRoot}"}' \\
    --vk '{
        "alpha": {"bytes":"${vk.alpha}"},
        "beta": {"bytes":"${vk.beta}"},
        "gamma": {"bytes":"${vk.gamma}"},
        "delta": {"bytes":"${vk.delta}"},
        "ic": [${vk.ic.map(ic => `{"bytes":"${ic}"}`).join(', ')}]
    }'
`;

    console.log("Generated command:");
    console.log(cmd);

    // Save to file
    const cmdPath = path.join(TEST_DIR, "cmd_initialize.sh");
    fs.writeFileSync(cmdPath, `#!/bin/bash\n${cmd}`);
    console.log(`\nSaved to: ${cmdPath}`);

    return cmd;
}

/**
 * Generate settle_batch command
 */
function generateSettleBatchCommand() {
    console.log("=== Generate Settle Batch Command ===\n");

    const { sorobanProof, publicSignals } = loadSettlementProof();

    // Extract public signals
    const oldStateRoot = decimalToBytes32BE(publicSignals[0]);
    const newStateRoot = decimalToBytes32BE(publicSignals[1]);
    const oldNullifierRoot = decimalToBytes32BE(publicSignals[2]);
    const newNullifierRoot = decimalToBytes32BE(publicSignals[3]);
    const depositHash = decimalToBytes32BE(publicSignals[4]);

    // Withdrawal nullifiers (indices 5 and 6)
    const withdrawalNullifiers = publicSignals.slice(5).map(n => decimalToBytes32BE(n));

    console.log("Proof loaded:");
    console.log(`  A (G1): ${sorobanProof.proof.a.substring(0, 40)}...`);
    console.log(`  B (G2): ${sorobanProof.proof.b.substring(0, 40)}...`);
    console.log(`  C (G1): ${sorobanProof.proof.c.substring(0, 40)}...`);
    console.log("");

    console.log("Batch data:");
    console.log(`  Old state root: ${oldStateRoot.substring(0, 40)}...`);
    console.log(`  New state root: ${newStateRoot.substring(0, 40)}...`);
    console.log(`  Old nullifier root: ${oldNullifierRoot.substring(0, 40)}...`);
    console.log(`  New nullifier root: ${newNullifierRoot.substring(0, 40)}...`);
    console.log(`  Deposit hash: ${depositHash.substring(0, 40)}...`);
    console.log("");

    // Generate the stellar CLI command
    const cmd = `
# Submit Settlement Batch
# Contract: ${CONTRACT_ID}

stellar contract invoke \\
    --network ${NETWORK} \\
    --source ${SOURCE_ACCOUNT} \\
    --id ${CONTRACT_ID} \\
    -- \\
    settle_batch \\
    --proof '{
        "a": {"bytes":"${sorobanProof.proof.a}"},
        "b": {"bytes":"${sorobanProof.proof.b}"},
        "c": {"bytes":"${sorobanProof.proof.c}"}
    }' \\
    --batch '{
        "old_state_root": {"bytes":"${oldStateRoot}"},
        "new_state_root": {"bytes":"${newStateRoot}"},
        "old_nullifier_root": {"bytes":"${oldNullifierRoot}"},
        "new_nullifier_root": {"bytes":"${newNullifierRoot}"},
        "deposit_commitments": [],
        "transfer_count": 0
    }' \\
    --withdrawal_auths '[]' \\
    --relayer ${SOURCE_ACCOUNT}
`;

    console.log("Generated command:");
    console.log(cmd);

    // Save to file
    const cmdPath = path.join(TEST_DIR, "cmd_settle_batch.sh");
    fs.writeFileSync(cmdPath, `#!/bin/bash\n${cmd}`);
    console.log(`\nSaved to: ${cmdPath}`);

    return cmd;
}

/**
 * Generate TypeScript/JavaScript for Stellar SDK integration
 */
function generateSdkCode() {
    console.log("=== Generate Stellar SDK Code ===\n");

    const vk = loadVerificationKey();
    const { sorobanProof, publicSignals } = loadSettlementProof();

    const code = `
/**
 * Stellar SDK Integration for ZK L2 Settlement
 *
 * This code demonstrates how to call the settlement contract
 * using the Stellar SDK.
 */

import {
    Contract,
    Keypair,
    Networks,
    TransactionBuilder,
    xdr,
    nativeToScVal,
} from "@stellar/stellar-sdk";

const CONTRACT_ID = "${CONTRACT_ID}";
const NETWORK_PASSPHRASE = Networks.TESTNET;
const RPC_URL = "https://soroban-testnet.stellar.org";

// Verification Key (from settlement circuit setup)
const VERIFICATION_KEY = {
    alpha: Buffer.from("${vk.alpha}", "hex"),
    beta: Buffer.from("${vk.beta}", "hex"),
    gamma: Buffer.from("${vk.gamma}", "hex"),
    delta: Buffer.from("${vk.delta}", "hex"),
    ic: [
        ${vk.ic.map(ic => `Buffer.from("${ic}", "hex")`).join(',\n        ')}
    ]
};

// Settlement proof (from snarkjs)
const PROOF = {
    a: Buffer.from("${sorobanProof.proof.a}", "hex"),
    b: Buffer.from("${sorobanProof.proof.b}", "hex"),
    c: Buffer.from("${sorobanProof.proof.c}", "hex"),
};

// Public signals
const PUBLIC_SIGNALS = {
    oldStateRoot: Buffer.from("${decimalToBytes32BE(publicSignals[0])}", "hex"),
    newStateRoot: Buffer.from("${decimalToBytes32BE(publicSignals[1])}", "hex"),
    oldNullifierRoot: Buffer.from("${decimalToBytes32BE(publicSignals[2])}", "hex"),
    newNullifierRoot: Buffer.from("${decimalToBytes32BE(publicSignals[3])}", "hex"),
    depositHash: Buffer.from("${decimalToBytes32BE(publicSignals[4])}", "hex"),
};

async function initializeContract(keypair) {
    // Implementation using Stellar SDK
    console.log("Initializing contract with VK...");
    // ... SDK calls
}

async function submitSettlement(keypair, proof, batch) {
    // Implementation using Stellar SDK
    console.log("Submitting settlement batch...");
    // ... SDK calls
}

export { VERIFICATION_KEY, PROOF, PUBLIC_SIGNALS, initializeContract, submitSettlement };
`;

    const codePath = path.join(TEST_DIR, "stellar-sdk-integration.ts");
    fs.writeFileSync(codePath, code);
    console.log(`Generated SDK integration code: ${codePath}`);

    return code;
}

// CLI
const args = process.argv.slice(2);
const command = args[0] || "all";

switch (command) {
    case "init":
        generateInitializeCommand();
        break;
    case "settle":
        generateSettleBatchCommand();
        break;
    case "sdk":
        generateSdkCode();
        break;
    case "all":
    default:
        generateInitializeCommand();
        console.log("\n" + "=".repeat(50) + "\n");
        generateSettleBatchCommand();
        console.log("\n" + "=".repeat(50) + "\n");
        generateSdkCode();
        break;
}
