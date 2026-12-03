"""B2 IS parity audit: MQL5 tester ledger vs the frozen Python reference.

Compares signal identity (symbol + H1 signal bar), side, entry price within
the measured spread, and the stop / target geometry.  The MQL5 EA enters at
the ask (buys) or bid (sells), so the raw entry price carries the spread;
the risk distance (entry - stop) and the target distance (target - entry)
are the spread-free quantities to compare.
"""
from __future__ import annotations

import sys

import numpy as np
import pandas as pd

PY = "analysis/b2_reference_2025H1.csv"
MQL = sys.argv[1] if len(sys.argv) > 1 else "HolaPrime_MT5_Results/oos/b2_parity_trade_ledger.csv"
START = pd.Timestamp(sys.argv[2] if len(sys.argv) > 2 else "2025-03-03", tz="UTC")
END = pd.Timestamp(sys.argv[3] if len(sys.argv) > 3 else "2025-06-01", tz="UTC")

py = pd.read_csv(PY)
mq = pd.read_csv(MQL)

# MQL5 signal_bar_utc is the H1 bar open; Python's signal_bar_utc is identical.
py["sig"] = py["signal_bar_utc"].astype(np.int64)
mq["sig"] = mq["signal_bar_utc"].astype(np.int64)

def inwin(df):
    return df[(df["sig"] >= int(START.timestamp())) & (df["sig"] < int(END.timestamp()))]

py_w = inwin(py.copy())
mq_w = inwin(mq.copy())

def keyed(df):
    out = {}
    for _, r in df.iterrows():
        out[(r["sym"], int(r["sig"]))] = r
    return out

pk = keyed(py_w)
mk = keyed(mq_w)
common = sorted(set(pk) & set(mk), key=lambda k: (k[1], k[0]))
only_py = sorted(set(pk) - set(mk), key=lambda k: (k[1], k[0]))
only_mq = sorted(set(mk) - set(pk), key=lambda k: (k[1], k[0]))

print(f"window {START.date()} .. {END.date()}")
print(f"python trades {len(py_w)}  mql5 trades {len(mq_w)}  matched {len(common)}")
print(f"only python {len(only_py)}  only mql5 {len(only_mq)}")
for k in only_py[:10]:
    print("  PY-only ", k, "side", pk[k]["side"], "entry", pk[k]["entry_px"])
for k in only_mq[:10]:
    print("  MQ-only ", k, "side", mk[k]["side"], "entry", mk[k]["entry"])

bad_side = 0
d_atr = []
d_risk_rel = []
d_tp_rel = []
d_entry_pts = []
for k in common:
    p = pk[k]
    m = mk[k]
    if int(p["side"]) != int(m["side"]):
        bad_side += 1
        continue
    d_atr.append(abs(float(m["atr14"]) - float(p["atr14"])))
    risk_p = abs(float(p["entry_px"]) - float(p["stop_px"]))
    risk_m = abs(float(m["entry"]) - float(m["stop"]))
    d_risk_rel.append(abs(risk_m - risk_p) / max(risk_p, 1e-12))
    tp_p = abs(float(p["target_px"]) - float(p["entry_px"]))
    tp_m = abs(float(m["target"]) - float(m["entry"]))
    d_tp_rel.append(abs(tp_m - tp_p) / max(tp_p, 1e-12))
    point = {"XAUUSD": 1e-2, "EURUSD": 1e-5, "GBPUSD": 1e-5, "USDJPY": 1e-3,
             "NASUSD": 1e-1, "U30USD": 1.0}[k[0]]
    d_entry_pts.append(abs(float(m["entry"]) - float(p["entry_px"])) / point)

def q(name, arr):
    if not arr:
        print(name, "n/a")
        return
    a = np.array(arr)
    print(f"{name}: median {np.median(a):.6g}  p95 {np.percentile(a, 95):.6g}  max {a.max():.6g}")

print(f"side mismatches: {bad_side}")
q("ATR14 abs diff", d_atr)
q("risk-distance rel diff", d_risk_rel)
q("target-distance rel diff", d_tp_rel)
q("entry abs diff (points)", d_entry_pts)

# R-based performance of the matched trades
for name, df in [("python", py_w), ("mql5", mq_w)]:
    r = df["r_gross"].to_numpy(float) if "r_gross" in df else np.array([])
    wins = r[r > 0].sum()
    losses = -r[r < 0].sum()
    print(f"{name}: trades {len(r)}  gross R {r.sum():.1f}  PF {wins/losses if losses>0 else float('inf'):.3f}")
