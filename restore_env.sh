#!/usr/bin/env bash
set -euo pipefail

source /etc/os-release
if [[ "${ID:-}" != ubuntu || "${VERSION_CODENAME:-}" != noble ]]; then
  echo "restore_env.sh targets Ubuntu 24.04 (noble). Detected ${PRETTY_NAME:-unknown}." >&2
  exit 1
fi

if [[ "${EUID}" -eq 0 ]]; then SUDO=(); else SUDO=(sudo); fi
"${SUDO[@]}" dpkg --add-architecture i386
"${SUDO[@]}" apt-get update
"${SUDO[@]}" apt-get install -y ca-certificates curl gnupg
"${SUDO[@]}" install -d -m 755 /etc/apt/keyrings
curl -fsSL https://dl.winehq.org/wine-builds/winehq.key \
  | gpg --dearmor \
  | "${SUDO[@]}" tee /etc/apt/keyrings/winehq-archive.key >/dev/null
curl -fsSL https://dl.winehq.org/wine-builds/ubuntu/dists/noble/winehq-noble.sources \
  | "${SUDO[@]}" tee /etc/apt/sources.list.d/winehq-noble.sources >/dev/null
"${SUDO[@]}" apt-get update
"${SUDO[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  winehq-staging xvfb xdotool x11-apps imagemagick libegl1 libegl1:i386 osslsigncode

WINEPREFIX="${WINEPREFIX:-$HOME/.wine-mt5}"
TERMINAL="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal/terminal64.exe"
LOGIN_INI="$WINEPREFIX/drive_c/mt5-login.ini"
if [[ ! -f "$TERMINAL" ]]; then
  echo "Wine packages restored. MT5 terminal not found at: $TERMINAL; install/restore it before launch."
  exit 0
fi
if [[ ! -f "$LOGIN_INI" ]]; then
  echo "Wine packages restored. No private login INI at $LOGIN_INI; create it before launch."
  exit 0
fi
if pgrep -f '[t]erminal64.exe' >/dev/null; then
  echo "MT5 terminal already appears to be running; leaving it alone."
  exit 0
fi

mkdir -p "$HOME/mt5-project"
LOG="$HOME/mt5-project/mt5.stdout.log"
PIDFILE="$HOME/mt5-project/mt5-terminal.pid"
nohup setsid xvfb-run -a env WINEPREFIX="$WINEPREFIX" wine "$TERMINAL" \
  '/config:C:\mt5-login.ini' >>"$LOG" 2>&1 </dev/null &
echo "$!" > "$PIDFILE"
echo "Started headless MT5 launcher (pid $(cat "$PIDFILE")); inspect dated files in the terminal logs directory for status."
