//+------------------------------------------------------------------+
//|                                                tree599_Entry.mqh  |
//|                                                                   |
//|   tree599 v5.2 - entry manager.                                   |
//|      ALG-10  regime routing                                       |
//|      ALG-11  trend entry: intrabar break of an ACTIVE PROTECTED   |
//|              swing level, via a broker-side pending stop order    |
//|      ALG-12  pyramiding on each subsequent Break of Structure     |
//|      ALG-13  range breakout: close-confirmed N-bar Donchian       |
//|      ALG-14  mode arbitration inside a ranging regime, by bias    |
//|      ALG-15  adoption of an open breakout unit into the pyramid   |
//|                                                                   |
//|   AMENDED v5.2 - what left, and why it matters when reading this: |
//|                                                                   |
//|   The v5.1 mode-switch STATE MACHINE is retired in full.  Gone    |
//|   are the two-consecutive-swing test, the higher-low / lower-high |
//|   pivot tracking, the close-through switch-back test, the re-arm  |
//|   freshness rule, and the four persisted m5* keys that carried    |
//|   all of it across restarts (schedule of retirements, item iv).   |
//|   ALG-14 now delegates the same decision to one published value:  |
//|   a definable M5 trend exists exactly when the entry-timeframe    |
//|   engine bias is +1 or -1.  The INTENT of v5.1 step 14 survives   |
//|   unchanged; its bookkeeping does not.                            |
//|                                                                   |
//|   The 2/2 fractal detector that supplied the entry level is       |
//|   likewise retired (item i).  The level is now the engine's       |
//|   ACTIVE PROTECTED swing, and the word ACTIVE is load-bearing:    |
//|   under v5.1 the most recent confirmed swing stayed the entry     |
//|   level indefinitely, including after price had already traded    |
//|   through it, so the EA could rest an order at a level whose      |
//|   break had already happened and then abstain at the broker       |
//|   check instead.  A consumed level simply does not exist here.    |
//|                                                                   |
//|   Everything decision-like runs on the BAR-CLOSE layer (ALG-8a).  |
//|   The EA computes LEVELS at bar close; the broker compares PRICE  |
//|   against them intrabar.  The single exception is ALG-14d's       |
//|   switch-back, which is a touch-based break and is therefore      |
//|   handled on the tick layer - and which may only ever CANCEL,     |
//|   never create (ruling 4).                                        |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_ENTRY_MQH
#define TREE599_ENTRY_MQH

#include "tree599_Defs.mqh"
#include "tree599_MSAdapter.mqh"
#include "tree599_Broker.mqh"
#include "tree599_Persist.mqh"
#include "tree599_Risk.mqh"
#include "tree599_Pyramid.mqh"

//+------------------------------------------------------------------+
class CEntry
  {
private:
   CBroker          *m_brk;
   CPersist         *m_ps;
   CRisk            *m_risk;
   CPyramid         *m_pyr;
   CMSAdapter       *m_ms;              // the ENTRY-timeframe engine instance

   string            m_symbol;
   long              m_magic;
   EntryParams       m_p;

   int               m_hATR;
   MqlRates          m_rates[];
   double            m_atr[];

   ENUM_T599_MODE    m_mode;
   int               m_modeDir;
   bool              m_routeFromBias;   // ALG-14d applies only to bias-driven routing

   ulong             m_pending;
   datetime          m_lastBar;
   string            m_gateWhy;
   string            m_lastNote;
   string            m_standKey;

   int               Depth(void) const;
   bool              RefreshSeries(void);
   void              FindPending(void);

   void              StandDown(const string key, const string clause, const string msg);
   void              ResolveRoute(const int regime);
   void              ManageTrendPending(const int dir);
   void              TryBreakout(void);
   void              TryAdopt(const int dir);

public:
                     CEntry(void);
   bool              Init(const string sym, const long magic, const EntryParams &p,
                          CBroker *brk, CPersist *ps, CRisk *risk, CPyramid *pyr,
                          CMSAdapter *ms);
   void              Release(void);

   bool              NewBar(void);
   void              OnBarClose(const int regime, const bool breakerTripped);
   void              OnTick(void);                        // ALG-14d only

   void              DeletePendings(const int keepDir);   // ALG-17a. keepDir = 0 deletes ALL

   //--- panel / logging
   ENUM_T599_MODE    Mode(void)         const { return(m_mode);         }
   int               ModeDir(void)      const { return(m_modeDir);      }
   bool              RouteFromBias(void)const { return(m_routeFromBias);}
   ulong             Pending(void)      const { return(m_pending);      }
   string            GateWhy(void)      const { return(m_gateWhy);      }
   string            LastNote(void)     const { return(m_lastNote);     }
  };

//+------------------------------------------------------------------+
CEntry::CEntry(void)
  {
   m_brk           = NULL;
   m_ps            = NULL;
   m_risk          = NULL;
   m_pyr           = NULL;
   m_ms            = NULL;
   m_hATR          = INVALID_HANDLE;
   m_mode          = T599_MODE_IDLE;
   m_modeDir       = T599_NEUTRAL;
   m_routeFromBias = false;
   m_pending       = 0;
   m_lastBar       = 0;
   m_gateWhy       = "";
   m_lastNote      = "";
   m_standKey      = "";
  }

//+------------------------------------------------------------------+
bool CEntry::Init(const string sym, const long magic, const EntryParams &p,
                  CBroker *brk, CPersist *ps, CRisk *risk, CPyramid *pyr,
                  CMSAdapter *ms)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;
   m_brk    = brk;
   m_ps     = ps;
   m_risk   = risk;
   m_pyr    = pyr;
   m_ms     = ms;
   if(m_brk == NULL || m_ps == NULL || m_risk == NULL ||
      m_pyr == NULL || m_ms  == NULL) return(false);

   m_hATR = iATR(m_symbol, m_p.tf, m_p.atrPeriod);          // NFR-9b
   if(m_hATR == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-9b", "INIT FAILED: could not create the entry ATR handle.");
      return(false);
     }

   //--- NOTHING is seeded here any more.  v5.1 replayed 200+ bars to
   //--- rebuild its own swing store before the mode tests could read
   //--- anything; the engine has already done that work in its own
   //--- window, and the adapter's warm-up test (NFR-7b) is what now
   //--- decides whether the reading may be trusted.
   m_lastBar = iTime(m_symbol, m_p.tf, 1);
   return(true);
  }

//+------------------------------------------------------------------+
void CEntry::Release(void)
  {
   if(m_hATR != INVALID_HANDLE) { IndicatorRelease(m_hATR); m_hATR = INVALID_HANDLE; }
  }

//+------------------------------------------------------------------+
//| ALG-13a's window is shifts 2..N+1.  The 2*wing margin v5.1 needed |
//| for the fractal detector is gone with the detector.               |
//+------------------------------------------------------------------+
int CEntry::Depth(void) const
  {
   return(m_p.donchianN + 4 + 16);
  }

//+------------------------------------------------------------------+
bool CEntry::RefreshSeries(void)
  {
   const int d = Depth();
   ArraySetAsSeries(m_rates, true);
   ArraySetAsSeries(m_atr,   true);

   if(CopyRates (m_symbol, m_p.tf, 0, d, m_rates) < d) return(false);
   if(CopyBuffer(m_hATR, 0, 0, d, m_atr)          < d) return(false);
   return(true);
  }

//+------------------------------------------------------------------+
bool CEntry::NewBar(void)
  {
   const datetime t = iTime(m_symbol, m_p.tf, 1);
   if(t <= 0 || t == m_lastBar) return(false);
   m_lastBar = t;
   return(true);
  }

//+------------------------------------------------------------------+
//| ALG-7 : find the pending order we own, straight from the broker.  |
//| Only ONE trend-side pending should ever exist (ALG-11c replaces   |
//| rather than accumulates).  Any surplus is removed on sight.       |
//+------------------------------------------------------------------+
void CEntry::FindPending(void)
  {
   ulong ords[];
   const int n = m_brk.OurOrders(ords);

   m_pending = 0;
   for(int i = 0; i < n; i++)
     {
      if(m_pending == 0) { m_pending = ords[i]; continue; }

      T599_Log(m_magic, "ALG-11c", "surplus pending #" + IntegerToString((long)ords[i]) +
               " removed - only one trend-side order may exist at a time.");
      m_brk.DeleteOrder(ords[i]);
     }
  }

//+------------------------------------------------------------------+
void CEntry::DeletePendings(const int keepDir)
  {
   ulong ords[];
   const int n = m_brk.OurOrders(ords);

   for(int i = 0; i < n; i++)
     {
      if(!OrderSelect(ords[i])) continue;

      const long type = OrderGetInteger(ORDER_TYPE);
      const int  d    = (type == ORDER_TYPE_BUY_STOP  ? T599_BULL :
                        (type == ORDER_TYPE_SELL_STOP ? T599_BEAR : T599_NEUTRAL));

      if(keepDir != 0 && d == keepDir) continue;           // aligned - leave it standing

      if(m_brk.DeleteOrder(ords[i]) && ords[i] == m_pending) m_pending = 0;
     }

   if(keepDir == 0) m_pending = 0;
  }

//+------------------------------------------------------------------+
//| A stand-down is a bar on which routing wanted to act but a         |
//| pre-order check refused.  It always updates the panel note; it     |
//| writes to the JOURNAL only when the reason CATEGORY changes, so a  |
//| headless tester run records WHY it stayed flat without flooding    |
//| one line per bar.                                                  |
//+------------------------------------------------------------------+
void CEntry::StandDown(const string key, const string clause, const string msg)
  {
   m_lastNote = msg;
   if(key == m_standKey) return;
   m_standKey = key;
   T599_Log(m_magic, clause, "STAND DOWN: " + msg);
  }

//+------------------------------------------------------------------+
//| ALG-10 : regime routing.  Three lines of logic where v5.1 had a   |
//| state machine.                                                    |
//|                                                                   |
//|   ALG-10a  a latched H1 trend governs outright, directionally     |
//|            filtered.  The entry-timeframe bias need not agree:    |
//|            the pending order at the protected level IS the        |
//|            confirmation mechanism, and requiring the bias to      |
//|            agree as well would be a second, undocumented filter.  |
//|            (Author's ruling 2, 20 July 2026.)                     |
//|                                                                   |
//|   ALG-10b  in a ranging regime, routing follows the published     |
//|            entry-timeframe bias.  Non-zero routes the trend       |
//|            strategy in the bias direction; zero routes the        |
//|            breakout.  Mutually exclusive, never both.             |
//+------------------------------------------------------------------+
void CEntry::ResolveRoute(const int regime)
  {
   //--- ALG-10a
   if(regime != T599_NEUTRAL)
     {
      m_mode          = T599_MODE_TREND;
      m_modeDir       = regime;
      m_routeFromBias = false;
      return;
     }

   //--- Operator switch: with ranging trading disabled the EA takes ONLY
   //--- H1-confirmed trends.  Both ranging behaviours stand down here,
   //--- before any routing runs, so no breakout unit is ever opened.
   if(!m_p.tradeRanging)
     {
      m_mode          = T599_MODE_IDLE;
      m_modeDir       = T599_NEUTRAL;
      m_routeFromBias = false;
      StandDown("no-range", "ALG-10b",
                "ranging regime and InpTradeInRanging is off - taking only H1-confirmed trends.");
      return;
     }

   //--- ALG-10b / ALG-14a
   const int bias = m_ms.BiasClosed();

   if(bias != T599_NEUTRAL)
     {
      m_mode          = T599_MODE_TREND;
      m_modeDir       = bias;
      m_routeFromBias = true;
      TryAdopt(bias);                                      // ALG-15a
      return;
     }

   m_mode          = T599_MODE_BREAKOUT;
   m_modeDir       = T599_NEUTRAL;
   m_routeFromBias = true;
  }

//+------------------------------------------------------------------+
//| ALG-15 : adoption.                                                |
//|                                                                   |
//| The trigger is ALG-14a - the entry-timeframe bias becoming        |
//| definable - and NOT an H1 regime latch.  That distinction was     |
//| flagged as a possible specification gap during the v5.1 build and |
//| the frozen v5.2 text settles it: 15a reads "the condition in 14a  |
//| is met", and 14a is about the M5 bias.  An H1 latch with a bias   |
//| of 0 therefore routes to trend WITHOUT adopting an open breakout  |
//| unit, which continues on PSAR plus ATR-step until the bias agrees.|
//| ALG-15e explicitly permits that coexistence.                      |
//+------------------------------------------------------------------+
void CEntry::TryAdopt(const int dir)
  {
   Unit u;
   if(!m_pyr.RangeUnit(u)) return;

   //--- ALG-15e : direction disagreement.  No adoption, no interference.
   if(u.dir != dir)
     {
      T599_Log(m_magic, "ALG-15e", "NO ADOPTION: the open breakout unit is " +
               T599_DirToString(u.dir) + " but the definable trend is " +
               T599_DirToString(dir) + ". It exits on its own trail as the opposing " +
               "structure develops; the trend strategy starts fresh. A breakout unit and " +
               "an opposing definable trend may coexist.");
      return;
     }

   m_pyr.Adopt(u.ticket);

   //--- ALG-15c : the unit keeps its 1.5-ATR stop as the floor, but any
   //--- target it carried under ALG-13d is removed - a pyramid unit
   //--- rides the ensemble, and a fixed target would cut the very trend
   //--- the adoption existed to capture.
   //---
   //--- v5.1 executed this implicitly, by having the trail pass 0.0 for
   //--- every non-breakout unit on its next ratchet.  Under Amendment A
   //--- a trend unit may hold a take profit of its own, so the trail no
   //--- longer zeroes anything and this strip is done here, once,
   //--- explicitly.  Note what is NOT happening: the adopted unit does
   //--- not then acquire an InpTakeProfitR target, because A2 sets a
   //--- take profit at FILL and this unit filled as a breakout.  It
   //--- rides the ensemble from here, which is what 15c intends.
   if(u.currentTP > 0.0)
     {
      if(m_brk.SetPositionStop(u.ticket, u.currentSL, 0.0))
         T599_Log(m_magic, "ALG-15c", "ALG-13d target removed from the adopted unit #" +
                  IntegerToString((long)u.ticket) + " - it rides the trailing ensemble now.");
     }
  }

//+------------------------------------------------------------------+
//| ALG-11 / ALG-12 : one resting stop order at the ACTIVE PROTECTED  |
//| swing in the trade direction.                                     |
//|                                                                   |
//| ALG-12a's add trigger and ALG-11's base entry are the SAME        |
//| mechanic, which is why they share this function.  A Break of      |
//| Structure is, by construction, price trading through the active   |
//| protected level - so a resting stop order at that level fills at  |
//| the instant the engine would publish the BOS.  The event and the  |
//| fill are the same moment, not two moments to be correlated.       |
//|                                                                   |
//| The attached stop is re-cut from ATR[1] on EVERY bar the order    |
//| rests.  ALG-11e wants ATR(break_bar - 1), and the break bar is    |
//| whichever bar the order eventually fills on - unknowable at       |
//| placement.  Refreshing it each bar close is what makes the clause |
//| true whenever the fill actually lands.                            |
//+------------------------------------------------------------------+
void CEntry::ManageTrendPending(const int dir)
  {
   const SymbolCtx c = m_brk.Ctx();

   //--- ALG-12c : the cap
   if(!m_pyr.CapOK(dir))
     {
      m_gateWhy = "cap reached (" + IntegerToString(m_p.maxPyramidUnits) + " units)";
      DeletePendings(0);
      return;
     }

   //--- ALG-12b : the 1.5R gate
   string why = "";
   if(!m_pyr.GateOpen(dir, m_rates[1].close, why))
     {
      m_gateWhy = why;
      if(m_pending != 0)
         T599_Log(m_magic, "ALG-12b", "GATE CLOSED (" + why +
                  ") - pending add deleted until it passes again.");
      DeletePendings(0);
      return;
     }
   m_gateWhy = why;

   //--- NFR-10 : conditions
   if(!m_brk.SpreadOK())
     {
      StandDown("spread", "NFR-10", "spread " + IntegerToString(m_brk.SpreadPoints()) +
                "pt exceeds InpMaxSpreadPoints - no trend order while the market is this wide.");
      DeletePendings(0);
      return;
     }

   //--- ALG-11a : the level.  ACTIVE protected swing only.  Where the
   //--- previous one was consumed by a break and no new swing has yet
   //--- confirmed, there is no level and the EA abstains - it does not
   //--- fall back to the last one it saw.
   double level = 0.0;
   const bool haveLevel = (dir > 0 ? m_ms.ProtectedHigh(level) : m_ms.ProtectedLow(level));
   if(!haveLevel || level <= 0.0)
     {
      StandDown("nolevel", "ALG-11a",
                "no ACTIVE protected swing " + (dir > 0 ? "high" : "low") +
                " on the entry timeframe - the previous one was consumed by a break and no " +
                "new swing has confirmed yet. Abstaining rather than resting an order at a " +
                "level whose break has already happened.");
      DeletePendings(0);
      return;
     }

   //--- ALG-11b : level plus a spread / one-point buffer
   const double buf   = MathMax(m_brk.SpreadPrice(), (double)m_p.entryBufferPts * c.point);
   const double price = (dir > 0 ? level + buf : level - buf);

   //--- ALG-11e : the stop, cut from the PRECEDING candle's ATR
   const double atr = m_atr[1];
   if(atr <= 0.0)
     {
      StandDown("noatr", "ALG-11e", "entry-timeframe ATR is not ready - cannot size the stop.");
      DeletePendings(0);
      return;
     }

   const double sl = (dir > 0 ? level - m_p.atrStopMult * atr
                              : level + m_p.atrStopMult * atr);

   //--- ALG-6 : sized off the actual fill-to-stop distance, buffer included
   const double dist = MathAbs(price - sl);
   const double vol  = m_risk.Lots(dist);
   if(vol <= 0.0)
     {
      StandDown("volfloor", "ALG-6a", "risk of " + DoubleToString(m_risk.RiskPercent(), 2) +
                "% sizes below the symbol's minimum lot at this stop distance - " +
                "abstaining rather than rounding up into unplanned risk.");
      DeletePendings(0);
      return;
     }

   //--- place ------------------------------------------------------
   //--- No target is attached here.  Under Amendment A2 a take profit is
   //--- measured off the ACTUAL fill-to-stop distance, and the fill
   //--- price of a pending stop order is not known until it fills.
   //--- CPyramid::ApplyTargets writes it on the tick the fill appears.
   if(m_pending == 0)
     {
      ulong t = 0;
      if(m_brk.PlaceStop(dir, price, sl, vol, T599_TAG_TREND, t))
        {
         m_pending  = t;
         m_standKey = "";
         m_lastNote = "pending armed";
         T599_Log(m_magic, "ALG-11b", "PENDING " + T599_DirToString(dir) + "-STOP #" +
                  IntegerToString((long)t) + " at " + DoubleToString(price, c.digits) +
                  "  SL " + DoubleToString(sl, c.digits) +
                  "  " + DoubleToString(vol, 2) + " lots" +
                  "  (protected level " + DoubleToString(level, c.digits) +
                  ", ATR " + DoubleToString(atr, c.digits) + ")" +
                  (m_pyr.CountTrend(dir) > 0 ? "  [pyramid add on next BOS: " + m_gateWhy + "]"
                                             : "  [base unit]"));
        }
      else
        {
         m_lastNote = "abstained (see journal)";
        }
      return;
     }

   //--- maintain (ALG-11c) -----------------------------------------
   if(!OrderSelect(m_pending)) { m_pending = 0; return; }

   const double curPrice = OrderGetDouble(ORDER_PRICE_OPEN);
   const double curSL    = OrderGetDouble(ORDER_SL);
   const double curVol   = OrderGetDouble(ORDER_VOLUME_CURRENT);
   const long   curType  = OrderGetInteger(ORDER_TYPE);
   const int    curDir   = (curType == ORDER_TYPE_BUY_STOP ? T599_BULL : T599_BEAR);

   const bool dirWrong = (curDir != dir);
   const bool volMoved = (MathAbs(curVol   - vol)   >= c.stepVol);
   const bool lvlMoved = (MathAbs(curPrice - price) >= c.point);
   const bool slMoved  = (MathAbs(curSL    - sl)    >= c.point);

   //--- MT5 cannot change an order's VOLUME.  A re-sized order must be
   //--- deleted and re-placed - which is also exactly what ALG-11c
   //--- prescribes when the engine confirms a newer swing.
   if(dirWrong || volMoved)
     {
      m_brk.DeleteOrder(m_pending);
      m_pending = 0;

      ulong t = 0;
      if(m_brk.PlaceStop(dir, price, sl, vol, T599_TAG_TREND, t))
        {
         m_pending = t;
         T599_Log(m_magic, "ALG-11c", "pending REPLACED at " + DoubleToString(price, c.digits) +
                  " (" + (dirWrong ? "direction changed" : "size changed") + ")");
        }
      return;
     }

   if(lvlMoved || slMoved)
     {
      if(m_brk.ModifyStop(m_pending, price, sl) && lvlMoved)
         T599_Log(m_magic, "ALG-11c", "the engine confirmed a newer swing - pending moved to " +
                  DoubleToString(price, c.digits) + "  SL " + DoubleToString(sl, c.digits));
     }
  }

//+------------------------------------------------------------------+
//| ALG-13 : the N-bar Donchian break.  Runs only while the regime is |
//| ranging AND the entry-timeframe bias is 0.                        |
//|                                                                   |
//| The close-confirmed trigger is retained HERE deliberately: the    |
//| intrabar break entry of ALG-11 belongs to the trend path only.    |
//| Inside a range, an intrabar trigger is a liquidity sweep waiting  |
//| to happen.                                                        |
//|                                                                   |
//| The channel is measured over the N bars PRECEDING the closing bar |
//| (shifts 2 .. N+1).  Including the bar itself would make the break |
//| arithmetically impossible - a close can never exceed its own high.|
//+------------------------------------------------------------------+
void CEntry::TryBreakout(void)
  {
   //--- ALG-13 and ALG-15 both speak of "the breakout position",
   //--- singular; and without this guard a close that stays beyond the
   //--- channel would re-fire every bar.
   Unit open;
   if(m_pyr.RangeUnit(open))
     {
      m_lastNote = "breakout unit already open";
      return;
     }

   if(!m_brk.SpreadOK())
     {
      StandDown("spread", "NFR-10", "spread " + IntegerToString(m_brk.SpreadPoints()) +
                "pt - no breakout entry while the market is this wide.");
      return;
     }

   const int N = m_p.donchianN;
   if(ArraySize(m_rates) < N + 2) return;

   double hh = m_rates[2].high;
   double ll = m_rates[2].low;
   for(int s = 2; s <= N + 1; s++)
     {
      if(m_rates[s].high > hh) hh = m_rates[s].high;
      if(m_rates[s].low  < ll) ll = m_rates[s].low;
     }

   const double c1 = m_rates[1].close;
   int dir = T599_NEUTRAL;
   if(c1 > hh)      dir = T599_BULL;
   else if(c1 < ll) dir = T599_BEAR;
   else
     {
      StandDown("channel", "ALG-13a", "close is inside the " + IntegerToString(N) +
                "-bar Donchian channel - no break to trade.");
      return;
     }

   const double atr = m_atr[1];
   if(atr <= 0.0)
     {
      StandDown("noatr", "ALG-13b",
                "entry-timeframe ATR is not ready - cannot size the breakout stop.");
      return;
     }

   const SymbolCtx c = m_brk.Ctx();

   //--- ALG-13c : sized off the 1.5-ATR stop WITH the spread accounted for
   const double stopDist = m_p.atrStopMult * atr + m_brk.SpreadPrice();
   const double vol      = m_risk.Lots(stopDist);
   if(vol <= 0.0)
     {
      StandDown("volfloor", "ALG-6a", "risk of " + DoubleToString(m_risk.RiskPercent(), 2) +
                "% sizes below the symbol's minimum lot at this stop distance.");
      return;
     }

   const double entry = (dir > 0 ? m_brk.Ask() : m_brk.Bid());
   const double sl    = (dir > 0 ? entry - m_p.atrStopMult * atr
                                 : entry + m_p.atrStopMult * atr);

   //--- ALG-13d : the target, measured off the entry ATR rather than a
   //--- drawn structure.  0 means no target and the unit rides its
   //--- trail.  This is InpRangeRR's ONLY use, and it governs breakout
   //--- units alone - Amendment A's InpTakeProfitR never touches them,
   //--- because a position carries exactly one target and ALG-15c
   //--- removes THIS one on adoption.
   double tp = 0.0;
   if(m_p.rangeRR > 0.0)
      tp = (dir > 0 ? entry + m_p.atrStopMult * atr * m_p.rangeRR
                    : entry - m_p.atrStopMult * atr * m_p.rangeRR);

   ulong t = 0;
   if(m_brk.MarketEntry(dir, vol, sl, tp, T599_TAG_RANGE, t))
     {
      m_standKey = "";
      m_lastNote = "breakout fired";
      T599_Log(m_magic, "ALG-13a", "DONCHIAN BREAK " + T599_DirToString(dir) +
               ": close " + DoubleToString(c1, c.digits) +
               (dir > 0 ? " above the " : " below the ") + IntegerToString(N) +
               "-bar extreme " + DoubleToString(dir > 0 ? hh : ll, c.digits) +
               ". Entry " + DoubleToString(entry, c.digits) +
               "  SL " + DoubleToString(sl, c.digits) +
               (tp > 0.0 ? "  TP " + DoubleToString(tp, c.digits) : "  no target") +
               "  " + DoubleToString(vol, 2) + " lots. Trails on PSAR + ATR-step until adopted.");
     }
  }

//+------------------------------------------------------------------+
//| ALG-14d : the switch-back.  THE ONLY INTRABAR ACTION IN THIS      |
//| CLASS, and it can only ever CANCEL (ruling 4).                    |
//|                                                                   |
//| A Change of Character published against the prevailing bias sets  |
//| that bias to 0, which stands trend routing down.  The clause is   |
//| explicit that this is a touch-based break and not a confirmed     |
//| candle close, so waiting for the bar to close would leave a       |
//| trend-side order resting through a structure the engine has       |
//| already said is broken.                                           |
//|                                                                   |
//| SCOPE.  ALG-14 governs arbitration INSIDE A RANGING REGIME, so    |
//| this fires only where routing came from the bias.  Under a        |
//| latched H1 trend, ALG-10a governs outright and the H1 regime has  |
//| not changed; the pending order is then maintained at bar close by |
//| ALG-11c like any other, and it is ALG-17 that acts on a genuine   |
//| regime flip.                                                      |
//|                                                                   |
//| Nothing is opened, sized, replaced or force-closed here.  Open    |
//| positions are explicitly NOT closed (ALG-14e): a structural       |
//| cool-off is not a reversal signal, and a pyramided stack is not   |
//| dumped because the routing changed.                               |
//+------------------------------------------------------------------+
void CEntry::OnTick(void)
  {
   if(m_mode != T599_MODE_TREND) return;
   if(!m_routeFromBias)          return;
   if(m_pending == 0)            return;

   if(!m_ms.NewChochAgainst(m_modeDir)) return;

   T599_Log(m_magic, "ALG-14d", "SWITCH-BACK: a " +
            (m_modeDir > 0 ? "bearish" : "bullish") + " Change of Character was published " +
            "against the prevailing " + T599_DirToString(m_modeDir) + " bias. Trend routing " +
            "stands down and the trend-side pending order is deleted. Open positions are NOT " +
            "force-closed (ALG-14e) - the trailing ensemble handles them.");

   DeletePendings(0);

   m_lastNote = "switch-back: CHOCH against the bias";
   m_gateWhy  = "";
  }

//+------------------------------------------------------------------+
//| ALG-8a : the bar-close layer.  Everything decision-like happens   |
//| here, exactly once per completed entry-timeframe bar.             |
//+------------------------------------------------------------------+
void CEntry::OnBarClose(const int regime, const bool breakerTripped)
  {
   if(!RefreshSeries()) return;

   FindPending();                         // ALG-7
   ResolveRoute(regime);                  // ALG-10, ALG-14, ALG-15

   //--- ALG-19 : the breaker outranks everything below it.
   if(breakerTripped)
     {
      m_gateWhy  = "";
      m_lastNote = "CIRCUIT BREAKER - no new entries today";
      DeletePendings(0);
      return;
     }

   if(m_mode == T599_MODE_TREND)
     {
      ManageTrendPending(m_modeDir);
     }
   else if(m_mode == T599_MODE_BREAKOUT)
     {
      m_gateWhy = "";
      DeletePendings(0);                  // no trend routing -> no resting trend order
      TryBreakout();
     }
   else
     {
      DeletePendings(0);
     }
  }

#endif // TREE599_ENTRY_MQH
//+------------------------------------------------------------------+
