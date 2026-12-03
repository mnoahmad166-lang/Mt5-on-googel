# RULE_MAPPING.md — Hola Prime $2K MT5 replay

Each rule is labeled:
- **(A)** Python strategy behavior to reproduce (`orb_xjn.py` / `broker_search.py` / `goat5k_xjn_broker.py` / `portfolio_logic_only/...`)
- **(B)** Hola Prime `$2K` challenge behavior from `MT5_Hola_Prime_Backtest_Mission.md`
- **(C)** Intentional real-tick feed/execution difference (MT5 vs Python M5)
- **(D)** Previously unspecified / newly defined in this port

## Challenge state machine
| Rule | Label | Source / note |
|---|---|---|
| Initial balance $2,000 per virtual window | (B) | Mission |
| Phase 1 target $2,160 (8%), Phase 2 target $2,100 (5%) after reset to $2,000 | (B) | Mission |
| Static equity floor $1,800 at all times (incl. floating) | (B) | Mission |
| Daily loss floor 5% below previous daily closing balance, reset 17:00 NY, equity incl. floating | (B) | Mission |
| Minimum 3 distinct active trade days per phase | (B) | Mission |
| 30 calendar days without a newly opened trade => inactivity breach | (B) | Mission |
| Unlimited challenge time; window end => NOT_PASSED_BY_WINDOW | (B) | Mission |
| No 2% idea-risk cap (funded-stage restriction not applied) | (B) | Mission |

## Daily guard
| Rule | Label | Source / note |
|---|---|---|
| **Python-Parity Mode (`InpGuardMode=0`)**: threshold = `0.96 * broker_day_start_balance`; check portfolio equity against `threshold + 5.0` (LOCK_BUFFER) **before** booking same-timestamp exits (matches `G.replay`); on trigger close all open legs at current mark prices, realise the buffered loss at account level, block new entries until next 17:00 NY reset. | (A)+(D) | Python `G.replay` lock behaviour; buffer value 5.0 newly pinned in this port |
| **Daily profit lock** is an **input** (`InpDailyProfitLockUSD`), default **0 = OFF**. The frozen $20 value remains reachable for rule validation (`DAILY_PROFIT_LOCK` define) and is what `HolaPrime2K_UnitHarness.mq5` scenario S3 asserts. Feasibility-frontier evidence: the lock at $45 cut the modelled pass rate 79.3% -> 71.1%, at $25 to 20.1%, because capping a winning day removes the right tail the target needs. | (B)+(D) | Frontier run 2026-12-03 |
| **Hola-Overlay Mode (`InpGuardMode=1`)**: fixed `$5` (Profile B) / `$6` (Profiles A,C) daily loss guard from day-start balance, evaluated **after** stops/targets on the same tick (stops/targets first when both reachable). | (B) | Mission profile specs |
| Separate official 5% daily breach floor and $1,800 static floor always active in both modes | (B) | Mission |
| Tick event ordering auditable case (stop + guard reachable same tick) | (D) | Newly documented here |

## Aggregate open-risk cap (0.75%)
| Rule | Label | Source / note |
|---|---|---|
| Disabled (`0.0`) in Python-Parity Mode | (A) | Python `daily_cap=0` |
| Enabled (`0.75%` of current phase balance) in Hola-Overlay Mode | (B) | Mission |
| Remaining risk recomputed from each open position's current stop and actual remaining volume (after partials and stop moves) | (A)+(D) | Port fidelity fix |
| One rejection record per signal (no retry of a rejected breakout every tick); log signal ID, reason, planned risk, open risk, cap | (A)+(D) | Port fidelity fix |

## ORB execution
| Rule | Label | Source / note |
|---|---|---|
| Reset ORB long-used, short-used, filled-trade count per symbol at every 17:00 NY rollover | (A) | `gen_daily_orb()` daily reset |
| ORB and X-J-N in independent position slots (both can be open same symbol/direction) | (A) | Python allows simultaneous legs |
| ORB range = first 24 completed M5 bars, UTC half-open `[00:00,02:00)`; require all 24; exclude 02:00 bar | (A) | `orb_slots.py` ORB_CFG |
| Entries eligible only after 02:00 UTC range completion and before 16:30 NY cutoff | (A) | Mission |
| Max 3 filled trades per instrument/day; max 1 trigger per direction per day (count only successful fills) | (A) | Mission |
| Stop = 100% of ORB range; single target at 2R, no partial | (A) | Mission |
| Real-tick trigger/fill/exit ordering (intentional execution difference vs M5 OHLC) while preserving range, direction limits, cutoff, EOD flatten | (C) | MT5 every-tick model |

## X-J-N execution
| Rule | Label | Source / note |
|---|---|---|
| Prior broker day (17:00–16:59:59 NY) high/low from completed bars, no look-ahead | (A) | `gen_donch_trend` |
| Breakout entry long on break of prior high, short on break of prior low; gap fills at market | (A) | Mission |
| At most one filled entry per direction per instrument per broker day; one trade total per instrument/day (winning config) | (A) | Mission |
| Stop distance = 15% of prior broker-day range | (A) | Mission |
| Two-part runner: 50% at +1R, remainder stop moved to `entry + side * be_buf * initial_stop_distance` with `be_buf=1.0` (=> +1R, NOT breakeven), remainder at +3R | (A) | `broker_search.py` `gen_trade`; be_buf formula pinned here |
| No higher-timeframe trend filter; entries 00:00 UTC → 16:30 NY cutoff | (A) | Mission |
| EOD flatten of both X-J-N and ORB legs at last available completed bar before 17:00 NY reset (matches `B.gen_trade` EOD exits) | (A) | Mission |

## Risk / sizing
| Rule | Label | Source / note |
|---|---|---|
| Base risk A 0.50% / B 0.50% / C 0.625% of $2,000; dynamic tiers (A,B) vs fixed (C) | (A)+(B) | Mission profile specs |
| Dynamic tier multiplier schedule (<1880 .25, <1940 .5, <2000 .75, <2040 1.0, <2100 1.25, >=2100 1.5) | (A) | Mission |
| Taper 0.75x at 75% progress (A) / 0.50x at 50% (B,C) | (B) | Mission |
| ORB scale 0.25x (B) / 0.50x (C) on risk and P&L | (B) | Mission |
| Per-symbol loss-streak skip 2 (A) / 3 (B,C), reset after non-loss | (A) | Mission |
| Lots floored to broker step; intended vs realised risk logged; rejected/zero-size logged | (A)+(C) | MT5 contract/tick values |
| 70% used-margin ceiling and 100% margin-level stopout as replay safeguards | (B) | Mission (labeled safeguards) |

## Feed / execution differences (intentional)
| Rule | Label | Source / note |
|---|---|---|
| Real-tick (model 4) history; MT5 spread/commission/swap vs Python TradeLocker spread + $3/lot/side | (C) | environment.json |
| Leverage 1:100 tester vs Python 50:1 FX / 10:1 metals+indices | (C) | environment.json |
| Multi-symbol sampled on XAUUSD tick events (USDJPY/NASUSD sampled each event) | (C) | Known approximation #2 |
| No swap charged on intraday (positions intraday only) | (C) | Known approximation |
| Commission 0 in MT5 (Python charged $3/lot/side) | (C) | environment.json |

## Previously unspecified (D)
| Rule | Label | Source / note |
|---|---|---|
| Guard buffer value for parity mode (5.0 LOCK_BUFFER) and trigger level `0.96*start+5` | (D) | Pinned in this port |
| Pro-rata allocation of buffered guard loss across open legs in trade_ledger.csv | (D) | Pinned: close at current mark prices so ledger sums to account result |
| EOD flatten timing (last available tick before 17:00 NY rollover) | (D) | Pinned: flatten on rollover using last previous-day prices |
| Validation gate range 2025.03.03–2025.04.15, first 5 real-tick windows | (D) | This mission phase |