"""Your friend's betting style: what he writes himself + what we learn from his Kalshi history.

Learning from history is plain arithmetic over his fills, so it costs zero Claude tokens.
"""
from __future__ import annotations

import collections
import json
import time

from .config import STYLE_FILE
from .kalshi import Kalshi, f

SPORT_KEYS = [  # (sport label, ticker/title keywords) - order matters (WNBA before NBA, etc.)
    ("WNBA", ["WNBA"]), ("NCAAB", ["NCAAMB", "NCAAWB", "NCAAB", "MARCHMADNESS", "COLLEGE BASKETBALL"]),
    ("NCAAF", ["NCAAF", "CFB", "COLLEGE FOOTBALL"]), ("NFL", ["NFL", "SUPERBOWL"]),
    ("NBA", ["NBA"]), ("MLB", ["MLB", "WORLDSERIES"]), ("NHL", ["NHL", "STANLEY"]),
    ("UFC", ["UFC", "MMA"]), ("Boxing", ["BOXING"]), ("Tennis", ["ATP", "WTA", "TENNIS"]),
    ("Golf", ["PGA", "GOLF"]), ("F1", ["F1", "FORMULA"]), ("NASCAR", ["NASCAR"]),
    ("Soccer", ["EPL", "UCL", "MLS", "LALIGA", "SERIEA", "BUNDESLIGA", "LIGUE1", "SOCCER",
                "PREMIER LEAGUE", "CHAMPIONS LEAGUE", "FIFA", "WORLD CUP", "UEL"]),
    ("Esports", ["LOL", "CSGO", "CS2", "VALORANT", "DOTA", "ESPORT"]),
]

BET_TYPES = ("winner", "spread", "total", "partial", "props")


def market_kind(series: dict) -> str:
    """Classify a series by bet type from its ticker, e.g. KXNBAGAME -> winner, KXNFLSPREAD -> spread."""
    tk = (series.get("ticker") or "").upper()
    if any(h in tk for h in ("1H", "2H", "1Q", "2Q", "3Q", "4Q", "1P", "2P", "3P", "FIRST", "HALF")):
        return "partial"   # halves, quarters, periods, first scorer...
    if "SPREAD" in tk:
        return "spread"
    if "TOTAL" in tk:
        return "total"
    if any(h in tk for h in ("GAME", "MATCH", "FIGHT", "BOUT")):
        return "winner"
    return "props"         # player props, specials, awards, futures


DEFAULT_STYLE = {
    "notes": "",           # in his words: how he bets, what he likes, what he avoids
    "lean": "any",         # any | favorites | underdogs
    "love_teams": [],
    "avoid_teams": [],
    "learned": "",         # filled in by "Learn from my Kalshi history"
    "learned_stats": {},
}


def sport_of(text: str) -> str | None:
    t = (text or "").upper()
    for label, keys in SPORT_KEYS:
        if any(k in t for k in keys):
            return label
    return None


def load_style() -> dict:
    s = dict(DEFAULT_STYLE)
    if STYLE_FILE.exists():
        try:
            s.update(json.loads(STYLE_FILE.read_text()))
        except json.JSONDecodeError:
            pass
    return s


def save_style(patch: dict) -> dict:
    s = load_style()
    for k in ("notes", "lean", "love_teams", "avoid_teams", "learned"):
        if k in patch:
            s[k] = patch[k]
    for k in ("love_teams", "avoid_teams"):
        if isinstance(s[k], str):
            s[k] = [t.strip() for t in s[k].split(",") if t.strip()]
    if s["lean"] not in ("any", "favorites", "underdogs"):
        s["lean"] = "any"
    STYLE_FILE.write_text(json.dumps(s, indent=2))
    return s


def style_prompt(s: dict) -> str:
    """Compact style block for the system prompt (kept stable so it caches)."""
    parts = []
    if s.get("notes"):
        parts.append(f"In his words: {s['notes'].strip()[:600]}")
    if s.get("lean") != "any":
        parts.append(f"Leans toward {s['lean']}.")
    if s.get("love_teams"):
        parts.append("Likes betting on: " + ", ".join(s["love_teams"][:15]) + ".")
    if s.get("avoid_teams"):
        parts.append("Never bets on: " + ", ".join(s["avoid_teams"][:15]) + ".")
    if s.get("learned"):
        parts.append(f"From his history: {s['learned'][:500]}")
    return "\n".join(parts) or "No stated style: treat every sport and price range as fitting (fit=7)."


def learn_from_history(k: Kalshi, days: int = 180) -> dict:
    """Summarise his past Kalshi fills into a style profile. No LLM involved."""
    fills = k.fills(min_ts=int(time.time() - days * 86400))
    buys = [x for x in fills if (x.get("action") or "buy") == "buy"]
    if not buys:
        return save_style({"learned": "No Kalshi fills found in the last %d days." % days})
    by_sport = collections.Counter()
    stake_by_sport = collections.Counter()
    prices, yes_n, dog_n = [], 0, 0
    tickers = collections.defaultdict(float)
    for x in buys:
        side = x.get("outcome_side") or x.get("side") or "yes"
        price = f(x.get("yes_price_dollars") if side == "yes" else x.get("no_price_dollars"))
        cnt = f(x.get("count_fp"), f(x.get("count")))
        stake = price * cnt
        sport = sport_of(x.get("ticker", "")) or "Other"
        by_sport[sport] += 1
        stake_by_sport[sport] += stake
        prices.append(price)
        tickers[x.get("ticker", "")] += stake
        yes_n += side == "yes"
        dog_n += price < 0.5
    n = len(buys)
    bets = list(tickers.values())
    avg_price = sum(prices) / n
    median_bet = sorted(bets)[len(bets) // 2] if bets else 0
    top = ", ".join(f"{s} {c * 100 // n}%" for s, c in by_sport.most_common(5))
    lean = "underdogs" if dog_n / n > 0.6 else "favorites" if dog_n / n < 0.35 else "any"
    summary = (f"{len(tickers)} markets / {n} fills in {days}d. Sports: {top}. "
               f"Avg entry price {avg_price:.2f} ({dog_n * 100 // n}% underdogs, under 0.50). "
               f"Buys YES {yes_n * 100 // n}% of the time. Typical stake per market ${median_bet:.0f}.")
    stats = {"markets": len(tickers), "fills": n, "by_sport": dict(by_sport),
             "avg_price": round(avg_price, 3), "underdog_share": round(dog_n / n, 3),
             "yes_share": round(yes_n / n, 3), "median_stake": round(median_bet, 2)}
    s = load_style()
    patch = {"learned": summary}
    if s.get("lean") == "any":
        patch["lean"] = lean
    s = save_style(patch)
    s["learned_stats"] = stats
    STYLE_FILE.write_text(json.dumps(s, indent=2))
    return s
