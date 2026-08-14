//+------------------------------------------------------------------+
//|                                             tree599_MSAdapter.mqh |
//|                                                                   |
//|   tree599 v5.2 - MARKET STRUCTURE ADAPTER  (NFR-13a)              |
//|                                                                   |
//|   Replaces tree599_Structure.mqh.  The 2/2 fractal detector, the  |
//|   change-of-character state machine and the swing store are all   |
//|   RETIRED (ALG schedule of retirements i, ii, iii).  What remains |
//|   is handles and accessors and nothing else.                      |
//|                                                                   |
//|   One instance per configured timeframe.  Two exist system-wide   |
//|   (NFR-9c): the regime classifier reads the regime-timeframe      |
//|   instance's bias as a weighted factor (ALG-9c); the entry,       |
//|   pyramid and trailing layers read the entry-timeframe instance's |
//|   levels, bias and break events (ALG-11, 12, 14, 15, 16).         |
//|                                                                   |
//|   ---------------------------------------------------------------|
//|   NON-INTERFERENCE CONTRACT  (BLD B2b)                            |
//|                                                                   |
//|   Poll() is the ONLY mutator in this class.  Every other public   |
//|   method is a pure snapshot read of state Poll() already          |
//|   established, is declared const, and may be called any number of |
//|   times by anything - including the instrumentation - with no     |
//|   effect on what the trading logic subsequently sees.             |
//|                                                                   |
//|   This matters most for break events.  The engine ACCUMULATES its |
//|   break bits within a bar (cur | bit), so an edge has to be found |
//|   by differencing the mask against what was already seen.  A      |
//|   read-and-clear accessor is the obvious way to do that and is    |
//|   precisely the hazard B2b describes: a logging read would        |
//|   swallow an event and change the trade sequence while looking    |
//|   inert.  The difference is therefore taken once, inside Poll(),  |
//|   and NewBreakBits() merely reports the result.                   |
//|                                                                   |
//|   Level consumption itself is NOT a hazard at this boundary.  It  |
//|   happens inside the indicator, on a price touch, in ApplyBreak() |
//|   (MS-8d).  CopyBuffer cannot consume anything.                   |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_MSADAPTER_MQH
#define TREE599_MSADAPTER_MQH

#include "tree599_Defs.mqh"

//--- The adapter marshals MsParams straight into iCustom, so it is the
//--- module most exposed to a stale Defs: a mismatch changes argument
//--- TYPES silently while compiling cleanly.  Pin the header set.
#ifndef T599_BUILD
   #define T599_BUILD 0
#endif
#define T599_MSADAPTER_NEEDS_BUILD 20260721

//+------------------------------------------------------------------+
class CMSAdapter
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   long              m_magic;
   string            m_role;           // "regime" / "entry", for the journal
   MsParams          m_p;
   int               m_h;              // the iCustom handle (NFR-9b, created once)

   //--- snapshot.  Written by Poll() and by nothing else.
   bool              m_readable;       // NFR-1e / NFR-14b
   int               m_biasLive;       // buffer 2 at shift 0  (intrabar)
   int               m_biasClosed;     // buffer 2 at shift 1  (MS-11a, final)
   double            m_protHi;         // 0.0 when no level of that type is active
   double            m_protLo;
   double            m_swHi;           // last CONFIRMED swing, survives consumption
   double            m_swLo;
   int               m_swHiAge;        // bars from bar 1 back to the extreme
   int               m_swLoAge;
   int               m_hiCount;        // confirmed swing highs seen in the window
   int               m_loCount;
   bool              m_warm;           // NFR-7b : two highs AND two lows

   //--- break-event edge detection
   datetime          m_maskBar;        // the bar the accumulated mask belongs to
   int               m_maskSeen;       // bits already reported
   int               m_newBits;        // bits that appeared on the latest Poll()

   datetime          m_lastScan;       // newest closed bar folded into the swing state
   bool              m_seeded;

   bool              CopySeries(const int buf, const int start,
                                const int count, double &out[]) const;
   double            ReadOne(const int buf, const int shift) const;
   void              DeepScan(void);
   void              FoldBar(const int shift);
   void              ReadSnapshot(void);

public:
                     CMSAdapter(void);

   bool              Init(const string sym, const ENUM_TIMEFRAMES tf, const long magic,
                          const string role, const MsParams &p);
   void              Release(void);
   bool              HandleOK(void) const { return(m_h != INVALID_HANDLE); }
   int               Calculated(void) const;

   //--- THE ONLY MUTATOR (BLD B2b).  Called from the EA's tick layer.
   bool              Poll(void);

   //--- pure snapshot reads --------------------------------------------
   bool              Readable(void)     const { return(m_readable);   }
   bool              IsWarm(void)       const { return(m_warm);       }
   int               HighCount(void)    const { return(m_hiCount);    }
   int               LowCount(void)     const { return(m_loCount);    }

   int               Bias(void)         const { return(m_biasLive);   }   // ALG-14d, intrabar
   int               BiasClosed(void)   const { return(m_biasClosed); }   // ALG-10b routing

   bool              ProtectedHigh(double &px) const;                     // ALG-11a
   bool              ProtectedLow(double &px)  const;
   bool              SwingHigh(double &px)     const;                     // ALG-16c
   bool              SwingLow(double &px)      const;
   int               SwingHighAge(void) const { return(m_swHiAge);    }
   int               SwingLowAge(void)  const { return(m_swLoAge);    }

   int               NewBreakBits(void) const { return(m_newBits);    }
   bool              NewBosBull(void)   const { return((m_newBits & T599_BREV_BOS_BULL)   != 0); }
   bool              NewBosBear(void)   const { return((m_newBits & T599_BREV_BOS_BEAR)   != 0); }
   bool              NewChochBull(void) const { return((m_newBits & T599_BREV_CHOCH_BULL) != 0); }
   bool              NewChochBear(void) const { return((m_newBits & T599_BREV_CHOCH_BEAR) != 0); }
   bool              NewChochAgainst(const int dir) const;

   //--- NFR-1d : bulk bias read for the deterministic regime replay.
   //--- Side-effect free: it touches no member of this class.
   bool              CopyBias(const int depth, double &out[]) const;
   int               BiasAt(const int shift) const;

   ENUM_TIMEFRAMES   Timeframe(void) const { return(m_tf);   }
   string            Role(void)      const { return(m_role); }
  };

//+------------------------------------------------------------------+
CMSAdapter::CMSAdapter(void)
  {
   m_symbol    = "";
   m_tf        = PERIOD_CURRENT;
   m_magic     = 0;
   m_role      = "";
   m_h         = INVALID_HANDLE;
   m_readable  = false;
   m_biasLive  = T599_NEUTRAL;
   m_biasClosed= T599_NEUTRAL;
   m_protHi    = 0.0;
   m_protLo    = 0.0;
   m_swHi      = 0.0;
   m_swLo      = 0.0;
   m_swHiAge   = -1;
   m_swLoAge   = -1;
   m_hiCount   = 0;
   m_loCount   = 0;
   m_warm      = false;
   m_maskBar   = 0;
   m_maskSeen  = 0;
   m_newBits   = 0;
   m_lastScan  = 0;
   m_seeded    = false;
  }

//+------------------------------------------------------------------+
//| NFR-9b / NFR-14b : the handle is created ONCE, here, and failure  |
//| is fatal to initialisation.  Silent degradation to a two-factor   |
//| regime is prohibited, so this function never returns a usable     |
//| object with a dead handle.                                        |
//|                                                                   |
//| Every one of the engine's 29 inputs is passed explicitly.  Two    |
//| reasons: the defaults of a separately compiled indicator are not  |
//| this EA's to assume (NFR-14d), and every display toggle must be   |
//| forced OFF.  An iCustom instance executes the indicator's full    |
//| body, ObjectCreate calls included, so leaving the visuals on      |
//| would have two engine instances drawing swing markers and a       |
//| status panel over the EA's own panel on the host chart.           |
//+------------------------------------------------------------------+
bool CMSAdapter::Init(const string sym, const ENUM_TIMEFRAMES tf, const long magic,
                      const string role, const MsParams &p)
  {
   m_symbol = sym;
   m_tf     = tf;
   m_magic  = magic;
   m_role   = role;
   m_p      = p;

   //--- mixed module set: refuse rather than marshal the wrong types
   if(T599_BUILD < T599_MSADAPTER_NEEDS_BUILD)
     {
      T599_Log(m_magic, "NFR-14d", "INIT FAILED: mixed module set. This adapter needs " +
               "tree599_Defs.mqh build " + IntegerToString(T599_MSADAPTER_NEEDS_BUILD) +
               " or later, but it compiled against build " + IntegerToString(T599_BUILD) +
               ". Copy the WHOLE Include folder across, not individual files - a stale Defs " +
               "changes the iCustom argument types while still compiling cleanly.");
      return(false);
     }

   const string tag = "EA" + IntegerToString(magic) + "_" + role;

   //+------------------------------------------------------------------+
   //| THIRTY-THREE ARGUMENTS FOR TWENTY-NINE INPUTS.                    |
   //|                                                                   |
   //| The engine declares 29 inputs and four 'input group' separators.  |
   //| MetaTrader counts a group as a PARAMETER POSITION, so the table    |
   //| iCustom matches against is 33 slots wide, not 29.  Sending 29      |
   //| arguments shifts every value by the number of groups declared      |
   //| before it and the handle is refused with error 4002, before the    |
   //| engine's own OnInit ever runs.                                     |
   //|                                                                   |
   //| This was established empirically, not assumed.  Sending ten        |
   //| arguments put STO_LOWHIGH - which is 0 - onto InpSlowing and drew  |
   //| the engine's own "slowing must be >= 1" refusal: a displacement of |
   //| exactly four positions.  The 33-argument form below then bound and |
   //| echoed back the oscillator, L_boot and window values it was given. |
   //| tree599_MSHandshake.mq5 reproduces the whole experiment.           |
   //|                                                                   |
   //| CONSEQUENCE FOR MAINTENANCE (NFR-14c/14d): this layout is pinned   |
   //| to engine 1.0.  Adding, removing or REORDERING an input in the     |
   //| engine breaks this call - and so does adding or removing an        |
   //| 'input group', which changes nothing about the engine's behaviour  |
   //| and everything about its parameter table.  Re-run the handshake    |
   //| script after any edit to the engine's input block.                 |
   //|                                                                   |
   //| Types are written as the engine declares them.  color and          |
   //| ENUM_BASE_CORNER are distinct MQL5 types, not aliases for int, and |
   //| iCustom marshals by the STATIC type at the call site.  InpOscType  |
   //| is passed as an int because its ENUM_MS_OSC is declared inside the |
   //| indicator and cannot be named out here; that is the form the       |
   //| handshake verified.                                                |
   //+------------------------------------------------------------------+
   ResetLastError();
   m_h = iCustom(m_symbol, m_tf, m_p.indicator,
                 "",                          //  1 [group] Oscillator
                 (int)m_p.oscType,            //  2 InpOscType        ENUM_MS_OSC -> int
                 m_p.kLength,                 //  3 InpKLength        int
                 m_p.dLength,                 //  4 InpDLength        int
                 m_p.slowing,                 //  5 InpSlowing        int
                 m_p.stoPrice,                //  6 InpStoPrice       ENUM_STO_PRICE
                 m_p.rsiLength,               //  7 InpRsiLength      int
                 m_p.rsiPrice,                //  8 InpRsiPrice       ENUM_APPLIED_PRICE
                 "",                          //  9 [group] Swing detection
                 m_p.bootLookback,            // 10 InpBootLookback   int
                 m_p.historyBars,             // 11 InpHistoryBars    int
                 "",                          // 12 [group] Same-bar double break
                 m_p.useRealTicks,            // 13 InpUseRealTicks   bool   (MS-9b)
                 false,                       // 14 InpLogEvents      bool   - the EA logs its own
                 "",                          // 15 [group] Display
                 false,                       // 16 InpShowLevels     bool   - visuals OFF
                 false,                       // 17 InpShowSwings     bool
                 false,                       // 18 InpShowLabels     bool
                 false,                       // 19 InpShowBreaks     bool
                 false,                       // 20 InpShowPanel      bool
                 clrCrimson,                  // 21 InpColSwingHigh   color  - inert, nothing draws
                 clrLimeGreen,                // 22 InpColSwingLow    color
                 clrIndianRed,                // 23 InpColLevelHigh   color
                 clrMediumSeaGreen,           // 24 InpColLevelLow    color
                 clrDodgerBlue,               // 25 InpColBOS         color
                 clrOrange,                   // 26 InpColCHOCH       color
                 10,                          // 27 InpMaxMarkers     int    - engine minimum
                 8,                           // 28 InpMarkerFont     int
                 tag,                         // 29 InpObjTag         string - namespaced per instance
                 CORNER_LEFT_UPPER,           // 30 InpPanelCorner    ENUM_BASE_CORNER
                 12,                          // 31 InpPanelX         int
                 22,                          // 32 InpPanelY         int
                 9);                          // 33 InpPanelFontSize  int

   if(m_h == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-14b",
               "INIT FAILED: could not create the market structure engine handle for the " +
               m_role + " timeframe (error " + IntegerToString(GetLastError()) +
               "). Indicator searched: MQL5\\Indicators\\" + m_p.indicator + ".ex5 on " +
               m_symbol + " " + StringSubstr(EnumToString(m_tf), 7) +
               ". The engine is a pinned deployment dependency (NFR-14a) and degrading to a " +
               "two-factor regime is prohibited.");

      T599_Log(m_magic, "NFR-14d",
               "This call sends 33 arguments: 29 declared inputs plus the 4 'input group' " +
               "slots MetaTrader counts as parameter positions. If the engine's input block " +
               "has been edited - including adding or removing a group - that count is stale. " +
               "Run tree599_MSHandshake.mq5 on a chart; it will name the form that binds.");

      return(false);
     }

   //--- NFR-14b : a handle is not proof of health.  An indicator whose
   //--- OnInit refused still hands back a handle, and only reports the
   //--- refusal through BarsCalculated staying at zero - which is how
   //--- the shifted-parameter case presented before it was diagnosed.
   //--- The warm-up gate would eventually catch it, but by then the
   //--- cause is several layers away from the message.
   if(BarsCalculated(m_h) <= 0)
      T599_Log(m_magic, "NFR-14b", "market structure engine (" + m_role +
               ") returned a handle but has calculated no bars yet. If this persists past " +
               "warm-up, the engine's own OnInit refused the parameters - look for a " +
               "'tree599 MS:' line in the Experts log naming the offending one.");

   return(true);
  }

//+------------------------------------------------------------------+
void CMSAdapter::Release(void)
  {
   if(m_h != INVALID_HANDLE) { IndicatorRelease(m_h); m_h = INVALID_HANDLE; }
   m_readable = false;
  }

//+------------------------------------------------------------------+
int CMSAdapter::Calculated(void) const
  {
   if(m_h == INVALID_HANDLE) return(0);
   const int n = BarsCalculated(m_h);
   return(n < 0 ? 0 : n);
  }

//+------------------------------------------------------------------+
bool CMSAdapter::CopySeries(const int buf, const int start,
                            const int count, double &out[]) const
  {
   if(m_h == INVALID_HANDLE || count <= 0) return(false);
   ArraySetAsSeries(out, true);                 // index == shift, one rule everywhere
   return(CopyBuffer(m_h, buf, start, count, out) == count);
  }

//+------------------------------------------------------------------+
double CMSAdapter::ReadOne(const int buf, const int shift) const
  {
   double b[];
   if(!CopySeries(buf, shift, 1, b)) return(EMPTY_VALUE);
   return(b[0]);
  }

//+------------------------------------------------------------------+
//| NFR-1d : the replay path.  The bias is no longer recomputed in    |
//| process, it is READ, so the determinism guarantee for this factor |
//| is inherited from the engine rather than reproduced here.         |
//+------------------------------------------------------------------+
bool CMSAdapter::CopyBias(const int depth, double &out[]) const
  {
   return(CopySeries(T599_MSBUF_BIAS, 0, depth, out));
  }

//+------------------------------------------------------------------+
int CMSAdapter::BiasAt(const int shift) const
  {
   const double v = ReadOne(T599_MSBUF_BIAS, shift);
   if(!T599_IsSet(v)) return(T599_NEUTRAL);     // NFR-1e : never a direction
   return((int)MathRound(v));
  }

//+------------------------------------------------------------------+
bool CMSAdapter::ProtectedHigh(double &px) const
  {
   px = m_protHi;
   return(m_protHi > 0.0);
  }

bool CMSAdapter::ProtectedLow(double &px) const
  {
   px = m_protLo;
   return(m_protLo > 0.0);
  }

bool CMSAdapter::SwingHigh(double &px) const
  {
   px = m_swHi;
   return(m_swHi > 0.0);
  }

bool CMSAdapter::SwingLow(double &px) const
  {
   px = m_swLo;
   return(m_swLo > 0.0);
  }

//+------------------------------------------------------------------+
//| ALG-14d : the switch-back.  A Change of Character published       |
//| AGAINST the prevailing bias is what stands trend routing down.    |
//| A bullish CHOCH opposes a bearish position; a bearish CHOCH       |
//| opposes a bullish one.                                            |
//+------------------------------------------------------------------+
bool CMSAdapter::NewChochAgainst(const int dir) const
  {
   if(dir > 0) return(NewChochBear());
   if(dir < 0) return(NewChochBull());
   return(false);
  }

//+------------------------------------------------------------------+
//| Deep scan of the engine window (ruling 6: the scan depth is the   |
//| engine's own InpHistoryBars, so the adapter counts over exactly   |
//| the history the engine itself walked).                            |
//|                                                                   |
//| Two results come out of one backward pass:                        |
//|                                                                   |
//|   1. NFR-7b warmth.  The engine publishes no warmth flag and no   |
//|      swing counts, and a cold engine's bias of 0 is arithmetically|
//|      indistinguishable from a genuine reading of indecision.  The |
//|      counts are therefore derived by counting swing events in     |
//|      buffer 3: high types {HH, LH, FIRST_H}, low types {HL, LL,   |
//|      FIRST_L}.  Two of each is the MS-7b condition under which    |
//|      the engine is permitted to publish a non-zero bias.          |
//|                                                                   |
//|   2. ALG-16c swing recovery.  The newest event of each type gives |
//|      a confirming bar; buffer 4 gives the bars back from there to |
//|      the extreme; the price is that bar's high or low.  This is   |
//|      the route to a CONFIRMED swing whose protected level has     |
//|      since been consumed - which is exactly the case the          |
//|      structure trail meets after a Change of Character, while the |
//|      position it is trailing is still open.                       |
//|                                                                   |
//| Run once at initialisation.  Thereafter FoldBar() keeps both      |
//| results current incrementally, one closed bar at a time, so no    |
//| deep scan is ever repeated on the tester's hot path.              |
//+------------------------------------------------------------------+
void CMSAdapter::DeepScan(void)
  {
   m_hiCount  = 0;
   m_loCount  = 0;
   m_swHi     = 0.0;
   m_swLo     = 0.0;
   m_swHiAge  = -1;
   m_swLoAge  = -1;
   m_warm     = false;

   int depth = m_p.historyBars;
   const int have = Calculated();
   if(have <= 2) return;
   if(depth > have - 1) depth = have - 1;
   if(depth < 2) return;

   double ev[], ag[];
   if(!CopySeries(T599_MSBUF_SWEVENT, 1, depth, ev)) return;
   if(!CopySeries(T599_MSBUF_SWAGE,   1, depth, ag)) return;

   //--- index i corresponds to shift i+1, newest first
   for(int i = 0; i < depth; i++)
     {
      if(!T599_IsSet(ev[i])) continue;
      const int code = (int)MathRound(ev[i]);
      if(code == T599_SWEV_NONE) continue;

      const bool isHigh = (code == T599_SWEV_HH || code == T599_SWEV_LH ||
                           code == T599_SWEV_FIRST_H);
      const bool isLow  = (code == T599_SWEV_HL || code == T599_SWEV_LL ||
                           code == T599_SWEV_FIRST_L);
      if(!isHigh && !isLow) continue;

      const int confirmShift = i + 1;
      const int age = T599_IsSet(ag[i]) ? (int)MathRound(ag[i]) : 0;
      const int extreme = confirmShift + (age < 0 ? 0 : age);

      if(isHigh)
        {
         m_hiCount++;
         if(m_swHi <= 0.0)
           {
            const double px = iHigh(m_symbol, m_tf, extreme);
            if(px > 0.0) { m_swHi = px; m_swHiAge = extreme; }
           }
        }
      else
        {
         m_loCount++;
         if(m_swLo <= 0.0)
           {
            const double px = iLow(m_symbol, m_tf, extreme);
            if(px > 0.0) { m_swLo = px; m_swLoAge = extreme; }
           }
        }

      if(m_hiCount >= 2 && m_loCount >= 2 && m_swHi > 0.0 && m_swLo > 0.0) break;
     }

   m_warm   = (m_hiCount >= 2 && m_loCount >= 2);
   m_seeded = true;

   //--- DeepScan has just covered every closed bar through shift 1, so
   //--- it must also claim the fold cursor.  If the seed is delayed
   //--- (short engine history at the first poll) the cursor would
   //--- otherwise still point at an older bar, and the incremental
   //--- fold would re-count swings this scan already counted.
   m_lastScan = iTime(m_symbol, m_tf, 1);
  }

//+------------------------------------------------------------------+
//| Fold one newly closed bar into the swing state.  The counts only  |
//| ever grow, so warmth once earned is never withdrawn - which is    |
//| correct: the engine cannot un-confirm a swing (MS-11a).           |
//+------------------------------------------------------------------+
void CMSAdapter::FoldBar(const int shift)
  {
   const double e = ReadOne(T599_MSBUF_SWEVENT, shift);
   if(!T599_IsSet(e)) return;

   const int code = (int)MathRound(e);
   if(code == T599_SWEV_NONE) return;

   const bool isHigh = (code == T599_SWEV_HH || code == T599_SWEV_LH ||
                        code == T599_SWEV_FIRST_H);
   const bool isLow  = (code == T599_SWEV_HL || code == T599_SWEV_LL ||
                        code == T599_SWEV_FIRST_L);
   if(!isHigh && !isLow) return;

   const double a   = ReadOne(T599_MSBUF_SWAGE, shift);
   const int    age = T599_IsSet(a) ? (int)MathRound(a) : 0;
   const int    extreme = shift + (age < 0 ? 0 : age);

   if(isHigh)
     {
      const double px = iHigh(m_symbol, m_tf, extreme);
      if(px > 0.0) { m_swHi = px; m_swHiAge = extreme; m_hiCount++; }
     }
   else
     {
      const double px = iLow(m_symbol, m_tf, extreme);
      if(px > 0.0) { m_swLo = px; m_swLoAge = extreme; m_loCount++; }
     }

   if(!m_warm && m_hiCount >= 2 && m_loCount >= 2)
     {
      m_warm = true;
      T599_Log(m_magic, "NFR-7b", "market structure engine (" + m_role +
               ") is WARM: " + IntegerToString(m_hiCount) + " swing highs, " +
               IntegerToString(m_loCount) + " swing lows confirmed. It may now publish a " +
               "non-zero bias (MS-7b).");
     }
  }

//+------------------------------------------------------------------+
//| Cheap per-tick reads: bias, protected levels, accumulated mask.   |
//+------------------------------------------------------------------+
void CMSAdapter::ReadSnapshot(void)
  {
   double b[];
   if(CopySeries(T599_MSBUF_BIAS, 0, 2, b))
     {
      m_biasLive   = T599_IsSet(b[0]) ? (int)MathRound(b[0]) : T599_NEUTRAL;
      m_biasClosed = T599_IsSet(b[1]) ? (int)MathRound(b[1]) : T599_NEUTRAL;
     }
   else
     {
      m_biasLive   = T599_NEUTRAL;                 // NFR-1e : abstain, never invent
      m_biasClosed = T599_NEUTRAL;
     }

   const double hi = ReadOne(T599_MSBUF_HILEVEL, 0);
   const double lo = ReadOne(T599_MSBUF_LOLEVEL, 0);
   m_protHi = (T599_IsSet(hi) && hi > 0.0) ? hi : 0.0;   // EMPTY_VALUE = consumed (MS-8d)
   m_protLo = (T599_IsSet(lo) && lo > 0.0) ? lo : 0.0;
  }

//+------------------------------------------------------------------+
//| THE ONLY MUTATOR.  Call once per tick from the EA's tick layer,   |
//| before anything reads this adapter (ALG-8b: break-event reads are |
//| a tick-layer function).                                           |
//|                                                                   |
//| Returns false when the engine is unreadable, in which case every  |
//| accessor reports a neutral, level-free, event-free reading and    |
//| the caller must withhold trading (NFR-1e).                        |
//+------------------------------------------------------------------+
bool CMSAdapter::Poll(void)
  {
   m_newBits = 0;

   const int have = Calculated();
   if(m_h == INVALID_HANDLE || have < 3)
     {
      if(m_readable)
         T599_Log(m_magic, "NFR-1e", "market structure engine (" + m_role +
                  ") became UNREADABLE - the bias factor is treated as 0 and trading is " +
                  "withheld. No directional value is substituted.");
      m_readable   = false;
      m_biasLive   = T599_NEUTRAL;
      m_biasClosed = T599_NEUTRAL;
      m_protHi     = 0.0;
      m_protLo     = 0.0;
      return(false);
     }

   if(!m_readable)
      T599_Log(m_magic, "NFR-14b", "market structure engine (" + m_role + ") readable: " +
               IntegerToString(have) + " bars calculated on " +
               StringSubstr(EnumToString(m_tf), 7) + ".");
   m_readable = true;

   //--- one deep scan, ever
   if(!m_seeded) DeepScan();

   //--- fold in whatever has closed since the last poll
   const datetime t1 = iTime(m_symbol, m_tf, 1);
   if(t1 > 0 && t1 != m_lastScan)
     {
      if(m_lastScan == 0)
        {
         m_lastScan = t1;
        }
      else
        {
         const int prev = iBarShift(m_symbol, m_tf, m_lastScan, false);
         if(prev < 1 || prev > m_p.historyBars)
           {
            DeepScan();                          // lost our place, or a gap past the window
           }
         else
           {
            for(int s = prev - 1; s >= 1; s--) FoldBar(s);
           }
         m_lastScan = t1;
        }
     }

   ReadSnapshot();

   //--- MS-8 break events.  The engine ORs its bits into the bar it is
   //--- forming, so an edge is the difference against what we have
   //--- already reported.  This is the one place that difference is
   //--- taken (BLD B2b).
   const datetime t0   = iTime(m_symbol, m_tf, 0);
   const double   raw  = ReadOne(T599_MSBUF_BREVENT, 0);
   const int      mask = T599_IsSet(raw) ? (int)MathRound(raw) : 0;

   if(t0 != m_maskBar)                            // a new bar starts the mask afresh
     {
      m_maskBar  = t0;
      m_maskSeen = 0;
     }

   m_newBits  = mask & ~m_maskSeen;
   m_maskSeen = m_maskSeen | mask;

   return(true);
  }

#endif // TREE599_MSADAPTER_MQH
//+------------------------------------------------------------------+
