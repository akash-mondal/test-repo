/// Events Module - Tracking Everything That Happens in the AMM
///
/// Think of events as the AMM's announcement system.
/// Every important action (swap, add liquidity, create pool) broadcasts an event.
///
/// Why we need events:
/// - Frontends can show real-time updates ("Pool just received $1000 in liquidity!")
/// - Analytics can track volume, fees, TVL over time
/// - Users can see their transaction history
/// - Indexers (like SubQuery) build databases from these events
///
/// Events are permanent and searchable - like a public ledger anyone can read.
module bunty_amm::events {
    use sui::event;

    // ======== Pool Creation Events ========

    /// Fired when someone creates a new trading pool
    ///
    /// Example: Alice creates a USDC/SUI pool
    /// - pool_id: 0xabc123...
    /// - token_a: "USDC"
    /// - token_b: "SUI"
    /// - initial_reserves: (1000 USDC, 500 SUI)
    /// - fee_bps: 30 (0.3%)
    ///
    /// Frontend can show: "New USDC/SUI pool created with 0.3% fee!"
    public struct PoolCreated has copy, drop {
        pool_id: ID,                    // Unique identifier for this pool
        token_a_type: std::ascii::String,     // First token type (e.g., "USDC")
        token_b_type: std::ascii::String,     // Second token type (e.g., "SUI")
        reserve_a: u64,                 // Initial amount of token A
        reserve_b: u64,                 // Initial amount of token B
        lp_supply: u64,                 // Initial LP tokens minted
        fee_bps: u64,                   // Fee in basis points (30 = 0.3%)
        creator: address,               // Who created the pool
        timestamp: u64,                 // When it was created
    }

    /// Emit pool creation event
    public fun emit_pool_created(
        pool_id: ID,
        token_a_type: std::ascii::String,
        token_b_type: std::ascii::String,
        reserve_a: u64,
        reserve_b: u64,
        lp_supply: u64,
        fee_bps: u64,
        creator: address,
        timestamp: u64,
    ) {
        event::emit(PoolCreated {
            pool_id,
            token_a_type,
            token_b_type,
            reserve_a,
            reserve_b,
            lp_supply,
            fee_bps,
            creator,
            timestamp,
        });
    }

    // ======== Swap Events ========

    /// Fired when someone swaps tokens
    ///
    /// Example: Bob swaps 100 USDC for SUI
    /// - He gives 100 USDC
    /// - Pool calculates he should get 49.5 SUI
    /// - 0.3 USDC taken as fee
    ///
    /// This event captures the entire swap for analytics and user history.
    public struct SwapExecuted has copy, drop {
        pool_id: ID,                    // Which pool was used
        trader: address,                // Who made the swap
        token_in: std::ascii::String,         // Token they gave
        token_out: std::ascii::String,        // Token they received
        amount_in: u64,                 // How much they gave (100 USDC)
        amount_out: u64,                // How much they got (49.5 SUI)
        fee_amount: u64,                // Fee charged (0.3 USDC)
        reserve_a_after: u64,           // Pool reserve A after swap
        reserve_b_after: u64,           // Pool reserve B after swap
        timestamp: u64,                 // When the swap happened
    }

    /// Emit swap event
    public fun emit_swap_executed(
        pool_id: ID,
        trader: address,
        token_in: std::ascii::String,
        token_out: std::ascii::String,
        amount_in: u64,
        amount_out: u64,
        fee_amount: u64,
        reserve_a_after: u64,
        reserve_b_after: u64,
        timestamp: u64,
    ) {
        event::emit(SwapExecuted {
            pool_id,
            trader,
            token_in,
            token_out,
            amount_in,
            amount_out,
            fee_amount,
            reserve_a_after,
            reserve_b_after,
            timestamp,
        });
    }

    // ======== Liquidity Events ========

    /// Fired when someone adds liquidity to a pool
    ///
    /// Example: Carol adds 500 USDC + 250 SUI to the pool
    /// - She maintains the 2:1 ratio
    /// - She receives an NFT representing her position
    /// - She gets ~353 LP tokens (sqrt(500*250))
    ///
    /// Frontend can show: "You're now providing liquidity! Track your earnings."
    public struct LiquidityAdded has copy, drop {
        pool_id: ID,                    // Which pool
        provider: address,              // Who added liquidity
        amount_a: u64,                  // Amount of token A added (500 USDC)
        amount_b: u64,                  // Amount of token B added (250 SUI)
        lp_tokens_minted: u64,          // LP tokens they received (353)
        position_nft_id: ID,            // Their NFT position ID
        reserve_a_after: u64,           // Pool reserve A after
        reserve_b_after: u64,           // Pool reserve B after
        total_lp_supply: u64,           // Total LP tokens now in existence
        timestamp: u64,
    }

    /// Emit liquidity added event
    public fun emit_liquidity_added(
        pool_id: ID,
        provider: address,
        amount_a: u64,
        amount_b: u64,
        lp_tokens_minted: u64,
        position_nft_id: ID,
        reserve_a_after: u64,
        reserve_b_after: u64,
        total_lp_supply: u64,
        timestamp: u64,
    ) {
        event::emit(LiquidityAdded {
            pool_id,
            provider,
            amount_a,
            amount_b,
            lp_tokens_minted,
            position_nft_id,
            reserve_a_after,
            reserve_b_after,
            total_lp_supply,
            timestamp,
        });
    }

    /// Fired when someone removes liquidity from a pool
    ///
    /// Example: Carol removes half her liquidity (176.5 LP tokens)
    /// - She burns 176.5 LP tokens
    /// - She gets back 250 USDC + 125 SUI
    /// - Her NFT is updated (or burned if she removed everything)
    ///
    /// Frontend shows: "Liquidity removed! Tokens returned to your wallet."
    public struct LiquidityRemoved has copy, drop {
        pool_id: ID,                    // Which pool
        provider: address,              // Who removed liquidity
        lp_tokens_burned: u64,          // LP tokens they gave up (176.5)
        amount_a_withdrawn: u64,        // Token A they got back (250 USDC)
        amount_b_withdrawn: u64,        // Token B they got back (125 SUI)
        position_nft_id: ID,            // Their NFT position ID
        position_fully_closed: bool,    // Did they remove everything?
        reserve_a_after: u64,           // Pool reserve A after
        reserve_b_after: u64,           // Pool reserve B after
        total_lp_supply: u64,           // Total LP tokens remaining
        timestamp: u64,
    }

    /// Emit liquidity removed event
    public fun emit_liquidity_removed(
        pool_id: ID,
        provider: address,
        lp_tokens_burned: u64,
        amount_a_withdrawn: u64,
        amount_b_withdrawn: u64,
        position_nft_id: ID,
        position_fully_closed: bool,
        reserve_a_after: u64,
        reserve_b_after: u64,
        total_lp_supply: u64,
        timestamp: u64,
    ) {
        event::emit(LiquidityRemoved {
            pool_id,
            provider,
            lp_tokens_burned,
            amount_a_withdrawn,
            amount_b_withdrawn,
            position_nft_id,
            position_fully_closed,
            reserve_a_after,
            reserve_b_after,
            total_lp_supply,
            timestamp,
        });
    }

    // ======== Fee Events ========

    /// Fired when a liquidity provider claims their accumulated fees
    ///
    /// Example: Alice has been providing liquidity for a week
    /// - The pool collected 50 USDC in fees from swaps
    /// - Alice owns 10% of the pool
    /// - She claims her share: 5 USDC
    ///
    /// Frontend shows: "🎉 You earned 5 USDC in fees!"
    public struct FeesClaimed has copy, drop {
        pool_id: ID,                    // Which pool
        position_nft_id: ID,            // Which LP position
        claimer: address,               // Who claimed
        fee_amount_a: u64,              // Fee in token A (2.5 USDC)
        fee_amount_b: u64,              // Fee in token B (1.25 SUI)
        timestamp: u64,
    }

    /// Emit fees claimed event
    public fun emit_fees_claimed(
        pool_id: ID,
        position_nft_id: ID,
        claimer: address,
        fee_amount_a: u64,
        fee_amount_b: u64,
        timestamp: u64,
    ) {
        event::emit(FeesClaimed {
            pool_id,
            position_nft_id,
            claimer,
            fee_amount_a,
            fee_amount_b,
            timestamp,
        });
    }

    /// Fired when fees are auto-compounded back into liquidity
    ///
    /// Instead of claiming fees to wallet, LP reinvests them automatically.
    /// This grows their position without manual intervention!
    ///
    /// Example: Alice auto-compounds her 5 USDC fees
    /// - Fees are added back to her LP position
    /// - She gets more LP tokens
    /// - Her share of the pool increases slightly
    public struct FeesCompounded has copy, drop {
        pool_id: ID,
        position_nft_id: ID,
        provider: address,
        fee_amount_a: u64,              // Fee in token A reinvested
        fee_amount_b: u64,              // Fee in token B reinvested
        additional_lp_tokens: u64,      // Extra LP tokens minted
        timestamp: u64,
    }

    /// Emit fees compounded event
    public fun emit_fees_compounded(
        pool_id: ID,
        position_nft_id: ID,
        provider: address,
        fee_amount_a: u64,
        fee_amount_b: u64,
        additional_lp_tokens: u64,
        timestamp: u64,
    ) {
        event::emit(FeesCompounded {
            pool_id,
            position_nft_id,
            provider,
            fee_amount_a,
            fee_amount_b,
            additional_lp_tokens,
            timestamp,
        });
    }

    // ======== Price Update Events ========

    /// Fired when pool price changes significantly (e.g., after a large swap)
    ///
    /// Useful for:
    /// - Triggering price alerts
    /// - Updating charts in real-time
    /// - Arbitrage bot notifications
    ///
    /// Example: Large swap moves USDC/SUI price from 2.0 to 2.1
    public struct PriceUpdate has copy, drop {
        pool_id: ID,
        price: u64,                     // New price (token_a per token_b)
        reserve_a: u64,                 // Current reserve A
        reserve_b: u64,                 // Current reserve B
        timestamp: u64,
    }

    /// Emit price update event
    public fun emit_price_update(
        pool_id: ID,
        price: u64,
        reserve_a: u64,
        reserve_b: u64,
        timestamp: u64,
    ) {
        event::emit(PriceUpdate {
            pool_id,
            price,
            reserve_a,
            reserve_b,
            timestamp,
        });
    }

    // ======== NFT Position Events ========

    /// Fired when an LP position NFT is transferred to a new owner
    ///
    /// LP positions are tradeable! Someone can buy your position on a marketplace.
    ///
    /// Example: Alice sells her LP NFT to Bob
    /// - Bob now owns the position
    /// - Bob can claim the accumulated fees
    /// - Bob can remove the liquidity
    public struct PositionTransferred has copy, drop {
        position_nft_id: ID,
        pool_id: ID,
        from: address,
        to: address,
        lp_tokens: u64,                 // How many LP tokens in this position
        timestamp: u64,
    }

    /// Emit position transferred event
    public fun emit_position_transferred(
        position_nft_id: ID,
        pool_id: ID,
        from: address,
        to: address,
        lp_tokens: u64,
        timestamp: u64,
    ) {
        event::emit(PositionTransferred {
            position_nft_id,
            pool_id,
            from,
            to,
            lp_tokens,
            timestamp,
        });
    }
}
