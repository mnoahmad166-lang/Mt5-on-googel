# FINAL COMPARISON REPORT — Hola Prime $2K, MT5 real-tick replay (reconciled)

**Status date:** 2026-12-02
**Scope:** Phase 2 — full batch, 3 profiles x 422 OOS windows = 1,266 challenge simulations per mode
**Engine:** MetaTrader 5 build 6361 (Hola Prime), Strategy Tester, Model=4 (every tick based on real ticks), leverage 1:100, deposit 2,000 USD
**EA:** ea/HolaPrime2K_PortfolioEA.ex5 (0 errors / 0 warnings), source ea/HolaPrime2K_PortfolioEA.mq5

## 1. Provenance verification

Both modes were verified by rerunning the full batch with explicit InpGuardMode and InpAggRiskCapPct inputs, confirmed in run logs:

- **Mode 0 (Python-Parity):** InpGuardMode=0, InpAggRiskCapPct=0.0. Verified: 0 RISK_CAP rejections in all tester logs. Results in `mode0_python_parity/profile_{A,B,C}/`.
- **Mode 1 (Hola-Overlay):** InpGuardMode=1, InpAggRiskCapPct=0.75. Verified: RISK_CAP rejections present in tester logs (48+ per segment). Results in `mode1_hola_overlay/profile_{A,B,C}/` (copied from verified hola_backup with tester-log evidence).

Each profile/mode contains exactly 422 unique window rows with matching ledgers and equity curves.

## 2. Data coverage (accurate)

- XAUUSD and USDJPY: real ticks begin 2025-03-03. Windows starting before 2025-03-03 lack real-tick coverage for these symbols.
- NASUSD: no real-tick history exists; uses generated ticks for all windows.
- The batch is NOT uniformly real-tick. Earlier windows (2025-01-01 to 2025-03-02) use generated ticks for XAUUSD/USDJPY.

## 3. Headline results

### Mode 0 (Python-Parity): guard = 0.96*start+5, no aggregate cap

| Profile | Windows | Pass | Pass % | Fail | Fail % | Not passed | Not passed % | Trades | Guard trips | Risk-cap rej |
|---|---|---|---|---|---|---|---|---|---|---|
| A | 422 | 0 | 0.00 | 383 | 90.76 | 39 | 9.24 | 3,640 | 0 | 0 |
| B | 422 | 0 | 0.00 | 359 | 85.07 | 63 | 14.93 | 6,744 | 0 | 0 |
| C | 422 | 0 | 0.00 | 351 | 83.18 | 71 | 16.82 | 7,593 | 0 | 0 |
| Total | 1,266 | 0 | 0.00 | 1,093 | 86.34 | 173 | 13.66 | 17,977 | 0 | 0 |

Reconciliation errors: 0 (A), 3 (B, max delta 0.05), 0 (C).

### Mode 1 (Hola-Overlay): $5/$6 guard, 0.75% aggregate cap

| Profile | Windows | Pass | Pass % | Fail | Fail % | Not passed | Not passed % | Trades | Guard trips | Risk-cap rej |
|---|---|---|---|---|---|---|---|---|---|---|
| A | 422 | 0 | 0.00 | 246 | 58.29 | 176 | 41.71 | 8,322 | 2,421 | 4,684 |
| B | 422 | 0 | 0.00 | 59 | 13.98 | 363 | 86.02 | 18,811 | 5,397 | 24,359 |
| C | 422 | 0 | 0.00 | 30 | 7.11 | 392 | 92.89 | 18,831 | 6,127 | 27,369 |
| Total | 1,266 | 0 | 0.00 | 335 | 26.46 | 931 | 73.54 | 45,964 | 13,945 | 56,412 |

Reconciliation errors: 0 (A), 0 (B), 5 (C, max delta 0.06).

## 4. Mode comparison interpretation

Mode 0 and Mode 1 differ in guard and risk-cap rules:
- Mode 0 uses a catastrophic-loss guard (96% of day-start balance + $5 buffer, checked before exits) and no aggregate risk cap. This matches Python G.replay behavior.
- Mode 1 uses a tight daily guard ($5/$6 from day-start, checked after stops/targets) and a 0.75% aggregate open-risk cap.

This comparison is a **rule-set sensitivity result**, not an isolated real-tick or spread sensitivity test. The difference in pass/fail counts reflects the guard tightness and risk-cap interaction, not market data differences (both use the same ticks).

Key observations:
- Mode 0 has more failures (1,093 vs 335) because the parity guard rarely triggers (threshold 1925 vs actual min equity 1964), so positions are not protected from drawdowns that the Hola guard would catch.
- Mode 1 has more not-passed (931 vs 173) because the tight $5/$6 guard idles trading days, leading to inactivity breaches.
- Mode 1 generates more trades (45,964 vs 17,977) because the aggregate cap allows more concurrent positions.

## 5. Validation audit

See `validation_audit.md` for detailed trace evidence. Summary:
- BE_BUF=1.0: VERIFIED (concrete TP2 trade trace showing stop moved to entry + 1.0*initial_stop_distance)
- Guard ordering (both modes): UNPROVEN (no tick-level ordering evidence in artifacts)
- ORB rollover reset: UNPROVEN (no per-day reset traces)
- Simultaneous X-J-N + ORB: UNPROVEN (no concurrent occupancy trace)
- EOD flatten: PARTIALLY VERIFIED (EOD_FLATTEN exits exist, timing not confirmed)

## 6. Reconciliation

- All window rows: 422 per profile per mode (1,266 per mode, 2,532 total)
- Ledger-to-balance reconciliation: max abs delta 0.05 USD (Mode 0 B), 0.06 (Mode 1 C)
- No zero prices in trade ledgers
- Unique window keys: 422 per profile (duplicate-free)
" "instructions">
Regenerate final comparison report with verified mode-specific data