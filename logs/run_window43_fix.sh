#!/usr/bin/env bash
set -u
export WINEPREFIX="$HOME/.wine-mt5"
export DISPLAY=:77
export WINEDEBUG=-all
MT5="$WINEPREFIX/drive_c/Program Files/Hola Prime MT5 Terminal"
LOG="$MT5/logs/20261202.log"
OUT="$HOME/mt5-project/logs/window43_fix_run.log"
: > "$OUT"
say(){ echo "$@" | tee -a "$OUT"; }

kill_mt5(){
  for pid in $(pgrep -f 'terminal64\.exe|start\.exe' 2>/dev/null); do
    cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) || continue
    case "$cmd" in *run_audit.sh*|*run_window43_fix.sh*) continue;; esac
    kill -9 "$pid" 2>/dev/null
  done
  sleep 3
}

say "== $(date -u) warm-up =="
kill_mt5
pgrep -f 'Xvfb :77' >/dev/null || { Xvfb :77 -screen 0 1280x1024x24 -nolisten tcp >>"$HOME/mt5-project/xvfb.log" 2>&1 & sleep 2; }

before=$(iconv -f UTF-16LE -t UTF-8 "$LOG" 2>/dev/null | grep -c "terminal synchronized")
wine "$MT5/terminal64.exe" '/config:C:\mt5-login.ini' >>"$HOME/mt5-project/logs/warm.log" 2>&1 &
wpid=$!
ok=0
for i in $(seq 1 120); do
  now=$(iconv -f UTF-16LE -t UTF-8 "$LOG" 2>/dev/null | grep -c "terminal synchronized")
  if [ "$now" -gt "$before" ]; then say "synced after ${i}s"; ok=1; break; fi
  sleep 1
done
[ "$ok" -eq 1 ] || say "WARN: no fresh synchronization seen"
sleep 5
kill_mt5
wait "$wpid" 2>/dev/null

for P in A B C; do
  say "== $(date -u) profile $P =="
  bash "$HOME/mt5-project/run_audit.sh" "$P" >>"$OUT" 2>&1
  say "run_audit $P exit=$?"
  src="$WINEPREFIX/drive_c/users/mno_ahmad166/AppData/Roaming/MetaQuotes/Terminal/Common/Files"
  for f in hp_${P}_exact_window_results.csv hp_${P}_exact_trade_ledger.csv hp_${P}_exact_equity_curve.csv; do
    cp "$src/$f" "$HOME/mt5-project/reports/parity_audit/$f" 2>/dev/null && say "collected $f"
  done
done

cp "$MT5/Tester/logs/20261202.log" "$HOME/mt5-project/reports/parity_audit/tester_journal_raw.log" 2>/dev/null
iconv -f UTF-16LE -t UTF-8 "$MT5/Tester/logs/20261202.log" > "$HOME/mt5-project/reports/parity_audit/tester_journal_utf8.log" 2>/dev/null
iconv -f UTF-16LE -t UTF-8 "$LOG" > "$HOME/mt5-project/reports/parity_audit/terminal_journal_utf8.log" 2>/dev/null
say "== $(date -u) DONE =="
