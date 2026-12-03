//+------------------------------------------------------------------+
//| HolaPrime_BarExport.mq5                                          |
//| Read-only data export for the strategy tester.                   |
//| Exports M5 and M1 bars (OHLC + tick volume + spread) month by     |
//| month as simulated time advances, into Common\Files. No orders.   |
//+------------------------------------------------------------------+
#property strict

input string InpSymbol = "EURUSD";
input string InpFrom   = "2024.11.01";
input string InpTo     = "2026.12.01";
input bool   InpM1     = true;

datetime g_from = 0, g_to = 0, g_prev = 0, g_next = 0;
int      g_h5 = INVALID_HANDLE, g_h1 = INVALID_HANDLE;
int      g_dg = 5;
long     g_n5 = 0, g_n1 = 0;
int      g_chunks = 0;

datetime NextMonthStart(datetime t)
  {
   MqlDateTime dt;
   TimeToStruct(t, dt);
   dt.day = 1; dt.hour = 0; dt.min = 0; dt.sec = 0;
   dt.mon += 1;
   if(dt.mon > 12) { dt.mon = 1; dt.year += 1; }
   return(StructToTime(dt));
  }

int OnInit()
  {
   SymbolSelect(InpSymbol, true);
   g_from = StringToTime(InpFrom);
   g_to   = StringToTime(InpTo);
   g_dg   = (int)SymbolInfoInteger(InpSymbol, SYMBOL_DIGITS);
   if(g_dg < 0) g_dg = 5;
   if(g_dg > 10) g_dg = 10;
   if(g_from <= 0 || g_to <= g_from)
     {
      PrintFormat("EXPORT ERROR bad dates from='%s' to='%s'", InpFrom, InpTo);
      return(INIT_FAILED);
     }
   g_h5 = FileOpen(StringFormat("bars_%s_m5.csv", InpSymbol),
                   FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
   if(g_h5 == INVALID_HANDLE)
     {
      PrintFormat("EXPORT ERROR cannot open m5 csv err=%d", GetLastError());
      return(INIT_FAILED);
     }
   FileWriteString(g_h5, "time,open,high,low,close,tickvol,spread\r\n");
   if(InpM1)
     {
      g_h1 = FileOpen(StringFormat("bars_%s_m1.csv", InpSymbol),
                      FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
      if(g_h1 == INVALID_HANDLE)
        {
         PrintFormat("EXPORT ERROR cannot open m1 csv err=%d", GetLastError());
         return(INIT_FAILED);
        }
      FileWriteString(g_h1, "time,open,high,low,close,tickvol,spread\r\n");
     }
   g_prev = g_from;
   g_next = NextMonthStart(g_from);
   PrintFormat("EXPORT INIT sym=%s from=%s to=%s m1=%d digits=%d",
               InpSymbol, TimeToString(g_from, TIME_DATE|TIME_MINUTES),
               TimeToString(g_to, TIME_DATE|TIME_MINUTES), (int)InpM1, g_dg);
   return(INIT_SUCCEEDED);
  }

long Dump(int h, ENUM_TIMEFRAMES tf, datetime a, datetime b)
  {
   MqlRates r[];
   int n = CopyRates(InpSymbol, tf, a, b, r);
   if(n <= 0)
     {
      PrintFormat("EXPORT GAP sym=%s tf=%s from=%s to=%s err=%d",
                  InpSymbol, EnumToString(tf), TimeToString(a, TIME_DATE|TIME_MINUTES),
                  TimeToString(b, TIME_DATE|TIME_MINUTES), GetLastError());
      return(0);
     }
   for(int i = 0; i < n; i++)
      FileWriteString(h, StringFormat("%I64d,%s,%s,%s,%s,%I64d,%d\r\n",
                                      (long)r[i].time,
                                      DoubleToString(r[i].open,  g_dg),
                                      DoubleToString(r[i].high,  g_dg),
                                      DoubleToString(r[i].low,   g_dg),
                                      DoubleToString(r[i].close, g_dg),
                                      (long)r[i].tick_volume,
                                      (int)r[i].spread));
   return(n);
  }

void ExportChunk(datetime a, datetime b)
  {
   long n5 = Dump(g_h5, PERIOD_M5, a, b);
   long n1 = 0;
   if(g_h1 != INVALID_HANDLE) n1 = Dump(g_h1, PERIOD_M1, a, b);
   g_n5 += n5;
   g_n1 += n1;
   g_chunks++;
   PrintFormat("EXPORT CHUNK sym=%s %s..%s m5=%I64d m1=%I64d",
               InpSymbol, TimeToString(a, TIME_DATE|TIME_MINUTES),
               TimeToString(b, TIME_DATE|TIME_MINUTES), n5, n1);
  }

void OnTick()
  {
   datetime now = TimeCurrent();
   while(g_next <= now && g_prev < g_to)
     {
      ExportChunk(g_prev, g_next);
      g_prev = g_next;
      g_next = NextMonthStart(g_prev);
     }
  }

void OnDeinit(const int reason)
  {
   if(g_prev < g_to && TimeCurrent() > g_prev)
     {
      datetime end = g_to;
      ExportChunk(g_prev, end);
      g_prev = end;
     }
   if(g_h5 != INVALID_HANDLE) FileClose(g_h5);
   if(g_h1 != INVALID_HANDLE) FileClose(g_h1);
   PrintFormat("EXPORT DONE sym=%s m5=%I64d m1=%I64d chunks=%d until=%s",
               InpSymbol, g_n5, g_n1, g_chunks,
               TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES));
  }
//+------------------------------------------------------------------+
