# B2 Blind OOS Report — HolaPrime2K_B2_H1BreakoutEA

**Holdout window (now spent):** 2026-06-01 .. 2026-11-30 (UTC), XAUUSD/EURUSD/GBPUSD/USDJPY/NASUSD/U30USD, H1 bars.
**Risk:** 0.75% and 0.50% of a $2,000 notional (fixed-notional sizing; $15 / $10 per R).
**Model:** 1-minute OHLC (Model=1), $10,000? no — Deposit=$2,000, leverage 1:100, history quality 100%.
**EA:** `HolaPrime_MT5_Results/ea/HolaPrime2K_B2_H1BreakoutEA.mq5`, compiled 0 errors / 0 warnings, staged in `MQL5/Experts/`.

Frozen B2 rules (verbatim, untuned): H1 20-bar ATR(20) compression <= 20th pct of trailing 100 H1 bars on the signal bar and the bar before; 20-bar Donchian channel of previous completed bars; signal close outside channel with body >= 0.6 * range; stop 1.5 ATR, target 3.0 R; raw-signal cooldown 4 H1 bars; one position per symbol (sequential); time stop 2880 M1 bars. InpDailyProfitLockUSD = 0.

Embedded Hola Prime $2K state machine (immutable): $2,000 start; Phase 1 target $2,160 then reset to $2,000 at next 17:00 NY; Phase 2 target $2,100; $1,800 static equity floor; 5% daily floor measured at 17:00 NY; 3 active days per phase; 30-day inactivity breach. Server clock treated as UTC+3 fixed.

## Result summary

| Metric | 0.75% risk | 0.50% risk |
|---|---|---|
| Closed trades | 148 | 148 |
| Profit factor | 0.830 | 0.830 |
| Net R | -19.5 R | -19.5 R |
| Net USD | -314.06 | -206.69 |
| Final balance | 1705.84 | 1815.52 |
| Win rate | 22.30% | 22.30% |
| Max drawdown (R, cumulative) | -35.2 R | -35.2 R |

Risk sizing is fixed-notional, so the trade stream and R-multiples are identical; only the USD scaling differs.

## By symbol (0.75% / 0.50%, identical trade stream)

| Symbol | Trades | PF | Net R | Win % |
|---|---|---|---|---|
| EURUSD | 21 | 0.499 | -9.0 | 14.3 |
| GBPUSD | 26 | 1.024 | +0.5 | 26.9 |
| NASUSD | 22 | 0.761 | -3.9 | 22.7 |
| U30USD | 18 | 1.499 | +6.0 | 33.3 |
| USDJPY | 36 | 0.600 | -12.0 | 16.7 |
| XAUUSD | 25 | 0.947 | -1.0 | 24.0 |

## IS vs OOS (full dataset 2024-11-01 .. 2026-11-30)

| Segment | Trades | PF | Net R | Win % | Net USD |
|---|---|---|---|---|---|
| IS (<=2026-05-31) | 496 | 1.564 | +180.4 | 35.28 | +2624.83 |
| OOS (2026-06-01+) | 148 | 0.830 | -19.5 | 22.30 | -311.51 |
| Full | 644 | 1.371 | +160.9 | 32.30 | +2313.32 |

IS edge does not survive the holdout: PF falls from 1.564 to 0.830, win rate from 35.3% to 22.3%, net R from +180.4 to -19.5.

## Rolling 2-month challenge pass rates (blind OOS)

Evaluator `analysis/b2_oos_windows.py` applied the immutable $2K state machine to all rolling 2-month windows inside 2026-06-01 .. 2026-11-30 (122 windows per mode). Two floating-equity conventions bracket the truth.

0.75% risk:

| Mode | Windows | Passed | Pass % | Failed | Not passed by window |
|---|---|---|---|---|---|
| realized (upper bound) | 122 | 0 | 0.0 | 93 | 29 |
| mark-to-stop (lower bound) | 122 | 0 | 0.0 | 107 | 15 |

0.50% risk:

| Mode | Windows | Passed | Pass % | Failed | Not passed by window |
|---|---|---|---|---|---|
| realized (upper bound) | 122 | 0 | 0.0 | 27 | 95 |
| mark-to-stop (lower bound) | 122 | 0 | 0.0 | 48 | 74 |

Median trades per window: 48. **0 / 122 windows pass at either risk, under either equity convention.**

## Machine-on run (embedded state machine, full OOS window)

InpStateMachine = true, InpRiskPct = 0.75%, 2026-06-01 .. 2026-11-30.

HP2K machine: attempts = 4, phase passes = 2, fail_daily = 0, fail_static = 2, fail_inactive = 0, final virtual balance = 1944.51 USD.

Attempt log:
- Attempt 1: FAIL_STATIC_FLOOR at 1799.52 (13 active days)
- Attempt 2: FAIL_STATIC_FLOOR at 1798.52 (40 active days)
- Attempt 3: PASS_PHASE1 then PASS_PHASE2 (challenge passed, attempt 3)
- Attempt 4: started, unresolved by window end (final balance 1944.51)

So 1 of 4 attempts completed both phases; 2 failed the static floor; the final attempt is unresolved. No clean "challenge passed and stopped" outcome — the rolling-window metric (0/122) is the relevant one for prop-firm evaluation.

## Verdict

B2's IS edge (PF 1.564, +180.4 R) does not survive the blind holdout (PF 0.830, -19.5 R). Under the immutable Hola Prime $2K state machine, **0 of 122 rolling 2-month windows pass** at 0.75% or 0.50% risk, under both realized and mark-to-stop equity conventions. The holdout is now spent and the result stands as a genuine failure of the B2 edge out of sample.

Artifacts: `HolaPrime_MT5_Results/oos/b2_oos_075_trade_ledger.csv`, `b2_oos_050_trade_ledger.csv`, `b2_full_trade_ledger.csv`, `b2_oos_*_trade_ledger_windows_*.csv`, `b2_oos_*_equity.png`, `b2_full_equity.png`, `B2_IS_PARITY_REPORT.md`.
