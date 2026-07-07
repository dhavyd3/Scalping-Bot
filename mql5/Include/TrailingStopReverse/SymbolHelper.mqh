//+------------------------------------------------------------------+
//|                                                 SymbolHelper.mqh |
//|   TrailingStopReverse - symbol properties & price/volume rules   |
//+------------------------------------------------------------------+
#ifndef TSR_SYMBOL_HELPER_MQH
#define TSR_SYMBOL_HELPER_MQH

class CSymbolHelper
  {
private:
   string            m_symbol;
   double            m_point;
   double            m_tick_size;
   int               m_digits;
   double            m_vol_min;
   double            m_vol_max;
   double            m_vol_step;
   int               m_vol_digits;

public:
   bool Init(const string symbol)
     {
      m_symbol = symbol;
      if(!SymbolSelect(m_symbol, true))
         return false;
      m_point     = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      m_tick_size = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      m_digits    = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      m_vol_min   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      m_vol_max   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      m_vol_step  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      if(m_tick_size <= 0)
         m_tick_size = m_point;
      m_vol_digits = 0;
      double step = (m_vol_step > 0) ? m_vol_step : 0.01;
      while(step < 1.0 - 1e-9 && m_vol_digits < 8)
        {
         step *= 10.0;
         m_vol_digits++;
        }
      return (m_point > 0);
     }

   string Name()             const { return m_symbol; }
   double PointSize()        const { return m_point; }
   double TickSize()         const { return m_tick_size; }
   int    PriceDigits()      const { return m_digits; }
   double VolumeMin()        const { return m_vol_min; }
   double Bid()              const { return SymbolInfoDouble(m_symbol, SYMBOL_BID); }
   double Ask()              const { return SymbolInfoDouble(m_symbol, SYMBOL_ASK); }
   double SpreadPoints()     const { return (m_point > 0) ? (Ask() - Bid()) / m_point : 0.0; }
   int    StopsLevelPoints() const { return (int)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL); }
   int    FreezeLevelPoints()const { return (int)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL); }

   bool HasQuotes() const { return (Bid() > 0 && Ask() > 0); }

   bool TradingEnabled() const
     {
      return (SymbolInfoInteger(m_symbol, SYMBOL_TRADE_MODE) == SYMBOL_TRADE_MODE_FULL);
     }

   double NormalizePrice(double price) const
     {
      double p = MathRound(price / m_tick_size) * m_tick_size;
      return NormalizeDouble(p, m_digits);
     }

   // Floors to the volume step and clamps to the broker's min/max.
   double NormalizeVolume(double volume) const
     {
      double v = volume;
      if(m_vol_step > 0)
         v = MathFloor((v + 1e-9) / m_vol_step) * m_vol_step;
      if(m_vol_min > 0 && v < m_vol_min)
         v = m_vol_min;
      if(m_vol_max > 0 && v > m_vol_max)
         v = m_vol_max;
      return NormalizeDouble(v, m_vol_digits);
     }
  };

#endif // TSR_SYMBOL_HELPER_MQH
