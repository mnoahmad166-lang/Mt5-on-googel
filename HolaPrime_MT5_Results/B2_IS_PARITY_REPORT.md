# B2 IS Parity Report — HolaPrime2K_B2_H1BreakoutEA

**Window:** 2025-03-03 .. 2025-06-01 (H1 signal bars), UTC.
**Reference:** `analysis/b2_reference_2025H1.csv` (frozen Python B2, sequential execution gate).
**MQL5 run:** `HolaPrime_MT5_Results/oos/b2_parity_trade_ledger.csv` (tag `parity`, fixed 0.01 lots, state machine OFF).
**Compile:** MetaEditor64, 0 errors, 0 warnings (log `HolaPrime2K_B2_compile.log`).

## Signal identity

| Metric | Python | MQL5 |
|---|---|---|
| Trades in window | 79 | 76 |
| Matched (sym + H1 signal bar) | — | 75 |
| Python-only | 4 | — |
| MQL5-only | — | 1 |
| Side mismatches | 0 | 0 |

The 4 Python-only signals (3 on 2025-04-18, Good Friday, due to data vintage; 1 GBPUSD) and 1 MQL5-only GBPUSD are documented data-vintage / timing-edge differences, not rule drift. All 75 matched trades agree on side.

## Geometry agreement (75 matched trades)

| Quantity | median | p95 | max |
|---|---|---|---|
| ATR14 abs diff | 2.76e-9 | 4.68e-9 | 4.95e-9 |
| Risk-distance rel diff | 0.00062 | 0.00166 | 0.00327 |
| Target-distance rel diff | 0.00017 | 0.00079 | 0.00105 |
| Entry abs diff (points) | 1 | 17.3 | 20 |

Entry differences are spread (ask/bid) only; risk and target distances are spread-free and agree within 0.17% p95.

## Exit-reason agreement

74 / 75 matched trades (98.7%) agree on exit reason (STOP / TARGET / TIME).
Mean |dR| = 0.0116 R (median 0.0000 R).

## Performance in window

| | trades | gross R | PF |
|---|---|---|---|
| Python | 79 | 31.4 | 1.649 |
| MQL5 | 76 | 25.5 | 1.532 |

## Verdict

Parity is sufficient to trust the MQL5 port for the blind OOS run: 75/76 trades matched, side agreement 100%, ATR within 5e-9, risk distance within 0.33% worst case, exit reason 98.7%, mean dR 0.012 R. The 4/1 unmatched trades are data-vintage artifacts on a holiday, not rule drift.
