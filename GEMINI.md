# GEMINI.md — project memory and backtest playbook

This mirrors `AGENTS.md` for Gemini-style agents. Same rules, same verified facts. Read this before touching MT5 or running any test.

## Session rules
- Respond only in English (Arabic renders reversed in the terminal).
- Before exploring code, query Graphify: `graphify query "<question>"` (see the graphify section at the end).
- After any meaningful task, strategy build, backtest, or config change: update this file, `AGENTS.md`, append a dated entry to `CHECKPOINTS.md`, and refresh `graphify-out/`.
- Keep passwords and broker credentials out of tracked files, prompts, checkpoints, and graph artifacts. The real login/tester INIs live under `$WINEPREFIX/drive_c/` with mode `600`. Templates use placeholders.
- Never claim verification that logs or command output do not establish.

## Verified host state (do not re-derive)
- Host: Google Cloud Shell, Ubuntu 24.04 (Noble). Wine: WineHQ **Staging 11.23** (Wine 9 caused a false "A debugger has been found running" popup). Prefix: `$HOME/.wine-mt5`.
- Terminal (portable install): `$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal/terminal64.exe`, MT5 build 6361. Because it is portable, **all data dirs live in the install folder** (`logs/`, `Tester/`, `Config/`, report output).
- Broker server: **`HolaPrime-Server1`** (capital `P`; older configs say `Holaprime-Server1`). Account `71034`, demo, **investor (read-only)** — backtests work, live orders do not.
- Gold symbol: **`XAUUSD`** ("Gold Spot vs US Dollar", XCCY, 2 digits, contract 100). No `GOLD`/`XAUUSD.p`.
- Display: headless via `Xvfb :77` (or `xvfb-run -a`); `xdotool` installed.
- mt5-quant v1.34.3 checkout at `$HOME/mt5-project/mt5-quant`, binary `$HOME/.local/bin/mt5-quant`.

## Exact Backtest & Data Execution Playbook

### One-time setup (idempotent)
```bash
export WINEPREFIX="$HOME/.wine-mt5"
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
ln -sfn Config "$MT5/config"     # mt5-quant preflight needs lowercase config/common.ini
```

### Step 1 — authorize once, interactively
`/config:` from a cold prefix loads settings but opens **no socket**. Log in once:
`File -> Open an Account -> Hola Prime Ltd -> HolaPrime-Server1 -> Connect with an existing trade account`, login `71034`, password read from the private INI into a shell variable (never into argv/history).

Verify from the decoded log (UTF-16LE):
```bash
MT5="$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal"
latest=$(find "$MT5/logs" -maxdepth 1 -name '*.log' -printf '%T@ %p\n' | sort -nr | head -1 | cut -d' ' -f2-)
iconv -f UTF-16LE -t UTF-8 "$latest" | grep -E "authorized on HolaPrime-Server1|terminal synchronized"
```
Must show `'71034': authorized on HolaPrime-Server1` and `terminal synchronized ... 88 symbols`. After this, credentials persist and later `/config:` starts auto-authorize.

### Step 2 — tester config (private, mode 600, OUTSIDE the repo)
`$WINEPREFIX/drive_c/mt5-<slug>-tester.ini`, plain ASCII:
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
`Model`: 0 every tick, 1 1-min OHLC (used), 2 open prices, 3 math, 4 real ticks. `Report=` is a bare basename.

### Step 3 — run
```bash
export WINEPREFIX="$HOME/.wine-mt5" DISPLAY=:77
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
pgrep -f 'Xvfb :77' >/dev/null || { Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp >>"$HOME/mt5-project/xvfb.log" 2>&1 & sleep 2; }
pkill -f terminal64.exe 2>/dev/null; sleep 2
wine "$MT5/terminal64.exe" '/config:C:\mt5-<slug>-tester.ini' >"$HOME/mt5-project/mt5-bt.log" 2>&1 &
```
Success evidence in `$MT5/Tester/logs/<date>.log` (UTF-16LE): `Environment synchronized`, `Test passed in`, `N ticks, M bars generated`.

### Step 4 — extract report + metrics + equity PNG
Output lands in the **terminal folder**: `$MT5/<Report>.htm` (UTF-16LE) and `$MT5/<Report>.png` (equity curve).
```bash
MT5="$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal"
mkdir -p "$HOME/mt5-project/reports"
cp "$MT5/scuta_xauusd_m5.htm" "$HOME/mt5-project/reports/scuta_xauusd_m5.htm"
cp "$MT5/scuta_xauusd_m5.png" "$HOME/mt5-project/reports/scuta_xauusd_m5_equity.png"
iconv -f UTF-16LE -t UTF-8 "$MT5/scuta_xauusd_m5.htm" > /tmp/report.html
```
Metrics are an HTML table: `<td colspan="3">Label:</td>` then the next line `<td ...><b>value</b></td>`. Labels carry trailing colons (`Total Net Profit:`, `Profit Factor:`, `Sharpe Ratio:`, `Total Trades:`, `Balance Drawdown Maximal:`, `Equity Drawdown Maximal:`, `History Quality:`). `run_backtest.sh` extracts and prints them automatically.

### Pitfalls that cost time
- `/config:` on a cold prefix ≠ connection; do the interactive login first.
- Tester refuses while unsynchronized: `tester not started because terminal is not synchronized with the trade server [connect status 1, 100]`.
- One terminal per data dir — stop the old process before launching a tester config.
- `mt5-quant get_active_account` needs `config/common.ini` (`Login=`/`Server=`); else "No active MT5 account session detected". `get_latest_report` reads its own DB and returns "No reports found" for terminal-launched runs — read the HTML.
- `xdotool` cannot reliably drive Market Watch (stuck combo popups); name the symbol in the INI instead.
- MT5 logs/reports are UTF-16LE; `grep` directly finds nothing.
- Never print or commit the INIs' `Password=`/`Login=`.

## Graphify

This project has a knowledge graph at `graphify-out/`. When the user types `/graphify`, use the installed Graphify skill first. Rules:
- If `graphify-out/graph.json` exists, run `graphify query "<question>"` before grep/source reads for codebase questions. Use `graphify path "A" "B"` and `graphify explain "<concept>"` for relationships/concepts. `graphify section "<heading>"` prints a markdown section.
- If `graphify-out/wiki/index.md` exists, use it for broad navigation.
- Read `graphify-out/GRAPH_REPORT.md` only for broad architecture review.
- After modifying code, run `graphify update .` (AST-only). Dirty graph files are expected; a large `graph.json` diff is normal.
- Refresh with:
  ```bash
  export PATH="$HOME/.local/bin:$PATH"
  cd "$HOME/mt5-project"
  graphify extract . --code-only --cargo --no-gitignore
  graphify cluster-only . --no-label
  ```
