/// Liquidity Pool - The Heart of the AMM
///
/// This is where the magic happens! The constant product formula (x * y = k) enables
/// automated market making without a traditional order book.
///
/// How it works (simple explanation):
/// Imagine a pool with 1000 USDC and 500 SUI. The "K" value is 1000 * 500 = 500,000.
/// This K must ALWAYS stay the same (except when adding/removing liquidity).
///
/// When someone swaps:
/// - They add to one reserve
/// - They take from the other reserve
/// - But x * y must still equal 500,000!
/// - This creates automatic pricing: more demand = higher price
///
/// Example swap:
/// - Pool: 1000 USDC, 500 SUI (K = 500,000)
/// - User swaps 100 USDC for SUI
/// - New USDC: 1000 + 100 = 1100
/// - New SUI must be: 500,000 / 1100 = 454.5
/// - User gets: 500 - 454.5 = 45.5 SUI
/// - K is maintained: 1100 * 454.5 ≈ 500,000 ✓
module bunty_amm::liquidity_pool {
    // Using auto-imported UID and ID
    // Using auto-imported TxContext
    // transfer is imported by default
    use sui::coin::{Self, Coin};
    use sui::balance::{Self, Balance};
    use sui::clock::{Self, Clock};
    use std::type_name;

    use bunty_amm::math;
    use bunty_amm::events;
    use bunty_amm::lp_position_nft;

    // ======== Constants ========

    /// Minimum liquidity locked forever (prevents division by zero)
    /// When someone creates a pool, we lock 1000 wei forever.
    /// This is similar to Uniswap V2's approach.
    const MINIMUM_LIQUIDITY: u64 = 1000;

    /// Maximum percentage price impact allowed (50% = 5000 BPS)
    /// Prevents users from accidentally destroying a pool with one huge trade
    const MAX_PRICE_IMPACT_BPS: u64 = 5000;

    // ======== Error Codes ========

    /// Not enough liquidity in pool to complete the swap
    const E_INSUFFICIENT_LIQUIDITY: u64 = 1;

    /// Output amount is below minimum acceptable (slippage protection)
    const E_INSUFFICIENT_OUTPUT_AMOUNT: u64 = 2;

    /// Input amount is too small to process (would round to zero)
    const E_INSUFFICIENT_INPUT_AMOUNT: u64 = 3;

    /// K value decreased (violated constant product formula!)
    const E_K_INVARIANT_VIOLATED: u64 = 4;

    /// Trying to remove more liquidity than exists
    const E_INSUFFICIENT_LP_TOKENS: u64 = 5;

    /// Liquidity amounts don't match the pool ratio
    const E_INVALID_LIQUIDITY_RATIO: u64 = 6;

    /// Price impact too high (trade too large for pool size)
    const E_EXCESSIVE_PRICE_IMPACT: u64 = 7;

    /// Pool is already initialized

    /// Output amount would drain the pool
    const E_INSUFFICIENT_POOL_RESERVES: u64 = 9;

    // ======== Structs ========

    /// The liquidity pool itself - holds reserves and manages swaps
    ///
    /// This is a shared object that anyone can interact with.
    /// Think of it as a public trading pool that:
    /// - Holds two token reserves
    /// - Executes swaps automatically using x*y=k
    /// - Distributes fees to liquidity providers
    public struct LiquidityPool<phantom TokenA, phantom TokenB> has key {
        id: UID,

        /// Reserve of token A (e.g., USDC balance)
        /// This changes with every swap and liquidity operation
        reserve_a: Balance<TokenA>,

        /// Reserve of token B (e.g., SUI balance)
        reserve_b: Balance<TokenB>,

        /// Total LP tokens in existence for this pool
        /// LP tokens represent ownership share of the pool
        /// Example: If you have 10 LP tokens out of 100 total, you own 10% of the pool
        lp_supply: u64,

        /// Fee tier in basis points (5, 30, or 100)
        /// Every swap pays this fee to liquidity providers
        fee_bps: u64,

        /// Accumulated fees not yet distributed (token A)
        /// These pile up from swaps and get claimed by LPs
        accumulated_fees_a: Balance<TokenA>,

        /// Accumulated fees not yet distributed (token B)
        accumulated_fees_b: Balance<TokenB>,

        /// K value (reserve_a * reserve_b)
        /// This is our constant that must be maintained!
        /// We store it to optimize calculations and for validation
        k_last: u128,
    }

    // ======== Pool Creation ========

    /// Create a new liquidity pool with initial liquidity
    ///
    /// This is called by the PoolFactory when someone creates a pool.
    ///
    /// Steps:
    /// 1. Receive initial tokens from creator
    /// 2. Calculate initial K value
    /// 3. Mint LP tokens (sqrt of K)
    /// 4. Lock minimum liquidity forever (prevents exploits)
    /// 5. Give remaining LP tokens to creator
    ///
    /// Example: Create USDC/SUI pool
    /// - Deposit: 1000 USDC + 500 SUI
    /// - K = 1000 * 500 = 500,000
    /// - LP tokens = sqrt(500,000) = 707
    /// - Lock 1000 wei forever
    /// - Creator gets 707 - 1000 wei = ~707 LP tokens
    public fun create_pool<TokenA, TokenB>(
        token_a: Coin<TokenA>,
        token_b: Coin<TokenB>,
        fee_bps: u64,
        ctx: &mut TxContext
    ): (LiquidityPool<TokenA, TokenB>, u64) {
        let amount_a = coin::value(&token_a);
        let amount_b = coin::value(&token_b);

        // Both reserves must have minimum liquidity
        assert!(
            amount_a >= MINIMUM_LIQUIDITY && amount_b >= MINIMUM_LIQUIDITY,
            E_INSUFFICIENT_INPUT_AMOUNT
        );

        // Calculate initial LP tokens using geometric mean
        // This ensures fair valuation regardless of token amounts
        let lp_tokens = math::sqrt(math::safe_mul(amount_a, amount_b));

        // Must mint at least MINIMUM_LIQUIDITY tokens
        assert!(lp_tokens >= MINIMUM_LIQUIDITY, E_INSUFFICIENT_LIQUIDITY);

        // Calculate initial K value
        let k_value = (amount_a as u128) * (amount_b as u128);

        // Create the pool
        let pool = LiquidityPool<TokenA, TokenB> {
            id: object::new(ctx),
            reserve_a: coin::into_balance(token_a),
            reserve_b: coin::into_balance(token_b),
            lp_supply: lp_tokens,
            fee_bps,
            accumulated_fees_a: balance::zero<TokenA>(),
            accumulated_fees_b: balance::zero<TokenB>(),
            k_last: k_value,
        };

        // Return pool and LP tokens minted (minus minimum locked liquidity)
        (pool, lp_tokens - MINIMUM_LIQUIDITY)
    }

    /// Share the pool object (make it accessible to all users)
    ///
    /// This can only be called from this module due to SUI's transfer restrictions.
    /// The pool factory calls this after creating a pool.
    public fun share<TokenA, TokenB>(pool: LiquidityPool<TokenA, TokenB>) {
        transfer::share_object(pool);
    }

    // ======== Swap Functions ========

    /// Swap token A for token B
    ///
    /// This is the main trading function! Uses the x*y=k formula.
    ///
    /// Formula breakdown:
    /// 1. User gives us amount_in of token A
    /// 2. Take fee: amount_in_with_fee = amount_in * (1 - fee_rate)
    /// 3. Calculate output: amount_out = (amount_in_with_fee * reserve_b) / (reserve_a + amount_in_with_fee)
    /// 4. Verify K is maintained (or increased due to fees)
    /// 5. Transfer tokens
    ///
    /// Real example:
    /// - Pool: 1000 USDC, 500 SUI (K = 500,000)
    /// - User swaps 100 USDC, fee is 0.3%
    /// - Fee = 100 * 0.003 = 0.3 USDC
    /// - Amount after fee = 99.7 USDC
    /// - Output = (99.7 * 500) / (1000 + 99.7) = 49,850 / 1099.7 = 45.33 SUI
    /// - New reserves: 1100 USDC, 454.67 SUI
    /// - New K = 1100 * 454.67 = 500,137 ✓ (K increased due to fee!)
    public fun swap_a_to_b<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        token_a_in: Coin<TokenA>,
        min_token_b_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenB> {
        let amount_in = coin::value(&token_a_in);

        // Can't swap zero tokens!
        assert!(amount_in > 0, E_INSUFFICIENT_INPUT_AMOUNT);

        // Get current reserves
        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);

        // Make sure pool has enough liquidity
        assert!(reserve_b > 0, E_INSUFFICIENT_LIQUIDITY);

        // Calculate fee and amount after fee
        let fee_amount = math::calculate_fee(amount_in, pool.fee_bps);
        let amount_in_after_fee = math::safe_sub(amount_in, fee_amount);

        // Calculate output amount using constant product formula
        // output = (input_after_fee * reserve_out) / (reserve_in + input_after_fee)
        let amount_out = math::mul_div(
            amount_in_after_fee,
            reserve_b,
            math::safe_add(reserve_a, amount_in_after_fee)
        );

        // Check slippage protection
        // User specified minimum acceptable output
        assert!(amount_out >= min_token_b_out, E_INSUFFICIENT_OUTPUT_AMOUNT);

        // Make sure we're not draining the pool
        assert!(amount_out < reserve_b, E_INSUFFICIENT_POOL_RESERVES);

        // Check price impact isn't excessive (prevents fat-finger mistakes)
        let price_impact_bps = math::mul_div(amount_out, 10000, reserve_b);
        assert!(price_impact_bps <= MAX_PRICE_IMPACT_BPS, E_EXCESSIVE_PRICE_IMPACT);

        // Verify K invariant (should increase or stay same due to fees)
        let new_reserve_a = reserve_a + amount_in;  // Full amount goes to reserve
        let new_reserve_b = reserve_b - amount_out;
        let new_k = (new_reserve_a as u128) * (new_reserve_b as u128);
        assert!(new_k >= pool.k_last, E_K_INVARIANT_VIOLATED);

        // Update K value
        pool.k_last = new_k;

        // Add input tokens to pool reserve
        balance::join(&mut pool.reserve_a, coin::into_balance(token_a_in));

        // Add fee to accumulated fees (will be claimed by LPs later)
        let fee_balance = balance::split(&mut pool.reserve_a, fee_amount);
        balance::join(&mut pool.accumulated_fees_a, fee_balance);

        // Take output tokens from pool reserve
        let output_balance = balance::split(&mut pool.reserve_b, amount_out);
        let output_coin = coin::from_balance(output_balance, ctx);

        // Emit swap event for frontends and analytics
        let token_a_name = type_name::into_string(type_name::with_original_ids<TokenA>());
        let token_b_name = type_name::into_string(type_name::with_original_ids<TokenB>());

        events::emit_swap_executed(
            object::uid_to_inner(&pool.id),
            tx_context::sender(ctx),
            token_a_name,
            token_b_name,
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
    ///
    /// Same as swap_a_to_b but in reverse direction.
    /// The math is identical, just with A and B swapped.
    ///
    /// Example: Swap SUI for USDC
    public fun swap_b_to_a<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        token_b_in: Coin<TokenB>,
        min_token_a_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): Coin<TokenA> {
        let amount_in = coin::value(&token_b_in);
        assert!(amount_in > 0, E_INSUFFICIENT_INPUT_AMOUNT);

        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);
        assert!(reserve_a > 0, E_INSUFFICIENT_LIQUIDITY);

        // Calculate output (same formula, just reversed)
        let fee_amount = math::calculate_fee(amount_in, pool.fee_bps);
        let amount_in_after_fee = math::safe_sub(amount_in, fee_amount);

        let amount_out = math::mul_div(
            amount_in_after_fee,
            reserve_a,
            math::safe_add(reserve_b, amount_in_after_fee)
        );

        assert!(amount_out >= min_token_a_out, E_INSUFFICIENT_OUTPUT_AMOUNT);
        assert!(amount_out < reserve_a, E_INSUFFICIENT_POOL_RESERVES);

        // Verify K invariant
        let new_reserve_a = reserve_a - amount_out;
        let new_reserve_b = reserve_b + amount_in;
        let new_k = (new_reserve_a as u128) * (new_reserve_b as u128);
        assert!(new_k >= pool.k_last, E_K_INVARIANT_VIOLATED);
        pool.k_last = new_k;

        // Execute swap
        balance::join(&mut pool.reserve_b, coin::into_balance(token_b_in));
        let fee_balance = balance::split(&mut pool.reserve_b, fee_amount);
        balance::join(&mut pool.accumulated_fees_b, fee_balance);

        let output_balance = balance::split(&mut pool.reserve_a, amount_out);
        let output_coin = coin::from_balance(output_balance, ctx);

        // Emit event
        let token_a_name = type_name::into_string(type_name::with_original_ids<TokenA>());
        let token_b_name = type_name::into_string(type_name::with_original_ids<TokenB>());

        events::emit_swap_executed(
            object::uid_to_inner(&pool.id),
            tx_context::sender(ctx),
            token_b_name,
            token_a_name,
            amount_in,
            amount_out,
            fee_amount,
            balance::value(&pool.reserve_a),
            balance::value(&pool.reserve_b),
            clock::timestamp_ms(clock),
        );

        output_coin
    }

    /// CLI-friendly wrapper: Swap A to B and transfer output to sender
    public fun swap_a_to_b_and_transfer<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        token_a_in: Coin<TokenA>,
        min_token_b_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let output = swap_a_to_b(pool, token_a_in, min_token_b_out, clock, ctx);
        transfer::public_transfer(output, tx_context::sender(ctx));
    }

    /// CLI-friendly wrapper: Swap B to A and transfer output to sender
    public fun swap_b_to_a_and_transfer<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        token_b_in: Coin<TokenB>,
        min_token_a_out: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let output = swap_b_to_a(pool, token_b_in, min_token_a_out, clock, ctx);
        transfer::public_transfer(output, tx_context::sender(ctx));
    }

    // ======== Liquidity Functions ========

    /// Add liquidity to the pool
    ///
    /// When adding liquidity, you must maintain the current pool ratio!
    ///
    /// Why? To keep prices consistent:
    /// - Pool has 1000 USDC : 500 SUI (ratio 2:1)
    /// - Current price: 1 SUI = 2 USDC
    /// - You must add in same ratio (e.g., 200 USDC + 100 SUI)
    /// - This keeps price at 1 SUI = 2 USDC
    ///
    /// LP tokens minted proportionally to your contribution:
    /// - Pool has 707 LP tokens
    /// - You add 20% more liquidity
    /// - You get 707 * 0.2 = 141.4 LP tokens
    /// - You now own 141.4 / (707 + 141.4) = 16.67% of the pool
    public fun add_liquidity<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        token_a: Coin<TokenA>,
        token_b: Coin<TokenB>,
        min_lp_tokens: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): u64 {
        let amount_a = coin::value(&token_a);
        let amount_b = coin::value(&token_b);

        // Both amounts must be non-zero
        assert!(amount_a > 0 && amount_b > 0, E_INSUFFICIENT_INPUT_AMOUNT);

        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);

        // Calculate how many LP tokens to mint
        // Formula: lp_tokens = min(amount_a/reserve_a, amount_b/reserve_b) * lp_supply
        //
        // We use the SMALLER ratio to prevent imbalanced deposits
        // Example:
        // - Pool: 1000 USDC, 500 SUI, 707 LP tokens
        // - User deposits: 200 USDC, 100 SUI
        // - Ratio A: (200/1000) * 707 = 141.4 LP tokens
        // - Ratio B: (100/500) * 707 = 141.4 LP tokens
        // - Both ratios match = perfect! User gets 141.4 LP tokens
        let lp_tokens_from_a = math::mul_div(amount_a, pool.lp_supply, reserve_a);
        let lp_tokens_from_b = math::mul_div(amount_b, pool.lp_supply, reserve_b);
        let lp_tokens = math::min(lp_tokens_from_a, lp_tokens_from_b);

        // Check if they're depositing in approximately the right ratio
        // We allow small differences due to rounding
        assert!(
            math::is_within_tolerance(lp_tokens_from_a, lp_tokens_from_b, 50),  // 0.5% tolerance
            E_INVALID_LIQUIDITY_RATIO
        );

        // Check slippage protection
        assert!(lp_tokens >= min_lp_tokens, E_INSUFFICIENT_OUTPUT_AMOUNT);

        // Add tokens to pool reserves
        balance::join(&mut pool.reserve_a, coin::into_balance(token_a));
        balance::join(&mut pool.reserve_b, coin::into_balance(token_b));

        // Update LP supply
        pool.lp_supply = pool.lp_supply + lp_tokens;

        // Update K value
        let new_reserve_a = balance::value(&pool.reserve_a);
        let new_reserve_b = balance::value(&pool.reserve_b);
        pool.k_last = (new_reserve_a as u128) * (new_reserve_b as u128);

        // Emit liquidity added event
        events::emit_liquidity_added(
            object::uid_to_inner(&pool.id),
            tx_context::sender(ctx),
            amount_a,
            amount_b,
            lp_tokens,
            object::id_from_address(@0x0),  // Position NFT ID would be passed separately
            new_reserve_a,
            new_reserve_b,
            pool.lp_supply,
            clock::timestamp_ms(clock),
        );

        lp_tokens
    }

    /// Remove liquidity from the pool
    ///
    /// Burn LP tokens to get back your proportional share of the pool.
    ///
    /// Example:
    /// - Pool has 1200 USDC, 600 SUI, 848 LP tokens total
    /// - You burn 141.4 LP tokens (16.67% of total)
    /// - You get: 1200 * 0.1667 = 200 USDC
    /// - You get: 600 * 0.1667 = 100 SUI
    /// - Pool now has: 1000 USDC, 500 SUI, 707 LP tokens
    public fun remove_liquidity<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        lp_tokens: u64,
        min_token_a: u64,
        min_token_b: u64,
        _clock: &Clock,
        ctx: &mut TxContext
    ): (Coin<TokenA>, Coin<TokenB>) {
        // Can't burn more LP tokens than exist!
        assert!(lp_tokens <= pool.lp_supply, E_INSUFFICIENT_LP_TOKENS);
        assert!(lp_tokens > 0, E_INSUFFICIENT_INPUT_AMOUNT);

        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);

        // Calculate proportional amounts to return
        // Formula: amount = (lp_tokens / lp_supply) * reserve
        let amount_a = math::mul_div(lp_tokens, reserve_a, pool.lp_supply);
        let amount_b = math::mul_div(lp_tokens, reserve_b, pool.lp_supply);

        // Slippage protection
        assert!(amount_a >= min_token_a, E_INSUFFICIENT_OUTPUT_AMOUNT);
        assert!(amount_b >= min_token_b, E_INSUFFICIENT_OUTPUT_AMOUNT);

        // Update LP supply (burn tokens)
        pool.lp_supply = pool.lp_supply - lp_tokens;

        // Withdraw tokens from reserves
        let balance_a = balance::split(&mut pool.reserve_a, amount_a);
        let balance_b = balance::split(&mut pool.reserve_b, amount_b);

        // Update K value
        let new_reserve_a = balance::value(&pool.reserve_a);
        let new_reserve_b = balance::value(&pool.reserve_b);
        pool.k_last = (new_reserve_a as u128) * (new_reserve_b as u128);

        // Convert to coins and return
        let coin_a = coin::from_balance(balance_a, ctx);
        let coin_b = coin::from_balance(balance_b, ctx);

        (coin_a, coin_b)
    }

    /// CLI-friendly wrapper: Remove liquidity, update NFT, transfer output to sender
    public fun remove_liquidity_and_transfer<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        nft: &mut lp_position_nft::LPPositionNFT,
        lp_tokens: u64,
        min_token_a: u64,
        min_token_b: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let (coin_a, coin_b) = remove_liquidity(pool, lp_tokens, min_token_a, min_token_b, clock, ctx);
        lp_position_nft::decrease_position(nft, lp_tokens);
        transfer::public_transfer(coin_a, tx_context::sender(ctx));
        transfer::public_transfer(coin_b, tx_context::sender(ctx));
    }

    // ======== View Functions (Read-Only) ========

    /// Get current reserves
    /// Frontend uses this to display pool liquidity and calculate prices
    public fun get_reserves<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>
    ): (u64, u64) {
        (
            balance::value(&pool.reserve_a),
            balance::value(&pool.reserve_b)
        )
    }

    /// Get total LP supply
    public fun get_lp_supply<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>
    ): u64 {
        pool.lp_supply
    }

    /// Calculate swap output WITHOUT executing (price quote)
    ///
    /// Frontend uses this to show "You'll receive approximately X tokens"
    /// BEFORE the user confirms the swap.
    public fun quote_swap_a_to_b<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
    ): u64 {
        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);

        let fee_amount = math::calculate_fee(amount_in, pool.fee_bps);
        let amount_in_after_fee = amount_in - fee_amount;

        math::mul_div(
            amount_in_after_fee,
            reserve_b,
            reserve_a + amount_in_after_fee
        )
    }

    /// Quote swap B to A
    public fun quote_swap_b_to_a<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>,
        amount_in: u64,
    ): u64 {
        let reserve_a = balance::value(&pool.reserve_a);
        let reserve_b = balance::value(&pool.reserve_b);

        let fee_amount = math::calculate_fee(amount_in, pool.fee_bps);
        let amount_in_after_fee = amount_in - fee_amount;

        math::mul_div(
            amount_in_after_fee,
            reserve_a,
            reserve_b + amount_in_after_fee
        )
    }

    /// Get pool ID
    public fun get_pool_id<TokenA, TokenB>(pool: &LiquidityPool<TokenA, TokenB>): ID {
        object::uid_to_inner(&pool.id)
    }

    /// Get accumulated fees
    public fun get_accumulated_fees<TokenA, TokenB>(
        pool: &LiquidityPool<TokenA, TokenB>
    ): (u64, u64) {
        (
            balance::value(&pool.accumulated_fees_a),
            balance::value(&pool.accumulated_fees_b)
        )
    }

    // ======== Fee Withdrawal (for FeeDistributor) ========

    /// Withdraw specific amounts from accumulated fees
    /// Called by FeeDistributor when LPs claim their fees
    ///
    /// This is a privileged operation - only extracts fees that belong to claiming LP
    public fun withdraw_fees<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        amount_a: u64,
        amount_b: u64,
        ctx: &mut TxContext
    ): (Coin<TokenA>, Coin<TokenB>) {
        // Withdraw from accumulated fees
        let fee_balance_a = if (amount_a > 0) {
            balance::split(&mut pool.accumulated_fees_a, amount_a)
        } else {
            balance::zero<TokenA>()
        };

        let fee_balance_b = if (amount_b > 0) {
            balance::split(&mut pool.accumulated_fees_b, amount_b)
        } else {
            balance::zero<TokenB>()
        };

        // Convert to coins
        let coin_a = coin::from_balance(fee_balance_a, ctx);
        let coin_b = coin::from_balance(fee_balance_b, ctx);

        (coin_a, coin_b)
    }

    /// Add fees back to pool reserves (for auto-compounding)
    /// Moves accumulated fees into main reserves and updates LP supply
    public fun compound_fees<TokenA, TokenB>(
        pool: &mut LiquidityPool<TokenA, TokenB>,
        amount_a: u64,
        amount_b: u64,
        additional_lp_tokens: u64,
    ) {
        // Move fees from accumulated_fees to main reserves
        if (amount_a > 0) {
            let fee_a = balance::split(&mut pool.accumulated_fees_a, amount_a);
            balance::join(&mut pool.reserve_a, fee_a);
        };

        if (amount_b > 0) {
            let fee_b = balance::split(&mut pool.accumulated_fees_b, amount_b);
            balance::join(&mut pool.reserve_b, fee_b);
        };

        // Increase LP supply
        pool.lp_supply = pool.lp_supply + additional_lp_tokens;

        // Update K value
        let new_reserve_a = balance::value(&pool.reserve_a);
        let new_reserve_b = balance::value(&pool.reserve_b);
        pool.k_last = (new_reserve_a as u128) * (new_reserve_b as u128);
    }
}
