# BACKTEST_PLAYBOOK.md — MT5 Strategy Tester on Wine, end to end

A copy-pasteable, verified runbook for this host. It covers compiling an `.mq5` EA, confirming/downloading history, running the Strategy Tester headlessly, and parsing the report + equity curve. Every fact here is taken from a real working run (Checkpoint #4); nothing is assumed.

Target: Ubuntu 24.04 Cloud Shell, WineHQ Staging 11.23, portable Hola Prime MT5 build 6361, account `71034` on `HolaPrime-Server1`.

---

## 0. Environment (set once per shell)

```bash
export WINEPREFIX="$HOME/.wine-mt5"
export DISPLAY=:77
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
PROJ="$HOME/mt5-project"
```

Everything below uses these variables. The terminal is a **portable install**, so its data directory *is* the install folder: `logs/`, `Tester/`, `Config/`, `MQL5/`, and generated reports all live under `$MT5`.

Sanity checks:

```bash
wine --version                              # must be Staging 11.23 (Wine 9 shows a false debugger popup)
test -x "$MT5/terminal64.exe" && echo "terminal OK"
pgrep -f 'Xvfb :77' >/dev/null || { Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp >>"$PROJ/xvfb.log" 2>&1 & sleep 2; }
```

### The one-time symlink mt5-quant needs

`mt5-quant`'s preflight reads `terminal_dir/config/common.ini` (lowercase). This install has `Config/` (capital). Create the alias:

```bash
ln -sfn Config "$MT5/config"
ls -ld "$MT5/config"          # -> Config
```

`Config/common.ini` must also contain `Login=` and `Server=` (no password needed):

```bash
iconv -f UTF-16LE -t UTF-8 "$MT5/Config/common.ini" | grep -E '^(Login|Server)='
# expect: Login=<your login>  and  Server=HolaPrime-Server1
```

---

## 1. Authorize the terminal (required before any test)

`/config:C:\mt5-login.ini` from a cold prefix **loads settings but opens no network socket**. The tester then fails with `not synchronized with the trade server [connect status 1, 100]`. Authorize once through the GUI:

1. Launch: `wine "$MT5/terminal64.exe" '/config:C:\mt5-login.ini' &`
2. `File -> Open an Account -> Hola Prime Ltd -> HolaPrime-Server1 -> Connect with an existing trade account`
3. Login `71034`; password from the private INI, e.g.
   ```bash
   PW=$(grep -m1 '^Password=' "$WINEPREFIX/drive_c/mt5-login.ini" | cut -d= -f2-)
   xdotool type --delay 60 "$PW"; unset PW
   ```
   Never place the password in argv, a tracked file, or the history.

Verify from the decoded log — this is the only valid proof:

```bash
latest=$(find "$MT5/logs" -maxdepth 1 -name '*.log' -printf '%T@ %p\n' | sort -nr | head -1 | cut -d' ' -f2-)
iconv -f UTF-16LE -t UTF-8 "$latest" > "$PROJ/terminal.log"
grep -E "'71034': authorized on HolaPrime-Server1|terminal synchronized with" "$PROJ/terminal.log"
```

Expected:
```
'71034': authorized on HolaPrime-Server1 through Access Point 3
terminal synchronized with Hola Prime Ltd: 0 positions, 0 orders, 88 symbols
```
After this first login MT5 persists the credentials, so later `/config:` starts authorize automatically.

> Account status: demo + investor (read-only). `trading has been disabled - investor mode` is normal. Backtests still run; live order entry does not, and live trading must remain disabled.

---

## 2. Compile the EA

Source lives at `$PROJ/<EA>.mq5`; the terminal loads `.ex5` from `$MT5/MQL5/Experts/`.

```bash
# Compile via MetaEditor under Wine using a Z: path (mt5-quant's compile_ea path translation is unreliable)
ME="$MT5/MetaEditor64.exe"
lcase="$MT5/metaeditor64.exe"
[ -e "$lcase" ] || ln -sf "$ME" "$lcase"

wine "$MT5/MetaEditor64.exe" \
  "/compile:Z:\\home\\$USER\\mt5-project\\MyEA.mq5" \
  "/log:Z:\\home\\$USER\\mt5-project\\MyEA.log"
```

- Result is in `$PROJ/MyEA.log` (UTF-16LE): look for `0 errors, 0 warnings`.
- If MT5 cannot find MetaEditor due to case, the lowercase symlink above fixes it.
- Stage the binary into the tester's Experts folder:
  ```bash
  cp "$PROJ/MyEA.ex5" "$MT5/MQL5/Experts/MyEA.ex5"
  ls -l "$MT5/MQL5/Experts/MyEA.ex5"
  ```

---

## 3. History data (downloaded by the tester)

You do not normally pre-download. The first tester run on a symbol downloads M1 history from the broker (requires the authorized session above). To confirm what is cached:

```bash
find "$MT5/Tester/bases" -maxdepth 3 -type d | head
# e.g. .../Tester/bases/HolaPrime-Server1/history/XAUUSD
```

Success evidence in `$MT5/Tester/logs/<date>.log` (UTF-16LE):

```bash
tlog=$(find "$MT5/Tester/logs" -maxdepth 1 -name '*.log' -printf '%T@ %p\n' | sort -nr | head -1 | cut -d' ' -f2-)
iconv -f UTF-16LE -t UTF-8 "$tlog" | grep -E "Environment synchronized|Test passed|bars generated"
```

Verified example:
```
XAUUSD,M5: 1288973 ticks, 64456 bars generated. Environment synchronized in 0:00:00.211.
Test passed in 0:00:00.909 (including ticks preprocessing 0:00:00.110)
```

A `History Quality: 100%` line in the final report confirms the data was complete.

---

## 4. Tester config (private, mode 600, outside the repo)

Write `$WINEPREFIX/drive_c/mt5-<slug>-tester.ini`. Keep the real one out of git and chmod it:

```bash
cat > "$WINEPREFIX/drive_c/mt5-myEA-tester.ini" <<'INI'
[Common]
Login=YOUR_LOGIN
Password=YOUR_PASSWORD
Server=HolaPrime-Server1
KeepPrivate=1
NewsEnable=0

[Tester]
Expert=MyEA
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
Report=myea_xauusd_m5
ReplaceReport=1
ShutdownTerminal=0
INI
chmod 600 "$WINEPREFIX/drive_c/mt5-myEA-tester.ini"
```

Field notes:
- `Model`: `0` every tick · `1` 1-minute OHLC (used in the verified run) · `2` open prices · `3` math calc · `4` every tick from real ticks.
- `Report=` is a bare basename; MT5 writes `$MT5/<Report>.htm` and `$MT5/<Report>.png`.
- `ShutdownTerminal=1` closes MT5 after the test (handy for cron); `0` keeps it open.
- Use the canonical server `HolaPrime-Server1` (capital `P`).
- The INI may be plain ASCII (verified working) or UTF-16LE; either is accepted.

---

## 5. Run the test

Only one terminal can use a data dir, so stop any running instance first:

```bash
export WINEPREFIX="$HOME/.wine-mt5" DISPLAY=:77
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
pkill -f terminal64.exe 2>/dev/null; sleep 2
wine "$MT5/terminal64.exe" '/config:C:\mt5-myEA-tester.ini' >"$HOME/mt5-project/mt5-bt.log" 2>&1 &
```

Wait for the report file, then confirm the process finished:

```bash
for i in $(seq 1 60); do
  [ -f "$MT5/myea_xauusd_m5.htm" ] && break
  sleep 2
done
ls -l "$MT5"/myea_xauusd_m5*.htm "$MT5"/myea_xauusd_m5*.png
```

Or just use the wrapper: `./run_backtest.sh --ea MyEA --symbol XAUUSD --tf M5 --from 2026.01.01 --to 2026.11.29`.

### Passing EA inputs (variants of the same EA)

`--input NAME=VALUE` (repeatable) writes a `[TesterInputs]` section into the private tester INI; `--tag NAME` keeps the run slug/report name distinct when only inputs change. Verified working (Checkpoint #6):

```bash
./run_backtest.sh --ea ScutaZScoreEA --symbol XAUUSD --tf M15 \
  --from 2026.01.01 --to 2026.11.29 --tag C_sess \
  --input ExitZLevel=1.0 --input UseSessionFilter=true --input StartHour=8 --input EndHour=20
# -> scutazscoreea_xauusd_m15_c_sess_2026.01.01_2026.11.29.htm / .png
```

> Launching under a short-lived shell tears the Wine process down with it. For long runs use a persistent background process (or `run_backtest.sh` itself, which waits for the report before exiting), and make sure `Xvfb :77` was started persistently.

---

## 6. Parse the report, metrics, and equity curve

Archive the artifacts into the repo:

```bash
mkdir -p "$HOME/mt5-project/reports"
cp "$MT5/myea_xauusd_m5.htm" "$HOME/mt5-project/reports/myea_xauusd_m5.htm"
cp "$MT5/myea_xauusd_m5.png" "$HOME/mt5-project/reports/myea_xauusd_m5_equity.png"
# optional extras: -hst.png (history), -mfemae.png, -holding.png
```

Decode and extract (the HTML is **UTF-16LE**):

```bash
iconv -f UTF-16LE -t UTF-8 "$MT5/myea_xauusd_m5.htm" > /tmp/report.html

metric() {  # metric "Total Net Profit:" /tmp/report.html
  awk -v lab="$1" 'index($0, lab) { getline; gsub(/.*<b>|<\/b>.*/,""); print; exit }' "$2"
}
metric "Total Net Profit:"        /tmp/report.html
metric "Profit Factor:"           /tmp/report.html
metric "Total Trades:"            /tmp/report.html
metric "Sharpe Ratio:"            /tmp/report.html
metric "Balance Drawdown Maximal:" /tmp/report.html
metric "Equity Drawdown Maximal:"  /tmp/report.html
metric "History Quality:"          /tmp/report.html
```

Table shape (label cell, then next row's `<b>value</b>` cell):
```html
<td nowrap colspan="3">Total Net Profit:</td>
<td nowrap><b>364.51</b></td>
```
Labels always end with `:`; numbers use a space as thousands separator (`4 539.38`).

If you need the equity curve as an image to share, the tester's `<Report>.png` is the balance/equity plot; no extra step is needed.

### mt5-quant note
`get_latest_report` reads mt5-quant's **own** SQLite DB and returns `No reports found in database` for a run started by the terminal's `/config:` tester. Either use mt5-quant's `run_backtest` tool end-to-end, or read the HTML as above. `get_active_account` works once `config/common.ini` has `Login=`/`Server=`.

---

## 7. Troubleshooting matrix

| Symptom | Cause | Fix |
|---|---|---|
| `tester not started because terminal is not synchronized with the trade server [connect status 1, 100]` | No authorized session | Do §1 interactive login once; verify `authorized on HolaPrime-Server1` in log |
| `/config:` start shows only startup lines, no socket | Cold prefix / never logged in | Interactive login first; credentials then persist |
| `No active MT5 account session detected` (mt5-quant) | `config/common.ini` missing `Login=`/`Server=` or no `config` symlink | `ln -sfn Config "$MT5/config"` + add keys |
| `cannot select symbol in market watch` | Symbol not in Market Watch | Name it in the tester INI (`Symbol=XAUUSD`); don't rely on xdotool clicks |
| `XAU`/`GOLD` search empty | Market Watch not populated (needs a real login) | Log in; the server then lists 88 symbols including `XAUUSD` |
| Report/metrics grep finds nothing | The HTM/log is UTF-16LE | `iconv -f UTF-16LE -t UTF-8` first |
| `get_latest_report` → "No reports found" | Run came from terminal, not mt5-quant | Parse `$MT5/<Report>.htm` directly |
| Second launch does nothing / wrong config | One instance per data dir | `pkill -f terminal64.exe` before launching |
| Terminal starts but logs **no** `Network` lines at all | Private login INI names an unresolvable server (window title shows `Holaprime-Server1`) | Fix the `Server=` line to `HolaPrime-Server1`; auto-auth returns |
| `nodrv_CreateWindow` / no startup log at all | No X display | Start `Xvfb :77` as a persistent process first |
| False "A debugger has been found running" | Wine 9 | Use WineHQ Staging 11.23 |
| MetaEditor can't find source / error 106 | Path translation under Wine | Pass `Z:\home\...\file.mq5` and run MetaEditor64 directly |
| Disk fills during history download | Home volume small (~4.8 GB) | Clear `~/.cache/{uv,wine,cloud-code}`; never delete the Wine prefix |

---

## 8. Guardrails

- Real INIs: mode `600`, under `$WINEPREFIX/drive_c/`, never committed, never printed.
- Backtests download history — run only when asked.
- Preserve exact EA, symbol, timeframe, dates, model, deposit, leverage in every checkpoint.
- Keep EAs/live trading disabled outside the tester; this account is read-only anyway.
- Record metrics only from the report/log; never infer numbers.
