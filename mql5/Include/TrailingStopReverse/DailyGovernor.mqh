//+------------------------------------------------------------------+
//|                                                DailyGovernor.mqh |
//|  TrailingStopReverse - daily anchor, profit/loss & streak halts  |
//+------------------------------------------------------------------+
#ifndef TSR_DAILY_GOVERNOR_MQH
#define TSR_DAILY_GOVERNOR_MQH

enum ENUM_HALT_REASON
  {
   HALT_NONE          = 0,
   HALT_PROFIT_TARGET = 1,
   HALT_LOSS_PCT      = 2,
   HALT_LOSS_USD      = 3,
   HALT_CONSECUTIVE   = 4
  };

// State is persisted in terminal global variables (survive restarts, and are
// isolated per Strategy Tester pass), keyed by the EA magic number.
class CDailyGovernor
  {
private:
   long              m_magic;
   double            m_profit_pct;
   double            m_loss_pct;
   double            m_loss_usd;
   int               m_max_consec;
   int               m_consec_cooldown_sec; // >0: consecutive halt auto-resumes; 0: until next day

   string GvName(const string suffix) const
     {
      return StringFormat("TSR_%I64d_%s", m_magic, suffix);
     }
   double GvGet(const string suffix, double def) const
     {
      string name = GvName(suffix);
      if(GlobalVariableCheck(name))
         return GlobalVariableGet(name);
      return def;
     }
   void GvSet(const string suffix, double value) const
     {
      GlobalVariableSet(GvName(suffix), value);
     }

public:
   void Init(long magic, double profit_pct, double loss_pct,
             double loss_usd, int max_consec, int consec_cooldown_sec)
     {
      m_magic               = magic;
      m_profit_pct          = profit_pct;
      m_loss_pct            = loss_pct;
      m_loss_usd            = loss_usd;
      m_max_consec          = max_consec;
      m_consec_cooldown_sec = consec_cooldown_sec;
     }

   // Detects a server-day change; on a new day anchors the day-start balance
   // and clears the halt + consecutive-loss counter. Returns true once per day.
   bool CheckNewDay()
     {
      double today  = (double)((long)(TimeTradeServer() / 86400));
      double stored = GvGet("day", -1.0);
      if(stored == today)
         return false;
      GvSet("day", today);
      GvSet("anchor", AccountInfoDouble(ACCOUNT_BALANCE));
      GvSet("halt", (double)HALT_NONE);
      GvSet("consec", 0.0);
      return true;
     }

   double Anchor() const
     {
      return GvGet("anchor", AccountInfoDouble(ACCOUNT_BALANCE));
     }

   // Daily P/L includes floating profit: equity vs day-start balance.
   double DailyPnL() const
     {
      return AccountInfoDouble(ACCOUNT_EQUITY) - Anchor();
     }

   int ConsecutiveLosses() const { return (int)GvGet("consec", 0.0); }

   ENUM_HALT_REASON HaltReason() const
     {
      return (ENUM_HALT_REASON)(int)GvGet("halt", 0.0);
     }

   bool IsHalted() const { return (HaltReason() != HALT_NONE); }

   // Evaluates all circuit breakers and latches the first breached one.
   // Once halted, the halt persists until the next server day.
   ENUM_HALT_REASON Evaluate()
     {
      ENUM_HALT_REASON current = HaltReason();
      if(current != HALT_NONE)
         return current;
      double anchor = Anchor();
      double pnl = DailyPnL();
      if(m_profit_pct > 0 && anchor > 0 && pnl >= anchor * m_profit_pct / 100.0)
        {
         GvSet("halt", (double)HALT_PROFIT_TARGET);
         return HALT_PROFIT_TARGET;
        }
      if(m_loss_pct > 0 && anchor > 0 && pnl <= -anchor * m_loss_pct / 100.0)
        {
         GvSet("halt", (double)HALT_LOSS_PCT);
         return HALT_LOSS_PCT;
        }
      if(m_loss_usd > 0 && pnl <= -m_loss_usd)
        {
         GvSet("halt", (double)HALT_LOSS_USD);
         return HALT_LOSS_USD;
        }
      if(m_max_consec > 0 && ConsecutiveLosses() >= m_max_consec)
        {
         GvSet("halt", (double)HALT_CONSECUTIVE);
         GvSet("halt_time", (double)TimeTradeServer()); // start the cooldown clock
         return HALT_CONSECUTIVE;
        }
      return HALT_NONE;
     }

   // The consecutive-loss breaker can auto-expire after a cooldown instead of
   // halting until the next server day. Clears the halt and resets the streak
   // counter once the cooldown elapses. Returns true the moment it resumes.
   bool CheckCooldown()
     {
      if(HaltReason() != HALT_CONSECUTIVE || m_consec_cooldown_sec <= 0)
         return false;
      double t0 = GvGet("halt_time", 0.0);
      if(t0 <= 0)
         return false;
      if((double)TimeTradeServer() - t0 < m_consec_cooldown_sec)
         return false;
      GvSet("halt", (double)HALT_NONE);
      GvSet("consec", 0.0);
      GvSet("halt_time", 0.0);
      return true;
     }

   // True while a consecutive-loss halt is running its cooldown (vs. a
   // day-long loss/profit halt that persists until the next server day).
   bool CooldownActive() const
     {
      return (HaltReason() == HALT_CONSECUTIVE && m_consec_cooldown_sec > 0);
     }

   // Seconds left before the cooldown resumes trading (0 when not applicable).
   int CooldownRemaining() const
     {
      if(!CooldownActive())
         return 0;
      double t0 = GvGet("halt_time", 0.0);
      if(t0 <= 0)
         return 0;
      double left = m_consec_cooldown_sec - ((double)TimeTradeServer() - t0);
      return (left > 0) ? (int)left : 0;
     }

   void RegisterClosedTrade(double profit)
     {
      if(profit < 0)
         GvSet("consec", ConsecutiveLosses() + 1.0);
      else
         GvSet("consec", 0.0);
     }

   string HaltReasonText() const
     {
      switch(HaltReason())
        {
         case HALT_PROFIT_TARGET: return "daily profit target reached";
         case HALT_LOSS_PCT:      return "daily loss limit (percent) reached";
         case HALT_LOSS_USD:      return "daily loss limit (USD) reached";
         case HALT_CONSECUTIVE:   return "max consecutive losing reversals reached";
        }
      return "";
     }
  };

#endif // TSR_DAILY_GOVERNOR_MQH
