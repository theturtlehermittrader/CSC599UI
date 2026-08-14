//+------------------------------------------------------------------+
//|                                                 tree599_Defs.mqh  |
//|                                                                   |
//|   tree599 v5.2 - shared definitions, tri-state types, helpers.    |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//|   ("Limitless" / "turtlehermit").  All rights reserved.           |
//|   Submitted in part fulfilment of a BSc Computer Science degree,  |
//|   University of Ibadan.  Not licensed for redistribution.         |
//|                                                                   |
//|   Clause references in comments and logs use:                     |
//|      ALG-n   -> tree599_Algorithm_5_2        step n               |
//|      NFR-n   -> tree599_v5_2_NFR_section     requirement n        |
//|      MS-n    -> tree599_MarketStructure_Spec_1_0  section n       |
//|      BLD-n   -> tree599_v5_2_Build_Spec_1_0  clause n             |
//+------------------------------------------------------------------+
#ifndef TREE599_DEFS_MQH
#define TREE599_DEFS_MQH

#define T599_NAME           "tree599"
#define T599_VERSION        "5.2"

//--- Module-set build stamp.  Bumped on every reissue of this header
//--- set, and checked by the modules that depend on the layout of the
//--- structures declared below.
//---
//--- The failure this prevents is quiet.  Headers are copied by hand
//--- between folders, so a set can end up mixed - a current adapter
//--- against a stale Defs, say.  Several such pairings still COMPILE,
//--- because MQL5 narrows an enum to int without complaint, and the
//--- result is an iCustom call whose argument types no longer match
//--- the engine's declarations even though the source says they do.
//--- A build that runs on the wrong structure layout is worse than one
//--- that refuses to start, so the modules refuse to start.
#define T599_BUILD          20260721

//--- NFR-14c : the engine is a PINNED deployment dependency.  The
//--- version is a compile-time constant, logged in the identity stamp
//--- (NFR-11d) and shown in the panel's static block (NFR-8b).  It is
//--- advanced deliberately, never implicitly (NFR-14d).
#define T599_MS_VERSION     "1.0"

//--- BLD Part B : the instrumentation subsystem carries its own version
//--- so that it can be revised without implying an algorithm change.
#define T599_INSTR_VERSION  "1.0"

//--- Position / order comment tags.  ALG-13e trails an un-adopted
//--- breakout unit on PSAR + ATR-step, and withholds the structure
//--- trail until adoption (ALG-15), so a unit's ORIGIN must survive a
//--- terminal restart.  The comment carries it.  If a broker strips or
//--- rewrites comments the unit degrades to a trend unit and gets the
//--- FULLER ensemble - a benign failure mode, never a looser stop.
#define T599_TAG_TREND      "t599T"
#define T599_TAG_RANGE      "t599R"

//+------------------------------------------------------------------+
//| Market structure engine buffer map (MS-12a).                      |
//|                                                                   |
//| Read from tree599_MarketStructure_1_0.mq5 directly, not from the  |
//| specification: SetIndexBuffer() there fixes this order and the    |
//| adapter is the only place in the EA that may depend on it.        |
//|                                                                   |
//| Every series carries END-OF-BAR state, so a protected level reads |
//| EMPTY_VALUE on the very bar that consumed it (MS-8d).  That is    |
//| why buffers 3 and 4 exist as far as this EA is concerned: they    |
//| are the only route back to a CONFIRMED swing whose protected      |
//| level has since been consumed (ALG-16c, ruling 3).                |
//+------------------------------------------------------------------+
#define T599_MSBUF_HILEVEL   0   // active protected swing high, EMPTY_VALUE when consumed
#define T599_MSBUF_LOLEVEL   1   // active protected swing low,  EMPTY_VALUE when consumed
#define T599_MSBUF_BIAS      2   // trend bias +1 / 0 / -1                       (MS-7d)
#define T599_MSBUF_SWEVENT   3   // swing event code, 0 = none                   (MS-6)
#define T599_MSBUF_SWAGE     4   // bars from the confirming bar back to the extreme
#define T599_MSBUF_BREVENT   5   // break event bitmask, accumulated within a bar (MS-8)

//--- swing event codes, verbatim from the engine's SWEV_* defines
#define T599_SWEV_NONE       0
#define T599_SWEV_HH         1
#define T599_SWEV_HL         2
#define T599_SWEV_LH         3
#define T599_SWEV_LL         4
#define T599_SWEV_FIRST_H    5
#define T599_SWEV_FIRST_L    6

//--- break event bits, verbatim from the engine's BREV_* defines
#define T599_BREV_BOS_BULL     1
#define T599_BREV_BOS_BEAR     2
#define T599_BREV_CHOCH_BULL   4
#define T599_BREV_CHOCH_BEAR   8

//--- MS-14a : oscillator selection, mirroring the engine's ENUM_MS_OSC.
//--- Declared here rather than included, because the engine is a
//--- separately compiled indicator and the EA never links against it.
enum ENUM_T599_OSC
  {
   T599_OSC_STOCH    = 0,   // Stochastic Oscillator
   T599_OSC_STOCHRSI = 1    // Stochastic RSI
  };

//+------------------------------------------------------------------+
//| Tri-state, shared by the regime latch (ALG-9) and the market      |
//| structure bias factor (ALG-9c).  Stored internally as int to keep |
//| the arithmetic clean; these are the named constants.              |
//+------------------------------------------------------------------+
enum ENUM_T599_TRI
  {
   T599_BEAR    = -1,   // regime: downtrend  | bias: bearish
   T599_NEUTRAL =  0,   // regime: ranging    | bias: neutral
   T599_BULL    =  1    // regime: uptrend    | bias: bullish
  };

//+------------------------------------------------------------------+
//| ALG-10 : what actually runs on the entry timeframe.  The two      |
//| ranging behaviours are mutually exclusive states, never live at   |
//| once.                                                             |
//+------------------------------------------------------------------+
enum ENUM_T599_MODE
  {
   T599_MODE_IDLE     = 0,   // warming up, or halted
   T599_MODE_TREND    = 1,   // ALG-11 / ALG-12 : break-of-structure pyramid
   T599_MODE_BREAKOUT = 2    // ALG-13          : N-bar Donchian break
  };

//+------------------------------------------------------------------+
//| One open position belonging to this EA (ALG-12, ALG-15, ALG-16).  |
//+------------------------------------------------------------------+
struct Unit
  {
   ulong             ticket;
   int               dir;          // +1 long, -1 short
   double            volume;
   double            entryPrice;
   double            currentSL;
   double            currentTP;    // ALG-13d target; ALG-15c strips it on adoption
   double            initialSL;    // the R anchor - NOT the trailed stop
   double            entryATR;     // ATR(break_bar - 1); retained for reference/logging only
   datetime          openTime;
   bool              isRange;      // ALG-13 breakout unit, not yet adopted
   bool              anchored;     // false -> R unknown -> abstain from the gate
  };

//+------------------------------------------------------------------+
//| Parameter blocks.  Modules never read `input` variables directly, |
//| so they stay reusable, testable, and free of global coupling.     |
//+------------------------------------------------------------------+

//--- ALG-3e / BLD settled decision 6 : ONE shared oscillator parameter
//--- block governs BOTH engine instances, same oscillator type on both
//--- timeframes.  Two engine handles exist system-wide, one per
//--- configured timeframe, and the EA creates no Stochastic handle of
//--- its own (NFR-9c).
struct MsParams
  {
   string            indicator;       // NFR-14a  path passed to iCustom
   ENUM_T599_OSC     oscType;         // MS-14a
   int               kLength;         // MS-14b
   int               dLength;
   int               slowing;
   ENUM_STO_PRICE    stoPrice;        // Stochastic only
   int               rsiLength;       // Stochastic RSI only
   ENUM_APPLIED_PRICE rsiPrice;       // Stochastic RSI only
   int               bootLookback;    // MS-5b  L_boot
   int               historyBars;     // MS-10a engine window; also the warmth scan depth
   bool              useRealTicks;    // MS-9b  true = true tick order (required)
  };

struct RegimeParams
  {
   ENUM_TIMEFRAMES   tf;              // ALG-2a  regime timeframe (H1)
   int               emaPeriod;       // ALG-2c
   int               slopeLookback;   // ALG-9a  n
   double            slopeGain;       // ALG-9a  k
   int               atrPeriod;       // ALG-2e
   double            psarStep;        // ALG-2b
   double            psarMax;         // ALG-2b
   double            wSlope;          // ALG-9e  0.40
   double            wStruct;         // ALG-9e  0.35
   double            wPsar;           // ALG-9e  0.25
   double            enterThreshold;  // ALG-9f  +/- 0.40
   double            exitThreshold;   // ALG-9f  +/- 0.26
   int               replayBars;      // NFR-1   latch reconstruction depth
   int               minBars;         // NFR-7   minimum regime history
  };

struct EntryParams
  {
   ENUM_TIMEFRAMES   tf;              // ALG-2a  entry timeframe (M5)
   int               atrPeriod;       // ALG-2e
   double            atrStopMult;     // ALG-6b / ALG-13b   1.5
   int               donchianN;       // ALG-13a  10 to 20
   double            rangeRR;         // ALG-13d  0 = no target, ride the trail
   double            pyramidGateR;    // ALG-12b  1.5
   int               maxPyramidUnits; // ALG-12c  0 = unlimited
   int               entryBufferPts;  // ALG-11b  minimum buffer beyond the level
   bool              tradeRanging;    // operator switch: trade the ranging regime at all
  };

struct TrailParams
  {
   ENUM_TIMEFRAMES   tf;              // M5
   double            psarStep;        // ALG-16a
   double            psarMax;         // ALG-16a
   //--- ALG-16b R-ladder (replaces the v3.5 ATR-step trail).  All in R.
   //--- Two hand-set seed rungs, then a linear ladder above rung 2.
   //--- The deliberate step-up between rung 2 and the linear regime is
   //--- what tightens the give-back permanently once the trade proves
   //--- itself: below rung 2 the give-back is loose, above it fixed.
   double            armR;            // rung 1 threshold, arms the ladder (InpTrailArmR)
   double            armLockR;        // rung 1 locked profit           (InpTrailArmLockR)
   double            rung2R;          // rung 2 threshold               (InpTrailRung2R)
   double            rung2LockR;      // rung 2 locked profit           (InpTrailRung2LockR)
   double            stepR;           // linear band width above rung 2 (InpTrailStepR)
   double            giveBackR;       // linear give-back above rung 2  (InpTrailGiveBackR)
   int               atrPeriod;       // ALG-2e - retained: entryATR is still recorded
  };

struct RiskParams
  {
   double            riskPercent;     // ALG-6a   (v3.5: RiskPercentMaxCustom)
   double            dailyDDPercent;  // ALG-19   0 = off
   int               maxSpreadPts;    // NFR-10
   ulong             deviationPts;    // NFR-10
  };

//+------------------------------------------------------------------+
//| tanh, implemented locally.                                        |
//|                                                                   |
//| COMMENT: MathTanh() exists in current MQL5 builds, but rolling    |
//| our own removes any build dependency and guarantees identical     |
//| numbers in the terminal, the tester and the report (NFR-12a,      |
//| determinism).  Saturating outside +/-20 avoids exp() overflow.    |
//+------------------------------------------------------------------+
double T599_Tanh(const double x)
  {
   if(x >=  20.0) return( 1.0);
   if(x <= -20.0) return(-1.0);
   const double e2 = MathExp(2.0 * x);
   return((e2 - 1.0) / (e2 + 1.0));
  }

//+------------------------------------------------------------------+
//| EMPTY_VALUE guard, matching the engine's own IsSet() so that the  |
//| two components agree on what "no reading" means.                  |
//+------------------------------------------------------------------+
bool T599_IsSet(const double v)
  {
   return(v != EMPTY_VALUE && MathAbs(v) < 1e30);
  }

//+------------------------------------------------------------------+
//| Human-readable state names.                                       |
//+------------------------------------------------------------------+
string T599_RegimeToString(const int v)
  {
   if(v > 0) return("UPTREND");
   if(v < 0) return("DOWNTREND");
   return("RANGING");
  }

string T599_TriToString(const int v)
  {
   if(v > 0) return("BULL");
   if(v < 0) return("BEAR");
   return("NEUTRAL");
  }

string T599_DirToString(const int v)
  {
   if(v > 0) return("LONG");
   if(v < 0) return("SHORT");
   return("FLAT");
  }

string T599_ModeToString(const ENUM_T599_MODE m)
  {
   if(m == T599_MODE_TREND)    return("TREND");
   if(m == T599_MODE_BREAKOUT) return("BREAKOUT");
   return("IDLE");
  }

//--- MS-8 : the four classified break events, for logs and the panel.
string T599_BreakBitsToString(const int bits)
  {
   string s = "";
   if((bits & T599_BREV_BOS_BULL)   != 0) s += (s == "" ? "" : "+") + "BOS_BULL";
   if((bits & T599_BREV_BOS_BEAR)   != 0) s += (s == "" ? "" : "+") + "BOS_BEAR";
   if((bits & T599_BREV_CHOCH_BULL) != 0) s += (s == "" ? "" : "+") + "CHOCH_BULL";
   if((bits & T599_BREV_CHOCH_BEAR) != 0) s += (s == "" ? "" : "+") + "CHOCH_BEAR";
   return(s == "" ? "-" : s);
  }

//+------------------------------------------------------------------+
//| Formatting helpers (panel + logs).                                |
//+------------------------------------------------------------------+
string T599_Signed(const double v, const int dp)
  {
   return((v >= 0.0 ? "+" : "") + DoubleToString(v, dp));
  }

string T599_SignedInt(const int v)
  {
   return((v >= 0 ? "+" : "") + IntegerToString(v));
  }

string T599_Pad(const string s, const int n)
  {
   string r = s;
   while(StringLen(r) < n) r += " ";
   return(r);
  }

//+------------------------------------------------------------------+
//| NFR-12d : structured logging.  Every line carries the identity    |
//| stamp and the specification clause it implements, so any trade or |
//| state change in the journal traces straight back to the spec.     |
//+------------------------------------------------------------------+
void T599_Log(const long magic, const string clause, const string msg)
  {
   Print("[", T599_NAME, " v", T599_VERSION, "][", IntegerToString(magic), "][", clause, "] ", msg);
  }

#endif // TREE599_DEFS_MQH
//+------------------------------------------------------------------+
