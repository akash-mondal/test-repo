/// Test USDC Token for Bunty AMM Testing
module test_tokens::usdc {
    use sui::coin::{Self, TreasuryCap};

    /// One-time witness for USDC
    public struct USDC has drop {}

    /// Initialize USDC token
    fun init(witness: USDC, ctx: &mut TxContext) {
        let (treasury, metadata) = coin::create_currency(
            witness,
            6,
            b"USDC",
            b"Test USD Coin",
            b"Test USDC for Bunty AMM",
            option::none(),
            ctx
        );
        transfer::public_freeze_object(metadata);
        transfer::public_transfer(treasury, tx_context::sender(ctx));
    }

    /// Mint USDC
    public fun mint(
        treasury: &mut TreasuryCap<USDC>,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, recipient);
    }
}
