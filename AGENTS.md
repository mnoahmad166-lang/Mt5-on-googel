# Project memory and operating rules

## Session rules
- Respond only in English. Arabic renders reversed in the user's terminal.
- After every meaningful task, strategy build, backtest, or configuration change, update this file, append a dated entry to `CHECKPOINTS.md`, and refresh `graphify-out/` before the final response. Do not claim verification that logs or command output do not establish.
- Keep passwords and broker credentials out of tracked files, prompts, checkpoints, and graph artifacts. Store the real login file privately with mode `600`; templates use placeholders.
- Before codebase exploration, query Graphify first where possible. For code changes, use `graphify query`, `graphify path`, or `graphify explain` for scoped context, then refresh using the commands below.
- To refresh the local graph after a project change:
  ```bash
  export PATH="$HOME/.local/bin:$PATH"
  cd "$HOME/mt5-project"
  graphify extract . --code-only --cargo --no-gitignore
  graphify cluster-only . --no-label
  ```
  This builds code and configuration graph data locally without an LLM backend. The Graphify Codex skill is installed in `.codex/skills/graphify/` and provides the `$graphify` workflow. The repository-level graph is at `graphify-out/`.

## Working architecture (verified host state)
- Host: Google Cloud Shell, Ubuntu 24.04 (Noble), Debian-family Linux.
- Wine: WineHQ Staging 11.23. Wine 9 caused a false MT5 “A debugger has been found running” popup; Staging 11.23 ran MT5 build 6361 without that popup.
- Persistent prefix: `$HOME/.wine-mt5` (`WINEPREFIX`).
- Broker terminal: official Hola Prime MT5 install at `$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal/`; executable `terminal64.exe`.
- Broker server: `HolaPrime-Server1` (the server's own spelling; configs previously said `Holaprime-Server1`); account `71034`. A title/config-load message alone does not prove authorized server connection. Confirm from an explicit authorization/connection success entry in the decoded log.
- Display: launch headlessly with `xvfb-run -a`; `xdotool` is installed for any wizard/UI interaction.
- MCP: mt5-quant checkout at `$HOME/mt5-project/mt5-quant`; executable `$HOME/.local/bin/mt5-quant`; Codex MCP stanza is in `$HOME/.codex/config.toml` under `[mcp_servers.mt5-quant]`.

## Important paths
- Private login settings: `$HOME/.wine-mt5/drive_c/mt5-login.ini` (never copy filled credentials into project files).
- MT5 dated logs: `$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal/logs/`; MT5 logs are UTF-16LE. Decoded project convenience link/output: `$HOME/mt5-project/terminal.log`.
- Recovery and startup: `$HOME/mt5-project/restore_env.sh` (restores apt packages and starts MT5 if the terminal and private login INI exist).
- Reproduction guide: `$HOME/mt5-project/SETUP_GUIDE.md`.
- Copy-pasteable backtest runbook: `$HOME/mt5-project/BACKTEST_PLAYBOOK.md`.
- Backtest automation: `$HOME/mt5-project/run_backtest.sh` (EA, Symbol, Timeframe, FromDate, ToDate, plus `--input NAME=VALUE` for EA inputs and `--tag NAME` to keep run slugs/reports distinct).
- Cross-agent memory mirror: `$HOME/mt5-project/GEMINI.md` (same playbook for Gemini-style agents).
- Session history: `$HOME/mt5-project/CHECKPOINTS.md`.
- Graphify artifacts: `$HOME/mt5-project/graphify-out/{graph.json,GRAPH_REPORT.md,graph.html}` (HTML is optional if generated with `--no-viz`).
- Hola Prime $2K replay: `$HOME/mt5-project/HolaPrime_MT5_Results/` — `HANDOFF.md`, `FINAL_COMPARISON_REPORT.md`, `summary_metrics.json`, `summary.csv`, `python_mt5_comparison.csv`, `environment.json`, per-profile outputs in `profile_{A,B,C}/`, batch driver `tools/run_full_batch.sh`, audit `tools/audit_batch.py`.
- Hola Prime $2K replay mission (active work): `$HOME/mt5-project/MT5_Hola_Prime_Backtest_Mission.md` (spec + the exact 422 OOS start labels), deliverables under `HolaPrime_MT5_Results/` — resume guide `HANDOFF.md`, audit `environment.json`, `ea/HolaPrime2K_PortfolioEA.mq5` (+ `HolaPrime_AuditEA.mq5`, `HolaPrime_NoopEA.mq5`), runner `tools/run_hp_tester.sh`.

## Operational guardrails
- Merely starting MT5 does not authorize trades. Keep Expert Advisors and live trading disabled in the login configuration unless explicitly changed for a requested task.
- Backtests download market history. Do not run one unless explicitly asked. Preserve the exact symbols, period, model, and EA used in each checkpoint.
- Do not embed secrets in commands that may be saved to shell history or logs. Avoid printing the login INI.

## Exact Backtest & Data Execution Playbook

This is the verified, first-try workflow (proven by Checkpoint #4). Full copy-paste runbook and troubleshooting: `BACKTEST_PLAYBOOK.md`. Helper: `./run_backtest.sh`.

### Fixed facts (do not re-derive)
- Broker server name: **`HolaPrime-Server1`** (capital `P`). Older configs/guide say `Holaprime-Server1`; the server's own spelling wins. Account `71034` (demo, investor/read-only).
- Gold symbol: **`XAUUSD`** — "Gold Spot vs US Dollar", XCCY, 2 digits, contract 100, floating spread, stops level 0. There is no `GOLD`/`XAUUSD.p` on this server.
- Terminal is a **portable install**: its data directory is the install folder, so all paths (`logs/`, `Tester/`, `Config/`, report output) live under `$MT5`, not under `%APPDATA%`.
- EA staging: `$MT5/MQL5/Experts/<EA>.ex5`.

### Required one-time setup (idempotent)
```bash
export WINEPREFIX="$HOME/.wine-mt5"
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
# 1. mt5-quant preflight reads terminal_dir/config/common.ini (lowercase).
ln -sfn Config "$MT5/config"
# 2. common.ini must carry Login= and Server= (no password). UTF-16LE like the original.
```

### Step 1 — authorize the terminal once (interactive, required)
`/config:C:\mt5-login.ini` alone does **not** open a socket from a cold prefix. Log in once via the GUI:
`File -> Open an Account -> Hola Prime Ltd -> HolaPrime-Server1 -> Connect with an existing trade account`, account `71034`, password read from the private INI (never into argv/history). Verify from the decoded log that it contains:
```
'71034': authorized on HolaPrime-Server1 through Access Point 3
terminal synchronized with Hola Prime Ltd: 0 positions, 0 orders, 88 symbols
```
After this first login MT5 persists the credentials, so later `/config:` starts auto-authorize.

### Step 2 — build the tester config (private, outside the repo)
`$WINEPREFIX/drive_c/mt5-<slug>-tester.ini`, mode `600`, **plain ASCII** (the verified working one is ASCII; MT5 also accepts UTF-16LE). Template:
```ini
[Common]
Login=YOUR_LOGIN
Password=YOUR_PASSWORD
Server=HolaPrime-Server1
KeepPrivate=1
NewsEnable=0

[Tester]
Expert=ScutaZScoreEA
Symbol=XAUUSD
Period=M5
Optimization=0
Model=1
FromDate=2026.01.01
ToDate=2026.11.29
ForwardMode=0
Deposit=10000
Currency=USD
ProfitInPips=0
Leverage=100
ExecutionMode=0
Visual=0
Report=scuta_xauusd_m5
ReplaceReport=1
ShutdownTerminal=0
```
`Model`: `0` every tick, `1` 1-minute OHLC (used here), `2` open prices, `3` math calc, `4` every tick based on real ticks. `Report=` is a bare basename written into the terminal folder. Optional `[TesterInputs]` section: one `Name=Value` line per EA input (verified effective; `--input` in `run_backtest.sh` generates it).

### Step 3 — run the tester
```bash
export WINEPREFIX="$HOME/.wine-mt5" DISPLAY=:77
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
pgrep -f 'Xvfb :77' >/dev/null || { Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp >>"$HOME/mt5-project/xvfb.log" 2>&1 & sleep 2; }
pkill -f terminal64.exe 2>/dev/null; sleep 2   # single instance per data dir
wine "$MT5/terminal64.exe" '/config:C:\mt5-<slug>-tester.ini' >"$HOME/mt5-project/mt5-bt.log" 2>&1 &
```
The tester downloads M1 history on first use (needs the authorized session and a reachable access point). Confirm success in `$MT5/Tester/logs/<date>.log` (UTF-16LE): `Environment synchronized`, `Test passed in`, and `N ticks, M bars generated`.

### Step 4 — extract the report, metrics, and equity PNG
MT5 writes report artifacts into the **terminal install folder**, not the repo:
- `$MT5/<Report>.htm` — full Strategy Tester report, **UTF-16LE**
- `$MT5/<Report>.png` — equity/balance curve (`-hst.png`, `-mfemae.png`, `-holding.png` are extras)
```bash
MT5="$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal"
mkdir -p "$HOME/mt5-project/reports"
cp "$MT5/scuta_xauusd_m5.htm" "$HOME/mt5-project/reports/scuta_xauusd_m5.htm"
cp "$MT5/scuta_xauusd_m5.png" "$HOME/mt5-project/reports/scuta_xauusd_m5_equity.png"
iconv -f UTF-16LE -t UTF-8 "$MT5/scuta_xauusd_m5.htm" > /tmp/report.html
```
Parse metrics: the report is an HTML table where each `<td colspan="3">Label:</td>` is followed on the next `<tr>` line by `<td ...><b>value</b></td>`. Labels include trailing colons: `Total Net Profit:`, `Profit Factor:`, `Sharpe Ratio:`, `Total Trades:`, `Balance Drawdown Maximal:`, `Equity Drawdown Maximal:`, `History Quality:`. `run_backtest.sh` does this extraction automatically and prints a table.

### Pitfalls (each cost real time)
- Never put `Password=`/`Login=` in tracked files, checkpoints, prompts, or graph output. Keep the real INIs mode `600` under `$WINEPREFIX/drive_c/`.
- `/config:` on a cold prefix silently does nothing network-wise; do the interactive login once per prefix.
- The tester refuses to start while unsynchronized: `tester not started because terminal is not synchronized with the trade server [connect status 1, 100]`.
- Only one terminal instance can use a data dir; stop the old one before launching a tester config.
- `mt5-quant get_active_account` needs `config/common.ini` with `Login=`/`Server=`; without it preflight says "No active MT5 account session detected". `get_latest_report` reads its own DB and will say "No reports found" for terminal-launched runs — read the HTML instead.
- Market Watch cannot be driven reliably with `xdotool` here (stuck combo popups swallow clicks). Name the symbol in the tester INI instead of clicking it.
- `XAU`/`GOLD` searches returned nothing until a real login populated the 88 server symbols; use `XAUUSD`.
- MT5 logs are UTF-16LE; `grep` on them directly finds nothing. `iconv -f UTF-16LE -t UTF-8` first.
- A `/config:` start that logs startup lines but **no `Network` lines at all** usually means the private login INI names a server the terminal cannot resolve. Check the window title (`xdotool getwindowname`): `Holaprime-Server1` (lowercase `p`) is a broken spelling; the working value is `HolaPrime-Server1`. Fix only that line in `$HOME/.wine-mt5/drive_c/mt5-login.ini` (mode 600) and auto-authorization returns.
- Under Wine the terminal process `comm` is `main`, not `terminal64.exe`: `pgrep -x terminal64.exe` never matches and `pkill -f terminal64.exe` matches its own shell (killing it). Match the argv path instead: `pkill -f 'Hola Prime MT5 Terminal/terminal64\.exe'` / `pgrep -f` the same.
- Detached Wine launches need `setsid nohup wine ... >log 2>&1 </dev/null &`; a plain `&` child of a short-lived shell is torn down with the shell. Allow ~10 s before the terminal appears (a `pgrep` check that gives up sooner reports a false failure).
- This sandbox's **root filesystem can be recycled while `/home` survives** (observed 2026-12-01 14:10): Wine, Xvfb and `/var/tmp` vanish. Re-run `restore_env.sh` afterwards. Because of that, `Bases` is a real directory and only `Bases/HolaPrime-Server1/ticks` is symlinked to `/var/tmp/mt5-ticks` (recreate the target with `mkdir -p` after a recycle); real-tick data is re-downloaded on demand.
- In the Strategy Tester `TimeGMT()` returns **server time**, not UTC. Derive UTC with the EU server DST rule (+2/+3) and New York with the US DST rule; server midnight is the 17:00-NY broker-day boundary (session break 00:00-01:05 server).
- `Xvfb :77` must be running as a **persistent** process before launching Wine. Without it the terminal dies with `nodrv_CreateWindow` and writes no startup log. Wine GUI processes launched from a short-lived shell are killed when that shell exits, so run backtests through a persistent background process, not a one-shot command.

## Hola Prime $2K replay — Phase 2 facts (2026-12-01)
- **Full batch done:** 3 profiles × 422 windows = **1,266 simulations**, `Model=4`, 2025-01-01 → 2026-08-18 exclusive, ~190.7 M ticks per profile. Delivered via 4 date segments per profile (12 tester passes) because one 595-day pass exceeds the host's disk.
- **Result: 0 passes / 1,266** (A 0/204/218, B 0/17/405, C 0/10/412). Python reference 371/341/331. Maximum end balance 2,120.92 / 2,143.34 / 2,125.63 — no window reached the $2,160 gate.
- **This is a port-fidelity gap, not a market verdict:** the $5/$6 guard buffer is smaller than one $10 risk unit (first daily loss idles the day; 28–34 % of exits are `DAILY_GUARD`) and the 0.75 % ($15) aggregate cap allows only one XJN position at a time. Trade frequency is 18–35 per two-month window; 231 windows fail on 30-day inactivity. ORB legs fire only 128/87 times across 422 windows. Do not quote pass rates without this caveat.
- **Real ticks, all symbols:** every batch pass logs `real ticks begin from 2025.01.01/02` for XAUUSD, USDJPY **and NASUSD**, with no `every tick generation used` fallback. The Checkpoint #7 note (real ticks only from 2025.03.03, NASUSD none) was a partially downloaded archive and is superseded.
- **MT5 disk rule:** the tester aborts with `no disk space in ticks generating function` when the drive holding the Wine prefix has too little free space. Symlinking `Tester/bases` out, a 20 GB sparse ext4 at the cache, and a 20 GB agent `temp` all fail to satisfy it (the last one just fills the real disk). Free space on `/home` or batch the date range instead.
- **Batch with segments** via the EA inputs `InpWindowFrom` / `InpWindowTo` (chronological window-index range); `tools/run_full_batch.sh` encodes the four slices, copies CSVs + tester reports into `profile_X/`, and deletes the Common/Files copies.
- `/var/tmp` is **not durable** (a container root-FS recycle wipes it and the apt-installed Wine): re-create `/var/tmp/mt5-ticks`, `/var/tmp/mt5-tester-bases` and the two symlinks, then run `./restore_env.sh`.

## Current status
- MT5 build 6361 is installed in the persistent Wine prefix and launched under Xvfb without the Wine 9 debugger popup.
- mt5-quant v1.34.3 is installed and configured in Codex CLI.
- **Connection is verified from log evidence (2026-11-30 18:10 / 18:32):** `'71034': authorized on HolaPrime-Server1 through Access Point 3` followed by `terminal synchronized with Hola Prime Ltd: 0 positions, 0 orders, 88 symbols`. The canonical server spelling is `HolaPrime-Server1` (capital `P`); the older `Holaprime-Server1` spelling is only what the config/guide used.
- The account is a **demo account in investor (read-only) mode**: window title `71034 - HolaPrime-Server1: Demo Account - Read Only - Hedge`, log lines `trading has been disabled - investor mode` and `balance management has been disabled - investor mode`. Backtests work; live order entry does not, and live trading must stay disabled.
- **Why the earlier `/config:` logins silently failed:** the broker terminal is a portable install (its data dir is the install folder). Starting with `/config:C:\mt5-login.ini` loads settings but produced no network activity at all — no socket, no journal line. The working path is interactive: `File -> Open an Account -> Hola Prime Ltd -> HolaPrime-Server1 -> Connect with an existing trade account`, which opened TCP/443 to the broker access points and authorized at once. After that first successful interactive login the credentials were persisted, and subsequent starts with `/config:` auto-authorized from the saved account.
- **mt5-quant preflight fix:** `Config::current_account()` reads `terminal_dir/config/common.ini` (lowercase `config`) and requires `Login=` and `Server=` keys. This portable install has `Config/` (capital) whose `common.ini` held only an `Environment` hash. Fix: symlink `config -> Config` inside the terminal folder and add `Login=71034` / `Server=HolaPrime-Server1` to `Config/common.ini` (no password). `get_active_account` then returns `ready_for_backtest: true`.
- **Symbol note:** the server symbol is `XAUUSD` (description `Gold Spot vs US Dollar`, XCCY, commodities/precious metals, 2 digits, contract 100). Market Watch symbol adds could not be driven reliably through xdotool (a stuck tester combo popup swallowed clicks), so the backtest names `XAUUSD` directly in the tester config instead.
- **Hola Prime replay (Checkpoint #8):** full 1,266-simulation batch complete; `HolaPrime_MT5_Results/FINAL_COMPARISON_REPORT.md` + `summary_metrics.json` carry the results, the real-tick evidence and the divergence analysis. Next work is semantic reconciliation of the guard/risk-cap rules against the Python sources before any pass-rate comparison is treated as meaningful.
- `ScutaZScoreEA.mq5` is the compiled SCUTA implementation: closed-bar Z-score, population standard deviation, SMA trend filter, ATR(14) × 2.5 hard stop, mean-reversion exit, and fixed 0.01 lots. MetaEditor build succeeded with 0 errors/0 warnings; the `.ex5` is staged in the broker terminal's `MQL5/Experts/`.
- **2026 M5 gold backtest completed successfully** (see Checkpoint #4): XAUUSD, M5, 2026.01.01-2026.11.29, 1-minute OHLC model, $10,000, leverage 1:100, history quality 100%, 64,456 bars. Total net profit +364.51 USD (3.65%), profit factor 1.09, 933 trades, win rate 60.02% (560 wins / 373 losses), max balance drawdown 270.64 (2.60%), max equity drawdown 286.56 (2.75%), Sharpe ratio 2.78, recovery factor 1.27, expected payoff 0.39. Report archived at `reports/scuta_xauusd_m5_2026-01-01_2026-11-29.htm`.
- **Checkpoint #9 (2026-12-02):** EA rule-fidelity repair complete. `HolaPrime2K_PortfolioEA.mq5` fixed: `InpGuardMode` (0=Python-Parity, 1=Hola-Overlay), `BE_BUF_R=1.0`, `MAXPOS=NSYM*4`, OnDeinit CSV fix, ORB/X-J-N daily reset, aggregate cap single-event logging. Mode 0 full batch (1,266 windows) completed: A 0/383/39, B 0/359/63, C 0/351/71 (pass/fail/not-passed). Mode 1 results in `mode1_hola_overlay/`. See `CHECKPOINTS.md` #9 and `FINAL_COMPARISON_REPORT.md`.
- **Checkpoint #10 (2026-12-02):** Reconciliation complete. Verified provenance for both modes. `mode0_python_parity/` (Mode 0) and `mode1_hola_overlay/` (Mode 1) created with 422 rows/profile each. `validation_audit.md` created (BE_BUF=1.0 VERIFIED, guard ordering/ORP reset UNPROVEN). Reports regenerated. Zip: `~/mt5-project/HolaPrime_MT5_RECONCILED.zip`.
- Reproducible launchers: `launch_mt5_login.sh` (authorized terminal) and `launch_mt5_bt.sh` (tester config `C:\mt5-scuta-tester2.ini`, ASCII/UTF-8 ini that names `XAUUSD`). Test runs require the terminal to be authorized first; the tester refuses to start while unsynchronized.
- **M15 optimization study completed 2026-12-01 (Checkpoint #6).** `ScutaZScoreEA.mq5` gained `ExitZLevel` (default `0.0`), `UseSessionFilter` (default `false`), `StartHour` (`8`) and `EndHour` (`20`); compiled 0 errors / 0 warnings and staged. XAUUSD M15, 2026.01.01–2026.11.29, $10,000, 0.01 lots, model 1-min OHLC, history quality 100%:
  - A (M15, `ExitZLevel=0`, no session): −14.75, PF 0.99, 318 trades, 59.75% win, equity DD 4.66%, Sharpe −0.11, payoff −0.05.
  - B (M15, `ExitZLevel=1.0`, no session): −16.56, PF 0.99, 302 trades, 55.63% win, equity DD 5.72%, Sharpe −0.09, payoff −0.05.
  - C (M15, `ExitZLevel=1.0`, session 08–20): **+409.40, PF 1.24, 173 trades, 58.96% win, equity DD 2.56%, Sharpe 3.93, payoff 2.37** — the recommended configuration.
  The M5 baseline (#4) remains +364.51, PF 1.09, 933 trades, 60.02% win, DD 2.75%, Sharpe 2.78, payoff 0.39. Reports archived under `reports/scutazscoreea_xauusd_m15_{a_base,b_exit1,c_sess}_2026.01.01_2026.11.29.htm`.
- **Hola Prime $2K replay — Phase 1 complete (Checkpoint #7, 2026-12-01).** `HolaPrime2K_PortfolioEA.mq5` compiles 0 errors / 0 warnings and implements the 3-profile / 422-virtual-window design; a 5-window validation pass (`XAUUSD`, `M1`, model 4 real ticks, 2025.01.01-2025.03.10) ran end-to-end in 36 s with 14.5 M XAUUSD ticks. Verified audit facts live in `HolaPrime_MT5_Results/environment.json`: server has 88 symbols and **no NAS100** (the US Tech 100 CFD is `NASUSD`); real ticks exist for XAUUSD/USDJPY only **from 2025.03.03** and **never for NASUSD**; MT5 exposes no commission. Full resume instructions in `HolaPrime_MT5_Results/HANDOFF.md`. The container root FS was recycled the same day (Wine/Xvfb/`/var/tmp` lost, `/home` intact) so `restore_env.sh` was re-run (Wine 11.23 restored) and the validation was re-executed cleanly: 5 windows, 4 `NOT_PASSED_BY_WINDOW` + 1 `FAIL INACTIVITY_30D`, ledger/balance reconciliation exact (delta 0.0000).
- Disk: home volume was 95% used and is now ~91% free-of-temporary-data (427 MB free). Caches/installers cleared: `~/.cache/uv`, `~/.cache/wine/*`, `~/.cache/cloud-code/*`, `mt5setup.exe`. Below 85% is not reachable without deleting the Wine prefix (2.9 GB, protected), the unused `Program Files/MetaTrader 5` tree, or the installed Codex/Gemini toolchains.
- **Exact-port parity audit (2026-12-02):** `HolaPrime2K_PortfolioEA_Exact.mq5` (source SHA-256 `a3cc387c…`, `.ex5` `7e8b2f73…`) compiled 0 errors/0 warnings on build 6361 and ran window 43 (`2025.03.03`→`2025.05.03`, Model 4) for profiles A/B/C. All three ended `FAIL / INACTIVITY_30D` (A: 4 trades, 1971.56; B: 16 trades, 1981.60, 3 ORB legs; C: 11 trades, 1980.27, 6 ORB legs). Two port defects were fixed: the ORB range builder passed UTC day bounds to `CopyRates` against server-time M5 bars with an inclusive stop time, so it never froze exactly 24 bars and produced **zero** ORB trades; and the ledger's `*_utc` columns actually held server time. `HolaPrime2K_UnitHarness.mq5` unit-validates the rules this window cannot reach — **9/9 PASS** (guard 1906/1905, $20 profit lock, TP1 50 % + stop to +1R, cap 10→5 scaling, 30-day inactivity, static floor 1800, DST +2/+3 and the 17:00-NY label flip, 24-bar ORB). **Parity gate NOT passed:** the authoritative Python sources (`orb_xjn.py`, `goat5k_new2.py`, `broker_search.py`, `replay_hola_prime.py`, `locked_finalists.json`) are absent from this host, so the Python-vs-MT5 join could not be produced. See `PARITY_AUDIT.md` and `RULE_MAPPING.md`; artifacts in `reports/parity_audit/`. Do not run the 422-window batch until the Python sources are supplied.

- **Bar data exported (2026-12-03):** read-only `HolaPrime_BarExport.mq5` ran in the tester (Model 1, month-by-month append) and produced 2 years of M5 + M1 bars for EURUSD, GBPUSD, USDJPY, XAUUSD, NASUSD, U30USD. Counts: 106,399–116,951 M5 and 531,337–584,243 M1 bars each; stored gzipped in `analysis/data/` (64 MB). The loader asserts the blind holdout `2026-06-01..2026-11-30` is never loaded.
- **Server clock is UTC+3 fixed** (weekly open lands Monday 01:00 server in winter, 00:00 in summer). Session logic uses `America/New_York`; `utc = server - 3h`.
- **Live spreads measured, tester history spreads are simulated.** `HolaPrime_SpreadProbe.mq5` at 2026-12-03 09:36 server: EURUSD/GBPUSD/USDJPY 1 pt, XAUUSD 22 pts (0.22), NASUSD 23 pts (2.3), U30USD 2 pts (2.0). Tester history `spread` reads 1 for EURUSD and must not be treated as the broker spread.
- **IS edge research (2024-11-01..2026-05-31) found no gate-passing engine.** 7 pre-registered mechanisms measured post-cost; best is EURUSD ORB_FADE PF 1.034 (4/6 folds, 1.53 trades/day, 0.053 R cost drag) and 0.934 at 2x spreads; pooled FX fade 0.968; index ORB_TREND 0.666. Costs are only 3-7% of R, so the missing ingredient is gross edge, not cost. No MQL5 port and no OOS run were performed. Report: `analysis/EDGE_RESEARCH_IS.md`.
- **Raw signal facts for any future design:** FX opening-range breakouts mean-revert over 1-3 bars (EURUSD -0.31 ATR, t=-1.7); index opening-range breakouts drift up over hours (NASUSD +1.17 ATR at 12 bars, t=2.2; U30USD +0.45); EMA pullback has no measurable information; median MFE and MAE at 3 bars are both ~1.2-1.4 ATR, so a 1 ATR stop sits inside the noise.
- **Experiment #8 (wide-stop index drift harvest) also failed the gate (2026-12-03).** 3x3 surface of stop (2.5/3.0/4.0 ATR) x exit (session close / 6h / 4 ATR trail) on NASUSD+U30USD, IS only: best cell U30USD 4 ATR + 6h PF 1.092 (5/6 folds) but 1.005 at 2x spreads; a-priori primary (3.0 ATR + session close, pooled) PF 0.926 (0.805 at 2x). Combining the drift sleeve with EURUSD ORB_FADE gives PF 0.963 at 3.77 trades/day; daily R correlation is 0.030, so the low-correlation pair is real but both sleeves are below break-even. Widening is monotonic (0.74 -> 0.87 NAS, 0.91 -> 1.05 U30), i.e. the edge sits inside the noise band: +1.2 ATR drift with a 4 ATR stop caps at +0.3R for a winner vs -1R loser. Result: research stopped, findings packaged, holdout still unspent; tables in `analysis/exp8_index_drift_is.csv`, report section 7-8.
- **Experiment #9 (higher timeframes) cleared the IS gate with B2 (2026-12-03).** `analysis/htf_research.py` resamples the audited M1 bars to M15/H1/H4 and tests 4 pre-registered families (15 variants, all reported in `analysis/htf_experiments_is.csv`). **B2 = H1 ATR-compression (20-bar channel, body>=0.6, expansion breakout, 1.5 ATR stop, 3R target): 678 trades, 1.6/day, PF 1.379 at 1x / 1.334 at 2x, 6/6 quarters, 57% exact Monte Carlo pass at 0.75% risk; sequential (one position per symbol) PF 1.514 / 1.466 at 2x, DD -15.6R.** B3 also passes (PF 1.426, 6/6, MC 50.5%). A/C/D families fail. Audit: gap-aware fills 1.367, 3x cost 1.291, sweeps 1.22-1.51, jackknife 1.32-1.50, day-shift null (1000 draws, max 1.314) -> p<0.001, week bootstrap PF 1.13-1.67. Weaknesses: first 9 months PF 1.15 vs 1.64 last 9 (regime dependence); worst week -14.6R = -11% at 0.75% risk (9.2% static-floor fails; 1.4% at 0.5% risk); EURUSD/NASUSD weak legs. Holdout still unspent; no MQL5 port or OOS run yet. Next authorized step: port B2 exactly as measured, then one blind $2K OOS window.

- **Checkpoint #18 (2026-12-03) — B2 blind OOS, holdout spent, genuine failure.** Ported B2 to `HolaPrime_MT5_Results/ea/HolaPrime2K_B2_H1BreakoutEA.mq5` (H1 ATR-compression channel breakout + embedded Hola Prime $2K state machine); compiled 0/0; IS parity 75/76 matched, 98.7% reason agreement. Blind OOS (2026-06-01..2026-11-30): 148 trades, PF 0.830, net -19.5 R; 0/122 rolling 2-month windows pass at 0.75% or 0.50% risk. Full dataset PF 1.371 (IS 1.564 vs OOS 0.830). Machine-on run: 4 attempts, 2 phase passes, 2 static-floor fails, final virtual balance 1944.51. Report: `HolaPrime_MT5_Results/B2_BLIND_OOS_REPORT.md`, `summary_metrics_b2.json`, `B2_IS_PARITY_REPORT.md`. Zip: `~/mt5-project/HolaPrime_MT5_B2_OOS_VERIFIED.zip`.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.

Rules:
- When graphify-out/graph.json exists, run `graphify query "<question>"` before your first grep, search or source-file read for a codebase question, and put this rule in every subagent prompt that explores code. Read raw files only for lines the graph or an earlier read already located. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. When the answer is under a Markdown heading, `graphify section "<heading>"` prints that section's text, so the .md need not be opened. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
- A committed graphify-out/graph.json is rewritten whole on every build, so a large diff to it in a pull request is expected. Do not flag it as churn or suggest skipping the graph rebuild or its hooks.
- **Checkpoint #14 (2026-12-03) — Phase 1 symbol/tick audit completed, profit lock made opt-in, edge measured.** Probe (`HolaPrime_SymbolProbe.mq5`, `C:\mt5-probe.ini`) fixes the real symbol names: `U30USD`/`SPXUSD`/`UKOUSD`/`F40EUR`/`D30EUR` exist, `US30`/`US500`/`USOIL`/`UK100`/`GER40` do **not**; XAUUSD/XAGUSD/USDJPY/EURUSD/GBPUSD/AUDUSD/USDCAD/USDCHF/NASUSD/BTCUSD/AUDJPY/EURJPY all resolve with ~11.7k–13.2k M5 bars for 2025.01–07 and spreads 15/41/24/21/28/21/56/36/15/3301/36/80 points. **Real ticks are unavailable now** — two Model 4 XAUUSD runs (2025.04, 2026.08) both report `no real ticks, every tick generation used` and `load 34 bytes of tick data`, so every current backtest is tick-modelled and its PF is optimistic. `DAILY_PROFIT_LOCK` became the input `InpDailyProfitLockUSD` (default **0 = OFF**); the harness S3 sets the frozen $20 explicitly and still reports `HARNESS SUMMARY pass=9 fail=0` (`Test passed in 0:00:00.306`). Compile 0/0 for both files (EA source SHA-256 `820caaa9…`, `.ex5` `95bafea1…`). **Measured edge from the 1,266 ledgers is below break-even: A PF 0.949 (34,265 trades), B 0.989 (44,863), C 0.964 (50,585)** — so 0/422 is an edge result, not bad luck, and PF 1.35 needs a new signal engine, not re-tuning; profit-lock exits already account for 621/1,129/2,753 trades.
- **Checkpoint #13 (2026-12-03) — Phase 0 harness re-verified, Phase 1 feasibility frontier + symbol audit.** Environment was recycled again (no `wine`, no `Xvfb`, `/var/tmp/mt5-*` caches gone, `Bases`/`bases` dangling): `restore_env.sh` restored WineHQ Staging 11.23, the caches were recreated, and the terminal auto-authorized (`88 symbols`, investor mode). `HolaPrime2K_UnitHarness.ex5` re-ran through `C:\mt5-exact-audit-harness.ini`: `HARNESS SUMMARY pass=9 fail=0` and `Test passed in 0:00:05.683` (`Tester/logs/20261203.log`; evidence copied to `analysis/harness_evidence.log`). Symbol audit (`analysis/SYMBOL_AUDIT.md`): XAUUSD/USDJPY/NASUSD resolve with synchronized history, but **real-tick archives were wiped with `/var/tmp`** (tester reported `generate 10492 ticks`), so Model 4 coverage must be re-downloaded before any real-tick claim; the other 85 symbols are unprobed. Feasibility frontier (`analysis/feasibility_frontier.py` → `FEASIBILITY_FRONTIER.md`, `feasibility_frontier_results.csv`): Monte Carlo of the exact rules at the 0.75 % open-risk cap with 3 trades/day gives PF 1.09 → 38.2 % pass, 1.20 → 56.7 %, 1.35 → 77.3 %, 1.50 → 90.2 %; the model reproduces the observed 0/422 at 54 trades/window and PF ≤ 1.09. The daily floor is **not** binding at that sizing (max daily loss 2.25 % < 5 %); the $1,800 static floor is. Earlier claim that 80 % is mathematically impossible was **wrong**: geometry permits ~80 % at PF ≈ 1.4, so the real constraint is a sustained OOS edge (≈ Sharpe 4–5). Model is optimistic (i.i.d., realised-equity only, no costs/regime clustering).
- **Checkpoint #12 (2026-12-02 late) — Python loss-streak rule + full 422-window batch.** `HolaPrime2K_PortfolioEA_Exact.mq5` now implements the Python codebase-audited rule: `wLossStreak` is NOT cleared at the 17:00-NY boundary; it resets on any `pnl >= 0` close and, when it reaches `g_lossStreakSkip` (A 2, B/C 3) at a valid signal, that signal is consumed and the streak reset immediately (`StreakConsumesSignal`). NASUSD stays `0.1 × entry` (broker's real index margin) while `RULE_MAPPING.md` §2.6 records that Python's search used the conservative `10.0 × entry` proxy. Compile 0/0; source SHA-256 `5971f04b…`, `.ex5` `65baa15f…`. Window 43 re-verified: A/B/C `NOT_PASSED_BY_WINDOW`, 0 `INACTIVITY_30D`, 59/71/100 entries to 2025-05-02. Full batch run via `HolaPrime_MT5_Results/tools/run_exact_batch.sh`: 1,266 window results, A 0/0/422, B 0/0/422, C 0/26 (`STATIC_FLOOR_1800`)/396, 0 inactivity anywhere, trades 22,997/32,694/39,225, mean end 1,988.10/1,996.25/1,987.36, max 2,135.60/2,132.52/2,138.84. Deliverables: `FINAL_EXACT_PARITY_REPORT.md`, `summary_metrics_exact.json`, `summary_exact.csv`, `mode_exact_parity/`, `HolaPrime_MT5_EXACT_FINAL.zip` (no `.ex5`). Residual: 0 passes vs Python 371/341/331 and much higher trade frequency — documented, not tuned. See `CHECKPOINTS.md` #12.
- **Checkpoint #11 (2026-12-02 evening) — Exact-port window-43 starvation fixed.** Two port defects repaired in `HolaPrime2K_PortfolioEA_Exact.mq5`: (1) `wLossStreak[w][s]` latched permanently once it hit the profile skip count (the "reset after a non-loss" branch was unreachable), so all three profiles went silent after week 1 and failed `INACTIVITY_30D`; it is now cleared in the 17:00-NY broker-day reset block. (2) `PythonMarginPerLot` gave NASUSD gold's `10×entry`, i.e. ~$203k/lot, so the 0.01 minimum cost ~$2,028 against a $1,400 budget and every NASUSD entry was rejected; corrected to `0.1×entry` (contract 1 at 10:1). Logging-only diagnostics added: `STREAK_SKIP`, `LOT_SKIP`, `MARGIN_CAP_SCALE` (balance, 0.75 % cap dollars, lot step/min, per-lot margin/risk). Compile 0/0; source SHA-256 `d58c2f9…`, `.ex5` `719a401…`. Window 43 re-run: A/B/C all `NOT_PASSED_BY_WINDOW` with 70/73/109 entries, 31/31/34 active days, entries continuing to 2025-05-02 (pre-fix: 4/16/11 entries and `INACTIVITY_30D`). Environment repairs: `restore_env.sh` after the `wine` binary vanished, recreated `/var/tmp/mt5-{bases,tester-bases,tester-cache}`, fixed `run_audit.sh`'s `terminal\.exe` kill pattern. Python parity gate still not passed; 422-window batch still not run.
