/// Test Tokens for Bunty AMM Testing
/// These are simple fungible tokens for testing purposes only
module test_tokens::test_coins {
    use sui::coin::{Self, TreasuryCap};
    use sui::url;

    /// Test Token A (similar to USDC)
    public struct USDC has drop {}

    /// Test Token B (similar to EURC)
    public struct EURC has drop {}

    /// Test Token C (for multi-hop testing)
    public struct DAI has drop {}

    /// Initialize USDC
    fun init(witness: USDC, ctx: &mut TxContext) {
        let (treasury, metadata) = coin::create_currency(
            witness,
            6, // decimals
            b"USDC",
            b"USD Coin",
            b"Test USDC for Bunty AMM",
            option::some(url::new_unsafe_from_bytes(b"https://example.com/usdc.png")),
            ctx
        );

        transfer::public_freeze_object(metadata);
        transfer::public_transfer(treasury, tx_context::sender(ctx));
    }

    /// Mint USDC tokens
    public fun mint_usdc(
        treasury: &mut TreasuryCap<USDC>,
        amount: u64,
        ctx: &mut TxContext
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, tx_context::sender(ctx));
    }
}
