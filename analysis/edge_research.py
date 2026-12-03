"""Edge research harness for the Hola Prime $2K program.

Data: analysis/data/bars_<SYM>_{m5,m1}.csv.gz exported from MT5
(server time = UTC+3 fixed).  All timestamps are converted to UTC and to
America/New_York for session logic.

Cost model:  live measured spreads (points) from HolaPrime_SpreadProbe run
on the broker terminal, plus a slippage buffer per side and an optional
commission in USD per lot round turn.

Scope: in-sample only.  2024-11-01 .. 2026-05-31.  The window
2026-06-01 .. 2026-11-30 is a blind holdout and is deliberately never
loaded by this script.

No parameter grid search: a small, pre-registered set of mechanisms is
evaluated once; walk-forward folds only measure stability.
"""
from __future__ import annotations

import gzip
import json
import math
import os
from dataclasses import dataclass

import numpy as np
import pandas as pd

DATA_DIR = os.path.join(os.path.dirname(__file__), "data")

# Live spreads measured 2026-12-03 09:36 server time (06:36 UTC), points.
LIVE_SPREAD_POINTS = {
    "EURUSD": 1.0,
    "GBPUSD": 1.0,
    "USDJPY": 1.0,
    "XAUUSD": 22.0,
    "NASUSD": 23.0,
    "U30USD": 2.0,
}
POINT = {
    "EURUSD": 1e-5,
    "GBPUSD": 1e-5,
    "USDJPY": 1e-3,
    "XAUUSD": 1e-2,
    "NASUSD": 1e-1,
    "U30USD": 1.0,
}
DIGITS = {"EURUSD": 5, "GBPUSD": 5, "USDJPY": 3, "XAUUSD": 2, "NASUSD": 1, "U30USD": 0}

IS_START = pd.Timestamp("2024-11-01", tz="UTC")
IS_END = pd.Timestamp("2026-06-01", tz="UTC")       # exclusive
HOLDOUT_START = pd.Timestamp("2026-06-01", tz="UTC")  # never loaded


@dataclass
class SymbolData:
    sym: str
    m5: pd.DataFrame  # columns: time, open, high, low, close; index int
    m1: pd.DataFrame
    m5_utc: np.ndarray  # int64 epoch seconds
    m1_utc: np.ndarray
    m5_ny: pd.DatetimeIndex


def _read(sym: str, tf: str) -> pd.DataFrame:
    path = os.path.join(DATA_DIR, f"bars_{sym}_{tf}.csv.gz")
    df = pd.read_csv(path)
    df = df.drop_duplicates("time", keep="last").sort_values("time").reset_index(drop=True)
    return df


def load_symbol(sym: str, start=IS_START, end=IS_END) -> SymbolData:
    m5 = _read(sym, "m5")
    m1 = _read(sym, "m1")
    t5 = pd.to_datetime(m5.time, unit="s", utc=True)
    t1 = pd.to_datetime(m1.time, unit="s", utc=True)
    mask5 = (t5 >= start) & (t5 < end)
    mask1 = (t1 >= start) & (t1 < end)
    m5 = m5.loc[mask5].reset_index(drop=True)
    m1 = m1.loc[mask1].reset_index(drop=True)
    t5 = t5.loc[mask5].reset_index(drop=True)
    t1 = t1.loc[mask1].reset_index(drop=True)
    assert t5.max() < HOLDOUT_START and t1.max() < HOLDOUT_START, "holdout leaked"
    m5_utc = m5.time.to_numpy(np.int64)
    m1_utc = m1.time.to_numpy(np.int64)
    return SymbolData(
        sym=sym,
        m5=m5,
        m1=m1,
        m5_utc=m5_utc,
        m1_utc=m1_utc,
        m5_ny=pd.DatetimeIndex(t5.dt.tz_convert("America/New_York")),
    )


# ----------------------------------------------------------------------------
# indicators
# ----------------------------------------------------------------------------

def atr(df: pd.DataFrame, period: int) -> np.ndarray:
    high = df.high.to_numpy(float)
    low = df.low.to_numpy(float)
    close = df.close.to_numpy(float)
    prev = np.empty_like(close)
    prev[0] = close[0]
    prev[1:] = close[:-1]
    tr = np.maximum(high - low, np.maximum(np.abs(high - prev), np.abs(low - prev)))
    out = np.empty_like(tr)
    if len(tr) < period:
        out.fill(np.nan)
        return out
    out[: period - 1] = np.nan
    out[period - 1] = tr[:period].mean()
    alpha = 1.0 / period
    for i in range(period, len(tr)):
        out[i] = out[i - 1] + alpha * (tr[i] - out[i - 1])
    return out


def ema(values: np.ndarray, period: int) -> np.ndarray:
    out = np.empty_like(values, dtype=float)
    alpha = 2.0 / (period + 1.0)
    out[0] = values[0]
    for i in range(1, len(values)):
        out[i] = out[i - 1] + alpha * (values[i] - out[i - 1])
    return out


# ----------------------------------------------------------------------------
# execution simulation
# ----------------------------------------------------------------------------

@dataclass
class Trade:
    sym: str
    family: str
    side: int          # +1 long, -1 short
    signal_i: int      # M5 bar index that produced the signal
    entry_time: int
    entry_px: float
    stop_px: float
    target_px: float
    exit_time: int
    exit_px: float
    reason: str
    r_multiple: float  # gross R before costs


def _find_m1_index(m1_utc: np.ndarray, ts: int) -> int:
    return int(np.searchsorted(m1_utc, ts, side="left"))


def simulate_trade(
    data: SymbolData,
    side: int,
    entry_m1_idx: int,
    entry_px: float,
    stop_px: float,
    target_px: float,
    max_hold_min: int,
    breakeven_at_r: float | None,
) -> tuple[int, float, str]:
    """Walk M1 bars from entry until stop/target/time exit.

    Conservative fills: stop is assumed to gap at the evaluated price when it
    triggers intrabar; target requires the level to be traded through.
    Returns (exit_m1_idx, exit_price, reason).
    """
    m1 = data.m1
    o = m1.open.to_numpy(float)
    h = m1.high.to_numpy(float)
    l = m1.low.to_numpy(float)
    c = m1.close.to_numpy(float)
    risk = entry_px - stop_px if side > 0 else stop_px - entry_px
    be_px = None
    if breakeven_at_r is not None:
        be_px = entry_px + side * breakeven_at_r * risk
    limit = entry_m1_idx + max_hold_min
    n = len(o)
    i = entry_m1_idx
    while i < n and i < limit:
        if side > 0:
            hit_stop = l[i] <= stop_px
            hit_tp = h[i] >= target_px
        else:
            hit_stop = h[i] >= stop_px
            hit_tp = l[i] <= target_px
        if hit_stop and hit_tp:
            # ambiguous bar: assume stop first (conservative)
            return i, stop_px, "STOP"
        if hit_stop:
            return i, stop_px, "STOP"
        if hit_tp:
            return i, target_px, "TARGET"
        if be_px is not None and (side > 0 and h[i] >= be_px or side < 0 and l[i] <= be_px):
            stop_px = entry_px
            be_px = None
        i += 1
    if i >= n:
        i = n - 1
    return i, c[i], "TIME"


# ----------------------------------------------------------------------------
# cost model
# ----------------------------------------------------------------------------

@dataclass
class Costs:
    spread_mult: float = 1.0     # multiplier on measured live spread
    slip_frac: float = 0.50      # slippage per side as fraction of spread
    commission_per_lot: float = 0.0  # USD round turn per standard lot


def cost_in_r(sym: str, stop_distance: float, costs: Costs) -> float:
    spread = LIVE_SPREAD_POINTS[sym] * POINT[sym] * costs.spread_mult
    slip = spread * costs.slip_frac * 2.0
    total = spread + slip
    if costs.commission_per_lot > 0:
        # commission as a price-equivalent on one standard lot
        contract_value = 100000.0 if sym not in ("XAUUSD", "NASUSD", "U30USD") else 100.0
        total += costs.commission_per_lot / contract_value
    return total / max(stop_distance, 1e-12)


# ----------------------------------------------------------------------------
# mechanism families
# ----------------------------------------------------------------------------

def _session_bars(ny: pd.DatetimeIndex, start_hm: str, end_hm: str) -> np.ndarray:
    """Boolean mask of M5 bars whose NY local start lies in [start, end)."""
    mins = ny.hour * 60 + ny.minute
    s = int(start_hm.split(":")[0]) * 60 + int(start_hm.split(":")[1])
    e = int(end_hm.split(":")[0]) * 60 + int(end_hm.split(":")[1])
    m = (mins >= s) & (mins < e)
    return m


def family_orb(data: SymbolData, session: str, n_range: int = 6, atr_mult: float = 1.0,
               tp_r: float = 3.0, max_hold_min: int = 240,
               expansion: float = 1.2) -> list[Trade]:
    """Opening-range breakout inside London (03:00-09:00 ET) or NY (09:30-16:00 ET).

    Pre-registered rules:
      - range = first n_range M5 bars of the session;
      - require range width in [0.5, 2.0] * ATR14;
      - breakout: M5 close > range_high (long) or < range_low (short) + 0.1 ATR;
      - require ATR(6) >= expansion * ATR(96) at signal bar;
      - stop = 1.0 ATR from entry; target = tp_r * ATR; breakeven at +1R;
      - time exit at session end (max_hold_min).
    """
    if session == "LONDON":
        s_hm, e_hm, exit_hm = "03:00", "09:00", "09:00"
    else:
        s_hm, e_hm, exit_hm = "09:30", "16:00", "16:00"
    ny = data.m5_ny
    inset = _session_bars(ny, s_hm, e_hm)
    a14 = atr(data.m5, 14)
    a6 = atr(data.m5, 6)
    a96 = atr(data.m5, 96)
    o = data.m5.open.to_numpy(float)
    h = data.m5.high.to_numpy(float)
    l = data.m5.low.to_numpy(float)
    c = data.m5.close.to_numpy(float)
    mins = ny.hour * 60 + ny.minute
    dates = ny.date
    trades: list[Trade] = []
    n = len(c)
    i = 1
    while i < n - n_range - 2:
        if not inset[i] or (i > 0 and inset[i - 1]):
            i += 1
            continue
        # first bar of a session: build range
        if i + n_range >= n:
            break
        rng_hi = h[i:i + n_range].max()
        rng_lo = l[i:i + n_range].min()
        width = rng_hi - rng_lo
        a = a14[i + n_range]
        if not np.isfinite(a) or a <= 0 or width < 0.5 * a or width > 2.0 * a:
            i += 1
            continue
        end_min = int(exit_hm.split(":")[0]) * 60 + int(exit_hm.split(":")[1])
        start_min = int(s_hm.split(":")[0]) * 60 + int(s_hm.split(":")[1])
        d = dates[i]
        j = i + n_range
        entered = False
        while j < n and dates[j] == d and inset[j] and mins[j] < end_min:
            if np.isfinite(a6[j]) and np.isfinite(a96[j]) and a6[j] >= expansion * a96[j]:
                if c[j] > rng_hi + 0.1 * a and not entered:
                    entry_ts = data.m5_utc[j] + 300
                    m1i = _find_m1_index(data.m1_utc, entry_ts)
                    if m1i >= len(data.m1):
                        break
                    entry_px = data.m1.open.to_numpy(float)[m1i]
                    stop = entry_px - atr_mult * a
                    tp = entry_px + tp_r * a
                    max_hold = max(30, min(max_hold_min, (end_min - mins[j]) + 30))
                    ex_i, ex_px, reason = simulate_trade(
                        data, +1, m1i, entry_px, stop, tp, max_hold, breakeven_at_r=1.0)
                    r = (ex_px - entry_px) / (entry_px - stop)
                    trades.append(Trade(data.sym, f"ORB_{session}", +1, j, entry_ts,
                                        entry_px, stop, tp, int(data.m1_utc[ex_i]), ex_px,
                                        reason, r))
                    entered = True
                elif c[j] < rng_lo - 0.1 * a and not entered:
                    entry_ts = data.m5_utc[j] + 300
                    m1i = _find_m1_index(data.m1_utc, entry_ts)
                    if m1i >= len(data.m1):
                        break
                    entry_px = data.m1.open.to_numpy(float)[m1i]
                    stop = entry_px + atr_mult * a
                    tp = entry_px - tp_r * a
                    max_hold = max(30, min(max_hold_min, (end_min - mins[j]) + 30))
                    ex_i, ex_px, reason = simulate_trade(
                        data, -1, m1i, entry_px, stop, tp, max_hold, breakeven_at_r=1.0)
                    r = (entry_px - ex_px) / (stop - entry_px)
                    trades.append(Trade(data.sym, f"ORB_{session}", -1, j, entry_ts,
                                        entry_px, stop, tp, int(data.m1_utc[ex_i]), ex_px,
                                        reason, r))
                    entered = True
            j += 1
        i = j
    return trades


def family_sweep(data: SymbolData, mode: str = "ASIA", tp_mode: str = "MID",
                 max_hold_min: int = 180) -> list[Trade]:
    """Liquidity-sweep fade.

    ASIA mode: during 20:00-02:00 ET, if the M5 high breaks the prior day's
    high by > 0.1 ATR and the bar closes back below it -> short fade; mirror
    for lows.  Stop beyond the sweep extreme by 0.25 ATR; target = prior day
    midpoint (MID) or 1.5R fixed.
    """
    a = atr(data.m5, 14)
    o = data.m5.open.to_numpy(float)
    h = data.m5.high.to_numpy(float)
    l = data.m5.low.to_numpy(float)
    c = data.m5.close.to_numpy(float)
    ny = data.m5_ny
    mins = ny.hour * 60 + ny.minute
    dates = np.asarray(ny.date)
    # daily OHLC in NY dates
    uniq = np.unique(dates)
    day_high = np.array([float(h[dates == dd].max()) for dd in uniq])
    day_low = np.array([float(l[dates == dd].min()) for dd in uniq])
    prior_hi = np.full(len(c), np.nan)
    prior_lo = np.full(len(c), np.nan)
    for k in range(1, len(uniq)):
        m = dates == uniq[k]
        prior_hi[m] = day_high[k - 1]
        prior_lo[m] = day_low[k - 1]
    asia = ((mins >= 20 * 60) | (mins < 2 * 60))
    trades: list[Trade] = []
    n = len(c)
    cooldown_end = -1
    for i in range(96, n - 1):
        if i < cooldown_end or not asia[i] or not np.isfinite(a[i]) or not np.isfinite(prior_hi[i]):
            continue
        if h[i] > prior_hi[i] + 0.1 * a[i] and c[i] < prior_hi[i]:
            entry_ts = data.m5_utc[i] + 300
            m1i = _find_m1_index(data.m1_utc, entry_ts)
            if m1i >= len(data.m1):
                continue
            entry_px = data.m1.open.to_numpy(float)[m1i]
            stop = h[i] + 0.25 * a[i]
            if tp_mode == "MID":
                tp = (prior_hi[i] + prior_lo[i]) / 2.0
            else:
                tp = entry_px - 1.5 * (stop - entry_px)
            ex_i, ex_px, reason = simulate_trade(data, -1, m1i, entry_px, stop, tp,
                                                 max_hold_min, breakeven_at_r=None)
            r = (entry_px - ex_px) / (stop - entry_px)
            trades.append(Trade(data.sym, f"SWEEP_{mode}", -1, i, entry_ts, entry_px,
                                stop, tp, int(data.m1_utc[ex_i]), ex_px, reason, r))
            cooldown_end = i + 6
        elif l[i] < prior_lo[i] - 0.1 * a[i] and c[i] > prior_lo[i]:
            entry_ts = data.m5_utc[i] + 300
            m1i = _find_m1_index(data.m1_utc, entry_ts)
            if m1i >= len(data.m1):
                continue
            entry_px = data.m1.open.to_numpy(float)[m1i]
            stop = l[i] - 0.25 * a[i]
            if tp_mode == "MID":
                tp = (prior_hi[i] + prior_lo[i]) / 2.0
            else:
                tp = entry_px + 1.5 * (entry_px - stop)
            ex_i, ex_px, reason = simulate_trade(data, +1, m1i, entry_px, stop, tp,
                                                 max_hold_min, breakeven_at_r=None)
            r = (ex_px - entry_px) / (entry_px - stop)
            trades.append(Trade(data.sym, f"SWEEP_{mode}", +1, i, entry_ts, entry_px,
                                stop, tp, int(data.m1_utc[ex_i]), ex_px, reason, r))
            cooldown_end = i + 6
    return trades


def family_pullback(data: SymbolData, ema_fast: int = 20, tp_r: float = 2.0,
                    max_hold_min: int = 360) -> list[Trade]:
    """Trend-continuation pullback.

    Regime: M5 EMA50 > M5 EMA200 and close > EMA200 (long mirror for short).
    Entry: two consecutive closes on the pullback side of EMA20 followed by a
    close back through EMA20 in the trend direction.
    Stop: recent 3-bar swing extreme -/+ 0.3 ATR; target 2R; breakeven at +1R.
    """
    close = data.m5.close.to_numpy(float)
    high = data.m5.high.to_numpy(float)
    low = data.m5.low.to_numpy(float)
    a = atr(data.m5, 14)
    e20 = ema(close, ema_fast)
    e50 = ema(close, 50)
    e200 = ema(close, 200)
    n = len(close)
    trades: list[Trade] = []
    cooldown_end = -1
    for i in range(202, n - 1):
        if i < cooldown_end or not np.isfinite(a[i]):
            continue
        up = e50[i] > e200[i] and close[i] > e200[i]
        dn = e50[i] < e200[i] and close[i] < e200[i]
        if up and close[i - 2] < e20[i - 2] and close[i - 1] < e20[i - 1] and close[i] > e20[i]:
            entry_ts = data.m5_utc[i] + 300
            m1i = _find_m1_index(data.m1_utc, entry_ts)
            if m1i >= len(data.m1):
                continue
            entry_px = data.m1.open.to_numpy(float)[m1i]
            stop = low[i - 2:i + 1].min() - 0.3 * a[i]
            if entry_px <= stop:
                continue
            tp = entry_px + tp_r * (entry_px - stop)
            ex_i, ex_px, reason = simulate_trade(data, +1, m1i, entry_px, stop, tp,
                                                 max_hold_min, breakeven_at_r=1.0)
            r = (ex_px - entry_px) / (entry_px - stop)
            trades.append(Trade(data.sym, "PULLBACK", +1, i, entry_ts, entry_px, stop, tp,
                                int(data.m1_utc[ex_i]), ex_px, reason, r))
            cooldown_end = i + 6
        elif dn and close[i - 2] > e20[i - 2] and close[i - 1] > e20[i - 1] and close[i] < e20[i]:
            entry_ts = data.m5_utc[i] + 300
            m1i = _find_m1_index(data.m1_utc, entry_ts)
            if m1i >= len(data.m1):
                continue
            entry_px = data.m1.open.to_numpy(float)[m1i]
            stop = high[i - 2:i + 1].max() + 0.3 * a[i]
            if entry_px >= stop:
                continue
            tp = entry_px - tp_r * (stop - entry_px)
            ex_i, ex_px, reason = simulate_trade(data, -1, m1i, entry_px, stop, tp,
                                                 max_hold_min, breakeven_at_r=1.0)
            r = (entry_px - ex_px) / (stop - entry_px)
            trades.append(Trade(data.sym, "PULLBACK", -1, i, entry_ts, entry_px, stop, tp,
                                int(data.m1_utc[ex_i]), ex_px, reason, r))
            cooldown_end = i + 6
    return trades


# ----------------------------------------------------------------------------
# metrics and walk-forward
# ----------------------------------------------------------------------------

MECHANISMS = {
    "ORB_LONDON": lambda d: family_orb(d, "LONDON"),
    "ORB_NY": lambda d: family_orb(d, "NY"),
    "SWEEP_ASIA": lambda d: family_sweep(d, "ASIA", "MID"),
    "SWEEP_ASIA_15R": lambda d: family_sweep(d, "ASIA", "FIXED"),
    "PULLBACK": lambda d: family_pullback(d),
}


def fold_of(ts: int) -> str:
    t = pd.Timestamp(ts, unit="s", tz="UTC")
    q = (t.month - 1) // 4 + 1
    return f"{t.year}-Q{q}"


def summarize(trades: list[Trade], costs: Costs, sym: str) -> dict:
    if not trades:
        return {"trades": 0}
    rs = []
    for t in trades:
        stop = abs(t.entry_px - t.stop_px)
        cr = cost_in_r(sym, stop, costs)
        rs.append(t.r_multiple - cr)
    rs = np.array(rs)
    wins = rs[rs > 0].sum()
    losses = -rs[rs < 0].sum()
    pf = wins / losses if losses > 0 else math.inf
    return {
        "trades": int(len(rs)),
        "pf": float(pf),
        "win_pct": float(100.0 * (rs > 0).mean()),
        "expectancy_r": float(rs.mean()),
        "net_r": float(rs.sum()),
        "avg_win_r": float(rs[rs > 0].mean()) if (rs > 0).any() else 0.0,
        "avg_loss_r": float(rs[rs < 0].mean()) if (rs < 0).any() else 0.0,
        "max_dd_r": float(_max_dd(rs)),
    }


def _max_dd(rs: np.ndarray) -> float:
    eq = np.cumsum(rs)
    peak = np.maximum.accumulate(eq)
    dd = eq - peak
    return float(dd.min()) if len(dd) else 0.0


def run(verbose: bool = True) -> pd.DataFrame:
    rows = []
    for sym in LIVE_SPREAD_POINTS:
        data = load_symbol(sym)
        if verbose:
            print(f"{sym}: M5={len(data.m5):,} M1={len(data.m1):,}")
        for name, fn in MECHANISMS.items():
            trades = fn(data)
            if not trades:
                continue
            base = Costs(spread_mult=1.0, slip_frac=0.50)
            s = summarize(trades, base, sym)
            if s["trades"] == 0:
                continue
            s["pf_x2"] = summarize(trades, Costs(spread_mult=2.0, slip_frac=0.50), sym)["pf"]
            s["pf_x3"] = summarize(trades, Costs(spread_mult=3.0, slip_frac=0.50), sym)["pf"]
            s["tp_per_day"] = round(s["trades"] / 421.0, 2)
            folds = {}
            for t in trades:
                folds.setdefault(fold_of(t.entry_time), []).append(t)
            fold_pf = {}
            for f, ts_ in sorted(folds.items()):
                rs = []
                for t in ts_:
                    rs.append(t.r_multiple - cost_in_r(sym, abs(t.entry_px - t.stop_px), base))
                rs = np.array(rs)
                w = rs[rs > 0].sum()
                l = -rs[rs < 0].sum()
                fold_pf[f] = float(w / l) if l > 0 else math.inf
            s["folds"] = json.dumps({k: round(v, 2) if math.isfinite(v) else 99.0
                                     for k, v in fold_pf.items()})
            good = sum(1 for v in fold_pf.values() if v >= 1.0)
            s["fold_positive"] = f"{good}/{len(fold_pf)}"
            s["symbol"] = sym
            s["mechanism"] = name
            rows.append(s)
    return pd.DataFrame(rows)


# ----------------------------------------------------------------------------
# v2 mechanisms, pre-registered after IS diagnostics (2026-12-03)
#   ORB_TREND : index opening-range breakouts trend for hours -> hold, trail,
#               stop behind the range, exit at session end.
#   ORB_FADE  : FX opening-range breakouts mean-revert -> fade the failed break.
# ----------------------------------------------------------------------------

def simulate_trade_trail(
    data: SymbolData,
    side: int,
    entry_m1_idx: int,
    entry_px: float,
    stop_px: float,
    max_hold_min: int,
    trail_atr: float,
    atr0: float,
    breakeven_at_r: float | None = None,
) -> tuple[int, float, str]:
    m1 = data.m1
    o = m1.open.to_numpy(float)
    h = m1.high.to_numpy(float)
    l = m1.low.to_numpy(float)
    c = m1.close.to_numpy(float)
    risk = abs(entry_px - stop_px)
    be = None if breakeven_at_r is None else entry_px + side * breakeven_at_r * risk
    n = len(o)
    limit = min(entry_m1_idx + max_hold_min, n)
    ext = entry_px
    i = entry_m1_idx
    while i < limit:
        if side > 0:
            if l[i] <= stop_px:
                return i, stop_px, "STOP"
            ext = max(ext, h[i])
            if trail_atr is not None:
                trail = ext - trail_atr * atr0
                if be is not None and ext >= be:
                    trail = max(trail, entry_px)
                stop_px = max(stop_px, trail)
        else:
            if h[i] >= stop_px:
                return i, stop_px, "STOP"
            ext = min(ext, l[i])
            if trail_atr is not None:
                trail = ext + trail_atr * atr0
                if be is not None and ext <= be:
                    trail = min(trail, entry_px)
                stop_px = min(stop_px, trail)
        i += 1
    i = min(limit, n) - 1
    return i, c[i], "TIME"


def _orb_setup(d, s_min, e_min, n_range=6, lookback_sessions=20):
    """Yield candidate breakout bars of normal-sized session opening ranges.

    Range width is normalised by the rolling median width of the same session
    over the prior `lookback_sessions` sessions (a 30-min range is 2-4x a
    5-min ATR, so comparing against ATR directly would be a unit error).
    """
    a = atr(d.m5, 14)
    a6 = atr(d.m5, 6)
    a96 = atr(d.m5, 96)
    h = d.m5.high.to_numpy(float)
    l = d.m5.low.to_numpy(float)
    c = d.m5.close.to_numpy(float)
    ny = d.m5_ny
    mins = ny.hour * 60 + ny.minute
    dates = np.asarray(ny.date)
    n = len(c)

    # 1. collect session ranges
    sessions = []  # (first_bar, end_bar, hi, lo, width)
    i = 1
    while i < n - n_range - 2:
        if not (s_min <= mins[i] < e_min) or (i > 0 and s_min <= mins[i - 1] < e_min):
            i += 1
            continue
        rng_hi = h[i:i + n_range].max()
        rng_lo = l[i:i + n_range].min()
        j = i + n_range
        while j < n and dates[j] == dates[i] and s_min <= mins[j] < e_min:
            j += 1
        sessions.append((i, j, rng_hi, rng_lo, float(rng_hi - rng_lo)))
        i = max(i + 1, j)

    widths = np.array([s[4] for s in sessions])
    # 2. rolling reference width over prior sessions (strictly prior)
    for k, (first, end, hi, lo, width) in enumerate(sessions):
        prior = widths[max(0, k - lookback_sessions):k]
        if len(prior) < 10:
            continue
        ref = float(np.median(prior))
        if ref <= 0 or width < 0.5 * ref or width > 2.0 * ref:
            continue
        a0 = a[first + n_range]
        if not np.isfinite(a0) or a0 <= 0:
            continue
        for j in range(first + n_range, end):
            yield j, hi, lo, a0, a6[j], a96[j], c[j]


def family_orb_trend(d, symbols_ok=("NASUSD", "U30USD"), n_range=6,
                     trail_atr=2.0, be_at_r=1.0, extra_hold_min=120) -> list[Trade]:
    """Index opening-range continuation: stop behind the range, trail 2 ATR,
    exit when the trail is hit or at session end + extra hold."""
    if d.sym not in symbols_ok:
        return []
    trades: list[Trade] = []
    sessions = {"LONDON": (180, 540, 540), "NY": (570, 960, 960)}
    h = d.m5.high.to_numpy(float)
    l = d.m5.low.to_numpy(float)
    c = d.m5.close.to_numpy(float)
    mins = d.m5_ny.hour * 60 + d.m5_ny.minute
    for sess, (s_min, e_min, close_min) in sessions.items():
        entered = False
        cur_date = None
        for j, rng_hi, rng_lo, a0, a6j, a96j, cj in _orb_setup(d, s_min, e_min, n_range):
            dd = d.m5_ny[j].date()
            if dd != cur_date:
                cur_date = dd
                entered = False
            if entered:
                continue
            if not (np.isfinite(a6j) and np.isfinite(a96j) and a6j >= 1.2 * a96j):
                continue
            if cj > rng_hi + 0.1 * a0:
                side, stop = +1, rng_lo - 0.1 * a0
                entry_ts = d.m5_utc[j] + 300
                m1i = _find_m1_index(d.m1_utc, entry_ts)
                if m1i >= len(d.m1):
                    continue
                entry_px = d.m1.open.to_numpy(float)[m1i]
                if entry_px - stop <= 0:
                    continue
                max_hold = (close_min - mins[j]) + extra_hold_min
                ex_i, ex_px, reason = simulate_trade_trail(
                    d, side, m1i, entry_px, stop, max(30, max_hold),
                    trail_atr, a0, breakeven_at_r=be_at_r)
                r = (ex_px - entry_px) / (entry_px - stop)
                trades.append(Trade(d.sym, f"ORB_TREND_{sess}", side, j, entry_ts,
                                    entry_px, stop, 0.0, int(d.m1_utc[ex_i]), ex_px,
                                    reason, r))
                entered = True
            elif cj < rng_lo - 0.1 * a0:
                side, stop = -1, rng_hi + 0.1 * a0
                entry_ts = d.m5_utc[j] + 300
                m1i = _find_m1_index(d.m1_utc, entry_ts)
                if m1i >= len(d.m1):
                    continue
                entry_px = d.m1.open.to_numpy(float)[m1i]
                if stop - entry_px <= 0:
                    continue
                max_hold = (close_min - mins[j]) + extra_hold_min
                ex_i, ex_px, reason = simulate_trade_trail(
                    d, side, m1i, entry_px, stop, max(30, max_hold),
                    trail_atr, a0, breakeven_at_r=be_at_r)
                r = (entry_px - ex_px) / (stop - entry_px)
                trades.append(Trade(d.sym, f"ORB_TREND_{sess}", side, j, entry_ts,
                                    entry_px, stop, 0.0, int(d.m1_utc[ex_i]), ex_px,
                                    reason, r))
                entered = True
    return trades


def family_orb_fade(d, symbols_ok=("EURUSD", "GBPUSD", "USDJPY"), n_range=6,
                    max_hold_min=240) -> list[Trade]:
    """FX opening-range breakout failure fade: a breakout that closes back
    inside the range is faded toward the opposite boundary."""
    if d.sym not in symbols_ok:
        return []
    a = atr(d.m5, 14)
    h = d.m5.high.to_numpy(float)
    l = d.m5.low.to_numpy(float)
    c = d.m5.close.to_numpy(float)
    mins = d.m5_ny.hour * 60 + d.m5_ny.minute
    trades: list[Trade] = []
    sessions = {"LONDON": (180, 540), "NY": (570, 960)}
    for sess, (s_min, e_min) in sessions.items():
        entered = False
        cur_date = None
        for j, rng_hi, rng_lo, a0, a6j, a96j, cj in _orb_setup(d, s_min, e_min, n_range):
            dd = d.m5_ny[j].date()
            if dd != cur_date:
                cur_date = dd
                entered = False
            if entered or not np.isfinite(a[j]):
                continue
            a0 = a[j]
            if h[j] > rng_hi + 0.1 * a0 and cj < rng_hi and cj > rng_lo:
                side = -1
                stop = h[j] + 0.25 * a0
                tp = rng_lo
            elif l[j] < rng_lo - 0.1 * a0 and cj > rng_lo and cj < rng_hi:
                side = +1
                stop = l[j] - 0.25 * a0
                tp = rng_hi
            else:
                continue
            entry_ts = d.m5_utc[j] + 300
            m1i = _find_m1_index(d.m1_utc, entry_ts)
            if m1i >= len(d.m1):
                continue
            entry_px = d.m1.open.to_numpy(float)[m1i]
            risk = abs(entry_px - stop)
            if risk <= 0 or abs(tp - entry_px) < 0.2 * risk:
                continue
            ex_i, ex_px, reason = simulate_trade(
                d, side, m1i, entry_px, stop, tp, max_hold_min, breakeven_at_r=None)
            r = (ex_px - entry_px) / (entry_px - stop) if side > 0 else (entry_px - ex_px) / (stop - entry_px)
            trades.append(Trade(d.sym, f"ORB_FADE_{sess}", side, j, entry_ts,
                                entry_px, stop, tp, int(d.m1_utc[ex_i]), ex_px,
                                reason, r))
            entered = True
    return trades


MECHANISMS_V2 = {
    "ORB_TREND": family_orb_trend,
    "ORB_FADE": family_orb_fade,
}

# ----------------------------------------------------------------------------
# Experiment #8 (pre-registered 2026-12-03): wide-stop index drift harvest
#   Entry : index opening-range breakout (same signal as ORB_TREND)
#   Stop  : fixed 2.5 / 3.0 / 4.0 x ATR14(at range end) -- wide structural
#   Exit  : session close / fixed 6h / 4 ATR wide trail (no tight target)
#   Full 3x3 surface is reported; 3.0 ATR + session close is the a-priori
#   primary variant used for the portfolio combination test.
# ----------------------------------------------------------------------------

def family_index_drift(d, symbols_ok=("NASUSD", "U30USD"), stop_atr=3.0,
                       exit_rule="SESSION", trail_atr=4.0,
                       hold_min=360) -> list[Trade]:
    if d.sym not in symbols_ok:
        return []
    trades: list[Trade] = []
    sessions = {"LONDON": (180, 540, 540), "NY": (570, 960, 960)}
    mins = d.m5_ny.hour * 60 + d.m5_ny.minute
    m1_open = d.m1.open.to_numpy(float)
    for sess, (s_min, e_min, close_min) in sessions.items():
        entered = False
        cur_date = None
        for j, rng_hi, rng_lo, a0, a6j, a96j, cj in _orb_setup(d, s_min, e_min):
            dd = d.m5_ny[j].date()
            if dd != cur_date:
                cur_date = dd
                entered = False
            if entered:
                continue
            if not (np.isfinite(a6j) and np.isfinite(a96j) and a6j >= 1.2 * a96j):
                continue
            if cj > rng_hi + 0.1 * a0:
                side = +1
            elif cj < rng_lo - 0.1 * a0:
                side = -1
            else:
                continue
            entry_ts = d.m5_utc[j] + 300
            m1i = _find_m1_index(d.m1_utc, entry_ts)
            if m1i >= len(d.m1):
                continue
            entry_px = m1_open[m1i]
            risk = stop_atr * a0
            stop_px = entry_px - side * risk
            remain = close_min - (mins[j] + 5)
            if exit_rule == "SESSION":
                max_hold = max(30, remain)
                trail = None
            elif exit_rule == "HOLD6H":
                max_hold = hold_min
                trail = None
            elif exit_rule == "TRAIL4":
                max_hold = max(30, min(hold_min, remain + 120))
                trail = trail_atr
            else:
                raise ValueError(exit_rule)
            ex_i, ex_px, reason = simulate_trade_trail(
                d, side, m1i, entry_px, stop_px, max_hold, trail, a0,
                breakeven_at_r=None)
            r = side * (ex_px - entry_px) / risk
            trades.append(Trade(d.sym, f"DRIFT_{sess}_{exit_rule}_{stop_atr}", side,
                                j, entry_ts, entry_px, stop_px, 0.0,
                                int(d.m1_utc[ex_i]), ex_px, reason, r))
            entered = True
    return trades
