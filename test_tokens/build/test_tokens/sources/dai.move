/// Test DAI Token for Bunty AMM Testing
module test_tokens::dai {
    use sui::coin::{Self, TreasuryCap};

    /// One-time witness for DAI
    public struct DAI has drop {}

    /// Initialize DAI token
    fun init(witness: DAI, ctx: &mut TxContext) {
        let (treasury, metadata) = coin::create_currency(
            witness,
            6,
            b"DAI",
            b"Test DAI",
            b"Test DAI for Bunty AMM",
            option::none(),
            ctx
        );
        transfer::public_freeze_object(metadata);
        transfer::public_transfer(treasury, tx_context::sender(ctx));
    }

    /// Mint DAI
    public fun mint(
        treasury: &mut TreasuryCap<DAI>,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, recipient);
    }
}
