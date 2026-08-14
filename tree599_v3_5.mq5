//+------------------------------------------------------------------+
//|                                                  tree599_v3.5.mq5 |
//|                                                     turtlehermit |
//|                                          marolimitless@gmail.com |
//+------------------------------------------------------------------+
#property copyright "OGHENEKOHWO, Oghenevwoke Oghenemaro || Limitless || turtlehermit"
#property link      "marolimitless@gmail.com"
#property version   "3.50"
#property description "Algorithm III: Adaptive Trend Following & Range Trading EA"
#property description "V3.5: H4 Regime Filter + Server Lag Protection + Envelope Toggle"

#include <Trade\Trade.mqh>
CTrade trade;

//+------------------------------------------------------------------+
//| INPUT PARAMETERS                                                 |
//+------------------------------------------------------------------+
input ENUM_TIMEFRAMES   TradingTF               = PERIOD_M5;    // Trading Timeframe
input ENUM_TIMEFRAMES   RegimeTF                = PERIOD_H4;    // Regime Timeframe
//--- PSAR Config
input double            PSARStep                = 0.02;         // PSAR Step
input double            PSARMax                 = 0.4;          // PSAR Maximum
//--- Envelope Config
input bool              UseEnvelopeRange        = true;         // Use Envelope for Range Trading
input bool              UseDynamicEnvelope      = true;         // Use ATR-based dynamic envelope
input double            StaticEnvelopeDeviation = 0.1;          // Static deviation (if dynamic disabled)
input double            ATRDeviationMultiplier  = 2;            // ATR multiplier for dynamic envelope
input int               EnvelopePeriod          = 200;          // Envelope MA Period
//--- Stochastics Config
input int               StochasticK_Entry       = 14;           // Entry TF Stochastic %K
input int               StochasticD_Entry       = 3;            // Entry TF Stochastic %D
input int               StochasticSlowing_Entry = 3;            // Entry TF slowing
input int               StochasticK_Regime      = 14;           // Regime TF Stochastic %K
input int               StochasticD_Regime      = 3;            // Regime TF Stochastic %D  
input int               StochasticSlowing_Regime= 3;            // Regime TF slowing
//--- ATR Config
input int               ATRPeriod               = 8;            // ATR Period

//--- Risk Management
input double            RiskPercentMaxCustom    = 8.0;          // Max risk percentage
input double            DailyDrawDownLimit      = 20.0;         // Daily drawdown limit %
input double            PartialClosePercent     = 75.0;         // Percentage to close on reversal
input double            ATRMultiplierSL         = 1.5;          // ATR multiplier for SL
input double            RiskRewardRatio         = 0;            // Risk:Reward (0 = no TP)

//--- ATR Trailing Steps
input double            ATRTrailStep            = 1.0;          // Move SL 1 ATR into profit
input double            ATRTrailBuffer          = 0.1;          // Buffer: 1.1 ATR from initial SL

input int               MaxOpenTrades           = 3;            // Maximum simultaneous open trades
input bool              EnableVisuals           = false;

//+------------------------------------------------------------------+
//| GLOBAL VARIABLES                                                 |
//+------------------------------------------------------------------+
//--- Indicator handles
int psarHandle;
int emaHandle;                      // EMA handle for envelope center line
int stochHandle;
int atrHandle;
int h4StochHandle;

//--- Indicator buffers
double psarBuffer[];
double emaBuffer[];                 // EMA values
double envelopeUpper[3];            // Upper band (manually calculated)
double envelopeLower[3];            // Lower band (manually calculated)
double stochKBuffer[];
double stochDBuffer[];
double atrBuffer[];
double h4StochKBuffer[];
double h4StochDBuffer[];

//--- Account & Symbol Info
input double workingEquity;
double accountEquity;
double minVolume;
double maxVolume;
double stepVolume;
double tickSize;
double tickValue;
double pointValue;
double spread;

//--- Position tracking
ulong lastPositionTicket = 0;
string lastPositionType = "";
datetime lastTradeTime = 0;
int lastSignalType = 0;            // 1 = Buy signal, -1 = Sell signal, 0 = None
int previousSignalType = 0;
int h4Regime = 0;                  // 1 = Bullish, -1 = Bearish, 0 = Neutral

//--- Daily drawdown tracking
double dailyStartingEquity = 0;
datetime currentDay = 0;

//--- Dynamic envelope tracking - STORED deviation (only updates on Regime change)
double currentEnvelopeDeviation = 0.1;     // Stores current calculated deviation

//--- Chart objects for visual debugging
string prefix = "tree599_";  // Prefix for all objects

//--- Entry ATR storage for trailing
struct EntryATRData
{
   ulong ticket;
   double entryATR;
   double initialSL;
   double nextTrailPrice;
   int trailStepCount;
};
EntryATRData entryATRMap[];

//--- Risk level mapping
enum ENUM_RISK_LEVEL
{
   RISK_LEVEL_1 = 1,      // 0.1% risk
   RISK_LEVEL_2 = 2,      // 0.2% risk  
   RISK_LEVEL_3 = 3,      // 0.3% risk
   RISK_LEVEL_4 = 4,      // 0.4% risk
   RISK_LEVEL_5 = 5,      // 0.5% risk
   RISK_LEVEL_6 = 8       // 0.8% risk
};

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   Print("=== tree599_v3.5 Initializing (Algorithm III) ===");
   
   if(!InitializeIndicators())
   {
      Print("Failed to initialize indicators");
      return INIT_FAILED;
   }
   
   ArraySetAsSeries(psarBuffer, true);
   ArraySetAsSeries(emaBuffer, true);
   ArraySetAsSeries(stochKBuffer, true);
   ArraySetAsSeries(stochDBuffer, true);
   ArraySetAsSeries(atrBuffer, true);
   ArraySetAsSeries(h4StochKBuffer, true);
   ArraySetAsSeries(h4StochDBuffer, true);
   
   if(!GetAccountAndSymbolInfo())
   {
      Print("Failed to get account/symbol information");
      return INIT_FAILED;
   }
   
   // Initialize with static deviation first (safe fallback)
   currentEnvelopeDeviation = StaticEnvelopeDeviation;
   
   // Try to get actual deviation, but don't risk array error
   if(ArraySize(atrBuffer) > 0 && atrBuffer[0] > 0)
   {
      currentEnvelopeDeviation = CalculateDeviationFromATR();
   }
   else
   {
      Print("ATR buffer not ready yet, using static deviation: ", currentEnvelopeDeviation, "%");
   }
   
   Print("Initial envelope deviation: ", currentEnvelopeDeviation, "%");
   
   dailyStartingEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   currentDay = StringToTime(TimeToString(TimeCurrent(), TIME_DATE));
   
   Print("Initialization successful. Symbol: ", _Symbol, " TF: ", EnumToString(TradingTF));
   Print("Envelope Range Trading: ", UseEnvelopeRange ? "ENABLED" : "DISABLED");
   Print("Dynamic Envelope: ", UseDynamicEnvelope ? "ENABLED (updates on Regime change)" : "DISABLED (static)");
   Print("Regime Filter: ACTIVE on ", EnumToString(RegimeTF));
   Print("Envelope Method: Manual EMA with fixed deviation per Regime period");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Calculate envelope deviation from ATR (called on Regime change) |
//+------------------------------------------------------------------+
double CalculateDeviationFromATR()
{
   if(!UseDynamicEnvelope) return StaticEnvelopeDeviation;
   
   // Check if atrBuffer has valid data
   if(ArraySize(atrBuffer) == 0)
      return StaticEnvelopeDeviation;
   
   double atrValue = atrBuffer[0];
   if(atrValue <= 0) return StaticEnvelopeDeviation;
   
   double currentPrice = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(currentPrice <= 0) currentPrice = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(currentPrice <= 0) return StaticEnvelopeDeviation;
   
   // Calculate deviation percentage from ATR
   double deviationPercent = ATRDeviationMultiplier * (atrValue / currentPrice) * 100;
   
   if(deviationPercent <= 0) deviationPercent = 0.01;
   
   return deviationPercent;
}

//+------------------------------------------------------------------+
//| Update envelope deviation ONLY when Regime actually changes     |
//+------------------------------------------------------------------+
void UpdateEnvelopeDeviation()
{
   static int lastRegimeState = 0;
   
   // When regime actually changes (not just every H4 bar)
   if(h4Regime != lastRegimeState)
   {
      // Only calculate if we have valid ATR data
      if(ArraySize(atrBuffer) > 0 && atrBuffer[0] > 0)
      {
         double newDeviation = CalculateDeviationFromATR();
         
         // Only update if changed significantly
         if(MathAbs(newDeviation - currentEnvelopeDeviation) > 0.01)
         {
            currentEnvelopeDeviation = newDeviation;
            Print("Envelope deviation updated due to regime change from ", 
                  lastRegimeState, " to ", h4Regime, ": ", currentEnvelopeDeviation, "%");
         }
      }
      
      lastRegimeState = h4Regime;
   }
}

//+------------------------------------------------------------------+
//| Calculate envelope bands from EMA + STORED deviation            |
//+------------------------------------------------------------------+
bool CalculateEnvelopeBands()
{
   // Get current EMA values (need at least 3 bars for consistency)
   if(CopyBuffer(emaHandle, 0, 1, 3, emaBuffer) < 3) return false;
   
   // Use STORED deviation (only updates on Regime change)
   double deviationMultiplier = currentEnvelopeDeviation / 100;
   
   // Calculate upper and lower bands
   for(int i = 0; i < 3; i++)
   {
      envelopeUpper[i] = emaBuffer[i] * (1 + deviationMultiplier);
      envelopeLower[i] = emaBuffer[i] * (1 - deviationMultiplier);
   }
   
   return true;
}

//+------------------------------------------------------------------+
//| Plot envelope bands as continuous lines                          |
//+------------------------------------------------------------------+
void PlotEnvelopeBands()
{
   // Delete all previous band objects more safely
   string objName = prefix + "EMA_0";
   int attempt = 0;
   while(ObjectFind(0, objName) >= 0 && attempt < 200)
   {
      ObjectDelete(0, objName);
      attempt++;
      objName = prefix + "EMA_" + IntegerToString(attempt);
   }
   
   // Also delete upper and lower bands
   attempt = 0;
   objName = prefix + "Upper_0";
   while(ObjectFind(0, objName) >= 0 && attempt < 200)
   {
      ObjectDelete(0, objName);
      attempt++;
      objName = prefix + "Upper_" + IntegerToString(attempt);
   }
   
   attempt = 0;
   objName = prefix + "Lower_0";
   while(ObjectFind(0, objName) >= 0 && attempt < 200)
   {
      ObjectDelete(0, objName);
      attempt++;
      objName = prefix + "Lower_" + IntegerToString(attempt);
   }
   
   // Plot last 50 bars
   int barsToPlot = 50;
   datetime times[];
   ArraySetAsSeries(times, true);
   
   if(CopyTime(_Symbol, TradingTF, 1, barsToPlot, times) < barsToPlot) return;
   
   // Get EMA and envelope values for these bars
   double emaValues[];
   double upperValues[];
   double lowerValues[];
   ArrayResize(emaValues, barsToPlot);
   ArrayResize(upperValues, barsToPlot);
   ArrayResize(lowerValues, barsToPlot);
   
   // Use STORED deviation for consistent plotting
   double deviationMultiplier = currentEnvelopeDeviation / 100;
   
   for(int i = 0; i < barsToPlot; i++)
   {
      double emaBar[1];
      if(CopyBuffer(emaHandle, 0, 1 + i, 1, emaBar) < 1) continue;
      emaValues[i] = emaBar[0];
      
      upperValues[i] = emaValues[i] * (1 + deviationMultiplier);
      lowerValues[i] = emaValues[i] * (1 - deviationMultiplier);
   }
   
   // Draw lines
   for(int i = 0; i < barsToPlot - 1; i++)
   {
      if(emaValues[i] <= 0 || emaValues[i+1] <= 0) continue;
      
      // EMA line (blue solid)
      string emaLine = prefix + "EMA_" + IntegerToString(i);
      ObjectCreate(0, emaLine, OBJ_TREND, 0, times[i], emaValues[i], times[i+1], emaValues[i+1]);
      ObjectSetInteger(0, emaLine, OBJPROP_COLOR, clrBlue);
      ObjectSetInteger(0, emaLine, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(0, emaLine, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, emaLine, OBJPROP_BACK, false);
      ObjectSetInteger(0, emaLine, OBJPROP_RAY_RIGHT, false);
      
      // Upper band (red dotted)
      string upperLine = prefix + "Upper_" + IntegerToString(i);
      ObjectCreate(0, upperLine, OBJ_TREND, 0, times[i], upperValues[i], times[i+1], upperValues[i+1]);
      ObjectSetInteger(0, upperLine, OBJPROP_COLOR, clrRed);
      ObjectSetInteger(0, upperLine, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, upperLine, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, upperLine, OBJPROP_BACK, false);
      ObjectSetInteger(0, upperLine, OBJPROP_RAY_RIGHT, false);
      
      // Lower band (red dotted)
      string lowerLine = prefix + "Lower_" + IntegerToString(i);
      ObjectCreate(0, lowerLine, OBJ_TREND, 0, times[i], lowerValues[i], times[i+1], lowerValues[i+1]);
      ObjectSetInteger(0, lowerLine, OBJPROP_COLOR, clrRed);
      ObjectSetInteger(0, lowerLine, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, lowerLine, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, lowerLine, OBJPROP_BACK, false);
      ObjectSetInteger(0, lowerLine, OBJPROP_RAY_RIGHT, false);
   }
   
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Initialize all indicators                                        |
//+------------------------------------------------------------------+
bool InitializeIndicators()
{
   //--- PSAR
   psarHandle = iSAR(_Symbol, TradingTF, PSARStep, PSARMax);
   if(psarHandle == INVALID_HANDLE) return false;
   
   //--- EMA (for envelope center line)
   emaHandle = iMA(_Symbol, TradingTF, EnvelopePeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(emaHandle == INVALID_HANDLE) return false;
   
   //--- Entry Stochastic (M5)
   stochHandle = iStochastic(_Symbol, TradingTF, 
                             StochasticK_Entry, StochasticD_Entry, 
                             StochasticSlowing_Entry, MODE_EMA, STO_LOWHIGH);
   if(stochHandle == INVALID_HANDLE) return false;
   
   //--- ATR (single handle for both risk management AND envelope deviation)
   atrHandle = iATR(_Symbol, TradingTF, ATRPeriod);
   if(atrHandle == INVALID_HANDLE) return false;
   
   //--- Regime Stochastic (H4)
   h4StochHandle = iStochastic(_Symbol, RegimeTF, 
                               StochasticK_Regime, StochasticD_Regime, 
                               StochasticSlowing_Regime, MODE_EMA, STO_LOWHIGH);
   if(h4StochHandle == INVALID_HANDLE) return false;
   
   return true;
}

//+------------------------------------------------------------------+
//| Get account and symbol information                               |
//+------------------------------------------------------------------+
bool GetAccountAndSymbolInfo()
{
   accountEquity = (workingEquity < AccountInfoDouble(ACCOUNT_EQUITY) && workingEquity > 0) ? workingEquity : AccountInfoDouble(ACCOUNT_EQUITY);
   minVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   maxVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   stepVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   pointValue = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) * pointValue;
   
   trade.SetExpertMagicNumber(353456);
   
   return (minVolume > 0);
}

//+------------------------------------------------------------------+
//| Get indicator values for completed candles                       |
//+------------------------------------------------------------------+
bool GetIndicatorValues()
{
   if(CopyBuffer(psarHandle, 0, 1, 3, psarBuffer) < 3) return false;
   if(CopyBuffer(stochHandle, 0, 1, 3, stochKBuffer) < 3) return false;
   if(CopyBuffer(stochHandle, 1, 1, 3, stochDBuffer) < 3) return false;
   if(CopyBuffer(atrHandle, 0, 1, 3, atrBuffer) < 3) return false;
   if(CopyBuffer(h4StochHandle, 0, 1, 3, h4StochKBuffer) < 3) return false;
   if(CopyBuffer(h4StochHandle, 1, 1, 3, h4StochDBuffer) < 3) return false;
   
   // Calculate envelope bands from EMA (uses stored deviation)
   if(!CalculateEnvelopeBands()) return false;
   
   return true;
}

//+------------------------------------------------------------------+
//| Update H4 Regime based on Gann's principle                       |
//+------------------------------------------------------------------+
void UpdateH4Regime()
{
   if((h4StochKBuffer[0] > h4StochDBuffer[0] && h4StochKBuffer[1] <= h4StochDBuffer[1])
    ||(h4StochKBuffer[0] >= h4StochDBuffer[0] && h4StochKBuffer[1] >= h4StochDBuffer[1]))
   {
      h4Regime = 1;
   }
   else if((h4StochKBuffer[0] < h4StochDBuffer[0] && h4StochKBuffer[1] >= h4StochDBuffer[1])
           || (h4StochKBuffer[0] <= h4StochDBuffer[0] && h4StochKBuffer[1] <= h4StochDBuffer[1]))
   {
      h4Regime = -1;
   }
   else
   {
      h4Regime = 0;
   }
}

//+------------------------------------------------------------------+
//| Check if trade aligns with H4 regime                             |
//+------------------------------------------------------------------+
bool AlignsWithRegime(int signalType)
{
   if(h4Regime == 0) return true;
   return (signalType == h4Regime);
}

//+------------------------------------------------------------------+
//| Calculate lot size based on risk                                 |
//+------------------------------------------------------------------+
ENUM_RISK_LEVEL DetermineRiskLevel()
{
   if(accountEquity <= 100) return RISK_LEVEL_1;
   else if(accountEquity <= 200) return RISK_LEVEL_2;
   else if(accountEquity <= 300) return RISK_LEVEL_3;
   else if(accountEquity <= 500) return RISK_LEVEL_4;
   else if(accountEquity <= 1000) return RISK_LEVEL_5;
   else return RISK_LEVEL_6;
}

double CalculateLotSize()
{
   ENUM_RISK_LEVEL riskLevel = DetermineRiskLevel();
   double riskPercent = riskLevel / 10.0;
   
   double atrValue = atrBuffer[0];
   if(atrValue <= 0) atrValue = pointValue * 100;
   
   double slDistance = (atrValue * ATRMultiplierSL) + spread;
   double slPoints = slDistance / pointValue;
   double pointValuePerLot = tickValue / tickSize * pointValue;
   double riskAmount = accountEquity * (riskPercent / 100.0);
   double lotSize = riskAmount / (slPoints * pointValuePerLot);
   
   lotSize = NormalizeDouble(lotSize / stepVolume, 0) * stepVolume;
   
   if(lotSize < minVolume) lotSize = minVolume;
   if(lotSize > maxVolume) lotSize = maxVolume;
   
   return lotSize;
}

//+------------------------------------------------------------------+
//| Check if price is within range                                   |
//+------------------------------------------------------------------+
bool IsPriceInRange()
{
   if(!UseEnvelopeRange) return false;
   
   // Use completed candle (index 1) for more stable signals
   double currentClose = iClose(_Symbol, TradingTF, 1);
   
   // Add small epsilon to avoid floating point precision issues
   double epsilon = Point() * 0.5;
   
   return (currentClose >= envelopeLower[0] - epsilon && 
           currentClose <= envelopeUpper[0] + epsilon);
}

//+------------------------------------------------------------------+
//| Check Buy Signal                                                 |
//+------------------------------------------------------------------+
bool CheckBuySignal()
{
   return (stochKBuffer[0] > stochDBuffer[0] && 
           stochKBuffer[1] <= stochDBuffer[1]);
}

//+------------------------------------------------------------------+
//| Check Sell Signal                                                |
//+------------------------------------------------------------------+
bool CheckSellSignal()
{
   return (stochKBuffer[0] < stochDBuffer[0] && 
           stochKBuffer[1] >= stochDBuffer[1]);
}

//+------------------------------------------------------------------+
//| Get New Position Ticket                                          |
//+------------------------------------------------------------------+
ulong GetLatestPositionTicket()
{
   ulong latestTicket = 0;
   datetime latestTime = 0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket <= 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      datetime openTime =
         (datetime)PositionGetInteger(POSITION_TIME);

      if(openTime > latestTime)
      {
         latestTime = openTime;
         latestTicket = ticket;
      }
   }

   return latestTicket;
}

//+------------------------------------------------------------------+
//| Function to track number od open trades                          |
//+------------------------------------------------------------------+
bool CanOpenNewTrade()
{
   return (PositionsTotal() < MaxOpenTrades);
}

//+------------------------------------------------------------------+
//| Open Buy Position                                                |
//+------------------------------------------------------------------+
void OpenBuyPosition(double lotSize, double price)
{
   double atrValue = atrBuffer[0];
   double stopLoss = price - (atrValue * ATRMultiplierSL) - spread;
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   double takeProfit = (RiskRewardRatio > 0) ? price + (atrValue * ATRMultiplierSL * RiskRewardRatio) : 0;
   takeProfit = NormalizeDouble(takeProfit, _Digits);
   
   if(trade.Buy(lotSize, _Symbol, 0, stopLoss, takeProfit, "V3.5 Buy"))
   {
      lastPositionTicket = GetLatestPositionTicket();

      if(lastPositionTicket == 0)
      {
         Print("WARNING: Could not retrieve POSITION ticket");
         return;
      }
      
      lastPositionType = "BUY";
      lastTradeTime = TimeCurrent();
      
      StoreEntryATR(lastPositionTicket, atrValue, stopLoss);
      
      Print("BUY opened. Ticket: ", lastPositionTicket, " Price: ", price, " SL: ", stopLoss);
   }
   else
   {
      Print("BUY failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Open Sell Position                                               |
//+------------------------------------------------------------------+
void OpenSellPosition(double lotSize, double price)
{
   double atrValue = atrBuffer[0];
   double stopLoss = price + (atrValue * ATRMultiplierSL) + spread;
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   double takeProfit = (RiskRewardRatio > 0) ? price - (atrValue * ATRMultiplierSL * RiskRewardRatio) : 0;
   takeProfit = NormalizeDouble(takeProfit, _Digits);
   
   if(trade.Sell(lotSize, _Symbol, 0, stopLoss, takeProfit, "V3.5 Sell"))
   {
      lastPositionTicket = GetLatestPositionTicket();

      if(lastPositionTicket == 0)
      {
         Print("WARNING: Could not retrieve POSITION ticket");
         return;
      }
      
      lastPositionType = "SELL";
      lastTradeTime = TimeCurrent();
      
      StoreEntryATR(lastPositionTicket, atrValue, stopLoss);
      
      Print("SELL opened. Ticket: ", lastPositionTicket, " Price: ", price, " SL: ", stopLoss);
   }
   else
   {
      Print("SELL failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Store entry ATR for trailing                                     |
//+------------------------------------------------------------------+
void StoreEntryATR(ulong ticket, double entryATR, double initialSL)
{
   int index = -1;
   for(int i = 0; i < ArraySize(entryATRMap); i++)
   {
      if(entryATRMap[i].ticket == ticket)
      {
         index = i;
         break;
      }
   }
   
   if(index == -1)
   {
      ArrayResize(entryATRMap, ArraySize(entryATRMap) + 1);
      index = ArraySize(entryATRMap) - 1;
   }
   
   entryATRMap[index].ticket = ticket;
   entryATRMap[index].entryATR = entryATR;
   entryATRMap[index].initialSL = initialSL;
   
   if(PositionSelectByTicket(ticket))
   {
      int posType = (int)PositionGetInteger(POSITION_TYPE);
      double entryPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      
      if(posType == POSITION_TYPE_BUY)
      {
         entryATRMap[index].nextTrailPrice = entryPrice + (ATRTrailStep * entryATR);
      }
      else
      {
         entryATRMap[index].nextTrailPrice = entryPrice - (ATRTrailStep * entryATR);
      }
   }
   
   entryATRMap[index].trailStepCount = 0;
}

//+------------------------------------------------------------------+
//| Dual Trailing Stop Loss Management                               |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      
      int posType = (int)PositionGetInteger(POSITION_TYPE);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentPrice = (posType == POSITION_TYPE_BUY) ?
                            SymbolInfoDouble(_Symbol, SYMBOL_BID) :
                            SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double entryPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double psarValue = psarBuffer[0];
      double psarPrev = psarBuffer[1];
      
      int idx = -1;
      for(int j = 0; j < ArraySize(entryATRMap); j++)
      {
         if(entryATRMap[j].ticket == ticket)
         {
            idx = j;
            break;
         }
      }
      if(idx == -1) continue;
      
      double entryATR = entryATRMap[idx].entryATR;
      double initialSL = entryATRMap[idx].initialSL;
      double nextTrailPrice = entryATRMap[idx].nextTrailPrice;
      int stepCount = entryATRMap[idx].trailStepCount;
      
      double newSL = currentSL;
      
      if(entryATR > 0)
      {
         if(posType == POSITION_TYPE_BUY)
         {
            if(currentPrice >= nextTrailPrice && nextTrailPrice > 0)
            {
               int newStep = stepCount + 1;
               double buffer = (stepCount == 0) ? (ATRTrailBuffer * entryATR) : 0;
               double slCandidate = initialSL + (newStep * ATRTrailStep * entryATR) + buffer;
               slCandidate = NormalizeDouble(slCandidate, _Digits);
               
               if(slCandidate < currentPrice && slCandidate > currentSL)
               {
                  newSL = slCandidate;
                  entryATRMap[idx].trailStepCount = newStep;
                  entryATRMap[idx].nextTrailPrice = entryPrice + ((newStep + 1) * ATRTrailStep * entryATR);
               }
            }
         }
         else
         {
            if(currentPrice <= nextTrailPrice && nextTrailPrice > 0)
            {
               int newStep = stepCount + 1;
               double buffer = (stepCount == 0) ? (ATRTrailBuffer * entryATR) : 0;
               double slCandidate = initialSL - (newStep * ATRTrailStep * entryATR) - buffer;
               slCandidate = NormalizeDouble(slCandidate, _Digits);
               
               if(slCandidate > currentPrice && (slCandidate < currentSL || currentSL == 0))
               {
                  newSL = slCandidate;
                  entryATRMap[idx].trailStepCount = newStep;
                  entryATRMap[idx].nextTrailPrice = entryPrice - ((newStep + 1) * ATRTrailStep * entryATR);
               }
            }
         }
      }
      
      double psarTrailSL = 0;
      if(posType == POSITION_TYPE_BUY)
      {
         if(psarValue > currentSL && psarValue < currentPrice && psarValue > psarPrev)
            psarTrailSL = psarValue;
      }
      else
      {
         if(psarValue < currentSL && psarValue > currentPrice && psarValue < psarPrev)
            psarTrailSL = psarValue;
      }
      
      if(posType == POSITION_TYPE_BUY)
      {
         if(psarTrailSL > newSL) newSL = psarTrailSL;
      }
      else
      {
         if(psarTrailSL < newSL && psarTrailSL > 0) newSL = psarTrailSL;
      }
      
      if(newSL != currentSL && newSL > 0)
      {
         ModifyPositionStopLoss(ticket, newSL);
      }
   }
}

//+------------------------------------------------------------------+
//| Modify position stop loss                                        |
//+------------------------------------------------------------------+
void ModifyPositionStopLoss(ulong ticket, double newSL)
{
   if(PositionSelectByTicket(ticket))
   {
      double tp = PositionGetDouble(POSITION_TP);
      newSL = NormalizeDouble(MathRound(newSL / tickSize) * tickSize, _Digits);
      
      if(newSL != PositionGetDouble(POSITION_SL))
      {
         trade.PositionModify(ticket, newSL, tp);
      }
   }
}

//+------------------------------------------------------------------+
//| Close partial position                                           |
//+------------------------------------------------------------------+
void ClosePartialPosition(ulong ticket, double percentage)
{
   if(!PositionSelectByTicket(ticket)) return;
   
   double volume = PositionGetDouble(POSITION_VOLUME);
   double closeVolume = volume * (percentage / 100.0);
   closeVolume = MathFloor(closeVolume / stepVolume) * stepVolume;
   double remainingVolume = volume - closeVolume;
   
   bool closeValid = (closeVolume >= minVolume) || (closeVolume == 0);
   bool remainingValid = (remainingVolume == 0) || 
                         (remainingVolume >= minVolume && 
                          MathAbs(remainingVolume / stepVolume - MathRound(remainingVolume / stepVolume)) < 0.0000001);
   
   if(closeValid && remainingValid && closeVolume > 0)
   {
      if(trade.PositionClosePartial(ticket, closeVolume))
      {
         Print("Closed ", percentage, "% of position ", ticket, " (", closeVolume, " lots)");
         
         if(remainingVolume <= 0)
         {
            lastPositionTicket = 0;
            lastPositionType = "";
         }
      }
      else
      {
         Print("Failed to close partial position. Error: ", GetLastError());
      }
   }
   else if(closeVolume > 0)
   {
      if(trade.PositionClose(ticket))
      {
         Print("Entire position closed (invalid partial volumes)");
         lastPositionTicket = 0;
         lastPositionType = "";
      }
   }
}

//+------------------------------------------------------------------+
//| Check and manage positions                                       |
//+------------------------------------------------------------------+
void CheckAndManagePositions()
{
   int total = PositionsTotal();
   if(total == 0)
   {
      lastPositionTicket = 0;
      lastPositionType = "";
      lastTradeTime = 0;
      
      for(int i = ArraySize(entryATRMap)-1; i >= 0; i--)
      {
         if(!PositionSelectByTicket(entryATRMap[i].ticket))
         {
            ArrayRemove(entryATRMap, i, 1);
         }
      }
      return;
   }
   
   datetime latestTime = 0;
   for(int i = total-1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(openTime > latestTime)
      {
         latestTime = openTime;
         lastPositionTicket = ticket;
         lastPositionType = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? "BUY" : "SELL";
         lastTradeTime = openTime;
      }
   }
}

//+------------------------------------------------------------------+
//| Check daily drawdown                                            |
//+------------------------------------------------------------------+
bool CheckDailyDrawdown()
{
   datetime now = TimeCurrent();
   datetime today = StringToTime(TimeToString(now, TIME_DATE));
   
   if(today > currentDay)
   {
      currentDay = today;
      dailyStartingEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   }
   
   double currentEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   double drawdownPercent = ((dailyStartingEquity - currentEquity) / dailyStartingEquity) * 100;
   
   if(drawdownPercent >= DailyDrawDownLimit)
   {
      Print("Daily drawdown limit reached: ", drawdownPercent, "%");
      return true;
   }
   
   return false;
}

//+------------------------------------------------------------------+
//| Main tick function                                               |
//+------------------------------------------------------------------+
void OnTick()
{
   if(!GetIndicatorValues())
   {
      return;
   }
   
   GetAccountAndSymbolInfo();
   UpdateH4Regime();
   
   // Update envelope deviation ONLY when Regime actually changes
   UpdateEnvelopeDeviation();
   
   // Plot bands every 10 ticks for visualization
   static int plotCounter = 0;
   plotCounter++;
   if(plotCounter >= 10)
   {
      if(EnableVisuals) PlotEnvelopeBands();
      plotCounter = 0;
   }   
   
   double lotSize = CalculateLotSize();
   if(lotSize < minVolume) lotSize = minVolume;
   
   CheckAndManagePositions();
   ManageTrailingStops();
   
   if(CheckDailyDrawdown()) return;
   
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double currentClose = iClose(_Symbol, TradingTF, 1);
   double envelopeUpperVal = envelopeUpper[0];
   double envelopeLowerVal = envelopeLower[0];
   
   bool inRange = IsPriceInRange();
   bool aboveUpper = (currentClose > envelopeUpperVal);
   bool belowLower = (currentClose < envelopeLowerVal);
   bool rawBuySignal = CheckBuySignal();
   bool rawSellSignal = CheckSellSignal();
   
   //=== DETERMINE VALID SIGNALS WITH REGIME CONFIRMATION ============
   bool validBuySignal = (rawBuySignal && AlignsWithRegime(1));
   bool validSellSignal = (rawSellSignal && AlignsWithRegime(-1));
   
   //=== SIGNAL STATE ENGINE =======================================

   // Preserve previous signal state
   previousSignalType = lastSignalType;

   // Detect current raw signal
   int currentRawSignal = 0;

   if(rawBuySignal)
      currentRawSignal = 1;
   else if(rawSellSignal)
      currentRawSignal = -1;

   // Update active signal state
   if(currentRawSignal != 0)
   {
      lastSignalType = currentRawSignal;
   }

   // Detect NEW transitions only
   bool newBuySignal = (previousSignalType != 1 && lastSignalType == 1);
   bool newSellSignal = (previousSignalType != -1 && lastSignalType == -1);

   // Detect reversals
   bool buyToSellReversal = (previousSignalType == 1 && lastSignalType == -1);
   bool sellToBuyReversal = (previousSignalType == -1 && lastSignalType == 1);
   
/*
//=== DEBUGGER BLOCK ================================================
static datetime lastDebugTime = 0;
datetime currentTime = TimeCurrent();

// Print debug every 10 seconds or when signals occur
if(currentTime - lastDebugTime >= 10 || validBuySignal || validSellSignal || rawBuySignal || rawSellSignal)
{
   Print("========== EA STATUS DEBUG ==========");
   Print("Time: ", TimeToString(currentTime));
   Print("-------------------------------------");
   Print("=== REGIME STATUS ===");
   Print("H4 Regime: ", h4Regime == 1 ? "BULLISH" : (h4Regime == -1 ? "BEARISH" : "NEUTRAL"));
   Print("H4 Stochastic: K=", DoubleToString(h4StochKBuffer[0], 2), " D=", DoubleToString(h4StochDBuffer[0], 2));
   Print("-------------------------------------");
   
   Print("=== ENVELOPE STATUS ===");
   Print("Current Deviation: ", DoubleToString(currentEnvelopeDeviation, 2), "%");
   Print("Upper Band: ", DoubleToString(envelopeUpper[0], _Digits));
   Print("Lower Band: ", DoubleToString(envelopeLower[0], _Digits));
   Print("EMA Center: ", DoubleToString(emaBuffer[0], _Digits));
   Print("Current Close: ", DoubleToString(currentClose, _Digits));
   Print("-------------------------------------");
   
   Print("=== POSITION STATUS ===");
   Print("inRange: ", inRange);
   Print("aboveUpper: ", aboveUpper);
   Print("belowLower: ", belowLower);
   Print("Price vs Bands: ", 
         currentClose < envelopeLower[0] ? "BELOW LOWER" : 
         (currentClose > envelopeUpper[0] ? "ABOVE UPPER" : "IN RANGE"));
   Print("-------------------------------------");
   
   Print("=== STOCHASTIC STATUS (Entry TF) ===");
   Print("Stoch K0: ", DoubleToString(stochKBuffer[0], 2), " | D0: ", DoubleToString(stochDBuffer[0], 2));
   Print("Stoch K1: ", DoubleToString(stochKBuffer[1], 2), " | D1: ", DoubleToString(stochDBuffer[1], 2));
   Print("Raw Buy Signal: ", rawBuySignal);
   Print("Raw Sell Signal: ", rawSellSignal);
   Print("-------------------------------------");
   
   Print("=== SIGNAL STATUS ===");
   Print("Valid Buy Signal: ", validBuySignal);
   Print("Valid Sell Signal: ", validSellSignal);
   Print("lastSignalType: ", lastSignalType == 1 ? "BUY" : (lastSignalType == -1 ? "SELL" : "NONE"));
   Print("-------------------------------------");
   
   Print("=== TRADING STATUS ===");
   Print("UseEnvelopeRange: ", UseEnvelopeRange);
   Print("Positions Total: ", PositionsTotal());
   Print("Last Position Ticket: ", lastPositionTicket);
   Print("Last Position Type: ", lastPositionType == "" ? "NONE" : lastPositionType);
   Print("=====================================");
   
   lastDebugTime = currentTime;
}
//=== END DEBUGGER BLOCK ============================================
*/
   
   //=== CASE 1: ENVELOPE RANGE TRADING ENABLED ======================
   if(UseEnvelopeRange)
   {
      // Range trading
      if(inRange)
      {
         // If we have a new valid signal
         if(validBuySignal || validSellSignal)
         {
            // Check if signal direction changed
            bool signalChanged = false;
            int tradeDirection = 0;
            
            if(validBuySignal && newBuySignal)
            {
               signalChanged = true;
               tradeDirection = 1;
            }
            else if(validSellSignal && newSellSignal)
            {
               signalChanged = true;
               tradeDirection = -1;
            }
            
            if(signalChanged)
            {
               // Close opposing position if exists
               if((buyToSellReversal || sellToBuyReversal) && lastPositionTicket > 0)
               {
                  ClosePartialPosition(lastPositionTicket, PartialClosePercent);
               }
               
               // Open new position
               if(tradeDirection == 1 && CanOpenNewTrade())
                  OpenBuyPosition(lotSize, ask);
               else if(tradeDirection == -1 && CanOpenNewTrade())
                  OpenSellPosition(lotSize, bid);
            }
         }
      }
      
      // Trend following - above upper envelope (only buys)
      if(aboveUpper)
      {
         // Reversal signal (sell) while in uptrend
         if(buyToSellReversal && lastPositionTicket > 0)
         {
            ClosePartialPosition(lastPositionTicket, PartialClosePercent);
            Print("Position closed due to sell reversal signal in uptrend");
         }
         
         // Valid buy signal
         if(validBuySignal && newBuySignal)
         {
            if(CanOpenNewTrade()) OpenBuyPosition(lotSize, ask);
            Print("Buy opened in trend following mode");
         }
      }
      
      // Trend following - below lower envelope (only sells)
      if(belowLower)
      {
         // Reversal signal (buy) while in downtrend
         if(sellToBuyReversal && lastPositionTicket > 0)
         {
            ClosePartialPosition(lastPositionTicket, PartialClosePercent);
            Print("Position closed due to buy reversal signal in downtrend");
         }
         
         // Valid sell signal
         if(validSellSignal && newSellSignal)
         {
            if(CanOpenNewTrade()) OpenSellPosition(lotSize, bid);
            Print("Sell opened in trend following mode");
         }
      }
   }
   //=== CASE 2: ENVELOPE RANGE TRADING DISABLED =====================
   else
   {
      // One-direction only based on H4 regime
      if(h4Regime == 1 && validBuySignal && newBuySignal)
      {
         if(lastPositionTicket > 0)
         {
            ClosePartialPosition(lastPositionTicket, PartialClosePercent);
         }
         if(CanOpenNewTrade()) OpenBuyPosition(lotSize, ask);
      }
      else if(h4Regime == -1 && validSellSignal && newSellSignal)
      {
         if(lastPositionTicket > 0)
         {
            ClosePartialPosition(lastPositionTicket, PartialClosePercent);
         }
         if(CanOpenNewTrade()) OpenSellPosition(lotSize, bid);
      }
   }
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   // Clean up chart objects
   for(int i = 0; i < 100; i++)
   {
      string objName = prefix + IntegerToString(i);
      ObjectDelete(0, objName);
   }
   
   if(psarHandle != INVALID_HANDLE) IndicatorRelease(psarHandle);
   if(emaHandle != INVALID_HANDLE) IndicatorRelease(emaHandle);
   if(stochHandle != INVALID_HANDLE) IndicatorRelease(stochHandle);
   if(atrHandle != INVALID_HANDLE) IndicatorRelease(atrHandle);
   if(h4StochHandle != INVALID_HANDLE) IndicatorRelease(h4StochHandle);
   
   Print("tree599_v3.5 deinitialized. Reason: ", reason);
}