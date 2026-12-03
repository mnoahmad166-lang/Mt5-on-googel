#!/usr/bin/env bash
export WINEPREFIX="$HOME/.wine-mt5"
export DISPLAY=:77
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
pgrep -f 'Xvfb :77' >/dev/null || { Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp >>"$HOME/mt5-project/xvfb.log" 2>&1 & sleep 2; }
exec wine "$MT5/terminal64.exe" '/config:C:\mt5-scuta-tester2.ini'
