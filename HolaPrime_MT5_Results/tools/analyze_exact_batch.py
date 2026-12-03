#!/usr/bin/env python3
"""Analyze the exact-parity 422-window batch and emit summary artifacts."""
import csv, glob, json, os, statistics, sys
from collections import Counter, defaultdict
from datetime import datetime, timezone

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(BASE, "mode_exact_parity")
REF = {"A": (371, 21, 30), "B": (341, 51, 30), "C": (331, 56, 35)}


def read_csvs(pattern):
    rows = []
    for path in sorted(glob.glob(pattern)):
        with open(path, newline="", encoding="utf-8", errors="replace") as fh:
            for row in csv.DictReader(fh):
                if row.get("window"):
                    rows.append(row)
    return rows


def num(v, default=0.0):
    try:
        return float(v)
    except (TypeError, ValueError):
        return default


def analyze(profile):
    win = read_csvs(os.path.join(OUT, f"profile_{profile}", "hp_*window_results.csv"))
    led = read_csvs(os.path.join(OUT, f"profile_{profile}", "hp_*trade_ledger.csv"))
    by_window = {}
    for row in win:
        key = int(row["window"])
        by_window[key] = row  # later segment files are distinct windows
    rows = [by_window[k] for k in sorted(by_window)]

    outcomes = Counter(r["outcome"] for r in rows)
    reasons = Counter((r.get("fail_reason") or "").strip() for r in rows if r["outcome"] == "FAIL")
    balances = [num(r["balance_end"]) for r in rows]
    dds = [2000.0 - num(r["min_equity"], 2000.0) for r in rows]
    trades = [int(num(r["trades"])) for r in rows]
    pass_n = outcomes.get("PASS", 0)

    # per-window ledger reconciliation
    net = defaultdict(float)
    sym = defaultdict(lambda: {"trades": 0, "net_pnl": 0.0})
    leg = defaultdict(lambda: {"trades": 0, "net_pnl": 0.0})
    exits = Counter()
    entry_rows = 0
    for r in led:
        w = int(r["window"])
        pnl = num(r["net_pnl"])
        net[w] += pnl
        s = ["XAUUSD", "USDJPY", "NASUSD"][int(r["symbol_index"])]
        sym[s]["trades"] += 1
        sym[s]["net_pnl"] += pnl
        leg[r["leg"]]["trades"] += 1
        leg[r["leg"]]["net_pnl"] += pnl
        exits[r["exit_reason"]] += 1
        entry_rows += 1
    # Phase-1 pass resets the account to $2,000 at the next broker-day boundary;
    # that $160 deduction has no trade-ledger row, so such windows are bookkeeping
    # exceptions rather than trade reconciliation mismatches.
    mismatches = 0
    max_delta = 0.0
    reset_windows = []
    for r in rows:
        w = int(r["window"])
        delta = abs((num(r["balance_end"]) - 2000.0) - net.get(w, 0.0))
        if (r.get("phase1_pass") or "").strip():
            reset_windows.append(w)
            continue
        max_delta = max(max_delta, delta)
        if delta > 0.05:
            mismatches += 1

    n = len(rows)
    ref_pass, ref_fail, ref_not = REF[profile]
    return {
        "profile": rows[0]["profile"] if rows else f"Profile {profile}",
        "candidate_id": rows[0]["candidate_id"] if rows else "",
        "windows": n,
        "outcome_counts": dict(outcomes),
        "pass_rate_pct": round(100.0 * pass_n / n, 2) if n else None,
        "fail_rate_pct": round(100.0 * outcomes.get("FAIL", 0) / n, 2) if n else None,
        "not_passed_pct": round(100.0 * outcomes.get("NOT_PASSED_BY_WINDOW", 0) / n, 2) if n else None,
        "fail_reasons": dict(reasons),
        "inactivity_fails": reasons.get("INACTIVITY_30D", 0),
        "balance_end_total_pnl": round(sum(b - 2000.0 for b in balances), 2),
        "balance_end_mean": round(statistics.mean(balances), 2) if balances else None,
        "min_equity_min": round(min(num(r["min_equity"], 2000.0) for r in rows), 2) if rows else None,
        "max_balance_end": round(max(balances), 2) if balances else None,
        "drawdown": {
            "median": round(statistics.median(dds), 2),
            "mean": round(statistics.mean(dds), 2),
            "p90": round(sorted(dds)[int(0.9 * (len(dds) - 1))], 2),
            "max": round(max(dds), 2),
        },
        "trades_total": sum(trades),
        "trades_mean_per_window": round(statistics.mean(trades), 1) if trades else None,
        "risk_cap_scaled_signals_total": sum(int(num(r["risk_cap_scaled_signals"])) for r in rows),
        "lot_rejections_total": sum(int(num(r["lot_rejections"])) for r in rows),
        "margin_rejections_total": sum(int(num(r["margin_rejections"])) for r in rows),
        "guard_trips_total": sum(int(num(r["guard_trips"])) for r in rows),
        "stopouts_total": sum(int(num(r["stopouts"])) for r in rows),
        "spread_cost_total": round(sum(num(r["spread_cost"]) for r in rows), 2),
        "commission_total": round(sum(num(r["commission"]) for r in rows), 2),
        "active_days_p1_mean": round(statistics.mean([num(r["active_days_p1"]) for r in rows]), 2) if rows else None,
        "windows_reaching_2100": sum(1 for b in balances if b >= 2100.0),
        "windows_reaching_2160": sum(1 for b in balances if b >= 2160.0),
        "ledger_rows": entry_rows,
        "symbol_breakdown": {k: {"trades": v["trades"], "net_pnl": round(v["net_pnl"], 2)} for k, v in sorted(sym.items())},
        "leg_breakdown": {k: {"trades": v["trades"], "net_pnl": round(v["net_pnl"], 2)} for k, v in sorted(leg.items())},
        "exit_reasons": dict(exits),
        "reconciliation_mismatches": mismatches,
        "reconciliation_max_abs_delta": round(max_delta, 2),
        "phase_reset_windows": reset_windows,
        "python_reference": {"pass": ref_pass, "fail": ref_fail, "not_passed": ref_not},
    }


def main():
    profiles = {}
    for p in ("A", "B", "C"):
        d = analyze(p)
        if not d["windows"]:
            print(f"no rows for profile {p}", file=sys.stderr)
            continue
        profiles[p] = d

    summary = {
        "generated_utc": datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S"),
        "ea": "HolaPrime2K_PortfolioEA_Exact",
        "model": 4,
        "deposit": 2000,
        "leverage": 100,
        "symbols": ["XAUUSD", "USDJPY", "NASUSD"],
        "profiles": profiles,
    }
    with open(os.path.join(BASE, "summary_metrics_exact.json"), "w") as fh:
        json.dump(summary, fh, indent=2)

    cols = ["profile", "candidate_id", "windows", "pass", "fail", "not_passed",
            "inactivity_fails", "trades_total", "trades_per_window",
            "balance_end_mean", "total_net_pnl", "max_balance_end",
            "dd_median", "dd_p90", "dd_max", "min_equity_min",
            "risk_cap_scaled_signals", "lot_rejections", "guard_trips",
            "python_pass", "python_fail", "python_not_passed"]
    with open(os.path.join(BASE, "summary_exact.csv"), "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(cols)
        for p, d in profiles.items():
            w.writerow([d["profile"], d["candidate_id"], d["windows"],
                        d["outcome_counts"].get("PASS", 0),
                        d["outcome_counts"].get("FAIL", 0),
                        d["outcome_counts"].get("NOT_PASSED_BY_WINDOW", 0),
                        d["inactivity_fails"], d["trades_total"], d["trades_mean_per_window"],
                        d["balance_end_mean"], d["balance_end_total_pnl"], d["max_balance_end"],
                        d["drawdown"]["median"], d["drawdown"]["p90"], d["drawdown"]["max"],
                        d["min_equity_min"], d["risk_cap_scaled_signals_total"],
                        d["lot_rejections_total"], d["guard_trips_total"],
                        d["python_reference"]["pass"], d["python_reference"]["fail"],
                        d["python_reference"]["not_passed"]])
    print(json.dumps({p: {k: d[k] for k in ("windows", "outcome_counts", "inactivity_fails",
                                            "trades_total", "balance_end_mean", "max_balance_end")}
                      for p, d in profiles.items()}, indent=2))


if __name__ == "__main__":
    main()
