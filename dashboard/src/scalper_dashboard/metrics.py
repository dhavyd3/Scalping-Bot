"""Pure performance metrics over round-trip trade DataFrames.

All functions accept the trade schema produced by data.py and have no side
effects, so they are unit-testable without MT5.
"""
from __future__ import annotations

import math

import pandas as pd

EMPTY_SUMMARY = {
    "n_trades": 0,
    "net_profit": 0.0,
    "gross_profit": 0.0,
    "gross_loss": 0.0,
    "win_rate": 0.0,
    "profit_factor": 0.0,
    "avg_win": 0.0,
    "avg_loss": 0.0,
    "expectancy": 0.0,
    "best_trade": 0.0,
    "worst_trade": 0.0,
    "max_consecutive_losses": 0,
    "max_drawdown": 0.0,
}


def summarize(trades: pd.DataFrame) -> dict:
    if trades is None or trades.empty:
        return dict(EMPTY_SUMMARY)
    p = trades["profit"].astype(float)
    wins = p[p > 0]
    losses = p[p < 0]
    gross_profit = float(wins.sum())
    gross_loss = float(-losses.sum())
    if gross_loss > 0:
        profit_factor = gross_profit / gross_loss
    else:
        profit_factor = math.inf if gross_profit > 0 else 0.0
    return {
        "n_trades": int(len(p)),
        "net_profit": float(p.sum()),
        "gross_profit": gross_profit,
        "gross_loss": gross_loss,
        "win_rate": float(len(wins)) / len(p) * 100.0,
        "profit_factor": profit_factor,
        "avg_win": float(wins.mean()) if len(wins) else 0.0,
        "avg_loss": float(losses.mean()) if len(losses) else 0.0,
        "expectancy": float(p.mean()),
        "best_trade": float(p.max()),
        "worst_trade": float(p.min()),
        "max_consecutive_losses": max_consecutive_losses(trades),
        "max_drawdown": max_drawdown(trades),
    }


def equity_curve(trades: pd.DataFrame, start_balance: float = 0.0) -> pd.DataFrame:
    """Cumulative realized P/L over close time (optionally balance-based)."""
    if trades is None or trades.empty:
        return pd.DataFrame(columns=["close_time", "equity"])
    return pd.DataFrame(
        {
            "close_time": trades["close_time"],
            "equity": start_balance + trades["profit"].astype(float).cumsum(),
        }
    )


def drawdown_curve(curve: pd.DataFrame) -> pd.DataFrame:
    """Drawdown (<= 0) of an equity curve versus its running peak."""
    if curve is None or curve.empty:
        return pd.DataFrame(columns=["close_time", "drawdown"])
    peak = curve["equity"].cummax()
    return pd.DataFrame(
        {"close_time": curve["close_time"], "drawdown": curve["equity"] - peak}
    )


def max_drawdown(trades: pd.DataFrame) -> float:
    """Largest peak-to-trough drop of cumulative P/L, as a positive number."""
    curve = equity_curve(trades)
    if curve.empty:
        return 0.0
    dd = drawdown_curve(curve)["drawdown"].min()
    return float(-dd) if pd.notna(dd) else 0.0


def max_consecutive_losses(trades: pd.DataFrame) -> int:
    worst = run = 0
    if trades is None or trades.empty:
        return 0
    for x in trades["profit"]:
        run = run + 1 if x < 0 else 0
        worst = max(worst, run)
    return worst


def daily_pnl(trades: pd.DataFrame) -> pd.DataFrame:
    """Net profit and trade count per calendar day (close date)."""
    if trades is None or trades.empty:
        return pd.DataFrame(columns=["date", "profit", "trades"])
    grp = trades.groupby(trades["close_time"].dt.date)["profit"]
    out = grp.agg(["sum", "count"]).reset_index()
    out.columns = ["date", "profit", "trades"]
    return out


def pnl_by_hour(trades: pd.DataFrame) -> pd.DataFrame:
    """Net profit and win rate by hour of day (server time)."""
    if trades is None or trades.empty:
        return pd.DataFrame(columns=["hour", "profit", "trades", "win_rate"])
    df = trades.assign(hour=trades["close_time"].dt.hour)
    grouped = df.groupby("hour")["profit"]
    out = pd.DataFrame(
        {
            "profit": grouped.sum(),
            "trades": grouped.count(),
            "win_rate": grouped.apply(lambda s: (s > 0).mean() * 100.0),
        }
    ).reset_index()
    return out


def pnl_by_weekday(trades: pd.DataFrame) -> pd.DataFrame:
    """Net profit and win rate by weekday (Mon..Sun, server time)."""
    if trades is None or trades.empty:
        return pd.DataFrame(columns=["weekday", "profit", "trades", "win_rate"])
    names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    df = trades.assign(dow=trades["close_time"].dt.dayofweek)
    grouped = df.groupby("dow")["profit"]
    out = pd.DataFrame(
        {
            "profit": grouped.sum(),
            "trades": grouped.count(),
            "win_rate": grouped.apply(lambda s: (s > 0).mean() * 100.0),
        }
    ).reset_index()
    out["weekday"] = out["dow"].map(lambda i: names[int(i)])
    return out[["weekday", "profit", "trades", "win_rate"]]
