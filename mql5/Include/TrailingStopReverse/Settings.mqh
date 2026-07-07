//+------------------------------------------------------------------+
//|                                                     Settings.mqh |
//|          TrailingStopReverse - input configuration & validation  |
//+------------------------------------------------------------------+
#ifndef TSR_SETTINGS_MQH
#define TSR_SETTINGS_MQH

enum ENUM_FIRST_DIRECTION
  {
   FIRST_DIR_BUY  = 0,   // Buy
   FIRST_DIR_SELL = 1    // Sell
  };

struct SSettings
  {
   string            symbol;
   double            fixed_lot;
   bool              use_dynamic_lots;
   string            lot_tiers;
   double            lot_step_per_500;
   int               distance_points;
   int               trailing_step_points;
   long              magic;
   int               first_direction;          // +1 buy, -1 sell
   double            max_daily_loss_usd;       // 0 = disabled
   double            daily_profit_target_pct;  // 0 = disabled
   double            daily_loss_limit_pct;     // 0 = disabled
   int               max_consecutive_reversals;// 0 = disabled
   bool              use_broker_sl_backup;
   int               slippage_points;
  };

// Returns an empty string when valid, otherwise the problem description.
string SettingsValidate(const SSettings &s)
  {
   if(StringLen(s.symbol) == 0)
      return "symbol must not be empty";
   if(!s.use_dynamic_lots && s.fixed_lot <= 0)
      return "LotSize must be > 0 when UseDynamicLots=false";
   if(s.use_dynamic_lots && StringLen(s.lot_tiers) == 0)
      return "LotTiers must not be empty when UseDynamicLots=true";
   if(s.use_dynamic_lots && s.lot_step_per_500 <= 0)
      return "LotStepPer500 must be > 0 when UseDynamicLots=true";
   if(s.distance_points <= 0)
      return "Distance_Points must be > 0";
   if(s.trailing_step_points < 1)
      return "TrailingStep_Points must be >= 1";
   if(s.trailing_step_points > s.distance_points)
      return "TrailingStep_Points must not exceed Distance_Points";
   if(s.magic <= 0)
      return "MagicNumber must be > 0";
   if(s.max_daily_loss_usd < 0)
      return "MaxDailyLossUSD must be >= 0";
   if(s.daily_profit_target_pct < 0 || s.daily_loss_limit_pct < 0)
      return "daily percent limits must be >= 0";
   if(s.max_consecutive_reversals < 0)
      return "MaxConsecutiveReversals must be >= 0";
   if(s.slippage_points < 0)
      return "SlippagePoints must be >= 0";
   return "";
  }

#endif // TSR_SETTINGS_MQH
