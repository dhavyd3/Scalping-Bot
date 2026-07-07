//+------------------------------------------------------------------+
//|                                                 TradeManager.mqh |
//|   TrailingStopReverse - netting open/close/modify with retries   |
//+------------------------------------------------------------------+
#ifndef TSR_TRADE_MANAGER_MQH
#define TSR_TRADE_MANAGER_MQH

#include <Trade\Trade.mqh>
#include "SymbolHelper.mqh"

class CTradeManager
  {
private:
   CTrade            m_trade;
   CSymbolHelper    *m_sym;
   long              m_magic;
   int               m_retries;

   // Selects our position (symbol + magic) so PositionGet* calls read it.
   // Works on both netting and hedging accounts; the EA never holds more
   // than one position because it always closes before reversing.
   bool SelectPosition()
     {
      int total = PositionsTotal();
      for(int i = 0; i < total; i++)
        {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0)
            continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym.Name()
            && PositionGetInteger(POSITION_MAGIC) == m_magic)
            return true;
        }
      return false;
     }

public:
   void Init(CSymbolHelper *sym, long magic, int slippage_points)
     {
      m_sym     = sym;
      m_magic   = magic;
      m_retries = 3;
      m_trade.SetExpertMagicNumber(magic);
      m_trade.SetDeviationInPoints(slippage_points);
      m_trade.SetTypeFillingBySymbol(m_sym.Name());
      m_trade.SetAsyncMode(false);
     }

   bool HasPosition() { return SelectPosition(); }

   int Direction()
     {
      if(!SelectPosition())
         return 0;
      return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
     }

   double   Volume()     { return SelectPosition() ? PositionGetDouble(POSITION_VOLUME) : 0.0; }
   double   Entry()      { return SelectPosition() ? PositionGetDouble(POSITION_PRICE_OPEN) : 0.0; }
   double   CurrentSL()  { return SelectPosition() ? PositionGetDouble(POSITION_SL) : 0.0; }
   long     PositionId() { return SelectPosition() ? PositionGetInteger(POSITION_IDENTIFIER) : 0; }
   datetime OpenTime()   { return SelectPosition() ? (datetime)PositionGetInteger(POSITION_TIME) : 0; }

   double FloatingProfit()
     {
      if(!SelectPosition())
         return 0.0;
      return PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }

   // Opens a market position. sl == 0 means no broker stop-loss.
   bool Open(int direction, double volume, double sl)
     {
      for(int attempt = 0; attempt < m_retries; attempt++)
        {
         double price = (direction > 0) ? m_sym.Ask() : m_sym.Bid();
         bool ok = (direction > 0)
                   ? m_trade.Buy(volume, m_sym.Name(), price, sl, 0.0)
                   : m_trade.Sell(volume, m_sym.Name(), price, sl, 0.0);
         if(ok)
            return true;
         uint rc = m_trade.ResultRetcode();
         if(rc == TRADE_RETCODE_INVALID_STOPS && sl != 0.0)
           {
            // Retry without the broker SL backup; the virtual stop still governs.
            sl = 0.0;
            continue;
           }
         if(rc == TRADE_RETCODE_REQUOTE || rc == TRADE_RETCODE_PRICE_CHANGED
            || rc == TRADE_RETCODE_PRICE_OFF || rc == TRADE_RETCODE_CONNECTION
            || rc == TRADE_RETCODE_TOO_MANY_REQUESTS || rc == TRADE_RETCODE_TIMEOUT)
           {
            Sleep(250);
            continue;
           }
         Print("TSR open failed: ", rc, " ", m_trade.ResultRetcodeDescription());
         return false;
        }
      return false;
     }

   // Closes the current position; returns true only when confirmed flat.
   bool Close()
     {
      for(int attempt = 0; attempt < m_retries; attempt++)
        {
         if(!SelectPosition())
            return true; // already flat (e.g. broker backup SL fired)
         ulong ticket = (ulong)PositionGetInteger(POSITION_TICKET);
         if(m_trade.PositionClose(ticket) && !SelectPosition())
            return true;
         Sleep(250);
        }
      return !SelectPosition();
     }

   bool ModifySL(double sl)
     {
      if(!SelectPosition())
         return false;
      ulong ticket = (ulong)PositionGetInteger(POSITION_TICKET);
      double tp = PositionGetDouble(POSITION_TP);
      return m_trade.PositionModify(ticket, sl, tp);
     }
  };

#endif // TSR_TRADE_MANAGER_MQH
