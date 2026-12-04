"""Claude backends + the token budget governor.

Two ways to reach Claude:

1. claude_cli  - runs the official Claude Code CLI (`claude -p`) that your friend is
   logged into with HIS OWN Claude Pro account. Usage counts against his plan limits.
   Every call is stripped down to the minimum: no tools, no MCP servers, no settings,
   no CLAUDE.md, a tiny custom system prompt, low effort, JSON-schema output.
   Measured overhead of an empty call with these flags: ~1.7k input tokens.

2. api - Anthropic API key (pay-per-token, separate from the Pro plan). Haiku 5.5
   is $0.10 / $0.50 per million tokens, so a month of nonstop running costs cents.

The governor refuses calls past the daily / 5-hour caps and backs off when the
plan's usage limit is hit, so the bot never burns his whole allowance.
"""
from __future__ import annotations

import datetime as dt
import json
import os
import re
import shutil
import subprocess
import time

from .config import CLAUDE_SANDBOX, Settings
from .store import Store

API_MODELS = {"haiku": "claude-haiku-5-5", "sonnet": "claude-sonnet-5-5", "opus": "claude-opus-5-5"}
API_PRICES = {  # $/M tokens: input, output (cache reads ~10% of input, writes ~125%)
    "claude-haiku-5-5": (0.10, 0.50), "claude-sonnet-5-5": (2.0, 10.0), "claude-opus-5-5": (4.0, 20.0),
}
LIMIT_RE = re.compile(r"(usage limit|rate limit|limit reached|out of extra usage|too many requests|overloaded)", re.I)


class BudgetExceeded(Exception):
    pass


def local_midnight() -> float:
    now = dt.datetime.now()
    return dt.datetime(now.year, now.month, now.day).timestamp()


class Brain:
    def __init__(self, settings: Settings, store: Store):
        self.settings = settings
        self.store = store

    # -- backend selection -------------------------------------------------
    def backend(self) -> str:
        choice = self.settings.get("llm_backend")
        if choice in ("claude_cli", "api"):
            return choice
        if shutil.which("claude"):
            return "claude_cli"
        if os.environ.get("ANTHROPIC_API_KEY"):
            return "api"
        return "none"

    def status(self) -> dict:
        s = self.settings
        today = self.store.usage_since(local_midnight())
        last5h = self.store.usage_since(time.time() - 5 * 3600)
        month_start = dt.datetime.now().replace(day=1, hour=0, minute=0, second=0, microsecond=0).timestamp()
        month = self.store.usage_since(month_start)
        days_elapsed = max((time.time() - month_start) / 86400, 0.25)
        return {
            "backend": self.backend(),
            "claude_cli_found": bool(shutil.which("claude")),
            "api_key_set": bool(os.environ.get("ANTHROPIC_API_KEY")),
            "today": today, "last_5h": last5h, "month": month,
            "projected_month_tokens": int(month["tokens"] / days_elapsed * 30),
            "caps": {"calls_day": s.get("max_llm_calls_per_day"), "calls_5h": s.get("max_llm_calls_per_5h"),
                     "tokens_day": s.get("max_tokens_per_day")},
            "backoff_until": self.store.kget("backoff_until", 0),
        }

    def check_budget(self) -> None:
        s = self.settings
        if time.time() < self.store.kget("backoff_until", 0):
            raise BudgetExceeded("backing off after a Claude usage-limit response")
        today = self.store.usage_since(local_midnight())
        if today["calls"] >= s.get("max_llm_calls_per_day"):
            raise BudgetExceeded("daily Claude call cap reached")
        if today["tokens"] >= s.get("max_tokens_per_day"):
            raise BudgetExceeded("daily token cap reached")
        if self.store.usage_since(time.time() - 5 * 3600)["calls"] >= s.get("max_llm_calls_per_5h"):
            raise BudgetExceeded("5-hour Claude call cap reached")

    def _backoff(self, text: str) -> None:
        m = re.search(r"\|(\d{10})\b", text or "")  # CLI sometimes reports "...limit reached|<reset epoch>"
        prev = self.store.kget("backoff_secs", 1800)
        until = int(m.group(1)) + 60 if m else time.time() + prev
        self.store.kset("backoff_secs", min(prev * 2, 5 * 3600) if not m else 1800)
        self.store.kset("backoff_until", until)
        self.store.log(f"Claude usage limit hit; pausing Claude calls until "
                       f"{time.strftime('%H:%M', time.localtime(until))}", "warn")

    # -- main entry --------------------------------------------------------
    def ask(self, system: str, prompt: str, schema: dict, model: str, stage: int,
            web_search: bool = False) -> dict | None:
        self.check_budget()
        backend = self.backend()
        if backend == "claude_cli":
            out = self._ask_cli(system, prompt, schema, model, stage, web_search)
        elif backend == "api":
            out = self._ask_api(system, prompt, schema, model, stage, web_search)
        else:
            raise BudgetExceeded("no Claude backend: install/log in to Claude Code or set ANTHROPIC_API_KEY")
        if out is not None:
            self.store.kset("backoff_secs", 1800)
        return out

    # -- backend: Claude Code CLI on the user's own subscription ------------
    def _ask_cli(self, system, prompt, schema, model, stage, web_search) -> dict | None:
        cmd = [
            "claude", "-p",
            "--model", model,
            "--system-prompt", system,
            "--tools", "WebSearch" if web_search else "",
            "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands",
            "--no-session-persistence", "--output-format", "json",
            "--json-schema", json.dumps(schema),
            "--effort", self.settings.get("effort") or "low",
        ]
        if web_search:
            cmd += ["--allowedTools", "WebSearch", "--max-turns", "6"]
        env = dict(os.environ)
        env.pop("ANTHROPIC_API_KEY", None)  # make sure the CLI bills his subscription, not an API key
        try:
            proc = subprocess.run(cmd, input=prompt, capture_output=True, text=True,
                                  timeout=600, cwd=str(CLAUDE_SANDBOX), env=env)
        except subprocess.TimeoutExpired:
            self.store.log("Claude CLI timed out", "warn")
            return None
        raw = proc.stdout.strip()
        try:
            res = json.loads(raw.splitlines()[-1]) if raw else {}
        except json.JSONDecodeError:
            res = {}
        u = res.get("usage") or {}
        err_text = " ".join(str(x) for x in (res.get("result"), proc.stderr, res.get("api_error_status")) if x)
        ok = bool(res) and not res.get("is_error") and res.get("subtype") == "success"
        limited = (not ok) and (LIMIT_RE.search(err_text) or res.get("api_error_status") == 429)
        self.store.add_usage("claude_cli", model, stage, u.get("input_tokens", 0), u.get("output_tokens", 0),
                             u.get("cache_creation_input_tokens", 0), u.get("cache_read_input_tokens", 0),
                             res.get("total_cost_usd", 0.0), ok, "limit" if limited else "")
        if limited:
            self._backoff(err_text)
            return None
        if not ok:
            self.store.log(f"Claude CLI error: {err_text[:300] or 'no output (is `claude` logged in?)'}", "warn")
            return None
        out = res.get("structured_output")
        if out is None:
            try:
                out = json.loads(res.get("result") or "")
            except json.JSONDecodeError:
                return None
        return out

    # -- backend: Anthropic API key ----------------------------------------
    def _ask_api(self, system, prompt, schema, model, stage, web_search) -> dict | None:
        import anthropic  # imported lazily so the CLI-only setup doesn't need it

        model_id = API_MODELS.get(model, model)
        client = anthropic.Anthropic()
        kwargs = dict(
            model=model_id, max_tokens=8000,
            system=[{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
            messages=[{"role": "user", "content": prompt}],
            output_config={"effort": self.settings.get("effort") or "low",
                           "format": {"type": "json_schema", "schema": schema}},
        )
        if web_search:
            kwargs["tools"] = [{"type": "web_search_20260209", "name": "web_search", "max_uses": 3}]
        try:
            if model_id.startswith(("claude-sonnet-5-5", "claude-opus-5-5")):
                # On a safety decline, let the API re-run on a fallback model in the same call.
                resp = client.beta.messages.create(betas=["server-side-fallback-2026-07-01"],
                                                   fallbacks="default", **kwargs)
            else:
                resp = client.messages.create(**kwargs)
        except anthropic.RateLimitError as e:
            self.store.add_usage("api", model_id, stage, 0, 0, 0, 0, 0, False, "limit")
            self._backoff(str(e))
            return None
        except anthropic.APIStatusError as e:
            self.store.log(f"Anthropic API error {e.status_code}: {str(e)[:200]}", "warn")
            return None
        except anthropic.APIConnectionError as e:
            self.store.log(f"Anthropic API connection error: {e}", "warn")
            return None
        u = resp.usage
        cw = getattr(u, "cache_creation_input_tokens", 0) or 0
        cr = getattr(u, "cache_read_input_tokens", 0) or 0
        pin, pout = API_PRICES.get(model_id, (2.0, 10.0))
        cost = (u.input_tokens * pin + cw * pin * 1.25 + cr * pin * 0.1 + u.output_tokens * pout) / 1e6
        ok = resp.stop_reason not in ("refusal", "max_tokens")
        self.store.add_usage("api", model_id, stage, u.input_tokens, u.output_tokens, cw, cr, cost, ok)
        if not ok:
            self.store.log(f"Claude stopped with {resp.stop_reason}", "warn")
            return None
        texts = [b.text for b in resp.content if getattr(b, "type", "") == "text"]
        try:
            return json.loads(texts[-1]) if texts else None
        except json.JSONDecodeError:
            return None
