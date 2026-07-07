//+------------------------------------------------------------------+
//|                                                  RiskManager.mqh |
//|      TrailingStopReverse - balance-tiered dynamic lot sizing     |
//+------------------------------------------------------------------+
#ifndef TSR_RISK_MANAGER_MQH
#define TSR_RISK_MANAGER_MQH

#include "SymbolHelper.mqh"

class CRiskManager
  {
private:
   CSymbolHelper    *m_sym;
   bool              m_dynamic;
   double            m_fixed_lot;
   double            m_caps[];
   double            m_lots[];
   int               m_count;
   double            m_step_per_500;

public:
   // tiers format: "cap:lot,cap:lot,..." with strictly ascending caps,
   // e.g. "100:0.02,500:0.05,1000:0.1,1500:0.2"
   bool Init(CSymbolHelper *sym, bool use_dynamic, double fixed_lot,
             const string tiers, double step_per_500)
     {
      m_sym          = sym;
      m_dynamic      = use_dynamic;
      m_fixed_lot    = fixed_lot;
      m_step_per_500 = step_per_500;
      m_count        = 0;
      if(!m_dynamic)
         return true;

      string parts[];
      int n = StringSplit(tiers, ',', parts);
      if(n <= 0)
         return false;
      ArrayResize(m_caps, n);
      ArrayResize(m_lots, n);
      for(int i = 0; i < n; i++)
        {
         string kv[];
         if(StringSplit(parts[i], ':', kv) != 2)
            return false;
         double cap = StringToDouble(kv[0]);
         double lot = StringToDouble(kv[1]);
         if(cap <= 0 || lot <= 0)
            return false;
         if(i > 0 && cap <= m_caps[i - 1])
            return false;
         m_caps[i] = cap;
         m_lots[i] = lot;
        }
      m_count = n;
      return true;
     }

   // Lot for the given balance, normalized to the symbol volume constraints.
   double LotFor(double balance)
     {
      double lot = m_fixed_lot;
      if(m_dynamic && m_count > 0)
        {
         bool matched = false;
         for(int i = 0; i < m_count; i++)
           {
            if(balance <= m_caps[i])
              {
               lot = m_lots[i];
               matched = true;
               break;
              }
           }
         if(!matched)
           {
            // Above the last tier: aggressive linear growth per extra $500.
            double above = balance - m_caps[m_count - 1];
            lot = m_lots[m_count - 1] + m_step_per_500 * MathCeil(above / 500.0);
           }
        }
      return m_sym.NormalizeVolume(lot);
     }
  };

#endif // TSR_RISK_MANAGER_MQH
