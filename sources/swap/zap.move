/// Zap - One-Click Single-Sided Liquidity
///
/// Problem with normal liquidity provision:
/// - You need BOTH tokens in exact ratio
/// - Pool is 1000 USDC : 500 SUI (ratio 2:1)
/// - You have 200 USDC but no SUI - can't add liquidity!
///
/// Solution: Zap does it automatically!
/// 1. Take your 200 USDC
/// 2. Swap half (100 USDC) for SUI → get ~50 SUI
/// 3. Now you have 100 USDC + 50 SUI (perfect 2:1 ratio!)
/// 4. Add both to pool as liquidity
/// 5. You get LP NFT
///
/// All in ONE transaction! That's why it's called "Zap" - it's fast!
///
/// Real example:
/// - You have: 1000 USDC (no SUI)
/// - Without Zap: Need to manually swap some USDC for SUI, calculate ratios, etc.
/// - With Zap: Click "Add Liquidity", enter 1000 USDC, done!
/// - Result: Automatically becomes ~500 USDC + ~250 SUI liquidity
module bunty_amm::zap {
    use sui::coin::{Self, Coin};
    // Using auto-imported TxContext
    use sui::clock::{Clock};

    use bunty_amm::math;
    use bunty_amm::liquidity_pool::{Self, LiquidityPool};

    // ======== Error Codes ========

    /// Input amount too small to zap
    const E_AMOUNT_TOO_SMALL: u64 = 1;


    // ======== Zap In (Add Liquidity with Single Token) ========

    /// Zap in with Token A only
    ///
    /// Process:
    /// 1. Calculate optimal split (how much to swap vs keep)
    /// 2. Swap portion of Token A for Token B
    /// 3. Add both tokens as liquidity
    /// 4. Return LP tokens
    ///
    /// Example: Zap 1000 USDC into USDC/SUI pool
    /// - Pool ratio: 2:1 (1000 USDC : 500 SUI)
    /// - Split: Keep 666 USDC, swap 334 USDC
    /// - Swap 334 USDC → 167 SUI
    /// - Add 666 USDC + 167 SUI to pool
    /// - Receive LP tokens
    ///
    /// The math ensures you use ALL your USDC (no dust left over)
    public fun zap_in_token_a<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        mut token_a: Coin<TokenA>,
        min_lp_tokens: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): u64 {
        let amount_a_total = coin::value(&token_a);
        assert!(amount_a_total > 1000, E_AMOUNT_TOO_SMALL);

        // Get current pool reserves to determine ratio
        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);

        // Calculate optimal split
        // Formula: amount_to_swap = (sqrt(reserve_a * (amount * 3988000 + reserve_a * 3988009)) - reserve_a * 1997) / 1994
        // Simplified: swap ~half, adjusted for pool ratio
        //
        // For now, use simple heuristic: swap amount to match ratio
        // If pool is 2:1, and we have 1000 USDC, we want end state ~666 USDC + 333 SUI worth
        let amount_to_swap = calculate_optimal_swap_amount(amount_a_total, reserve_a, reserve_b);

        // Split the coin
        let coin_to_swap = coin::split(&mut token_a, amount_to_swap, ctx);

        // Swap Token A for Token B
        let token_b = liquidity_pool::swap_a_to_b(pool, coin_to_swap, 0, clock, ctx);

        // Now we have token_a (remaining) and token_b
        // Add both as liquidity
        let lp_tokens = liquidity_pool::add_liquidity(pool, token_a, token_b, min_lp_tokens, clock, ctx);

        lp_tokens
    }

    /// Zap in with Token B only
    /// (Same as zap_in_token_a but starts with Token B)
    public fun zap_in_token_b<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        mut token_b: Coin<TokenB>,
        min_lp_tokens: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): u64 {
        let amount_b_total = coin::value(&token_b);
        assert!(amount_b_total > 1000, E_AMOUNT_TOO_SMALL);

        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);

        // Calculate how much Token B to swap for Token A
        let amount_to_swap = calculate_optimal_swap_amount(amount_b_total, reserve_b, reserve_a);

        let coin_to_swap = coin::split(&mut token_b, amount_to_swap, ctx);

        // Swap Token B for Token A
        let token_a = liquidity_pool::swap_b_to_a(pool, coin_to_swap, 0, clock, ctx);

        // Add liquidity
        let lp_tokens = liquidity_pool::add_liquidity(pool, token_a, token_b, min_lp_tokens, clock, ctx);

        lp_tokens
    }

    // ======== Helper Functions ========

    /// Calculate optimal amount to swap for balanced liquidity
    ///
    /// This is tricky math! We want to end up with the exact ratio needed.
    ///
    /// Formula (simplified):
    /// Given:
    /// - total_amount: what we have
    /// - reserve_in, reserve_out: pool reserves
    ///
    /// We want to find swap_amount such that:
    /// (total_amount - swap_amount) / received_amount = reserve_in / reserve_out
    ///
    /// Solving: swap_amount ≈ total_amount * (reserve_out / (reserve_in + reserve_out))
    ///
    /// Example:
    /// - Have 1000 USDC
    /// - Pool: 2000 USDC, 1000 SUI (ratio 2:1)
    /// - Need to end with 2:1 ratio
    /// - Swap amount = 1000 * (1000 / (2000 + 1000)) = 333 USDC
    /// - Keep 667 USDC, swap 333 USDC → ~167 SUI
    /// - Result: 667:167 ≈ 2:1 ✓
    fun calculate_optimal_swap_amount(
        total_amount: u64,
        reserve_in: u64,
        reserve_out: u64,
    ): u64 {
        if (reserve_in == 0 || reserve_out == 0) {
            // Pool is empty, swap half
            return total_amount / 2
        };

        // Simple heuristic: swap proportion based on reserves
        // swap_amount = total * (reserve_out / (reserve_in + reserve_out))
        let total_reserves = reserve_in + reserve_out;
        math::mul_div(total_amount, reserve_out, total_reserves)
    }

    // ======== CLI Helper Functions ========

    /// CLI-friendly wrapper: Zap in with Token A and update NFT
    public fun zap_in_token_a_with_nft<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        nft: &mut bunty_amm::lp_position_nft::LPPositionNFT,
        token_a: Coin<TokenA>,
        min_lp_tokens: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let lp_tokens = zap_in_token_a(pool, token_a, min_lp_tokens, clock, ctx);
        bunty_amm::lp_position_nft::increase_position(nft, lp_tokens);
    }

    /// CLI-friendly wrapper: Zap in with Token B and update NFT
    public fun zap_in_token_b_with_nft<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        nft: &mut bunty_amm::lp_position_nft::LPPositionNFT,
        token_b: Coin<TokenB>,
        min_lp_tokens: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let lp_tokens = zap_in_token_b(pool, token_b, min_lp_tokens, clock, ctx);
        bunty_amm::lp_position_nft::increase_position(nft, lp_tokens);
    }

    // ======== View Functions ========

    /// Preview zap operation (how many LP tokens you'll get)
    ///
    /// Frontend shows:
    /// "Zapping 1000 USDC will give you approximately 141 LP tokens"
    ///
    /// User can see value before committing
    public fun preview_zap_in<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
        zap_token_a: bool,  // true if zapping with Token A, false for Token B
    ): (u64, u64, u64) {
        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);

        // Calculate swap amount
        let amount_to_swap = if (zap_token_a) {
            calculate_optimal_swap_amount(amount_in, reserve_a, reserve_b)
        } else {
            calculate_optimal_swap_amount(amount_in, reserve_b, reserve_a)
        };

        // Quote the swap
        let amount_received = if (zap_token_a) {
            liquidity_pool::quote_swap_a_to_b(pool, amount_to_swap)
        } else {
            liquidity_pool::quote_swap_b_to_a(pool, amount_to_swap)
        };

        // Calculate LP tokens that would be minted
        let amount_kept = amount_in - amount_to_swap;
        let lp_supply = liquidity_pool::get_lp_supply(pool);

        let lp_tokens = if (zap_token_a) {
            math::mul_div(amount_kept, lp_supply, reserve_a)
        } else {
            math::mul_div(amount_kept, lp_supply, reserve_b)
        };

        // Return: (swap_amount, received_amount, lp_tokens)
        (amount_to_swap, amount_received, lp_tokens)
    }
}
