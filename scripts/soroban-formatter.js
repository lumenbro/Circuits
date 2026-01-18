/**
 * Soroban Proof Formatter
 *
 * Converts snarkjs Groth16 proofs to CAP-0074 encoding for Soroban.
 *
 * CAP-0074 Encoding:
 * - G1 points: 64 bytes (x || y), big-endian
 * - G2 points: 128 bytes (x_c1 || x_c0 || y_c1 || y_c0), imaginary before real!
 *
 * Usage:
 *   node scripts/soroban-formatter.js <proof.json> <public.json> [output.json]
 */

const fs = require("fs");
const path = require("path");

/**
 * Convert decimal string to 32-byte hex (big-endian, zero-padded)
 */
function toHex32(decStr) {
    const bn = BigInt(decStr);
    let hex = bn.toString(16);
    // Pad to 64 hex chars (32 bytes)
    hex = hex.padStart(64, '0');
    return hex;
}

/**
 * Encode G1 point for Soroban (64 bytes)
 * Input: [x, y, z] from snarkjs (we only use x, y)
 * Output: hex string of x || y
 */
function encodeG1(point) {
    return toHex32(point[0]) + toHex32(point[1]);
}

/**
 * Encode G2 point for Soroban (128 bytes)
 * Input: [[x0, x1], [y0, y1], [z0, z1]] from snarkjs
 * Output: hex string of x_c1 || x_c0 || y_c1 || y_c0
 *
 * CRITICAL: Imaginary coefficient (c1) comes BEFORE real (c0)!
 */
function encodeG2(point) {
    // point[0] = [x_c0, x_c1] (real, imaginary)
    // point[1] = [y_c0, y_c1] (real, imaginary)
    // Output order: x_c1, x_c0, y_c1, y_c0
    return toHex32(point[0][1]) + toHex32(point[0][0]) +
           toHex32(point[1][1]) + toHex32(point[1][0]);
}

/**
 * Convert snarkjs proof to Soroban format
 */
function formatProofForSoroban(proof) {
    return {
        // Groth16 proof components
        a: encodeG1(proof.pi_a),      // G1 point (64 bytes)
        b: encodeG2(proof.pi_b),      // G2 point (128 bytes)
        c: encodeG1(proof.pi_c),      // G1 point (64 bytes)

        // Raw values for debugging
        _raw: {
            pi_a: proof.pi_a,
            pi_b: proof.pi_b,
            pi_c: proof.pi_c
        }
    };
}

/**
 * Convert public signals to field elements
 */
function formatPublicSignals(publicSignals) {
    return publicSignals.map(signal => ({
        decimal: signal,
        hex: toHex32(signal)
    }));
}

/**
 * Create Soroban XDR-compatible bytes from hex
 */
function hexToBytes(hex) {
    const bytes = [];
    for (let i = 0; i < hex.length; i += 2) {
        bytes.push(parseInt(hex.substr(i, 2), 16));
    }
    return bytes;
}

/**
 * Format for Stellar SDK BytesN
 */
function toBytesN(hex) {
    return Buffer.from(hex, 'hex').toString('base64');
}

/**
 * Main formatter function
 */
function formatForSoroban(proofPath, publicPath) {
    const proof = JSON.parse(fs.readFileSync(proofPath, 'utf8'));
    const publicSignals = JSON.parse(fs.readFileSync(publicPath, 'utf8'));

    const sorobanProof = formatProofForSoroban(proof);
    const sorobanPublic = formatPublicSignals(publicSignals);

    return {
        proof: {
            a: sorobanProof.a,
            b: sorobanProof.b,
            c: sorobanProof.c,
            // Base64 encoded for Stellar SDK
            a_base64: toBytesN(sorobanProof.a),
            b_base64: toBytesN(sorobanProof.b),
            c_base64: toBytesN(sorobanProof.c)
        },
        publicSignals: sorobanPublic,
        // Sizes for verification
        sizes: {
            a: sorobanProof.a.length / 2,  // 64 bytes
            b: sorobanProof.b.length / 2,  // 128 bytes
            c: sorobanProof.c.length / 2,  // 64 bytes
            total: (sorobanProof.a.length + sorobanProof.b.length + sorobanProof.c.length) / 2
        }
    };
}

/**
 * CLI interface
 */
if (require.main === module) {
    const args = process.argv.slice(2);

    if (args.length < 2) {
        console.log("Usage: node soroban-formatter.js <proof.json> <public.json> [output.json]");
        console.log("");
        console.log("Example:");
        console.log("  node scripts/soroban-formatter.js test/transfer_proof.json test/transfer_public.json");
        process.exit(1);
    }

    const [proofPath, publicPath, outputPath] = args;

    console.log("=== Soroban Proof Formatter ===\n");
    console.log(`Input proof: ${proofPath}`);
    console.log(`Input public: ${publicPath}`);

    const result = formatForSoroban(proofPath, publicPath);

    console.log("\n--- Proof (CAP-0074 encoded) ---");
    console.log(`A (G1, 64 bytes): ${result.proof.a.substring(0, 40)}...`);
    console.log(`B (G2, 128 bytes): ${result.proof.b.substring(0, 40)}...`);
    console.log(`C (G1, 64 bytes): ${result.proof.c.substring(0, 40)}...`);
    console.log(`Total proof size: ${result.sizes.total} bytes`);

    console.log("\n--- Public Signals ---");
    result.publicSignals.forEach((sig, i) => {
        console.log(`  [${i}]: ${sig.decimal.substring(0, 30)}...`);
    });

    if (outputPath) {
        fs.writeFileSync(outputPath, JSON.stringify(result, null, 2));
        console.log(`\nSaved to: ${outputPath}`);
    } else {
        // Default output
        const defaultOutput = proofPath.replace('.json', '_soroban.json');
        fs.writeFileSync(defaultOutput, JSON.stringify(result, null, 2));
        console.log(`\nSaved to: ${defaultOutput}`);
    }

    console.log("\n=== Formatting Complete ===");
}

module.exports = {
    formatProofForSoroban,
    formatPublicSignals,
    formatForSoroban,
    toHex32,
    encodeG1,
    encodeG2,
    hexToBytes,
    toBytesN
};
