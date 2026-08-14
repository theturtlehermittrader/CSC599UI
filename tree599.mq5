//+------------------------------------------------------------------+
//|                                                      tree599.mq5 |
//|                                                     turtlehermit |
//|                                          marolimitless@gmail.com |
//+------------------------------------------------------------------+
#property copyright "OGHENEKOHWO, Oghenevwoke Oghenemaro || Limitless || turtlehermit"
#property link      "marolimitless@gmail.com"
#property version   "1.00"

//--- Include trade library for easier position management
#include <Trade\Trade.mqh>
CTrade trade;

//--- Input parameters for indicators and risk management
input ENUM_TIMEFRAMES   TimeFrame               = PERIOD_CURRENT;       // Trading Timeframe
input double            PSARStep                 = 0.05;                // PSAR Step
input double            PSARMax                  = 0.4;                 // PSAR Maximum
input int               StochasticK              = 7;                   // Stochastic %K period
input int               StochasticD              = 2;                   // Stochastic %D period
input int               StochasticSlowing        = 2;                   // Stochastic slowing
input int               ATRPeriod                = 8;                   // ATR Period
input double            RiskPercentMaxCustom     = 12;                  // Max risk percentage E.g: 1.2% * 10 = 12 for the ENUM type to be integer
input double            DailyDrawDownLimit       = 6.0;                 // Daily drawdown limit %

//--- Global variables for indicators handles
int psarHandle;
int stochHandle;
int atrHandle;

//--- Arrays for indicator values
double psarBuffer[];
double stochKBuffer[];
double stochDBuffer[];
double atrBuffer[];

//--- Account and symbol info
input double workingEquity; // How much of available equity should be traded with?
double accountEquity;   
double minVolume;
double maxVolume;
double stepVolume;
double tickSize;
double tickValue;
double pointValue;
double lotStep;

//--- Position management variables
ulong lastPositionTicket = 0;
string lastPositionType = "";  // "BUY" or "SELL"
datetime lastTradeTime = 0;
double dailyStartingEquity = 0;
datetime currentDay = 0;

//--- Risk level mapping based on conditions (simplified for demo)
int maxrisk = (int)RiskPercentMaxCustom;
enum ENUM_RISK_LEVEL
{
   RISK_LEVEL_1 = 2,      // 0.2% * 10 risk
   RISK_LEVEL_2 = 4,      // 0.4% * 10 risk  
   RISK_LEVEL_3 = 6,      // 0.6% * 10 risk
   RISK_LEVEL_4 = 8,      // 0.8% * 10 risk
   RISK_LEVEL_5 = 10,     // 1% * 10 risk
   RISK_LEVEL_6 = 12      // 1.2% * 10 risk
};

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   //--- Set up indicator handles as per algorithm step 2 and 3
   Print("Initializing indicators...");
   
   //--- Parabolic SAR (PSAR)
   psarHandle = iSAR(_Symbol, TimeFrame, PSARStep, PSARMax);
   if(psarHandle == INVALID_HANDLE)
   {
      Print("Failed to create PSAR indicator");
      return(INIT_FAILED);
   }
   
   //--- Stochastic Oscillator
   stochHandle = iStochastic(_Symbol, TimeFrame, StochasticK, StochasticD, 
                             StochasticSlowing, MODE_EMA, STO_LOWHIGH);
   if(stochHandle == INVALID_HANDLE)
   {
      Print("Failed to create Stochastic indicator");
      return(INIT_FAILED);
   }
   
   //--- Average True Range (ATR)
   atrHandle = iATR(_Symbol, TimeFrame, ATRPeriod);
   if(atrHandle == INVALID_HANDLE)
   {
      Print("Failed to create ATR indicator");
      return(INIT_FAILED);
   }
   
      
   //--- Set buffers to only collect completed candles (step 5)
   ArraySetAsSeries(psarBuffer, true);
   ArraySetAsSeries(stochKBuffer, true);
   ArraySetAsSeries(stochDBuffer, true);
   ArraySetAsSeries(atrBuffer, true);
      
   //--- Get trading account and pair information (step 6)
   if(!GetAccountAndSymbolInfo())
   {
      Print("Failed to get account or symbol information");
      return(INIT_FAILED);
   }
   
   //--- Initialize daily tracking
   dailyStartingEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   currentDay = TimeCurrent();
   currentDay = StringToTime(TimeToString(currentDay, TIME_DATE));
   
   Print("Initialization successful. Trading on: ", _Symbol, " Timeframe: ", EnumToString(TimeFrame));
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   //--- Release indicator handles
   if(psarHandle != INVALID_HANDLE) IndicatorRelease(psarHandle);
   if(stochHandle != INVALID_HANDLE) IndicatorRelease(stochHandle);
   if(atrHandle != INVALID_HANDLE) IndicatorRelease(atrHandle);
      
   Print("Expert Advisor deinitialized");
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- Update account and symbol info (step 6 refresh)
   GetAccountAndSymbolInfo();
   
   //--- Daily drawdown check (step 13.5)
   if(CheckDailyDrawdown())
   {
      //--- If drawdown limit hit, don't open new trades
      return;
   }
   
   //--- Get current indicator values (only completed candles - step 5)
   if(!GetIndicatorValues())
   {
      Print("Failed to get indicator values");
      return;
   }
   
   //--- Determine lot size based on risk (step 7)
   double lotSize = CalculateLotSize();
   if(lotSize < minVolume) lotSize = minVolume;
   
   //--- Get open positions information (step 8)
   CheckAndManagePositions();
   
   //--- Check for new trading signals (step 9 and 10)
   CheckForSignals(lotSize);
   
   //--- Trailing stop management using PSAR (step 9c, 9d, 10c, 10d)
   ManageTrailingStops();
}

//+------------------------------------------------------------------+
//| Get account and symbol information                               |
//+------------------------------------------------------------------+
bool GetAccountAndSymbolInfo()
{
   //--- Account equity
   accountEquity = (workingEquity < AccountInfoDouble(ACCOUNT_EQUITY) && workingEquity > 0) ? workingEquity : AccountInfoDouble(ACCOUNT_EQUITY);
   
   //--- Symbol trading details
   minVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   maxVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   stepVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   pointValue = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   lotStep = stepVolume;
   
   //--- Set trade object
   trade.SetExpertMagicNumber(123456); // Magic number for identification
   
   return (minVolume > 0);
}

//+------------------------------------------------------------------+
//| Get current indicator values from completed candles             |
//+------------------------------------------------------------------+
bool GetIndicatorValues()
{
   //--- PSAR values (only completed candles)
   if(CopyBuffer(psarHandle, 0, 1, 3, psarBuffer) < 3)
   {
      Print("Failed to copy PSAR values");
      return false;
   }
   
   //--- Stochastic values (main and signal lines)
   if(CopyBuffer(stochHandle, 0, 1, 3, stochKBuffer) < 3 ||
      CopyBuffer(stochHandle, 1, 1, 3, stochDBuffer) < 3)
   {
      Print("Failed to copy Stochastic values");
      return false;
   }
   
   //--- ATR values
   if(CopyBuffer(atrHandle, 0, 1, 3, atrBuffer) < 3)
   {
      Print("Failed to copy ATR values");
      return false;
   }
     
   return true;
}

//+------------------------------------------------------------------+
//| Calculate lot size based on equity and risk - step 7            |
//+------------------------------------------------------------------+
double CalculateLotSize()
{
   //--- Determine risk percentage based on conditions (simplified)
   ENUM_RISK_LEVEL riskLevel = DetermineRiskLevel();
   double riskPercent = riskLevel/10; // 0.2%, 0.5%, 1%, 2%, 5% or 8%
   
   //--- Get ATR value for stop loss distance
   double atrValue = atrBuffer[0];
   if(atrValue <= 0) atrValue = SymbolInfoDouble(_Symbol, SYMBOL_POINT) * 100; // Fallback
   
   //--- Calculate stop loss distance (2 * ATR as example)
   double slDistance = atrValue;
   
   //--- Calculate lot size based on risk
   // Convert to points (not ticks)
   double slPoints = slDistance / pointValue;
   
   // Get point value per lot (this is the key)
   double pointValuePerLot = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE) / 
                             SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE) * pointValue;
   
   // Risk amount in account currency
   double riskAmount = accountEquity * (riskPercent / 100.0);
   
   // Calculate lot size: riskAmount / (slPoints * pointValuePerLot)
   double lotSize = riskAmount / (slPoints * pointValuePerLot);
   
   // Normalize to step volume
   lotSize = NormalizeDouble(lotSize / stepVolume, 0) * stepVolume;
   
   //--- Check min/max
   if(lotSize < minVolume) lotSize = minVolume;
   if(lotSize > maxVolume) lotSize = maxVolume;
   
   return lotSize;
}

//+------------------------------------------------------------------+
//| Determine risk level based on conditions (simplified)           |
//+------------------------------------------------------------------+
ENUM_RISK_LEVEL DetermineRiskLevel()
{
   if(accountEquity <= 100)
     {
      return RISK_LEVEL_1;
     } 
     else if(accountEquity <= 200)
     {
      return RISK_LEVEL_2;
     }
     else if(accountEquity <= 300)
     {
      return RISK_LEVEL_3;
     }
     else if(accountEquity <= 500)
     {
      return RISK_LEVEL_4;
     }
     else if(accountEquity <= 1000)
     {
      return RISK_LEVEL_5;
     }
     else if(accountEquity > 1000 && maxrisk > RISK_LEVEL_6)
     {
       return (ENUM_RISK_LEVEL)maxrisk;
     }
     else
     {
      return RISK_LEVEL_6;
     }
}

//+------------------------------------------------------------------+
//| Check for buy and sell signals - step 9 and 10                  |
//+------------------------------------------------------------------+
void CheckForSignals(double lotSize)
{
   //--- Get current price
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   
   //--- Check buy signal (step 9)
   if(CheckBuySignal() && lastTradeTime != TimeCurrent())
   {
      //--- Check if opposite direction trade exists (step 11)
      if(lastPositionType == "SELL" && lastPositionTicket > 0)
      {
         //--- Close 80% of sell position
         ClosePartialPosition(lastPositionTicket, 0.8);
         
         //--- Reset last position tracking by opening a sell position
         OpenBuyPosition(lotSize, ask);
         lastPositionType = "BUY";
      }
      if(lastPositionType != "BUY")
      {
         //--- Open new buy position
         OpenBuyPosition(lotSize, ask);
      }
   }
   
   //--- Check sell signal (step 10)
   if(CheckSellSignal()  && lastTradeTime != TimeCurrent())
   {
      //--- Check if opposite direction trade exists (step 11)
      if(lastPositionType == "BUY" && lastPositionTicket > 0)
      {
         //--- Close 80% of buy position
         ClosePartialPosition(lastPositionTicket, 0.8);
                           
         //--- Reset last position tracking by opening a sell position
         OpenSellPosition(lotSize, bid);
         lastPositionType = "SELL";
      }
      if(lastPositionType != "SELL")
      {
         //--- Open new sell position
         OpenSellPosition(lotSize, bid);
      }
   }
}

//+------------------------------------------------------------------+
//| Check buy signal conditions - step 9a and 9b                    |
//+------------------------------------------------------------------+
bool CheckBuySignal()
{  
   //--- Stochastic condition
   bool stochCondition = (stochKBuffer[0] > stochDBuffer[0] && stochKBuffer[1] < stochDBuffer[1]);
   
   return (stochCondition);
}

//+------------------------------------------------------------------+
//| Check sell signal conditions - step 10a and 10b                 |
//+------------------------------------------------------------------+
bool CheckSellSignal()
{ 
   //--- Stochastic condition
   bool stochCondition = (stochKBuffer[0] < stochDBuffer[0] && stochKBuffer[1] > stochDBuffer[1]);
   
   return (stochCondition);
}

//+------------------------------------------------------------------+
//| Open buy position - step 9c                                     |
//+------------------------------------------------------------------+
void OpenBuyPosition(double lotSize, double price)
{
   //--- Calculate stop loss and take profit based on ATR
   double stopLoss = price - (atrBuffer[0]);
   
   //--- Normalize stop loss
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   
   //--- Open buy position with stop loss
   if(trade.Buy(lotSize, _Symbol, 0, stopLoss, 0, "New Buy"))
   {
      lastPositionTicket = trade.ResultDeal();
      lastPositionType = "BUY";
      lastTradeTime = TimeCurrent();
      
      Print("Buy position opened. Ticket: ", lastPositionTicket, " SL: ", stopLoss);
   }
   else
   {
      Print("Buy position failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Open sell position - step 10c                                   |
//+------------------------------------------------------------------+
void OpenSellPosition(double lotSize, double price)
{
   //--- Calculate stop loss based on ATR
   double stopLoss = price + (atrBuffer[0]);
   
   //--- Normalize stop loss
   stopLoss = NormalizeDouble(stopLoss, _Digits);
   
   //--- Open sell position with stop loss
   if(trade.Sell(lotSize, _Symbol, 0, stopLoss, 0, "New Sell"))
   {
      lastPositionTicket = trade.ResultDeal();
      lastPositionType = "SELL";
      lastTradeTime = TimeCurrent();
      
      Print("Sell position opened. Ticket: ", lastPositionTicket, " SL: ", stopLoss);
   }
   else
   {
      Print("Sell position failed. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Manage trailing stops using PSAR - step 9c, 9d, 10c, 10d        |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   //--- Get all open positions
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      
      if(!PositionSelectByTicket(ticket)) continue;
      
      //--- Get position details
      string positionType = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? "BUY" : "SELL";
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentStopLoss = PositionGetDouble(POSITION_SL);
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      
      //--- Get current PSAR value
      double psarValue = psarBuffer[0];
      
      //--- For buy positions (step 9c)
      if(positionType == "BUY")
      {
         //--- Check if psar[0] > stop loss and psar[0] < price
         if(psarValue < bid && psarValue > psarBuffer[1])
         {
            if(psarValue > currentStopLoss)
            {
               //--- Modify stop loss to psar[0]
               ModifyPositionStopLoss(ticket, psarValue);
            }
         }         
      }
      
      //--- For sell positions (step 10c)
      if(positionType == "SELL")
      {
         //--- Check if psar[0] < stop loss and psar[0] > price
         if(psarValue > ask && psarValue < psarBuffer[1])
         {
            if(psarValue < currentStopLoss)
            {
               //--- Modify stop loss to psar[0]
               ModifyPositionStopLoss(ticket, psarValue);
            } 
         }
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
      double sl = PositionGetDouble(POSITION_SL);
      
      string symbol = PositionGetString(POSITION_SYMBOL);
      int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
      
      // Round newSL to valid tick size
      newSL = NormalizeDouble(MathRound(newSL / tickSize) * tickSize, digits);
      if(newSL != sl)
        {
         trade.PositionModify(ticket, newSL, tp);
        }      
   }
}

//+------------------------------------------------------------------+
//| Close partial position with proper rounding - step 11 and 12    |
//+------------------------------------------------------------------+
void ClosePartialPosition(ulong ticket, double percentage)
{
   if(!PositionSelectByTicket(ticket)) return;
   
   double volume = PositionGetDouble(POSITION_VOLUME);
   double closeVolume = volume * percentage;
   
   //--- Floor to nearest valid tradable volume (multiple of stepVolume)
   closeVolume = MathFloor(closeVolume / stepVolume) * stepVolume;
   
   //--- Calculate remaining volume
   double remainingVolume = volume - closeVolume;
   
   //--- Check if remaining volume is valid (multiple of stepVolume and >= minVolume or zero)
   bool remainingValid = (remainingVolume == 0) || 
                         (remainingVolume >= minVolume && 
                          MathAbs(remainingVolume / stepVolume - MathRound(remainingVolume / stepVolume)) < 0.0000001);
   
   //--- Check minimum volume requirement for close portion (step 13)
   if(closeVolume < minVolume || !remainingValid)
   {
      //--- Close entire position if partial would cause issues
      if(trade.PositionClose(ticket))
         Print("Entire position closed (invalid partial volumes)");
   }
   else
   {
      //--- Close partial position
      if(trade.PositionClosePartial(ticket, closeVolume))
         Print("Closed ", percentage * 100, "% of position ", ticket);
      else
         Print("Failed to close partial position. Error: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Check and manage all open positions                             |
//+------------------------------------------------------------------+
void CheckAndManagePositions()
{
   //--- Track positions for partial TP (step 12)
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      
      //--- Track most recent position (step 11.5)
      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(openTime > lastTradeTime)
      {
         lastTradeTime = openTime;
         lastPositionTicket = ticket;
         lastPositionType = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? "BUY" : "SELL";
      }
   }
   
   //--- Ensure only one position of each type (step 11.5)
   //--- This is handled by the signal logic - only opening opposite direction
   //--- when conditions are met
}

//+------------------------------------------------------------------+
//| Check daily drawdown - step 13.5                                |
//+------------------------------------------------------------------+
bool CheckDailyDrawdown()
{
   datetime now = TimeCurrent();
   datetime today = StringToTime(TimeToString(now, TIME_DATE));
   
   //--- Reset daily equity at start of new day
   if(today > currentDay)
   {
      currentDay = today;
      dailyStartingEquity = AccountInfoDouble(ACCOUNT_EQUITY);
      Print("New trading day started. Starting equity: ", dailyStartingEquity);
   }
   
   //--- Calculate current drawdown
   double currentEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   double drawdownPercent = 100 - ((currentEquity / dailyStartingEquity) * 100);
   
   //--- Check if drawdown limit exceeded
   if(drawdownPercent >= DailyDrawDownLimit)
   {
      Print("Daily drawdown limit reached. Drawdown: ", drawdownPercent, "%. No new trades.");
      return true;
   }
   
   return false;
}

//+------------------------------------------------------------------+
//| Expert tick function end                                        |
//+------------------------------------------------------------------+