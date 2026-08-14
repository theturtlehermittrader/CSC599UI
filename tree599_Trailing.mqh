//+------------------------------------------------------------------+
//|                                             tree599_Trailing.mqh  |
//|                                                                   |
//|   tree599 v5.1 - the three-logic trailing ensemble (ALG-16).      |
//|                                                                   |
//|   Stops only ever ratchet toward profit.  On every tick the       |
//|   proposed stop is the MOST PROFITABLE of:                        |
//|                                                                   |
//|      a) the current M5 PSAR value                                 |
//|      b) the v3.5 ATR-step trail, lifted verbatim, with its step   |
//|         and buffer parameters carried over as-is                  |
//|      c) the structure trail: on EVERY M5 Stochastic %K/%D cross   |
//|         in the trade direction, the lowest low (longs) of the N   |
//|         candles immediately preceding the crossover bar           |
//|                                                                   |
//|   ...applied only if it improves on the current stop.             |
//|                                                                   |
//|   Un-adopted breakout units get (a) alone (ALG-16d).              |
//|                                                                   |
//|   The EMA slope governs NOTHING here.  A normal pullback reverses |
//|   slope temporarily, so a slope-gated exit fires false exits on   |
//|   valid trades - the phase-trap rule, retained in full.  The      |
//|   Stochastic is admitted precisely because it only ever TIGHTENS  |
//|   a stop and never gates a trade.                                 |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_TRAILING_MQH
#define TREE599_TRAILING_MQH

#include "tree599_Defs.mqh"
#include "tree599_Broker.mqh"
#include "tree599_Pyramid.mqh"

//+------------------------------------------------------------------+
class CTrailing
  {
private:
   CBroker          *m_brk;
   string            m_symbol;
   long              m_magic;
   TrailParams       m_p;

   int               m_hPSAR;
   int               m_hStoch;

   //--- ALG-16c : the crossover is a BAR-CLOSE event, so the level it
   //--- proposes is computed once and latched.  The tick layer then
   //--- feeds it to the common ratchet, which discards any regression.
   double            m_structLong;
   double            m_structShort;
   datetime          m_structLongAt;
   datetime          m_structShortAt;

   int               ReconstructStep(const int dir, const double curSL,
                                     const double initSL, const double atr) const;

public:
                     CTrailing(void);
   bool              Init(const string sym, const long magic, const TrailParams &p, CBroker *brk);
   void              Release(void);

   void              OnBarClose(void);            // ALG-16c
   void              OnTick(CPyramid &pyr);       // ALG-16, every tick

   double            StructLong(void)  const { return(m_structLong);  }
   double            StructShort(void) const { return(m_structShort); }
   double            PsarNow(void)     const;
  };

//+------------------------------------------------------------------+
CTrailing::CTrailing(void)
  {
   m_brk           = NULL;
   m_hPSAR         = INVALID_HANDLE;
   m_hStoch        = INVALID_HANDLE;
   m_structLong    = 0.0;
   m_structShort   = 0.0;
   m_structLongAt  = 0;
   m_structShortAt = 0;
  }

//+------------------------------------------------------------------+
bool CTrailing::Init(const string sym, const long magic, const TrailParams &p, CBroker *brk)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;
   m_brk    = brk;
   if(m_brk == NULL) return(false);

   //--- NFR-9 : handles created ONCE.  v3.5 rebuilt them on every tick.
   m_hPSAR  = iSAR(m_symbol, m_p.tf, m_p.psarStep, m_p.psarMax);
   m_hStoch = iStochastic(m_symbol, m_p.tf, m_p.stochK, m_p.stochD,
                          m_p.stochSlowing, MODE_SMA, STO_LOWHIGH);

   if(m_hPSAR == INVALID_HANDLE || m_hStoch == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-9", "INIT FAILED: could not create the M5 trailing indicator handles.");
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
void CTrailing::Release(void)
  {
   if(m_hPSAR  != INVALID_HANDLE) { IndicatorRelease(m_hPSAR);  m_hPSAR  = INVALID_HANDLE; }
   if(m_hStoch != INVALID_HANDLE) { IndicatorRelease(m_hStoch); m_hStoch = INVALID_HANDLE; }
  }

//+------------------------------------------------------------------+
double CTrailing::PsarNow(void) const
  {
   double b[];
   ArraySetAsSeries(b, true);
   if(CopyBuffer(m_hPSAR, 0, 0, 1, b) < 1) return(0.0);
   return(b[0]);
  }

//+------------------------------------------------------------------+
//| ALG-16c.  A crossover on the just-closed bar proposes the extreme |
//| of the N candles IMMEDIATELY PRECEDING it - shifts 2 .. N+1.  The |
//| crossover marks the turn; the lookback recovers the pullback      |
//| pivot the turn was made from.  No overbought / oversold levels    |
//| are consulted: every qualifying crossover proposes a level, and   |
//| the ratchet throws away the ones that would loosen the stop.      |
//+------------------------------------------------------------------+
void CTrailing::OnBarClose(void)
  {
   const int need = m_p.structTrailN + 4;

   double k[], d[];
   ArraySetAsSeries(k, true);
   ArraySetAsSeries(d, true);
   if(CopyBuffer(m_hStoch, 0, 0, need, k) < need) return;   // 0 = MAIN (%K)
   if(CopyBuffer(m_hStoch, 1, 0, need, d) < need) return;   // 1 = SIGNAL (%D)

   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(m_symbol, m_p.tf, 0, need, r) < need) return;

   const bool crossUp   = (k[1] >  d[1] && k[2] <= d[2]);
   const bool crossDown = (k[1] <  d[1] && k[2] >= d[2]);

   if(crossUp)
     {
      double lo = r[2].low;
      for(int s = 2; s <= m_p.structTrailN + 1; s++)
         if(r[s].low < lo) lo = r[s].low;

      m_structLong   = lo;
      m_structLongAt = r[1].time;
     }

   if(crossDown)
     {
      double hi = r[2].high;
      for(int s = 2; s <= m_p.structTrailN + 1; s++)
         if(r[s].high > hi) hi = r[s].high;

      m_structShort   = hi;
      m_structShortAt = r[1].time;
     }
  }

//+------------------------------------------------------------------+
//| ALG-16b, v3.5 verbatim - but the step COUNTER is derived rather   |
//| than stored.  v3.5 kept trailStepCount in a RAM map that died     |
//| with the terminal; on restart the trail would relaunch from step  |
//| 1, propose a stop worse than the one already in force, be         |
//| rejected by its own ratchet, and then never advance again,        |
//| because v3.5 only advanced the counter when the candidate was     |
//| ACCEPTED.  Deriving the step from the stop that is actually in    |
//| force makes the trail restart-proof with no persistence at all.   |
//+------------------------------------------------------------------+
int CTrailing::ReconstructStep(const int dir, const double curSL,
                               const double initSL, const double atr) const
  {
   if(atr <= 0.0 || m_p.atrTrailStep <= 0.0 || curSL <= 0.0) return(0);

   int n = 0;
   for(int step = 1; step <= 1000; step++)
     {
      const double buf  = (step == 1 ? m_p.atrTrailBuffer * atr : 0.0);
      const double cand = (dir > 0)
                        ? initSL + step * m_p.atrTrailStep * atr + buf
                        : initSL - step * m_p.atrTrailStep * atr - buf;

      const bool reached = (dir > 0 ? cand <= curSL : cand >= curSL);
      if(!reached) break;
      n = step;
     }
   return(n);
  }

//+------------------------------------------------------------------+
void CTrailing::OnTick(CPyramid &pyr)
  {
   const int total = pyr.Total();
   if(total <= 0) return;

   const SymbolCtx c    = m_brk.Ctx();
   const double    psar = PsarNow();
   const double    eps  = c.point;

   for(int i = 0; i < total; i++)
     {
      Unit u;
      if(!pyr.At(i, u)) continue;

      const double px  = (u.dir > 0 ? m_brk.Bid() : m_brk.Ask());
      double       cur = u.currentSL;
      double       prop = cur;

      //--- a) PSAR trail ---------------------------------------------
      if(psar > 0.0)
        {
         if(u.dir > 0 && psar < px && psar > prop)                    prop = psar;
         if(u.dir < 0 && psar > px && (prop <= 0.0 || psar < prop))   prop = psar;
        }

      //--- b) ATR-step trail, v3.5.  Trend and adopted units always;
      //--- un-adopted breakout units too WHEN the operator enables it
      //--- (InpBreakoutAtrTrail).  It is ratchet-only, so on a breakout
      //--- it can only tighten the stop past PSAR, never widen risk -
      //--- but a tighter trail CAN exit a breakout earlier on a retest,
      //--- which is the trade-off the switch exists to let you measure.
      const bool atrStepApplies = (!u.isRange) || m_p.breakoutAtrTrail;
      if(atrStepApplies && u.anchored && u.entryATR > 0.0 && u.initialSL > 0.0)
        {
         const int    n    = ReconstructStep(u.dir, cur, u.initialSL, u.entryATR);
         const double next = (u.dir > 0)
                           ? u.entryPrice + (n + 1) * m_p.atrTrailStep * u.entryATR
                           : u.entryPrice - (n + 1) * m_p.atrTrailStep * u.entryATR;

         const bool reached = (u.dir > 0 ? px >= next : px <= next);
         if(reached)
           {
            const int    ns   = n + 1;
            const double buf  = (n == 0 ? m_p.atrTrailBuffer * u.entryATR : 0.0);
            const double cand = (u.dir > 0)
                              ? u.initialSL + ns * m_p.atrTrailStep * u.entryATR + buf
                              : u.initialSL - ns * m_p.atrTrailStep * u.entryATR - buf;

            if(u.dir > 0 && cand < px && cand > prop)                   prop = cand;
            if(u.dir < 0 && cand > px && (prop <= 0.0 || cand < prop))  prop = cand;
           }
        }

      //--- c) structure trail - trend and adopted units only (ALG-16d).
      //--- It keys off the Stochastic crossover that marks a pullback
      //--- end; a raw breakout has not yet produced the pivots this
      //--- needs, so it stays out of a breakout's management even when
      //--- the ATR-step trail above has been switched on for it.
      if(!u.isRange)
        {
         if(u.dir > 0 && m_structLong > 0.0 && m_structLong < px && m_structLong > prop)
            prop = m_structLong;

         if(u.dir < 0 && m_structShort > 0.0 && m_structShort > px &&
            (prop <= 0.0 || m_structShort < prop))
            prop = m_structShort;
        }

      //--- the common ratchet ----------------------------------------
      const bool improves = (u.dir > 0)
                          ? (prop > cur + eps)
                          : (cur <= 0.0 ? (prop > 0.0) : ((prop < cur - eps) && (prop > 0.0)));
      if(!improves) continue;

      //--- ALG-13d : a breakout unit keeps its target until it is
      //--- adopted.  A pyramid unit must NOT carry one - it rides the
      //--- ensemble, and a fixed target would cut the very trend the
      //--- adoption existed to capture.  Passing 0 here is what
      //--- actually strips it on the first ratchet after adoption.
      const double tp = (u.isRange ? u.currentTP : 0.0);

      if(m_brk.SetPositionStop(u.ticket, prop, tp))
         T599_Log(m_magic, "ALG-16", "trail #" + IntegerToString((long)u.ticket) + " " +
                  T599_DirToString(u.dir) + "  " +
                  DoubleToString(cur, c.digits) + " -> " + DoubleToString(prop, c.digits) +
                  (u.isRange ? (m_p.breakoutAtrTrail ? "  [breakout: PSAR+ATR-step]"
                                                     : "  [breakout: PSAR only]") : ""));
     }
  }

#endif // TREE599_TRAILING_MQH
//+------------------------------------------------------------------+
