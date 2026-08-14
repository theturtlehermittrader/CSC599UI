//+------------------------------------------------------------------+
//|                                                tree599_v5_1.mq5   |
//|                                                                   |
//|   tree599 v5.1                                                    |
//|   A Regime-Aware Trend-Following and Range-Trading Expert Advisor |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//|   ("Limitless" / "turtlehermit").  All rights reserved.           |
//|   BSc Computer Science final year project, University of Ibadan.  |
//|   Supervisor: Mrs. Ogunseye.                                      |
//|                                                                   |
//|   Submission of this work for assessment grants the University a  |
//|   licence to examine it.  It does not transfer copyright, which   |
//|   vests in the author at creation (Nigerian Copyright Act 2022).  |
//|                                                                   |
//|   ---------------------------------------------------------------|
//|   ARCHITECTURE (NFR-13)                                           |
//|                                                                   |
//|     Regime      H1: EMA slope / fractal ChoCh / PSAR -> weighted  |
//|                 score -> cascade hysteresis latch      (ALG-9)    |
//|     Structure   2/2 fractals, swing store, ChoCh SM    (ALG-9c)   |
//|     Entry       trend pendings, Donchian, mode switch  (ALG-11-15)|
//|     Pyramid     unit registry, R anchors, 1.5R gate    (ALG-12,15)|
//|     Trailing    PSAR + v3.5 ATR-step + structure       (ALG-16)   |
//|     Risk        equity-percent sizing, daily breaker   (ALG-6,19) |
//|     Broker      dual filtering, constraints, floors    (ALG-7,18) |
//|     Persist     the little that cannot be recomputed   (NFR-1,5)  |
//|     Panel       on-chart state, event-driven           (NFR-8)    |
//|                                                                   |
//|   Two evaluation layers (ALG-8):                                  |
//|     BAR-CLOSE   regime, structure, levels, mode tests, the        |
//|                 pyramid gate, and all pending placement.          |
//|     TICK        the trailing ensemble, and nothing else.  Entry   |
//|                 triggers are the BROKER's job, not ours.          |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, OGHENEKOHWO Oghenevwoke Oghenemaro"
#property link        "marolimitless@gmail.com"
#property version     "5.10"
#property description "tree599 v5.1 - regime-aware trend-following and range-trading EA"
#property description "H1 regime latch (EMA slope / fractal ChoCh / PSAR) routes M5 between"
#property description "break-of-structure pyramiding and N-bar Donchian breakout."
#property description "HEDGING ACCOUNTS ONLY. Four built-in indicators: PSAR, EMA, Stochastic, ATR."

#include "Include/tree599_Defs.mqh"
#include "Include/tree599_Context.mqh"
#include "Include/tree599_Structure.mqh"
#include "Include/tree599_Regime.mqh"
#include "Include/tree599_Persist.mqh"
#include "Include/tree599_Broker.mqh"
#include "Include/tree599_Risk.mqh"
#include "Include/tree599_Pyramid.mqh"
#include "Include/tree599_Trailing.mqh"
#include "Include/tree599_Entry.mqh"
#include "Include/tree599_Panel.mqh"

//====================================================================
//  INPUTS  (NFR-11: grouped by function, every one validated at init)
//====================================================================
input group "Identity (NFR-4, NFR-5)"
input long             InpMagic            = 599001;      // Magic number - UNIQUE per instance

input group "Timeframes (ALG-2a, NFR-6)"
input ENUM_TIMEFRAMES  InpRegimeTF         = PERIOD_H1;   // Regime timeframe
input ENUM_TIMEFRAMES  InpEntryTF          = PERIOD_M5;   // Entry timeframe (must be lower)

input group "Regime factors (ALG-9a, 9b, 9c)"
input int              InpEmaPeriod        = 50;          // EMA period (H1)
input int              InpSlopeLookback    = 4;           // n : slope lookback, bars (3-5)
input double           InpSlopeGain        = 5.0;         // k : tanh saturation gain
input int              InpRegimeAtrPeriod  = 14;          // ATR period (H1, slope normaliser)
input double           InpRegimePsarStep   = 0.02;        // PSAR step (H1)
input double           InpRegimePsarMax    = 0.20;        // PSAR maximum (H1)

input group "Regime score and latch (ALG-9d, 9e)"
input double           InpWeightSlope      = 0.50;        // Weight: EMA slope
input double           InpWeightStruct     = 0.30;        // Weight: structure
input double           InpWeightPsar       = 0.20;        // Weight: PSAR
input double           InpEnterThreshold   = 0.40;        // Latch: enter a trend at |score| >
input double           InpExitThreshold    = 0.25;        // Latch: leave a trend at |score| <

input group "Entry (ALG-11, 12, 13)"
input int              InpEntryAtrPeriod   = 14;          // ATR period (M5, stops and sizing)
input double           InpAtrStopMult      = 1.5;         // Initial stop = this x ATR
input int              InpEntryBufferPts   = 1;           // Minimum buffer beyond the swing, points
input int              InpDonchianN        = 14;          // N-bar Donchian channel (10-20)
input double           InpRangeRR          = 0.0;         // Breakout target in R (0 = none, ride the trail)
input double           InpPyramidGateR     = 1.5;         // Add only while the last unit is >= this R
input int              InpMaxPyramidUnits  = 0;           // Cap on concurrent units (0 = UNLIMITED)
input bool             InpTradeInRanging   = true;        // Trade ranging regime (breakout + M5 switch). Off = H1 trends only
input bool             InpRequireM5Struct  = true;        // Gate trend entries on M5 ChoCh structure (no buy into lower highs/lows)

input group "Trailing ensemble (ALG-16)"
input double           InpTrailPsarStep    = 0.02;        // PSAR step (M5 trail)
input double           InpTrailPsarMax     = 0.20;        // PSAR maximum (M5 trail)
input double           InpAtrTrailStep     = 1.0;         // ATR-step trail: step (v3.5 value)
input double           InpAtrTrailBuffer   = 0.1;         // ATR-step trail: first-step buffer (v3.5 value)
input int              InpStochK           = 14;          // Stochastic %K (M5, MANAGEMENT ONLY)
input int              InpStochD           = 3;           // Stochastic %D
input int              InpStochSlowing     = 3;           // Stochastic slowing
input int              InpStructTrailN     = 3;           // Structure trail: candles before the crossover
input bool             InpBreakoutAtrTrail = false;       // Give un-adopted breakout units the ATR-step trail (else PSAR only)

input group "Risk (ALG-6, ALG-19, NFR-10)"
input double           InpRiskPercent      = 1.0;         // Risk per unit, % of equity
input double           InpDailyDDPercent   = 10.0;        // Daily drawdown circuit breaker, % (0 = off)
input int              InpMaxSpreadPoints  = 30;          // Max spread to trade, points (0 = off)
input int              InpSlippagePoints   = 20;          // Deviation allowed on market orders, points

input group "History and warm-up (NFR-1, NFR-7)"
input int              InpRegimeReplayBars = 300;         // Bars to replay the H1 latch over
input int              InpMinRegimeBars    = 600;         // Minimum H1 bars before trading
input int              InpWarmupTimeoutSec = 120;         // Warm-up window, seconds
input bool             InpLogReplay        = false;       // Log every transition found in replay

input group "Display (NFR-8)"
input bool             InpShowPanel        = true;        // Draw the on-chart panel

//====================================================================
//  STATE
//====================================================================
CPersist   g_persist;
CBroker    g_broker;
CRisk      g_risk;
CRegime    g_regime;
CPyramid   g_pyramid;
CTrailing  g_trailing;
CEntry     g_entry;
CPanel     g_panel;

bool       g_ready      = false;
bool       g_halted     = false;
datetime   g_warmStart  = 0;
bool       g_dirty      = true;

//====================================================================
//  NFR-11 : fail loud.  No input is ever silently corrected.
//====================================================================
bool ValidateInputs(string &err)
  {
   if(InpMagic <= 0)
     { err = "InpMagic must be positive."; return(false); }

   if(!T599_ValidTimeframe(InpRegimeTF) || !T599_ValidTimeframe(InpEntryTF))
     { err = "Both timeframes must be explicit standard periods, not PERIOD_CURRENT."; return(false); }

   if(PeriodSeconds(InpEntryTF) >= PeriodSeconds(InpRegimeTF))
     { err = "InpEntryTF (" + T599_TFName(InpEntryTF) + ") must be strictly lower than InpRegimeTF ("
             + T599_TFName(InpRegimeTF) + ")."; return(false); }

   if(InpEmaPeriod < 2)                          { err = "InpEmaPeriod must be >= 2.";        return(false); }
   if(InpSlopeLookback < 1)                      { err = "InpSlopeLookback must be >= 1.";    return(false); }
   if(InpSlopeGain <= 0.0)                       { err = "InpSlopeGain must be > 0.";         return(false); }
   if(InpRegimeAtrPeriod < 2)                    { err = "InpRegimeAtrPeriod must be >= 2.";  return(false); }
   if(InpEntryAtrPeriod  < 2)                    { err = "InpEntryAtrPeriod must be >= 2.";   return(false); }

   if(InpRegimePsarStep <= 0.0 || InpRegimePsarMax <= 0.0 || InpRegimePsarStep > InpRegimePsarMax)
     { err = "H1 PSAR requires 0 < step <= maximum."; return(false); }
   if(InpTrailPsarStep <= 0.0 || InpTrailPsarMax <= 0.0 || InpTrailPsarStep > InpTrailPsarMax)
     { err = "M5 PSAR requires 0 < step <= maximum."; return(false); }

   if(InpWeightSlope < 0.0 || InpWeightStruct < 0.0 || InpWeightPsar < 0.0)
     { err = "Regime weights cannot be negative."; return(false); }
   if(InpWeightSlope + InpWeightStruct + InpWeightPsar <= 0.0)
     { err = "Regime weights cannot all be zero."; return(false); }

   if(InpEnterThreshold <= 0.0 || InpEnterThreshold >= 1.0)
     { err = "InpEnterThreshold must be in (0,1)."; return(false); }
   if(InpExitThreshold <= 0.0 || InpExitThreshold >= InpEnterThreshold)
     { err = "InpExitThreshold must be in (0, InpEnterThreshold). Without a gap there is no hysteresis."; return(false); }

   if(InpAtrStopMult <= 0.0)                     { err = "InpAtrStopMult must be > 0.";       return(false); }
   if(InpEntryBufferPts < 1)                     { err = "InpEntryBufferPts must be >= 1.";   return(false); }
   if(InpDonchianN < 3)                          { err = "InpDonchianN must be >= 3.";        return(false); }
   if(InpRangeRR < 0.0)                          { err = "InpRangeRR cannot be negative.";    return(false); }
   if(InpPyramidGateR <= 0.0)                    { err = "InpPyramidGateR must be > 0.";      return(false); }
   if(InpMaxPyramidUnits < 0)                    { err = "InpMaxPyramidUnits cannot be negative (0 = unlimited)."; return(false); }

   if(InpAtrTrailStep <= 0.0)                    { err = "InpAtrTrailStep must be > 0.";      return(false); }
   if(InpAtrTrailBuffer < 0.0)                   { err = "InpAtrTrailBuffer cannot be negative."; return(false); }
   if(InpStochK < 1 || InpStochD < 1 || InpStochSlowing < 1)
     { err = "Stochastic %K, %D and slowing must all be >= 1."; return(false); }
   if(InpStructTrailN < 1)                       { err = "InpStructTrailN must be >= 1.";     return(false); }

   if(InpRiskPercent <= 0.0 || InpRiskPercent > 100.0)
     { err = "InpRiskPercent must be in (0, 100]."; return(false); }
   if(InpDailyDDPercent < 0.0 || InpDailyDDPercent >= 100.0)
     { err = "InpDailyDDPercent must be in [0, 100)."; return(false); }
   if(InpMaxSpreadPoints < 0)                    { err = "InpMaxSpreadPoints cannot be negative."; return(false); }
   if(InpSlippagePoints  < 0)                    { err = "InpSlippagePoints cannot be negative.";  return(false); }

   if(InpRegimeReplayBars < 50)
     { err = "InpRegimeReplayBars must be >= 50 for the latch to settle."; return(false); }
   if(InpMinRegimeBars < InpRegimeReplayBars + 100)
     { err = "InpMinRegimeBars must exceed InpRegimeReplayBars by at least 100, to cover EMA warm-up."; return(false); }
   if(InpWarmupTimeoutSec < 5)                   { err = "InpWarmupTimeoutSec must be >= 5."; return(false); }

   return(true);
  }

//+------------------------------------------------------------------+
void FillParams(RegimeParams &rp, EntryParams &ep, TrailParams &tp, RiskParams &kp)
  {
   rp.tf              = InpRegimeTF;
   rp.emaPeriod       = InpEmaPeriod;
   rp.slopeLookback   = InpSlopeLookback;
   rp.slopeGain       = InpSlopeGain;
   rp.atrPeriod       = InpRegimeAtrPeriod;
   rp.psarStep        = InpRegimePsarStep;
   rp.psarMax         = InpRegimePsarMax;
   rp.wSlope          = InpWeightSlope;
   rp.wStruct         = InpWeightStruct;
   rp.wPsar           = InpWeightPsar;
   rp.enterThreshold  = InpEnterThreshold;
   rp.exitThreshold   = InpExitThreshold;
   rp.replayBars      = InpRegimeReplayBars;
   rp.minBars         = InpMinRegimeBars;

   ep.tf              = InpEntryTF;
   ep.atrPeriod       = InpEntryAtrPeriod;
   ep.atrStopMult     = InpAtrStopMult;
   ep.donchianN       = InpDonchianN;
   ep.rangeRR         = InpRangeRR;
   ep.pyramidGateR    = InpPyramidGateR;
   ep.maxPyramidUnits = InpMaxPyramidUnits;
   ep.entryBufferPts  = InpEntryBufferPts;
   ep.tradeRanging    = InpTradeInRanging;
   ep.requireM5Struct = InpRequireM5Struct;

   tp.tf              = InpEntryTF;
   tp.psarStep        = InpTrailPsarStep;
   tp.psarMax         = InpTrailPsarMax;
   tp.atrTrailStep    = InpAtrTrailStep;
   tp.atrTrailBuffer  = InpAtrTrailBuffer;
   tp.atrPeriod       = InpEntryAtrPeriod;
   tp.stochK          = InpStochK;
   tp.stochD          = InpStochD;
   tp.stochSlowing    = InpStochSlowing;
   tp.structTrailN    = InpStructTrailN;
   tp.breakoutAtrTrail = InpBreakoutAtrTrail;

   kp.riskPercent     = InpRiskPercent;
   kp.dailyDDPercent  = InpDailyDDPercent;
   kp.maxSpreadPts    = InpMaxSpreadPoints;
   kp.deviationPts    = (ulong)InpSlippagePoints;
  }

//====================================================================
//  PANEL  (NFR-8)
//====================================================================
color RegimeColor(const int r)
  {
   if(r > 0) return(C'80,200,120');
   if(r < 0) return(C'230,100,90');
   return(C'220,180,80');
  }

void DrawStatic(const bool hedging)
  {
   g_panel.SetLine(0, T599_NAME + " v" + T599_VERSION, clrWhite);
   g_panel.SetLine(1, T599_Pad("magic", 9) + IntegerToString(InpMagic) + "   " + _Symbol, clrSilver);
   g_panel.SetLine(2, T599_Pad("frames", 9) + "entry " + T599_TFName(InpEntryTF) +
                      "   regime " + T599_TFName(InpRegimeTF) +
                      "   " + (hedging ? "hedging" : "NETTING"), clrSilver);
   g_panel.SetLine(3, "", clrSilver);
  }

void DrawWarming(const int have, const int need)
  {
   g_panel.SetLine(4, T599_Pad("REGIME", 9) + (g_halted ? "HALTED" : "WARMING UP"),
                   g_halted ? C'230,100,90' : clrGray);
   g_panel.SetLine(5, T599_Pad("history", 9) + IntegerToString(have) + " / " +
                      IntegerToString(need) + " " + T599_TFName(InpRegimeTF) + " bars", clrGray);
   for(int i = 6; i < T599_PANEL_LINES; i++) g_panel.SetLine(i, "", clrGray);
   g_panel.Flush();
  }

void DrawLive(void)
  {
   const SymbolCtx c = g_broker.Ctx();
   const int    r    = g_regime.State();
   const int    md   = g_entry.ModeDir();
   const double dayP = g_risk.DayPnLPercent();

   g_panel.SetLine(4, T599_Pad("REGIME", 9) + T599_RegimeToString(r), RegimeColor(r));
   g_panel.SetLine(5, T599_Pad("score", 9) + T599_Signed(g_regime.Score(), 3) +
                      "   slope " + T599_Signed(g_regime.FSlope(), 2) +
                      "  str " + T599_SignedInt(g_regime.FStruct()) +
                      "  psar " + T599_SignedInt(g_regime.FPsar()), clrSilver);
   g_panel.SetLine(6, "", clrSilver);

   g_panel.SetLine(7, T599_Pad("MODE", 9) + T599_ModeToString(g_entry.Mode()) +
                      (md != 0 ? "  " + T599_DirToString(md) : "") +
                      (g_entry.M5TrendOn() ? "  [M5 switch]" : ""),
                   g_entry.Mode() == T599_MODE_TREND ? RegimeColor(md) : C'220,180,80');

   const int nUp = g_pyramid.CountTrend(T599_BULL);
   const int nDn = g_pyramid.CountTrend(T599_BEAR);
   Unit rng;
   const bool haveRange = g_pyramid.RangeUnit(rng);

   g_panel.SetLine(8, T599_Pad("units", 9) + IntegerToString(nUp) + "L / " + IntegerToString(nDn) + "S" +
                      (haveRange ? " + 1 breakout" : "") +
                      "   cap " + (InpMaxPyramidUnits == 0 ? "unlimited" : IntegerToString(InpMaxPyramidUnits)),
                   clrSilver);

   const string why = g_entry.GateWhy();
   g_panel.SetLine(9, T599_Pad("gate", 9) + (why == "" ? "-" : why),
                   StringFind(why, "ABSTAIN") >= 0 ? C'230,100,90' : clrSilver);

   string pend = "-";
   if(g_entry.Pending() != 0 && OrderSelect(g_entry.Pending()))
      pend = (OrderGetInteger(ORDER_TYPE) == ORDER_TYPE_BUY_STOP ? "BUY-STOP " : "SELL-STOP ") +
             DoubleToString(OrderGetDouble(ORDER_PRICE_OPEN), c.digits) +
             "  SL " + DoubleToString(OrderGetDouble(ORDER_SL), c.digits) +
             "  " + DoubleToString(OrderGetDouble(ORDER_VOLUME_CURRENT), 2);
   g_panel.SetLine(10, T599_Pad("pending", 9) + pend, clrSilver);

   g_panel.SetLine(11, T599_Pad("note", 9) + g_entry.LastNote(), C'140,150,160');
   g_panel.SetLine(12, "", clrSilver);

   g_panel.SetLine(13, T599_Pad("risk", 9) + DoubleToString(InpRiskPercent, 2) + "% / unit" +
                       "   day " + T599_Signed(dayP, 2) + "%", clrSilver);

   const bool trip = g_risk.Tripped();
   g_panel.SetLine(14, T599_Pad("breaker", 9) +
                       (InpDailyDDPercent <= 0.0 ? "OFF" : (trip ? "TRIPPED" : "armed")) +
                       (InpDailyDDPercent > 0.0 ? "   limit " + DoubleToString(InpDailyDDPercent, 1) + "%" : "") +
                       "   spread " + IntegerToString(g_broker.SpreadPoints()) + "pt",
                   trip ? C'230,100,90' : clrSilver);

   g_panel.SetLine(15, T599_Pad("bar", 9) +
                       TimeToString(iTime(_Symbol, InpEntryTF, 1), TIME_DATE | TIME_MINUTES) +
                       "   swings " + IntegerToString(g_entry.SwingHighs()) + "H/" +
                       IntegerToString(g_entry.SwingLows()) + "L", C'140,150,160');
   g_panel.Flush();
  }

//====================================================================
//  ALG-17 : regime-flip handling.  Edge-triggered on the confirming
//  bar, keyed off the DESTINATION state - which is exactly why the
//  cascade latch's direct +1 -> -1 flip needs no special case here.
//====================================================================
void HandleRegimeFlip(const int newState, const int prevState)
  {
   //--- ALG-17a : a confirmed OPPOSING trend is real information.
   //--- Close what disagrees with it, and cancel what would open more
   //--- of the same.  This covers a direct cascade flip that never
   //--- visited ranging, because we key off where we ARRIVED.
   if(newState != T599_NEUTRAL)
     {
      g_pyramid.Refresh();

      int closed = 0;
      for(int i = g_pyramid.Total() - 1; i >= 0; i--)
        {
         Unit u;
         if(!g_pyramid.At(i, u))    continue;
         if(u.dir == newState)      continue;          // aligned - keep it
         if(g_broker.ClosePositionFull(u.ticket)) closed++;
        }

      g_entry.DeletePendings(newState);                // keep only the aligned side
      g_pyramid.Refresh();

      T599_Log(InpMagic, "ALG-17a", "FLIP to " + T599_RegimeToString(newState) +
               " - force-closed " + IntegerToString(closed) +
               " opposing position(s) and deleted every opposing pending order.");
      return;
     }

   //--- ALG-17b : a SOFTENING flip is a cool-off, not a reversal.  A
   //--- pyramided stack is not dumped wholesale because the regime
   //--- went quiet; the trailing ensemble takes it from here.  But
   //--- trend routing is off, so the resting trend order goes.
   if(prevState != T599_NEUTRAL)
     {
      g_entry.DeletePendings(0);
      T599_Log(InpMagic, "ALG-17b", "SOFTENING flip " + T599_RegimeToString(prevState) +
               " -> RANGING. Pending trend orders deleted. Open positions are NOT force-closed - " +
               "the trailing ensemble handles their exit.");
     }
  }

//====================================================================
//  WARM-UP  (NFR-7)
//====================================================================
bool TryWarmup(void)
  {
   int have = 0, need = 0;

   if(!g_regime.HistoryReady(have, need))
     {
      if(TimeCurrent() - g_warmStart > InpWarmupTimeoutSec)
        {
         g_halted = true;
         T599_Log(InpMagic, "NFR-7", "WARM-UP FAILED: only " + IntegerToString(have) + " of " +
                  IntegerToString(need) + " " + T599_TFName(InpRegimeTF) + " bars after " +
                  IntegerToString(InpWarmupTimeoutSec) + "s. The EA will NOT trade. " +
                  "Load more history, or raise InpWarmupTimeoutSec.");
        }
      DrawWarming(have, need);
      return(false);
     }

   if(!g_regime.Replay(InpLogReplay))
     {
      DrawWarming(have, need);
      return(false);
     }

   g_ready = true;
   g_dirty = true;

   T599_Log(InpMagic, "NFR-1", "H1 latch reconstructed by deterministic replay over " +
            IntegerToString(InpRegimeReplayBars) + " bars. Regime " +
            T599_RegimeToString(g_regime.State()) + ", score " +
            T599_Signed(g_regime.Score(), 3) + ". Trading is now LIVE.");
   return(true);
  }

//====================================================================
//  LIFECYCLE
//====================================================================
int OnInit()
  {
   //--- NFR-11
   string err = "";
   if(!ValidateInputs(err))
     {
      T599_Log(InpMagic, "NFR-11", "INIT FAILED: " + err);
      return(INIT_FAILED);
     }

   //--- NFR-3 : pyramiding and the adoption rewrite both assume
   //--- independent position tickets.  On a netting account they would
   //--- silently net into one line and the trailing ensemble would be
   //--- managing a fiction.  This is a refusal, not a warning.
   if(!T599_IsHedgingAccount())
     {
      T599_Log(InpMagic, "NFR-3", "INIT FAILED: this account is in NETTING mode. " +
               "tree599 v5.1 requires a HEDGING account - pyramiding depends on independent " +
               "position tickets. Use tree599_RegimeProbe to study the classifier on this account.");
      return(INIT_FAILED);
     }

   //--- NFR-4
   string conflict = "";
   if(T599_MagicCollision(InpMagic, _Symbol, conflict))
     {
      T599_Log(InpMagic, "NFR-4", "INIT FAILED: magic " + IntegerToString(InpMagic) +
               " is already in use on " + conflict + ". Give this instance its own magic number.");
      return(INIT_FAILED);
     }

   RegimeParams rp; EntryParams ep; TrailParams tp; RiskParams kp;
   FillParams(rp, ep, tp, kp);

   if(!g_persist.Init(InpMagic, _Symbol))                                             return(INIT_FAILED);
   if(!g_broker.Init(_Symbol, InpMagic, kp))                                          return(INIT_FAILED);
   if(!g_risk.Init(_Symbol, InpMagic, kp, GetPointer(g_broker), GetPointer(g_persist))) return(INIT_FAILED);
   if(!g_regime.Init(_Symbol, InpMagic, rp))                                          return(INIT_FAILED);
   if(!g_pyramid.Init(_Symbol, InpMagic, ep, GetPointer(g_broker), GetPointer(g_persist))) return(INIT_FAILED);
   if(!g_trailing.Init(_Symbol, InpMagic, tp, GetPointer(g_broker)))                  return(INIT_FAILED);
   if(!g_entry.Init(_Symbol, InpMagic, ep, GetPointer(g_broker), GetPointer(g_persist),
                    GetPointer(g_risk), GetPointer(g_pyramid)))                       return(INIT_FAILED);

   //--- NFR-11 : the identity stamp, and the two risk facts an operator
   //--- must see before this EA is ever allowed near real money.
   const SymbolCtx c = g_broker.Ctx();
   T599_Log(InpMagic, "NFR-11", T599_IdentityStamp(_Symbol, InpMagic, InpEntryTF, InpRegimeTF, true));
   T599_Log(InpMagic, "NFR-2",  "broker: stops " + IntegerToString(c.stopsLevel) +
            "pt, freeze " + IntegerToString(c.freezeLevel) + "pt, volume " +
            DoubleToString(c.minVol, 2) + " / " + DoubleToString(c.stepVol, 2) + " / " +
            DoubleToString(c.maxVol, 2));

   if(InpMaxPyramidUnits == 0)
      T599_Log(InpMagic, "ALG-12c", "NOTE: InpMaxPyramidUnits = 0 means UNLIMITED units, each risking " +
               DoubleToString(InpRiskPercent, 2) + "% of equity. The 1.5R gate throttles adds " +
               "sequentially, but nothing bounds the total. Set a cap before trading live.");

   if(InpRiskPercent > 2.0)
      T599_Log(InpMagic, "ALG-6a", "WARNING: risk is " + DoubleToString(InpRiskPercent, 2) +
               "% per unit. With pyramiding this compounds fast.");

   //--- NFR-8.  Chart objects are wasted work in a non-visual test pass.
   const bool inTester = (bool)MQLInfoInteger(MQL_TESTER);
   const bool visual   = (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   g_panel.Enable(InpShowPanel && (!inTester || visual));
   g_panel.Create(InpMagic);
   DrawStatic(true);

   g_warmStart = TimeCurrent();
   g_ready     = false;
   g_halted    = false;

   g_pyramid.Refresh();            // NFR-1: adopt whatever is already open
   TryWarmup();

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   if(g_halted) return;

   if(!g_ready)
     {
      TryWarmup();
      return;
     }

   g_broker.RefreshCtx();
   g_pyramid.Refresh();                                  // a pending may have filled intrabar

   //--- ALG-19 : checked every tick, acts once.
   if(g_risk.Update())
     {
      g_entry.DeletePendings(0);
      g_dirty = true;
     }

   //--- ALG-8a : the H1 bar-close layer.
   if(g_regime.Update())
     {
      if(g_regime.Transitioned())
        {
         T599_Log(InpMagic, "ALG-9e", "REGIME " +
                  T599_Pad(T599_RegimeToString(g_regime.PrevState()), 9) + " -> " +
                  T599_Pad(T599_RegimeToString(g_regime.State()), 9) +
                  "  bar " + TimeToString(g_regime.LastBarTime(), TIME_DATE | TIME_MINUTES) +
                  "  score " + T599_Signed(g_regime.Score(), 3) +
                  " = slope " + T599_Signed(g_regime.FSlope(), 3) +
                  " | struct " + T599_SignedInt(g_regime.FStruct()) +
                  " | psar "   + T599_SignedInt(g_regime.FPsar()));

         HandleRegimeFlip(g_regime.State(), g_regime.PrevState());     // ALG-17
        }
      g_dirty = true;
     }

   //--- ALG-8a : the M5 bar-close layer.
   if(g_entry.NewBar())
     {
      g_entry.OnBarClose(g_regime.State(), g_risk.Tripped());          // ALG-10..15
      g_trailing.OnBarClose();                                         // ALG-16c
      g_pyramid.Refresh();                                             // a breakout may have fired

      ulong live[];
      g_pyramid.LiveTickets(live);
      g_persist.CleanOrphans(live);

      g_dirty = true;
     }

   //--- ALG-8b : the tick layer.  This, and only this, runs every tick.
   g_trailing.OnTick(g_pyramid);

   if(g_dirty) { DrawLive(); g_dirty = false; }
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   g_panel.Destroy();
   g_entry.Release();
   g_trailing.Release();
   g_pyramid.Release();
   g_regime.Release();

   T599_Log(InpMagic, "NFR-8", "deinitialised (reason " + IntegerToString(reason) + "). " +
            "Open positions and their stops are left exactly as they are.");
  }
//+------------------------------------------------------------------+
