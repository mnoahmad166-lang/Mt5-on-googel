# Mission: MT5 Real-Tick Backtest of the Hola Prime $2K Strategies

## Copy this mission to the MT5 agent

You are working on the user's Windows computer, where MetaTrader 5 is installed and logged in to the Hola Prime server. Implement and run a reproducible historical **Strategy Tester** comparison for the three locked Hola Prime challenge strategies below. Use MQL5 (`.mq5`), compile the code, fix compile/runtime issues, run the tests, and return the complete output package described below.

This is a historical test only. **Do not place live or demo orders, alter account settings, change credentials, or deploy an EA to a chart.** Use the MT5 Strategy Tester and local files only. Do not print, export, or include credentials, account numbers, or other private account identifiers in deliverables.

## Goal and comparison design

Compare the same three strategy streams and the same 422 rolling out-of-sample (OOS) windows as the existing Python study, while replacing its M5 historical feed with Hola Prime MT5's real-tick tester history. Starting balance is USD 2,000. Run each strategy over each OOS window: **3 x 422 = 1,266 independent challenge simulations**. Each run must start with a fresh virtual $2,000 balance and fresh challenge state. Do not stitch windows together.

The goal is a controlled feed/engine comparison, not a new optimization. Use the locked management settings below exactly. Do not tune against these OOS windows. MT5 tick prices, spread, symbol specifications, commission and execution can differ from the Python M5 model; capture those differences and never claim the inputs were identical when they were not.

The reference Python report is `Hola Prime 2-Step Prime $2K — strategy comparison` (created 2026-11-28). Its OOS starts are the broker trading-day labels listed at the end of this prompt. Each requested horizon is two calendar months: `[start, add_two_calendar_months(start))`. End is exclusive. The common history endpoint is **2026-08-18 exclusive**. If MT5 has no usable ticks for a period, mark that window as unavailable/short-history and report it; do not silently drop it or fill it with other data. The Python study had 380 full two-month windows and 42 right-censored starts due to its endpoint. MT5's endpoint may differ; record actual coverage per run. A window ending without pass/failure is `NOT_PASSED_BY_WINDOW`, not a challenge timeout (Hola Prime challenge time is unlimited).

## Strategy profiles to implement

Implement a single multi-symbol portfolio EA with an input selecting one of these three profiles. It must coordinate all symbols under one virtual account balance, shared daily drawdown, aggregate risk cap, and challenge state. Do not test each symbol as a separate account. Run the three profile selections independently.

Common instrument universe: **XAUUSD, USDJPY, NAS100**. Resolve the exact Hola Prime MT5 symbol names (suffixes/prefixes are possible) from Market Watch and record the mapping. The X-J-N leg runs on all three instruments. ORB legs run on XAUUSD and USDJPY only; there is no ORB leg on NAS100 in these tested streams.

### Shared X-J-N leg (all three profiles)

This is the existing X-J-N prior-day range breakout stream, not a newly designed Donchian strategy. Match the Python generator's behavior:

- Build the prior broker-day high/low using the project broker day, **17:00 America/New_York through 16:59:59 the next day**. Use completed bars only; no look-ahead.
- Breakout entry: once price breaks the prior-day high, enter long; once it breaks the prior-day low, enter short. A gap through the trigger fills at the current open/market price according to tester execution. At most one filled entry per direction per instrument per broker day; maximum one trade total for this X-J-N leg per instrument/day in the winning config. Respect the strategy's stop-entry/bar causality; do not assume a fill before the breakout was observable.
- Stop distance = **15% of the previous broker day's high-low range**.
- Exit is a two-part runner: close **50% at +1R**, move remaining stop to breakeven after the first target, then close the remainder at **+3R**. The Python profile sets `be_buf=1.0`; reproduce its precise post-TP1 stop behavior from the source semantics if available, and document the price/rounding convention used in MQL5.
- No higher-timeframe trend filter (`trend=none`); entry starts at 00:00 UTC, and the project cutoff is **16:30 New York time**. Preserve the Python broker-day and daylight-saving conversions. If server time differs, convert using UTC and an explicit New York DST conversion; do not hard-code an assumed server offset.
- Source settings: `orb_xjn.py` `WINNER_CFG`; signal generator `goat5k_new2.py` `gen_donch_trend`; fills/exits `broker_search.py` `gen_trade`; stream composition `portfolio_logic_only/blue_guardian_5k/lock_finalists.py` `control_streams()`.

### ORB leg (Mask31 profiles only)

- Symbols: XAUUSD and USDJPY.
- Opening range: the first **24 M5 bars (2 hours)** of the UTC day, beginning 00:00 UTC. Freeze the range after it has completed; enter only afterward.
- Stop distance = **100% of the opening-range high-low range** (`stop_frac=1.0`).
- Exit: single target at **2R**, no partial exit (`mode=single`, `rr=2.0`).
- Maximum 3 filled trades per instrument/day; each direction can trigger only once per day. Entries must be before 16:30 New York time. Gap-through entries fill at the bar open/current market price. Respect stop-first ordering when a bar can touch both stop and target; in tick mode use actual tick sequence.
- This corresponds to `orb_slots.py` `ORB_CFG` (`orb_ob24_sf1.0_single_r2.0_mx3`) and `orb_xjn.py` `gen_daily_orb()`.

### Profile A — Baseline X-J-N, TRAIN-tuned

- Include X-J-N on all three symbols; no ORB legs.
- Risk setting: **0.50%** base risk, dynamic sizing enabled.
- Account controls: daily guard buffer **$6**, daily profit lock **$20**, aggregate open risk cap **0.75% of current challenge balance**, taper position size to **0.75x once 75% of the current phase target progress is reached**, and skip a symbol after **2 consecutive losing trades** (per-symbol loss streak; reset after a non-loss per the Python behavior).
- Exact locked candidate id: `9cdf9311cf8a33`.

### Profile B — Mask31 + ORB 0.25x, TRAIN-tuned

- Include X-J-N on all three symbols; add ORB on XAUUSD and USDJPY with all ORB trade risk/P&L scaled to **0.25x** relative to the common risk calculation.
- Risk setting: **0.50%** base risk, dynamic sizing enabled.
- Account controls: daily guard buffer **$5**, daily profit lock **$20**, aggregate open risk cap **0.75%**, taper size to **0.50x after 50% of the current phase target progress**, and skip a symbol after **3 consecutive losing trades**.
- Exact locked candidate id: `d4d32d40be1f5b`.

### Profile C — Mask31 + ORB 0.5x, TRAIN-tuned

- Include X-J-N on all three symbols; add ORB on XAUUSD and USDJPY with all ORB trade risk/P&L scaled to **0.50x**.
- Risk setting: **0.625%** base risk, fixed sizing (dynamic sizing disabled).
- Account controls: daily guard buffer **$6**, daily profit lock **$20**, aggregate open risk cap **0.75%**, taper size to **0.50x after 50% of the current phase target progress**, and skip a symbol after **3 consecutive losing trades**.
- Exact locked candidate id: `fa2b2339f0aa2d`.
- The Python `Round 3` profile has the same stream and exact management values as this profile, so do not count it as another strategy.

### Dynamic sizing and risk rules

Port the selected risk management from the Python replay, not an MT5-native fixed lot approximation. Nominal risk setting is a percent of the $2K starting account, then apply the Python dynamic balance tier multiplier where dynamic is enabled. The existing $5K tier schedule is scaled to $2K: balance below $1,880 => 0.25x; below $1,940 => 0.50x; below $2,000 => 0.75x; below $2,040 => 1.00x; at/above $2,040 => 1.25x; at/above $2,100 => 1.50x. Apply conditions in that order. For fixed sizing, use the candidate base percentage without this multiplier. Calculate lots from stop-distance cash risk and actual MT5 contract/tick values, then floor to broker lot step; record intended risk, realized risk after rounding, and any rejected/zero-size trade.

The aggregate risk cap is **0.75% of current phase balance across all simultaneously open portfolio positions**. The ORB scale affects the ORB legs' risk and P&L as it does in the Python stream. Where MT5 cannot represent a partial virtual scale as a real volume due to minimum lot/step, use the closest valid size only if it does not exceed the intended risk; otherwise skip the entry and log why.

The Python study used a **70% used-margin ceiling for new entries** and modeled **100% margin-level stopout** as conservative safeguards, not official Hola challenge breach rules. Mirror these in the primary parity run if MT5's tester behavior permits and report when real broker stopout mechanics supersede them. Do not apply Blue Guardian's 80% margin rule.

## Hola Prime challenge rules to model

Use a virtual evaluation state machine inside the EA/harness. This is a challenge-rule simulation on historical prices, not a real challenge account:

- Initial balance: **$2,000**.
- Phase 1 target: **$2,160** (8% gain). Phase 2 target: **$2,100** (5% gain after resetting to $2,000). When Phase 1 passes, begin Phase 2 on the next eligible event/day and reset balance/equity to $2,000, matching the Python primary assumption. Log phase transition and the sensitivity assumption.
- Static maximum-loss equity floor: **$1,800** at all times, including floating P&L.
- Daily loss floor: 5% below the previous daily closing balance, reset at **17:00 America/New_York**. Use equity including floating P&L to check the floor. The $5/$6 daily guard buffer is an early protective lock, not a replacement for the official 5% breach threshold. When the guard triggers, close all open virtual positions and stop opening trades for the rest of that broker day, matching Python behavior.
- Minimum active days: each phase requires trades opened on **3 distinct calendar days**. No minimum profitable days.
- Inactivity breach: **30 calendar days without a newly opened trade** during a phase. This is an official rule in this replay design; record the anchor and breach date.
- No official 2% idea-risk cap applies during the challenge; do not impose funded-stage restrictions.
- Preserve the challenge's unlimited time. The two-month window is only the common comparison horizon. If the window ends before pass/fail, mark `NOT_PASSED_BY_WINDOW`.
- Use actual Hola MT5 trading costs/specifications as reported by the tester. Do not double-charge commissions. Python reference applied $3/lot/side ($6 round turn) on FX and Gold and $0 index commission, while retaining its TradeLocker spread model. Here, log actual commission, swap, spread and slippage separately, plus symbol contract/tick values and leverage. If MT5 history/tester omits a cost, call that out and add a clearly labeled sensitivity rather than silently assuming it is included.
- Python reference leverage assumptions: FX 50:1; Gold and indices 10:1. Capture actual MT5 symbol leverage/margin rules. If inconsistent, run the primary test using actual tester margin, and report the difference from this reference.

## MT5 implementation and run requirements

1. Inspect Hola Prime's MT5 symbols, contract sizes, tick size/value, volume min/step/max, trading sessions, commissions, swap, server timezone, history coverage and available tick mode. Save a sanitized `environment.json`; omit login/account identifiers.
2. Implement and compile the EA plus a repeatable runner/harness to execute one test per `(profile, start_date)`. MT5 Strategy Tester must use **Every tick based on real ticks** where available. Save MT5 build, EA source/hash, terminal build, broker server label (no account id), symbols, tester model and relevant settings.
3. Use synchronized multi-symbol portfolio execution/state inside each run. Keep one shared $2K balance and all rules above. Ensure each run starts from its own reset state. If MT5 cannot batch 1,266 tests reliably, run batches and checkpoint outputs; do not change the date set or parameters.
4. Use UTC timestamps as the canonical event clock, with explicit conversion to the project broker day/New York day and DST. Verify at least one winter and one summer day manually. Report the exact mapping and session cutoffs used.
5. Add a validation mode with hand-auditable examples: show signals, order trigger, tick fill, stop/target sequence, partial exits, risk lots, fees, phase transition, daily reset, daily guard, inactivity and static/daily floor checks. Compare an agreed small number of sampled days/window starts manually against raw MT5 ticks.
6. Compile and run all three profiles. Fix any errors. Keep tester logs and report failed/unavailable runs. Do not fabricate successful output where the tester cannot access the period.
7. Provide reproducible instructions to rerun the complete batch, including EA inputs, set files, scripts, and tester settings. Do not rely on unsaved GUI state.

## Required deliverables

Put all artifacts under a new local folder such as `HolaPrime_MT5_Results/`:

- `README.md`: exact run instructions, environment/build, data coverage and assumptions/known deviations.
- `environment.json`: sanitized symbol/account-currency/tester metadata; no personal or account identifiers.
- `ea/`: `.mq5` source, compiled `.ex5` if MT5 permits exporting it, and `.set` inputs for each profile.
- `window_results.csv`: one row per profile/window (3 x 422 rows, plus explicit unavailable rows), with at least: profile, candidate id, start date, requested exclusive end, actual first/last tick, requested/observed days, outcome (`PASS`, `FAIL`, `NOT_PASSED_BY_WINDOW`, `UNAVAILABLE`), phase reached, Phase 1/2 pass dates, days to final pass, balance/equity at end, minimum equity, failure rule/reason, trade count, active trade days per phase, commissions, swaps, spread cost estimate if available, slippage, margin caps, stopouts, rejected entries and count-rejection reasons.
- `trade_ledger.csv`: every actual simulated entry/exit/partial exit with profile/window, signal time UTC, broker/server time, symbol, direction, strategy leg (XJN or ORB), entry/exit time and price, stop/target, lots, planned cash risk, realized cash risk, gross/net P&L, commission/swap, spread/slippage, exit reason and phase.
- `equity_curve.csv` (or compressed CSV): mark-to-market equity and balance at each event or at least each tick/bar used for rule evaluation; include daily-close snapshots and intraday minimums so DD outcomes are auditable.
- `tester_logs/`: raw Strategy Tester reports/logs and errors for all batches, clearly linked to profile/window. Keep file sizes practical; compress if needed.
- `summary.csv` and `summary.md`: aggregate P/F/not-passed/unavailable counts, percentages with denominators, complete vs right-censored windows, average/median pass days, fail reasons, cost and margin summaries, coverage table, and deviations from Python assumptions.
- `python_mt5_comparison.csv`: same 422 OOS starts for the three matching profiles, with Python outcome next to MT5 outcome and per-window match/disagreement. Python expected OOS headline results for reference: Baseline **371/21/30**; Mask31 + ORB 0.25x **341/51/30**; Mask31 + ORB 0.5x **331/56/35** (pass/fail/not-passed, out of 422). All 42 Python windows cut by 2026-08-18 are identified as right-censored; MT5 may have different coverage.

## Quality and interpretation checks

- Verify each profile has exactly the requested start-date set and one result per window; assert row counts and duplicate-free keys.
- Reconcile trade-ledger net P&L plus commissions/swaps to account/equity results. Report rounding and conversion details.
- Confirm phase resets, daily reset/DST, 3 active days, static floor, daily floor, guard, inactivity and open-position equity checks are exercised in tests.
- Compare signal counts and signal times by symbol/leg before comparing challenge pass counts. Diagnose different signal counts, missing history, timing/session conversions, min-lot constraints, execution rules and cost differences.
- Present MT5 results as a real-tick, broker-specific replay and explain how it differs from the Python M5 study. Do not present either as a guarantee of future challenge success. Rolling windows overlap and reuse known historical data; they are not 422 independent trials.
- If a setting or rule cannot be implemented faithfully, stop and describe the limitation, then complete all independent portions and deliver partial data with explicit status. Never silently substitute a different strategy or rule.

## OOS window start dates

Use this exact list of 422 starts (inclusive). Requested end for each is two calendar months later, exclusive; cap observation at the available tester history endpoint and 2026-08-18 exclusive for direct Python-endpoint parity.

2025-01-01, 2025-01-02, 2025-01-05, 2025-01-06, 2025-01-07, 2025-01-08, 2025-01-09, 2025-01-12, 2025-01-13, 2025-01-14, 2025-01-15, 2025-01-16, 2025-01-19, 2025-01-20, 2025-01-21, 2025-01-22, 2025-01-23, 2025-01-26, 2025-01-27, 2025-01-28, 2025-01-29, 2025-01-30, 2025-02-02, 2025-02-03, 2025-02-04, 2025-02-05, 2025-02-06, 2025-02-09, 2025-02-10, 2025-02-11, 2025-02-12, 2025-02-13, 2025-02-16, 2025-02-17, 2025-02-18, 2025-02-19, 2025-02-20, 2025-02-23, 2025-02-24, 2025-02-25, 2025-02-26, 2025-02-27, 2025-03-02, 2025-03-03, 2025-03-04, 2025-03-05, 2025-03-06, 2025-03-09, 2025-03-10, 2025-03-11, 2025-03-12, 2025-03-13, 2025-03-16, 2025-03-17, 2025-03-18, 2025-03-19, 2025-03-20, 2025-03-23, 2025-03-24, 2025-03-25, 2025-03-26, 2025-03-27, 2025-03-30, 2025-03-31, 2025-04-01, 2025-04-02, 2025-04-03, 2025-04-06, 2025-04-07, 2025-04-08, 2025-04-09, 2025-04-10, 2025-04-13, 2025-04-14, 2025-04-15, 2025-04-16, 2025-04-17, 2025-04-20, 2025-04-21, 2025-04-22, 2025-04-23, 2025-04-24, 2025-04-27, 2025-04-28, 2025-04-29, 2025-04-30, 2025-05-01, 2025-05-04, 2025-05-05, 2025-05-06, 2025-05-07, 2025-05-08, 2025-05-11, 2025-05-12, 2025-05-13, 2025-05-14, 2025-05-15, 2025-05-18, 2025-05-19, 2025-05-20, 2025-05-21, 2025-05-22, 2025-05-25, 2025-05-26, 2025-05-27, 2025-05-28, 2025-05-29, 2025-06-01, 2025-06-02, 2025-06-03, 2025-06-04, 2025-06-05, 2025-06-08, 2025-06-09, 2025-06-10, 2025-06-11, 2025-06-12, 2025-06-15, 2025-06-16, 2025-06-17, 2025-06-18, 2025-06-19, 2025-06-22, 2025-06-23, 2025-06-24, 2025-06-25, 2025-06-26, 2025-06-29, 2025-06-30, 2025-07-01, 2025-07-02, 2025-07-03, 2025-07-06, 2025-07-07, 2025-07-08, 2025-07-09, 2025-07-10, 2025-07-13, 2025-07-14, 2025-07-15, 2025-07-16, 2025-07-17, 2025-07-20, 2025-07-21, 2025-07-22, 2025-07-23, 2025-07-24, 2025-07-27, 2025-07-28, 2025-07-29, 2025-07-30, 2025-07-31, 2025-08-03, 2025-08-04, 2025-08-05, 2025-08-06, 2025-08-07, 2025-08-10, 2025-08-11, 2025-08-12, 2025-08-13, 2025-08-14, 2025-08-17, 2025-08-18, 2025-08-19, 2025-08-20, 2025-08-21, 2025-08-24, 2025-08-25, 2025-08-26, 2025-08-27, 2025-08-28, 2025-08-31, 2025-09-01, 2025-09-02, 2025-09-03, 2025-09-04, 2025-09-07, 2025-09-08, 2025-09-09, 2025-09-10, 2025-09-11, 2025-09-14, 2025-09-15, 2025-09-16, 2025-09-17, 2025-09-18, 2025-09-21, 2025-09-22, 2025-09-23, 2025-09-24, 2025-09-25, 2025-09-28, 2025-09-29, 2025-09-30, 2025-10-01, 2025-10-02, 2025-10-05, 2025-10-06, 2025-10-07, 2025-10-08, 2025-10-09, 2025-10-12, 2025-10-13, 2025-10-14, 2025-10-15, 2025-10-16, 2025-10-19, 2025-10-20, 2025-10-21, 2025-10-22, 2025-10-23, 2025-10-26, 2025-10-27, 2025-10-28, 2025-10-29, 2025-10-30, 2025-11-02, 2025-11-03, 2025-11-04, 2025-11-05, 2025-11-06, 2025-11-09, 2025-11-10, 2025-11-11, 2025-11-12, 2025-11-13, 2025-11-16, 2025-11-17, 2025-11-18, 2025-11-19, 2025-11-20, 2025-11-23, 2025-11-24, 2025-11-25, 2025-11-26, 2025-11-27, 2025-11-30, 2025-12-01, 2025-12-02, 2025-12-03, 2025-12-04, 2025-12-07, 2025-12-08, 2025-12-09, 2025-12-10, 2025-12-11, 2025-12-14, 2025-12-15, 2025-12-16, 2025-12-17, 2025-12-18, 2025-12-21, 2025-12-22, 2025-12-23, 2025-12-25, 2025-12-28, 2025-12-29, 2025-12-30, 2026-01-01, 2026-01-04, 2026-01-05, 2026-01-06, 2026-01-07, 2026-01-08, 2026-01-11, 2026-01-12, 2026-01-13, 2026-01-14, 2026-01-15, 2026-01-18, 2026-01-19, 2026-01-20, 2026-01-21, 2026-01-22, 2026-01-25, 2026-01-26, 2026-01-27, 2026-01-28, 2026-01-29, 2026-02-01, 2026-02-02, 2026-02-03, 2026-02-04, 2026-02-05, 2026-02-08, 2026-02-09, 2026-02-10, 2026-02-11, 2026-02-12, 2026-02-15, 2026-02-16, 2026-02-17, 2026-02-18, 2026-02-19, 2026-02-22, 2026-02-23, 2026-02-24, 2026-02-25, 2026-02-26, 2026-03-01, 2026-03-02, 2026-03-03, 2026-03-04, 2026-03-05, 2026-03-08, 2026-03-09, 2026-03-10, 2026-03-11, 2026-03-12, 2026-03-15, 2026-03-16, 2026-03-17, 2026-03-18, 2026-03-19, 2026-03-22, 2026-03-23, 2026-03-24, 2026-03-25, 2026-03-26, 2026-03-29, 2026-03-30, 2026-03-31, 2026-04-01, 2026-04-02, 2026-04-05, 2026-04-06, 2026-04-07, 2026-04-08, 2026-04-09, 2026-04-12, 2026-04-13, 2026-04-14, 2026-04-15, 2026-04-16, 2026-04-19, 2026-04-20, 2026-04-21, 2026-04-22, 2026-04-23, 2026-04-26, 2026-04-27, 2026-04-28, 2026-04-29, 2026-04-30, 2026-05-03, 2026-05-04, 2026-05-05, 2026-05-06, 2026-05-07, 2026-05-10, 2026-05-11, 2026-05-12, 2026-05-13, 2026-05-14, 2026-05-17, 2026-05-18, 2026-05-19, 2026-05-20, 2026-05-21, 2026-05-24, 2026-05-25, 2026-05-26, 2026-05-27, 2026-05-28, 2026-05-31, 2026-06-01, 2026-06-02, 2026-06-03, 2026-06-04, 2026-06-07, 2026-06-08, 2026-06-09, 2026-06-10, 2026-06-11, 2026-06-14, 2026-06-15, 2026-06-16, 2026-06-17, 2026-06-18, 2026-06-21, 2026-06-22, 2026-06-23, 2026-06-24, 2026-06-25, 2026-06-28, 2026-06-29, 2026-06-30, 2026-07-01, 2026-07-02, 2026-07-05, 2026-07-06, 2026-07-07, 2026-07-08, 2026-07-09, 2026-07-12, 2026-07-13, 2026-07-14, 2026-07-15, 2026-07-16, 2026-07-19, 2026-07-20, 2026-07-21, 2026-07-22, 2026-07-23, 2026-07-26, 2026-07-27, 2026-07-28, 2026-07-29, 2026-07-30, 2026-08-02, 2026-08-03, 2026-08-04, 2026-08-05, 2026-08-06, 2026-08-09, 2026-08-10, 2026-08-11, 2026-08-12, 2026-08-13, 2026-08-16, 2026-08-17
