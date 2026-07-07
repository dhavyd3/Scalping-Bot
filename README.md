# Scalper EA — TrailingStopReverse

An always-in-the-market MT5 Expert Advisor for XAUUSDm (Exness) that trails a
virtual stop behind price and **reverses** the position whenever price retraces
to that stop — plus a live **Streamlit dashboard** for long-term monitoring.

Full strategy rules: [docs/strategy.md](docs/strategy.md)

> **Risk warning** — this is an aggressive strategy: it is always in the market,
> scales lot size with balance, and loses on every whipsaw in ranging markets.
> Backtest it in the Strategy Tester and run it on a **demo account** first.

## Repository layout

```
scalper EA/
├── mql5/
│   ├── Experts/TrailingStopReverse.mq5      # EA entry point
│   └── Include/TrailingStopReverse/*.mqh    # EA modules
├── dashboard/                               # Streamlit monitoring app
│   ├── app.py
│   ├── requirements.txt
│   ├── src/scalper_dashboard/               # config / mt5 client / data / metrics / charts
│   └── tests/                               # pytest unit tests for the metrics
├── scripts/
│   ├── install_ea.ps1                       # copy (and optionally compile) the EA into MT5
│   └── run_dashboard.ps1                    # one-command dashboard launcher
├── docs/strategy.md                         # exact behavior specification
├── .env.example                             # dashboard/account configuration template
└── README.md
```

## 1. Install the EA

```powershell
# copies mql5\Experts + mql5\Include into every detected MT5 data folder
powershell -ExecutionPolicy Bypass -File "scripts\install_ea.ps1"

# optionally also compile with MetaEditor (if it can be located):
powershell -ExecutionPolicy Bypass -File "scripts\install_ea.ps1" -Compile
```

Manual alternative: in MT5 open **File → Open Data Folder**, copy
`mql5\Experts\TrailingStopReverse.mq5` into `MQL5\Experts\` and the folder
`mql5\Include\TrailingStopReverse\` into `MQL5\Include\`, then compile the EA in
MetaEditor (F7 — expect 0 errors, 0 warnings).

Attach the EA to a **XAUUSDm** chart (any timeframe — it works on ticks), enable
**Algo Trading**, and allow it to trade.

### Key inputs

| Input | Default | Meaning |
|---|---|---|
| `InpSymbol` | XAUUSDm | Traded symbol (empty = chart symbol) |
| `Distance_Points` | 70 | Trailing distance D, in points |
| `TrailingStep_Points` | 10 | Minimum improvement before the stop moves |
| `FirstTradeDirection` | Buy | Direction of the first trade of a session/day |
| `MagicNumber` | 70707 | Unique per chart instance (also keys the journal files) |
| `UseDynamicLots` / `LotTiers` / `LotStepPer500` | true / `100:0.02,...` / 0.10 | Balance-based lot schedule (see strategy doc) |
| `LotSize` | 0.01 | Fixed lot when `UseDynamicLots=false` |
| `DailyProfitTargetPct` | 50 | Halt for the day at +50% of day-start balance |
| `DailyLossLimitPct` | 50 | Halt for the day at −50% of day-start balance |
| `MaxDailyLossUSD` | 0 (off) | Absolute daily loss halt |
| `MaxConsecutiveReversals` | 10 | Halt after N losing reversals in a row |
| `UseBrokerSLBackup` | true | Mirror the virtual stop into a real broker SL |

## 2. Configure the dashboard

```powershell
copy ".env.example" ".env"   # then edit .env with your account details
```

`.env` holds the terminal path, the EA magic number, and any number of account
profiles (`ACCOUNT_1_*`, `ACCOUNT_2_*`, …). See comments inside
[.env.example](.env.example).

## 3. Run the dashboard

```powershell
powershell -ExecutionPolicy Bypass -File "scripts\run_dashboard.ps1"
```

The script creates `dashboard\.venv` (Python 3.12 preferred — the `MetaTrader5`
package does not support 3.14 yet), installs requirements, and opens the
dashboard in your browser (default http://localhost:8501).

What you get:

- **Live panel** — current position, virtual stop distance, daily P/L vs the
  ±50% limits, circuit-breaker status, consecutive-loss counter, balance/equity.
  Auto-refreshes every few seconds from the EA's `state_<magic>.json`.
- **Period tabs** — Today / 7 Days / 30 Days / 1 Year / All time.
- **KPIs** — net profit, win rate, profit factor, expectancy, avg win/loss,
  max drawdown, best/worst day, trade counts.
- **Charts** — cumulative P/L curve, daily P/L bars, drawdown, P/L histogram,
  performance by hour and weekday, reversals per day.

Data sources (automatic): MT5 deal history via the `MetaTrader5` Python package
(filtered by magic number) when a terminal is reachable, otherwise the EA's CSV
journal. The dashboard degrades gracefully when MT5 is not running.

### Account switching caveat

Selecting an `.env` account profile makes the dashboard **log the terminal into
that account** (that is how the MetaTrader5 API works). If the EA is live on the
same terminal with a different account, this will disrupt it — the default
"current terminal session" mode reads whatever account is already logged in and
never switches.

## Development

```powershell
cd dashboard
.venv\Scripts\python.exe -m pytest tests -q     # metric/data unit tests
```

The MQL5 side has no external dependencies; all modules live under
`mql5\Include\TrailingStopReverse\` and compile with stock MetaEditor.
