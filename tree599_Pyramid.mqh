//+------------------------------------------------------------------+
//|                                              tree599_Pyramid.mqh  |
//|                                                                   |
//|   tree599 v5.2 - pyramid manager (ALG-12, ALG-15, Amendment A).   |
//|                                                                   |
//|   Owns the unit registry: who we hold, in which direction, at     |
//|   what R, and which of them is still an un-adopted breakout unit. |
//|   Everything here is rebuilt from the broker's own records on     |
//|   every refresh (NFR-1) - the EA keeps no shadow book that could  |
//|   drift out of step with reality.                                 |
//|                                                                   |
//|   The one thing the broker CANNOT tell us is a unit's INITIAL     |
//|   stop, because the trailing ensemble overwrites POSITION_SL.     |
//|   That is the R anchor the 1.5R gate measures against, so it is   |
//|   resolved once, in this order:                                   |
//|                                                                   |
//|      1. the persisted key (NFR-1)                                 |
//|      2. the SL of the order that OPENED the position, from        |
//|         history - authoritative, and survives a wiped GV table    |
//|      3. nothing.  The unit is marked UNANCHORED and the gate      |
//|         REFUSES to add on top of it.  Abstain over invent: an     |
//|         unknown R must never be guessed at, because guessing low  |
//|         opens the gate early and pyramids into a losing stack.    |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_PYRAMID_MQH
#define TREE599_PYRAMID_MQH

#include "tree599_Defs.mqh"
#include "tree599_Broker.mqh"
#include "tree599_Persist.mqh"

//+------------------------------------------------------------------+
class CPyramid
  {
private:
   CBroker          *m_brk;
   CPersist         *m_ps;
   string            m_symbol;
   long              m_magic;
   ENUM_TIMEFRAMES   m_tf;
   EntryParams       m_p;

   int               m_hATR;           // M5 ATR, to reconstruct each unit's entry ATR
   Unit              m_units[];

   bool              Find(const ulong t, int &idx) const;
   double            HistoryInitialSL(const long posId) const;
   double            ReconstructEntryATR(const datetime openTime) const;
   void              Resolve(Unit &u);

public:
                     CPyramid(void) { m_brk = NULL; m_ps = NULL; m_hATR = INVALID_HANDLE; }

   bool              Init(const string sym, const long magic, const EntryParams &p,
                          CBroker *brk, CPersist *ps);
   void              Release(void);

   void              Refresh(void);

   int               Total(void) const { return(ArraySize(m_units)); }
   bool              At(const int i, Unit &u) const;
   void              LiveTickets(ulong &out[]) const;

   int               CountTrend(const int dir) const;      // adopted units included
   bool              MostRecentTrend(const int dir, Unit &u) const;
   bool              RangeUnit(Unit &u) const;             // the un-adopted breakout unit, if any

   bool              CapOK(const int dir) const;                                 // ALG-12c
   bool              GateOpen(const int dir, const double px, string &why) const;// ALG-12b
   double            GateProgressR(const int dir, const double px) const;

   void              Adopt(const ulong ticket);                                  // ALG-15

   //--- Amendment A.  Called from the tick layer straight after Refresh().
   void              ApplyTargets(const double takeProfitR);
  };

//+------------------------------------------------------------------+
bool CPyramid::Init(const string sym, const long magic, const EntryParams &p,
                    CBroker *brk, CPersist *ps)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;
   m_tf     = p.tf;
   m_brk    = brk;
   m_ps     = ps;
   if(m_brk == NULL || m_ps == NULL) return(false);

   m_hATR = iATR(m_symbol, m_tf, m_p.atrPeriod);          // NFR-9: created once
   if(m_hATR == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-9", "INIT FAILED: could not create the entry-timeframe ATR handle.");
      return(false);
     }
   ArrayResize(m_units, 0);
   return(true);
  }

//+------------------------------------------------------------------+
void CPyramid::Release(void)
  {
   if(m_hATR != INVALID_HANDLE) { IndicatorRelease(m_hATR); m_hATR = INVALID_HANDLE; }
  }

//+------------------------------------------------------------------+
bool CPyramid::Find(const ulong t, int &idx) const
  {
   for(int i = 0; i < ArraySize(m_units); i++)
      if(m_units[i].ticket == t) { idx = i; return(true); }
   idx = -1;
   return(false);
  }

//+------------------------------------------------------------------+
//| The SL attached to the order that opened this position.  MT5      |
//| keeps it in the order history even after the trailing ensemble    |
//| has moved POSITION_SL, which makes it the one truly authoritative |
//| record of the unit's original risk.                               |
//+------------------------------------------------------------------+
double CPyramid::HistoryInitialSL(const long posId) const
  {
   if(posId == 0) return(0.0);
   if(!HistorySelectByPosition(posId)) return(0.0);

   datetime earliest = 0;
   double   sl       = 0.0;

   const int total = HistoryOrdersTotal();
   for(int i = 0; i < total; i++)
     {
      const ulong ot = HistoryOrderGetTicket(i);
      if(ot == 0) continue;
      if(HistoryOrderGetInteger(ot, ORDER_POSITION_ID) != posId) continue;

      const datetime ts = (datetime)HistoryOrderGetInteger(ot, ORDER_TIME_SETUP);
      if(earliest == 0 || ts < earliest)
        {
         earliest = ts;
         sl       = HistoryOrderGetDouble(ot, ORDER_SL);
        }
     }
   return(sl);
  }

//+------------------------------------------------------------------+
//| ALG-11e / ALG-6b : the stop was cut from ATR(break_bar - 1).      |
//| The fill bar IS the break bar, so the ATR we want is the one on   |
//| the bar immediately before it.  Nothing needs persisting: the     |
//| position's own open time tells us exactly which bar that was.     |
//+------------------------------------------------------------------+
double CPyramid::ReconstructEntryATR(const datetime openTime) const
  {
   if(m_hATR == INVALID_HANDLE || openTime == 0) return(0.0);

   const int fillShift = iBarShift(m_symbol, m_tf, openTime, false);
   if(fillShift < 0) return(0.0);

   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(m_hATR, 0, fillShift + 1, 1, buf) < 1) return(0.0);
   return(buf[0]);
  }

//+------------------------------------------------------------------+
void CPyramid::Resolve(Unit &u)
  {
   u.anchored = false;

   //--- 1. persisted anchor
   const string key = m_ps.KeySL(u.ticket);
   if(m_ps.Has(key))
     {
      u.initialSL = m_ps.Get(key, 0.0);
      u.anchored  = (u.initialSL > 0.0);
     }

   //--- 2. the opening order's SL, from history
   if(!u.anchored)
     {
      long posId = 0;
      if(m_brk.SelectPosition(u.ticket))
         posId = PositionGetInteger(POSITION_IDENTIFIER);

      const double sl = HistoryInitialSL(posId);
      if(sl > 0.0)
        {
         u.initialSL = sl;
         u.anchored  = true;
         m_ps.Set(key, sl);
         T599_Log(m_magic, "ALG-12b", "R anchor for #" + IntegerToString((long)u.ticket) +
                  " read from the opening order: " + DoubleToString(sl, _Digits));
        }
     }

   //--- 3. abstain
   if(!u.anchored)
     {
      u.initialSL = 0.0;
      T599_Log(m_magic, "ALG-12b", "WARNING: #" + IntegerToString((long)u.ticket) +
               " has no recoverable R anchor. The pyramid gate will NOT add on top of it, " +
               "and the ATR-step trail is disabled for it. PSAR and structure trails still apply.");
     }

   u.entryATR = ReconstructEntryATR(u.openTime);
  }

//+------------------------------------------------------------------+
//| Rebuilt from the broker on every call.  Volatile fields (stop,    |
//| target, volume) are re-read; the expensive anchor resolution runs |
//| exactly once per ticket, the first time we ever see it.           |
//+------------------------------------------------------------------+
void CPyramid::Refresh(void)
  {
   ulong live[];
   const int n = m_brk.OurPositions(live);

   Unit next[];
   ArrayResize(next, 0);

   for(int i = 0; i < n; i++)
     {
      const ulong t = live[i];
      if(!m_brk.SelectPosition(t)) continue;

      Unit u;
      int  old = -1;
      const bool known = Find(t, old);

      u.ticket     = t;
      u.dir        = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? T599_BULL : T599_BEAR);
      u.volume     = PositionGetDouble(POSITION_VOLUME);
      u.entryPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      u.currentSL  = PositionGetDouble(POSITION_SL);
      u.currentTP  = PositionGetDouble(POSITION_TP);
      u.openTime   = (datetime)PositionGetInteger(POSITION_TIME);

      //--- ALG-13/15 : origin.  A breakout unit stops being one the moment
      //--- it is adopted, and adoption cannot live in the comment because
      //--- MT5 will not rewrite a position comment.
      const string cmt = PositionGetString(POSITION_COMMENT);
      const bool   tagged = (StringFind(cmt, T599_TAG_RANGE) >= 0);
      u.isRange = (tagged && !m_ps.Has(m_ps.KeyAdopt(t)));

      if(known)
        {
         u.initialSL = m_units[old].initialSL;
         u.entryATR  = m_units[old].entryATR;
         u.anchored  = m_units[old].anchored;
        }
      else
        {
         Resolve(u);
        }

      const int k = ArraySize(next);
      ArrayResize(next, k + 1);
      next[k] = u;
     }

   ArrayResize(m_units, ArraySize(next));
   for(int i = 0; i < ArraySize(next); i++) m_units[i] = next[i];
  }

//+------------------------------------------------------------------+
bool CPyramid::At(const int i, Unit &u) const
  {
   if(i < 0 || i >= ArraySize(m_units)) return(false);
   u = m_units[i];
   return(true);
  }

//+------------------------------------------------------------------+
void CPyramid::LiveTickets(ulong &out[]) const
  {
   const int n = ArraySize(m_units);
   ArrayResize(out, n);
   for(int i = 0; i < n; i++) out[i] = m_units[i].ticket;
  }

//+------------------------------------------------------------------+
//| Pyramid units only.  An un-adopted breakout unit is NOT a pyramid |
//| unit: it does not gate an add and it does not count toward the    |
//| cap until ALG-15 adopts it.                                       |
//+------------------------------------------------------------------+
int CPyramid::CountTrend(const int dir) const
  {
   int n = 0;
   for(int i = 0; i < ArraySize(m_units); i++)
      if(!m_units[i].isRange && m_units[i].dir == dir) n++;
   return(n);
  }

//+------------------------------------------------------------------+
bool CPyramid::MostRecentTrend(const int dir, Unit &u) const
  {
   datetime best = 0;
   int      idx  = -1;
   for(int i = 0; i < ArraySize(m_units); i++)
     {
      if(m_units[i].isRange)          continue;
      if(m_units[i].dir != dir)       continue;
      if(m_units[i].openTime >= best) { best = m_units[i].openTime; idx = i; }
     }
   if(idx < 0) return(false);
   u = m_units[idx];
   return(true);
  }

//+------------------------------------------------------------------+
bool CPyramid::RangeUnit(Unit &u) const
  {
   for(int i = 0; i < ArraySize(m_units); i++)
      if(m_units[i].isRange) { u = m_units[i]; return(true); }
   return(false);
  }

//+------------------------------------------------------------------+
//| ALG-12c : 0 means unlimited.                                      |
//+------------------------------------------------------------------+
bool CPyramid::CapOK(const int dir) const
  {
   if(m_p.maxPyramidUnits <= 0) return(true);
   return(CountTrend(dir) < m_p.maxPyramidUnits);
  }

//+------------------------------------------------------------------+
//| ALG-12b : the add's pending order lives only while the MOST       |
//| RECENT open unit is at least 1.5R in profit, judged at bar close. |
//|                                                                   |
//| With no unit open, this is the BASE entry of ALG-11 and there is  |
//| no gate at all.  With a unit open whose R we cannot establish, we |
//| refuse - an unknown denominator is not a passing grade.           |
//+------------------------------------------------------------------+
bool CPyramid::GateOpen(const int dir, const double px, string &why) const
  {
   Unit u;
   if(!MostRecentTrend(dir, u))
     {
      why = "base unit (ALG-11) - no gate applies";
      return(true);
     }
   if(!u.anchored)
     {
      why = "ABSTAIN - R unknown on #" + IntegerToString((long)u.ticket);
      return(false);
     }

   const double R = MathAbs(u.entryPrice - u.initialSL);
   if(R <= 0.0)
     {
      why = "ABSTAIN - R is zero on #" + IntegerToString((long)u.ticket);
      return(false);
     }

   const double profit = (dir > 0 ? px - u.entryPrice : u.entryPrice - px);
   const double inR    = profit / R;

   why = DoubleToString(inR, 2) + "R on #" + IntegerToString((long)u.ticket) +
         " (needs " + DoubleToString(m_p.pyramidGateR, 2) + "R)";

   return(inR >= m_p.pyramidGateR);
  }

//+------------------------------------------------------------------+
double CPyramid::GateProgressR(const int dir, const double px) const
  {
   Unit u;
   if(!MostRecentTrend(dir, u)) return(0.0);
   if(!u.anchored)              return(0.0);
   const double R = MathAbs(u.entryPrice - u.initialSL);
   if(R <= 0.0)                 return(0.0);
   return((dir > 0 ? px - u.entryPrice : u.entryPrice - px) / R);
  }

//+------------------------------------------------------------------+
//| ALG-15b : the breakout unit becomes pyramid unit 1.  Its size and |
//| open P/L carry over untouched, and ALG-15c keeps its original     |
//| 1.5-ATR stop as the floor - so the R anchor is already correct    |
//| and nothing about the position itself changes here.  All that     |
//| happens is that it stops being a breakout unit.                   |
//+------------------------------------------------------------------+
void CPyramid::Adopt(const ulong ticket)
  {
   m_ps.Set(m_ps.KeyAdopt(ticket), 1.0);

   int idx = -1;
   if(Find(ticket, idx)) m_units[idx].isRange = false;

   T599_Log(m_magic, "ALG-15b", "ADOPTED #" + IntegerToString((long)ticket) +
            " as pyramid unit 1. It keeps its 1.5-ATR stop as the floor and joins the " +
            "three-logic trailing ensemble. Ratchet-only, so adoption can only tighten it.");
  }

//+------------------------------------------------------------------+
//| Amendment A2 / A3 : apply the take profit ONCE, at fill.          |
//|                                                                   |
//| It has to live here rather than in the entry layer because the    |
//| target is measured off the ACTUAL fill-to-stop distance, and a    |
//| trend unit's fill price is unknown until the broker fills the     |
//| resting pending order - which can happen at any tick, on any bar. |
//| This class is already the place that notices a ticket for the     |
//| first time, so it is the place that can act on the fill promptly  |
//| rather than at the next bar close.                                |
//|                                                                   |
//| Two exclusions, both deliberate:                                  |
//|                                                                   |
//|   - Un-adopted BREAKOUT units are skipped. They already carry the |
//|     ALG-13d target derived from InpRangeRR, attached at market    |
//|     entry, and a position has exactly one target. The two inputs  |
//|     govern disjoint sets of units, which is what allows A5 and    |
//|     ALG-15c to coexist rather than contradict.                    |
//|                                                                   |
//|   - Un-anchored units are skipped. Without a recoverable initial  |
//|     stop there is no R to multiply, and inventing one would put a |
//|     target at a price the strategy never chose. Abstain over      |
//|     invent, exactly as the 1.5R gate does with the same unit.     |
//|                                                                   |
//| The marker records the ATTEMPT. A target refused at the stops     |
//| level (A4) is not retried, because A3 fixes the target at fill    |
//| and a later retry would place it from a different market price -  |
//| which is moving it.                                               |
//+------------------------------------------------------------------+
void CPyramid::ApplyTargets(const double takeProfitR)
  {
   if(takeProfitR <= 0.0) return;                 // A1 : 0.0 is the inert default

   for(int i = 0; i < ArraySize(m_units); i++)
     {
      Unit u = m_units[i];

      if(u.isRange)          continue;            // ALG-13d governs these
      if(!u.anchored)        continue;            // no R, no target
      if(u.currentTP > 0.0)  continue;            // already has one
      if(m_ps.Has(m_ps.KeyTP(u.ticket))) continue;

      const double R = MathAbs(u.entryPrice - u.initialSL);
      if(R <= 0.0) continue;

      const double tp = (u.dir > 0 ? u.entryPrice + takeProfitR * R
                                   : u.entryPrice - takeProfitR * R);

      m_ps.Set(m_ps.KeyTP(u.ticket), 1.0);        // mark BEFORE trying: one attempt only

      if(m_brk.SetPositionTarget(u.ticket, tp))
        {
         m_units[i].currentTP = tp;
         T599_Log(m_magic, "A2", "target set on #" + IntegerToString((long)u.ticket) + " " +
                  T599_DirToString(u.dir) + " at " + DoubleToString(tp, _Digits) +
                  "  (" + DoubleToString(takeProfitR, 2) + "R off the actual fill-to-stop " +
                  "distance of " + DoubleToString(R, _Digits) + "). Set once; never moved.");
        }
     }
  }

#endif // TREE599_PYRAMID_MQH
//+------------------------------------------------------------------+
