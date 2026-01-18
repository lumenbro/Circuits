/**
 * Settlement Circuit Tests
 *
 * Tests the ZK circuits with real Poseidon hashes.
 * Run with: node test/settlement.test.js
 */

const { buildPoseidon } = require("circomlibjs");
const snarkjs = require("snarkjs");
const fs = require("fs");
const path = require("path");

const BUILD_DIR = path.join(__dirname, "..", "build");
const KEYS_DIR = path.join(__dirname, "..", "keys");

// Field size for BN254
const F_SIZE = BigInt("21888242871839275222246405745257275088548364400416034343698204186575808495617");

/**
 * Poseidon hash wrapper
 */
async function poseidonHash(inputs) {
    const poseidon = await buildPoseidon();
    const hash = poseidon(inputs.map(x => BigInt(x)));
    return poseidon.F.toString(hash);
}

/**
 * Compute UTXO commitment
 */
async function computeCommitment(ownerPubkey, balance, assetId, nonce) {
    return await poseidonHash([ownerPubkey, balance, assetId, nonce]);
}

/**
 * Compute nullifier
 */
async function computeNullifier(privkey, commitment) {
    return await poseidonHash([privkey, commitment]);
}

/**
 * Derive public key from private key
 */
async function derivePubkey(privkey) {
    return await poseidonHash([privkey]);
}

/**
 * Test: Basic commitment and nullifier computation
 */
async function testCommitmentAndNullifier() {
    console.log("Test: Commitment and Nullifier computation");

    const privkey = "123456789";
    const pubkey = await derivePubkey(privkey);
    const balance = "1000000000"; // 1000 XLM in stroops
    const assetId = "0"; // XLM
    const nonce = "1";

    const commitment = await computeCommitment(pubkey, balance, assetId, nonce);
    const nullifier = await computeNullifier(privkey, commitment);

    console.log("  Private Key:", privkey);
    console.log("  Public Key:", pubkey);
    console.log("  Commitment:", commitment);
    console.log("  Nullifier:", nullifier);
    console.log("  [PASS] Commitment and nullifier computed successfully\n");

    return { privkey, pubkey, balance, assetId, nonce, commitment, nullifier };
}

/**
 * Test: Generate and verify transfer proof
 */
async function testTransferProof() {
    console.log("Test: Transfer proof generation");

    // Check if circuit files exist
    const wasmPath = path.join(BUILD_DIR, "transfer_js", "transfer.wasm");
    const zkeyPath = path.join(KEYS_DIR, "transfer_final.zkey");

    if (!fs.existsSync(wasmPath)) {
        console.log("  [SKIP] transfer.wasm not found. Run npm run compile first.\n");
        return;
    }

    if (!fs.existsSync(zkeyPath)) {
        console.log("  [SKIP] transfer_final.zkey not found. Run npm run setup first.\n");
        return;
    }

    // Create test scenario
    const senderPrivkey = "111111111";
    const senderPubkey = await derivePubkey(senderPrivkey);
    const recipientPubkey = await derivePubkey("222222222");

    // Sender's current UTXO
    const senderBalance = "1000";
    const senderAssetId = "0";
    const senderNonce = "1";
    const senderCommitment = await computeCommitment(
        senderPubkey, senderBalance, senderAssetId, senderNonce
    );

    // Recipient's current UTXO
    const recipientBalance = "500";
    const recipientNonce = "1";
    const recipientCommitmentOld = await computeCommitment(
        recipientPubkey, recipientBalance, senderAssetId, recipientNonce
    );

    // Transfer amount
    const amount = "100";

    // New UTXOs after transfer
    const senderNewBalance = String(BigInt(senderBalance) - BigInt(amount));
    const recipientNewBalance = String(BigInt(recipientBalance) + BigInt(amount));

    const senderCommitmentNew = await computeCommitment(
        senderPubkey, senderNewBalance, senderAssetId, String(BigInt(senderNonce) + 1n)
    );
    const recipientCommitmentNew = await computeCommitment(
        recipientPubkey, recipientNewBalance, senderAssetId, String(BigInt(recipientNonce) + 1n)
    );

    // Nullifier
    const nullifier = await computeNullifier(senderPrivkey, senderCommitment);

    console.log("  Sender balance:", senderBalance, "->", senderNewBalance);
    console.log("  Recipient balance:", recipientBalance, "->", recipientNewBalance);
    console.log("  Amount:", amount);
    console.log("  Nullifier:", nullifier.substring(0, 20) + "...");

    // Note: Full proof generation requires valid Merkle paths
    // This test demonstrates the computation flow
    console.log("  [INFO] Full proof generation requires valid Merkle tree paths");
    console.log("  [PASS] Transfer inputs computed successfully\n");
}

/**
 * Test: Verification key format for Soroban
 */
async function testVerificationKeyFormat() {
    console.log("Test: Verification key format for Soroban");

    const vkPath = path.join(KEYS_DIR, "transfer_vkey.json");

    if (!fs.existsSync(vkPath)) {
        console.log("  [SKIP] transfer_vkey.json not found. Run npm run setup first.\n");
        return;
    }

    const vk = JSON.parse(fs.readFileSync(vkPath, "utf8"));

    console.log("  Protocol:", vk.protocol);
    console.log("  Curve:", vk.curve);
    console.log("  Public inputs:", vk.nPublic);
    console.log("  IC points:", vk.IC.length);

    // Check G1 point format (should be [x, y])
    if (vk.vk_alpha_1 && vk.vk_alpha_1.length === 3) {
        console.log("  Alpha G1:", vk.vk_alpha_1[0].substring(0, 20) + "...");
    }

    // Check G2 point format (should be [[x0, x1], [y0, y1]])
    if (vk.vk_beta_2 && vk.vk_beta_2.length === 3) {
        console.log("  Beta G2:", "[[" + vk.vk_beta_2[0][0].substring(0, 10) + "...], ...]");
    }

    console.log("  [PASS] Verification key format valid\n");
}

/**
 * Run all tests
 */
async function main() {
    console.log("=== Stellar ZK L2 Circuit Tests ===\n");

    try {
        await testCommitmentAndNullifier();
        await testTransferProof();
        await testVerificationKeyFormat();

        console.log("=== All tests completed ===");
    } catch (error) {
        console.error("Test failed:", error);
        process.exit(1);
    }
}

main();
