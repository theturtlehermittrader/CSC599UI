//+------------------------------------------------------------------+
//|                                                  tree599_v3.mq5  |
//|                                                     turtlehermit |
//|                                          marolimitless@gmail.com |
//+------------------------------------------------------------------+
#property copyright "OGHENEKOHWO, Oghenevwoke Oghenemaro || Limitless || turtlehermit"
#property link      "marolimitless@gmail.com"
#property version   "3.00"
#property description "Algorithm III: Adaptive Trend Following & Range Trading EA"
#property description "Range = price within Envelope bounds | Trend = price outside Envelope"

#include <Trade\Trade.mqh>
CTrade trade;

//+------------------------------------------------------------------+
//| INPUT PARAMETERS (Section 3)                                     |
//+------------------------------------------------------------------+
input ENUM_TIMEFRAMES   TradingTF               = PERIOD_M5;    // Trading Timeframe
input double            PSARStep                = 0.05;         // PSAR Step (3a)
input double            PSARMax                 = 0.4;          // PSAR Maximum (3a)
input int               EnvelopePeriod          = 20;           // Envelope MA Period (3b)
input double            EnvelopeDeviation       = 0.1;          // Envelope Deviation 10% (3b)
input int               StochasticK             = 7;            // Stochastic %K (3c)
input int               StochasticD             = 2;            // Stochastic %D (3c)
input int               StochasticSlowing       = 2;            // Stochastic slowing (3c)
input int               ATRPeriod               = 8;            // ATR Period (3d)

//--- Risk Management (Section 6 & 15)
input double            RiskPercentMaxCustom    = 8.0;          // Max risk percentage (1.2% max)
input double            DailyDrawDownLimit      = 20.0;         // Daily drawdown limit % (15)
input bool              EnableRangeTrading      = true;         // Toggle range trading ON/OFF (8a)
input double            PartialClosePercent     = 80.0;         // Percentage to close on reversal (11,12,14)
input double            ATRMultiplierSL         = 1;            // ATR multiplier for SL (13a)
input double            RiskRewardRatio         = 0;            // Risk:Reward (0 = no TP)

//--- ATR Trailing Steps (13a, 13d)
input double            ATRTrailStep            = 1.0;          // Move SL 1 ATR into profit
input double            ATRTrailBuffer          = 0.1;          // Buffer: 1.1 ATR from initial SL

//+------------------------------------------------------------------+
//| GLOBAL VARIABLES                                                 |
//+------------------------------------------------------------------+
//--- Indicator handles
int psarHandle;
int envelopeHandle;
int stochHandle;
int atrHandle;

//--- Indicator buffers (Section 4 - completed candles only)
double psarBuffer[];
double envelopeUpper[];
double envelopeLower[];
double envelopeMA[];
double stochKBuffer[];
double stochDBuffer[];
double atrBuffer[];

//--- Account & Symbol Info (Section 5)
input double workingEquity;     // How much of available equity should be traded with?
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
string lastPositionType = "";      // "BUY" or "SELL"
datetime lastTradeTime = 0;
int lastSignalType = 0;            // 1 = Buy signal, -1 = Sell signal, 0 = None

//--- Daily drawdown tracking (Section 15)
double dailyStartingEquity = 0;
datetime currentDay = 0;

//--- Entry ATR storage for trailing (Section 13a)
struct EntryATRData
{
   ulong ticket;
   double entryATR;
   double initialSL;
   double nextTrailPrice;           // Next price level to trigger trail
   int trailStepCount;              // How many ATR steps trailed
};
EntryATRData entryATRMap[];

//--- Risk level mapping based on conditions
int maxrisk = (int)RiskPercentMaxCustom;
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
   Print("=== tree599_v3 Initializing (Algorithm III) ===");
   
   //--- Initialize indicators (Section 3 & 4)
   if(!InitializeIndicators())
   {
      Print("Failed to initialize indicators");
      return INIT_FAILED;
   }
   
   //--- Set buffers as series (completed candles only)
   ArraySetAsSeries(psarBuffer, true);
   ArraySetAsSeries(envelopeUpper, true);
   ArraySetAsSeries(envelopeLower, true);
   ArraySetAsSeries(envelopeMA, true);
   ArraySetAsSeries(stochKBuffer, true);
   ArraySetAsSeries(stochDBuffer, true);
   ArraySetAsSeries(atrBuffer, true);
   
   //--- Get account & symbol info (Section 5)
   if(!GetAccountAndSymbolInfo())
   {
      Print("Failed to get account/symbol information");
      return INIT_FAILED;
   }
   
   //--- Initialize daily tracking (Section 15)
   dailyStartingEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   currentDay = StringToTime(TimeToString(TimeCurrent(), TIME_DATE));
   
   Print("Initialization successful. Symbol: ", _Symbol, " TF: ", EnumToString(TradingTF));
   Print("Range Trading: ", EnableRangeTrading ? "ENABLED" : "DISABLED");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Initialize all indicators (Section 3 & 4)                        |
//+------------------------------------------------------------------+
bool InitializeIndicators()
{
   //--- PSAR (3a)
   psarHandle = iSAR(_Symbol, TradingTF, PSARStep, PSARMax);
   if(psarHandle == INVALID_HANDLE) return false;
   
   //--- Envelope (3b) - Using MA with percentage deviation
   envelopeHandle = iEnvelopes(_Symbol, TradingTF, EnvelopePeriod, 0, MODE_EMA, 
                                PRICE_CLOSE, EnvelopeDeviation);
   if(envelopeHandle == INVALID_HANDLE) return false;
   
   //--- Stochastic (3c)
   stochHandle = iStochastic(_Symbol, TradingTF, StochasticK, StochasticD, 
                             StochasticSlowing, MODE_EMA, STO_LOWHIGH);
   if(stochHandle == INVALID_HANDLE) return false;
   
   //--- ATR (3d)
   atrHandle = iATR(_Symbol, TradingTF, ATRPeriod);
   if(atrHandle == INVALID_HANDLE) return false;
   
   return true;
}

//+------------------------------------------------------------------+
//| Get account and symbol information (Section 5)                   |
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
   
   trade.SetExpertMagicNumber(323456);
   
   return (minVolume > 0);
}

//+------------------------------------------------------------------+
//| Get indicator values for completed candles (Section 4)           |
//+------------------------------------------------------------------+
bool GetIndicatorValues()
{
   if(CopyBuffer(psarHandle, 0, 1, 3, psarBuffer) < 3) { Print("psar failed"); return false; }
   if(CopyBuffer(envelopeHandle, 0, 1, 3, envelopeUpper) < 3) { Print("envelopeipper failed"); return false; }
   if(CopyBuffer(envelopeHandle, 1, 1, 3, envelopeLower) < 3) { Print("envelopelower failed"); return false; }
   if(CopyBuffer(stochHandle, 0, 1, 3, stochKBuffer) < 3) { Print("stochk failed"); return false; }
   if(CopyBuffer(stochHandle, 1, 1, 3, stochDBuffer) < 3) { Print("stochd failed"); return false; }
   if(CopyBuffer(atrHandle, 0, 1, 3, atrBuffer) < 3) { Print("atr failed"); return false; }
   
   return true;
}

//+------------------------------------------------------------------+
//| Calculate lot size based on risk (Section 6)                     |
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
   double riskPercent = riskLevel / 10.0;  // Convert 1, 2, 3, 4, 5, 8 to 0.1%, 0.2%, ...
   
   double atrValue = atrBuffer[0];
   if(atrValue <= 0) atrValue = pointValue * 100;
   
   double slDistance = atrValue * ATRMultiplierSL;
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
//| Check if price is within range (Section 8a)                      |
//+------------------------------------------------------------------+
bool IsPriceInRange()
{
   double currentClose = iClose(_Symbol, TradingTF, 1);
   return (currentClose >= envelopeLower[0] && currentClose <= envelopeUpper[0]);
}

//+------------------------------------------------------------------+
//| Check Buy Signal (Section 9a)                                    |
//+------------------------------------------------------------------+
bool CheckBuySignal()
{
   return (stochKBuffer[0] > stochDBuffer[0] && 
           stochKBuffer[1] <= stochDBuffer[1]);
}

//+------------------------------------------------------------------+
//| Check Sell Signal (Section 10a)                                  |
//+------------------------------------------------------------------+
bool CheckSellSignal()
{
   return (stochKBuffer[0] < stochDBuffer[0] && 
           stochKBuffer[1] >= stochDBuffer[1]);
}

//+------------------------------------------------------------------+
//| Open Buy Position (Section 9b)                                   |
//+------------------------------------------------------------------+
void OpenBuyPosition(double lotSize, double price)
{
   double atrValue = atrBuffer[0];
   double stopLoss = price - (atrValue * ATRMultiplierSL) - spread;
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   double takeProfit = (RiskRewardRatio > 0) ? price + (atrValue * ATRMultiplierSL * RiskRewardRatio) : 0;
   takeProfit = NormalizeDouble(takeProfit, _Digits);
   
   if(trade.Buy(lotSize, _Symbol, 0, stopLoss, takeProfit, "V3 Buy"))
   {
      lastPositionTicket = trade.ResultDeal();
      lastPositionType = "BUY";
      lastTradeTime = TimeCurrent();
      lastSignalType = 1;
      
      //--- Store entry ATR for trailing (Section 13a)
      StoreEntryATR(lastPositionTicket, atrValue, stopLoss);
      
      Print("BUY opened. Ticket: ", lastPositionTicket, " Price: ", price, " SL: ", stopLoss);
   }
   else
   {
      Print("BUY failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Open Sell Position (Section 10b)                                 |
//+------------------------------------------------------------------+
void OpenSellPosition(double lotSize, double price)
{
   double atrValue = atrBuffer[0];
   double stopLoss = price + (atrValue * ATRMultiplierSL) + spread;
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   double takeProfit = (RiskRewardRatio > 0) ? price - (atrValue * ATRMultiplierSL * RiskRewardRatio) : 0;
   takeProfit = NormalizeDouble(takeProfit, _Digits);
   
   if(trade.Sell(lotSize, _Symbol, 0, stopLoss, takeProfit, "V3 Sell"))
   {
      lastPositionTicket = trade.ResultDeal();
      lastPositionType = "SELL";
      lastTradeTime = TimeCurrent();
      lastSignalType = -1;
      
      //--- Store entry ATR for trailing (Section 13a)
      StoreEntryATR(lastPositionTicket, atrValue, stopLoss);
      
      Print("SELL opened. Ticket: ", lastPositionTicket, " Price: ", price, " SL: ", stopLoss);
   }
   else
   {
      Print("SELL failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Store entry ATR for trailing (Section 13a)                       |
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
   
   // Initialize trailing levels
   if(PositionSelectByTicket(ticket))
   {
      int posType = (int)PositionGetInteger(POSITION_TYPE);
      double entryPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      
      if(posType == POSITION_TYPE_BUY)
      {
         // First trail triggers when price reaches entry + (ATRTrailStep * entryATR)
         entryATRMap[index].nextTrailPrice = entryPrice + (ATRTrailStep * entryATR);
      }
      else // SELL
      {
         entryATRMap[index].nextTrailPrice = entryPrice - (ATRTrailStep * entryATR);
      }
   }
   
   entryATRMap[index].trailStepCount = 0;
}

//+------------------------------------------------------------------+
//| Dual Trailing Stop Loss Management (Corrected)                   |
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
      
      // --- Get stored ATR data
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
      
      // --- ATR trailing (corrected)
      if(entryATR > 0)
      {
         if(posType == POSITION_TYPE_BUY)
         {
            // Check if price reached the next trigger level
            if(currentPrice >= nextTrailPrice && nextTrailPrice > 0)
            {
               int newStep = stepCount + 1;
               double buffer = (stepCount == 0) ? (ATRTrailBuffer * entryATR) : 0;
               double slCandidate = initialSL + (newStep * ATRTrailStep * entryATR) + buffer;
               slCandidate = NormalizeDouble(slCandidate, _Digits);
               
               // Never set SL above current price
               if(slCandidate < currentPrice && slCandidate > currentSL)
               {
                  newSL = slCandidate;
                  entryATRMap[idx].trailStepCount = newStep;
                  entryATRMap[idx].nextTrailPrice = entryPrice + ((newStep + 1) * ATRTrailStep * entryATR);
               }
            }
         }
         else // SELL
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
      
      // --- PSAR trailing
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
      
      // Choosing the most favourable SL (highest for BUY, lowest for SELL)
      if(posType == POSITION_TYPE_BUY)
      {
         if(psarTrailSL > newSL) newSL = psarTrailSL;
      }
      else
      {
         if(psarTrailSL < newSL && psarTrailSL > 0) newSL = psarTrailSL;
      }
      
      // Apply modification
      if(newSL != currentSL && newSL > 0)
         ModifyPositionStopLoss(ticket, newSL);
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
//| Close partial position (Section 14)                              |
//+------------------------------------------------------------------+
void ClosePartialPosition(ulong ticket, double percentage)
{
   if(!PositionSelectByTicket(ticket)) return;
   
   double volume = PositionGetDouble(POSITION_VOLUME);
   double closeVolume = volume * (percentage / 100.0);
   
   //--- Round to valid step volume
   closeVolume = MathFloor(closeVolume / stepVolume) * stepVolume;
   double remainingVolume = volume - closeVolume;
   
   //--- Section 14: Validate volumes
   bool closeValid = (closeVolume >= minVolume) || (closeVolume == 0);
   bool remainingValid = (remainingVolume == 0) || 
                         (remainingVolume >= minVolume && 
                          MathAbs(remainingVolume / stepVolume - MathRound(remainingVolume / stepVolume)) < 0.0000001);
   
   if(closeValid && remainingValid && closeVolume > 0)
   {
      if(trade.PositionClosePartial(ticket, closeVolume))
      {
         Print("Closed ", percentage, "% of position ", ticket);
         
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
      //--- Section 14: Close entire position if partial not valid
      if(trade.PositionClose(ticket))
      {
         Print("Entire position closed (invalid partial volumes)");
         lastPositionTicket = 0;
         lastPositionType = "";
      }
   }
}

//+------------------------------------------------------------------+
//| Check and manage positions (Section 7)                           |
//+------------------------------------------------------------------+
void CheckAndManagePositions()
{
   int total = PositionsTotal();
   if(total == 0)
   {
      // No open positions – reset all tracking variables
      lastPositionTicket = 0;
      lastPositionType = "";
      lastSignalType = 0;
      lastTradeTime = 0;
      
      // Clean up entryATRMap (remove closed positions)
      for(int i = ArraySize(entryATRMap)-1; i >= 0; i--)
      {
         if(!PositionSelectByTicket(entryATRMap[i].ticket))
         {
            ArrayRemove(entryATRMap, i, 1);
         }
      }
      return;
   }
   
   // Find the most recent open position (largest open time)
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
//| Check daily drawdown (Section 15)                                |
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
//| Main tick function (Section 1, 6, 7, 8, 11, 12)                 |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- Section 4: Get indicator values (completed candles only)
   if(!GetIndicatorValues()) {
      Print("GetIndicatorValues FAILED");
      return;
   }
   
   //--- Section 6: Update account info and calculate lot size
   GetAccountAndSymbolInfo();
   double lotSize = CalculateLotSize();
   if(lotSize < minVolume) lotSize = minVolume;
   
   //--- Section 7: Manage open positions
   CheckAndManagePositions();
   
   //--- Section 13: Manage trailing stops (always active)
   ManageTrailingStops();
   
   //--- Section 15: Daily drawdown check
   if(CheckDailyDrawdown()) return;
   
   //--- Get current prices
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double currentClose = iClose(_Symbol, TradingTF, 1);
   double envelopeUpperVal = envelopeUpper[0];
   double envelopeLowerVal = envelopeLower[0];
   
   bool inRange = IsPriceInRange();
   bool aboveUpper = (currentClose > envelopeUpperVal);
   bool belowLower = (currentClose < envelopeLowerVal);
   bool buySignal = CheckBuySignal();
   bool sellSignal = CheckSellSignal();
   
   //=== SECTION 11: TRADING IN RANGE =================================
   if(EnableRangeTrading && inRange)
   {
      //--- Section 11a: Buy within range
      if(buySignal && lastSignalType != 1)
      {
         if(lastSignalType == -1 && lastPositionTicket > 0)
         {
            ClosePartialPosition(lastPositionTicket, PartialClosePercent);
         }
         OpenBuyPosition(lotSize, ask);
      } else if(sellSignal && lastSignalType != -1)
      {
         //--- Section 11b: Sell within range
         
         if(lastSignalType == 1 && lastPositionTicket > 0)
         {
            ClosePartialPosition(lastPositionTicket, PartialClosePercent);
         }
         OpenSellPosition(lotSize, bid);
      }
   }
   
   //=== SECTION 12: TREND FOLLOWING =================================
   //--- Section 12a: Above upper envelope - only buys
   if(aboveUpper)
   {
      //--- If sell signal appears while in uptrend (Section 12a): close 80% of last buy
      if(sellSignal && lastSignalType == 1 && lastPositionTicket > 0)
      {
         ClosePartialPosition(lastPositionTicket, PartialClosePercent);
         lastSignalType = -1;
      }
      
      if(buySignal && lastSignalType != 1)
      {
         //--- If sell crossover later confirmed, close 80% of last buy (handled below)
         OpenBuyPosition(lotSize, ask);
      }
   }
   
   //--- Section 12b: Below lower envelope - only sells
   if(belowLower)
   {
      //--- If buy signal appears while in downtrend (Section 12b): close 80% of last sell
      if(buySignal && lastSignalType == -1 && lastPositionTicket > 0)
      {
         ClosePartialPosition(lastPositionTicket, PartialClosePercent);
         lastSignalType = 1;
      }
      
      if(sellSignal && lastSignalType != -1 && lastTradeTime != TimeCurrent())
      {
         OpenSellPosition(lotSize, bid);
      }
   }
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(psarHandle != INVALID_HANDLE) IndicatorRelease(psarHandle);
   if(envelopeHandle != INVALID_HANDLE) IndicatorRelease(envelopeHandle);
   if(stochHandle != INVALID_HANDLE) IndicatorRelease(stochHandle);
   if(atrHandle != INVALID_HANDLE) IndicatorRelease(atrHandle);
   
   Print("tree599_v3 deinitialized. Reason: ", reason);
}