/// Test Tokens for Bunty AMM On-Chain Testing
module test_tokens::coins {
    use sui::coin::{Self, TreasuryCap};

    /// One-time witness
    public struct COINS has drop {}

    /// Test Token A (USDC-like)
    public struct USDC has drop {}

    /// Test Token B (EURC-like)
    public struct EURC has drop {}

    /// Test Token C (DAI-like, for multi-hop)
    public struct DAI has drop {}

    /// Initialize all test tokens
    #[allow(unused_variable, deprecated_usage)]
    fun init(_witness: COINS, ctx: &mut TxContext) {
        // Create USDC
        let (treasury_usdc, metadata_usdc) = coin::create_currency(
            USDC {},
            6, // 6 decimals
            b"USDC",
            b"Test USD Coin",
            b"Test USDC for Bunty AMM",
            option::none(),
            ctx
        );

        // Create EURC
        let (treasury_eurc, metadata_eurc) = coin::create_currency(
            EURC {},
            6,
            b"EURC",
            b"Test EUR Coin",
            b"Test EURC for Bunty AMM",
            option::none(),
            ctx
        );

        // Create DAI
        let (treasury_dai, metadata_dai) = coin::create_currency(
            DAI {},
            6,
            b"DAI",
            b"Test DAI",
            b"Test DAI for Bunty AMM",
            option::none(),
            ctx
        );

        // Freeze metadata
        transfer::public_freeze_object(metadata_usdc);
        transfer::public_freeze_object(metadata_eurc);
        transfer::public_freeze_object(metadata_dai);

        // Transfer treasury caps to sender
        transfer::public_transfer(treasury_usdc, tx_context::sender(ctx));
        transfer::public_transfer(treasury_eurc, tx_context::sender(ctx));
        transfer::public_transfer(treasury_dai, tx_context::sender(ctx));
    }

    /// Mint USDC
    public fun mint_usdc(
        treasury: &mut TreasuryCap<USDC>,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, recipient);
    }

    /// Mint EURC
    public fun mint_eurc(
        treasury: &mut TreasuryCap<EURC>,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, recipient);
    }

    /// Mint DAI
    public fun mint_dai(
        treasury: &mut TreasuryCap<DAI>,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, recipient);
    }
}
