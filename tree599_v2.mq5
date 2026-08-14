//+------------------------------------------------------------------+
//|                                                      tree599.mq5 |
//|                                                     turtlehermit |
//|                                          marolimitless@gmail.com |
//+------------------------------------------------------------------+
#property copyright "OGHENEKOHWO, Oghenevwoke Oghenemaro || Limitless || turtlehermit"
#property link      "marolimitless@gmail.com"
#property version   "2.00"  // Updated version with range determination

//--- Include trade library for easier position management
#include <Trade\Trade.mqh>
CTrade trade;

//--- Input parameters for indicators and risk management
input ENUM_TIMEFRAMES   EntryExitTF             = PERIOD_M5;            // Entry & Exit Timeframe
input ENUM_TIMEFRAMES   AnalysisTF              = PERIOD_H4;            // Analysis Timeframe (for range detection)
input double            PSARStep                = 0.05;                 // PSAR Step
input double            PSARMax                 = 0.4;                  // PSAR Maximum
input int               StochasticK             = 7;                    // Stochastic %K period
input int               StochasticD             = 2;                    // Stochastic %D period
input int               StochasticSlowing       = 2;                    // Stochastic slowing
input int               EmaPeriod               = 50;                   // EMA period for trend confirmation
input int               ATRPeriod               = 8;                    // ATR Period (for lookback range)
input double            RiskPercentMaxCustom    = 12;                   // Max risk percentage
input double            DailyDrawDownLimit      = 10.0;                 // Daily drawdown limit %
input int               MaxCandlesForRange      = 30;                   // Maximum candles for range calculation
input double            ATRMultiplier           = 1.0;                  // Multiplier for stoploss distance determination
input double            RR                      = 1.0;                  // Risk to Reward ratio

//--- Indicator handles for Entry & Exit timeframe
int psarHandle;
int stochHandleEntry;
int atrHandleEntry;
int emaHandle;                    // EMA handle for trend confirmation

//--- Indicator handles for Analysis timeframe
int stochHandleAnalysis;
int atrHandleAnalysis;

//--- Arrays for indicator values (Entry/Exit TF)
double psarBuffer[];
double stochKBufferEntry[];
double stochDBufferEntry[];
double atrBufferEntry[];
double emaBuffer[];               // EMA buffer for trend confirmation

//--- Arrays for indicator values (Analysis TF)
double stochKBufferAnalysis[];
double stochDBufferAnalysis[];
double atrBufferAnalysis[];

//--- Range structure
struct TradingRange
{
   double rangeHigh;           // Upper boundary of the range
   double rangeLow;            // Lower boundary of the range
   double upperThreshold;      // Upper threshold (rangeHigh + 2*ATR)
   double lowerThreshold;      // Lower threshold (rangeLow - 2*ATR)
   double atrValue;            // ATR value used to create the range
   datetime rangeStartTime;    // When range was established
   int rangeDirection;         // 1 = Buy range (from buy crossover), -1 = Sell range (from sell crossover)
   bool isValid;               // Whether range is currently valid
};

TradingRange currentRange;

//--- Account and symbol info
input double workingEquity;     // How much of available equity should be traded with?
double accountEquity;   
double minVolume;
double maxVolume;
double stepVolume;
double tickSize;
double tickValue;
double pointValue;

//--- Position management variables
ulong lastPositionTicket = 0;
string lastPositionType = "";  // "BUY" or "SELL"
datetime lastTradeTime = 0;
double dailyStartingEquity = 0;
datetime currentDay = 0;
int lastCrossoverType = 0;      // 1 = Buy crossover, -1 = Sell crossover, 0 = None

//--- Graphical objects for range visualization
string rangeHighObj = "Range_High";
string rangeLowObj = "Range_Low";
string upperThresholdObj = "Upper_Threshold";
string lowerThresholdObj = "Lower_Threshold";

//--- Risk level mapping based on conditions
int maxrisk = (int)RiskPercentMaxCustom;
enum ENUM_RISK_LEVEL
{
   RISK_LEVEL_1 = 2,      // 0.2% risk
   RISK_LEVEL_2 = 4,      // 0.4% risk  
   RISK_LEVEL_3 = 6,      // 0.6% risk
   RISK_LEVEL_4 = 8,      // 0.8% risk
   RISK_LEVEL_5 = 10,     // 1% risk
   RISK_LEVEL_6 = 12      // 1.2% risk
};

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   Print("Initializing tree599 v2.0 with range determination...");
   
   //--- Initialize indicator handles for Entry & Exit timeframe
   if(!InitializeIndicators(EntryExitTF, "Entry/Exit"))
      return(INIT_FAILED);
   
   //--- Initialize indicator handles for Analysis timeframe
   if(!InitializeIndicators(AnalysisTF, "Analysis"))
      return(INIT_FAILED);
   
   //--- Set buffers to only collect completed candles
   ArraySetAsSeries(psarBuffer, true);
   ArraySetAsSeries(stochKBufferEntry, true);
   ArraySetAsSeries(stochDBufferEntry, true);
   ArraySetAsSeries(atrBufferEntry, true);
   ArraySetAsSeries(emaBuffer, true);
   ArraySetAsSeries(stochKBufferAnalysis, true);
   ArraySetAsSeries(stochDBufferAnalysis, true);
   ArraySetAsSeries(atrBufferAnalysis, true);
   
   //--- Get trading account and pair information
   if(!GetAccountAndSymbolInfo())
   {
      Print("Failed to get account or symbol information");
      return(INIT_FAILED);
   }
   
   //--- Initialize range structure
   ResetRange();
   
   //--- Initialize daily tracking
   dailyStartingEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   currentDay = TimeCurrent();
   currentDay = StringToTime(TimeToString(currentDay, TIME_DATE));
   
   Print("Initialization successful. Trading on: ", _Symbol, 
         " Entry/Exit TF: ", EnumToString(EntryExitTF),
         " Analysis TF: ", EnumToString(AnalysisTF));
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Initialize indicators for a specific timeframe                  |
//+------------------------------------------------------------------+
bool InitializeIndicators(ENUM_TIMEFRAMES tf, string tfName)
{
   Print("Initializing ", tfName, " timeframe indicators on ", EnumToString(tf));
   
   //--- For Entry/Exit timeframe
   if(tf == EntryExitTF)
   {
      psarHandle = iSAR(_Symbol, tf, PSARStep, PSARMax);
      if(psarHandle == INVALID_HANDLE)
      {
         Print("Failed to create PSAR indicator on ", tfName);
         return false;
      }
      
      stochHandleEntry = iStochastic(_Symbol, tf, StochasticK, StochasticD, 
                                     StochasticSlowing, MODE_EMA, STO_LOWHIGH);
      if(stochHandleEntry == INVALID_HANDLE)
      {
         Print("Failed to create Stochastic indicator on ", tfName);
         return false;
      }
      
      atrHandleEntry = iATR(_Symbol, tf, ATRPeriod);
      if(atrHandleEntry == INVALID_HANDLE)
      {
         Print("Failed to create ATR indicator on ", tfName);
         return false;
      }
      
      // After your other initializations
      emaHandle = iMA(_Symbol, EntryExitTF, EmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
      if(emaHandle == INVALID_HANDLE)
      {
         Print("Failed to create EMA indicator on ", tfName);
         return false;
      }
   }
   //--- For Analysis timeframe
   else if(tf == AnalysisTF)
   {
      stochHandleAnalysis = iStochastic(_Symbol, tf, StochasticK, StochasticD, 
                                        StochasticSlowing, MODE_EMA, STO_LOWHIGH);
      if(stochHandleAnalysis == INVALID_HANDLE)
      {
         Print("Failed to create Stochastic indicator on Analysis TF");
         return false;
      }
      
      atrHandleAnalysis = iATR(_Symbol, tf, ATRPeriod);
      if(atrHandleAnalysis == INVALID_HANDLE)
      {
         Print("Failed to create ATR indicator on Analysis TF");
         return false;
      }
   }
   
   return true;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   //--- Release indicator handles
   if(psarHandle != INVALID_HANDLE) IndicatorRelease(psarHandle);
   if(stochHandleEntry != INVALID_HANDLE) IndicatorRelease(stochHandleEntry);
   if(atrHandleEntry != INVALID_HANDLE) IndicatorRelease(atrHandleEntry);
   if(stochHandleAnalysis != INVALID_HANDLE) IndicatorRelease(stochHandleAnalysis);
   if(atrHandleAnalysis != INVALID_HANDLE) IndicatorRelease(atrHandleAnalysis);
   if(emaHandle != INVALID_HANDLE) IndicatorRelease(emaHandle);
   
   //--- Remove range visualization objects
   RemoveRangeVisualization();
   
   Print("Expert Advisor deinitialized");
}

//+------------------------------------------------------------------+
//| Reset range structure                                            |
//+------------------------------------------------------------------+
void ResetRange()
{
   currentRange.rangeHigh = 0;
   currentRange.rangeLow = 0;
   currentRange.upperThreshold = 0;
   currentRange.lowerThreshold = 0;
   currentRange.atrValue = 0;
   currentRange.rangeStartTime = 0;
   currentRange.rangeDirection = 0;
   currentRange.isValid = false;
}

//+------------------------------------------------------------------+
//| Determine trading range based on stochastic crossover on Analysis TF - Step 5 |
//+------------------------------------------------------------------+
void DetermineTradingRange()
{
   //--- Get indicator values from Analysis timeframe
   if(!GetAnalysisIndicatorValues())
      return;
   
   //--- Check for buy crossover on Analysis TF (Step 5a)
   bool buyCrossover = (stochKBufferAnalysis[0] > stochDBufferAnalysis[0] && 
                        stochKBufferAnalysis[1] <= stochDBufferAnalysis[1]);
   
   //--- Check for sell crossover on Analysis TF (Step 5b)
   bool sellCrossover = (stochKBufferAnalysis[0] < stochDBufferAnalysis[0] && 
                         stochKBufferAnalysis[1] >= stochDBufferAnalysis[1]);
   
   if(buyCrossover)
   {
      //--- Find the candle that completed the buy crossover (current candle index 0)
      //--- Step 5a(ii): Look back ATRPeriod candles to get lowest price
      double lowestPrice = GetLowestPrice(ATRPeriod);
      double atrValue = GetATRValueAtLowestPrice(ATRPeriod);
      
      if(lowestPrice > 0 && atrValue > 0)
      {
         //--- Step 5a(iii): Calculate range boundaries
         double newRangeHigh = lowestPrice + atrValue;
         double newRangeLow = lowestPrice;
         double newUpperThreshold = newRangeHigh + (2 * atrValue);
         double newLowerThreshold = newRangeLow - (2 * atrValue);
         
         //--- Step 5a(iv): Check if we can create a new range
         if(!currentRange.isValid || 
            (lowestPrice < currentRange.lowerThreshold))
         {
            //--- Create new range
            currentRange.rangeHigh = newRangeHigh;
            currentRange.rangeLow = newRangeLow;
            currentRange.upperThreshold = newUpperThreshold;
            currentRange.lowerThreshold = newLowerThreshold;
            currentRange.atrValue = atrValue;
            currentRange.rangeStartTime = TimeCurrent();
            currentRange.rangeDirection = 1; // Buy range
            currentRange.isValid = true;
            
            Print("New BUY range established. Low: ", currentRange.rangeLow,
                  " High: ", currentRange.rangeHigh,
                  " Upper Threshold: ", currentRange.upperThreshold,
                  " Lower Threshold: ", currentRange.lowerThreshold);
         }
      }
   }
   else if(sellCrossover)
   {
      //--- Step 5b(ii): Look back ATRPeriod candles to get highest price
      double highestPrice = GetHighestPrice(ATRPeriod);
      double atrValue = GetATRValueAtHighestPrice(ATRPeriod);
      
      if(highestPrice > 0 && atrValue > 0)
      {
         //--- Step 5b(iii): Calculate range boundaries
         double newRangeLow = highestPrice - atrValue;
         double newRangeHigh = highestPrice;
         double newUpperThreshold = newRangeHigh + (2 * atrValue);
         double newLowerThreshold = newRangeLow - (2 * atrValue);
         
         //--- Step 5b(iv): Check if we can create a new range
         if(!currentRange.isValid || 
            (highestPrice > currentRange.upperThreshold))
         {
            //--- Create new range
            currentRange.rangeHigh = newRangeHigh;
            currentRange.rangeLow = newRangeLow;
            currentRange.upperThreshold = newUpperThreshold;
            currentRange.lowerThreshold = newLowerThreshold;
            currentRange.atrValue = atrValue;
            currentRange.rangeStartTime = TimeCurrent();
            currentRange.rangeDirection = -1; // Sell range
            currentRange.isValid = true;
            
            Print("New SELL range established. Low: ", currentRange.rangeLow,
                  " High: ", currentRange.rangeHigh,
                  " Upper Threshold: ", currentRange.upperThreshold,
                  " Lower Threshold: ", currentRange.lowerThreshold);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Get lowest price in lookback range (Step 5a(ii))               |
//+------------------------------------------------------------------+
double GetLowestPrice(int lookback)
{
   double lowestPrice = DBL_MAX;
   int bars = MathMin(lookback + 1, MaxCandlesForRange);
   
   for(int i = 1; i <= bars; i++)
   {
      double low = iLow(_Symbol, AnalysisTF, i);
      if(low < lowestPrice)
         lowestPrice = low;
   }
   
   return (lowestPrice != DBL_MAX) ? lowestPrice : 0;
}

//+------------------------------------------------------------------+
//| Get highest price in lookback range (Step 5b(ii))              |
//+------------------------------------------------------------------+
double GetHighestPrice(int lookback)
{
   double highestPrice = 0;
   int bars = MathMin(lookback + 1, MaxCandlesForRange);
   
   for(int i = 1; i <= bars; i++)
   {
      double high = iHigh(_Symbol, AnalysisTF, i);
      if(high > highestPrice)
         highestPrice = high;
   }
   
   return highestPrice;
}

//+------------------------------------------------------------------+
//| Get ATR value at the candle with lowest price                   |
//+------------------------------------------------------------------+
double GetATRValueAtLowestPrice(int lookback)
{
   // Validate lookback range
   int bars = MathMin(lookback + 1, MaxCandlesForRange);
   if(bars <= 0)
      return atrBufferAnalysis[0]; // Fallback to current ATR
   
   // Find the candle with lowest price
   double lowestPrice = DBL_MAX;
   int lowestCandleIndex = 0;
   
   for(int i = 0; i <= bars; i++)
   {
      double currentLow = iLow(_Symbol, _Period, i);
      if(currentLow < lowestPrice)
      {
         lowestPrice = currentLow;
         lowestCandleIndex = i;
      }
   }
   
   // Return ATR value from that specific candle
   if(lowestCandleIndex >= 0)
      return atrBufferAnalysis[lowestCandleIndex];
   
   return atrBufferAnalysis[0]; // Fallback
}

//+------------------------------------------------------------------+
//| Get ATR value at the candle with highest price                  |
//+------------------------------------------------------------------+
double GetATRValueAtHighestPrice(int lookback)
{
   // Use the SAME bar calculation as your range detection
   int bars = MathMin(lookback + 1, MaxCandlesForRange);
   
   if(bars <= 0)
      return atrBufferAnalysis[0];
   
   double highPrices[];
   if(CopyHigh(_Symbol, _Period, 0, bars, highPrices) < bars)
      return atrBufferAnalysis[0];
   
   double highestPrice = -DBL_MAX;  // Start with the smallest possible value
   int highestCandleIndex = 0;
   
   for(int i = 0; i < bars; i++)
   {
      if(highPrices[i] > highestPrice)
      {
         highestPrice = highPrices[i];
         highestCandleIndex = i;
      }
   }
   
   return atrBufferAnalysis[highestCandleIndex];
}

//+------------------------------------------------------------------+
//| Get indicator values from Analysis timeframe                     |
//+------------------------------------------------------------------+
bool GetAnalysisIndicatorValues()
{
   //--- Stochastic values
   if(CopyBuffer(stochHandleAnalysis, 0, 1, MaxCandlesForRange, stochKBufferAnalysis) < MaxCandlesForRange ||
      CopyBuffer(stochHandleAnalysis, 1, 1, MaxCandlesForRange, stochDBufferAnalysis) < MaxCandlesForRange)
   {
      return false;
   }
   
   //--- ATR values
   if(CopyBuffer(atrHandleAnalysis, 0, 1, MaxCandlesForRange, atrBufferAnalysis) < MaxCandlesForRange)
      return false;
   
   return true;
}

//+------------------------------------------------------------------+
//| Get indicator values from Entry/Exit timeframe                   |
//+------------------------------------------------------------------+
bool GetEntryExitIndicatorValues()
{
   //--- PSAR values
   if(CopyBuffer(psarHandle, 0, 1, 3, psarBuffer) < 3)
      return false;
   
   //--- Stochastic values
   if(CopyBuffer(stochHandleEntry, 0, 1, 3, stochKBufferEntry) < 3 ||
      CopyBuffer(stochHandleEntry, 1, 1, 3, stochDBufferEntry) < 3)
      return false;
   
   //--- ATR values
   if(CopyBuffer(atrHandleEntry, 0, 1, 3, atrBufferEntry) < 3)
      return false;
      
   // Add after your existing CopyBuffer calls
   if(CopyBuffer(emaHandle, 0, 1, 3, emaBuffer) < 3)
      return false;
   
   return true;
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- Update account and symbol info
   GetAccountAndSymbolInfo();
   
   //--- Daily drawdown check
   if(CheckDailyDrawdown())
      return;
   
   //--- Determine trading range from Analysis TF (Step 5)
   DetermineTradingRange();
   
   //--- Update range visualization on chart
   UpdateRangeVisualization();
   
   //--- Get indicator values from Entry/Exit TF
   if(!GetEntryExitIndicatorValues())
   {
      Print("Failed to get Entry/Exit indicator values");
      return;
   }
   
   //--- Determine lot size based on risk
   double lotSize = CalculateLotSize();
   if(lotSize < minVolume) lotSize = minVolume;
   
   //--- Manage open positions (Step 8)
   CheckAndManagePositions();
   
   //--- Check for trading signals based on range break (Step 11)
   CheckForSignals(lotSize);
   
   //--- Manage trailing stops using PSAR (Step 9c, 10c)
   ManageTrailingStops();
}

//+------------------------------------------------------------------+
//| Check for buy and sell signals - Step 11                        |
//+------------------------------------------------------------------+
void CheckForSignals(double lotSize)
{
   //--- Get current price
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   
   //--- Check if range is valid
   if(!currentRange.isValid)
      return;
   
   //--- Step 11: Only look for buy opportunities if price is above range high
   //--- Only look for sell opportunities if price is below range low
   
   //--- Check buy signal (price above range high + stochastic condition)
   if(ask > currentRange.rangeHigh)
   {
      
      if (CheckSellSignal() && lastCrossoverType == 1 && lastPositionTicket > 0){
         ClosePartialPosition(lastPositionTicket, 0.8);
         lastCrossoverType = -1;  
      }
      
      //--- Step 13: Check last crossover type
      if(lastCrossoverType != 1 && CheckBuySignal() && lastTradeTime != TimeCurrent() && CheckBuyConfirmation())  // Valid Buy Entry and last crossover not a buy
      {
         //--- Given that a trade in the opposite direction would never exist, open a new buy
         OpenBuyPosition(lotSize, ask);
         lastCrossoverType = 1;  // Record last crossover as buy
         
      }
   }
   
   //--- Check sell signal (price below range low + stochastic condition)
   if(bid < currentRange.rangeLow)
   {
      
      if (CheckBuySignal() && lastCrossoverType == -1 && lastPositionTicket > 0){
         ClosePartialPosition(lastPositionTicket, 0.8);
         lastCrossoverType = 1;
      }   
      
      //--- Step 13: Check last crossover type
      if(lastCrossoverType != -1 && CheckSellSignal() && lastTradeTime != TimeCurrent() && CheckSellConfirmation())  // Valid Sell Entry and last crossover not a sell
      {
      
         //--- Given that a trade in the opposite direction would never exist, open a new sell
         OpenSellPosition(lotSize, bid);
         lastCrossoverType = -1;  // Record last crossover as sell
         
      }
   }
}

//+------------------------------------------------------------------+
//| Check buy signal conditions - Step 9a                           |
//+------------------------------------------------------------------+
bool CheckBuySignal()
{
   //--- Stochastic condition on Entry/Exit TF
   bool stochCondition = (stochKBufferEntry[0] > stochDBufferEntry[0] && 
                          stochKBufferEntry[1] <= stochDBufferEntry[1]);

   return stochCondition;
}

//+------------------------------------------------------------------+
//| Check buy signal coonfirmation                                  |
//+------------------------------------------------------------------+
bool CheckBuyConfirmation()
{
   // EMA confirmation: current price above EMA
   double currentAsk = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   bool emaCondition = (currentAsk > emaBuffer[0]);
   
   return emaCondition;
}

//+------------------------------------------------------------------+
//| Check sell signal conditions - Step 10a                         |
//+------------------------------------------------------------------+
bool CheckSellSignal()
{
   //--- Stochastic condition on Entry/Exit TF
   bool stochCondition = (stochKBufferEntry[0] < stochDBufferEntry[0] && 
                          stochKBufferEntry[1] >= stochDBufferEntry[1]);
   
   return stochCondition;
}

//+------------------------------------------------------------------+
//| Check sell signal coonfirmation                                 |
//+------------------------------------------------------------------+
bool CheckSellConfirmation()
{
   // EMA confirmation: current price below EMA
   double currentBid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   bool emaCondition = (currentBid < emaBuffer[0]);
   
   return emaCondition;
}

//+------------------------------------------------------------------+
//| Open buy position with PSAR trailing logic - Step 9b, 9c        |
//+------------------------------------------------------------------+
void OpenBuyPosition(double lotSize, double price)
{
   //--- Calculate initial stop loss from ATR (Step 9b)
   double stopLoss = price - (atrBufferEntry[0] * ATRMultiplier);
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   double takeProfit = price + (atrBufferEntry[0] * ATRMultiplier * RR);
   takeProfit = NormalizeDouble(takeProfit, _Digits);
   if (RR == 0) takeProfit = 0;
   
   //--- Open buy position
   if(trade.Buy(lotSize, _Symbol, 0, stopLoss, takeProfit, "New Buy"))
   {
      lastPositionTicket = trade.ResultDeal();
      lastPositionType = "BUY";
      lastTradeTime = TimeCurrent();
      
      Print("Buy position opened. Ticket: ", lastPositionTicket, 
            " Price: ", price, " SL: ", stopLoss);
   }
   else
   {
      Print("Buy position failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Open sell position with PSAR trailing logic - Step 10b, 10c     |
//+------------------------------------------------------------------+
void OpenSellPosition(double lotSize, double price)
{
   //--- Calculate initial stop loss from ATR (Step 10b)
   double stopLoss = price + (atrBufferEntry[0] * ATRMultiplier);
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   double takeProfit = price - (atrBufferEntry[0] * ATRMultiplier * RR);
   takeProfit = NormalizeDouble(takeProfit, _Digits);
   if (RR == 0) takeProfit = 0;
   
   //--- Open sell position
   if(trade.Sell(lotSize, _Symbol, 0, stopLoss, takeProfit, "New Sell"))
   {
      lastPositionTicket = trade.ResultDeal();
      lastPositionType = "SELL";
      lastTradeTime = TimeCurrent();
      
      Print("Sell position opened. Ticket: ", lastPositionTicket, 
            " Price: ", price, " SL: ", stopLoss);
   }
   else
   {
      Print("Sell position failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Manage trailing stops using PSAR - Step 9c, 10c                |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      
      if(!PositionSelectByTicket(ticket)) continue;
      
      string positionType = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? "BUY" : "SELL";
      double currentStopLoss = PositionGetDouble(POSITION_SL);
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      
      //--- PSAR values
      double psarValue = psarBuffer[0];
      double psarPrev = psarBuffer[1];
      
      //--- For buy positions (Step 9b, 9c)
      if(positionType == "BUY")
      {
         //--- Check if psar[0] > stop loss and psar[0] < price and psar[0] > psar[1]
         if(psarValue < ask && psarValue > psarPrev)
         {
            if(psarValue > currentStopLoss)
            {
               ModifyPositionStopLoss(ticket, psarValue);
               Print("Buy position trailing stop updated to: ", psarValue);
            }
         }
      }
      
      //--- For sell positions (Step 10b, 10c)
      if(positionType == "SELL")
      {
         //--- Check if psar[0] < stop loss and psar[0] > price and psar[0] < psar[1]
         if(psarValue > bid && psarValue < psarPrev)
         {
            if(psarValue < currentStopLoss)
            {
               ModifyPositionStopLoss(ticket, psarValue);
               Print("Sell position trailing stop updated to: ", psarValue);
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Close partial position with proper validation - Step 12 & 14    |
//+------------------------------------------------------------------+
void ClosePartialPosition(ulong ticket, double percentage)
{
   if(!PositionSelectByTicket(ticket)) return;
   
   double volume = PositionGetDouble(POSITION_VOLUME);
   double closeVolume = volume * percentage;
   
   //--- Round to valid step volume
   closeVolume = MathFloor(closeVolume / stepVolume) * stepVolume;
   double remainingVolume = volume - closeVolume;
   
   //--- Validate volumes (Step 14)
   bool closeValid = (closeVolume >= minVolume) || (closeVolume == 0);
   bool remainingValid = (remainingVolume == 0) || 
                         (remainingVolume >= minVolume && 
                          MathAbs(remainingVolume / stepVolume - MathRound(remainingVolume / stepVolume)) < 0.0000001);
   
   if(closeValid && remainingValid && closeVolume > 0)
   {
      if(trade.PositionClosePartial(ticket, closeVolume))
      {
         Print("Closed ", percentage * 100, "% of position ", ticket);
         
         //--- Update last position ticket if we still have remaining volume
         if(remainingVolume > 0)
         {
            //--- The remaining position keeps the same ticket
            Print("Remaining ", remainingVolume, " units continue trailing");
         }
         else
         {
            //--- Position fully closed
            lastPositionTicket = 0;
            lastPositionType = "";
         }
      }
      else
      {
         Print("Failed to close partial position. Error: ", GetLastError());
      }
   }
   else
   {
      //--- Step 14: Close entire position if partial not valid
      if(trade.PositionClose(ticket))
      {
         Print("Entire position closed (invalid partial volumes)");
         lastPositionTicket = 0;
         lastPositionType = "";
      }
   }
}

//+------------------------------------------------------------------+
//| Get account and symbol information                               |
//+------------------------------------------------------------------+
bool GetAccountAndSymbolInfo()
{
   accountEquity = (workingEquity < AccountInfoDouble(ACCOUNT_EQUITY) && workingEquity > 0) ? 
                   workingEquity : AccountInfoDouble(ACCOUNT_EQUITY);
   
   minVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   maxVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   stepVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   pointValue = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   
   trade.SetExpertMagicNumber(223456);
   
   return (minVolume > 0);
}

//+------------------------------------------------------------------+
//| Calculate lot size based on equity and risk                      |
//+------------------------------------------------------------------+
double CalculateLotSize()
{
   ENUM_RISK_LEVEL riskLevel = DetermineRiskLevel();
   double riskPercent = riskLevel / 10.0;
   
   double atrValue = atrBufferEntry[0];
   if(atrValue <= 0) atrValue = pointValue * 100;
   
   double slDistance = atrValue * ATRMultiplier;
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
//| Determine risk level based on equity                             |
//+------------------------------------------------------------------+
ENUM_RISK_LEVEL DetermineRiskLevel()
{
   if(accountEquity <= 100)
      return RISK_LEVEL_1;
   else if(accountEquity <= 200)
      return RISK_LEVEL_2;
   else if(accountEquity <= 300)
      return RISK_LEVEL_3;
   else if(accountEquity <= 500)
      return RISK_LEVEL_4;
   else if(accountEquity <= 1000)
      return RISK_LEVEL_5;
   else if(accountEquity > 1000 && maxrisk > RISK_LEVEL_6)
      return (ENUM_RISK_LEVEL)maxrisk;
   else
      return RISK_LEVEL_6;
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
//| Check and manage all open positions                              |
//+------------------------------------------------------------------+
void CheckAndManagePositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      
      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(openTime > lastTradeTime)
      {
         lastTradeTime = openTime;
         lastPositionTicket = ticket;
         lastPositionType = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? "BUY" : "SELL";
      }
   }
}

//+------------------------------------------------------------------+
//| Check daily drawdown                                             |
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
   double drawdownPercent = 100 - ((currentEquity / dailyStartingEquity) * 100);
   
   if(drawdownPercent >= DailyDrawDownLimit)
   {
      Print("Daily drawdown limit reached: ", drawdownPercent, "%");
      return true;
   }
   
   return false;
}

//+------------------------------------------------------------------+
//| Update range visualization on chart                              |
//+------------------------------------------------------------------+
void UpdateRangeVisualization()
{
   //--- Remove existing objects if range is invalid
   if(!currentRange.isValid)
   {
      ObjectDelete(0, rangeHighObj);
      ObjectDelete(0, rangeLowObj);
      ObjectDelete(0, upperThresholdObj);
      ObjectDelete(0, lowerThresholdObj);
      return;
   }
   
   //--- Get current time for object placement (extend to the right edge)
   datetime currentTime = TimeCurrent();
   datetime endTime = currentTime + (PeriodSeconds(AnalysisTF) * 100); // Extend 100 bars forward
   
   //--- Create or update Range High line
   if(ObjectFind(0, rangeHighObj) < 0)
   {
      ObjectCreate(0, rangeHighObj, OBJ_HLINE, 0, 0, currentRange.rangeHigh);
      ObjectSetInteger(0, rangeHighObj, OBJPROP_COLOR, clrRed);
      ObjectSetInteger(0, rangeHighObj, OBJPROP_STYLE, STYLE_DASHDOT);
      ObjectSetInteger(0, rangeHighObj, OBJPROP_WIDTH, 2);
   }
   else
   {
      ObjectSetDouble(0, rangeHighObj, OBJPROP_PRICE, currentRange.rangeHigh);
   }
   
   //--- Create or update Range Low line
   if(ObjectFind(0, rangeLowObj) < 0)
   {
      ObjectCreate(0, rangeLowObj, OBJ_HLINE, 0, 0, currentRange.rangeLow);
      ObjectSetInteger(0, rangeLowObj, OBJPROP_COLOR, clrGreen);
      ObjectSetInteger(0, rangeLowObj, OBJPROP_STYLE, STYLE_DASHDOT);
      ObjectSetInteger(0, rangeLowObj, OBJPROP_WIDTH, 2);
   }
   else
   {
      ObjectSetDouble(0, rangeLowObj, OBJPROP_PRICE, currentRange.rangeLow);
   }
   
   //--- Create or update Upper Threshold line
   if(ObjectFind(0, upperThresholdObj) < 0)
   {
      ObjectCreate(0, upperThresholdObj, OBJ_HLINE, 0, 0, currentRange.upperThreshold);
      ObjectSetInteger(0, upperThresholdObj, OBJPROP_COLOR, clrOrange);
      ObjectSetInteger(0, upperThresholdObj, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, upperThresholdObj, OBJPROP_WIDTH, 1);
   }
   else
   {
      ObjectSetDouble(0, upperThresholdObj, OBJPROP_PRICE, currentRange.upperThreshold);
   }
   
   //--- Create or update Lower Threshold line
   if(ObjectFind(0, lowerThresholdObj) < 0)
   {
      ObjectCreate(0, lowerThresholdObj, OBJ_HLINE, 0, 0, currentRange.lowerThreshold);
      ObjectSetInteger(0, lowerThresholdObj, OBJPROP_COLOR, clrOrange);
      ObjectSetInteger(0, lowerThresholdObj, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, lowerThresholdObj, OBJPROP_WIDTH, 1);
   }
   else
   {
      ObjectSetDouble(0, lowerThresholdObj, OBJPROP_PRICE, currentRange.lowerThreshold);
   }
   
   //--- Optional: Add a label with range information
   string infoLabel = "Range_Info";
   string rangeInfo = StringFormat("Range: %.5f - %.5f | Thresholds: %.5f / %.5f | Direction: %s",
                                    currentRange.rangeLow,
                                    currentRange.rangeHigh,
                                    currentRange.lowerThreshold,
                                    currentRange.upperThreshold,
                                    currentRange.rangeDirection == 1 ? "BUY RANGE" : "SELL RANGE");
   
   if(ObjectFind(0, infoLabel) < 0)
   {
      ObjectCreate(0, infoLabel, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, infoLabel, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, infoLabel, OBJPROP_XDISTANCE, 10);
      ObjectSetInteger(0, infoLabel, OBJPROP_YDISTANCE, 30);
      ObjectSetInteger(0, infoLabel, OBJPROP_COLOR, clrWhite);
      ObjectSetInteger(0, infoLabel, OBJPROP_FONTSIZE, 10);
      ObjectSetString(0, infoLabel, OBJPROP_FONT, "Arial");
   }
   ObjectSetString(0, infoLabel, OBJPROP_TEXT, rangeInfo);
}

//+------------------------------------------------------------------+
//| Remove range visualization objects                               |
//+------------------------------------------------------------------+
void RemoveRangeVisualization()
{
   ObjectDelete(0, rangeHighObj);
   ObjectDelete(0, rangeLowObj);
   ObjectDelete(0, upperThresholdObj);
   ObjectDelete(0, lowerThresholdObj);
   ObjectDelete(0, "Range_Info");
}
//+------------------------------------------------------------------+