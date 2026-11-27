#!/usr/bin/env python3
"""Measure settlement gas for several workloads and sizes, fit lines, and locate where gas crosses a limit.

Usage (repository root):  python3 termpaper_supporting/run_gas_workloads.py
Writes termpaper_supporting/results/gas_workloads.json and gas_workloads.md
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "termpaper_supporting", "results")
INTRINSIC = 21_000          # base cost of a transaction, excluded from the in-EVM measurement
TX_CAP = 16_777_216         # EIP-7825 per-transaction gas limit
BUDGET = 5_000_000          # the project's gas budget for settlement
SIZES = [16, 32, 64, 128, 256, 300, 512]

cache = {}


def measure(n, k, realistic):
    key = (n, k, realistic)
    if key in cache:
        return cache[key]
    env = dict(os.environ)
    env.update({"FOUNDRY_TEST": "termpaper_supporting", "N": str(n), "BIDDERS": str(k), "REALISTIC": str(realistic)})
    r = subprocess.run(["forge", "test", "--match-test", "test_gasWorkload", "-vv"], cwd=ROOT, env=env, capture_output=True, text=True)
    m = re.search(r"CSV,GW,(\d+),(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)", r.stdout)
    if not m or "[FAIL" in r.stdout:
        print("FAILED", key, r.stdout[-600:], file=sys.stderr)
        raise SystemExit(1)
    v = list(map(int, m.groups()))
    row = {"realistic": v[0], "bidders": v[1], "n": v[2], "finalize": v[3], "first_claim": v[4], "burn": v[5], "claimer_has_refund": v[6]}
    cache[key] = row
    return row


def ols(xs, ys):
    n = len(xs)
    mx, my = sum(xs) / n, sum(ys) / n
    sxx = sum((x - mx) ** 2 for x in xs)
    b = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sxx
    a = my - b * mx
    ss_tot = sum((y - my) ** 2 for y in ys)
    ss_res = sum((y - (a + b * x)) ** 2 for x, y in zip(xs, ys))
    return b, a, 1 - ss_res / ss_tot


# workload name -> function giving the number of distinct bidders for a size n
WORKLOADS = {
    "one bidder": lambda n: 1,
    "eight bidders": lambda n: min(8, n),
    "half distinct": lambda n: max(1, n // 2),
    "all distinct": lambda n: n,
}

results = {"sizes": SIZES, "rows": [], "fits": [], "crossings": [], "checks": []}
for realistic in (0, 1):
    for name, kf in WORKLOADS.items():
        pts = []
        for n in SIZES:
            row = measure(n, kf(n), realistic)
            row["workload"] = name
            results["rows"].append(row)
            pts.append(row)
            print(f"{'realistic' if realistic else 'micro':9s} {name:14s} n={n:4d} finalize={row['finalize']:>10,} first_claim={row['first_claim']:>10,}", flush=True)
        xs = [p["n"] for p in pts]
        for col in ("finalize", "first_claim"):
            b, a, r2 = ols(xs, [p[col] for p in pts])
            fit = {"realistic": realistic, "workload": name, "quantity": col, "slope": b, "intercept": a, "r2": r2,
                   "n_at_tx_cap": int((TX_CAP - INTRINSIC - a) / b), "n_at_budget": int((BUDGET - INTRINSIC - a) / b)}
            results["fits"].append(fit)

# Direct bracketing of the crossing for the two workloads where it falls within reach of a direct measurement.
def crossing(name, realistic, lo, hi):
    kf = WORKLOADS[name]
    # largest n whose first claim fits in one transaction, found by bisection on direct measurements
    while hi - lo > 1:
        mid = (lo + hi) // 2
        row = measure(mid, kf(mid), realistic)
        if row["first_claim"] + INTRINSIC <= TX_CAP:
            lo = mid
        else:
            hi = mid
    below = measure(lo, kf(lo), realistic)["first_claim"] + INTRINSIC
    above = measure(hi, kf(hi), realistic)["first_claim"] + INTRINSIC
    return {"workload": name, "realistic": realistic, "largest_n_that_fits": lo, "tx_gas_at_that_n": below, "first_n_over": hi, "tx_gas_there": above}


for realistic in (0, 1):
    for name in ("all distinct", "half distinct"):
        results["crossings"].append(crossing(name, realistic, 64, 700))

# direct large-size checks for the cheaper workloads, to compare with their extrapolations
for realistic in (0, 1):
    for name, n in (("one bidder", 1000), ("eight bidders", 1000)):
        row = measure(n, WORKLOADS[name](n), realistic)
        row["workload"] = name
        results["checks"].append(row)
        print("check", realistic, name, n, row["first_claim"] + INTRINSIC, flush=True)

json.dump(results, open(os.path.join(OUT, "gas_workloads.json"), "w"), indent=1)

# markdown summary
md = ["# Settlement gas by workload", "",
      f"Gas is measured inside the EVM and excludes the {INTRINSIC:,} intrinsic gas of a transaction. Limits are compared after adding it. The per-transaction limit is {TX_CAP:,} (EIP-7825) and the project's budget is {BUDGET:,}.", ""]
for realistic in (0, 1):
    md += [f"## {'Reference prices' if realistic else 'Repository micro prices (about 7% of the ETH is trimmed)'}", "",
           "| Workload | Quantity | Gas per commitment | Fixed gas | R² | Commitments within 5M | Commitments within the transaction limit (fit) |",
           "|---|---|---|---|---|---|---|"]
    for f in results["fits"]:
        if f["realistic"] == realistic:
            md.append(f"| {f['workload']} | {f['quantity'].replace('_', ' ')} | {f['slope']:,.0f} | {f['intercept']:,.0f} | {f['r2']:.5f} | {f['n_at_budget']:,} | {f['n_at_tx_cap']:,} |")
    md.append("")
md += ["## Direct bisection for the transaction limit", "",
       "| Prices | Workload | Largest n whose first claim fits | Transaction gas there | Next n | Transaction gas there |", "|---|---|---|---|---|---|"]
for c in results["crossings"]:
    md.append(f"| {'reference' if c['realistic'] else 'micro'} | {c['workload']} | {c['largest_n_that_fits']} | {c['tx_gas_at_that_n']:,} | {c['first_n_over']} | {c['tx_gas_there']:,} |")
md += ["", "## Direct checks at 1,000 commitments", "", "| Prices | Workload | First claim gas incl. intrinsic |", "|---|---|---|"]
for c in results["checks"]:
    md.append(f"| {'reference' if c['realistic'] else 'micro'} | {c['workload']} | {c['first_claim'] + INTRINSIC:,} |")
open(os.path.join(OUT, "gas_workloads.md"), "w").write("\n".join(md) + "\n")
print("wrote gas_workloads.json and gas_workloads.md")
