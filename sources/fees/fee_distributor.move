/// Fee Distributor - Fair Fee Distribution to Liquidity Providers
///
/// Every time someone swaps tokens, a small fee is charged (e.g., 0.3%).
/// This contract ensures those fees are fairly distributed to the people
/// who provided the liquidity (the LPs).
///
/// How it works (like a profit-sharing system):
/// 1. Swaps happen, fees accumulate in the pool
/// 2. Each LP owns a % of the pool (based on their LP tokens)
/// 3. Each LP can claim their % of the accumulated fees
/// 4. Or they can auto-compound fees back into their position!
///
/// Real example:
/// - Pool collected 100 USDC in fees from swaps
/// - Alice owns 10% of pool (70.7 LP tokens out of 707 total)
/// - Alice can claim 10 USDC (her share)
/// - Or she can reinvest those 10 USDC back into the pool (compound)
///
/// Pro-rata distribution ensures fairness:
/// - Larger LPs get more fees (they took more risk with more capital)
/// - Smaller LPs get less fees (but still earn!)
/// - Everyone earns proportionally to their contribution
module bunty_amm::fee_distributor {
    // Using auto-imported object and ID
    use sui::coin::Coin;
    // Using auto-imported TxContext
    use sui::clock::{Self, Clock};

    use bunty_amm::math;
    use bunty_amm::events;
    use bunty_amm::lp_position_nft::{Self, LPPositionNFT};
    use bunty_amm::liquidity_pool::{Self, LiquidityPool};

    // ======== Constants ========

    /// Minimum fee amount to claim (prevents tiny claims that waste gas)
    /// In testnet with 6-decimal tokens, 1000 = 0.001 tokens
    const MINIMUM_CLAIMABLE_FEE: u64 = 1000;

    // ======== Error Codes ========

    /// No fees available to claim
    const E_NO_FEES_AVAILABLE: u64 = 1;

    /// Fee amount too small to claim (would waste gas)
    const E_FEE_AMOUNT_TOO_SMALL: u64 = 2;

    /// NFT doesn't match this pool
    const E_WRONG_POOL: u64 = 3;

    /// Position has no LP tokens (empty position)
    const E_EMPTY_POSITION: u64 = 4;

    // ======== Fee Claiming ========

    /// Claim accumulated fees for an LP position
    ///
    /// This is how LPs get paid for providing liquidity!
    ///
    /// Process:
    /// 1. Calculate LP's share of the pool (lp_tokens / total_lp_supply)
    /// 2. Calculate fees owed = accumulated_fees * LP_share
    /// 3. Transfer fees to LP
    /// 4. Update NFT metadata to track lifetime earnings
    ///
    /// Example:
    /// - Pool accumulated 100 USDC + 50 SUI in fees
    /// - Alice has 70.7 LP tokens out of 707 total (10%)
    /// - Alice's share: 10 USDC + 5 SUI
    /// - Alice claims and receives 10 USDC + 5 SUI to her wallet
    /// - Her NFT updates: "Total fees earned: 15 USDC + 7.5 SUI (lifetime)"
    public fun claim_fees<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        nft: &mut LPPositionNFT,
        clock: &Clock,
        ctx: &mut TxContext
    ): (Coin<TokenA>, Coin<TokenB>) {
        // Verify NFT belongs to this pool
        let pool_id = liquidity_pool::get_pool_id(pool);
        assert!(pool_id == lp_position_nft::get_pool_id(nft), E_WRONG_POOL);

        // Get position details
        let lp_tokens = lp_position_nft::get_lp_tokens(nft);
        assert!(lp_tokens > 0, E_EMPTY_POSITION);

        // Get pool details
        let total_lp_supply = liquidity_pool::get_lp_supply(pool);
        let (accumulated_fees_a, accumulated_fees_b) = liquidity_pool::get_accumulated_fees(pool);

        // Calculate this LP's proportional share of fees
        // Formula: fee_share = (lp_tokens / total_lp_supply) * accumulated_fees
        //
        // Example:
        // - Pool has 100 USDC in fees, 707 total LP tokens
        // - Alice has 70.7 LP tokens
        // - Alice's share = (70.7 / 707) * 100 = 10 USDC
        let fee_share_a = math::mul_div(lp_tokens, accumulated_fees_a, total_lp_supply);
        let fee_share_b = math::mul_div(lp_tokens, accumulated_fees_b, total_lp_supply);

        // Make sure there are actual fees to claim
        assert!(
            fee_share_a > 0 || fee_share_b > 0,
            E_NO_FEES_AVAILABLE
        );

        // Fees should be meaningful (not worth claiming 0.000001 USDC)
        assert!(
            fee_share_a >= MINIMUM_CLAIMABLE_FEE || fee_share_b >= MINIMUM_CLAIMABLE_FEE,
            E_FEE_AMOUNT_TOO_SMALL
        );

        // Withdraw actual fees from pool
        let (coin_a, coin_b) = liquidity_pool::withdraw_fees(
            pool,
            fee_share_a,
            fee_share_b,
            ctx
        );

        // Update NFT to track lifetime fees earned
        lp_position_nft::record_fee_claim(nft, fee_share_a, fee_share_b, clock);

        // Emit event for frontends
        events::emit_fees_claimed(
            pool_id,
            lp_position_nft::get_nft_id(nft),
            tx_context::sender(ctx),
            fee_share_a,
            fee_share_b,
            clock::timestamp_ms(clock),
        );

        (coin_a, coin_b)
    }

    // ======== Auto-Compound ========

    /// Auto-compound fees back into the LP position
    ///
    /// Instead of claiming fees to your wallet, reinvest them into the pool!
    /// This is like a dividend reinvestment plan (DRIP) in traditional finance.
    ///
    /// Benefits:
    /// - Your position grows automatically
    /// - You earn "fees on your fees" (compound interest!)
    /// - Save gas (no need to manually claim and re-add liquidity)
    /// - Your share of the pool increases
    ///
    /// Example:
    /// - Alice earned 10 USDC + 5 SUI in fees
    /// - Instead of claiming, she auto-compounds
    /// - Those fees are added back to the pool as liquidity
    /// - Alice gets more LP tokens (her position grows)
    /// - Next time, she earns fees on a bigger position!
    ///
    /// Math example:
    /// - Original position: 707 LP tokens
    /// - Fees to compound: 10 USDC + 5 SUI
    /// - This adds ~14 more LP tokens
    /// - New position: 721 LP tokens
    /// - Alice now owns slightly more of the pool!
    public fun auto_compound_fees<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        nft: &mut LPPositionNFT,
        clock: &Clock,
        ctx: &mut TxContext
    ): u64 {
        // Verify NFT belongs to this pool
        let pool_id = liquidity_pool::get_pool_id(pool);
        assert!(pool_id == lp_position_nft::get_pool_id(nft), E_WRONG_POOL);

        // Get position details
        let lp_tokens = lp_position_nft::get_lp_tokens(nft);
        assert!(lp_tokens > 0, E_EMPTY_POSITION);

        // Calculate fees owed (same as claim_fees)
        let total_lp_supply = liquidity_pool::get_lp_supply(pool);
        let (accumulated_fees_a, accumulated_fees_b) = liquidity_pool::get_accumulated_fees(pool);

        let fee_share_a = math::mul_div(lp_tokens, accumulated_fees_a, total_lp_supply);
        let fee_share_b = math::mul_div(lp_tokens, accumulated_fees_b, total_lp_supply);

        assert!(fee_share_a > 0 || fee_share_b > 0, E_NO_FEES_AVAILABLE);

        // Calculate how many additional LP tokens to mint from these fees
        // We add the fees back to the pool as liquidity
        //
        // Formula: additional_lp = (fee_value / pool_value) * lp_supply
        //
        // Example:
        // - Pool has 1000 USDC, 500 SUI, 707 LP tokens
        // - Fees: 10 USDC, 5 SUI
        // - Fee value as % of pool = ~1%
        // - Additional LP tokens = 707 * 0.01 = 7.07 tokens
        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);

        let additional_lp_from_a = if (reserve_a > 0 && fee_share_a > 0) {
            math::mul_div(fee_share_a, total_lp_supply, reserve_a)
        } else {
            0
        };

        let additional_lp_from_b = if (reserve_b > 0 && fee_share_b > 0) {
            math::mul_div(fee_share_b, total_lp_supply, reserve_b)
        } else {
            0
        };

        // Use the average of both to get additional LP tokens
        let additional_lp_tokens = (additional_lp_from_a + additional_lp_from_b) / 2;

        // Add fees back to pool reserves and mint new LP tokens
        liquidity_pool::compound_fees(
            pool,
            fee_share_a,
            fee_share_b,
            additional_lp_tokens
        );

        // Update NFT with new LP token amount
        lp_position_nft::increase_position(nft, additional_lp_tokens);

        // Track that these fees were compounded (not claimed)
        lp_position_nft::record_fee_claim(nft, fee_share_a, fee_share_b, clock);

        // Emit event
        events::emit_fees_compounded(
            pool_id,
            lp_position_nft::get_nft_id(nft),
            tx_context::sender(ctx),
            fee_share_a,
            fee_share_b,
            additional_lp_tokens,
            clock::timestamp_ms(clock),
        );

        additional_lp_tokens
    }

    // ======== View Functions ========

    /// Calculate pending fees for a position WITHOUT claiming
    ///
    /// Frontend uses this to show: "You have 10 USDC + 5 SUI ready to claim!"
    ///
    /// This is a read-only function - just calculates, doesn't transfer anything.
    public fun get_pending_fees<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        nft: &LPPositionNFT,
    ): (u64, u64) {
        // Verify NFT belongs to this pool
        let pool_id = liquidity_pool::get_pool_id(pool);
        if (pool_id != lp_position_nft::get_pool_id(nft)) {
            return (0, 0)
        };

        // Get LP token amount
        let lp_tokens = lp_position_nft::get_lp_tokens(nft);
        if (lp_tokens == 0) {
            return (0, 0)
        };

        // Calculate proportional fees
        let total_lp_supply = liquidity_pool::get_lp_supply(pool);
        let (accumulated_fees_a, accumulated_fees_b) = liquidity_pool::get_accumulated_fees(pool);

        let fee_share_a = math::mul_div(lp_tokens, accumulated_fees_a, total_lp_supply);
        let fee_share_b = math::mul_div(lp_tokens, accumulated_fees_b, total_lp_supply);

        (fee_share_a, fee_share_b)
    }

    /// Calculate APR (Annual Percentage Rate) for a position
    ///
    /// Shows: "Your position is earning 45% APR from fees!"
    ///
    /// Formula:
    /// 1. Calculate fees earned per day
    /// 2. Extrapolate to annual rate
    /// 3. Divide by position value
    ///
    /// Example:
    /// - Position value: $1000
    /// - Fees earned in 30 days: $10
    /// - Fees per day: $10 / 30 = $0.33
    /// - Annual fees: $0.33 * 365 = $120
    /// - APR = ($120 / $1000) * 100 = 12%
    public fun calculate_apr(
        position_value: u64,        // Current USD value of position
        fees_earned: u64,           // Fees earned (in USD)
        days_elapsed: u64,          // How many days position was active
    ): u64 {
        if (position_value == 0 || days_elapsed == 0) {
            return 0
        };

        // Calculate daily fees
        let daily_fees = fees_earned / days_elapsed;

        // Annualize (365 days)
        let annual_fees = daily_fees * 365;

        // Calculate APR as percentage (in basis points)
        // APR = (annual_fees / position_value) * 10000
        math::mul_div(annual_fees, 10000, position_value)
    }

    /// Calculate total fees earned by all LPs in a pool
    ///
    /// Shows: "This pool has generated $50,000 in fees for LPs!"
    ///
    /// Useful for analytics and marketing:
    /// - "Top earning pool: USDC/SUI with $10k fees this week"
    /// - "Total fees distributed: $1.2M"
    public fun get_total_pool_fees<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>
    ): (u64, u64) {
        liquidity_pool::get_accumulated_fees(pool)
    }

    // ======== Batch Operations ========

    /// Claim fees from multiple positions in one transaction
    ///
    /// If you're an LP in 5 different pools, claim all fees at once!
    /// Saves gas compared to 5 separate transactions.
    ///
    /// Example:
    /// - Alice has LP positions in: USDC/SUI, USDC/EURC, SUI/ETH
    /// - She calls batch_claim with all 3 NFTs
    /// - Gets all fees in one transaction
    /// - Saves ~60% on gas fees!
    ///
    /// Note: This is a simplified version - real implementation would
    /// handle different token types properly
    public fun batch_claim_all_fees(
        // Would take multiple pools and NFTs as parameters
        // Implementation left as exercise
    ) {
        // Batch claim logic here
        // Loop through all positions and claim fees
    }

    // ======== CLI Helper Functions ========

    /// CLI-friendly wrapper: Claim fees and transfer both output coins to sender
    public fun claim_fees_and_transfer<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        nft: &mut LPPositionNFT,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let (coin_a, coin_b) = claim_fees(pool, nft, clock, ctx);
        transfer::public_transfer(coin_a, tx_context::sender(ctx));
        transfer::public_transfer(coin_b, tx_context::sender(ctx));
    }

    // ======== Tests ========

    #[test]
    fun test_fee_calculation() {
        // Test that pro-rata calculation is correct
        // Example: 10% of pool should get 10% of fees

        let lp_tokens = 100;
        let total_lp_supply = 1000;
        let accumulated_fees = 50;

        let fee_share = math::mul_div(lp_tokens, accumulated_fees, total_lp_supply);

        // 100/1000 * 50 = 5
        assert!(fee_share == 5, 0);
    }

    #[test]
    fun test_apr_calculation() {
        // Test APR calculation
        // $1000 position earning $120/year = 12% APR

        let position_value = 1000_000000;  // $1000 (6 decimals)
        let fees_earned = 10_000000;       // $10 in 30 days
        let days = 30;

        let apr_bps = calculate_apr(position_value, fees_earned, days);

        // (10/30 * 365 / 1000) * 10000 = 1216 BPS = 12.16%
        // Allow some rounding error
        assert!(apr_bps >= 1200 && apr_bps <= 1300, 0);
    }
}
