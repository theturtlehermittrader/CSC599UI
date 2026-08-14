//+------------------------------------------------------------------+
//|                                  tree599_MarketStructure_1_0.mq5 |
//|                                               turtlehermittrader |
//|                                          marolimitless@gmail.com |
//+------------------------------------------------------------------+
//| Event-driven market structure engine.                             |
//| Implements tree599_MarketStructure_Spec_1_0 (frozen, 17 Jul 2026).|
//|                                                                   |
//| Momentum event  : oscillator crossover on a CLOSED bar (S4)       |
//| Swing detection : event-bounded window scan       (S5)            |
//| Labelling       : HH / HL / LH / LL                (S6)           |
//| Trend bias      : pure function of the label pair  (S7)           |
//| Break detection : EVERY TICK, touch-based          (S8)           |
//| Double break    : true tick order                  (S9b)          |
//|                                                                   |
//| Companion build : tree599_MarketStructure_1_0.pine                |
//| Section numbers cited below refer to the specification.           |
//| Bracketed [Mn] tags are implementation notes; see                 |
//| tree599_MarketStructure_ImplNotes_MQL5_1_0.md.                    |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, turtlehermittrader. All rights reserved."
#property link      "marolimitless@gmail.com"
#property version   "1.00"
#property description "tree599 - event-driven market structure engine (spec 1.0)"
#property description "Oscillator-timed swings, event-bounded windows, HH/HL/LH/LL, BOS/CHOCH"
#property description "Swings + bias: CLOSED BAR.  Breaks: EVERY TICK, touch-based."
#property description "No fractals, no ZigZag, no fixed swing lookback."

#property indicator_chart_window
#property indicator_buffers 9
#property indicator_plots   9

//--- plot 1 : active protected swing high (S12a)
#property indicator_label1  "Protected high"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrIndianRed
#property indicator_style1  STYLE_DOT
#property indicator_width1  1
//--- plot 2 : active protected swing low (S12a)
#property indicator_label2  "Protected low"
#property indicator_type2   DRAW_LINE
#property indicator_color2  clrMediumSeaGreen
#property indicator_style2  STYLE_DOT
#property indicator_width2  1
//--- plot 3 : trend bias  +1 / 0 / -1   (S7d, S12a - the integration hook)
#property indicator_label3  "Trend bias"
#property indicator_type3   DRAW_NONE
//--- plots 4..9 : verification series, Data Window only  [M12]
#property indicator_label4  "Swing event"
#property indicator_type4   DRAW_NONE
#property indicator_label5  "Swing age"
#property indicator_type5   DRAW_NONE
#property indicator_label6  "Break event"
#property indicator_type6   DRAW_NONE
#property indicator_label7  "%K"
#property indicator_type7   DRAW_NONE
#property indicator_label8  "%D"
#property indicator_type8   DRAW_NONE
#property indicator_label9  "delta"
#property indicator_type9   DRAW_NONE

//+------------------------------------------------------------------+
//| Enumerations                                                      |
//+------------------------------------------------------------------+
enum ENUM_MS_OSC
  {
   MS_OSC_STOCH    = 0,   // Stochastic Oscillator
   MS_OSC_STOCHRSI = 1    // Stochastic RSI
  };

//--- swing labels (S6)
#define LAB_NONE   0
#define LAB_HH     1
#define LAB_HL     2
#define LAB_LH     3
#define LAB_LL     4

//--- "Swing event" verification codes, identical to the Pine build [M12]
#define SWEV_NONE     0
#define SWEV_HH       1
#define SWEV_HL       2
#define SWEV_LH       3
#define SWEV_LL       4
#define SWEV_FIRST_H  5
#define SWEV_FIRST_L  6

//--- "Break event" verification bits, identical to the Pine build [M12]
#define BREV_BOS_BULL     1
#define BREV_BOS_BEAR     2
#define BREV_CHOCH_BULL   4
#define BREV_CHOCH_BEAR   8

//+------------------------------------------------------------------+
//| Inputs                                                            |
//+------------------------------------------------------------------+
input group             "___ Oscillator - momentum event layer (S4, S14b) ___"
input ENUM_MS_OSC        InpOscType      = MS_OSC_STOCH;    // Oscillator type
input int                InpKLength      = 14;              // %K length
input int                InpDLength      = 3;               // %D smoothing (SMA)
input int                InpSlowing      = 3;               // Slowing
input ENUM_STO_PRICE     InpStoPrice     = STO_LOWHIGH;     // Price field (Stochastic only)
input int                InpRsiLength    = 14;              // RSI length (Stochastic RSI only)
input ENUM_APPLIED_PRICE InpRsiPrice     = PRICE_CLOSE;     // RSI source (Stochastic RSI only)

input group             "___ Swing detection (S5, S14c) ___"
input int                InpBootLookback = 100;             // Bootstrap lookback L_boot (bars)
input int                InpHistoryBars  = 5000;            // Bars to analyse (engine window)

input group             "___ Same-bar double break (S9b) ___"
input bool               InpUseRealTicks = true;            // Resolve by real tick order (off = Pine proxy) [M8]
input bool               InpLogEvents    = false;           // Log every swing and break to Experts

input group             "___ Display (S13) ___"
input bool               InpShowLevels   = true;            // Plot active protected levels
input bool               InpShowSwings   = true;            // Mark confirmed swings
input bool               InpShowLabels   = true;            // Draw swing labels (HH / HL / LH / LL)
input bool               InpShowBreaks   = true;            // Mark BOS / CHOCH
input bool               InpShowPanel    = true;            // Show status panel
input color              InpColSwingHigh = clrCrimson;      // Colour : swing high markers
input color              InpColSwingLow  = clrLimeGreen;    // Colour : swing low markers
input color              InpColLevelHigh = clrIndianRed;    // Colour : protected high line
input color              InpColLevelLow  = clrMediumSeaGreen; // Colour : protected low line
input color              InpColBOS       = clrDodgerBlue;   // Colour : BOS markers      [M11]
input color              InpColCHOCH     = clrOrange;       // Colour : CHOCH markers    [M11]
input int                InpMaxMarkers   = 500;             // Max chart markers retained [M13]
input int                InpMarkerFont   = 8;               // Marker font size
input string             InpObjTag       = "A";             // Instance tag (object namespace)
input ENUM_BASE_CORNER   InpPanelCorner  = CORNER_LEFT_UPPER; // Panel corner
input int                InpPanelX       = 12;              // Panel X offset (px)
input int                InpPanelY       = 22;              // Panel Y offset (px)
input int                InpPanelFontSize = 9;              // Panel font size

//+------------------------------------------------------------------+
//| Indicator buffers                                                 |
//+------------------------------------------------------------------+
double g_bufHiLevel[];     // plot 0 : active protected swing high
double g_bufLoLevel[];     // plot 1 : active protected swing low
double g_bufBias[];        // plot 2 : trend bias +1 / 0 / -1
double g_bufSwEvent[];     // plot 3 : swing event code
double g_bufSwAge[];       // plot 4 : bars from confirming bar back to the extreme
double g_bufBrEvent[];     // plot 5 : break event bitmask
double g_bufK[];           // plot 6 : %K
double g_bufD[];           // plot 7 : %D
double g_bufDelta[];       // plot 8 : delta = %K - %D

//+------------------------------------------------------------------+
//| Handles and oscillator cache                                      |
//+------------------------------------------------------------------+
int      g_hSto = INVALID_HANDLE;
int      g_hRSI = INVALID_HANDLE;

double   g_K[];                 // %K over [g_engFirst .. rates_total-1]
double   g_D[];                 // %D over the same range
int      g_seedBars = 0;        // crossover seeding gate [M3]

//+------------------------------------------------------------------+
//| Engine state (S5 - S8).  Path dependent: never re-run a bar.      |
//+------------------------------------------------------------------+
int      g_bias        = 0;     // S7 : +1 / 0 / -1
int      g_lastCross   = 0;     // S4e : direction of the last EMITTED crossover

double   g_swHi        = 0.0;   // most recent confirmed swing high  (S5c)
double   g_swHiPrev    = 0.0;   // the one before it, for labelling  (S6a)
int      g_swHiBar     = -1;    // bar index of the extreme
double   g_swLo        = 0.0;
double   g_swLoPrev    = 0.0;
int      g_swLoBar     = -1;

int      g_hiCount     = 0;     // confirmed swing highs so far
int      g_loCount     = 0;
int      g_hiLabel     = LAB_NONE;
int      g_loLabel     = LAB_NONE;

double   g_actHi       = 0.0;   // active protected level (S3g)
bool     g_actHiOn     = false;
double   g_actLo       = 0.0;
bool     g_actLoOn     = false;

//--- replay bookkeeping
int      g_engFirst    = 0;     // first chart bar the engine walks
int      g_proc        = 0;     // bars [0 .. g_proc-1] finished as CLOSED bars
datetime g_lastProcTm  = 0;     // open time of bar g_proc-1, for shift detection
datetime g_formingTm   = 0;     // open time of the bar currently tracked live
int      g_lastRates   = 0;
bool     g_ready       = false;

//--- diagnostics
int      g_tickResolve = 0;     // double breaks resolved from real ticks
int      g_proxyFall   = 0;     // double breaks that fell back to the S9c proxy
int      g_dblBreaks   = 0;
string   g_lastEvTxt   = "-";
datetime g_lastEvTm    = 0;

//--- objects
string   g_prefix   = "";
string   g_ring[];              // FIFO of marker object names [M13]
int      g_ringSize = 0;
int      g_ringHead = 0;
string   g_lastKey  = "";

//+------------------------------------------------------------------+
//| Small helpers                                                     |
//+------------------------------------------------------------------+
string F(const double v, const int d)
  {
   double x = v;
   if(MathAbs(x) < 1e-12) x = 0.0;
   return((x >= 0.0 ? "+" : "") + DoubleToString(x, d));
  }

string TfToStr(const ENUM_TIMEFRAMES tf)
  {
   string s = EnumToString(tf);
   StringReplace(s, "PERIOD_", "");
   return(s);
  }

string LabelText(const int lab)
  {
   switch(lab)
     {
      case LAB_HH: return("HH");
      case LAB_HL: return("HL");
      case LAB_LH: return("LH");
      case LAB_LL: return("LL");
     }
   return("");
  }

string BiasText(const int b)
  {
   if(b > 0) return("BULLISH");
   if(b < 0) return("BEARISH");
   return("NEUTRAL");
  }

string OscName()
  {
   return(InpOscType == MS_OSC_STOCHRSI ? "StochRSI" : "Stochastic");
  }

bool IsSet(const double v)
  {
   return(v != EMPTY_VALUE && MathAbs(v) < 1e30);
  }

//+------------------------------------------------------------------+
//| Marker object FIFO.  Pine caps labels at 500 [N17]; the cap is    |
//| mirrored here so both charts show the same marker density. [M13]  |
//+------------------------------------------------------------------+
void RegisterObject(const string nm)
  {
   if(g_ringSize <= 0) return;
   if(StringLen(g_ring[g_ringHead]) > 0) ObjectDelete(0, g_ring[g_ringHead]);
   g_ring[g_ringHead] = nm;
   g_ringHead = (g_ringHead + 1) % g_ringSize;
  }

void ResetMarkers()
  {
   ArrayResize(g_ring, g_ringSize);
   for(int i = 0; i < g_ringSize; i++) g_ring[i] = "";
   g_ringHead = 0;
  }

//+------------------------------------------------------------------+
//| Draw a swing marker at its own price and bar (S13a, S13b).        |
//| An unlabelled first swing is a marker with no text [N14] -> the   |
//| arrow form; a labelled swing carries HH / HL / LH / LL as text.   |
//+------------------------------------------------------------------+
void DrawSwingMarker(const datetime t, const double price,
                     const bool isHigh, const int lab)
  {
   if(!InpShowSwings) return;

   const string nm  = g_prefix + "sw" + (isHigh ? "H" : "L") + IntegerToString((long)t);
   const string txt = InpShowLabels ? LabelText(lab) : "";
   const color  clr = isHigh ? InpColSwingHigh : InpColSwingLow;

   ObjectDelete(0, nm);

   if(StringLen(txt) > 0)
     {
      if(!ObjectCreate(0, nm, OBJ_TEXT, 0, t, price)) return;
      ObjectSetString (0, nm, OBJPROP_TEXT,     txt);
      ObjectSetString (0, nm, OBJPROP_FONT,     "Consolas");
      ObjectSetInteger(0, nm, OBJPROP_FONTSIZE, InpMarkerFont);
      ObjectSetInteger(0, nm, OBJPROP_ANCHOR,
                       isHigh ? ANCHOR_LOWER : ANCHOR_UPPER);
     }
   else
     {
      if(!ObjectCreate(0, nm, OBJ_ARROW, 0, t, price)) return;
      ObjectSetInteger(0, nm, OBJPROP_ARROWCODE, 159);   // small filled dot
      ObjectSetInteger(0, nm, OBJPROP_ANCHOR,
                       isHigh ? ANCHOR_BOTTOM : ANCHOR_TOP);
      ObjectSetInteger(0, nm, OBJPROP_WIDTH, 1);
     }

   ObjectSetInteger(0, nm, OBJPROP_COLOR,      clr);
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_SELECTED,   false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN,     true);
   ObjectSetInteger(0, nm, OBJPROP_BACK,       false);

   RegisterObject(nm);
  }

//+------------------------------------------------------------------+
//| Draw a break marker at the bar of the break (S13c).               |
//| Colour carries the class (BOS vs CHOCH); placement carries the    |
//| direction, so all four S12 events remain distinguishable  [M11].  |
//+------------------------------------------------------------------+
void DrawBreakMarker(const datetime t, const double price,
                     const bool upside, const bool isChoch)
  {
   if(!InpShowBreaks) return;

   const string nm = g_prefix + "br" + (upside ? "U" : "D") + IntegerToString((long)t);

   ObjectDelete(0, nm);
   if(!ObjectCreate(0, nm, OBJ_TEXT, 0, t, price)) return;

   ObjectSetString (0, nm, OBJPROP_TEXT,       isChoch ? "CHOCH" : "BOS");
   ObjectSetString (0, nm, OBJPROP_FONT,       "Consolas");
   ObjectSetInteger(0, nm, OBJPROP_FONTSIZE,   InpMarkerFont);
   ObjectSetInteger(0, nm, OBJPROP_ANCHOR,     upside ? ANCHOR_LOWER : ANCHOR_UPPER);
   ObjectSetInteger(0, nm, OBJPROP_COLOR,      isChoch ? InpColCHOCH : InpColBOS);
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_SELECTED,   false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN,     true);
   ObjectSetInteger(0, nm, OBJPROP_BACK,       false);

   RegisterObject(nm);
  }

//+------------------------------------------------------------------+
//| Oscillator layer (S4a, S14b)                                      |
//|                                                                   |
//| Plain Stochastic is taken straight from iStochastic with          |
//| MODE_SMA, so the crossover bars agree with the terminal's own     |
//| indicator by construction.                                        |
//|                                                                   |
//| Stochastic RSI is hand-rolled with the SAME ratio-of-sums slowing |
//| that MetaTrader uses, per Pine note [N1]:                         |
//|     %K = 100 * SUM(src - LL, slowing) / SUM(HH - LL, slowing)     |
//| NOT a moving average of the ratio.  [M1]                          |
//+------------------------------------------------------------------+
bool BuildOscillator(const int rates_total)
  {
   const int n = rates_total - g_engFirst;
   if(n < 2) return(false);

   if(ArrayResize(g_K, n) != n) return(false);
   if(ArrayResize(g_D, n) != n) return(false);
   ArrayInitialize(g_K, EMPTY_VALUE);
   ArrayInitialize(g_D, EMPTY_VALUE);

   //--- plain Stochastic ------------------------------------------
   if(InpOscType == MS_OSC_STOCH)
     {
      double k[], d[];
      ArraySetAsSeries(k, false);
      ArraySetAsSeries(d, false);
      if(CopyBuffer(g_hSto, MAIN_LINE,   0, n, k) != n) return(false);
      if(CopyBuffer(g_hSto, SIGNAL_LINE, 0, n, d) != n) return(false);
      for(int i = 0; i < n; i++) { g_K[i] = k[i]; g_D[i] = d[i]; }
      return(true);
     }

   //--- Stochastic RSI ---------------------------------------------
   const int need = InpKLength + InpSlowing - 1;      // RSI bars behind each %K
   const int want = n + need + 2;

   double rsi[];
   ArraySetAsSeries(rsi, false);
   const int got = CopyBuffer(g_hRSI, 0, 0, want, rsi);
   if(got <= need) return(false);

   const int rBase = rates_total - got;               // chart index of rsi[0]

   for(int i = g_engFirst; i < rates_total; i++)
     {
      const int j = i - rBase;
      if(j < need || j >= got) continue;              // leave EMPTY_VALUE

      double num = 0.0, den = 0.0;
      for(int s = 0; s < InpSlowing; s++)
        {
         const int t = j - s;
         double hh = rsi[t], ll = rsi[t];
         for(int q = 1; q < InpKLength; q++)
           {
            const double v = rsi[t - q];
            if(v > hh) hh = v;
            if(v < ll) ll = v;
           }
         num += rsi[t] - ll;
         den += hh - ll;
        }
      //--- zero range across the whole window -> 100, per [N3] / [M2]
      g_K[i - g_engFirst] = (den > 0.0) ? 100.0 * num / den : 100.0;
     }

   //--- %D is a plain SMA of %K; the method is not exposed  [N2]
   for(int p = 0; p < n; p++)
     {
      if(p < InpDLength - 1) continue;
      double s = 0.0;
      bool   ok = true;
      for(int q = 0; q < InpDLength; q++)
        {
         if(!IsSet(g_K[p - q])) { ok = false; break; }
         s += g_K[p - q];
        }
      if(ok) g_D[p] = s / (double)InpDLength;
     }

   return(true);
  }

//+------------------------------------------------------------------+
//| Refresh only the forming bar's %K / %D.                           |
//| Cosmetic: the crossover test is closed-bar (S4b) and never uses   |
//| this value.  It keeps the Data Window and the panel live without  |
//| rebuilding thousands of bars on every tick.                       |
//+------------------------------------------------------------------+
void RefreshLastOsc(const int rates_total)
  {
   const int p = rates_total - 1 - g_engFirst;
   if(p < 0 || p >= ArraySize(g_K)) return;

   if(InpOscType == MS_OSC_STOCH)
     {
      double k[], d[];
      ArraySetAsSeries(k, false);
      ArraySetAsSeries(d, false);
      if(CopyBuffer(g_hSto, MAIN_LINE,   0, 1, k) == 1) g_K[p] = k[0];
      if(CopyBuffer(g_hSto, SIGNAL_LINE, 0, 1, d) == 1) g_D[p] = d[0];
      return;
     }

   const int need = InpKLength + InpSlowing - 1;
   const int want = need + InpDLength + 2;

   double rsi[];
   ArraySetAsSeries(rsi, false);
   const int got = CopyBuffer(g_hRSI, 0, 0, want, rsi);
   if(got < need + InpDLength) return;

   double kk[];
   if(ArrayResize(kk, InpDLength) != InpDLength) return;

   for(int u = 0; u < InpDLength; u++)
     {
      const int j = got - 1 - u;
      if(j < need) return;
      double num = 0.0, den = 0.0;
      for(int s = 0; s < InpSlowing; s++)
        {
         const int t = j - s;
         double hh = rsi[t], ll = rsi[t];
         for(int q = 1; q < InpKLength; q++)
           {
            const double v = rsi[t - q];
            if(v > hh) hh = v;
            if(v < ll) ll = v;
           }
         num += rsi[t] - ll;
         den += hh - ll;
        }
      kk[u] = (den > 0.0) ? 100.0 * num / den : 100.0;
     }

   double s2 = 0.0;
   for(int u = 0; u < InpDLength; u++) s2 += kk[u];

   g_K[p] = kk[0];
   g_D[p] = s2 / (double)InpDLength;
  }

//+------------------------------------------------------------------+
//| S7 : trend bias is a pure function of the label pair.             |
//| Recomputed on EVERY new swing, so it overrides a Neutral that a   |
//| CHOCH set earlier whenever the labels warrant it (S7c, S8e).      |
//+------------------------------------------------------------------+
void UpdateBias()
  {
   //--- S7b warm-up : two highs AND two lows before any direction
   if(g_hiCount < 2 || g_loCount < 2 ||
      g_hiLabel == LAB_NONE || g_loLabel == LAB_NONE)
     {
      g_bias = 0;
      return;
     }

   if(g_hiLabel == LAB_HH && g_loLabel == LAB_HL)      g_bias = +1;  // S7a i
   else if(g_hiLabel == LAB_LH && g_loLabel == LAB_LL) g_bias = -1;  // S7a ii
   else                                                g_bias =  0;  // S7a iii, iv
  }

//+------------------------------------------------------------------+
//| S9b : resolve a same-bar double break by TRUE TICK ORDER.         |
//| Returns +1 if the upside break came first, -1 if the downside     |
//| break came first.                                                 |
//|                                                                   |
//| The tick scan must read the same price stream the bars are built  |
//| from, so SYMBOL_CHART_MODE selects Bid or Last  [M7].             |
//| If tick history is unavailable the S9c candle-direction proxy is  |
//| used, logged and counted - never applied silently  [M8].          |
//+------------------------------------------------------------------+
int ResolveDoubleBreak(const datetime barOpen, const double o, const double c)
  {
   g_dblBreaks++;

   if(InpUseRealTicks)
     {
      MqlTick    tk[];
      const ulong from = (ulong)barOpen * 1000;
      const ulong to   = ((ulong)barOpen + (ulong)PeriodSeconds(_Period)) * 1000 - 1;
      const int   n    = CopyTicksRange(_Symbol, tk, COPY_TICKS_ALL, from, to);

      if(n > 0)
        {
         const bool useLast =
            (SymbolInfoInteger(_Symbol, SYMBOL_CHART_MODE) == SYMBOL_CHART_MODE_LAST);

         for(int t = 0; t < n; t++)
           {
            const double px = useLast ? tk[t].last : tk[t].bid;
            if(px <= 0.0) continue;
            if(px >= g_actHi) { g_tickResolve++; return(+1); }
            if(px <= g_actLo) { g_tickResolve++; return(-1); }
           }
        }
     }

   //--- S9c fallback : bullish or doji travelled O,L,H,C -> down first
   g_proxyFall++;
   if(g_proxyFall <= 10)
      PrintFormat("tree599 MS: double break at %s - no tick order available "
                  "(err %d), fell back to the section 9(c) proxy",
                  TimeToString(barOpen, TIME_DATE | TIME_MINUTES), GetLastError());
   else if(g_proxyFall == 11)
      Print("tree599 MS: further proxy fallbacks suppressed; see the panel counter");

   return((c >= o) ? -1 : +1);
  }

//+------------------------------------------------------------------+
//| S8 : classify and apply a single break.                           |
//| dir = +1 upside, -1 downside.                                     |
//+------------------------------------------------------------------+
void ApplyBreak(const int i, const int dir, const datetime t)
  {
   const double lvl = (dir > 0) ? g_actHi : g_actLo;

   bool emit    = false;
   bool isChoch = false;

   //--- S8c : classification depends SOLELY on the bias in force now
   if(g_bias > 0)
     {
      if(dir > 0) { emit = true;  isChoch = false; }                 // S8c i
      else        { emit = true;  isChoch = true;  g_bias = 0; }     // S8c iii
     }
   else if(g_bias < 0)
     {
      if(dir < 0) { emit = true;  isChoch = false; }                 // S8c ii
      else        { emit = true;  isChoch = true;  g_bias = 0; }     // S8c iv
     }
   //--- S8c v : any break while Neutral is suppressed, bias unchanged

   //--- S8d : consumption is UNCONDITIONAL.  The event is suppressed
   //--- while Neutral, the break is not - see [M6] / Pine [N9].
   if(dir > 0) g_actHiOn = false;
   else        g_actLoOn = false;

   if(!emit) return;

   int bit;
   string txt;
   if(dir > 0)
     {
      bit = isChoch ? BREV_CHOCH_BULL : BREV_BOS_BULL;
      txt = isChoch ? "Bullish CHOCH" : "Bullish BOS";
     }
   else
     {
      bit = isChoch ? BREV_CHOCH_BEAR : BREV_BOS_BEAR;
      txt = isChoch ? "Bearish CHOCH" : "Bearish BOS";
     }

   const int cur = IsSet(g_bufBrEvent[i]) ? (int)g_bufBrEvent[i] : 0;
   g_bufBrEvent[i] = (double)(cur | bit);

   g_lastEvTxt = txt;
   g_lastEvTm  = t;

   DrawBreakMarker(t, lvl, dir > 0, isChoch);

   if(InpLogEvents)
      PrintFormat("tree599 MS: %s at %s  level %s  bias -> %d",
                  txt, TimeToString(t, TIME_DATE | TIME_MINUTES),
                  DoubleToString(lvl, _Digits), g_bias);
  }

//+------------------------------------------------------------------+
//| S8a, S8b : touch-based break detection against the running        |
//| extremes.  Called on every tick for the forming bar and once per  |
//| historical bar with that bar's final high and low.                |
//|                                                                   |
//| Idempotent by construction: a level is consumed on first contact, |
//| so re-evaluating a bar that was already walked tick by tick can   |
//| never double-count it.                                            |
//+------------------------------------------------------------------+
void ProcessBreaks(const int i, const double runHi, const double runLo,
                   const datetime t, const double o, const double c)
  {
   for(int guard = 0; guard < 3; guard++)
     {
      const bool hiHit = (g_actHiOn && runHi >= g_actHi);
      const bool loHit = (g_actLoOn && runLo <= g_actLo);

      if(!hiHit && !loHit) return;

      if(hiHit && !loHit) { ApplyBreak(i, +1, t); continue; }
      if(loHit && !hiHit) { ApplyBreak(i, -1, t); continue; }

      //--- S9 : both levels touched inside one bar, order matters
      const int first = ResolveDoubleBreak(t, o, c);
      ApplyBreak(i,  first, t);
      ApplyBreak(i, -first, t);
      return;
     }
  }

//+------------------------------------------------------------------+
//| S5 : event-bounded window scan.                                   |
//| Ties resolve to the MOST RECENT bar, matching iLowest/iHighest    |
//| and the Pine build [N7].                                          |
//+------------------------------------------------------------------+
int ScanLowest(const double &low[], const int from, const int to)
  {
   int    best = to;
   double v    = low[to];
   for(int t = to - 1; t >= from; t--)
      if(low[t] < v) { v = low[t]; best = t; }
   return(best);
  }

int ScanHighest(const double &high[], const int from, const int to)
  {
   int    best = to;
   double v    = high[to];
   for(int t = to - 1; t >= from; t--)
      if(high[t] > v) { v = high[t]; best = t; }
   return(best);
  }

//+------------------------------------------------------------------+
//| Confirm a swing LOW on a bullish crossover at bar C (S4f, S5a).   |
//+------------------------------------------------------------------+
void ConfirmSwingLow(const int C, const double &low[], const datetime &time[])
  {
   //--- window : back to and including the previous confirmed swing
   //--- high; L_boot bars INCLUSIVE of C while none exists (S5b, [N6])
   int from = (g_hiCount > 0) ? g_swHiBar : (C - InpBootLookback + 1);
   if(from < g_engFirst) from = g_engFirst;
   if(from > C)          from = C;

   const int    idx = ScanLowest(low, from, C);
   const double px  = low[idx];

   if(g_loCount > 0) g_swLoPrev = g_swLo;
   g_swLo    = px;
   g_swLoBar = idx;
   g_loCount++;

   //--- S6b : strictly greater is HL, otherwise LL (equality -> LL)
   if(g_loCount >= 2) g_loLabel = (g_swLo > g_swLoPrev) ? LAB_HL : LAB_LL;
   else               g_loLabel = LAB_NONE;                        // S6c

   //--- S5c : the new swing becomes the active protected level,
   //--- retiring the previous one whether or not it was broken [N11]
   g_actLo   = g_swLo;
   g_actLoOn = true;

   UpdateBias();                                                   // S7c

   g_bufSwEvent[C] = (double)(g_loCount >= 2
                              ? (g_loLabel == LAB_HL ? SWEV_HL : SWEV_LL)
                              : SWEV_FIRST_L);
   g_bufSwAge[C]   = (double)(C - idx);

   DrawSwingMarker(time[idx], px, false, g_loLabel);

   if(InpLogEvents)
      PrintFormat("tree599 MS: swing LOW %s %s confirmed at %s (extreme %s)",
                  LabelText(g_loLabel), DoubleToString(px, _Digits),
                  TimeToString(time[C],   TIME_DATE | TIME_MINUTES),
                  TimeToString(time[idx], TIME_DATE | TIME_MINUTES));
  }

//+------------------------------------------------------------------+
//| Confirm a swing HIGH on a bearish crossover at bar C.             |
//+------------------------------------------------------------------+
void ConfirmSwingHigh(const int C, const double &high[], const datetime &time[])
  {
   int from = (g_loCount > 0) ? g_swLoBar : (C - InpBootLookback + 1);
   if(from < g_engFirst) from = g_engFirst;
   if(from > C)          from = C;

   const int    idx = ScanHighest(high, from, C);
   const double px  = high[idx];

   if(g_hiCount > 0) g_swHiPrev = g_swHi;
   g_swHi    = px;
   g_swHiBar = idx;
   g_hiCount++;

   //--- S6a : strictly greater is HH, otherwise LH (equality -> LH)
   if(g_hiCount >= 2) g_hiLabel = (g_swHi > g_swHiPrev) ? LAB_HH : LAB_LH;
   else               g_hiLabel = LAB_NONE;

   g_actHi   = g_swHi;
   g_actHiOn = true;

   UpdateBias();

   g_bufSwEvent[C] = (double)(g_hiCount >= 2
                              ? (g_hiLabel == LAB_HH ? SWEV_HH : SWEV_LH)
                              : SWEV_FIRST_H);
   g_bufSwAge[C]   = (double)(C - idx);

   DrawSwingMarker(time[idx], px, true, g_hiLabel);

   if(InpLogEvents)
      PrintFormat("tree599 MS: swing HIGH %s %s confirmed at %s (extreme %s)",
                  LabelText(g_hiLabel), DoubleToString(px, _Digits),
                  TimeToString(time[C],   TIME_DATE | TIME_MINUTES),
                  TimeToString(time[idx], TIME_DATE | TIME_MINUTES));
  }

//+------------------------------------------------------------------+
//| S4b - S4f : closed-bar momentum event, evaluated at bar C.        |
//+------------------------------------------------------------------+
void EvaluateCrossover(const int C, const double &high[], const double &low[],
                       const datetime &time[])
  {
   //--- [M3] seeding gate, identical expression to the Pine build [N5]
   if(C - g_engFirst < g_seedBars) return;

   const int p = C - g_engFirst;
   if(p < 1) return;
   if(!IsSet(g_K[p]) || !IsSet(g_D[p]) || !IsSet(g_K[p-1]) || !IsSet(g_D[p-1]))
     {
      PrintFormat("tree599 MS: oscillator not seeded past the gate at bar %d "
                  "- check %%K/%%D history depth", C);
      return;
     }

   const double d0 = g_K[p]   - g_D[p];
   const double d1 = g_K[p-1] - g_D[p-1];

   int dir = 0;
   if(d0 > 0.0 && d1 <= 0.0) dir = +1;                              // S4c
   if(d0 < 0.0 && d1 >= 0.0) dir = -1;                              // S4d

   if(dir == 0)          return;
   if(dir == g_lastCross) return;                                   // S4e
   g_lastCross = dir;

   if(dir > 0) ConfirmSwingLow (C, low,  time);                     // S4f
   else        ConfirmSwingHigh(C, high, time);
  }

//+------------------------------------------------------------------+
//| Buffer write.  All series carry the END-OF-BAR state, so a level  |
//| reads empty on the bar that consumed it [N12] / [M9].             |
//+------------------------------------------------------------------+
void WriteBar(const int i)
  {
   g_bufHiLevel[i] = g_actHiOn ? g_actHi : EMPTY_VALUE;
   g_bufLoLevel[i] = g_actLoOn ? g_actLo : EMPTY_VALUE;
   g_bufBias[i]    = (double)g_bias;

   const int p = i - g_engFirst;
   const int n = ArraySize(g_K);

   if(p >= 0 && p < n)
     {
      g_bufK[i] = g_K[p];
      g_bufD[i] = g_D[p];
      g_bufDelta[i] = (IsSet(g_K[p]) && IsSet(g_D[p]))
                      ? (g_K[p] - g_D[p]) : EMPTY_VALUE;
     }
   else
     {
      g_bufK[i] = EMPTY_VALUE;
      g_bufD[i] = EMPTY_VALUE;
      g_bufDelta[i] = EMPTY_VALUE;
     }
  }

//--- clear the per-bar event cells exactly once per bar
void BeginBar(const int i)
  {
   g_bufSwEvent[i] = 0.0;
   g_bufBrEvent[i] = 0.0;
   g_bufSwAge[i]   = EMPTY_VALUE;
  }

//+------------------------------------------------------------------+
//| One CLOSED bar.                                                   |
//| Order is chronological and matters: ticks arrive throughout the   |
//| bar, the crossover is only knowable at its close.  Breaks are     |
//| therefore processed BEFORE swing confirmation [N10] / [M5].       |
//+------------------------------------------------------------------+
void ProcessClosedBar(const int i, const datetime &time[], const double &open[],
                      const double &high[], const double &low[], const double &close[])
  {
   ProcessBreaks(i, high[i], low[i], time[i], open[i], close[i]);
   EvaluateCrossover(i, high, low, time);
   WriteBar(i);
  }

//+------------------------------------------------------------------+
//| Reset the engine to its S10 initial condition.                    |
//+------------------------------------------------------------------+
void ResetEngine()
  {
   g_bias      = 0;
   g_lastCross = 0;
   g_swHi = 0.0;  g_swHiPrev = 0.0;  g_swHiBar = -1;
   g_swLo = 0.0;  g_swLoPrev = 0.0;  g_swLoBar = -1;
   g_hiCount = 0; g_loCount = 0;
   g_hiLabel = LAB_NONE; g_loLabel = LAB_NONE;
   g_actHi = 0.0; g_actHiOn = false;
   g_actLo = 0.0; g_actLoOn = false;
   g_proc = 0; g_lastProcTm = 0; g_formingTm = 0;
   g_tickResolve = 0; g_proxyFall = 0; g_dblBreaks = 0;
   g_lastEvTxt = "-"; g_lastEvTm = 0;
   g_ready = false;
  }

//+------------------------------------------------------------------+
//| Full replay of the engine window.                                 |
//+------------------------------------------------------------------+
bool FullRebuild(const int rates_total, const datetime &time[], const double &open[],
                 const double &high[], const double &low[], const double &close[])
  {
   ObjectsDeleteAll(0, g_prefix);
   ResetMarkers();
   ResetEngine();
   g_lastKey = "";

   g_engFirst = (int)MathMax(0, rates_total - InpHistoryBars);
   if(rates_total - g_engFirst < g_seedBars + 5) return(false);

   ArrayInitialize(g_bufHiLevel, EMPTY_VALUE);
   ArrayInitialize(g_bufLoLevel, EMPTY_VALUE);
   ArrayInitialize(g_bufBias,    EMPTY_VALUE);
   ArrayInitialize(g_bufSwEvent, EMPTY_VALUE);
   ArrayInitialize(g_bufSwAge,   EMPTY_VALUE);
   ArrayInitialize(g_bufBrEvent, EMPTY_VALUE);
   ArrayInitialize(g_bufK,       EMPTY_VALUE);
   ArrayInitialize(g_bufD,       EMPTY_VALUE);
   ArrayInitialize(g_bufDelta,   EMPTY_VALUE);

   if(!BuildOscillator(rates_total)) return(false);

   for(int i = g_engFirst; i <= rates_total - 2; i++)
     {
      BeginBar(i);
      ProcessClosedBar(i, time, open, high, low, close);
     }

   g_proc       = rates_total - 1;
   g_lastProcTm = (g_proc >= 1) ? time[g_proc - 1] : 0;

   //--- the forming bar : breaks only, no swing confirmation (S11a)
   const int L = rates_total - 1;
   BeginBar(L);
   g_formingTm = time[L];
   RefreshLastOsc(rates_total);
   ProcessBreaks(L, high[L], low[L], time[L], open[L], close[L]);
   WriteBar(L);

   g_ready = true;
   return(true);
  }

//+------------------------------------------------------------------+
//| Incremental update : close out any finished bars, then walk the   |
//| forming bar's running extremes.                                   |
//+------------------------------------------------------------------+
void Incremental(const int rates_total, const datetime &time[], const double &open[],
                 const double &high[], const double &low[], const double &close[])
  {
   //--- 1. bars that have closed since the previous call
   if(g_proc <= rates_total - 2)
     {
      BuildOscillator(rates_total);

      for(int i = g_proc; i <= rates_total - 2; i++)
        {
         //--- the bar we were tracking live keeps its accumulated
         //--- break bits; any bar we have never seen starts clean
         if(time[i] != g_formingTm) BeginBar(i);
         ProcessClosedBar(i, time, open, high, low, close);
        }

      g_proc       = rates_total - 1;
      g_lastProcTm = (g_proc >= 1) ? time[g_proc - 1] : 0;
     }

   //--- 2. the forming bar
   const int L = rates_total - 1;
   if(time[L] != g_formingTm)
     {
      BeginBar(L);
      g_formingTm = time[L];
     }

   RefreshLastOsc(rates_total);
   ProcessBreaks(L, high[L], low[L], time[L], open[L], close[L]);
   WriteBar(L);
  }

//+------------------------------------------------------------------+
//| Status panel (S13d).  OBJ_LABEL per house convention, not         |
//| Comment(); repainted only when something visible changed.         |
//+------------------------------------------------------------------+
void PanelRow(const string key, const int y, const string txt,
              const color clr, const int fsize)
  {
   const string nm = g_prefix + key;

   if(ObjectFind(0, nm) < 0)
     {
      if(!ObjectCreate(0, nm, OBJ_LABEL, 0, 0, 0)) return;
      ObjectSetInteger(0, nm, OBJPROP_CORNER,     InpPanelCorner);
      ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, nm, OBJPROP_SELECTED,   false);
      ObjectSetInteger(0, nm, OBJPROP_HIDDEN,     true);
      ObjectSetInteger(0, nm, OBJPROP_BACK,       false);
      ObjectSetInteger(0, nm, OBJPROP_ZORDER,     0);
      ObjectSetString (0, nm, OBJPROP_FONT,       "Consolas");
     }

   ObjectSetInteger(0, nm, OBJPROP_XDISTANCE, InpPanelX);
   ObjectSetInteger(0, nm, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, nm, OBJPROP_FONTSIZE,  fsize);
   ObjectSetInteger(0, nm, OBJPROP_COLOR,     clr);
   ObjectSetString (0, nm, OBJPROP_TEXT,      txt);
  }

void DrawPanel(const int rates_total)
  {
   if(!InpShowPanel) return;

   const int p = (ArraySize(g_K) > 0) ? rates_total - 1 - g_engFirst : -1;
   const double kv = (p >= 0 && p < ArraySize(g_K)) ? g_K[p] : EMPTY_VALUE;
   const double dv = (p >= 0 && p < ArraySize(g_D)) ? g_D[p] : EMPTY_VALUE;

   const string key = IntegerToString(g_bias) + "|" +
                      IntegerToString(g_hiCount) + "|" + IntegerToString(g_loCount) + "|" +
                      IntegerToString(g_hiLabel) + IntegerToString(g_loLabel) + "|" +
                      DoubleToString(g_actHiOn ? g_actHi : 0.0, _Digits) + "|" +
                      DoubleToString(g_actLoOn ? g_actLo : 0.0, _Digits) + "|" +
                      g_lastEvTxt + IntegerToString((int)g_lastEvTm) + "|" +
                      IntegerToString(g_dblBreaks) + "|" + IntegerToString(g_proxyFall) + "|" +
                      DoubleToString(IsSet(kv) ? kv : 0.0, 1) + "|" +
                      DoubleToString(IsSet(dv) ? dv : 0.0, 1) + "|" +
                      (g_ready ? "R" : "W");

   if(key == g_lastKey) return;
   g_lastKey = key;

   const int fsz = InpPanelFontSize;
   const int dy  = fsz + 7;
   int       y   = InpPanelY;

   PanelRow("r0", y, "tree599  |  MARKET STRUCTURE ENGINE  1.0", clrWhite, fsz + 1);
   y += dy + 3;

   if(!g_ready)
     {
      PanelRow("r1", y, "WARMING UP  -  waiting on oscillator data or bar history",
               clrOrange, fsz);
      y += dy;
      for(int r = 2; r <= 8; r++) { PanelRow("r" + IntegerToString(r), y, "", clrGray, fsz); y += dy; }
      ChartRedraw(0);
      return;
     }

   const color cs = (g_bias > 0 ? clrLimeGreen : (g_bias < 0 ? clrCrimson : clrSilver));

   PanelRow("r1", y, "TF " + TfToStr((ENUM_TIMEFRAMES)_Period) +
                     "   swings CLOSED-BAR   breaks EVERY TICK (touch)",
            clrLightSteelBlue, fsz);
   y += dy;

   PanelRow("r2", y, "STRUCTURE  " + BiasText(g_bias), cs, fsz + 3);
   y += dy + 5;

   PanelRow("r3", y, "Protected high  " +
                     (g_actHiOn ? DoubleToString(g_actHi, _Digits) : "-- consumed --") +
                     "   " + LabelText(g_hiLabel),
            clrIndianRed, fsz);
   y += dy;

   PanelRow("r4", y, "Protected low   " +
                     (g_actLoOn ? DoubleToString(g_actLo, _Digits) : "-- consumed --") +
                     "   " + LabelText(g_loLabel),
            clrMediumSeaGreen, fsz);
   y += dy;

   PanelRow("r5", y, "Last event   " + g_lastEvTxt +
                     (g_lastEvTm > 0 ? "  " + TimeToString(g_lastEvTm, TIME_DATE | TIME_MINUTES) : ""),
            clrGainsboro, fsz);
   y += dy;

   PanelRow("r6", y, "Osc " + OscName() + " " +
                     IntegerToString(InpKLength) + "/" + IntegerToString(InpDLength) + "/" +
                     IntegerToString(InpSlowing) +
                     "   %K " + (IsSet(kv) ? DoubleToString(kv, 1) : "--") +
                     "  %D "  + (IsSet(dv) ? DoubleToString(dv, 1) : "--") +
                     "  d "   + ((IsSet(kv) && IsSet(dv)) ? F(kv - dv, 2) : "--"),
            clrDodgerBlue, fsz);
   y += dy;

   PanelRow("r7", y, "Swings  highs " + IntegerToString(g_hiCount) +
                     "  lows " + IntegerToString(g_loCount) +
                     "   window " + IntegerToString(InpHistoryBars) + " bars",
            clrDarkGray, fsz);
   y += dy;

   PanelRow("r8", y, "Double breaks " + IntegerToString(g_dblBreaks) +
                     "   by ticks " + IntegerToString(g_tickResolve) +
                     "   by proxy " + IntegerToString(g_proxyFall),
            (g_proxyFall > 0 ? clrOrange : clrDarkGray), fsz);

   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
  {
   //--- parameter guards -------------------------------------------
   if(InpKLength < 1)
     { Print("tree599 MS: %K length must be >= 1");                 return(INIT_PARAMETERS_INCORRECT); }
   if(InpDLength < 1)
     { Print("tree599 MS: %D smoothing must be >= 1");              return(INIT_PARAMETERS_INCORRECT); }
   if(InpSlowing < 1)
     { Print("tree599 MS: slowing must be >= 1");                   return(INIT_PARAMETERS_INCORRECT); }
   if(InpOscType == MS_OSC_STOCHRSI && InpRsiLength < 2)
     { Print("tree599 MS: RSI length must be >= 2");                return(INIT_PARAMETERS_INCORRECT); }
   if(InpBootLookback < 2)
     { Print("tree599 MS: bootstrap lookback L_boot must be >= 2"); return(INIT_PARAMETERS_INCORRECT); }
   if(InpHistoryBars < 200)
     { Print("tree599 MS: history bars must be >= 200");            return(INIT_PARAMETERS_INCORRECT); }
   if(InpMaxMarkers < 10)
     { Print("tree599 MS: max markers must be >= 10");              return(INIT_PARAMETERS_INCORRECT); }

   //--- [M3] seeding gate, identical to the Pine expression [N5]
   g_seedBars = (InpOscType == MS_OSC_STOCHRSI ? InpRsiLength : 0)
                + InpKLength + InpSlowing + InpDLength;

   if(InpHistoryBars <= g_seedBars + 50)
     { Print("tree599 MS: history bars must exceed the seeding gate by a margin");
       return(INIT_PARAMETERS_INCORRECT); }

   //--- oscillator handle on the CHART timeframe [M4] ---------------
   if(InpOscType == MS_OSC_STOCH)
     {
      g_hSto = iStochastic(_Symbol, _Period, InpKLength, InpDLength,
                           InpSlowing, MODE_SMA, InpStoPrice);       // MODE_SMA per [N2]
      if(g_hSto == INVALID_HANDLE)
        { Print("tree599 MS: iStochastic handle failed");            return(INIT_FAILED); }
     }
   else
     {
      g_hRSI = iRSI(_Symbol, _Period, InpRsiLength, InpRsiPrice);
      if(g_hRSI == INVALID_HANDLE)
        { Print("tree599 MS: iRSI handle failed");                   return(INIT_FAILED); }
     }

   //--- buffers ------------------------------------------------------
   SetIndexBuffer(0, g_bufHiLevel, INDICATOR_DATA);
   SetIndexBuffer(1, g_bufLoLevel, INDICATOR_DATA);
   SetIndexBuffer(2, g_bufBias,    INDICATOR_DATA);
   SetIndexBuffer(3, g_bufSwEvent, INDICATOR_DATA);
   SetIndexBuffer(4, g_bufSwAge,   INDICATOR_DATA);
   SetIndexBuffer(5, g_bufBrEvent, INDICATOR_DATA);
   SetIndexBuffer(6, g_bufK,       INDICATOR_DATA);
   SetIndexBuffer(7, g_bufD,       INDICATOR_DATA);
   SetIndexBuffer(8, g_bufDelta,   INDICATOR_DATA);

   for(int p = 0; p < 9; p++)
      PlotIndexSetDouble(p, PLOT_EMPTY_VALUE, EMPTY_VALUE);

   PlotIndexSetInteger(0, PLOT_LINE_COLOR, 0, InpColLevelHigh);
   PlotIndexSetInteger(1, PLOT_LINE_COLOR, 0, InpColLevelLow);

   if(!InpShowLevels)
     {
      PlotIndexSetInteger(0, PLOT_DRAW_TYPE, DRAW_NONE);
      PlotIndexSetInteger(1, PLOT_DRAW_TYPE, DRAW_NONE);
     }

   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);
   IndicatorSetString (INDICATOR_SHORTNAME,
                       "tree599 MS 1.0 (" + OscName() + " " +
                       IntegerToString(InpKLength) + "/" +
                       IntegerToString(InpDLength) + "/" +
                       IntegerToString(InpSlowing) + ")");

   g_prefix   = "tree599_ms_" + InpObjTag + "_";
   g_ringSize = InpMaxMarkers;
   ResetMarkers();
   ResetEngine();
   g_lastRates = 0;
   g_lastKey   = "";

   PrintFormat("tree599 market structure 1.0 | %s | osc %s %d/%d/%d | L_boot %d | "
               "window %d bars | seed gate %d bars | tick resolution %s",
               TfToStr((ENUM_TIMEFRAMES)_Period), OscName(),
               InpKLength, InpDLength, InpSlowing,
               InpBootLookback, InpHistoryBars, g_seedBars,
               InpUseRealTicks ? "ON (section 9b)" : "OFF (section 9c proxy)");

   if(!InpUseRealTicks)
      Print("tree599 MS: WARNING - real-tick double-break resolution is DISABLED. "
            "The build now matches the Pine proxy and departs from section 9(b).");

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, g_prefix);

   if(g_hSto != INVALID_HANDLE) IndicatorRelease(g_hSto);
   if(g_hRSI != INVALID_HANDLE) IndicatorRelease(g_hRSI);

   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| OnCalculate                                                       |
//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double   &open[],
                const double   &high[],
                const double   &low[],
                const double   &close[],
                const long     &tick_volume[],
                const long     &volume[],
                const int      &spread[])
  {
   if(rates_total < 32) return(0);

   ArraySetAsSeries(time,  false);   // index 0 = oldest, matching the buffers
   ArraySetAsSeries(open,  false);
   ArraySetAsSeries(high,  false);
   ArraySetAsSeries(low,   false);
   ArraySetAsSeries(close, false);

   //--- the engine is path dependent, so a bar is never walked twice.
   //--- Anything that could have shifted the series forces a replay.
   bool rebuild = (prev_calculated <= 0) || !g_ready || (rates_total < g_lastRates);

   if(!rebuild && g_proc >= 1 && g_proc <= rates_total)
      if(time[g_proc - 1] != g_lastProcTm) rebuild = true;

   if(rebuild)
     {
      if(!FullRebuild(rates_total, time, open, high, low, close))
        {
         DrawPanel(rates_total);
         return(0);
        }
     }
   else
      Incremental(rates_total, time, open, high, low, close);

   g_lastRates = rates_total;
   DrawPanel(rates_total);

   return(rates_total);
  }
//+------------------------------------------------------------------+
