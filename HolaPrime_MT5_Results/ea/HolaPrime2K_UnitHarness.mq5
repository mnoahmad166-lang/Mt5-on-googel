//+------------------------------------------------------------------+
//| HolaPrime2K_UnitHarness.mq5                                       |
//| Deterministic unit validation for the HolaPrime2K_PortfolioEA_    |
//| Exact account rules. NOT historical evidence: it sets synthetic    |
//| window state and calls the SAME functions as the parity EA.        |
//+------------------------------------------------------------------+
#property strict
#property version "1.00"
#property description "Unit harness for HolaPrime2K_PortfolioEA_Exact rules"

#define HP2K_NO_MAIN
#include "HolaPrime2K_PortfolioEA_Exact.mq5"

bool g_done=false;
int  g_pass=0, g_fail=0;

void Chk(const string name,bool ok,const string detail)
  {
   if(ok) { g_pass++; PrintFormat("HARNESS PASS %-26s %s",name,detail); }
   else   { g_fail++; PrintFormat("HARNESS FAIL %-26s %s",name,detail); }
  }

void InitSymbols()
  {
   for(int s=0;s<3;s++)
     {
      g_symOk[s]=SymbolSelect(g_sym[s],true);
      g_tickSize[s]=SymbolInfoDouble(g_sym[s],SYMBOL_TRADE_TICK_SIZE);
      g_tickValue[s]=SymbolInfoDouble(g_sym[s],SYMBOL_TRADE_TICK_VALUE);
      g_volMin[s]=SymbolInfoDouble(g_sym[s],SYMBOL_VOLUME_MIN);
      g_volMax[s]=SymbolInfoDouble(g_sym[s],SYMBOL_VOLUME_MAX);
      g_volStep[s]=SymbolInfoDouble(g_sym[s],SYMBOL_VOLUME_STEP);
      g_cacheDay[s]=-1; g_lastTick[s]=0; g_orbDay[s]=-1;
      PrintFormat("HARNESS sym %s ok=%d tick=%.5f value=%.5f min=%.2f step=%.2f",
                  g_sym[s],(int)g_symOk[s],g_tickSize[s],g_tickValue[s],g_volMin[s],g_volStep[s]);
     }
  }

void ResetWindow(int w)
  {
   wStarted[w]=true; wActive[w]=true; wClosed[w]=false; wOutcome[w]=0; wFail[w]="";
   wPhase[w]=1; wBalance[w]=2000.0; wDayStartBal[w]=2000.0; wEquityMin[w]=2000.0;
   wDayBlocked[w]=false; wPendingReset[w]=false;
   wTrades[w]=0; wRejected[w]=0; wRiskRej[w]=0; wLotRej[w]=0; wMarginRej[w]=0;
   wStopouts[w]=0; wGuardTrips[w]=0; wMarginHits[w]=0;
   wComm[w]=0; wSwap[w]=0; wSpread[w]=0;
   wActiveDays[w][1]=0; wActiveDays[w][2]=0; wCountedDay[w][1]=-1; wCountedDay[w][2]=-1;
   wLastTradeOpen[w]=g_srv; wP1Pass[w]=0; wP2Pass[w]=0;
   wDayLabel[w]=g_nyLabel; wStart[w]=g_srv-86400; wEnd[w]=g_srv+30*86400;
   wFirstTick[w]=g_srv; wLastTick[w]=g_srv;
   for(int s=0;s<3;s++)
     {
      wXjnDay[w][s]=-1; wOrbCount[w][s]=0; wOrbLong[w][s]=false; wOrbShort[w][s]=false;
      wLossStreak[w][s]=0; wXjnRejected[w][s]=false;
      wOrbLongRejected[w][s]=false; wOrbShortRejected[w][s]=false;
     }
   for(int p=0;p<MAXPOS;p++)
     {
      pOpen[w][p]=false; pRemain[w][p]=0; pRealizedNet[w][p]=0; pLeg[w][p]=0;
      pBeDone[w][p]=false; pTp1Done[w][p]=false;
     }
  }

void OpenFake(int w,int p,int s,int dir,double entry,double stopDist,double lots,double risk)
  {
   pOpen[w][p]=true; pLeg[w][p]=0;
   pEntry[w][p]=entry; pLots[w][p]=lots; pRemain[w][p]=1.0;
   pSL[w][p]=(dir==0? entry-stopDist : entry+stopDist);
   pTP1[w][p]=(dir==0? entry+stopDist : entry-stopDist);
   pTP2[w][p]=(dir==0? entry+3*stopDist : entry-3*stopDist);
   pCommission[w][p]=(s==2? 0.0 : 6.0*lots);
   pSpreadCost[w][p]=0.0; pRisk[w][p]=risk;
   pOpenTime[w][p]=g_srv; pSignalTime[w][p]=g_srv; pRealizedNet[w][p]=0.0;
  }

void SetQuotes(double xauBid,double usdBid)
  {
   g_bid[0]=xauBid;  g_ask[0]=xauBid+0.10;
   g_bid[1]=usdBid;  g_ask[1]=usdBid+0.001;
   g_bid[2]=20000.0; g_ask[2]=20000.5;
  }

void RunScenarios()
  {
   SetProfile();
   g_aggRiskCapPct=AGG_RISK_CAP_PCT;

   //--- S1: Profile A buffered guard -> 0.95*2000 + 6 = 1906.00 -----------
   {
    int w=0; ResetWindow(w); g_guardBuffer=6.0; SetQuotes(2905.50,150.0);
    OpenFake(w,0,0,0,3000.0,10.0,0.01,10.0);
    double eqBefore=WindowEquity(w);
    ProcessWindow(w);
    bool ok=(MathAbs(wBalance[w]-1906.0)<0.01 && wDayBlocked[w] && wGuardTrips[w]==1 && !pOpen[w][0]);
    Chk("guard_A_1906",ok,StringFormat("eq=%.2f bal=%.2f trips=%d open=%d",
        eqBefore,wBalance[w],wGuardTrips[w],(int)pOpen[w][0]));
   }

   //--- S2: Profile B buffered guard -> 0.95*2000 + 5 = 1905.00 -----------
   {
    int w=1; ResetWindow(w); g_guardBuffer=5.0; SetQuotes(2904.50,150.0);
    OpenFake(w,0,0,0,3000.0,10.0,0.01,10.0);
    double eqBefore=WindowEquity(w);
    ProcessWindow(w);
    bool ok=(MathAbs(wBalance[w]-1905.0)<0.01 && wDayBlocked[w] && wGuardTrips[w]==1 && !pOpen[w][0]);
    Chk("guard_B_1905",ok,StringFormat("eq=%.2f bal=%.2f trips=%d open=%d",
        eqBefore,wBalance[w],wGuardTrips[w],(int)pOpen[w][0]));
   }

   //--- S3: $20 realized+floating profit lock ----------------------------
   //    The live lock now defaults to OFF (InpDailyProfitLockUSD=0), so the
   //    harness sets the frozen $20 threshold explicitly to keep validating the rule.
   {
    int w=2; ResetWindow(w); g_guardBuffer=6.0; g_dailyProfitLock=DAILY_PROFIT_LOCK;
    SetQuotes(3010.50,150.0);
    OpenFake(w,2,0,0,3000.0,10.0,0.02,10.0);
    pLeg[w][2]=1;                      // ORB leg has no 1R partial
    double pnlBefore=PosPnL(w,2);
    ProcessWindow(w);
    bool ok=(wDayBlocked[w] && !pOpen[w][2] && MathAbs(wBalance[w]-(wDayStartBal[w]+pnlBefore))<0.02);
    Chk("profit_lock_20",ok,StringFormat("floating=%.2f bal=%.2f blocked=%d open=%d",
        pnlBefore,wBalance[w],(int)wDayBlocked[w],(int)pOpen[w][2]));
   }

   //--- S4: TP1 50% at +1R, stop moved to +1R, remainder stopped ---------
   {
    int w=3; ResetWindow(w); g_guardBuffer=6.0; SetQuotes(3011.00,150.0);
    OpenFake(w,0,0,0,3000.0,10.0,0.01,10.0);
    ProcessWindow(w);                                     // TP1 should fill
    double slAfter=pSL[w][0]; bool tp1=pTp1Done[w][0]; double rem=pRemain[w][0];
    SetQuotes(3009.90,150.0);
    ProcessWindow(w);                                     // remainder at moved stop
    bool ok=(tp1 && MathAbs(slAfter-3010.0)<0.01 && MathAbs(rem-0.5)<0.001
             && !pOpen[w][0] && MathAbs(wBalance[w]-2009.89)<0.03);
    Chk("tp1_partial_and_be1R",ok,StringFormat("tp1=%d sl_after=%.2f rem=%.2f bal=%.2f",
        (int)tp1,slAfter,rem,wBalance[w]));
   }

   //--- S5: aggregate cap proportional scaling (not rejection) -----------
   {
    int w=4; ResetWindow(w); SetQuotes(3000.00,150.0);
    OpenFake(w,0,0,0,3000.0,10.0,0.01,10.0);              // open planned risk = $10
    wRiskRej[w]=0;
    bool opened=OpenVirtual(w,1,0,0,150.0,0.50);          // request 0.50% = $10, budget $5
    bool ok=(opened && pOpen[w][4] && wRiskRej[w]==1 && MathAbs(pRisk[w][4]-5.0)<0.01);
    Chk("cap_scale_to_budget",ok,StringFormat("opened=%d risk=%.2f scaled=%d capBudget=%.2f",
        (int)opened,pRisk[w][4],wRiskRej[w],0.0075*wBalance[w]));
   }

   //--- S6: 30-day inactivity breach -------------------------------------
   {
    int w=5; ResetWindow(w);
    wLastTradeOpen[w]=g_srv-(datetime)(31*86400);
    ProcessWindow(w);
    bool ok=(wOutcome[w]==2 && StringFind(wFail[w],"INACTIVITY")>=0);
    Chk("inactivity_30d",ok,StringFormat("outcome=%d fail=%s",wOutcome[w],wFail[w]));
   }

   //--- S7: static equity floor 1800 ------------------------------------
   {
    int w=6; ResetWindow(w); SetQuotes(2795.00,150.0);
    OpenFake(w,0,0,0,3000.0,10.0,0.01,10.0);
    ProcessWindow(w);
    bool ok=(wOutcome[w]==2 && wFail[w]=="STATIC_FLOOR_1800");
    Chk("static_floor_1800",ok,StringFormat("outcome=%d fail=%s",wOutcome[w],wFail[w]));
   }

   //--- S8: DST / broker-day boundary arithmetic ------------------------
   {
    datetime win=MkDate(2025,1,15,12,0,0);   // +2 server
    datetime sum=MkDate(2025,7,15,12,0,0);   // +3 server
    int offWin=(int)((UtcToServer(win)-win)/3600);
    int offSum=(int)((UtcToServer(sum)-sum)/3600);
    int lb1=NyLabel(UtcToNy(MkDate(2025,1,15,21,59,0)));
    int lb2=NyLabel(UtcToNy(MkDate(2025,1,15,22,0,0)));
    bool ok=(offWin==2 && offSum==3 && lb1==20250115 && lb2==20250116);
    Chk("dst_and_day_boundary",ok,StringFormat("eu_winter=%d eu_summer=%d ny_1659=%d ny_1700=%d",
        offWin,offSum,lb1,lb2));
   }

   //--- S9: exactly 24 M5 bars in UTC [00:00,02:00) ---------------------
   {
    datetime dayStart=MkDate(2025,3,5);
    datetime aSrv=UtcToServer(dayStart), bSrv=UtcToServer(dayStart+2*3600)-1;
    MqlRates r[];
    int nx=CopyRates("XAUUSD",PERIOD_M5,aSrv,bSrv,r);
    int nj=CopyRates("USDJPY",PERIOD_M5,aSrv,bSrv,r);
    Chk("orb_24_bars",(nx==24),StringFormat("XAUUSD=%d USDJPY=%d want=24",nx,nj));
   }
  }

int OnInit()
  {
   g_fWin=INVALID_HANDLE; g_fTrd=INVALID_HANDLE; g_fEq=INVALID_HANDLE;
   return(INIT_SUCCEEDED);
  }

void OnTick()
  {
   if(g_done) return;
   // Wait until 2025.03.06 so the M5 series for the ORB check is complete.
   if(TimeCurrent() < MkDate(2025,3,6)) return;
   g_done=true;
   g_srv=TimeCurrent();
   g_utc=ServerToUtc(g_srv);
   g_ny=UtcToNy(g_utc);
   g_nyLabel=NyLabel(g_ny);
   g_prevLabelGlobal=g_nyLabel;
   InitSymbols();
   RunScenarios();
   PrintFormat("HARNESS SUMMARY pass=%d fail=%d",g_pass,g_fail);
  }

void OnDeinit(const int reason) { }
//+------------------------------------------------------------------+
