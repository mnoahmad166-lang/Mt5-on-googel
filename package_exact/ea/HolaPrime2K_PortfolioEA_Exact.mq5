//+------------------------------------------------------------------+
//| HolaPrime2K_PortfolioEA_Exact.mq5                                 |
//| Python frozen-candidate port draft for Hola Prime $2K replay.     |
//|                                                                  |
//| One Strategy Tester pass = one strategy profile. Inside the pass  |
//| 422 independent virtual challenge state machines each start on    |
//| their exact OOS start date with a fresh $2,000 balance, their own |
//| daily floor, guard, phase targets and 30-day inactivity clock.    |
//| No state is shared between windows.                               |
//|                                                                  |
//| All fills/partials are simulated from the tester tick stream      |
//| (SymbolInfoTick sampled on every event), so the virtual $2K        |
//| accounting never depends on the tester account balance.           |
//|                                                                  |
//| Time base: tick times are broker server time. UTC is derived with |
//| the explicit EU server DST rule (+2/+3), New York with the US DST |
//| rule; the project broker day is 17:00 NY -> 17:00 NY.             |
//+------------------------------------------------------------------+
#property strict
#property version   "1.00"
#property description "Hola Prime $2K multi-symbol virtual-window replay"

//--- inputs --------------------------------------------------------
input int    InpProfile      = 1;                 // 1=Profile A 2=Profile B 3=Profile C
input string InpRunTag       = "A";               // tag in exported file names
input int    InpMaxWindows   = 0;                 // 0 = all 422, N = first N start dates
input int    InpWindowFrom   = 0;                 // 0-based first window index for this batch segment
input int    InpWindowTo     = 0;                 // exclusive end index; 0 = through the last window
input string InpEndDate      = "2026.08.18";      // exclusive observation endpoint
input bool   InpVerbose      = false;             // log window lifecycle
input double InpDailyProfitLockUSD = 0.0;         // 0 = profit lock OFF (feasibility frontier: the lock costs passes)

//--- fixed mission constants ---------------------------------------
#define NSYM             3
#define MAXPOS           (NSYM*4)   // XJN long/short + ORB long/short per symbol
#define MAXW             422
#define PHASE1_TARGET    2160.0
#define PHASE2_TARGET    2100.0
#define RESET_BALANCE    2000.0
#define STATIC_FLOOR     1800.0
#define DAILY_FLOOR_PCT  5.0
#define MARGIN_CAP_PCT   70.0
#define MIN_ACTIVE_DAYS  3
#define INACTIVITY_DAYS  30
#define XJN_STOP_FRAC    0.15
#define XJN_TP1_R        1.0
#define XJN_TP2_R        3.0
#define ORB_STOP_FRAC    1.0
#define ORB_RR           2.0
#define ORB_MAX_TRADES   3
#define ORB_BARS         24
#define BE_BUF_R         1.0    // be_buf=1.0 -> remaining stop moves to entry + 1.0 * initial stop distance
#define DAILY_PROFIT_LOCK 20.0  // Python candidate lock; live value is InpDailyProfitLockUSD (default OFF)
#define AGG_RISK_CAP_PCT 0.75   // exact frozen candidate cap; Python scales to remaining budget
#define COMMISSION_RT_FX_GOLD 6.0 // USD/lot round turn; NAS100/NASUSD commission is zero
#define PRIME_MARGIN_CAP_PCT 70.0

//--- symbols -------------------------------------------------------
string   g_sym[3] = {"XAUUSD","USDJPY","NASUSD"};
bool     g_symOk[3];
double   g_tickSize[3], g_tickValue[3], g_volMin[3], g_volMax[3], g_volStep[3];
double   g_swapLong[3], g_swapShort[3];
double   g_bid[3], g_ask[3];
datetime g_lastTick[3];
int      g_orbDay[3];

//--- profile -------------------------------------------------------
double g_baseRiskPct, g_guardBuffer, g_taperThreshold, g_taperMult, g_orbScale, g_aggRiskCapPct;
double g_dailyProfitLock;
bool   g_dynamicSizing, g_useOrb;
int    g_lossStreakSkip;
string g_profileName, g_candidateId;

//--- per-symbol market cache, rebuilt per broker day ----------------
int    g_cacheDay[3];
double g_prevHigh[3], g_prevLow[3], g_prevRange[3];
double g_orbHigh[3], g_orbLow[3];
bool   g_orbReady[3];

//--- window state ---------------------------------------------------
bool     wStarted[MAXW], wActive[MAXW], wClosed[MAXW];
datetime wStart[MAXW], wEnd[MAXW], wFirstTick[MAXW], wLastTick[MAXW];
int      wPhase[MAXW], wDayLabel[MAXW];
double   wBalance[MAXW], wDayStartBal[MAXW], wEquityMin[MAXW];
int      wActiveDays[MAXW][3];
int      wOutcome[MAXW];                 // 0 running, 1 pass, 2 fail, 3 not passed by window
string   wFail[MAXW];
datetime wLastTradeOpen[MAXW], wP1Pass[MAXW], wP2Pass[MAXW];
int      wTrades[MAXW], wRejected[MAXW], wRiskRej[MAXW], wLotRej[MAXW], wMarginRej[MAXW];
int      wStopouts[MAXW], wGuardTrips[MAXW], wMarginHits[MAXW];
double   wComm[MAXW], wSwap[MAXW], wSpread[MAXW], wMinDt[MAXW];
bool     wDayBlocked[MAXW], wPendingReset[MAXW];
int      wXjnDay[MAXW][3];
int      wOrbCount[MAXW][3];
int      wCountedDay[MAXW][3];
bool     wOrbLong[MAXW][3], wOrbShort[MAXW][3];
bool     wXjnRejected[MAXW][3];
bool     wOrbLongRejected[MAXW][3], wOrbShortRejected[MAXW][3];
int      wLossStreak[MAXW][3];
int      wStreakLogged[MAXW][3];   // broker-day label of the last STREAK_SKIP diagnostic

//--- virtual positions ----------------------------------------------
bool     pOpen[MAXW][MAXPOS];
int      pLeg[MAXW][MAXPOS];
double   pEntry[MAXW][MAXPOS], pSL[MAXW][MAXPOS], pTP1[MAXW][MAXPOS], pTP2[MAXW][MAXPOS];
double   pLots[MAXW][MAXPOS], pRisk[MAXW][MAXPOS], pRemain[MAXW][MAXPOS];
double   pSpreadCost[MAXW][MAXPOS];
double   pCommission[MAXW][MAXPOS];
double   pRealizedNet[MAXW][MAXPOS];
datetime pOpenTime[MAXW][MAXPOS], pSignalTime[MAXW][MAXPOS];
bool     pBeDone[MAXW][MAXPOS], pTp1Done[MAXW][MAXPOS];

//--- clock -----------------------------------------------------------
datetime g_utc, g_ny, g_srv;
int      g_nyLabel, g_prevLabelGlobal;

//--- OOS calendar -----------------------------------------------------
const string OOS_LABELS[MAXW] = {
   "2025.01.01", "2025.01.02", "2025.01.05", "2025.01.06", "2025.01.07", "2025.01.08",
   "2025.01.09", "2025.01.12", "2025.01.13", "2025.01.14", "2025.01.15", "2025.01.16",
   "2025.01.19", "2025.01.20", "2025.01.21", "2025.01.22", "2025.01.23", "2025.01.26",
   "2025.01.27", "2025.01.28", "2025.01.29", "2025.01.30", "2025.02.02", "2025.02.03",
   "2025.02.04", "2025.02.05", "2025.02.06", "2025.02.09", "2025.02.10", "2025.02.11",
   "2025.02.12", "2025.02.13", "2025.02.16", "2025.02.17", "2025.02.18", "2025.02.19",
   "2025.02.20", "2025.02.23", "2025.02.24", "2025.02.25", "2025.02.26", "2025.02.27",
   "2025.03.02", "2025.03.03", "2025.03.04", "2025.03.05", "2025.03.06", "2025.03.09",
   "2025.03.10", "2025.03.11", "2025.03.12", "2025.03.13", "2025.03.16", "2025.03.17",
   "2025.03.18", "2025.03.19", "2025.03.20", "2025.03.23", "2025.03.24", "2025.03.25",
   "2025.03.26", "2025.03.27", "2025.03.30", "2025.03.31", "2025.04.01", "2025.04.02",
   "2025.04.03", "2025.04.06", "2025.04.07", "2025.04.08", "2025.04.09", "2025.04.10",
   "2025.04.13", "2025.04.14", "2025.04.15", "2025.04.16", "2025.04.17", "2025.04.20",
   "2025.04.21", "2025.04.22", "2025.04.23", "2025.04.24", "2025.04.27", "2025.04.28",
   "2025.04.29", "2025.04.30", "2025.05.01", "2025.05.04", "2025.05.05", "2025.05.06",
   "2025.05.07", "2025.05.08", "2025.05.11", "2025.05.12", "2025.05.13", "2025.05.14",
   "2025.05.15", "2025.05.18", "2025.05.19", "2025.05.20", "2025.05.21", "2025.05.22",
   "2025.05.25", "2025.05.26", "2025.05.27", "2025.05.28", "2025.05.29", "2025.06.01",
   "2025.06.02", "2025.06.03", "2025.06.04", "2025.06.05", "2025.06.08", "2025.06.09",
   "2025.06.10", "2025.06.11", "2025.06.12", "2025.06.15", "2025.06.16", "2025.06.17",
   "2025.06.18", "2025.06.19", "2025.06.22", "2025.06.23", "2025.06.24", "2025.06.25",
   "2025.06.26", "2025.06.29", "2025.06.30", "2025.07.01", "2025.07.02", "2025.07.03",
   "2025.07.06", "2025.07.07", "2025.07.08", "2025.07.09", "2025.07.10", "2025.07.13",
   "2025.07.14", "2025.07.15", "2025.07.16", "2025.07.17", "2025.07.20", "2025.07.21",
   "2025.07.22", "2025.07.23", "2025.07.24", "2025.07.27", "2025.07.28", "2025.07.29",
   "2025.07.30", "2025.07.31", "2025.08.03", "2025.08.04", "2025.08.05", "2025.08.06",
   "2025.08.07", "2025.08.10", "2025.08.11", "2025.08.12", "2025.08.13", "2025.08.14",
   "2025.08.17", "2025.08.18", "2025.08.19", "2025.08.20", "2025.08.21", "2025.08.24",
   "2025.08.25", "2025.08.26", "2025.08.27", "2025.08.28", "2025.08.31", "2025.09.01",
   "2025.09.02", "2025.09.03", "2025.09.04", "2025.09.07", "2025.09.08", "2025.09.09",
   "2025.09.10", "2025.09.11", "2025.09.14", "2025.09.15", "2025.09.16", "2025.09.17",
   "2025.09.18", "2025.09.21", "2025.09.22", "2025.09.23", "2025.09.24", "2025.09.25",
   "2025.09.28", "2025.09.29", "2025.09.30", "2025.10.01", "2025.10.02", "2025.10.05",
   "2025.10.06", "2025.10.07", "2025.10.08", "2025.10.09", "2025.10.12", "2025.10.13",
   "2025.10.14", "2025.10.15", "2025.10.16", "2025.10.19", "2025.10.20", "2025.10.21",
   "2025.10.22", "2025.10.23", "2025.10.26", "2025.10.27", "2025.10.28", "2025.10.29",
   "2025.10.30", "2025.11.02", "2025.11.03", "2025.11.04", "2025.11.05", "2025.11.06",
   "2025.11.09", "2025.11.10", "2025.11.11", "2025.11.12", "2025.11.13", "2025.11.16",
   "2025.11.17", "2025.11.18", "2025.11.19", "2025.11.20", "2025.11.23", "2025.11.24",
   "2025.11.25", "2025.11.26", "2025.11.27", "2025.11.30", "2025.12.01", "2025.12.02",
   "2025.12.03", "2025.12.04", "2025.12.07", "2025.12.08", "2025.12.09", "2025.12.10",
   "2025.12.11", "2025.12.14", "2025.12.15", "2025.12.16", "2025.12.17", "2025.12.18",
   "2025.12.21", "2025.12.22", "2025.12.23", "2025.12.25", "2025.12.28", "2025.12.29",
   "2025.12.30", "2026.01.01", "2026.01.04", "2026.01.05", "2026.01.06", "2026.01.07",
   "2026.01.08", "2026.01.11", "2026.01.12", "2026.01.13", "2026.01.14", "2026.01.15",
   "2026.01.18", "2026.01.19", "2026.01.20", "2026.01.21", "2026.01.22", "2026.01.25",
   "2026.01.26", "2026.01.27", "2026.01.28", "2026.01.29", "2026.02.01", "2026.02.02",
   "2026.02.03", "2026.02.04", "2026.02.05", "2026.02.08", "2026.02.09", "2026.02.10",
   "2026.02.11", "2026.02.12", "2026.02.15", "2026.02.16", "2026.02.17", "2026.02.18",
   "2026.02.19", "2026.02.22", "2026.02.23", "2026.02.24", "2026.02.25", "2026.02.26",
   "2026.03.01", "2026.03.02", "2026.03.03", "2026.03.04", "2026.03.05", "2026.03.08",
   "2026.03.09", "2026.03.10", "2026.03.11", "2026.03.12", "2026.03.15", "2026.03.16",
   "2026.03.17", "2026.03.18", "2026.03.19", "2026.03.22", "2026.03.23", "2026.03.24",
   "2026.03.25", "2026.03.26", "2026.03.29", "2026.03.30", "2026.03.31", "2026.04.01",
   "2026.04.02", "2026.04.05", "2026.04.06", "2026.04.07", "2026.04.08", "2026.04.09",
   "2026.04.12", "2026.04.13", "2026.04.14", "2026.04.15", "2026.04.16", "2026.04.19",
   "2026.04.20", "2026.04.21", "2026.04.22", "2026.04.23", "2026.04.26", "2026.04.27",
   "2026.04.28", "2026.04.29", "2026.04.30", "2026.05.03", "2026.05.04", "2026.05.05",
   "2026.05.06", "2026.05.07", "2026.05.10", "2026.05.11", "2026.05.12", "2026.05.13",
   "2026.05.14", "2026.05.17", "2026.05.18", "2026.05.19", "2026.05.20", "2026.05.21",
   "2026.05.24", "2026.05.25", "2026.05.26", "2026.05.27", "2026.05.28", "2026.05.31",
   "2026.06.01", "2026.06.02", "2026.06.03", "2026.06.04", "2026.06.07", "2026.06.08",
   "2026.06.09", "2026.06.10", "2026.06.11", "2026.06.14", "2026.06.15", "2026.06.16",
   "2026.06.17", "2026.06.18", "2026.06.21", "2026.06.22", "2026.06.23", "2026.06.24",
   "2026.06.25", "2026.06.28", "2026.06.29", "2026.06.30", "2026.07.01", "2026.07.02",
   "2026.07.05", "2026.07.06", "2026.07.07", "2026.07.08", "2026.07.09", "2026.07.12",
   "2026.07.13", "2026.07.14", "2026.07.15", "2026.07.16", "2026.07.19", "2026.07.20",
   "2026.07.21", "2026.07.22", "2026.07.23", "2026.07.26", "2026.07.27", "2026.07.28",
   "2026.07.29", "2026.07.30", "2026.08.02", "2026.08.03", "2026.08.04", "2026.08.05",
   "2026.08.06", "2026.08.09", "2026.08.10", "2026.08.11", "2026.08.12", "2026.08.13",
   "2026.08.16", "2026.08.17"
};
datetime g_oos[MAXW];
int      g_nDates = 0;
datetime g_endExclusive;

//--- output -----------------------------------------------------------
int  g_fWin=INVALID_HANDLE, g_fTrd=INVALID_HANDLE, g_fEq=INVALID_HANDLE;
long g_ticks=0, g_tickEvents=0;
int  g_nextStart=0;
int  g_winFrom=0;   // first window index evaluated in this tester pass
int  g_winTo=0;     // exclusive last window index evaluated in this tester pass

//+------------------------------------------------------------------+
//| date / time helpers                                              |
//+------------------------------------------------------------------+
datetime MkDate(int y,int m,int d,int hh=0,int mm=0,int ss=0)
  {
   MqlDateTime t; t.year=y; t.mon=m; t.day=d; t.hour=hh; t.min=mm; t.sec=ss;
   t.day_of_week=0; t.day_of_year=0;
   return(StructToTime(t));
  }

int EuOffset(datetime utc)         // broker server offset from UTC: +2 or +3
  {
   MqlDateTime d; TimeToStruct(utc,d);
   if(d.mon>3 && d.mon<10) return(10800);
   if(d.mon<3 || d.mon>10) return(7200);
   datetime cut=0;
   if(d.mon==3)                     // last Sunday of March, 01:00 UTC
     {
      for(int dd=31; dd>=25; dd--)
        {
         MqlDateTime y; y.year=d.year; y.mon=3; y.day=dd; y.hour=1; y.min=0; y.sec=0;
         datetime t=StructToTime(y); MqlDateTime c; TimeToStruct(t,c);
         if(c.day_of_week==0) { cut=t; break; }
        }
      return(utc>=cut ? 10800 : 7200);
     }
   for(int dd=31; dd>=25; dd--)     // last Sunday of October, 01:00 UTC
     {
      MqlDateTime y; y.year=d.year; y.mon=10; y.day=dd; y.hour=1; y.min=0; y.sec=0;
      datetime t=StructToTime(y); MqlDateTime c; TimeToStruct(t,c);
      if(c.day_of_week==0) { cut=t; break; }
     }
   return(utc<cut ? 10800 : 7200);
  }

bool UsDst(datetime utc)
  {
   MqlDateTime d; TimeToStruct(utc,d);
   if(d.mon>3 && d.mon<11) return(true);
   if(d.mon<3 || d.mon>11) return(false);
   datetime cut=0;
   if(d.mon==3)                     // second Sunday of March, 07:00 UTC
     {
      int cnt=0;
      for(int dd=1; dd<=31; dd++)
        {
         MqlDateTime y; y.year=d.year; y.mon=3; y.day=dd; y.hour=7; y.min=0; y.sec=0;
         datetime t=StructToTime(y); MqlDateTime c; TimeToStruct(t,c);
         if(c.day_of_week==0) { cnt++; if(cnt==2) { cut=t; break; } }
        }
      return(utc>=cut);
     }
   for(int dd=1; dd<=7; dd++)       // first Sunday of November, 06:00 UTC
     {
      MqlDateTime y; y.year=d.year; y.mon=11; y.day=dd; y.hour=6; y.min=0; y.sec=0;
      datetime t=StructToTime(y); MqlDateTime c; TimeToStruct(t,c);
      if(c.day_of_week==0) { cut=t; break; }
     }
   return(utc<cut);
  }

datetime ServerToUtc(datetime srv)
  {
   datetime u=srv-7200;
   if(EuOffset(u)==10800) u=srv-10800;
   return(u);
  }

datetime UtcToServer(datetime utc) { return(utc+EuOffset(utc)); }

datetime UtcToNy(datetime utc) { return(utc-(UsDst(utc)?4:5)*3600); }

datetime NyToUtc(datetime ny)
  {
   datetime u=ny+5*3600;
   if(UsDst(u)) u=ny+4*3600;
   return(u);
  }

datetime NyToServer(datetime ny) { return(UtcToServer(NyToUtc(ny))); }

// broker day label (YYYYMMDD): NY date, times >= 17:00 belong to the next day
int NyLabel(datetime ny)
  {
   MqlDateTime d; TimeToStruct(ny,d);
   datetime base=ny-(d.hour*3600+d.min*60+d.sec);
   if(d.hour>=17) base+=86400;
   MqlDateTime b; TimeToStruct(base,b);
   return(b.year*10000+b.mon*100+b.day);
  }

datetime LabelMidnight(int label)
  { return(MkDate(label/10000,(label/100)%100,label%100)); }

int LabelPlusDays(int label,int days)
  {
   MqlDateTime d; TimeToStruct(LabelMidnight(label)+days*86400,d);
   return(d.year*10000+d.mon*100+d.day);
  }

datetime ParseDate(const string s)
  {
   string p[];
   if(StringSplit(s,'.',p)<3) return(0);
   return(MkDate((int)StringToInteger(p[0]),(int)StringToInteger(p[1]),(int)StringToInteger(p[2])));
  }

datetime AddMonths(datetime t,int months)
  {
   MqlDateTime d; TimeToStruct(t,d);
   int m=d.mon-1+months;
   int y=d.year+m/12, mo=(m%12)+1;
   int dim[13]={0,31,28,31,30,31,30,31,31,30,31,30,31};
   bool leap=((y%4==0 && y%100!=0)||(y%400==0));
   int mx=dim[mo]+((mo==2 && leap)?1:0);
   int day=(d.day>mx? mx : d.day);
   return(MkDate(y,mo,day));
  }

//+------------------------------------------------------------------+
//| small helpers                                                    |
//+------------------------------------------------------------------+
double MoneyPerPrice(int s) { return(g_tickSize[s]>0 ? g_tickValue[s]/g_tickSize[s] : 0); }

double PythonMarginPerLot(int s,double entry)
  {
   // Margin per lot = contract_size * price / leverage, matching the replay's
   // approximation: XAUUSD 100 oz at 10:1 -> 10*entry; USDJPY $100k at 50:1
   // -> $2,000 flat. NASUSD has contract size 1 (tick value 0.1 per 0.1 point),
   // so 10:1 is 0.1*entry. The previous 10*entry branch reused gold's
   // contract-100 factor, making the minimum 0.01 lot cost ~$2,000 and
   // rejecting every NASUSD entry on a $2,000 challenge.
   if(s==1) return(2000.0);      // USDJPY: $100k notional / 50
   if(s==2) return(0.1*entry);   // NASUSD: contract 1 at 10:1
   return(10.0*entry);          // XAUUSD: contract 100 at 10:1
  }

double VolumeForRisk(int s,double riskCash,double stopDist)
  {
   double perLot=stopDist*MoneyPerPrice(s);
   if(perLot<=0) return(0);
   double lots=MathFloor(riskCash/perLot/g_volStep[s])*g_volStep[s];
   if(lots<g_volMin[s]) return(0);
   if(lots>g_volMax[s]) lots=g_volMax[s];
   return(NormalizeDouble(lots,2));
  }

double PosPnL(int w,int p)
  {
   if(!pOpen[w][p]) return(0);
   int s=p/4, dir=p%2;
   double px=(dir==0? g_bid[s] : g_ask[s]);
   double diff=(dir==0? px-pEntry[w][p] : pEntry[w][p]-px);
   // Python replay subtracts the whole round-turn commission from the
   // marked trade curve from entry onward; the realized ledger allocates it
   // across close rows in proportion to volume closed.
   return(diff*MoneyPerPrice(s)*pLots[w][p]*pRemain[w][p]
          -pCommission[w][p]*pRemain[w][p]);
  }

double WindowEquity(int w)
  {
   double eq=wBalance[w];
   for(int p=0;p<MAXPOS;p++) if(pOpen[w][p]) eq+=PosPnL(w,p);
   return(eq);
  }

double OpenRisk(int w)
  {
   double r=0;
   // Python's replay stores each accepted position's planned cash risk and
   // keeps it fixed after partial exits/stop moves. Do not silently replace
   // this with the alternate current-stop exposure definition.
   for(int p=0;p<MAXPOS;p++) if(pOpen[w][p]) r+=pRisk[w][p];
   return(r);
  }

double UsedMargin(int w)
  {
   double m=0;
   for(int p=0;p<MAXPOS;p++)
     {
      if(!pOpen[w][p]) continue;
      int s=p/4;
      m+=PythonMarginPerLot(s,pEntry[w][p])*pLots[w][p];
     }
   return(m);
  }

void ClosePos(int w,int p,double px,const string reason,bool partial,double frac);

void EnforceModeledStopout(int w)
  {
   // Python closes the worst floating position until equity covers used
   // margin; it does not liquidate the entire virtual portfolio at once.
   for(int guard=0;guard<MAXPOS;guard++)
     {
      double used=UsedMargin(w), equity=WindowEquity(w);
      if(used<=0.0 || equity>=used) break;
      int worst=-1; double worstPnl=DBL_MAX;
      for(int p=0;p<MAXPOS;p++)
        if(pOpen[w][p] && PosPnL(w,p)<worstPnl) { worst=p; worstPnl=PosPnL(w,p); }
      if(worst<0) break;
      int s=worst/4, dir=worst%2;
      double px=(dir==0?g_bid[s]:g_ask[s]);
      wStopouts[w]++;
      ClosePos(w,worst,px,"MARGIN_STOPOUT",false,0);
     }
  }

string CsvStr(const string s)
  {
   if(StringFind(s,"\"")<0 && StringFind(s,",")<0) return(s);
   string t=s; StringReplace(t,"\"","\"\"");
   return("\""+t+"\"");
  }

//+------------------------------------------------------------------+
//| exports                                                          |
//+------------------------------------------------------------------+
void LedgerRow(int w,int s,int dir,int leg,datetime sigT,datetime trigT,datetime exitT,
               double entry,double exitPx,double sl,double tp,double lots,double plannedRisk,
               double realizedRisk,double gross,double net,const string exitReason,int phase,
               double spreadCost,double commission,double swap)
  {
   if(g_fTrd==INVALID_HANDLE) return;
   string row=StringFormat("%s,%d,%s,%s,%d,%d,%s,%s,%s,%s,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%s,%d",
      InpRunTag,w,CsvStr(OOS_LABELS[w]),g_profileName,s,dir,leg==0?"XJN":"ORB",
      TimeToString(ServerToUtc(sigT),TIME_DATE|TIME_SECONDS),TimeToString(ServerToUtc(trigT),TIME_DATE|TIME_SECONDS),
      TimeToString(ServerToUtc(exitT),TIME_DATE|TIME_SECONDS),
      entry,exitPx,sl,tp,
      lots,plannedRisk,realizedRisk,gross,net,spreadCost,commission,swap,
      CsvStr(exitReason),phase);
   FileWriteString(g_fTrd,row+"\r\n");
  }

void EqRow(int w,datetime t,const string kind,double bal,double eq,double minEq)
  {
   if(g_fEq==INVALID_HANDLE) return;
   double dd=(wDayStartBal[w]>0 ? (wDayStartBal[w]-minEq)/wDayStartBal[w]*100.0 : 0);
   string row=StringFormat("%s,%d,%s,%s,%s,%.2f,%.2f,%.2f,%.2f",
      InpRunTag,w,CsvStr(OOS_LABELS[w]),kind,TimeToString(ServerToUtc(t),TIME_DATE|TIME_SECONDS),
      bal,eq,minEq,dd);
   FileWriteString(g_fEq,row+"\r\n");
  }

void WindowRow(int w)
  {
   if(g_fWin==INVALID_HANDLE) return;
   string outcome=(wOutcome[w]==1?"PASS":wOutcome[w]==2?"FAIL":wOutcome[w]==3?"NOT_PASSED_BY_WINDOW":"RUNNING");
   int daysToPass=0;
   if(wOutcome[w]==1 && wP2Pass[w]>0) daysToPass=(int)((wP2Pass[w]-wStart[w])/86400);
   string row=StringFormat("%s,%d,%s,%s,%s,%s,%s,%s,%s,%s,%d,%s,%s,%d,%.2f,%.2f,%.2f,%s,%d,%d,%d,%d,%d,%.2f,%.2f,%.2f,%d,%d,%d,%d,%d",
      InpRunTag,w,CsvStr(OOS_LABELS[w]),g_profileName,g_candidateId,
      TimeToString(wStart[w],TIME_DATE|TIME_MINUTES),
      TimeToString(wEnd[w],TIME_DATE|TIME_MINUTES),
      wFirstTick[w]>0?TimeToString(wFirstTick[w],TIME_DATE|TIME_MINUTES):"",
      wLastTick[w]>0?TimeToString(wLastTick[w],TIME_DATE|TIME_MINUTES):"",
      outcome,wPhase[w],
      wP1Pass[w]>0?TimeToString(wP1Pass[w],TIME_DATE|TIME_MINUTES):"",
      wP2Pass[w]>0?TimeToString(wP2Pass[w],TIME_DATE|TIME_MINUTES):"",
      daysToPass,wBalance[w],WindowEquity(w),wEquityMin[w],CsvStr(wFail[w]),
      wTrades[w],wActiveDays[w][1],wActiveDays[w][2],wRejected[w],wStopouts[w],
      wComm[w],wSwap[w],wSpread[w],wGuardTrips[w],wRiskRej[w],wLotRej[w],wMarginRej[w],wMarginHits[w]);
       bool ok=FileWriteString(g_fWin,row+"\r\n");
    PrintFormat("WindowRow: w=%d wrote=%d g_fWin=%d",w,(int)ok,(int)g_fWin);
  }

//+------------------------------------------------------------------+
//| position close helpers                                           |
//+------------------------------------------------------------------+
void ClosePos(int w,int p,double px,const string reason,bool partial,double frac)
  {
   if(!pOpen[w][p]) return;
   int s=p/4, dir=p%2;
   double closeFrac=(partial? frac : pRemain[w][p]);
   if(closeFrac>pRemain[w][p]) closeFrac=pRemain[w][p];
   double diff=(dir==0? px-pEntry[w][p] : pEntry[w][p]-px);
   double gross=diff*MoneyPerPrice(s)*pLots[w][p]*closeFrac;
   double commission=pCommission[w][p]*closeFrac;
   double net=gross-commission;
   double spread=pSpreadCost[w][p]*closeFrac;
   wBalance[w]+=net;
   wComm[w]+=commission;

   LedgerRow(w,s,dir,pLeg[w][p],pSignalTime[w][p],pOpenTime[w][p],g_srv,
             pEntry[w][p],px,pSL[w][p],pTP2[w][p],pLots[w][p],pRisk[w][p],
             pRisk[w][p]*closeFrac,gross,net,reason,wPhase[w],spread,commission,0.0);

   pRemain[w][p]-=closeFrac;
   pRealizedNet[w][p]+=net;
   if(!partial || pRemain[w][p]<=0.0000001)
     {
      pOpen[w][p]=false;
      pRemain[w][p]=0;
      // consecutive-loss streak per symbol (reset on any non-loss result)
      if(pRealizedNet[w][p]<0.0) wLossStreak[w][s]++;
      else wLossStreak[w][s]=0;
      pRealizedNet[w][p]=0.0;
     }
   EqRow(w,g_srv,"exit",wBalance[w],WindowEquity(w),wEquityMin[w]);
  }

void CloseAll(int w,const string reason)
  {
   for(int p=0;p<MAXPOS;p++)
     {
      if(!pOpen[w][p]) continue;
      int s=p/4, dir=p%2;
      double px=(dir==0? g_bid[s] : g_ask[s]);
      ClosePos(w,p,px,reason,false,0);
     }
  }

void CloseAllAtBufferedGuard(int w,double targetBalance)
  {
   // Python replay sets account balance to daily_floor + buffer when the
   // buffered guard trips. Allocate the account-level synthetic adjustment
   // across open legs in proportion to their planned risk so ledger net P&L
   // still sums exactly to the account result.
   double totalWeight=0.0;
   int lastOpen=-1;
   for(int p=0;p<MAXPOS;p++) if(pOpen[w][p]) { totalWeight+=pRisk[w][p]; lastOpen=p; }
   double accountAdjustment=targetBalance-wBalance[w];
   for(int p=0;p<MAXPOS;p++)
     {
      if(!pOpen[w][p]) continue;
      int s=p/4, dir=p%2;
      double weight=(totalWeight>0.0 ? pRisk[w][p]/totalWeight : 0.0);
      double netAllocation=(p==lastOpen ? targetBalance-wBalance[w] : accountAdjustment*weight);
      double commission=pCommission[w][p]*pRemain[w][p];
      double grossAllocation=netAllocation+commission;
      double px=(dir==0?g_bid[s]:g_ask[s]);
      LedgerRow(w,s,dir,pLeg[w][p],pSignalTime[w][p],pOpenTime[w][p],g_srv,
                pEntry[w][p],px,pSL[w][p],pTP2[w][p],pLots[w][p],pRisk[w][p],
                pRisk[w][p]*pRemain[w][p],grossAllocation,netAllocation,
                "DAILY_GUARD_SYNTHETIC",wPhase[w],pSpreadCost[w][p]*pRemain[w][p],commission,0.0);
      wBalance[w]+=netAllocation;
      wComm[w]+=commission;
      pRealizedNet[w][p]+=netAllocation;
      int symStreak=p/4;
      if(pRealizedNet[w][p]<0.0) wLossStreak[w][symStreak]++;
      else wLossStreak[w][symStreak]=0;
      pRealizedNet[w][p]=0.0;
      pOpen[w][p]=false; pRemain[w][p]=0.0;
     }
   // Absorb floating-point allocation residue into the account state; the
   // ledger uses two-decimal money formatting and is audited with rounding.
   wBalance[w]=targetBalance;
  }

//+------------------------------------------------------------------+
//| Python loss-streak gate                                          |
//| A symbol that has accumulated g_lossStreakSkip consecutive losing|
//| closes skips the NEXT valid signal (one signal), and the streak  |
//| is reset immediately so later signals are eligible again. The     |
//| streak is NOT cleared at the broker-day boundary.                |
//+------------------------------------------------------------------+
bool StreakConsumesSignal(int w,int s)
  {
   if(wLossStreak[w][s]<g_lossStreakSkip) return(false);
   if(InpVerbose)
     {
      PrintFormat("STREAK_SKIP signal=%s w=%d sym=%s day=%d streak=%d skip=%d balance=%.2f cap075=%.2f step=%.2f perLotMarginAtBid=%.2f (one signal skipped; streak reset)",
                  InpRunTag,w,g_sym[s],wDayLabel[w],wLossStreak[w][s],g_lossStreakSkip,
                  wBalance[w],g_aggRiskCapPct/100.0*wBalance[w],g_volStep[s],
                  PythonMarginPerLot(s,(s==0?g_ask[s]:g_bid[s])));
     }
   wLossStreak[w][s]=0;
   return(true);
  }

//+------------------------------------------------------------------+
//| market cache per broker day                                      |
//+------------------------------------------------------------------+
void RefreshCache(int label)
  {
   datetime labelMid=LabelMidnight(label);            // server 00:00 of the label
   for(int s=0;s<3;s++)
     {
      if(!g_symOk[s]) continue;
      if(g_cacheDay[s]==label) continue;
      g_cacheDay[s]=label;
      g_prevHigh[s]=0; g_prevLow[s]=0; g_prevRange[s]=0;
      g_orbHigh[s]=0; g_orbLow[s]=0; g_orbReady[s]=false;

      // prior broker day in server time: 00:00 server of label-1 .. 00:00 server of label
      datetime a=LabelMidnight(LabelPlusDays(label,-1));
      MqlRates r[];
      int n=CopyRates(g_sym[s],PERIOD_M5,a,labelMid-1,r);
      if(n>0)
        {
         double hi=r[0].high, lo=r[0].low;
         for(int i=1;i<n;i++) { if(r[i].high>hi) hi=r[i].high; if(r[i].low<lo) lo=r[i].low; }
         g_prevHigh[s]=hi; g_prevLow[s]=lo; g_prevRange[s]=hi-lo;
        }

      // ORB range is built lazily once the first 24 M5 bars (00:00-02:00 UTC) have closed.
      g_orbReady[s]=false;
      g_orbHigh[s]=0; g_orbLow[s]=0;
      g_orbDay[s]=-1;
     }
  }

//+------------------------------------------------------------------+
//| rule evaluation per window                                       |
//+------------------------------------------------------------------+
void FailWindow(int w,const string reason)
  {
   if(wOutcome[w]!=0) return;
   wOutcome[w]=2;
   wFail[w]=reason;
   CloseAll(w,"CHALLENGE_FAIL_"+reason);
   if(InpVerbose) PrintFormat("window %d (%s) FAIL: %s",w,OOS_LABELS[w],reason);
  }

void PassWindow(int w)
  {
   if(wOutcome[w]!=0) return;
   wOutcome[w]=1;
   wP2Pass[w]=g_srv;
   CloseAll(w,"CHALLENGE_PASS");
   if(InpVerbose) PrintFormat("window %d (%s) PASS at %s",w,OOS_LABELS[w],TimeToString(g_srv));
  }

void CloseWindow(int w,const string reason)
  {
   PrintFormat("CloseWindow: w=%d reason=%s g_fWin=%d",w,reason,(int)g_fWin);
   if(wClosed[w]) return;
   if(wOutcome[w]==0) { wOutcome[w]=3; wFail[w]=reason; CloseAll(w,"WINDOW_END"); }
   wClosed[w]=true;
   wActive[w]=false;
   EqRow(w,g_srv,"window_end",wBalance[w],WindowEquity(w),wEquityMin[w]);
   PrintFormat("before WindowRow: w=%d",w);
   WindowRow(w);
   PrintFormat("after WindowRow: w=%d",w);
   if(InpVerbose) PrintFormat("window %d (%s) closed with outcome %d",w,OOS_LABELS[w],wOutcome[w]);
  }

double TierMult(int w)
  {
   if(!g_dynamicSizing) return(1.0);
   double b=wBalance[w];
   if(b<1880) return(0.25);
   if(b<1940) return(0.50);
   if(b<2000) return(0.75);
   if(b<2040) return(1.00);
   if(b<2100) return(1.25);
   return(1.50);
  }

double TaperMult(int w)
  {
   double target=(wPhase[w]==1? PHASE1_TARGET : PHASE2_TARGET);
   double base=(wPhase[w]==1? RESET_BALANCE : RESET_BALANCE);
   double span=target-base;
   if(span<=0) return(1.0);
   double progress=(wBalance[w]-base)/span;
   return(progress>=g_taperThreshold? g_taperMult : 1.0);
  }

bool OpenVirtual(int w,int s,int dir,int leg,double entry,double stopDist)
  {
   int p=s*4 + (leg==1?2:0) + dir;
   if(pOpen[w][p]) return(false);

   double mult=TierMult(w)*TaperMult(w);
   double riskPct=g_baseRiskPct*mult;
   if(leg==1) riskPct*=g_orbScale;
   double riskCash=wBalance[w]*riskPct/100.0;
   if(riskCash<=0) return(false);

   // Python scales this signal to the remaining cap budget; it does not
   // reject a signal solely because its requested risk exceeds the cap.
   double openRisk=OpenRisk(w);
   double riskBudget=MathMax(0.0,g_aggRiskCapPct/100.0*wBalance[w]-openRisk);
   if(riskCash>riskBudget)
     {
      double requestedRisk=riskCash;
      riskCash=riskBudget;
      wRiskRej[w]++; // legacy CSV column counts scaled signals, not rejected signals
      PrintFormat("CAP_SCALE signal=%s w=%d sym=%d leg=%s dir=%d requested=%.2f accepted=%.2f open=%.2f cap=%.2f",
                  InpRunTag,w,s,leg==0?"XJN":"ORB",dir,requestedRisk,riskCash,openRisk,g_aggRiskCapPct/100.0*wBalance[w]);
     }
   if(riskCash<=0.0) { wRejected[w]++; return(false); }

   double lots=VolumeForRisk(s,riskCash,stopDist);
   if(lots<=0)
     {
      if(InpVerbose)
         PrintFormat("LOT_SKIP signal=%s w=%d sym=%s leg=%s dir=%d risk=%.2f stopDist=%.5f perLotRisk=%.4f step=%.2f min=%.2f perLotMargin=%.2f cap075=%.2f -> lots=0",
                     InpRunTag,w,g_sym[s],leg==0?"XJN":"ORB",dir,riskCash,stopDist,
                     stopDist*MoneyPerPrice(s),g_volStep[s],g_volMin[s],
                     PythonMarginPerLot(s,entry),g_aggRiskCapPct/100.0*wBalance[w]);
      wLotRej[w]++; wRejected[w]++; return(false);
     }

   // Python scales a candidate entry to the remaining 70%-used-margin
   // budget. Size remains floored to the broker volume step.
   double equityNow=WindowEquity(w);
   double perLotMargin=PythonMarginPerLot(s,entry);
   double desiredMargin=perLotMargin*lots;
   double usedMargin=UsedMargin(w);
   double marginBudget=MathMax(0.0,PRIME_MARGIN_CAP_PCT/100.0*MathMax(0.0,equityNow)-usedMargin);
   if(desiredMargin>marginBudget && desiredMargin>0.0)
     {
      double requestedLots=lots;
      lots=MathFloor((lots*marginBudget/desiredMargin)/g_volStep[s]+1e-9)*g_volStep[s];
      lots=NormalizeDouble(lots,2);
      riskCash*=lots/requestedLots;
      wMarginHits[w]++;
      if(InpVerbose)
         PrintFormat("MARGIN_CAP_SCALE signal=%s w=%d sym=%s leg=%s dir=%d perLotMargin=%.2f entry=%.3f equity=%.2f used=%.2f budget=%.2f lots=%.2f->%.2f step=%.2f min=%.2f%s",
                     InpRunTag,w,g_sym[s],leg==0?"XJN":"ORB",dir,perLotMargin,entry,equityNow,usedMargin,
                     marginBudget,requestedLots,lots,g_volStep[s],g_volMin[s],
                     (lots<g_volMin[s]?" REJECT_MIN_LOT":""));
      if(lots<g_volMin[s]) { wMarginRej[w]++; wRejected[w]++; return(false); }
     }

   double sp=(g_ask[s]-g_bid[s]);
   pOpen[w][p]=true; pLeg[w][p]=leg;
   pEntry[w][p]=entry;
   pSL[w][p]=(dir==0? entry-stopDist : entry+stopDist);
   pTP1[w][p]=(dir==0? entry+XJN_TP1_R*stopDist : entry-XJN_TP1_R*stopDist);
   pTP2[w][p]=(dir==0? entry+(leg==1?ORB_RR:XJN_TP2_R)*stopDist
                        : entry-(leg==1?ORB_RR:XJN_TP2_R)*stopDist);
   pLots[w][p]=lots; pRisk[w][p]=riskCash; pRemain[w][p]=1.0;
   pOpenTime[w][p]=g_srv; pSignalTime[w][p]=g_srv;
   pBeDone[w][p]=false; pTp1Done[w][p]=false;
   pSpreadCost[w][p]=sp*MoneyPerPrice(s)*lots;
   pCommission[w][p]=(s==2?0.0:COMMISSION_RT_FX_GOLD*lots);
   pRealizedNet[w][p]=0.0;
   wSpread[w]+=pSpreadCost[w][p];
   wTrades[w]++;
   wLastTradeOpen[w]=g_srv;
   if(wFirstTick[w]==0) wFirstTick[w]=g_srv;
   if(leg==0) wXjnDay[w][s]=wDayLabel[w];
   else
     {
      wOrbCount[w][s]++;
      if(dir==0) wOrbLong[w][s]=true; else wOrbShort[w][s]=true;
     }
   EqRow(w,g_srv,"entry",wBalance[w],WindowEquity(w),wEquityMin[w]);
   return(true);
  }

void CountActiveDay(int w)
  {
   int ph=wPhase[w];
   if(ph<1 || ph>2) return;
   if(wCountedDay[w][ph]!=wDayLabel[w])
     {
      wActiveDays[w][ph]++;
      wCountedDay[w][ph]=wDayLabel[w];
     }
  }

//+------------------------------------------------------------------+
//| per-tick window engine                                           |
//+------------------------------------------------------------------+
void ProcessWindow(int w)
  {
   if(!wActive[w] || wOutcome[w]!=0) return;

   if(g_srv>=wEnd[w]) { CloseWindow(w,"END_OF_WINDOW"); return; }

   if(wFirstTick[w]==0) wFirstTick[w]=g_srv;
   wLastTick[w]=g_srv;

   // Exact Python lock: 5% prior-day floor plus the profile's $5/$6 buffer.
   // Evaluate before booking exits at this same timestamp.
   double dailyFloor=wDayStartBal[w]*(1.0-DAILY_FLOOR_PCT/100.0);
   double bufferedLevel=dailyFloor+g_guardBuffer;
   EnforceModeledStopout(w);
   double preExitEquity=WindowEquity(w);
   if(preExitEquity<wEquityMin[w]) wEquityMin[w]=preExitEquity;
   if(preExitEquity<=STATIC_FLOOR) { FailWindow(w,"STATIC_FLOOR_1800"); return; }
   if(!wDayBlocked[w])
     {
      if(preExitEquity <= bufferedLevel)
        {
         wDayBlocked[w]=true; wGuardTrips[w]++;
         CloseAllAtBufferedGuard(w,bufferedLevel);
         if(wBalance[w]<=STATIC_FLOOR) { FailWindow(w,"STATIC_FLOOR_AFTER_BUFFERED_GUARD"); return; }
         EqRow(w,g_srv,"guard",wBalance[w],WindowEquity(w),wEquityMin[w]);
         return;
        }
     }

   // --- open position management (stops/targets first) ---
   for(int p=0;p<MAXPOS;p++)
     {
      if(!pOpen[w][p]) continue;
      int s=p/4, dir=p%2;
      double bid=g_bid[s], ask=g_ask[s];
      double stop=pSL[w][p], tp1=pTP1[w][p], tp2=pTP2[w][p];

      if(dir==0)
        {
         if(bid<=stop) { ClosePos(w,p,MathMin(stop,bid),"STOP",false,0); continue; }
         if(pLeg[w][p]==0 && !pTp1Done[w][p] && bid>=tp1)
           { ClosePos(w,p,tp1,"TP1_1R",true,0.5); pTp1Done[w][p]=true;
             pSL[w][p]=pEntry[w][p]+BE_BUF_R*(pEntry[w][p]-stop); continue; }
         if(tp2>0 && bid>=tp2) { ClosePos(w,p,tp2,"TP2",false,0); continue; }
        }
      else
        {
         if(ask>=stop) { ClosePos(w,p,MathMax(stop,ask),"STOP",false,0); continue; }
         if(pLeg[w][p]==0 && !pTp1Done[w][p] && ask<=tp1)
           { ClosePos(w,p,tp1,"TP1_1R",true,0.5); pTp1Done[w][p]=true;
             pSL[w][p]=pEntry[w][p]-BE_BUF_R*(stop-pEntry[w][p]); continue; }
         if(tp2>0 && ask<=tp2) { ClosePos(w,p,tp2,"TP2",false,0); continue; }
        }
     }

   // --- equity and rule checks -------------------------------------
   double eq=WindowEquity(w);
   if(eq<wEquityMin[w]) wEquityMin[w]=eq;

   if(eq<=STATIC_FLOOR) { FailWindow(w,"STATIC_FLOOR_1800"); return; }
   // Python's buffered lock precedes the official floor breach.
   if(!wDayBlocked[w] && eq<=bufferedLevel)
     {
      wDayBlocked[w]=true; wGuardTrips[w]++;
      CloseAllAtBufferedGuard(w,bufferedLevel);
      if(wBalance[w]<=STATIC_FLOOR) { FailWindow(w,"STATIC_FLOOR_AFTER_BUFFERED_GUARD"); return; }
      EqRow(w,g_srv,"guard",wBalance[w],WindowEquity(w),wEquityMin[w]);
     }
   eq=WindowEquity(w);
   if(eq<=dailyFloor) { FailWindow(w,"DAILY_FLOOR_5PCT"); return; }

   // Python books same-timestamp exits first, then locks the day when
   // realized plus floating P&L reaches the frozen $20 threshold.
   double dayPnl=wBalance[w]-wDayStartBal[w];
   for(int q=0;q<MAXPOS;q++) if(pOpen[w][q]) dayPnl+=PosPnL(w,q);
   if(!wDayBlocked[w] && g_dailyProfitLock>0.0 && dayPnl>=g_dailyProfitLock)
     {
      CloseAll(w,"DAILY_PROFIT_LOCK");
      wDayBlocked[w]=true;
      EqRow(w,g_srv,"profit_lock",wBalance[w],WindowEquity(w),wEquityMin[w]);
     }

   // inactivity
   if(wLastTradeOpen[w]>0 && (g_srv-wLastTradeOpen[w])>(datetime)(INACTIVITY_DAYS*86400))
     { FailWindow(w,"INACTIVITY_30D"); return; }

   // --- entries -----------------------------------------------------
   if(wDayBlocked[w] || wPendingReset[w]) return;
   if(g_srv>=wEnd[w]) return;

   // NY cutoff 16:30
   MqlDateTime nyd; TimeToStruct(g_ny,nyd);
   bool beforeCutoff=(nyd.hour<16 || (nyd.hour==16 && nyd.min<30));
   if(!beforeCutoff) return;

   for(int s=0;s<3;s++)
     {
      if(!g_symOk[s]) continue;
      if(g_prevRange[s]<=0) continue;

      bool xjnOpenToday=(wXjnDay[w][s]==wDayLabel[w]) || wXjnRejected[w][s];
      double rr=g_prevRange[s];

      // XJN: prior-day range breakout, 15% range stop
      if(!xjnOpenToday)
        {
         bool longSig=(g_ask[s]>g_prevHigh[s]);
         bool shortSig=(g_bid[s]<g_prevLow[s]);
         if(longSig && !pOpen[w][s*4] && !wXjnRejected[w][s])
           {
            double sd=XJN_STOP_FRAC*rr;
            if(sd>0)
              {
               if(StreakConsumesSignal(w,s)) wXjnRejected[w][s]=true;
               else if(OpenVirtual(w,s,0,0,g_ask[s],sd)) CountActiveDay(w);
               else wXjnRejected[w][s]=true;
              }
           }
         else if(shortSig && !pOpen[w][s*4+1] && !wXjnRejected[w][s])
           {
            double sd=XJN_STOP_FRAC*rr;
            if(sd>0)
              {
               if(StreakConsumesSignal(w,s)) wXjnRejected[w][s]=true;
               else if(OpenVirtual(w,s,1,0,g_bid[s],sd)) CountActiveDay(w);
               else wXjnRejected[w][s]=true;
              }
           }
        }

      // ORB: build range lazily once 00:00-02:00 UTC bars have closed
      if(g_useOrb && s<2 && !g_orbReady[s])
        {
         MqlDateTime ud; TimeToStruct(g_utc,ud);
         datetime dayStart=MkDate(ud.year,ud.mon,ud.day);
         datetime rangeEnd=dayStart+2*3600;
         if(g_utc>=rangeEnd)
           {
            // Build from exactly the 24 completed M5 bars in UTC [00:00,02:00).
            // M5 bars are stamped in server time, so convert the UTC window and
            // make the stop time exclusive; otherwise 02:00 is included (25 bars)
            // and the range never freezes.
            double hi=-DBL_MAX, lo=DBL_MAX;
            MqlRates r[];
            datetime aSrv=UtcToServer(dayStart), bSrv=UtcToServer(rangeEnd)-1;
            int copied=CopyRates(g_sym[s],PERIOD_M5,aSrv,bSrv,r);
            if(copied==ORB_BARS)
              {
               for(int i=0;i<copied;i++)
                 {
                  if(r[i].high>hi) hi=r[i].high;
                  if(r[i].low<lo) lo=r[i].low;
                 }
               if(hi>lo) { g_orbHigh[s]=hi; g_orbLow[s]=lo; g_orbReady[s]=true; }
              }
            else if(copied>0 && g_orbDay[s]!=ud.day_of_year)
              {
               g_orbDay[s]=ud.day_of_year;
               PrintFormat("ORB_RANGE_RETRY sym=%s w=%d utc=%s copied=%d want=%d",
                           g_sym[s],w,TimeToString(g_utc,TIME_DATE|TIME_SECONDS),copied,ORB_BARS);
              }
           }
        }
      if(g_useOrb && s<2 && g_orbReady[s] && g_orbHigh[s]>g_orbLow[s])
        {
         MqlDateTime ud; TimeToStruct(g_utc,ud);
         bool frozen=(ud.hour>2 || (ud.hour==2 && ud.min>=0)); // after 02:00 UTC
         // require at least 02:00 UTC (24 bars complete)
         frozen = (g_utc >= MkDate(ud.year,ud.mon,ud.day)+2*3600);
         if(frozen && wOrbCount[w][s]<ORB_MAX_TRADES)
           {
            double orr=g_orbHigh[s]-g_orbLow[s];
            if(g_ask[s]>g_orbHigh[s] && !wOrbLong[w][s] && !wOrbLongRejected[w][s] && !pOpen[w][s*4+2])
              { if(StreakConsumesSignal(w,s)) wOrbLongRejected[w][s]=true;
                else if(OpenVirtual(w,s,0,1,g_ask[s],ORB_STOP_FRAC*orr)) CountActiveDay(w);
                else wOrbLongRejected[w][s]=true; }
            else if(g_bid[s]<g_orbLow[s] && !wOrbShort[w][s] && !wOrbShortRejected[w][s] && !pOpen[w][s*4+3])
              { if(StreakConsumesSignal(w,s)) wOrbShortRejected[w][s]=true;
                else if(OpenVirtual(w,s,1,1,g_bid[s],ORB_STOP_FRAC*orr)) CountActiveDay(w);
                else wOrbShortRejected[w][s]=true; }
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| lifecycle                                                        |
//+------------------------------------------------------------------+
void SetProfile()
  {
   if(InpProfile==1)
     {
      g_profileName="Profile A"; g_candidateId="9cdf9311cf8a33";
      g_baseRiskPct=0.50; g_dynamicSizing=true; g_guardBuffer=6.0;
      g_taperThreshold=0.75; g_taperMult=0.75; g_lossStreakSkip=2;
      g_dailyProfitLock=InpDailyProfitLockUSD; g_aggRiskCapPct=AGG_RISK_CAP_PCT;
      g_useOrb=false; g_orbScale=0.0;
     }
   else if(InpProfile==2)
     {
      g_profileName="Profile B"; g_candidateId="d4d32d40be1f5b";
      g_baseRiskPct=0.50; g_dynamicSizing=true; g_guardBuffer=5.0;
      g_taperThreshold=0.50; g_taperMult=0.50; g_lossStreakSkip=3;
      g_dailyProfitLock=InpDailyProfitLockUSD; g_aggRiskCapPct=AGG_RISK_CAP_PCT;
      g_useOrb=true; g_orbScale=0.25;
     }
   else
     {
      g_profileName="Profile C"; g_candidateId="fa2b2339f0aa2d";
      g_baseRiskPct=0.625; g_dynamicSizing=false; g_guardBuffer=6.0;
      g_taperThreshold=0.50; g_taperMult=0.50; g_lossStreakSkip=3;
      g_dailyProfitLock=InpDailyProfitLockUSD; g_aggRiskCapPct=AGG_RISK_CAP_PCT;
      g_useOrb=true; g_orbScale=0.50;
     }
  }

#ifndef HP2K_NO_MAIN
int OnInit()
  {
   SetProfile();
   g_aggRiskCapPct=AGG_RISK_CAP_PCT;
   g_endExclusive=ParseDate(InpEndDate);
   if(g_endExclusive<=0) { Print("bad InpEndDate"); return(INIT_PARAMETERS_INCORRECT); }

   for(int s=0;s<3;s++)
     {
      g_symOk[s]=SymbolSelect(g_sym[s],true);
      double pt=SymbolInfoDouble(g_sym[s],SYMBOL_POINT);
      string desc=SymbolInfoString(g_sym[s],SYMBOL_DESCRIPTION);
      if(!g_symOk[s] || (pt<=0 && desc==""))
        { PrintFormat("symbol unavailable: %s",g_sym[s]); g_symOk[s]=false; continue; }
      g_tickSize[s]=SymbolInfoDouble(g_sym[s],SYMBOL_TRADE_TICK_SIZE);
      g_tickValue[s]=SymbolInfoDouble(g_sym[s],SYMBOL_TRADE_TICK_VALUE);
      g_volMin[s]=SymbolInfoDouble(g_sym[s],SYMBOL_VOLUME_MIN);
      g_volMax[s]=SymbolInfoDouble(g_sym[s],SYMBOL_VOLUME_MAX);
      g_volStep[s]=SymbolInfoDouble(g_sym[s],SYMBOL_VOLUME_STEP);
      g_swapLong[s]=SymbolInfoDouble(g_sym[s],SYMBOL_SWAP_LONG);
      g_swapShort[s]=SymbolInfoDouble(g_sym[s],SYMBOL_SWAP_SHORT);
      g_cacheDay[s]=-1; g_lastTick[s]=0; g_orbDay[s]=-1;
      PrintFormat("symbol ready: %s desc=%s tick=%.5f value=%.5f min=%.2f step=%.2f",
                  g_sym[s],desc,g_tickSize[s],g_tickValue[s],g_volMin[s],g_volStep[s]);
     }

   // OOS calendar (sorted, unique, only real labels)
   g_nDates=0;
   for(int i=0;i<MAXW;i++)
     {
      if(OOS_LABELS[i]=="") break;
      datetime d=ParseDate(OOS_LABELS[i]);
      if(d<=0) continue;
      if(AddMonths(d,2)>g_endExclusive && d>=g_endExclusive) continue;
      g_oos[g_nDates++]=d;
     }
   // insertion sort (the embedded list is already chronological)
   for(int i=1;i<g_nDates;i++)
     {
      datetime v=g_oos[i]; int j=i-1;
      while(j>=0 && g_oos[j]>v) { g_oos[j+1]=g_oos[j]; j--; }
      g_oos[j+1]=v;
     }
   int nUse=(InpMaxWindows>0 && InpMaxWindows<g_nDates ? InpMaxWindows : g_nDates);
   // Batch segmentation: a tester pass can evaluate a contiguous slice of the
   // chronological window list so the tick cache stays within available disk.
   g_winFrom=(InpWindowFrom>0 ? (InpWindowFrom<nUse ? InpWindowFrom : nUse) : 0);
   g_winTo  =(InpWindowTo  >0 ? (InpWindowTo  <nUse ? InpWindowTo   : nUse) : nUse);
   if(g_winTo<=g_winFrom)
     { PrintFormat("bad window range: from=%d to=%d of %d",g_winFrom,g_winTo,nUse); return(INIT_PARAMETERS_INCORRECT); }
   for(int i=0;i<MAXW;i++)
     {
      wStarted[i]=false; wActive[i]=false; wClosed[i]=false; wOutcome[i]=0;
      wFail[i]=""; wTrades[i]=0; wRejected[i]=0; wRiskRej[i]=0; wLotRej[i]=0;
      wMarginRej[i]=0; wStopouts[i]=0; wGuardTrips[i]=0; wMarginHits[i]=0;
      wComm[i]=0; wSwap[i]=0; wSpread[i]=0; wEquityMin[i]=1e12;
      wDayBlocked[i]=false; wPendingReset[i]=false;
      wLastTradeOpen[i]=0; wP1Pass[i]=0; wP2Pass[i]=0;
      wActiveDays[i][1]=0; wActiveDays[i][2]=0; wCountedDay[i][1]=-1; wCountedDay[i][2]=-1;
      wFirstTick[i]=0; wLastTick[i]=0;
      for(int s=0;s<3;s++)
        {       wXjnDay[i][s]=-1; wOrbCount[i][s]=0; wOrbLong[i][s]=false; wOrbShort[i][s]=false; wLossStreak[i][s]=0; wStreakLogged[i][s]=-1;
      wXjnRejected[i][s]=false; wOrbLongRejected[i][s]=false; wOrbShortRejected[i][s]=false; }
      for(int p=0;p<MAXPOS;p++) { pOpen[i][p]=false; pRemain[i][p]=0; pBeDone[i][p]=false; pTp1Done[i][p]=false; }
      if(i<nUse)
        {
         wStart[i]=g_oos[i];
         datetime e=AddMonths(g_oos[i],2);
         wEnd[i]=(e<g_endExclusive? e : g_endExclusive);
         wPhase[i]=1; wBalance[i]=RESET_BALANCE; wDayStartBal[i]=RESET_BALANCE;
         wDayLabel[i]=0;
        }
     }
   g_nDates=nUse;

   g_fWin=FileOpen(StringFormat("hp_%s_window_results.csv",InpRunTag),FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
   g_fTrd=FileOpen(StringFormat("hp_%s_trade_ledger.csv",InpRunTag),FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
   g_fEq =FileOpen(StringFormat("hp_%s_equity_curve.csv",InpRunTag),FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
   if(g_fWin==INVALID_HANDLE || g_fTrd==INVALID_HANDLE || g_fEq==INVALID_HANDLE)
     { Print("cannot open output CSVs"); return(INIT_FAILED); }
   FileWriteString(g_fWin,"run_tag,window,start_label,profile,candidate_id,requested_start,requested_end,first_tick,last_tick,outcome,phase_reached,phase1_pass,phase2_pass,days_to_pass,balance_end,equity_end,min_equity,fail_reason,trades,active_days_p1,active_days_p2,rejected,stopouts,commission,swap,spread_cost,guard_trips,risk_cap_scaled_signals,lot_rejections,margin_rejections,margin_cap_hits\r\n");
   FileWriteString(g_fTrd,"run_tag,window,start_label,profile,symbol_index,direction,leg,signal_time_utc,trigger_time_utc,exit_time_utc,entry_price,exit_price,stop_price,target_price,lots,planned_risk,realized_risk,gross_pnl,net_pnl,spread_cost,commission,swap,exit_reason,phase\r\n");
   FileWriteString(g_fEq,"run_tag,window,start_label,kind,time,balance,equity,min_equity,day_dd_pct\r\n");

   PrintFormat("%s %s: %d windows, end exclusive %s, symbols=%d/%d",
               g_profileName,g_candidateId,g_nDates,TimeToString(g_endExclusive),
               (int)g_symOk[0]+(int)g_symOk[1]+(int)g_symOk[2],3);
   g_prevLabelGlobal=0;
   g_ticks=0; g_tickEvents=0; g_nextStart=0;
   if(g_winFrom>0)
      PrintFormat("batch segment: windows [%d,%d) of %d; earlier windows skipped",g_winFrom,g_winTo,nUse);
   return(INIT_SUCCEEDED);
  }

void OnTick()
  {
   g_ticks++;
   g_srv=TimeCurrent();
   g_utc=ServerToUtc(g_srv);
   g_ny=UtcToNy(g_utc);
   g_nyLabel=NyLabel(g_ny);

   // broker-day rollover: flatten open positions (EOD) using last prices,
   // then refresh market cache and daily state. Detected before sampling so
   // g_bid/g_ask still hold the previous (broker-day) close.
   if(g_prevLabelGlobal!=0 && g_nyLabel!=g_prevLabelGlobal)
     {
      for(int w=0;w<g_nDates;w++)
        {
         if(!wStarted[w] || wClosed[w]) continue;
         if(!wDayBlocked[w])
           {
            CloseAll(w,"EOD_FLATTEN");
           }
        }
      // Python evaluates phase objectives after the completed broker day;
      // phase 2 begins at this next eligible broker-day boundary.
      for(int w=0;w<g_nDates;w++)
        {
         if(!wActive[w] || wClosed[w]) continue;
         if(wPhase[w]==1 && wBalance[w]>=PHASE1_TARGET && wActiveDays[w][1]>=MIN_ACTIVE_DAYS)
           { wPendingReset[w]=true; wP1Pass[w]=g_srv; }
         else if(wPhase[w]==2 && wBalance[w]>=PHASE2_TARGET && wActiveDays[w][2]>=MIN_ACTIVE_DAYS)
           { PassWindow(w); }
        }
      g_prevLabelGlobal=g_nyLabel;
      RefreshCache(g_nyLabel);
      for(int w=0;w<g_nDates;w++)
        {
         if(!wStarted[w] || wClosed[w]) continue;
         wDayLabel[w]=g_nyLabel;
         wDayBlocked[w]=false;
         // reset daily ORB/XJN attempt flags
         for(int s=0;s<3;s++)
           {
            wXjnRejected[w][s]=false;
            wOrbLongRejected[w][s]=false;
            wOrbShortRejected[w][s]=false;
            wOrbLong[w][s]=false;
            wOrbShort[w][s]=false;
            wOrbCount[w][s]=0;
            wXjnDay[w][s]=-1;
            wStreakLogged[w][s]=-1;
            // Python parity: the consecutive-loss streak is NOT cleared at the
            // broker-day boundary. It resets only on a non-loss close or when
            // the next valid signal is consumed (StreakConsumesSignal).
           }
         if(wPendingReset[w])
           {
            wBalance[w]=RESET_BALANCE; wPhase[w]=2; wActiveDays[w][2]=0;
            wPendingReset[w]=false; wEquityMin[w]=RESET_BALANCE;
            EqRow(w,g_srv,"phase2_reset",wBalance[w],wBalance[w],wBalance[w]);
           }
         // On Phase-2 transition the new broker-day start is the reset $2,000.
         wDayStartBal[w]=wBalance[w];
        }
     }
   if(g_prevLabelGlobal==0) g_prevLabelGlobal=g_nyLabel;
   else if(g_nyLabel!=g_prevLabelGlobal) g_prevLabelGlobal=g_nyLabel;

   // sample every symbol on every event
   for(int s=0;s<3;s++)
     {
      if(!g_symOk[s]) continue;
      MqlTick t;
      if(SymbolInfoTick(g_sym[s],t))
        {
         if(t.time!=g_lastTick[s])
           { g_lastTick[s]=t.time; g_bid[s]=t.bid; g_ask[s]=t.ask; g_tickEvents++; }
        }
     }

   // refresh cache on first tick if needed
   if(g_cacheDay[0]<0) RefreshCache(g_nyLabel);

   // activate due windows
       while(g_nextStart<g_winTo && wStart[g_nextStart]<=g_srv)
     {
      int w=g_nextStart++;
      if(w<g_winFrom) continue;   // not part of this batch segment
      wStarted[w]=true;
      if(g_srv>=wEnd[w]) { wOutcome[w]=3; wFail[w]="NO_OBSERVATION"; wClosed[w]=true; WindowRow(w); continue; }
      wActive[w]=true;
      wDayLabel[w]=g_nyLabel;
      wBalance[w]=RESET_BALANCE; wDayStartBal[w]=RESET_BALANCE;
      wEquityMin[w]=RESET_BALANCE; wLastTradeOpen[w]=g_srv;
      if(InpVerbose) PrintFormat("window %d (%s) activated at %s",w,OOS_LABELS[w],TimeToString(g_srv));
     }

   // engine
   for(int w=g_winFrom;w<g_nextStart;w++)
     {
      if(!wActive[w]) continue;
      ProcessWindow(w);
     }

   // periodic flush disabled
   // if((g_ticks & 0xFFFFF)==0)
   //   {
   //    FileFlush(g_fWin); FileFlush(g_fTrd); FileFlush(g_fEq);
   //   }
  }

void OnDeinit(const int reason)
  {
   PrintFormat("OnDeinit: reason=%d g_fWin=%d g_winFrom=%d g_winTo=%d",reason,(int)g_fWin,g_winFrom,g_winTo);
   for(int w=g_winFrom;w<g_nDates && w<g_winTo;w++)
     {
      PrintFormat("  w=%d started=%d closed=%d",w,(int)wStarted[w],(int)wClosed[w]);
      if(!wStarted[w] || wClosed[w]) continue;
      wActive[w]=false;
      CloseWindow(w,"TEST_END");
     }
   PrintFormat("%s summary: ticks=%I64d window_events=%d windows=%d",
               g_profileName,g_ticks,(int)g_tickEvents,g_nDates);
   if(g_fWin!=INVALID_HANDLE) { FileFlush(g_fWin); FileClose(g_fWin); }
   if(g_fTrd!=INVALID_HANDLE) { FileFlush(g_fTrd); FileClose(g_fTrd); }
   if(g_fEq!=INVALID_HANDLE)  { FileFlush(g_fEq);  FileClose(g_fEq); }
  }
#endif // HP2K_NO_MAIN
//+------------------------------------------------------------------+
