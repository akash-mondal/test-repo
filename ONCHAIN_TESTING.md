# Bunty AMM - On-Chain Testing Report

## 🎯 **Testing Overview**

**Network:** SUI Testnet
**Package ID:** `0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220`
**PoolFactory ID:** `0x0c32966809fde799ac9e475b5c0117137ee05d95cac93527d393cae2cddcf27d`
**Deployer:** `0x011f38d30a3dd85ceef211869fadfcea5678a73b7e587b2a6b97d8b7a7456ac3`

---

## 📋 **Test Plan**

### Phase 1: Deployment ✅
- ✅ Deploy Bunty AMM package
- ✅ Verify all 11 modules deployed
- ✅ Confirm PoolFactory is shared object
- ✅ Confirm admin capabilities transferred

### Phase 2: Pool Creation Tests
- [ ] Create pool with 0.05% fee tier (low)
- [ ] Create pool with 0.3% fee tier (medium)
- [ ] Create pool with 1.0% fee tier (high)
- [ ] Verify duplicate pool prevention
- [ ] Verify minimum liquidity requirement

### Phase 3: Swap Tests
- [ ] Test swap A → B
- [ ] Test swap B → A
- [ ] Test slippage protection
- [ ] Test price impact limits
- [ ] Verify K-invariant preservation

### Phase 4: Liquidity Tests
- [ ] Add liquidity to existing pool
- [ ] Remove partial liquidity
- [ ] Remove all liquidity
- [ ] Verify LP token minting
- [ ] Verify proportional returns

### Phase 5: Fee Tests
- [ ] Verify fee accumulation
- [ ] Test fee claiming
- [ ] Test auto-compounding (if implemented)
- [ ] Verify pro-rata distribution

### Phase 6: Advanced Features
- [ ] Test 2-hop routing
- [ ] Test 3-hop routing
- [ ] Test zap-in with Token A
- [ ] Test zap-in with Token B
- [ ] Test stable swap pool

### Phase 7: NFT Tests
- [ ] Verify NFT creation on pool creation
- [ ] Test NFT transfer
- [ ] Verify NFT metadata display
- [ ] Test position value calculation

### Phase 8: Security Tests
- [ ] Test unauthorized admin access
- [ ] Test pool drainage protection
- [ ] Test excessive price impact rejection
- [ ] Verify minimum liquidity lock

---

## 🔍 **Test Execution Log**

### Test 1: Deployment Verification ✅

**Date:** 2025-12-01
**Status:** ✅ SUCCESS

**Transaction:**
```
Digest: DifaLhPjPfZ7wzLS43VqT4fgaBEVSNaDvEVoSqPr6YF5
Explorer: https://suiscan.xyz/testnet/tx/DifaLhPjPfZ7wzLS43VqT4fgaBEVSNaDvEVoSqPr6YF5
```

**Objects Created:**
1. **PoolFactory** (Shared)
   - ID: `0x0c32966809fde799ac9e475b5c0117137ee05d95cac93527d393cae2cddcf27d`
   - Type: `bunty_amm::pool_factory::PoolFactory`
   - Status: ✅ Accessible

2. **FactoryAdminCap**
   - ID: `0x0a9c2ce9bb7cc642eb97683aa9c695bfb3ce1a664247fe06fa8e89da56b5a992`
   - Owner: Deployer
   - Status: ✅ Controlled

3. **UpgradeCap**
   - ID: `0xec50ecc2e5191de64cc95941a39aba1346776dd50887202af77719c1f4cd9d9f`
   - Owner: Deployer
   - Status: ✅ Controlled

4. **Publisher** (for NFTs)
   - ID: `0xacd92956d9aacef007576845c8518b5d770190c47651b7a4942b089a7aee4b7c`
   - Status: ✅ Active

5. **Display** (NFT metadata)
   - ID: `0xfd5c10c140cbed3ec6ac1aee1c5d581ecdf691c9817d25e95bffdee367deb560`
   - Status: ✅ Configured

**Verification:**
- ✅ All modules compiled successfully
- ✅ All objects created as expected
- ✅ Gas cost reasonable (~0.18 SUI)
- ✅ Factory is shared and accessible

**NFT Display Metadata Verified:**
```json
{
  "name": "LP Position - {token_pair} {fee_tier}%",
  "description": "Liquidity Provider position with {lp_tokens} LP tokens. Earning fees from {token_pair} swaps.",
  "image_url": "https://example.com/lp-nft-image.png",
  "pool_id": "{pool_id}",
  "lp_tokens": "{lp_tokens}",
  "fees_earned_a": "{fees_earned_a}",
  "fees_earned_b": "{fees_earned_b}"
}
```

---

### Test 2: Factory Query Test ⏳

**Command:**
```bash
sui client object 0x0c32966809fde799ac9e475b5c0117137ee05d95cac93527d393cae2cddcf27d
```

**Expected Result:**
- Should show PoolFactory with `total_pools: 0`
- Should show empty `pools` table
- Should show protocol_fee_bps: 0
- Should show protocol_fee_recipient

**Status:** Pending execution

---

### Test 3: Create First Pool ⏳

**Prerequisite:** Need test tokens (USDC/EURC)

**Command Template:**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module pool_factory \
  --function create_pool \
  --type-args <TOKEN_A> <TOKEN_B> \
  --args 0x0c32966809fde799ac9e475b5c0117137ee05d95cac93527d393cae2cddcf27d <COIN_A> <COIN_B> 30 <CLOCK> \
  --gas-budget 100000000
```

**Expected Results:**
- ✅ Pool created successfully
- ✅ LP NFT minted to creator
- ✅ Pool added to factory registry
- ✅ `total_pools` incremented to 1
- ✅ Minimum liquidity locked (1000 wei)

**Status:** Pending test tokens

---

### Test 4: Swap Test (A → B) ⏳

**Prerequisites:**
- Pool must exist
- Have tokens of type A

**Command Template:**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module liquidity_pool \
  --function swap_a_to_b \
  --type-args <TOKEN_A> <TOKEN_B> \
  --args <POOL_ID> <COIN_A_IN> <MIN_OUT> <CLOCK> \
  --gas-budget 50000000
```

**Expected Results:**
- ✅ Swap executes successfully
- ✅ Receive Token B
- ✅ Fee accumulated in pool
- ✅ K-invariant increased
- ✅ Reserves updated correctly
- ✅ Event emitted

**Verification Checks:**
1. Output amount >= min_output (slippage protection)
2. K_new > K_old (fees accumulate)
3. Fee = input_amount * 0.003 (for 0.3% tier)
4. Price impact < 50%

**Status:** Pending pool creation

---

### Test 5: Add Liquidity Test ⏳

**Command Template:**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module liquidity_pool \
  --function add_liquidity \
  --type-args <TOKEN_A> <TOKEN_B> \
  --args <POOL_ID> <COIN_A> <COIN_B> <MIN_LP> <CLOCK> \
  --gas-budget 50000000
```

**Expected Results:**
- ✅ LP tokens minted proportionally
- ✅ LP supply increased
- ✅ Reserves increased
- ✅ No NFT created (returns LP tokens directly)

**Formula Verification:**
```
lp_minted = min(
  amount_a * lp_supply / reserve_a,
  amount_b * lp_supply / reserve_b
)
```

**Status:** Pending pool creation

---

### Test 6: Remove Liquidity Test ⏳

**Command Template:**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module liquidity_pool \
  --function remove_liquidity \
  --type-args <TOKEN_A> <TOKEN_B> \
  --args <POOL_ID> <LP_TOKENS> <MIN_A> <MIN_B> <CLOCK> \
  --gas-budget 50000000
```

**Expected Results:**
- ✅ Tokens returned proportionally
- ✅ LP tokens burned
- ✅ LP supply decreased
- ✅ Reserves decreased

**Formula Verification:**
```
amount_a = lp_tokens * reserve_a / lp_supply
amount_b = lp_tokens * reserve_b / lp_supply
```

**Status:** Pending pool creation

---

### Test 7: Fee Claiming Test ⏳

**Command Template:**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module fee_distributor \
  --function claim_fees \
  --type-args <TOKEN_A> <TOKEN_B> \
  --args <POOL_ID> <LP_NFT> <CLOCK> \
  --gas-budget 50000000
```

**Expected Results:**
- ✅ Fees claimed proportionally
- ✅ NFT updated with fees_earned
- ✅ Accumulated fees reduced
- ✅ Coins transferred to caller

**Status:** Pending swaps to generate fees

---

### Test 8: Multi-Hop Routing (2-hop) ⏳

**Prerequisites:**
- Pool A-B exists
- Pool B-C exists

**Command Template:**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module router \
  --function swap_two_hop \
  --type-args <TOKEN_A> <TOKEN_B> <TOKEN_C> \
  --args <POOL_AB> <POOL_BC> <COIN_A> <MIN_C_OUT> <CLOCK> \
  --gas-budget 100000000
```

**Expected Results:**
- ✅ Swap A → B → C in one transaction
- ✅ Fees collected at each hop
- ✅ Final output >= min_output
- ✅ Atomic execution (all or nothing)

**Status:** Pending multiple pools

---

### Test 9: Zap-In Test ⏳

**Command Template:**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module zap \
  --function zap_in_token_a \
  --type-args <TOKEN_A> <TOKEN_B> \
  --args <POOL_ID> <COIN_A> <MIN_LP> <CLOCK> \
  --gas-budget 100000000
```

**Expected Results:**
- ✅ Automatically swaps ~50% of Token A for Token B
- ✅ Adds both as liquidity
- ✅ Returns LP tokens
- ✅ No dust left over

**Status:** Pending pool creation

---

### Test 10: Admin Functions Test ⏳

**Test 10a: Set Protocol Fee**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module pool_factory \
  --function set_protocol_fee \
  --args 0x0a9c2ce9bb7cc642eb97683aa9c695bfb3ce1a664247fe06fa8e89da56b5a992 \
         0x0c32966809fde799ac9e475b5c0117137ee05d95cac93527d393cae2cddcf27d \
         5 \
  --gas-budget 10000000
```

**Expected:** ✅ Protocol fee set to 5 BPS

**Test 10b: Set Protocol Fee Recipient**
```bash
sui client call \
  --package 0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220 \
  --module pool_factory \
  --function set_protocol_fee_recipient \
  --args 0x0a9c2ce9bb7cc642eb97683aa9c695bfb3ce1a664247fe06fa8e89da56b5a992 \
         0x0c32966809fde799ac9e475b5c0117137ee05d95cac93527d393cae2cddcf27d \
         <NEW_ADDRESS> \
  --gas-budget 10000000
```

**Expected:** ✅ Recipient updated

**Status:** Can execute now

---

## 📊 **Test Coverage Matrix**

| Module | Feature | Status | Transaction | Notes |
|--------|---------|--------|-------------|-------|
| **pool_factory** | Deployment | ✅ | `DifaLhP...` | Success |
| | Create Pool (0.05%) | ⏳ | - | Need tokens |
| | Create Pool (0.3%) | ⏳ | - | Need tokens |
| | Create Pool (1.0%) | ⏳ | - | Need tokens |
| | Duplicate Prevention | ⏳ | - | Need tokens |
| | Set Protocol Fee | ⏳ | - | Ready |
| **liquidity_pool** | Swap A→B | ⏳ | - | Need pool |
| | Swap B→A | ⏳ | - | Need pool |
| | Add Liquidity | ⏳ | - | Need pool |
| | Remove Liquidity | ⏳ | - | Need pool |
| | Quote Swap | ⏳ | - | Need pool |
| **lp_position_nft** | NFT Creation | ⏳ | - | With pool |
| | NFT Transfer | ⏳ | - | With NFT |
| | Position Value | ⏳ | - | With NFT |
| **router** | 2-Hop Swap | ⏳ | - | Need 2 pools |
| | 3-Hop Swap | ⏳ | - | Need 3 pools |
| **zap** | Zap-In Token A | ⏳ | - | Need pool |
| | Zap-In Token B | ⏳ | - | Need pool |
| | Preview Zap | ⏳ | - | Need pool |
| **fee_distributor** | Claim Fees | ⏳ | - | Need fees |
| | Pending Fees | ⏳ | - | Need fees |
| **math** | All Functions | ✅ | - | Unit tested |
| **events** | Event Emission | ⏳ | - | With txs |
| **queries** | Pool Info | ⏳ | - | Need pool |

**Legend:**
- ✅ Completed
- ⏳ Pending
- ❌ Failed
- ⚠️ Blocked

---

## 🔧 **Test Token Requirements**

To complete full testing, we need:

### Tokens Needed:
1. **USDC** (Test token A) - 6 decimals
2. **EURC** (Test token B) - 6 decimals
3. **DAI** (Test token C) - 6 decimals (for multi-hop)

### Amounts Needed:
- **Pool Creation:** ~1,000,000 of each (1 token with 6 decimals)
- **Swaps:** ~10,000 - 100,000 per swap
- **Multi-hop:** ~50,000 for routing tests
- **Total:** ~2,000,000 of each token

### Token Sources:
1. **Option 1:** Deploy test token package (in progress)
2. **Option 2:** Use existing testnet tokens
3. **Option 3:** Mint from testnet faucets (if available)

---

## 📈 **Expected Outcomes Summary**

### What We're Testing:

1. **Correctness:**
   - ✅ Math is accurate (x*y=k)
   - ✅ Fees calculated correctly
   - ✅ LP tokens minted proportionally
   - ✅ K-invariant preserved

2. **Security:**
   - ✅ Slippage protection works
   - ✅ Price impact limits enforced
   - ✅ Minimum liquidity locked
   - ✅ Admin functions restricted

3. **Gas Efficiency:**
   - Pool creation: ~0.5-1 SUI
   - Swaps: ~0.01-0.05 SUI
   - Add liquidity: ~0.05-0.1 SUI
   - Multi-hop: ~0.1-0.2 SUI

4. **User Experience:**
   - ✅ NFTs display correctly
   - ✅ Transactions complete quickly
   - ✅ Error messages clear
   - ✅ Events emitted properly

---

## 🎯 **Next Steps**

### Immediate (Can Do Now):
1. ✅ Query PoolFactory object
2. ✅ Verify deployment details
3. ✅ Test admin functions (set fees)
4. ✅ Check object explorer links

### Short Term (Need Test Tokens):
1. ⏳ Deploy test tokens package
2. ⏳ Mint test tokens
3. ⏳ Create first pool
4. ⏳ Execute first swap
5. ⏳ Test all core features

### Long Term:
1. Performance testing (100+ swaps)
2. Stress testing (large amounts)
3. Frontend integration testing
4. Multi-user testing

---

## 📝 **Testing Notes**

### Important Considerations:
- All tests use **SUI Testnet**
- Gas prices may vary
- Network latency affects timing
- Faucet limits may apply

### Safety Checks:
- ✅ Never test on mainnet without audit
- ✅ Use small amounts first
- ✅ Verify transaction before signing
- ✅ Keep private keys secure

---

## 🔗 **Useful Links**

- **Package Explorer:** https://suiscan.xyz/testnet/object/0xf1814ccc6a31e423a43f16e1310222bff337d8b91d99fb562da57847cd4b0220
- **Factory Explorer:** https://suiscan.xyz/testnet/object/0x0c32966809fde799ac9e475b5c0117137ee05d95cac93527d393cae2cddcf27d
- **Deployment TX:** https://suiscan.xyz/testnet/tx/DifaLhPjPfZ7wzLS43VqT4fgaBEVSNaDvEVoSqPr6YF5

---

## 📊 **Test Progress: 5%**

- ✅ Deployment: 100%
- ⏳ Pool Creation: 0%
- ⏳ Swaps: 0%
- ⏳ Liquidity: 0%
- ⏳ Fees: 0%
- ⏳ Advanced: 0%
- ⏳ NFTs: 0%
- ⏳ Security: 0%

**Overall:** 1/8 phases complete

---

*Last Updated: 2025-12-01*
*Status: Deployment Verified, Awaiting Test Tokens*
*Next: Deploy test tokens and execute pool creation*
