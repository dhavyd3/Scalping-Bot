"""Unit tests for deal pairing, journal parsing and period filters."""
from datetime import datetime

import pandas as pd
import pytest

from scalper_dashboard import data
from scalper_dashboard.config import load_config


def make_deals():
    """Two closed positions (one long win, one short loss) + one still open."""
    rows = [
        # position 1: buy in, sell out, +10 profit, -0.2 commission total
        dict(position_id=1, entry=0, type=0, volume=0.02, price=3300.0,
             profit=0.0, commission=-0.1, swap=0.0, fee=0.0,
             time=pd.Timestamp("2026-07-01 10:00:00")),
        dict(position_id=1, entry=1, type=1, volume=0.02, price=3310.0,
             profit=10.0, commission=-0.1, swap=0.0, fee=0.0,
             time=pd.Timestamp("2026-07-01 11:00:00")),
        # position 2: sell in, buy out, -7 profit
        dict(position_id=2, entry=0, type=1, volume=0.05, price=3310.0,
             profit=0.0, commission=0.0, swap=-0.5, fee=0.0,
             time=pd.Timestamp("2026-07-02 09:00:00")),
        dict(position_id=2, entry=1, type=0, volume=0.05, price=3317.0,
             profit=-7.0, commission=0.0, swap=0.0, fee=0.0,
             time=pd.Timestamp("2026-07-02 09:30:00")),
        # position 3: still open (no OUT deal) - must be ignored
        dict(position_id=3, entry=0, type=0, volume=0.05, price=3320.0,
             profit=0.0, commission=0.0, swap=0.0, fee=0.0,
             time=pd.Timestamp("2026-07-03 08:00:00")),
    ]
    return pd.DataFrame(rows)


def test_deals_to_trades_pairs_round_trips():
    trades = data.deals_to_trades(make_deals())
    assert len(trades) == 2
    t1, t2 = trades.iloc[0], trades.iloc[1]
    assert t1["direction"] == "long"
    assert t1["profit"] == pytest.approx(10.0 - 0.2)
    assert t1["open_price"] == pytest.approx(3300.0)
    assert t1["close_price"] == pytest.approx(3310.0)
    assert t2["direction"] == "short"
    assert t2["profit"] == pytest.approx(-7.5)
    assert list(trades.columns) == data.TRADE_COLUMNS


def test_deals_to_trades_empty():
    assert data.deals_to_trades(pd.DataFrame()).empty
    assert data.deals_to_trades(None).empty


def test_load_trades_from_csv(tmp_path):
    csv = tmp_path / "trades_70707.csv"
    csv.write_text(
        "open_time,close_time,direction,lots,open_price,close_price,profit,"
        "reason,consecutive_losses,daily_pnl,balance\n"
        "2026.07.01 10:00:00,2026.07.01 11:00:00,long,0.02,3300.00,3310.00,9.80,"
        "reversal,0,9.80,209.80\n"
        "2026.07.02 09:00:00,2026.07.02 09:30:00,short,0.05,3310.00,3317.00,-7.50,"
        "reversal,1,-7.50,202.30\n",
        encoding="utf-8",
    )
    trades = data.load_trades_from_csv(csv)
    assert len(trades) == 2
    assert trades.iloc[0]["profit"] == pytest.approx(9.80)
    assert trades.iloc[0]["close_time"] == pd.Timestamp("2026-07-01 11:00:00")


def test_load_trades_from_missing_csv(tmp_path):
    assert data.load_trades_from_csv(tmp_path / "nope.csv").empty


def test_read_state(tmp_path):
    p = tmp_path / "state_70707.json"
    p.write_text('{"halted": false, "daily_pnl": 12.5}', encoding="utf-8")
    state = data.read_state(p)
    assert state == {"halted": False, "daily_pnl": 12.5}
    assert data.read_state(tmp_path / "nope.json") is None


def test_filter_period():
    now = datetime(2026, 7, 4, 12, 0, 0)
    trades = pd.DataFrame(
        {
            "open_time": pd.to_datetime(
                ["2026-07-04 09:00", "2026-07-01 09:00", "2025-01-01 09:00"]
            ),
            "close_time": pd.to_datetime(
                ["2026-07-04 10:00", "2026-07-01 10:00", "2025-01-01 10:00"]
            ),
            "direction": ["long", "short", "long"],
            "lots": [0.02] * 3,
            "open_price": [3300.0] * 3,
            "close_price": [3310.0] * 3,
            "profit": [10.0, -5.0, 3.0],
        }
    )
    assert len(data.filter_period(trades, "today", now)) == 1
    assert len(data.filter_period(trades, "7d", now)) == 2
    assert len(data.filter_period(trades, "30d", now)) == 2
    assert len(data.filter_period(trades, "1y", now)) == 2
    assert len(data.filter_period(trades, "all", now)) == 3
    with pytest.raises(ValueError):
        data.filter_period(trades, "century", now)


def test_load_config_profiles(monkeypatch, tmp_path):
    for i in (1, 2):
        for key in ("NAME", "LOGIN", "PASSWORD", "SERVER"):
            monkeypatch.delenv(f"ACCOUNT_{i}_{key}", raising=False)
    monkeypatch.setenv("ACCOUNT_1_NAME", "Demo")
    monkeypatch.setenv("ACCOUNT_1_LOGIN", "12345678")
    monkeypatch.setenv("ACCOUNT_1_PASSWORD", "pw")
    monkeypatch.setenv("ACCOUNT_1_SERVER", "Exness-MT5Trial")
    monkeypatch.setenv("MAGIC_NUMBER", "70707")
    monkeypatch.delenv("EA_FILES_DIR", raising=False)
    cfg = load_config(env_path=tmp_path / "does-not-exist.env")
    assert cfg.magic == 70707
    assert len(cfg.accounts) >= 1
    acc = next(a for a in cfg.accounts if a.name == "Demo")
    assert acc.login == 12345678
    assert acc.server == "Exness-MT5Trial"
