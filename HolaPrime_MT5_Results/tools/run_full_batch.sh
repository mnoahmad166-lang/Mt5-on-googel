#!/usr/bin/env bash
# run_full_batch.sh — Phase 2 full batch, segmented for disk.
#
# The 595-day, 422-window span cannot be generated in one MT5 tester pass on
# this host: the tester's tick preprocessing needs more scratch disk than the
# 4.8 GB /home volume provides ("no disk space in ticks generating function").
# The mission permits batching ("If MT5 cannot batch 1,266 tests reliably, run
# batches and checkpoint outputs; do not change the date set or parameters"),
# so the exact same 422 start dates are evaluated in four contiguous slices of
# the chronological window list. Every window still starts from its own $2,000
# state and each slice's ToDate is past the end of the last window it contains,
# so no window is truncated.
#
# Segments (window indices into the chronological 422-date list):
#   s1 [0,86)     FromDate 2025.01.01  ToDate 2025.07.01
#   s2 [86,195)   FromDate 2025.05.01  ToDate 2025.12.01
#   s3 [195,300)  FromDate 2025.10.01  ToDate 2026.05.01
#   s4 [300,422)  FromDate 2026.03.01  ToDate 2026.08.18
set -uo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CF="$HOME/.wine-mt5/drive_c/users/$USER/AppData/Roaming/MetaQuotes/Terminal/Common/Files"
MT5="$HOME/.wine-mt5/drive_c/Program Files/Hola Prime MT5 Terminal"
RUNNER="$PROJ/HolaPrime_MT5_Results/tools/run_hp_tester.sh"
OUT="$PROJ/HolaPrime_MT5_Results"
PROFILES="${1:-1 2 3}"
GUARD_MODE="${2:-1}"   # 0=Python-parity, 1=Hola-overlay (default)
AGG_CAP="$( [ "$GUARD_MODE" = "0" ] && echo 0.0 || echo 0.75 )"

seg_from=(2025.01.01 2025.05.01 2025.10.01 2026.03.01)
seg_to=(2025.07.01 2025.12.01 2026.05.01 2026.08.18)
seg_a=(0 86 195 300)
seg_b=(86 195 300 422)

name_of() { case "$1" in 1) echo "A";; 2) echo "B";; *) echo "C";; esac; }

for p in $PROFILES; do
  P="$(name_of "$p")"
  mkdir -p "$OUT/profile_$P"
  for i in 0 1 2 3; do
    tag="prof${P}_s$((i+1))"
    echo "=== profile $P ($p) segment $((i+1)): windows ${seg_a[$i]}..${seg_b[$i]} ${seg_from[$i]} -> ${seg_to[$i]}  $(date -u +%H:%M:%S)"
    "$RUNNER" --ea HolaPrime2K_PortfolioEA --symbol XAUUSD --tf M1 \
      --from "${seg_from[$i]}" --to "${seg_to[$i]}" --model 4 \
      --tag "$tag" --report "hp_$tag" \
      --input "InpProfile=$p" --input InpMaxWindows=422 \
      --input "InpWindowFrom=${seg_a[$i]}" --input "InpWindowTo=${seg_b[$i]}" \
      --input "InpRunTag=$tag" --input "InpGuardMode=$GUARD_MODE" \
      --input "InpAggRiskCapPct=$AGG_CAP" --input InpVerbose=false \
      --timeout 3600 \
      > "$OUT/logs/run_$tag.log" 2>&1
    rc=$?
    echo "    runner rc=$rc  $(tail -2 "$OUT/logs/run_$tag.log" | head -1)"
    for f in window_results trade_ledger equity_curve; do
      [ -f "$CF/hp_${tag}_${f}.csv" ] && cp "$CF/hp_${tag}_${f}.csv" "$OUT/profile_$P/" || echo "    MISSING $f"
    done
    [ -f "$MT5/hp_$tag.htm" ] && cp "$MT5/hp_$tag.htm" "$OUT/profile_$P/tester_report_s$((i+1)).htm"
    tlog="$(find "$MT5/Tester/logs" -name '*.log' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-)"
    [ -n "$tlog" ] && iconv -f UTF-16LE -t UTF-8 "$tlog" 2>/dev/null | tail -60 > "$OUT/profile_$P/tester_log_s$((i+1)).txt"
    rm -f "$CF"/hp_${tag}_*.csv
    df -h / | tail -1
  done
done
echo "=== batch finished $(date -u +%H:%M:%S)"
