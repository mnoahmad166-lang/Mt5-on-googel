#!/usr/bin/env bash
# run_exact_batch.sh — full 422-window batch for HolaPrime2K_PortfolioEA_Exact.
#
# Same four chronological slices as tools/run_full_batch.sh (the 595-day span
# cannot be generated in one tester pass on this host). Every window keeps its
# own $2,000 state; each slice's ToDate is past the end of the last window it
# contains.
#
# Usage: tools/run_exact_batch.sh [profiles]   (default "1 2 3")
set -uo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CF="$HOME/.wine-mt5/drive_c/users/$USER/AppData/Roaming/MetaQuotes/Terminal/Common/Files"
MT5="$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal"
RUNNER="$PROJ/HolaPrime_MT5_Results/tools/run_hp_tester.sh"
OUT="$PROJ/HolaPrime_MT5_Results/mode_exact_parity"
PROFILES="${1:-1 2 3}"

seg_from=(2025.01.01 2025.05.01 2025.10.01 2026.03.01)
seg_to=(2025.07.01 2025.12.01 2026.05.01 2026.08.18)
seg_a=(0 86 195 300)
seg_b=(86 195 300 422)

name_of() { case "$1" in 1) echo "A";; 2) echo "B";; *) echo "C";; esac; }

mkdir -p "$OUT" "$OUT/logs"
for p in $PROFILES; do
  P="$(name_of "$p")"
  mkdir -p "$OUT/profile_$P"
  for i in 0 1 2 3; do
    tag="exact_${P}_s$((i+1))"
    echo "=== profile $P ($p) segment $((i+1)): windows ${seg_a[$i]}..${seg_b[$i]} ${seg_from[$i]} -> ${seg_to[$i]}  $(date -u +%H:%M:%S)"
    "$RUNNER" --ea HolaPrime2K_PortfolioEA_Exact --symbol XAUUSD --tf M1 \
      --from "${seg_from[$i]}" --to "${seg_to[$i]}" --model 4 \
      --tag "$tag" --report "hp_$tag" \
      --input "InpProfile=$p" --input InpMaxWindows=422 \
      --input "InpWindowFrom=${seg_a[$i]}" --input "InpWindowTo=${seg_b[$i]}" \
      --input "InpRunTag=$tag" --input "InpEndDate=2026.08.18" --input InpVerbose=false \
      --timeout 3600 \
      > "$OUT/logs/run_$tag.log" 2>&1
    rc=$?
    echo "    runner rc=$rc  $(grep -E 'elapsed|ERROR' "$OUT/logs/run_$tag.log" | tail -1)"
    for f in window_results trade_ledger equity_curve; do
      if [ -f "$CF/hp_${tag}_${f}.csv" ]; then
        cp "$CF/hp_${tag}_${f}.csv" "$OUT/profile_$P/"
      else
        echo "    MISSING $f"
      fi
    done
    [ -f "$MT5/hp_$tag.htm" ] && cp "$MT5/hp_$tag.htm" "$OUT/profile_$P/tester_report_s$((i+1)).htm"
    tlog="$(find "$MT5/Tester/logs" -name '*.log' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-)"
    [ -n "$tlog" ] && iconv -f UTF-16LE -t UTF-8 "$tlog" 2>/dev/null | tail -80 > "$OUT/profile_$P/tester_log_s$((i+1)).txt"
    rm -f "$CF"/hp_${tag}_*.csv
    df -h /home | tail -1
  done
done
echo "=== batch finished $(date -u +%H:%M:%S)"
