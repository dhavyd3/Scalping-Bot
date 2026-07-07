"""Transform raw MT5 deals / the EA's CSV journal into round-trip trades.

A "trade" row has: open_time, close_time, direction, lots, open_price,
close_price, profit (net of commission/swap/fees). This is the single schema
every metric and chart consumes, regardless of the data source.
"""
from __future__ import annotations

import json
from datetime import datetime, timedelta
from pathlib import Path

import pandas as pd

# MetaTrader5 deal constants (mirrored to avoid importing the package here)
DEAL_ENTRY_IN = 0
DEAL_ENTRY_OUT = 1
DEAL_TYPE_BUY = 0
DEAL_TYPE_SELL = 1

TRADE_COLUMNS = [
    "open_time",
    "close_time",
    "direction",
    "lots",
    "open_price",
    "close_price",
    "profit",
]

EA_TIME_FORMAT = "%Y.%m.%d %H:%M:%S"  # TimeToString(TIME_DATE|TIME_SECONDS)

PERIODS = ("today", "7d", "30d", "1y", "all")


def empty_trades() -> pd.DataFrame:
    return pd.DataFrame(columns=TRADE_COLUMNS)


def deals_to_trades(deals: pd.DataFrame) -> pd.DataFrame:
    """Pair entry/exit deals by position id into round-trip trades."""
    if deals is None or deals.empty or "position_id" not in deals.columns:
        return empty_trades()

    trades: list[dict] = []
    for _, grp in deals.groupby("position_id"):
        ins = grp[grp["entry"] == DEAL_ENTRY_IN]
        outs = grp[grp["entry"] >= DEAL_ENTRY_OUT]  # OUT and OUT_BY
        if ins.empty or outs.empty:
            continue  # still open, or history window cut the entry off
        entry = ins.iloc[0]
        exit_ = outs.iloc[-1]
        profit = float(grp["profit"].sum())
        for col in ("commission", "swap", "fee"):
            if col in grp.columns:
                profit += float(grp[col].sum())
        trades.append(
            {
                "open_time": entry["time"],
                "close_time": exit_["time"],
                "direction": "long" if entry["type"] == DEAL_TYPE_BUY else "short",
                "lots": float(entry["volume"]),
                "open_price": float(entry["price"]),
                "close_price": float(exit_["price"]),
                "profit": profit,
            }
        )
    if not trades:
        return empty_trades()
    df = pd.DataFrame(trades, columns=TRADE_COLUMNS)
    return df.sort_values("close_time").reset_index(drop=True)


def load_trades_from_csv(path: str | Path) -> pd.DataFrame:
    """Read the EA's trades_<magic>.csv journal."""
    p = Path(path)
    if not p.exists():
        return empty_trades()
    try:
        df = pd.read_csv(p)
    except Exception:
        return empty_trades()
    required = {"open_time", "close_time", "direction", "lots", "profit"}
    if not required.issubset(df.columns):
        return empty_trades()
    for col in ("open_time", "close_time"):
        df[col] = pd.to_datetime(df[col], format=EA_TIME_FORMAT, errors="coerce")
    df = df.dropna(subset=["close_time"])
    return df.sort_values("close_time").reset_index(drop=True)


def read_state(path: str | Path) -> dict | None:
    """Read the EA's live state_<magic>.json snapshot."""
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def filter_period(
    trades: pd.DataFrame, period: str, now: datetime | None = None
) -> pd.DataFrame:
    """Rolling-window period filter on the close time."""
    if period not in PERIODS:
        raise ValueError(f"unknown period '{period}', expected one of {PERIODS}")
    if trades is None or trades.empty or period == "all":
        return trades if trades is not None else empty_trades()
    now = now or datetime.now()
    if period == "today":
        start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    elif period == "7d":
        start = now - timedelta(days=7)
    elif period == "30d":
        start = now - timedelta(days=30)
    else:  # "1y"
        start = now - timedelta(days=365)
    return trades[trades["close_time"] >= start].reset_index(drop=True)
