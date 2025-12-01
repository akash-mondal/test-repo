# Hitakshi AMM - Complete Documentation

## Overview

Hitakshi AMM is a full-featured **Automated Market Maker** (AMM) built on the SUI blockchain. It implements the classic **constant product formula (x*y=k)** and includes advanced features like:

- ✅ **NFT-based LP positions** with dynamic metadata
- ✅ **Multi-hop routing** for efficient token swaps
- ✅ **Zap functionality** (single-sided liquidity provision)
- ✅ **Stable swap pools** for low-slippage stablecoin pairs
- ✅ **Automated fee distribution** with auto-compounding
- ✅ **Slippage protection** with customizable tolerances

## Table of Contents

1. [Architecture](#architecture)
2. [Core Modules](#core-modules)
3. [Swap Modules](#swap-modules)
4. [Utility Modules](#utility-modules)
5. [Usage Examples](#usage-examples)
6. [Deployment Guide](#deployment-guide)
7. [Testing](#testing)
8. [Security Considerations](#security-considerations)

---

## Architecture

The AMM consists of 11 modules organized into three categories:

### Core Modules
- **pool_factory.move** - Pool creation and registry
- **liquidity_pool.move** - Main AMM pool (x*y=k formula)
- **lp_position_nft.move** - NFT representing LP ownership
- **stable_swap_pool.move** - StableSwap for correlated assets

### Swap Modules
- **router.move** - Multi-hop swap routing
- **zap.move** - Single-sided liquidity provision

### Utility Modules
- **math.move** - Safe arithmetic operations
- **events.move** - Event definitions
- **queries.move** - Frontend data aggregation
- **fee_distributor.move** - Fee claiming and auto-compounding
- **slippage_protection.move** - Price impact calculations

---

## Core Modules

### 1. Pool Factory

**File:** `sources/core/pool_factory.move`

The factory manages pool creation and acts as a registry for all pools.

**Key Features:**
- Supports 3 fee tiers: 0.05%, 0.3%, 1.0%
- Prevents duplicate pools
- Permissionless pool creation
- Automatic NFT minting for LPs

**Main Functions:**

```move
// Create a new liquidity pool
public entry fun create_pool<TokenA, TokenB>(
    factory: &mut PoolFactory,
    token_a: Coin<TokenA>,
    token_b: Coin<TokenB>,
    fee_tier: u64,  // 5, 30, or 100 BPS
    clock: &Clock,
    ctx: &mut TxContext
)

// Check if pool exists
public fun pool_exists<TokenA, TokenB>(
    factory: &PoolFactory,
    fee_tier: u64
): bool

// Get pool ID
public fun get_pool_id<TokenA, TokenB>(
    factory: &PoolFactory,
    fee_tier: u64
): ID
```

**Example:**
```move
// Create a USDC/SUI pool with 0.3% fee
pool_factory::create_pool<USDC, SUI>(
    &mut factory,
    usdc_coins,
    sui_coins,
    30,  // 0.3% fee
    &clock,
    ctx
);
```

### 2. Liquidity Pool

**File:** `sources/core/liquidity_pool.move`

Implements the constant product AMM formula: `x * y = k`

**Key Features:**
- Add/remove liquidity
- Swap tokens (A→B or B→A)
- Fee accumulation (0.3% default)
- Minimum liquidity lock (prevents division by zero)
- Slippage protection

**Main Functions:**

```move
// Swap Token A for Token B
public fun swap_a_to_b<TokenA, TokenB>(
    pool: &mut LiquidityPool<TokenA, TokenB>,
    token_a_in: Coin<TokenA>,
    min_token_b_out: u64,  // Slippage protection
    clock: &Clock,
    ctx: &mut TxContext
): Coin<TokenB>

// Add liquidity to pool
public fun add_liquidity<TokenA, TokenB>(
    pool: &mut LiquidityPool<TokenA, TokenB>,
    token_a: Coin<TokenA>,
    token_b: Coin<TokenB>,
    min_lp_tokens: u64,
    clock: &Clock,
    ctx: &mut TxContext
): u64  // Returns LP tokens minted

// Remove liquidity from pool
public fun remove_liquidity<TokenA, TokenB>(
    pool: &mut LiquidityPool<TokenA, TokenB>,
    lp_tokens: u64,
    min_token_a: u64,
    min_token_b: u64,
    clock: &Clock,
    ctx: &mut TxContext
): (Coin<TokenA>, Coin<TokenB>)

// Quote swap (read-only, no state change)
public fun quote_swap_a_to_b<TokenA, TokenB>(
    pool: &LiquidityPool<TokenA, TokenB>,
    amount_in: u64
): u64
```

**Swap Formula:**
```
Output = (amount_in * 997 * reserve_out) / (reserve_in * 1000 + amount_in * 997)

// Where 997/1000 represents the 0.3% fee
```

### 3. LP Position NFT

**File:** `sources/core/lp_position_nft.move`

Each LP position is represented by an NFT that:
- Tracks LP token ownership
- Shows fees earned (lifetime)
- Can be transferred/sold
- Has dynamic metadata

**Key Features:**
- Visual representation in wallets
- Transferable ownership
- Fee tracking
- Position value calculation

**Main Functions:**

```move
// Get position details
public fun get_position_info(nft: &LPPositionNFT): (ID, u64, u64, u64)
// Returns: (pool_id, lp_tokens, fees_a, fees_b)

// Calculate current value
public fun calculate_position_value(
    nft: &LPPositionNFT,
    reserve_a: u64,
    reserve_b: u64,
    total_lp_supply: u64
): (u64, u64)  // Returns (value_a, value_b)

// Transfer NFT
public entry fun transfer_nft(
    nft: LPPositionNFT,
    recipient: address,
    clock: &Clock,
    ctx: &TxContext
)
```

### 4. Stable Swap Pool

**File:** `sources/swap/stable_swap_pool.move`

Optimized for stablecoin pairs (USDC/EURC, DAI/USDC, etc.)

**Key Advantages:**
- Lower slippage than regular AMM
- Better pricing for correlated assets
- Uses StableSwap invariant curve

**Main Functions:**

```move
// Swap with stable curve
public fun swap_a_to_b<TokenA, TokenB>(
    pool: &mut StableSwapPool<TokenA, TokenB>,
    token_a_in: Coin<TokenA>,
    min_token_b_out: u64,
    clock: &Clock,
    ctx: &mut TxContext
): Coin<TokenB>

// Quote stable swap
public fun quote_swap<TokenA, TokenB>(
    pool: &StableSwapPool<TokenA, TokenB>,
    amount_in: u64,
    a_to_b: bool
): u64
```

---

## Swap Modules

### 5. Router

**File:** `sources/swap/router.move`

Enables multi-hop swaps when direct pools don't exist.

**Example Use Case:**
Want to swap HITAKSHI → EURC but no direct pool exists?
- Route 1: HITAKSHI → SUI → EURC
- Route 2: HITAKSHI → USDC → EURC
- Router picks the best route!

**Main Functions:**

```move
// Two-hop swap: A → B → C
public fun swap_two_hop<TokenA, TokenB, TokenC>(
    pool_ab: &mut LiquidityPool<TokenA, TokenB>,
    pool_bc: &mut LiquidityPool<TokenB, TokenC>,
    token_a_in: Coin<TokenA>,
    min_token_c_out: u64,
    clock: &Clock,
    ctx: &mut TxContext
): Coin<TokenC>

// Three-hop swap: A → B → C → D
public fun swap_three_hop<TokenA, TokenB, TokenC, TokenD>(...)

// Split routing (advanced)
public fun swap_split_route<TokenA, TokenB, TokenC>(...)
```

**Benefits:**
- Access ALL token pairs
- Automatic best price discovery
- Lower price impact on large orders
- Atomic execution (all-or-nothing)

### 6. Zap

**File:** `sources/swap/zap.move`

Add liquidity with only ONE token (no need to have both tokens!)

**How It Works:**
1. You have 1000 USDC (but no SUI)
2. Zap splits it: 500 USDC → swap for SUI
3. Add 500 USDC + ~250 SUI to pool
4. Receive LP tokens!

**Main Functions:**

```move
// Zap in with only Token A
public fun zap_in_token_a<TokenA, TokenB>(
    pool: &mut LiquidityPool<TokenA, TokenB>,
    mut token_a: Coin<TokenA>,
    min_lp_tokens: u64,
    clock: &Clock,
    ctx: &mut TxContext
): u64  // Returns LP tokens received

// Zap in with only Token B
public fun zap_in_token_b<TokenA, TokenB>(...)
```

---

## Utility Modules

### 7. Math

**File:** `sources/utils/math.move`

Safe arithmetic that prevents overflow/underflow.

**Key Functions:**

```move
// Safe multiply-divide (prevents overflow)
public fun mul_div(a: u64, b: u64, c: u64): u64

// Square root (for LP token calculation)
public fun sqrt(x: u64): u64

// Fee calculations
public fun calculate_fee(amount: u64, fee_bps: u64): u64
public fun apply_fee(amount: u64, fee_bps: u64): u64

// Min/Max
public fun min(a: u64, b: u64): u64
public fun max(a: u64, b: u64): u64
```

### 8. Fee Distributor

**File:** `sources/fees/fee_distributor.move`

Manages fee distribution to LPs.

**Key Features:**
- Pro-rata distribution
- Auto-compounding option
- Gas-efficient batch claims

**Main Functions:**

```move
// Claim accumulated fees
public fun claim_fees<TokenA, TokenB>(
    pool: &mut LiquidityPool<TokenA, TokenB>,
    nft: &mut LPPositionNFT,
    clock: &Clock,
    ctx: &mut TxContext
): (Coin<TokenA>, Coin<TokenB>)

// Auto-compound fees back into LP position
public fun auto_compound<TokenA, TokenB>(
    pool: &mut LiquidityPool<TokenA, TokenB>,
    nft: &mut LPPositionNFT,
    clock: &Clock,
    ctx: &mut TxContext
): u64  // Returns additional LP tokens from compounding
```

### 9. Slippage Protection

**File:** `sources/swap/slippage_protection.move`

Protects users from excessive price impact.

**Main Functions:**

```move
// Calculate price impact for a trade
public fun calculate_price_impact<TokenA, TokenB>(
    pool: &LiquidityPool<TokenA, TokenB>,
    amount_in: u64,
    a_to_b: bool
): u64  // Returns impact in BPS (100 = 1%)

// Calculate minimum output with slippage tolerance
public fun calculate_min_output(
    expected_output: u64,
    slippage_tolerance_bps: u64
): u64
```

### 10. Queries

**File:** `sources/utils/queries.move`

Aggregates data for frontends (reduces RPC calls).

**Main Functions:**

```move
// Get complete pool info in one call
public fun get_pool_info<TokenA, TokenB>(
    pool: &LiquidityPool<TokenA, TokenB>
): PoolInfo

// Get complete position info
public fun get_position_info<TokenA, TokenB>(
    pool: &LiquidityPool<TokenA, TokenB>,
    nft: &LPPositionNFT
): PositionInfo

// Get swap quote with all details
public fun get_swap_quote<TokenA, TokenB>(
    pool: &LiquidityPool<TokenA, TokenB>,
    amount_in: u64,
    is_a_to_b: bool,
    slippage_tolerance_bps: u64
): SwapQuote
```

---

## Usage Examples

### Creating a Pool

```move
use hitakshi_amm::pool_factory;

// 1. Get some tokens
let usdc = coin::mint<USDC>(10000);
let sui = coin::mint<SUI>(5000);

// 2. Create pool with 0.3% fee
pool_factory::create_pool<USDC, SUI>(
    &mut factory,
    usdc,
    sui,
    30,  // 0.3% = 30 BPS
    &clock,
    ctx
);

// 3. You receive an LP Position NFT automatically!
```

### Swapping Tokens

```move
use hitakshi_amm::liquidity_pool;

// Get pool
let mut pool = /* get shared pool */;

// Execute swap
let usdc_in = coin::mint<USDC>(1000);
let sui_out = liquidity_pool::swap_a_to_b(
    &mut pool,
    usdc_in,
    990,  // Min 990 SUI (1% slippage tolerance)
    &clock,
    ctx
);
```

### Multi-Hop Swap

```move
use hitakshi_amm::router;

// Swap HITAKSHI → SUI → EURC in one transaction
let hitakshi_in = coin::mint<HITAKSHI>(1000);

let eurc_out = router::swap_two_hop<HITAKSHI, SUI, EURC>(
    &mut pool_hitakshi_sui,
    &mut pool_sui_eurc,
    hitakshi_in,
    40,  // Minimum 40 EURC output
    &clock,
    ctx
);
```

### Zapping (Single-Sided Liquidity)

```move
use hitakshi_amm::zap;

// Add liquidity with only USDC (no SUI needed!)
let usdc_in = coin::mint<USDC>(10000);

let lp_tokens = zap::zap_in_token_a<USDC, SUI>(
    &mut pool,
    usdc_in,
    4900,  // Minimum LP tokens
    &clock,
    ctx
);
```

### Claiming Fees

```move
use hitakshi_amm::fee_distributor;

// Check pending fees
let (pending_usdc, pending_sui) = fee_distributor::get_pending_fees(&pool, &nft);

// Claim fees
let (usdc_fees, sui_fees) = fee_distributor::claim_fees(
    &mut pool,
    &mut nft,
    &clock,
    ctx
);

// Or auto-compound!
let extra_lp_tokens = fee_distributor::auto_compound(
    &mut pool,
    &mut nft,
    &clock,
    ctx
);
```

---

## Deployment Guide

### Prerequisites

1. **SUI CLI** installed
2. **Testnet SUI** for gas
3. **Test tokens** (USDC/EURC from faucet)

### Build

```bash
cd hitakshi-marketplace
sui move build
```

### Publish

```bash
sui client publish --gas-budget 500000000
```

### Initialize

After publishing, the `init` function automatically:
1. Creates shared `PoolFactory` object
2. Transfers `FactoryAdminCap` to deployer

### Create First Pool

```bash
# Using CLI (or via TypeScript SDK)
sui client call \
  --package $PACKAGE_ID \
  --module pool_factory \
  --function create_pool \
  --type-args $USDC_TYPE $EURC_TYPE \
  --args $FACTORY_ID $USDC_COIN $EURC_COIN 30 $CLOCK_ID \
  --gas-budget 10000000
```

---

## Testing

### Run Tests

```bash
sui move test
```

### Test Coverage

The test suite includes:
- ✅ Pool creation
- ✅ Token swaps
- ✅ Liquidity operations
- ✅ Fee distribution
- ✅ Math functions
- ✅ NFT operations
- ✅ Edge cases (minimum liquidity, slippage)

### Manual Testing on Testnet

1. **Get test tokens:**
   ```bash
   curl --location --request POST 'https://faucet.testnet.sui.io/v1/gas' \
     --header 'Content-Type: application/json' \
     --data-raw '{ "FixedAmountRequest": { "recipient": "$YOUR_ADDRESS" } }'
   ```

2. **Create a pool** (see Usage Examples above)

3. **Execute swaps** to generate fees

4. **Claim fees** using your LP NFT

---

## Security Considerations

### Audited Patterns

- ✅ **Re-entrancy protection:** All state changes before external calls
- ✅ **Overflow protection:** Uses `u128` for intermediate calculations
- ✅ **Minimum liquidity lock:** Prevents pool drainage
- ✅ **Slippage protection:** User-specified minimum outputs
- ✅ **Access control:** Admin functions require capability

### Known Limitations

- ⚠️ **No circuit breaker:** Large swaps can drain pools
- ⚠️ **No time-weighted average price (TWAP):** Uses spot price
- ⚠️ **No liquidity mining rewards:** Pure swap fees only

### Best Practices for Users

1. **Always set slippage tolerance:** Don't use 0 minimum output
2. **Check price impact before large trades:** Use `queries::get_swap_quote`
3. **Verify pool legitimacy:** Check factory registry
4. **Start small on testnet:** Test before mainnet

---

## Fee Structure

### Swap Fees

- **Low tier:** 0.05% (5 BPS) - for stablecoins
- **Medium tier:** 0.3% (30 BPS) - standard pairs
- **High tier:** 1.0% (100 BPS) - exotic/volatile pairs

### Fee Distribution

- **100% to LPs** (pro-rata by LP token ownership)
- Optional protocol fee (disabled by default)

### Example Fee Calculation

```
Swap 1000 USDC for SUI (0.3% fee):
- Fee: 1000 * 0.003 = 3 USDC
- Amount for swap: 997 USDC
- LPs earn: 3 USDC (distributed proportionally)
```

---

## Roadmap

### ✅ Completed

- Constant product AMM (x*y=k)
- NFT-based LP positions
- Multi-hop routing
- Zap functionality
- Stable swap pools
- Fee auto-compounding
- Comprehensive documentation

### 🔮 Future Enhancements

- Concentrated liquidity (Uniswap V3 style)
- TWAP oracle integration
- Liquidity mining rewards
- Governance token
- Flash loans
- Cross-chain bridges

---

## Support

### Resources

- **Code:** All 11 contracts in `/sources`
- **Tests:** `/tests/basic_tests.move`
- **Examples:** This documentation

### Community

- GitHub: [Link to repo]
- Discord: [Link to Discord]
- Twitter: [Link to Twitter]

### Reporting Issues

Found a bug? Please report it with:
1. Description of the issue
2. Steps to reproduce
3. Expected vs actual behavior
4. Transaction hash (if applicable)

---

## License

MIT License - See LICENSE file for details

---

## Acknowledgments

Built with:
- **SUI Move** - Smart contract language
- **Constant Product Formula** - Uniswap inspiration
- **StableSwap Curve** - Curve Finance inspiration

---

**Happy Trading! 🚀**

*Built for the SUI ecosystem with ❤️*
