//+------------------------------------------------------------------+
//|                                              tree599_Context.mqh  |
//|                                                                   |
//|   tree599 v5.2 - broker / account context and the OnInit guards.  |
//|   NFR-2 (broker constraints), NFR-3 (hedging only),               |
//|   NFR-4 (instance isolation), NFR-6 (timeframes), NFR-11 (stamp), |
//|   NFR-14 (the engine version pinned into the stamp).              |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_CONTEXT_MQH
#define TREE599_CONTEXT_MQH

#include "tree599_Defs.mqh"

//+------------------------------------------------------------------+
//| NFR-2 : every broker constraint the trade layer must respect,     |
//| read once and carried around.  The entry / sizing / trailing      |
//| modules will consume this; the probe only reports it.             |
//+------------------------------------------------------------------+
struct SymbolCtx
  {
   double            point;
   int               digits;
   double            minVol;
   double            maxVol;
   double            stepVol;
   double            tickSize;
   double            tickValue;
   double            contractSize;
   long              stopsLevel;      // SYMBOL_TRADE_STOPS_LEVEL, in points
   long              freezeLevel;     // SYMBOL_TRADE_FREEZE_LEVEL, in points
  };

//+------------------------------------------------------------------+
bool T599_LoadSymbolCtx(const string sym, SymbolCtx &c)
  {
   c.point        = SymbolInfoDouble (sym, SYMBOL_POINT);
   c.digits       = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   c.minVol       = SymbolInfoDouble (sym, SYMBOL_VOLUME_MIN);
   c.maxVol       = SymbolInfoDouble (sym, SYMBOL_VOLUME_MAX);
   c.stepVol      = SymbolInfoDouble (sym, SYMBOL_VOLUME_STEP);
   c.tickSize     = SymbolInfoDouble (sym, SYMBOL_TRADE_TICK_SIZE);
   c.tickValue    = SymbolInfoDouble (sym, SYMBOL_TRADE_TICK_VALUE);
   c.contractSize = SymbolInfoDouble (sym, SYMBOL_TRADE_CONTRACT_SIZE);
   c.stopsLevel   = SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL);
   c.freezeLevel  = SymbolInfoInteger(sym, SYMBOL_TRADE_FREEZE_LEVEL);

   return(c.point > 0.0 && c.minVol > 0.0 && c.stepVol > 0.0 && c.tickSize > 0.0);
  }

//+------------------------------------------------------------------+
//| NFR-3 : hedging accounts only.  Pyramiding and the adoption       |
//| rewrite both assume independent position tickets; on a netting    |
//| account they would silently net into one line and the trailing    |
//| ensemble would manage a fiction.                                  |
//+------------------------------------------------------------------+
bool T599_IsHedgingAccount(void)
  {
   const ENUM_ACCOUNT_MARGIN_MODE m =
      (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE);
   return(m == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
  }

//+------------------------------------------------------------------+
//| NFR-4 : instance isolation.  Fail init if this magic number is    |
//| already in use on a DIFFERENT symbol - that means two instances   |
//| were given the same magic, and every position filter in the EA    |
//| would then be ambiguous.                                          |
//|                                                                   |
//| Note the filter is on magic AND symbol.  Magic alone is never     |
//| sufficient anywhere in this codebase.                             |
//+------------------------------------------------------------------+
bool T599_MagicCollision(const long magic, const string sym, string &conflict)
  {
   conflict = "";

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(PositionGetTicket(i) == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      const string s = PositionGetString(POSITION_SYMBOL);
      if(s != sym) { conflict = s; return(true); }
     }

   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      if(OrderGetTicket(i) == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) != magic) continue;
      const string s = OrderGetString(ORDER_SYMBOL);
      if(s != sym) { conflict = s; return(true); }
     }

   return(false);
  }

//+------------------------------------------------------------------+
//| NFR-6 : timeframe configurability, fully decoupled from the chart.|
//+------------------------------------------------------------------+
bool T599_ValidTimeframe(const ENUM_TIMEFRAMES tf)
  {
   return(tf != PERIOD_CURRENT && PeriodSeconds(tf) > 0);
  }

string T599_TFName(const ENUM_TIMEFRAMES tf)
  {
   return(StringSubstr(EnumToString(tf), 7));        // strip "PERIOD_"
  }

//+------------------------------------------------------------------+
//| NFR-11d : the identity stamp, logged once at init.                |
//|                                                                   |
//| AMENDED v5.2.  NFR-14c requires the pinned market structure       |
//| engine version to appear here, so that the coupling between this  |
//| EA and a separately compiled indicator is visible in every        |
//| session's audit trail rather than inferred.  The instrumentation  |
//| version rides alongside it for the same reason: it can be revised |
//| without implying an algorithm change, so the reader of a log has  |
//| to be told which one produced the data.                           |
//+------------------------------------------------------------------+
string T599_IdentityStamp(const string sym, const long magic,
                          const ENUM_TIMEFRAMES entryTF,
                          const ENUM_TIMEFRAMES regimeTF,
                          const bool hedging)
  {
   return(T599_NAME + " v" + T599_VERSION +
          " | " + sym +
          " | magic "  + IntegerToString(magic) +
          " | entry "  + T599_TFName(entryTF) +
          " | regime " + T599_TFName(regimeTF) +
          " | engine " + T599_MS_VERSION +
          " | instr "  + T599_INSTR_VERSION +
          " | " + (hedging ? "hedging OK" : "NETTING"));
  }

#endif // TREE599_CONTEXT_MQH
//+------------------------------------------------------------------+
