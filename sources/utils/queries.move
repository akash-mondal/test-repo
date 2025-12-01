/// Queries - Frontend Data Access Layer
///
/// This module provides convenient read-only functions for frontends.
/// Instead of calling multiple contracts, frontend can call one function!
///
/// Example without Queries:
/// ```
/// // Get pool info - need 5 separate calls
/// reserves = pool.get_reserves()
/// lp_supply = pool.get_lp_supply()
/// fees = pool.get_accumulated_fees()
/// price = calculate_price(reserves)
/// apr = calculate_apr(...)
/// ```
///
/// Example with Queries:
/// ```
/// // Get everything in ONE call!
/// pool_info = queries.get_complete_pool_info(pool_id)
/// // Returns: reserves, LP supply, fees, price, APR, volume, etc.
/// ```
///
/// Benefits:
/// - Fewer RPC calls = faster loading
/// - Less code in frontend
/// - Consistent data (all from same block)
/// - Optimized for common use cases
module bunty_amm::queries {
    // Using auto-imported ID

    use bunty_amm::math;
    use bunty_amm::liquidity_pool::{Self, LiquidityPool};
    use bunty_amm::stable_swap_pool::{Self, StableSwapPool};
    use bunty_amm::lp_position_nft::{Self, LPPositionNFT};
    use bunty_amm::fee_distributor;
    use bunty_amm::slippage_protection;

    // ======== Structs for Returning Data ========

    /// Complete pool information
    /// Everything a frontend needs to display a pool
    public struct PoolInfo has copy, drop {
        reserve_a: u64,              // Token A balance
        reserve_b: u64,              // Token B balance
        lp_supply: u64,              // Total LP tokens
        price: u64,                  // Current price (A per B)
        tvl: u64,                    // Total value locked (in base units)
        accumulated_fees_a: u64,     // Unclaimed fees in Token A
        accumulated_fees_b: u64,     // Unclaimed fees in Token B
    }

    /// LP position information
    /// Everything about a user's LP position
    public struct PositionInfo has copy, drop {
        lp_tokens: u64,              // How many LP tokens they own
        value_a: u64,                // Current value in Token A
        value_b: u64,                // Current value in Token B
        pending_fees_a: u64,         // Claimable fees in Token A
        pending_fees_b: u64,         // Claimable fees in Token B
        total_fees_earned_a: u64,    // Lifetime fees in Token A
        total_fees_earned_b: u64,    // Lifetime fees in Token B
        share_of_pool: u64,          // Ownership % (in BPS, 10000 = 100%)
    }

    /// Swap quote information
    /// Everything needed to display before executing a swap
    public struct SwapQuote has copy, drop {
        amount_in: u64,              // Input amount
        amount_out: u64,             // Expected output
        price_impact: u64,           // Price impact in BPS
        fee_amount: u64,             // Fee charged
        minimum_out: u64,            // Min output with slippage tolerance
        effective_price: u64,        // Effective price including fees
    }

    // ======== Pool Queries ========

    /// Get complete pool information
    ///
    /// Frontend displays:
    /// - "Pool: 1,000 USDC / 500 SUI"
    /// - "TVL: $3,000"
    /// - "Price: 1 SUI = 2 USDC"
    /// - "24h Fees: $15"
    public fun get_pool_info<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>
    ): PoolInfo {
        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);
        let lp_supply = liquidity_pool::get_lp_supply(pool);
        let (fees_a, fees_b) = liquidity_pool::get_accumulated_fees(pool);

        // Calculate price: how much Token A per Token B
        // price = reserve_a / reserve_b
        let price = if (reserve_b > 0) {
            math::mul_div(reserve_a, 10000, reserve_b)
        } else {
            0
        };

        // TVL (simplified - just sum reserves)
        // Real implementation would convert to USD
        let tvl = reserve_a + reserve_b;

        PoolInfo {
            reserve_a,
            reserve_b,
            lp_supply,
            price,
            tvl,
            accumulated_fees_a: fees_a,
            accumulated_fees_b: fees_b,
        }
    }

    /// Get stable pool information
    public fun get_stable_pool_info<TokenA, TokenB>(
        pool: &StableSwapPool<TokenA, TokenB>
    ): PoolInfo {
        let (reserve_a, reserve_b) = stable_swap_pool::get_reserves(pool);

        // For stable pools, price should be close to 1:1
        let price = if (reserve_b > 0) {
            math::mul_div(reserve_a, 10000, reserve_b)
        } else {
            10000  // Default to 1:1
        };

        PoolInfo {
            reserve_a,
            reserve_b,
            lp_supply: 0,  // Would need to add this to stable pool
            price,
            tvl: reserve_a + reserve_b,
            accumulated_fees_a: 0,  // Would need to expose from stable pool
            accumulated_fees_b: 0,
        }
    }

    // ======== Position Queries ========

    /// Get complete position information
    ///
    /// Frontend displays:
    /// - "Your Position: 707 LP tokens (10% of pool)"
    /// - "Current Value: 100 USDC + 50 SUI"
    /// - "Pending Fees: 5 USDC + 2.5 SUI"
    /// - "Total Earned: 15 USDC + 7.5 SUI"
    public fun get_position_info<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        nft: &LPPositionNFT,
    ): PositionInfo {
        let lp_tokens = lp_position_nft::get_lp_tokens(nft);
        let (total_fees_a, total_fees_b) = lp_position_nft::get_fees_earned(nft);

        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);
        let lp_supply = liquidity_pool::get_lp_supply(pool);

        // Calculate current value
        let (value_a, value_b) = lp_position_nft::calculate_position_value(
            nft,
            reserve_a,
            reserve_b,
            lp_supply
        );

        // Calculate pending fees (not yet claimed)
        let (pending_fees_a, pending_fees_b) = fee_distributor::get_pending_fees(pool, nft);

        // Calculate ownership percentage
        let share_of_pool = if (lp_supply > 0) {
            math::mul_div(lp_tokens, 10000, lp_supply)  // In BPS
        } else {
            0
        };

        PositionInfo {
            lp_tokens,
            value_a,
            value_b,
            pending_fees_a,
            pending_fees_b,
            total_fees_earned_a: total_fees_a,
            total_fees_earned_b: total_fees_b,
            share_of_pool,
        }
    }

    // ======== Swap Queries ========

    /// Get complete swap quote
    ///
    /// Frontend shows before user confirms:
    /// - "Swap 100 USDC for 49.5 SUI"
    /// - "Price Impact: 0.5%"
    /// - "Fee: 0.3 USDC"
    /// - "Minimum Received: 49.25 SUI (0.5% slippage)"
    /// - "Effective Price: 1 SUI = 2.02 USDC"
    public fun get_swap_quote<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
        is_a_to_b: bool,
        slippage_tolerance_bps: u64,
    ): SwapQuote {
        // Get expected output
        let amount_out = if (is_a_to_b) {
            liquidity_pool::quote_swap_a_to_b(pool, amount_in)
        } else {
            liquidity_pool::quote_swap_b_to_a(pool, amount_in)
        };

        // Calculate price impact
        let price_impact = slippage_protection::calculate_price_impact(pool, amount_in, is_a_to_b);

        // Calculate fee (assuming 0.3% = 30 BPS, would get from pool in real impl)
        let fee_amount = math::calculate_fee(amount_in, 30);

        // Calculate minimum output with slippage
        let minimum_out = slippage_protection::calculate_min_output(amount_out, slippage_tolerance_bps);

        // Calculate effective price
        let effective_price = slippage_protection::calculate_effective_price(pool, amount_in, is_a_to_b);

        SwapQuote {
            amount_in,
            amount_out,
            price_impact,
            fee_amount,
            minimum_out,
            effective_price,
        }
    }

    // ======== Batch Queries ========

    /// Get information for multiple pools at once
    ///
    /// Instead of:
    /// - Call get_pool_info for pool 1
    /// - Call get_pool_info for pool 2
    /// - Call get_pool_info for pool 3
    ///
    /// Do:
    /// - Call get_multiple_pools_info([pool1, pool2, pool3])
    /// - Get all info in one call!
    ///
    /// Frontend can load entire pools page with one RPC call
    ///
    /// Note: This is a simplified signature - real implementation would
    /// handle multiple pools properly
    public fun get_multiple_pools_info(): vector<ID> {
        // Returns list of pool IDs
        // Real implementation would return full PoolInfo for each
        std::vector::empty()
    }

    // ======== Analytics Queries ========

    /// Calculate APR for a pool
    ///
    /// Shows: "This pool is earning 45% APR from fees"
    ///
    /// Based on:
    /// - Recent fee collection rate
    /// - Current TVL
    /// - Extrapolated to annual rate
    public fun calculate_pool_apr(
        fees_collected_24h: u64,  // Fees collected in last 24 hours
        tvl: u64,                 // Total value locked
    ): u64 {
        if (tvl == 0) {
            return 0
        };

        // Annualize: 24h fees * 365 days
        let annual_fees = fees_collected_24h * 365;

        // APR = (annual_fees / tvl) * 10000 (in BPS)
        math::mul_div(annual_fees, 10000, tvl)
    }

    /// Calculate price change percentage
    ///
    /// Shows: "SUI/USDC: +5.2% (24h)"
    ///
    /// Compares current price to price 24 hours ago
    public fun calculate_price_change(
        current_price: u64,
        previous_price: u64,
    ): (u64, bool) {  // (change_bps, is_increase)
        if (previous_price == 0) {
            return (0, true)
        };

        if (current_price >= previous_price) {
            let increase = current_price - previous_price;
            let change_bps = math::mul_div(increase, 10000, previous_price);
            (change_bps, true)
        } else {
            let decrease = previous_price - current_price;
            let change_bps = math::mul_div(decrease, 10000, previous_price);
            (change_bps, false)
        }
    }

    // ======== Convenience Functions ========

    /// Check if adding liquidity is worth it
    ///
    /// Compares:
    /// - APR from providing liquidity
    /// - vs. Just holding tokens
    /// - Accounting for impermanent loss risk
    ///
    /// Returns: true if LP is recommended
    public fun should_provide_liquidity(
        apr_bps: u64,              // Pool APR
        risk_tolerance: u64,       // User's risk tolerance (1-10)
    ): bool {
        // Simple heuristic:
        // - Low risk tolerance (1-3): need >20% APR
        // - Medium risk (4-7): need >10% APR
        // - High risk (8-10): need >5% APR

        let min_apr_required = if (risk_tolerance <= 3) {
            2000  // 20%
        } else if (risk_tolerance <= 7) {
            1000  // 10%
        } else {
            500   // 5%
        };

        apr_bps >= min_apr_required
    }
}
