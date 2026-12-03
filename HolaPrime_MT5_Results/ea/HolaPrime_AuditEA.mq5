//+------------------------------------------------------------------+
//| HolaPrime_AuditEA.mq5  (v2)                                      |
//| Phase-1 audit: symbol inventory, M1/tick coverage, server clock. |
//+------------------------------------------------------------------+
#property strict
#property version   "2.00"
#property description "Sanitized symbol/spec/coverage/clock audit"

input string InpOutFile   = "hp_audit.json";
input string InpSymbols   = "XAUUSD,USDJPY";
input string InpRangeFrom = "2024.12.25";
input string InpRangeTo   = "2026.08.18";

datetime g_probe_from, g_probe_to;
bool     g_done = false;

string Js(string s)
  { StringReplace(s,"\\","\\\\"); StringReplace(s,"\"","\\\""); return("\""+s+"\""); }
string JsTime(datetime t) { if(t<=0) return("null"); return("\""+TimeToString(t,TIME_DATE|TIME_MINUTES)+"\""); }
string Dbl(double v,int dg=5) { if(!MathIsValidNumber(v)) return("null"); return(DoubleToString(v,dg)); }

datetime D(string s)
  {
   string p[];
   if(StringSplit(s,'.',p)<3) return(0);
   MqlDateTime dt;
   dt.year=(int)StringToInteger(p[0]); dt.mon=(int)StringToInteger(p[1]); dt.day=(int)StringToInteger(p[2]);
   dt.hour=0; dt.min=0; dt.sec=0; dt.day_of_week=0; dt.day_of_year=0;
   return(StructToTime(dt));
  }

string SessionText(const string sym,bool quote)
  {
   datetime f=0,t=0; string out="";
   for(int d=0;d<7;d++)
     {
      int cnt=0;
      for(int i=0;i<4;i++)
        {
         bool ok=(quote ? SymbolInfoSessionQuote(sym,(ENUM_DAY_OF_WEEK)d,i,f,t)
                        : SymbolInfoSessionTrade(sym,(ENUM_DAY_OF_WEEK)d,i,f,t));
         if(!ok) continue;
         if(cnt>0) out+=",";
         out+=StringFormat("d%d:%02d:%02d-%02d:%02d",d,(int)(f/3600),(int)((f%3600)/60),(int)(t/3600),(int)((t%3600)/60));
         cnt++;
        }
     }
   return(out);
  }

//--- monthly coverage of M1 bars over the requested range ----------
string CoverageMonthly(const string sym)
  {
   string out="";
   int y0=2025, m0=1;
   for(int k=0;k<21;k++)
     {
      int yy=y0+(m0-1+k)/12, mm=1+((m0-1+k)%12);
      datetime a=0,b=0; MqlDateTime dt;
      dt.year=yy; dt.mon=mm; dt.day=1; dt.hour=0; dt.min=0; dt.sec=0; dt.day_of_week=0; dt.day_of_year=0;
      a=StructToTime(dt);
      dt.mon=mm+1; dt.day=1;
      if(dt.mon>12) { dt.mon=1; dt.year=yy+1; }
      b=StructToTime(dt)-1;
      if(a>g_probe_to) break;
      if(a<g_probe_from) a=g_probe_from;
      MqlRates r[];
      int n=CopyRates(sym,PERIOD_M1,a,b,r);
      datetime f=(n>0? r[0].time:0), l=(n>0? r[n-1].time:0);
      if(out!="") out+=",";
      out+="{\"month\":\""+StringFormat("%04d-%02d",yy,mm)+"\",\"m1_bars\":"+IntegerToString(n>0?n:0)
          +",\"first\":"+JsTime(f)+",\"last\":"+JsTime(l)+"}";
     }
   return(out);
  }

//--- weekly first/last bar (verifies the server<->NY clock anchor) --
string WeeklyOpens(const string sym)
  {
   string out="";
   // sample every 4th week from 2025-01 to 2026-08
   for(int w=0;w<20;w++)
     {
      datetime a=D("2025.01.01")+(datetime)(w*28*86400);
      if(a>g_probe_to) break;
      datetime b=a+ (datetime)(3*86400);
      MqlRates r[];
      int n=CopyRates(sym,PERIOD_M1,a,b,r);
      if(n<=0) continue;
      if(out!="") out+=",";
      out+="{\"week_start\":"+JsTime(a)+",\"first_bar\":"+JsTime(r[0].time)+",\"last_bar\":"+JsTime(r[n-1].time)+",\"m1_bars\":"+IntegerToString(n)+"}";
     }
   return(out);
  }

string SymBlock(const string name)
  {
   SymbolSelect(name,true);
   if(SymbolInfoString(name,SYMBOL_DESCRIPTION)=="" && SymbolInfoDouble(name,SYMBOL_POINT)<=0)
      return("    "+Js(name)+": {\"available\": false}");

   string o="    "+Js(name)+": {\n"
     +"      \"available\": true,\n"
     +"      \"description\": "+Js(SymbolInfoString(name,SYMBOL_DESCRIPTION))+",\n"
     +"      \"path\": "+Js(SymbolInfoString(name,SYMBOL_PATH))+",\n"
     +"      \"digits\": "+IntegerToString((int)SymbolInfoInteger(name,SYMBOL_DIGITS))+",\n"
     +"      \"point\": "+Dbl(SymbolInfoDouble(name,SYMBOL_POINT),8)+",\n"
     +"      \"tick_size\": "+Dbl(SymbolInfoDouble(name,SYMBOL_TRADE_TICK_SIZE),8)+",\n"
     +"      \"tick_value\": "+Dbl(SymbolInfoDouble(name,SYMBOL_TRADE_TICK_VALUE),6)+",\n"
     +"      \"contract_size\": "+Dbl(SymbolInfoDouble(name,SYMBOL_TRADE_CONTRACT_SIZE),4)+",\n"
     +"      \"volume_min\": "+Dbl(SymbolInfoDouble(name,SYMBOL_VOLUME_MIN),4)+",\n"
     +"      \"volume_max\": "+Dbl(SymbolInfoDouble(name,SYMBOL_VOLUME_MAX),4)+",\n"
     +"      \"volume_step\": "+Dbl(SymbolInfoDouble(name,SYMBOL_VOLUME_STEP),4)+",\n"
     +"      \"margin_initial\": "+Dbl(SymbolInfoDouble(name,SYMBOL_MARGIN_INITIAL),4)+",\n"
     +"      \"swap_long\": "+Dbl(SymbolInfoDouble(name,SYMBOL_SWAP_LONG),6)+",\n"
     +"      \"swap_short\": "+Dbl(SymbolInfoDouble(name,SYMBOL_SWAP_SHORT),6)+",\n"
     +"      \"swap_mode\": "+IntegerToString((int)SymbolInfoInteger(name,SYMBOL_SWAP_MODE))+",\n"
     +"      \"spread_points\": "+IntegerToString((int)SymbolInfoInteger(name,SYMBOL_SPREAD))+",\n"
     +"      \"spread_float\": "+IntegerToString((int)SymbolInfoInteger(name,SYMBOL_SPREAD_FLOAT))+",\n"
     +"      \"stops_level\": "+IntegerToString((int)SymbolInfoInteger(name,SYMBOL_TRADE_STOPS_LEVEL))+",\n"
     +"      \"freeze_level\": "+IntegerToString((int)SymbolInfoInteger(name,SYMBOL_TRADE_FREEZE_LEVEL))+",\n"
     +"      \"exec_mode\": "+IntegerToString((int)SymbolInfoInteger(name,SYMBOL_TRADE_EXEMODE))+",\n"
     +"      \"sessions_quote\": "+Js(SessionText(name,true))+",\n"
     +"      \"sessions_trade\": "+Js(SessionText(name,false))+",\n"
     +"      \"m1_monthly\": ["+CoverageMonthly(name)+"],\n"
     +"      \"weekly_first_bar\": ["+WeeklyOpens(name)+"]\n"
     +"    }";
   return(o);
  }

void DoAudit()
  {
   int h=FileOpen(InpOutFile,FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON);
   if(h==INVALID_HANDLE) { PrintFormat("audit: cannot open %s err=%d",InpOutFile,GetLastError()); return; }

   string js="{\n";
   js+="  \"schema\": \"holaprime-audit-v2\",\n";
   js+="  \"probe_range\": {\"from\": "+JsTime(g_probe_from)+", \"to\": "+JsTime(g_probe_to)+"},\n";
   js+="  \"tester_clock_at_first_tick\": "+JsTime(TimeCurrent())+",\n";
   js+="  \"tester_timegmt_at_first_tick\": "+JsTime(TimeGMT())+",\n";
   js+="  \"terminal_build\": "+IntegerToString((int)TerminalInfoInteger(TERMINAL_BUILD))+",\n";
   js+="  \"terminal_company\": "+Js(TerminalInfoString(TERMINAL_COMPANY))+",\n";
   js+="  \"account_currency\": "+Js(AccountInfoString(ACCOUNT_CURRENCY))+",\n";
   js+="  \"tester_leverage\": "+IntegerToString((int)AccountInfoInteger(ACCOUNT_LEVERAGE))+",\n";
   js+="  \"tester_margin_call\": "+Dbl(AccountInfoDouble(ACCOUNT_MARGIN_SO_CALL),2)+",\n";
   js+="  \"tester_margin_stopout\": "+Dbl(AccountInfoDouble(ACCOUNT_MARGIN_SO_SO),2)+",\n";

   // full symbol inventory of the server
   int tot=SymbolsTotal(false);
   string inv="";
   for(int i=0;i<tot;i++)
     {
      string nm=SymbolName(i,false);
      if(inv!="") inv+=",";
      inv+=Js(nm);
     }
   js+="  \"server_symbol_count\": "+IntegerToString(tot)+",\n";
   js+="  \"server_symbols\": ["+inv+"],\n";

   string body="";
   string parts[];
   int n=StringSplit(InpSymbols,',',parts);
   for(int i=0;i<n;i++)
     {
      string s=parts[i]; StringTrimLeft(s); StringTrimRight(s);
      if(s=="") continue;
      if(body!="") body+=",\n";
      body+=SymBlock(s);
     }
   js+="  \"symbols\": {\n"+body+"\n  }\n}\n";
   FileWriteString(h,js);
   FileClose(h);
   Print("AUDIT written: ",InpOutFile," symbols_total=",tot);
   g_done=true;
  }

int OnInit()
  {
   g_probe_from=D(InpRangeFrom);
   g_probe_to=D(InpRangeTo);
   return(INIT_SUCCEEDED);
  }

void OnTick()
  {
   if(!g_done)
     {
      DoAudit();
      ExpertRemove();
     }
  }
//+------------------------------------------------------------------+
