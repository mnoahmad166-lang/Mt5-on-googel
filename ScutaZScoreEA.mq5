//+------------------------------------------------------------------+
//| ScutaZScoreEA.mq5                                                |
//| SCUTA - Z-Score mean-reversion EA, closed-bar signals only.      |
//+------------------------------------------------------------------+
#property strict
#property version   "1.00"
#property description "SCUTA Z-Score mean-reversion EA with ATR protective stop"

#include <Trade/Trade.mqh>

input int      InpZScoreLength = 20;       // Z-score SMA / population SD length
input double   InpLevel1      = 1.0;      // Reference level; retained from indicator
input double   InpLevel2      = 2.0;      // Extreme entry threshold
input bool     InpUseTrend    = true;     // Filter against trend SMA
input int      InpTrendLength = 200;      // Trend SMA length
input int      InpATRLength   = 14;       // ATR protection length
input double   InpATRStopMult = 2.5;      // Initial hard stop = ATR * multiplier
input double   InpLots        = 0.01;     // Fixed volume
input ulong    InpMagic       = 71034020; // EA identifier
input int      InpDeviation   = 20;       // Maximum price deviation, points
input double   ExitZLevel     = 0.0;      // Mean-reversion exit |z| level (0 = exit at z crossing 0)
input bool     UseSessionFilter = false;  // Restrict new entries to a server-time window
input int      StartHour      = 8;        // Session window start hour (server time, inclusive)
input int      EndHour        = 20;       // Session window end hour (server time, exclusive)

CTrade trade;
int atrHandle = INVALID_HANDLE;
datetime lastBarTime = 0;

// Pine ta.stdev(close, length) defaults to population standard deviation.
bool CalculateZScore(const int shift, double &z, double &signalClose)
{
   double values[];
   ArraySetAsSeries(values, true);
   const int copied = CopyClose(_Symbol, _Period, shift, InpZScoreLength, values);
   if(copied != InpZScoreLength)
      return false;

   double mean = 0.0;
   for(int i = 0; i < copied; ++i)
      mean += values[i];
   mean /= (double)copied;

   double sumSquared = 0.0;
   for(int i = 0; i < copied; ++i)
   {
      const double delta = values[i] - mean;
      sumSquared += delta * delta;
   }
   const double sd = MathSqrt(sumSquared / (double)copied);
   signalClose = values[0];
   z = (sd != 0.0) ? (signalClose - mean) / sd : 0.0;
   return true;
}

bool GetTrendCloseAndMean(double &close1, double &mean1)
{
   double values[];
   ArraySetAsSeries(values, true);
   const int copied = CopyClose(_Symbol, _Period, 1, InpTrendLength, values);
   if(copied != InpTrendLength)
      return false;
   close1 = values[0];
   mean1 = 0.0;
   for(int i = 0; i < copied; ++i)
      mean1 += values[i];
   mean1 /= (double)copied;
   return true;
}

bool GetClosedATR(double &atr)
{
   double values[];
   ArraySetAsSeries(values, true);
   if(atrHandle == INVALID_HANDLE || CopyBuffer(atrHandle, 0, 1, 1, values) != 1)
      return false;
   atr = values[0];
   return (atr > 0.0);
}

bool HasOurPosition()
{
   if(!PositionSelect(_Symbol))
      return false;
   return ((ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic);
}

bool AnyPositionOnSymbol()
{
   return PositionSelect(_Symbol);
}

// Server-hour window check used to gate new entries only.
bool InSession(const datetime when)
{
   if(!UseSessionFilter)
      return true;
   MqlDateTime parts;
   if(!TimeToStruct(when, parts))
      return false;
   const int hour = parts.hour;
   if(StartHour == EndHour)
      return true;                      // whole day
   if(StartHour < EndHour)
      return (hour >= StartHour && hour < EndHour);
   return (hour >= StartHour || hour < EndHour); // window wraps midnight
}

void ManageOpenPosition(const double zClosed)
{
   if(!HasOurPosition())
      return;

   const ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   const bool meanReverted = (type == POSITION_TYPE_BUY && zClosed >= ExitZLevel)
                          || (type == POSITION_TYPE_SELL && zClosed <= -ExitZLevel);
   if(meanReverted && !trade.PositionClose(_Symbol))
      PrintFormat("Mean-reversion exit failed: %u %s", trade.ResultRetcode(), trade.ResultRetcodeDescription());
}

bool PlaceEntry(const ENUM_ORDER_TYPE orderType, const double atr)
{
   const double stopDistance = InpATRStopMult * atr;
   const double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   const double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0)
   {
      Print("Entry skipped: no current bid/ask quote for ", _Symbol);
      return false;
   }

   const double entry = (orderType == ORDER_TYPE_BUY) ? ask : bid;
   const double rawStop = (orderType == ORDER_TYPE_BUY) ? entry - stopDistance : entry + stopDistance;
   const double stop = NormalizeDouble(rawStop, _Digits);
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviation);
   trade.SetTypeFillingBySymbol(_Symbol);

   bool sent = false;
   if(orderType == ORDER_TYPE_BUY)
      sent = trade.Buy(InpLots, _Symbol, 0.0, stop, 0.0, "SCUTA Z buy");
   else
      sent = trade.Sell(InpLots, _Symbol, 0.0, stop, 0.0, "SCUTA Z sell");

   if(!sent)
      PrintFormat("Entry failed: %u %s", trade.ResultRetcode(), trade.ResultRetcodeDescription());
   return sent;
}

int OnInit()
{
   if(InpZScoreLength < 2 || InpTrendLength < 2 || InpATRLength < 1 ||
      InpLevel2 <= 0.0 || InpATRStopMult <= 0.0 || InpLots <= 0.0 ||
      ExitZLevel < 0.0 || StartHour < 0 || StartHour > 23 || EndHour < 0 || EndHour > 23)
   {
      Print("Invalid EA input parameter(s).");
      return INIT_PARAMETERS_INCORRECT;
   }

   atrHandle = iATR(_Symbol, _Period, InpATRLength);
   if(atrHandle == INVALID_HANDLE)
   {
      PrintFormat("Could not create ATR handle. Error %d", GetLastError());
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviation);
   trade.SetTypeFillingBySymbol(_Symbol);
   lastBarTime = iTime(_Symbol, _Period, 0);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(atrHandle != INVALID_HANDLE)
      IndicatorRelease(atrHandle);
}

void OnTick()
{
   const datetime currentBar = iTime(_Symbol, _Period, 0);
   if(currentBar == 0 || currentBar == lastBarTime)
      return;
   lastBarTime = currentBar;

   double z1 = 0.0, z2 = 0.0, close1 = 0.0, close2 = 0.0;
   if(!CalculateZScore(1, z1, close1) || !CalculateZScore(2, z2, close2))
      return;

   ManageOpenPosition(z1);
   if(AnyPositionOnSymbol())
      return; // At most one position on this symbol at a time.

   bool trendUp = true, trendDown = true;
   if(InpUseTrend)
   {
      double trendClose = 0.0, trendMean = 0.0;
      if(!GetTrendCloseAndMean(trendClose, trendMean))
         return;
      trendUp = (trendClose > trendMean);
      trendDown = (trendClose < trendMean);
   }

   const bool buySignal = (z2 >= -InpLevel2 && z1 < -InpLevel2 && (!InpUseTrend || trendUp));
   const bool sellSignal = (z2 <= InpLevel2 && z1 > InpLevel2 && (!InpUseTrend || trendDown));
   if(!buySignal && !sellSignal)
      return;
   if(!InSession(TimeCurrent()))
      return; // New entries only inside the configured server-hour window.

   double atr = 0.0;
   if(!GetClosedATR(atr))
      return;

   if(buySignal)
      PlaceEntry(ORDER_TYPE_BUY, atr);
   else if(sellSignal)
      PlaceEntry(ORDER_TYPE_SELL, atr);
}
