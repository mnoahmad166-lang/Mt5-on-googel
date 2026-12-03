#!/usr/bin/env python3
"""audit_batch.py — Phase 2 audit for the Hola Prime $2K MT5 real-tick replay.

Reads the segmented per-profile CSVs under HolaPrime_MT5_Results/profile_{A,B,C}/,
merges them, validates row counts / keys / reconciliation / coverage, and writes
summary_metrics.json plus the tables used by FINAL_COMPARISON_REPORT.md.

Usage: python3 HolaPrime_MT5_Results/tools/audit_batch.py
"""
import csv
import glob
import json
import os
import re
import statistics as st
from collections import Counter, defaultdict
from datetime import datetime, timedelta

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROFILES = [("A", 1, "9cdf9311cf8a33"), ("B", 2, "d4d32d40be1f5b"), ("C", 3, "fa2b2339f0aa2d")]
SYMS = {0: "XAUUSD", 1: "USDJPY", 2: "NASUSD"}
REAL_TICK_START = "2025.03.03"   # XAUUSD/USDJPY real ticks begin; NASUSD none


def load(kind):
    rows = defaultdict(list)
    for name, _, _ in PROFILES:
        for f in sorted(glob.glob(os.path.join(ROOT, "profile_%s" % name, "hp_prof%s_s*_%s.csv" % (name, kind)))):
            with open(f, newline="", encoding="utf-8", errors="replace") as fh:
                for r in csv.DictReader(fh):
                    rows[name].append(r)
    return rows


def fnum(x, default=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return default


def main():
    win = load("window_results")
    trd = load("trade_ledger")
    eq = load("equity_curve")

    py_ref = {"A": (371, 21, 30), "B": (341, 51, 30), "C": (331, 56, 35)}
    out = {"generated_utc": datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"),
           "profiles": {}, "data_coverage": {}, "integrity": {}}

    all_windows = set()
    for name, pnum, cand in PROFILES:
        w = win[name]
        # one row per window key, dedupe guard
        keys = [int(fnum(r["window"], -1)) for r in w]
        dup = [k for k, c in Counter(keys).items() if c > 1]
        all_windows |= set(keys)
        fail = Counter(r["fail_reason"] for r in w)
        outc = Counter(r["outcome"] for r in w)
        d2p = [fnum(r["days_to_pass"]) for r in w if r["outcome"] == "PASS" and fnum(r["days_to_pass"]) > 0]
        min_eq = [fnum(r["min_equity"]) for r in w]
        dd = [2000.0 - m for m in min_eq]

        # ledger reconciliation per window
        ledger_pnl = defaultdict(float)
        for r in trd[name]:
            ledger_pnl[(r["window"], r["start_label"])] += fnum(r["net_pnl"])
        recon = []
        max_delta = 0.0
        for r in w:
            delta = fnum(r["balance_end"]) - 2000.0 - ledger_pnl[(r["window"], r["start_label"])]
            max_delta = max(max_delta, abs(delta))
            # 0.05 tolerance: the CSVs carry 2-decimal money, so per-trade
            # cent rounding accumulates. Anything above a nickel is a real break.
            if abs(delta) > 0.05:
                recon.append({"window": r["window"], "start": r["start_label"], "delta": round(delta, 4)})

        sym_rows = [r for r in trd[name]]
        sym_pnl = defaultdict(float)
        sym_cnt = Counter()
        leg_cnt = Counter()
        leg_pnl = defaultdict(float)
        for r in sym_rows:
            s = SYMS.get(int(fnum(r["symbol_index"], 0)), "?")
            sym_pnl[s] += fnum(r["net_pnl"])
            sym_cnt[s] += 1
            leg_cnt[r["leg"]] += 1
            leg_pnl[r["leg"]] += fnum(r["net_pnl"])
        exitr = Counter(r["exit_reason"] for r in sym_rows)

        # real-tick coverage of windows: a window is fully real-tick only when it
        # starts at/after 2025-03-03 and its symbols had real ticks (NASUSD never).
        n_full_real = sum(1 for r in w if r["requested_start"][:10].replace("-", ".") >= REAL_TICK_START)

        out["profiles"][name] = {
            "profile": "Profile %s" % name,
            "candidate_id": cand,
            "windows": len(w),
            "duplicate_window_keys": dup,
            "outcome_counts": dict(outc),
            "outcome_pct": {k: round(100.0 * v / max(len(w), 1), 2) for k, v in outc.items()},
            "pass_rate_pct": round(100.0 * outc.get("PASS", 0) / max(len(w), 1), 2),
            "fail_rate_pct": round(100.0 * outc.get("FAIL", 0) / max(len(w), 1), 2),
            "not_passed_pct": round(100.0 * outc.get("NOT_PASSED_BY_WINDOW", 0) / max(len(w), 1), 2),
            "fail_reasons": dict(fail),
            "phase1_pass_count": sum(1 for r in w if r["phase1_pass"]),
            "phase2_pass_count": sum(1 for r in w if r["phase2_pass"]),
            "days_to_pass_median": round(st.median(d2p), 1) if d2p else None,
            "days_to_pass_mean": round(st.mean(d2p), 1) if d2p else None,
            "days_to_pass_min": min(d2p) if d2p else None,
            "days_to_pass_max": max(d2p) if d2p else None,
            "balance_end_total_pnl": round(sum(fnum(r["balance_end"]) - 2000.0 for r in w), 2),
            "balance_end_mean": round(st.mean([fnum(r["balance_end"]) for r in w]), 2),
            "equity_end_mean": round(st.mean([fnum(r["equity_end"]) for r in w]), 2),
            "min_equity_min": round(min(min_eq), 2),
            "max_drawdown": {
                "median": round(st.median(dd), 2),
                "mean": round(st.mean(dd), 2),
                "p90": round(sorted(dd)[int(0.9 * (len(dd) - 1))], 2),
                "max": round(max(dd), 2),
            },
            "trades_total": len(sym_rows),
            "trades_mean_per_window": round(len(sym_rows) / max(len(w), 1), 1),
            "stopouts_total": sum(int(fnum(r["stopouts"])) for r in w),
            "guard_trips_total": sum(int(fnum(r["guard_trips"])) for r in w),
            "rejected_entries_total": sum(int(fnum(r["rejected"])) for r in w),
            "commission_total": round(sum(fnum(r["commission"]) for r in w), 2),
            "swap_total": round(sum(fnum(r["swap"]) for r in w), 2),
            "spread_cost_total": round(sum(fnum(r["spread_cost"]) for r in w), 2),
            "symbol_breakdown": {s: {"trades": sym_cnt[s], "net_pnl": round(sym_pnl[s], 2)} for s in sorted(sym_cnt)},
            "leg_breakdown": {k: {"trades": leg_cnt[k], "net_pnl": round(leg_pnl[k], 2)} for k in sorted(leg_cnt)},
            "exit_reasons": dict(exitr),
            "reconciliation_mismatches": len(recon),
            "reconciliation_max_abs_delta": round(max_delta, 4),
            "max_balance_end": round(max(fnum(r["balance_end"]) for r in w), 2),
            "windows_reaching_2100": sum(1 for r in w if fnum(r["balance_end"]) >= 2100),
            "windows_reaching_2160": sum(1 for r in w if fnum(r["balance_end"]) >= 2160),
            "reconciliation_examples": recon[:5],
            "python_reference": {"pass": py_ref[name][0], "fail": py_ref[name][1], "not_passed": py_ref[name][2]},
            "windows_starting_in_real_tick_era": n_full_real,
            "windows_in_generated_tick_era": len(w) - n_full_real,
        }

    out["data_coverage"] = {
        "xauusd_real_ticks_from": REAL_TICK_START,
        "usdjpy_real_ticks_from": REAL_TICK_START,
        "nasusd_real_ticks": "unavailable (tester generates every tick from M1)",
        "note": ("Windows starting before 2025-03-03 are replayed on MT5-generated every tick data "
                 "(M1 interpolation); NASUSD is generated for the whole range. Only XAUUSD/USDJPY "
                 "windows starting on/after 2025-03-03 are true real-tick replays."),
    }
    out["integrity"] = {
        "unique_window_keys_all_profiles": len(all_windows),
        "expected": 422,
        "every_profile_has_422": all(out["profiles"][n]["windows"] == 422 for n, _, _ in PROFILES),
        "total_simulations": sum(out["profiles"][n]["windows"] for n, _, _ in PROFILES),
        "equity_rows": {n: len(eq[n]) for n, _, _ in PROFILES},
        "ledger_rows": {n: len(trd[n]) for n, _, _ in PROFILES},
    }
    with open(os.path.join(ROOT, "summary_metrics.json"), "w") as fh:
        json.dump(out, fh, indent=2)

    for name, _, _ in PROFILES:
        p = out["profiles"][name]
        print("%s windows=%d PASS=%d (%s%%) FAIL=%d NOTPASSED=%d recon_bad=%d trades=%d" % (
            name, p["windows"], p["outcome_counts"].get("PASS", 0), p["pass_rate_pct"],
            p["outcome_counts"].get("FAIL", 0), p["outcome_counts"].get("NOT_PASSED_BY_WINDOW", 0),
            p["reconciliation_mismatches"], p["trades_total"]))
    print("unique windows:", len(all_windows), "| total sims:", out["integrity"]["total_simulations"])


if __name__ == "__main__":
    main()
