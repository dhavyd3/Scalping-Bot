//+------------------------------------------------------------------+
//|                                                      Journal.mqh |
//|  TrailingStopReverse - CSV trade journal, event log, live state  |
//+------------------------------------------------------------------+
#ifndef TSR_JOURNAL_MQH
#define TSR_JOURNAL_MQH

// Writes under <terminal data folder>\MQL5\Files\ScalperEA\ :
//   trades_<magic>.csv  - one row per closed trade (dashboard data source)
//   events_<magic>.log  - human-readable event log
//   state_<magic>.json  - live snapshot, rewritten at most ~1x/second
class CJournal
  {
private:
   long              m_magic;
   int               m_digits;
   string            m_dir;
   string            m_trades;
   string            m_events;
   string            m_state;
   datetime          m_last_state;

   void EnsureTradesHeader()
     {
      if(FileIsExist(m_trades))
         return;
      int h = FileOpen(m_trades, FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_SHARE_READ, ',');
      if(h == INVALID_HANDLE)
         return;
      FileWrite(h, "open_time", "close_time", "direction", "lots", "open_price",
                "close_price", "profit", "reason", "consecutive_losses",
                "daily_pnl", "balance");
      FileClose(h);
     }

public:
   void Init(long magic, int price_digits)
     {
      m_magic      = magic;
      m_digits     = price_digits;
      m_dir        = "ScalperEA";
      m_trades     = m_dir + "\\trades_" + (string)m_magic + ".csv";
      m_events     = m_dir + "\\events_" + (string)m_magic + ".log";
      m_state      = m_dir + "\\state_" + (string)m_magic + ".json";
      m_last_state = 0;
      FolderCreate(m_dir);
      EnsureTradesHeader();
     }

   void LogTrade(datetime open_time, datetime close_time, const string direction,
                 double lots, double open_price, double close_price, double profit,
                 const string reason, int consec, double daily_pnl, double balance)
     {
      EnsureTradesHeader();
      int h = FileOpen(m_trades, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_SHARE_READ, ',');
      if(h == INVALID_HANDLE)
        {
         Print("TSR journal: cannot open ", m_trades, " err=", GetLastError());
         return;
        }
      FileSeek(h, 0, SEEK_END);
      FileWrite(h,
                TimeToString(open_time, TIME_DATE | TIME_SECONDS),
                TimeToString(close_time, TIME_DATE | TIME_SECONDS),
                direction,
                DoubleToString(lots, 2),
                DoubleToString(open_price, m_digits),
                DoubleToString(close_price, m_digits),
                DoubleToString(profit, 2),
                reason,
                IntegerToString(consec),
                DoubleToString(daily_pnl, 2),
                DoubleToString(balance, 2));
      FileClose(h);
     }

   void LogEvent(const string text)
     {
      int h = FileOpen(m_events, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ);
      if(h != INVALID_HANDLE)
        {
         FileSeek(h, 0, SEEK_END);
         FileWriteString(h, TimeToString(TimeTradeServer(), TIME_DATE | TIME_SECONDS)
                         + " | " + text + "\r\n");
         FileClose(h);
        }
      Print("TSR: ", text);
     }

   // Rewrites the live state file; throttled to one write per second unless forced.
   void WriteState(const string json, bool force = false)
     {
      datetime now = TimeLocal();
      if(!force && now == m_last_state)
         return;
      m_last_state = now;
      int h = FileOpen(m_state, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ);
      if(h == INVALID_HANDLE)
         return;
      FileWriteString(h, json);
      FileClose(h);
     }
  };

#endif // TSR_JOURNAL_MQH
