//+------------------------------------------------------------------+
//|                                              tree599_Persist.mqh  |
//|                                                                   |
//|   tree599 v5.1 - state persistence (NFR-1, NFR-5).                |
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
//|      m5*            ALG-14: the ranging-mode swing-confirmation   |
//|                     progress.  Pure EA state, nowhere else.       |
//|      day*           ALG-19: the day's opening equity and whether  |
//|                     the breaker has already tripped today.        |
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
         if(StringFind(k, "sl_") != 0 && StringFind(k, "adopt_") != 0) continue;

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
