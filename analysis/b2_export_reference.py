"""Export the frozen B2 reference ledger for the MQL5 port parity check.

Builds the unmodified B2 family from `htf_research`, keeps the raw signal
stream and the audited sequential execution gate (one position per symbol,
no entry while a trade is open; a new entry is allowed at the exact exit
timestamp).  A fresh account starts at FRESH_START, so trades opened before
that instant are discarded without gating later entries.

Outputs (analysis/):
  b2_signals_2025H1.csv   raw B2 signals with signal-bar ATR and geometry
  b2_reference_2025H1.csv sequential trades for the MQL5 parity window

Nothing here changes a B2 parameter; it only reports what the frozen rules do.
"""
from __future__ import annotations

import csv
import os
import sys

import numpy as np
import pandas as pd

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import edge_research as er
import htf_research as hr

FRESH_START = pd.Timestamp("2025-01-01", tz="UTC")
PARITY_START = pd.Timestamp("2025-03-03", tz="UTC")
PARITY_END = pd.Timestamp("2025-06-01", tz="UTC")

# signal-bar ATR for each trade: recover it from the trade's own stop distance.
# B2 always uses stop_atr = 1.5 * atr14 at the signal bar, so the distance is
# exact and needs no second pass over the data.
STOP_ATR = 1.5

raw = hr.build("B2")

# raw signals after FRESH_START, plus the geometry needed by the EA
signals = []
for t in raw:
    if t.entry_time < int(FRESH_START.timestamp()):
        continue
    risk = abs(t.entry_px - t.stop_px)
    signals.append(
        dict(
            sym=t.sym,
            signal_bar_utc=t.entry_time - 3600,
            sig_utc=t.entry_time,
            side=t.side,
            entry_px=t.entry_px,
            stop_px=t.stop_px,
            target_px=t.target_px,
            atr14=risk / STOP_ATR,
            risk_dist=risk,
        )
    )
signals.sort(key=lambda s: (s["sig_utc"], s["sym"]))

# audited sequential gate (strict: overlap only when entry < previous exit)
gated = []
last_exit: dict[str, int] = {}
for t in sorted([t for t in raw if t.entry_time >= int(FRESH_START.timestamp())],
                key=lambda t: (t.entry_time, t.sym)):
    if t.sym in last_exit and t.entry_time < last_exit[t.sym]:
        continue
    gated.append(t)
    last_exit[t.sym] = max(last_exit.get(t.sym, -10**18), t.exit_time)


def write_csv(path: str, rows: list[dict], cols: list[str]) -> None:
    with open(path, "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=cols)
        w.writeheader()
        for r in rows:
            w.writerow({c: r.get(c, "") for c in cols})


write_csv(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "b2_signals_2025H1.csv"),
    signals,
    ["sym", "signal_bar_utc", "sig_utc", "side", "entry_px", "stop_px",
     "target_px", "atr14", "risk_dist"],
)

costs = er.Costs()
rows = []
for t in gated:
    risk = abs(t.entry_px - t.stop_px)
    c = er.cost_in_r(t.sym, risk, costs)
    rows.append(
        dict(
            sym=t.sym,
            signal_bar_utc=t.entry_time - 3600,
            sig_utc=t.entry_time,
            side=t.side,
            entry_px=t.entry_px,
            stop_px=t.stop_px,
            target_px=t.target_px,
            atr14=risk / STOP_ATR,
            risk_dist=risk,
            exit_utc=t.exit_time,
            exit_px=t.exit_px,
            reason=t.reason,
            r_gross=t.r_multiple,
            r_net_1x=t.r_multiple - c,
        )
    )
rows.sort(key=lambda r: (r["sig_utc"], r["sym"]))
write_csv(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "b2_reference_2025H1.csv"),
    rows,
    ["sym", "signal_bar_utc", "sig_utc", "side", "entry_px", "stop_px",
     "target_px", "atr14", "risk_dist", "exit_utc", "exit_px", "reason",
     "r_gross", "r_net_1x"],
)


def window(lo, hi):
    return [r for r in rows if lo.timestamp() <= r["sig_utc"] < hi.timestamp()]


for name, lo, hi in [
    ("fresh 2025-01-01..2025-06-01", FRESH_START, PARITY_END),
    ("parity 2025-03-03..2025-06-01", PARITY_START, PARITY_END),
]:
    sel = window(lo, hi)
    rs = np.array([r["r_net_1x"] for r in sel])
    w = rs[rs > 0].sum()
    l_ = -rs[rs < 0].sum()
    print(f"{name}: trades {len(sel)}  signals "
          f"{len([s for s in signals if lo.timestamp() <= s['sig_utc'] < hi.timestamp()])}"
          f"  PF {w / l_ if l_ > 0 else float('inf'):.3f}  net {rs.sum():.1f}R")
print("full fresh ledger trades:", len(rows))
print("signals:", len(signals))
