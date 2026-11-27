#!/usr/bin/env python3
"""Plot first-claim transaction gas against commitments for four bidder workloads (reference prices).

Reads results/gas_workloads.json written by run_gas_workloads.py. Gas includes the 21,000 intrinsic gas of a transaction.
"""
import json
import os

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
data = json.load(open(os.path.join(HERE, "results", "gas_workloads.json")))
INTRINSIC = 21_000
TX_CAP = 16_777_216
BUDGET = 5_000_000

style = {
    "all distinct": ("#b34700", "o", "one per bidder"),
    "half distinct": ("#7a1fa2", "s", "two per bidder"),
    "eight bidders": ("#00875a", "^", "eight bidders"),
    "one bidder": ("#444444", "D", "one bidder"),
}

plt.rcParams.update({"font.size": 7, "font.family": "serif", "axes.linewidth": 0.6})
fig, ax = plt.subplots(figsize=(3.4, 2.25))
for name, (color, marker, label) in style.items():
    pts = sorted([r for r in data["rows"] if r["realistic"] == 1 and r["workload"] == name], key=lambda r: r["n"])
    ax.plot([p["n"] for p in pts], [(p["first_claim"] + INTRINSIC) / 1e6 for p in pts], "-", marker=marker, color=color, lw=0.9, ms=2.8, label=label)

ax.axhline(TX_CAP / 1e6, color="#000000", ls="--", lw=0.7)
ax.text(556, TX_CAP / 1e6 + 0.35, "16.8M per-transaction limit", ha="right", va="bottom", fontsize=6)
ax.axvline(64, color="#888888", ls="-", lw=0.6)
ax.text(70, 13.0, "factory cap 64", ha="left", va="top", fontsize=6, color="#555555")

for c in data["crossings"]:
    if c["realistic"] == 1:
        color = style[c["workload"]][0]
        ax.plot([c["largest_n_that_fits"]], [c["tx_gas_at_that_n"] / 1e6], "o", mfc="white", mec=color, ms=4.5, mew=1.0, zorder=5)
        ax.text(c["largest_n_that_fits"] + 8, c["tx_gas_at_that_n"] / 1e6 - 1.6, f"{c['largest_n_that_fits']}", fontsize=6, color=color, ha="left", va="top")

ax.set_xlim(0, 560)
ax.set_ylim(0, 25)
ax.set_xlabel("commitments in the auction")
ax.set_ylabel("first-claim gas (millions)")
ax.legend(loc="upper left", bbox_to_anchor=(0.0, 1.0), ncol=2, fontsize=5.8, frameon=False, handlelength=1.6, columnspacing=1.2)
fig.tight_layout(pad=0.4)
fig.savefig(os.path.join(HERE, "results", "gas_workloads.pdf"))
fig.savefig(os.path.join(HERE, "results", "gas_workloads.png"), dpi=300)
print("wrote gas_workloads.pdf and gas_workloads.png")
