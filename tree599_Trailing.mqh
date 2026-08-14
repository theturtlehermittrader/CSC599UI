//+------------------------------------------------------------------+
//|                                             tree599_Trailing.mqh  |
//|                                                                   |
//|   tree599 v5.2 - the three-logic trailing ensemble (ALG-16).      |
//|                                                                   |
//|   On every tick the proposed stop is the MOST PROTECTIVE eligible |
//|   candidate of three members, applied only if it improves on the  |
//|   current stop:                                                   |
//|                                                                   |
//|      a) PSAR trail        - the entry-timeframe PSAR value         |
//|      b) structure trail   - the last CONFIRMED swing published by  |
//|                             the entry-timeframe engine instance    |
//|      c) R-ladder ratchet  - locked profit as a step function of    |
//|                             unrealised excursion in R              |
//|                                                                   |
//|   ================================================================|
//|   CHANGE, this revision (still v5.2).  Two parts, both inside      |
//|   ALG-16, nothing else in the EA touched.                         |
//|                                                                   |
//|   PART A - ELIGIBILITY GATE.  No member may trail until its OWN    |
//|   reference level has moved favourably RELATIVE TO ITS VALUE AT    |
//|   FILL.  Until the first member arms, the stop stands exactly at   |
//|   the initial stop set at fill, and the unit either arms or exits  |
//|   at that stop.  Each member is gated by its own reference:        |
//|                                                                   |
//|     PSAR      long: PSAR_now > PSAR_0     short: PSAR_now < PSAR_0 |
//|     structure long: SWING_now > STRUCT_0  short: SWING_now < ...   |
//|     R-ladder  r >= InpTrailArmR                                    |
//|                                                                   |
//|   Snapshots (PSAR_0, STRUCT_0) are taken ONCE, the first tick a    |
//|   ticket is seen, and frozen for the unit's life - never          |
//|   re-snapshotted after an adverse move or a regime change (A.2).   |
//|   STRUCT_0 is the confirmed swing in force at fill WHEREVER it     |
//|   sits: a swing merely higher than the at-fill swing is movement   |
//|   and arms the member, even if both are below entry (author's      |
//|   ruling: arming means "higher than what we saw at fill", nothing  |
//|   more).  A member, once armed, STAYS armed for the unit's life    |
//|   even if its level later retraces - retracement is the ratchet's  |
//|   job, not the gate's (A.3).                                       |
//|                                                                   |
//|   An ineligible member produces NO candidate.  It does not fall    |
//|   back to its at-fill level.                                       |
//|                                                                   |
//|   PART B - the ATR-step member is REPLACED by an R-ladder.  The    |
//|   v3.5 ATR-step trail, its InpAtrTrailStep / InpAtrTrailBuffer     |
//|   inputs, and CTrailing::ReconstructStep are all retired.  The     |
//|   ladder locks a monotone, non-decreasing multiple of R as the     |
//|   unrealised excursion climbs:                                    |
//|                                                                   |
//|     r < armR                         -> silent                    |
//|     armR <= r < armR+stepR           -> L = armLockR              |
//|     otherwise                        -> L = floor(r/stepR)*stepR   |
//|                                              - giveBackR           |
//|                                                                   |
//|   with the resulting candidate stop at P + L*R (long).  R is       |
//|   |fill - anchor|, frozen at fill; it does NOT recompute when ATR  |
//|   moves.  L is cached per unit and never emitted lower (B.3.1).    |
//|   ================================================================|
//|                                                                   |
//|   Unchanged: the EMA slope governs NOTHING here (ALG-16f, the      |
//|   phase-trap rule).  Structure trail withheld from an un-adopted   |
//|   breakout unit until adoption.  RULING 3: the structure member    |
//|   reads the last CONFIRMED swing regardless of consumption.        |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_TRAILING_MQH
#define TREE599_TRAILING_MQH

#include "tree599_Defs.mqh"
#include "tree599_Broker.mqh"
#include "tree599_Pyramid.mqh"
#include "tree599_MSAdapter.mqh"
#include "tree599_Persist.mqh"

//+------------------------------------------------------------------+
class CTrailing
  {
private:
   CBroker          *m_brk;
   CMSAdapter       *m_ms;              // ALG-16c, the entry-timeframe instance
   CPersist         *m_ps;             // A.2 snapshots + B.3.1 lockR live here
   string            m_symbol;
   long              m_magic;
   TrailParams       m_p;

   int               m_hPSAR;

   void              Snapshot(const Unit &u);
   double            LadderLock(const double r) const;

public:
                     CTrailing(void);
   bool              Init(const string sym, const long magic, const TrailParams &p,
                          CBroker *brk, CMSAdapter *ms, CPersist *ps);
   void              Release(void);

   void              OnTick(CPyramid &pyr);       // ALG-16, every tick

   double            StructLong(void)  const;     // panel / instrumentation
   double            StructShort(void) const;
   double            PsarNow(void)     const;
  };

//+------------------------------------------------------------------+
CTrailing::CTrailing(void)
  {
   m_brk   = NULL;
   m_ms    = NULL;
   m_ps    = NULL;
   m_hPSAR = INVALID_HANDLE;
  }

//+------------------------------------------------------------------+
bool CTrailing::Init(const string sym, const long magic, const TrailParams &p,
                     CBroker *brk, CMSAdapter *ms, CPersist *ps)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;
   m_brk    = brk;
   m_ms     = ms;
   m_ps     = ps;
   if(m_brk == NULL || m_ms == NULL || m_ps == NULL) return(false);

   //--- NFR-9b : handle created ONCE.  NFR-9c : still exactly one handle
   //--- here - the standalone Stochastic died with the v5.1 structure
   //--- trail, and the R-ladder needs no indicator at all.
   m_hPSAR = iSAR(m_symbol, m_p.tf, m_p.psarStep, m_p.psarMax);
   if(m_hPSAR == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-9b", "INIT FAILED: could not create the entry-timeframe PSAR handle.");
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
void CTrailing::Release(void)
  {
   if(m_hPSAR != INVALID_HANDLE) { IndicatorRelease(m_hPSAR); m_hPSAR = INVALID_HANDLE; }
  }

//+------------------------------------------------------------------+
//+------------------------------------------------------------------+
//| PSAR member reference.  Read from the last CLOSED bar (shift 1),   |
//| NOT the forming bar.                                              |
//|                                                                   |
//| Parabolic SAR on the forming bar repaints: its dot is recomputed  |
//| every tick and can flip to the other side of price intrabar, then |
//| flip back before the bar closes.  The trailing ratchet only ever  |
//| tightens, so a transient intrabar flip would be LOCKED IN - the   |
//| stop would ratchet to a level the closed bar never justified and  |
//| could not be undone.  A confirmed, closed SAR dot does not        |
//| repaint, so the member trails on information that will not be     |
//| revoked, and behaves identically on modelled and real ticks.      |
//|                                                                   |
//| This is consistent with the closed-bar discipline elsewhere: the  |
//| regime layer already reads PSAR as a closed-bar factor (ALG-9b).  |
//| The ensemble as a whole is still evaluated every tick - the       |
//| R-ladder and the price comparisons are genuinely intrabar - but   |
//| this one MEMBER'S reference is a closed-bar value, because that   |
//| is the only form in which a SAR reading is stable.                |
//+------------------------------------------------------------------+
double CTrailing::PsarNow(void) const
  {
   double b[];
   ArraySetAsSeries(b, true);
   if(CopyBuffer(m_hPSAR, 0, 1, 1, b) < 1) return(0.0);   // shift 1 = last closed bar
   return(b[0]);
  }

//+------------------------------------------------------------------+
//| ALG-16c : structure reference.  Pure snapshot reads - the         |
//| adapter's state was established by its own Poll() on the tick      |
//| layer, and nothing here advances it (BLD B2b).                     |
//+------------------------------------------------------------------+
double CTrailing::StructLong(void) const
  {
   double px = 0.0;
   if(m_ms == NULL || !m_ms.SwingLow(px)) return(0.0);
   return(px);
  }

double CTrailing::StructShort(void) const
  {
   double px = 0.0;
   if(m_ms == NULL || !m_ms.SwingHigh(px)) return(0.0);
   return(px);
  }

//+------------------------------------------------------------------+
//| A.2 : snapshot the two member reference levels the first tick a    |
//| ticket is seen.  Idempotent - guarded by the presence of the      |
//| PSAR_0 key, so a restart mid-trade reloads the frozen values      |
//| rather than re-taking them against a market that has moved.        |
//|                                                                   |
//| The snapshot is taken from the SAME sources the members trail      |
//| from, read at this instant: PsarNow() and the confirmed swing.    |
//| A swing may not exist yet at fill; then STRUCT_0 is stored as 0    |
//| and the gate's first real swing (which is > 0 on the correct       |
//| side) arms the member - consistent with "higher than what we saw   |
//| at fill", since what we saw was nothing.                           |
//+------------------------------------------------------------------+
void CTrailing::Snapshot(const Unit &u)
  {
   if(m_ps.Has(m_ps.KeyPsar0(u.ticket))) return;      // already snapped

   const double psar = PsarNow();
   const double sw    = (u.dir > 0 ? StructLong() : StructShort());

   m_ps.Set(m_ps.KeyPsar0(u.ticket),   psar);
   m_ps.Set(m_ps.KeyStruct0(u.ticket), sw);
   m_ps.Set(m_ps.KeyLockR(u.ticket),   0.0);          // B.3.1 : monotone high starts at 0

   T599_Log(m_magic, "ALG-16", "trail snapshot #" + IntegerToString((long)u.ticket) + " " +
            T599_DirToString(u.dir) + "  PSAR_0 " + DoubleToString(psar, _Digits) +
            "  STRUCT_0 " + (sw > 0.0 ? DoubleToString(sw, _Digits) : "none") +
            "  (members stay silent until their own reference advances past this)");
  }

//+------------------------------------------------------------------+
//| B.2 : the ladder.  Locked profit L as a step function of the      |
//| unrealised excursion r, both in R.  Three regimes:                |
//|                                                                   |
//|   r < armR              -> silent (no candidate)                  |
//|   armR   <= r < rung2R  -> armLockR      (seed rung 1)            |
//|   rung2R <= r < rung2R+stepR -> rung2LockR (seed rung 2)          |
//|   r >= rung2R + stepR   -> floor(r/stepR)*stepR - giveBackR       |
//|                                                                   |
//| At the defaults (armR 1.0 lock 0.24, rung2R 1.5 lock 0.50,        |
//| stepR 0.5, giveBackR 0.5) this is the author's ladder:            |
//|   r=1.0 ->0.24  r=1.5 ->0.50  r=2.0 ->1.50  r=2.5 ->2.00          |
//|   r=3.0 ->2.50  ... rising 0.5R per 0.5R, no ceiling.             |
//|                                                                   |
//| The deliberate jump from 0.50 at rung 2 to 1.50 at r=2.0 is the   |
//| give-back tightening: below r=2.0 it is loose (the two seed       |
//| rungs), at and above r=2.0 it is fixed at giveBackR.  Boundaries   |
//| are lower-inclusive: r exactly on a threshold takes that rung.    |
//| Returns -1.0 as the "silent" sentinel.                            |
//+------------------------------------------------------------------+
double CTrailing::LadderLock(const double r) const
  {
   if(r < m_p.armR)                        return(-1.0);            // silent
   if(r < m_p.rung2R)                      return(m_p.armLockR);    // seed rung 1
   if(r < m_p.rung2R + m_p.stepR)          return(m_p.rung2LockR);  // seed rung 2
   return(MathFloor(r / m_p.stepR) * m_p.stepR - m_p.giveBackR);    // linear tail
  }

//+------------------------------------------------------------------+
void CTrailing::OnTick(CPyramid &pyr)
  {
   const int total = pyr.Total();
   if(total <= 0) return;

   const SymbolCtx c    = m_brk.Ctx();
   const double    eps  = c.point;
   const double    psar = PsarNow();
   const double    sLo  = StructLong();
   const double    sHi  = StructShort();
   const double    stopDist   = m_brk.StopsDistance();
   const double    freezeDist = m_brk.FreezeDistance();

   for(int i = 0; i < total; i++)
     {
      Unit u;
      if(!pyr.At(i, u)) continue;

      //--- A.2 : ensure the fill snapshot exists (first sighting, or reload)
      Snapshot(u);
      const double psar0   = m_ps.Get(m_ps.KeyPsar0(u.ticket),   0.0);
      const double struct0 = m_ps.Get(m_ps.KeyStruct0(u.ticket), 0.0);
      double       lockHi  = m_ps.Get(m_ps.KeyLockR(u.ticket),   0.0);

      const double px  = (u.dir > 0 ? m_brk.Bid() : m_brk.Ask());
      const double cur = u.currentSL;
      double       best = 0.0;                         // best (most protective) candidate, 0 = none
      string       who  = "";

      //--- member a) PSAR (ALG-16a) ----------------------------------
      //--- A.4 : PSAR must be on the protective side of price, AND
      //--- A.3 : it must have advanced past its at-fill value.
      if(psar > 0.0)
        {
         const bool protective = (u.dir > 0 ? psar < px : psar > px);
         const bool advanced   = (u.dir > 0 ? psar > psar0 : psar < psar0);
         if(protective && advanced)
           {
            if(u.dir > 0 && (best <= 0.0 || psar > best)) { best = psar; who = "PSAR"; }
            if(u.dir < 0 && (best <= 0.0 || psar < best)) { best = psar; who = "PSAR"; }
           }
        }

      //--- member b) structure (ALG-16c) - withheld until adoption ----
      if(!u.isRange)
        {
         const double sw = (u.dir > 0 ? sLo : sHi);
         if(sw > 0.0)
           {
            //--- A.3 arming: strictly past STRUCT_0.  When struct0 == 0
            //--- (no swing at fill) any real swing on the correct side
            //--- clears it, which is the intended "first swing arms it".
            const bool advanced   = (u.dir > 0 ? sw > struct0 : (struct0 <= 0.0 ? true : sw < struct0));
            const bool protective = (u.dir > 0 ? sw < px : sw > px);
            if(advanced && protective)
              {
               if(u.dir > 0 && (best <= 0.0 || sw > best)) { best = sw; who = "STRUCT"; }
               if(u.dir < 0 && (best <= 0.0 || sw < best)) { best = sw; who = "STRUCT"; }
              }
           }
        }

      //--- member c) R-ladder (ALG-16b) ------------------------------
      //--- R is frozen at fill: |entryPrice - initialSL|.  Un-anchored
      //--- units have no R and the ladder cannot run for them (their
      //--- PSAR and structure members still can).
      if(u.anchored && u.initialSL > 0.0)
        {
         const double R = MathAbs(u.entryPrice - u.initialSL);
         if(R > 0.0)
           {
            const double r = (u.dir > 0 ? (px - u.entryPrice) / R
                                        : (u.entryPrice - px) / R);
            double L = LadderLock(r);

            //--- B.3.1 : monotone ratchet.  Never emit below the highest
            //--- L ever awarded to this unit.  -1.0 is the silent
            //--- sentinel and must not be cached as a lock.
            if(L > lockHi) { lockHi = L; m_ps.Set(m_ps.KeyLockR(u.ticket), lockHi); }
            L = lockHi;

            if(L > 0.0)                  // armed, locking a strictly positive amount
              {
               const double cand = (u.dir > 0 ? u.entryPrice + L * R
                                              : u.entryPrice - L * R);
               const bool protective = (u.dir > 0 ? cand < px : cand > px);
               if(protective)
                 {
                  if(u.dir > 0 && (best <= 0.0 || cand > best)) { best = cand; who = "LADDER"; }
                  if(u.dir < 0 && (best <= 0.0 || cand < best)) { best = cand; who = "LADDER"; }
                 }
              }
           }
        }

      //--- the combination rule --------------------------------------
      if(best <= 0.0) continue;                        // no eligible candidate: stop stands

      //--- the ratchet: only ever more protective, by at least a point
      const bool improves = (u.dir > 0)
                          ? (best > cur + eps)
                          : (cur <= 0.0 ? true : (best < cur - eps));
      if(!improves) continue;

      //--- SYMBOL_TRADE_STOPS_LEVEL : clamp to the nearest legal
      //--- protective level rather than abandoning the advance.  Log once.
      double newSL = best;
      const double ref = (u.dir > 0 ? m_brk.Bid() : m_brk.Ask());
      if(stopDist > 0.0 && MathAbs(newSL - ref) < stopDist)
        {
         const double clamped = (u.dir > 0 ? ref - stopDist : ref + stopDist);
         //--- accept the clamp only if it is still protective vs the current stop
         const bool ok = (u.dir > 0 ? clamped > cur + eps : (cur <= 0.0 || clamped < cur - eps));
         if(!ok) continue;
         T599_Log(m_magic, "ALG-16", "trail #" + IntegerToString((long)u.ticket) +
                  " candidate from " + who + " was inside the stops level; clamped to " +
                  DoubleToString(clamped, c.digits) + ".");
         newSL = clamped;
        }

      //--- SYMBOL_TRADE_FREEZE_LEVEL : too close to modify right now.
      //--- Skip and retry next tick (do NOT drop the advance).
      if(freezeDist > 0.0 && MathAbs(ref - cur) < freezeDist)
         continue;

      if(m_brk.SetPositionStop(u.ticket, newSL, u.currentTP))
        {
         //--- "armed" line: fire ONCE, the first time this unit's stop
         //--- actually advances off the initial stop.  Auditable proof
         //--- from the Journal of which units ever left the fill stop.
         if(MathAbs(cur - u.initialSL) < eps)
            T599_Log(m_magic, "ALG-16", "trail armed #" + IntegerToString((long)u.ticket) +
                     " by " + who);

         T599_Log(m_magic, "ALG-16", "trail #" + IntegerToString((long)u.ticket) + " " +
                  T599_DirToString(u.dir) + "  " +
                  DoubleToString(cur, c.digits) + " -> " + DoubleToString(newSL, c.digits) +
                  "  [" + who + (u.isRange ? ", breakout" : "") + "]");
        }
     }
  }

#endif // TREE599_TRAILING_MQH
//+------------------------------------------------------------------+
