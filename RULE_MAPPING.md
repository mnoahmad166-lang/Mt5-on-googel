# RULE_MAPPING.md — spec → MQL5 implementation, and every deviation

**EA:** `HolaPrime2K_PortfolioEA_Exact.mq5`
**Source SHA-256:** `5971f04bb96f81b84da3b1b0c5c787e3d45824204c9106ac374ef1bb1719e868`
**Binary SHA-256:** `65baa15fc2f90a571e2eaed083b11426563db7879fbebe1a86064bbf69260cb5`
**Compiled:** 0 errors / 0 warnings, MT5 build 6361, WineHQ Staging 11.23
**Rule:** no strategy parameter, threshold, size or profile value was changed. Only the defects in §2 (2.1–2.8) were repaired.

---

## 1. Rule → code map

| Spec rule | Implementation |
|---|---|
| 422 exact OOS start labels | `OOS_LABELS[MAXW]` + `OnInit` parse/sort; no calendar generation |
| One fresh $2,000 state machine per window | `wBalance/wPhase/wDayStartBal/wActiveDays/...` indexed by window; `OnTick` activation loop |
| Phase 1 target 2160 → reset to 2000 → Phase 2 target 2100 | `PHASE1_TARGET`, `PHASE2_TARGET`, `RESET_BALANCE`; checked in the broker-day rollover block of `OnTick`, `wPendingReset` applied at the next boundary |
| Static equity floor 1800 | `STATIC_FLOOR`; checked in `ProcessWindow` before exits and after position management |
| Daily floor = 5 % below broker-day start | `dailyFloor = wDayStartBal*(1-DAILY_FLOOR_PCT/100)` in `ProcessWindow` |
| Buffered lock at `daily_floor + profile buffer` | `bufferedLevel = dailyFloor + g_guardBuffer`; checked **before** same-timestamp exits; `CloseAllAtBufferedGuard` sets balance to the synthetic level |
| `$20` realized+floating daily lock | `dayPnl = balance − dayStart + Σ PosPnL`; `CloseAll(...,"DAILY_PROFIT_LOCK")` then `wDayBlocked` |
| 3 distinct active days per phase | `CountActiveDay` / `wActiveDays[w][phase]` |
| 30-day inactivity breach | `INACTIVITY_DAYS`; `wLastTradeOpen` |
| Broker day 17:00 NY → 17:00 NY | `NyLabel`, `UtcToNy`, `UsDst` (2nd Sunday Mar / 1st Sunday Nov) |
| Server DST (+2/+3) | `EuOffset`, `ServerToUtc`, `UtcToServer` |
| XJN prior-day high/low breakout, 15 % range stop | `RefreshCache` (prior broker day), `XJN_STOP_FRAC` |
| XJN 50 % at +1R, stop to +1R, remainder +3R | `XJN_TP1_R`, `XJN_TP2_R`, `BE_BUF_R`; partial logic in `ProcessWindow` |
| ORB 24 completed M5 bars UTC [00:00,02:00), stop 100 % range, 2R single | `ORB_BARS`, `ORB_STOP_FRAC`, `ORB_RR`; range build in `ProcessWindow` |
| ORB ≤3 fills/symbol/day, 1 trigger/direction/day | `wOrbCount`, `wOrbLong/wOrbShort` reset at rollover |
| Independent XJN/ORB slots | position index `p = s*4 + (leg==1?2:0) + dir` |
| 0.75 % aggregate cap, proportional scaling | `OpenVirtual`: `riskBudget = 0.0075*balance − OpenRisk`; scales, logs `CAP_SCALE` |
| Stored risk kept static | `pRisk[]` written once; `OpenRisk` sums it; partials do not recompute |
| 70 % used-margin ceiling | `OpenVirtual`: `PRIME_MARGIN_CAP_PCT`; floors to `SYMBOL_VOLUME_STEP` |
| Commission $6/lot RT FX+Gold, 0 index | `COMMISSION_RT_FX_GOLD`, `pCommission` (s==2 → 0) |
| Dynamic tiers `<1880 … ≥2100` | `TierMult` |
| Phase taper | `TaperMult` (threshold/mult per profile) |
| Per-symbol loss cooldown | `wLossStreak`, `g_lossStreakSkip`; reset on a non-loss close, or on consuming one signal (§2.5) |
| EOD flatten both legs | rollover block: `CloseAll(w,"EOD_FLATTEN")` |
| `NOT_PASSED_BY_WINDOW` | `CloseWindow` sets outcome 3 |

---

## 2. Deviations made for correctness (not tuning)

### 2.1 ORB range never armed — `CopyRates` time base and inclusive end

**Location:** `ProcessWindow`, ORB build block.

Before:

```mql5
int copied=CopyRates(g_sym[s],PERIOD_M5,dayStart,rangeEnd,r);
if(copied==ORB_BARS) { ... }
```

`dayStart` / `rangeEnd` are UTC datetimes, but M5 bars are stamped in **server** time, and `CopyRates`' stop time is **inclusive**. The call therefore addressed the wrong two hours and could return 25 bars for the 02:00 boundary (or 1 bar early in the series), so `copied==24` was effectively never true on the target window.

After:

```mql5
datetime aSrv=UtcToServer(dayStart), bSrv=UtcToServer(rangeEnd)-1;
int copied=CopyRates(g_sym[s],PERIOD_M5,aSrv,bSrv,r);
```

plus a once-per-UTC-day diagnostic `ORB_RANGE_RETRY` when the count is wrong.

**Evidence:** before the fix, profiles B and C produced **0** ORB legs in window 43. After the fix: B 3, C 6, and the harness reports `XAUUSD=24 USDJPY=24 want=24`.

**Why this is not a rule change:** the rule is "exactly 24 completed M5 bars in UTC [00:00,02:00)". The pre-fix code did not implement that rule; the post-fix code does.

### 2.2 Ledger timestamps were server time under a UTC header

**Location:** `LedgerRow`, `EqRow`.

Before: `TimeToString(sigT,…)` where `sigT` is `g_srv = TimeCurrent()` (server time).
After: `TimeToString(ServerToUtc(sigT),…)`.

**Evidence:** EOD rows moved from `23:00` to `21:00 UTC` on the DST-edge day, which is exactly 17:00 NY.

### 2.3 Test harness support

`int OnInit()` / `void OnTick()` / `void OnDeinit()` are wrapped in `#ifndef HP2K_NO_MAIN` so the unit harness can compile the same translation unit and call the real functions. This changes no runtime behaviour of the EA itself (the EA build defines nothing, so the guards are inert).

### 2.5 Losing-streak cooldown latched permanently (post-week-1 starvation)

**Location:** entry loop (`wLossStreak[w][s] >= g_lossStreakSkip`) and the broker-day rollover in `OnTick`.

Before: the streak was incremented on a losing full close and cleared only by a *non-loss close of the same symbol*. When the streak reached the profile threshold the symbol was skipped forever, so no further close could clear it: the documented "reset after a non-loss" branch was unreachable. All three profiles consequently went silent after week 1 of window 43 and failed `INACTIVITY_30D`.

Interim (now superseded): the streak was cleared in the 17:00-NY broker-day block. That removed the latch but is not the Python rule.

After (final, Python-authored rule):

- the streak is **not** cleared at the broker-day boundary — the rollover block no longer touches `wLossStreak`;
- it resets to 0 when a position on that symbol closes with `pnl >= 0` (both `ClosePos` and `CloseAllAtBufferedGuard` already did this);
- when `wLossStreak[w][s] >= g_lossStreakSkip` (2 for A, 3 for B/C) and a valid signal arrives, `StreakConsumesSignal` skips **that one signal**, logs `STREAK_SKIP`, and immediately resets the streak so later signals on the symbol are eligible again.

The skip is applied at the leg level: a skipped XJN signal sets `wXjnRejected`, a skipped ORB signal sets `wOrbLongRejected`/`wOrbShortRejected`. This consumes the signal instead of retrying it on the next tick (the port evaluates signals per tick, Python per bar) and leaves the other leg and other symbols unaffected.

**Why this is a defect, not tuning:** the implementation was equivalent to banning a symbol permanently after 2–3 lifetime losses. The published Python aggregate (`371 pass / 21 fail / 30 not-passed` of 422) is incompatible with that behaviour, and the Python codebase audit confirmed reset-on-skip semantics.

**Evidence (window 43, post-fix):** `STREAK_SKIP` fires 12 / 6 / 11 times for A / B / C (unique journal lines at each tuned run); entries continue to 2025-05-02, no `INACTIVITY_30D`.

### 2.6 NASUSD margin branch used gold's contract factor

**Location:** `PythonMarginPerLot`.

Before: `return(10.0*entry)` for both XAUUSD and NASUSD. That is correct for gold (`contract 100 × price / 10 leverage`) but 100× too large for NASUSD (`contract 1`, tick value 0.1 per 0.1 point). At NAS ≈ 20,300 the branch charged ≈ $203,000/lot, so the 0.01 minimum cost ≈ $2,028 against a $1,400 (70 % of $2,000) budget — **every NASUSD entry was rejected in every window**.

After: `if(s==2) return(0.1*entry);` i.e. `contract_size × price / leverage`. USDJPY ($2,000 = $100k/50) and XAUUSD (`10 × entry`) are unchanged.

**Deliberate divergence from the Python search script.** Python's `broker_search.py` used a conservative `10.0 * entry` margin proxy for the index CFD (the same factor as gold). MT5 uses Hola Prime's actual contract margin for `NASUSD`, which is `0.1 * entry` (contract size 1 at 10:1 leverage). The MT5 side intentionally keeps `0.1 * entry` because it models the broker that actually executes the challenge; the proxy would make the 0.01 minimum cost ≈ $2,028 against a $1,400 budget and reject every NASUSD entry. This is a documented margin-model divergence, not a rule change: risk sizing, stop placement and the 0.75 % cap are untouched.

**Evidence:** post-fix profile C takes NASUSD XJN entries from 2025-03-04 (0.10 lot at 20,281.80 → $202.82 margin), and window 43 reports zero margin rejections for all three profiles.

### 2.7 Skip/rejection diagnostics

Added `STREAK_SKIP` (one line per consumed signal), `LOT_SKIP` and `MARGIN_CAP_SCALE`, each printing the exact values behind the decision: balance, 0.75 % cap in dollars, lot step and minimum, per-lot margin, per-lot risk and risk budget before/after scaling. Logging only — no branch, comparison or size calculation changed.

### 2.8 Tester automation

The three audit INIs use `ShutdownTerminal=1`. Not a strategy parameter; it only lets passes be sequenced without leaving a single-instance lock that silently refuses the next profile.

---

## 3. Source/spec conflicts preserved (per the handoff)

1. **Aggregate cap scales, never rejects.** Implemented as scaling; `CAP_SCALE` logged once per scaled signal. A scaled-to-zero budget still results in no position, and the caller then marks that day's XJN/ORB attempt rejected — that is the "no size" case, not a size-based rejection rule.
2. **Buffered guard is `0.95 × day_start + buffer`** (1906 / 1905 at $2,000), not `0.96 × balance + $5`. Implemented and unit-verified.

---

## 4. Deliberately unchanged, still approximate

| Item | State |
|---|---|
| `PythonMarginPerLot` (`USDJPY 2000`, `XAUUSD 10×entry`, `NASUSD 0.1×entry`) | Python reference leverage approximation (FX 50:1, Gold/index 10:1) derived from contract size; not broker-native margin. NASUSD factor corrected in §2.6 |
| Margin stopout | closes worst floating position until equity ≥ used margin; not exercised |
| Synthetic guard accounting | pro-rata by planned risk with last-row true-up; balance exact, CSV row sum not read back |
| Phase reset / 3-active-day gate | implemented, not exercised |
