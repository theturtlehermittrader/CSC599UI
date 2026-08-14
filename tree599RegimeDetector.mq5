//+------------------------------------------------------------------+
//|                                        tree599RegimeDetector.mq5 |
//|                                               turtlehermittrader |
//|                                          marolimitless@gmail.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, turtlehermittrader. All rights reserved."
#property link      "marolimitless@gmail.com"
#property version   "1.00"
#property description "tree599 v5.1 - regime classifier, on-screen monitor"
#property description "S = 0.50*tanh(g*EMAslope/ATR) + 0.30*structure + 0.20*PSAR"
#property description "Hysteresis latch: enter +/-0.40, exit +/-0.25, cascade flips allowed"

#property indicator_separate_window
#property indicator_buffers 7
#property indicator_plots   5
#property indicator_minimum -1.15
#property indicator_maximum  1.15

//--- plot 1 : latched regime state (histogram)
#property indicator_label1  "Regime"
#property indicator_type1   DRAW_COLOR_HISTOGRAM
#property indicator_color1  clrLimeGreen,clrDimGray,clrCrimson
#property indicator_style1  STYLE_SOLID
#property indicator_width1  4
//--- plot 2 : composite score S (line, coloured by the latched state)
#property indicator_label2  "Score S"
#property indicator_type2   DRAW_COLOR_LINE
#property indicator_color2  clrLimeGreen,clrSilver,clrCrimson
#property indicator_style2  STYLE_SOLID
#property indicator_width2  2
//--- plots 3..5 : component factors (diagnostic, off by default)
#property indicator_label3  "f_slope"
#property indicator_type3   DRAW_LINE
#property indicator_color3  clrDodgerBlue
#property indicator_style3  STYLE_DOT
#property indicator_width3  1
#property indicator_label4  "f_struct"
#property indicator_type4   DRAW_LINE
#property indicator_color4  clrGold
#property indicator_style4  STYLE_DOT
#property indicator_width4  1
#property indicator_label5  "f_psar"
#property indicator_type5   DRAW_LINE
#property indicator_color5  clrOrchid
#property indicator_style5  STYLE_DOT
#property indicator_width5  1

//+------------------------------------------------------------------+
//| Inputs                                                            |
//+------------------------------------------------------------------+
input group             "___ Regime timeframe ___"
input ENUM_TIMEFRAMES    InpRegimeTF       = PERIOD_H1;          // Regime timeframe (H1 / H4)
input bool               InpClosedBarOnly  = true;               // Use last CLOSED regime bar (no repaint)
input int                InpRegimeBars     = 2000;               // Regime bars to compute
input int                InpMaxChartBars   = 5000;               // Max chart bars to paint

input group             "___ Slope factor  (w = 0.50) ___"
input int                InpEmaPeriod      = 50;                 // EMA period
input ENUM_APPLIED_PRICE InpEmaPrice       = PRICE_CLOSE;        // EMA applied price
input int                InpSlopeLookback  = 10;                 // Slope lookback (bars)
input double             InpSaturationGain = 3.0;                // tanh saturation gain (g)
input int                InpAtrPeriod      = 14;                 // ATR period (slope normaliser)

input group             "___ Structure factor  (w = 0.30) ___"
input int                InpFractalWing    = 2;                  // Fractal wing (bars each side)
input bool               InpUseChoCh       = true;               // Close-through ChoCh invalidation

input group             "___ PSAR factor  (w = 0.20) ___"
input double             InpSarStep        = 0.02;               // PSAR step
input double             InpSarMax         = 0.20;               // PSAR maximum

input group             "___ Blend + hysteresis latch ___"
input double             InpWeightSlope    = 0.50;               // Weight : slope
input double             InpWeightStruct   = 0.30;               // Weight : structure
input double             InpWeightPsar     = 0.20;               // Weight : PSAR
input double             InpEnterThreshold = 0.40;               // Latch ENTER threshold
input double             InpExitThreshold  = 0.25;               // Latch EXIT threshold

input group             "___ Display ___"
input bool               InpShowPanel      = true;               // Show status panel
input int                InpPanelWindow    = 0;                  // Panel window (0 = main chart)
input bool               InpShowFactors    = false;              // Plot component factors
input string             InpPanelTag       = "A";                // Instance tag (object namespace)
input ENUM_BASE_CORNER   InpPanelCorner    = CORNER_LEFT_UPPER;  // Panel corner
input int                InpPanelX         = 12;                 // Panel X offset (px)
input int                InpPanelY         = 22;                 // Panel Y offset (px)
input int                InpPanelFontSize  = 9;                  // Panel font size

//+------------------------------------------------------------------+
//| Indicator buffers                                                 |
//+------------------------------------------------------------------+
double g_bufState[];       // plot 0 : latched state  (+1 / 0 / -1)
double g_bufStateCol[];    // plot 0 : colour index
double g_bufScore[];       // plot 1 : composite score S
double g_bufScoreCol[];    // plot 1 : colour index
double g_bufSlope[];       // plot 2 : f_slope
double g_bufStruct[];      // plot 3 : f_struct
double g_bufPsar[];        // plot 4 : f_psar

//+------------------------------------------------------------------+
//| Globals                                                           |
//+------------------------------------------------------------------+
int             g_hEMA = INVALID_HANDLE;
int             g_hATR = INVALID_HANDLE;
int             g_hSAR = INVALID_HANDLE;

ENUM_TIMEFRAMES g_regTF;

double          g_wSlope  = 0.50;   // normalised weights
double          g_wStruct = 0.30;
double          g_wPsar   = 0.20;

//--- regime-timeframe series (NON-series indexing: 0 = oldest of the window)
double          g_rScore[];
int             g_rState[];
double          g_rSlope[];
double          g_rStruct[];
double          g_rPsar[];
datetime        g_rTime[];
int             g_rCount   = 0;

int             g_rHave    = 0;     // regime bars currently available
int             g_warmNeed = 0;     // regime bars required before the classifier is live
bool            g_warm     = true;

string          g_prefix   = "";
string          g_lastKey  = "";

//+------------------------------------------------------------------+
//| Helpers                                                           |
//+------------------------------------------------------------------+

//--- tanh, written from exp() so it compiles on every MT5 build ----
double NormTanh(const double x)
  {
   if(x >=  20.0) return( 1.0);
   if(x <= -20.0) return(-1.0);
   const double e2 = MathExp(2.0 * x);
   return((e2 - 1.0) / (e2 + 1.0));
  }

//--- signed, fixed-precision formatter (no printf surprises) -------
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

//--- colour index: +1 -> 0 (bull), 0 -> 1 (range), -1 -> 2 (bear) --
int ColourIndex(const int s)
  {
   if(s > 0) return(0);
   if(s < 0) return(2);
   return(1);
  }

//--- strict fractal tests; bounds guaranteed by the caller ---------
bool IsUpFractal(const double &h[], const int i, const int wing)
  {
   for(int k = 1; k <= wing; k++)
     {
      if(h[i] <= h[i - k]) return(false);
      if(h[i] <= h[i + k]) return(false);
     }
   return(true);
  }

bool IsDnFractal(const double &l[], const int i, const int wing)
  {
   for(int k = 1; k <= wing; k++)
     {
      if(l[i] >= l[i - k]) return(false);
      if(l[i] >= l[i + k]) return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Asymmetric hysteresis latch, cascade variant (Option 2).          |
//|                                                                   |
//| The order of the tests is what makes the 0.25..0.40 band a        |
//| STATE-DEPENDENT dead zone rather than a fixed partition:          |
//|   - from +1, S = +0.30 HOLDS  (still above the exit floor)        |
//|   - from  0, S = +0.30 HOLDS  (has not reached the enter gate)    |
//|   - from -1, S = +0.30 DROPS to 0 (has left the bear hold band)   |
//|                                                                   |
//| A direct trend -> trend flip requires the FULL enter threshold;   |
//| anything short of it decays to ranging first.                     |
//+------------------------------------------------------------------+
int LatchStep(const int prev, const double s)
  {
   const double en = InpEnterThreshold;
   const double ex = InpExitThreshold;

   if(prev > 0)                              // currently latched UPTREND
     {
      if(s <= -en) return(-1);               //   cascade: bull -> bear
      if(s <   ex) return( 0);               //   decay to ranging
      return(+1);                            //   hold
     }

   if(prev < 0)                              // currently latched DOWNTREND
     {
      if(s >=  en) return(+1);               //   cascade: bear -> bull
      if(s >  -ex) return( 0);               //   decay to ranging
      return(-1);                            //   hold
     }

   if(s >=  en) return(+1);                  // currently RANGING
   if(s <= -en) return(-1);
   return(0);                                //   hold
  }

//+------------------------------------------------------------------+
//| Rebuild the whole regime-timeframe series.                        |
//| The latch is path-dependent, so the series is walked strictly     |
//| oldest -> newest and the state is carried forward bar by bar.     |
//+------------------------------------------------------------------+
bool ComputeRegime()
  {
   const int avail = Bars(_Symbol, g_regTF);
   if(avail <= 0)
     {
      g_rHave = 0;
      g_warm  = true;
      return(false);
     }

   const int n = (int)MathMin(InpRegimeBars, avail);
   g_rHave = n;

   g_warmNeed = (int)MathMax(InpEmaPeriod + InpSlopeLookback + 5,
                MathMax(InpAtrPeriod + 5, 6 * InpFractalWing + 10));

   if(n < g_warmNeed)
     {
      g_warm = true;
      return(false);
     }
   g_warm = false;

   double   ema[], atr[], sar[], hi[], lo[], cl[];
   datetime tm[];
   ArraySetAsSeries(ema, false);  ArraySetAsSeries(atr, false);
   ArraySetAsSeries(sar, false);  ArraySetAsSeries(hi,  false);
   ArraySetAsSeries(lo,  false);  ArraySetAsSeries(cl,  false);
   ArraySetAsSeries(tm,  false);

   if(CopyBuffer(g_hEMA, 0, 0, n, ema)       != n) return(false);
   if(CopyBuffer(g_hATR, 0, 0, n, atr)       != n) return(false);
   if(CopyBuffer(g_hSAR, 0, 0, n, sar)       != n) return(false);
   if(CopyHigh (_Symbol, g_regTF, 0, n, hi)  != n) return(false);
   if(CopyLow  (_Symbol, g_regTF, 0, n, lo)  != n) return(false);
   if(CopyClose(_Symbol, g_regTF, 0, n, cl)  != n) return(false);
   if(CopyTime (_Symbol, g_regTF, 0, n, tm)  != n) return(false);

   if(ArrayResize(g_rScore,  n) != n) return(false);
   if(ArrayResize(g_rState,  n) != n) return(false);
   if(ArrayResize(g_rSlope,  n) != n) return(false);
   if(ArrayResize(g_rStruct, n) != n) return(false);
   if(ArrayResize(g_rPsar,   n) != n) return(false);
   if(ArrayResize(g_rTime,   n) != n) return(false);

   const int wing = InpFractalWing;

   int    state = 0;                              // latched regime
   double sh1 = 0.0, sh2 = 0.0;                   // swing highs: sh1 = most recent
   double sl1 = 0.0, sl2 = 0.0;                   // swing lows : sl1 = most recent
   int    shC = 0, slC = 0;                       // confirmed swing counts
   int    sdir = 0;                               // structure direction (persists)

   for(int j = 0; j < n; j++)
     {
      //--------------------------------------------------------------
      // 1. STRUCTURE FACTOR  (weight 0.30)
      //    A fractal at bar f is only KNOWN at bar f + wing, so it is
      //    consumed at bar j = f + wing. No look-ahead.
      //--------------------------------------------------------------
      const int f = j - wing;
      if(f - wing >= 0)
        {
         bool nf = false;
         if(IsUpFractal(hi, f, wing)) { sh2 = sh1; sh1 = hi[f]; shC++; nf = true; }
         if(IsDnFractal(lo, f, wing)) { sl2 = sl1; sl1 = lo[f]; slC++; nf = true; }

         // The structure read is only RE-DERIVED when a new fractal
         // prints. Between fractals it persists (including a 0 left
         // behind by a ChoCh invalidation).
         if(nf && shC >= 2 && slC >= 2)
           {
            const bool hh = (sh1 > sh2);
            const bool hl = (sl1 > sl2);
            const bool lh = (sh1 < sh2);
            const bool ll = (sl1 < sl2);

            if(hh && hl)      sdir = +1;          // HH + HL -> bullish structure
            else if(lh && ll) sdir = -1;          // LH + LL -> bearish structure
            else              sdir =  0;          // ABSTAIN OVER INVENT
           }
        }

      // ChoCh: a CONFIRMED CLOSE through the protected swing kills the
      // structure read. It falls back to 0 (neutral), not to the
      // opposite sign - the fractals must earn the new direction.
      if(InpUseChoCh && shC >= 1 && slC >= 1)
        {
         if(sdir == +1 && cl[j] < sl1) sdir = 0;  // closed through the higher low
         if(sdir == -1 && cl[j] > sh1) sdir = 0;  // closed through the lower high
        }

      const double fStruct = (double)sdir;

      //--------------------------------------------------------------
      // 2. SLOPE FACTOR  (weight 0.50)
      //    EMA slope in price units per bar, made dimensionless by ATR,
      //    then squashed through tanh with the saturation gain.
      //--------------------------------------------------------------
      double fSlope = 0.0;
      if(j >= InpSlopeLookback && atr[j] > 0.0)
        {
         const double slope = (ema[j] - ema[j - InpSlopeLookback]) / (double)InpSlopeLookback;
         fSlope = NormTanh(InpSaturationGain * slope / atr[j]);
        }

      //--------------------------------------------------------------
      // 3. PSAR FACTOR  (weight 0.20) - binary, no neutral state.
      //--------------------------------------------------------------
      const double fPsar = (cl[j] > sar[j]) ? 1.0 : -1.0;

      //--------------------------------------------------------------
      // 4. BLEND + LATCH
      //--------------------------------------------------------------
      const double S = g_wSlope * fSlope + g_wStruct * fStruct + g_wPsar * fPsar;
      state = LatchStep(state, S);

      g_rSlope[j]  = fSlope;
      g_rStruct[j] = fStruct;
      g_rPsar[j]   = fPsar;
      g_rScore[j]  = S;
      g_rState[j]  = state;
      g_rTime[j]   = tm[j];
     }

   g_rCount = n;
   return(true);
  }

//+------------------------------------------------------------------+
//| Status panel (OBJ_LABEL, per NFR - not Comment())                 |
//+------------------------------------------------------------------+
void PanelRow(const string key, const int y, const string txt,
              const color clr, const int fsize)
  {
   const string nm = g_prefix + key;

   if(ObjectFind(0, nm) < 0)
     {
      if(!ObjectCreate(0, nm, OBJ_LABEL, InpPanelWindow, 0, 0)) return;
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

void DrawPanel()
  {
   if(!InpShowPanel) return;

   bool     ready = (!g_warm && g_rCount >= 2);
   int      st = 0, stF = 0;
   double   S = 0.0, SF = 0.0, fs = 0.0, fk = 0.0, fp = 0.0;
   datetime bt = 0;

   if(ready)
     {
      const int k = g_rCount - 1 - (InpClosedBarOnly ? 1 : 0);
      if(k < 0)
         ready = false;
      else
        {
         st  = g_rState[k];  S  = g_rScore[k];
         fs  = g_rSlope[k];  fk = g_rStruct[k];  fp = g_rPsar[k];
         bt  = g_rTime[k];
         stF = g_rState[g_rCount - 1];
         SF  = g_rScore[g_rCount - 1];
        }
     }

   //--- event-driven: only repaint when something the user sees changed
   const string key = ready
      ? IntegerToString(st) + "|" + DoubleToString(S, 4) + "|" +
        IntegerToString(stF) + "|" + DoubleToString(SF, 4) + "|" +
        IntegerToString((int)bt)
      : "W|" + IntegerToString(g_rHave) + "|" + IntegerToString(g_warmNeed);

   if(key == g_lastKey) return;
   g_lastKey = key;

   const int fsz = InpPanelFontSize;
   const int dy  = fsz + 7;
   int       y   = InpPanelY;

   PanelRow("r0", y, "tree599 v5.1  |  REGIME CLASSIFIER", clrWhite, fsz + 1);
   y += dy + 3;

   if(!ready)
     {
      PanelRow("r1", y, "WARMING UP   " + IntegerToString(g_rHave) + " / " +
                        IntegerToString(g_warmNeed) + " " + TfToStr(g_regTF) + " bars",
               clrOrange, fsz);
      y += dy;
      PanelRow("r2", y, "", clrGray, fsz);  y += dy;
      PanelRow("r3", y, "", clrGray, fsz);  y += dy;
      PanelRow("r4", y, "", clrGray, fsz);  y += dy;
      PanelRow("r5", y, "", clrGray, fsz);  y += dy;
      PanelRow("r6", y, "", clrGray, fsz);  y += dy;
      PanelRow("r7", y, "", clrGray, fsz);  y += dy;
      PanelRow("r8", y, "", clrGray, fsz);
      ChartRedraw(0);
      return;
     }

   const color  cs    = (st > 0 ? clrLimeGreen : (st < 0 ? clrCrimson : clrSilver));
   const string sname = (st > 0 ? "UPTREND"    : (st < 0 ? "DOWNTREND" : "RANGING"));
   const string fname = (stF > 0 ? "UPTREND"   : (stF < 0 ? "DOWNTREND" : "RANGING"));
   const string mode  = InpClosedBarOnly ? "CLOSED-BAR (no repaint)" : "LIVE (repaints intrabar)";

   PanelRow("r1", y, "TF " + TfToStr(g_regTF) + "   " + mode, clrLightSteelBlue, fsz);
   y += dy;

   PanelRow("r2", y, "REGIME  " + sname, cs, fsz + 3);
   y += dy + 5;

   PanelRow("r3", y, "Score S " + F(S, 3) + "    enter " + F(InpEnterThreshold, 2) +
                     " / exit " + F(InpExitThreshold, 2), clrGainsboro, fsz);
   y += dy;

   PanelRow("r4", y, "  slope  " + F(fs, 3) + "  x " + DoubleToString(g_wSlope, 2) +
                     " = " + F(fs * g_wSlope, 3), clrDodgerBlue, fsz);
   y += dy;

   PanelRow("r5", y, "  struct " + F(fk, 3) + "  x " + DoubleToString(g_wStruct, 2) +
                     " = " + F(fk * g_wStruct, 3), clrGold, fsz);
   y += dy;

   PanelRow("r6", y, "  psar   " + F(fp, 3) + "  x " + DoubleToString(g_wPsar, 2) +
                     " = " + F(fp * g_wPsar, 3), clrOrchid, fsz);
   y += dy;

   PanelRow("r7", y, "Forming bar   S " + F(SF, 3) + " -> " + fname, clrDarkGray, fsz);
   y += dy;

   PanelRow("r8", y, "Latched at    " + TimeToString(bt, TIME_DATE | TIME_MINUTES),
            clrDarkGray, fsz);

   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
  {
   //--- parameter guards -------------------------------------------
   if(InpFractalWing < 1)
     { Print("tree599: FractalWing must be >= 1");                       return(INIT_PARAMETERS_INCORRECT); }
   if(InpEmaPeriod < 2 || InpAtrPeriod < 2)
     { Print("tree599: EMA and ATR periods must be >= 2");               return(INIT_PARAMETERS_INCORRECT); }
   if(InpSlopeLookback < 1)
     { Print("tree599: SlopeLookback must be >= 1");                     return(INIT_PARAMETERS_INCORRECT); }
   if(InpSaturationGain <= 0.0)
     { Print("tree599: SaturationGain must be > 0");                     return(INIT_PARAMETERS_INCORRECT); }
   if(InpExitThreshold < 0.0 || InpEnterThreshold <= InpExitThreshold)
     { Print("tree599: ENTER threshold must exceed EXIT threshold");     return(INIT_PARAMETERS_INCORRECT); }
   if(InpEnterThreshold <= 0.0 || InpEnterThreshold >= 1.0)
     { Print("tree599: ENTER threshold must lie strictly in (0, 1)");    return(INIT_PARAMETERS_INCORRECT); }
   if(InpRegimeBars < 100)
     { Print("tree599: RegimeBars must be >= 100");                      return(INIT_PARAMETERS_INCORRECT); }

   //--- weights are normalised so the +/-0.40 / +/-0.25 thresholds
   //--- keep their meaning even if the user re-weights the blend.
   const double wsum = InpWeightSlope + InpWeightStruct + InpWeightPsar;
   if(wsum <= 0.0)
     { Print("tree599: weights must sum to > 0");                        return(INIT_PARAMETERS_INCORRECT); }

   g_wSlope  = InpWeightSlope  / wsum;
   g_wStruct = InpWeightStruct / wsum;
   g_wPsar   = InpWeightPsar   / wsum;

   g_regTF = (InpRegimeTF == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpRegimeTF;

   if(PeriodSeconds(g_regTF) < PeriodSeconds(_Period))
      Print("tree599: WARNING - regime timeframe is below the chart timeframe. ",
            "This monitor is designed for chart TF <= regime TF.");

   PrintFormat("tree599 regime monitor | TF %s | weights slope %.3f struct %.3f psar %.3f | enter %.2f exit %.2f",
               TfToStr(g_regTF), g_wSlope, g_wStruct, g_wPsar,
               InpEnterThreshold, InpExitThreshold);

   //--- indicator handles on the REGIME timeframe -------------------
   g_hEMA = iMA (_Symbol, g_regTF, InpEmaPeriod, 0, MODE_EMA, InpEmaPrice);
   g_hATR = iATR(_Symbol, g_regTF, InpAtrPeriod);
   g_hSAR = iSAR(_Symbol, g_regTF, InpSarStep, InpSarMax);

   if(g_hEMA == INVALID_HANDLE || g_hATR == INVALID_HANDLE || g_hSAR == INVALID_HANDLE)
     { Print("tree599: failed to create indicator handles");             return(INIT_FAILED); }

   //--- buffers -----------------------------------------------------
   SetIndexBuffer(0, g_bufState,    INDICATOR_DATA);
   SetIndexBuffer(1, g_bufStateCol, INDICATOR_COLOR_INDEX);
   SetIndexBuffer(2, g_bufScore,    INDICATOR_DATA);
   SetIndexBuffer(3, g_bufScoreCol, INDICATOR_COLOR_INDEX);
   SetIndexBuffer(4, g_bufSlope,    INDICATOR_DATA);
   SetIndexBuffer(5, g_bufStruct,   INDICATOR_DATA);
   SetIndexBuffer(6, g_bufPsar,     INDICATOR_DATA);

   for(int p = 0; p < 5; p++)
      PlotIndexSetDouble(p, PLOT_EMPTY_VALUE, EMPTY_VALUE);

   if(!InpShowFactors)
     {
      PlotIndexSetInteger(2, PLOT_DRAW_TYPE, DRAW_NONE);
      PlotIndexSetInteger(3, PLOT_DRAW_TYPE, DRAW_NONE);
      PlotIndexSetInteger(4, PLOT_DRAW_TYPE, DRAW_NONE);
     }

   //--- level lines follow the configured thresholds -----------------
   IndicatorSetInteger(INDICATOR_LEVELS, 5);
   IndicatorSetDouble (INDICATOR_LEVELVALUE, 0,  InpEnterThreshold);
   IndicatorSetDouble (INDICATOR_LEVELVALUE, 1,  InpExitThreshold);
   IndicatorSetDouble (INDICATOR_LEVELVALUE, 2,  0.0);
   IndicatorSetDouble (INDICATOR_LEVELVALUE, 3, -InpExitThreshold);
   IndicatorSetDouble (INDICATOR_LEVELVALUE, 4, -InpEnterThreshold);
   for(int L = 0; L < 5; L++)
     {
      IndicatorSetInteger(INDICATOR_LEVELCOLOR, L, clrSlateGray);
      IndicatorSetInteger(INDICATOR_LEVELSTYLE, L, STYLE_DOT);
     }

   IndicatorSetInteger(INDICATOR_DIGITS, 3);
   IndicatorSetString (INDICATOR_SHORTNAME, "tree599 Regime (" + TfToStr(g_regTF) + ")");

   g_prefix  = "tree599_rgm_" + InpPanelTag + "_";
   g_lastKey = "";
   g_rCount  = 0;

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, g_prefix);

   if(g_hEMA != INVALID_HANDLE) IndicatorRelease(g_hEMA);
   if(g_hATR != INVALID_HANDLE) IndicatorRelease(g_hATR);
   if(g_hSAR != INVALID_HANDLE) IndicatorRelease(g_hSAR);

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
   if(rates_total < 10) return(0);

   ArraySetAsSeries(time, false);   // index 0 = oldest, matching the buffers

   //--- rebuild the regime series (cheap: a few thousand bars of arithmetic)
   if(!ComputeRegime())
     {
      DrawPanel();                  // shows WARMING UP with a live bar count
      return(prev_calculated);
     }

   //--- decide which chart bars need repainting ----------------------
   const int firstBar = (int)MathMax(0, rates_total - InpMaxChartBars);
   int limit;

   if(prev_calculated <= 0)
     {
      ArrayInitialize(g_bufState,    EMPTY_VALUE);
      ArrayInitialize(g_bufStateCol, 1);
      ArrayInitialize(g_bufScore,    EMPTY_VALUE);
      ArrayInitialize(g_bufScoreCol, 1);
      ArrayInitialize(g_bufSlope,    EMPTY_VALUE);
      ArrayInitialize(g_bufStruct,   EMPTY_VALUE);
      ArrayInitialize(g_bufPsar,     EMPTY_VALUE);
      limit = firstBar;
     }
   else
      limit = (int)MathMax(firstBar, prev_calculated - 1);

   //--- in LIVE mode the forming regime bar moves, so every chart bar
   //--- sitting inside it has to be refreshed, not just the last one.
   if(!InpClosedBarOnly && g_rCount > 0)
     {
      const datetime regOpen = g_rTime[g_rCount - 1];
      int back = limit;
      while(back > firstBar && time[back - 1] >= regOpen) back--;
      limit = back;
     }

   //--- map each chart bar onto its regime bar ------------------------
   for(int i = limit; i < rates_total; i++)
     {
      const int sh = iBarShift(_Symbol, g_regTF, time[i], false);
      const int k  = (sh >= 0)
                     ? (g_rCount - 1 - sh - (InpClosedBarOnly ? 1 : 0))
                     : -1;

      if(k < 0 || k >= g_rCount)
        {
         g_bufState[i]    = EMPTY_VALUE;  g_bufStateCol[i] = 1;
         g_bufScore[i]    = EMPTY_VALUE;  g_bufScoreCol[i] = 1;
         g_bufSlope[i]    = EMPTY_VALUE;
         g_bufStruct[i]   = EMPTY_VALUE;
         g_bufPsar[i]     = EMPTY_VALUE;
         continue;
        }

      const double ci = (double)ColourIndex(g_rState[k]);

      g_bufState[i]    = (double)g_rState[k];
      g_bufStateCol[i] = ci;
      g_bufScore[i]    = g_rScore[k];
      g_bufScoreCol[i] = ci;
      g_bufSlope[i]    = g_rSlope[k];
      g_bufStruct[i]   = g_rStruct[k];
      g_bufPsar[i]     = g_rPsar[k];
     }

   DrawPanel();

   return(rates_total);
  }
//+------------------------------------------------------------------+
