pragma circom 2.1.0;

include "./poseidon.circom";
include "../node_modules/circomlib/circuits/comparators.circom";
include "../node_modules/circomlib/circuits/bitify.circom";
include "../node_modules/circomlib/circuits/gates.circom";

/**
 * PublicKey - Derive public key from private key
 * pubkey = Poseidon(privkey)
 *
 * Note: In production, use proper EdDSA on BabyJubjub for signatures.
 * This simplified version is for demonstration.
 */
template PublicKey() {
    signal input privkey;
    signal output pubkey;

    component hasher = Poseidon(1);
    hasher.inputs[0] <== privkey;

    pubkey <== hasher.out;
}

/**
 * UTXOCommitment - Create a UTXO commitment
 *
 * commitment = Poseidon(owner_pubkey, balance, asset_id, nonce)
 *
 * This is the leaf value stored in the state Merkle tree.
 * The commitment hides the balance while binding the owner.
 */
template UTXOCommitment() {
    signal input ownerPubkey;
    signal input balance;
    signal input assetId;
    signal input nonce;

    signal output commitment;

    component hasher = Hash4();
    hasher.in[0] <== ownerPubkey;
    hasher.in[1] <== balance;
    hasher.in[2] <== assetId;
    hasher.in[3] <== nonce;

    commitment <== hasher.out;
}

/**
 * UTXOCommitmentCheck - Verify a commitment matches given values
 *
 * Proves: I know the preimage (pubkey, balance, asset, nonce) of this commitment
 */
template UTXOCommitmentCheck() {
    signal input ownerPubkey;
    signal input balance;
    signal input assetId;
    signal input nonce;
    signal input commitment;

    component computed = UTXOCommitment();
    computed.ownerPubkey <== ownerPubkey;
    computed.balance <== balance;
    computed.assetId <== assetId;
    computed.nonce <== nonce;

    commitment === computed.commitment;
}

/**
 * DepositCommitment - Create a deposit note commitment
 *
 * Used for L1 → L2 deposits. Includes the depositor's L2 pubkey.
 * commitment = Poseidon(amount, asset_id, recipient_pubkey, deposit_nonce)
 */
template DepositCommitment() {
    signal input amount;
    signal input assetId;
    signal input recipientPubkey;
    signal input depositNonce;

    signal output commitment;

    component hasher = Hash4();
    hasher.in[0] <== amount;
    hasher.in[1] <== assetId;
    hasher.in[2] <== recipientPubkey;
    hasher.in[3] <== depositNonce;

    commitment <== hasher.out;
}

/**
 * EmptyLeaf - Compute the empty leaf value
 * Used for sparse Merkle trees where empty slots have a known value
 */
template EmptyLeaf() {
    signal output value;

    // Empty leaf = Poseidon(0, 0, 0, 0)
    component hasher = Hash4();
    hasher.in[0] <== 0;
    hasher.in[1] <== 0;
    hasher.in[2] <== 0;
    hasher.in[3] <== 0;

    value <== hasher.out;
}

/**
 * BalanceCheck - Verify balance is non-negative and within bounds
 *
 * @param bits - Number of bits for balance (e.g., 64 for u64)
 */
template BalanceCheck(bits) {
    signal input balance;

    // Range check: 0 <= balance < 2^bits
    component rangeCheck = Num2Bits(bits);
    rangeCheck.in <== balance;

    // Implicit: if balance >= 2^bits, Num2Bits will fail
}

/**
 * SufficientBalance - Check sender has enough balance for transfer
 */
template SufficientBalance(bits) {
    signal input balance;
    signal input amount;

    // balance >= amount
    component gte = GreaterEqThan(bits);
    gte.in[0] <== balance;
    gte.in[1] <== amount;

    gte.out === 1;
}

/**
 * BalanceConservation - Verify total inputs equal total outputs
 *
 * Used to ensure no value is created or destroyed in a transfer.
 * sender_old + receiver_old = sender_new + receiver_new
 */
template BalanceConservation() {
    signal input senderOldBalance;
    signal input receiverOldBalance;
    signal input senderNewBalance;
    signal input receiverNewBalance;

    // Total balance must be conserved
    senderOldBalance + receiverOldBalance === senderNewBalance + receiverNewBalance;
}

/**
 * AssetMatch - Verify sender and receiver use same asset
 */
template AssetMatch() {
    signal input senderAssetId;
    signal input receiverAssetId;

    senderAssetId === receiverAssetId;
}

/**
 * NonceIncrement - Verify nonce is incremented by 1
 */
template NonceIncrement() {
    signal input oldNonce;
    signal input newNonce;

    newNonce === oldNonce + 1;
}
