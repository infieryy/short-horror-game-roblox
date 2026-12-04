# Kalshi Autopredictor

A 24/7 bot that watches Kalshi sports markets, has Claude judge upcoming games in your betting style, and places bets through the Kalshi API. Risk settings, sports, bet types and style are all set from a local dashboard.

**It starts in paper-trading mode.** No real money moves until you flip the switch on the dashboard and type `LIVE`.

---

## How it works

Most of each scan is plain Python and costs no Claude usage. Claude is only called when a market actually needs a judgment.

1. **Find markets (free).** Pulls open markets from Kalshi's sports series for the sports and bet types you picked (moneyline, spread, over/under, halves/quarters, props).
2. **Hard filters (free).** Keeps games that end within the look-ahead window and haven't started yet. Also checks the price range, 24h volume and bid-ask spread for the risk level, and skips anything you already hold or teams you never bet on.
3. **Cache (free).** Claude isn't asked about a market again unless 6 hours have passed or the price moved 4¢.
4. **Quick screen (1 call).** One batched call to **Haiku** rates up to 40 markets at one line each. For each market it returns a win probability, a confidence score and a "fits his style" score from 0 to 10.
5. **Second opinion (1 call, only when there's an edge).** **Sonnet** double-checks the top 3. It sees the full market rules and is told to be skeptical. It can optionally web-search injury news.
6. **Size and place (free).** A fractional-Kelly stake, capped by the risk limits, goes in as a limit order. The default fills immediately at the ask, and the bot never pays past the zero-edge price.
7. **Upkeep (free).** Every 10 minutes it settles finished bets and tracks P&L.

A bet only goes in when **all** of these hold: the edge after fees is at least the minimum, confidence is at least the minimum, the style-fit score is at least the minimum, Sonnet agrees, and none of the daily, per-game or exposure limits is hit.

## Signing in with his Claude Pro plan

The bot doesn't ask for his Claude password and doesn't handle his login. It runs the official **Claude Code** CLI (`claude -p`), which he logs into himself with his Pro account, so its usage counts toward his plan.

```bash
npm install -g @anthropic-ai/claude-code
```

```bash
claude        # log in with his Claude Pro account once, then /exit
```

On a headless server (VPS, Raspberry Pi), run `claude setup-token` instead and put the token in `.env` as `CLAUDE_CODE_OAUTH_TOKEN`.

Each call is stripped down to keep usage low: no tools, MCP servers, settings or CLAUDE.md, a short custom system prompt, `--effort low`, and JSON-schema output.

> This is for him running it for himself on his own Claude account. Don't turn it into a hosted service where other people sign in with their Claude accounts: Anthropic doesn't allow third-party apps to offer Claude.ai login. For anything like that, use the API-key backend.

**Alternative: an API key.** Set `ANTHROPIC_API_KEY` in `.env` and set the backend to `api`, or leave it on `auto`, which uses the CLI if it's installed. This is pay-per-token and separate from the Pro plan. Haiku 5.5 costs $0.10 per million input tokens, so a month of the default settings costs well under a dollar.

## Will it last the month on Pro?

These numbers were measured with real calls during development:

| Call | Tokens |
|---|---|
| Haiku screen of 25 markets | ~5.7k |
| Re-screen of 2 markets that moved | ~2.8k |
| Sonnet second opinion | ~4.8k |

With the defaults (scan every 90 min, at most 16 Claude calls a day, at most 5 per 5 hours, at most 120k tokens a day), a typical day uses about 30–80k tokens, mostly on Haiku. Many scans make no Claude call at all, because nothing new needs judging.

Anthropic doesn't publish Pro limits in tokens, so the bot has hard caps you can tune on the dashboard. If his plan says "usage limit reached", the bot pauses Claude calls until the reset and keeps running everything else.

Keep in mind the bot **shares his plan with his own Claude use**. If he also uses Claude heavily himself, lower the caps.

## Setup

1. **Kalshi API key.** On kalshi.com, go to Account & security, then API keys, and create one. Save the `.pem` private key file. Start on the **demo exchange**: demo.kalshi.co gives you a separate fake-money account and separate keys.
2. **Install:**
   ```bash
   cd kalshi-autopredictor
   ```
   ```bash
   python3 -m venv .venv && source .venv/bin/activate
   ```
   ```bash
   pip install -r requirements.txt
   ```
   ```bash
   cp .env.example .env
   ```
   Then fill in `.env` (key ID, path to the .pem file, and `KALSHI_ENV=demo` or `prod`).
3. **Run:**
   ```bash
   python run.py
   ```
   Open http://127.0.0.1:8787. To test a single scan without starting the loop:
   ```bash
   python run.py --once
   ```
4. **Set his style.** Write how he bets in the "In his words" box, pick a lean, list favorite and never-bet teams, and click **Learn from my Kalshi history**. That reads his last 180 days of fills and summarizes his sports mix, his usual prices (favorite vs underdog), and his stake size. It's plain math and uses no Claude.
5. **Paper trade for a week or two**, watch the Record card, then decide whether to go live.

### Running it 24/7

It needs a machine that's always on: an old laptop, a Raspberry Pi, or a $5/month VPS. On Linux, use a systemd service:

```ini
# /etc/systemd/system/autopredictor.service
[Unit]
Description=Kalshi autopredictor
After=network-online.target

[Service]
User=YOURUSER
WorkingDirectory=/home/YOURUSER/kalshi-autopredictor
ExecStart=/home/YOURUSER/kalshi-autopredictor/.venv/bin/python run.py
Restart=always
RestartSec=30

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl enable --now autopredictor
```

The dashboard only listens on localhost. To reach it from a phone, use an SSH tunnel or Tailscale. Exposing it publicly requires setting `DASHBOARD_HOST=0.0.0.0` and a `DASHBOARD_PASSWORD`.

## Risk presets

| | Conservative | Balanced | Aggressive | Degen |
|---|---|---|---|---|
| Kelly fraction | 0.10 | 0.25 | 0.40 | 0.60 |
| Min edge after fees | 6¢ | 4¢ | 3¢ | 2¢ |
| Min confidence | 0.70 | 0.60 | 0.50 | 0.40 |
| Max stake | 2% / $10 | 4% / $25 | 7% / $75 | 12% / $200 |
| Max open exposure | 20% | 35% | 55% | 80% |
| Daily stop-loss | 5% | 10% | 20% | 35% |
| Max bets per day | 3 | 6 | 10 | 20 |
| Price range | 0.30–0.85 | 0.15–0.90 | 0.08–0.95 | 0.03–0.97 |

You can override any single value on the dashboard. Other controls there:

- **Kill switch** (Pause) and **paper/live** switch
- **Second-opinion model:** Sonnet, Opus, or off
- **Web search** for the second opinion
- **Order style:** take the ask now, or post a cheaper limit order that may not fill
- **Scan interval** and **look-ahead window**
- **Skip-live-games buffer**
- **Minimum style fit**
- **Claude usage caps**

## Honest caveats

- **Don't expect an edge.** Kalshi sports prices are set by sharp traders and are usually efficient. Claude's sports knowledge has a training cutoff, and without web search it doesn't know today's injuries or lineups. The prompt tells Claude to stay near the market price unless it has a concrete reason, so expect few bets. What the bot mainly adds is discipline: it sticks to his style and never breaks the risk limits. That's why paper mode is the default.
- **Fees are estimated** in the edge math as `0.07 × P × (1−P)` per contract, which is Kalshi's usual taker formula. The actual fee from each fill is recorded.
- **The Kalshi API changes.** This code targets the Trade API v2 as documented in December 2026: V2 order endpoint, prices as `*_dollars` strings, sizes as `*_fp` strings. If Kalshi changes it again, orders will fail loudly in the Activity log rather than doing something unexpected.
- **His money, his account, his rules.** Sports event contracts aren't available in every state. Only bet what he can afford to lose.

## Files

```
run.py                      entry point
autopredictor/config.py     settings + risk presets
autopredictor/kalshi.py     Kalshi API client (RSA-PSS / Ed25519 request signing, V2 orders)
autopredictor/brain.py      Claude backends (Claude Code CLI / API key) + usage governor
autopredictor/strategy.py   discovery, filters, two-stage judging, Kelly sizing, orders, settlement
autopredictor/style.py      style profile + learn-from-history
autopredictor/main.py       24/7 loop + dashboard server
autopredictor/dashboard.html
data/                       settings.json, style.json, autopredictor.db (created at runtime)
```
