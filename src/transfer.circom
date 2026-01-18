pragma circom 2.1.0;

/**
 * Transfer Circuit - Single L2 transfer proof
 *
 * This circuit proves a valid transfer from sender to receiver.
 * Used for:
 * - P2P mesh transactions (offline)
 * - Individual transfers submitted to L2
 *
 * The proof demonstrates:
 * 1. Sender owns the input UTXO (knows private key)
 * 2. Sender has sufficient balance
 * 3. Nullifier is correctly computed (prevents double-spend)
 * 4. New commitments are correctly computed
 * 5. Balance conservation is maintained
 * 6. State tree is correctly updated
 *
 * @param MERKLE_DEPTH - Depth of the state Merkle tree
 * @param BALANCE_BITS - Bits for balance representation
 */

include "../lib/poseidon.circom";
include "../lib/merkle.circom";
include "../lib/commitment.circom";
include "../lib/nullifier.circom";
include "../node_modules/circomlib/circuits/comparators.circom";
include "../node_modules/circomlib/circuits/bitify.circom";

template Transfer(MERKLE_DEPTH, BALANCE_BITS) {
    // ========================================
    // PUBLIC INPUTS
    // ========================================

    signal input oldStateRoot;        // Current state tree root
    signal input newStateRoot;        // New state tree root after transfer
    signal input nullifier;           // Nullifier for the spent UTXO
    signal input senderCommitmentNew; // Sender's new UTXO commitment (change)
    signal input recipientCommitment; // Recipient's new UTXO commitment

    // ========================================
    // PRIVATE INPUTS - Sender
    // ========================================

    signal input senderPrivkey;       // Sender's private key
    signal input senderBalance;       // Sender's current balance
    signal input senderAssetId;       // Asset being transferred
    signal input senderNonce;         // Sender's current nonce
    signal input senderPathElements[MERKLE_DEPTH];
    signal input senderPathIndices[MERKLE_DEPTH];

    // ========================================
    // PRIVATE INPUTS - Recipient
    // ========================================

    signal input recipientPubkey;     // Recipient's public key
    signal input recipientBalance;    // Recipient's current balance
    signal input recipientAssetId;    // Must match sender's asset
    signal input recipientNonce;      // Recipient's current nonce
    signal input recipientPathElements[MERKLE_DEPTH];
    signal input recipientPathIndices[MERKLE_DEPTH];

    // ========================================
    // PRIVATE INPUTS - Transfer details
    // ========================================

    signal input amount;              // Transfer amount

    // ========================================
    // STEP 1: Derive sender's public key
    // ========================================

    component senderPubkey = PublicKey();
    senderPubkey.privkey <== senderPrivkey;

    // ========================================
    // STEP 2: Compute sender's old commitment
    // ========================================

    component senderCommitmentOld = UTXOCommitment();
    senderCommitmentOld.ownerPubkey <== senderPubkey.pubkey;
    senderCommitmentOld.balance <== senderBalance;
    senderCommitmentOld.assetId <== senderAssetId;
    senderCommitmentOld.nonce <== senderNonce;

    // ========================================
    // STEP 3: Verify nullifier
    // ========================================

    component nullifierCheck = NullifierCheck();
    nullifierCheck.privkey <== senderPrivkey;
    nullifierCheck.commitment <== senderCommitmentOld.commitment;
    nullifierCheck.nullifier <== nullifier;

    // ========================================
    // STEP 4: Verify sender has sufficient balance
    // ========================================

    component balanceCheck = SufficientBalance(BALANCE_BITS);
    balanceCheck.balance <== senderBalance;
    balanceCheck.amount <== amount;

    // ========================================
    // STEP 5: Compute new balances
    // ========================================

    signal senderNewBalance;
    signal recipientNewBalance;

    senderNewBalance <== senderBalance - amount;
    recipientNewBalance <== recipientBalance + amount;

    // ========================================
    // STEP 6: Verify balance conservation
    // ========================================

    component conservation = BalanceConservation();
    conservation.senderOldBalance <== senderBalance;
    conservation.receiverOldBalance <== recipientBalance;
    conservation.senderNewBalance <== senderNewBalance;
    conservation.receiverNewBalance <== recipientNewBalance;

    // ========================================
    // STEP 7: Verify assets match
    // ========================================

    component assetMatch = AssetMatch();
    assetMatch.senderAssetId <== senderAssetId;
    assetMatch.receiverAssetId <== recipientAssetId;

    // ========================================
    // STEP 8: Compute sender's new commitment
    // ========================================

    component senderNewCommit = UTXOCommitment();
    senderNewCommit.ownerPubkey <== senderPubkey.pubkey;
    senderNewCommit.balance <== senderNewBalance;
    senderNewCommit.assetId <== senderAssetId;
    senderNewCommit.nonce <== senderNonce + 1;

    // Verify it matches public input
    senderCommitmentNew === senderNewCommit.commitment;

    // ========================================
    // STEP 9: Compute recipient's new commitment
    // ========================================

    component recipientNewCommit = UTXOCommitment();
    recipientNewCommit.ownerPubkey <== recipientPubkey;
    recipientNewCommit.balance <== recipientNewBalance;
    recipientNewCommit.assetId <== recipientAssetId;
    recipientNewCommit.nonce <== recipientNonce + 1;

    // Verify it matches public input
    recipientCommitment === recipientNewCommit.commitment;

    // ========================================
    // STEP 10: Compute recipient's old commitment
    // ========================================

    component recipientCommitmentOld = UTXOCommitment();
    recipientCommitmentOld.ownerPubkey <== recipientPubkey;
    recipientCommitmentOld.balance <== recipientBalance;
    recipientCommitmentOld.assetId <== recipientAssetId;
    recipientCommitmentOld.nonce <== recipientNonce;

    // ========================================
    // STEP 11: Verify Merkle tree updates
    // ========================================

    // Update sender's leaf
    component senderUpdate = MerkleUpdate(MERKLE_DEPTH);
    senderUpdate.oldLeaf <== senderCommitmentOld.commitment;
    senderUpdate.newLeaf <== senderNewCommit.commitment;
    for (var i = 0; i < MERKLE_DEPTH; i++) {
        senderUpdate.pathElements[i] <== senderPathElements[i];
        senderUpdate.pathIndices[i] <== senderPathIndices[i];
    }

    // Verify sender's old root matches input
    oldStateRoot === senderUpdate.oldRoot;

    // Update recipient's leaf (using intermediate root)
    component recipientUpdate = MerkleUpdate(MERKLE_DEPTH);
    recipientUpdate.oldLeaf <== recipientCommitmentOld.commitment;
    recipientUpdate.newLeaf <== recipientNewCommit.commitment;
    for (var i = 0; i < MERKLE_DEPTH; i++) {
        recipientUpdate.pathElements[i] <== recipientPathElements[i];
        recipientUpdate.pathIndices[i] <== recipientPathIndices[i];
    }

    // Chain: sender's new root should be recipient's old root
    senderUpdate.newRoot === recipientUpdate.oldRoot;

    // Verify final root matches input
    newStateRoot === recipientUpdate.newRoot;
}

// Default instantiation for mobile (smaller tree for faster proving)
component main {public [oldStateRoot, newStateRoot, nullifier, senderCommitmentNew, recipientCommitment]} = Transfer(20, 64);
