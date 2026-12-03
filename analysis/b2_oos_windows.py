"""Rolling 2-month Hola Prime $2K evaluation of the frozen B2 OOS ledger.

The tester ledger records broker server time (server = UTC+3, measured from
the audited bars); this script converts to true UTC and to America/New_York
with zoneinfo, then applies the immutable challenge state machine to every
rolling 2-month window:

  * $2,000 start, Phase 1 target $2,160, reset at the next 17:00 NY roll
  * Phase 2 target $2,100, then the challenge is passed
  * $1,800 static equity floor and a 5% daily floor measured at 17:00 NY
  * 3 active days per phase

Two floating-equity conventions bracket the truth:
  realized  floors see realized equity only (upper bound on the pass rate)
  mark2stop floors include -1R for every open position (lower bound)

Window outcome codes: PASSED, FAILED_STATIC, FAILED_DAILY,
NOT_PASSED_BY_WINDOW.
"""
from __future__ import annotations

import json
import sys
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone

import numpy as np
import pandas as pd

SERVER_OFFSET = timedelta(hours=3)
START_BAL = 2000.0
P1 = 2160.0
P2 = 2100.0
STATIC_FLOOR = 1800.0
DAILY_PCT = 0.05
MIN_ACTIVE = 3
NY = "America/New_York"


def to_utc(server_epoch: int) -> pd.Timestamp:
    return pd.Timestamp(int(server_epoch), unit="s", tz="UTC") - SERVER_OFFSET


def ny_label(ts_utc: pd.Timestamp) -> date:
    """NY broker-day label: the day rolls at 17:00 New York."""
    ny = ts_utc.tz_convert(NY)
    return (ny - pd.Timedelta(hours=17)).date()


@dataclass
class State:
    balance: float = START_BAL
    phase: int = 1
    day_label: date | None = None
    day_start: float = START_BAL
    active_days: set = field(default_factory=set)
    outcome: str = "RUNNING"
    peak: float = START_BAL

    def roll_day(self, label: date, equity: float) -> None:
        if self.day_label is None:
            self.day_label = label
        elif label != self.day_label:
            self.day_label = label
            self.day_start = equity

    def check(self, equity: float) -> None:
        if self.outcome != "RUNNING":
            return
        if self.peak < equity:
            self.peak = equity
        if equity <= STATIC_FLOOR:
            self.outcome = "FAILED_STATIC"
            return
        if equity <= self.day_start * (1.0 - DAILY_PCT):
            self.outcome = "FAILED_DAILY"
            return
        target = P1 if self.phase == 1 else P2
        if equity >= target and len(self.active_days) >= MIN_ACTIVE:
            if self.phase == 1:
                self.balance = START_BAL     # next 17:00 NY reset, modelled here
                self.phase = 2
                self.day_start = START_BAL
                self.active_days = set()
            else:
                self.outcome = "PASSED"


def evaluate(trades: pd.DataFrame, risk_pct: float, mode: str) -> tuple[State, int]:
    risk_cash = risk_pct / 100.0 * START_BAL
    st = State()
    # event timeline: entry then exit for each trade, ordered by time
    events = []
    for _, t in trades.iterrows():
        events.append((to_utc(t.entry_utc), 1, t))
        events.append((to_utc(t.exit_utc), 0, t))
    events.sort(key=lambda e: (e[0], -e[1]))
    floating = 0.0
    open_n = 0
    for ts, is_entry, t in events:
        label = ny_label(ts)
        equity_pre = st.balance + (floating if mode == "mark2stop" else 0.0)
        st.roll_day(label, equity_pre)
        st.active_days.add(label)
        if is_entry:
            open_n += 1
            if mode == "mark2stop":
                floating -= risk_cash
        else:
            open_n -= 1
            if mode == "mark2stop":
                floating += risk_cash
            st.balance += float(t.r_gross) * risk_cash
        equity = st.balance + (floating if mode == "mark2stop" else 0.0)
        st.check(equity)
        if st.outcome != "RUNNING":
            return st, open_n
    st.outcome = "NOT_PASSED_BY_WINDOW"
    return st, open_n


def month_add(d: date, months: int) -> date:
    y = d.year + (d.month - 1 + months) // 12
    m = (d.month - 1 + months) % 12 + 1
    day = min(d.day, [31, 29 if (y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)) else 28,
                      31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1])
    return date(y, m, day)


def main() -> None:
    ledger = sys.argv[1] if len(sys.argv) > 1 else \
        "HolaPrime_MT5_Results/oos/b2_oos_075_trade_ledger.csv"
    risk_pct = float(sys.argv[2] if len(sys.argv) > 2 else 0.75)
    first = date(2026, 6, 1)
    last_start = date(2026, 9, 30)   # window ends by 2026-11-30

    df = pd.read_csv(ledger)
    df["entry"] = df["entry_utc"].map(to_utc)
    df = df.sort_values("entry").reset_index(drop=True)

    rows = []
    start = first
    while start <= last_start:
        end = month_add(start, 2)
        lo = pd.Timestamp(start, tz="UTC")
        hi = pd.Timestamp(end, tz="UTC")
        sub = df[(df["entry"] >= lo) & (df["entry"] < hi)]
        if len(sub):
            for mode in ("realized", "mark2stop"):
                st, _ = evaluate(sub, risk_pct, mode)
                rows.append(dict(start=str(start), end=str(end), mode=mode,
                                 trades=len(sub), outcome=st.outcome,
                                 balance=round(st.balance, 2),
                                 phase=st.phase, peak=round(st.peak, 2)))
        start += timedelta(days=1)

    r = pd.DataFrame(rows)
    summary = {}
    for mode, g in r.groupby("mode"):
        total = len(g)
        passed = int((g.outcome == "PASSED").sum())
        summary[mode] = dict(
            windows=total, passed=passed,
            pass_pct=round(100.0 * passed / total, 1) if total else 0.0,
            failed=int(g.outcome.str.startswith("FAILED").sum()),
            not_passed=int((g.outcome == "NOT_PASSED_BY_WINDOW").sum()),
            median_trades=int(g.trades.median()) if total else 0,
        )
    print(json.dumps(summary, indent=2))
    out = ledger.replace(".csv", f"_windows_{str(risk_pct).replace('.', '')}.csv")
    r.to_csv(out, index=False)
    print("windows written to", out)


if __name__ == "__main__":
    main()
