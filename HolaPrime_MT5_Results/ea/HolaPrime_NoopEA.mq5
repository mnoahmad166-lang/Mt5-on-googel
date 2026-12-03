//+------------------------------------------------------------------+
//| HolaPrime_NoopEA.mq5                                             |
//| Data-coverage probe: does nothing but time the real-tick stream  |
//| and print coverage evidence into the tester log.                 |
//+------------------------------------------------------------------+
#property strict
#property version "1.00"

datetime g_first=0;
long     g_ticks=0;

int OnInit()
  {
   PrintFormat("NOOP start: tester=%d from=%s gmt=%s",
               (int)MQLInfoInteger(MQL_TESTER),
               TimeToString(TimeCurrent(),TIME_DATE|TIME_MINUTES),
               TimeToString(TimeGMT(),TIME_DATE|TIME_MINUTES));
   return(INIT_SUCCEEDED);
  }

void OnTick()
  {
   if(g_first==0) g_first=TimeCurrent();
   g_ticks++;
  }

void OnDeinit(const int reason)
  {
   PrintFormat("NOOP end: reason=%d first=%s last=%s ticks=%I64d",
               reason,
               TimeToString(g_first,TIME_DATE|TIME_MINUTES),
               TimeToString(TimeCurrent(),TIME_DATE|TIME_MINUTES),
               g_ticks);
  }
//+------------------------------------------------------------------+
