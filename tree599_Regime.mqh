//+------------------------------------------------------------------+
//|                                               tree599_Regime.mqh  |
//|                                                                   |
//|   tree599 v5.2 - regime classifier (ALG-9).                       |
//|                                                                   |
//|      slope_out = tanh( k * ( (EMA[s]-EMA[s+n]) / n ) / ATR[s] )   ALG-9a
//|      psar_out  = +1 if PSAR below close, else -1                  ALG-9b
//|      bias_out  = the market structure engine's published bias     ALG-9c
//|      score     = 0.40*slope + 0.35*bias + 0.25*psar               ALG-9e
//|      state     = cascade hysteresis latch of score                ALG-9f
//|                                                                   |
//|   AMENDED v5.2.  The v5.1 fractal-and-ChoCh structure factor is   |
//|   RETIRED.  The third factor is now READ from the market          |
//|   structure engine on the regime timeframe, through the adapter.  |
//|   The classifier owns no structure state of its own.              |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_REGIME_MQH
#define TREE599_REGIME_MQH

#include "tree599_Defs.mqh"
#include "tree599_MSAdapter.mqh"

//+------------------------------------------------------------------+
class CRegime
  {
private:
   string            m_symbol;
   long              m_magic;
   RegimeParams      m_p;

   CMSAdapter       *m_ms;             // ALG-9c, the regime-timeframe instance

   int               m_hEMA;
   int               m_hPSAR;
   int               m_hATR;

   double            m_ema[];          // index == shift (AS_SERIES)
   double            m_psar[];
   double            m_atr[];
   double            m_bias[];         // NFR-1d : read, not recomputed
   MqlRates          m_rates[];

   int               m_state;          // latched regime  +1 / 0 / -1
   int               m_prevState;
   bool              m_transitioned;   // edge flag for ALG-17

   double            m_score;
   double            m_fSlope;
   int               m_fStruct;
   int               m_fPsar;

   bool              m_biasOK;         // NFR-1e : the CURRENT bar's bias was readable
   int               m_biasGaps;       // unreadable bars folded in as 0 during replay

   datetime          m_lastBarTime;
   bool              m_ready;

   int               MinDepth(const int s) const;
   bool              RefreshSeries(const int depth);
   void              EvaluateBar(const int s);

public:
                     CRegime(void);

   bool              Init(const string sym, const long magic, const RegimeParams &p,
                          CMSAdapter *ms);
   void              Release(void);

   bool              HistoryReady(int &have, int &need);   // NFR-7
   bool              Replay(const bool logTransitions);    // NFR-1
   bool              Update(void);                         // NFR-9a, bar-close layer

   bool              IsReady(void)       const { return(m_ready);        }
   int               State(void)         const { return(m_state);        }
   int               PrevState(void)     const { return(m_prevState);    }
   bool              Transitioned(void)  const { return(m_transitioned); }
   double            Score(void)         const { return(m_score);        }
   double            FSlope(void)        const { return(m_fSlope);       }
   int               FStruct(void)       const { return(m_fStruct);      }
   int               FPsar(void)         const { return(m_fPsar);        }
   bool              BiasOK(void)        const { return(m_biasOK);       }
   int               BiasGaps(void)      const { return(m_biasGaps);     }
   datetime          LastBarTime(void)   const { return(m_lastBarTime);  }

   //--- weighted contributions, for the panel and the instrumentation
   double            CSlope(void)        const { return(m_p.wSlope  * m_fSlope);         }
   double            CStruct(void)       const { return(m_p.wStruct * (double)m_fStruct); }
   double            CPsar(void)         const { return(m_p.wPsar   * (double)m_fPsar);   }

   double            WSlope(void)        const { return(m_p.wSlope);  }
   double            WStruct(void)       const { return(m_p.wStruct); }
   double            WPsar(void)         const { return(m_p.wPsar);   }
  };

//+------------------------------------------------------------------+
CRegime::CRegime(void)
  {
   m_symbol       = "";
   m_magic        = 0;
   m_ms           = NULL;
   m_hEMA         = INVALID_HANDLE;
   m_hPSAR        = INVALID_HANDLE;
   m_hATR         = INVALID_HANDLE;
   m_state        = T599_NEUTRAL;
   m_prevState    = T599_NEUTRAL;
   m_transitioned = false;
   m_score        = 0.0;
   m_fSlope       = 0.0;
   m_fStruct      = T599_NEUTRAL;
   m_fPsar        = T599_NEUTRAL;
   m_biasOK       = false;
   m_biasGaps     = 0;
   m_lastBarTime  = 0;
   m_ready        = false;
  }

//+------------------------------------------------------------------+
bool CRegime::Init(const string sym, const long magic, const RegimeParams &p,
                   CMSAdapter *ms)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;
   m_ms     = ms;

   if(m_ms == NULL)
     {
      T599_Log(m_magic, "NFR-14b", "INIT FAILED: the regime classifier was given no market " +
               "structure adapter. Silent degradation to a two-factor regime is prohibited.");
      return(false);
     }

   //--- ALG-9e : the weights are normalised to sum to 1.  This is
   //--- specified behaviour, not a silent correction of a bad input.
   const double wsum = m_p.wSlope + m_p.wStruct + m_p.wPsar;
   if(wsum <= 0.0)
     {
      T599_Log(m_magic, "NFR-11b", "INIT FAILED: regime weights sum to zero.");
      return(false);
     }
   m_p.wSlope  /= wsum;
   m_p.wStruct /= wsum;
   m_p.wPsar   /= wsum;

   //--- NFR-9b : handles are created ONCE, here, and released in Release().
   //--- (v3.5 re-created them on every tick.  That defect died in v5.1.)
   m_hEMA  = iMA (m_symbol, m_p.tf, m_p.emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   m_hPSAR = iSAR(m_symbol, m_p.tf, m_p.psarStep, m_p.psarMax);
   m_hATR  = iATR(m_symbol, m_p.tf, m_p.atrPeriod);

   if(m_hEMA == INVALID_HANDLE || m_hPSAR == INVALID_HANDLE || m_hATR == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-9b", "INIT FAILED: could not create the regime indicator handles.");
      return(false);
     }

   //--- NFR-11c : STRICT inequality, where the algorithm specifies strict
   //--- inequality.  A weight EQUAL to the enter threshold cannot cross
   //--- it: the slope factor is bounded inside the open interval by tanh
   //--- and the latch tests strict inequality, so a weighted slope of
   //--- exactly 0.40 against a threshold of 0.40 can never latch alone.
   //--- v5.1 shipped this comparison as >=, which raised a false warning
   //--- at precisely the v5.2 default weights.
   if(m_p.wSlope > m_p.enterThreshold)
      T599_Log(m_magic, "ALG-9f", "WARNING: slope weight " + DoubleToString(m_p.wSlope, 3) +
               " is strictly above the enter threshold " + DoubleToString(m_p.enterThreshold, 3) +
               " - a saturated EMA slope can latch a trend unaided.");

   if(m_p.wStruct > m_p.enterThreshold)
      T599_Log(m_magic, "ALG-9f", "WARNING: bias weight " + DoubleToString(m_p.wStruct, 3) +
               " is strictly above the enter threshold " + DoubleToString(m_p.enterThreshold, 3) +
               " - structure alone can latch a trend.");

   if(m_p.wPsar > m_p.enterThreshold)
      T599_Log(m_magic, "ALG-9f", "WARNING: PSAR weight " + DoubleToString(m_p.wPsar, 3) +
               " is strictly above the enter threshold " + DoubleToString(m_p.enterThreshold, 3) +
               " - a lone PSAR flip can latch a trend.");

   //--- NFR-11c : the exit threshold SHALL BE VALIDATED as strictly
   //--- greater than the PSAR weight.  Note the wording - the two
   //--- weight tests above are specified as warnings, this one as
   //--- validation, and under NFR-11b validation fails loud.  It is
   //--- therefore a REFUSAL, not a warning.
   //---
   //--- The PSAR factor is binary with no neutral value, so it
   //--- contributes exactly plus or minus its weight on every bar; an
   //--- exit threshold equal to it leaves a latched trend
   //--- arithmetically unable to revert whenever the other two factors
   //--- read zero.  That is the v5.1 defect closed by raising the
   //--- threshold from 0.25 to 0.26, and the comparison is against the
   //--- NORMALISED weight, after the division above, because that is
   //--- the number the score is actually built from.
   if(m_p.exitThreshold <= m_p.wPsar)
     {
      T599_Log(m_magic, "NFR-11c", "INIT FAILED: exit threshold " +
               DoubleToString(m_p.exitThreshold, 3) +
               " must be STRICTLY greater than the normalised PSAR weight " +
               DoubleToString(m_p.wPsar, 3) +
               ". The PSAR factor is binary, so with slope and bias at zero the score rests " +
               "exactly on the threshold and a latched trend can never revert to ranging.");
      return(false);
     }

   return(true);
  }

//+------------------------------------------------------------------+
void CRegime::Release(void)
  {
   if(m_hEMA  != INVALID_HANDLE) { IndicatorRelease(m_hEMA);  m_hEMA  = INVALID_HANDLE; }
   if(m_hPSAR != INVALID_HANDLE) { IndicatorRelease(m_hPSAR); m_hPSAR = INVALID_HANDLE; }
   if(m_hATR  != INVALID_HANDLE) { IndicatorRelease(m_hATR);  m_hATR  = INVALID_HANDLE; }
   m_ready = false;
  }

//+------------------------------------------------------------------+
//| Deepest shift any factor reads when standing at the close of s.   |
//| Only the slope reaches back now: the 2/2 fractal that forced a    |
//| 2*wing margin in v5.1 is retired, and the bias factor is a single |
//| indexed read requiring no lookback of its own.                    |
//+------------------------------------------------------------------+
int CRegime::MinDepth(const int s) const
  {
   int lb = m_p.slopeLookback;
   if(lb < 4) lb = 4;
   return(s + lb + 8);                                // + margin
  }

//+------------------------------------------------------------------+
//| Copy from shift 0 so that array index == bar shift, for rates and |
//| for every indicator buffer.  One indexing rule everywhere.        |
//+------------------------------------------------------------------+
bool CRegime::RefreshSeries(const int depth)
  {
   ArraySetAsSeries(m_rates, true);
   ArraySetAsSeries(m_ema,   true);
   ArraySetAsSeries(m_psar,  true);
   ArraySetAsSeries(m_atr,   true);

   if(CopyRates (m_symbol, m_p.tf, 0, depth, m_rates) < depth) return(false);
   if(CopyBuffer(m_hEMA,  0, 0, depth, m_ema)         < depth) return(false);
   if(CopyBuffer(m_hPSAR, 0, 0, depth, m_psar)        < depth) return(false);
   if(CopyBuffer(m_hATR,  0, 0, depth, m_atr)         < depth) return(false);

   //--- NFR-1d : the bias factor is READ from the engine over the same
   //--- window, on the same indexing.  NFR-1e governs a short read:
   //--- the factor becomes 0 and the caller withholds trading; a
   //--- direction is never substituted.
   if(!m_ms.CopyBias(depth, m_bias))
     {
      ArrayResize(m_bias, depth);
      ArrayInitialize(m_bias, EMPTY_VALUE);
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| NFR-7 : is there enough history, have the indicators calculated   |
//| over it, and has the ENGINE finished its own rebuild?             |
//|                                                                   |
//| NFR-7b makes the engine's warm-up a first-class part of this      |
//| test.  A cold engine publishes a bias of 0, which at the          |
//| arithmetic level is indistinguishable from a genuine reading of   |
//| structural indecision, so without this the EA could trade a       |
//| two-factor regime while believing it had three - and would do so  |
//| silently.                                                         |
//+------------------------------------------------------------------+
bool CRegime::HistoryReady(int &have, int &need)
  {
   need = m_p.minBars;

   int bars = Bars(m_symbol, m_p.tf);                // also nudges history download
   int cE   = BarsCalculated(m_hEMA);
   int cP   = BarsCalculated(m_hPSAR);
   int cA   = BarsCalculated(m_hATR);
   int cM   = m_ms.Calculated();                     // NFR-14 / ruling 7

   if(bars < 0) bars = 0;
   if(cE   < 0) cE   = 0;
   if(cP   < 0) cP   = 0;
   if(cA   < 0) cA   = 0;

   have = bars;
   if(cE < have) have = cE;
   if(cP < have) have = cP;
   if(cA < have) have = cA;
   if(cM < have) have = cM;

   return(have >= need);
  }

//+------------------------------------------------------------------+
//| One completed regime bar.  Factors -> score -> latch.             |
//| Identical code on the live path and the replay path.              |
//+------------------------------------------------------------------+
void CRegime::EvaluateBar(const int s)
  {
   //--- ALG-9c : market structure bias factor (ternary).  READ, not
   //--- recomputed.  A Change of Character sets the engine's bias to
   //--- Neutral and never directly to the opposite direction, so this
   //--- factor can no longer pass +1 to -1 without visiting 0 - the
   //--- v5.1 note permitting that is retired (ALG-9d).
   const double raw = (s < ArraySize(m_bias)) ? m_bias[s] : EMPTY_VALUE;
   if(T599_IsSet(raw))
     {
      m_fStruct = (int)MathRound(raw);
      if(m_fStruct > 1)  m_fStruct = 1;
      if(m_fStruct < -1) m_fStruct = -1;
      m_biasOK = true;
     }
   else
     {
      m_fStruct = T599_NEUTRAL;                  // NFR-1e : abstain, never invent
      m_biasOK  = false;
      m_biasGaps++;
     }

   //--- ALG-9a : EMA-slope factor (continuous) -----------------------
   // ATR normalisation makes the slope dimensionless and comparable
   // across symbols and volatility regimes; tanh bounds it to (-1,+1)
   // and saturates the tails, so one violent bar cannot dominate.
   const double atr = m_atr[s];
   m_fSlope = 0.0;
   if(atr > 0.0)
     {
      const double slopeRaw  = (m_ema[s] - m_ema[s + m_p.slopeLookback]) / (double)m_p.slopeLookback;
      const double slopeNorm = slopeRaw / atr;
      m_fSlope = T599_Tanh(m_p.slopeGain * slopeNorm);
     }

   //--- ALG-9b : PSAR factor (binary, no neutral) --------------------
   m_fPsar = (m_psar[s] < m_rates[s].close) ? T599_BULL : T599_BEAR;

   //--- ALG-9e : weighted score --------------------------------------
   m_score = m_p.wSlope  * m_fSlope
           + m_p.wStruct * (double)m_fStruct
           + m_p.wPsar   * (double)m_fPsar;

   //--- ALG-9f : cascade hysteresis latch ----------------------------
   // Order matters and is the specification's order:
   //   1. entry from ANY state  (this is what permits +1 -> -1 with no
   //      mandatory ranging waypoint)
   //   2. exit of a TREND state into ranging
   //   3. hold
   // The band between the exit and entry thresholds is a STATE-DEPENDENT
   // dead zone: what it means depends on what is currently latched.
   if(m_score > m_p.enterThreshold)
      m_state = T599_BULL;
   else if(m_score < -m_p.enterThreshold)
      m_state = T599_BEAR;
   else if(m_state == T599_BULL && m_score < m_p.exitThreshold)
      m_state = T599_NEUTRAL;
   else if(m_state == T599_BEAR && m_score > -m_p.exitThreshold)
      m_state = T599_NEUTRAL;
   // else: hold
  }

//+------------------------------------------------------------------+
//| NFR-1 : reconstruct the latch by deterministic bar-by-bar replay. |
//|                                                                   |
//| The latch is path-dependent, so it cannot be inferred from the    |
//| current bar alone - but it CAN be recomputed, and recomputing is  |
//| cheaper and more honest than persisting it.  Replay opens, closes |
//| and modifies nothing: on exit the edge flag is cleared so ALG-17  |
//| cannot fire on reconstructed history.                             |
//|                                                                   |
//| RULING 7.  Replay does not run at all until the engine's own      |
//| rebuild covers the window.  Running it against a short read would |
//| fold zeroed bias into every bar and reconstruct a latch that      |
//| never existed - a manufactured regime, which is exactly what      |
//| NFR-7's abstention rule forbids.  Deferring is not a fallback,    |
//| it is the fail-safe: the EA simply stays in warm-up until the     |
//| engine has caught up.                                             |
//+------------------------------------------------------------------+
bool CRegime::Replay(const bool logTransitions)
  {
   const int depth = MinDepth(m_p.replayBars);

   //--- ruling 7 : engine coverage first, before any bar is walked
   if(m_ms.Calculated() < depth)
     {
      T599_Log(m_magic, "NFR-1d", "replay DEFERRED: the market structure engine has " +
               IntegerToString(m_ms.Calculated()) + " of " + IntegerToString(depth) +
               " bars calculated. The latch is not reconstructed from a partial bias " +
               "series - the EA stays in warm-up until the engine's rebuild covers the window.");
      return(false);
     }

   if(!RefreshSeries(depth)) return(false);

   m_state     = T599_NEUTRAL;
   m_prevState = T599_NEUTRAL;
   m_biasGaps  = 0;

   for(int s = m_p.replayBars; s >= 1; s--)
     {
      const int before = m_state;
      EvaluateBar(s);

      if(logTransitions && m_state != before)
         T599_Log(m_magic, "ALG-9f",
                  "REPLAY  " + TimeToString(m_rates[s].time, TIME_DATE | TIME_MINUTES) +
                  "  " + T599_Pad(T599_RegimeToString(before), 9) + " -> " +
                  T599_Pad(T599_RegimeToString(m_state), 9) +
                  "  score " + T599_Signed(m_score, 3) +
                  " = slope " + T599_Signed(m_fSlope, 3) +
                  " | bias " + T599_SignedInt(m_fStruct) +
                  " | psar " + T599_SignedInt(m_fPsar));
     }

   if(m_biasGaps > 0)
      T599_Log(m_magic, "NFR-1e", "replay folded " + IntegerToString(m_biasGaps) +
               " unreadable bias bar(s) in as 0. No direction was substituted for any of them.");

   m_prevState    = m_state;
   m_transitioned = false;
   m_lastBarTime  = m_rates[1].time;
   m_ready        = true;
   return(true);
  }

//+------------------------------------------------------------------+
//| NFR-9a : the bar-close layer.  Returns true when at least one new |
//| completed bar was processed.                                      |
//|                                                                   |
//| If ticks were missed (reconnect, weekend gap, frozen terminal),   |
//| every skipped bar is replayed in order before the current one -   |
//| otherwise the live latch and the replayed latch would diverge and |
//| NFR-1 would be a lie.                                             |
//+------------------------------------------------------------------+
bool CRegime::Update(void)
  {
   m_transitioned = false;
   if(!m_ready) return(false);

   const datetime t1 = iTime(m_symbol, m_p.tf, 1);
   if(t1 <= 0 || t1 == m_lastBarTime) return(false);

   const int sPrev = iBarShift(m_symbol, m_p.tf, m_lastBarTime, false);
   if(sPrev < 2) return(Replay(false));              // lost our place: rebuild

   int firstS = sPrev - 1;                           // oldest unevaluated closed bar
   if(firstS > m_p.replayBars) return(Replay(false));// gap larger than the window

   const int depth = MinDepth(firstS);
   if(!RefreshSeries(depth)) return(false);

   const int before = m_state;
   for(int s = firstS; s >= 1; s--) EvaluateBar(s);

   m_prevState    = before;
   m_transitioned = (m_state != before);
   m_lastBarTime  = t1;
   return(true);
  }

#endif // TREE599_REGIME_MQH
//+------------------------------------------------------------------+
