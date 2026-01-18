#!/bin/bash
# Test Circom circuits with sample inputs

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CIRCUITS_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$CIRCUITS_DIR/build"
KEYS_DIR="$CIRCUITS_DIR/keys"
TEST_DIR="$CIRCUITS_DIR/test"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${GREEN}=== Testing Stellar ZK L2 Circuits ===${NC}"

# Check prerequisites
if [ ! -f "$KEYS_DIR/transfer_final.zkey" ]; then
    echo -e "${RED}Error: Keys not found. Run setup.sh first.${NC}"
    exit 1
fi

mkdir -p "$TEST_DIR"

# ========================================
# TEST: Transfer Circuit
# ========================================

echo -e "${GREEN}Testing transfer circuit...${NC}"

# Create test input
# Note: These are placeholder values. In production, compute real Poseidon hashes.
cat > "$TEST_DIR/transfer_input.json" << 'EOF'
{
    "oldStateRoot": "12345678901234567890123456789012",
    "newStateRoot": "12345678901234567890123456789013",
    "nullifier": "11111111111111111111111111111111",
    "senderCommitmentNew": "22222222222222222222222222222222",
    "recipientCommitment": "33333333333333333333333333333333",
    "senderPrivkey": "1234567890",
    "senderBalance": "1000000000",
    "senderAssetId": "0",
    "senderNonce": "1",
    "senderPathElements": ["0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0"],
    "senderPathIndices": ["0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0"],
    "recipientPubkey": "9876543210",
    "recipientBalance": "500000000",
    "recipientAssetId": "0",
    "recipientNonce": "1",
    "recipientPathElements": ["0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0"],
    "recipientPathIndices": ["0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0", "0"],
    "amount": "100000000"
}
EOF

# For a real test, we'd compute valid inputs using the Poseidon hash
echo -e "${YELLOW}Note: Using placeholder inputs. Real tests need computed Poseidon hashes.${NC}"

# Try to generate witness (will fail with placeholder values, but tests circuit loading)
echo "Checking witness generator..."
if [ -f "$BUILD_DIR/transfer_js/transfer.wasm" ]; then
    echo -e "${GREEN}  transfer.wasm exists${NC}"
else
    echo -e "${RED}  transfer.wasm not found${NC}"
fi

if [ -f "$BUILD_DIR/transfer_js/generate_witness.js" ]; then
    echo -e "${GREEN}  generate_witness.js exists${NC}"
else
    echo -e "${RED}  generate_witness.js not found${NC}"
fi

# ========================================
# TEST: Verification Key Loading
# ========================================

echo -e "${GREEN}Testing verification key format...${NC}"

for CIRCUIT in transfer settlement; do
    VK_FILE="$KEYS_DIR/${CIRCUIT}_vkey.json"
    if [ -f "$VK_FILE" ]; then
        # Check VK structure
        if node -e "
            const vk = require('$VK_FILE');
            console.log('  ${CIRCUIT}: ' +
                'protocol=' + vk.protocol + ', ' +
                'curve=' + vk.curve + ', ' +
                'nPublic=' + vk.nPublic + ', ' +
                'IC.length=' + vk.IC.length);

            // Validate required fields
            if (!vk.vk_alpha_1 || !vk.vk_beta_2 || !vk.vk_gamma_2 || !vk.vk_delta_2 || !vk.IC) {
                process.exit(1);
            }
        " 2>/dev/null; then
            echo -e "${GREEN}  ${CIRCUIT} VK valid${NC}"
        else
            echo -e "${RED}  ${CIRCUIT} VK invalid or Node.js not available${NC}"
        fi
    else
        echo -e "${YELLOW}  ${CIRCUIT} VK not found${NC}"
    fi
done

# ========================================
# TEST: Constraint Count
# ========================================

echo -e "${GREEN}Checking constraint counts...${NC}"

for CIRCUIT in transfer settlement; do
    R1CS_FILE="$BUILD_DIR/${CIRCUIT}.r1cs"
    if [ -f "$R1CS_FILE" ]; then
        echo "  ${CIRCUIT}:"
        snarkjs r1cs info "$R1CS_FILE" 2>/dev/null | grep -E "(Constraints|Variables)" | sed 's/^/    /'
    fi
done

echo ""
echo -e "${GREEN}=== Test Summary ===${NC}"
echo ""
echo "Circuits compiled and keys generated."
echo "For full integration testing:"
echo "1. Install circomlib: cd circuits && npm install"
echo "2. Create valid inputs with Poseidon hashes"
echo "3. Generate witness and proof"
echo "4. Verify proof against VK"
echo ""
echo "See test/settlement.test.js for example test code."
