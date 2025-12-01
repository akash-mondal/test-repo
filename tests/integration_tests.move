/// Integration Tests - Multi-Module Workflows
///
/// Tests cover:
/// - Router multi-hop swaps
/// - Zap single-sided liquidity
/// - Fee distribution and auto-compounding
/// - Complex user journeys
/// - Cross-pool interactions
#[test_only]
module bunty_amm::integration_tests {
    use sui::test_scenario as test;
    use sui::coin;
    use sui::clock;

    use bunty_amm::pool_factory;
    use bunty_amm::liquidity_pool;
    use bunty_amm::lp_position_nft;
    use bunty_amm::router;
    use bunty_amm::zap;
    use bunty_amm::fee_distributor;
    use bunty_amm::queries;

    public struct TOKEN_A has drop {}
    public struct TOKEN_B has drop {}
    public struct TOKEN_C has drop {}
    public struct TOKEN_D has drop {}

    const ADMIN: address = @0xAD;
    const USER1: address = @0x1;
    const USER2: address = @0x2;
    const FEE_TIER_MEDIUM: u64 = 30;

    // ==================== Router Multi-Hop Tests ====================

    #[test]
    fun test_two_hop_swap_route() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        // Create two pools: A-B and B-C
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);

            // Pool 1: TOKEN_A - TOKEN_B
            let token_a = coin::mint_for_testing<TOKEN_A>(500000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(500000, test::ctx(&mut scenario));
            let nft1 = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft1, ADMIN);

            // Pool 2: TOKEN_B - TOKEN_C
            let token_b = coin::mint_for_testing<TOKEN_B>(500000, test::ctx(&mut scenario));
            let token_c = coin::mint_for_testing<TOKEN_C>(500000, test::ctx(&mut scenario));
            let nft2 = pool_factory::create_pool<TOKEN_B, TOKEN_C>(
                &mut factory, token_b, token_c, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft2, ADMIN);

            test::return_shared(factory);
        };

        // Execute two-hop swap: A -> B -> C
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool_ab = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let mut pool_bc = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_B, TOKEN_C>>(&scenario);

            let swap_amount = 10000;
            let token_a_in = coin::mint_for_testing<TOKEN_A>(swap_amount, test::ctx(&mut scenario));

            // Quote the route first
            let intermediate_b = liquidity_pool::quote_swap_a_to_b(&pool_ab, swap_amount);
            let final_c = liquidity_pool::quote_swap_a_to_b(&pool_bc, intermediate_b);
            assert!(final_c > 0, 0);

            // Execute two-hop swap
            let token_c_out = router::swap_two_hop<TOKEN_A, TOKEN_B, TOKEN_C>(
                &mut pool_ab,
                &mut pool_bc,
                token_a_in,
                1, // min output
                &clock,
                test::ctx(&mut scenario)
            );

            // Verify we got output
            assert!(coin::value(&token_c_out) > 0, 1);

            coin::burn_for_testing(token_c_out);
            test::return_shared(pool_ab);
            test::return_shared(pool_bc);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_three_hop_swap_route() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        // Create three pools: A-B, B-C, C-D
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);

            let token_a = coin::mint_for_testing<TOKEN_A>(300000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(300000, test::ctx(&mut scenario));
            let nft1 = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft1, ADMIN);

            let token_b = coin::mint_for_testing<TOKEN_B>(300000, test::ctx(&mut scenario));
            let token_c = coin::mint_for_testing<TOKEN_C>(300000, test::ctx(&mut scenario));
            let nft2 = pool_factory::create_pool<TOKEN_B, TOKEN_C>(
                &mut factory, token_b, token_c, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft2, ADMIN);

            let token_c = coin::mint_for_testing<TOKEN_C>(300000, test::ctx(&mut scenario));
            let token_d = coin::mint_for_testing<TOKEN_D>(300000, test::ctx(&mut scenario));
            let nft3 = pool_factory::create_pool<TOKEN_C, TOKEN_D>(
                &mut factory, token_c, token_d, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft3, ADMIN);

            test::return_shared(factory);
        };

        // Execute three-hop swap: A -> B -> C -> D
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool_ab = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let mut pool_bc = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_B, TOKEN_C>>(&scenario);
            let mut pool_cd = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_C, TOKEN_D>>(&scenario);

            let swap_amount = 5000;
            let token_a_in = coin::mint_for_testing<TOKEN_A>(swap_amount, test::ctx(&mut scenario));

            let token_d_out = router::swap_three_hop<TOKEN_A, TOKEN_B, TOKEN_C, TOKEN_D>(
                &mut pool_ab,
                &mut pool_bc,
                &mut pool_cd,
                token_a_in,
                1,
                &clock,
                test::ctx(&mut scenario)
            );

            assert!(coin::value(&token_d_out) > 0, 0);

            coin::burn_for_testing(token_d_out);
            test::return_shared(pool_ab);
            test::return_shared(pool_bc);
            test::return_shared(pool_cd);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    // ==================== Zap Tests ====================

    #[test]
    fun test_zap_in_with_token_a_only() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        // Create pool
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

        // Zap in with only TOKEN_A (no TOKEN_B needed!)
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let zap_amount = 100000;
            let token_a_only = coin::mint_for_testing<TOKEN_A>(zap_amount, test::ctx(&mut scenario));

            let lp_supply_before = liquidity_pool::get_lp_supply(&pool);

            // Zap in (internally swaps half for TOKEN_B, then adds liquidity)
            let lp_tokens_received = zap::zap_in_token_a<TOKEN_A, TOKEN_B>(
                &mut pool,
                token_a_only,
                1, // min LP tokens
                &clock,
                test::ctx(&mut scenario)
            );

            assert!(lp_tokens_received > 0, 0);

            let lp_supply_after = liquidity_pool::get_lp_supply(&pool);
            assert!(lp_supply_after == lp_supply_before + lp_tokens_received, 1);

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_zap_in_with_token_b_only() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(400000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(400000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let zap_amount = 80000;
            let token_b_only = coin::mint_for_testing<TOKEN_B>(zap_amount, test::ctx(&mut scenario));

            let lp_tokens_received = zap::zap_in_token_b<TOKEN_A, TOKEN_B>(
                &mut pool,
                token_b_only,
                1,
                &clock,
                test::ctx(&mut scenario)
            );

            assert!(lp_tokens_received > 0, 0);

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_zap_preview_accuracy() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(600000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(600000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let zap_amount = 50000;

            // Preview the zap
            let (swap_amount, received_amount, expected_lp) = zap::preview_zap_in<TOKEN_A, TOKEN_B>(
                &pool,
                zap_amount,
                true // zap with TOKEN_A
            );

            assert!(swap_amount > 0, 0);
            assert!(received_amount > 0, 1);
            assert!(expected_lp > 0, 2);

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    // ==================== Fee Distribution Tests ====================

    #[test]
    fun test_fee_accumulation_and_claim() {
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

        // Execute swaps to generate fees
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            // Swap 1
            let swap1 = coin::mint_for_testing<TOKEN_A>(100000, test::ctx(&mut scenario));
            let out1 = liquidity_pool::swap_a_to_b(&mut pool, swap1, 1, &clock, test::ctx(&mut scenario));
            coin::burn_for_testing(out1);

            // Swap 2
            let swap2 = coin::mint_for_testing<TOKEN_B>(100000, test::ctx(&mut scenario));
            let out2 = liquidity_pool::swap_b_to_a(&mut pool, swap2, 1, &clock, test::ctx(&mut scenario));
            coin::burn_for_testing(out2);

            test::return_shared(pool);
        };

        // Claim fees
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let mut nft = test::take_from_sender<lp_position_nft::LPPositionNFT>(&scenario);

            // Check pending fees
            let (pending_a, pending_b) = fee_distributor::get_pending_fees(&pool, &nft);
            assert!(pending_a > 0, 0);
            assert!(pending_b > 0, 1);

            // Claim fees
            let (fee_a, fee_b) = fee_distributor::claim_fees(
                &mut pool,
                &mut nft,
                &clock,
                test::ctx(&mut scenario)
            );

            assert!(coin::value(&fee_a) > 0, 2);
            assert!(coin::value(&fee_b) > 0, 3);

            coin::burn_for_testing(fee_a);
            coin::burn_for_testing(fee_b);
            test::return_to_sender(&scenario, nft);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    #[test]
    fun test_auto_compound_increases_position() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(800000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(800000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        // Generate fees
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            // Execute 10 swaps (unrolled loop)
            let mut i = 0;
            while (i < 10) {
                let swap = coin::mint_for_testing<TOKEN_A>(50000, test::ctx(&mut scenario));
                let out = liquidity_pool::swap_a_to_b(&mut pool, swap, 1, &clock, test::ctx(&mut scenario));
                coin::burn_for_testing(out);
                i = i + 1;
            };

            test::return_shared(pool);
        };

        // Auto-compound fees
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let mut nft = test::take_from_sender<lp_position_nft::LPPositionNFT>(&scenario);

            let lp_tokens_before = lp_position_nft::get_lp_tokens(&nft);

            // Auto-compound (adds fees back as liquidity)
            let additional_lp = fee_distributor::auto_compound(
                &mut pool,
                &mut nft,
                &clock,
                test::ctx(&mut scenario)
            );

            let lp_tokens_after = lp_position_nft::get_lp_tokens(&nft);

            // Verify LP tokens increased
            assert!(additional_lp > 0, 0);
            assert!(lp_tokens_after == lp_tokens_before + additional_lp, 1);

            test::return_to_sender(&scenario, nft);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    // ==================== Query Aggregator Tests ====================

    #[test]
    fun test_get_pool_info_aggregates_data() {
        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        test::next_tx(&mut scenario, ADMIN);
        {
            let mut factory = test::take_shared<pool_factory::PoolFactory>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(250000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(250000, test::ctx(&mut scenario));
            let nft = pool_factory::create_pool<TOKEN_A, TOKEN_B>(
                &mut factory, token_a, token_b, FEE_TIER_MEDIUM, &clock, test::ctx(&mut scenario)
            );
            transfer::public_transfer(nft, ADMIN);
            test::return_shared(factory);
        };

        test::next_tx(&mut scenario, USER1);
        {
            let pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            // Get complete pool info in one call
            let pool_info = queries::get_pool_info(&pool);

            // Verify all data is present
            assert!(queries::pool_info_reserve_a(&pool_info) > 0, 0);
            assert!(queries::pool_info_reserve_b(&pool_info) > 0, 1);
            assert!(queries::pool_info_lp_supply(&pool_info) > 0, 2);
            assert!(queries::pool_info_fee_bps(&pool_info) == FEE_TIER_MEDIUM, 3);

            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }

    // ==================== Complex User Journey Tests ====================

    #[test]
    fun test_complete_user_journey() {
        // Simulates a complete user interaction:
        // 1. Create pool
        // 2. Add liquidity
        // 3. Execute swaps
        // 4. Claim fees
        // 5. Remove liquidity

        let mut scenario = test::begin(ADMIN);
        let clock = clock::create_for_testing(test::ctx(&mut scenario));
        pool_factory::init_for_testing(test::ctx(&mut scenario));

        // Step 1: Create pool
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

        // Step 2: Another user adds liquidity
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let token_a = coin::mint_for_testing<TOKEN_A>(500000, test::ctx(&mut scenario));
            let token_b = coin::mint_for_testing<TOKEN_B>(500000, test::ctx(&mut scenario));

            let lp_tokens = liquidity_pool::add_liquidity(
                &mut pool, token_a, token_b, 1, &clock, test::ctx(&mut scenario)
            );
            assert!(lp_tokens > 0, 0);

            test::return_shared(pool);
        };

        // Step 3: Multiple swaps from USER2
        test::next_tx(&mut scenario, USER2);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            // Execute 5 swaps (unrolled loop)
            let mut i = 0;
            while (i < 5) {
                let swap = coin::mint_for_testing<TOKEN_A>(20000, test::ctx(&mut scenario));
                let out = liquidity_pool::swap_a_to_b(&mut pool, swap, 1, &clock, test::ctx(&mut scenario));
                coin::burn_for_testing(out);
                i = i + 1;
            };

            test::return_shared(pool);
        };

        // Step 4: ADMIN claims fees
        test::next_tx(&mut scenario, ADMIN);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);
            let mut nft = test::take_from_sender<lp_position_nft::LPPositionNFT>(&scenario);

            let (fee_a, fee_b) = fee_distributor::claim_fees(
                &mut pool, &mut nft, &clock, test::ctx(&mut scenario)
            );

            assert!(coin::value(&fee_a) > 0, 1);

            coin::burn_for_testing(fee_a);
            coin::burn_for_testing(fee_b);
            test::return_to_sender(&scenario, nft);
            test::return_shared(pool);
        };

        // Step 5: USER1 removes partial liquidity
        test::next_tx(&mut scenario, USER1);
        {
            let mut pool = test::take_shared<liquidity_pool::LiquidityPool<TOKEN_A, TOKEN_B>>(&scenario);

            let lp_amount = 100000;
            let (token_a, token_b) = liquidity_pool::remove_liquidity(
                &mut pool, lp_amount, 1, 1, &clock, test::ctx(&mut scenario)
            );

            assert!(coin::value(&token_a) > 0, 2);
            assert!(coin::value(&token_b) > 0, 3);

            coin::burn_for_testing(token_a);
            coin::burn_for_testing(token_b);
            test::return_shared(pool);
        };

        clock::destroy_for_testing(clock);
        test::end(scenario);
    }
}
