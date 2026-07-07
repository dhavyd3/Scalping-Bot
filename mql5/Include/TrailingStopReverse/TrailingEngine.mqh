//+------------------------------------------------------------------+
//|                                               TrailingEngine.mqh |
//|    TrailingStopReverse - virtual ratcheting trailing stop level  |
//+------------------------------------------------------------------+
#ifndef TSR_TRAILING_ENGINE_MQH
#define TSR_TRAILING_ENGINE_MQH

#include "SymbolHelper.mqh"

class CTrailingEngine
  {
private:
   CSymbolHelper    *m_sym;
   bool              m_active;
   int               m_direction;   // +1 long, -1 short
   double            m_stop;        // virtual stop level (price)
   double            m_distance;    // trailing distance (price units)
   double            m_step;        // minimum improvement to move (price units)

public:
   void Init(CSymbolHelper *sym, int distance_points, int step_points)
     {
      m_sym       = sym;
      m_distance  = distance_points * m_sym.PointSize();
      m_step      = step_points * m_sym.PointSize();
      m_active    = false;
      m_direction = 0;
      m_stop      = 0.0;
     }

   // Places the initial stop at distance D on the opposite side of price.
   void Start(int direction, double bid, double ask)
     {
      m_direction = direction;
      m_stop = (direction > 0) ? m_sym.NormalizePrice(bid - m_distance)
                               : m_sym.NormalizePrice(ask + m_distance);
      m_active = true;
     }

   // Restores a persisted stop after a restart. Falls back to Start() when
   // the stored level is no longer on the valid side of the market.
   void Restore(int direction, double stop, double bid, double ask)
     {
      if(direction > 0 && stop > 0 && stop < bid)
        {
         m_direction = direction;
         m_stop = stop;
         m_active = true;
         return;
        }
      if(direction < 0 && stop > 0 && stop > ask)
        {
         m_direction = direction;
         m_stop = stop;
         m_active = true;
         return;
        }
      Start(direction, bid, ask);
     }

   // Ratchets the stop toward profit only (never retreats). Long trails on
   // Bid, short trails on Ask. Returns true when the stop moved.
   bool Update(double bid, double ask)
     {
      if(!m_active)
         return false;
      if(m_direction > 0)
        {
         double candidate = bid - m_distance;
         if(candidate - m_stop >= m_step)
           {
            m_stop = m_sym.NormalizePrice(candidate);
            return true;
           }
        }
      else
        {
         double candidate = ask + m_distance;
         if(m_stop - candidate >= m_step)
           {
            m_stop = m_sym.NormalizePrice(candidate);
            return true;
           }
        }
      return false;
     }

   // Reversal trigger: price retraced to the stop level.
   bool Triggered(double bid, double ask) const
     {
      if(!m_active)
         return false;
      if(m_direction > 0)
         return (bid <= m_stop);
      return (ask >= m_stop);
     }

   double StopLevel() const { return m_stop; }
   int    Direction() const { return m_direction; }
   bool   Active()    const { return m_active; }

   void Deactivate()
     {
      m_active    = false;
      m_direction = 0;
      m_stop      = 0.0;
     }
  };

#endif // TSR_TRAILING_ENGINE_MQH
