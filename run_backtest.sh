#!/usr/bin/env bash
# run_backtest.sh — verified MT5 Strategy Tester pipeline on Wine.
#
# Usage:
#   ./run_backtest.sh --ea ScutaZScoreEA --symbol XAUUSD --tf M5 \
#                     --from 2026.01.01 --to 2026.11.29
#
# Options:
#   --ea NAME        Expert basename, no .ex5 (must exist in MQL5/Experts)   [required]
#   --symbol SYM     Tester symbol, e.g. XAUUSD                              [default XAUUSD]
#   --tf TF          Timeframe: M1 M5 M15 M30 H1 H4 D1 W1 MN                 [default M5]
#   --from DATE      Start date YYYY.MM.DD                                   [required]
#   --to DATE        End date YYYY.MM.DD                                     [required]
#   --model N        0 every tick, 1 1-min OHLC, 2 open, 3 math, 4 real      [default 1]
#   --deposit N      Initial deposit                                         [default 10000]
#   --currency C     Deposit currency                                        [default USD]
#   --leverage N     Leverage                                                [default 100]
#   --input K=V      EA input override, repeatable (goes to [TesterInputs])  [default none]
#   --tag NAME       Label added to the run slug/report name                 [default none]
#   --server NAME    Broker server spelling                                  [default HolaPrime-Server1]
#   --login-ini P    Private INI holding Login=/Password=                    [default <prefix>/drive_c/mt5-login.ini]
#   --timeout SEC    Max wait for the report                                 [default 300]
#   --keep-open      Leave the terminal running after the test
#   -h, --help       Show this help
#
# Secrets: Login/Password are read from the private INI (mode 600) and written only
# into a temporary tester INI (mode 600) under the Wine prefix. They are never
# printed, never placed in argv, and never written into the repo.

set -euo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-mt5}"
export DISPLAY="${DISPLAY:-:77}"
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"

EA="" SYMBOL="XAUUSD" TF="M5" FROM="" TO=""
MODEL=1 DEPOSIT=10000 CURRENCY="USD" LEVERAGE=100
SERVER="HolaPrime-Server1"
LOGIN_INI="$WINEPREFIX/drive_c/mt5-login.ini"
TIMEOUT=300
KEEP_OPEN=0
TAG=""
INPUTS=()

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }

usage() { sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0; }

while [ $# -gt 0 ]; do
  case "$1" in
    --ea)        EA="${2:-}"; shift 2 ;;
    --symbol)    SYMBOL="${2:-}"; shift 2 ;;
    --tf)        TF="${2:-}"; shift 2 ;;
    --from)      FROM="${2:-}"; shift 2 ;;
    --to)        TO="${2:-}"; shift 2 ;;
    --model)     MODEL="${2:-}"; shift 2 ;;
    --deposit)   DEPOSIT="${2:-}"; shift 2 ;;
    --currency)  CURRENCY="${2:-}"; shift 2 ;;
    --leverage)  LEVERAGE="${2:-}"; shift 2 ;;
    --server)    SERVER="${2:-}"; shift 2 ;;
    --input)     INPUTS+=("${2:-}"); shift 2 ;;
    --tag)       TAG="${2:-}"; shift 2 ;;
    --login-ini) LOGIN_INI="${2:-}"; shift 2 ;;
    --timeout)   TIMEOUT="${2:-}"; shift 2 ;;
    --keep-open) KEEP_OPEN=1; shift ;;
    -h|--help)   usage ;;
    *) die "Unknown option: $1 (use --help)" ;;
  esac
done

[ -n "$EA" ] && [ -n "$FROM" ] && [ -n "$TO" ] || { usage; }
for kv in ${INPUTS[@]+"${INPUTS[@]}"}; do
  case "$kv" in *=*) ;; *) die "Bad --input '$kv' (expected NAME=VALUE)" ;; esac
done
INPUTS_DESC=""
[ ${#INPUTS[@]} -gt 0 ] && INPUTS_DESC=" inputs=${INPUTS[*]}"
[ -x "$MT5/terminal64.exe" ] || die "MT5 terminal not found at: $MT5/terminal64.exe"
[ -f "$MT5/MQL5/Experts/$EA.ex5" ] || die "EA not staged: $MT5/MQL5/Experts/$EA.ex5 (compile and copy it first)"
[ -r "$LOGIN_INI" ] || die "Private login INI not readable: $LOGIN_INI"
case "$TF" in M1|M5|M15|M30|H1|H4|D1|W1|MN) ;; *) die "Bad timeframe: $TF" ;; esac
[ "$MODEL" -ge 0 ] 2>/dev/null && [ "$MODEL" -le 4 ] || die "Bad model: $MODEL"

# --- Read credentials from the private INI without echoing them -----------------
LOGIN="$(grep -m1 -E '^[[:space:]]*Login=' "$LOGIN_INI" | cut -d= -f2- | tr -d '\r[:space:]')"
PASSWORD="$(grep -m1 -E '^[[:space:]]*Password=' "$LOGIN_INI" | cut -d= -f2- | tr -d '\r' | sed 's/[[:space:]]*$//')"
[ -n "$LOGIN" ] && [ -n "$PASSWORD" ] || die "Login/Password missing in $LOGIN_INI"

SLUG="$(printf '%s' "${EA}_${SYMBOL}_${TF}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9._-' '-')"
[ -n "$TAG" ] && SLUG="${SLUG}_$(printf '%s' "$TAG" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9._-' '-')"
SLUG="${SLUG}_${FROM}_${TO}"
TESTER_INI="$WINEPREFIX/drive_c/mt5-${SLUG}-tester.ini"
REPORT_BASE="${SLUG}"

# --- Ensure display ------------------------------------------------------------
pgrep -f "Xvfb ${DISPLAY}" >/dev/null || {
  info "Starting Xvfb on ${DISPLAY}"
  Xvfb "$DISPLAY" -screen 0 1280x1024x24 -nolisten tcp >>"$PROJ/xvfb.log" 2>&1 &
  sleep 2
}

latest_terminal_log() {
  find "$MT5/logs" -maxdepth 1 -name '*.log' -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr | head -1 | cut -d' ' -f2-
}
authorized_in_log() {
  local f; f="$(latest_terminal_log)"
  [ -n "$f" ] || return 1
  iconv -f UTF-16LE -t UTF-8 "$f" 2>/dev/null \
    | grep -qE "'${LOGIN}': authorized on .*${SERVER}"
}

# --- Authorize if needed (interactive login must have happened at least once) --
if ! authorized_in_log; then
  info "No authorized session in the log yet; starting terminal with login config"
  pkill -f terminal64.exe 2>/dev/null || true; sleep 2
  wine "$MT5/terminal64.exe" '/config:C:\mt5-login.ini' >"$PROJ/mt5.stdout.log" 2>&1 &
  ok=0
  for _ in $(seq 1 30); do
    sleep 2
    if authorized_in_log; then ok=1; break; fi
  done
  if [ "$ok" -ne 1 ]; then
    die "Could not confirm authorization for login ${LOGIN} on ${SERVER}.
Do the one-time interactive login (File -> Open an Account -> Hola Prime Ltd ->
${SERVER} -> Connect with an existing trade account), confirm the log line
\"'${LOGIN}': authorized on ${SERVER}\", then re-run this script. See BACKTEST_PLAYBOOK.md section 1."
  fi
  info "Authorization confirmed in log"
fi

# --- Write the private tester INI (mode 600, ASCII) ----------------------------
umask 077
{
  printf '[Common]\n'
  printf 'Login=%s\n' "$LOGIN"
  printf 'Password=%s\n' "$PASSWORD"
  printf 'Server=%s\n' "$SERVER"
  printf 'KeepPrivate=1\n'
  printf 'NewsEnable=0\n\n'
  printf '[Tester]\n'
  printf 'Expert=%s\n' "$EA"
  printf 'Symbol=%s\n' "$SYMBOL"
  printf 'Period=%s\n' "$TF"
  printf 'Optimization=0\n'
  printf 'Model=%s\n' "$MODEL"
  printf 'FromDate=%s\n' "$FROM"
  printf 'ToDate=%s\n' "$TO"
  printf 'ForwardMode=0\n'
  printf 'Deposit=%s\n' "$DEPOSIT"
  printf 'Currency=%s\n' "$CURRENCY"
  printf 'ProfitInPips=0\n'
  printf 'Leverage=%s\n' "$LEVERAGE"
  printf 'ExecutionMode=0\n'
  printf 'Visual=0\n'
  printf 'Report=%s\n' "$REPORT_BASE"
  printf 'ReplaceReport=1\n'
  printf 'ShutdownTerminal=%s\n' "$([ "$KEEP_OPEN" -eq 1 ] && echo 0 || echo 1)"
  if [ ${#INPUTS[@]} -gt 0 ]; then
    printf '\n[TesterInputs]\n'
    for kv in "${INPUTS[@]}"; do printf '%s\n' "$kv"; done
  fi
} > "$TESTER_INI"
chmod 600 "$TESTER_INI"
trap 'rm -f "$TESTER_INI"' EXIT

# --- Run the tester ------------------------------------------------------------
info "Stopping any running terminal (one instance per data dir)"
pkill -f terminal64.exe 2>/dev/null || true; sleep 2
rm -f "$MT5/${REPORT_BASE}.htm" "$MT5/${REPORT_BASE}.png"

START_EPOCH="$(date +%s)"
info "Running tester: $EA $SYMBOL $TF $FROM..$TO model=$MODEL${TAG:+ tag=$TAG}${INPUTS_DESC}"
wine "$MT5/terminal64.exe" "/config:C:\\mt5-${SLUG}-tester.ini" >"$PROJ/mt5-bt.log" 2>&1 &

info "Waiting up to ${TIMEOUT}s for the report"
REPORT_HTM=""
for _ in $(seq 1 "$TIMEOUT"); do
  if [ -f "$MT5/${REPORT_BASE}.htm" ] && [ "$(stat -c %Y "$MT5/${REPORT_BASE}.htm")" -ge "$START_EPOCH" ]; then
    REPORT_HTM="$MT5/${REPORT_BASE}.htm"; break
  fi
  sleep 1
done

if [ -z "$REPORT_HTM" ]; then
  tlog="$(find "$MT5/Tester/logs" -maxdepth 1 -name '*.log' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-)"
  echo "--- tester log tail ---" >&2
  [ -n "$tlog" ] && iconv -f UTF-16LE -t UTF-8 "$tlog" 2>/dev/null | tail -15 >&2
  die "No report produced. If the log says 'not synchronized with the trade server', redo the interactive login (BACKTEST_PLAYBOOK.md section 1)."
fi

# --- Archive and parse ---------------------------------------------------------
mkdir -p "$PROJ/reports"
cp "$REPORT_HTM" "$PROJ/reports/${REPORT_BASE}.htm"
[ -f "$MT5/${REPORT_BASE}.png" ] && cp "$MT5/${REPORT_BASE}.png" "$PROJ/reports/${REPORT_BASE}_equity.png"

iconv -f UTF-16LE -t UTF-8 "$REPORT_HTM" > /tmp/mt5_report.html 2>/dev/null || cp "$REPORT_HTM" /tmp/mt5_report.html
metric() { awk -v lab="$1" 'index($0, lab) { getline; gsub(/.*<b>|<\/b>.*/,""); print; exit }' /tmp/mt5_report.html; }

printf '\n===== BACKTEST RESULT: %s =====\n' "$REPORT_BASE"
printf '%-26s %s\n' "Expert:"          "$EA"
printf '%-26s %s\n' "Symbol / Period:" "$SYMBOL $TF"
printf '%-26s %s .. %s\n' "Period:"    "$FROM" "$TO"
printf '%-26s %s\n' "Model:"           "$MODEL (1 = 1-min OHLC)"
printf '%-26s %s\n' "Deposit:"         "$DEPOSIT $CURRENCY @ 1:$LEVERAGE"
printf -- '------------------------------------------\n'
for label in "History Quality:" "Bars:" "Ticks:" "Total Net Profit:" "Profit Factor:" \
             "Expected Payoff:" "Recovery Factor:" "Sharpe Ratio:" "Total Trades:" \
             "Balance Drawdown Maximal:" "Equity Drawdown Maximal:"; do
  val="$(metric "$label")"
  [ -n "$val" ] && printf '%-26s %s\n' "$label" "$val"
done
printf -- '------------------------------------------\n'
printf 'Report: %s\n' "$PROJ/reports/${REPORT_BASE}.htm"
printf 'Equity: %s\n' "$PROJ/reports/${REPORT_BASE}_equity.png"
