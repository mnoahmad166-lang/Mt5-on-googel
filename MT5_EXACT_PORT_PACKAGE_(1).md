# Hola Prime $2K Python-to-MQL5 handoff

**Recipient:** Freebuff, Linux/Wine Cloud Shell MT5 agent  
**EA source:** `HolaPrime2K_PortfolioEA_Exact.mq5`  
**Purpose:** reproduce the frozen Python profiles for a broker-specific MT5 comparison. This is a research backtest only; never place live/demo orders or deploy the EA to a chart.

## Important source-of-truth notes

The Python baseline used for the reported 87.9% / 80.8% / 78.4% OOS pass rates is the full Hola Prime $2K replay, not only the entry signal. Use these checked-in sources as authorities:

- Signal generation: `orb_xjn.py`, `goat5k_new2.py`, and `broker_search.py`.
- Challenge and account replay: `portfolio_logic_only/blue_guardian_5k/hola_prime_2k/replay_hola_prime.py`.
- Locked IDs/settings: `portfolio_logic_only/blue_guardian_5k/hola_prime_2k/locked_finalists.json`.
- Exact OOS labels and run assumptions: `MT5_Hola_Prime_Backtest_Mission.md`.

The earlier MT5 comparison was not apples-to-apples. Its Mode 0 omitted the winning profiles' $20 daily profit lock and 0.75% cap, and used a different daily guard formula. The Mode 1 CSVs were copied from the previous run rather than rerun on the repaired EA build. Do not use either old result as the Python-parity baseline.

### Resolve these source/spec conflicts without silent logic changes

The user's requested checklist contains two details that differ from the exact Python implementation. The source code wins for a Python-parity run; retain these discrepancies in the audit report:

1. **Aggregate-risk cap behavior:** Python computes the remaining budget (`0.75% of current balance - open planned risk`) and proportionally scales a candidate entry to that budget. It does not reject a signal just because requested risk is too large. The EA logs `CAP_SCALE` once for that signal. Do not change it into a rejection rule and call the result Python parity. Also, Python stores each accepted position's planned `risk_dollars` in the replay and does not recompute this number after a partial exit or stop move. The source port follows that stored-risk behavior; a dynamically recomputed current-stop cap is a separate policy variant.
2. **Buffered daily guard:** Python sets `daily_floor = day_start_balance * 0.95`, then triggers at `daily_floor + profile.daily_loss_buffer`. At $2,000, this is $1,906 for a $6 buffer and $1,905 for a $5 buffer. It is not `0.96 * start + $5`.

If the user wants either alternate behavior instead, report it as a separate variant; do not overwrite the Python-parity results.

## Frozen profiles

| Profile | ID | Entry stream | Base risk | Dynamic tiers | Guard buffer | Daily profit lock | Risk cap | Taper | Loss cooldown | ORB |
|---|---|---|---:|---|---:|---:|---:|---|---:|---|
| A | `9cdf9311cf8a33` | X-J-N all 3 symbols | 0.50% | Yes | $6 | $20 | 0.75% | 0.75x at 75% phase progress | 2 losses/symbol | Off |
| B | `d4d32d40be1f5b` | X-J-N + ORB | 0.50% | Yes | $5 | $20 | 0.75% | 0.50x at 50% | 3 losses/symbol | 0.25x on ORB |
| C | `fa2b2339f0aa2d` | X-J-N + ORB | 0.625% | No | $6 | $20 | 0.75% | 0.50x at 50% | 3 losses/symbol | 0.50x on ORB |

Dynamic multiplier thresholds (only A/B): `<1880: 0.25x`, `<1940: 0.50x`, `<2000: 0.75x`, `<2040: 1.00x`, `<2100: 1.25x`, `>=2100: 1.50x`. Risk is based on current virtual balance, then multiplied by the profile tier, phase taper, and ORB factor. Volume is floored to broker `SYMBOL_VOLUME_STEP`; zero/minimum-volume failures must be logged.

Python replay also applies a 70% used-margin sizing ceiling and modeled 100% margin-level closeout. Python commission is $6/lot round turn for XAUUSD and USDJPY, $0 for NAS100 (mapped to broker symbol NASUSD). Do not add a second broker commission charge if the tester already includes one; report the actual tester commission and preserve a clearly labeled Python-cost comparison.

## Strategy and challenge rules to preserve

- Challenge starts at $2,000. Phase 1 target $2,160; once achieved with 3 active trade days, reset balance to $2,000 at the next eligible broker-day boundary and begin Phase 2. Phase 2 target $2,100.
- Static equity floor $1,800. Official daily floor is 5% below broker-day start balance, including floating equity. Broker day is 17:00 New York to 17:00 New York, with US DST transitions calculated by the second Sunday in March / first Sunday in November rules.
- Buffered lock is checked before booking same-timestamp position exits. It closes all virtual positions, sets account balance to the synthetic level `daily_floor + $5/$6`, and blocks entries for the rest of that broker day. Account adjustment must reconcile through a deterministic pro-rata ledger allocation.
- The $20 daily profit lock checks realized plus floating P&L after same-timestamp exits. At `>= $20`, close all open positions at current marks and block entries through the next broker-day reset.
- Each phase needs 3 distinct days with a newly opened trade. A 30-calendar-day gap without a new trade is a hard inactivity breach. The two-month observation horizon is not a challenge time limit; unresolved windows are `NOT_PASSED_BY_WINDOW`.
- X-J-N runs on XAUUSD, USDJPY, NAS100/NASUSD: previous broker-day high/low breakout, 15% of prior-day range stop, 50% exit at +1R, remaining stop at `entry + side * 1.0 * initial_stop_distance` after TP1, remainder at +3R, one filled trade/symbol/day, and EOD close on the last completed broker-day bar before 17:00 NY.
- ORB runs only in B/C and only XAUUSD/USDJPY. Use exactly 24 completed M5 bars in UTC `[00:00,02:00)`, stop = 100% of range, one target at 2R, up to 3 filled trades/symbol/day and one trigger per direction/day, entries after range completion and before 16:30 NY, reset direction/count state at each 17:00 NY rollover, and EOD flatten before rollover.
- Strategy legs need independent positions/slots so ORB and X-J-N may overlap on the same symbol/direction. Use the exact 422 start labels embedded in the EA; do not generate dates from a calendar interval.

## Copy-paste prompt for Freebuff

```text
Please respond ONLY in English.

You are Freebuff, continuing the existing Hola Prime MT5 work in the Linux/Wine Cloud Shell. Read the existing AGENTS.md, CHECKPOINTS.md, BACKTEST_PLAYBOOK.md, the source files listed in MT5_EXACT_PORT_PACKAGE.md, and the prior run logs before changing anything.

The user has already spent substantial time solving this environment. Reuse the working Wine/MT5 installation, tester configuration, symbol/history cache, runner scripts, and fixes already in the project. Do not repeat prior setup work: do not reinstall Wine, restore/reset the environment, delete caches, redownload complete tick history, or recreate known paths unless inspection shows that a specific item is actually broken. The previous work contains the solutions to those old issues. Address only concrete failures in the current task.

Use HolaPrime2K_PortfolioEA_Exact.mq5 as the complete EA source starting point. Preserve the three frozen candidate IDs and all Python strategy/account settings. Do not tune, optimize, or change parameters. Fix only MQL5 compile/API issues and Python-parity defects identified by comparing the code line-by-line to orb_xjn.py, broker_search.py, goat5k_xjn_broker.py, goat5k_new2.py, replay_hola_prime.py, and locked_finalists.json. If you must change a rule to satisfy an authoritative Python source, document the exact source line/function and change in RULE_MAPPING.md before running results.

Two requested details conflict with the Python source; keep Python source semantics for the parity run and report both conflicts clearly: (1) the 0.75% aggregate cap proportionally scales an entry to the remaining risk budget; it does not reject an otherwise valid signal. Python also keeps accepted risk_dollars static through partial exits/stop moves. (2) the daily buffer triggers at (0.95 * broker_day_start_balance) + profile buffer, not 0.96 * balance + $5. Do not silently substitute the alternate requirements and call the result parity.

1) Compile first with MetaEditor64.exe under the already-working Wine prefix. Use winepath for source/log path conversion if needed. Require 0 errors and 0 warnings. Save the exact compile command, compile log, source SHA-256, MT5 build, and inputs. Do not alter trading/account rules to fix syntax/API issues.

2) Before a full batch, run the one-window parity audit for the exact start 2025-03-03 through exclusive end 2025-05-03, for each profile A/B/C. In the embedded 422-date sequence this is window index 43, so use InpWindowFrom=43 and InpWindowTo=44. Run one profile per Strategy Tester pass with Model=4. Keep the exact `InpEndDate=2025.05.03` and no parameter optimization.

For each profile, independently generate the Python reference trade stream/outcome for the same window from the locked config and Python sources, then compare every signal/trade by symbol, leg, signal timestamp, side, entry/trigger, initial stop distance, TP1/TP2, volume/risk, exit/partial order, commission, and daily account event. Export a machine-readable join keyed by profile/candidate, window, symbol, leg, direction, and signal time. Report missing/extra signals separately from fill-price differences. Do not call parity passed just because aggregate trade counts are close.

The audit must explicitly verify and show timestamped traces for: (a) $20 realized+floating profit lock and blocked remainder of broker day; (b) profile-specific `$1,906/$1,905` buffered guard at a $2,000 day start, before same-timestamp exits, with synthetic account/ledger reconciliation; (c) proportional cap scaling and current stored-risk treatment; (d) all three profile settings/IDs; (e) DST/day boundary, Phase 1 reset next broker day, three active days, 30-day inactivity, commission and margin sizing; (f) TP1 50% and stop moved to +1R; (g) exact 24-bar UTC ORB and its daily resets; (h) simultaneous X-J-N + ORB slots; (i) EOD flatten of both legs. If this one window does not naturally exercise a case, create a deterministic harness-level case using actual strategy functions and clearly label it as a unit validation rather than historical evidence. Do not claim an unobserved rule was proven.

Note data coverage in the audit: HolaPrime XAUUSD/USDJPY real ticks start 2025-03-03; NASUSD uses generated ticks (broker has no real-tick history). Do not describe this three-symbol test as uniformly real-tick. Python uses TradeLocker M5 data; MT5 uses the Hola Prime feed/specifications, so distinguish signal-rule parity from feed/execution parity.

3) STOP after the audit and write `PARITY_AUDIT.md`, the Python-vs-MT5 joined signal table, expected/reference outputs, tester logs, and a short precise list of any mismatch/root cause. Do not run the full batch until the audit demonstrates rule/signal parity or the user has reviewed the documented residual differences. No OOS parameter tuning is authorized.

4) After the parity gate is documented as passed, run all 422 exact windows for A/B/C in chronological segments using InpWindowFrom/InpWindowTo (all three profiles, 1,266 virtual account windows total). Preserve the exact OOS date set and common endpoint 2026-08-18 exclusive. Flush/close all three CSV exports in OnDeinit; verify every profile has 422 unique keys, no missing starts, no duplicate rows, complete ledger/equity exports, and account/ledger reconciliation to cents with rounding deltas reported. Keep raw tester logs and both Python and MT5 summaries.

5) Deliver a new `HolaPrime_MT5_EXACT_PORT_RESULTS.zip` with the corrected `.mq5` source and source hash, compiled `.ex5`, logs, `RULE_MAPPING.md`, `PARITY_AUDIT.md`, signal join, three CSV exports per profile, per-profile/mode summaries, environment/data coverage, and exact rerun commands. Exclude credentials and account identifiers. Do not overwrite or relabel the earlier flawed packages. Update CHECKPOINTS.md and AGENTS.md with what was actually verified and what remains unproven. Never claim completion for a rule without its trace.

This is research/backtesting only. Never place orders, alter account settings, or deploy the EA.
```

## Local status

`HolaPrime2K_PortfolioEA_Exact.mq5` is a standalone source draft based on the prior complete EA, with the frozen profile IDs, $20 lock, Python buffered guard threshold, commission, profile risk, segmented windows, independent leg slots, and exact 422-date list encoded. It has **not** been compiled in this workspace because MetaEditor/Wine are only available in Freebuff's separate Cloud Shell. The audit above is the compile/parity gate; do not treat the source filename as proof of compilation or exact behavioral parity.
