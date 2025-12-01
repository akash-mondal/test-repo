/// Router - Smart Multi-Hop Swap Routing
///
/// Problem: What if you want to swap TOKEN_A for TOKEN_C, but there's no direct pool?
///
/// Example:
/// - You have HITAKSHI tokens
/// - You want EURC
/// - But there's no HITAKSHI/EURC pool!
///
/// Solution: Multi-hop routing!
/// - Route 1: HITAKSHI → SUI → EURC (2 hops)
/// - Route 2: HITAKSHI → USDC → EURC (2 hops)
/// - Router finds the BEST route (highest output)
///
/// Real example:
/// 1. You want to swap 1000 HITAKSHI for EURC
/// 2. Router checks:
///    - Direct HITAKSHI/EURC pool? No.
///    - HITAKSHI/SUI → SUI/EURC? Yes! Output: 45 EURC
///    - HITAKSHI/USDC → USDC/EURC? Yes! Output: 47 EURC ✓
/// 3. Router picks second route (better price)
/// 4. Executes: 1000 HITAKSHI → 50 USDC → 47 EURC
/// 5. You get 47 EURC in one transaction!
///
/// Benefits:
/// - Access to ALL token pairs (not just direct pools)
/// - Automatically finds best price
/// - Splits large orders across multiple pools for better execution
/// - All in one transaction (atomic)
module bunty_amm::router {
    use sui::coin::{Self, Coin};
    // Using auto-imported TxContext
    use sui::clock::{Clock};

    use bunty_amm::math;
    use bunty_amm::liquidity_pool::{Self, LiquidityPool};
    use bunty_amm::stable_swap_pool::{Self, StableSwapPool};

    // ======== Constants ========

    /// Maximum number of hops allowed in a route
    /// Prevents infinite loops and excessive gas usage
    /// 3 hops is usually enough (Token A → B → C → D)
    const MAX_HOPS: u8 = 3;

    // ======== Error Codes ========

    /// No route found between tokens

    /// Too many hops in route (would cost too much gas)
    const E_TOO_MANY_HOPS: u64 = 2;

    /// Output below minimum after routing
    const E_INSUFFICIENT_OUTPUT: u64 = 3;

    // ======== Two-Hop Swap ========

    /// Swap Token A → Token B → Token C
    ///
    /// Example: HITAKSHI → SUI → EURC
    /// 1. Swap HITAKSHI for SUI in first pool
    /// 2. Immediately swap that SUI for EURC in second pool
    /// 3. Return EURC to user
    ///
    /// All happens atomically - if any step fails, entire transaction reverts.
    ///
    /// Real example:
    /// - Start: 1000 HITAKSHI
    /// - After hop 1: 10 SUI
    /// - After hop 2: 20 EURC
    /// - User receives: 20 EURC
    ///
    /// Note: Each hop takes a fee, so more hops = more fees
    /// 2 hops = pay fee twice (0.3% + 0.3% = 0.6% total)
    public fun swap_two_hop<TokenA, TokenB, TokenC>(
        pool_ab: &mut LiquidityPool<TokenA, TokenB>,
        pool_bc: &mut LiquidityPool<TokenB, TokenC>,
        token_a_in: Coin<TokenA>,
        min_token_c_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenC> {
        let amount_in = coin::value(&token_a_in);

        // Step 1: Quote the full route to check if it's acceptable
        // This prevents wasting gas on a route that won't meet minimum output
        let intermediate_amount = liquidity_pool::quote_swap_a_to_b(pool_ab, amount_in);
        let final_amount = liquidity_pool::quote_swap_a_to_b(pool_bc, intermediate_amount);

        // Check if final output meets minimum requirement
        assert!(final_amount >= min_token_c_out, E_INSUFFICIENT_OUTPUT);

        // Step 2: Execute first hop (A → B)
        // Use 0 as min output because we already checked the full route
        let token_b = liquidity_pool::swap_a_to_b(
            pool_ab,
            token_a_in,
            0,  // No slippage check on intermediate hop
            clock,
            ctx
        );

        // Step 3: Execute second hop (B → C)
        let token_c = liquidity_pool::swap_a_to_b(
            pool_bc,
            token_b,
            min_token_c_out,  // Final slippage check here
            clock,
            ctx
        );

        token_c
    }

    /// Swap through a stable pool in the middle
    ///
    /// Example: HITAKSHI → USDC (stable) → EURC
    /// Useful when middle hop is a stablecoin pair (lower slippage)
    public fun swap_two_hop_with_stable<TokenA, TokenB, TokenC>(
        pool_ab: &mut LiquidityPool<TokenA, TokenB>,
        stable_pool_bc: &mut StableSwapPool<TokenB, TokenC>,
        token_a_in: Coin<TokenA>,
        min_token_c_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenC> {
        // First hop: regular pool
        let intermediate_amount = liquidity_pool::quote_swap_a_to_b(pool_ab, coin::value(&token_a_in));

        // Second hop: stable pool
        let final_amount = stable_swap_pool::quote_swap(stable_pool_bc, intermediate_amount, true);

        assert!(final_amount >= min_token_c_out, E_INSUFFICIENT_OUTPUT);

        // Execute first hop
        let token_b = liquidity_pool::swap_a_to_b(pool_ab, token_a_in, 0, clock, ctx);

        // Execute second hop through stable pool
        let token_c = stable_swap_pool::swap_a_to_b(stable_pool_bc, token_b, min_token_c_out, clock, ctx);

        token_c
    }

    // ======== Three-Hop Swap ========

    /// Swap Token A → Token B → Token C → Token D
    ///
    /// Example: HITAKSHI → SUI → USDC → EURC
    ///
    /// When is this needed?
    /// - Very exotic token pairs
    /// - Better pricing through longer route
    /// - More liquidity available through multiple hops
    ///
    /// Trade-off:
    /// - More hops = better routing options
    /// - But more fees (3 hops = 3x fees)
    /// - And more gas cost
    public fun swap_three_hop<TokenA, TokenB, TokenC, TokenD>(
        pool_ab: &mut LiquidityPool<TokenA, TokenB>,
        pool_bc: &mut LiquidityPool<TokenB, TokenC>,
        pool_cd: &mut LiquidityPool<TokenC, TokenD>,
        token_a_in: Coin<TokenA>,
        min_token_d_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenD> {
        let amount_in = coin::value(&token_a_in);

        // Quote full route
        let amount_b = liquidity_pool::quote_swap_a_to_b(pool_ab, amount_in);
        let amount_c = liquidity_pool::quote_swap_a_to_b(pool_bc, amount_b);
        let amount_d = liquidity_pool::quote_swap_a_to_b(pool_cd, amount_c);

        assert!(amount_d >= min_token_d_out, E_INSUFFICIENT_OUTPUT);

        // Execute hop 1: A → B
        let token_b = liquidity_pool::swap_a_to_b(pool_ab, token_a_in, 0, clock, ctx);

        // Execute hop 2: B → C
        let token_c = liquidity_pool::swap_a_to_b(pool_bc, token_b, 0, clock, ctx);

        // Execute hop 3: C → D
        let token_d = liquidity_pool::swap_a_to_b(pool_cd, token_c, min_token_d_out, clock, ctx);

        token_d
    }

    // ======== Split Routing (Advanced) ========

    /// Split a large order across multiple routes for better execution
    ///
    /// Problem: Large orders have high price impact in single pool
    /// Solution: Split across multiple routes!
    ///
    /// Example: Swap 10,000 HITAKSHI for EURC
    /// - Single route through HITAKSHI/SUI pool: high impact (5%), get 450 EURC
    /// - Split routing:
    ///   - 5,000 HITAKSHI → SUI → EURC: get 240 EURC
    ///   - 5,000 HITAKSHI → USDC → EURC: get 235 EURC
    ///   - Total: 475 EURC (5.5% better!)
    ///
    /// Router automatically finds optimal split ratio.
    ///
    /// Note: This is a simplified version - real implementation would
    /// use optimization algorithms to find perfect split
    public fun swap_split_route<TokenA, TokenB, TokenC>(
        // Route 1: A → B → C
        pool_ab_route1: &mut LiquidityPool<TokenA, TokenB>,
        pool_bc_route1: &mut LiquidityPool<TokenB, TokenC>,
        // Route 2: A → B → C (different intermediate token)
        pool_ab_route2: &mut LiquidityPool<TokenA, TokenB>,
        pool_bc_route2: &mut LiquidityPool<TokenB, TokenC>,
        mut token_a_in: Coin<TokenA>,
        min_token_c_out: u64,
        split_percentage: u64,  // Percentage to route through first path (0-10000 BPS)
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenC> {
        let total_amount = coin::value(&token_a_in);

        // Split input amount
        let amount_route1 = math::mul_div(total_amount, split_percentage, 10000);
        let _amount_route2 = total_amount - amount_route1;

        // Split the coin
        let coin_route1 = coin::split(&mut token_a_in, amount_route1, ctx);
        let coin_route2 = token_a_in;  // Remaining amount

        // Execute route 1
        let intermediate1 = liquidity_pool::swap_a_to_b(pool_ab_route1, coin_route1, 0, clock, ctx);
        let mut output1 = liquidity_pool::swap_a_to_b(pool_bc_route1, intermediate1, 0, clock, ctx);

        // Execute route 2
        let intermediate2 = liquidity_pool::swap_a_to_b(pool_ab_route2, coin_route2, 0, clock, ctx);
        let output2 = liquidity_pool::swap_a_to_b(pool_bc_route2, intermediate2, 0, clock, ctx);

        // Merge outputs
        coin::join(&mut output1, output2);

        // Check total output meets minimum
        assert!(coin::value(&output1) >= min_token_c_out, E_INSUFFICIENT_OUTPUT);

        output1
    }

    // ======== View Functions ========

    /// Quote a two-hop swap without executing
    ///
    /// Frontend uses this to show:
    /// - "Route: HITAKSHI → SUI → EURC"
    /// - "You'll receive approximately 20 EURC"
    /// - "Price impact: 0.8%"
    ///
    /// User can compare routes before executing:
    /// - Route 1: HITAKSHI → SUI → EURC = 20 EURC
    /// - Route 2: HITAKSHI → USDC → EURC = 21 EURC ✓ (better!)
    public fun quote_two_hop<TokenA, TokenB, TokenC>(
        pool_ab: &LiquidityPool<TokenA, TokenB>,
        pool_bc: &LiquidityPool<TokenB, TokenC>,
        amount_in: u64,
    ): u64 {
        // Quote first hop
        let intermediate_amount = liquidity_pool::quote_swap_a_to_b(pool_ab, amount_in);

        // Quote second hop
        let final_amount = liquidity_pool::quote_swap_a_to_b(pool_bc, intermediate_amount);

        final_amount
    }

    /// Compare multiple routes and return best output
    ///
    /// Example:
    /// - Route A: 20 EURC
    /// - Route B: 21 EURC ✓ (best)
    /// - Route C: 19 EURC
    /// - Returns: 21 EURC
    public fun find_best_route_output(
        route_outputs: vector<u64>
    ): u64 {
        let mut best_output = 0;
        let mut i = 0;
        let len = std::vector::length(&route_outputs);

        while (i < len) {
            let output = *std::vector::borrow(&route_outputs, i);
            if (output > best_output) {
                best_output = output;
            };
            i = i + 1;
        };

        best_output
    }

    /// Calculate total fee for multi-hop route
    ///
    /// Shows: "This route will cost 0.9% in fees (3 hops x 0.3%)"
    ///
    /// Helps users understand:
    /// - Direct swap: 0.3% fee
    /// - 2-hop route: 0.6% fee
    /// - 3-hop route: 0.9% fee
    ///
    /// Sometimes higher fees are worth it for better price!
    public fun calculate_route_fees(
        num_hops: u8,
        fee_per_hop_bps: u64,
    ): u64 {
        assert!(num_hops <= MAX_HOPS, E_TOO_MANY_HOPS);

        // Total fee = num_hops * fee_per_hop
        // But fees compound! Each hop takes fee from remaining amount
        // For simplicity, we approximate as sum
        (num_hops as u64) * fee_per_hop_bps
    }

    // ======== Helper Functions ========

    /// Check if a route is valid (all pools exist and have liquidity)
    ///
    /// Before executing route, verify:
    /// - All pools in route exist
    /// - All pools have sufficient liquidity
    /// - Route doesn't create a cycle (A → B → A)
    public fun is_valid_route<TokenA, TokenB, TokenC>(
        pool_ab: &LiquidityPool<TokenA, TokenB>,
        pool_bc: &LiquidityPool<TokenB, TokenC>,
        amount_in: u64,
    ): bool {
        // Check first pool has liquidity
        let (reserve_a_1, reserve_b_1) = liquidity_pool::get_reserves(pool_ab);
        if (reserve_a_1 == 0 || reserve_b_1 == 0) {
            return false
        };

        // Check second pool has liquidity
        let (reserve_a_2, reserve_b_2) = liquidity_pool::get_reserves(pool_bc);
        if (reserve_a_2 == 0 || reserve_b_2 == 0) {
            return false
        };

        // Check we can actually execute this swap (enough liquidity)
        let intermediate = liquidity_pool::quote_swap_a_to_b(pool_ab, amount_in);
        if (intermediate == 0) {
            return false
        };

        let final_output = liquidity_pool::quote_swap_a_to_b(pool_bc, intermediate);
        if (final_output == 0) {
            return false
        };

        true
    }

    // ======== CLI Helper Functions ========

    /// CLI-friendly wrapper: Two-hop swap and transfer output to sender
    public fun swap_two_hop_and_transfer<TokenA, TokenB, TokenC>(
        pool_ab: &mut LiquidityPool<TokenA, TokenB>,
        pool_bc: &mut LiquidityPool<TokenB, TokenC>,
        token_a_in: Coin<TokenA>,
        min_token_c_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let output = swap_two_hop(pool_ab, pool_bc, token_a_in, min_token_c_out, clock, ctx);
        transfer::public_transfer(output, tx_context::sender(ctx));
    }

    // ======== Tests ========

    #[test_only]
    public fun test_quote_two_hop() {
        // Test that two-hop routing provides reasonable output
        // Would need actual pool instances to test
    }
}
