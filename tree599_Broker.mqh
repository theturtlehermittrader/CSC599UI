//+------------------------------------------------------------------+
//|                                               tree599_Broker.mqh  |
//|                                                                   |
//|   tree599 v5.2 - execution layer.                                 |
//|   ALG-7  every selection, modification, deletion and close        |
//|          filters on magic AND symbol.  Magic alone is never       |
//|          sufficient anywhere in this codebase - that was the      |
//|          v3.5 gap, and it is closed here, once, for every caller. |
//|   ALG-18 RETIRED v5.2.  No rule in v5.1 or v5.2 ever issued a     |
//|          partial close - every exit is a full stop-out, a full    |
//|          target fill, or a full force-close under ALG-17a.  The   |
//|          clause and the code path it guarded are both removed,    |
//|          not left dormant (schedule of retirements, item vii).    |
//|   A2-A4 Amendment A take profit: derived from the ACTUAL fill-to- |
//|          stop distance, so it can only be applied AFTER a fill.   |
//|          Set once, never moved.  On a stops-level conflict the    |
//|          unit gets NO target at all rather than a clamped one.    |
//|   NFR-2  broker constraints: stops level, freeze level, volume    |
//|          min/step/max, margin.  On a stops-level conflict the EA  |
//|          ABSTAINS.  It does not manufacture a level the broker    |
//|          will merely tolerate.                                    |
//|   NFR-10 max-spread filter and slippage deviation.                |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_BROKER_MQH
#define TREE599_BROKER_MQH

#include <Trade\Trade.mqh>
#include "tree599_Defs.mqh"
#include "tree599_Context.mqh"

//+------------------------------------------------------------------+
class CBroker
  {
private:
   CTrade            m_trade;
   string            m_symbol;
   long              m_magic;
   SymbolCtx         m_ctx;
   int               m_maxSpreadPts;

public:
                     CBroker(void) { m_symbol = ""; m_magic = 0; m_maxSpreadPts = 0; }

   bool              Init(const string sym, const long magic, const RiskParams &r);
   void              RefreshCtx(void) { T599_LoadSymbolCtx(m_symbol, m_ctx); }
   SymbolCtx         Ctx(void) const { return(m_ctx); }

   //--- market state
   double            Ask(void) const { return(SymbolInfoDouble(m_symbol, SYMBOL_ASK)); }
   double            Bid(void) const { return(SymbolInfoDouble(m_symbol, SYMBOL_BID)); }
   double            SpreadPrice(void) const { return(Ask() - Bid()); }
   int               SpreadPoints(void) const;
   bool              SpreadOK(void) const;

   //--- NFR-2 guards
   double            NormalizeVolume(const double v) const;
   double            StopsDistance(void) const { return((double)m_ctx.stopsLevel * m_ctx.point); }
   double            FreezeDistance(void) const { return((double)m_ctx.freezeLevel * m_ctx.point); }
   bool              StopDistanceOK(const double refPrice, const double sl) const;
   bool              PendingPriceOK(const int dir, const double price) const;
   bool              MarginOK(const int dir, const double vol, const double price) const;

   //--- ALG-7 : ownership.  Nothing else in the EA touches the terminal.
   int               OurPositions(ulong &tickets[]) const;
   int               OurOrders(ulong &tickets[]) const;
   bool              SelectPosition(const ulong t) const;

   //--- actions
   bool              PlaceStop(const int dir, const double price, const double sl,
                               const double vol, const string comment, ulong &ticket);
   bool              ModifyStop(const ulong ticket, const double price, const double sl);
   bool              DeleteOrder(const ulong ticket);
   bool              MarketEntry(const int dir, const double vol, const double sl,
                                 const double tp, const string comment, ulong &ticket);
   bool              SetPositionStop(const ulong ticket, const double sl, const double tp);
   bool              ClosePositionFull(const ulong ticket);

   //--- Amendment A.  Separate from SetPositionStop because a target is
   //--- written ONCE at fill and a stop is rewritten on every ratchet;
   //--- routing both through one call invites the trail to move a
   //--- target that A3 says never moves.
   bool              SetPositionTarget(const ulong ticket, const double tp);
   bool              TargetDistanceOK(const int dir, const double refPrice, const double tp) const;

   string            LastError(void) { return(IntegerToString(m_trade.ResultRetcode()) + " " +
                                              m_trade.ResultRetcodeDescription()); }
  };

//+------------------------------------------------------------------+
bool CBroker::Init(const string sym, const long magic, const RiskParams &r)
  {
   m_symbol       = sym;
   m_magic        = magic;
   m_maxSpreadPts = r.maxSpreadPts;

   if(!T599_LoadSymbolCtx(m_symbol, m_ctx))
     {
      T599_Log(m_magic, "NFR-2", "INIT FAILED: incomplete symbol specification for " + m_symbol);
      return(false);
     }

   m_trade.SetExpertMagicNumber((ulong)m_magic);
   m_trade.SetDeviationInPoints(r.deviationPts);          // NFR-10
   m_trade.SetTypeFillingBySymbol(m_symbol);
   m_trade.SetAsyncMode(false);
   m_trade.LogLevel(LOG_LEVEL_ERRORS);
   return(true);
  }

//+------------------------------------------------------------------+
int CBroker::SpreadPoints(void) const
  {
   if(m_ctx.point <= 0.0) return(INT_MAX);
   return((int)MathRound((Ask() - Bid()) / m_ctx.point));
  }

//+------------------------------------------------------------------+
//| NFR-10 : 0 disables the filter.                                   |
//+------------------------------------------------------------------+
bool CBroker::SpreadOK(void) const
  {
   if(m_maxSpreadPts <= 0) return(true);
   return(SpreadPoints() <= m_maxSpreadPts);
  }

//+------------------------------------------------------------------+
//| Clamp to min / step / max.  Returns 0 when the symbol's own       |
//| minimum cannot be met - the caller must then abstain.             |
//+------------------------------------------------------------------+
double CBroker::NormalizeVolume(const double v) const
  {
   if(m_ctx.stepVol <= 0.0) return(0.0);

   double x = MathFloor(v / m_ctx.stepVol) * m_ctx.stepVol;
   if(x < m_ctx.minVol) x = 0.0;                 // do NOT round UP into unwanted risk
   if(x > m_ctx.maxVol) x = m_ctx.maxVol;

   //--- kill floating-point dust so the broker sees a clean lot size
   const int vd = (m_ctx.stepVol >= 1.0 ? 0 : (m_ctx.stepVol >= 0.1 ? 1 : 2));
   return(NormalizeDouble(x, vd));
  }

//+------------------------------------------------------------------+
//| NFR-2 : the stop must clear SYMBOL_TRADE_STOPS_LEVEL from the     |
//| reference price.  ABSTAIN on conflict - no manufactured level.    |
//+------------------------------------------------------------------+
bool CBroker::StopDistanceOK(const double refPrice, const double sl) const
  {
   if(sl <= 0.0) return(false);
   return(MathAbs(refPrice - sl) >= StopsDistance());
  }

//+------------------------------------------------------------------+
//| A buy-stop must sit ABOVE Ask by at least the stops level; a      |
//| sell-stop BELOW Bid.  If price has already run through the swing  |
//| level, the break happened without us and we do NOT chase it.      |
//+------------------------------------------------------------------+
bool CBroker::PendingPriceOK(const int dir, const double price) const
  {
   const double d = StopsDistance();
   if(dir > 0) return(price >= Ask() + d);
   return(price <= Bid() - d);
  }

//+------------------------------------------------------------------+
bool CBroker::MarginOK(const int dir, const double vol, const double price) const
  {
   double need = 0.0;
   const ENUM_ORDER_TYPE t = (dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   if(!OrderCalcMargin(t, m_symbol, vol, price, need)) return(false);
   return(need <= AccountInfoDouble(ACCOUNT_MARGIN_FREE));
  }

//+------------------------------------------------------------------+
//| ALG-7 : magic AND symbol.  Both, always.                          |
//+------------------------------------------------------------------+
int CBroker::OurPositions(ulong &tickets[]) const
  {
   ArrayResize(tickets, 0);
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC)  != m_magic)  continue;
      if(PositionGetString (POSITION_SYMBOL) != m_symbol) continue;
      ArrayResize(tickets, n + 1);
      tickets[n] = t;
      n++;
     }
   return(n);
  }

//+------------------------------------------------------------------+
int CBroker::OurOrders(ulong &tickets[]) const
  {
   ArrayResize(tickets, 0);
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      const ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC)  != m_magic)  continue;
      if(OrderGetString (ORDER_SYMBOL) != m_symbol) continue;
      ArrayResize(tickets, n + 1);
      tickets[n] = t;
      n++;
     }
   return(n);
  }

//+------------------------------------------------------------------+
bool CBroker::SelectPosition(const ulong t) const
  {
   if(!PositionSelectByTicket(t)) return(false);
   if(PositionGetInteger(POSITION_MAGIC)  != m_magic)  return(false);
   if(PositionGetString (POSITION_SYMBOL) != m_symbol) return(false);
   return(true);
  }

//+------------------------------------------------------------------+
bool CBroker::PlaceStop(const int dir, const double price, const double sl,
                        const double vol, const string comment, ulong &ticket)
  {
   ticket = 0;
   if(vol <= 0.0) return(false);

   const double p = NormalizeDouble(price, m_ctx.digits);
   const double s = NormalizeDouble(sl,    m_ctx.digits);

   if(!PendingPriceOK(dir, p))
     {
      T599_Log(m_magic, "NFR-2", "ABSTAIN: " + T599_DirToString(dir) + "-stop at " +
               DoubleToString(p, m_ctx.digits) + " is inside the stops level of the market. " +
               "The break has already happened - the EA does not chase it.");
      return(false);
     }
   if(!StopDistanceOK(p, s))
     {
      T599_Log(m_magic, "NFR-2", "ABSTAIN: stop " + DoubleToString(s, m_ctx.digits) +
               " is within " + IntegerToString(m_ctx.stopsLevel) + " points of entry " +
               DoubleToString(p, m_ctx.digits) + ". No level is manufactured.");
      return(false);
     }
   if(!MarginOK(dir, vol, p))
     {
      T599_Log(m_magic, "NFR-2", "ABSTAIN: insufficient free margin for " +
               DoubleToString(vol, 2) + " lots. Lower the risk percentage.");
      return(false);
     }

   const bool ok = (dir > 0)
      ? m_trade.BuyStop (vol, p, m_symbol, s, 0.0, ORDER_TIME_GTC, 0, comment)
      : m_trade.SellStop(vol, p, m_symbol, s, 0.0, ORDER_TIME_GTC, 0, comment);

   if(!ok)
     {
      T599_Log(m_magic, "ALG-11b", "pending " + T599_DirToString(dir) + "-stop REJECTED: " + LastError());
      return(false);
     }

   ticket = m_trade.ResultOrder();
   return(true);
  }

//+------------------------------------------------------------------+
bool CBroker::ModifyStop(const ulong ticket, const double price, const double sl)
  {
   if(!OrderSelect(ticket)) return(false);
   if(OrderGetInteger(ORDER_MAGIC)  != m_magic)  return(false);   // ALG-7
   if(OrderGetString (ORDER_SYMBOL) != m_symbol) return(false);

   const double p = NormalizeDouble(price, m_ctx.digits);
   const double s = NormalizeDouble(sl,    m_ctx.digits);

   //--- NFR-2 freeze level: inside it the broker forbids modification.
   //--- Not an error - just try again on the next bar.
   const double ref = (OrderGetInteger(ORDER_TYPE) == ORDER_TYPE_BUY_STOP ? Ask() : Bid());
   if(MathAbs(ref - OrderGetDouble(ORDER_PRICE_OPEN)) < FreezeDistance()) return(false);

   const int dir = (OrderGetInteger(ORDER_TYPE) == ORDER_TYPE_BUY_STOP ? 1 : -1);
   if(!PendingPriceOK(dir, p) || !StopDistanceOK(p, s)) return(false);

   if(!m_trade.OrderModify(ticket, p, s, 0.0, ORDER_TIME_GTC, 0))
     {
      T599_Log(m_magic, "ALG-11c", "pending modify failed on #" +
               IntegerToString((long)ticket) + ": " + LastError());
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
bool CBroker::DeleteOrder(const ulong ticket)
  {
   if(!OrderSelect(ticket)) return(false);
   if(OrderGetInteger(ORDER_MAGIC)  != m_magic)  return(false);   // ALG-7
   if(OrderGetString (ORDER_SYMBOL) != m_symbol) return(false);
   return(m_trade.OrderDelete(ticket));
  }

//+------------------------------------------------------------------+
bool CBroker::MarketEntry(const int dir, const double vol, const double sl,
                          const double tp, const string comment, ulong &ticket)
  {
   ticket = 0;
   if(vol <= 0.0) return(false);

   const double ref = (dir > 0 ? Ask() : Bid());
   const double s   = NormalizeDouble(sl, m_ctx.digits);
   const double t   = (tp > 0.0 ? NormalizeDouble(tp, m_ctx.digits) : 0.0);

   if(!StopDistanceOK(ref, s))
     {
      T599_Log(m_magic, "NFR-2", "ABSTAIN: breakout stop is inside the stops level.");
      return(false);
     }
   if(!MarginOK(dir, vol, ref))
     {
      T599_Log(m_magic, "NFR-2", "ABSTAIN: insufficient free margin for the breakout unit.");
      return(false);
     }

   const bool ok = (dir > 0)
      ? m_trade.Buy (vol, m_symbol, 0.0, s, t, comment)
      : m_trade.Sell(vol, m_symbol, 0.0, s, t, comment);

   if(!ok)
     {
      T599_Log(m_magic, "ALG-13a", "breakout entry REJECTED: " + LastError());
      return(false);
     }

   ticket = m_trade.ResultOrder();
   return(true);
  }

//+------------------------------------------------------------------+
//| Ratchet-only stop application, with the NFR-2 abstain built in.   |
//+------------------------------------------------------------------+
bool CBroker::SetPositionStop(const ulong ticket, const double sl, const double tp)
  {
   if(!SelectPosition(ticket)) return(false);

   const int    type = (int)PositionGetInteger(POSITION_TYPE);
   const double ref  = (type == POSITION_TYPE_BUY ? Bid() : Ask());
   const double s    = NormalizeDouble(sl, m_ctx.digits);

   //--- NFR-2 : the proposed stop must clear the stops level from the
   //--- CURRENT market price, or the broker rejects the modification.
   //--- On conflict we ABSTAIN: the stop simply does not tighten this
   //--- tick.  We never clamp it to the boundary, because a clamped
   //--- stop is a level the strategy never chose.
   if(!StopDistanceOK(ref, s)) return(false);

   return(m_trade.PositionModify(ticket, s, tp));
  }

//+------------------------------------------------------------------+
bool CBroker::ClosePositionFull(const ulong ticket)
  {
   if(!SelectPosition(ticket)) return(false);
   if(!m_trade.PositionClose(ticket))
     {
      T599_Log(m_magic, "ALG-17a", "force-close failed on #" +
               IntegerToString((long)ticket) + ": " + LastError());
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Amendment A4 : a target must clear the stops level from the       |
//| CURRENT market price, exactly as a stop must.                     |
//+------------------------------------------------------------------+
bool CBroker::TargetDistanceOK(const int dir, const double refPrice, const double tp) const
  {
   if(tp <= 0.0) return(false);
   if(dir > 0 && tp <= refPrice) return(false);        // a long target sits ABOVE
   if(dir < 0 && tp >= refPrice) return(false);
   return(MathAbs(tp - refPrice) >= StopsDistance());
  }

//+------------------------------------------------------------------+
//| Amendment A2 / A4 : write the take profit once, at fill.          |
//|                                                                   |
//| The existing stop is read back from the position and rewritten    |
//| unchanged, because PositionModify sets both fields together and   |
//| passing 0.0 for the stop would DELETE it.  That is the one way    |
//| this call could do harm, so it is done explicitly rather than     |
//| relying on the caller to supply the right stop.                   |
//|                                                                   |
//| On a stops-level conflict the unit gets no target at all.  A4 is  |
//| explicit that the target is not clamped to the boundary: a        |
//| clamped target is a level the strategy never chose, and the same  |
//| abstention rule already governs every stop in this class.         |
//+------------------------------------------------------------------+
bool CBroker::SetPositionTarget(const ulong ticket, const double tp)
  {
   if(!SelectPosition(ticket)) return(false);

   const int    type = (int)PositionGetInteger(POSITION_TYPE);
   const int    dir  = (type == POSITION_TYPE_BUY ? T599_BULL : T599_BEAR);
   const double sl   = PositionGetDouble(POSITION_SL);
   const double ref  = (dir > 0 ? Bid() : Ask());
   const double t    = NormalizeDouble(tp, m_ctx.digits);

   if(!TargetDistanceOK(dir, ref, t))
     {
      T599_Log(m_magic, "A4", "ABSTAIN: target " + DoubleToString(t, m_ctx.digits) +
               " for #" + IntegerToString((long)ticket) + " is within " +
               IntegerToString(m_ctx.stopsLevel) + " points of the market at " +
               DoubleToString(ref, m_ctx.digits) +
               ". The unit runs with NO target rather than a clamped one, and rides its trail.");
      return(false);
     }

   if(!m_trade.PositionModify(ticket, sl, t))
     {
      T599_Log(m_magic, "A2", "target REJECTED on #" + IntegerToString((long)ticket) +
               ": " + LastError());
      return(false);
     }
   return(true);
  }

#endif // TREE599_BROKER_MQH
//+------------------------------------------------------------------+
