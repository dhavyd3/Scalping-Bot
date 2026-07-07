"""TrailingStopReverse monitoring dashboard (Streamlit entry point).

Run with:  streamlit run app.py
Data sources, in order of preference:
  1. MT5 deal history via the MetaTrader5 package (filtered by magic number)
  2. The EA's CSV journal (trades_<magic>.csv) when no terminal is reachable
Plus the EA's live state_<magic>.json for the real-time panel.
"""
from __future__ import annotations

import sys
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "src"))

import math

import pandas as pd
import streamlit as st

from scalper_dashboard import charts, data
from scalper_dashboard.config import load_config
from scalper_dashboard.metrics import summarize
from scalper_dashboard.mt5_client import MT5Client

try:
    from streamlit_autorefresh import st_autorefresh
except ImportError:  # pragma: no cover
    st_autorefresh = None

st.set_page_config(
    page_title="TrailingStopReverse Monitor", page_icon="📈", layout="wide"
)

HISTORY_START = datetime(2000, 1, 1)
STALE_STATE_SECONDS = 90


@st.cache_resource
def get_client() -> MT5Client:
    return MT5Client()


def fmt_usd(v: float) -> str:
    return f"${v:,.2f}"


def fmt_md(v: float) -> str:
    """Money for markdown contexts: no '$', which Streamlit parses as LaTeX."""
    return f"{v:,.2f} USD"


def fmt_pf(v: float) -> str:
    return "∞" if math.isinf(v) else f"{v:.2f}"


# --------------------------------------------------------------------------
# Sidebar: configuration & connection
# --------------------------------------------------------------------------
cfg = load_config()
client = get_client()

st.sidebar.title("⚙️ Settings")

account_names = ["Current terminal session"] + [p.name for p in cfg.accounts]
account_choice = st.sidebar.selectbox("Account", account_names, index=0)
profile = next((p for p in cfg.accounts if p.name == account_choice), None)
if profile is not None:
    st.sidebar.warning(
        "Selecting a profile **logs the terminal into that account**. "
        "Do not do this on a terminal that is live-trading another account."
    )

magic = int(
    st.sidebar.number_input(
        "Magic number", min_value=0, value=cfg.magic or 70707, step=1
    )
)
refresh_sec = st.sidebar.slider("Auto-refresh (seconds, 0 = off)", 0, 60, 5)

if client.available:
    conn_key = profile.name if profile else "__session__"
    if st.session_state.get("mt5_conn_key") != conn_key or not client.connected:
        with st.spinner("Connecting to MT5..."):
            client.connect(cfg.terminal_path, profile)
        st.session_state["mt5_conn_key"] = conn_key
    if client.connected:
        st.sidebar.success("MT5 connected")
    else:
        st.sidebar.error(f"MT5 not reachable — {client.error}")
else:
    st.sidebar.info(
        "MetaTrader5 package not installed — showing EA journal files only."
    )

ea_files_dir = cfg.ea_files_dir or client.files_dir()
state_path = csv_path = None
if ea_files_dir:
    state_path = Path(ea_files_dir) / "ScalperEA" / f"state_{magic}.json"
    csv_path = Path(ea_files_dir) / "ScalperEA" / f"trades_{magic}.csv"
    st.sidebar.caption(f"EA files: `{Path(ea_files_dir) / 'ScalperEA'}`")
else:
    st.sidebar.caption("EA files dir unknown — set EA_FILES_DIR in .env")

if refresh_sec > 0 and st_autorefresh is not None:
    st_autorefresh(interval=refresh_sec * 1000, key="tsr_autorefresh")


# --------------------------------------------------------------------------
# Data loading
# --------------------------------------------------------------------------
def load_trades() -> tuple[pd.DataFrame, str]:
    if client.connected:
        deals = client.deals(HISTORY_START, datetime.now() + timedelta(days=1), magic)
        trades = data.deals_to_trades(deals)
        if not trades.empty:
            return trades, "MT5 deal history"
    if csv_path is not None:
        trades = data.load_trades_from_csv(csv_path)
        if not trades.empty:
            return trades, "EA CSV journal"
    return data.empty_trades(), "no data yet"


trades, source = load_trades()
state = data.read_state(state_path) if state_path else None
account = client.account_info()

st.title("📈 TrailingStopReverse — EA Monitor")
st.caption(
    f"Data source: **{source}** · magic **{magic}** · "
    f"last refresh {datetime.now():%H:%M:%S}"
)

# --------------------------------------------------------------------------
# Live panel (EA state.json)
# --------------------------------------------------------------------------
st.subheader("Live status")
if state is None:
    st.info(
        "No live state file found. Attach the EA to a chart (it writes "
        "`MQL5\\Files\\ScalperEA\\state_<magic>.json`) or set EA_FILES_DIR in .env."
    )
else:
    stale = True
    try:
        updated = datetime.strptime(state.get("updated_at", ""), "%Y.%m.%d %H:%M:%S")
        stale = (datetime.now() - updated).total_seconds() > STALE_STATE_SECONDS
    except ValueError:
        updated = None
    if not state.get("ea_running", False):
        st.warning("EA reported stopped — showing its last known state.")
    elif stale:
        st.warning(
            "State file is stale (no update for over "
            f"{STALE_STATE_SECONDS}s) — terminal offline or market closed."
        )

    if state.get("halted", False):
        st.error(f"⛔ Trading HALTED until next day — {state.get('halt_reason', '')}")
    else:
        st.success("✅ Trading active")

    pos = state.get("position", {})
    side = pos.get("side", "flat")
    side_icon = {"long": "🟢 Long", "short": "🔴 Short"}.get(side, "⚪ Flat")
    c = st.columns(6)
    c[0].metric("Position", f"{side_icon} {pos.get('volume', 0):g}")
    c[1].metric("Entry", f"{pos.get('entry', 0):g}")
    c[2].metric(
        "Virtual stop",
        f"{state.get('virtual_stop', 0):g}",
        help=f"Trailing distance: {state.get('distance_points', '?')} points",
    )
    c[3].metric("Floating P/L", fmt_usd(pos.get("floating_profit", 0.0)))
    c[4].metric("Balance", fmt_usd(state.get("balance", 0.0)))
    c[5].metric("Equity", fmt_usd(state.get("equity", 0.0)))

    c = st.columns(6)
    c[0].metric("Bid / Ask", f"{state.get('bid', 0):g} / {state.get('ask', 0):g}")
    c[1].metric("Spread (pts)", f"{state.get('spread_points', 0):g}")
    c[2].metric("Day anchor", fmt_usd(state.get("day_anchor", 0.0)))
    c[3].metric(
        "Daily P/L",
        fmt_usd(state.get("daily_pnl", 0.0)),
        f"{state.get('daily_pnl_pct', 0.0):+.2f}%",
    )
    c[4].metric(
        "Loss streak",
        f"{state.get('consecutive_losses', 0)} / {state.get('max_consecutive_reversals', 0)}",
    )
    c[5].metric("Next lot", f"{state.get('next_lot', 0):g}")

    target = float(state.get("profit_target_usd", 0.0) or 0.0)
    limit = float(state.get("loss_limit_usd", 0.0) or 0.0)
    dpnl = float(state.get("daily_pnl", 0.0) or 0.0)
    pcol = st.columns(2)
    if target > 0:
        frac = min(max(dpnl / target, 0.0), 1.0)
        pcol[0].progress(frac, text=f"Profit target: {fmt_md(dpnl)} / {fmt_md(target)}")
    if limit > 0:
        frac = min(max(-dpnl / limit, 0.0), 1.0)
        pcol[1].progress(frac, text=f"Loss limit used: {fmt_md(max(-dpnl, 0))} / {fmt_md(limit)}")

if account:
    ccy = account.get("currency", "USD")
    st.caption(
        f"Account **{account.get('login')}** @ {account.get('server')} · "
        f"balance {account.get('balance', 0):,.2f} {ccy} · "
        f"equity {account.get('equity', 0):,.2f} {ccy} · "
        f"free margin {account.get('margin_free', 0):,.2f} {ccy}"
    )

st.divider()

# --------------------------------------------------------------------------
# Performance tabs
# --------------------------------------------------------------------------
def render_period(period_trades: pd.DataFrame) -> None:
    s = summarize(period_trades)
    r1 = st.columns(6)
    r1[0].metric("Net profit", fmt_usd(s["net_profit"]))
    r1[1].metric("Trades (reversals)", s["n_trades"])
    r1[2].metric("Win rate", f"{s['win_rate']:.1f}%")
    r1[3].metric("Profit factor", fmt_pf(s["profit_factor"]))
    r1[4].metric("Expectancy / trade", fmt_usd(s["expectancy"]))
    r1[5].metric("Max drawdown", fmt_usd(s["max_drawdown"]))
    r2 = st.columns(6)
    r2[0].metric("Gross profit", fmt_usd(s["gross_profit"]))
    r2[1].metric("Gross loss", fmt_usd(-s["gross_loss"]))
    r2[2].metric("Avg win", fmt_usd(s["avg_win"]))
    r2[3].metric("Avg loss", fmt_usd(s["avg_loss"]))
    r2[4].metric("Best / worst", f"{s['best_trade']:+.2f} / {s['worst_trade']:+.2f}")
    r2[5].metric("Max loss streak", s["max_consecutive_losses"])

    if period_trades.empty:
        st.info("No closed trades in this period.")
        return

    left, right = st.columns(2)
    left.plotly_chart(charts.fig_equity(period_trades), use_container_width=True)
    right.plotly_chart(charts.fig_daily_pnl(period_trades), use_container_width=True)
    left, right = st.columns(2)
    left.plotly_chart(charts.fig_drawdown(period_trades), use_container_width=True)
    right.plotly_chart(charts.fig_histogram(period_trades), use_container_width=True)
    left, right = st.columns(2)
    left.plotly_chart(charts.fig_by_hour(period_trades), use_container_width=True)
    right.plotly_chart(charts.fig_by_weekday(period_trades), use_container_width=True)
    st.plotly_chart(charts.fig_reversals_per_day(period_trades), use_container_width=True)

    with st.expander(f"Trade list ({len(period_trades)} trades)"):
        st.dataframe(
            period_trades.sort_values("close_time", ascending=False),
            use_container_width=True,
            hide_index=True,
        )


tab_labels = ["Today", "7 Days", "30 Days", "1 Year", "All time"]
period_keys = ["today", "7d", "30d", "1y", "all"]
for tab, period in zip(st.tabs(tab_labels), period_keys):
    with tab:
        render_period(data.filter_period(trades, period))
