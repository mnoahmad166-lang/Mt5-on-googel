//+------------------------------------------------------------------+
//| HolaPrime_SymbolProbe.mq5                                        |
//| Read-only symbol coverage probe for HolaPrime-Server1.            |
//| Prints specs, M5 history depth and tick-archive presence for a    |
//| fixed candidate list, plus the full server symbol list.           |
//| Places no orders. Tester only.                                    |
//+------------------------------------------------------------------+
#property strict
#property version   "1.00"
#property description "Read-only symbol/spec/history probe"

bool g_done = false;

void Probe(const string s)
  {
   if(!SymbolSelect(s, true))
     {
      PrintFormat("PROBE sym=%-8s ok=0 EXISTS=no", s);
      return;
     }
   string desc  = SymbolInfoString(s, SYMBOL_DESCRIPTION);
   long   digs  = SymbolInfoInteger(s, SYMBOL_DIGITS);
   double tick  = SymbolInfoDouble(s, SYMBOL_TRADE_TICK_SIZE);
   double tval  = SymbolInfoDouble(s, SYMBOL_TRADE_TICK_VALUE);
   double ctr   = SymbolInfoDouble(s, SYMBOL_TRADE_CONTRACT_SIZE);
   long   sprd  = SymbolInfoInteger(s, SYMBOL_SPREAD);
   long   stops = SymbolInfoInteger(s, SYMBOL_TRADE_STOPS_LEVEL);
   double vmin  = SymbolInfoDouble(s, SYMBOL_VOLUME_MIN);
   double vstep = SymbolInfoDouble(s, SYMBOL_VOLUME_STEP);

   MqlRates r[];
   int nb = CopyRates(s, PERIOD_M5, D'2025.01.01', D'2025.07.01', r);

   MqlTick t[];
   int nt = CopyTicksRange(s, t, COPY_TICKS_ALL,
                           (long)StringToTime("2025.04.01"),
                           (long)StringToTime("2025.04.08"));

   PrintFormat("PROBE sym=%-8s ok=1 desc=%s dig=%d tick=%.5f tval=%.5f ctr=%.2f spr=%d stops=%d vmin=%.2f vstep=%.2f barsM5=%d ticks=%d",
               s, desc, (int)digs, tick, tval, ctr, (int)sprd, (int)stops, vmin, vstep, nb, nt);
  }

int OnInit() { return(INIT_SUCCEEDED); }

void OnTick()
  {
   if(g_done) return;
   if(TimeCurrent() < D'2025.03.06') return;
   g_done = true;

   string cands[] = {"XAUUSD","XAGUSD","USDJPY","EURUSD","GBPUSD","AUDUSD",
                     "USDCAD","USDCHF","NASUSD","US30","US500","USOIL",
                     "UK100","GER40","BTCUSD","AUDJPY","EURJPY"};
   int n = ArraySize(cands);
   for(int i = 0; i < n; i++)
      Probe(cands[i]);

   int total = SymbolsTotal(false);
   PrintFormat("PROBE total_symbols=%d", total);
   string all = "";
   for(int i = 0; i < total; i++)
      all += SymbolName(i, false) + (i + 1 < total ? "," : "");
   PrintFormat("PROBE SYMLIST %s", all);
  }

void OnDeinit(const int reason) { }
//+------------------------------------------------------------------+
