/// Basic Test Suite for Hitakshi AMM
///
/// This test suite covers core functionality with simple integration tests.
#[test_only]
module bunty_amm::basic_tests {
    use sui::test_scenario as test;
    use sui::coin;
    use sui::clock;

    use bunty_amm::pool_factory;
    use bunty_amm::liquidity_pool;
    use bunty_amm::lp_position_nft;
    use bunty_amm::math;

    /// Test coin types
    public struct USDC has drop {}
    public struct EURC has drop {}

    const ADMIN: address = @0xAD;
    const FEE_TIER_MEDIUM: u64 = 30;

    #[test]
    fun test_pool_creation() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));

        // Initialize factory
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);

            // Create coins
            let usdc = coin::mint_for_testing<USDC>(10000, test::ctx(&mut scenario));
            let eurc = coin::mint_for_testing<EURC>(10000, test::ctx(&mut scenario));

            // Create pool
            let nft = pool_factory::create_pool<USDC, EURC>(
                &mut factory,
                usdc,
                eurc,
                FEE_TIER_MEDIUM,
                &clock,
                test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);

            // Verify pool exists
            assert!(pool_factory::pool_exists<USDC, EURC>(&factory, FEE_TIER_MEDIUM), 0);
            assert!(pool_factory::total_pools(&factory) == 1, 1);

            test::return_shared(factory);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_swap() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));

        // Setup: Create pool
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let usdc = coin::mint_for_testing<USDC>(100000, test::ctx(&mut scenario));
            let eurc = coin::mint_for_testing<EURC>(100000, test::ctx(&mut scenario));

            let nft = pool_factory::create_pool<USDC, EURC>(
                &mut factory,
                usdc,
                eurc,
                FEE_TIER_MEDIUM,
                &clock,
                test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);

            test::return_shared(factory);
        };

        // Test: Execute swap
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<USDC, EURC>>(&scenario);

            let swap_amount = 1000;
            let usdc_in = coin::mint_for_testing<USDC>(swap_amount, test::ctx(&mut scenario));

            // Get expected output
            let expected_out = liquidity_pool::quote_swap_a_to_b(&pool, swap_amount);
            assert!(expected_out > 0, 2);

            // Execute swap
            let eurc_out = liquidity_pool::swap_a_to_b<USDC, EURC>(
                &mut pool,
                usdc_in,
                1,  // min output
                &clock,
                test::ctx(&mut scenario)
            );

            assert!(coin::value(&eurc_out) > 0, 3);

            // Cleanup
            coin::burn_for_testing(eurc_out);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_math_functions() {
        // Test mul_div
        assert!(math::mul_div(10, 20, 5) == 40, 0);
        assert!(math::mul_div(1000, 500000, 1001000) == 499, 1);

        // Test sqrt
        assert!(math::sqrt(0) == 0, 2);
        assert!(math::sqrt(1) == 1, 3);
        assert!(math::sqrt(4) == 2, 4);
        assert!(math::sqrt(100) == 10, 5);

        // Test safe_add
        assert!(math::safe_add(100, 200) == 300, 6);

        // Test safe_sub
        assert!(math::safe_sub(200, 100) == 100, 7);

        // Test calculate_fee
        assert!(math::calculate_fee(1000, 30) == 3, 8);  // 0.3% of 1000

        // Test min/max
        assert!(math::min(10, 20) == 10, 9);
        assert!(math::max(10, 20) == 20, 10);
    }

    #[test]
    fun test_nft_creation() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));

        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let usdc = coin::mint_for_testing<USDC>(50000, test::ctx(&mut scenario));
            let eurc = coin::mint_for_testing<EURC>(50000, test::ctx(&mut scenario));

            let nft = pool_factory::create_pool<USDC, EURC>(
                &mut factory,
                usdc,
                eurc,
                FEE_TIER_MEDIUM,
                &clock,
                test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);

            test::return_shared(factory);
        };

        // Verify NFT was created
        test::next_tx(&mut scenario, ADMIN);
        {
            let nft = test::take_from_sender<lp_position_nft::LPPositionNFT>(&scenario);

            // Verify NFT has LP tokens
            assert!(lp_position_nft::get_lp_tokens(&nft) > 0, 11);

            test::return_to_sender(&scenario, nft);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    #[expected_failure]
    fun test_insufficient_liquidity_fails() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));

        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);

            // Try with very small amounts (should fail)
            let usdc = coin::mint_for_testing<USDC>(100, test::ctx(&mut scenario));
            let eurc = coin::mint_for_testing<EURC>(100, test::ctx(&mut scenario));

            let nft = pool_factory::create_pool<USDC, EURC>(
                &mut factory,
                usdc,
                eurc,
                FEE_TIER_MEDIUM,
                &clock,
                test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);

            test::return_shared(factory);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }
}
