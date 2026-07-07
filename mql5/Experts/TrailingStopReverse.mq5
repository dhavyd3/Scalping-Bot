//+------------------------------------------------------------------+
//|                                          TrailingStopReverse.mq5 |
//|  Always-in-the-market trailing stop & reverse EA (netting model) |
//|                                                                  |
//|  Maintains a virtual stop at Distance_Points on the opposite     |
//|  side of price. The stop only ratchets toward profit; when price |
//|  retraces to touch it, the position is closed and an opposite    |
//|  position is opened immediately. Daily circuit breakers halt     |
//|  trading until the next server day. See docs/strategy.md.        |
//+------------------------------------------------------------------+
#property copyright "Scalper EA"
#property link      ""
#property version   "1.00"
#property description "Trailing stop & reverse EA with daily circuit breakers"

#include <TrailingStopReverse\Settings.mqh>
#include <TrailingStopReverse\SymbolHelper.mqh>
#include <TrailingStopReverse\RiskManager.mqh>
#include <TrailingStopReverse\TrailingEngine.mqh>
#include <TrailingStopReverse\DailyGovernor.mqh>
#include <TrailingStopReverse\TradeManager.mqh>
#include <TrailingStopReverse\Journal.mqh>

//--- inputs -------------------------------------------------------------
input group "Trading"
input string InpSymbol            = "XAUUSDm";  // Symbol (empty = chart symbol)
input int    Distance_Points      = 1260;       // Trailing distance D (points)
input int    TrailingStep_Points  = 10;         // Min improvement before the stop moves (points)
input ENUM_FIRST_DIRECTION FirstTradeDirection = FIRST_DIR_BUY; // First trade direction
input long   MagicNumber          = 70707;      // Magic number (unique per chart)
input int    SlippagePoints       = 30;         // Max deviation (points)
input bool   UseBrokerSLBackup    = true;       // Mirror virtual stop into a broker SL

input group "Lot sizing"
input bool   UseDynamicLots       = true;       // Balance-tiered lots
input string LotTiers             = "500:0.02,1000:0.03,1500:0.05"; // cap:lot,...
input double LotStepPer500        = 0.02;       // Added per extra $500 above the last tier
input double LotSize              = 0.01;       // Fixed lot when UseDynamicLots=false

input group "Circuit breakers"
input double DailyProfitTargetPct     = 50.0;   // Halt at +X% of day-start balance (0=off)
input double DailyLossLimitPct        = 50.0;   // Halt at -X% of day-start balance (0=off)
input double MaxDailyLossUSD          = 0.0;    // Halt at -X USD for the day (0=off)
input int    MaxConsecutiveReversals  = 10;     // Halt after N losing reversals in a row (0=off)
input int    ConsecutiveCooldownMin    = 30;    // Auto-resume N min after a consecutive-reversal halt (0=until next day)

//--- module instances ---------------------------------------------------
SSettings       g_cfg;
CSymbolHelper   g_sym;
CRiskManager    g_risk;
CTrailingEngine g_engine;
CDailyGovernor  g_gov;
CTradeManager   g_trade;
CJournal        g_journal;

bool     g_warned_disabled   = false;
bool     g_halt_logged       = false;
bool     g_open_fail_logged  = false;
datetime g_next_open_attempt = 0;
datetime g_next_sl_attempt   = 0;

//--- persisted runtime state (terminal global variables) -----------------
string GvName(const string suffix)
  {
   return StringFormat("TSR_%I64d_%s", MagicNumber, suffix);
  }
double GvGet(const string suffix, double def)
  {
   string name = GvName(suffix);
   return GlobalVariableCheck(name) ? GlobalVariableGet(name) : def;
  }
void   SaveStopGV(double v)   { GlobalVariableSet(GvName("vstop"), v); }
double LoadStopGV()           { return GvGet("vstop", 0.0); }
void   SaveDirGV(int d)       { GlobalVariableSet(GvName("lastdir"), d); }
int    LoadDirGV()            { return (int)GvGet("lastdir", 0.0); }
void   SavePosIdGV(double v)  { GlobalVariableSet(GvName("posid"), v); }
long   LoadPosIdGV()          { return (long)GvGet("posid", 0.0); }
// Intended direction of the next position while flat: keeps the reversal
// sequence intact when an open attempt fails and is retried later.
void   SaveNextDirGV(int d)   { GlobalVariableSet(GvName("nextdir"), d); }
int    LoadNextDirGV()        { return (int)GvGet("nextdir", 0.0); }

double DistancePrice() { return Distance_Points * g_sym.PointSize(); }

//+------------------------------------------------------------------+
int OnInit()
  {
   g_cfg.symbol                    = (StringLen(InpSymbol) > 0) ? InpSymbol : _Symbol;
   g_cfg.fixed_lot                 = LotSize;
   g_cfg.use_dynamic_lots          = UseDynamicLots;
   g_cfg.lot_tiers                 = LotTiers;
   g_cfg.lot_step_per_500          = LotStepPer500;
   g_cfg.distance_points           = Distance_Points;
   g_cfg.trailing_step_points      = TrailingStep_Points;
   g_cfg.magic                     = MagicNumber;
   g_cfg.first_direction           = (FirstTradeDirection == FIRST_DIR_BUY) ? 1 : -1;
   g_cfg.max_daily_loss_usd        = MaxDailyLossUSD;
   g_cfg.daily_profit_target_pct   = DailyProfitTargetPct;
   g_cfg.daily_loss_limit_pct      = DailyLossLimitPct;
   g_cfg.max_consecutive_reversals = MaxConsecutiveReversals;
   g_cfg.use_broker_sl_backup      = UseBrokerSLBackup;
   g_cfg.slippage_points           = SlippagePoints;

   string err = SettingsValidate(g_cfg);
   if(err != "")
     {
      Print("TrailingStopReverse: invalid inputs - ", err);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!g_sym.Init(g_cfg.symbol))
     {
      Print("TrailingStopReverse: unknown symbol '", g_cfg.symbol, "'");
      return INIT_FAILED;
     }
   if(!g_risk.Init(GetPointer(g_sym), UseDynamicLots, LotSize, LotTiers, LotStepPer500))
     {
      Print("TrailingStopReverse: cannot parse LotTiers '", LotTiers, "'");
      return INIT_PARAMETERS_INCORRECT;
     }
   g_engine.Init(GetPointer(g_sym), Distance_Points, TrailingStep_Points);
   g_gov.Init(MagicNumber, DailyProfitTargetPct, DailyLossLimitPct,
              MaxDailyLossUSD, MaxConsecutiveReversals,
              (ConsecutiveCooldownMin > 0) ? ConsecutiveCooldownMin * 60 : 0);
   g_trade.Init(GetPointer(g_sym), MagicNumber, SlippagePoints);
   g_journal.Init(MagicNumber, g_sym.PriceDigits());

   int stops = g_sym.StopsLevelPoints();
   if(stops > 0 && Distance_Points <= stops)
      g_journal.LogEvent(StringFormat(
         "WARNING: Distance_Points (%d) <= broker stops level (%d); the broker SL backup will be rejected, the virtual stop still governs reversals",
         Distance_Points, stops));

   // Safety-net timer: keeps halt logic and state publishing alive when
   // chart ticks are sparse (thin market, symbol != chart symbol).
   EventSetTimer(1);

   g_journal.LogEvent(StringFormat("EA initialized on %s (magic %I64d)",
                                   g_cfg.symbol, MagicNumber));
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   EventKillTimer();
   PublishState(true, false);
   g_journal.LogEvent(StringFormat("EA stopped (deinit reason %d); open position (if any) stays with the broker SL backup", reason));
  }

void OnTick()  { Process(); }
void OnTimer() { Process(); }

//+------------------------------------------------------------------+
//| Main decision loop - runs on every tick (and 1s timer)           |
//+------------------------------------------------------------------+
void Process()
  {
   if(!g_sym.HasQuotes())
      return;

   bool can_trade = (TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) != 0)
                    && (MQLInfoInteger(MQL_TRADE_ALLOWED) != 0)
                    && g_sym.TradingEnabled();

   if(g_gov.CheckNewDay())
     {
      g_halt_logged = false;
      g_journal.LogEvent(StringFormat("new trading day: anchor balance %.2f", g_gov.Anchor()));
     }

   if(g_gov.CheckCooldown())
     {
      g_halt_logged = false;
      g_journal.LogEvent("consecutive-reversal cooldown elapsed; trading resumed");
     }

   if(g_gov.Evaluate() != HALT_NONE)
     {
      HandleHalt(can_trade);
      PublishState(true, true);
      return;
     }

   if(!can_trade)
     {
      if(!g_warned_disabled)
        {
         g_journal.LogEvent("trading not allowed (terminal/EA/symbol) - waiting");
         g_warned_disabled = true;
        }
      PublishState(false, true);
      return;
     }
   g_warned_disabled = false;

   if(!g_trade.HasPosition())
     {
      int dir = NextDirectionWhenFlat();
      // An externally closed trade may have tripped a breaker: re-check
      // before re-entering the market.
      if(g_gov.Evaluate() != HALT_NONE)
        {
         HandleHalt(can_trade);
         PublishState(true, true);
         return;
        }
      TryOpen(dir);
      PublishState(true, true);
      return;
     }

   int dir = g_trade.Direction();
   if(!g_engine.Active() || g_engine.Direction() != dir)
     {
      // Restart recovery: restore the persisted stop or re-derive it.
      g_engine.Restore(dir, LoadStopGV(), g_sym.Bid(), g_sym.Ask());
      SaveStopGV(g_engine.StopLevel());
      SaveDirGV(dir);
      SavePosIdGV((double)g_trade.PositionId());
      g_journal.LogEvent(StringFormat("trailing stop restored at %s",
                         DoubleToString(g_engine.StopLevel(), g_sym.PriceDigits())));
     }

   double bid = g_sym.Bid();
   double ask = g_sym.Ask();

   if(g_engine.Triggered(bid, ask))
     {
      DoReverse(dir);
      PublishState(true, true);
      return;
     }

   if(g_engine.Update(bid, ask))
      SaveStopGV(g_engine.StopLevel());
   if(UseBrokerSLBackup)
      SyncBrokerSL();

   PublishState(false, true);
  }

//+------------------------------------------------------------------+
//| Direction for a new position when flat. A non-zero persisted     |
//| direction means the previous position was closed outside our     |
//| control (broker backup SL, stop-out, manual close): journal it   |
//| and continue the strategy by reversing.                          |
//+------------------------------------------------------------------+
int NextDirectionWhenFlat()
  {
   int last = LoadDirGV();
   if(last == 0)
     {
      // A pending reversal whose open attempt failed earlier takes priority
      // over a fresh FirstTradeDirection start.
      int pending = LoadNextDirGV();
      if(pending != 0)
         return pending;
      return (FirstTradeDirection == FIRST_DIR_BUY) ? 1 : -1;
     }

   long pos_id = LoadPosIdGV();
   double profit = 0.0, open_p = 0.0, lots = 0.0, close_p = 0.0;
   datetime open_t = 0, close_t = 0;
   if(ClosedPositionSummary(pos_id, profit, open_t, open_p, lots, close_t, close_p))
     {
      g_gov.RegisterClosedTrade(profit);
      g_journal.LogTrade(open_t, close_t, (last > 0) ? "long" : "short", lots,
                         open_p, close_p, profit, "external close (SL/stop-out/manual)",
                         g_gov.ConsecutiveLosses(), g_gov.DailyPnL(),
                         AccountInfoDouble(ACCOUNT_BALANCE));
     }
   else
      g_journal.LogEvent("position closed externally; deal history unavailable");

   g_engine.Deactivate();
   SaveStopGV(0.0);
   SaveDirGV(0);
   SavePosIdGV(0.0);
   return -last;
  }

//+------------------------------------------------------------------+
//| Open a new position with the tiered lot and mirrored stop        |
//+------------------------------------------------------------------+
void TryOpen(int dir)
  {
   if(g_next_open_attempt > 0 && TimeCurrent() < g_next_open_attempt)
     {
      SaveNextDirGV(dir);
      return;
     }

   double lot = g_risk.LotFor(AccountInfoDouble(ACCOUNT_BALANCE));
   double bid = g_sym.Bid();
   double ask = g_sym.Ask();
   double vstop = (dir > 0) ? g_sym.NormalizePrice(bid - DistancePrice())
                            : g_sym.NormalizePrice(ask + DistancePrice());
   double sl = (UseBrokerSLBackup && BrokerSLValid(dir, vstop)) ? vstop : 0.0;

   if(!g_trade.Open(dir, lot, sl))
     {
      // Remember the intended direction and throttle retries (market closed,
      // no money, ...). Only the first failure of an episode is journaled.
      SaveNextDirGV(dir);
      g_next_open_attempt = TimeCurrent() + 10;
      if(!g_open_fail_logged)
        {
         g_journal.LogEvent(StringFormat("ERROR: open %s %.2f lots failed; retrying every ~10s",
                                         (dir > 0) ? "long" : "short", lot));
         g_open_fail_logged = true;
        }
      return;
     }
   g_next_open_attempt = 0;
   g_open_fail_logged = false;
   SaveNextDirGV(0);

   g_engine.Start(dir, g_sym.Bid(), g_sym.Ask());
   SaveStopGV(g_engine.StopLevel());
   SaveDirGV(dir);
   SavePosIdGV((double)g_trade.PositionId());
   g_journal.LogEvent(StringFormat("opened %s %.2f lots @ %s, virtual stop %s",
                      (dir > 0) ? "long" : "short", lot,
                      DoubleToString(g_trade.Entry(), g_sym.PriceDigits()),
                      DoubleToString(g_engine.StopLevel(), g_sym.PriceDigits())));
  }

//+------------------------------------------------------------------+
//| Close the current position and immediately open the opposite one |
//+------------------------------------------------------------------+
void DoReverse(int dir)
  {
   long pos_id     = g_trade.PositionId();
   datetime open_t = g_trade.OpenTime();
   double entry    = g_trade.Entry();
   double lots     = g_trade.Volume();

   if(!g_trade.Close())
     {
      // Never open the reverse while the old position may still exist.
      g_journal.LogEvent("ERROR: reversal close failed; retrying next tick");
      return;
     }

   double profit = 0.0, open_p = entry, close_p = 0.0, hlots = lots;
   datetime hopen_t = open_t, close_t = 0;
   if(!ClosedPositionSummary(pos_id, profit, hopen_t, open_p, hlots, close_t, close_p))
     {
      close_p = (dir > 0) ? g_sym.Bid() : g_sym.Ask();
      close_t = TimeTradeServer();
     }
   g_gov.RegisterClosedTrade(profit);
   g_journal.LogTrade(hopen_t, close_t, (dir > 0) ? "long" : "short", hlots,
                      open_p, close_p, profit, "reversal",
                      g_gov.ConsecutiveLosses(), g_gov.DailyPnL(),
                      AccountInfoDouble(ACCOUNT_BALANCE));

   g_engine.Deactivate();
   SaveStopGV(0.0);
   SaveDirGV(0);
   SavePosIdGV(0.0);

   // The realized loss may have tripped a breaker: re-check before re-entering.
   if(g_gov.Evaluate() != HALT_NONE)
     {
      g_journal.LogEvent("circuit breaker tripped after reversal close: " + g_gov.HaltReasonText());
      g_halt_logged = true;
      return;
     }
   TryOpen(-dir);
  }

//+------------------------------------------------------------------+
//| A circuit breaker is latched: flatten and wait for the next day  |
//+------------------------------------------------------------------+
void HandleHalt(bool can_trade)
  {
   if(!g_halt_logged)
     {
      if(g_gov.CooldownActive())
         g_journal.LogEvent(StringFormat("trading paused ~%d min (cooldown): %s",
                            ConsecutiveCooldownMin, g_gov.HaltReasonText()));
      else
         g_journal.LogEvent("trading halted until next day: " + g_gov.HaltReasonText());
      g_halt_logged = true;
     }
   if(!g_trade.HasPosition() || !can_trade)
      return;

   long pos_id     = g_trade.PositionId();
   datetime open_t = g_trade.OpenTime();
   int dir         = g_trade.Direction();
   double lots     = g_trade.Volume();
   double entry    = g_trade.Entry();

   if(!g_trade.Close())
     {
      g_journal.LogEvent("ERROR: halt close failed; retrying next tick");
      return;
     }

   double profit = 0.0, open_p = entry, close_p = 0.0, hlots = lots;
   datetime hopen_t = open_t, close_t = 0;
   if(!ClosedPositionSummary(pos_id, profit, hopen_t, open_p, hlots, close_t, close_p))
     {
      close_p = (dir > 0) ? g_sym.Bid() : g_sym.Ask();
      close_t = TimeTradeServer();
     }
   g_gov.RegisterClosedTrade(profit);
   g_journal.LogTrade(hopen_t, close_t, (dir > 0) ? "long" : "short", hlots,
                      open_p, close_p, profit, "halt: " + g_gov.HaltReasonText(),
                      g_gov.ConsecutiveLosses(), g_gov.DailyPnL(),
                      AccountInfoDouble(ACCOUNT_BALANCE));

   g_engine.Deactivate();
   SaveStopGV(0.0);
   SaveDirGV(0);
   SavePosIdGV(0.0);
   SaveNextDirGV(0); // next day starts fresh with FirstTradeDirection
  }

//+------------------------------------------------------------------+
//| Round-trip summary of a closed position from the deal history    |
//+------------------------------------------------------------------+
bool ClosedPositionSummary(long pos_id, double &profit,
                           datetime &open_time, double &open_price, double &lots,
                           datetime &close_time, double &close_price)
  {
   profit = 0.0;
   close_price = 0.0;
   close_time = 0;
   if(pos_id <= 0 || !HistorySelectByPosition(pos_id))
      return false;
   int deals = HistoryDealsTotal();
   if(deals == 0)
      return false;
   for(int i = 0; i < deals; i++)
     {
      ulong dt = HistoryDealGetTicket(i);
      if(dt == 0)
         continue;
      profit += HistoryDealGetDouble(dt, DEAL_PROFIT)
              + HistoryDealGetDouble(dt, DEAL_COMMISSION)
              + HistoryDealGetDouble(dt, DEAL_SWAP)
              + HistoryDealGetDouble(dt, DEAL_FEE);
      ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(dt, DEAL_ENTRY);
      if(entry == DEAL_ENTRY_IN)
        {
         open_time  = (datetime)HistoryDealGetInteger(dt, DEAL_TIME);
         open_price = HistoryDealGetDouble(dt, DEAL_PRICE);
         lots       = HistoryDealGetDouble(dt, DEAL_VOLUME);
        }
      if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
        {
         close_time  = (datetime)HistoryDealGetInteger(dt, DEAL_TIME);
         close_price = HistoryDealGetDouble(dt, DEAL_PRICE);
        }
     }
   return (close_time > 0);
  }

//+------------------------------------------------------------------+
//| Broker SL backup helpers                                         |
//+------------------------------------------------------------------+
bool BrokerSLValid(int dir, double sl)
  {
   double stops  = g_sym.StopsLevelPoints() * g_sym.PointSize();
   double buffer = 2.0 * g_sym.TickSize();
   if(dir > 0)
      return (g_sym.Bid() - sl >= stops + buffer);
   return (sl - g_sym.Ask() >= stops + buffer);
  }

void SyncBrokerSL()
  {
   if(!g_engine.Active() || !g_trade.HasPosition())
      return;
   if(g_next_sl_attempt > 0 && TimeCurrent() < g_next_sl_attempt)
      return;
   int dir = g_engine.Direction();
   double target = g_engine.StopLevel();
   if(!BrokerSLValid(dir, target))
      return;
   double current = g_trade.CurrentSL();
   if(MathAbs(target - current) < g_sym.TickSize() / 2.0)
      return;
   if(current > 0)
     {
      // Do not modify orders inside the broker freeze zone.
      double freeze = g_sym.FreezeLevelPoints() * g_sym.PointSize();
      if(freeze > 0)
        {
         if(dir > 0 && g_sym.Bid() - current <= freeze)
            return;
         if(dir < 0 && current - g_sym.Ask() <= freeze)
            return;
        }
     }
   // Failure is non-fatal (the virtual stop still governs the reversal);
   // back off a few seconds so a rejecting server is not hammered every tick.
   if(!g_trade.ModifySL(target))
      g_next_sl_attempt = TimeCurrent() + 5;
   else
      g_next_sl_attempt = 0;
  }

//+------------------------------------------------------------------+
//| Live state snapshot for the dashboard (state_<magic>.json)       |
//+------------------------------------------------------------------+
void PublishState(bool force, bool running)
  {
   bool has_pos = g_trade.HasPosition();
   int dir = has_pos ? g_trade.Direction() : 0;
   int d = g_sym.PriceDigits();
   double anchor = g_gov.Anchor();
   double dpnl = g_gov.DailyPnL();
   double target_usd = (DailyProfitTargetPct > 0) ? anchor * DailyProfitTargetPct / 100.0 : 0.0;
   double loss_usd   = (DailyLossLimitPct > 0) ? anchor * DailyLossLimitPct / 100.0 : 0.0;
   string side = has_pos ? ((dir > 0) ? "long" : "short") : "flat";

   string json = "{";
   json += "\"updated_at\":\"" + TimeToString(TimeLocal(), TIME_DATE | TIME_SECONDS) + "\",";
   json += "\"server_time\":\"" + TimeToString(TimeTradeServer(), TIME_DATE | TIME_SECONDS) + "\",";
   json += "\"ea_running\":" + (running ? "true" : "false") + ",";
   json += "\"symbol\":\"" + g_sym.Name() + "\",";
   json += "\"magic\":" + (string)MagicNumber + ",";
   json += "\"position\":{";
   json += "\"side\":\"" + side + "\",";
   json += "\"volume\":" + DoubleToString(has_pos ? g_trade.Volume() : 0.0, 2) + ",";
   json += "\"entry\":" + DoubleToString(has_pos ? g_trade.Entry() : 0.0, d) + ",";
   json += "\"floating_profit\":" + DoubleToString(has_pos ? g_trade.FloatingProfit() : 0.0, 2);
   json += "},";
   json += "\"virtual_stop\":" + DoubleToString(g_engine.Active() ? g_engine.StopLevel() : 0.0, d) + ",";
   json += "\"distance_points\":" + (string)Distance_Points + ",";
   json += "\"bid\":" + DoubleToString(g_sym.Bid(), d) + ",";
   json += "\"ask\":" + DoubleToString(g_sym.Ask(), d) + ",";
   json += "\"spread_points\":" + DoubleToString(g_sym.SpreadPoints(), 1) + ",";
   json += "\"day_anchor\":" + DoubleToString(anchor, 2) + ",";
   json += "\"daily_pnl\":" + DoubleToString(dpnl, 2) + ",";
   json += "\"daily_pnl_pct\":" + DoubleToString((anchor > 0) ? dpnl / anchor * 100.0 : 0.0, 2) + ",";
   json += "\"profit_target_usd\":" + DoubleToString(target_usd, 2) + ",";
   json += "\"loss_limit_usd\":" + DoubleToString(loss_usd, 2) + ",";
   json += "\"max_daily_loss_usd\":" + DoubleToString(MaxDailyLossUSD, 2) + ",";
   json += "\"halted\":" + (g_gov.IsHalted() ? "true" : "false") + ",";
   json += "\"halt_reason\":\"" + g_gov.HaltReasonText() + "\",";
   json += "\"consecutive_losses\":" + (string)g_gov.ConsecutiveLosses() + ",";
   json += "\"max_consecutive_reversals\":" + (string)MaxConsecutiveReversals + ",";
   json += "\"cooldown_remaining_sec\":" + (string)g_gov.CooldownRemaining() + ",";
   json += "\"balance\":" + DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE), 2) + ",";
   json += "\"equity\":" + DoubleToString(AccountInfoDouble(ACCOUNT_EQUITY), 2) + ",";
   json += "\"next_lot\":" + DoubleToString(g_risk.LotFor(AccountInfoDouble(ACCOUNT_BALANCE)), 2);
   json += "}";
   g_journal.WriteState(json, force);
  }
//+------------------------------------------------------------------+
