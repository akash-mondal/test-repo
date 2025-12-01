/// Test EURC Token for Bunty AMM Testing
module test_tokens::eurc {
    use sui::coin::{Self, TreasuryCap};

    /// One-time witness for EURC
    public struct EURC has drop {}

    /// Initialize EURC token
    fun init(witness: EURC, ctx: &mut TxContext) {
        let (treasury, metadata) = coin::create_currency(
            witness,
            6,
            b"EURC",
            b"Test EUR Coin",
            b"Test EURC for Bunty AMM",
            option::none(),
            ctx
        );
        transfer::public_freeze_object(metadata);
        transfer::public_transfer(treasury, tx_context::sender(ctx));
    }

    /// Mint EURC
    public fun mint(
        treasury: &mut TreasuryCap<EURC>,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, recipient);
    }
}
