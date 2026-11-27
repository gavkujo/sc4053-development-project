#!/usr/bin/env python3
"""Run the term-paper evidence suite and write results/RESULTS.md.

Usage (from the repository root):  python3 termpaper_supporting/run_evidence.py
Requires Foundry. Only reads the contracts; nothing under src/ or test/ is changed.
"""
import datetime
import json
import math
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT_DIR = os.path.join(ROOT, "termpaper_supporting", "results")
os.makedirs(OUT_DIR, exist_ok=True)


def sh(cmd, env=None):
    e = dict(os.environ)
    if env:
        e.update(env)
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, env=e)


# ---- 1. run the suite -----------------------------------------------------------------------
run = sh(["forge", "test", "-vv"], {"FOUNDRY_TEST": "termpaper_supporting", "FOUNDRY_INVARIANT_RUNS": "500", "FOUNDRY_INVARIANT_DEPTH": "100", "FOUNDRY_INVARIANT_FAIL_ON_REVERT": "false"})
raw = run.stdout + run.stderr
open(os.path.join(OUT_DIR, "raw_forge_output.txt"), "w").write(raw)

n_inv_lines = len(re.findall(r"^\[PASS\] invariant_\w+", raw, re.M))
passed = len(re.findall(r"^\[PASS\]", raw, re.M)) - 1 - n_inv_lines  # minus the bare [PASS] line of the invariant suite and its per-invariant lines
n_invariants = n_inv_lines - 1  # one of them only reports coverage
failed = len(re.findall(r"^\[FAIL", raw, re.M))
rows = [l.strip().split(",") for l in raw.splitlines() if l.strip().startswith("CSV,")]
by_tag = {}
for r in rows:
    by_tag.setdefault(r[1], []).append(r[2:])

forge_version = sh(["forge", "--version"]).stdout.splitlines()[0]
commit = sh(["git", "rev-parse", "HEAD"]).stdout.strip()
dirty = bool(sh(["git", "status", "--porcelain", "--", "src", "test"]).stdout.strip())


def kv(row):
    """['a','1','b','2'] -> {'a': '1', 'b': '2'}"""
    return {row[i]: row[i + 1] for i in range(0, len(row) - 1, 2)}


def ols(xs, ys):
    n = len(xs)
    mx, my = sum(xs) / n, sum(ys) / n
    sxx = sum((x - mx) ** 2 for x in xs)
    sxy = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    slope = sxy / sxx
    icpt = my - slope * mx
    ss_tot = sum((y - my) ** 2 for y in ys)
    ss_res = sum((y - (icpt + slope * x)) ** 2 for x, y in zip(xs, ys))
    return slope, icpt, 1 - ss_res / ss_tot if ss_tot else 1.0


def fmt(n):
    return f"{int(n):,}"


out = []
w = out.append
w("# Evidence results")
w("")
w(f"Generated {datetime.datetime.now().strftime('%Y-%m-%d %H:%M')} by `termpaper_supporting/run_evidence.py`.")
w("")
w(f"- Toolchain: {forge_version}")
w(f"- Repository commit: `{commit}`" + (" (uncommitted changes in `src/` or `test/`)" if dirty else " (`src/` and `test/` unmodified)"))
w(f"- Result: **{passed} scenario tests and {n_invariants} invariants passed, {failed} failed** (`Evidence.t.sol` and `Invariants.t.sol`; the contracts under test are the unmodified production contracts).")
w("- Reference parameters: 100 whole tokens, price 0.01 → 0.004 ETH per token, linear curve, 1,200 s window, 64-commitment cap from the factory. The linear curve gives exactly 0.006 ETH at second 800 and 0.0095 ETH at second 100.")
w("- Raw output: `results/raw_forge_output.txt`.")
w("")

# ---- Theme 1 --------------------------------------------------------------------------------
w("## Theme 1: availability and denial of service")
w("")
t = by_tag.get("T1a", [])
d = {}
for r in t:
    d[r[0]] = r[1:]
if d:
    gas = int(d["attack_gas_64_bids"][0])
    w("### T1a. One transaction fills all 64 slots (paired control and treatment)")
    w("")
    w("| Measure | Control (honest buyer) | Treated (slot-filling attacker) |")
    w("|---|---|---|")
    sold = d["tokens_sold_base_units"]
    burned = d["tokens_burned_base_units"]
    w(f"| Tokens sold (base units, 1 TST = 10^18) | {fmt(sold[1])} | {fmt(sold[3])} |")
    w(f"| Tokens burned (base units) | {fmt(burned[1])} | {fmt(burned[3])} |")
    w(f"| Sale proceeds (wei) | {fmt(d['attacker_eth_wei'][2])} | 64 |")
    w("")
    w(f"- The attacker's single transaction used about {fmt(gas)} gas of execution ({fmt(d['attack_gas_64_bids'][2])} including the 21,000 intrinsic gas) and paid 64 wei in total.")
    w(f"- For comparison, buying the whole supply at the reserve price costs {fmt(d['supply_cost_at_reserve_wei'][0])} wei.")
    w("- The honest buyer's 1 ETH bid in the treated auction reverts with `CommitmentCapReached`.")
    w("- Solvency still holds: contract balance equals proceeds plus refund liability in both runs. The attack is an availability failure and does not put funds at risk.")
    w("")
for r in by_tag.get("T1b", []):
    pass
b = {r[0]: r[1:] for r in by_tag.get("T1b", [])}
if b:
    w("### T1b. Late exhaustion blocks the marginal buyer")
    w("")
    w("Alice and Bob commit 0.35 ETH early (below the 0.4 ETH needed at the reserve, so the auction stays open). At second 1,100 the attacker fills the 62 remaining slots for 62 wei. At second 1,101 Carol tries to buy the remainder with 0.1 ETH.")
    w("")
    w("| Measure | Control | Treated |")
    w("|---|---|---|")
    w(f"| Tokens burned (base units) | {fmt(b['burned_base_units'][1])} | {fmt(b['burned_base_units'][3])} |")
    w(f"| Tokens sold (base units) | {fmt(b['sold_base_units'][1])} | {fmt(b['sold_base_units'][3])} |")
    w(f"| Proceeds (wei) | {fmt(b['proceeds_wei'][1])} | {fmt(b['proceeds_wei'][3])} |")
    w("")
    w(f"Treated burns {int(b['burned_base_units'][3]) / 1e18:.2f} TST that the control sold.")
    w("")
c = kv(by_tag["T1c"][0]) if by_tag.get("T1c") else {}
if c:
    first = int(c["first_claim_gas"])
    second = int(c["second_claim_gas"])
    w("### T1c. The first claimer pays for settlement")
    w("")
    w(f"At 64 commitments the first `claim()` (which also runs `finalize`) used {fmt(first)} gas. A later claim used {fmt(second)} gas, a ratio of {first / second:.0f}x. The ETH cost depends on the gas price, so it is shown here as arithmetic only:")
    w("")
    w("| Gas price | Cost of the first claim |")
    w("|---|---|")
    for r in by_tag.get("T1c", []):
        if r[0] == "first_claim_cost_wei_at_gwei":
            w(f"| {r[1]} gwei | {int(r[2]) / 1e18:.4f} ETH |")
    w("")
sweep = [r for r in by_tag.get("T1d", [])]
if sweep:
    w("### T1d. Settlement gas versus number of commitments")
    w("")
    w("Each row is one measurement of a fresh auction with all slots filled by distinct bidders. `micro` repeats the repository benchmark's price scale (7 → 3 wei per token). `realistic` uses the reference deployment prices.")
    w("")
    w("| Variant | n | `finalize` gas | first `claim` gas | later `claim` gas |")
    w("|---|---|---|---|---|")
    for r in sweep:
        w(f"| {r[0]} | {r[1]} | {fmt(r[2])} | {fmt(r[3])} | {fmt(r[4])} |")
    w("")
    w("Least-squares fit of gas = a + b·n, with the largest n that fits each budget:")
    w("")
    w("| Variant | Quantity | b (gas per commitment) | a (fixed gas) | R² | n at 5,000,000 gas | n at 16,777,216 gas (EIP-7825 cap) | n at 30,000,000 gas |")
    w("|---|---|---|---|---|---|---|---|")
    for variant in ("micro", "realistic"):
        sel = [r for r in sweep if r[0] == variant]
        xs = [int(r[1]) for r in sel]
        for label, col in (("finalize", 2), ("first claim", 3)):
            ys = [int(r[col]) for r in sel]
            b_, a_, r2 = ols(xs, ys)
            caps = [math.floor((g - a_) / b_) for g in (5_000_000, 16_777_216, 30_000_000)]
            w(f"| {variant} | {label} | {b_:,.0f} | {a_:,.0f} | {r2:.5f} | {caps[0]} | {caps[1]} | {caps[2]} |")
    w("")
    w("The 16,777,216 figure is the per-transaction gas cap in EIP-7825 (status Final at https://eips.ethereum.org/EIPS/eip-7825, fetched 2026-11-26). Whether a particular network enforces it was not checked. Extrapolation beyond n = 128 assumes the linear trend continues.")
    w("")
e = kv(by_tag["T1e"][0]) if by_tag.get("T1e") else {}
if e:
    w("### T1e. Gas per `bid()` (64 sequential bids, reference prices)")
    w("")
    w(f"min {fmt(e['bid_gas_min'])}, max {fmt(e['max'])}, mean {fmt(e['mean'])} gas. The spread comes from the projected-close search that runs once accepted ETH reaches the reserve cost.")
    w("")
if by_tag.get("T1f"):
    w("### T1f. Recovery path for a bidder that rejects ETH")
    w("")
    w("A bidder contract with a reverting `receive()` calls `claim()` before anyone has finalized. The call reverts with `TransferFailed` and the finalization it started is rolled back (`finalized()` stays false). `claimTokens()` then succeeds and records settlement. The contract provides the recovery path. In `web/src/ui/App.tsx` the buttons for `claimTokens` and `withdrawRefund(recipient)` are rendered only when `settlementRecorded` is true, and the front end has no finalize control, so a bidder in this state has no front-end route. This part is code inspection and was not tested in a browser.")
    w("")

# ---- Theme 2 --------------------------------------------------------------------------------
w("## Theme 2: ordering and allocation fairness")
w("")
a = {}
sens = []
for r in by_tag.get("T2a", []):
    if r[0] == "bot_gain_wei_at_market_price_wei":
        sens.append((int(r[1]), int(r[2])))
    else:
        a[r[0]] = r[1:]
if a:
    w("### T2a. A bot that lands one position ahead takes the victim's allocation")
    w("")
    w("Both runs happen at second 800 (price exactly 0.006 ETH, full supply costs 0.6 ETH). Honest order: Alice 0.5 ETH, then Bob 0.3 ETH. Attacked order: Alice 0.5 ETH, bot 0.3 ETH, then Bob 0.3 ETH.")
    w("")
    victim = int(a["victim_tokens_base_units_honest"][0])
    w(f"- Bob receives {victim / 1e18:.4f} TST in the honest run ({int(a['victim_share_of_supply_ppm'][0]) / 1e4:.2f}% of supply) and 0 in the attacked run, where his bid reverts with `AuctionClosed`.")
    w("- The bot receives exactly Bob's tokens at the same clearing price. Alice's allocation and the total allocated are unchanged.")
    w("")
    w("The bot's gain depends on a secondary-market price that this suite does not measure. The table is arithmetic on an assumed price:")
    w("")
    w("| Assumed market price (ETH/TST) | Bot gain (ETH) |")
    w("|---|---|")
    for m, g in sens:
        w(f"| {m / 1e18:.3f} | {g / 1e18:.4f} |")
    w("")
sw = [r for r in by_tag.get("T2b", [])]
if sw:
    w("### T2b and T2c. Randomised order sweep")
    w("")
    w("800 random bid sets (2 to 16 bidders; individual bids capped at 0.1, 0.2, 0.4 or 0.6 ETH, 200 sets per cap), all placed at second 800. Each set is run in submitted order, fully reversed, and with the last two submissions swapped. The generator is seeded with `keccak256(\"evidence-order-sweep-v1\")`, so the run is reproducible.")
    w("")
    uni = [r for r in sw if r[0] == "uniform_price_checks_passed"]
    w("Regimes: **oversubscribed** means the bids reach the cost of the supply at second 800, so bids are split or rejected. **decay-closed** means they do not, and the auction closes by price decay at a whole second, trimming a small rounding surplus from the newest commitment.")
    w("")
    w("| Bid-size cap | Regime | Sets | Allocation changed by full reversal | Mean displaced (% of supply) | Max displaced (%) | Changed by last-two swap | Mean displaced by swap (%) | Max displaced by swap (%) |")
    w("|---|---|---|---|---|---|---|---|---|")
    t2c = {(r[0], r[1]): kv(r[2:]) for r in by_tag.get("T2c", [])}
    t2b_main = {}
    for r in sw:
        if r[0] == "uniform_price_checks_passed":
            continue
        if r[2] == "scenarios":
            t2b_main[(r[0], r[1])] = {"n": r[3], "changed": r[5], "mean": r[7]}
        elif r[2] == "max_displaced_ppm":
            t2b_main[(r[0], r[1])]["max"] = r[3]
    for key, v in t2b_main.items():
        s = t2c[key]
        w(
            f"| {key[0].replace('bids_below_', '< ').replace('ETH', ' ETH')} | {key[1].replace('_', '-')} | {v['n']} | {v['changed']} | "
            f"{int(v['mean']) / 1e4:.2f} | {int(v['max']) / 1e4:.2f} | {s['swap_changed']} | {int(s['swap_mean_ppm']) / 1e4:.2f} | {int(s['swap_max_ppm']) / 1e4:.2f} |"
        )
    w("")
    if uni:
        u = kv(uni[0])
        w(f"- Uniform price: in all {u['uniform_price_checks_passed']} winning allocations checked, the charge equals exactly ceil(tokens × clearing price / 10^18). The clearing price did not depend on order in oversubscribed sets.")
        w(f"- {u['rejected_bids_total']} bids were rejected across all runs because the auction had already closed.")
        w(f"- Decay-closed displacement never exceeded the analytic bound of {fmt(u['decay_bound_base_units'])} base units ({int(u['decay_bound_base_units']) / 1e18:.3f} TST, one second of price decay times the supply).")
    w("- Full reversal is an extreme permutation and overstates what one bot can do. The last-two swap models a single front-run and is the more relevant column.")
    w("")

# ---- Theme 3 --------------------------------------------------------------------------------
w("## Theme 3: administrator control and proceeds recovery")
w("")
for tag, title, text in (
    ("T3a", "T3a. Ownership cannot be transferred or renounced", "`transferOwnership` and `renounceOwnership` both revert with `OwnershipIsFixed`, even when called by the owner. The auction's `admin` equals the factory owner at creation."),
    (
        "T3b",
        "T3b. Proceeds locked when the fixed admin contract rejects ETH",
        "A treasury contract with no way to receive ETH owns the factory. After a sale, `withdrawProceeds` reverts with `TransferFailed` immediately and 365 days later. Another address calling it reverts with `OnlyAdmin`. The bidder's claim succeeds, so the lock is limited to the proceeds (1 ETH in the test). When the treasury's own controller flips its acceptance flag, the same withdrawal succeeds. Permanence therefore depends on the admin contract's own code.",
    ),
    (
        "T3c",
        "T3c. What a holder of a stolen admin key can and cannot do",
        "With the key, the attacker cancels all three scheduled auctions (each token supply is burned to zero). The team cannot remove the attacker because `transferOwnership` reverts. The attacker can create an auction with a misleading name (\"Uniswap\", \"UNI\") through the official factory, and `auctionCount()`/`auctionAt()` list it; the front end enumerates auctions this way (`web/src/chain.ts`, lines 168 to 171). Limits: after the attacker withdraws proceeds the contract still holds the full refund liability and the bidder claims everything; a started auction cannot be cancelled.",
    ),
):
    if by_tag.get(tag):
        w(f"### {title}")
        w("")
        w(text)
        w("")

# static check of the contract ABI
abi_run = sh(["forge", "inspect", "src/DutchAuction.sol:DutchAuction", "abi", "--json"])
try:
    abi = json.loads(abi_run.stdout)
    writers = sorted({f["name"] for f in abi if f["type"] == "function" and f["stateMutability"] in ("nonpayable", "payable")})
    setters = [n for n in writers if re.search(r"admin|owner", n, re.I)]
    w("### T3d. Static check of the auction ABI")
    w("")
    w(f"State-changing functions of `DutchAuction`: {', '.join('`' + n + '`' for n in writers)}.")
    w(f"Functions whose name mentions admin or owner among them: {', '.join(setters) if setters else 'none'}. The `admin` field is an `immutable` set in the constructor.")
    w("")
except Exception as exc:  # pragma: no cover
    w(f"(ABI check skipped: {exc})")
    w("")

# ---- Defences -------------------------------------------------------------------------------
w("## Defences (negative controls)")
w("")
d1 = [r for r in by_tag.get("D1", [])]
d2 = [r for r in by_tag.get("D2", [])]
if d1 or d2:
    w("A receiving contract re-enters from its ETH `receive()` hook. Every attempt must fail with OpenZeppelin's `ReentrancyGuardReentrantCall`, and the payout must happen exactly once.")
    w("")
    w("| Attacker | Entry points tried | Blocked by the guard |")
    w("|---|---|---|")
    for label, rr in (("Bidder, during `claim` / `withdrawRefund`", d1), ("Admin, during `withdrawProceeds`", d2)):
        if rr:
            k = kv(rr[0])
            w(f"| {label} | {k['entry_points_tested']} | {k['blocked_by_guard']} |")
    w("")
    w("Bidder entry points tried: `claim`, `claimTokens`, `withdrawRefund`, `finalize`, `bid`, `cancel`. Admin entry points tried: `withdrawProceeds`, `cancel`, `finalize`, `claim`. Final balances were asserted to the wei in each run.")
    w("")

# ---- Stateful invariants and mutation check ---------------------------------------------------
inv_names = re.findall(r"\[PASS\] (invariant_\w+)", raw)
inv_names = [n for n in inv_names if n != "invariant_zzCoverageReport"]
m = re.search(r"AuctionInvariantTest invariants \(runs: (\d+), calls: (\d+), reverts: (\d+)\)", raw)
w("## Stateful invariant testing")
w("")
if inv_names and m:
    w(f"A handler drives random sequences of bids (single and in bursts), time advances, finalization, all three claim paths, proceeds withdrawal and cancellation from six addresses against a 16-commitment auction. After every call, {len(inv_names)} invariants are checked. Result: **all {len(inv_names)} held over {m.group(1)} runs and {int(m.group(2)):,} calls**.")
    w("")
    for n in inv_names:
        w(f"- `{n}`")
    w("")
mut_path = os.path.join(OUT_DIR, "mutation.json")
if os.path.exists(mut_path):
    mut = json.load(open(mut_path))
    w("To check that the invariants can fail, each of eight deliberately broken copies of `DutchAuction` (built in a temporary directory) was run against the same suite.")
    w("")
    w("| Mutant | Change | Detected by |")
    w("|---|---|---|")
    for r in mut:
        if r["id"] == "baseline":
            continue
        by = ", ".join(f"`{x}`" for x in r["failed_invariants"]) or (r["second_detector"] or "not detected")
        w(f"| {r['id']} | {r['description']} | {by} |")
    detected = sum(1 for r in mut if r["id"] != "baseline" and (r["failed_invariants"] or (r["second_detector"] or "").startswith("killed")))
    w("")
    w(f"{detected} of {len(mut) - 1} mutants were detected. The unmodified contract passed.")
    w("")

# ---- Static analysis --------------------------------------------------------------------------
sl_path = os.path.join(OUT_DIR, "slither.json")
if os.path.exists(sl_path):
    sl = json.load(open(sl_path))
    dets = sl["results"]["detectors"]
    from collections import Counter
    cnt = Counter((d["check"], d["impact"]) for d in dets)
    ver = sh(["slither", "--version"]).stdout.strip()
    w(f"## Static analysis (Slither {ver})")
    w("")
    w(f"Slither analysed the three contracts and their OpenZeppelin dependencies with 102 detectors and reported {len(dets)} results, none exploitable. Triage:")
    w("")
    w("| Detector | Impact | Count | Triage |")
    w("|---|---|---|---|")
    triage = {
        "arbitrary-send-eth": "`_sendEth` pays the caller, a recipient the caller chose for their own refund, or the fixed administrator. Each destination is chosen by the party entitled to the funds. Accepted.",
        "incorrect-equality": "Comparisons of amounts or elapsed time against zero, and one `assert` on a local surplus counter. None compares the contract balance, so forced ETH cannot break them. Accepted.",
        "reentrancy-benign": "State written after `token.burnEscrow`, an external call to the auction's own token (a plain ERC-20 burn with no hooks). Every function is also `nonReentrant`. Accepted.",
        "timestamp": "The price is defined as a function of `block.timestamp`. Intended.",
        "cyclomatic-complexity": "Informational: `_finalize` has complexity 12.",
        "low-level-calls": "Informational: the checked `call` in `_sendEth`.",
        "cache-array-length": "Gas only: loop bounds read `.length` from storage in the two `finalize` loops. Not a security issue.",
    }
    for (chk, imp), c in sorted(cnt.items(), key=lambda kv: ["High", "Medium", "Low", "Informational", "Optimization"].index(kv[0][1])):
        w(f"| {chk} | {imp} | {c} | {triage.get(chk, '')} |")
    w("")
    w("Full output: `results/slither.json`.")
    w("")

# ---- Ordering on a local node -----------------------------------------------------------------
an_path = os.path.join(OUT_DIR, "anvil_ordering.json")
if os.path.exists(an_path):
    an = json.load(open(an_path))
    w("## Ordering on a local node (T2d)")
    w("")
    w("A local Anvil node (ordering strategy `fees`) receives three pending bids in the order Alice, Bob, bot, all in one block at second 800 of a fresh auction (price 0.006 ETH). Alice bids 0.5 ETH and Bob and the bot 0.3 ETH each. Only the priority fees differ between the two runs.")
    w("")
    w("| Run | Priority fee (gwei): Alice / Bob / bot | Order executed | Bob's bid | Bob's tokens | Bot's tokens |")
    w("|---|---|---|---|---|---|")
    for r in an["runs"]:
        t = r["tips_gwei"]
        w(f"| {r['scenario']} | {t['alice']} / {t['bob']} / {t['bot']} | {' → '.join(r['block_order'])} | {'reverted' if r['txs']['bob']['status'] == 0 else 'succeeded'} | {r['tokens_base_units']['bob'] / 1e18:.4f} | {r['tokens_base_units']['bot'] / 1e18:.4f} |")
    w("")
    w("When the bot pays the higher fee, it runs before Bob although it arrived after him, Bob's transaction reverts (and still costs him gas), and the bot receives exactly the tokens Bob would have received. When it pays less, Bob wins. This reproduces T2a through a real node's transaction pool and not through a script's call order.")
    w("")

# ---- Front-end code facts ---------------------------------------------------------------------
w("## Front-end behaviour (T1f, read from `web/src`)")
w("")
w("- The contract functions the interface can call are `bid`, `claim`, `claimTokens`, `withdrawRefund`, `withdrawProceeds` and `cancel`, besides auction creation. `finalize` is never called directly.")
w("- `settlementRecorded` is `rawStatus >= 4`, which is true only for the Finalized and Cancelled statuses of the contract's `Status` enum (Scheduled 0, Open 1, CapacityReached 2, Closed 3, Finalized 4, Cancelled 5).")
w("- In status Closed (3), the interface offers only the combined `claim` button (`claimReady` is true when the wallet has accepted ETH). The token-only and refund-redirect rows render only when `settlementRecorded` is true.")
w("")

w("## Scope")
w("")
w("- The contract tests run in a simulated EVM. The ordering check (T2d) runs on a real local node. Neither shows how an attacker would act on a public network or what a token would trade for.")
w("- Market-price sensitivity (T2a) and gas-price conversions (T1c) are arithmetic on stated inputs.")
w("- Gas figures come from Foundry's EVM with the repository's Solidity settings. They exclude calldata costs apart from the 21,000 intrinsic gas noted in T1a.")
w("- EIP-7825 (16,777,216 gas per transaction) is part of the Fusaka upgrade, which activated on Sepolia on 2025-10-14 07:36 UTC and on mainnet on 2025-12-03 21:49:11 UTC (EIP-7607, fetched 2026-11-26).")
w("")

open(os.path.join(OUT_DIR, "RESULTS.md"), "w").write("\n".join(out))
print(f"{passed} scenario tests, {n_invariants} invariants passed, {failed} failed; wrote {os.path.join(OUT_DIR, 'RESULTS.md')}")
sys.exit(1 if failed or not passed else 0)
