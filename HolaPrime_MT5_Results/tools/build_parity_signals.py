#!/usr/bin/env python3
"""Rebuild parity_signals_mt5.csv from the window-43 exact ledgers.

One row per entry (position), aggregating its exit legs; the Python reference
column stays UNAVAILABLE because the Python sources are not on this host.
"""
import csv, os

AUD = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "reports", "parity_audit")
PROFILES = [("A", "Profile A"), ("B", "Profile B"), ("C", "Profile C")]

rows_out = []
for tag, name in PROFILES:
    path = os.path.join(AUD, f"hp_{tag}_exact_trade_ledger.csv")
    with open(path, newline="") as fh:
        rows = list(csv.DictReader(fh))
    groups = {}
    order = []
    for r in rows:
        key = (r["window"], r["symbol_index"], r["leg"], r["direction"], r["signal_time_utc"])
        if key not in groups:
            groups[key] = []
            order.append(key)
        groups[key].append(r)
    for key in order:
        g = groups[key]
        first = g[0]
        entry = float(first["entry_price"])
        target = float(first["target_price"])
        rr = 3.0 if first["leg"] == "XJN" else 2.0
        sd = abs(target - entry) / rr
        side = 1.0 if int(first["direction"]) == 0 else -1.0
        rows_out.append([
            name, key[0], first["start_label"], key[1], key[2], key[3], key[4],
            f"{entry:.4f}", f"{sd:.4f}", f"{entry + side*sd:.4f}", f"{entry + side*rr*sd:.4f}",
            first["lots"], first["planned_risk"],
            g[-1]["exit_time_utc"], "+".join(r["exit_reason"] for r in g),
            f"{sum(float(r['commission']) for r in g):.2f}",
            f"{sum(float(r['net_pnl']) for r in g):.2f}", "UNAVAILABLE",
        ])

header = ["profile", "window", "start_label", "symbol_index", "leg", "direction",
          "signal_time_utc", "entry_price", "initial_stop_distance", "tp1", "tp2",
          "lots", "planned_risk", "exit_time_utc", "exit_reasons", "commission",
          "net_pnl", "python_reference"]
with open(os.path.join(AUD, "parity_signals_mt5.csv"), "w", newline="") as fh:
    w = csv.writer(fh)
    w.writerow(header)
    w.writerows(rows_out)
print(f"{len(rows_out)} entry rows written")
