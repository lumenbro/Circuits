#!/bin/bash
# Trusted setup for Stellar ZK L2 circuits
#
# This script performs the Groth16 trusted setup:
# 1. Downloads or generates Powers of Tau
# 2. Performs Phase 2 (circuit-specific) setup
# 3. Exports verification keys
#
# For production: Use a proper MPC ceremony

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CIRCUITS_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$CIRCUITS_DIR/build"
KEYS_DIR="$CIRCUITS_DIR/keys"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Configuration
PTAU_SIZE=20  # 2^20 = 1,048,576 constraints max
PTAU_FILE="$BUILD_DIR/pot${PTAU_SIZE}_final.ptau"

echo -e "${GREEN}=== Stellar ZK L2 Trusted Setup ===${NC}"

# Use npx to run snarkjs from local node_modules
SNARKJS="npx snarkjs"

# Check if snarkjs available via npx (version returns non-zero but works)
if ! [ -f "$CIRCUITS_DIR/node_modules/.bin/snarkjs" ]; then
    echo -e "${RED}Error: snarkjs not found. Run npm install first.${NC}"
    exit 1
fi
echo "Using snarkjs from $(which npx)"

# Create directories
mkdir -p "$BUILD_DIR" "$KEYS_DIR"

# Check if compiled circuits exist
if [ ! -f "$BUILD_DIR/transfer.r1cs" ]; then
    echo -e "${RED}Error: transfer.r1cs not found. Run compile.sh first.${NC}"
    exit 1
fi

# ========================================
# PHASE 1: Powers of Tau
# ========================================

if [ ! -f "$PTAU_FILE" ]; then
    echo -e "${YELLOW}Downloading Powers of Tau (2^${PTAU_SIZE})...${NC}"

    # Try to download from Hermez ceremony
    PTAU_URL="https://hermez.s3-eu-west-1.amazonaws.com/powersOfTau28_hez_final_${PTAU_SIZE}.ptau"

    if command -v curl &> /dev/null; then
        curl -L -o "$PTAU_FILE" "$PTAU_URL" 2>/dev/null || {
            echo -e "${YELLOW}Download failed, generating new Powers of Tau...${NC}"
            echo -e "${YELLOW}(This is for development only - use ceremony PTAU for production)${NC}"

            # Generate new ptau (not for production!)
            $SNARKJS powersoftau new bn128 $PTAU_SIZE "$BUILD_DIR/pot${PTAU_SIZE}_0000.ptau" -v
            $SNARKJS powersoftau contribute "$BUILD_DIR/pot${PTAU_SIZE}_0000.ptau" \
                "$BUILD_DIR/pot${PTAU_SIZE}_0001.ptau" \
                --name="Development contribution" -v -e="random entropy $(date +%s)"
            $SNARKJS powersoftau prepare phase2 "$BUILD_DIR/pot${PTAU_SIZE}_0001.ptau" "$PTAU_FILE" -v
            rm -f "$BUILD_DIR/pot${PTAU_SIZE}_0000.ptau" "$BUILD_DIR/pot${PTAU_SIZE}_0001.ptau"
        }
    else
        echo -e "${RED}Error: curl not available for download${NC}"
        exit 1
    fi
fi

echo -e "${GREEN}Powers of Tau ready: $PTAU_FILE${NC}"

# ========================================
# PHASE 2: Circuit-Specific Setup
# ========================================

setup_circuit() {
    local CIRCUIT_NAME=$1
    local R1CS_FILE="$BUILD_DIR/${CIRCUIT_NAME}.r1cs"
    local ZKEY_0="$BUILD_DIR/${CIRCUIT_NAME}_0000.zkey"
    local ZKEY_1="$BUILD_DIR/${CIRCUIT_NAME}_0001.zkey"
    local ZKEY_FINAL="$KEYS_DIR/${CIRCUIT_NAME}_final.zkey"
    local VK_FILE="$KEYS_DIR/${CIRCUIT_NAME}_vkey.json"

    echo -e "${GREEN}Setting up ${CIRCUIT_NAME} circuit...${NC}"

    if [ ! -f "$R1CS_FILE" ]; then
        echo -e "${YELLOW}Skipping ${CIRCUIT_NAME} (r1cs not found)${NC}"
        return
    fi

    # Phase 2 initial setup
    echo "  Phase 2 setup..."
    $SNARKJS groth16 setup "$R1CS_FILE" "$PTAU_FILE" "$ZKEY_0"

    # Contribute randomness
    echo "  Contributing randomness..."
    ENTROPY="$(date +%s)$(od -A n -t x1 -N 32 /dev/urandom | tr -d ' \n')"
    $SNARKJS zkey contribute "$ZKEY_0" "$ZKEY_1" \
        --name="Stellar ZK L2 ${CIRCUIT_NAME}" \
        -e="$ENTROPY"

    # Finalize with beacon
    echo "  Finalizing with beacon..."
    BEACON=$(echo "stellar-zk-l2-${CIRCUIT_NAME}-$(date +%Y%m%d)" | sha256sum | cut -d' ' -f1)
    $SNARKJS zkey beacon "$ZKEY_1" "$ZKEY_FINAL" "$BEACON" 10 \
        -n="Final Beacon phase2"

    # Export verification key
    echo "  Exporting verification key..."
    $SNARKJS zkey export verificationkey "$ZKEY_FINAL" "$VK_FILE"

    # Verify the zkey
    echo "  Verifying zkey..."
    $SNARKJS zkey verify "$R1CS_FILE" "$PTAU_FILE" "$ZKEY_FINAL"

    # Cleanup intermediate files
    rm -f "$ZKEY_0" "$ZKEY_1"

    echo -e "${GREEN}  ${CIRCUIT_NAME} setup complete!${NC}"
    echo "    ZKEY: $ZKEY_FINAL"
    echo "    VK:   $VK_FILE"
}

# Setup both circuits
setup_circuit "transfer"
setup_circuit "settlement"

# ========================================
# EXPORT FOR SOROBAN
# ========================================

echo -e "${GREEN}=== Exporting for Soroban ===${NC}"

# Create Soroban-compatible VK export
for CIRCUIT in transfer settlement; do
    VK_FILE="$KEYS_DIR/${CIRCUIT}_vkey.json"
    SOROBAN_VK="$KEYS_DIR/${CIRCUIT}_vkey_soroban.json"

    if [ -f "$VK_FILE" ]; then
        echo "Converting ${CIRCUIT} VK for Soroban..."

        # Extract and format VK components for CAP-0074 encoding
        # This creates a JSON with hex-encoded G1/G2 points
        node -e "
        const vk = require('$VK_FILE');
        const fs = require('fs');

        // Helper: decimal string to 32-byte hex (big-endian)
        function toHex32(decStr) {
            let bn = BigInt(decStr);
            let hex = bn.toString(16).padStart(64, '0');
            return hex;
        }

        // G1 point: x || y (64 bytes)
        function encodeG1(point) {
            return toHex32(point[0]) + toHex32(point[1]);
        }

        // G2 point: x_c1 || x_c0 || y_c1 || y_c0 (128 bytes, imaginary before real!)
        function encodeG2(point) {
            return toHex32(point[0][1]) + toHex32(point[0][0]) +
                   toHex32(point[1][1]) + toHex32(point[1][0]);
        }

        const sorobanVk = {
            protocol: vk.protocol,
            curve: vk.curve,
            nPublic: vk.nPublic,
            alpha: encodeG1(vk.vk_alpha_1),
            beta: encodeG2(vk.vk_beta_2),
            gamma: encodeG2(vk.vk_gamma_2),
            delta: encodeG2(vk.vk_delta_2),
            ic: vk.IC.map(encodeG1)
        };

        fs.writeFileSync('$SOROBAN_VK', JSON.stringify(sorobanVk, null, 2));
        console.log('  Created: $SOROBAN_VK');
        " 2>/dev/null || echo "  (Node.js required for VK conversion)"
    fi
done

echo ""
echo -e "${GREEN}=== Setup Complete ===${NC}"
echo ""
echo "Generated keys in: $KEYS_DIR"
echo ""
echo "Files:"
for f in "$KEYS_DIR"/*; do
    if [ -f "$f" ]; then
        SIZE=$(ls -lh "$f" | awk '{print $5}')
        echo "  $(basename "$f") ($SIZE)"
    fi
done
echo ""
echo "Next steps:"
echo "1. Copy zkey files to mobile assets for Mopro"
echo "2. Load VK into Soroban contract via initialize()"
echo "3. Run ./scripts/test.sh to verify circuits"
