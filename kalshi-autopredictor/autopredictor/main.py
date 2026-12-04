"""24/7 loop + local dashboard.

    python run.py            # run forever, dashboard on http://127.0.0.1:8787
    python run.py --once     # one scan, then exit (good for testing)
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from .brain import Brain
from .config import RISK_PRESETS, Settings, load_dotenv
from .kalshi import Kalshi
from .store import Store
from .strategy import Engine
from .style import learn_from_history, load_style, save_style

DASHBOARD_HTML = (Path(__file__).parent / "dashboard.html").read_text()


class App:
    def __init__(self) -> None:
        load_dotenv()
        self.settings = Settings()
        self.store = Store()
        self.brain = Brain(self.settings, self.store)
        try:
            self.kalshi = Kalshi.from_env()
            self.store.log(f"Kalshi connected ({self.kalshi.env})")
        except Exception as e:  # noqa: BLE001 - surface any config problem on the dashboard
            self.kalshi = None
            self.store.log(f"Kalshi not connected: {e}", "error")
        self.engine = Engine(self.settings, self.store, self.brain, self.kalshi)
        self.scan_requested = threading.Event()
        self._bank_cache = (0.0, {})
        self.store.log(f"Claude backend: {self.brain.backend()}")

    # -- loop -------------------------------------------------------------
    def loop(self) -> None:
        last_scan = last_maint = 0.0
        while True:
            try:
                now = time.time()
                interval = self.settings.get("scan_interval_minutes") * 60
                if self.scan_requested.is_set() or now - last_scan >= interval:
                    self.scan_requested.clear()
                    last_scan = now
                    self.engine.scan()
                if now - last_maint >= 600:
                    last_maint = now
                    self.engine.maintain()
            except Exception as e:  # noqa: BLE001 - never die; log and keep going
                self.store.log(f"loop error: {e}\n{traceback.format_exc(limit=3)}", "error")
                time.sleep(60)
            self.scan_requested.wait(timeout=20)

    # -- dashboard data ---------------------------------------------------
    def bankroll(self) -> dict:
        ts, val = self._bank_cache
        if time.time() - ts > 30:
            try:
                val = self.engine.bankroll()
            except Exception as e:  # noqa: BLE001
                val = {"error": str(e)}
            self._bank_cache = (time.time(), val)
        return val

    def state(self) -> dict:
        db = self.store
        stats = {}
        for mode, dry in (("paper", 1), ("live", 0)):
            r = db.q("""SELECT COUNT(*) n, COALESCE(SUM(result=side),0) won,
                        COALESCE(SUM(pnl),0) pnl, COALESCE(SUM(cost),0) staked
                        FROM bets WHERE dry_run=? AND result IS NOT NULL""", (dry,))[0]
            r["open"] = len(db.open_bets(bool(dry)))
            stats[mode] = r
        return {
            "settings": self.settings.all(), "risk": self.settings.risk(), "presets": RISK_PRESETS,
            "style": load_style(), "bankroll": self.bankroll(), "claude": self.brain.status(),
            "kalshi": {"connected": bool(self.kalshi), "env": getattr(self.kalshi, "env", None)},
            "last_scan": self.engine.last_scan_summary, "stats": stats,
            "bets": db.q("SELECT * FROM bets ORDER BY id DESC LIMIT 60"),
            "log": db.q("SELECT ts, level, msg FROM log ORDER BY id DESC LIMIT 80"),
        }


def make_handler(app: App):
    password = os.environ.get("DASHBOARD_PASSWORD", "")

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):  # keep stdout clean
            pass

        def _auth(self) -> bool:
            if not password:
                return True
            got = self.headers.get("Authorization", "")
            if got.startswith("Basic ") and base64.b64decode(got[6:]).decode(errors="ignore").split(":", 1)[-1] == password:
                return True
            self.send_response(401)
            self.send_header("WWW-Authenticate", 'Basic realm="autopredictor"')
            self.end_headers()
            return False

        def _send(self, code: int, body, ctype="application/json") -> None:
            data = body.encode() if isinstance(body, str) else json.dumps(body, default=str).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if not self._auth():
                return
            if self.path in ("/", "/index.html"):
                return self._send(200, DASHBOARD_HTML, "text/html; charset=utf-8")
            if self.path == "/api/state":
                return self._send(200, app.state())
            self._send(404, {"error": "not found"})

        def do_POST(self):
            if not self._auth():
                return
            try:
                body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0)) or 0) or b"{}")
            except json.JSONDecodeError:
                return self._send(400, {"error": "bad json"})
            if self.path == "/api/settings":
                if body.get("dry_run") is False and app.settings.get("dry_run") and body.get("confirm") != "LIVE":
                    return self._send(400, {"error": "type LIVE to confirm real-money betting"})
                body.pop("confirm", None)
                app.settings.update(body)
                app._bank_cache = (0.0, {})
                app.store.log(f"settings changed: {', '.join(body.keys())}")
                return self._send(200, {"ok": True})
            if self.path == "/api/style":
                save_style(body)
                app.store.log("style profile updated")
                return self._send(200, {"ok": True})
            if self.path == "/api/action":
                act = body.get("action")
                if act == "scan_now":
                    app.scan_requested.set()
                    return self._send(200, {"ok": True})
                if act == "learn_style":
                    if not app.kalshi:
                        return self._send(400, {"error": "Kalshi not connected"})
                    s = learn_from_history(app.kalshi)
                    app.store.log("learned style from Kalshi history")
                    return self._send(200, {"ok": True, "style": s})
            self._send(404, {"error": "not found"})

    return H


def main() -> None:
    ap = argparse.ArgumentParser(description="Kalshi sports autopredictor")
    ap.add_argument("--once", action="store_true", help="run one scan and exit")
    args = ap.parse_args()
    app = App()
    if args.once:
        print(json.dumps(app.engine.scan(), indent=2, default=str))
        return
    host = os.environ.get("DASHBOARD_HOST", "127.0.0.1")
    port = int(os.environ.get("DASHBOARD_PORT", "8787"))
    if host not in ("127.0.0.1", "localhost") and not os.environ.get("DASHBOARD_PASSWORD"):
        raise SystemExit("Set DASHBOARD_PASSWORD before exposing the dashboard beyond localhost.")
    threading.Thread(target=app.loop, daemon=True).start()
    app.store.log(f"dashboard on http://{host}:{port}")
    ThreadingHTTPServer((host, port), make_handler(app)).serve_forever()


if __name__ == "__main__":
    main()
