/// Comprehensive Pool Tests - Senior Level
///
/// Tests cover:
/// - Pool creation with various parameters
/// - Liquidity addition/removal edge cases
/// - Swap mechanics and invariants
/// - Fee calculations
/// - K-invariant preservation
/// - Minimum liquidity lock
#[test_only]
module bunty_amm::pool_tests {
    use sui::test_scenario as test;
    use sui::coin::{Self};
    use sui::clock;

    use bunty_amm::pool_factory;
    use bunty_amm::liquidity_pool;
    use bunty_amm::lp_position_nft;
    use bunty_amm::math;

    /// Test coins
    public struct TOKEN_A has drop {}
    public struct TOKEN_B has drop {}
    public struct TOKEN_C has drop {}

    const ADMIN: address = @0xAD;
    const USER1: address = @0x1;

    const FEE_TIER_LOW: u64 = 5;
    const FEE_TIER_MEDIUM: u64 = 30;
    const FEE_TIER_HIGH: u64 = 100;
    const MINIMUM_LIQUIDITY: u64 = 1000;

    // ==================== Pool Creation Tests ====================

    #[test]
    fun test_pool_creation_all_fee_tiers() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);

            // Test low fee tier (0.05%)
            let token_a = coin::mint_for_testing<TOKEN_A>(100000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(100000, test::ctx(&mut scenario));
            let nft1 = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_LOW, &clock, test::ctx(&mut scenario)
            );
            assert!(pool_factory::pool_exists<TOKEN_A, TOKEN_B>(&factory, FEE_TIER_LOW), 0);
            transfer::public_transfer(nft1, ADMIN);

            // Test medium fee tier (0.3%)
            let token_a = coin::mint_for_testing<TOKEN_A>(100000, test::ctx(&mut scenario));
            let token_c = coin::mint_for_testing<TOKEN_C>(100000, test::ctx(&mut scenario));
            let nft2 = pool_factory::create_pool<TOKEN_A, TOKEN_C>(
                &mut factory, token_a, token_c, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            assert!(pool_factory::pool_exists<TOKEN_A, TOKEN_C>(&factory, FEE_TIER_MEDIUM), 1);
            transfer::public_transfer(nft2, ADMIN);

            // Test high fee tier (1.0%)
            let token_b = coin::mint_for_testing<TOKEN_B>(100000, test::ctx(&mut scenario));
            let token_c = coin::mint_for_testing<TOKEN_C>(100000, test::ctx(&mut scenario));
            let nft3 = pool_factory::create_pool<TOKEN_B, TOKEN_C>(
                &mut factory, token_b, token_c, FEE_TIER_HIGH, &clock, test::ctx(&mut scenario)
            );
            assert!(pool_factory::pool_exists<TOKEN_B, TOKEN_C>(&factory, FEE_TIER_HIGH), 2);
            transfer::public_transfer(nft3, ADMIN);

            assert!(pool_factory::total_pools(&factory) == 3, 3);
            test::return_shared(factory);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    #[expected_failure(abort_code = 1)] // E_POOL_ALREADY_EXISTS
    fun test_duplicate_pool_creation_fails() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);

            // Create first pool
            let token_a = coin::mint_for_testing<TOKEN_A>(50000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(50000, test::ctx(&mut scenario));
            let nft1 = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft1, ADMIN);

            // Try to create duplicate (should fail)
            let token_a = coin::mint_for_testing<TOKEN_A>(50000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(50000, test::ctx(&mut scenario));
            let nft2 = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft2, ADMIN);

            test::return_shared(factory);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    #[expected_failure(abort_code = 3)] // E_INSUFFICIENT_INITIAL_LIQUIDITY
    fun test_insufficient_liquidity_fails() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);

            // Amounts below MINIMUM_LIQUIDITY (1000)
            let token_a = coin::mint_for_testing<TOKEN_A>(500, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(500, test::ctx(&mut scenario));

            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);

            test::return_shared(factory);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    // ==================== Swap Tests ====================

    #[test]
    fun test_swap_preserves_k_invariant() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        // Create pool
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(1000000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(1000000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        // Execute multiple swaps and verify K increases (due to fees)
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let (initial_a, initial_b) = liquidity_pool::get_reserves(&pool);
            let initial_k = (initial_a as u128) * (initial_b as u128);

            // Swap 1: A -> B
            let swap_in = coin::mint_for_testing<TOKEN_A>(10000, test::ctx(&mut scenario));
            let swap_out = liquidity_pool::swap_a_to_b(&mut pool, swap_in, 1, &clock, test::ctx(&mut scenario));
            coin::burn_for_testing(swap_out);

            let (mid_a, mid_b) = liquidity_pool::get_reserves(&pool);
            let mid_k = (mid_a as u128) * (mid_b as u128);
            assert!(mid_k > initial_k, 0); // K should increase due to fees

            // Swap 2: B -> A
            let swap_in = coin::mint_for_testing<TOKEN_B>(10000, test::ctx(&mut scenario));
            let swap_out = liquidity_pool::swap_b_to_a(&mut pool, swap_in, 1, &clock, test::ctx(&mut scenario));
            coin::burn_for_testing(swap_out);

            let (final_a, final_b) = liquidity_pool::get_reserves(&pool);
            let final_k = (final_a as u128) * (final_b as u128);
            assert!(final_k > mid_k, 1); // K should keep increasing

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_swap_quote_accuracy() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(500000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(500000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let swap_amount = 10000;

            // Get quote
            let quoted_output = liquidity_pool::quote_swap_a_to_b(&pool, swap_amount);

            // Execute actual swap
            let swap_in = coin::mint_for_testing<TOKEN_A>(swap_amount, test::ctx(&mut scenario));
            let swap_out = liquidity_pool::swap_a_to_b(&mut pool, swap_in, 1, &clock, test::ctx(&mut scenario));
            let actual_output = coin::value(&swap_out);

            // Quote should match actual output exactly
            assert!(quoted_output == actual_output, 0);

            coin::burn_for_testing(swap_out);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    #[expected_failure(abort_code = 4)] // E_INSUFFICIENT_OUTPUT_AMOUNT
    fun test_swap_slippage_protection_enforced() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(100000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(100000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let swap_in = coin::mint_for_testing<TOKEN_A>(1000, test::ctx(&mut scenario));

            // Set min_output impossibly high (should fail)
            let swap_out = liquidity_pool::swap_a_to_b(
                &mut pool,
                swap_in,
                999999999, // Unrealistic minimum
                &clock,
                test::ctx(&mut scenario)
            );

            coin::burn_for_testing(swap_out);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_swap_fee_calculation() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(1000000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(1000000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let swap_amount = 100000;
            let expected_fee = math::calculate_fee(swap_amount, FEE_TIER_MEDIUM);
            // 0.3% of 100000 = 300
            assert!(expected_fee == 300, 0);

            let (fees_a_before, _fees_b_before) = liquidity_pool::get_accumulated_fees(&pool);

            let swap_in = coin::mint_for_testing<TOKEN_A>(swap_amount, test::ctx(&mut scenario));
            let swap_out = liquidity_pool::swap_a_to_b(&mut pool, swap_in, 1, &clock, test::ctx(&mut scenario));
            coin::burn_for_testing(swap_out);

            let (fees_a_after, _fees_b_after) = liquidity_pool::get_accumulated_fees(&pool);

            // Verify fee was collected
            assert!(fees_a_after == fees_a_before + expected_fee, 1);

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    // ==================== Liquidity Tests ====================

    #[test]
    fun test_add_liquidity_proportional() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        // Create initial pool
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(100000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(100000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        // Add more liquidity
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let (reserve_a, _reserve_b) = liquidity_pool::get_reserves(&pool);
            let lp_supply_before = liquidity_pool::get_lp_supply(&pool);

            // Add liquidity in same proportion
            let add_amount_a = 50000;
            let add_amount_b = 50000;

            let token_a = coin::mint_for_testing<TOKEN_A>(add_amount_a, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(add_amount_b, test::ctx(&mut scenario));

            let lp_tokens_minted = liquidity_pool::add_liquidity(
                &mut pool, token_a, token_b, 1, &clock, test::ctx(&mut scenario)
            );

            let lp_supply_after = liquidity_pool::get_lp_supply(&pool);

            // Verify LP tokens increase proportionally
            // lp_minted = min(amount_a * lp_supply / reserve_a, amount_b * lp_supply / reserve_b)
            let expected_lp = math::mul_div(add_amount_a, lp_supply_before, reserve_a);
            assert!(lp_tokens_minted == expected_lp, 0);
            assert!(lp_supply_after == lp_supply_before + lp_tokens_minted, 1);

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_remove_liquidity_burns_lp_tokens() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(200000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(200000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let nft = test::take_from_sender<lp_position_nft::LPPositionNFT>(&scenario);

            let lp_supply_before = liquidity_pool::get_lp_supply(&pool);
            let lp_tokens = lp_position_nft::get_lp_tokens(&nft);
            let burn_amount = lp_tokens / 4; // Remove 25%

            let (token_a, token_b) = liquidity_pool::remove_liquidity(
                &mut pool, burn_amount, 1, 1, &clock, test::ctx(&mut scenario)
            );

            let lp_supply_after = liquidity_pool::get_lp_supply(&pool);

            // Verify LP supply decreased
            assert!(lp_supply_after == lp_supply_before - burn_amount, 0);

            coin::burn_for_testing(token_a);
            coin::burn_for_testing(token_b);
            test::return_to_sender(&scenario, nft);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    #[expected_failure(abort_code = 1)] // E_INSUFFICIENT_LP_TOKENS
    fun test_remove_more_liquidity_than_available_fails() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(100000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(100000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let lp_supply = liquidity_pool::get_lp_supply(&pool);

            // Try to burn more than total supply
            let (token_a, token_b) = liquidity_pool::remove_liquidity(
                &mut pool, lp_supply + 1, 1, 1, &clock, test::ctx(&mut scenario)
            );

            coin::burn_for_testing(token_a);
            coin::burn_for_testing(token_b);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    // ==================== Edge Case Tests ====================

    #[test]
    fun test_minimum_liquidity_locked_forever() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(50000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(50000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, ADMIN);
        {
            let pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let nft = test::take_from_sender<lp_position_nft::LPPositionNFT>(&scenario);

            let lp_supply = liquidity_pool::get_lp_supply(&pool);
            let user_lp_tokens = lp_position_nft::get_lp_tokens(&nft);

            // Total LP supply should be user tokens + minimum liquidity
            assert!(lp_supply == user_lp_tokens + MINIMUM_LIQUIDITY, 0);

            test::return_to_sender(&scenario, nft);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_large_imbalanced_add_liquidity() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            // Create pool with 2:1 ratio
            let token_a = coin::mint_for_testing<TOKEN_A>(200000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(100000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            // Try to add with wrong ratio (pool uses optimal ratio automatically)
            let token_a = coin::mint_for_testing<TOKEN_A>(50000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(50000, test::ctx(&mut scenario)); // Wrong ratio

            let lp_tokens = liquidity_pool::add_liquidity(
                &mut pool, token_a, token_b, 1, &clock, test::ctx(&mut scenario)
            );

            // Should mint LP tokens based on constraining asset (Token B)
            assert!(lp_tokens > 0, 0);

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }
}
