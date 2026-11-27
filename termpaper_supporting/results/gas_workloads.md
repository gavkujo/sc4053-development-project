# Settlement gas by workload

Gas is measured inside the EVM and excludes the 21,000 intrinsic gas of a transaction. Limits are compared after adding it. The per-transaction limit is 16,777,216 (EIP-7825) and the project's budget is 5,000,000.

## Repository micro prices (about 7% of the ETH is trimmed)

| Workload | Quantity | Gas per commitment | Fixed gas | R² | Commitments within 5M | Commitments within the transaction limit (fit) |
|---|---|---|---|---|---|---|
| one bidder | finalize | 5,215 | 257,014 | 1.00000 | 905 | 3,163 |
| one bidder | first claim | 5,215 | 345,142 | 1.00000 | 888 | 3,146 |
| eight bidders | finalize | 5,447 | 726,886 | 0.99929 | 780 | 2,942 |
| eight bidders | first claim | 5,508 | 785,584 | 0.99877 | 761 | 2,899 |
| half distinct | finalize | 33,962 | 229,988 | 1.00000 | 139 | 486 |
| half distinct | first claim | 33,962 | 283,339 | 1.00000 | 138 | 485 |
| all distinct | finalize | 58,591 | 243,991 | 1.00000 | 80 | 281 |
| all distinct | first claim | 58,591 | 297,342 | 1.00000 | 79 | 280 |

## Reference prices

| Workload | Quantity | Gas per commitment | Fixed gas | R² | Commitments within 5M | Commitments within the transaction limit (fit) |
|---|---|---|---|---|---|---|
| one bidder | finalize | 4,959 | 215,944 | 1.00000 | 960 | 3,335 |
| one bidder | first claim | 4,959 | 276,595 | 1.00000 | 948 | 3,323 |
| eight bidders | finalize | 4,980 | 600,506 | 0.99979 | 879 | 3,244 |
| eight bidders | first claim | 4,975 | 660,905 | 0.99987 | 867 | 3,235 |
| half distinct | finalize | 32,361 | 162,402 | 1.00000 | 148 | 512 |
| half distinct | first claim | 32,357 | 222,801 | 1.00000 | 146 | 510 |
| all distinct | finalize | 59,743 | 162,402 | 1.00000 | 80 | 277 |
| all distinct | first claim | 59,738 | 222,801 | 1.00000 | 79 | 276 |

## Direct bisection for the transaction limit

| Prices | Workload | Largest n whose first claim fits | Transaction gas there | Next n | Transaction gas there |
|---|---|---|---|---|---|
| micro | all distinct | 280 | 16,728,591 | 281 | 16,788,313 |
| micro | half distinct | 484 | 16,746,393 | 485 | 16,778,829 |
| reference | all distinct | 275 | 16,737,950 | 276 | 16,797,672 |
| reference | half distinct | 509 | 16,775,810 | 510 | 16,808,055 |

## Direct checks at 1,000 commitments

| Prices | Workload | First claim gas incl. intrinsic |
|---|---|---|
| micro | one bidder | 5,584,647 |
| micro | eight bidders | 6,135,412 |
| reference | one bidder | 5,256,595 |
| reference | eight bidders | 5,639,936 |
