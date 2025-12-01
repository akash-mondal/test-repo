/// LP Position NFT - Your Liquidity Ownership Certificate
///
/// This is like a digital receipt for your liquidity provision, but way cooler!
/// Instead of just storing numbers in a database, you get an actual NFT that:
///
/// 1. Proves you own part of a liquidity pool
/// 2. Shows your current position value in real-time
/// 3. Tracks how much fees you've earned
/// 4. Can be transferred/sold to others
/// 5. Can be displayed in wallets and NFT marketplaces
/// 6. Has dynamic metadata that updates as your position changes
///
/// Think of it like a stock certificate, but on-chain and programmable!
///
/// Example journey:
/// 1. Alice adds 1000 USDC + 500 SUI to a pool
/// 2. She receives an NFT with ID #42
/// 3. NFT metadata shows: "707 LP tokens, $1500 value, $5.32 fees earned"
/// 4. Every swap increases her fees: "$5.32 → $5.45 → $6.01"
/// 5. She can sell NFT #42 to Bob, who now owns her position
/// 6. Or she can burn it to withdraw her liquidity
module bunty_amm::lp_position_nft {
    // Using auto-imported UID and ID
    // Using auto-imported TxContext
    // transfer is imported by default
    use sui::display;
    use sui::package;
    use sui::clock::{Self, Clock};
    use std::string::{Self, String};

    use bunty_amm::events;
    use bunty_amm::math;

    // ======== Constants ========

    /// Default image URL for LP NFTs (can be customized)
    const DEFAULT_IMAGE_URL: vector<u8> = b"https://example.com/lp-nft-image.png";

    // ======== Error Codes ========

    /// Trying to claim fees when none are available

    /// Position has no liquidity (already fully withdrawn)
    const E_POSITION_EMPTY: u64 = 2;


    // ======== Structs ========

    /// One-Time-Witness for creating Display
    public struct LP_POSITION_NFT has drop {}

    /// The LP Position NFT
    ///
    /// This represents ownership of a liquidity position in a specific pool.
    /// All the important data about your position is stored here.
    public struct LPPositionNFT has key, store {
        id: UID,

        /// Which pool this position belongs to
        /// Example: 0xabc123... (the USDC/SUI pool)
        pool_id: ID,

        /// How many LP tokens this position represents
        /// Example: 707 LP tokens = you own X% of the pool
        /// Your % = (your_lp_tokens / total_lp_supply) * 100
        lp_tokens: u64,

        /// When this position was created
        /// Useful for tracking holding period and time-based rewards
        created_at: u64,

        /// Last time fees were claimed
        /// Used to calculate pending fees
        last_fee_claim_time: u64,

        /// Cumulative fees earned from token A (lifetime)
        /// Example: 15.5 USDC earned total
        fees_earned_a: u64,

        /// Cumulative fees earned from token B (lifetime)
        /// Example: 7.2 SUI earned total
        fees_earned_b: u64,

        /// Token types (stored as strings for display)
        /// Example: "USDC/SUI"
        token_pair: String,

        /// Fee tier of the pool (5, 30, or 100 BPS)
        fee_tier: u64,
    }


    // ======== Initialization ========

    /// Initialize the NFT display (called once at deployment)
    ///
    /// This sets up how the NFT appears in wallets and marketplaces.
    /// We define templates for name, description, image, etc.
    fun init(otw: LP_POSITION_NFT, ctx: &mut TxContext) {
        // Create publisher for setting up Display
        let publisher = package::claim(otw, ctx);

        // Set up display fields
        // These use template strings that get filled in with actual data
        let mut display = display::new<LPPositionNFT>(&publisher, ctx);

        // Example: "LP Position #42 - USDC/SUI 0.3%"
        display::add(&mut display, string::utf8(b"name"),
            string::utf8(b"LP Position - {token_pair} {fee_tier}%"));

        // Description with dynamic data
        display::add(&mut display, string::utf8(b"description"),
            string::utf8(b"Liquidity Provider position with {lp_tokens} LP tokens. Earning fees from {token_pair} swaps."));

        // Image (could be generated dynamically based on position size)
        display::add(&mut display, string::utf8(b"image_url"),
            string::utf8(DEFAULT_IMAGE_URL));

        // Additional metadata
        display::add(&mut display, string::utf8(b"pool_id"),
            string::utf8(b"{pool_id}"));
        display::add(&mut display, string::utf8(b"lp_tokens"),
            string::utf8(b"{lp_tokens}"));
        display::add(&mut display, string::utf8(b"fees_earned_a"),
            string::utf8(b"{fees_earned_a}"));
        display::add(&mut display, string::utf8(b"fees_earned_b"),
            string::utf8(b"{fees_earned_b}"));

        // Finalize and make display public
        display::update_version(&mut display);
        transfer::public_transfer(publisher, tx_context::sender(ctx));
        transfer::public_transfer(display, tx_context::sender(ctx));
    }

    // ======== NFT Creation ========

    /// Mint a new LP Position NFT
    ///
    /// Called when someone adds liquidity to a pool.
    ///
    /// Example:
    /// - Alice adds liquidity to USDC/SUI pool
    /// - She gets 707 LP tokens
    /// - We mint NFT #42 for her
    /// - NFT shows: "707 LP tokens in USDC/SUI 0.3% pool"
    public fun mint(
        pool_id: ID,
        lp_tokens: u64,
        token_pair: String,
        fee_tier: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): LPPositionNFT {
        let current_time = clock::timestamp_ms(clock);

        let nft = LPPositionNFT {
            id: object::new(ctx),
            pool_id,
            lp_tokens,
            created_at: current_time,
            last_fee_claim_time: current_time,
            fees_earned_a: 0,
            fees_earned_b: 0,
            token_pair,
            fee_tier,
        };

        nft
    }

    // ======== Position Management ========

    /// Increase LP tokens in this position (when adding more liquidity)
    ///
    /// Example:
    /// - Alice's NFT has 707 LP tokens
    /// - She adds more liquidity, gets 141 more LP tokens
    /// - We update her NFT: 707 + 141 = 848 LP tokens
    public fun increase_position(
        nft: &mut LPPositionNFT,
        additional_lp_tokens: u64,
    ) {
        nft.lp_tokens = nft.lp_tokens + additional_lp_tokens;
    }

    /// Decrease LP tokens in this position (when removing liquidity)
    ///
    /// Example:
    /// - Bob's NFT has 848 LP tokens
    /// - He removes 25% of liquidity (212 LP tokens)
    /// - We update his NFT: 848 - 212 = 636 LP tokens
    ///
    /// If LP tokens reach 0, the NFT should be burned.
    public fun decrease_position(
        nft: &mut LPPositionNFT,
        lp_tokens_to_remove: u64,
    ) {
        assert!(nft.lp_tokens >= lp_tokens_to_remove, E_POSITION_EMPTY);
        nft.lp_tokens = nft.lp_tokens - lp_tokens_to_remove;
    }

    /// Record fees earned by this position
    ///
    /// Called when user claims fees.
    ///
    /// Example:
    /// - Pool earned 50 USDC and 25 SUI in fees total
    /// - Alice owns 10% of pool (70.7 LP tokens out of 707 total)
    /// - Alice's share: 5 USDC + 2.5 SUI
    /// - We update her NFT metadata: fees_earned_a += 5, fees_earned_b += 2.5
    public fun record_fee_claim(
        nft: &mut LPPositionNFT,
        fee_amount_a: u64,
        fee_amount_b: u64,
        clock: &Clock,
    ) {
        nft.fees_earned_a = nft.fees_earned_a + fee_amount_a;
        nft.fees_earned_b = nft.fees_earned_b + fee_amount_b;
        nft.last_fee_claim_time = clock::timestamp_ms(clock);
    }

    /// Burn the NFT (when position is fully withdrawn)
    ///
    /// Example:
    /// - Carol removes all her liquidity
    /// - Her NFT now has 0 LP tokens
    /// - We burn the NFT (it ceases to exist)
    public fun burn(nft: LPPositionNFT) {
        assert!(nft.lp_tokens == 0, E_POSITION_EMPTY);

        let LPPositionNFT {
            id,
            pool_id: _,
            lp_tokens: _,
            created_at: _,
            last_fee_claim_time: _,
            fees_earned_a: _,
            fees_earned_b: _,
            token_pair: _,
            fee_tier: _,
        } = nft;

        object::delete(id);
    }

    // ======== Transfer Function ========

    /// Transfer this NFT to another user
    ///
    /// This is powerful! It means:
    /// - You can sell your LP position on an NFT marketplace
    /// - You can gift it to someone
    /// - You can use it as collateral in DeFi protocols
    ///
    /// Example:
    /// - Alice lists her LP NFT on a marketplace for 1500 USDC
    /// - Bob buys it
    /// - Bob now owns the LP position and can claim the fees
    public fun transfer_nft(
        nft: LPPositionNFT,
        recipient: address,
        clock: &Clock,
        ctx: &TxContext
    ) {
        // Emit transfer event for tracking
        events::emit_position_transferred(
            object::id(&nft),
            nft.pool_id,
            tx_context::sender(ctx),
            recipient,
            nft.lp_tokens,
            clock::timestamp_ms(clock),
        );

        transfer::public_transfer(nft, recipient);
    }

    // ======== View Functions (Read-Only) ========

    /// Get position details
    ///
    /// Frontend uses this to display:
    /// - "You have 707 LP tokens"
    /// - "Worth approximately $1500"
    /// - "Earned $5.32 in fees"
    public fun get_position_info(nft: &LPPositionNFT): (ID, u64, u64, u64) {
        (
            nft.pool_id,
            nft.lp_tokens,
            nft.fees_earned_a,
            nft.fees_earned_b
        )
    }

    /// Get LP token amount
    public fun get_lp_tokens(nft: &LPPositionNFT): u64 {
        nft.lp_tokens
    }

    /// Get pool ID
    public fun get_pool_id(nft: &LPPositionNFT): ID {
        nft.pool_id
    }

    /// Get total fees earned (lifetime)
    public fun get_fees_earned(nft: &LPPositionNFT): (u64, u64) {
        (nft.fees_earned_a, nft.fees_earned_b)
    }

    /// Get creation timestamp
    public fun get_created_at(nft: &LPPositionNFT): u64 {
        nft.created_at
    }

    /// Get last fee claim time
    public fun get_last_fee_claim_time(nft: &LPPositionNFT): u64 {
        nft.last_fee_claim_time
    }

    /// Get token pair string
    public fun get_token_pair(nft: &LPPositionNFT): String {
        nft.token_pair
    }

    /// Get fee tier
    public fun get_fee_tier(nft: &LPPositionNFT): u64 {
        nft.fee_tier
    }

    /// Get NFT ID
    public fun get_nft_id(nft: &LPPositionNFT): ID {
        object::id(nft)
    }

    // ======== Calculate Position Value ========

    /// Calculate current position value based on pool reserves
    ///
    /// This shows the user: "Your 707 LP tokens are worth X USDC + Y SUI"
    ///
    /// Formula:
    /// - Your share = lp_tokens / total_lp_supply
    /// - Your token A = reserve_a * your_share
    /// - Your token B = reserve_b * your_share
    ///
    /// Example:
    /// - Pool has 1000 USDC, 500 SUI, 707 LP tokens total
    /// - You have 70.7 LP tokens (10% of total)
    /// - Your value = 100 USDC + 50 SUI
    public fun calculate_position_value(
        nft: &LPPositionNFT,
        reserve_a: u64,
        reserve_b: u64,
        total_lp_supply: u64,
    ): (u64, u64) {
        // Avoid division by zero
        if (total_lp_supply == 0) {
            return (0, 0)
        };

        // Calculate proportional amounts
        let amount_a = math::mul_div(nft.lp_tokens, reserve_a, total_lp_supply);
        let amount_b = math::mul_div(nft.lp_tokens, reserve_b, total_lp_supply);

        (amount_a, amount_b)
    }

    /// Calculate impermanent loss vs holding
    ///
    /// This shows: "If you had just held tokens instead of LPing, you'd have X% more/less"
    ///
    /// Impermanent Loss happens when:
    /// - You provide liquidity at price 1.0
    /// - Price moves to 2.0
    /// - You would've been better off just holding the tokens
    ///
    /// Formula is complex, but basically compares:
    /// - Current LP value + fees earned
    /// - vs. Value if you had just held the tokens
    ///
    /// Note: Fees can offset impermanent loss!
    public fun calculate_impermanent_loss(
        initial_value_a: u64,
        initial_value_b: u64,
        current_value_a: u64,
        current_value_b: u64,
        fees_earned_a: u64,
        fees_earned_b: u64,
    ): (u64, bool) {
        // Simplified IL calculation
        // Real implementation would use more complex math
        // Returns (IL percentage, is_loss) where is_loss = true means you lost money

        let lp_value = current_value_a + current_value_b + fees_earned_a + fees_earned_b;
        let hold_value = initial_value_a + initial_value_b;

        if (lp_value >= hold_value) {
            // No loss, actually gained!
            let gain_pct = ((lp_value - hold_value) * 10000) / hold_value;
            (gain_pct, false)
        } else {
            // Impermanent loss occurred
            let loss_pct = ((hold_value - lp_value) * 10000) / hold_value;
            (loss_pct, true)
        }
    }
}
