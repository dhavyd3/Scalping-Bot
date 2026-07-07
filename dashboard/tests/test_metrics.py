"""Unit tests for the pure metric functions."""
import math
from datetime import datetime

import pandas as pd
import pytest

from scalper_dashboard import metrics


def make_trades(profits, start=datetime(2026, 7, 1, 10, 0, 0)):
    rows = []
    for i, p in enumerate(profits):
        t = start + pd.Timedelta(hours=i)
        rows.append(
            {
                "open_time": t - pd.Timedelta(minutes=30),
                "close_time": t,
                "direction": "long" if i % 2 == 0 else "short",
                "lots": 0.02,
                "open_price": 3300.0,
                "close_price": 3300.0 + p,
                "profit": float(p),
            }
        )
    return pd.DataFrame(rows)


def test_summarize_empty():
    s = metrics.summarize(pd.DataFrame())
    assert s["n_trades"] == 0
    assert s["net_profit"] == 0.0
    assert s["profit_factor"] == 0.0


def test_summarize_basic():
    trades = make_trades([10, -5, 20, -5, -10])
    s = metrics.summarize(trades)
    assert s["n_trades"] == 5
    assert s["net_profit"] == pytest.approx(10.0)
    assert s["gross_profit"] == pytest.approx(30.0)
    assert s["gross_loss"] == pytest.approx(20.0)
    assert s["win_rate"] == pytest.approx(40.0)
    assert s["profit_factor"] == pytest.approx(1.5)
    assert s["avg_win"] == pytest.approx(15.0)
    assert s["avg_loss"] == pytest.approx(-20.0 / 3)
    assert s["expectancy"] == pytest.approx(2.0)
    assert s["best_trade"] == pytest.approx(20.0)
    assert s["worst_trade"] == pytest.approx(-10.0)
    assert s["max_consecutive_losses"] == 2


def test_profit_factor_no_losses_is_inf():
    s = metrics.summarize(make_trades([5, 10]))
    assert math.isinf(s["profit_factor"])


def test_equity_and_drawdown():
    trades = make_trades([10, -15, 5, 20])
    curve = metrics.equity_curve(trades)
    assert list(curve["equity"]) == pytest.approx([10, -5, 0, 20])
    dd = metrics.drawdown_curve(curve)
    assert list(dd["drawdown"]) == pytest.approx([0, -15, -10, 0])
    assert metrics.max_drawdown(trades) == pytest.approx(15.0)


def test_equity_curve_with_start_balance():
    curve = metrics.equity_curve(make_trades([10, -5]), start_balance=200.0)
    assert list(curve["equity"]) == pytest.approx([210.0, 205.0])


def test_max_consecutive_losses():
    assert metrics.max_consecutive_losses(make_trades([-1, -1, -1, 2, -1])) == 3
    assert metrics.max_consecutive_losses(make_trades([1, 2, 3])) == 0


def test_daily_pnl_groups_by_date():
    trades = make_trades([10, -5], start=datetime(2026, 7, 1, 23, 0, 0))
    # second trade closes at 00:00 the next day
    daily = metrics.daily_pnl(trades)
    assert len(daily) == 2
    assert daily["profit"].sum() == pytest.approx(5.0)
    assert daily["trades"].sum() == 2


def test_pnl_by_hour_and_weekday():
    trades = make_trades([10, -5, 3])
    by_hour = metrics.pnl_by_hour(trades)
    assert by_hour["profit"].sum() == pytest.approx(8.0)
    assert by_hour["trades"].sum() == 3
    by_dow = metrics.pnl_by_weekday(trades)
    assert by_dow["profit"].sum() == pytest.approx(8.0)
    assert set(by_dow["weekday"]).issubset(
        {"Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"}
    )
