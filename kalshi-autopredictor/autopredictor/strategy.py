"""The prediction + betting engine.

Token-saving pipeline (most of the work is free, plain Python):
  1. Pull open sports markets from Kalshi (free).
  2. Hard filters: sport, time window, price range, liquidity, spread, already-held (free).
  3. Skip markets Claude judged recently unless the price moved (cache, free).
  4. Stage 1: ONE batched call on a cheap model rates up to ~40 markets, one line each.
  5. Stage 2: a stronger model double-checks only the few with a real edge.
  6. Kelly sizing + risk limits decide the stake (free).
"""
from __future__ import annotations

import datetime as dt
import math
import time
from collections import defaultdict

from .brain import Brain, BudgetExceeded, local_midnight
from .config import Settings
from .kalshi import Kalshi, KalshiError, f
from .store import Store
from .style import load_style, market_kind, sport_of, style_prompt

SCREEN_SCHEMA = {
    "type": "object",
    "properties": {"r": {"type": "array", "items": {
        "type": "object",
        "properties": {"i": {"type": "string"}, "p": {"type": "number"},
                       "c": {"type": "number"}, "f": {"type": "number"}},
        "required": ["i", "p", "c", "f"], "additionalProperties": False}}},
    "required": ["r"], "additionalProperties": False,
}
FINAL_SCHEMA = {
    "type": "object",
    "properties": {"r": {"type": "array", "items": {
        "type": "object",
        "properties": {"i": {"type": "string"}, "p": {"type": "number"}, "c": {"type": "number"},
                       "f": {"type": "number"}, "why": {"type": "string"}},
        "required": ["i", "p", "c", "f", "why"], "additionalProperties": False}}},
    "required": ["r"], "additionalProperties": False,
}

SYSTEM = """You price sports prediction markets on Kalshi for one bettor.
For each market estimate p = true probability that YES resolves (0-1).
The market price is a strong prior: markets are usually efficient, so only move away from it for a concrete reason you actually know (team strength, matchup, home edge, rest, known injuries, form). If you know little about a matchup, stay near the price and give low confidence.
c = confidence 0-1 that your p beats the market price (below 0.5 when unsure).
f = 0-10, how well betting on this market (on whichever side you favor) fits the bettor's style below.
Be calibrated and terse. JSON only.

BETTOR STYLE:
{style}"""


def _hours(ts_iso: str | None) -> float | None:
    if not ts_iso:
        return None
    try:
        t = dt.datetime.fromisoformat(ts_iso.replace("Z", "+00:00"))
        return (t - dt.datetime.now(dt.timezone.utc)).total_seconds() / 3600
    except ValueError:
        return None


def fee(price: float, rate: float) -> float:
    return rate * price * (1 - price)


class Engine:
    def __init__(self, settings: Settings, store: Store, brain: Brain, kalshi: Kalshi | None):
        self.s, self.db, self.brain, self.k = settings, store, brain, kalshi
        self.last_scan_summary: dict = {}
        self._titles: dict[str, str] = {}

    # ------------------------------------------------------------------ bankroll
    def bankroll(self) -> dict:
        """cash, value (cash + open positions), exposure, today's P&L and limit state."""
        dry = self.s.get("dry_run")
        if dry:
            settled = self.db.q("SELECT COALESCE(SUM(pnl),0) s FROM bets WHERE dry_run=1 AND result IS NOT NULL")[0]["s"]
            open_cost = sum(b["cost"] + b["fee"] for b in self.db.open_bets(True))
            cash = self.s.get("paper_bankroll") + settled - open_cost
            value, exposure = cash + open_cost, open_cost
        else:
            if not self.k:
                return {"error": "Kalshi not connected"}
            bal = self.k.balance()
            cash, exposure = bal["cash"], bal["positions_value"]
            value = cash + exposure
        today = dt.date.today().isoformat()
        key = f"day_start_{'paper' if dry else 'live'}"
        start = self.db.kget(key)
        if not start or start.get("date") != today:
            start = {"date": today, "value": value}
            self.db.kset(key, start)
        pnl = value - start["value"]
        limit = self.s.risk()["max_daily_loss_pct"] * start["value"]
        return {"mode": "paper" if dry else "live", "cash": round(cash, 2), "value": round(value, 2),
                "exposure": round(exposure, 2), "day_start": round(start["value"], 2),
                "day_pnl": round(pnl, 2), "stopped_for_day": pnl <= -limit and start["value"] > 0}

    # ------------------------------------------------------------------ discovery
    def discover(self) -> list[dict]:
        """Open markets in the enabled sports, flattened, with event context."""
        cache = self.db.kget("series_cache")
        if not cache or time.time() - cache["ts"] > 24 * 3600:
            cache = {"ts": time.time(), "series": self.k.sports_series()}
            self.db.kset("series_cache", cache)
        wanted, kinds = set(self.s.get("sports")), set(self.s.get("bet_types"))
        dead = self.db.kget("dead_series", {})  # series with nothing open: re-check every 12h
        now = time.time()
        markets = []
        for sr in cache["series"]:
            tk = sr.get("ticker", "")
            sport = sport_of(f"{tk} {sr.get('title', '')}")
            if sport not in wanted or market_kind(sr) not in kinds or now - dead.get(tk, 0) < 12 * 3600:
                continue
            try:
                ms = self.k.open_markets(tk)
            except KalshiError as e:
                self.db.log(f"markets {tk}: {e}", "warn")
                continue
            if not ms:
                dead[tk] = now
            for m in ms:
                m["_sport"], m["_series_title"] = sport, sr.get("title", "")
                markets.append(m)
        self.db.kset("dead_series", dead)
        return markets

    def add_event_titles(self, markets: list[dict]) -> None:
        need = sorted({m["event_ticker"] for m in markets if m["event_ticker"] not in self._titles})
        if need:
            try:
                self._titles.update(self.k.event_titles(need))
            except KalshiError as e:
                self.db.log(f"event titles: {e}", "warn")
        for m in markets:
            m["_event_title"] = self._titles.get(m["event_ticker"]) or m["_series_title"]

    def filter_markets(self, markets: list[dict], held: set[str], risk: dict) -> list[dict]:
        s, style = self.s, load_style()
        avoid = [t.lower() for t in style.get("avoid_teams", [])]
        out = []
        for m in markets:
            if m.get("market_type", "binary") != "binary" or m.get("status") not in ("active", "open"):
                continue
            if m["ticker"] in held:
                continue
            # expected_expiration_time ~ when the game should be over (close_time is days later).
            hrs = _hours(m.get("expected_expiration_time") or m.get("occurrence_datetime"))
            if hrs is None or not (s.get("min_hours_to_end") <= hrs <= s.get("horizon_hours")):
                continue
            if (_hours(m.get("close_time")) or 0) <= 0:
                continue
            ya, yb, na = f(m.get("yes_ask_dollars")), f(m.get("yes_bid_dollars")), f(m.get("no_ask_dollars"))
            if not ya or not na or ya >= 1 or na >= 1:
                continue
            if ya - yb > risk["max_spread"]:
                continue
            if not (risk["min_price"] <= ya <= risk["max_price"] or risk["min_price"] <= na <= risk["max_price"]):
                continue
            if f(m.get("volume_24h_fp")) < risk["min_volume_24h"]:
                continue
            label = m.get("title") or m.get("yes_sub_title") or (m.get("rules_primary") or "")[:120]
            m.update(_ya=ya, _yb=yb, _na=na, _hrs=hrs, _label=label)
            out.append(m)
        self.add_event_titles(out)
        return [m for m in out
                if not any(a in f"{m['_label']} {m['_event_title']}".lower() for a in avoid if a)]

    def needs_eval(self, m: dict) -> bool:
        e = self.db.get_eval(m["ticker"])
        if not e:
            return True
        stale = time.time() - e["ts"] > self.s.get("reeval_hours") * 3600
        moved = abs((e["yes_ask"] or 0) - m["_ya"]) >= self.s.get("reeval_price_move")
        return stale or moved

    # ------------------------------------------------------------------ prompting
    @staticmethod
    def _lines(batch: list[dict], ids: dict, detail: bool = False) -> str:
        by_event = defaultdict(list)
        for m in batch:
            by_event[(m["_sport"], m["_event_title"])].append(m)
        rows = []
        for (sport, title), ms in by_event.items():
            rows.append(f"## {sport}: {title}")
            for m in ms:
                rows.append(f"{ids[m['ticker']]}|YES={m['_label']}|yes {m['_yb']:.2f}/{m['_ya']:.2f}"
                            f"|no ask {m['_na']:.2f}|game ends in ~{m['_hrs']:.0f}h|vol24h {f(m.get('volume_24h_fp')):.0f}")
                if detail and m.get("rules_primary"):
                    rows.append(f"  rules: {m['rules_primary'][:280]}")
        return "\n".join(rows)

    def screen(self, batch: list[dict]) -> None:
        if not batch:
            return
        ids = {m["ticker"]: f"m{i}" for i, m in enumerate(batch)}
        back = {v: k for k, v in ids.items()}
        now = dt.datetime.now().astimezone().strftime("%a %Y-%m-%d %H:%M %Z")
        prompt = (f"Now: {now}. Rate every market. Prices are $ per $1 contract.\n"
                  f"id|what YES means|yes bid/ask|no ask|time to resolution|volume\n{self._lines(batch, ids)}")
        model = self.s.get("screen_model")
        out = self.brain.ask(SYSTEM.format(style=style_prompt(load_style())), prompt, SCREEN_SCHEMA, model, 1)
        by_t = {m["ticker"]: m for m in batch}
        for r in (out or {}).get("r", []):
            t = back.get(r.get("i"))
            if t:
                self.db.put_eval(t, by_t[t]["_ya"], min(max(float(r["p"]), 0.01), 0.99),
                                 float(r["c"]), float(r["f"]), 1, model)

    def final_review(self, picks: list[dict]) -> None:
        model = self.s.get("final_model")
        if not model or not picks:
            return
        ids = {m["ticker"]: f"m{i}" for i, m in enumerate(picks)}
        back = {v: k for k, v in ids.items()}
        web = self.s.get("final_web_search")
        prompt = ("Second look at these markets a quick screen flagged as mispriced. Be skeptical: "
                  "the market is usually right. " +
                  ("You may web-search for injuries/lineups/news (max 2 searches per market). " if web else "") +
                  "Give your final p, c, f and a <=20 word reason.\n" + self._lines(picks, ids, detail=True))
        out = self.brain.ask(SYSTEM.format(style=style_prompt(load_style())), prompt, FINAL_SCHEMA, model, 2,
                             web_search=web)
        by_t = {m["ticker"]: m for m in picks}
        for r in (out or {}).get("r", []):
            t = back.get(r.get("i"))
            if t:
                self.db.put_eval(t, by_t[t]["_ya"], min(max(float(r["p"]), 0.01), 0.99),
                                 float(r["c"]), float(r["f"]), 2, model, r.get("why", "")[:200])

    # ------------------------------------------------------------------ edge & sizing
    def best_side(self, m: dict, e: dict, risk: dict) -> dict | None:
        rate = self.s.get("fee_rate")
        opts = []
        for side, price, q in (("yes", m["_ya"], e["p"]), ("no", m["_na"], 1 - e["p"])):
            if not (risk["min_price"] <= price <= risk["max_price"]):
                continue
            edge = q - price - fee(price, rate)
            opts.append({"side": side, "price": price, "q": q, "edge": edge})
        return max(opts, key=lambda o: o["edge"]) if opts else None

    def size(self, pick: dict, bank: dict, risk: dict) -> int:
        c = pick["price"] + fee(pick["price"], self.s.get("fee_rate"))
        if c >= 1 or pick["q"] <= c:
            return 0
        kelly = (pick["q"] - c) / (1 - c)
        value = bank["value"]
        stake = value * risk["kelly_fraction"] * kelly
        stake = min(stake, value * risk["max_stake_pct"], risk["max_stake_dollars"],
                    value * risk["max_exposure_pct"] - bank["exposure"], bank["cash"] - 0.5)
        return max(int(math.floor(stake / c)), 0)

    # ------------------------------------------------------------------ orders
    def place(self, m: dict, pick: dict, count: int, e: dict, dry: bool) -> dict | None:
        s, rate = self.s, self.s.get("fee_rate")
        style = s.get("order_style")
        bid = m["_yb"] if pick["side"] == "yes" else round(1 - m["_ya"], 2)
        if style == "make":
            price = min(round(bid + 0.01, 2), round(pick["price"] - 0.01, 2))
        else:
            ceiling = pick["q"] - fee(pick["price"], rate) - 0.005  # never pay past zero edge
            price = round(min(pick["price"] + s.get("max_slippage"), ceiling), 2)
        if price < 0.01 or price < pick["price"] - 0.05:
            return None
        row = dict(ts=time.time(), ticker=m["ticker"], event_ticker=m.get("event_ticker", ""),
                   label=f"{m['_sport']}: {m['_event_title']} - {m['_label']}", side=pick["side"],
                   price=price, count=count, cost=round(price * count, 2),
                   fee=round(fee(price, rate) * count, 2), p=e["p"], edge=round(pick["edge"], 4),
                   conf=e["conf"], fit=e["fit"], reason=e.get("note") or "", dry_run=int(dry),
                   close_ts=time.time() + (m["_hrs"] or 0) * 3600, filled=0, status="new", order_id="")
        if dry:
            row.update(status="paper", filled=count)
        else:
            try:
                if style == "make":
                    resp = self.k.place_order(m["ticker"], pick["side"], price, count,
                                              time_in_force="good_till_canceled", post_only=True,
                                              expiration_time=int(time.time() + s.get("maker_expiry_minutes") * 60))
                else:
                    resp = self.k.place_order(m["ticker"], pick["side"], price, count)
            except (KalshiError, ValueError) as ex:
                self.db.log(f"order failed {m['ticker']}: {ex}", "error")
                return None
            filled = int(f(resp.get("fill_count")))
            row.update(order_id=resp.get("order_id", ""), filled=filled,
                       status="filled" if filled >= count else ("resting" if style == "make" else "partial"))
            if filled:
                avg = f(resp.get("average_fill_price"), price)
                if pick["side"] == "no" and avg > 0 and abs((1 - avg) - price) < abs(avg - price):
                    avg = 1 - avg  # reported in YES-book terms
                row.update(price=round(avg, 4), cost=round(avg * filled, 2),
                           fee=round(f(resp.get("average_fee_paid")) * filled, 2) or row["fee"])
        self.db.add_bet(**row)
        verb = "PAPER BET" if dry else "BET"
        self.db.log(f"{verb} {row['label']}: buy {pick['side'].upper()} x{count} @ ${price:.2f} "
                    f"(Claude p={e['p']:.2f}, edge {pick['edge'] * 100:.1f}c, conf {e['conf']:.2f}, fit {e['fit']:.0f})")
        return row

    # ------------------------------------------------------------------ main scan
    def scan(self) -> dict:
        s = self.s
        summary = {"ts": time.time(), "markets": 0, "candidates": 0, "screened": 0, "reviewed": 0, "bets": 0}
        self.last_scan_summary = summary
        if s.get("paused"):
            summary["note"] = "paused"
            return summary
        if not self.k:
            summary["note"] = "Kalshi not connected (check .env)"
            return summary
        dry, risk = s.get("dry_run"), s.risk()
        bank = self.bankroll()
        if bank.get("stopped_for_day"):
            summary["note"] = "daily loss limit hit - no new bets today"
            self.db.log(summary["note"], "warn")
            return summary
        bets_today = len(self.db.bets_since(local_midnight(), dry))
        if bets_today >= risk["max_bets_per_day"]:
            summary["note"] = "max bets for today reached"
            return summary

        if dry:
            held = {b["ticker"] for b in self.db.open_bets(True)}
        else:
            held = {p["ticker"] for p in self.k.positions() if f(p.get("position_fp")) != 0}
            held |= {b["ticker"] for b in self.db.q("SELECT ticker FROM bets WHERE dry_run=0 AND status='resting'")}
        markets = self.discover()
        cands = self.filter_markets(markets, held, risk)
        summary.update(markets=len(markets), candidates=len(cands))

        # Stage 1: batch-screen only markets that need a (re)look, soonest + most liquid first.
        todo = sorted((m for m in cands if self.needs_eval(m)),
                      key=lambda m: (m["_hrs"], -f(m.get("volume_24h_fp"))))[: s.get("max_markets_per_screen")]
        try:
            if todo:
                self.screen(todo)
                summary["screened"] = len(todo)
        except BudgetExceeded as ex:
            summary["note"] = f"Claude budget: {ex}"

        # Score everything that has a fresh-enough judgment (new or cached).
        scored = []
        for m in cands:
            e = self.db.get_eval(m["ticker"])
            if not e or time.time() - e["ts"] > s.get("reeval_hours") * 3600 * 2:
                continue
            pick = self.best_side(m, e, risk)
            if pick and pick["edge"] >= risk["min_edge"] * 0.75:
                scored.append((pick["edge"] * max(e["conf"], 0.1), m, pick, e))
        scored.sort(key=lambda x: -x[0])

        # Stage 2: stronger model double-checks the top few that haven't been reviewed yet.
        review = [m for _, m, _, e in scored[: s.get("max_final_reviews")] if e["stage"] < 2]
        if review and s.get("final_model") and not summary.get("note"):
            try:
                self.final_review(review)
                summary["reviewed"] = len(review)
            except BudgetExceeded as ex:
                summary["note"] = f"Claude budget: {ex}"

        # Decide + place.
        per_event = defaultdict(int)
        for b in self.db.open_bets(dry):
            per_event[b["event_ticker"]] += 1
        by_t = {m["ticker"]: m for m in cands}
        final = []
        for _, m, _, _ in scored:
            e = self.db.get_eval(m["ticker"])
            pick = self.best_side(m, e, risk)
            if not pick or pick["edge"] < risk["min_edge"] or e["conf"] < risk["min_confidence"]:
                continue
            if e["fit"] < s.get("min_style_fit"):
                continue
            if s.get("final_model") and e["stage"] < 2:
                continue  # only bet after the second opinion agrees
            final.append((pick["edge"] * e["conf"], m["ticker"], pick, e))
        final.sort(key=lambda x: -x[0])
        for _, t, pick, e in final:
            m = by_t[t]
            if bets_today >= risk["max_bets_per_day"]:
                break
            if per_event[m.get("event_ticker", "")] >= risk["max_bets_per_event"]:
                continue
            bank = self.bankroll()
            count = self.size(pick, bank, risk)
            if count < 1:
                continue
            if self.place(m, pick, count, e, dry):
                bets_today += 1
                per_event[m.get("event_ticker", "")] += 1
                summary["bets"] += 1
        self.db.log(f"scan: {summary['markets']} markets, {summary['candidates']} pass filters, "
                    f"{summary['screened']} screened, {summary['reviewed']} reviewed, {summary['bets']} bets"
                    + (f" ({summary['note']})" if summary.get("note") else ""))
        return summary

    # ------------------------------------------------------------------ upkeep
    def maintain(self) -> None:
        """Settle finished bets (paper P&L, live stats) and update resting maker orders."""
        if not self.k:
            return
        now = time.time()
        for b in self.db.q("SELECT * FROM bets WHERE result IS NULL AND (filled>0 OR status='resting')"):
            try:
                if b["status"] == "resting" and b["order_id"]:
                    fills = self.k.request("GET", "/portfolio/fills", params={"order_id": b["order_id"]}).get("fills", [])
                    filled = int(sum(f(x.get("count_fp")) for x in fills))
                    expired = now - b["ts"] > self.s.get("maker_expiry_minutes") * 60 + 120
                    status = "filled" if filled >= b["count"] else ("expired" if expired else "resting")
                    self.db.x("UPDATE bets SET filled=?, status=?, cost=price*? WHERE id=?",
                              (filled, status, filled, b["id"]))
                    continue
                if b["close_ts"] and now < b["close_ts"]:
                    continue
                m = self.k.market(b["ticker"])
                res = (m.get("result") or "").lower()
                if res in ("yes", "no"):
                    won = res == b["side"]
                    pnl = (b["filled"] * (1 - b["price"]) if won else -b["filled"] * b["price"]) - b["fee"]
                    self.db.x("UPDATE bets SET result=?, pnl=? WHERE id=?", (res, round(pnl, 2), b["id"]))
                    self.db.log(f"settled {b['label']}: {'WON' if won else 'lost'} ${pnl:+.2f}"
                                + (" (paper)" if b["dry_run"] else ""))
                elif m.get("status") in ("finalized", "determined") and res:
                    self.db.x("UPDATE bets SET result=?, pnl=0 WHERE id=?", (res, b["id"]))
            except KalshiError as ex:
                self.db.log(f"maintain {b['ticker']}: {ex}", "warn")
