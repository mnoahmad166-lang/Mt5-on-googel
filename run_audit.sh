#!/usr/bin/env bash
# usage: run_audit.sh A|B|C
set -u
PROFILE="${1:?usage: run_audit.sh A|B|C}"
export WINEPREFIX="$HOME/.wine-mt5"
export DISPLAY=:77
export WINEDEBUG=-all
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
mkdir -p "$HOME/mt5-project/logs"

# Kill any live MT5/start.exe by inspecting /proc cmdlines (pkill -x does not
# match Wine's process name; pkill -f would match this script's own wrapper).
for pid in $(pgrep -f 'terminal64\.exe|start\.exe' 2>/dev/null); do
  [ "$pid" = "$$" ] && continue
  cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) || continue
  case "$cmd" in
    *run_audit.sh*) continue ;;
    *terminal64.exe*|*start.exe*|*xvfb-run*) kill -9 "$pid" 2>/dev/null ;;
  esac
done
for i in $(seq 1 20); do
  pgrep -f 'Hola Prime MT5 Terminal/terminal64.exe' >/dev/null || break
  sleep 1
done
# wait until the single-instance listener is released
for i in $(seq 1 20); do
  ss -ltn 2>/dev/null | grep -q ':22346' || break
  sleep 1
done
sleep 3

pgrep -f 'Xvfb :77' >/dev/null || { Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp >>"$HOME/mt5-project/xvfb.log" 2>&1 & sleep 2; }

: > "$HOME/mt5-project/logs/mt5-audit-${PROFILE}.log"
wine "$MT5/terminal64.exe" "/config:C:\\mt5-exact-audit-${PROFILE}.ini" >> "$HOME/mt5-project/logs/mt5-audit-${PROFILE}.log" 2>&1 &
WPID=$!
echo "$WPID" > "$HOME/mt5-project/logs/mt5-audit-${PROFILE}.pid"
wait "$WPID"
