# HANDOFF — Hola Prime $2K MT5 real-tick replay

**Status date:** 2026-12-01
**Read first:** `../AGENTS.md`, `../CHECKPOINTS.md` (Checkpoint #7), `../MT5_Hola_Prime_Backtest_Mission.md`, `../BACKTEST_PLAYBOOK.md`.
**Mission scope:** Phase 1 (audit, EA, compile, 5-window validation) **and Phase 2 (full 3 × 422 batch + comparison report) are DONE** — see `FINAL_COMPARISON_REPORT.md` and Checkpoint #8. Read §10 below first: the batch produced 0 passes and that is a port-fidelity finding, not a market result.

---

## 1. Bottom line

| Phase 1 task | State |
|---|---|
| Symbol/spec/cost/tick-coverage audit → `environment.json` | **DONE** (evidence-backed; see §3) |
| `ea/HolaPrime2K_PortfolioEA.mq5` (3 profiles, 422 virtual windows, challenge rules, 3 CSV exports) | **WRITTEN, COMPILES 0 errors / 0 warnings** |
| Validation pass on the first 5 start dates (2025-01-01 → 2025-03-10, model 4) | **PROVEN TO RUN** (14.5 M ticks, 5 windows, 35 s) but the **artifacts must be regenerated** — see §6 |
| Checkpoint #7 | **DONE** |
| Full 422-window batch | **NOT STARTED** |

**Blocking environment event (2026-12-01 ~14:10):** the sandbox's **root filesystem was recycled** while `/home` survived. Wine, Xvfb and everything under `/var/tmp` disappeared. `./restore_env.sh` must be re-run (it failed once on an apt lock, retry is fine) before any MT5 work.
Consequence: the real-tick cache and M1 history that had been downloaded are gone; MT5 re-downloads them on demand. The `Bases` layout was repaired (§5).

---

## 2. What to do next (in order)

```bash
cd ~/mt5-project
# 0. environment first — root FS was recycled
./restore_env.sh                      # installs winehq-staging, xvfb, xdotool; starts MT5 if possible
# 1. re-stage the compiled EA (ex5 is in the repo)
MT5="$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal"
cp HolaPrime_MT5_Results/ea/HolaPrime2K_PortfolioEA.ex5 "$MT5/MQL5/Experts/"
# 2. re-run the 5-window validation (writes the three CSVs to Common/Files)
./HolaPrime_MT5_Results/tools/run_hp_tester.sh \
  --ea HolaPrime2K_PortfolioEA --symbol XAUUSD --tf M1 \
  --from 2025.01.01 --to 2025.03.10 --model 4 --tag valA --report hp_valA \
  --input InpProfile=1 --input InpMaxWindows=5 --input InpRunTag=valA --timeout 1500
CF="$HOME/.wine-mt5/drive_c/users/$USER/AppData/Roaming/MetaQuotes/Terminal/Common/Files"
cp "$CF"/hp_valA_*.csv HolaPrime_MT5_Results/
```
Then audit the three CSVs (§7 checklist), log the runtime, and only then start the full batch (§8).

---

## 3. Verified environment facts (do not re-derive)

* Terminal: Hola Prime MT5 **build 6361**, portable install, server label `HolaPrime-Server1`, account is a **demo / investor (read-only)** account. Credentials stay in `$HOME/.wine-mt5/drive_c/mt5-login.ini` (mode 600). **Never** print login/account numbers.
* The server exposes exactly **88 symbols**. There is **no NAS100**.
  * `XAUUSD` → XAUUSD (Gold Spot vs US Dollar, 2 digits, tick value 1.0, contract 100, min 0.01)
  * `USDJPY` → USDJPY (3 digits, tick value 0.635817, contract 100000, min 0.01)
  * `NAS100` → **`NASUSD`** ("US Tech 100 Index", 1 digit, tick value 0.1, contract 1, min 0.01) — mapped by instrument identity, no suffix on this server. Candidate names `US100/USTEC/USTECH/NDX100/USATEC/US500/SPX500` do not exist.
* **M1 history**: XAUUSD 2024.11.05 → 2026.11.27; USDJPY 2024.10.02 →; NASUSD 2024.11.20 →.
* **Real tick history (model 4):**
  * XAUUSD: real ticks **from 2025.03.03 00:00**; `2024-12-25 … 2025-03-02` is **UNAVAILABLE** (tester logs `no real ticks, every tick generation used`).
  * USDJPY: real ticks **from 2025.03.03 00:00**, same unavailable prefix.
  * NASUSD: **UNAVAILABLE for the whole range** (empty tick archive; the tester generates every tick from M1 for it in both 2025 and 2026 probes).
* Because of the above, "every tick based on real ticks" is only genuinely real-tick for XAUUSD/USDJPY from 2025-03-03; every earlier window and every NASUSD window is MT5's generated every-tick. **Report this, never claim uniform real ticks.** The tester writes one line per run (`real ticks begin from …` / `no real ticks`) — quote it per run.
* **Clock**: inside the tester `TimeGMT()` equals server time, so UTC must be derived, not read. Server session tables show a daily break 00:00–01:05 server ⇒ server midnight **is** the 17:00-NY broker-day boundary ⇒ server = UTC+2 (winter) / UTC+3 (summer, EU DST). NY = US DST rules. Implemented in the EA (`EuOffset`, `UsDst`, `ServerToUtc`, `UtcToNy`, `NyLabel`).
* Costs: **no commission** is exposed by MT5 for these symbols/tester (Python reference charged $3/lot/side on FX+Gold). Spread floats (audit snapshot: XAUUSD 10, USDJPY 38, NASUSD 14 points). Swaps: XAUUSD −46/+23, USDJPY +9.25/−30.75, NASUSD −6.75/+0.62 (points).
* Margin: tester leverage **1:100**; Python reference was 50:1 FX / 10:1 metals+indices. Primary run uses actual tester margin via `OrderCalcMargin`; the 70 % used-margin cap and 100 % margin-level stopout live inside the virtual engine and are labelled replay safeguards.

All of the above is machine-readable in `environment.json`.

---

## 4. EA design (`ea/HolaPrime2K_PortfolioEA.mq5`)

* One tester pass = one `InpProfile` (1=A, 2=B, 3=C). All 422 start labels are embedded verbatim from the mission file (chronological, deduped, `2026-08-18` excluded). `InpMaxWindows=N` runs only the first N (used for validation).
* Per-window state machine: own `$2,000` balance, phase 1 → 2 (`$2,160` → reset `$2,000` → `$2,100`), static floor `$1,800`, 5 % daily floor from the 17:00-NY daily close, guard buffer `$6` (A, C) / `$5` (B), 3 distinct active days per phase, 30-day inactivity breach, `NOT_PASSED_BY_WINDOW` censoring.
* Sizing: base risk A 0.50 % / B 0.50 % / C 0.625 % of $2,000; dynamic tiers (`<1880` .25, `<1940` .5, `<2000` .75, `<2040` 1.0, `>=2040` 1.25, `>=2100` 1.5) for A and B only; taper 0.75× at 75 % progress (A) or 0.50× at 50 % (B, C); ORB scale 0.25× (B) / 0.50× (C); per-symbol loss-streak skip 2 (A) / 3 (B, C); 0.75 % aggregate open-risk cap; lots floored to `VOLUME_STEP`, rejected entries counted by reason.
* Legs: XJN on all three symbols (prior broker-day H/L, 15 % range stop, 50 % at +1R with stop to BE, remainder at +3R, 1 trade/symbol/day, entries 00:00 UTC → 16:30 NY); ORB on XAUUSD/USDJPY only (24 M5 bars 00:00–02:00 UTC, stop = 100 % range, single 2R target, ≤3/day, ≤1 per direction, entries before 16:30 NY).
* Fills: fully simulated from the tester tick stream (`SymbolInfoTick` sampled on every event), so the tester balance is irrelevant. Longs fill at ask, shorts at bid, exits at the touched stop/target, stop checked before target.
* Exports (to Common/Files, `FILE_COMMON`): `hp_<tag>_window_results.csv`, `hp_<tag>_trade_ledger.csv`, `hp_<tag>_equity_curve.csv`.

### Known approximations to keep documented
1. **`be_buf=1.0`** from the Python stream is not reproducible from the sources available here; implemented as `BE_BUF_R 0.10` (stop moves to entry ± 0.10 R). Change the constant if the Python semantics are recovered.
2. ORB "single exit at 2R" and XJN "50 % @1R / remainder @3R" are evaluated **on the last tick of each symbol**, not on a per-symbol tick queue. XAUUSD ticks drive `OnTick`; USDJPY/NASUSD are sampled each event. This is the standard MQL5 multi-symbol compromise and is the main accuracy caveat versus Python.
3. One position per symbol **per direction**; a live XJN long blocks an ORB long on the same symbol for that day (both legs share the slot).
4. Swaps are not charged (intraday positions only). Commission is 0 (see §3).
5. Windows overlap in calendar time and reuse the same history — they are **not** 422 independent trials. Say so in any write-up.

---

## 5. Environment / plumbing notes that cost time

* **`pkill -f terminal64.exe` and `pgrep -x terminal64.exe` do not work**: under Wine the process `comm` is `main` and the argv holds `C:\Program Files\Hola Prime MT5 Terminal\terminal64.exe`. Match the **argv path**: `pkill -f 'Hola Prime MT5 Terminal/terminal64\.exe'`, `pgrep -f` the same. `run_hp_tester.sh` already does this; a plain `pkill -f terminal64.exe` *kills its own shell*.
* **Launch detached**: `setsid nohup wine "<MT5>/terminal64.exe" '/config:C:\mt5-<slug>-tester.ini' >log 2>&1 </dev/null &`. A background child of a short-lived shell is torn down; `run_hp_tester.sh` uses this and also ignores `pgrep` for the first 25 s (Wine needs ~10 s to appear).
* **`wine` must be on PATH** — after the container recycle it was not; the script's `setsid nohup wine …` then fails with `nohup: failed to run command 'wine'`. `restore_env.sh` restores it (`/opt/wine-staging/bin` via `winehq-staging`).
* **Disk**: `/home` is only **4.8 GB** and the gold real-tick archive alone is ~680 MB. Layout now:
  * `$MT5/Bases` is a **real directory** (do not symlink it),
  * `$MT5/Bases/HolaPrime-Server1/ticks` → `/var/tmp/mt5-ticks` (ephemeral: after a container recycle `mkdir -p /var/tmp/mt5-ticks` and the symlink must be recreated — MT5 then re-downloads).
  * Freed space earlier by deleting the unused `Program Files/MetaTrader 5` tree (339 MB) and `~/.cache/cloud-code`.
* **Xvfb**: `Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp` must be running before Wine or the terminal dies with `nodrv_CreateWindow`. Start it detached as well.
* **Tester INI** is built by `tools/run_hp_tester.sh` from the private login INI (mode 600, never printed). It writes the report basename you pass with `--report` into the terminal folder.
* `Common/Files` = `$WINEPREFIX/drive_c/users/$USER/AppData/Roaming/MetaQuotes/Terminal/Common/Files`. A `--wait-file` check can trip on a 0-byte file the moment the EA opens it — prefer `--report` as the completion signal, then copy the CSVs.
* UTF-16LE everywhere in MT5 logs: `iconv -f UTF-16LE -t UTF-8` first.

---

## 6. Validation run evidence (final, clean run 2026-12-01 15:31)

Command (same as §2) with `InpProfile=1`, `InpMaxWindows=5`, `XAUUSD`, `M1`, `model 4`, `2025.01.01 → 2025.03.10`:

* Tester journal (final run): `14,498,361 ticks / 61,830 bars`, `Test passed in 0:00:26.467`, 36 s wall clock including login/history sync; 36.1 M ticks across the three symbols, ~949 MB memory.
* All five windows activated on their exact labels and all five resolved inside the observation window:

  | window | start | outcome | phase | trades | active days P1 | balance end | min equity | fail reason |
  |---|---|---|---|---|---|---|---|---|
  | 0 | 2025.01.01 | NOT_PASSED_BY_WINDOW | 1 | 22 | 17 | 2,023.10 | 1,960.08 | END_OF_WINDOW |
  | 1 | 2025.01.02 | NOT_PASSED_BY_WINDOW | 1 | 22 | 17 | 2,023.10 | 1,960.08 | END_OF_WINDOW |
  | 2 | 2025.01.05 | NOT_PASSED_BY_WINDOW | 1 | 19 | 15 | 2,040.81 | 1,972.93 | END_OF_WINDOW |
  | 3 | 2025.01.06 | NOT_PASSED_BY_WINDOW | 1 | 19 | 15 | 2,040.81 | 1,972.93 | END_OF_WINDOW |
  | 4 | 2025.01.07 | **FAIL** | 1 | 19 | 15 | 2,040.81 | 1,972.93 | **INACTIVITY_30D** (last entry 2025-02-04, breach 2025-03-06 17:39) |

* 159 ledger rows, 24 columns, no zero-price rows. Exit reasons: `TP1_1R` 58, `STOP` 47, `DAILY_GUARD` 39, `TP2` 15.
* **Reconciliation is exact**: `balance_end − 2000 == Σ net_pnl` for all five windows (delta 0.0000). Equity curve contains `entry` 101, `exit` 159, `guard` 39, `window_end` 5.
* Rule coverage exercised in these five windows: daily guard (39), XJN partial + breakeven + runner (58 TP1 / 15 TP2), stop-outs (47), 30-day inactivity breach (1), window censoring (4), 3-distinct-active-days gate (all windows exceeded it), per-symbol loss-streak skip and ORB legs (Profile A has no ORB). **Not exercised here**: Phase-1 pass → Phase-2 reset, static $1,800 floor, 5 % daily floor, margin stopout — none of the five windows got close enough in two months. Exercise them explicitly in the batch audit (e.g. scan all 422 windows for those outcomes).
* The daily guard dominates intraday flow because a $6 buffer is smaller than one 0.5 % ($10) risk unit; that follows the rule as written, but call it out in the summary.
* `tester_logs/` holds the raw Strategy Tester log/report for this run (`hp_valA.htm` lives in the terminal folder).

## 7. Re-run checklist for the validation artifacts

1. `window_results.csv`: exactly 5 rows, `outcome` ∈ {PASS, FAIL, NOT_PASSED_BY_WINDOW}, `phase_reached` numeric, prices numeric, no `(non-string passed)`.
2. `trade_ledger.csv`: 24 columns; `entry_price/exit_price/stop_price/target_price` numeric and non-zero; `target_price` must be non-zero for every row.
3. `equity_curve.csv`: contains `entry`, `exit`, `guard`, `stopout` (when hit), `window_end` rows per window with `min_equity` ≤ `equity`.
4. Reconcile: `balance_end − 2000` == Σ `net_pnl` in the ledger for every window (guards/stopouts included); report any residual.
5. Dispatch: daily reset at 17:00 NY, phase-1 pass → next-day reset to $2,000, static floor, daily floor, guard, inactivity — each must be *seen at least once* across the 5 windows, or say which were not exercised.

---

## 8. Full-batch sketch (Phase 2, not started)

Three passes, one per profile, `2025.01.01 → 2026.08.18`, `Model=4`, `--from 2025.01.01 --to 2026.08.18`:

```bash
for p in 1 2 3; do
  ./HolaPrime_MT5_Results/tools/run_hp_tester.sh --ea HolaPrime2K_PortfolioEA \
    --symbol XAUUSD --tf M1 --from 2025.01.01 --to 2026.08.18 --model 4 \
    --tag full$p --report hp_full$p --input "InpProfile=$p" \
    --input "InpRunTag=$( [ $p = 1 ] && echo A || ([ $p = 2 ] && echo B || echo C) )" --timeout 14400
done
```
Runtime intuition: the 68-day validation consumed 14.5 M XAUUSD ticks in 35 s; the full range is ~600 days with real ticks from 2025-03-03 (~420 k ticks/day), i.e. roughly **250 M ticks ⇒ tens of minutes per pass**, plus a ~700 MB tick download. Disk is the binding constraint: prune `/var/tmp/mt5-ticks` between passes if the volume complains.

After the batch, the deliverables still owed are `README.md`, `summary.csv`, `summary.md`, `python_mt5_comparison.csv`, plus per-run tester logs — the CSVs above feed them.

---

## 10. Phase 2 outcome (2026-12-01, Checkpoint #8)

* Full batch: **1,266 simulations** (3 × 422), `Model=4`, 2025-01-01 → 2026-08-18, delivered as **12 tester passes** (4 date segments per profile) because one 595-day pass fails with `no disk space in ticks generating function` on this host.
* **0 passes / 1,266.** A 0/204/218, B 0/17/405, C 0/10/412 (pass/fail/not-passed). Highest end balance 2,120.92 / 2,143.34 / 2,125.63 — nothing reached the $2,160 Phase-1 gate. Python reference: 371 / 341 / 331 passes.
* **Diagnosis (see report §5):** the $5/$6 daily-guard buffer is smaller than one $10 risk unit, so the first losing trade of a day closes positions and idles the rest of the day (28–34 % of exits are `DAILY_GUARD`); the 0.75 % ($15) aggregate cap permits only one XJN position at a time. Result: 18–35 trades per window, 231 `INACTIVITY_30D` failures, ORB firing only 128/87 times in 422 windows. **Do not compare pass rates with Python until the guard/risk-cap semantics are reconciled against `orb_xjn.py` / `broker_search.py`.**
* Real ticks for **all three symbols including NASUSD** across the full range (every pass logs `real ticks begin from 2025.01.01/02`, zero `every tick generation used`) — this supersedes §3's Phase-1 tick note.
* Batch tooling: `tools/run_full_batch.sh` (driver) + `tools/audit_batch.py` (audit → `summary_metrics.json`, `summary.csv`, `python_mt5_comparison.csv`). EA gained `InpWindowFrom`/`InpWindowTo` for segmentation; no dates, parameters or rules changed.
* `/var/tmp` is not durable — a container root-FS recycle wipes the tick caches *and* the apt-installed Wine. Re-create `/var/tmp/mt5-ticks`, `/var/tmp/mt5-tester-bases` plus the two symlinks, then run `./restore_env.sh`.

## 9. Do-not-break list

* Never write the account number or password into repo files, CSVs, checkpoints, prompts or graph output.
* No live/demo orders, no chart deployment, no credential or account changes — tester and local files only.
* Keep `InpMaxWindows` and `InpEndDate` exactly as specified for the real batch; do not tune against the OOS windows.
* Any deviation (missing real ticks, generated ticks, 0 commission, be_buf approximation) must appear in the write-up, not be silently absorbed.
