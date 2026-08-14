//+------------------------------------------------------------------+
//|                                                tree599_v5_2.mq5   |
//|                                                                   |
//|   tree599 v5.2 - a regime-aware trend-following and range-trading |
//|   Expert Advisor.                                                 |
//|                                                                   |
//|   An H1 regime classifier (ALG-9) routes an M5 execution layer    |
//|   (ALG-10) between break-of-structure trend pyramiding (ALG-11,   |
//|   ALG-12) and N-bar Donchian range breakout (ALG-13).  Market     |
//|   structure is supplied by tree599_MarketStructure_1_0, a         |
//|   separately compiled and separately frozen custom indicator,     |
//|   consumed through iCustom on both timeframes (NFR-14).           |
//|                                                                   |
//|   Implements  tree599_Algorithm_5_2            (frozen 19 Jul 26) |
//|               tree599_v5_2_NFR_section         (frozen 19 Jul 26) |
//|               tree599_v5_2_Build_Spec_1_0      (frozen 20 Jul 26) |
//|                                                                   |
//|   DEPLOYMENT (NFR-14a).  tree599_MarketStructure_1_0.ex5 must be  |
//|   present in MQL5\Indicators and must be compiled by the same     |
//|   terminal.  Two instances are attached by iCustom, one per       |
//|   configured timeframe, with every visual toggle forced off.      |
//|   Initialisation ABORTS if either handle cannot be created;       |
//|   degrading to a two-factor regime is prohibited.                 |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//|   ("Limitless" / "turtlehermit").  All rights reserved.           |
//|   Submitted in part fulfilment of a BSc Computer Science degree,  |
//|   University of Ibadan.  Supervisor: Mrs. Ogunseye.               |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, OGHENEKOHWO Oghenevwoke Oghenemaro"
#property link        "marolimitless@gmail.com"
#property version     "5.20"
#property description "tree599 v5.2 - regime-aware trend following and range trading"
#property description "H1 regime (EMA slope / engine bias / PSAR) routes an M5 execution layer"
#property description "Requires tree599_MarketStructure_1_0.ex5 in MQL5\\Indicators (NFR-14a)."

#include "Include/tree599_Defs.mqh"
#include "Include/tree599_Context.mqh"
#include "Include/tree599_MSAdapter.mqh"
#include "Include/tree599_Regime.mqh"
#include "Include/tree599_Persist.mqh"
#include "Include/tree599_Broker.mqh"
#include "Include/tree599_Risk.mqh"
#include "Include/tree599_Pyramid.mqh"
#include "Include/tree599_Trailing.mqh"
#include "Include/tree599_Entry.mqh"
#include "Include/tree599_Panel.mqh"

//--- NFR-11a : inputs grouped by function, all validated at init.
input group "Identity (NFR-4, NFR-5)"
input long             InpMagic             = 599001;      // Magic number (unique per instance)

input group "Timeframes (ALG-2a, NFR-6)"
input ENUM_TIMEFRAMES  InpRegimeTF          = PERIOD_H1;   // Regime timeframe
input ENUM_TIMEFRAMES  InpEntryTF           = PERIOD_M5;   // Entry timeframe

input group "Market structure engine (ALG-2d, ALG-3e, NFR-14)"
input string           InpMsIndicator       = "tree599_MarketStructure_1_0";  // Engine path under MQL5\Indicators
input ENUM_T599_OSC    InpMsOscType         = T599_OSC_STOCH;   // Oscillator type (SHARED by both instances)
input int              InpMsKLength         = 14;          // Oscillator %K length
input int              InpMsDLength         = 3;           // Oscillator %D smoothing
input int              InpMsSlowing         = 3;           // Oscillator slowing
input ENUM_STO_PRICE   InpMsStoPrice        = STO_LOWHIGH; // Price field (Stochastic only)
input int              InpMsRsiLength       = 14;          // RSI length (Stochastic RSI only)
input ENUM_APPLIED_PRICE InpMsRsiPrice      = PRICE_CLOSE; // RSI source (Stochastic RSI only)
input int              InpMsBootLookback    = 100;         // Bootstrap lookback L_boot (MS-5b)
input int              InpMsHistoryBars     = 5000;        // Engine window, and the warmth scan depth

input group "Regime factors (ALG-9a, 9b, 9c)"
input int              InpEmaPeriod         = 50;          // EMA period
input int              InpSlopeLookback     = 4;           // n : slope lookback in bars (3-5)
input double           InpSlopeGain         = 5.0;         // k : tanh saturation gain
input int              InpAtrPeriod         = 14;          // ATR period
input double           InpPsarStep          = 0.02;        // Regime PSAR step
input double           InpPsarMax           = 0.20;        // Regime PSAR maximum

input group "Score and latch (ALG-9e, 9f)"
input double           InpWeightSlope       = 0.40;        // Weight: EMA slope
input double           InpWeightStruct      = 0.35;        // Weight: market structure bias
input double           InpWeightPsar        = 0.25;        // Weight: PSAR
input double           InpEnterThreshold    = 0.40;        // Latch: enter a trend at |score| >
input double           InpExitThreshold     = 0.26;        // Latch: leave a trend at |score| <

input group "Entry and pyramiding (ALG-11, 12, 13)"
input double           InpAtrStopMult       = 1.5;         // Initial stop, in ATR
input int              InpDonchianN         = 15;          // N : Donchian channel bars (10-20)
input double           InpRangeRR           = 0.0;         // ALG-13d target R for BREAKOUT units (0 = none)
input double           InpTakeProfitR       = 0.0;         // Amendment A take profit R for TREND units (0 = none)
input double           InpPyramidGateR      = 1.5;         // Pyramid gate, in R
input int              InpMaxPyramidUnits   = 0;           // Cap on concurrent units (0 = unlimited)
input int              InpEntryBufferPts    = 1;           // Minimum buffer beyond the level, points
input bool             InpTradeInRanging    = true;        // Trade the ranging regime at all

input group "Trailing ensemble (ALG-16)"
input double           InpTrailPsarStep     = 0.02;        // Entry-timeframe PSAR step
input double           InpTrailPsarMax      = 0.20;        // Entry-timeframe PSAR maximum
input double           InpTrailArmR         = 1.00;        // R-ladder rung 1: arm at this excursion (R)
input double           InpTrailArmLockR     = 0.24;        // R-ladder rung 1: profit locked (R)
input double           InpTrailRung2R       = 1.50;        // R-ladder rung 2: threshold (R)
input double           InpTrailRung2LockR   = 0.50;        // R-ladder rung 2: profit locked (R)
input double           InpTrailStepR        = 0.50;        // R-ladder linear tail: band width (R)
input double           InpTrailGiveBackR    = 0.50;        // R-ladder linear tail: give-back (R)

input group "Risk (ALG-6, ALG-19, NFR-10)"
input double           InpRiskPercent       = 1.0;         // Risk per trade, % of equity
input double           InpDailyDDPercent    = 10.0;        // Daily drawdown breaker, % (0 = off)
input int              InpMaxSpreadPoints   = 0;           // Max spread, points (0 = no filter)
input ulong            InpDeviationPoints   = 20;          // Slippage deviation, points

input group "History and warm-up (NFR-1, NFR-7)"
input int              InpRegimeReplayBars  = 300;         // Bars to replay the latch over
input int              InpMinRegimeBars     = 600;         // Minimum regime bars before going live
input int              InpWarmupTimeoutSec  = 120;         // Warm-up window, seconds
input bool             InpLogReplay         = false;       // Log every transition found in replay

input group "Display (NFR-8)"
input bool             InpShowPanel         = true;        // Draw the on-chart panel

//--- state
CMSAdapter g_msRegime;                 // NFR-9c : two engine handles system-wide,
CMSAdapter g_msEntry;                  // one per configured timeframe.
CRegime    g_regime;
CPersist   g_persist;
CBroker    g_broker;
CRisk      g_risk;
CPyramid   g_pyramid;
CTrailing  g_trailing;
CEntry     g_entry;
CPanel     g_panel;
SymbolCtx  g_sym;

bool       g_ready   = false;
bool       g_halted  = false;
datetime   g_warmAt  = 0;
bool       g_hedging = false;
bool       g_dirty   = true;

//+------------------------------------------------------------------+
//| NFR-11b : fail loud.  No input is silently corrected.             |
//+------------------------------------------------------------------+
bool ValidateInputs(string &err)
  {
   if(InpMagic <= 0)
     { err = "InpMagic must be positive."; return(false); }

   if(!T599_ValidTimeframe(InpRegimeTF) || !T599_ValidTimeframe(InpEntryTF))
     { err = "InpRegimeTF and InpEntryTF must be explicit standard periods, not PERIOD_CURRENT."; return(false); }

   if(PeriodSeconds(InpEntryTF) >= PeriodSeconds(InpRegimeTF))
     { err = "InpEntryTF (" + T599_TFName(InpEntryTF) + ") must be strictly lower than InpRegimeTF ("
             + T599_TFName(InpRegimeTF) + ")."; return(false); }

   //--- NFR-14a / MS-14b : engine parameters, guarded HERE so a bad value
   //--- fails with a message naming it rather than as an opaque
   //--- INVALID_HANDLE from iCustom.
   if(StringLen(InpMsIndicator) < 1)
     { err = "InpMsIndicator must name the compiled market structure engine (NFR-14a)."; return(false); }
   if(InpMsKLength < 1 || InpMsDLength < 1 || InpMsSlowing < 1)
     { err = "Oscillator %K, %D and slowing must all be >= 1."; return(false); }
   if(InpMsOscType == T599_OSC_STOCHRSI && InpMsRsiLength < 2)
     { err = "InpMsRsiLength must be >= 2 when the oscillator is Stochastic RSI."; return(false); }
   if(InpMsBootLookback < 2)
     { err = "InpMsBootLookback (L_boot) must be >= 2."; return(false); }
   if(InpMsHistoryBars < 200)
     { err = "InpMsHistoryBars must be >= 200 - the engine refuses a shorter window."; return(false); }

   const int seed = (InpMsOscType == T599_OSC_STOCHRSI ? InpMsRsiLength : 0)
                  + InpMsKLength + InpMsSlowing + InpMsDLength;
   if(InpMsHistoryBars <= seed + 50)
     { err = "InpMsHistoryBars must exceed the engine's seeding gate (" + IntegerToString(seed) +
             " bars) by a margin of at least 50."; return(false); }

   if(InpEmaPeriod < 2)     { err = "InpEmaPeriod must be >= 2.";     return(false); }
   if(InpSlopeLookback < 1) { err = "InpSlopeLookback must be >= 1."; return(false); }
   if(InpSlopeGain <= 0.0)  { err = "InpSlopeGain must be > 0.";      return(false); }
   if(InpAtrPeriod < 2)     { err = "InpAtrPeriod must be >= 2.";     return(false); }

   if(InpPsarStep <= 0.0 || InpPsarMax <= 0.0 || InpPsarStep > InpPsarMax)
     { err = "Regime PSAR requires 0 < step <= maximum."; return(false); }
   if(InpTrailPsarStep <= 0.0 || InpTrailPsarMax <= 0.0 || InpTrailPsarStep > InpTrailPsarMax)
     { err = "Trailing PSAR requires 0 < step <= maximum."; return(false); }

   //--- ALG-16b R-ladder guards, per the change brief (corrected ladder).
   if(InpTrailArmR <= 0.0)
     { err = "InpTrailArmR must be > 0 (rung 1 arms the ladder at this excursion in R)."; return(false); }
   if(InpTrailRung2R <= InpTrailArmR)
     { err = "InpTrailRung2R (" + DoubleToString(InpTrailRung2R, 2) +
             ") must be strictly greater than InpTrailArmR (" + DoubleToString(InpTrailArmR, 2) +
             "). Rung 2 sits above rung 1."; return(false); }
   if(InpTrailStepR <= 0.0)
     { err = "InpTrailStepR must be > 0 (the linear-tail band width in R)."; return(false); }
   if(InpTrailGiveBackR < 0.0)
     { err = "InpTrailGiveBackR cannot be negative."; return(false); }
   if(InpTrailArmLockR >= InpTrailArmR)
     { err = "InpTrailArmLockR (" + DoubleToString(InpTrailArmLockR, 2) +
             ") must be strictly less than InpTrailArmR (" + DoubleToString(InpTrailArmR, 2) +
             "). Locking at or above the arming excursion would place the stop at or beyond " +
             "the current price the moment the ladder arms."; return(false); }
   if(InpTrailRung2LockR >= InpTrailRung2R)
     { err = "InpTrailRung2LockR (" + DoubleToString(InpTrailRung2LockR, 2) +
             ") must be strictly less than InpTrailRung2R."; return(false); }
   //--- L must be monotone across the rung-2 -> linear-tail seam, or the
   //--- ratchet's own cache silently absorbs a spec error.  The first
   //--- linear value is at r = rung2R + stepR.
     {
      const double firstLinear = MathFloor((InpTrailRung2R + InpTrailStepR) / InpTrailStepR)
                                 * InpTrailStepR - InpTrailGiveBackR;
      if(InpTrailRung2LockR < InpTrailArmLockR)
        { err = "InpTrailRung2LockR must be >= InpTrailArmLockR - the ladder cannot lock less "
                "at a higher rung."; return(false); }
      if(firstLinear < InpTrailRung2LockR)
        { err = "The linear tail's first lock (" + DoubleToString(firstLinear, 2) +
                "R at r=" + DoubleToString(InpTrailRung2R + InpTrailStepR, 2) +
                ") is below rung 2's lock (" + DoubleToString(InpTrailRung2LockR, 2) +
                "R). Lower InpTrailGiveBackR so the ladder never steps DOWN."; return(false); }
     }

   if(InpWeightSlope < 0.0 || InpWeightStruct < 0.0 || InpWeightPsar < 0.0)
     { err = "Regime weights cannot be negative."; return(false); }
   if(InpWeightSlope + InpWeightStruct + InpWeightPsar <= 0.0)
     { err = "Regime weights cannot all be zero."; return(false); }

   if(InpEnterThreshold <= 0.0 || InpEnterThreshold >= 1.0)
     { err = "InpEnterThreshold must be in (0,1)."; return(false); }
   if(InpExitThreshold <= 0.0 || InpExitThreshold >= InpEnterThreshold)
     { err = "InpExitThreshold must be in (0, InpEnterThreshold). Without a gap there is no hysteresis."; return(false); }

   //--- NFR-11c : validated, therefore a refusal.  See the note in
   //--- CRegime::Init - the PSAR factor is binary, so an exit threshold
   //--- at or below its normalised weight leaves a latched trend unable
   //--- to revert when the other two factors read zero.
     {
      const double wsum = InpWeightSlope + InpWeightStruct + InpWeightPsar;
      const double wp   = InpWeightPsar / wsum;
      if(InpExitThreshold <= wp)
        {
         err = "InpExitThreshold (" + DoubleToString(InpExitThreshold, 3) +
               ") must be STRICTLY greater than the normalised PSAR weight (" +
               DoubleToString(wp, 3) + ").";
         return(false);
        }
     }

   if(InpAtrStopMult <= 0.0)  { err = "InpAtrStopMult must be > 0.";              return(false); }
   if(InpDonchianN   < 2)     { err = "InpDonchianN must be >= 2.";               return(false); }
   if(InpRangeRR     < 0.0)   { err = "InpRangeRR cannot be negative (0 = no target).";     return(false); }
   if(InpTakeProfitR < 0.0)   { err = "InpTakeProfitR cannot be negative (0 = no target)."; return(false); }
   if(InpPyramidGateR <= 0.0) { err = "InpPyramidGateR must be > 0.";             return(false); }
   if(InpMaxPyramidUnits < 0) { err = "InpMaxPyramidUnits cannot be negative (0 = unlimited)."; return(false); }
   if(InpEntryBufferPts < 0)  { err = "InpEntryBufferPts cannot be negative.";    return(false); }

   if(InpRiskPercent <= 0.0 || InpRiskPercent > 100.0)
     { err = "InpRiskPercent must be in (0,100]."; return(false); }
   if(InpDailyDDPercent < 0.0 || InpDailyDDPercent > 100.0)
     { err = "InpDailyDDPercent must be in [0,100] (0 disables the breaker)."; return(false); }
   if(InpMaxSpreadPoints < 0)
     { err = "InpMaxSpreadPoints cannot be negative (0 disables the filter)."; return(false); }

   if(InpRegimeReplayBars < 50)
     { err = "InpRegimeReplayBars must be >= 50 for the latch to settle."; return(false); }
   if(InpMinRegimeBars < InpRegimeReplayBars + 100)
     { err = "InpMinRegimeBars must exceed InpRegimeReplayBars by at least 100 bars."; return(false); }
   if(InpWarmupTimeoutSec < 5)
     { err = "InpWarmupTimeoutSec must be >= 5."; return(false); }

   return(true);
  }

//+------------------------------------------------------------------+
//| Warnings.  These are configurations the specification permits and |
//| the author may want, so none of them refuses - but each one has a |
//| consequence that is invisible from the inputs dialog.             |
//+------------------------------------------------------------------+
void WarnOnInputs(void)
  {
   if(InpRiskPercent > 2.0)
      T599_Log(InpMagic, "ALG-6a", "WARNING: risk is set to " +
               DoubleToString(InpRiskPercent, 2) + "% of equity per trade. This is a PURE " +
               "percentage of CURRENT equity with no tier ladder and no separate cap, and it " +
               "is applied to EVERY pyramid unit independently.");

   //--- A8, generalised.  A target below the gate closes the unit before
   //--- the gate it would have opened is ever tested.
   if(InpTakeProfitR > 0.0 && InpTakeProfitR < InpPyramidGateR)
      T599_Log(InpMagic, "A8", "WARNING: InpTakeProfitR (" +
               DoubleToString(InpTakeProfitR, 2) + "R) is below InpPyramidGateR (" +
               DoubleToString(InpPyramidGateR, 2) + "R). Every trend unit will be closed at " +
               "its target before the 1.5R gate can open, so PYRAMIDING IS UNREACHABLE and " +
               "the EA runs as a single-unit system. Accepted as intended behaviour if that " +
               "is what you are measuring.");

   if(InpTakeProfitR > 0.0 && MathAbs(InpTakeProfitR - InpPyramidGateR) < 1e-9)
      T599_Log(InpMagic, "A8", "WARNING: InpTakeProfitR EQUALS InpPyramidGateR. The first " +
               "unit's target and the gate that opens pyramiding sit on the same price, and " +
               "which one the tick sequence reaches first is not determined by the algorithm. " +
               "Set the target strictly above the gate if you intend to pyramid.");

   if(InpRangeRR > 0.0 && InpRangeRR < InpPyramidGateR)
      T599_Log(InpMagic, "ALG-13d", "WARNING: InpRangeRR (" + DoubleToString(InpRangeRR, 2) +
               "R) is below the pyramid gate. A breakout unit will hit its target before it " +
               "can be adopted and pyramided on.");

   if(InpMaxPyramidUnits == 0)
      T599_Log(InpMagic, "ALG-12c", "NOTE: InpMaxPyramidUnits is 0 - the number of concurrent " +
               "units is UNLIMITED. The 1.5R gate is then the only throttle on the stack.");

   if(!InpTradeInRanging)
      T599_Log(InpMagic, "ALG-10b", "NOTE: InpTradeInRanging is off. Neither ranging behaviour " +
               "runs, so no breakout unit is ever opened and ALG-15 adoption cannot occur.");

   if(InpDailyDDPercent <= 0.0)
      T599_Log(InpMagic, "ALG-19", "WARNING: the daily drawdown circuit breaker is DISABLED.");

   //--- NFR-7 : catch an unsatisfiable history requirement HERE, at
   //--- initialisation, rather than after the warm-up window has run
   //--- its full length and failed.
   //---
   //--- The Strategy Tester supplies roughly ONE CALENDAR YEAR of
   //--- prologue for every timeframe other than the one being tested,
   //--- counted back from the test start date.  That is a ceiling, not
   //--- a download delay: raising InpWarmupTimeoutSec cannot help, and
   //--- neither can moving the start date, because the prologue moves
   //--- with it.  A requirement larger than a year's worth of regime
   //--- bars will therefore halt every tester run, however much
   //--- history the terminal holds.
     {
      const double duty      = 5.0 / 7.0;                  // trading days per calendar week
      const double secPerYr  = 365.0 * 24.0 * 3600.0;
      const int    barsPerYr = (int)(secPerYr * duty / (double)PeriodSeconds(InpRegimeTF));

      if(InpMinRegimeBars > barsPerYr)
         T599_Log(InpMagic, "NFR-7a", "WARNING: InpMinRegimeBars is " +
                  IntegerToString(InpMinRegimeBars) + " " + T599_TFName(InpRegimeTF) +
                  " bars, but one calendar year of " + T599_TFName(InpRegimeTF) +
                  " yields only about " + IntegerToString(barsPerYr) + ". The Strategy Tester " +
                  "loads about a year of prologue for the non-tested timeframe, so this " +
                  "requirement CANNOT be met in the tester and warm-up will halt the EA. " +
                  "Lower InpMinRegimeBars (and InpRegimeReplayBars, which must stay at least " +
                  "100 below it), or use a lower regime timeframe. Live charts are not " +
                  "affected - they load whatever the broker serves.");
     }
  }

//+------------------------------------------------------------------+
void FillMsParams(MsParams &m)
  {
   m.indicator    = InpMsIndicator;
   m.oscType      = InpMsOscType;
   m.kLength      = InpMsKLength;
   m.dLength      = InpMsDLength;
   m.slowing      = InpMsSlowing;
   m.stoPrice     = InpMsStoPrice;
   m.rsiLength    = InpMsRsiLength;
   m.rsiPrice     = InpMsRsiPrice;
   m.bootLookback = InpMsBootLookback;
   m.historyBars  = InpMsHistoryBars;
   m.useRealTicks = true;                 // MS-9b : true tick order, never the Pine proxy
  }

void FillRegimeParams(RegimeParams &r)
  {
   r.tf             = InpRegimeTF;
   r.emaPeriod      = InpEmaPeriod;
   r.slopeLookback  = InpSlopeLookback;
   r.slopeGain      = InpSlopeGain;
   r.atrPeriod      = InpAtrPeriod;
   r.psarStep       = InpPsarStep;
   r.psarMax        = InpPsarMax;
   r.wSlope         = InpWeightSlope;
   r.wStruct        = InpWeightStruct;
   r.wPsar          = InpWeightPsar;
   r.enterThreshold = InpEnterThreshold;
   r.exitThreshold  = InpExitThreshold;
   r.replayBars     = InpRegimeReplayBars;
   r.minBars        = InpMinRegimeBars;
  }

void FillEntryParams(EntryParams &e)
  {
   e.tf              = InpEntryTF;
   e.atrPeriod       = InpAtrPeriod;
   e.atrStopMult     = InpAtrStopMult;
   e.donchianN       = InpDonchianN;
   e.rangeRR         = InpRangeRR;
   e.pyramidGateR    = InpPyramidGateR;
   e.maxPyramidUnits = InpMaxPyramidUnits;
   e.entryBufferPts  = InpEntryBufferPts;
   e.tradeRanging    = InpTradeInRanging;
  }

void FillTrailParams(TrailParams &t)
  {
   t.tf         = InpEntryTF;
   t.psarStep   = InpTrailPsarStep;
   t.psarMax    = InpTrailPsarMax;
   t.armR       = InpTrailArmR;
   t.armLockR   = InpTrailArmLockR;
   t.rung2R     = InpTrailRung2R;
   t.rung2LockR = InpTrailRung2LockR;
   t.stepR      = InpTrailStepR;
   t.giveBackR  = InpTrailGiveBackR;
   t.atrPeriod  = InpAtrPeriod;
  }

void FillRiskParams(RiskParams &r)
  {
   r.riskPercent    = InpRiskPercent;
   r.dailyDDPercent = InpDailyDDPercent;
   r.maxSpreadPts   = InpMaxSpreadPoints;
   r.deviationPts   = InpDeviationPoints;
  }

//+------------------------------------------------------------------+
//| PANEL (NFR-8)                                                     |
//+------------------------------------------------------------------+
color RegimeColor(const int r)
  {
   if(r > 0) return(C'80,200,120');
   if(r < 0) return(C'230,100,90');
   return(C'220,180,80');
  }

color BiasColor(const int b)
  {
   if(b > 0) return(C'80,200,120');
   if(b < 0) return(C'230,100,90');
   return(C'150,150,150');
  }

void DrawStatic(void)
  {
   g_panel.SetLine(0, T599_NAME + " v" + T599_VERSION, clrWhite);
   g_panel.SetLine(1, T599_Pad("magic", 9) + IntegerToString(InpMagic) + "   " + _Symbol +
                      "   " + (g_hedging ? "hedging" : "NETTING"), clrSilver);
   g_panel.SetLine(2, T599_Pad("frames", 9) + "entry " + T599_TFName(InpEntryTF) +
                      "   regime " + T599_TFName(InpRegimeTF) +
                      "   engine " + T599_MS_VERSION, clrSilver);
   g_panel.SetLine(3, "", clrSilver);
  }

void DrawWarming(const int have, const int need)
  {
   g_panel.SetLine(4, T599_Pad("REGIME", 9) + (g_halted ? "HALTED" : "WARMING UP"),
                   g_halted ? C'230,100,90' : clrGray);
   g_panel.SetLine(5, T599_Pad("history", 9) + IntegerToString(have) + " / " +
                      IntegerToString(need) + " " + T599_TFName(InpRegimeTF) + " bars", clrGray);
   g_panel.SetLine(6, T599_Pad("engine", 9) +
                      T599_TFName(InpRegimeTF) + " " + (g_msRegime.IsWarm() ? "warm" : "cold") +
                      " " + IntegerToString(g_msRegime.HighCount()) + "H/" +
                      IntegerToString(g_msRegime.LowCount()) + "L   " +
                      T599_TFName(InpEntryTF) + " " + (g_msEntry.IsWarm() ? "warm" : "cold") +
                      " " + IntegerToString(g_msEntry.HighCount()) + "H/" +
                      IntegerToString(g_msEntry.LowCount()) + "L",
                   (g_msRegime.IsWarm() && g_msEntry.IsWarm()) ? clrSilver : C'220,180,80');

   for(int i = 7; i < T599_PANEL_LINES; i++) g_panel.SetLine(i, "", clrGray);
   g_panel.Flush();
  }

void DrawLive(void)
  {
   const int r = g_regime.State();
   const SymbolCtx c = g_broker.Ctx();

   g_panel.SetLine(4, T599_Pad("REGIME", 9) + T599_RegimeToString(r) +
                      (g_regime.BiasOK() ? "" : "   [BIAS UNREADABLE]"),
                   g_regime.BiasOK() ? RegimeColor(r) : C'230,100,90');

   g_panel.SetLine(5, T599_Pad("score", 9) + T599_Signed(g_regime.Score(), 4) +
                      "  =  slope " + T599_Signed(g_regime.CSlope(), 3) +
                      "  bias " + T599_Signed(g_regime.CStruct(), 3) +
                      "  psar " + T599_Signed(g_regime.CPsar(), 3), clrSilver);

   g_panel.SetLine(6, T599_Pad(T599_TFName(InpRegimeTF), 9) + "bias " +
                      T599_Pad(T599_TriToString(g_msRegime.BiasClosed()), 8) +
                      (g_msRegime.IsWarm() ? "warm" : "COLD"),
                   BiasColor(g_msRegime.BiasClosed()));

   g_panel.SetLine(7, T599_Pad(T599_TFName(InpEntryTF), 9) + "bias " +
                      T599_Pad(T599_TriToString(g_msEntry.BiasClosed()), 8) +
                      (g_msEntry.IsWarm() ? "warm" : "COLD"),
                   BiasColor(g_msEntry.BiasClosed()));

   g_panel.SetLine(8, T599_Pad("ROUTING", 9) + T599_ModeToString(g_entry.Mode()) +
                      (g_entry.ModeDir() != 0 ? " " + T599_DirToString(g_entry.ModeDir()) : "") +
                      (g_entry.RouteFromBias() ? "   (by " + T599_TFName(InpEntryTF) + " bias)"
                                               : "   (by " + T599_TFName(InpRegimeTF) + " latch)"),
                   g_entry.Mode() == T599_MODE_TREND ? RegimeColor(g_entry.ModeDir())
                                                     : C'220,180,80');
   g_panel.SetLine(9, "", clrSilver);

   //--- open book
   const int nUnits = g_pyramid.Total();
   double vol = 0.0, pnl = 0.0;
   for(int i = 0; i < nUnits; i++)
     {
      Unit u;
      if(!g_pyramid.At(i, u)) continue;
      vol += u.volume;
      if(g_broker.SelectPosition(u.ticket)) pnl += PositionGetDouble(POSITION_PROFIT);
     }

   g_panel.SetLine(10, T599_Pad("units", 9) + IntegerToString(nUnits) +
                       "   " + DoubleToString(vol, 2) + " lots" +
                       "   P/L " + T599_Signed(pnl, 2),
                    pnl >= 0.0 ? C'80,200,120' : C'230,100,90');

   double lvl = 0.0;
   const int md = g_entry.ModeDir();
   const bool haveLvl = (md > 0 ? g_msEntry.ProtectedHigh(lvl) : g_msEntry.ProtectedLow(lvl));
   g_panel.SetLine(11, T599_Pad("level", 9) +
                       (md == 0 ? "-" : (haveLvl ? DoubleToString(lvl, c.digits) : "consumed")),
                    C'140,150,160');

   g_panel.SetLine(12, T599_Pad("pending", 9) +
                       (g_entry.Pending() == 0 ? "none"
                                               : "#" + IntegerToString((long)g_entry.Pending())),
                    C'140,150,160');

   g_panel.SetLine(13, T599_Pad("gate", 9) + (g_entry.GateWhy() == "" ? "-" : g_entry.GateWhy()),
                    C'140,150,160');

   g_panel.SetLine(14, T599_Pad("trail", 9) + "psar " +
                       DoubleToString(g_trailing.PsarNow(), c.digits) +
                       "   swing " + DoubleToString(g_trailing.StructLong(), c.digits) + " / " +
                       DoubleToString(g_trailing.StructShort(), c.digits), C'140,150,160');

   g_panel.SetLine(15, T599_Pad("risk", 9) + DoubleToString(InpRiskPercent, 2) + "%/trade" +
                       "   day " + T599_Signed(g_risk.DayPnLPercent(), 2) + "%" +
                       (g_risk.Tripped() ? "   BREAKER TRIPPED" : ""),
                    g_risk.Tripped() ? C'230,100,90' : C'140,150,160');

   g_panel.SetLine(16, T599_Pad("targets", 9) +
                       "breakout " + (InpRangeRR   > 0.0 ? DoubleToString(InpRangeRR, 2) + "R" : "none") +
                       "   trend " + (InpTakeProfitR > 0.0 ? DoubleToString(InpTakeProfitR, 2) + "R" : "none"),
                    C'140,150,160');

   g_panel.SetLine(17, T599_Pad("note", 9) + g_entry.LastNote(), C'140,150,160');

   g_panel.SetLine(18, T599_Pad("bar", 9) +
                       TimeToString(g_regime.LastBarTime(), TIME_DATE | TIME_MINUTES) +
                       "   spread " + IntegerToString(g_broker.SpreadPoints()) + "pt",
                    C'140,150,160');
   g_panel.SetLine(19, "", clrSilver);

   g_panel.Flush();
  }

//+------------------------------------------------------------------+
//| ALG-17 : regime-flip handling.  Edge-triggered on the confirming  |
//| bar, keyed off the DESTINATION state - which is exactly why the   |
//| cascade latch's direct +1 -> -1 flip needs no special case here.  |
//+------------------------------------------------------------------+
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
         if(!g_pyramid.At(i, u)) continue;
         if(u.dir == newState)   continue;             // aligned - keep it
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
   //--- pyramided stack is not dumped wholesale because the regime went
   //--- quiet; the trailing ensemble takes it from here.  But trend
   //--- routing is off, so the resting trend order goes.
   if(prevState != T599_NEUTRAL)
     {
      g_entry.DeletePendings(0);
      T599_Log(InpMagic, "ALG-17b", "SOFTENING flip " + T599_RegimeToString(prevState) +
               " -> RANGING. Pending trend orders deleted. Open positions are NOT force-closed - " +
               "the trailing ensemble handles their exit.");
     }
  }

//+------------------------------------------------------------------+
//| NFR-7 : warm-up.  Abstention applies at initialisation.  A latch  |
//| replayed over incomplete history is a manufactured regime, and    |
//| NFR-7b adds each engine instance's own warm state to the test.    |
//+------------------------------------------------------------------+
bool TryWarmup(void)
  {
   int have = 0, need = 0;

   const bool histOK   = g_regime.HistoryReady(have, need);
   const bool engineOK = (g_msRegime.IsWarm() && g_msEntry.IsWarm());

   if(!histOK || !engineOK)
     {
      if(TimeCurrent() - g_warmAt > InpWarmupTimeoutSec)
        {
         g_halted = true;
         T599_Log(InpMagic, "NFR-7c", "WARM-UP FAILED after " +
                  IntegerToString(InpWarmupTimeoutSec) + "s. History " +
                  IntegerToString(have) + "/" + IntegerToString(need) + " " +
                  T599_TFName(InpRegimeTF) + " bars; engine " +
                  T599_TFName(InpRegimeTF) + " " + (g_msRegime.IsWarm() ? "warm" : "COLD") +
                  ", " + T599_TFName(InpEntryTF) + " " + (g_msEntry.IsWarm() ? "warm" : "COLD") +
                  ". THE EA IS HALTED AND WILL NOT TRADE. " +
                  (!engineOK
                     ? "An engine instance is still COLD: it is warm only once it has confirmed " +
                       "two swing highs AND two swing lows (MS-7b). Give it more history on that " +
                       "timeframe."
                     : "Both engine instances are warm, so the shortfall is HISTORY DEPTH alone. " +
                       "More time will not help - lower InpMinRegimeBars and InpRegimeReplayBars, " +
                       "or use a lower regime timeframe. In the Strategy Tester the prologue for " +
                       "the non-tested timeframe is capped at about one calendar year."));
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

   T599_Log(InpMagic, "NFR-1b", "latch reconstructed by deterministic replay over " +
            IntegerToString(InpRegimeReplayBars) + " " + T599_TFName(InpRegimeTF) +
            " bars. Regime " + T599_RegimeToString(g_regime.State()) +
            ", score " + T599_Signed(g_regime.Score(), 4) + ". LIVE.");
   return(true);
  }

//+------------------------------------------------------------------+
//| LIFECYCLE                                                         |
//+------------------------------------------------------------------+
int OnInit()
  {
   string err = "";
   if(!ValidateInputs(err))
     {
      T599_Log(InpMagic, "NFR-11b", "INIT FAILED: " + err);
      return(INIT_FAILED);
     }

   if(!T599_LoadSymbolCtx(_Symbol, g_sym))
     {
      T599_Log(InpMagic, "NFR-2a", "INIT FAILED: incomplete symbol specification for " + _Symbol);
      return(INIT_FAILED);
     }

   //--- NFR-3 : hedging only.  Under netting, MT5 merges every unit into
   //--- one aggregate position with one stop, and the whole pyramid -
   //--- independent units, independent stops, independent R - cannot
   //--- exist.  This is a refusal, not a degradation.
   g_hedging = T599_IsHedgingAccount();
   if(!g_hedging)
     {
      T599_Log(InpMagic, "NFR-3", "INIT FAILED: this account is NETTING. tree599 pyramids " +
               "independent units with independent stops, which netting cannot represent - " +
               "every add would merge into one position with one stop and the R accounting " +
               "would be meaningless. A hedging account is required.");
      return(INIT_FAILED);
     }

   RegimeParams rp; MsParams mp; EntryParams ep; TrailParams tp; RiskParams kp;
   FillRegimeParams(rp); FillMsParams(mp); FillEntryParams(ep);
   FillTrailParams(tp);  FillRiskParams(kp);

   //--- NFR-14b : each iCustom handle is validated at initialisation and
   //--- failure ABORTS.  Two handles system-wide (NFR-9c).
   if(!g_msRegime.Init(_Symbol, InpRegimeTF, InpMagic, "regime", mp)) return(INIT_FAILED);
   if(!g_msEntry .Init(_Symbol, InpEntryTF,  InpMagic, "entry",  mp)) return(INIT_FAILED);

   if(!g_persist.Init(InpMagic, _Symbol))                             return(INIT_FAILED);
   g_persist.PurgeLegacy();                                           // NFR-1g migration

   if(!g_broker.Init(_Symbol, InpMagic, kp))                          return(INIT_FAILED);
   if(!g_regime.Init(_Symbol, InpMagic, rp, GetPointer(g_msRegime)))  return(INIT_FAILED);
   if(!g_risk.Init(_Symbol, InpMagic, kp, GetPointer(g_broker), GetPointer(g_persist)))
      return(INIT_FAILED);
   if(!g_pyramid.Init(_Symbol, InpMagic, ep, GetPointer(g_broker), GetPointer(g_persist)))
      return(INIT_FAILED);
   if(!g_trailing.Init(_Symbol, InpMagic, tp, GetPointer(g_broker), GetPointer(g_msEntry),
                       GetPointer(g_persist)))
      return(INIT_FAILED);
   if(!g_entry.Init(_Symbol, InpMagic, ep, GetPointer(g_broker), GetPointer(g_persist),
                    GetPointer(g_risk), GetPointer(g_pyramid), GetPointer(g_msEntry)))
      return(INIT_FAILED);

   T599_Log(InpMagic, "NFR-11d", T599_IdentityStamp(_Symbol, InpMagic, InpEntryTF,
                                                    InpRegimeTF, g_hedging));
   T599_Log(InpMagic, "NFR-14a", "market structure engine pinned at " + T599_MS_VERSION +
            ", loaded from " + InpMsIndicator + ". Oscillator " +
            (InpMsOscType == T599_OSC_STOCHRSI ? "StochRSI" : "Stochastic") + " " +
            IntegerToString(InpMsKLength) + "/" + IntegerToString(InpMsDLength) + "/" +
            IntegerToString(InpMsSlowing) + " shared across both instances (ALG-3e); " +
            "L_boot " + IntegerToString(InpMsBootLookback) + ", window " +
            IntegerToString(InpMsHistoryBars) + " bars.");
   WarnOnInputs();

   const bool inTester = (bool)MQLInfoInteger(MQL_TESTER);
   const bool visual   = (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   g_panel.Enable(InpShowPanel && (!inTester || visual));
   g_panel.Create(InpMagic);
   DrawStatic();

   g_warmAt = TimeCurrent();
   g_ready  = false;
   g_halted = false;

   //--- prime both adapters so the warm-up test has something to read
   g_msRegime.Poll();
   g_msEntry.Poll();
   g_pyramid.Refresh();
   TryWarmup();

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   if(g_halted) return;

   //--- ALG-8b : the adapters' ONLY mutator, run once, before anything
   //--- reads them.  Break-event edges are established here (BLD B2b).
   g_msRegime.Poll();
   g_msEntry.Poll();

   if(!g_ready) { TryWarmup(); return; }

   g_broker.RefreshCtx();
   g_pyramid.Refresh();                              // a pending may have filled intrabar
   g_pyramid.ApplyTargets(InpTakeProfitR);           // Amendment A2: at fill, once

   //--- ALG-19 : checked every tick, acts once.
   if(g_risk.Update())
     {
      g_entry.DeletePendings(0);
      g_dirty = true;
     }

   //--- ALG-14d : the switch-back.  Cancel-only, intrabar (ruling 4).
   g_entry.OnTick();

   //--- ALG-8a : the regime bar-close layer.
   if(g_regime.Update())
     {
      if(g_regime.Transitioned())
        {
         T599_Log(InpMagic, "ALG-9f", "REGIME " +
                  T599_Pad(T599_RegimeToString(g_regime.PrevState()), 9) + " -> " +
                  T599_Pad(T599_RegimeToString(g_regime.State()), 9) +
                  "  bar " + TimeToString(g_regime.LastBarTime(), TIME_DATE | TIME_MINUTES) +
                  "  score " + T599_Signed(g_regime.Score(), 4) +
                  " = slope " + T599_Signed(g_regime.CSlope(), 3) +
                  " | bias " + T599_Signed(g_regime.CStruct(), 3) +
                  " | psar " + T599_Signed(g_regime.CPsar(), 3));

         HandleRegimeFlip(g_regime.State(), g_regime.PrevState());     // ALG-17
        }
      g_dirty = true;
     }

   //--- ALG-8a : the entry bar-close layer.
   if(g_entry.NewBar())
     {
      g_entry.OnBarClose(g_regime.State(), g_risk.Tripped());          // ALG-10..15
      g_pyramid.Refresh();                                             // a breakout may have fired
      g_pyramid.ApplyTargets(InpTakeProfitR);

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
   g_msEntry.Release();
   g_msRegime.Release();

   T599_Log(InpMagic, "NFR-8e", "deinitialised (reason " + IntegerToString(reason) + ").");
  }
//+------------------------------------------------------------------+
