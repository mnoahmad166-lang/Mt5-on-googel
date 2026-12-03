#!/usr/bin/env bash
# run_hp_tester.sh — mission runner for the Hola Prime $2K replay.
#
# Builds a private tester INI from the private login INI, detaches the Wine
# terminal into its own session (so a short-lived shell cannot kill it), then
# waits for either an expected report or a produced artifact file.
#
# Secrets: Login/Password are read from the private INI (mode 600) and written
# only into a temporary mode-600 tester INI under the Wine prefix. They are
# never printed and never written into the repository.
#
# Usage:
#   tools/run_hp_tester.sh --ea HolaPrime_AuditEA --symbol XAUUSD --tf M5 \
#     --from 2024.12.25 --to 2025.01.10 --model 1 --wait-file hp_audit.json
set -euo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-mt5}"
export DISPLAY="${DISPLAY:-:77}"
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
COMMON_FILES="$WINEPREFIX/drive_c/users/$USER/AppData/Roaming/MetaQuotes/Terminal/Common/Files"

EA="" SYMBOL="XAUUSD" TF="M5" FROM="" TO=""
MODEL=4 DEPOSIT=2000 CURRENCY="USD" LEVERAGE=100
SERVER="HolaPrime-Server1"
LOGIN_INI="$WINEPREFIX/drive_c/mt5-login.ini"
TIMEOUT=600
WAIT_FILE=""
REPORT_BASE=""
TAG=""
INPUTS=()

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }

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
    --tag)       TAG="${2:-}"; shift 2 ;;
    --report)    REPORT_BASE="${2:-}"; shift 2 ;;
    --wait-file) WAIT_FILE="${2:-}"; shift 2 ;;
    --input)     INPUTS+=("${2:-}"); shift 2 ;;
    --timeout)   TIMEOUT="${2:-}"; shift 2 ;;
    *) die "Unknown option: $1" ;;
  esac
done

[ -n "$EA" ] && [ -n "$FROM" ] && [ -n "$TO" ] || die "--ea/--from/--to are required"
[ -x "$MT5/terminal64.exe" ] || die "terminal64.exe not found"
[ -f "$MT5/MQL5/Experts/$EA.ex5" ] || die "EA not staged: $MT5/MQL5/Experts/$EA.ex5"

SLUG="$(printf '%s' "${EA}_${SYMBOL}_${TF}${TAG:+_$TAG}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9._-' '-')_${FROM}_${TO}"
TESTER_INI="$WINEPREFIX/drive_c/mt5-${SLUG}-tester.ini"
[ -n "$REPORT_BASE" ] || REPORT_BASE="$SLUG"

LOGIN="$(grep -m1 -E '^[[:space:]]*Login=' "$LOGIN_INI" | cut -d= -f2- | tr -d '\r[:space:]')"
PASSWORD="$(grep -m1 -E '^[[:space:]]*Password=' "$LOGIN_INI" | cut -d= -f2- | tr -d '\r' | sed 's/[[:space:]]*$//')"
[ -n "$LOGIN" ] && [ -n "$PASSWORD" ] || die "Login/Password missing in $LOGIN_INI"

# pgrep -f for the display string matches this script's own argv, so a dead
# display would never be restarted. Match the process name instead, and detach
# so the X server outlives this shell.
pgrep -x Xvfb >/dev/null || {
  info "starting Xvfb ${DISPLAY}"
  setsid nohup Xvfb "$DISPLAY" -screen 0 1280x1024x24 -nolisten tcp \
    >>"$PROJ/xvfb.log" 2>&1 </dev/null &
  sleep 3
  pgrep -x Xvfb >/dev/null || die "Xvfb failed to start on ${DISPLAY}"
}

latest_terminal_log() {
  find "$MT5/logs" -maxdepth 1 -name '*.log' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
}
authorized_in_log() {
  local f; f="$(latest_terminal_log)"; [ -n "$f" ] || return 1
  iconv -f UTF-16LE -t UTF-8 "$f" 2>/dev/null | grep -qE "'${LOGIN}': authorized on .*${SERVER}"
}

umask 077
{
  printf '[Common]\nLogin=%s\nPassword=%s\nServer=%s\nKeepPrivate=1\nNewsEnable=0\n\n' "$LOGIN" "$PASSWORD" "$SERVER"
  printf '[Tester]\nExpert=%s\nSymbol=%s\nPeriod=%s\nOptimization=0\nModel=%s\n' "$EA" "$SYMBOL" "$TF" "$MODEL"
  printf 'FromDate=%s\nToDate=%s\nForwardMode=0\nDeposit=%s\nCurrency=%s\nProfitInPips=0\n' "$FROM" "$TO" "$DEPOSIT" "$CURRENCY"
  printf 'Leverage=%s\nExecutionMode=0\nVisual=0\nReport=%s\nReplaceReport=1\nShutdownTerminal=1\n' "$LEVERAGE" "$REPORT_BASE"
  if [ ${#INPUTS[@]} -gt 0 ]; then
    printf '\n[TesterInputs]\n'
    for kv in "${INPUTS[@]}"; do printf '%s\n' "$kv"; done
  fi
} > "$TESTER_INI"
chmod 600 "$TESTER_INI"
trap 'rm -f "$TESTER_INI"' EXIT

# Wine reports comm="main", so match the argv path (never matches this script's argv).
MT5_PAT='Hola Prime MT5 Terminal/terminal64\.exe'
info "stopping any running terminal (single instance per data dir)"
pkill -f "$MT5_PAT" 2>/dev/null || true
sleep 3
pkill -9 -f "$MT5_PAT" 2>/dev/null || true
sleep 1
rm -f "$MT5/${REPORT_BASE}.htm" "$MT5/${REPORT_BASE}.png"
[ -n "$WAIT_FILE" ] && rm -f "$COMMON_FILES/$WAIT_FILE"

START_EPOCH="$(date +%s)"
info "running tester: $EA $SYMBOL $TF $FROM..$TO model=$MODEL report=$REPORT_BASE${INPUTS[*]:+ inputs=${INPUTS[*]}}"

# Detach into a new session: Wine children must survive this shell.
setsid nohup wine "$MT5/terminal64.exe" "/config:C:\\mt5-${SLUG}-tester.ini" \
  >"$PROJ/mt5-bt.log" 2>&1 </dev/null &
disown || true

info "waiting up to ${TIMEOUT}s"
HIT=0
TICK=0
for _ in $(seq 1 "$TIMEOUT"); do
  TICK=$((TICK + 1))
  if [ -n "$WAIT_FILE" ] && [ -f "$COMMON_FILES/$WAIT_FILE" ]; then HIT=1; break; fi
  if [ -z "$WAIT_FILE" ] && [ -f "$MT5/${REPORT_BASE}.htm" ] \
     && [ "$(stat -c %Y "$MT5/${REPORT_BASE}.htm")" -ge "$START_EPOCH" ]; then HIT=1; break; fi
  # Grace period: Wine needs several seconds before terminal64.exe appears.
  if [ "$TICK" -gt 25 ] && ! pgrep -f "$MT5_PAT" >/dev/null; then sleep 2; break; fi
  sleep 1
done

ELAPSED=$(( $(date +%s) - START_EPOCH ))
info "elapsed ${ELAPSED}s"
if [ "$HIT" -eq 1 ]; then
  info "artifact ready: ${WAIT_FILE:-$MT5/${REPORT_BASE}.htm}"
  sleep 8
else
  echo "--- tester log tail ---" >&2
  tlog="$(find "$MT5/Tester/logs" -maxdepth 1 -name '*.log' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-)"
  [ -n "$tlog" ] && iconv -f UTF-16LE -t UTF-8 "$tlog" 2>/dev/null | tail -20 >&2
  die "artifact not produced"
fi
