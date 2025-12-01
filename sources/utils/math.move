/// Math Library - Safe Arithmetic for AMM Calculations
///
/// This module provides safe mathematical operations that prevent overflow/underflow bugs.
/// Think of this as our calculator that never breaks, even with huge numbers.
///
/// Why we need this:
/// - When multiplying pool reserves (could be billions), we might overflow
/// - We need precise division that handles remainders correctly
/// - Square roots are needed for calculating LP tokens
/// - All AMM formulas depend on these operations being bulletproof
module bunty_amm::math {

    // ======== Constants ========

    /// Maximum value for u64 to prevent overflow
    /// This is 18,446,744,073,709,551,615 - the biggest number we can store
    const MAX_U64: u64 = 0xFFFFFFFFFFFFFFFF;

    /// Used for percentage calculations with precision
    /// We use 10000 as base so we can represent 0.01% (1 basis point)
    /// Example: 30 means 0.3%, 5 means 0.05%
    const BPS_DENOMINATOR: u64 = 10000;

    // ======== Error Codes ========

    /// Tried to divide by zero (mathematically impossible!)
    const E_DIVIDE_BY_ZERO: u64 = 1;

    /// Result would be too big to store (overflow)
    const E_OVERFLOW: u64 = 2;

    /// Result would be negative (underflow) - can't have negative tokens!
    const E_UNDERFLOW: u64 = 3;


    // ======== Safe Arithmetic Functions ========

    /// Safely multiply two numbers and divide by a third: (a * b) / c
    ///
    /// This is the most important function in our AMM!
    /// We use it everywhere: calculating swap outputs, LP tokens, fees, etc.
    ///
    /// Why not just do a * b / c?
    /// Because a * b might overflow even if the final result would be small!
    ///
    /// Example: Calculate swap output
    /// - Pool has 1,000,000 USDC and 500,000 SUI
    /// - User swaps 1,000 USDC
    /// - Output = (1000 * 500000) / (1000000 + 1000)
    /// - = 500,000,000 / 1,001,000 = 499 SUI
    ///
    /// We need to be careful the intermediate 500,000,000 doesn't overflow!
    public fun mul_div(a: u64, b: u64, c: u64): u64 {
        // First, make sure we're not dividing by zero
        // That would break the universe (or at least our smart contract)
        assert!(c != 0, E_DIVIDE_BY_ZERO);

        // Convert to u128 (bigger number type) to prevent overflow during multiplication
        // u128 can hold numbers up to 340 undecillion - way more than we'll ever need!
        let a_u128 = (a as u128);
        let b_u128 = (b as u128);
        let c_u128 = (c as u128);

        // Do the multiplication in the bigger space where it's safe
        let product = a_u128 * b_u128;

        // Now divide by c
        let result = product / c_u128;

        // Make sure the result fits back in u64
        // If it doesn't, something went very wrong with the calculation
        assert!(result <= (MAX_U64 as u128), E_OVERFLOW);

        // Convert back to u64 and return
        (result as u64)
    }

    /// Safely add two numbers with overflow check
    ///
    /// In Move, overflow causes a panic anyway, but we provide a clear error message.
    ///
    /// Example: Adding liquidity reserves
    /// - Pool currently has 10,000 USDC
    /// - User adds 500 USDC
    /// - New reserve = 10,000 + 500 = 10,500 USDC
    public fun safe_add(a: u64, b: u64): u64 {
        let result = a + b;
        // In Move, if this overflows, it will abort automatically
        // But we check to provide a clearer error
        assert!(result >= a && result >= b, E_OVERFLOW);
        result
    }

    /// Safely subtract with underflow check
    ///
    /// Makes sure we never go negative (can't have -5 tokens!)
    ///
    /// Example: Removing liquidity
    /// - Pool has 10,000 USDC
    /// - User removes 500 USDC
    /// - New reserve = 10,000 - 500 = 9,500 USDC
    public fun safe_sub(a: u64, b: u64): u64 {
        // Make sure we're not trying to subtract more than we have
        assert!(a >= b, E_UNDERFLOW);
        a - b
    }

    /// Safely multiply two numbers with overflow check
    ///
    /// Example: Calculating total value
    /// - User has 100 LP tokens
    /// - Each worth 2.5 USDC
    /// - Total = 100 * 2.5 (in fixed point: 100 * 25000 / 10000)
    public fun safe_mul(a: u64, b: u64): u64 {
        // If either is zero, result is zero (shortcut!)
        if (a == 0 || b == 0) {
            return 0
        };

        let result = (a as u128) * (b as u128);
        assert!(result <= (MAX_U64 as u128), E_OVERFLOW);
        (result as u64)
    }

    /// Calculate square root using Newton's method (Babylonian method)
    ///
    /// This is used when creating a new pool to calculate initial LP tokens.
    /// LP tokens = sqrt(amount_a * amount_b)
    ///
    /// Why square root?
    /// It's the geometric mean - ensures fair value regardless of price ratio.
    ///
    /// Example: Creating USDC/SUI pool
    /// - User deposits 1,000 USDC and 500 SUI
    /// - LP tokens = sqrt(1000 * 500) = sqrt(500,000) = 707 LP tokens
    ///
    /// Newton's method: Start with a guess, repeatedly improve it
    /// New guess = (old guess + number/old guess) / 2
    /// Converges very quickly to the actual square root!
    public fun sqrt(x: u64): u64 {
        // Square root of 0 is 0 (easy!)
        if (x == 0) {
            return 0
        };

        // Square root of 1 is 1 (also easy!)
        if (x == 1) {
            return 1
        };

        // For other numbers, use Newton's method
        // Start with x as our initial guess (could be smarter, but this works)
        let mut guess = x;
        let x_u128 = (x as u128);

        // Iterate until we converge to the answer
        // We'll do a fixed number of iterations (enough for u64 precision)
        let mut i = 0;
        while (i < 64) {
            // Calculate: new_guess = (guess + x/guess) / 2
            let guess_u128 = (guess as u128);
            let new_guess_u128 = (guess_u128 + x_u128 / guess_u128) / 2;
            let new_guess = (new_guess_u128 as u64);

            // If guess stopped changing, we've converged!
            if (new_guess >= guess) {
                return guess
            };

            guess = new_guess;
            i = i + 1;
        };

        guess
    }

    /// Calculate minimum of two numbers
    ///
    /// Example: Ensuring we don't exceed available balance
    /// - User wants to swap 1000 USDC
    /// - Pool only has 800 USDC available
    /// - We can only process min(1000, 800) = 800 USDC
    public fun min(a: u64, b: u64): u64 {
        if (a < b) { a } else { b }
    }

    /// Calculate maximum of two numbers
    ///
    /// Example: Ensuring minimum liquidity threshold
    /// - User tries to add 50 USDC
    /// - Minimum required is 100 USDC
    /// - Required = max(50, 100) = 100 USDC
    public fun max(a: u64, b: u64): u64 {
        if (a > b) { a } else { b }
    }

    /// Apply a fee to an amount (in basis points)
    ///
    /// Basis points (BPS): 1 BPS = 0.01%
    /// - 30 BPS = 0.30% fee (most common)
    /// - 5 BPS = 0.05% fee (low fee tier)
    /// - 100 BPS = 1.00% fee (high fee tier)
    ///
    /// Example: Calculate swap fee
    /// - User swaps 1,000 USDC
    /// - Pool has 0.3% fee (30 BPS)
    /// - Fee = 1000 * 30 / 10000 = 3 USDC
    /// - User receives amount based on 997 USDC (1000 - 3)
    public fun calculate_fee(amount: u64, fee_bps: u64): u64 {
        // Calculate: (amount * fee_bps) / 10000
        // We use mul_div to prevent overflow
        mul_div(amount, fee_bps, BPS_DENOMINATOR)
    }

    /// Apply fee and return the amount after fee deduction
    ///
    /// Example: Swap 1000 USDC with 0.3% fee
    /// - Input: 1000 USDC, 30 BPS
    /// - Fee: 3 USDC
    /// - Output: 997 USDC (amount actually used for swap)
    public fun apply_fee(amount: u64, fee_bps: u64): u64 {
        let fee = calculate_fee(amount, fee_bps);
        safe_sub(amount, fee)
    }

    /// Calculate percentage of an amount
    ///
    /// Example: Calculate slippage tolerance
    /// - Expected output: 100 SUI
    /// - Slippage tolerance: 1% (100 BPS)
    /// - Minimum acceptable: 100 - (100 * 100 / 10000) = 99 SUI
    public fun percentage(amount: u64, percentage_bps: u64): u64 {
        mul_div(amount, percentage_bps, BPS_DENOMINATOR)
    }

    /// Check if a value is within a tolerance range of a target
    ///
    /// Used for checking if liquidity ratios match when adding to a pool.
    ///
    /// Example: Checking ratio when adding liquidity
    /// - Target ratio: 2.0 (2000 BPS = 20%)
    /// - Actual ratio: 1.99
    /// - Tolerance: 50 BPS (0.5%)
    /// - Is 1.99 within 0.5% of 2.0? Yes!
    public fun is_within_tolerance(value: u64, target: u64, tolerance_bps: u64): bool {
        if (value == target) {
            return true
        };

        let diff = if (value > target) {
            value - target
        } else {
            target - value
        };

        // Check if difference is within tolerance percentage of target
        let max_diff = mul_div(target, tolerance_bps, BPS_DENOMINATOR);
        diff <= max_diff
    }

    // ======== Test Functions ========

    #[test]
    fun test_mul_div() {
        // Basic test: (10 * 20) / 5 = 40
        assert!(mul_div(10, 20, 5) == 40, 0);

        // Test with larger numbers (simulating real pool calculation)
        // (1000 * 500000) / 1001000 = 499
        assert!(mul_div(1000, 500000, 1001000) == 499, 1);

        // Edge case: result is 0
        assert!(mul_div(1, 1, 1000000) == 0, 2);
    }

    #[test]
    fun test_sqrt() {
        // Perfect squares
        assert!(sqrt(0) == 0, 0);
        assert!(sqrt(1) == 1, 1);
        assert!(sqrt(4) == 2, 2);
        assert!(sqrt(9) == 3, 3);
        assert!(sqrt(16) == 4, 4);
        assert!(sqrt(100) == 10, 5);
        assert!(sqrt(10000) == 100, 6);

        // Non-perfect squares (will round down)
        assert!(sqrt(5) == 2, 7);  // sqrt(5) ≈ 2.236, rounds to 2
        assert!(sqrt(500000) == 707, 8);  // Real pool example
    }

    #[test]
    fun test_safe_add() {
        assert!(safe_add(100, 200) == 300, 0);
        assert!(safe_add(0, 0) == 0, 1);
        assert!(safe_add(MAX_U64 - 1, 1) == MAX_U64, 2);
    }

    #[test]
    fun test_safe_sub() {
        assert!(safe_sub(200, 100) == 100, 0);
        assert!(safe_sub(100, 100) == 0, 1);
        assert!(safe_sub(MAX_U64, 1) == MAX_U64 - 1, 2);
    }

    #[test]
    #[expected_failure(abort_code = E_UNDERFLOW)]
    fun test_safe_sub_underflow() {
        safe_sub(100, 200);  // Should fail: can't have negative result
    }

    #[test]
    fun test_calculate_fee() {
        // 0.3% fee on 1000 = 3
        assert!(calculate_fee(1000, 30) == 3, 0);

        // 0.05% fee on 10000 = 5
        assert!(calculate_fee(10000, 5) == 5, 1);

        // 1% fee on 1000 = 10
        assert!(calculate_fee(1000, 100) == 10, 2);
    }

    #[test]
    fun test_apply_fee() {
        // 1000 - 0.3% = 997
        assert!(apply_fee(1000, 30) == 997, 0);

        // 10000 - 0.05% = 9995
        assert!(apply_fee(10000, 5) == 9995, 1);
    }

    #[test]
    fun test_min_max() {
        assert!(min(10, 20) == 10, 0);
        assert!(min(20, 10) == 10, 1);
        assert!(max(10, 20) == 20, 2);
        assert!(max(20, 10) == 20, 3);
    }

    #[test]
    fun test_is_within_tolerance() {
        // 100 is within 1% of 100
        assert!(is_within_tolerance(100, 100, 100), 0);

        // 99 is within 1% of 100
        assert!(is_within_tolerance(99, 100, 100), 1);

        // 101 is within 1% of 100
        assert!(is_within_tolerance(101, 100, 100), 2);

        // 95 is NOT within 1% of 100 (5% difference)
        assert!(!is_within_tolerance(95, 100, 100), 3);
    }
}
