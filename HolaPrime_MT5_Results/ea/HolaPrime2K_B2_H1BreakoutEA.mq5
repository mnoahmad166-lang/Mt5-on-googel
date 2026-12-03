//+------------------------------------------------------------------+
//| HolaPrime2K_B2_H1BreakoutEA.mq5                                   |
//| Frozen port of pre-registered variant B2 (analysis/htf_research.py)|
//|                                                                  |
//| B2 rules (verbatim, do not tune):                                 |
//|  * H1 bars, epoch-anchored UTC hours                             |
//|  * compression: ATR(20) percentile rank over the trailing 100 H1  |
//|    bars (min 40) <= 20th percentile on the signal bar and on the  |
//|    bar before it                                                 |
//|  * 20-bar Donchian channel of the previous completed bars        |
//|  * signal close outside the channel with body >= 0.6 * range      |
//|  * entry at the first price at/after the H1 close (next M1 open)  |
//|  * stop = 1.5 * ATR(14) at the signal bar, target = 3.0 R         |
//|  * raw-signal cooldown 4 H1 bars, one position per symbol         |
//|    (sequential, as audited: no entry while a trade is open)       |
//|  * time stop after 2880 minutes                                  |
//|                                                                  |
//| Embedded Hola Prime $2K challenge state machine (immutable):      |
//|  * $2,000 start, Phase 1 target $2,160 (+8%)                      |
//|  * on Phase 1 pass: close flat, wait for 17:00 NY, reset $2,000,   |
//|    Phase 2 target $2,100 (+5%)                                    |
//|  * $1,800 static equity floor (-10%, includes floating equity)    |
//|  * 5% daily equity floor measured from 17:00 NY                   |
//|  * 3 active days per phase, 30-day inactivity breach              |
//|                                                                  |
//| Server clock: UTC+3 fixed (measured from the audited M1 bars).     |
//+------------------------------------------------------------------+
#property strict
#property version   "1.00"
#property description "Frozen B2 port: H1 ATR-compression channel breakout + Hola Prime $2K state machine"
#property link        ""

#include <Trade/Trade.mqh>

//--- B2 frozen constants -------------------------------------------
#define MAX_SYMS          6
#define H1_WARM_BARS      500
#define ATR_RANK_WIN      100
#define ATR_RANK_MIN       40
#define B2_LOOKBACK        20
#define B2_BODY            0.60
#define B2_STOP_ATR        1.50
#define B2_TP_R            3.00
#define B2_ATR_PCT_MAX      0.20
#define B2_COOLDOWN_H1       4
#define B2_MAX_HOLD_MIN   2880
#define B2_ATR14            14
#define B2_ATR20            20

//--- Hola Prime $2K challenge constants (immutable) -----------------
#define HP_START_BALANCE   2000.0
#define HP_PHASE1_TARGET   2160.0
#define HP_PHASE2_TARGET   2100.0
#define HP_STATIC_FLOOR    1800.0
#define HP_DAILY_FLOOR_PCT 0.05
#define HP_MIN_ACTIVE_DAYS  3
#define HP_INACTIVITY_DAYS  30
#define SERVER_UTC_OFFSET_H 3
#define SECONDS_PER_DAY     86400

//--- inputs ---------------------------------------------------------
input string InpSymbols            = "XAUUSD,EURUSD,GBPUSD,USDJPY,NASUSD,U30USD"; // B2 basket
input double InpRiskPct            = 0.75;      // Risk per trade, % of InpRiskBaseUSD
input double InpRiskBaseUSD        = 2000.0;    // Challenge notional for risk sizing
input double InpFixedLots          = 0.0;       // >0 overrides risk sizing (parity runs)
input bool   InpStateMachine       = true;      // Embed the Hola Prime $2K state machine
input double InpDailyProfitLockUSD = 0.0;      // 0 = profit lock OFF
input bool   InpExport             = true;      // Write the trade ledger
input string InpRunTag             = "b2_parity"; // Tag in exported file names
input long   InpMagicBase          = 7620201;   // First magic; symbol index is added
input bool   InpVerbose            = true;      // Verbose lifecycle logging

//--- per-symbol trading metadata ------------------------------------
struct SymMeta
  {
   bool     active;      // our position is open and not yet logged
   ulong    posId;       // position identifier
   datetime sigBar;      // H1 signal bar time
   datetime entryTime;   // position open time (server)
   int      side;
   double   entry;
   double   stop;
   double   target;
   double   riskDist;
   double   atr;
   double   lots;
  };

//--- challenge state machine ----------------------------------------
struct ChallengeState
  {
   bool     enabled;
   double   balance;      // virtual realized balance (starts 2,000)
   int      phase;        // 1 or 2
   int      pending;      // 0 none, 1 -> phase 2, 2 -> new phase 1 attempt
   double   dayStartEq;
   int      dayLabel;
   bool     blocked;
   datetime unblockAt;
   int      activeDays;
   int      lastTradeDay;
   int      attempts;
   long     started;
   long     passed;
   long     failedDaily;
   long     failedStatic;
   long     failedInactive;
   datetime lastTradeTime;
   double   peak;
  };

//--- globals ---------------------------------------------------------
CTrade         trade;
int            g_nSyms = 0;
string         g_name[MAX_SYMS];
bool           g_ok[MAX_SYMS];
int            g_digits[MAX_SYMS];
double         g_point[MAX_SYMS];
double         g_tickSize[MAX_SYMS];
double         g_tickValue[MAX_SYMS];
double         g_volMin[MAX_SYMS];
double         g_volMax[MAX_SYMS];
double         g_volStep[MAX_SYMS];
double         g_moneyPerPrice[MAX_SYMS];
datetime       g_lastH1[MAX_SYMS];
datetime       g_lastSignalBar[MAX_SYMS];
SymMeta        g_meta[MAX_SYMS];
ChallengeState g_ch;
int            g_ledger = INVALID_HANDLE;
int            g_signalsFile = INVALID_HANDLE;
int            g_attemptsFile = INVALID_HANDLE;
long           g_signals = 0;
long           g_entries = 0;
long           g_skippedOpen = 0;
long           g_skippedMachine = 0;
long           g_closedTrades = 0;
long           g_timeExits = 0;

//+------------------------------------------------------------------+
//| clock helpers (server = UTC+3 fixed; NY = UTC-5/-4 by US DST)      |
//+------------------------------------------------------------------+
datetime GmtNow()
  {
   return (TimeCurrent() - (datetime)(SERVER_UTC_OFFSET_H * 3600));
  }

datetime MakeUtc(const int year, const int mon, const int day,
                 const int hour, const int minute, const int second)
  {
   MqlDateTime t;
   ZeroMemory(t);
   t.year = year;
   t.mon  = mon;
   t.day  = day;
   t.hour = hour;
   t.min  = minute;
   t.sec  = second;
   return StructToTime(t);
  }

bool UsDst(const datetime utcWall)
  {
   MqlDateTime d;
   TimeToStruct(utcWall, d);
   // DST starts 2nd Sunday in March at 07:00 UTC
   datetime mar1 = MakeUtc(d.year, 3, 1, 0, 0, 0);
   MqlDateTime m;
   TimeToStruct(mar1, m);
   int firstSun = (7 - (int)m.day_of_week) % 7;
   datetime dstStart = mar1 + (datetime)((firstSun + 7) * SECONDS_PER_DAY + 7 * 3600);
   // DST ends 1st Sunday in November at 06:00 UTC
   datetime nov1 = MakeUtc(d.year, 11, 1, 0, 0, 0);
   TimeToStruct(nov1, m);
   firstSun = (7 - (int)m.day_of_week) % 7;
   datetime dstEnd = nov1 + (datetime)(firstSun * SECONDS_PER_DAY + 6 * 3600);
   return (utcWall >= dstStart && utcWall < dstEnd);
  }

datetime NyWall(const datetime utcWall)
  {
   return (utcWall - (datetime)((UsDst(utcWall) ? 4 : 5) * 3600));
  }

// NY broker day rolls at 17:00 NY, so shift the NY wall clock by -17h first.
int NyDayLabel(const datetime utcWall)
  {
   const long ny = (long)NyWall(utcWall) - 17L * 3600L;
   return (int)(ny / SECONDS_PER_DAY);
  }

datetime NextNyRollUtc(const datetime utcWall)
  {
   const long ny = (long)NyWall(utcWall) - 17L * 3600L;
   const long nextNy = (ny / SECONDS_PER_DAY + 1) * SECONDS_PER_DAY + 17L * 3600L;
   return (datetime)(nextNy + (long)((UsDst(utcWall) ? 4 : 5) * 3600));
  }

//+------------------------------------------------------------------+
//| symbol helpers                                                    |
//+------------------------------------------------------------------+
// Account-currency P/L of a 1.0 price move on one lot.  Some CFDs report a
// tick value that is unusable for sizing, so prefer OrderCalcProfit and only
// fall back to tick value / contract size.
double MoneyPerPrice(const int s)
  {
   if(g_moneyPerPrice[s] > 0.0)
      return g_moneyPerPrice[s];

   const string sym = g_name[s];
   MqlTick tick;
   double px = 0.0;
   if(SymbolInfoTick(sym, tick))
      px = (tick.bid + tick.ask) * 0.5;
   if(!(px > 0.0))
      px = SymbolInfoDouble(sym, SYMBOL_BID);

   double profit = 0.0;
   if(px > 0.0 && OrderCalcProfit(ORDER_TYPE_BUY, sym, 1.0, px, px + 1.0, profit)
      && profit > 0.0)
      g_moneyPerPrice[s] = profit;
   else if(g_tickSize[s] > 0.0 && g_tickValue[s] > 0.0)
      g_moneyPerPrice[s] = g_tickValue[s] / g_tickSize[s];
   else
      g_moneyPerPrice[s] = SymbolInfoDouble(sym, SYMBOL_TRADE_CONTRACT_SIZE);

   if(InpVerbose)
      PrintFormat("B2 %s money/price=%.8f (tick=%.8f value=%.8f contract=%.2f)",
                  sym, g_moneyPerPrice[s], g_tickSize[s], g_tickValue[s],
                  SymbolInfoDouble(sym, SYMBOL_TRADE_CONTRACT_SIZE));
   return g_moneyPerPrice[s];
  }

double NormalizePrice(const int s, const double price)
  {
   return NormalizeDouble(price, g_digits[s]);
  }

bool HasOurPosition(const int s)
  {
   if(!PositionSelect(g_name[s]))
      return false;
   return ((long)PositionGetInteger(POSITION_MAGIC) == InpMagicBase + s);
  }

double FloatingPnL()
  {
   double sum = 0.0;
   const int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(!PositionSelectByTicket(ticket))
         continue;
      const long magic = (long)PositionGetInteger(POSITION_MAGIC);
      if(magic < InpMagicBase || magic >= InpMagicBase + MAX_SYMS)
         continue;
      sum += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }
   return sum;
  }

double VirtualEquity()
  {
   return g_ch.balance + FloatingPnL();
  }

//+------------------------------------------------------------------+
//| frozen B2 signal engine                                           |
//+------------------------------------------------------------------+
void WilderSeries(const MqlRates &r[], const int n, const int period, double &out[])
  {
   ArrayResize(out, n);
   double tr[];
   ArrayResize(tr, n);
   for(int i = 0; i < n; i++)
     {
      const double hl = r[i].high - r[i].low;
      if(i == 0)
        {
         tr[i] = hl;
         continue;
        }
      const double prev = r[i - 1].close;
      const double hc = MathAbs(r[i].high - prev);
      const double lc = MathAbs(r[i].low - prev);
      tr[i] = MathMax(hl, MathMax(hc, lc));
     }
   for(int i = 0; i < n; i++)
      out[i] = 0.0;
   if(n < period)
      return;
   double sum = 0.0;
   for(int i = 0; i < period; i++)
      sum += tr[i];
   out[period - 1] = sum / (double)period;
   for(int i = period; i < n; i++)
      out[i] = out[i - 1] + (tr[i] - out[i - 1]) / (double)period;
  }

// pandas rolling(win, min_periods=minPeriods).rank(pct=True), average ties.
bool PctRank(const double &a[], const int endIdx, const int win,
             const int minPeriods, double &pct)
  {
   const int cnt = MathMin(win, endIdx + 1);
   if(cnt < minPeriods || endIdx < 0)
      return false;
   const double v = a[endIdx];
   if(!(v > 0.0))
      return false;
   int less = 0;
   int eq = 0;
   for(int i = endIdx - cnt + 1; i <= endIdx; i++)
     {
      if(a[i] < v)
         less++;
      else if(a[i] == v)
         eq++;
     }
   pct = ((double)less + ((double)eq + 1.0) * 0.5) / (double)cnt;
   return true;
  }

// Returns 1 when the just-closed H1 bar emits a B2 signal, 0 otherwise.
int BuildSignal(const int s, const datetime closedBar, double &sideOut, double &atrOut)
  {
   sideOut = 0.0;
   atrOut = 0.0;
   MqlRates r[];
   const int copied = CopyRates(g_name[s], PERIOD_H1, 1, H1_WARM_BARS, r);
   if(copied < ATR_RANK_MIN + 2)
      return 0;
   const int n = copied;
   if((datetime)r[n - 1].time != closedBar)
      return 0;

   double a14[];
   double a20[];
   WilderSeries(r, n, B2_ATR14, a14);
   WilderSeries(r, n, B2_ATR20, a20);

   double pctNow = 1.0;
   double pctPrev = 1.0;
   if(!PctRank(a20, n - 1, ATR_RANK_WIN, ATR_RANK_MIN, pctNow))
      return 0;
   if(!PctRank(a20, n - 2, ATR_RANK_WIN, ATR_RANK_MIN, pctPrev))
      return 0;
   if(pctNow > B2_ATR_PCT_MAX || pctPrev > B2_ATR_PCT_MAX)
      return 0;

   const int i = n - 1;
   if(i < B2_LOOKBACK + 5)
      return 0;

   double hi = -DBL_MAX;
   double lo = DBL_MAX;
   for(int k = i - B2_LOOKBACK; k < i; k++)
     {
      if((double)r[k].high > hi)
         hi = (double)r[k].high;
      if((double)r[k].low < lo)
         lo = (double)r[k].low;
     }

   const double o = (double)r[i].open;
   const double h = (double)r[i].high;
   const double l = (double)r[i].low;
   const double c = (double)r[i].close;
   const double rng = h - l;
   if(!(rng > 0.0))
      return 0;

   int side = 0;
   if(c > hi && (c - o) >= B2_BODY * rng)
      side = 1;
   else if(c < lo && (o - c) >= B2_BODY * rng)
      side = -1;
   if(side == 0)
      return 0;
   if(!(a14[i] > 0.0))
      return 0;

   sideOut = (double)side;
   atrOut = a14[i];
   return 1;
  }

//+------------------------------------------------------------------+
//| challenge state machine (immutable Hola Prime $2K rules)           |
//+------------------------------------------------------------------+
void AttemptLog(const string what, const double equity)
  {
   if(g_attemptsFile == INVALID_HANDLE)
      return;
   FileWrite(g_attemptsFile, StringFormat("%s,%s,%.2f,%d,%d,%d",
             TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), what, equity,
             g_ch.phase, g_ch.attempts, g_ch.activeDays));
   FileFlush(g_attemptsFile);
  }

void CloseAllPositions()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(!PositionSelectByTicket(ticket))
         continue;
      const long magic = (long)PositionGetInteger(POSITION_MAGIC);
      if(magic < InpMagicBase || magic >= InpMagicBase + MAX_SYMS)
         continue;
      if(!trade.PositionClose(ticket))
         PrintFormat("CloseAll: ticket=%I64u retcode=%u %s", ticket,
                     trade.ResultRetcode(), trade.ResultRetcodeDescription());
     }
  }

void StartAttempt(const string why)
  {
   g_ch.balance = HP_START_BALANCE;
   g_ch.phase = 1;
   g_ch.pending = 0;
   g_ch.blocked = false;
   g_ch.activeDays = 0;
   g_ch.lastTradeDay = -1;
   g_ch.peak = HP_START_BALANCE;
   g_ch.started++;
   g_ch.attempts++;
   g_ch.dayStartEq = VirtualEquity();
   g_ch.dayLabel = NyDayLabel(GmtNow());
   AttemptLog("ATTEMPT_START_" + why, g_ch.dayStartEq);
   PrintFormat("HP2K attempt %d started (%s) at equity %.2f", g_ch.attempts, why, g_ch.dayStartEq);
  }

void ScheduleTransition(const int pending, const string why, const double equity)
  {
   g_ch.blocked = true;
   g_ch.pending = pending;
   g_ch.unblockAt = NextNyRollUtc(GmtNow());
   CloseAllPositions();
   AttemptLog(why, equity);
   PrintFormat("HP2K %s at %.2f; flat until next 17:00 NY (%s)", why, equity,
               TimeToString(g_ch.unblockAt, TIME_DATE | TIME_MINUTES));
  }

void MaintainChallenge()
  {
   if(!g_ch.enabled)
      return;

   const datetime utc = GmtNow();
   const int label = NyDayLabel(utc);
   if(label != g_ch.dayLabel)
     {
      g_ch.dayLabel = label;
      // 17:00 NY: roll the daily floor baseline and resolve pending transitions
      if(g_ch.blocked && g_ch.pending != 0 && TimeCurrent() >= g_ch.unblockAt)
        {
         const int pending = g_ch.pending;
         g_ch.balance = HP_START_BALANCE;
         g_ch.blocked = false;
         g_ch.pending = 0;
         g_ch.activeDays = 0;
         g_ch.lastTradeDay = -1;
         g_ch.peak = HP_START_BALANCE;
         if(pending == 1)
           {
            g_ch.phase = 2;
            AttemptLog("PHASE2_START", HP_START_BALANCE);
            PrintFormat("HP2K Phase 2 started at %.2f", HP_START_BALANCE);
           }
         else
           {
            g_ch.phase = 1;
            g_ch.started++;
            g_ch.attempts++;
            AttemptLog("ATTEMPT_START_AFTER_CLOSE", HP_START_BALANCE);
            PrintFormat("HP2K new attempt %d started at %.2f", g_ch.attempts, HP_START_BALANCE);
           }
        }
      g_ch.dayStartEq = VirtualEquity();
     }

   const double eq = VirtualEquity();
   if(eq > g_ch.peak)
      g_ch.peak = eq;

   if(g_ch.blocked)
      return;

   // 30-day inactivity breach
   if(g_ch.lastTradeTime > 0 &&
      (long)TimeCurrent() - (long)g_ch.lastTradeTime >= HP_INACTIVITY_DAYS * SECONDS_PER_DAY)
     {
      g_ch.failedInactive++;
      ScheduleTransition(2, "FAIL_INACTIVITY", eq);
      return;
     }

   if(eq <= HP_STATIC_FLOOR)
     {
      g_ch.failedStatic++;
      ScheduleTransition(2, "FAIL_STATIC_FLOOR", eq);
      return;
     }
   if(eq <= g_ch.dayStartEq * (1.0 - HP_DAILY_FLOOR_PCT))
     {
      g_ch.failedDaily++;
      ScheduleTransition(2, "FAIL_DAILY_FLOOR", eq);
      return;
     }

   const double target = (g_ch.phase == 1) ? HP_PHASE1_TARGET : HP_PHASE2_TARGET;
   if(eq >= target)
     {
      if(g_ch.activeDays < HP_MIN_ACTIVE_DAYS)
        {
         if(InpVerbose)
            PrintFormat("HP2K target %.2f reached but %d/3 active days", target, g_ch.activeDays);
         return;
        }
      if(g_ch.phase == 1)
        {
         g_ch.passed++;
         PrintFormat("HP2K Phase 1 passed at %.2f (%d active days)", eq, g_ch.activeDays);
         ScheduleTransition(1, "PASS_PHASE1", eq);
        }
      else
        {
         g_ch.passed++;
         PrintFormat("HP2K Phase 2 passed at %.2f -> challenge passed", eq);
         ScheduleTransition(2, "PASS_PHASE2", eq);
        }
     }
  }

void MarkActiveDay()
  {
   if(!g_ch.enabled)
      return;
   const int label = NyDayLabel(GmtNow());
   g_ch.lastTradeTime = TimeCurrent();
   if(g_ch.lastTradeDay != label)
     {
      g_ch.lastTradeDay = label;
      g_ch.activeDays++;
     }
  }

//+------------------------------------------------------------------+
//| order entry                                                       |
//+------------------------------------------------------------------+
double LotsForRisk(const int s, const double riskCash, const double stopDist)
  {
   if(InpFixedLots > 0.0)
      return NormalizeDouble(InpFixedLots, 2);
   const double mp = MoneyPerPrice(s);
   if(!(mp > 0.0) || !(stopDist > 0.0))
      return 0.0;
   double lots = riskCash / (stopDist * mp);
   const double step = (g_volStep[s] > 0.0 ? g_volStep[s] : 0.01);
   lots = MathFloor(lots / step) * step;
   if(lots < g_volMin[s])
      lots = g_volMin[s];
   if(lots > g_volMax[s])
      lots = g_volMax[s];
   return NormalizeDouble(lots, 2);
  }

bool OpenTrade(const int s, const int side, const double atrSignal,
               const datetime signalBar)
  {
   const string sym = g_name[s];
   MqlTick tick;
   if(!SymbolInfoTick(sym, tick))
      return false;
   const double entry = (side > 0 ? tick.ask : tick.bid);
   if(!(entry > 0.0))
      return false;

   double stopDist = B2_STOP_ATR * atrSignal;
   double minStop = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * g_point[s];
   if(minStop > 0.0 && stopDist < minStop)
      stopDist = minStop;
   if(!(stopDist > 0.0))
      return false;

   double sl = NormalizePrice(s, side > 0 ? entry - stopDist : entry + stopDist);
   double tp = NormalizePrice(s, side > 0 ? entry + B2_TP_R * stopDist
                                          : entry - B2_TP_R * stopDist);

   const double riskCash = InpRiskPct / 100.0 * InpRiskBaseUSD;
   double lots = LotsForRisk(s, riskCash, stopDist);
   if(!(lots > 0.0))
      return false;

   double free = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double margin = 0.0;
   if(!OrderCalcMargin(side > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lots, entry, margin))
      return false;
   if(margin > free * 0.60)
     {
      // keep the position financeable without changing the trade geometry
      const double step = (g_volStep[s] > 0.0 ? g_volStep[s] : 0.01);
      lots = MathFloor(lots * (free * 0.30) / margin / step) * step;
      if(lots < g_volMin[s])
        {
         if(InpVerbose)
            PrintFormat("B2 %s entry skipped: margin %.2f of free %.2f", sym, margin, free);
         return false;
        }
      if(!OrderCalcMargin(side > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lots, entry, margin)
         || margin > free * 0.60)
         return false;
     }

   trade.SetExpertMagicNumber(InpMagicBase + s);
   trade.SetDeviationInPoints(50);
   trade.SetTypeFillingBySymbol(sym);

   bool sent = false;
   if(side > 0)
      sent = trade.Buy(lots, sym, 0.0, sl, tp, "B2 long");
   else
      sent = trade.Sell(lots, sym, 0.0, sl, tp, "B2 short");
   if(!sent)
     {
      PrintFormat("B2 %s %s entry failed: %u %s", sym, (side > 0 ? "buy" : "sell"),
                  trade.ResultRetcode(), trade.ResultRetcodeDescription());
      return false;
     }

   if(!PositionSelect(sym))
      return false;

   g_meta[s].active = true;
   g_meta[s].posId = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
   g_meta[s].sigBar = signalBar;
   g_meta[s].entryTime = (datetime)PositionGetInteger(POSITION_TIME);
   g_meta[s].side = side;
   g_meta[s].entry = PositionGetDouble(POSITION_PRICE_OPEN);
   g_meta[s].stop = PositionGetDouble(POSITION_SL);
   g_meta[s].target = PositionGetDouble(POSITION_TP);
   g_meta[s].atr = atrSignal;
   g_meta[s].riskDist = MathAbs(g_meta[s].entry - g_meta[s].stop);
   g_meta[s].lots = lots;

   MarkActiveDay();
   if(InpVerbose)
      PrintFormat("B2 %s %s %.2f lots entry=%.5f sl=%.5f tp=%.5f atr=%.5f",
                  sym, (side > 0 ? "BUY" : "SELL"), lots, g_meta[s].entry,
                  g_meta[s].stop, g_meta[s].target, atrSignal);
   return true;
  }

void EvaluateSignal(const int s, const datetime closedBar)
  {
   double sideD = 0.0;
   double atr = 0.0;
   if(BuildSignal(s, closedBar, sideD, atr) <= 0)
      return;

   const int side = (int)sideD;
   if(g_lastSignalBar[s] != 0 &&
      (long)closedBar - (long)g_lastSignalBar[s] < (long)B2_COOLDOWN_H1 * 3600)
      return;

   g_lastSignalBar[s] = closedBar;
   g_signals++;
   if(g_signalsFile != INVALID_HANDLE)
     {
      FileWrite(g_signalsFile, StringFormat("%s,%I64d,%I64d,%d,%s,%d",
                g_name[s], (long)closedBar, (long)closedBar + 3600, side,
                DoubleToString(atr, 8), (HasOurPosition(s) ? 1 : 0)));
      FileFlush(g_signalsFile);
     }

   if(g_ch.enabled && g_ch.blocked)
     {
      g_skippedMachine++;
      return;
     }
   if(HasOurPosition(s))
     {
      g_skippedOpen++;
      return;
     }
   if(OpenTrade(s, side, atr, closedBar))
      g_entries++;
  }

void CheckTimeExits()
  {
   // B2 counts max-hold in M1 bars (Python: entry_m1_idx + 2880), so closed
   // weekends and holidays do not consume the 2880-bar budget.
   for(int s = 0; s < g_nSyms; s++)
     {
      if(!g_meta[s].active)
         continue;
      if(!HasOurPosition(s))
         continue;
      const int iNow = iBarShift(g_name[s], PERIOD_M1, TimeCurrent(), false);
      const int iOpen = iBarShift(g_name[s], PERIOD_M1, g_meta[s].entryTime, false);
      if(iNow < 0 || iOpen < 0)
         continue;
      const long heldBars = (long)iOpen - (long)iNow;
      if(heldBars >= (long)B2_MAX_HOLD_MIN)
        {
         const ulong ticket = (ulong)PositionGetInteger(POSITION_TICKET);
         if(trade.PositionClose(ticket))
           {
            g_timeExits++;
            if(InpVerbose)
               PrintFormat("B2 %s time exit after %d M1 bars", g_name[s],
                           (int)heldBars);
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| ledger                                                            |
//+------------------------------------------------------------------+
void LedgerHeader()
  {
   if(g_ledger == INVALID_HANDLE)
      return;
   FileWrite(g_ledger, "sym,signal_bar_utc,sig_utc,entry_utc,side,entry,atr14,"
              "stop,target,lots,exit_utc,exit_px,reason,r_gross,net_usd,phase,attempt");
  }

void LedgerRow(const int s, const datetime exitTime, const double exitPx,
               const string reason, const double net)
  {
   if(g_ledger == INVALID_HANDLE)
      return;
   const SymMeta m = g_meta[s];
   double rGross = 0.0;
   if(m.riskDist > 0.0)
      rGross = (double)m.side * (exitPx - m.entry) / m.riskDist;
   FileWrite(g_ledger, StringFormat("%s,%I64d,%I64d,%I64d,%d,%s,%s,%s,%s,%s,%I64d,%s,%s,%s,%s,%d,%d",
             g_name[s],
             (long)m.sigBar, (long)m.sigBar + 3600, (long)m.entryTime, m.side,
             DoubleToString(m.entry, g_digits[s]),
             DoubleToString(m.atr, 8),
             DoubleToString(m.stop, g_digits[s]),
             DoubleToString(m.target, g_digits[s]),
             DoubleToString(m.lots, 2),
             (long)exitTime,
             DoubleToString(exitPx, g_digits[s]),
             reason,
             DoubleToString(rGross, 6),
             DoubleToString(net, 2),
             g_ch.phase, g_ch.attempts));
   FileFlush(g_ledger);
  }

void HandleClosures()
  {
   for(int s = 0; s < g_nSyms; s++)
     {
      if(!g_meta[s].active)
         continue;
      if(HasOurPosition(s))
         continue;

      if(!HistorySelectByPosition(g_meta[s].posId))
         continue;

      datetime exitTime = 0;
      double exitPx = 0.0;
      int dealReason = -1;
      double net = 0.0;
      const int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
        {
         const ulong dt = HistoryDealGetTicket(i);
         if(dt == 0)
            continue;
         const long entryKind = HistoryDealGetInteger(dt, DEAL_ENTRY);
         if(entryKind == DEAL_ENTRY_OUT || entryKind == DEAL_ENTRY_OUT_BY)
           {
            exitTime = (datetime)HistoryDealGetInteger(dt, DEAL_TIME);
            exitPx = HistoryDealGetDouble(dt, DEAL_PRICE);
            dealReason = (int)HistoryDealGetInteger(dt, DEAL_REASON);
            net += HistoryDealGetDouble(dt, DEAL_PROFIT)
                 + HistoryDealGetDouble(dt, DEAL_SWAP)
                 + HistoryDealGetDouble(dt, DEAL_COMMISSION);
           }
        }
      if(exitTime == 0)
         continue;   // history not ready yet, retry on the next tick

      string reason = "TIME";
      if(dealReason == DEAL_REASON_SL)
         reason = "STOP";
      else if(dealReason == DEAL_REASON_TP)
         reason = "TARGET";
      else if(dealReason == DEAL_REASON_SO)
         reason = "STOPOUT";

      LedgerRow(s, exitTime, exitPx, reason, net);
      g_ch.balance += net;
      g_closedTrades++;
      g_meta[s].active = false;

      if(InpVerbose)
         PrintFormat("B2 %s closed %s r=%.3f net=%.2f (virtual %.2f)",
                     g_name[s], reason,
                     g_meta[s].riskDist > 0.0
                     ? (double)g_meta[s].side * (exitPx - g_meta[s].entry) / g_meta[s].riskDist : 0.0,
                     net, g_ch.balance);
     }
  }

//+------------------------------------------------------------------+
//| lifecycle                                                         |
//+------------------------------------------------------------------+
bool ParseSymbols()
  {
   string parts[];
   const int n = StringSplit(InpSymbols, ',', parts);
   g_nSyms = 0;
   for(int i = 0; i < n && g_nSyms < MAX_SYMS; i++)
     {
      string sym = parts[i];
      StringTrimLeft(sym);
      StringTrimRight(sym);
      if(StringLen(sym) == 0)
         continue;
      g_name[g_nSyms] = sym;
      g_nSyms++;
     }
   return (g_nSyms > 0);
  }

bool InitSymbol(const int s)
  {
   if(!SymbolSelect(g_name[s], true))
     {
      PrintFormat("Symbol %s is not available", g_name[s]);
      return false;
     }
   g_digits[s] = (int)SymbolInfoInteger(g_name[s], SYMBOL_DIGITS);
   g_point[s] = SymbolInfoDouble(g_name[s], SYMBOL_POINT);
   g_tickSize[s] = SymbolInfoDouble(g_name[s], SYMBOL_TRADE_TICK_SIZE);
   g_tickValue[s] = SymbolInfoDouble(g_name[s], SYMBOL_TRADE_TICK_VALUE);
   g_volMin[s] = SymbolInfoDouble(g_name[s], SYMBOL_VOLUME_MIN);
   g_volMax[s] = SymbolInfoDouble(g_name[s], SYMBOL_VOLUME_MAX);
   g_volStep[s] = SymbolInfoDouble(g_name[s], SYMBOL_VOLUME_STEP);
   return (g_point[s] > 0.0 && g_tickSize[s] > 0.0);
  }

int OnInit()
  {
   if(!ParseSymbols())
     {
      Print("B2: no symbols configured");
      return INIT_PARAMETERS_INCORRECT;
     }
   for(int s = 0; s < g_nSyms; s++)
     {
      g_ok[s] = InitSymbol(s);
      g_lastH1[s] = 0;
      g_lastSignalBar[s] = 0;
      ZeroMemory(g_meta[s]);
      if(!g_ok[s])
         PrintFormat("B2: symbol %s failed to initialize; it will be skipped", g_name[s]);
     }

   trade.SetExpertMagicNumber(InpMagicBase);
   trade.SetDeviationInPoints(50);

   for(int s = 0; s < g_nSyms; s++)
      g_moneyPerPrice[s] = 0.0;

   g_ch.enabled = InpStateMachine;
   g_ch.balance = HP_START_BALANCE;
   g_ch.phase = 1;
   g_ch.pending = 0;
   g_ch.blocked = false;
   g_ch.activeDays = 0;
   g_ch.lastTradeDay = -1;
   g_ch.attempts = 1;
   g_ch.started = 1;
   g_ch.peak = HP_START_BALANCE;
   g_ch.lastTradeTime = 0;
   g_ch.dayLabel = NyDayLabel(GmtNow());
   g_ch.dayStartEq = HP_START_BALANCE;

   if(InpExport)
     {
      g_ledger = FileOpen(StringFormat("b2_%s_trade_ledger.csv", InpRunTag),
                          FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
      if(g_ledger == INVALID_HANDLE)
         PrintFormat("B2: cannot open the trade ledger (error %d)", GetLastError());
      else
         LedgerHeader();
      g_signalsFile = FileOpen(StringFormat("b2_%s_signals.csv", InpRunTag),
                               FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
      if(g_signalsFile != INVALID_HANDLE)
        {
         FileWrite(g_signalsFile, "sym,signal_bar_utc,sig_utc,side,atr14,position_open");
         FileFlush(g_signalsFile);
        }
      g_attemptsFile = FileOpen(StringFormat("b2_%s_attempts.csv", InpRunTag),
                                FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
      if(g_attemptsFile != INVALID_HANDLE)
        {
         FileWrite(g_attemptsFile, "server_time,event,equity,phase,attempt,active_days");
         FileFlush(g_attemptsFile);
        }
     }

   PrintFormat("B2 frozen port online: %d symbols, risk %.2f%% of %.2f, fixed lots %.2f, "
               "state machine %s, tag %s",
               g_nSyms, InpRiskPct, InpRiskBaseUSD, InpFixedLots,
               (g_ch.enabled ? "ON" : "OFF"), InpRunTag);
   if(InpDailyProfitLockUSD > 0.0)
      Print("B2: InpDailyProfitLockUSD is set but the frozen port does not use a profit lock");
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(g_ledger != INVALID_HANDLE)
     {
      FileFlush(g_ledger);
      FileClose(g_ledger);
     }
   if(g_signalsFile != INVALID_HANDLE)
     {
      FileFlush(g_signalsFile);
      FileClose(g_signalsFile);
     }
   if(g_attemptsFile != INVALID_HANDLE)
     {
      FileFlush(g_attemptsFile);
      FileClose(g_attemptsFile);
     }
   PrintFormat("B2 deinit: reason=%d trades=%I64d signals=%I64d", reason,
               g_closedTrades, g_signals);
  }

void OnTick()
  {
   MaintainChallenge();
   CheckTimeExits();
   HandleClosures();

   for(int s = 0; s < g_nSyms; s++)
     {
      if(!g_ok[s])
         continue;
      const datetime cur = iTime(g_name[s], PERIOD_H1, 0);
      if(cur == 0)
         continue;
      if(g_lastH1[s] == 0)
        {
         g_lastH1[s] = cur;
         continue;
        }
      if(cur == g_lastH1[s])
         continue;
      const datetime closedBar = g_lastH1[s];
      g_lastH1[s] = cur;
      EvaluateSignal(s, closedBar);
     }
  }

double OnTester()
  {
   PrintFormat("B2 SUMMARY tag=%s signals=%I64d entries=%I64d closed=%I64d "
               "skipped_open=%I64d skipped_machine=%I64d time_exits=%I64d",
               InpRunTag, g_signals, g_entries, g_closedTrades,
               g_skippedOpen, g_skippedMachine, g_timeExits);
   PrintFormat("B2 HP2K machine: attempts=%d started=%I64d phase_passes=%I64d "
               "fail_daily=%I64d fail_static=%I64d fail_inactive=%I64d final_balance=%.2f",
               g_ch.attempts, g_ch.started, g_ch.passed,
               g_ch.failedDaily, g_ch.failedStatic, g_ch.failedInactive,
               g_ch.balance);
   return (g_ch.enabled ? g_ch.balance : 0.0);
  }
//+------------------------------------------------------------------+
