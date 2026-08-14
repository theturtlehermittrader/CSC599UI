//+------------------------------------------------------------------+
//|                                                 tree599_Risk.mqh  |
//|                                                                   |
//|   tree599 v5.2 - position sizing (ALG-6) and the daily drawdown   |
//|   circuit breaker (ALG-19).                                       |
//|                                                                   |
//|   ALG-6a : one sizing function, two stop-distance definitions.    |
//|            Risk is a pure percentage of CURRENT equity on every   |
//|            trade.  The v3.5 equity-tier ladder is gone, and there |
//|            is no separate max-risk cap layered on top.            |
//|                                                                   |
//|   UNCHANGED in v5.2.  Sizing reads the actual fill-to-stop        |
//|   distance the caller supplies and knows nothing about where that |
//|   distance came from, so replacing the fractal detector with the  |
//|   engine changes the inputs to this module and none of its logic. |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_RISK_MQH
#define TREE599_RISK_MQH

#include "tree599_Defs.mqh"
#include "tree599_Broker.mqh"
#include "tree599_Persist.mqh"

//+------------------------------------------------------------------+
class CRisk
  {
private:
   CBroker          *m_brk;
   CPersist         *m_ps;
   string            m_symbol;
   long              m_magic;
   RiskParams        m_p;

   int               m_dayKey;         // year*1000 + day_of_year
   double            m_dayStartEquity;
   bool              m_tripped;

   int               TodayKey(void) const;

public:
                     CRisk(void);
   bool              Init(const string sym, const long magic, const RiskParams &p,
                          CBroker *brk, CPersist *ps);

   //--- ALG-6a
   double            Lots(const double stopDistance);

   //--- ALG-19.  Returns true ONLY on the tick the breaker trips, so the
   //--- caller can act once (delete pendings) rather than every tick.
   bool              Update(void);
   bool              Tripped(void) const { return(m_tripped); }

   double            DayStartEquity(void) const { return(m_dayStartEquity); }
   double            DayPnLPercent(void);
   double            RiskPercent(void)    const { return(m_p.riskPercent); }
  };

//+------------------------------------------------------------------+
CRisk::CRisk(void)
  {
   m_brk            = NULL;
   m_ps             = NULL;
   m_symbol         = "";
   m_magic          = 0;
   m_dayKey         = 0;
   m_dayStartEquity = 0.0;
   m_tripped        = false;
  }

//+------------------------------------------------------------------+
bool CRisk::Init(const string sym, const long magic, const RiskParams &p,
                 CBroker *brk, CPersist *ps)
  {
   m_symbol = sym;
   m_magic  = magic;
   m_p      = p;
   m_brk    = brk;
   m_ps     = ps;
   if(m_brk == NULL || m_ps == NULL) return(false);

   //--- NFR-1 : a restart in the middle of a bad day must NOT reset the
   //--- breaker.  If today's key is already on record, adopt its state.
   const int today = TodayKey();
   const int saved = (int)m_ps.Get("dayKey", 0);

   if(saved == today && today != 0)
     {
      m_dayKey         = saved;
      m_dayStartEquity = m_ps.Get("dayEq", AccountInfoDouble(ACCOUNT_EQUITY));
      m_tripped        = (m_ps.Get("dayTrip", 0) > 0.5);
      T599_Log(m_magic, "ALG-19", "resumed today's risk state: opening equity " +
               DoubleToString(m_dayStartEquity, 2) +
               ", breaker " + (m_tripped ? "TRIPPED" : "armed"));
     }
   else
     {
      m_dayKey         = today;
      m_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
      m_tripped        = false;
      m_ps.Set("dayKey",  (double)m_dayKey);
      m_ps.Set("dayEq",   m_dayStartEquity);
      m_ps.Set("dayTrip", 0.0);
     }
   return(true);
  }

//+------------------------------------------------------------------+
int CRisk::TodayKey(void) const
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return(dt.year * 1000 + dt.day_of_year);
  }

//+------------------------------------------------------------------+
//| ALG-6a : lots = (equity * risk%) / (stop distance * point value). |
//|                                                                   |
//| Expressed through tick value and tick size rather than a hard     |
//| pip constant, so the same function is correct on a 5-digit FX     |
//| pair, on a JPY cross, on gold and on an index CFD.  The result is |
//| then clamped to the symbol's min / step / max - and if it cannot  |
//| reach the minimum lot, it returns zero and the caller ABSTAINS    |
//| rather than rounding UP into risk the operator never authorised.  |
//+------------------------------------------------------------------+
double CRisk::Lots(const double stopDistance)
  {
   if(m_brk == NULL || stopDistance <= 0.0) return(0.0);

   const SymbolCtx c = m_brk.Ctx();
   if(c.tickSize <= 0.0 || c.tickValue <= 0.0) return(0.0);

   const double equity    = AccountInfoDouble(ACCOUNT_EQUITY);
   const double riskMoney = equity * m_p.riskPercent / 100.0;
   if(riskMoney <= 0.0) return(0.0);

   const double lossPerLot = (stopDistance / c.tickSize) * c.tickValue;
   if(lossPerLot <= 0.0) return(0.0);

   return(m_brk.NormalizeVolume(riskMoney / lossPerLot));
  }

//+------------------------------------------------------------------+
double CRisk::DayPnLPercent(void)
  {
   if(m_dayStartEquity <= 0.0) return(0.0);
   const double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   return((eq - m_dayStartEquity) / m_dayStartEquity * 100.0);
  }

//+------------------------------------------------------------------+
//| ALG-19 : "stop opening new trades AND delete all pending entry    |
//| orders for the remainder of the day."                             |
//|                                                                   |
//| Checked on every tick, not once per bar.  NFR-9's once-per-bar    |
//| gate governs SIGNAL evaluation; a drawdown brake that could run   |
//| five minutes late is not a brake.  It fires at most once per day  |
//| and the state is persisted, so a restart cannot un-trip it.       |
//+------------------------------------------------------------------+
bool CRisk::Update(void)
  {
   const int today = TodayKey();

   //--- day rollover
   if(today != m_dayKey)
     {
      m_dayKey         = today;
      m_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
      m_tripped        = false;
      m_ps.Set("dayKey",  (double)m_dayKey);
      m_ps.Set("dayEq",   m_dayStartEquity);
      m_ps.Set("dayTrip", 0.0);
      T599_Log(m_magic, "ALG-19", "new trading day. Opening equity " +
               DoubleToString(m_dayStartEquity, 2) + ". Breaker re-armed.");
      return(false);
     }

   if(m_p.dailyDDPercent <= 0.0) return(false);   // 0 = disabled
   if(m_tripped)                 return(false);   // already acted today
   if(m_dayStartEquity <= 0.0)   return(false);

   const double eq   = AccountInfoDouble(ACCOUNT_EQUITY);
   const double loss = m_dayStartEquity - eq;
   const double lim  = m_dayStartEquity * m_p.dailyDDPercent / 100.0;

   if(loss < lim) return(false);

   m_tripped = true;
   m_ps.Set("dayTrip", 1.0);
   T599_Log(m_magic, "ALG-19", "CIRCUIT BREAKER TRIPPED. Day loss " +
            DoubleToString(loss, 2) + " (" + DoubleToString(loss / m_dayStartEquity * 100.0, 2) +
            "%) reached the " + DoubleToString(m_p.dailyDDPercent, 1) +
            "% limit. No new entries and all pending orders deleted for the rest of the day. " +
            "Open positions continue to be managed by the trailing ensemble.");
   return(true);
  }

#endif // TREE599_RISK_MQH
//+------------------------------------------------------------------+
