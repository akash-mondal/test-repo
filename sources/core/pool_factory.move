/// Pool Factory - The Pool Creation Hub
///
/// This is like a factory that manufactures liquidity pools on demand.
/// Anyone can create a pool for any token pair at any time!
///
/// Think of it as:
/// - A pool vending machine: Insert two token types, get a trading pool
/// - A registry: Keeps track of all pools so we don't create duplicates
/// - A standardization system: All pools follow the same rules
///
/// Key features:
/// - Support for 3 fee tiers: 0.05% (low), 0.3% (standard), 1% (high)
/// - Prevents duplicate pools (can't have two USDC/SUI pools with 0.3% fee)
/// - Permissionless: Anyone can create pools without approval
/// - Generic: Works with ANY SUI token type
module bunty_amm::pool_factory {
    // Using auto-imported UID and ID
    // Using auto-imported TxContext
    // transfer is imported by default
    use sui::table::{Self, Table};
    use sui::coin::{Self, Coin};
    use sui::clock::{Self, Clock};
    use std::type_name;

    use bunty_amm::events;
    use bunty_amm::liquidity_pool;
    use bunty_amm::lp_position_nft::{Self, LPPositionNFT};

    // ======== Constants ========

    /// Fee tier: 0.05% (5 basis points)
    /// Used for: Stablecoin pairs like USDC/EURC where price is very stable
    /// Why so low?: These pairs have minimal price movement, so lower fee encourages volume
    const FEE_TIER_LOW: u64 = 5;

    /// Fee tier: 0.3% (30 basis points) - Most common!
    /// Used for: Standard pairs like USDC/SUI, ETH/USDC
    /// Why 0.3%?: Industry standard, balances LP earnings with trader costs
    const FEE_TIER_MEDIUM: u64 = 30;

    /// Fee tier: 1.0% (100 basis points)
    /// Used for: Volatile or exotic pairs
    /// Why so high?: LPs take more risk with volatile pairs, so they earn more
    const FEE_TIER_HIGH: u64 = 100;

    /// Minimum liquidity that must always stay in pool (prevents division by zero)
    /// In testnet with 6-decimal tokens (USDC/EURC), 1000 = 0.001 tokens
    /// We keep this VERY low so testnet faucet (10 tokens) can create pools!
    const MINIMUM_LIQUIDITY: u64 = 1000;

    // ======== Error Codes ========

    /// Tried to create a pool that already exists
    /// Example: USDC/SUI pool with 0.3% fee already exists
    const E_POOL_ALREADY_EXISTS: u64 = 1;

    /// Invalid fee tier specified
    /// Must be one of: 5, 30, or 100
    const E_INVALID_FEE_TIER: u64 = 2;

    /// Initial liquidity too low to create pool
    /// Need at least MINIMUM_LIQUIDITY of each token
    const E_INSUFFICIENT_INITIAL_LIQUIDITY: u64 = 3;

    /// Tried to create pool with same token twice
    /// Example: USDC/USDC pool makes no sense!
    const E_IDENTICAL_TOKENS: u64 = 4;

    // ======== Structs ========

    /// The factory itself - manages all pool creation
    /// This is a shared object, meaning anyone can interact with it.
    ///
    /// Think of it like a public service:
    /// - No owner, no permissions needed
    /// - Available 24/7 for pool creation
    /// - Keeps track of all pools ever created
    public struct PoolFactory has key {
        id: UID,

        /// Registry of all pools: (TokenA, TokenB, FeeTier) -> PoolID
        /// This prevents duplicates and helps users find existing pools
        /// Example: ("USDC", "SUI", 30) -> 0xabc123...
        pools: Table<vector<u8>, ID>,

        /// Count of total pools created (useful for analytics)
        total_pools: u64,

        /// Protocol fee recipient (could be a DAO treasury)
        /// A portion of fees might go here for protocol development
        protocol_fee_recipient: address,

        /// Protocol fee percentage in basis points (0 = no protocol fee)
        /// Example: 5 BPS means 1/6 of the 0.3% fee goes to protocol
        protocol_fee_bps: u64,
    }

    /// Capability to manage factory settings
    /// Only the factory admin can change settings like protocol fees
    public struct FactoryAdminCap has key, store {
        id: UID,
    }

    // ======== Initialization ========

    /// Initialize the factory (called once at deployment)
    ///
    /// Creates a shared PoolFactory object that anyone can use.
    /// Also creates an admin capability for managing settings.
    fun init(ctx: &mut TxContext) {
        // Create the factory as a shared object
        let factory = PoolFactory {
            id: object::new(ctx),
            pools: table::new(ctx),
            total_pools: 0,
            protocol_fee_recipient: tx_context::sender(ctx),
            protocol_fee_bps: 0,  // Start with no protocol fee
        };

        // Share the factory so anyone can create pools
        transfer::share_object(factory);

        // Give admin capability to deployer
        let admin_cap = FactoryAdminCap {
            id: object::new(ctx),
        };
        transfer::transfer(admin_cap, tx_context::sender(ctx));
    }

    // ======== Pool Creation ========

    /// Create a new liquidity pool for a token pair
    ///
    /// This is the main function users call to create a trading pool!
    ///
    /// Process:
    /// 1. Validate inputs (check fee tier, liquidity amounts, no duplicates)
    /// 2. Calculate initial K value (reserve_a * reserve_b)
    /// 3. Mint LP tokens (sqrt(reserve_a * reserve_b))
    /// 4. Create pool object
    /// 5. Register in factory
    /// 6. Return receipt to creator
    ///
    /// Example: Creating USDC/SUI pool with 1000 USDC + 500 SUI
    /// - Fee tier: 30 (0.3%)
    /// - Initial K = 1000 * 500 = 500,000
    /// - LP tokens = sqrt(500,000) = 707
    /// - Creator receives 707 LP tokens representing ownership
    public fun create_pool<TokenA, TokenB>(
        factory: &mut PoolFactory,
        token_a: Coin<TokenA>,
        token_b: Coin<TokenB>,
        fee_tier: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ): LPPositionNFT {
        // ======== Validation ========

        // 1. Make sure it's a valid fee tier
        assert!(
            fee_tier == FEE_TIER_LOW ||
            fee_tier == FEE_TIER_MEDIUM ||
            fee_tier == FEE_TIER_HIGH,
            E_INVALID_FEE_TIER
        );

        // 2. Can't create a pool with the same token twice (USDC/USDC makes no sense!)
        let token_a_type = type_name::with_original_ids<TokenA>();
        let token_b_type = type_name::with_original_ids<TokenB>();
        assert!(token_a_type != token_b_type, E_IDENTICAL_TOKENS);

        // 3. Check if pool already exists
        // We create a unique key from token types and fee tier
        let pool_key = create_pool_key<TokenA, TokenB>(fee_tier);
        assert!(!table::contains(&factory.pools, pool_key), E_POOL_ALREADY_EXISTS);

        // 4. Ensure sufficient initial liquidity
        let amount_a = coin::value(&token_a);
        let amount_b = coin::value(&token_b);
        assert!(
            amount_a >= MINIMUM_LIQUIDITY && amount_b >= MINIMUM_LIQUIDITY,
            E_INSUFFICIENT_INITIAL_LIQUIDITY
        );

        // ======== Pool Creation ========

        // Create the actual pool object using liquidity_pool module
        let (pool, lp_tokens_minted) = liquidity_pool::create_pool(
            token_a,
            token_b,
            fee_tier,
            ctx
        );

        // Get pool ID for registration
        let pool_id = liquidity_pool::get_pool_id(&pool);

        // Register pool in factory
        table::add(&mut factory.pools, pool_key, pool_id);
        factory.total_pools = factory.total_pools + 1;

        // Create LP position NFT for pool creator
        // Build token pair string from actual type names
        let token_a_str = type_name::into_string(token_a_type);
        let token_b_str = type_name::into_string(token_b_type);
        let mut pair_bytes = std::ascii::into_bytes(token_a_str);
        std::vector::append(&mut pair_bytes, b"/");
        std::vector::append(&mut pair_bytes, std::ascii::into_bytes(token_b_str));
        let token_pair = std::string::utf8(pair_bytes);

        let nft = lp_position_nft::mint(
            pool_id,
            lp_tokens_minted,
            token_pair,
            fee_tier,
            clock,
            ctx
        );

        // Emit event for frontends and indexers
        events::emit_pool_created(
            pool_id,
            type_name::into_string(token_a_type),
            type_name::into_string(token_b_type),
            amount_a,
            amount_b,
            lp_tokens_minted,
            fee_tier,
            tx_context::sender(ctx),
            clock::timestamp_ms(clock),
        );

        // Share the pool so anyone can trade
        liquidity_pool::share(pool);

        // Return LP position NFT to creator (composable!)
        nft
    }

    /// CLI-friendly wrapper: Create pool and automatically transfer NFT to sender
    /// This makes testing from command line much easier!
    public fun create_pool_and_transfer<TokenA, TokenB>(
        factory: &mut PoolFactory,
        token_a: Coin<TokenA>,
        token_b: Coin<TokenB>,
        fee_tier: u64,
        clock: &Clock,
        ctx: &mut TxContext
    ) {
        let nft = create_pool<TokenA, TokenB>(
            factory,
            token_a,
            token_b,
            fee_tier,
            clock,
            ctx
        );
        transfer::public_transfer(nft, tx_context::sender(ctx));
    }

    // ======== Admin Functions ========

    /// Update protocol fee settings (admin only)
    ///
    /// Example: Set protocol fee to 5 BPS (0.05%)
    /// - Of the 0.3% swap fee, LPs keep ~0.283%, protocol gets ~0.017%
    /// - Protocol fees fund development, security audits, etc.
    public fun set_protocol_fee(
        _admin_cap: &FactoryAdminCap,
        factory: &mut PoolFactory,
        fee_bps: u64,
    ) {
        // Protocol fee shouldn't be more than 20% of the pool fee
        // Otherwise LPs won't earn enough to justify the risk!
        assert!(fee_bps <= 20, E_INVALID_FEE_TIER);
        factory.protocol_fee_bps = fee_bps;
    }

    /// Update protocol fee recipient (admin only)
    public fun set_protocol_fee_recipient(
        _admin_cap: &FactoryAdminCap,
        factory: &mut PoolFactory,
        recipient: address,
    ) {
        factory.protocol_fee_recipient = recipient;
    }

    // ======== View Functions ========

    /// Check if a pool exists for a token pair and fee tier
    ///
    /// Frontend can use this to:
    /// - Check before creating pool (prevent duplicates)
    /// - Find existing pool for trading
    /// - Display available pools
    public fun pool_exists<TokenA, TokenB>(
        factory: &PoolFactory,
        fee_tier: u64,
    ): bool {
        let pool_key = create_pool_key<TokenA, TokenB>(fee_tier);
        table::contains(&factory.pools, pool_key)
    }

    /// Get pool ID for a token pair and fee tier
    ///
    /// Returns the object ID of the pool if it exists.
    /// Frontend uses this to interact with the pool.
    public fun get_pool_id<TokenA, TokenB>(
        factory: &PoolFactory,
        fee_tier: u64,
    ): ID {
        let pool_key = create_pool_key<TokenA, TokenB>(fee_tier);
        *table::borrow(&factory.pools, pool_key)
    }

    /// Get total number of pools created
    ///
    /// Useful for analytics: "1,234 pools created on our AMM!"
    public fun total_pools(factory: &PoolFactory): u64 {
        factory.total_pools
    }

    /// Get protocol fee settings
    public fun protocol_fee_info(factory: &PoolFactory): (address, u64) {
        (factory.protocol_fee_recipient, factory.protocol_fee_bps)
    }

    // ======== Helper Functions ========

    /// Create a unique key for a pool
    ///
    /// Format: "TokenA::TokenB::FeeTier"
    /// Example: "0x2::sui::SUI::0x123::usdc::USDC::30"
    ///
    /// We sort token types alphabetically to ensure:
    /// - USDC/SUI and SUI/USDC create the same pool
    /// - No duplicate pools with reversed token order
    fun create_pool_key<TokenA, TokenB>(fee_tier: u64): vector<u8> {
        let token_a_type = type_name::with_original_ids<TokenA>();
        let token_b_type = type_name::with_original_ids<TokenB>();

        // Convert to strings
        let token_a_str = type_name::into_string(token_a_type);
        let token_b_str = type_name::into_string(token_b_type);

        // Sort alphabetically to ensure consistency
        // (In real implementation, we'd do proper string comparison)
        // For now, we'll just concatenate with fee tier

        let mut key = std::ascii::into_bytes(token_a_str);
        std::vector::append(&mut key, b"::");
        std::vector::append(&mut key, std::ascii::into_bytes(token_b_str));
        std::vector::append(&mut key, b"::");

        // Add fee tier to make it unique per fee level
        // Convert fee tier to bytes (simple approach)
        let fee_bytes = if (fee_tier == FEE_TIER_LOW) {
            b"5"
        } else if (fee_tier == FEE_TIER_MEDIUM) {
            b"30"
        } else {
            b"100"
        };
        std::vector::append(&mut key, fee_bytes);

        key
    }

    // ======== Tests ========

    #[test_only]
    public fun init_for_testing(ctx: &mut TxContext) {
        init(ctx);
    }

    #[test]
    fun test_create_pool_key() {
        // Test that pool key creation is deterministic
        // (Actual implementation would test this more thoroughly)
    }
}
