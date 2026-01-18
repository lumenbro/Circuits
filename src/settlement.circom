pragma circom 2.1.0;

/**
 * Settlement Circuit - Universal batch settlement proof
 *
 * This is the main circuit for L2 batch settlement. It handles:
 * - Multiple transfers in a single proof
 * - Deposit inclusion (L1 → L2)
 * - Withdrawal authorization (L2 → L1)
 *
 * Design principles:
 * 1. Universal: Same circuit for all operation types
 * 2. Mopro-compatible: Constraint count suitable for mobile proving
 * 3. Batch-friendly: Amortizes verification cost across many transfers
 * 4. Mesh-compatible: Works for both P2P and relayer settlement
 *
 * @param MERKLE_DEPTH - State tree depth (20 = ~1M accounts)
 * @param MAX_TRANSFERS - Maximum transfers per batch
 * @param MAX_DEPOSITS - Maximum deposits per batch
 * @param MAX_WITHDRAWALS - Maximum withdrawals per batch
 * @param BALANCE_BITS - Bits for balance (64 = u64 max)
 */

include "../lib/poseidon.circom";
include "../lib/merkle.circom";
include "../lib/commitment.circom";
include "../lib/nullifier.circom";
include "../node_modules/circomlib/circuits/comparators.circom";
include "../node_modules/circomlib/circuits/bitify.circom";
include "../node_modules/circomlib/circuits/mux1.circom";
include "../node_modules/circomlib/circuits/gates.circom";

template Settlement(MERKLE_DEPTH, MAX_TRANSFERS, MAX_DEPOSITS, MAX_WITHDRAWALS, BALANCE_BITS) {
    // ========================================
    // PUBLIC INPUTS
    // ========================================

    // State transitions
    signal input oldStateRoot;
    signal input newStateRoot;
    signal input oldNullifierRoot;
    signal input newNullifierRoot;

    // Batch metadata
    signal input depositHash;         // Hash of all deposit commitments
    signal input withdrawalNullifiers[MAX_WITHDRAWALS];

    // ========================================
    // PRIVATE INPUTS - Transfers
    // ========================================

    // Transfer data arrays
    signal input transferEnabled[MAX_TRANSFERS];  // 1 if transfer active, 0 to skip

    // Sender inputs
    signal input senderPrivkeys[MAX_TRANSFERS];
    signal input senderBalances[MAX_TRANSFERS];
    signal input senderAssetIds[MAX_TRANSFERS];
    signal input senderNonces[MAX_TRANSFERS];
    signal input senderPathElements[MAX_TRANSFERS][MERKLE_DEPTH];
    signal input senderPathIndices[MAX_TRANSFERS][MERKLE_DEPTH];

    // Recipient inputs
    signal input recipientPubkeys[MAX_TRANSFERS];
    signal input recipientBalances[MAX_TRANSFERS];
    signal input recipientAssetIds[MAX_TRANSFERS];
    signal input recipientNonces[MAX_TRANSFERS];
    signal input recipientPathElements[MAX_TRANSFERS][MERKLE_DEPTH];
    signal input recipientPathIndices[MAX_TRANSFERS][MERKLE_DEPTH];

    // Transfer amounts
    signal input amounts[MAX_TRANSFERS];

    // ========================================
    // PRIVATE INPUTS - Deposits
    // ========================================

    signal input depositEnabled[MAX_DEPOSITS];
    signal input depositAmounts[MAX_DEPOSITS];
    signal input depositAssetIds[MAX_DEPOSITS];
    signal input depositRecipientPubkeys[MAX_DEPOSITS];
    signal input depositNonces[MAX_DEPOSITS];
    signal input depositPathElements[MAX_DEPOSITS][MERKLE_DEPTH];
    signal input depositPathIndices[MAX_DEPOSITS][MERKLE_DEPTH];

    // ========================================
    // PRIVATE INPUTS - Withdrawals
    // ========================================

    signal input withdrawalEnabled[MAX_WITHDRAWALS];
    signal input withdrawalPrivkeys[MAX_WITHDRAWALS];
    signal input withdrawalBalances[MAX_WITHDRAWALS];
    signal input withdrawalAssetIds[MAX_WITHDRAWALS];
    signal input withdrawalNonces[MAX_WITHDRAWALS];
    signal input withdrawalPathElements[MAX_WITHDRAWALS][MERKLE_DEPTH];
    signal input withdrawalPathIndices[MAX_WITHDRAWALS][MERKLE_DEPTH];
    signal input withdrawalAmounts[MAX_WITHDRAWALS];

    // Nullifier tree paths for withdrawal nullifiers
    signal input nullifierPathElements[MAX_WITHDRAWALS][MERKLE_DEPTH];
    signal input nullifierPathIndices[MAX_WITHDRAWALS][MERKLE_DEPTH];

    // ========================================
    // PRE-DECLARE ALL COMPONENTS
    // (Circom requires declarations outside loops)
    // ========================================

    // Transfer components
    component senderPubkeys[MAX_TRANSFERS];
    component senderCommitmentsOld[MAX_TRANSFERS];
    component senderCommitmentsNew[MAX_TRANSFERS];
    component recipientCommitmentsOld[MAX_TRANSFERS];
    component recipientCommitmentsNew[MAX_TRANSFERS];
    component transferNullifiers[MAX_TRANSFERS];
    component senderBalanceChecks[MAX_TRANSFERS];
    component senderMerkleUpdates[MAX_TRANSFERS];
    component recipientMerkleUpdates[MAX_TRANSFERS];
    component transferMuxState[MAX_TRANSFERS];

    // Deposit components
    component depositCommitments[MAX_DEPOSITS];
    component depositNewUtxos[MAX_DEPOSITS];
    component depositMerkleUpdates[MAX_DEPOSITS];

    // Withdrawal components
    component withdrawalPubkeys[MAX_WITHDRAWALS];
    component withdrawalCommitmentsOld[MAX_WITHDRAWALS];
    component withdrawalCommitmentsNew[MAX_WITHDRAWALS];
    component withdrawalNullifiersComputed[MAX_WITHDRAWALS];
    component withdrawalMerkleUpdates[MAX_WITHDRAWALS];
    component nullifierMerkleUpdates[MAX_WITHDRAWALS];

    // ========================================
    // INTERNAL SIGNALS
    // ========================================

    signal intermediateStateRoots[MAX_TRANSFERS * 2 + MAX_DEPOSITS + MAX_WITHDRAWALS + 1];
    signal intermediateNullifierRoots[MAX_WITHDRAWALS + 1];

    intermediateStateRoots[0] <== oldStateRoot;
    intermediateNullifierRoots[0] <== oldNullifierRoot;

    // ========================================
    // PROCESS TRANSFERS
    // ========================================

    for (var t = 0; t < MAX_TRANSFERS; t++) {
        // Constraint: transferEnabled must be 0 or 1
        transferEnabled[t] * (1 - transferEnabled[t]) === 0;

        // Derive sender pubkey
        senderPubkeys[t] = PublicKey();
        senderPubkeys[t].privkey <== senderPrivkeys[t];

        // Compute sender's old commitment
        senderCommitmentsOld[t] = UTXOCommitment();
        senderCommitmentsOld[t].ownerPubkey <== senderPubkeys[t].pubkey;
        senderCommitmentsOld[t].balance <== senderBalances[t];
        senderCommitmentsOld[t].assetId <== senderAssetIds[t];
        senderCommitmentsOld[t].nonce <== senderNonces[t];

        // Compute sender's new commitment (with reduced balance)
        senderCommitmentsNew[t] = UTXOCommitment();
        senderCommitmentsNew[t].ownerPubkey <== senderPubkeys[t].pubkey;
        senderCommitmentsNew[t].balance <== senderBalances[t] - amounts[t];
        senderCommitmentsNew[t].assetId <== senderAssetIds[t];
        senderCommitmentsNew[t].nonce <== senderNonces[t] + 1;

        // Compute recipient's old commitment
        recipientCommitmentsOld[t] = UTXOCommitment();
        recipientCommitmentsOld[t].ownerPubkey <== recipientPubkeys[t];
        recipientCommitmentsOld[t].balance <== recipientBalances[t];
        recipientCommitmentsOld[t].assetId <== recipientAssetIds[t];
        recipientCommitmentsOld[t].nonce <== recipientNonces[t];

        // Compute recipient's new commitment (with increased balance)
        recipientCommitmentsNew[t] = UTXOCommitment();
        recipientCommitmentsNew[t].ownerPubkey <== recipientPubkeys[t];
        recipientCommitmentsNew[t].balance <== recipientBalances[t] + amounts[t];
        recipientCommitmentsNew[t].assetId <== recipientAssetIds[t];
        recipientCommitmentsNew[t].nonce <== recipientNonces[t] + 1;

        // Compute transfer nullifier (only used if enabled)
        transferNullifiers[t] = Nullifier();
        transferNullifiers[t].privkey <== senderPrivkeys[t];
        transferNullifiers[t].commitment <== senderCommitmentsOld[t].commitment;

        // Balance check (sender must have enough)
        senderBalanceChecks[t] = SufficientBalance(BALANCE_BITS);
        senderBalanceChecks[t].balance <== senderBalances[t];
        senderBalanceChecks[t].amount <== amounts[t] * transferEnabled[t];

        // Asset match check (rewritten for R1CS: (a - b) * c === 0)
        (senderAssetIds[t] - recipientAssetIds[t]) * transferEnabled[t] === 0;

        // Merkle update for sender
        senderMerkleUpdates[t] = MerkleUpdate(MERKLE_DEPTH);
        senderMerkleUpdates[t].oldLeaf <== senderCommitmentsOld[t].commitment;
        senderMerkleUpdates[t].newLeaf <== senderCommitmentsNew[t].commitment;
        for (var i = 0; i < MERKLE_DEPTH; i++) {
            senderMerkleUpdates[t].pathElements[i] <== senderPathElements[t][i];
            senderMerkleUpdates[t].pathIndices[i] <== senderPathIndices[t][i];
        }

        // Merkle update for recipient
        recipientMerkleUpdates[t] = MerkleUpdate(MERKLE_DEPTH);
        recipientMerkleUpdates[t].oldLeaf <== recipientCommitmentsOld[t].commitment;
        recipientMerkleUpdates[t].newLeaf <== recipientCommitmentsNew[t].commitment;
        for (var i = 0; i < MERKLE_DEPTH; i++) {
            recipientMerkleUpdates[t].pathElements[i] <== recipientPathElements[t][i];
            recipientMerkleUpdates[t].pathIndices[i] <== recipientPathIndices[t][i];
        }

        // If enabled, verify Merkle updates chain correctly
        // If disabled, state root should remain unchanged
        transferMuxState[t] = Mux1();
        transferMuxState[t].c[0] <== intermediateStateRoots[t * 2];     // No change if disabled
        transferMuxState[t].c[1] <== recipientMerkleUpdates[t].newRoot; // New root if enabled
        transferMuxState[t].s <== transferEnabled[t];

        // When enabled, verify chain: prev_root == sender_old_root
        // sender_new_root == recipient_old_root
        (intermediateStateRoots[t * 2] - senderMerkleUpdates[t].oldRoot) * transferEnabled[t] === 0;
        (senderMerkleUpdates[t].newRoot - recipientMerkleUpdates[t].oldRoot) * transferEnabled[t] === 0;

        // Rewritten as (a-b)*s + b for R1CS compliance
        intermediateStateRoots[t * 2 + 1] <== (senderMerkleUpdates[t].newRoot - intermediateStateRoots[t * 2]) * transferEnabled[t] + intermediateStateRoots[t * 2];
        intermediateStateRoots[t * 2 + 2] <== transferMuxState[t].out;
    }

    // ========================================
    // PROCESS DEPOSITS
    // ========================================

    signal depositStateBase;
    depositStateBase <== intermediateStateRoots[MAX_TRANSFERS * 2];

    signal depositIntermediateRoots[MAX_DEPOSITS + 1];
    depositIntermediateRoots[0] <== depositStateBase;

    // Simple hash chain for deposits (without the problematic HashChain template)
    signal depositHashAcc[MAX_DEPOSITS + 1];
    component depositHashers[MAX_DEPOSITS];
    depositHashAcc[0] <== 0;

    for (var d = 0; d < MAX_DEPOSITS; d++) {
        // Constraint: depositEnabled must be 0 or 1
        depositEnabled[d] * (1 - depositEnabled[d]) === 0;

        // Compute deposit commitment
        depositCommitments[d] = DepositCommitment();
        depositCommitments[d].amount <== depositAmounts[d];
        depositCommitments[d].assetId <== depositAssetIds[d];
        depositCommitments[d].recipientPubkey <== depositRecipientPubkeys[d];
        depositCommitments[d].depositNonce <== depositNonces[d];

        // Hash chain for deposit commitments
        depositHashers[d] = Hash2();
        depositHashers[d].in[0] <== depositHashAcc[d];
        depositHashers[d].in[1] <== depositCommitments[d].commitment * depositEnabled[d];
        depositHashAcc[d + 1] <== depositHashers[d].out;

        // Create new UTXO for deposit recipient
        depositNewUtxos[d] = UTXOCommitment();
        depositNewUtxos[d].ownerPubkey <== depositRecipientPubkeys[d];
        depositNewUtxos[d].balance <== depositAmounts[d];
        depositNewUtxos[d].assetId <== depositAssetIds[d];
        depositNewUtxos[d].nonce <== depositNonces[d];

        // Merkle insert (old leaf is empty, new leaf is commitment)
        depositMerkleUpdates[d] = MerkleUpdate(MERKLE_DEPTH);
        depositMerkleUpdates[d].oldLeaf <== 0; // Empty slot
        depositMerkleUpdates[d].newLeaf <== depositNewUtxos[d].commitment;
        for (var i = 0; i < MERKLE_DEPTH; i++) {
            depositMerkleUpdates[d].pathElements[i] <== depositPathElements[d][i];
            depositMerkleUpdates[d].pathIndices[i] <== depositPathIndices[d][i];
        }

        // Update intermediate root (skip if disabled)
        (depositIntermediateRoots[d] - depositMerkleUpdates[d].oldRoot) * depositEnabled[d] === 0;
        // Rewritten as (a-b)*s + b for R1CS compliance
        depositIntermediateRoots[d + 1] <== (depositMerkleUpdates[d].newRoot - depositIntermediateRoots[d]) * depositEnabled[d] + depositIntermediateRoots[d];
    }

    // Verify deposit hash matches public input
    depositHash === depositHashAcc[MAX_DEPOSITS];

    // ========================================
    // PROCESS WITHDRAWALS
    // ========================================

    signal withdrawalStateBase;
    withdrawalStateBase <== depositIntermediateRoots[MAX_DEPOSITS];

    signal withdrawalIntermediateStateRoots[MAX_WITHDRAWALS + 1];
    withdrawalIntermediateStateRoots[0] <== withdrawalStateBase;

    for (var w = 0; w < MAX_WITHDRAWALS; w++) {
        // Constraint: withdrawalEnabled must be 0 or 1
        withdrawalEnabled[w] * (1 - withdrawalEnabled[w]) === 0;

        // Derive withdrawal pubkey
        withdrawalPubkeys[w] = PublicKey();
        withdrawalPubkeys[w].privkey <== withdrawalPrivkeys[w];

        // Compute old commitment
        withdrawalCommitmentsOld[w] = UTXOCommitment();
        withdrawalCommitmentsOld[w].ownerPubkey <== withdrawalPubkeys[w].pubkey;
        withdrawalCommitmentsOld[w].balance <== withdrawalBalances[w];
        withdrawalCommitmentsOld[w].assetId <== withdrawalAssetIds[w];
        withdrawalCommitmentsOld[w].nonce <== withdrawalNonces[w];

        // Compute new commitment (reduced balance after withdrawal)
        withdrawalCommitmentsNew[w] = UTXOCommitment();
        withdrawalCommitmentsNew[w].ownerPubkey <== withdrawalPubkeys[w].pubkey;
        withdrawalCommitmentsNew[w].balance <== withdrawalBalances[w] - withdrawalAmounts[w];
        withdrawalCommitmentsNew[w].assetId <== withdrawalAssetIds[w];
        withdrawalCommitmentsNew[w].nonce <== withdrawalNonces[w] + 1;

        // Compute nullifier
        withdrawalNullifiersComputed[w] = Nullifier();
        withdrawalNullifiersComputed[w].privkey <== withdrawalPrivkeys[w];
        withdrawalNullifiersComputed[w].commitment <== withdrawalCommitmentsOld[w].commitment;

        // Verify nullifier matches public input (when enabled)
        (withdrawalNullifiersComputed[w].nullifier - withdrawalNullifiers[w]) * withdrawalEnabled[w] === 0;

        // Update state tree
        withdrawalMerkleUpdates[w] = MerkleUpdate(MERKLE_DEPTH);
        withdrawalMerkleUpdates[w].oldLeaf <== withdrawalCommitmentsOld[w].commitment;
        withdrawalMerkleUpdates[w].newLeaf <== withdrawalCommitmentsNew[w].commitment;
        for (var i = 0; i < MERKLE_DEPTH; i++) {
            withdrawalMerkleUpdates[w].pathElements[i] <== withdrawalPathElements[w][i];
            withdrawalMerkleUpdates[w].pathIndices[i] <== withdrawalPathIndices[w][i];
        }

        // Update nullifier tree (insert nullifier)
        nullifierMerkleUpdates[w] = MerkleUpdate(MERKLE_DEPTH);
        nullifierMerkleUpdates[w].oldLeaf <== 0; // Empty slot
        nullifierMerkleUpdates[w].newLeaf <== withdrawalNullifiersComputed[w].nullifier;
        for (var i = 0; i < MERKLE_DEPTH; i++) {
            nullifierMerkleUpdates[w].pathElements[i] <== nullifierPathElements[w][i];
            nullifierMerkleUpdates[w].pathIndices[i] <== nullifierPathIndices[w][i];
        }

        // Chain state updates
        (withdrawalIntermediateStateRoots[w] - withdrawalMerkleUpdates[w].oldRoot) * withdrawalEnabled[w] === 0;
        // Rewritten as (a-b)*s + b for R1CS compliance
        withdrawalIntermediateStateRoots[w + 1] <== (withdrawalMerkleUpdates[w].newRoot - withdrawalIntermediateStateRoots[w]) * withdrawalEnabled[w] + withdrawalIntermediateStateRoots[w];

        // Chain nullifier updates
        (intermediateNullifierRoots[w] - nullifierMerkleUpdates[w].oldRoot) * withdrawalEnabled[w] === 0;
        // Rewritten as (a-b)*s + b for R1CS compliance
        intermediateNullifierRoots[w + 1] <== (nullifierMerkleUpdates[w].newRoot - intermediateNullifierRoots[w]) * withdrawalEnabled[w] + intermediateNullifierRoots[w];
    }

    // ========================================
    // FINAL STATE VERIFICATION
    // ========================================

    newStateRoot === withdrawalIntermediateStateRoots[MAX_WITHDRAWALS];
    newNullifierRoot === intermediateNullifierRoots[MAX_WITHDRAWALS];
}

// Main circuit instantiation
// Parameters chosen for mobile proving feasibility:
// - MERKLE_DEPTH=20: ~1M accounts
// - MAX_TRANSFERS=4: 4 transfers per batch
// - MAX_DEPOSITS=2: 2 deposits per batch
// - MAX_WITHDRAWALS=2: 2 withdrawals per batch
// - BALANCE_BITS=64: u64 balances

component main {public [
    oldStateRoot,
    newStateRoot,
    oldNullifierRoot,
    newNullifierRoot,
    depositHash,
    withdrawalNullifiers
]} = Settlement(20, 4, 2, 2, 64);
