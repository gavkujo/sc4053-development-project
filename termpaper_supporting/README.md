# Evidence suite

Foundry tests that support the term paper's claims about the Dutch auction contracts. They run against the unmodified contracts in `src/` and do not change `src/` or `test/`.

## Run

From the repository root:

```sh
python3 termpaper_supporting/run_evidence.py
```

This runs `FOUNDRY_TEST=termpaper_supporting forge test -vv`, saves the raw output to `results/raw_forge_output.txt`, and writes the tables to `results/RESULTS.md`. To run the tests alone:

```sh
FOUNDRY_TEST=termpaper_supporting forge test -vv
```

Test files are `Evidence.t.sol`, `Invariants.t.sol` and `GasWorkloads.t.sol`. The ordering sweep deploys about 2,400 auctions and takes about a minute.

## Contents

| Group | Tests | What they support |
|---|---|---|
| T1 | `test_T1_*` | Slot exhaustion, late exhaustion, first-claimer cost, gas scaling, per-bid gas, recovery path for an ETH-rejecting bidder |
| T2 | `test_T2_*` | Front-running displacement, randomised order sweep |
| T3 | `test_T3_*` | Fixed ownership, proceeds locked by an ETH-rejecting admin, stolen-key capabilities |
| D | `test_D_*` | Reentrancy negative controls for bidders and the admin |
| Invariants | `Invariants.t.sol` | Nine stateful invariants over random action sequences |

Other scripts (run from the repository root):

| Script | Purpose |
|---|---|
| `run_mutation.py` | Runs the invariants against eight deliberately broken copies of the contract, built in a temporary directory |
| `anvil_ordering.py` | Starts a local Anvil node and shows that priority fee decides which pending bid runs first |
| `run_gas_workloads.py` | Runs `GasWorkloads.t.sol` for four bidder workloads, seven sizes and two price scales, and bisects the largest first claim that fits the 16,777,216 gas per-transaction limit |
| `make_gas_workloads_figure.py` | Draws Figure 2 of the paper, first-claim gas against commitments |
| `make_attack_cost_figure.py` | Draws Figure 1 of the paper, the attack cost against gas price |

Slither was run with `slither . --filter-paths "lib|test|script|termpaper_supporting" --json termpaper_supporting/results/slither.json`.

`results/RESULTS.md` lists the measured values and the limits of what they show.
