//+------------------------------------------------------------------+
//|                                            tree599_Structure.mqh  |
//|                                                                   |
//|   tree599 v5.1 - fractal / swing / change-of-character detector.  |
//|   ALG-9c (regime structure factor), and the swing queries that    |
//|   ALG-11a, ALG-12 and ALG-14 will consume on the entry timeframe. |
//|                                                                   |
//|   One instance per timeframe.  The regime classifier owns an H1   |
//|   instance; the entry layer will own an M5 instance.              |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_STRUCTURE_MQH
#define TREE599_STRUCTURE_MQH

#include "tree599_Defs.mqh"

//+------------------------------------------------------------------+
//| ANTI-REPAINT CONTRACT (ALG-1, ALG-9c)                             |
//|                                                                   |
//| Every method is parameterised by `s`, the shift of the bar that   |
//| has just CLOSED.  Standing at the close of bar `s`, the only bars |
//| that exist are those with shift >= s.  Nothing at shift < s is    |
//| ever read.                                                        |
//|                                                                   |
//| Live      -> OnBarClose(1)                                        |
//| Replay    -> OnBarClose(N), OnBarClose(N-1), ... OnBarClose(1)    |
//|                                                                   |
//| Because both paths run the identical function over the identical  |
//| bars in the identical order, the replayed state is bit-for-bit    |
//| the state the EA would have held had it never been offline.       |
//| That is the whole of NFR-1.                                       |
//|                                                                   |
//| A 2/2 fractal centred on bar c needs two CLOSED bars to its       |
//| right, so c - 2 >= s, i.e. the newest confirmable centre is       |
//| c = s + 2.  Live, that is shift 3.  Exactly one new candidate is  |
//| tested per bar close, so no swing is ever counted twice.          |
//+------------------------------------------------------------------+
class CStructure
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   long              m_magic;
   int               m_maxSwings;

   MqlRates          m_rates[];        // index == shift (AS_SERIES)

   SwingPoint        m_sh[];           // confirmed swing highs, index 0 = newest
   SwingPoint        m_sl[];           // confirmed swing lows,  index 0 = newest

   //--- ALG-9c change-of-character state machine
   int               m_state;          // struct_out : +1 / 0 / -1
   int               m_pending;        // armed ChoCh direction : +1 / 0 / -1
   double            m_refLow;         // low the bullish break came out of
   double            m_refHigh;        // high the bearish break came out of
   datetime          m_breakTime;      // open time of the breaking bar

   bool              IsSwingHigh(const int c);
   bool              IsSwingLow(const int c);
   void              PushSwing(SwingPoint &store[], const double price,
                               const datetime t, const int shift);

public:
                     CStructure(void);

   bool              Init(const string sym, const ENUM_TIMEFRAMES tf,
                          const long magic, const int maxSwings = 64);
   void              Reset(void);
   bool              RefreshSeries(const int depth);
   void              OnBarClose(const int s);

   //--- ALG-9c output
   int               State(void)   const { return(m_state);   }
   int               Pending(void) const { return(m_pending); }

   //--- swing store queries (ALG-11a, ALG-14)
   int               HighCount(void) const { return(ArraySize(m_sh)); }
   int               LowCount(void)  const { return(ArraySize(m_sl)); }
   bool              High(const int i, SwingPoint &out) const;
   bool              Low(const int i, SwingPoint &out) const;

   //--- diagnostics / later steps
   int               RawSequence(void) const;
   bool              DefinedTrend(int &dir) const;

   //--- ALG-14d : the pivot whose close-through kills the mode switch
   bool              MostRecentHigherLow(double &price) const;
   bool              MostRecentLowerHigh(double &price) const;

   //--- ALG-14f : "re-earned from scratch" needs to know how fresh the
   //--- structure is relative to the moment the mode switched back.
   datetime          NewestHighTime(void) const;
   datetime          NewestLowTime(void)  const;
  };

//+------------------------------------------------------------------+
CStructure::CStructure(void)
  {
   m_symbol    = "";
   m_tf        = PERIOD_CURRENT;
   m_magic     = 0;
   m_maxSwings = 64;
   Reset();
  }

//+------------------------------------------------------------------+
bool CStructure::Init(const string sym, const ENUM_TIMEFRAMES tf,
                      const long magic, const int maxSwings)
  {
   m_symbol    = sym;
   m_tf        = tf;
   m_magic     = magic;
   m_maxSwings = (maxSwings < 4 ? 4 : maxSwings);
   Reset();
   return(true);
  }

//+------------------------------------------------------------------+
void CStructure::Reset(void)
  {
   ArrayResize(m_sh, 0);
   ArrayResize(m_sl, 0);
   m_state     = T599_NEUTRAL;
   m_pending   = T599_NEUTRAL;
   m_refLow    = 0.0;
   m_refHigh   = 0.0;
   m_breakTime = 0;
  }

//+------------------------------------------------------------------+
bool CStructure::RefreshSeries(const int depth)
  {
   ArraySetAsSeries(m_rates, true);
   return(CopyRates(m_symbol, m_tf, 0, depth, m_rates) >= depth);
  }

//+------------------------------------------------------------------+
//| Strict inequality on both wings: an equal-high plateau is NOT a   |
//| swing.  "Abstain over invent" applied at the lowest level.        |
//+------------------------------------------------------------------+
bool CStructure::IsSwingHigh(const int c)
  {
   const int n = ArraySize(m_rates);
   if(c - T599_FRACTAL_WING < 0 || c + T599_FRACTAL_WING >= n) return(false);

   const double h = m_rates[c].high;
   for(int w = 1; w <= T599_FRACTAL_WING; w++)
     {
      if(h <= m_rates[c + w].high) return(false);   // older wing
      if(h <= m_rates[c - w].high) return(false);   // newer wing (already closed)
     }
   return(true);
  }

//+------------------------------------------------------------------+
bool CStructure::IsSwingLow(const int c)
  {
   const int n = ArraySize(m_rates);
   if(c - T599_FRACTAL_WING < 0 || c + T599_FRACTAL_WING >= n) return(false);

   const double l = m_rates[c].low;
   for(int w = 1; w <= T599_FRACTAL_WING; w++)
     {
      if(l >= m_rates[c + w].low) return(false);
      if(l >= m_rates[c - w].low) return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
void CStructure::PushSwing(SwingPoint &store[], const double price,
                           const datetime t, const int shift)
  {
   const int n    = ArraySize(store);
   const int keep = (n < m_maxSwings ? n : m_maxSwings - 1);

   ArrayResize(store, keep + 1);
   for(int i = keep; i >= 1; i--) store[i] = store[i - 1];

   store[0].price          = price;
   store[0].time           = t;
   store[0].shiftAtConfirm = shift;
  }

//+------------------------------------------------------------------+
//| One completed bar of structure (ALG-9c).                          |
//|                                                                   |
//| 1. Confirm the one new fractal candidate, centre c = s + 2.       |
//| 2. ARM a change of character: a CLOSE through the most recent     |
//|    opposing swing extreme.                                        |
//| 3. CONFIRM it: the first swing to FORM AFTER the breaking bar     |
//|    decides.  A higher low confirms bullish structure; a lower     |
//|    high confirms bearish.  Anything else and the ChoCh simply     |
//|    fails - we do not invent a state.                              |
//| 4. INVALIDATE to mixed: once directional, the state survives only |
//|    while the swing sequence stays HH+HL (or LH+LL).  A new swing  |
//|    that breaks the sequence - broadening or contraction - drops   |
//|    struct_out to 0.                                               |
//|                                                                   |
//| Steps 2-3 are the only way INTO +1/-1, so +1 -> -1 is reachable   |
//| directly, without a mandatory visit to 0, exactly as ALG-9c       |
//| requires.                                                         |
//+------------------------------------------------------------------+
void CStructure::OnBarClose(const int s)
  {
   if(s < 1) return;

   const int n = ArraySize(m_rates);
   const int c = s + T599_FRACTAL_WING;              // newest confirmable centre
   if(c + T599_FRACTAL_WING >= n) return;            // cache too shallow

   //--- 1. fractal confirmation ---------------------------------------
   bool newHigh = false;
   bool newLow  = false;

   if(IsSwingHigh(c))
     {
      PushSwing(m_sh, m_rates[c].high, m_rates[c].time, c);
      newHigh = true;
     }
   if(IsSwingLow(c))
     {
      PushSwing(m_sl, m_rates[c].low, m_rates[c].time, c);
      newLow = true;
     }

   const int nH = ArraySize(m_sh);
   const int nL = ArraySize(m_sl);
   if(nH < 1 || nL < 1) return;                      // nothing to reason about yet

   //--- 2. ARM ---------------------------------------------------------
   // COMMENT: a swing confirmed on THIS bar cannot arm a break on this
   // same bar.  Its centre is at c = s+2 and the fractal test already
   // proved high[c] > high[s], so close[s] < high[c].  No self-trigger.
   const double cl = m_rates[s].close;

   if(m_state != T599_BULL && cl > m_sh[0].price)
     {
      m_pending   = T599_BULL;
      m_refLow    = m_sl[0].price;                   // the low the leg broke up from
      m_breakTime = m_rates[s].time;
     }
   else if(m_state != T599_BEAR && cl < m_sl[0].price)
     {
      m_pending   = T599_BEAR;
      m_refHigh   = m_sh[0].price;
      m_breakTime = m_rates[s].time;
     }

   //--- 3. CONFIRM -----------------------------------------------------
   bool activated = false;

   if(m_pending == T599_BULL && newLow && m_sl[0].time > m_breakTime)
     {
      if(m_sl[0].price > m_refLow) { m_state = T599_BULL; activated = true; }
      m_pending = T599_NEUTRAL;                      // first swing after the break decides, either way
     }
   else if(m_pending == T599_BEAR && newHigh && m_sh[0].time > m_breakTime)
     {
      if(m_sh[0].price < m_refHigh) { m_state = T599_BEAR; activated = true; }
      m_pending = T599_NEUTRAL;
     }

   //--- 4. INVALIDATE to mixed ----------------------------------------
   // COMMENT: only a NEW swing can invalidate.  This matters: the swing
   // HIGH that follows a bullish break confirms two bars before the
   // higher low does, but a stale pre-break high must never be allowed
   // to zero a state that has only just been earned.  Gating on
   // newHigh / newLow removes that race entirely.
   if(!activated)
     {
      if(newHigh && nH >= 2)
        {
         if(m_state == T599_BULL && m_sh[0].price < m_sh[1].price) m_state = T599_NEUTRAL;
         if(m_state == T599_BEAR && m_sh[0].price > m_sh[1].price) m_state = T599_NEUTRAL;
        }
      if(newLow && nL >= 2)
        {
         if(m_state == T599_BULL && m_sl[0].price < m_sl[1].price) m_state = T599_NEUTRAL;
         if(m_state == T599_BEAR && m_sl[0].price > m_sl[1].price) m_state = T599_NEUTRAL;
        }
     }
  }

//+------------------------------------------------------------------+
bool CStructure::High(const int i, SwingPoint &out) const
  {
   if(i < 0 || i >= ArraySize(m_sh)) return(false);
   out = m_sh[i];
   return(true);
  }

//+------------------------------------------------------------------+
bool CStructure::Low(const int i, SwingPoint &out) const
  {
   if(i < 0 || i >= ArraySize(m_sl)) return(false);
   out = m_sl[i];
   return(true);
  }

//+------------------------------------------------------------------+
//| Diagnostic only: the raw two-swing read, with no ChoCh gating.    |
//| Shown on the panel so the classifier can be audited by eye.       |
//+------------------------------------------------------------------+
int CStructure::RawSequence(void) const
  {
   if(ArraySize(m_sh) < 2 || ArraySize(m_sl) < 2) return(T599_NEUTRAL);

   const bool hh = (m_sh[0].price > m_sh[1].price);
   const bool hl = (m_sl[0].price > m_sl[1].price);
   const bool lh = (m_sh[0].price < m_sh[1].price);
   const bool ll = (m_sl[0].price < m_sl[1].price);

   if(hh && hl) return(T599_BULL);
   if(lh && ll) return(T599_BEAR);
   return(T599_NEUTRAL);                             // broadening or contraction
  }

//+------------------------------------------------------------------+
//| ALG-14a : the entry-timeframe mode switch needs TWO consecutive   |
//| higher highs AND higher lows (mirror for shorts).  Not used by    |
//| the regime layer; provided here so the mode module can call in.   |
//+------------------------------------------------------------------+
bool CStructure::DefinedTrend(int &dir) const
  {
   dir = T599_NEUTRAL;
   if(ArraySize(m_sh) < 3 || ArraySize(m_sl) < 3) return(false);

   if(m_sh[0].price > m_sh[1].price && m_sh[1].price > m_sh[2].price &&
      m_sl[0].price > m_sl[1].price && m_sl[1].price > m_sl[2].price)
     { dir = T599_BULL; return(true); }

   if(m_sh[0].price < m_sh[1].price && m_sh[1].price < m_sh[2].price &&
      m_sl[0].price < m_sl[1].price && m_sl[1].price < m_sl[2].price)
     { dir = T599_BEAR; return(true); }

   return(false);
  }

//+------------------------------------------------------------------+
//| ALG-14d : "a confirmed candle CLOSE through the most recent M5    |
//| higher low" - so we need the newest swing low that WAS a higher   |
//| low, i.e. the newest i with sl[i] > sl[i+1].  Walking outward     |
//| from the newest swing means a later lower low does not erase the  |
//| pivot that the mode switch was actually earned on.                |
//+------------------------------------------------------------------+
bool CStructure::MostRecentHigherLow(double &price) const
  {
   price = 0.0;
   const int n = ArraySize(m_sl);
   for(int i = 0; i + 1 < n; i++)
     {
      if(m_sl[i].price > m_sl[i + 1].price)
        {
         price = m_sl[i].price;
         return(true);
        }
     }
   return(false);
  }

//+------------------------------------------------------------------+
bool CStructure::MostRecentLowerHigh(double &price) const
  {
   price = 0.0;
   const int n = ArraySize(m_sh);
   for(int i = 0; i + 1 < n; i++)
     {
      if(m_sh[i].price < m_sh[i + 1].price)
        {
         price = m_sh[i].price;
         return(true);
        }
     }
   return(false);
  }

//+------------------------------------------------------------------+
datetime CStructure::NewestHighTime(void) const
  {
   if(ArraySize(m_sh) < 1) return(0);
   return(m_sh[0].time);
  }

//+------------------------------------------------------------------+
datetime CStructure::NewestLowTime(void) const
  {
   if(ArraySize(m_sl) < 1) return(0);
   return(m_sl[0].time);
  }

#endif // TREE599_STRUCTURE_MQH
//+------------------------------------------------------------------+
