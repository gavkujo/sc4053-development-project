#!/usr/bin/env python3
"""Mutation check: do the stateful invariants detect deliberately broken copies of DutchAuction?

Each mutant is built in a temporary copy of the project, so nothing in the repository changes.
Usage (repository root):  python3 termpaper_supporting/run_mutation.py
Writes termpaper_supporting/results/mutation.json
"""
import json
import os
import re
import shutil
import subprocess
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "termpaper_supporting", "results", "mutation.json")

# (id, description, old text, new text). Each old text must occur exactly once.
MUTANTS = [
    ("M1", "token claim flag never set (tokens can be claimed repeatedly)",
     "        if (amount != 0) tokensClaimed[bidder] = true;", "        if (amount != 0) {}"),
    ("M2", "refund claim flag never set",
     "            refundClaimed[bidder] = true;\n", ""),
    ("M3", "refund liability not reduced when a refund is paid",
     "            totalRefundLiability -= amount;\n", ""),
    ("M4", "withdrawn proceeds not recorded (proceeds can be withdrawn repeatedly)",
     "        proceedsWithdrawn += availableWei;\n", ""),
    ("M5", "charge rounded down instead of up",
     "uint256 chargedWei = Math.mulDiv(allocated, price, TOKEN_UNIT, Math.Rounding.Ceil);",
     "uint256 chargedWei = Math.mulDiv(allocated, price, TOKEN_UNIT, Math.Rounding.Floor);"),
    ("M6", "immediate overbid surplus counted twice (the class of defect found in the project audit)",
     "            bidderRefund += immediateExcessRefundWei[bidder];\n",
     "            bidderRefund += immediateExcessRefundWei[bidder];\n            bidderRefund += immediateExcessRefundWei[bidder];\n"),
    ("M7", "commitment cap check removed",
     "        if (_commitments.length >= commitmentCap) revert CommitmentCapReached();\n", ""),
    ("M8", "allocation rounded up instead of down",
     "uint256 allocated = Math.mulDiv(budgetWei, TOKEN_UNIT, price);",
     "uint256 allocated = Math.mulDiv(budgetWei, TOKEN_UNIT, price, Math.Rounding.Ceil);"),
]

ENV = {
    "FOUNDRY_TEST": "termpaper_supporting",
    "FOUNDRY_INVARIANT_RUNS": "500",
    "FOUNDRY_INVARIANT_DEPTH": "100",
    "FOUNDRY_INVARIANT_FAIL_ON_REVERT": "false",
}


def run_in(copy, extra):
    env = dict(os.environ)
    env.update(ENV)
    return subprocess.run(["forge", "test"] + extra, cwd=copy, env=env, capture_output=True, text=True).stdout


def build_copy(mutant):
    d = tempfile.mkdtemp(prefix="mut_")
    for name in ("foundry.toml", "remappings.txt"):
        shutil.copy(os.path.join(ROOT, name), d)
    os.symlink(os.path.join(ROOT, "lib"), os.path.join(d, "lib"))
    shutil.copytree(os.path.join(ROOT, "src"), os.path.join(d, "src"))
    os.makedirs(os.path.join(d, "termpaper_supporting"))
    for f in ("Invariants.t.sol", "Evidence.t.sol"):
        shutil.copy(os.path.join(ROOT, "termpaper_supporting", f), os.path.join(d, "termpaper_supporting", f))
    if mutant:
        p = os.path.join(d, "src", "DutchAuction.sol")
        s = open(p).read()
        assert s.count(mutant[2]) == 1, (mutant[0], s.count(mutant[2]))
        open(p, "w").write(s.replace(mutant[2], mutant[3]))
    return d


results = []
for m in [None] + MUTANTS:
    copy = build_copy(m)
    try:
        out = run_in(copy, ["--match-contract", "AuctionInvariantTest", "-vv"])
        failed = sorted(set(re.findall(r"\[FAIL[^\]]*\]\s*(invariant_\w+)", out)) | set(re.findall(r"^\[FAIL.*?(invariant_\w+)", out, re.M)))
        killed_by = failed
        second = None
        if m and not killed_by:
            # Survived the invariants: try the randomised uniform-price sweep as a second detector.
            out2 = run_in(copy, ["--match-test", "test_T2_orderSensitivitySweep", "-vv"])
            second = "killed by uniform-price sweep" if "[FAIL" in out2 else "survived"
        compiled = "Compiler run failed" not in out
        results.append({
            "id": m[0] if m else "baseline",
            "description": m[1] if m else "unmodified contract",
            "compiled": compiled,
            "failed_invariants": killed_by,
            "second_detector": second,
        })
        print(results[-1])
    finally:
        shutil.rmtree(copy, ignore_errors=True)

json.dump(results, open(OUT, "w"), indent=1)
print("wrote", OUT)
