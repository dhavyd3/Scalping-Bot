"""Thin wrapper around the MetaTrader5 package.

The import is optional so the dashboard can still render file-based data
(the EA's CSV journal and state.json) on machines without the package or
without a running terminal.

WARNING: connecting with an AccountProfile logs the terminal into that
account. Never do this against a terminal that is live-trading another
account — the default no-profile connect reads the current session instead.
"""
from __future__ import annotations

from datetime import datetime
from pathlib import Path

import pandas as pd

try:
    import MetaTrader5 as mt5
except ImportError:  # pragma: no cover - exercised on machines without MT5
    mt5 = None

from .config import AccountProfile


class MT5Client:
    def __init__(self) -> None:
        self.connected = False
        self.error = ""

    @property
    def available(self) -> bool:
        return mt5 is not None

    def connect(
        self,
        terminal_path: str | None = None,
        profile: AccountProfile | None = None,
    ) -> bool:
        if mt5 is None:
            self.error = "MetaTrader5 package is not installed"
            return False
        kwargs: dict = {}
        if terminal_path:
            kwargs["path"] = terminal_path
        if profile is not None:
            kwargs.update(
                login=profile.login,
                password=profile.password,
                server=profile.server,
            )
        self.connected = bool(mt5.initialize(**kwargs))
        self.error = "" if self.connected else f"initialize failed: {mt5.last_error()}"
        return self.connected

    def account_info(self) -> dict | None:
        if not self.connected:
            return None
        info = mt5.account_info()
        return info._asdict() if info else None

    def deals(
        self,
        date_from: datetime,
        date_to: datetime,
        magic: int | None = None,
    ) -> pd.DataFrame:
        """Raw deal history, optionally filtered to the EA's magic number."""
        if not self.connected:
            return pd.DataFrame()
        raw = mt5.history_deals_get(date_from, date_to)
        if raw is None or len(raw) == 0:
            return pd.DataFrame()
        df = pd.DataFrame([d._asdict() for d in raw])
        if magic is not None and "magic" in df.columns:
            df = df[df["magic"] == magic]
        if "time" in df.columns:
            df["time"] = pd.to_datetime(df["time"], unit="s")
        return df.reset_index(drop=True)

    def files_dir(self) -> str | None:
        """<terminal data folder>\\MQL5\\Files of the connected terminal."""
        if not self.connected:
            return None
        info = mt5.terminal_info()
        if info is None:
            return None
        return str(Path(info.data_path) / "MQL5" / "Files")

    def shutdown(self) -> None:
        if mt5 is not None and self.connected:
            mt5.shutdown()
            self.connected = False
