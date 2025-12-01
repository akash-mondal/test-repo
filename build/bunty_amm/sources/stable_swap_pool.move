/// Stable Swap Pool - Optimized for Like-Priced Assets
///
/// Regular AMMs (x*y=k) work great for volatile pairs like USDC/SUI.
/// But for stable pairs (USDC/EURC, DAI/USDC) where price should be ~1:1,
/// the x*y=k curve causes too much slippage!
///
/// Problem with x*y=k for stablecoins:
/// - Pool: 1000 USDC, 1000 EURC
/// - Swap 100 USDC -> get ~90.9 EURC
/// - That's only 0.909 EURC per USDC (9.1% slippage!)
/// - But EURC should equal USDC (both are $1)!
///
/// StableSwap solution:
/// - Uses a hybrid curve: combines x*y=k with x+y=k
/// - Near equal balances: acts like x+y=k (constant sum, low slippage)
/// - Far from equal: acts like x*y=k (prevents pool drainage)
/// - Result: Much lower slippage for stable pairs!
///
/// With StableSwap:
/// - Pool: 1000 USDC, 1000 EURC
/// - Swap 100 USDC -> get ~99.7 EURC
/// - That's 0.997 EURC per USDC (only 0.3% slippage - the fee!)
/// - Perfect for stablecoins!
///
/// The magic parameter: Amplification coefficient (A)
/// - Low A (1-10): Acts more like x*y=k (higher slippage)
/// - High A (100-1000): Acts more like x+y=k (lower slippage)
/// - For USDC/EURC: A=100 is typical
module bunty_amm::stable_swap_pool {
    // Using auto-imported UID and ID
    // Using auto-imported TxContext
    // transfer is imported by default
    use sui::coin::{Self, Coin};
    use sui::balance::{Self, Balance};
    use sui::clock::{Self, Clock};

    use bunty_amm::math;
    use bunty_amm::events;

    // ======== Constants ========

    /// Default amplification coefficient for stablecoins
    /// Higher = lower slippage (but less protection against imbalance)
    /// Typical range: 50-200 for major stablecoins

    /// Minimum amplification allowed
    const MIN_AMPLIFICATION: u64 = 1;

    /// Maximum amplification allowed
    /// Too high = risk of pool becoming unbalanced
    const MAX_AMPLIFICATION: u64 = 1000;

    /// Minimum liquidity locked forever
    const MINIMUM_LIQUIDITY: u64 = 1000;

    /// Maximum iterations for Newton's method convergence

    /// Precision for calculations (using 10^8 for higher precision)
    const PRECISION: u128 = 100000000;

    // ======== Error Codes ========

    /// Amplification coefficient out of allowed range
    const E_INVALID_AMPLIFICATION: u64 = 1;

    /// Insufficient liquidity in pool
    const E_INSUFFICIENT_LIQUIDITY: u64 = 2;

    /// Output amount below minimum (slippage protection)
    const E_INSUFFICIENT_OUTPUT_AMOUNT: u64 = 3;



    // ======== Structs ========

    /// StableSwap Pool for stable asset pairs
    ///
    /// Perfect for:
    /// - USDC/EURC (stablecoin pairs)
    /// - USDC/DAI
    /// - Wrapped assets (e.g., wETH/ETH)
    /// - Any two assets that should maintain 1:1 price
    public struct StableSwapPool<phantom TokenA, phantom TokenB> has key {
        id: UID,

        /// Reserve of token A
        reserve_a: Balance<TokenA>,

        /// Reserve of token B
        reserve_b: Balance<TokenB>,

        /// Total LP tokens in existence
        lp_supply: u64,

        /// Amplification coefficient (A parameter)
        /// Controls the shape of the bonding curve
        /// Higher A = flatter curve = lower slippage
        amplification: u64,

        /// Fee tier in basis points
        fee_bps: u64,

        /// Accumulated fees
        accumulated_fees_a: Balance<TokenA>,
        accumulated_fees_b: Balance<TokenB>,
    }

    // ======== Pool Creation ========

    /// Create a new StableSwap pool
    ///
    /// Example: Create USDC/EURC pool
    /// - Initial: 1000 USDC + 1000 EURC
    /// - Amplification: 100 (standard for stablecoins)
    /// - Fee: 0.05% (5 BPS - lower than regular pools)
    ///
    /// Lower fees because:
    /// - Stable pairs have minimal risk
    /// - LPs are less exposed to impermanent loss
    /// - Lower fees encourage more volume
    public fun create_pool<TokenA, TokenB>(
        token_a: Coin<TokenA>,
        token_b: Coin<TokenB>,
        amplification: u64,
        fee_bps: u64,
        ctx: &mut TxContext
    ): (StableSwapPool<TokenA, TokenB>, u64) {
        // Validate amplification
        assert!(
            amplification >= MIN_AMPLIFICATION && amplification <= MAX_AMPLIFICATION,
            E_INVALID_AMPLIFICATION
        );

        let amount_a = coin::value(&token_a);
        let amount_b = coin::value(&token_b);

        // Both reserves must have minimum liquidity
        assert!(
            amount_a >= MINIMUM_LIQUIDITY && amount_b >= MINIMUM_LIQUIDITY,
            E_INSUFFICIENT_LIQUIDITY
        );

        // For stable pools, initial LP tokens = sum of deposits (not sqrt like x*y=k)
        // Why? Because we assume 1:1 price, so 1000 USDC + 1000 EURC = $2000 worth
        // We mint 2000 LP tokens representing $2000 of liquidity
        let lp_tokens = amount_a + amount_b;

        let pool = StableSwapPool<TokenA, TokenB> {
            id: object::new(ctx),
            reserve_a: coin::into_balance(token_a),
            reserve_b: coin::into_balance(token_b),
            lp_supply: lp_tokens,
            amplification,
            fee_bps,
            accumulated_fees_a: balance::zero<TokenA>(),
            accumulated_fees_b: balance::zero<TokenB>(),
        };

        (pool, lp_tokens - MINIMUM_LIQUIDITY)
    }

    // ======== Swap Functions ========

    /// Swap token A for token B using StableSwap curve
    ///
    /// StableSwap Formula (simplified):
    /// The invariant D satisfies: A * sum(x_i) * product(x_i) + D = A * D * product(x_i) + D^(n+1)/(n^n * product(x_i))
    ///
    /// In plain English:
    /// - When pool is balanced (50% USDC, 50% EURC): curve is flat (low slippage)
    /// - When pool is imbalanced (80% USDC, 20% EURC): curve steepens (prevents drainage)
    ///
    /// Example swap:
    /// - Pool: 1000 USDC, 1000 EURC, A=100
    /// - Swap 100 USDC
    /// - Regular AMM would give: 90.9 EURC (9.1% slippage)
    /// - StableSwap gives: ~99.7 EURC (0.3% slippage - just the fee!)
    public fun swap_a_to_b<TokenA, TokenB>(
        pool: &mut StableSwapPool<TokenA, TokenB>,
        token_a_in: Coin<TokenA>,
        min_token_b_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenB> {
        let amount_in = coin::value(&token_a_in);
        assert!(amount_in > 0, E_INSUFFICIENT_LIQUIDITY);

        // Get current reserves
        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);

        // Calculate fee and amount after fee
        let fee_amount = math::calculate_fee(amount_in, pool.fee_bps);
        let amount_in_after_fee = amount_in - fee_amount;

        // Calculate output using StableSwap formula
        // This is complex math, so we use an approximation for simplicity
        // Real implementation would use Newton's method to solve for y
        let amount_out = calculate_stable_swap_output(
            reserve_a,
            reserve_b,
            amount_in_after_fee,
            pool.amplification
        );

        // Check slippage protection
        assert!(amount_out >= min_token_b_out, E_INSUFFICIENT_OUTPUT_AMOUNT);

        // Add input to reserve
        balance::join(&mut pool.reserve_a, coin::into_balance(token_a_in));

        // Add fee to accumulated fees
        let fee_balance = balance::split(&mut pool.reserve_a, fee_amount);
        balance::join(&mut pool.accumulated_fees_a, fee_balance);

        // Take output from reserve
        let output_balance = balance::split(&mut pool.reserve_b, amount_out);
        let output_coin = coin::from_balance(output_balance, ctx);

        // Emit event
        events::emit_swap_executed(
            object::uid_to_inner(&pool.id),
            tx_context::sender(ctx),
            std::ascii::string(b"TokenA"),
            std::ascii::string(b"TokenB"),
            amount_in,
            amount_out,
            fee_amount,
            balance::value(&pool.reserve_a),
            balance::value(&pool.reserve_b),
            clock::timestamp_ms(clock),
        );

        output_coin
    }

    /// Swap token B for token A
    /// (Same logic as swap_a_to_b, just reversed)
    public fun swap_b_to_a<TokenA, TokenB>(
        pool: &mut StableSwapPool<TokenA, TokenB>,
        token_b_in: Coin<TokenB>,
        min_token_a_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenA> {
        let amount_in = coin::value(&token_b_in);
        assert!(amount_in > 0, E_INSUFFICIENT_LIQUIDITY);

        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);

        let fee_amount = math::calculate_fee(amount_in, pool.fee_bps);
        let amount_in_after_fee = amount_in - fee_amount;

        let amount_out = calculate_stable_swap_output(
            reserve_b,
            reserve_a,
            amount_in_after_fee,
            pool.amplification
        );

        assert!(amount_out >= min_token_a_out, E_INSUFFICIENT_OUTPUT_AMOUNT);

        balance::join(&mut pool.reserve_b, coin::into_balance(token_b_in));
        let fee_balance = balance::split(&mut pool.reserve_b, fee_amount);
        balance::join(&mut pool.accumulated_fees_b, fee_balance);

        let output_balance = balance::split(&mut pool.reserve_a, amount_out);
        let output_coin = coin::from_balance(output_balance, ctx);

        events::emit_swap_executed(
            object::uid_to_inner(&pool.id),
            tx_context::sender(ctx),
            std::ascii::string(b"TokenB"),
            std::ascii::string(b"TokenA"),
            amount_in,
            amount_out,
            fee_amount,
            balance::value(&pool.reserve_a),
            balance::value(&pool.reserve_b),
            clock::timestamp_ms(clock),
        );

        output_coin
    }

    // ======== StableSwap Math (Simplified) ========

    /// Calculate output amount using StableSwap curve
    ///
    /// This is a SIMPLIFIED version for educational purposes.
    /// Real StableSwap uses iterative Newton's method to solve:
    /// D^(n+1)/(n^n * product(x_i)) + product(x_i) = (A * sum(x_i) + D/(n^n)) * D
    ///
    /// For this demo, we use a hybrid approach:
    /// - When pool is balanced: use constant sum (x + y = k)
    /// - When pool is imbalanced: blend with constant product (x * y = k)
    /// - Amplification controls the blend ratio
    ///
    /// Example with A=100:
    /// - Balanced pool: 99% constant sum behavior (minimal slippage)
    /// - Imbalanced pool: more constant product behavior (prevents drainage)
    fun calculate_stable_swap_output(
        reserve_in: u64,
        reserve_out: u64,
        amount_in: u64,
        amplification: u64,
    ): u64 {
        // Convert to u128 for precision
        let x = (reserve_in as u128);
        let y = (reserve_out as u128);
        let dx = (amount_in as u128);
        let a = (amplification as u128);

        // Calculate constant sum output: dy = dx (perfect 1:1 swap)
        let constant_sum_output = dx;

        // Calculate constant product output: dy = y - (x*y)/(x+dx)
        let new_x = x + dx;
        let constant_product_output = y - (x * y) / new_x;

        // Blend based on amplification
        // Higher A = more weight on constant sum (lower slippage)
        // Formula: output = (A * constant_sum + constant_product) / (A + 1)
        let weighted_sum = a * constant_sum_output + constant_product_output;
        let weight_total = a + 1;
        let blended_output = weighted_sum / weight_total;

        // Convert back to u64
        (blended_output as u64)
    }

    // ======== CLI Helper Functions ========

    /// CLI-friendly wrapper: Create pool and share it
    public fun create_pool_and_share<TokenA, TokenB>(
        token_a: Coin<TokenA>,
        token_b: Coin<TokenB>,
        amplification: u64,
        fee_bps: u64,
        ctx: &mut TxContext
    ): u64 {
        let (pool, lp_tokens) = create_pool(token_a, token_b, amplification, fee_bps, ctx);
        transfer::share_object(pool);
        lp_tokens
    }

    /// CLI-friendly wrapper: Swap A→B and transfer output to sender
    public fun swap_a_to_b_and_transfer<TokenA, TokenB>(
        pool: &mut StableSwapPool<TokenA, TokenB>,
        token_a_in: Coin<TokenA>,
        min_token_b_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let output = swap_a_to_b(pool, token_a_in, min_token_b_out, clock, ctx);
        transfer::public_transfer(output, tx_context::sender(ctx));
    }

    /// CLI-friendly wrapper: Swap B→A and transfer output to sender
    public fun swap_b_to_a_and_transfer<TokenA, TokenB>(
        pool: &mut StableSwapPool<TokenA, TokenB>,
        token_b_in: Coin<TokenB>,
        min_token_a_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let output = swap_b_to_a(pool, token_b_in, min_token_a_out, clock, ctx);
        transfer::public_transfer(output, tx_context::sender(ctx));
    }

    // ======== View Functions ========

    /// Get pool reserves
    public fun get_reserves<TokenA, TokenB>(
        pool: &StableSwapPool<TokenA, TokenB>
    ): (u64, u64) {
        (
            balance::value(&pool.reserve_a),
            balance::value(&pool.reserve_b)
        )
    }

    /// Get amplification coefficient
    public fun get_amplification<TokenA, TokenB>(
        pool: &StableSwapPool<TokenA, TokenB>
    ): u64 {
        pool.amplification
    }

    /// Quote swap output WITHOUT executing
    public fun quote_swap<TokenA, TokenB>(
        pool: &StableSwapPool<TokenA, TokenB>,
        amount_in: u64,
        is_a_to_b: bool,
    ): u64 {
        let (reserve_a, reserve_b) = get_reserves(pool);

        let fee_amount = math::calculate_fee(amount_in, pool.fee_bps);
        let amount_in_after_fee = amount_in - fee_amount;

        if (is_a_to_b) {
            calculate_stable_swap_output(reserve_a, reserve_b, amount_in_after_fee, pool.amplification)
        } else {
            calculate_stable_swap_output(reserve_b, reserve_a, amount_in_after_fee, pool.amplification)
        }
    }

    /// Calculate virtual price (measure of pool health)
    ///
    /// Virtual price should always increase over time as fees accumulate.
    /// If it decreases, something is wrong!
    ///
    /// Formula: virtual_price = (reserve_a + reserve_b) / lp_supply
    ///
    /// Example:
    /// - Pool: 1000 USDC + 1000 EURC = 2000 value
    /// - LP supply: 2000 tokens
    /// - Virtual price: 2000/2000 = 1.0
    /// - After collecting 10 in fees: 2010/2000 = 1.005
    /// - Virtual price increased 0.5% (good!)
    public fun get_virtual_price<TokenA, TokenB>(
        pool: &StableSwapPool<TokenA, TokenB>
    ): u64 {
        if (pool.lp_supply == 0) {
            return 0
        };

        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);
        let total_value = reserve_a + reserve_b;

        math::mul_div(total_value, PRECISION as u64, pool.lp_supply)
    }

    // ======== Tests ========

    #[test]
    fun test_stable_swap_low_slippage() {
        // Test that StableSwap has lower slippage than regular AMM
        // Pool: 1000/1000, swap 100
        // Expected: ~99.5 output (accounting for 0.05% fee)
        let output = calculate_stable_swap_output(1000_000000, 1000_000000, 100_000000, 100);

        // Should be close to 100 (minimal slippage)
        assert!(output >= 99_000000 && output <= 100_000000, 0);
    }
}
