"""Minimal Kalshi Trade API v2 client.

Notes (from docs.kalshi.com, checked Dec 2026):
- Auth headers KALSHI-ACCESS-KEY / -TIMESTAMP (ms) / -SIGNATURE (base64).
  Signed message = timestamp + METHOD + path (path includes /trade-api/v2, no query string).
  RSA keys: RSA-PSS SHA256, salt = digest length. Ed25519 keys: sign the bytes directly.
- Prices are "*_dollars" strings, sizes are "*_fp" strings.
- Orders go to POST /portfolio/events/orders (V2). The book is YES-only:
  side "bid" = buy YES at price, side "ask" = sell YES at price == buy NO at (1 - price).
"""
from __future__ import annotations

import base64
import os
import random
import threading
import time
import uuid
from urllib.parse import urlparse

import requests
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ed25519, padding, rsa

BASE_URLS = {
    "prod": "https://external-api.kalshi.com/trade-api/v2",
    "demo": "https://external-api.demo.kalshi.co/trade-api/v2",
}


class KalshiError(RuntimeError):
    def __init__(self, status: int, body: str):
        super().__init__(f"Kalshi HTTP {status}: {body[:300]}")
        self.status = status
        self.body = body


def f(x, default: float = 0.0) -> float:
    """Parse Kalshi fixed-point / dollar strings."""
    try:
        return float(x)
    except (TypeError, ValueError):
        return default


class Kalshi:
    def __init__(self, key_id: str, private_key_pem: bytes, env: str = "demo",
                 max_rps: float = 8.0):
        self.env = env if env in BASE_URLS else "demo"
        self.base = BASE_URLS[self.env]
        self.path_prefix = urlparse(self.base).path  # /trade-api/v2
        self.key_id = key_id
        self.key = serialization.load_pem_private_key(private_key_pem, password=None)
        if not isinstance(self.key, (rsa.RSAPrivateKey, ed25519.Ed25519PrivateKey)):
            raise ValueError("Kalshi key must be an RSA or Ed25519 private key")
        self.s = requests.Session()
        self._min_gap = 1.0 / max_rps
        self._last = 0.0
        self._lock = threading.Lock()

    @classmethod
    def from_env(cls) -> "Kalshi":
        key_id = os.environ.get("KALSHI_API_KEY_ID", "").strip()
        path = os.environ.get("KALSHI_PRIVATE_KEY_PATH", "").strip()
        pem = os.environ.get("KALSHI_PRIVATE_KEY", "").replace("\\n", "\n").encode()
        if path:
            pem = open(os.path.expanduser(path), "rb").read()
        if not key_id or not pem:
            raise RuntimeError("Set KALSHI_API_KEY_ID and KALSHI_PRIVATE_KEY_PATH in .env")
        return cls(key_id, pem, os.environ.get("KALSHI_ENV", "demo").strip().lower())

    # -- low level ---------------------------------------------------------
    def _sign(self, ts: str, method: str, path: str) -> str:
        msg = (ts + method + path).encode()
        if isinstance(self.key, ed25519.Ed25519PrivateKey):
            sig = self.key.sign(msg)
        else:
            sig = self.key.sign(
                msg,
                padding.PSS(mgf=padding.MGF1(hashes.SHA256()), salt_length=padding.PSS.DIGEST_LENGTH),
                hashes.SHA256(),
            )
        return base64.b64encode(sig).decode()

    def _throttle(self) -> None:
        with self._lock:
            wait = self._last + self._min_gap - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            self._last = time.monotonic()

    def request(self, method: str, endpoint: str, params: dict | None = None,
                json: dict | None = None, retries: int = 4) -> dict:
        method = method.upper()
        path = self.path_prefix + endpoint
        for attempt in range(retries + 1):
            self._throttle()
            ts = str(int(time.time() * 1000))
            headers = {
                "KALSHI-ACCESS-KEY": self.key_id,
                "KALSHI-ACCESS-TIMESTAMP": ts,
                "KALSHI-ACCESS-SIGNATURE": self._sign(ts, method, path),
                "Content-Type": "application/json",
            }
            try:
                r = self.s.request(method, self.base + endpoint, params=params, json=json,
                                   headers=headers, timeout=20)
            except requests.RequestException:
                if attempt == retries:
                    raise
                time.sleep(2 ** attempt + random.random())
                continue
            # Retry only on rate limit / server errors, and never re-send an order
            # whose outcome is unknown (client_order_id makes duplicates fail safely anyway).
            if r.status_code == 429 or r.status_code >= 500:
                if attempt == retries:
                    raise KalshiError(r.status_code, r.text)
                time.sleep(2 ** attempt + random.random())
                continue
            if r.status_code >= 400:
                raise KalshiError(r.status_code, r.text)
            return r.json() if r.content else {}
        raise KalshiError(0, "unreachable")

    def _paged(self, endpoint: str, key: str, params: dict, max_pages: int = 50) -> list:
        out, params = [], dict(params)
        for _ in range(max_pages):
            data = self.request("GET", endpoint, params=params)
            out.extend(data.get(key) or [])
            cursor = data.get("cursor")
            if not cursor:
                break
            params["cursor"] = cursor
        return out

    # -- market data -------------------------------------------------------
    def sports_series(self) -> list[dict]:
        """All series tagged Sports. Falls back to scanning every series if the
        category filter returns nothing (category names are not documented)."""
        data = self.request("GET", "/series", params={"category": "Sports"})
        series = data.get("series") or []
        if not series:
            alls = self.request("GET", "/series").get("series") or []
            series = [s for s in alls
                      if "sport" in " ".join([s.get("category") or ""] + (s.get("categories") or [])).lower()]
        return series

    def open_markets(self, series_ticker: str) -> list[dict]:
        return self._paged("/markets", "markets", {
            "series_ticker": series_ticker, "status": "open", "mve_filter": "exclude", "limit": 1000,
        }, max_pages=10)

    def event_titles(self, event_tickers: list[str]) -> dict[str, str]:
        out = {}
        for i in range(0, len(event_tickers), 100):
            chunk = event_tickers[i:i + 100]
            for ev in self._paged("/events", "events", {"tickers": ",".join(chunk), "limit": 200}, max_pages=3):
                out[ev["event_ticker"]] = ev.get("title") or ev.get("sub_title") or ""
        return out

    def market(self, ticker: str) -> dict:
        return self.request("GET", f"/markets/{ticker}").get("market", {})

    # -- portfolio ---------------------------------------------------------
    def balance(self) -> dict:
        d = self.request("GET", "/portfolio/balance")
        return {
            "cash": f(d.get("balance_dollars"), (d.get("balance") or 0) / 100),
            "positions_value": f(d.get("portfolio_value_dollars")),
        }

    def positions(self) -> list[dict]:
        return self._paged("/portfolio/positions", "market_positions",
                           {"limit": 1000, "count_filter": "position"}, max_pages=10)

    def fills(self, min_ts: int | None = None, max_pages: int = 20) -> list[dict]:
        params = {"limit": 1000}
        if min_ts:
            params["min_ts"] = int(min_ts)
        return self._paged("/portfolio/fills", "fills", params, max_pages=max_pages)

    # -- orders ------------------------------------------------------------
    def place_order(self, ticker: str, buy: str, price: float, count: int,
                    time_in_force: str = "immediate_or_cancel", post_only: bool = False,
                    expiration_time: int | None = None) -> dict:
        """buy='yes' -> bid YES at price. buy='no' -> ask YES at (1-price), i.e. buy NO at price."""
        if buy not in ("yes", "no"):
            raise ValueError("buy must be 'yes' or 'no'")
        if count < 1 or not (0.01 <= price <= 0.99):
            raise ValueError(f"bad order count={count} price={price}")
        book_price = price if buy == "yes" else round(1 - price, 4)
        body = {
            "ticker": ticker,
            "side": "bid" if buy == "yes" else "ask",
            "count": f"{int(count)}.00",
            "price": f"{book_price:.4f}",
            "time_in_force": time_in_force,
            "self_trade_prevention_type": "taker_at_cross",
            "client_order_id": f"ap-{uuid.uuid4().hex[:24]}",
        }
        if post_only:
            body["post_only"] = True
        if expiration_time and time_in_force == "good_till_canceled":
            body["expiration_time"] = int(expiration_time)
        return self.request("POST", "/portfolio/events/orders", json=body, retries=0)
