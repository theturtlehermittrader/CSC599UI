//+------------------------------------------------------------------+
//|                                              tree599_Persist.mqh  |
//|                                                                   |
//|   tree599 v5.2 - state persistence (NFR-1g, NFR-5).               |
//|                                                                   |
//|   NFR-1 draws a clean line: whatever can be RECOMPUTED is         |
//|   recomputed (the H1 latch, by replay), and whatever can be READ  |
//|   BACK from the broker is read back (open positions, their stops, |
//|   their volumes).  Only what is neither recomputable nor readable |
//|   gets written here:                                              |
//|                                                                   |
//|      sl_<ticket>    the unit's INITIAL stop - its R anchor.  Once |
//|                     the trailing ensemble moves POSITION_SL, the  |
//|                     original distance is gone from the broker's   |
//|                     record and the 1.5R pyramid gate (ALG-12b)    |
//|                     has nothing to measure against.               |
//|      adopt_<ticket> ALG-15: this breakout unit is now pyramid     |
//|                     unit 1.  MT5 cannot rewrite a position        |
//|                     comment, so adoption cannot live there.       |
//|      day*           ALG-19: the day's opening equity and whether  |
//|                     the breaker has already tripped today.        |
//|                                                                   |
//|   RETIRED v5.2.  The m5* keys are gone.  They carried the ALG-14  |
//|   mode-switch state machine's progress - the two-consecutive-     |
//|   swing test, the pivot, and the re-arm timestamp - and that      |
//|   machine is retired in full.  Routing inside a ranging regime    |
//|   now follows the entry-timeframe engine bias, which is published |
//|   rather than accumulated, so there is nothing left to persist.   |
//|   NFR-1g reduces the persisted set to exactly three things: the   |
//|   1.5R gate anchor, the adoption flag, and the daily breaker.     |
//|                                                                   |
//|   The instrumentation persists NOTHING through this module.  Its  |
//|   continuity across restarts is by CSV append alone (BLD Part A). |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_PERSIST_MQH
#define TREE599_PERSIST_MQH

#include "tree599_Defs.mqh"

//+------------------------------------------------------------------+
class CPersist
  {
private:
   string            m_prefix;
   long              m_magic;
   bool              m_ready;

public:
                     CPersist(void) { m_prefix = ""; m_magic = 0; m_ready = false; }

   //--- NFR-5 : every key this EA owns is namespaced by magic AND symbol,
   //--- so two instances on the same terminal can never collide.
   bool              Init(const long magic, const string sym)
     {
      m_magic  = magic;
      string s = sym;
      if(StringLen(s) > 12) s = StringSubstr(s, 0, 12);
      m_prefix = T599_NAME + "_" + IntegerToString(magic) + "_" + s + "_";
      m_ready  = (StringLen(m_prefix) < 40);       // GV names cap at 63 chars
      if(!m_ready)
         T599_Log(magic, "NFR-5", "INIT FAILED: state namespace prefix too long: " + m_prefix);
      return(m_ready);
     }

   string            Prefix(void) const { return(m_prefix); }

   bool              Has(const string k) const
     { return(GlobalVariableCheck(m_prefix + k)); }

   double            Get(const string k, const double def) const
     {
      const string n = m_prefix + k;
      if(!GlobalVariableCheck(n)) return(def);
      return(GlobalVariableGet(n));
     }

   void              Set(const string k, const double v)
     { GlobalVariableSet(m_prefix + k, v); }

   void              Del(const string k)
     { if(GlobalVariableCheck(m_prefix + k)) GlobalVariableDel(m_prefix + k); }

   //--- per-unit keys
   string            KeySL(const ulong t)    const { return("sl_"    + IntegerToString((long)t)); }
   string            KeyAdopt(const ulong t) const { return("adopt_" + IntegerToString((long)t)); }

   //--- Amendment A3 : the take profit is written ONCE and never moved.
   //--- This marks the attempt, not the success, so a unit whose target
   //--- was refused at the stops level (A4) is not retried on every
   //--- tick for the rest of its life.
   string            KeyTP(const ulong t)    const { return("tp_"    + IntegerToString((long)t)); }

   //--- ALG-16 trail snapshots, one per unit.  psar0 and struct0 are the
   //--- member reference levels frozen at fill (A.2); lockR is the
   //--- monotone locked-profit high the R-ladder ratchet must never emit
   //--- below (B.3.1).  Persisted so the trail survives a terminal
   //--- restart mid-trade rather than re-snapshotting against a market
   //--- that has already moved - which would defeat the eligibility gate.
   string            KeyPsar0(const ulong t)   const { return("ps0_"  + IntegerToString((long)t)); }
   string            KeyStruct0(const ulong t) const { return("st0_"  + IntegerToString((long)t)); }
   string            KeyLockR(const ulong t)   const { return("lck_"  + IntegerToString((long)t)); }

   //+---------------------------------------------------------------+
   //| Migration.  A terminal upgraded from v5.1 in place still holds |
   //| that build's mode-state keys, and CleanOrphans() would never   |
   //| touch them: it only sweeps sl_ and adopt_ against live         |
   //| tickets, so an m5* key has no ticket to be orphaned from and   |
   //| would sit in the global-variable table for ever.  Removing     |
   //| them once, at initialisation, keeps the namespace honest -     |
   //| every key present after this call is a key v5.2 actually uses. |
   //+---------------------------------------------------------------+
   void              PurgeLegacy(void)
     {
      string legacy[] = { "m5on", "m5dir", "m5pivot", "m5rearm" };
      int n = 0;

      for(int i = 0; i < ArraySize(legacy); i++)
        {
         const string nm = m_prefix + legacy[i];
         if(GlobalVariableCheck(nm)) { GlobalVariableDel(nm); n++; }
        }

      if(n > 0)
         T599_Log(m_magic, "NFR-1g", "removed " + IntegerToString(n) +
                  " retired v5.1 mode-state key(s). The ALG-14 mode-switch state machine " +
                  "is retired; routing now follows the published entry-timeframe bias.");
     }

   //+---------------------------------------------------------------+
   //| Drop keys for tickets that are no longer open.  Without this   |
   //| the terminal's global-variable table grows without bound over  |
   //| a long forward test.                                           |
   //+---------------------------------------------------------------+
   void              CleanOrphans(const ulong &live[])
     {
      const int total = GlobalVariablesTotal();
      string doomed[];
      int    nd = 0;

      for(int i = 0; i < total; i++)
        {
         const string nm = GlobalVariableName(i);
         if(StringFind(nm, m_prefix) != 0) continue;

         const string k = StringSubstr(nm, StringLen(m_prefix));
         if(StringFind(k, "sl_")    != 0 &&
            StringFind(k, "adopt_") != 0 &&
            StringFind(k, "tp_")    != 0 &&
            StringFind(k, "ps0_")   != 0 &&
            StringFind(k, "st0_")   != 0 &&
            StringFind(k, "lck_")   != 0) continue;

         const int    us = StringFind(k, "_");
         const ulong  tk = (ulong)StringToInteger(StringSubstr(k, us + 1));
         if(tk == 0) continue;

         bool alive = false;
         for(int j = 0; j < ArraySize(live); j++)
            if(live[j] == tk) { alive = true; break; }

         if(!alive)
           {
            ArrayResize(doomed, nd + 1);
            doomed[nd] = nm;
            nd++;
           }
        }

      for(int i = 0; i < nd; i++) GlobalVariableDel(doomed[i]);
      if(nd > 0)
         T599_Log(m_magic, "NFR-1", "cleaned " + IntegerToString(nd) + " orphaned state keys.");
     }
  };

#endif // TREE599_PERSIST_MQH
//+------------------------------------------------------------------+
