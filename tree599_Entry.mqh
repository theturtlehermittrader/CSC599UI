//+------------------------------------------------------------------+
//|                                                tree599_Entry.mqh  |
//|                                                                   |
//|   tree599 v5.1 - entry manager.                                   |
//|      ALG-10  regime routing                                       |
//|      ALG-11  trend entry: intrabar break of structure via a       |
//|              broker-side pending stop order                       |
//|      ALG-12  pyramiding: the same mechanic, gated on 1.5R         |
//|      ALG-13  range breakout: close-confirmed N-bar Donchian       |
//|      ALG-14  mode switch inside a ranging regime, and back        |
//|      ALG-15  adoption of an open breakout unit into the pyramid   |
//|                                                                   |
//|   Everything in here runs on the BAR-CLOSE layer (ALG-8a).  The   |
//|   EA computes LEVELS at bar close; the broker compares PRICE      |
//|   against them intrabar.  The EA never polls ticks for an entry.  |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_ENTRY_MQH
#define TREE599_ENTRY_MQH

#include "tree599_Defs.mqh"
#include "tree599_Structure.mqh"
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

   string            m_symbol;
   long              m_magic;
   EntryParams       m_p;

   CStructure        m_m5;              // ALG-9c detector, on the ENTRY timeframe
   int               m_hATR;

   MqlRates          m_rates[];
   double            m_atr[];

   //--- ALG-14 mode state.  Persisted: it is pure EA state and can be
   //--- reconstructed from nothing the broker knows (NFR-1).
   bool              m_m5TrendOn;
   int               m_m5TrendDir;
   double            m_m5Pivot;         // the higher low / lower high that holds the mode up
   datetime          m_m5RearmAt;       // structure must be NEWER than this to re-earn the switch

   ENUM_T599_MODE    m_mode;
   int               m_modeDir;

   ulong             m_pending;         // our single trend-side pending order
   datetime          m_lastBar;
   string            m_gateWhy;
   string            m_lastNote;
   string            m_standKey;        // last stand-down reason logged, to throttle repeats

   int               Depth(void) const;
   bool              RefreshSeries(void);
   void              FindPending(void);
   void              SaveMode(void);
   void              LoadMode(void);
   bool              StructureIsFresh(void) const;

   void              StandDown(const string key, const string clause, const string msg);
   void              ResolveMode(const int regime);
   void              ManageTrendPending(const int dir);
   void              TryBreakout(void);
   void              TryAdopt(const int dir);

public:
                     CEntry(void);
   bool              Init(const string sym, const long magic, const EntryParams &p,
                          CBroker *brk, CPersist *ps, CRisk *risk, CPyramid *pyr);
   void              Release(void);

   bool              NewBar(void);
   void              OnBarClose(const int regime, const bool breakerTripped);

   void              DeletePendings(const int keepDir);   // ALG-17a. keepDir = 0 deletes ALL

   //--- panel / logging
   ENUM_T599_MODE    Mode(void)      const { return(m_mode);      }
   int               ModeDir(void)   const { return(m_modeDir);   }
   bool              M5TrendOn(void) const { return(m_m5TrendOn); }
   double            M5Pivot(void)   const { return(m_m5Pivot);   }
   ulong             Pending(void)   const { return(m_pending);   }
   string            GateWhy(void)   const { return(m_gateWhy);   }
   string            LastNote(void)  const { return(m_lastNote);  }
   int               SwingHighs(void)const { return(m_m5.HighCount()); }
   int               SwingLows(void) const { return(m_m5.LowCount());  }
  };

//+------------------------------------------------------------------+
CEntry::CEntry(void)
  {
   m_brk        = NULL;
   m_ps         = NULL;
   m_risk       = NULL;
   m_pyr        = NULL;
   m_hATR       = INVALID_HANDLE;
   m_m5TrendOn  = false;
   m_m5TrendDir = T599_NEUTRAL;
   m_m5Pivot    = 0.0;
   m_m5RearmAt  = 0;
   m_mode       = T599_MODE_IDLE;
   m_modeDir    = T599_NEUTRAL;
   m_pending    = 0;
   m_lastBar    = 0;
   m_gateWhy    = "";
   m_lastNote   = "";
   m_standKey   = "";
  }

//+------------------------------------------------------------------+
bool CEntry::Init(const string sym, const long magic, const EntryParams &p,
                  CBroker *brk, CPersist *ps, CRisk *risk, CPyramid *pyr)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;
   m_brk    = brk;
   m_ps     = ps;
   m_risk   = risk;
   m_pyr    = pyr;
   if(m_brk == NULL || m_ps == NULL || m_risk == NULL || m_pyr == NULL) return(false);

   m_hATR = iATR(m_symbol, m_p.tf, m_p.atrPeriod);          // NFR-9
   if(m_hATR == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-9", "INIT FAILED: could not create the entry ATR handle.");
      return(false);
     }

   if(!m_m5.Init(m_symbol, m_p.tf, m_magic)) return(false);

   LoadMode();

   //--- NFR-1 : rebuild the M5 swing store over recent history so the
   //--- mode tests have real structure to read on the very first bar.
   const int seed = MathMax(200, Depth());
   if(m_m5.RefreshSeries(seed + 8))
     {
      for(int s = seed; s >= 1; s--) m_m5.OnBarClose(s);
      T599_Log(m_magic, "NFR-1", "M5 structure seeded over " + IntegerToString(seed) +
               " bars: " + IntegerToString(m_m5.HighCount()) + " swing highs, " +
               IntegerToString(m_m5.LowCount()) + " swing lows.");
     }

   m_lastBar = iTime(m_symbol, m_p.tf, 1);
   return(true);
  }

//+------------------------------------------------------------------+
void CEntry::Release(void)
  {
   if(m_hATR != INVALID_HANDLE) { IndicatorRelease(m_hATR); m_hATR = INVALID_HANDLE; }
  }

//+------------------------------------------------------------------+
int CEntry::Depth(void) const
  {
   int d = m_p.donchianN + 4;                       // ALG-13a window: shifts 2 .. N+1
   if(d < 2 * T599_FRACTAL_WING + 4) d = 2 * T599_FRACTAL_WING + 4;
   return(d + 16);
  }

//+------------------------------------------------------------------+
bool CEntry::RefreshSeries(void)
  {
   const int d = Depth();

   ArraySetAsSeries(m_rates, true);
   ArraySetAsSeries(m_atr,   true);

   if(CopyRates (m_symbol, m_p.tf, 0, d, m_rates) < d) return(false);
   if(CopyBuffer(m_hATR, 0, 0, d, m_atr)          < d) return(false);
   return(m_m5.RefreshSeries(d));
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
void CEntry::SaveMode(void)
  {
   m_ps.Set("m5on",    m_m5TrendOn ? 1.0 : 0.0);
   m_ps.Set("m5dir",   (double)m_m5TrendDir);
   m_ps.Set("m5pivot", m_m5Pivot);
   m_ps.Set("m5rearm", (double)m_m5RearmAt);
  }

void CEntry::LoadMode(void)
  {
   m_m5TrendOn  = (m_ps.Get("m5on", 0.0) > 0.5);
   m_m5TrendDir = (int)m_ps.Get("m5dir", 0.0);
   m_m5Pivot    = m_ps.Get("m5pivot", 0.0);
   m_m5RearmAt  = (datetime)(long)m_ps.Get("m5rearm", 0.0);

   if(m_m5TrendOn)
      T599_Log(m_magic, "NFR-1", "resumed M5 trend mode " + T599_DirToString(m_m5TrendDir) +
               ", pivot " + DoubleToString(m_m5Pivot, _Digits));
  }

//+------------------------------------------------------------------+
//| ALG-7 : find the pending order we own, straight from the broker.  |
//| The EA keeps no cached ticket that could go stale behind its      |
//| back - if a fill, a manual deletion or a restart changed the      |
//| picture, this is where we find out.                               |
//|                                                                   |
//| Only ONE trend-side pending should ever exist (ALG-11c replaces   |
//| rather than accumulates).  Any surplus is a bug or an outside     |
//| interference, and is removed on sight.                            |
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
//| ALG-17a / ALG-14d / ALG-19.                                       |
//|                                                                   |
//| keepDir = 0   delete every pending order we own                    |
//| keepDir = +/-1  delete every pending order EXCEPT that side - used |
//|              by the ALG-17a flip, which cancels only the orders    |
//|              that oppose the newly latched regime.                 |
//|                                                                   |
//| Every pending this EA places is a TREND-side order: the breakout   |
//| path (ALG-13) is close-confirmed and enters at market, so it never |
//| leaves a resting order behind.  "Delete trend-side pending orders" |
//| therefore means all of ours, and nothing else's.                   |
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
//| ALG-14f : "must pass the strict test in 14a) again from scratch." |
//|                                                                   |
//| Taken literally, re-testing 14a on the bar after a switch-back    |
//| would re-fire it instantly: the three swings that defined the     |
//| trend are all still sitting in the store, unchanged.  The break   |
//| of the pivot did not delete them.                                 |
//|                                                                   |
//| So "from scratch" is enforced structurally: the newest swing high |
//| AND the newest swing low must both post-date the moment the mode  |
//| stood down.  Two genuinely new pivots must form before the switch |
//| can be earned again - in either direction.                        |
//+------------------------------------------------------------------+
bool CEntry::StructureIsFresh(void) const
  {
   if(m_m5RearmAt == 0) return(true);
   return(m_m5.NewestHighTime() > m_m5RearmAt && m_m5.NewestLowTime() > m_m5RearmAt);
  }

//+------------------------------------------------------------------+
//| A stand-down is a bar on which routing wanted to act but a         |
//| pre-order check refused - spread, no level yet, sizing floor.      |
//| It always updates the panel note; it writes to the JOURNAL only    |
//| when the reason CATEGORY changes, so a headless tester run (where  |
//| the panel is invisible) records WHY it stayed flat without         |
//| flooding one line per bar. A successful placement resets the key,  |
//| so the next stand-down re-announces itself.                        |
//+------------------------------------------------------------------+
void CEntry::StandDown(const string key, const string clause, const string msg)
  {
   m_lastNote = msg;
   if(key == m_standKey) return;
   m_standKey = key;
   T599_Log(m_magic, clause, "STAND DOWN: " + msg);
  }

//+------------------------------------------------------------------+
//| ALG-10 : regime routing, and ALG-14 inside a ranging regime.      |
//+------------------------------------------------------------------+
void CEntry::ResolveMode(const int regime)
  {
   const double c1 = m_rates[1].close;

   //--- ALG-10a : a latched trend regime governs outright.
   if(regime != T599_NEUTRAL)
     {
      if(m_m5TrendOn)
        {
         m_m5TrendOn = false;
         m_m5RearmAt = m_rates[1].time;
         SaveMode();
         T599_Log(m_magic, "ALG-10a", "H1 regime latched " + T599_RegimeToString(regime) +
                  " - the M5 sub-mode stands down and the regime routes directly.");
        }
      m_mode    = T599_MODE_TREND;
      m_modeDir = regime;
      return;
     }

   //--- Operator switch: when ranging trading is disabled, the EA takes
   //--- ONLY H1-confirmed trends.  Both ranging behaviours - the Donchian
   //--- breakout AND the M5 mode-switch trend - stand down here, before
   //--- any of the mode machinery runs, so the journal stays quiet and
   //--- no breakout unit is ever opened for adoption.
   if(!m_p.tradeRanging)
     {
      if(m_m5TrendOn)
        {
         m_m5TrendOn = false;
         m_m5RearmAt = m_rates[1].time;
         SaveMode();
        }
      m_mode    = T599_MODE_IDLE;
      m_modeDir = T599_NEUTRAL;
      StandDown("no-range", "ALG-10b",
                "ranging regime and InpTradeInRanging is off - taking only H1-confirmed trends.");
      return;
     }

   //--- ALG-10b : ranging.  Breakout runs UNTIL a defined M5 trend appears.
   if(m_m5TrendOn)
     {
      //--- ALG-14d : switch-back.  A confirmed CLOSE through the most
      //--- recent higher low (uptrend) kills the premise that earned
      //--- the switch.  Entry into trend mode is hard - two consecutive
      //--- swings; exit is easy - one opposing change of character.
      //--- Hysteresis philosophy applied structurally, not numerically.
      const bool killed = (m_m5Pivot > 0.0) &&
                          (m_m5TrendDir > 0 ? c1 < m_m5Pivot : c1 > m_m5Pivot);

      if(killed)
        {
         T599_Log(m_magic, "ALG-14d", "SWITCH-BACK: close " + DoubleToString(c1, _Digits) +
                  " broke the " + (m_m5TrendDir > 0 ? "higher low " : "lower high ") +
                  DoubleToString(m_m5Pivot, _Digits) +
                  ". M5 trend mode OFF, breakout resumes, trend-side pendings deleted. " +
                  "Open positions are NOT force-closed (ALG-14e) - the ensemble handles them.");

         m_m5TrendOn = false;
         m_m5RearmAt = m_rates[1].time;
         SaveMode();
         DeletePendings(0);
        }
      else
        {
         //--- the pivot ratchets forward as new qualifying swings confirm
         double p = 0.0;
         if(m_m5TrendDir > 0 && m_m5.MostRecentHigherLow(p) && p > m_m5Pivot)
           { m_m5Pivot = p; SaveMode(); }
         if(m_m5TrendDir < 0 && m_m5.MostRecentLowerHigh(p) && p < m_m5Pivot)
           { m_m5Pivot = p; SaveMode(); }
        }
     }

   //--- ALG-14a : the strict test.  TWO consecutive higher highs AND
   //--- higher lows.  The strictness lives in the definition because
   //--- this boundary has no downstream hysteresis latch to smooth it.
   if(!m_m5TrendOn)
     {
      int d = T599_NEUTRAL;
      if(m_m5.DefinedTrend(d) && StructureIsFresh())
        {
         double p = 0.0;
         const bool havePivot = (d > 0 ? m_m5.MostRecentHigherLow(p) : m_m5.MostRecentLowerHigh(p));
         if(havePivot && p > 0.0)
           {
            m_m5TrendOn  = true;
            m_m5TrendDir = d;
            m_m5Pivot    = p;
            SaveMode();

            T599_Log(m_magic, "ALG-14b", "MODE SWITCH: a defined M5 " + T599_DirToString(d) +
                     " trend fired inside a ranging regime (two consecutive HH+HL). " +
                     "Breakout OFF, trend ON. Pivot " + DoubleToString(p, _Digits));

            TryAdopt(d);                              // ALG-15
           }
        }
     }

   m_mode    = (m_m5TrendOn ? T599_MODE_TREND : T599_MODE_BREAKOUT);
   m_modeDir = (m_m5TrendOn ? m_m5TrendDir    : T599_NEUTRAL);
  }

//+------------------------------------------------------------------+
//| ALG-15 : adoption.                                                |
//+------------------------------------------------------------------+
void CEntry::TryAdopt(const int dir)
  {
   Unit u;
   if(!m_pyr.RangeUnit(u)) return;

   //--- ALG-15e : direction disagreement.  No adoption, no interference.
   if(u.dir != dir)
     {
      T599_Log(m_magic, "ALG-15e", "NO ADOPTION: the open breakout unit is " +
               T599_DirToString(u.dir) + " but the newly defined trend is " +
               T599_DirToString(dir) + ". It exits on its own PSAR trail as the " +
               "opposing structure develops; the trend strategy starts fresh.");
      return;
     }

   m_pyr.Adopt(u.ticket);

   //--- ALG-15c : it keeps its 1.5-ATR stop as the floor, but a pyramid
   //--- unit must not carry a fixed target - it rides the ensemble now.
   if(u.currentTP > 0.0)
     {
      if(m_brk.SetPositionStop(u.ticket, u.currentSL, 0.0))
         T599_Log(m_magic, "ALG-15c", "target removed from the adopted unit - it rides the trail.");
     }
  }

//+------------------------------------------------------------------+
//| ALG-11 / ALG-12 : one resting stop order, sitting at the most     |
//| recent confirmed swing in the trade direction.                    |
//|                                                                   |
//| The stop is re-cut from ATR[1] on EVERY bar the order rests.      |
//| ALG-11e wants ATR(break_bar - 1), and the break bar is whichever  |
//| bar the order eventually fills on - unknowable at placement.      |
//| Refreshing the attached stop each bar close is what makes the     |
//| clause true whenever the fill actually lands.                     |
//+------------------------------------------------------------------+
void CEntry::ManageTrendPending(const int dir)
  {
   const SymbolCtx c = m_brk.Ctx();

   //--- Structure-factor gate (operator ruling).  A trend entry is valid
   //--- only while M5 structure is CONFIRMED in the trade direction.
   //--- State() == dir is not a raw break: the ChoCh state machine sets
   //--- it only after the impulse breaks structure AND price then prints
   //--- the first higher low (longs) - the pullback.  So the swing high
   //--- High(0) points at is the post-pullback impulse high, and the
   //--- buy-stop fills on the continuation break of it.  When a higher
   //--- low is later broken, State() leaves +1, this gate shuts, and any
   //--- resting pending is deleted until a fresh ChoCh re-confirms -
   //--- "no pending orders until another ChoCh".  Open positions are not
   //--- touched; a structural cool-off is not a reversal (cf. ALG-14e).
   if(m_p.requireM5Struct && m_m5.State() != dir)
     {
      StandDown("nostruct", "ALG-11a",
                "M5 structure is " + T599_TriToString(m_m5.State()) + ", not " +
                T599_TriToString(dir) + " - no trend entry until a " + T599_TriToString(dir) +
                " ChoCh confirms (break of structure, then a pullback).");
      DeletePendings(0);
      return;
     }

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
         T599_Log(m_magic, "ALG-12b", "GATE CLOSED (" + why + ") - pending add deleted until it passes again.");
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

   //--- ALG-11a : the level
   SwingPoint sp;
   const bool haveLevel = (dir > 0 ? m_m5.High(0, sp) : m_m5.Low(0, sp));
   if(!haveLevel)
     {
      StandDown("nolevel", "ALG-11a", "no confirmed M5 swing in the trade direction yet - " +
                "waiting for a 2/2 fractal to print the level to sit above.");
      DeletePendings(0);
      return;
     }

   //--- ALG-11b : level plus a spread / one-point buffer
   const double buf   = MathMax(m_brk.SpreadPrice(), (double)m_p.entryBufferPts * c.point);
   const double price = (dir > 0 ? sp.price + buf : sp.price - buf);

   //--- ALG-11e : the stop, cut from the PRECEDING candle's ATR
   const double atr = m_atr[1];
   if(atr <= 0.0)
     {
      StandDown("noatr", "ALG-11e", "entry-timeframe ATR is not ready - cannot size the stop.");
      DeletePendings(0);
      return;
     }

   const double sl = (dir > 0 ? sp.price - m_p.atrStopMult * atr
                              : sp.price + m_p.atrStopMult * atr);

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

   //--- place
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
                  "  (level " + DoubleToString(sp.price, c.digits) +
                  ", ATR " + DoubleToString(atr, c.digits) + ")" +
                  (m_pyr.CountTrend(dir) > 0 ? "  [pyramid add: " + m_gateWhy + "]" : "  [base unit]"));
        }
      else
        {
         m_lastNote = "abstained (see journal)";
        }
      return;
     }

   //--- maintain
   if(!OrderSelect(m_pending)) { m_pending = 0; return; }

   const double curPrice = OrderGetDouble(ORDER_PRICE_OPEN);
   const double curSL    = OrderGetDouble(ORDER_SL);
   const double curVol   = OrderGetDouble(ORDER_VOLUME_CURRENT);
   const long   curType  = OrderGetInteger(ORDER_TYPE);
   const int    curDir   = (curType == ORDER_TYPE_BUY_STOP ? T599_BULL : T599_BEAR);

   const bool dirWrong  = (curDir != dir);
   const bool volMoved  = (MathAbs(curVol   - vol)   >= c.stepVol);
   const bool lvlMoved  = (MathAbs(curPrice - price) >= c.point);
   const bool slMoved   = (MathAbs(curSL    - sl)    >= c.point);

   //--- MT5 cannot change an order's VOLUME.  A re-sized order must be
   //--- deleted and re-placed - which is also exactly what ALG-11c
   //--- prescribes when a newer swing moves the level.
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
         T599_Log(m_magic, "ALG-11c", "newer swing confirmed - pending moved to " +
                  DoubleToString(price, c.digits) + "  SL " + DoubleToString(sl, c.digits));
     }
  }

//+------------------------------------------------------------------+
//| ALG-13 : the N-bar Donchian break.                                |
//|                                                                   |
//| The close-confirmed trigger is retained HERE deliberately: the    |
//| intrabar break entry of ALG-11 belongs to the trend path only.    |
//| Inside a range, an intrabar trigger is a liquidity sweep waiting  |
//| to happen.                                                        |
//|                                                                   |
//| The channel is measured over the N bars PRECEDING the closing bar |
//| (shifts 2 .. N+1).  Including the bar itself would make the       |
//| break arithmetically impossible - a close can never exceed its    |
//| own high.                                                         |
//+------------------------------------------------------------------+
void CEntry::TryBreakout(void)
  {
   //--- one breakout unit at a time.  ALG-13 and ALG-15 both speak of
   //--- "the breakout position", singular; and without this guard a
   //--- close that stays beyond the channel would re-fire every bar.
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
      StandDown("noatr", "ALG-13b", "entry-timeframe ATR is not ready - cannot size the breakout stop.");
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

   //--- ALG-13d : the target is measured off the entry ATR.  0 = none,
   //--- in which case the unit simply rides its PSAR trail out.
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
               "  " + DoubleToString(vol, 2) + " lots. Trails on PSAR alone until adopted.");
     }
  }

//+------------------------------------------------------------------+
//| ALG-8a : the bar-close layer.  Everything decision-like happens   |
//| here, exactly once per completed entry-timeframe bar.             |
//+------------------------------------------------------------------+
void CEntry::OnBarClose(const int regime, const bool breakerTripped)
  {
   if(!RefreshSeries()) return;

   m_m5.OnBarClose(1);                    // ALG-9c on the entry timeframe
   FindPending();                         // ALG-7
   ResolveMode(regime);                   // ALG-10, ALG-14, ALG-15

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
