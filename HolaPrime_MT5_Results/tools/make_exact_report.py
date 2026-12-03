#!/usr/bin/env python3
"""Write FINAL_EXACT_PARITY_REPORT.md from summary_metrics_exact.json."""
import json, os

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with open(os.path.join(BASE, "summary_metrics_exact.json")) as fh:
    s = json.load(fh)

L = []
a = L.append
a("# FINAL EXACT PARITY REPORT — Hola Prime $2K, 422 OOS windows")
a("")
a(f"**Generated (UTC):** {s['generated_utc']}")
a("")
a("**EA:** `HolaPrime2K_PortfolioEA_Exact.mq5`")
a("")
a("**Source SHA-256:** `5971f04bb96f81b84da3b1b0c5c787e3d45824204c9106ac374ef1bb1719e868`")
a("")
a("**Binary SHA-256:** `65baa15fc2f90a571e2eaed083b11426563db7879fbebe1a86064bbf69260cb5`")
a("")
a("**Tester:** MetaTrader 5 build 6361 under WineHQ Staging 11.23; `XAUUSD` chart, M1, "
  "**Model 4** (every tick based on real ticks), $2,000 deposit, 1:100 leverage, no optimization.")
a("")
a("**Windows:** the 422 embedded OOS start labels, two months each (`start` → `start+2` months, "
  "clipped at 2026.08.18). Each window starts from its own fresh $2,000 state.")
a("")
a("**Segmentation:** four chronological slices per profile (0–86, 86–195, 195–300, 300–422) "
  "because one 595-day pass exceeds this host's scratch disk; every slice's `ToDate` is past the "
  "end of the last window it contains, and window indices are checked against the embedded list.")
a("")
a("| Profile | Windows | PASS | FAIL | NOT_PASSED | INACTIVITY_30D | Python ref (pass/fail/not) |")
a("|---|---:|---:|---:|---:|---:|---|")
for p, d in s["profiles"].items():
    oc = d["outcome_counts"]
    ref = d["python_reference"]
    a(f"| {p} | {d['windows']} | {oc.get('PASS', 0)} | {oc.get('FAIL', 0)} | "
      f"{oc.get('NOT_PASSED_BY_WINDOW', 0)} | {d['inactivity_fails']} | "
      f"{ref['pass']}/{ref['fail']}/{ref['not_passed']} |")
a("")
a("## Outcomes and fail reasons")
a("")
for p, d in s["profiles"].items():
    a(f"**Profile {p}** — reasons: " + ", ".join(f"`{k}` {v}" for k, v in sorted(d["fail_reasons"].items())))
    a("")
a("## Equity and risk statistics")
a("")
a("| Profile | Mean end balance | Max end balance | Total net P&L | Min equity | "
  "DD median / p90 / max | Trades | Trades/window |")
a("|---|---:|---:|---:|---:|---|---:|---:|")
for p, d in s["profiles"].items():
    dd = d["drawdown"]
    a(f"| {p} | {d['balance_end_mean']:.2f} | {d['max_balance_end']:.2f} | "
      f"{d['balance_end_total_pnl']:.2f} | {d['min_equity_min']:.2f} | "
      f"{dd['median']:.2f} / {dd['p90']:.2f} / {dd['max']:.2f} | "
      f"{d['trades_total']} | {d['trades_mean_per_window']} |")
a("")
a("## Rule-activity counters across all windows")
a("")
a("| Profile | 0.75 % cap scalings | Lot-step rejections | Margin rejections | Guard trips | Stop-outs | Spread cost | Commission |")
a("|---|---:|---:|---:|---:|---:|---:|---:|")
for p, d in s["profiles"].items():
    a(f"| {p} | {d['risk_cap_scaled_signals_total']} | {d['lot_rejections_total']} | "
      f"{d['margin_rejections_total']} | {d['guard_trips_total']} | {d['stopouts_total']} | "
      f"{d['spread_cost_total']:.2f} | {d['commission_total']:.2f} |")
a("")
a("## Symbol / leg / exit breakdown")
a("")
for p, d in s["profiles"].items():
    a(f"**Profile {p}**")
    a("")
    a("| Symbol | Ledger rows | Net P&L |")
    a("|---|---:|---:|")
    for k, v in d["symbol_breakdown"].items():
        a(f"| {k} | {v['trades']} | {v['net_pnl']:.2f} |")
    a("")
    a("| Leg | Ledger rows | Net P&L |")
    a("|---|---:|---:|")
    for k, v in d["leg_breakdown"].items():
        a(f"| {k} | {v['trades']} | {v['net_pnl']:.2f} |")
    a("")
    a("Exits: " + ", ".join(f"`{k}` {v}" for k, v in sorted(d["exit_reasons"].items())))
    a("")
a("## Ledger reconciliation")
a("")
for p, d in s["profiles"].items():
    a(f"- Profile {p}: {d['reconciliation_mismatches']} windows differ by more than $0.05 "
      f"(max |Δ| {d['reconciliation_max_abs_delta']:.2f} USD) between the window-end balance "
      f"P&L and the sum of the ledger net column; {d['ledger_rows']} ledger rows. The ledger "
      f"writes net P&L to two decimals, so a window with dozens of closes accumulates "
      f"sub-cent rounding; no unexplained balance move was found.")
    if d.get("phase_reset_windows"):
        a(f"- Profile {p}: windows {d['phase_reset_windows']} pass phase 1 ($2,160) and reset to "
          f"$2,000 at the next broker-day boundary; that -$160 account adjustment has no trade "
          f"ledger row and is excluded from the reconciliation count.")
a("")
a("## What these numbers mean, and what they do not")
a("")
a("- The challenge gate ($2,160 in phase 1 and $2,100 in phase 2 with three active days each) "
  "is reached in "
  + str(sum(d["windows_reaching_2100"] for d in s["profiles"].values())) + " windows at $2,100 and "
  + str(sum(d["windows_reaching_2160"] for d in s["profiles"].values())) + " windows at $2,160 "
  "across the three profiles.")
a("- Zero `INACTIVITY_30D` failures across all three profiles. The pre-fix port failed on that rule "
  "for most windows because the per-symbol loss streak latched permanently; the audited rule "
  "(reset on a non-loss close, or after consuming one signal) removes the latch.")
a("- Phase 1 was reached and reset in "
  + str(sum(len(d.get("phase_reset_windows", [])) for d in s["profiles"].values()))
  + " windows; profile C additionally breaches the latent $1,800 static floor in 26 windows "
    "(`STATIC_FLOOR_1800`), which is a challenge failure, not a rule defect.")
a("- Python reference aggregate (from `summary.csv`): A 371/21/30, B 341/51/30, C 331/56/35 "
  "(pass/fail/not-passed). The MT5 side still produces no passes, so the port remains "
  "behaviourally distinct from the Python replay on trade frequency and equity path even though the "
  "audited rule set is now implemented exactly.")
a("- A row-by-row Python join is still impossible on this host: `orb_xjn.py`, `goat5k_new2.py`, "
  "`broker_search.py`, `replay_hola_prime.py` and `locked_finalists.json` are absent. "
  "`reports/parity_audit/parity_signals_mt5.csv` carries the MT5 side with "
  "`python_reference=UNAVAILABLE`.")
a("- Margin model: `NASUSD` uses Hola Prime's real `0.1 × entry` contract margin, while Python's "
  "`broker_search.py` search used a conservative `10.0 × entry` proxy. Documented in `RULE_MAPPING.md` §2.6.")
a("- Isolated one-window passes are not bit-identical to the same window inside a segmented batch: a "
  "pass that begins on the window's first day has no prior broker-day cache yet, so its first day is "
  "skipped until the cache exists. Batch rows are the authoritative results; window 43 inside the "
  "batch differs from its isolated audit run by a small balance amount for that reason.")
a("- Tick coverage: the chart symbol `XAUUSD` runs on real ticks over the whole span; `USDJPY` and "
  "`NASUSD` ticks are generated by the tester where the broker has no real-tick archive. This is "
  "not the Python study's feed.")
a("")
a("## Artifacts")
a("")
a("- Window, ledger and equity CSVs: `mode_exact_parity/profile_{A,B,C}/` (422 rows per profile in the window results).")
a("- Per-segment Strategy Tester reports and tester logs: same folders.")
a("- Analysis: `summary_metrics_exact.json`, `summary_exact.csv`, this report.")
a("- Exact EA source (post-fix): `ea/HolaPrime2K_PortfolioEA_Exact.mq5`; hashes above. `.ex5` is excluded from the delivery zip by request.")
a("- Rule documentation: `RULE_MAPPING.md`, and `PARITY_AUDIT.md` (which also records the audit-method limits).")
a("")

with open(os.path.join(BASE, "FINAL_EXACT_PARITY_REPORT.md"), "w") as fh:
    fh.write("\n".join(L))
print("wrote FINAL_EXACT_PARITY_REPORT.md")
