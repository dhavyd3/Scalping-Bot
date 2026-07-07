# TrailingStopReverse — Strategy Specification

## Concept

The EA is **always in exactly one net position** (long or short) on a single symbol
(default `XAUUSDm`). There is no take-profit and no classic stop-loss exit: the only
exit is a **reversal**.

A virtual trailing stop is maintained at a fixed distance `D = Distance_Points`
(default 70 points) on the opposite side of price:

- **Long** position → stop below price: `stop = Bid − D·point`
- **Short** position → stop above price: `stop = Ask + D·point`

The stop **ratchets**: it only ever moves in the favorable direction, and only when
the improvement is at least `TrailingStep_Points` (default 10 points). It never
retreats when price moves against the position.

When price retraces to touch the stop:

- Long reverses when `Bid ≤ stop`
- Short reverses when `Ask ≥ stop`

the EA closes the position (netting close) and immediately opens an equal-priority
position in the **opposite** direction at the currently applicable lot size, then
re-initializes the trailing stop mirrored.

### Consequences of the design

- In a **trend**, the position rides the move and the ratchet locks in profit;
  the eventual reversal exit gives back roughly `D` points plus spread.
- In a **range/chop**, every whipsaw costs roughly `D` points plus spread per
  reversal. This is the main risk of the strategy and the reason the circuit
  breakers below exist.

## Execution details

- Runs on **every tick** (plus a 1-second timer as a safety net so halt logic and
  state publishing continue when ticks are sparse).
- `Bid` drives long trailing/triggering; `Ask` drives short trailing/triggering.
- All prices are normalized to the symbol tick size and digits; volumes are
  clamped to `SYMBOL_VOLUME_MIN/MAX` and floored to `SYMBOL_VOLUME_STEP`.
- The reversal trigger is **virtual** (EA-side). Optionally
  (`UseBrokerSLBackup=true`, default) the EA mirrors the virtual level into a real
  broker stop-loss whenever the level satisfies `SYMBOL_TRADE_STOPS_LEVEL` and the
  freeze level. This is disaster protection: if the terminal/PC dies, the broker
  still closes the position at the trailing level. If the broker SL fires between
  ticks, the EA detects the flat state on the next tick, journals the close, and
  opens the reverse position — the strategy continues seamlessly.
- **Netting model**: the reverse position is only opened after the close is
  confirmed. If the close fails (requote storm, disconnection), the EA retries on
  the next tick and never opens a second position.

## Dynamic lot sizing (aggressive)

Enabled by default (`UseDynamicLots=true`). The lot is chosen from the account
**balance** at every position open:

| Balance (USD)   | Lot  |
|-----------------|------|
| 0 – 100         | 0.02 |
| 101 – 500       | 0.05 |
| 501 – 1000      | 0.10 |
| 1001 – 1500     | 0.20 |
| above 1500      | +0.10 per additional $500 (1501–2000 → 0.30, 2001–2500 → 0.40, …) |

The tiers are an input string (`LotTiers = "100:0.02,500:0.05,1000:0.1,1500:0.2"`)
and the extrapolation step is `LotStepPer500 = 0.10`, so the schedule can be
retuned without recompiling. With `UseDynamicLots=false` the fixed `LotSize`
(default 0.01) is used.

## Daily circuit breakers

The trading day follows the **broker server date** (`TimeTradeServer()`).
At the first tick of each new server day the EA anchors the **day-start balance**
(persisted in terminal global variables, so a mid-day restart does not re-anchor).

Daily P/L is measured as `equity − day-start balance` (realized + floating).

| Breaker | Input | Default | Trigger |
|---|---|---|---|
| Daily profit target | `DailyProfitTargetPct` | 50 | daily P/L ≥ +50% of day-start balance |
| Daily loss limit (%) | `DailyLossLimitPct` | 50 | daily P/L ≤ −50% of day-start balance |
| Daily loss limit (USD) | `MaxDailyLossUSD` | 0 (off) | daily P/L ≤ −X USD |
| Consecutive losses | `MaxConsecutiveReversals` | 10 | N losing reversals in a row (counter resets on any profitable close) |

When any breaker trips the EA **closes the open position and halts until the next
server day**. Worked example (both directions):

- Day starts at $200 balance. The EA is up $100 (50%) → halt; next day's anchor
  is $300, so the new target is +$150 / limit −$150.
- Day starts at $200 and the EA is down $100 → halt for the day.

## First trade / restarts

- On a fresh start (flat, no history) the EA opens `FirstTradeDirection`
  (input, default **Buy**).
- After a restart with an open position, the EA restores the persisted virtual
  stop (terminal global variable) when it is still on the valid side of price;
  otherwise it re-derives the stop at distance `D` from the current price.
- If the position was closed externally (broker backup SL, stop-out, manual
  close), the EA journals that close and opens the **opposite** direction,
  continuing the reversal sequence.
- After a halt day, the next day starts fresh with `FirstTradeDirection`.

## Files written by the EA (data contract with the dashboard)

Under `<terminal data folder>\MQL5\Files\ScalperEA\`:

- `trades_<magic>.csv` — one row per closed trade:
  `open_time, close_time, direction, lots, open_price, close_price, profit,
  reason, consecutive_losses, daily_pnl, balance`
- `state_<magic>.json` — live snapshot (rewritten at most ~1×/sec): position,
  virtual stop, daily anchor/P-L, breaker status, balance/equity, next lot.
- `events_<magic>.log` — human-readable event log (init, halts, errors).

Timestamps use the MT5 string format `yyyy.MM.dd HH:mm:ss` in **server time**.

## Known constraints / notes

- Use a **unique MagicNumber per chart instance** — the persisted day anchor,
  halt flag and counters are keyed by magic.
- `Distance_Points` should exceed the broker's `SYMBOL_TRADE_STOPS_LEVEL` and the
  typical spread; the EA warns at init if it does not (the virtual stop still
  works, but the broker SL backup may be rejected).
- The EA holds positions over weekends/rollovers by design (always in the
  market); swap costs apply.
- This is an aggressive, always-in-market system. In prolonged ranging markets
  it loses ~(D + spread) per reversal at increasing lot sizes. Test in the
  Strategy Tester and on a demo account before considering live use.
