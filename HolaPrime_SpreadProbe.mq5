//+------------------------------------------------------------------+
//| HolaPrime_SpreadProbe.mq5                                        |
//| Read-only: prints current spread/tick/contract for a symbol list. |
//+------------------------------------------------------------------+
#property strict

int OnInit()
  {
   string syms[] = {"EURUSD","GBPUSD","USDJPY","XAUUSD","NASUSD","U30USD"};
   int pf = FileOpen("spread_probe.csv", FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
   if(pf != INVALID_HANDLE)
      FileWriteString(pf, "symbol,spread_points,point,tick,bid,ask,contract,digits,server_time\r\n");
   for(int i = 0; i < ArraySize(syms); i++)
     {
      SymbolSelect(syms[i], true);
      double tick  = SymbolInfoDouble(syms[i], SYMBOL_TRADE_TICK_SIZE);
      double point = SymbolInfoDouble(syms[i], SYMBOL_POINT);
      long   spr   = SymbolInfoInteger(syms[i], SYMBOL_SPREAD);
      double ask   = SymbolInfoDouble(syms[i], SYMBOL_ASK);
      double bid   = SymbolInfoDouble(syms[i], SYMBOL_BID);
      double contr = SymbolInfoDouble(syms[i], SYMBOL_TRADE_CONTRACT_SIZE);
      if(pf != INVALID_HANDLE)
         FileWriteString(pf, StringFormat("%s,%I64d,%.10f,%.10f,%.5f,%.5f,%.0f,%d,%s\r\n",
                        syms[i], spr, point, tick, bid, ask, contr,
                        (int)SymbolInfoInteger(syms[i], SYMBOL_DIGITS),
                        TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS)));
      PrintFormat("SPREAD %s spread_points=%I64d point=%.10f tick=%.10f bid=%.5f ask=%.5f contract=%.0f digits=%d",
                  syms[i], spr, point, tick, bid, ask, contr,
                  (int)SymbolInfoInteger(syms[i], SYMBOL_DIGITS));
     }
   if(pf != INVALID_HANDLE) FileClose(pf);
   PrintFormat("SPREADPROBE server_time=%s", TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS));
   return(INIT_SUCCEEDED);
  }

void OnTick()
  {
   ExpertRemove();
  }
//+------------------------------------------------------------------+
