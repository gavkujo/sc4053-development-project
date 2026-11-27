# Evidence results

Generated 2026-11-27 17:23 by `termpaper/evidence/run_evidence.py`.

- Toolchain: forge Version: 1.8.5
- Repository commit: `7fd7234afae31940cdc44e2646d90005bceff150` (`src/` and `test/` unmodified)
- Result: **13 scenario tests and 9 invariants passed, 0 failed** (`Evidence.t.sol` and `Invariants.t.sol`; the contracts under test are the unmodified production contracts).
- Reference parameters: 100 whole tokens, price 0.01 → 0.004 ETH per token, linear curve, 1,200 s window, 64-commitment cap from the factory. The linear curve gives exactly 0.006 ETH at second 800 and 0.0095 ETH at second 100.
- Raw output: `results/raw_forge_output.txt`.

## Theme 1: availability and denial of service

### T1a. One transaction fills all 64 slots (paired control and treatment)

| Measure | Control (honest buyer) | Treated (slot-filling attacker) |
|---|---|---|
| Tokens sold (base units, 1 TST = 10^18) | 100,000,000,000,000,000,000 | 16,000 |
| Tokens burned (base units) | 0 | 99,999,999,999,999,984,000 |
| Sale proceeds (wei) | 950,000,000,000,000,000 | 64 |

- The attacker's single transaction used about 4,152,731 gas of execution (4,173,731 including the 21,000 intrinsic gas) and paid 64 wei in total.
- For comparison, buying the whole supply at the reserve price costs 400,000,000,000,000,000 wei.
- The honest buyer's 1 ETH bid in the treated auction reverts with `CommitmentCapReached`.
- Solvency still holds: contract balance equals proceeds plus refund liability in both runs. The attack is an availability failure and does not put funds at risk.

### T1b. Late exhaustion blocks the marginal buyer

Alice and Bob commit 0.35 ETH early (below the 0.4 ETH needed at the reserve, so the auction stays open). At second 1,100 the attacker fills the 62 remaining slots for 62 wei. At second 1,101 Carol tries to buy the remainder with 0.1 ETH.

| Measure | Control | Treated |
|---|---|---|
| Tokens burned (base units) | 2 | 12,499,999,999,999,984,500 |
| Tokens sold (base units) | 99,999,999,999,999,999,998 | 87,500,000,000,000,015,500 |
| Proceeds (wei) | 449,500,000,000,000,000 | 350,000,000,000,000,062 |

Treated burns 12.50 TST that the control sold.

### T1c. The first claimer pays for settlement

At 64 commitments the first `claim()` (which also runs `finalize`) used 4,041,540 gas. A later claim used 95,384 gas, a ratio of 42x. The ETH cost depends on the gas price, so it is shown here as arithmetic only:

| Gas price | Cost of the first claim |
|---|---|
| 1 gwei | 0.0040 ETH |
| 5 gwei | 0.0202 ETH |
| 25 gwei | 0.1010 ETH |

### T1d. Settlement gas versus number of commitments

Each row is one measurement of a fresh auction with all slots filled by distinct bidders. `micro` repeats the repository benchmark's price scale (7 → 3 wei per token). `realistic` uses the reference deployment prices.

| Variant | n | `finalize` gas | first `claim` gas | later `claim` gas |
|---|---|---|---|---|
| micro | 8 | 714,394 | 795,222 | 95,382 |
| micro | 16 | 1,176,010 | 1,211,082 | 95,382 |
| micro | 32 | 2,115,402 | 2,150,474 | 95,382 |
| micro | 48 | 3,054,794 | 3,089,866 | 95,382 |
| micro | 64 | 3,994,186 | 4,029,258 | 95,382 |
| micro | 96 | 5,872,970 | 5,908,042 | 95,382 |
| micro | 128 | 7,751,754 | 7,786,826 | 95,382 |
| realistic | 8 | 636,455 | 697,106 | 95,382 |
| realistic | 16 | 1,114,231 | 1,174,882 | 95,382 |
| realistic | 32 | 2,069,783 | 2,130,434 | 95,382 |
| realistic | 48 | 3,060,759 | 3,114,110 | 95,382 |
| realistic | 64 | 3,980,887 | 4,041,538 | 95,382 |
| realistic | 96 | 5,927,415 | 5,980,766 | 95,382 |
| realistic | 128 | 7,803,095 | 7,863,746 | 95,382 |

Least-squares fit of gas = a + b·n, with the largest n that fits each budget:

| Variant | Quantity | b (gas per commitment) | a (fixed gas) | R² | n at 5,000,000 gas | n at 16,777,216 gas (EIP-7825 cap) | n at 30,000,000 gas |
|---|---|---|---|---|---|---|---|
| micro | finalize | 58,678 | 239,679 | 1.00000 | 81 | 281 | 507 |
| micro | first claim | 58,485 | 292,084 | 0.99995 | 80 | 281 | 507 |
| realistic | finalize | 59,822 | 163,228 | 0.99996 | 80 | 277 | 498 |
| realistic | first claim | 59,801 | 222,941 | 0.99997 | 79 | 276 | 497 |

The 16,777,216 figure is the per-transaction gas cap in EIP-7825 (status Final at https://eips.ethereum.org/EIPS/eip-7825, fetched 2026-11-26). Whether a particular network enforces it was not checked. Extrapolation beyond n = 128 assumes the linear trend continues.

### T1e. Gas per `bid()` (64 sequential bids, reference prices)

min 173,640, max 242,040, mean 181,516 gas. The spread comes from the projected-close search that runs once accepted ETH reaches the reserve cost.

### T1f. Recovery path for a bidder that rejects ETH

A bidder contract with a reverting `receive()` calls `claim()` before anyone has finalized. The call reverts with `TransferFailed` and the finalization it started is rolled back (`finalized()` stays false). `claimTokens()` then succeeds and records settlement. The contract provides the recovery path. In `web/src/ui/App.tsx` the buttons for `claimTokens` and `withdrawRefund(recipient)` are rendered only when `settlementRecorded` is true, and the front end has no finalize control, so a bidder in this state has no front-end route. This part is code inspection and was not tested in a browser.

## Theme 2: ordering and allocation fairness

### T2a. A bot that lands one position ahead takes the victim's allocation

Both runs happen at second 800 (price exactly 0.006 ETH, full supply costs 0.6 ETH). Honest order: Alice 0.5 ETH, then Bob 0.3 ETH. Attacked order: Alice 0.5 ETH, bot 0.3 ETH, then Bob 0.3 ETH.

- Bob receives 16.6667 TST in the honest run (16.67% of supply) and 0 in the attacked run, where his bid reverts with `AuctionClosed`.
- The bot receives exactly Bob's tokens at the same clearing price. Alice's allocation and the total allocated are unchanged.

The bot's gain depends on a secondary-market price that this suite does not measure. The table is arithmetic on an assumed price:

| Assumed market price (ETH/TST) | Bot gain (ETH) |
|---|---|
| 0.006 | 0.0000 |
| 0.008 | 0.0333 |
| 0.012 | 0.1000 |

### T2b and T2c. Randomised order sweep

800 random bid sets (2 to 16 bidders; individual bids capped at 0.1, 0.2, 0.4 or 0.6 ETH, 200 sets per cap), all placed at second 800. Each set is run in submitted order, fully reversed, and with the last two submissions swapped. The generator is seeded with `keccak256("evidence-order-sweep-v1")`, so the run is reproducible.

Regimes: **oversubscribed** means the bids reach the cost of the supply at second 800, so bids are split or rejected. **decay-closed** means they do not, and the auction closes by price decay at a whole second, trimming a small rounding surplus from the newest commitment.

| Bid-size cap | Regime | Sets | Allocation changed by full reversal | Mean displaced (% of supply) | Max displaced (%) | Changed by last-two swap | Mean displaced by swap (%) | Max displaced by swap (%) |
|---|---|---|---|---|---|---|---|---|
| < 0.1 ETH | oversubscribed | 91 | 91 | 37.78 | 83.85 | 19 | 1.13 | 13.38 |
| < 0.1 ETH | decay-closed | 109 | 36 | 0.02 | 0.09 | 36 | 0.02 | 0.09 |
| < 0.2 ETH | oversubscribed | 149 | 149 | 73.32 | 100.00 | 30 | 1.86 | 27.10 |
| < 0.2 ETH | decay-closed | 51 | 25 | 0.02 | 0.11 | 25 | 0.02 | 0.11 |
| < 0.4 ETH | oversubscribed | 180 | 180 | 83.10 | 100.00 | 39 | 3.47 | 47.09 |
| < 0.4 ETH | decay-closed | 20 | 11 | 0.03 | 0.09 | 11 | 0.03 | 0.09 |
| < 0.6 ETH | oversubscribed | 194 | 194 | 92.98 | 100.00 | 22 | 3.39 | 77.38 |
| < 0.6 ETH | decay-closed | 6 | 3 | 0.01 | 0.05 | 3 | 0.01 | 0.05 |

- Uniform price: in all 7554 winning allocations checked, the charge equals exactly ceil(tokens × clearing price / 10^18). The clearing price did not depend on order in oversubscribed sets.
- 6832 bids were rejected across all runs because the auction had already closed.
- Decay-closed displacement never exceeded the analytic bound of 125,000,000,000,025,001 base units (0.125 TST, one second of price decay times the supply).
- Full reversal is an extreme permutation and overstates what one bot can do. The last-two swap models a single front-run and is the more relevant column.

## Theme 3: administrator control and proceeds recovery

### T3a. Ownership cannot be transferred or renounced

`transferOwnership` and `renounceOwnership` both revert with `OwnershipIsFixed`, even when called by the owner. The auction's `admin` equals the factory owner at creation.

### T3b. Proceeds locked when the fixed admin contract rejects ETH

A treasury contract with no way to receive ETH owns the factory. After a sale, `withdrawProceeds` reverts with `TransferFailed` immediately and 365 days later. Another address calling it reverts with `OnlyAdmin`. The bidder's claim succeeds, so the lock is limited to the proceeds (1 ETH in the test). When the treasury's own controller flips its acceptance flag, the same withdrawal succeeds. Permanence therefore depends on the admin contract's own code.

### T3c. What a holder of a stolen admin key can and cannot do

With the key, the attacker cancels all three scheduled auctions (each token supply is burned to zero). The team cannot remove the attacker because `transferOwnership` reverts. The attacker can create an auction with a misleading name ("Uniswap", "UNI") through the official factory, and `auctionCount()`/`auctionAt()` list it; the front end enumerates auctions this way (`web/src/chain.ts`, lines 168 to 171). Limits: after the attacker withdraws proceeds the contract still holds the full refund liability and the bidder claims everything; a started auction cannot be cancelled.

### T3d. Static check of the auction ABI

State-changing functions of `DutchAuction`: `bid`, `cancel`, `claim`, `claimTokens`, `finalize`, `withdrawProceeds`, `withdrawRefund`.
Functions whose name mentions admin or owner among them: none. The `admin` field is an `immutable` set in the constructor.

## Defences (negative controls)

A receiving contract re-enters from its ETH `receive()` hook. Every attempt must fail with OpenZeppelin's `ReentrancyGuardReentrantCall`, and the payout must happen exactly once.

| Attacker | Entry points tried | Blocked by the guard |
|---|---|---|
| Bidder, during `claim` / `withdrawRefund` | 6 | 6 |
| Admin, during `withdrawProceeds` | 4 | 4 |

Bidder entry points tried: `claim`, `claimTokens`, `withdrawRefund`, `finalize`, `bid`, `cancel`. Admin entry points tried: `withdrawProceeds`, `cancel`, `finalize`, `claim`. Final balances were asserted to the wei in each run.

## Stateful invariant testing

A handler drives random sequences of bids (single and in bursts), time advances, finalization, all three claim paths, proceeds withdrawal and cancellation from six addresses against a 16-commitment auction. After every call, 9 invariants are checked. Result: **all 9 held over 500 runs and 50,000 calls**.

- `invariant_capIsRespected`
- `invariant_contractIsSolvent`
- `invariant_entitlementsAreFrozenAfterFinalization`
- `invariant_ethIsConserved`
- `invariant_everyDepositIsChargedOrRefunded`
- `invariant_payoutsMatchEntitlementsExactlyOnce`
- `invariant_proceedsPaidAtMostOnce`
- `invariant_refundLiabilityMatchesUnpaidRefunds`
- `invariant_tokenSupplyIsConserved`

To check that the invariants can fail, each of eight deliberately broken copies of `DutchAuction` (built in a temporary directory) was run against the same suite.

| Mutant | Change | Detected by |
|---|---|---|
| M1 | token claim flag never set (tokens can be claimed repeatedly) | `invariant_payoutsMatchEntitlementsExactlyOnce` |
| M2 | refund claim flag never set | `invariant_payoutsMatchEntitlementsExactlyOnce`, `invariant_refundLiabilityMatchesUnpaidRefunds` |
| M3 | refund liability not reduced when a refund is paid | `invariant_contractIsSolvent`, `invariant_refundLiabilityMatchesUnpaidRefunds` |
| M4 | withdrawn proceeds not recorded (proceeds can be withdrawn repeatedly) | `invariant_contractIsSolvent`, `invariant_proceedsPaidAtMostOnce` |
| M5 | charge rounded down instead of up | `invariant_everyDepositIsChargedOrRefunded` |
| M6 | immediate overbid surplus counted twice (the class of defect found in the project audit) | `invariant_everyDepositIsChargedOrRefunded` |
| M7 | commitment cap check removed | `invariant_capIsRespected` |
| M8 | allocation rounded up instead of down | killed by uniform-price sweep |

8 of 8 mutants were detected. The unmodified contract passed.

## Static analysis (Slither 0.11.6)

Slither analysed the three contracts and their OpenZeppelin dependencies with 102 detectors and reported 33 results, none exploitable. Triage:

| Detector | Impact | Count | Triage |
|---|---|---|---|
| arbitrary-send-eth | High | 1 | `_sendEth` pays the caller, a recipient the caller chose for their own refund, or the fixed administrator. Each destination is chosen by the party entitled to the funds. Accepted. |
| incorrect-equality | Medium | 5 | Comparisons of amounts or elapsed time against zero, and one `assert` on a local surplus counter. None compares the contract balance, so forced ETH cannot break them. Accepted. |
| reentrancy-benign | Low | 4 | State written after `token.burnEscrow`, an external call to the auction's own token (a plain ERC-20 burn with no hooks). Every function is also `nonReentrant`. Accepted. |
| timestamp | Low | 19 | The price is defined as a function of `block.timestamp`. Intended. |
| cyclomatic-complexity | Informational | 1 | Informational: `_finalize` has complexity 12. |
| low-level-calls | Informational | 1 | Informational: the checked `call` in `_sendEth`. |
| cache-array-length | Optimization | 2 | Gas only: loop bounds read `.length` from storage in the two `finalize` loops. Not a security issue. |

Full output: `results/slither.json`.

## Ordering on a local node (T2d)

A local Anvil node (ordering strategy `fees`) receives three pending bids in the order Alice, Bob, bot, all in one block at second 800 of a fresh auction (price 0.006 ETH). Alice bids 0.5 ETH and Bob and the bot 0.3 ETH each. Only the priority fees differ between the two runs.

| Run | Priority fee (gwei): Alice / Bob / bot | Order executed | Bob's bid | Bob's tokens | Bot's tokens |
|---|---|---|---|---|---|
| bot pays the highest priority fee after Bob | 10 / 1 / 5 | alice → bot → bob | reverted | 0.0000 | 16.6667 |
| bot pays less than Bob (control) | 10 / 5 / 1 | alice → bob → bot | succeeded | 16.6667 | 0.0000 |

When the bot pays the higher fee, it runs before Bob although it arrived after him, Bob's transaction reverts (and still costs him gas), and the bot receives exactly the tokens Bob would have received. When it pays less, Bob wins. This reproduces T2a through a real node's transaction pool and not through a script's call order.

## Front-end behaviour (T1f, read from `web/src`)

- The contract functions the interface can call are `bid`, `claim`, `claimTokens`, `withdrawRefund`, `withdrawProceeds` and `cancel`, besides auction creation. `finalize` is never called directly.
- `settlementRecorded` is `rawStatus >= 4`, which is true only for the Finalized and Cancelled statuses of the contract's `Status` enum (Scheduled 0, Open 1, CapacityReached 2, Closed 3, Finalized 4, Cancelled 5).
- In status Closed (3), the interface offers only the combined `claim` button (`claimReady` is true when the wallet has accepted ETH). The token-only and refund-redirect rows render only when `settlementRecorded` is true.

## Scope

- The contract tests run in a simulated EVM. The ordering check (T2d) runs on a real local node. Neither shows how an attacker would act on a public network or what a token would trade for.
- Market-price sensitivity (T2a) and gas-price conversions (T1c) are arithmetic on stated inputs.
- Gas figures come from Foundry's EVM with the repository's Solidity settings. They exclude calldata costs apart from the 21,000 intrinsic gas noted in T1a.
- EIP-7825 (16,777,216 gas per transaction) is part of the Fusaka upgrade, which activated on Sepolia on 2025-10-14 07:36 UTC and on mainnet on 2025-12-03 21:49:11 UTC (EIP-7607, fetched 2026-11-26).
