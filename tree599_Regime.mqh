//+------------------------------------------------------------------+
//|                                               tree599_Regime.mqh  |
//|                                                                   |
//|   tree599 v5.1 - regime classifier (ALG-9).                       |
//|                                                                   |
//|      slope_out  = tanh( k * ( (EMA[s]-EMA[s+n]) / n ) / ATR[s] )  ALG-9a
//|      psar_out   = +1 if PSAR below close, else -1                 ALG-9b
//|      struct_out = fractal / ChoCh tri-state                       ALG-9c
//|      score      = 0.5*slope + 0.3*struct + 0.2*psar               ALG-9d
//|      state      = cascade hysteresis latch of score               ALG-9e
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_REGIME_MQH
#define TREE599_REGIME_MQH

#include "tree599_Defs.mqh"
#include "tree599_Structure.mqh"

//+------------------------------------------------------------------+
class CRegime
  {
private:
   string            m_symbol;
   long              m_magic;
   RegimeParams      m_p;

   int               m_hEMA;
   int               m_hPSAR;
   int               m_hATR;

   double            m_ema[];          // index == shift (AS_SERIES)
   double            m_psar[];
   double            m_atr[];
   MqlRates          m_rates[];

   CStructure        m_struct;         // ALG-9c, on the regime timeframe

   int               m_state;          // latched regime  +1 / 0 / -1
   int               m_prevState;
   bool              m_transitioned;   // edge flag for ALG-17

   double            m_score;
   double            m_fSlope;
   int               m_fStruct;
   int               m_fPsar;

   datetime          m_lastBarTime;
   bool              m_ready;

   int               MinDepth(const int s) const;
   bool              RefreshSeries(const int depth);
   void              EvaluateBar(const int s);

public:
                     CRegime(void);

   bool              Init(const string sym, const long magic, const RegimeParams &p);
   void              Release(void);

   bool              HistoryReady(int &have, int &need);   // NFR-7
   bool              Replay(const bool logTransitions);    // NFR-1
   bool              Update(void);                         // NFR-9, bar-close layer

   bool              IsReady(void)       const { return(m_ready);        }
   int               State(void)         const { return(m_state);        }
   int               PrevState(void)     const { return(m_prevState);    }
   bool              Transitioned(void)  const { return(m_transitioned); }
   double            Score(void)         const { return(m_score);        }
   double            FSlope(void)        const { return(m_fSlope);       }
   int               FStruct(void)       const { return(m_fStruct);      }
   int               FPsar(void)         const { return(m_fPsar);        }
   datetime          LastBarTime(void)   const { return(m_lastBarTime);  }

   int               StructPending(void) const { return(m_struct.Pending());    }
   int               StructRaw(void)     const { return(m_struct.RawSequence()); }
   int               SwingHighs(void)    const { return(m_struct.HighCount());   }
   int               SwingLows(void)     const { return(m_struct.LowCount());    }

   double            WSlope(void)        const { return(m_p.wSlope);  }
   double            WStruct(void)       const { return(m_p.wStruct); }
   double            WPsar(void)         const { return(m_p.wPsar);   }
  };

//+------------------------------------------------------------------+
CRegime::CRegime(void)
  {
   m_symbol       = "";
   m_magic        = 0;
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
   m_lastBarTime  = 0;
   m_ready        = false;
  }

//+------------------------------------------------------------------+
bool CRegime::Init(const string sym, const long magic, const RegimeParams &p)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;

   //--- ALG-9d : the weights are normalised to sum to 1.  This is
   //--- specified behaviour, not a silent correction of a bad input.
   const double wsum = m_p.wSlope + m_p.wStruct + m_p.wPsar;
   if(wsum <= 0.0)
     {
      T599_Log(m_magic, "NFR-11", "INIT FAILED: regime weights sum to zero.");
      return(false);
     }
   m_p.wSlope  /= wsum;
   m_p.wStruct /= wsum;
   m_p.wPsar   /= wsum;

   //--- NFR-9 : handles are created ONCE, here, and released in Release().
   //--- (v3.5 re-created them on every tick.  That defect dies here.)
   m_hEMA  = iMA (m_symbol, m_p.tf, m_p.emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   m_hPSAR = iSAR(m_symbol, m_p.tf, m_p.psarStep, m_p.psarMax);
   m_hATR  = iATR(m_symbol, m_p.tf, m_p.atrPeriod);

   if(m_hEMA == INVALID_HANDLE || m_hPSAR == INVALID_HANDLE || m_hATR == INVALID_HANDLE)
     {
      T599_Log(m_magic, "NFR-9", "INIT FAILED: could not create regime indicator handles.");
      return(false);
     }

   if(!m_struct.Init(m_symbol, m_p.tf, m_magic)) return(false);

   //--- ALG-9e : the latch rests on two stated invariants.  Assert them
   //--- out loud at init so the journal carries the audit trail.
   if(m_p.wPsar >= m_p.enterThreshold)
      T599_Log(m_magic, "ALG-9e", "WARNING: PSAR weight " + DoubleToString(m_p.wPsar, 3) +
               " reaches the enter threshold " + DoubleToString(m_p.enterThreshold, 3) +
               " - a lone PSAR flip can latch a trend.");

   if(m_p.wStruct >= m_p.enterThreshold)
      T599_Log(m_magic, "ALG-9e", "WARNING: structure weight " + DoubleToString(m_p.wStruct, 3) +
               " reaches the enter threshold " + DoubleToString(m_p.enterThreshold, 3) +
               " - structure alone can latch a trend.");

   if(m_p.exitThreshold <= m_p.wPsar)
      T599_Log(m_magic, "ALG-9e", "WARNING: exit threshold " + DoubleToString(m_p.exitThreshold, 3) +
               " is not above the PSAR weight " + DoubleToString(m_p.wPsar, 3) +
               " - a lone flipping PSAR can hold the regime out of ranging.");

   if(m_p.wSlope >= m_p.enterThreshold)
      T599_Log(m_magic, "ALG-9e", "NOTE: slope weight " + DoubleToString(m_p.wSlope, 3) +
               " exceeds the enter threshold " + DoubleToString(m_p.enterThreshold, 3) +
               "; a fully saturated EMA slope can latch a trend unaided. True of the v5.1 defaults - by design, not by accident.");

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
//| Slope reaches back n bars; the fractal reaches back 2*wing.       |
//+------------------------------------------------------------------+
int CRegime::MinDepth(const int s) const
  {
   int lb = m_p.slopeLookback;
   if(lb < 2 * T599_FRACTAL_WING) lb = 2 * T599_FRACTAL_WING;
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
   return(true);
  }

//+------------------------------------------------------------------+
//| NFR-7 : is there enough history, and have the indicators actually |
//| calculated over it?                                               |
//+------------------------------------------------------------------+
bool CRegime::HistoryReady(int &have, int &need)
  {
   need = m_p.minBars;

   int bars = Bars(m_symbol, m_p.tf);                // also nudges history download
   int cE   = BarsCalculated(m_hEMA);
   int cP   = BarsCalculated(m_hPSAR);
   int cA   = BarsCalculated(m_hATR);

   if(bars < 0) bars = 0;
   if(cE   < 0) cE   = 0;
   if(cP   < 0) cP   = 0;
   if(cA   < 0) cA   = 0;

   have = bars;
   if(cE < have) have = cE;
   if(cP < have) have = cP;
   if(cA < have) have = cA;

   return(have >= need);
  }

//+------------------------------------------------------------------+
//| One completed regime bar.  Factors -> score -> latch.             |
//| Identical code on the live path and the replay path.              |
//+------------------------------------------------------------------+
void CRegime::EvaluateBar(const int s)
  {
   //--- ALG-9c : structure factor (ternary) --------------------------
   m_struct.OnBarClose(s);
   m_fStruct = m_struct.State();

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

   //--- ALG-9d : weighted score --------------------------------------
   m_score = m_p.wSlope  * m_fSlope
           + m_p.wStruct * (double)m_fStruct
           + m_p.wPsar   * (double)m_fPsar;

   //--- ALG-9e : cascade hysteresis latch ----------------------------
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
//| cheaper and more honest than persisting it.  Replay opens,        |
//| closes and modifies nothing: on exit the edge flag is cleared so  |
//| ALG-17 cannot fire on reconstructed history.                      |
//+------------------------------------------------------------------+
bool CRegime::Replay(const bool logTransitions)
  {
   const int depth = MinDepth(m_p.replayBars);

   if(!RefreshSeries(depth))          return(false);
   if(!m_struct.RefreshSeries(depth)) return(false);

   m_struct.Reset();
   m_state     = T599_NEUTRAL;
   m_prevState = T599_NEUTRAL;

   for(int s = m_p.replayBars; s >= 1; s--)
     {
      const int before = m_state;
      EvaluateBar(s);

      if(logTransitions && m_state != before)
         T599_Log(m_magic, "ALG-9e",
                  "REPLAY  " + TimeToString(m_rates[s].time, TIME_DATE | TIME_MINUTES) +
                  "  " + T599_Pad(T599_RegimeToString(before), 9) + " -> " +
                  T599_Pad(T599_RegimeToString(m_state), 9) +
                  "  score " + T599_Signed(m_score, 3) +
                  " = slope " + T599_Signed(m_fSlope, 3) +
                  " | struct " + T599_SignedInt(m_fStruct) +
                  " | psar "   + T599_SignedInt(m_fPsar));
     }

   m_prevState    = m_state;
   m_transitioned = false;
   m_lastBarTime  = m_rates[1].time;
   m_ready        = true;
   return(true);
  }

//+------------------------------------------------------------------+
//| NFR-9 : the bar-close layer.  Returns true when at least one new  |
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
   if(!RefreshSeries(depth))          return(false);
   if(!m_struct.RefreshSeries(depth)) return(false);

   const int before = m_state;
   for(int s = firstS; s >= 1; s--) EvaluateBar(s);

   m_prevState    = before;
   m_transitioned = (m_state != before);
   m_lastBarTime  = t1;
   return(true);
  }

#endif // TREE599_REGIME_MQH
//+------------------------------------------------------------------+
