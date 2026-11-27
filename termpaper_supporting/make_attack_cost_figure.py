#!/usr/bin/env python3
"""Plot the cost of the slot-exhaustion attack against the value it destroys.

The attack used 4,152,731 gas of execution plus 21,000 intrinsic gas (test_T1_singleTransactionSlotExhaustion).
The reference lines are the proceeds a sold-out sale yields at the reserve price (100 tokens x 0.004 ETH)
and the proceeds of the control run at second 100 (0.95 ETH).
"""
import os

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
GAS = 4_152_731 + 21_000
RESERVE_VALUE = 0.4
CONTROL_VALUE = 0.95

xs = [g for g in range(0, 241)]
cost = [GAS * g * 1e9 / 1e18 for g in xs]

plt.rcParams.update({"font.size": 7, "font.family": "serif", "axes.linewidth": 0.6})
fig, ax = plt.subplots(figsize=(3.4, 2.05))
ax.plot(xs, cost, "-", color="#b34700", lw=1.1, label="cost of the attack")
ax.fill_between(xs, cost, [RESERVE_VALUE] * len(xs), where=[c < RESERVE_VALUE for c in cost],
                color="#00875a", alpha=0.12, linewidth=0)
ax.axhline(CONTROL_VALUE, color="#00875a", ls="--", lw=0.8)
ax.axhline(RESERVE_VALUE, color="#00875a", ls=":", lw=0.9)
ax.text(3, CONTROL_VALUE + 0.02, "proceeds of the control sale, 0.95 ETH", ha="left", va="bottom", color="#00875a", fontsize=6)
ax.text(238, RESERVE_VALUE - 0.03, "proceeds at reserve, 0.4 ETH", ha="right", va="top", color="#00875a", fontsize=6)

cross = RESERVE_VALUE * 1e18 / GAS / 1e9
ax.plot([cross], [RESERVE_VALUE], "o", color="#b34700", ms=3)
ax.text(cross + 5, RESERVE_VALUE - 0.19, f"equal at {cross:.0f} gwei", ha="left", va="top", fontsize=6, color="#b34700")
for g in (1, 25):
    ax.plot([g], [GAS * g * 1e9 / 1e18], "o", color="#b34700", ms=2.6)
ax.text(30, 0.045, "25 gwei costs 0.10 ETH", ha="left", va="center", fontsize=6, color="#b34700")

ax.set_xlim(0, 240)
ax.set_ylim(0, 1.1)
ax.set_xlabel("gas price (gwei)")
ax.set_ylabel("ETH")
fig.tight_layout(pad=0.4)
fig.savefig(os.path.join(HERE, "results", "attack_cost.pdf"))
fig.savefig(os.path.join(HERE, "results", "attack_cost.png"), dpi=300)
print("wrote attack_cost.pdf and attack_cost.png; crossing at", round(cross, 1), "gwei")
