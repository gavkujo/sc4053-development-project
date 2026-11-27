#!/usr/bin/env python3
"""Check on a real node that priority fee, not arrival order, decides which bid runs first.

Starts a local Anvil node (Foundry's default ordering strategy is by priority fee), deploys the
unmodified factory, creates an auction, and submits three pending bids to the node's pool in one
order while paying fees in another. The node then mines one block and we read what happened.
Anvil's account keys are Foundry's public test keys.

Usage (repository root):  python3 termpaper_supporting/anvil_ordering.py
Writes termpaper_supporting/results/anvil_ordering.json
"""
import json
import os
import re
import subprocess
import time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "termpaper_supporting", "results", "anvil_ordering.json")
PORT = 8546
URL = f"http://127.0.0.1:{PORT}"

KEYS = {
    "admin": "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80",
    "alice": "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d",
    "bob": "0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a",
    "bot": "0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6",
}
GWEI = 10**9


def sh(args, check=True):
    r = subprocess.run(args, cwd=ROOT, capture_output=True, text=True)
    if check and r.returncode != 0:
        raise RuntimeError(f"{' '.join(args)}\n{r.stdout}\n{r.stderr}")
    return r.stdout.strip()


def cast(*args):
    return sh(["cast", *args, "--rpc-url", URL])


def address_of(key):
    return sh(["cast", "wallet", "address", "--private-key", key])


def uint(s):
    return int(s.split()[0])


ADDR = {name: address_of(k) for name, k in KEYS.items()}

anvil = subprocess.Popen(["anvil", "--port", str(PORT), "--silent", "--order", "fees"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(50):
        r = subprocess.run(["cast", "block-number", "--rpc-url", URL], capture_output=True, text=True)
        if r.returncode == 0:
            break
        time.sleep(0.2)

    out = sh(["forge", "create", "src/AuctionFactory.sol:AuctionFactory", "--rpc-url", URL,
              "--private-key", KEYS["admin"], "--broadcast", "--json"])
    factory = json.loads(out)["deployedTo"]

    def scenario(index, label, tips):
        """tips: priority fee (gwei) paid by alice, bob, bot. Arrival order is always alice, bob, bot."""
        cast("rpc", "evm_setAutomine", "true")
        cast("send", factory, "createAuction((string,string,uint256,uint256,uint256,uint8,uint64))",
             '("Test Token","TST",100,10000000000000000,4000000000000000,0,0)', "--private-key", KEYS["admin"])
        auction = cast("call", factory, "auctionAt(uint256)(address)", str(index))
        start = uint(cast("call", auction, "startTime()(uint64)"))
        cast("rpc", "evm_setAutomine", "false")
        cast("rpc", "evm_setNextBlockTimestamp", str(start + 800))

        sent = {}
        for who, value in (("alice", "0.5ether"), ("bob", "0.3ether"), ("bot", "0.3ether")):
            h = cast("send", auction, "bid()", "--value", value, "--private-key", KEYS[who], "--async",
                     "--priority-gas-price", str(tips[who] * GWEI), "--gas-price", str((20 + tips[who]) * GWEI), "--gas-limit", "400000")
            sent[who] = h
        cast("rpc", "evm_mine")

        result = {"scenario": label, "tips_gwei": tips, "arrival_order": list(sent.keys()), "txs": {}}
        for who, h in sent.items():
            rc = json.loads(cast("receipt", h, "--json"))
            result["txs"][who] = {
                "status": int(rc["status"], 16) if isinstance(rc["status"], str) else int(rc["status"]),
                "index_in_block": int(rc["transactionIndex"], 16) if isinstance(rc["transactionIndex"], str) else int(rc["transactionIndex"]),
            }
        result["block_order"] = [w for w, _ in sorted(result["txs"].items(), key=lambda kv: kv[1]["index_in_block"])]

        cast("rpc", "evm_setNextBlockTimestamp", str(start + 1200))
        cast("rpc", "evm_setAutomine", "true")
        cast("send", auction, "finalize()", "--private-key", KEYS["admin"])
        result["price_wei_per_token"] = uint(cast("call", auction, "finalPriceWeiPerToken()(uint256)"))
        result["tokens_base_units"] = {
            who: uint(cast("call", auction, "tokenEntitlement(address)(uint256)", ADDR[who])) for who in ("alice", "bob", "bot")
        }
        return result

    runs = [
        scenario(0, "bot pays the highest priority fee after Bob", {"alice": 10, "bob": 1, "bot": 5}),
        scenario(1, "bot pays less than Bob (control)", {"alice": 10, "bob": 5, "bot": 1}),
    ]
    json.dump({"factory": factory, "runs": runs}, open(OUT, "w"), indent=1)
    print(json.dumps({"runs": runs}, indent=1))
finally:
    anvil.terminate()
