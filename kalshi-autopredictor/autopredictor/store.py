"""SQLite persistence: Claude judgments cache, bets, token usage, log."""
from __future__ import annotations

import json
import sqlite3
import threading
import time

from .config import DB_FILE

SCHEMA = """
CREATE TABLE IF NOT EXISTS evals (
  ticker TEXT PRIMARY KEY, ts REAL, yes_ask REAL, p REAL, conf REAL, fit REAL,
  stage INTEGER, model TEXT, note TEXT);
CREATE TABLE IF NOT EXISTS bets (
  id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, ticker TEXT, event_ticker TEXT,
  label TEXT, side TEXT, price REAL, count INTEGER, cost REAL, fee REAL,
  p REAL, edge REAL, conf REAL, fit REAL, reason TEXT, dry_run INTEGER,
  status TEXT, order_id TEXT, filled INTEGER, result TEXT, pnl REAL, close_ts REAL);
CREATE TABLE IF NOT EXISTS usage (
  id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, backend TEXT, model TEXT, stage INTEGER,
  in_tok INTEGER, out_tok INTEGER, cache_write INTEGER, cache_read INTEGER,
  cost_usd REAL, ok INTEGER, note TEXT);
CREATE TABLE IF NOT EXISTS log (id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, level TEXT, msg TEXT);
CREATE TABLE IF NOT EXISTS kv (k TEXT PRIMARY KEY, v TEXT);
"""


class Store:
    def __init__(self, path=DB_FILE):
        self.db = sqlite3.connect(str(path), check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.lock = threading.Lock()
        with self.lock:
            self.db.executescript(SCHEMA)
            self.db.commit()

    def q(self, sql: str, args: tuple = ()) -> list[dict]:
        with self.lock:
            return [dict(r) for r in self.db.execute(sql, args).fetchall()]

    def x(self, sql: str, args: tuple = ()) -> int:
        with self.lock:
            cur = self.db.execute(sql, args)
            self.db.commit()
            return cur.lastrowid

    # -- kv ------------------------------------------------------------
    def kget(self, k: str, default=None):
        r = self.q("SELECT v FROM kv WHERE k=?", (k,))
        return json.loads(r[0]["v"]) if r else default

    def kset(self, k: str, v) -> None:
        self.x("INSERT INTO kv(k,v) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v",
               (k, json.dumps(v)))

    # -- log -----------------------------------------------------------
    def log(self, msg: str, level: str = "info") -> None:
        print(time.strftime("%Y-%m-%d %H:%M:%S"), level.upper(), msg, flush=True)
        self.x("INSERT INTO log(ts,level,msg) VALUES(?,?,?)", (time.time(), level, msg))
        self.x("DELETE FROM log WHERE id < (SELECT MAX(id) - 2000 FROM log)")

    # -- evals cache ---------------------------------------------------
    def get_eval(self, ticker: str) -> dict | None:
        r = self.q("SELECT * FROM evals WHERE ticker=?", (ticker,))
        return r[0] if r else None

    def put_eval(self, ticker, yes_ask, p, conf, fit, stage, model, note="") -> None:
        self.x("""INSERT INTO evals(ticker,ts,yes_ask,p,conf,fit,stage,model,note)
                  VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(ticker) DO UPDATE SET
                  ts=excluded.ts, yes_ask=excluded.yes_ask, p=excluded.p, conf=excluded.conf,
                  fit=excluded.fit, stage=excluded.stage, model=excluded.model, note=excluded.note""",
               (ticker, time.time(), yes_ask, p, conf, fit, stage, model, note))

    # -- usage ---------------------------------------------------------
    def add_usage(self, backend, model, stage, in_tok, out_tok, cw, cr, cost, ok, note="") -> None:
        self.x("""INSERT INTO usage(ts,backend,model,stage,in_tok,out_tok,cache_write,cache_read,
                  cost_usd,ok,note) VALUES(?,?,?,?,?,?,?,?,?,?,?)""",
               (time.time(), backend, model, stage, in_tok, out_tok, cw, cr, cost, int(ok), note))

    def usage_since(self, since_ts: float) -> dict:
        r = self.q("""SELECT COUNT(*) calls, COALESCE(SUM(in_tok+cache_write+cache_read),0) inp,
                      COALESCE(SUM(out_tok),0) out, COALESCE(SUM(cost_usd),0) cost
                      FROM usage WHERE ts>=? AND note!='limit'""", (since_ts,))[0]
        r["tokens"] = r["inp"] + r["out"]
        return r

    # -- bets ----------------------------------------------------------
    def add_bet(self, **b) -> int:
        cols = ",".join(b.keys())
        marks = ",".join("?" for _ in b)
        return self.x(f"INSERT INTO bets({cols}) VALUES({marks})", tuple(b.values()))

    def bets_since(self, since_ts: float, dry_run: bool) -> list[dict]:
        return self.q("SELECT * FROM bets WHERE ts>=? AND dry_run=? AND (filled>0 OR status='resting') ORDER BY ts",
                      (since_ts, int(dry_run)))

    def open_bets(self, dry_run: bool) -> list[dict]:
        return self.q("SELECT * FROM bets WHERE dry_run=? AND filled>0 AND result IS NULL",
                      (int(dry_run),))
