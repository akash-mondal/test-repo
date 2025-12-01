/// Slippage Protection - Protecting Users from Bad Trades
///
/// Slippage is the difference between expected price and actual execution price.
/// It happens when:
/// 1. Price moves while your transaction is pending
/// 2. Someone else trades before you (front-running)
/// 3. Your trade is so large it moves the market
///
/// Real example of slippage:
/// - You see: "Swap 100 USDC for 49.5 SUI"
/// - You click "Swap"
/// - While tx is pending, someone else swaps first
/// - Pool price changes
/// - You actually get: 48.2 SUI instead of 49.5 SUI
/// - That's 2.6% slippage - you lost money!
///
/// This module protects you by:
/// 1. Setting minimum acceptable output (e.g., "I want at least 48.5 SUI")
/// 2. Setting deadline (e.g., "Cancel if not executed in 2 minutes")
/// 3. Calculating price impact upfront (e.g., "This will move price by 5%")
/// 4. Warning about risky trades
module bunty_amm::slippage_protection {
    use sui::clock::{Self, Clock};

    use bunty_amm::math;
    use bunty_amm::liquidity_pool::{Self, LiquidityPool};

    // ======== Constants ========

    /// Default slippage tolerance: 0.5% (50 basis points)
    /// Most users are okay with up to 0.5% slippage
    const DEFAULT_SLIPPAGE_BPS: u64 = 50;

    /// Warning threshold: 1% (100 basis points)
    /// Show warning if slippage will be higher than this
    const WARNING_SLIPPAGE_BPS: u64 = 100;

    /// Maximum allowed slippage: 5% (500 basis points)
    /// Prevent users from accidentally accepting huge slippage
    const MAX_SLIPPAGE_BPS: u64 = 500;

    /// Default deadline: 2 minutes (120,000 milliseconds)
    const DEFAULT_DEADLINE_MS: u64 = 120000;

    // ======== Error Codes ========

    /// Transaction deadline passed (took too long to execute)
    const E_DEADLINE_EXCEEDED: u64 = 1;

    /// Slippage tolerance exceeded (price moved too much)

    /// Slippage tolerance set too high (user protection)
    const E_SLIPPAGE_TOO_HIGH: u64 = 3;

    /// Price impact too high for pool size
    const E_EXCESSIVE_PRICE_IMPACT: u64 = 4;


    // ======== Slippage Calculation ========

    /// Calculate minimum acceptable output amount
    ///
    /// Example:
    /// - Expected output: 100 SUI
    /// - Slippage tolerance: 0.5% (50 BPS)
    /// - Minimum acceptable: 100 * (1 - 0.005) = 99.5 SUI
    ///
    /// If actual output would be 99.2 SUI, transaction FAILS (protected you!)
    /// If actual output is 99.6 SUI, transaction SUCCEEDS (within tolerance)
    public fun calculate_min_output(
        expected_output: u64,
        slippage_tolerance_bps: u64,
    ): u64 {
        // Slippage tolerance can't be higher than max allowed
        assert!(slippage_tolerance_bps <= MAX_SLIPPAGE_BPS, E_SLIPPAGE_TOO_HIGH);

        // Calculate minimum: min = expected * (1 - slippage)
        // Example: 100 * (10000 - 50) / 10000 = 100 * 0.995 = 99.5
        let slippage_amount = math::percentage(expected_output, slippage_tolerance_bps);
        math::safe_sub(expected_output, slippage_amount)
    }

    /// Calculate maximum acceptable input amount
    ///
    /// Used when user specifies exact output (e.g., "I want exactly 100 SUI")
    ///
    /// Example:
    /// - Desired output: 100 SUI
    /// - Expected input: 200 USDC
    /// - Slippage tolerance: 0.5%
    /// - Maximum acceptable input: 200 * (1 + 0.005) = 201 USDC
    ///
    /// If it would cost 202 USDC, transaction FAILS
    /// If it costs 200.5 USDC, transaction SUCCEEDS
    public fun calculate_max_input(
        expected_input: u64,
        slippage_tolerance_bps: u64,
    ): u64 {
        assert!(slippage_tolerance_bps <= MAX_SLIPPAGE_BPS, E_SLIPPAGE_TOO_HIGH);

        // Calculate maximum: max = expected * (1 + slippage)
        let slippage_amount = math::percentage(expected_input, slippage_tolerance_bps);
        math::safe_add(expected_input, slippage_amount)
    }

    // ======== Price Impact Calculation ========

    /// Calculate price impact of a swap
    ///
    /// Price impact = how much your trade moves the market price
    ///
    /// Small trades: ~0.01% impact (negligible)
    /// Medium trades: 0.1-1% impact (noticeable)
    /// Large trades: 1-10% impact (significant)
    /// Huge trades: 10%+ impact (WARNING!)
    ///
    /// Formula: impact = (amount_out / reserve_out) * 10000
    ///
    /// Example:
    /// - Pool has 500 SUI
    /// - You're buying 50 SUI
    /// - Impact = (50 / 500) * 10000 = 1000 BPS = 10%
    /// - WARNING: High impact! Consider smaller trade or different pool
    public fun calculate_price_impact<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
        is_a_to_b: bool,  // true if swapping A->B, false if B->A
    ): u64 {
        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);

        // Get quote for this swap
        let amount_out = if (is_a_to_b) {
            liquidity_pool::quote_swap_a_to_b(pool, amount_in)
        } else {
            liquidity_pool::quote_swap_b_to_a(pool, amount_in)
        };

        // Calculate impact as percentage of output reserve
        let output_reserve = if (is_a_to_b) { reserve_b } else { reserve_a };

        if (output_reserve == 0) {
            return 0
        };

        // Price impact = (amount_out / output_reserve) * 10000
        math::mul_div(amount_out, 10000, output_reserve)
    }

    /// Check if price impact is within acceptable limits
    ///
    /// Returns (is_safe, impact_bps, warning_level)
    /// - is_safe: true if impact < 5%
    /// - impact_bps: actual impact percentage
    /// - warning_level: 0=good, 1=warning, 2=danger
    public fun check_price_impact<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
        is_a_to_b: bool,
    ): (bool, u64, u8) {
        let impact_bps = calculate_price_impact(pool, amount_in, is_a_to_b);

        // Determine safety level
        let is_safe = impact_bps < 500;  // Less than 5% is safe

        let warning_level = if (impact_bps < WARNING_SLIPPAGE_BPS) {
            0  // Good - low impact
        } else if (impact_bps < MAX_SLIPPAGE_BPS) {
            1  // Warning - medium impact
        } else {
            2  // Danger - high impact
        };

        (is_safe, impact_bps, warning_level)
    }

    // ======== Deadline Protection ========

    /// Check if transaction deadline has passed
    ///
    /// Prevents stale transactions from executing at bad prices.
    ///
    /// Example:
    /// - You submit swap at 10:00 AM with 2-minute deadline
    /// - Network is congested, tx pending for 5 minutes
    /// - At 10:05 AM, tx finally processes
    /// - But deadline was 10:02 AM!
    /// - Transaction FAILS - protected you from stale price
    public fun check_deadline(clock: &Clock, deadline_ms: u64) {
        let current_time = clock::timestamp_ms(clock);
        assert!(current_time <= deadline_ms, E_DEADLINE_EXCEEDED);
    }

    /// Create a deadline timestamp (current time + duration)
    ///
    /// Example:
    /// - Current time: 10:00:00
    /// - Duration: 2 minutes (120,000 ms)
    /// - Deadline: 10:02:00
    ///
    /// Frontend uses this:
    /// ```
    /// let deadline = create_deadline(clock, 120000);  // 2 minutes
    /// swap_with_deadline(pool, coin, deadline);
    /// ```
    public fun create_deadline(clock: &Clock, duration_ms: u64): u64 {
        let current_time = clock::timestamp_ms(clock);
        math::safe_add(current_time, duration_ms)
    }

    // ======== Combined Protection ========

    /// Validate swap with full slippage protection
    ///
    /// This is a helper function that checks EVERYTHING:
    /// 1. Deadline not passed
    /// 2. Price impact acceptable
    /// 3. Minimum output will be met
    ///
    /// Returns the minimum acceptable output amount.
    ///
    /// Use this before executing swaps to protect users!
    public fun validate_swap<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
        slippage_tolerance_bps: u64,
        deadline_ms: u64,
        is_a_to_b: bool,
        clock: &Clock,
    ): u64 {
        // 1. Check deadline
        check_deadline(clock, deadline_ms);

        // 2. Get expected output
        let expected_output = if (is_a_to_b) {
            liquidity_pool::quote_swap_a_to_b(pool, amount_in)
        } else {
            liquidity_pool::quote_swap_b_to_a(pool, amount_in)
        };

        // 3. Calculate minimum acceptable output
        let min_output = calculate_min_output(expected_output, slippage_tolerance_bps);

        // 4. Check price impact isn't too high
        let impact_bps = calculate_price_impact(pool, amount_in, is_a_to_b);
        assert!(impact_bps < 5000, E_EXCESSIVE_PRICE_IMPACT);  // Max 50% impact

        min_output
    }

    // ======== View Functions ========

    /// Get recommended slippage tolerance based on pool liquidity
    ///
    /// Higher liquidity = lower slippage needed
    /// Lower liquidity = higher slippage tolerance (price moves more)
    ///
    /// Example:
    /// - Large pool ($10M liquidity): recommend 0.1% slippage
    /// - Medium pool ($1M liquidity): recommend 0.5% slippage
    /// - Small pool ($100K liquidity): recommend 1% slippage
    public fun get_recommended_slippage<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
    ): u64 {
        let (reserve_a, reserve_b) = liquidity_pool::get_reserves(pool);

        // Calculate pool size (simplified - would use USD value in real impl)
        let pool_size = reserve_a + reserve_b;

        // Larger swaps need more slippage tolerance
        let swap_to_pool_ratio = math::mul_div(amount_in, 10000, pool_size);

        // Recommend slippage based on trade size
        if (swap_to_pool_ratio < 10) {
            // Tiny trade (<0.1% of pool) - use 0.1% slippage
            10
        } else if (swap_to_pool_ratio < 100) {
            // Small trade (<1% of pool) - use 0.5% slippage
            50
        } else if (swap_to_pool_ratio < 500) {
            // Medium trade (<5% of pool) - use 1% slippage
            100
        } else {
            // Large trade (>5% of pool) - use 2% slippage
            200
        }
    }

    /// Calculate effective price for a swap
    ///
    /// Shows: "Effective price: 1 SUI = 2.01 USDC (0.5% worse than market)"
    ///
    /// Effective price accounts for:
    /// - Fees
    /// - Price impact
    /// - Slippage
    ///
    /// Different from spot price (which is just reserve_a / reserve_b)
    public fun calculate_effective_price<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
        is_a_to_b: bool,
    ): u64 {
        let amount_out = if (is_a_to_b) {
            liquidity_pool::quote_swap_a_to_b(pool, amount_in)
        } else {
            liquidity_pool::quote_swap_b_to_a(pool, amount_in)
        };

        if (amount_out == 0) {
            return 0
        };

        // Effective price = amount_in / amount_out (scaled by 10000)
        // Example: 100 USDC in, 49.5 SUI out
        // Effective price = 100 / 49.5 = 2.02 USDC per SUI
        math::mul_div(amount_in, 10000, amount_out)
    }

    // ======== Constants Getters ========

    /// Get default slippage tolerance (0.5%)
    public fun default_slippage(): u64 {
        DEFAULT_SLIPPAGE_BPS
    }

    /// Get warning threshold (1%)
    public fun warning_slippage(): u64 {
        WARNING_SLIPPAGE_BPS
    }

    /// Get maximum allowed slippage (5%)
    public fun max_slippage(): u64 {
        MAX_SLIPPAGE_BPS
    }

    /// Get default deadline (2 minutes)
    public fun default_deadline(): u64 {
        DEFAULT_DEADLINE_MS
    }

    // ======== Tests ========

    #[test]
    fun test_calculate_min_output() {
        // Test slippage calculation
        // Expected: 100, Slippage: 0.5% (50 BPS)
        // Min: 100 - (100 * 0.005) = 99.5
        let expected = 100_000000;  // 100 tokens (6 decimals)
        let slippage_bps = 50;

        let min_output = calculate_min_output(expected, slippage_bps);

        // Should be 99.5 = 99_500000
        assert!(min_output == 99_500000, 0);
    }

    #[test]
    fun test_calculate_max_input() {
        // Test max input calculation
        // Expected: 200, Slippage: 0.5%
        // Max: 200 + (200 * 0.005) = 201
        let expected = 200_000000;
        let slippage_bps = 50;

        let max_input = calculate_max_input(expected, slippage_bps);

        // Should be 201 = 201_000000
        assert!(max_input == 201_000000, 0);
    }

    #[test]
    #[expected_failure(abort_code = E_SLIPPAGE_TOO_HIGH)]
    fun test_slippage_too_high() {
        // Should fail when slippage > 5%
        calculate_min_output(100_000000, 600);  // 6% slippage - too high!
    }
}
