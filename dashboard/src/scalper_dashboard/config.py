"""Dashboard configuration: .env parsing and MT5 account profiles.

The .env lives at the project root ("scalper EA/.env"); see .env.example.
Any number of account profiles can be declared as ACCOUNT_<n>_LOGIN /
_PASSWORD / _SERVER / _NAME blocks.
"""
from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parents[3]
MAX_PROFILES = 50


@dataclass(frozen=True)
class AccountProfile:
    name: str
    login: int
    password: str
    server: str


@dataclass
class AppConfig:
    terminal_path: str | None = None
    magic: int | None = None
    ea_files_dir: str | None = None
    accounts: list[AccountProfile] = field(default_factory=list)


def load_config(env_path: str | os.PathLike | None = None) -> AppConfig:
    path = Path(env_path) if env_path else PROJECT_ROOT / ".env"
    if path.exists():
        load_dotenv(path, override=False)
    else:
        # Fall back to a .env discoverable from the working directory.
        load_dotenv(override=False)

    accounts: list[AccountProfile] = []
    for i in range(1, MAX_PROFILES + 1):
        login = os.getenv(f"ACCOUNT_{i}_LOGIN", "").strip()
        if not login:
            continue
        try:
            login_num = int(login)
        except ValueError:
            continue
        accounts.append(
            AccountProfile(
                name=os.getenv(f"ACCOUNT_{i}_NAME", f"Account {i}").strip(),
                login=login_num,
                password=os.getenv(f"ACCOUNT_{i}_PASSWORD", ""),
                server=os.getenv(f"ACCOUNT_{i}_SERVER", "").strip(),
            )
        )

    magic_raw = os.getenv("MAGIC_NUMBER", "").strip()
    return AppConfig(
        terminal_path=os.getenv("MT5_TERMINAL_PATH", "").strip() or None,
        magic=int(magic_raw) if magic_raw.isdigit() else None,
        ea_files_dir=os.getenv("EA_FILES_DIR", "").strip() or None,
        accounts=accounts,
    )
