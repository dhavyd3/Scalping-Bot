"""Plotly figure builders for the dashboard."""
from __future__ import annotations

import pandas as pd
import plotly.graph_objects as go

from . import metrics

GREEN = "#26a269"
RED = "#e01b24"
BLUE = "#3584e4"

_LAYOUT = dict(
    margin=dict(l=40, r=20, t=40, b=40),
    height=340,
    hovermode="x unified",
)


def _empty(title: str) -> go.Figure:
    fig = go.Figure()
    fig.update_layout(
        title=title,
        annotations=[
            dict(text="No trades in this period", showarrow=False, font=dict(size=14))
        ],
        **_LAYOUT,
    )
    return fig


def fig_equity(trades: pd.DataFrame, start_balance: float = 0.0) -> go.Figure:
    curve = metrics.equity_curve(trades, start_balance)
    if curve.empty:
        return _empty("Cumulative P/L")
    fig = go.Figure(
        go.Scatter(
            x=curve["close_time"],
            y=curve["equity"],
            mode="lines",
            line=dict(color=BLUE, width=2),
            name="Cumulative P/L",
        )
    )
    fig.update_layout(title="Cumulative P/L (USD)", **_LAYOUT)
    return fig


def fig_drawdown(trades: pd.DataFrame) -> go.Figure:
    curve = metrics.equity_curve(trades)
    dd = metrics.drawdown_curve(curve)
    if dd.empty:
        return _empty("Drawdown")
    fig = go.Figure(
        go.Scatter(
            x=dd["close_time"],
            y=dd["drawdown"],
            mode="lines",
            fill="tozeroy",
            line=dict(color=RED, width=1.5),
            name="Drawdown",
        )
    )
    fig.update_layout(title="Drawdown from peak (USD)", **_LAYOUT)
    return fig


def fig_daily_pnl(trades: pd.DataFrame) -> go.Figure:
    daily = metrics.daily_pnl(trades)
    if daily.empty:
        return _empty("Daily P/L")
    colors = [GREEN if v >= 0 else RED for v in daily["profit"]]
    fig = go.Figure(
        go.Bar(x=daily["date"], y=daily["profit"], marker_color=colors, name="Daily P/L")
    )
    fig.update_layout(title="Daily P/L (USD)", **_LAYOUT)
    return fig


def fig_histogram(trades: pd.DataFrame) -> go.Figure:
    if trades is None or trades.empty:
        return _empty("Trade P/L distribution")
    fig = go.Figure(
        go.Histogram(x=trades["profit"], nbinsx=40, marker_color=BLUE, name="Trades")
    )
    fig.update_layout(title="Trade P/L distribution (USD)", **_LAYOUT)
    return fig


def fig_by_hour(trades: pd.DataFrame) -> go.Figure:
    by_hour = metrics.pnl_by_hour(trades)
    if by_hour.empty:
        return _empty("P/L by hour")
    colors = [GREEN if v >= 0 else RED for v in by_hour["profit"]]
    fig = go.Figure(
        go.Bar(x=by_hour["hour"], y=by_hour["profit"], marker_color=colors,
               customdata=by_hour[["trades", "win_rate"]],
               hovertemplate="hour %{x}<br>P/L %{y:.2f} USD<br>%{customdata[0]} trades, "
                             "%{customdata[1]:.0f}%% wins<extra></extra>")
    )
    fig.update_layout(title="P/L by hour of day (server time)", **_LAYOUT)
    fig.update_xaxes(dtick=1)
    return fig


def fig_by_weekday(trades: pd.DataFrame) -> go.Figure:
    by_dow = metrics.pnl_by_weekday(trades)
    if by_dow.empty:
        return _empty("P/L by weekday")
    colors = [GREEN if v >= 0 else RED for v in by_dow["profit"]]
    fig = go.Figure(
        go.Bar(x=by_dow["weekday"], y=by_dow["profit"], marker_color=colors,
               customdata=by_dow[["trades", "win_rate"]],
               hovertemplate="%{x}<br>P/L %{y:.2f} USD<br>%{customdata[0]} trades, "
                             "%{customdata[1]:.0f}%% wins<extra></extra>")
    )
    fig.update_layout(title="P/L by weekday", **_LAYOUT)
    return fig


def fig_reversals_per_day(trades: pd.DataFrame) -> go.Figure:
    daily = metrics.daily_pnl(trades)
    if daily.empty:
        return _empty("Reversals per day")
    fig = go.Figure(
        go.Bar(x=daily["date"], y=daily["trades"], marker_color=BLUE, name="Reversals")
    )
    fig.update_layout(title="Closed trades (reversals) per day", **_LAYOUT)
    return fig
