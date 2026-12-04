"""Settings, risk presets and file paths.

Settings live in data/settings.json and are edited from the dashboard.
Secrets (Kalshi key, optional Anthropic key) come from environment variables / .env only.
"""
from __future__ import annotations

import copy
import json
import os
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = Path(os.environ.get("AP_DATA_DIR", ROOT / "data"))
DATA.mkdir(parents=True, exist_ok=True)
SETTINGS_FILE = DATA / "settings.json"
STYLE_FILE = DATA / "style.json"
DB_FILE = DATA / "autopredictor.db"
CLAUDE_SANDBOX = DATA / "claude_sandbox"  # empty cwd so the CLI loads no CLAUDE.md / project config
CLAUDE_SANDBOX.mkdir(parents=True, exist_ok=True)


def load_dotenv(path: Path = ROOT / ".env") -> None:
    if not path.exists():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


# ---------------------------------------------------------------------------
# Risk presets. Every field can be overridden individually from the dashboard.
# Prices/probabilities are in dollars (0-1). Percentages are of current bankroll.
# ---------------------------------------------------------------------------
RISK_PRESETS: dict[str, dict] = {
    "conservative": {
        "kelly_fraction": 0.10,      # fraction of full-Kelly stake
        "min_edge": 0.06,            # model prob minus price (after fees) needed to bet
        "min_confidence": 0.70,      # model's self-reported confidence 0-1
        "max_stake_pct": 0.02,       # max of bankroll on one bet
        "max_stake_dollars": 10.0,   # hard cap per bet
        "max_exposure_pct": 0.20,    # max of bankroll tied up in open bets
        "max_daily_loss_pct": 0.05,  # stop betting for the day after this drawdown
        "max_bets_per_day": 3,
        "max_bets_per_event": 1,
        "min_price": 0.30,           # don't buy longshots below this
        "max_price": 0.85,           # don't pay more than this
        "min_volume_24h": 500,       # contracts traded in last 24h
        "max_spread": 0.04,          # ask - bid
    },
    "balanced": {
        "kelly_fraction": 0.25, "min_edge": 0.04, "min_confidence": 0.60,
        "max_stake_pct": 0.04, "max_stake_dollars": 25.0, "max_exposure_pct": 0.35,
        "max_daily_loss_pct": 0.10, "max_bets_per_day": 6, "max_bets_per_event": 1,
        "min_price": 0.15, "max_price": 0.90, "min_volume_24h": 250, "max_spread": 0.05,
    },
    "aggressive": {
        "kelly_fraction": 0.40, "min_edge": 0.03, "min_confidence": 0.50,
        "max_stake_pct": 0.07, "max_stake_dollars": 75.0, "max_exposure_pct": 0.55,
        "max_daily_loss_pct": 0.20, "max_bets_per_day": 10, "max_bets_per_event": 2,
        "min_price": 0.08, "max_price": 0.95, "min_volume_24h": 100, "max_spread": 0.07,
    },
    "degen": {
        "kelly_fraction": 0.60, "min_edge": 0.02, "min_confidence": 0.40,
        "max_stake_pct": 0.12, "max_stake_dollars": 200.0, "max_exposure_pct": 0.80,
        "max_daily_loss_pct": 0.35, "max_bets_per_day": 20, "max_bets_per_event": 3,
        "min_price": 0.03, "max_price": 0.97, "min_volume_24h": 50, "max_spread": 0.10,
    },
}

DEFAULT_SETTINGS: dict = {
    # --- master switches ---
    "paused": False,            # kill switch: no scans, no orders
    "dry_run": True,            # paper trading. Turn off only when you trust it.
    "paper_bankroll": 100.0,    # starting paper balance in dollars (dry run)

    # --- risk ---
    "risk_level": "balanced",   # conservative | balanced | aggressive | degen
    "overrides": {},            # any RISK_PRESETS field -> value

    # --- what to look at ---
    "sports": ["NFL", "NBA", "MLB", "NHL", "NCAAF", "NCAAB", "Soccer", "UFC", "Tennis"],
    "bet_types": ["winner"],    # winner (moneyline) | spread | total | partial (halves/quarters) | props
    "horizon_hours": 36,        # only games expected to finish within this window
    "min_hours_to_end": 3.0,    # skip games ending sooner than this = skip games already in progress

    # --- order execution ---
    "order_style": "take",      # take = IOC at the ask; make = post-only limit 1c better, expires
    "max_slippage": 0.01,       # take: pay up to ask + this
    "maker_expiry_minutes": 45,
    "fee_rate": 0.07,           # taker fee estimate: rate * P * (1-P) per contract

    # --- Claude / token budget ---
    "llm_backend": "auto",      # auto | claude_cli (subscription) | api (ANTHROPIC_API_KEY)
    "screen_model": "haiku",    # stage 1: cheap batch screen of every candidate
    "final_model": "sonnet",    # stage 2: second look at the few with an edge ("" to skip)
    "effort": "low",            # low keeps hidden thinking tokens small
    "final_web_search": False,  # let stage 2 search news/injuries (costs more tokens)
    "max_markets_per_screen": 40,
    "max_final_reviews": 3,
    "scan_interval_minutes": 90,
    "reeval_hours": 6,          # re-ask Claude about a market only after this long...
    "reeval_price_move": 0.04,  # ...or if the price moved this much
    "max_llm_calls_per_day": 16,
    "max_llm_calls_per_5h": 5,
    "max_tokens_per_day": 120000,

    # --- style ---
    "min_style_fit": 5,         # 0-10, how well a bet must match his style
}


class Settings:
    """Thread-safe settings with preset resolution."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._data = copy.deepcopy(DEFAULT_SETTINGS)
        if SETTINGS_FILE.exists():
            try:
                self._data.update(json.loads(SETTINGS_FILE.read_text()))
            except json.JSONDecodeError:
                pass
        self.save()

    def save(self) -> None:
        tmp = SETTINGS_FILE.with_suffix(".tmp")
        tmp.write_text(json.dumps(self._data, indent=2))
        tmp.replace(SETTINGS_FILE)

    def get(self, key: str):
        with self._lock:
            return copy.deepcopy(self._data.get(key, DEFAULT_SETTINGS.get(key)))

    def all(self) -> dict:
        with self._lock:
            return copy.deepcopy(self._data)

    def update(self, patch: dict) -> dict:
        with self._lock:
            for k, v in patch.items():
                if k == "overrides":
                    clean = {ok: ov for ok, ov in (v or {}).items()
                             if ok in RISK_PRESETS["balanced"] and ov not in (None, "")}
                    self._data["overrides"] = clean
                elif k in DEFAULT_SETTINGS:
                    self._data[k] = v
            if self._data.get("risk_level") not in RISK_PRESETS:
                self._data["risk_level"] = "balanced"
            self.save()
            return copy.deepcopy(self._data)

    def risk(self) -> dict:
        """Effective risk parameters = preset + overrides."""
        with self._lock:
            r = dict(RISK_PRESETS[self._data.get("risk_level", "balanced")])
            for k, v in self._data.get("overrides", {}).items():
                if k in r:
                    r[k] = type(r[k])(v)
            return r
