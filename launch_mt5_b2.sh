#!/usr/bin/env bash
# Launch one B2 strategy-tester run.
# Usage: ./launch_mt5_b2.sh <config-name-without-.ini>
set -euo pipefail
export WINEPREFIX="$HOME/.wine-mt5"
export DISPLAY=:77
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
CFG="${1:?usage: launch_mt5_b2.sh <config-name>}"

pgrep -f 'Xvfb :77' >/dev/null || {
  Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp >>"$HOME/mt5-project/xvfb.log" 2>&1 &
  sleep 2
}
pkill -f terminal64.exe 2>/dev/null || true
sleep 2
exec wine "$MT5/terminal64.exe" "/config:C:\\${CFG}.ini"
