#!/bin/bash
# Compile Circom circuits for the Stellar ZK L2 settlement system

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CIRCUITS_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$CIRCUITS_DIR/build"
SRC_DIR="$CIRCUITS_DIR/src"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}=== Stellar ZK L2 Circuit Compilation ===${NC}"

# Check for circom
if ! command -v circom &> /dev/null; then
    echo -e "${RED}Error: circom not found. Install with:${NC}"
    echo "  cargo install --git https://github.com/iden3/circom"
    exit 1
fi

# Check for snarkjs
if ! command -v snarkjs &> /dev/null; then
    echo -e "${RED}Error: snarkjs not found. Install with:${NC}"
    echo "  npm install -g snarkjs"
    exit 1
fi

# Create build directory
mkdir -p "$BUILD_DIR"

# Install circomlib if not present
if [ ! -d "$CIRCUITS_DIR/node_modules/circomlib" ]; then
    echo -e "${YELLOW}Installing circomlib...${NC}"
    cd "$CIRCUITS_DIR"
    npm install circomlib
fi

# Compile transfer circuit (smaller, for P2P mesh)
echo -e "${GREEN}Compiling transfer circuit...${NC}"
circom "$SRC_DIR/transfer.circom" \
    --r1cs --wasm --sym \
    -l "$CIRCUITS_DIR/node_modules" \
    -o "$BUILD_DIR" \
    2>&1 | tee "$BUILD_DIR/transfer_compile.log"

if [ -f "$BUILD_DIR/transfer.r1cs" ]; then
    echo -e "${GREEN}transfer.r1cs created${NC}"
    snarkjs r1cs info "$BUILD_DIR/transfer.r1cs"
else
    echo -e "${RED}Failed to compile transfer circuit${NC}"
    exit 1
fi

# Compile settlement circuit (batch, for relayer)
echo -e "${GREEN}Compiling settlement circuit...${NC}"
circom "$SRC_DIR/settlement.circom" \
    --r1cs --wasm --sym \
    -l "$CIRCUITS_DIR/node_modules" \
    -o "$BUILD_DIR" \
    2>&1 | tee "$BUILD_DIR/settlement_compile.log"

if [ -f "$BUILD_DIR/settlement.r1cs" ]; then
    echo -e "${GREEN}settlement.r1cs created${NC}"
    snarkjs r1cs info "$BUILD_DIR/settlement.r1cs"
else
    echo -e "${RED}Failed to compile settlement circuit${NC}"
    exit 1
fi

echo -e "${GREEN}=== Compilation Complete ===${NC}"
echo ""
echo "Build artifacts in: $BUILD_DIR"
echo "  - transfer.r1cs       (P2P transfer circuit)"
echo "  - transfer_js/        (WASM witness generator)"
echo "  - settlement.r1cs     (Batch settlement circuit)"
echo "  - settlement_js/      (WASM witness generator)"
echo ""
echo "Next step: Run ./scripts/setup.sh to generate proving keys"
