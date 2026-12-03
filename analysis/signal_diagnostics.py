"""Signal diagnostics (IS only): raw directional informativeness.

For each mechanism's signal events, measure:
  - signed forward return over 1..24 M5 bars, normalised by ATR14 at entry
  - MFE / MAE in R where R = 1 ATR (the stop the families use)
These numbers decide whether an exit structure can ever extract edge.
No holdout data is loaded.
"""
from __future__ import annotations

import numpy as np
import pandas as pd

import edge_research as er

HORIZONS = (1, 2, 3, 6, 12, 24)


def orb_events(d):
    a = er.atr(d.m5, 14)
    a6 = er.atr(d.m5, 6)
    a96 = er.atr(d.m5, 96)
    o = d.m5.open.to_numpy(float)
    h = d.m5.high.to_numpy(float)
    l = d.m5.low.to_numpy(float)
    c = d.m5.close.to_numpy(float)
    ny = d.m5_ny
    mins = ny.hour * 60 + ny.minute
    dates = np.asarray(ny.date)
    events = []
    for sess, (s_hm, e_hm) in {"LONDON": (180, 540), "NY": (570, 960)}.items():
        n_range = 6
        n = len(c)
        i = 1
        while i < n - n_range - 2:
            if not (s_hm <= mins[i] < e_hm) or (i > 0 and s_hm <= mins[i - 1] < e_hm):
                i += 1
                continue
            if i + n_range >= n:
                break
            rng_hi = h[i:i + n_range].max()
            rng_lo = l[i:i + n_range].min()
            width = rng_hi - rng_lo
            a0 = a[i + n_range]
            if not np.isfinite(a0) or a0 <= 0 or width < 0.5 * a0 or width > 2.0 * a0:
                i += 1
                continue
            dd = dates[i]
            j = i + n_range
            while j < n and dates[j] == dd and s_hm <= mins[j] < e_hm:
                if np.isfinite(a6[j]) and np.isfinite(a96[j]) and a6[j] >= 1.2 * a96[j]:
                    if c[j] > rng_hi + 0.1 * a0:
                        events.append((j, +1, a0))
                        break
                    if c[j] < rng_lo - 0.1 * a0:
                        events.append((j, -1, a0))
                        break
                j += 1
            i = max(i + 1, j)
    return events


def sweep_events(d):
    a = er.atr(d.m5, 14)
    h = d.m5.high.to_numpy(float)
    l = d.m5.low.to_numpy(float)
    c = d.m5.close.to_numpy(float)
    ny = d.m5_ny
    mins = ny.hour * 60 + ny.minute
    dates = np.asarray(ny.date)
    uniq = np.unique(dates)
    day_high = np.array([float(h[dates == dd].max()) for dd in uniq])
    day_low = np.array([float(l[dates == dd].min()) for dd in uniq])
    prior_hi = np.full(len(c), np.nan)
    prior_lo = np.full(len(c), np.nan)
    for k in range(1, len(uniq)):
        m = dates == uniq[k]
        prior_hi[m] = day_high[k - 1]
        prior_lo[m] = day_low[k - 1]
    asia = (mins >= 1200) | (mins < 120)
    events = []
    cd = -1
    for i in range(96, len(c) - 1):
        if i < cd or not asia[i] or not np.isfinite(a[i]) or not np.isfinite(prior_hi[i]):
            continue
        if h[i] > prior_hi[i] + 0.1 * a[i] and c[i] < prior_hi[i]:
            events.append((i, -1, a[i]))
            cd = i + 6
        elif l[i] < prior_lo[i] - 0.1 * a[i] and c[i] > prior_lo[i]:
            events.append((i, +1, a[i]))
            cd = i + 6
    return events


def pullback_events(d):
    close = d.m5.close.to_numpy(float)
    a = er.atr(d.m5, 14)
    e20 = er.ema(close, 20)
    e50 = er.ema(close, 50)
    e200 = er.ema(close, 200)
    events = []
    cd = -1
    for i in range(202, len(close) - 1):
        if i < cd:
            continue
        up = e50[i] > e200[i] and close[i] > e200[i]
        dn = e50[i] < e200[i] and close[i] < e200[i]
        if up and close[i - 2] < e20[i - 2] and close[i - 1] < e20[i - 1] and close[i] > e20[i]:
            events.append((i, +1, a[i]))
            cd = i + 6
        elif dn and close[i - 2] > e20[i - 2] and close[i - 1] > e20[i - 1] and close[i] < e20[i]:
            events.append((i, -1, a[i]))
            cd = i + 6
    return events


FAMILIES = {"ORB": orb_events, "SWEEP": sweep_events, "PULLBACK": pullback_events}


def main():
    syms = list(er.LIVE_SPREAD_POINTS)
    rows = []
    per_family = {}
    for sym in syms:
        d = er.load_symbol(sym)
        c = d.m5.close.to_numpy(float)
        h = d.m5.high.to_numpy(float)
        l = d.m5.low.to_numpy(float)
        for name, fn in FAMILIES.items():
            ev = fn(d)
            for horizon in HORIZONS:
                fr = []
                mfe = []
                mae = []
                for i, side, atr0 in ev:
                    j = i + horizon
                    if j >= len(c) or not np.isfinite(atr0) or atr0 <= 0:
                        continue
                    fr.append(side * (c[j] - c[i]) / atr0)
                    win_h = h[i + 1:j + 1]
                    win_l = l[i + 1:j + 1]
                    if side > 0:
                        mfe.append((win_h.max() - c[i]) / atr0)
                        mae.append((c[i] - win_l.min()) / atr0)
                    else:
                        mfe.append((c[i] - win_l.min()) / atr0)
                        mae.append((win_h.max() - c[i]) / atr0)
                fr = np.array(fr)
                if len(fr) < 30:
                    continue
                rows.append({
                    "symbol": sym, "family": name, "horizon": horizon,
                    "n": len(fr),
                    "mean_fr_atr": float(fr.mean()),
                    "t_stat": float(fr.mean() / (fr.std(ddof=1) / np.sqrt(len(fr)))),
                    "hit_rate": float((fr > 0).mean()),
                    "mfe_r_med": float(np.median(mfe)),
                    "mae_r_med": float(np.median(mae)),
                    "mfe1r_rate": float(np.mean(np.array(mfe) >= 1.0)),
                })
            print(sym, name, "events", len(ev))
        df = pd.DataFrame(rows)
        print(df.to_string(index=False))
        df.to_csv("analysis/signal_diagnostics_is.csv", index=False)


if __name__ == "__main__":
    main()
