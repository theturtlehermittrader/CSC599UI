//+------------------------------------------------------------------+
//|                                                 tree599_Defs.mqh  |
//|                                                                   |
//|   tree599 v5.1 - shared definitions, tri-state types, helpers.    |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//|   ("Limitless" / "turtlehermit").  All rights reserved.           |
//|   Submitted in part fulfilment of a BSc Computer Science degree,  |
//|   University of Ibadan.  Not licensed for redistribution.         |
//|                                                                   |
//|   Clause references in comments and logs use:                     |
//|      ALG-n   -> tree599_Algorithm_5_1  step n                     |
//|      NFR-n   -> tree599_v5.1_NFR_section  requirement n           |
//+------------------------------------------------------------------+
#ifndef TREE599_DEFS_MQH
#define TREE599_DEFS_MQH

#define T599_NAME           "tree599"
#define T599_VERSION        "5.1"

//--- ALG-9c : the swing detector is a 2-back / 2-forward fractal.
#define T599_FRACTAL_WING   2

//--- Position / order comment tags.  ALG-13 breakout units trail on PSAR
//--- ALONE until adopted (ALG-15), so a unit's ORIGIN must survive a
//--- terminal restart.  The comment carries it.  If a broker strips or
//--- rewrites comments the unit degrades to a trend unit and gets the
//--- FULLER ensemble - a benign failure mode, never a looser stop.
#define T599_TAG_TREND      "t599T"
#define T599_TAG_RANGE      "t599R"

//+------------------------------------------------------------------+
//| Tri-state, shared by the regime latch (ALG-9) and the structure   |
//| factor (ALG-9c).  Stored internally as int to keep arithmetic     |
//| clean; these are the named constants.                             |
//+------------------------------------------------------------------+
enum ENUM_T599_TRI
  {
   T599_BEAR    = -1,   // regime: downtrend  | structure: bearish
   T599_NEUTRAL =  0,   // regime: ranging    | structure: mixed
   T599_BULL    =  1    // regime: uptrend    | structure: bullish
  };

//+------------------------------------------------------------------+
//| ALG-10 : what actually runs on M5.  The two ranging behaviours    |
//| are mutually exclusive states, never live at once.                |
//+------------------------------------------------------------------+
enum ENUM_T599_MODE
  {
   T599_MODE_IDLE     = 0,   // warming up, or halted
   T599_MODE_TREND    = 1,   // ALG-11 / ALG-12 : break-of-structure pyramid
   T599_MODE_BREAKOUT = 2    // ALG-13          : N-bar Donchian break
  };

//+------------------------------------------------------------------+
//| A confirmed swing point (ALG-9c).  POD only.                      |
//+------------------------------------------------------------------+
struct SwingPoint
  {
   double            price;
   datetime          time;             // open time of the CENTRE bar
   int               shiftAtConfirm;   // centre shift at the moment of confirmation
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
   double            currentTP;    // ALG-13d gives breakout units a target; ALG-15 strips it on adoption
   double            initialSL;    // the R anchor - NOT the trailed stop
   double            entryATR;     // ATR(break_bar - 1), for the v3.5 ATR-step trail
   datetime          openTime;
   bool              isRange;      // ALG-13 breakout unit, not yet adopted
   bool              anchored;     // false -> R unknown -> abstain from the gate
  };

//+------------------------------------------------------------------+
//| Parameter blocks.  Modules never read `input` variables directly, |
//| so they stay reusable, testable, and free of global coupling.     |
//+------------------------------------------------------------------+
struct RegimeParams
  {
   ENUM_TIMEFRAMES   tf;              // ALG-2a  regime timeframe (H1)
   int               emaPeriod;       // ALG-2c
   int               slopeLookback;   // ALG-9a  n
   double            slopeGain;       // ALG-9a  k
   int               atrPeriod;       // ALG-2e
   double            psarStep;        // ALG-2b
   double            psarMax;         // ALG-2b
   double            wSlope;          // ALG-9d
   double            wStruct;         // ALG-9d
   double            wPsar;           // ALG-9d
   double            enterThreshold;  // ALG-9e  +/- 0.40
   double            exitThreshold;   // ALG-9e  +/- 0.25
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
   bool              requireM5Struct; // operator switch: gate trend entries on M5 ChoCh structure
  };

struct TrailParams
  {
   ENUM_TIMEFRAMES   tf;              // M5
   double            psarStep;        // ALG-16a
   double            psarMax;         // ALG-16a
   double            atrTrailStep;    // ALG-16b  v3.5 verbatim, default 1.0
   double            atrTrailBuffer;  // ALG-16b  v3.5 verbatim, default 0.1
   int               atrPeriod;       // ALG-2e
   int               stochK;          // ALG-16c
   int               stochD;          // ALG-16c
   int               stochSlowing;    // ALG-16c
   int               structTrailN;    // ALG-16c  default 3
   bool              breakoutAtrTrail;// operator switch: give un-adopted breakouts the ATR-step trail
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
//| numbers in the terminal, the tester and the report (NFR-12,       |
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
//| NFR-12 : structured logging.  Every line carries the identity     |
//| stamp and the specification clause it implements, so any trade or |
//| state change in the journal traces straight back to the spec.     |
//+------------------------------------------------------------------+
void T599_Log(const long magic, const string clause, const string msg)
  {
   Print("[", T599_NAME, " v", T599_VERSION, "][", IntegerToString(magic), "][", clause, "] ", msg);
  }

#endif // TREE599_DEFS_MQH
//+------------------------------------------------------------------+
