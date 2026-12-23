"""The hub as the household's AI gateway: one AI key on the hub, used by every GZreader on it.

The owner, 2026-12-18: "use the hub as an ai gateway for GZreader devices … add one key to the hub and then the
hub can proxy requests … show visibility for key usage and cost per device/user".

- A manager sets the service on the hub's AI page: Claude (Anthropic's Messages API) or a service that speaks
  OpenAI's Chat Completions API (its address), a model, and the key. The key is kept in a file of its own in the
  hub's data folder (ai_key, readable by the hub alone), not in the database: the database's nightly copies don't
  carry it. HUB_AI_KEY in the environment, when set, is used instead and can't be changed on the page.
- A Kindle on the hub asks through POST /api/v1/ai/ask, signed like its other requests, in GZreader's own shape:
  { text, system, history: [{role, text}], pngs: [base64 PNG], max_tokens, what }. The hub turns that into the
  service's request, asks, and answers { text, model } or { error }. The Kindle never sees the key.
- Every request is written down: when, which Kindle, whose, what it was for ("explain", "handwriting"…: the
  Kindle says), the model, the tokens in and out (the service's own count), what it cost by the prices on the AI
  page, how long it took, and whether it worked. Never what was asked or answered.
- A month's spending limit can be set for the household (everyone together) and for each person: past either, the
  Kindles it covers are told so until the month changes. With "note at 80%" on, the activity log says so once a
  month when someone (or the household) passes 80% of their limit. (The hub sends no email.)
- The AI page shows it all (owner, 2026-12-18: "can you build that out", the mockup of a better AI tab): what was spent
  against the household's limit and where the month is heading, requests by day, how many worked and why the others
  didn't, spending by day for each person, each person's Kindles, what it was for, and the latest requests.
- The service's own list of models, with prices (owner, 2026-12-20: "can the hub pull a list of models from the ai
  connection? with prices?"): Claude's Models API, or an OpenAI-style service's /models. Kept in hub_settings
  (ai_models) and looked up again after a day. A price comes from the service when it gives one (OpenRouter, Together),
  else for Claude from Anthropic's list prices below, matched by the model's name; the AI settings page offers the
  list for the household's model and for the daily paper's own one (owner, the same day: "enable using a separate ai
  model for generating the daily paper on the hub").

Nothing here is written to the hub's log: not the key, not a question, not an answer.
"""

import calendar
import json
import os
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

CLAUDE_URL = "https://api.anthropic.com/v1/messages"
CLAUDE_VERSION = "2023-06-01"
CLAUDE_MODEL = "claude-haiku-5-5"
OPENAI_URL = "https://api.openai.com/v1"
TIMEOUT = 90          # (s) the service's answer at most
MAX_TOKENS = 8192     # the most a Kindle may ask for
MAX_PICTURES = 8
MAX_HISTORY = 40
KEEP_DAYS = 400       # usage older than this is forgotten

# What a million tokens cost (USD: in, out), as Anthropic listed them in December 2026; the AI page changes them,
# and adds any other model's. A model with no price counts its tokens and costs nothing on the page.
PRICES = {
    "claude-haiku-5-5": (0.10, 0.50),
    "claude-sonnet-5-5": (2.00, 10.00),
    "claude-opus-5-5": (4.00, 20.00),
    "claude-fable-5-2": (8.00, 40.00),
}

# Anthropic's list prices (USD a million tokens: in, out) by the name its Models API gives a model (display_name), from
# https://platform.claude.com/docs/en/about-claude/pricing, read 2026-12-20. Haiku 5.5's are for prompts up to 100,000
# tokens (a Kindle's are far shorter); past that Anthropic charges $0.50 and $2.50.
CLAUDE_LIST_PRICES = {
    "claude fable 5.2": (8.00, 40.00), "claude mythos 5.2": (8.00, 40.00),
    "claude opus 5.5": (4.00, 20.00), "claude sonnet 5.5": (2.00, 10.00), "claude haiku 5.5": (0.10, 0.50),
    "claude fable 5.1": (10.00, 50.00), "claude mythos 5.1": (10.00, 50.00), "claude fable 5": (10.00, 50.00), "claude mythos 5": (10.00, 50.00),
    "claude opus 5": (5.00, 25.00), "claude opus 4.8": (5.00, 25.00), "claude opus 4.7": (5.00, 25.00), "claude opus 4.6": (5.00, 25.00),
    "claude opus 4.5": (5.00, 25.00), "claude opus 4.1": (15.00, 75.00), "claude opus 4": (15.00, 75.00),
    "claude sonnet 5": (2.00, 10.00), "claude sonnet 4.6": (3.00, 15.00), "claude sonnet 4.5": (3.00, 15.00), "claude sonnet 4": (3.00, 15.00),
    "claude haiku 4.5": (1.00, 5.00),
}
MODELS_MAX = 1000         # models kept from a service's list
MODELS_PAGES = 10         # pages of it asked for at most
MODELS_TIMEOUT = 30       # (s) for each page
MODELS_KEEP = 86400       # (s) the list is looked up again after this, when the AI settings page is opened
MODELS_RETRY = 600        # (s) after a look that didn't work, none in the background for this long
MODELS_BYTES = 16 << 20   # the most of a page read

# What a Kindle says a request is for (its `what`, gzreader_ai.lua's callers), as the AI page names it: the longest
# beginning that matches.
USES = {"explain": "Explain and Translate", "explain define": "Dictionary", "handwriting": "Handwriting",
        "flashcards": "Flashcards", "quiz": "Flashcards", "drawing": "Drawing", "drawing: pen pal": "Pen pal", "paper": "Daily paper",
        "ask your notes": "Notes", "game board": "Games", "test": "Test"}


def use_name(what):
    what = (what or "").strip().lower()
    best = None
    for key in USES:
        if (what == key or what.startswith(key + ":") or what.startswith(key + " ")) and (best is None or len(key) > len(best)):
            best = key
    return USES[best] if best else (what[:40].capitalize() or "Other")


def month_start(now=None):
    """The start of this month (UTC), in seconds."""
    t = time.gmtime(now if now is not None else time.time())
    return calendar.timegm((t.tm_year, t.tm_mon, 1, 0, 0, 0))


def _number(v):
    """A price as a number (the service's text or number), or None."""
    try:
        n = float(v)
    except (TypeError, ValueError):
        return None
    return n if n == n and 0 <= n < 1e9 else None


def model_row(service, row):
    """One model from a service's list, as kept: { id, name, price: [in, out] USD a million tokens or None, from:
    "service" | "list" | None, old: true when the service calls it deprecated }, or None."""
    if isinstance(row, str):
        row = {"id": row}
    if not isinstance(row, dict):
        return None
    mid = row.get("id") if isinstance(row.get("id"), str) else row.get("name") if isinstance(row.get("name"), str) else None
    if not mid or not mid.strip() or len(mid) > 120 or any(ord(c) < 32 for c in mid):
        return None
    name = row.get("display_name") if isinstance(row.get("display_name"), str) else row.get("name") if isinstance(row.get("name"), str) else ""
    name = "" if name == mid else " ".join(name.split())[:120]
    price, source = None, None
    pricing = row.get("pricing") if isinstance(row.get("pricing"), dict) else {}
    if "prompt" in pricing and "completion" in pricing:
        # (OpenRouter's: USD a token, as text; -1 for a model whose price depends on what it routes to)
        pin, pout = _number(pricing["prompt"]), _number(pricing["completion"])
        if pin is not None and pout is not None:
            price, source = [round(pin * 1e6, 4), round(pout * 1e6, 4)], "service"
    elif "input" in pricing and "output" in pricing:
        # (Together's: USD a million tokens)
        pin, pout = _number(pricing["input"]), _number(pricing["output"])
        if pin is not None and pout is not None:
            price, source = [round(pin, 4), round(pout, 4)], "service"
    if price is None and service == "claude":
        listed = CLAUDE_LIST_PRICES.get(" ".join((name or "").lower().split()))
        if listed:
            price, source = [listed[0], listed[1]], "list"
    return {"id": mid.strip(), "name": name, "price": price, "from": source, "old": row.get("lifecycle") == "deprecated" or None}


class Gateway:
    def __init__(self, db, config, env=None):
        self.db, self.config = db, config
        env = os.environ if env is None else env
        self.env_key = (env.get("HUB_AI_KEY") or "").strip()
        # (tests point these at a stand-in service)
        self.claude_url = CLAUDE_URL
        self.opener = None
        self.looking = threading.Lock()   # (one look at the service's models at a time)
        self.failed_at = 0                # (when one last didn't work: not tried again in the background for MODELS_RETRY)
        self._listed = (None, {})         # (the kept list's prices, by the text they were read from)

    # ------------------------------------------------------------------ settings

    def settings(self):
        """{ on, service: "claude" | "openai", url, model, prices: {model: [in, out]}, limit, limits: {user_id: usd} }."""
        row = self.db.one("SELECT value FROM hub_settings WHERE key = 'ai_gateway'")
        try:
            s = json.loads(row["value"]) if row else {}
        except ValueError:
            s = {}
        s = s if isinstance(s, dict) else {}
        prices = {k: list(v) for k, v in PRICES.items()}
        for k, v in (s.get("prices") or {}).items():
            if isinstance(v, list) and len(v) == 2 and all(isinstance(x, (int, float)) and x >= 0 for x in v):
                prices[k] = [float(v[0]), float(v[1])]
        return {
            "on": s.get("on") is True,
            "service": s.get("service") if s.get("service") in ("claude", "openai") else "claude",
            "url": s.get("url") or "",
            "model": s.get("model") or "",
            "prices": prices,
            # (the household's: everyone together, this month)
            "limit": s.get("limit") if isinstance(s.get("limit"), (int, float)) and s.get("limit") > 0 else None,
            "limits": {str(k): v for k, v in (s.get("limits") or {}).items() if isinstance(v, (int, float)) and v > 0},
            "alert": s.get("alert") is not False,
            "key_by": s.get("key_by") if isinstance(s.get("key_by"), str) else "",
            "key_at": s.get("key_at") if isinstance(s.get("key_at"), int) else None,
            "checked": s.get("checked") if isinstance(s.get("checked"), dict) else None,
            "alerted": s.get("alerted") if isinstance(s.get("alerted"), dict) else {},
            # (the daily paper's summaries and order: written on the hub (gzhub/dailypaper.py), or not at all through it;
            # `paper_model`: a model of their own, empty: the one above)
            "paper_on": s.get("paper_on") is not False,
            "paper_model": s.get("paper_model") if isinstance(s.get("paper_model"), str) else "",
        }

    def save(self, s):
        keep = {"on": s.get("on") is True, "service": s.get("service"), "url": s.get("url") or "", "model": s.get("model") or "",
                "prices": {k: v for k, v in (s.get("prices") or {}).items() if PRICES.get(k) is None or list(PRICES[k]) != list(v)},
                "limit": s.get("limit"), "limits": s.get("limits") or {}, "alert": s.get("alert") is not False,
                "key_by": s.get("key_by") or "", "key_at": s.get("key_at"), "checked": s.get("checked"), "alerted": s.get("alerted") or {},
                "paper_on": s.get("paper_on") is not False, "paper_model": (s.get("paper_model") or "")[:80]}
        self.db.run("INSERT INTO hub_settings (key, value) VALUES ('ai_gateway', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    (json.dumps(keep),))

    def model(self, s=None, what=None):
        """The model asked: the daily paper's own when it has one, else the one set (Claude's: Haiku when empty)."""
        s = s or self.settings()
        if what and str(what).startswith("paper") and s.get("paper_model"):
            return s["paper_model"]
        return s["model"] or (CLAUDE_MODEL if s["service"] == "claude" else "")

    def paper(self, s=None):
        """The daily paper's AI: { on, model }."""
        s = s or self.settings()
        return {"on": s["paper_on"], "model": self.model(s, "paper")}

    def key_path(self):
        return os.path.join(self.config.data_dir, "ai_key")

    def key(self):
        if self.env_key:
            return self.env_key
        try:
            with open(self.key_path(), encoding="utf-8") as f:
                return f.read().strip()
        except OSError:
            return ""

    def key_from_env(self):
        return bool(self.env_key)

    def set_key(self, key, by=""):
        """Keep `key` (empty: forget it). Only the hub can read the file. Who set it and when go in the settings."""
        path = self.key_path()
        s = self.settings()
        s.update(key_by=by if key else "", key_at=int(time.time()) if key else None, checked=None)
        self.save(s)
        if not key:
            try:
                os.remove(path)
            except OSError:
                pass
            return
        os.makedirs(os.path.dirname(path), exist_ok=True)
        fd = os.open(path + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(key.strip())
        os.replace(path + ".new", path)

    def ready(self, s=None):
        """Is the gateway on and usable (on, a key, a model, an address where one's needed)?"""
        s = s or self.settings()
        if not s["on"] or not self.key() or not self.model(s):
            return False
        return s["service"] == "claude" or s["url"].startswith("https://") or s["url"].startswith("http://")

    def name(self, s=None):
        s = s or self.settings()
        return "Claude" if s["service"] == "claude" else "an online service"

    def for_device(self):
        """What a Kindle is told at check-in: { on, name, model }, or None."""
        s = self.settings()
        if not self.ready(s):
            return None
        return {"on": True, "name": self.name(s), "model": self.model(s)}

    # ------------------------------------------------------------------ the service's models

    def models(self, s=None):
        """The service's list as last looked up, when it's this service's (the same kind and address): { at, models }, or None."""
        s = s or self.settings()
        row = self.db.one("SELECT value FROM hub_settings WHERE key = 'ai_models'")
        try:
            kept = json.loads(row["value"]) if row else None
        except ValueError:
            kept = None
        if not isinstance(kept, dict) or kept.get("service") != s["service"] or (kept.get("url") or "") != (s["url"] if s["service"] == "openai" else ""):
            return None
        models = [m for m in kept.get("models") or [] if isinstance(m, dict) and isinstance(m.get("id"), str)]
        return {"at": kept.get("at") if isinstance(kept.get("at"), int) else 0, "models": models}

    def listed(self):
        """{ model: [in, out] } from the service's list (the models it gives a price for)."""
        row = self.db.one("SELECT value FROM hub_settings WHERE key = 'ai_models'")
        s = self.settings()
        text = "%s|%s|%s" % (s["service"], s["url"], row["value"] if row else "")
        if self._listed[0] != text:
            prices = {}
            kept = self.models(s)
            for m in (kept or {}).get("models") or []:
                p = m.get("price")
                if isinstance(p, list) and len(p) == 2 and all(isinstance(x, (int, float)) and x >= 0 for x in p):
                    prices[m["id"]] = p
            self._listed = (text, prices)
        return self._listed[1]

    def get(self, url, headers):
        """A GET to the service: (status, parsed JSON or {}), or (None, why)."""
        req = urllib.request.Request(url, headers=headers, method="GET")
        try:
            with (self.opener or urllib.request.build_opener()).open(req, timeout=MODELS_TIMEOUT) as r:
                raw, status = r.read(MODELS_BYTES), r.status
        except urllib.error.HTTPError as e:
            raw, status = e.read(65536), e.code
        except (OSError, ValueError) as e:
            return None, "timeout" if "timed out" in str(e) else "unreachable"
        try:
            return status, json.loads(raw.decode("utf-8", "replace") or "{}")
        except ValueError:
            return status, {}

    def fetch_models(self, s=None):
        """Ask the service for its models (Claude's Models API, an OpenAI-style service's /models, each page of it):
        (models, None), or (None, why). Doesn't keep them: look_up() does."""
        s = s or self.settings()
        key = self.key()
        if not key:
            return None, "a key is needed first"
        if s["service"] == "claude":
            first = self.claude_url.rsplit("/messages", 1)[0] + "/models"
            url, headers = first + "?limit=1000", {"x-api-key": key, "anthropic-version": CLAUDE_VERSION}
        else:
            base = (s["url"] or OPENAI_URL).rstrip("/")
            first = (base[:-len("/chat/completions")] if base.endswith("/chat/completions") else base) + "/models"
            url, headers = first, {"Authorization": "Bearer " + key}
        host = urllib.parse.urlsplit(first)[:2]
        models, ids = [], set()
        for _page in range(MODELS_PAGES):
            status, data = self.get(url, headers)
            if status is None:
                return None, "it took too long" if data == "timeout" else "it couldn't be reached"
            if status != 200:
                return None, self.error_text(status, data)
            rows = data.get("data") if isinstance(data, dict) else data if isinstance(data, list) else None
            if not isinstance(rows, list) and isinstance(data, dict) and isinstance(data.get("models"), list):
                rows = data["models"]   # (Ollama's own list)
            if not isinstance(rows, list):
                return None, "its answer had no list of models"
            for row in rows:
                m = model_row(s["service"], row)
                if m and m["id"] not in ids and len(models) < MODELS_MAX:
                    ids.add(m["id"])
                    models.append(m)
            following = None
            if s["service"] == "claude":
                if isinstance(data, dict) and data.get("has_more") is True and isinstance(data.get("last_id"), str):
                    following = first + "?limit=1000&after_id=" + urllib.parse.quote(data["last_id"])
            elif isinstance(data, dict) and isinstance(data.get("links"), dict) and isinstance(data["links"].get("next"), str):
                # (OpenRouter's next page: only on the service's own address)
                nxt = urllib.parse.urljoin(url, data["links"]["next"])
                following = nxt if urllib.parse.urlsplit(nxt)[:2] == host else None
            if not following or len(models) >= MODELS_MAX:
                break
            url = following
        if s["service"] != "claude":
            # (Claude lists its newest first; an OpenAI-style list by name)
            models.sort(key=lambda m: m["id"].lower())
        return models, None

    def look_up(self, s=None):
        """Ask the service for its models and keep them: (how many, None), or (None, why). One at a time."""
        s = s or self.settings()
        if not self.looking.acquire(blocking=False):
            return None, "it's being looked up already"
        try:
            models, why = self.fetch_models(s)
            if models is None:
                self.failed_at = time.time()
                return None, why
            self.failed_at = 0
            kept = {"at": int(time.time()), "service": s["service"], "url": s["url"] if s["service"] == "openai" else "", "models": models}
            self.db.run("INSERT INTO hub_settings (key, value) VALUES ('ai_models', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        (json.dumps(kept),))
            return len(models), None
        finally:
            self.looking.release()

    def look_up_later(self, s=None):
        """The service's list, looked up in the background when there's none for it or it's a day old."""
        s = s or self.settings()
        kept = self.models(s)
        if not self.key() or (kept and time.time() - kept["at"] < MODELS_KEEP) or self.looking.locked() or time.time() - self.failed_at < MODELS_RETRY:
            return False
        threading.Thread(target=self.look_up, args=(s,), daemon=True).start()
        return True

    # ------------------------------------------------------------------ cost

    def price_of(self, model, s=None):
        """[in, out] USD a million tokens: the AI page's price (GZreader's own for Claude's newest, or one a manager
        set), else the one on the service's list; None when neither has one."""
        for table in ((s or self.settings())["prices"], self.listed()):
            price = table.get(model)
            if not price:
                # (a dated name: claude-haiku-5-5-20261007 is priced as claude-haiku-5-5)
                for name, p in table.items():
                    if model.startswith(name + "-"):
                        price = p
                        break
            if price:
                return price
        return None

    def cost(self, model, tokens_in, tokens_out, s=None):
        """USD, by the prices on the AI page, or the service's list (None: the model has no price)."""
        price = self.price_of(model, s)
        if not price:
            return None
        return (tokens_in * price[0] + tokens_out * price[1]) / 1e6

    def spent(self, user_id, since=None):
        row = self.db.one("SELECT COALESCE(SUM(cost), 0) AS c FROM ai_usage WHERE user_id = ? AND at >= ?",
                          (user_id, since if since is not None else month_start()))
        return float(row["c"] or 0)

    def limit_of(self, user_id, s=None):
        """A person's own monthly limit (USD), or None."""
        s = s or self.settings()
        return s["limits"].get(str(user_id))

    def spent_all(self, since=None):
        row = self.db.one("SELECT COALESCE(SUM(cost), 0) AS c FROM ai_usage WHERE at >= ?", (since if since is not None else month_start(),))
        return float(row["c"] or 0)

    def over(self, user_id, s=None):
        """Why this person can't ask now: ("household", limit) or ("person", limit), or None."""
        s = s or self.settings()
        mine = self.limit_of(user_id, s)
        if mine is not None and self.spent(user_id) >= mine:
            return "person", mine
        if s["limit"] is not None and self.spent_all() >= s["limit"]:
            return "household", s["limit"]
        return None

    def alerts(self, user_id, name, s=None, now=None):
        """Once a month, the lines for the activity log when this person or the household passed 80% of a limit."""
        s = s or self.settings()
        if not s["alert"]:
            return []
        month = time.strftime("%Y-%m", time.gmtime(now if now is not None else time.time()))
        done = s["alerted"].get(month) or []
        out = []
        mine = self.limit_of(user_id, s)
        if mine and self.spent(user_id) >= 0.8 * mine and str(user_id) not in done:
            done.append(str(user_id))
            out.append("%s has used %s of their %s AI limit this month (80%% or more)." % (name, "$%.2f" % self.spent(user_id), "$%.2f" % mine))
        if s["limit"] and self.spent_all() >= 0.8 * s["limit"] and "household" not in done:
            done.append("household")
            out.append("The household has used %s of its %s AI limit this month (80%% or more)." % ("$%.2f" % self.spent_all(), "$%.2f" % s["limit"]))
        if out:
            s["alerted"] = {month: done}
            self.save(s)
        return out

    # ------------------------------------------------------------------ asking

    @staticmethod
    def clean(data):
        """A Kindle's question, kept to its shape: (question, None) or (None, why)."""
        if not isinstance(data, dict):
            return None, "bad_request"
        text = data.get("text")
        if not isinstance(text, str) or not text.strip() or len(text) > 200000:
            return None, "bad_request"
        system = data.get("system")
        system = system if isinstance(system, str) and len(system) <= 50000 else None
        history = []
        for m in (data.get("history") or [])[-MAX_HISTORY:] if isinstance(data.get("history"), list) else []:
            if isinstance(m, dict) and m.get("role") in ("user", "assistant") and isinstance(m.get("text"), str):
                history.append({"role": m["role"], "text": m["text"][:50000]})
        pngs = [p for p in (data.get("pngs") or []) if isinstance(p, str) and p][:MAX_PICTURES] if isinstance(data.get("pngs"), list) else []
        if isinstance(data.get("png"), str) and data["png"]:
            pngs.insert(0, data["png"])
        mt = data.get("max_tokens")
        mt = max(16, min(MAX_TOKENS, mt)) if isinstance(mt, int) and not isinstance(mt, bool) else 1024
        what = data.get("what") if isinstance(data.get("what"), str) else ""
        return {"text": text, "system": system, "history": history, "pngs": pngs[:MAX_PICTURES], "max_tokens": mt, "what": what[:40]}, None

    def build(self, s, q, key, what=None):
        """The service's request: url, headers, body (a dict)."""
        model = self.model(s, what)
        if s["service"] == "claude":
            content = [{"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": p}} for p in q["pngs"]]
            content.append({"type": "text", "text": q["text"]})
            messages = [{"role": m["role"], "content": m["text"]} for m in q["history"]] + [{"role": "user", "content": content}]
            body = {"model": model, "max_tokens": q["max_tokens"], "messages": messages}
            if q["system"]:
                body["system"] = q["system"]
            return self.claude_url, {"x-api-key": key, "anthropic-version": CLAUDE_VERSION, "content-type": "application/json"}, body
        base = (s["url"] or OPENAI_URL).rstrip("/")
        url = base if base.endswith("/chat/completions") else base + "/chat/completions"
        content = [{"type": "text", "text": q["text"]}] + [{"type": "image_url", "image_url": {"url": "data:image/png;base64," + p}} for p in q["pngs"]]
        messages = ([{"role": "system", "content": q["system"]}] if q["system"] else []) + \
            [{"role": m["role"], "content": m["text"]} for m in q["history"]] + [{"role": "user", "content": content}]
        return url, {"Authorization": "Bearer " + key, "Content-Type": "application/json"}, \
            {"model": model, "max_tokens": q["max_tokens"], "messages": messages}

    def post(self, url, headers, body):
        """The service's answer: (status, parsed JSON or {}), or (None, why)."""
        req = urllib.request.Request(url, data=json.dumps(body).encode(), headers=headers, method="POST")
        try:
            with (self.opener or urllib.request.build_opener()).open(req, timeout=TIMEOUT) as r:
                raw = r.read()
                status = r.status
        except urllib.error.HTTPError as e:
            raw, status = e.read(), e.code
        except (OSError, ValueError) as e:
            return None, "timeout" if "timed out" in str(e) else "unreachable"
        try:
            return status, json.loads(raw.decode("utf-8", "replace") or "{}")
        except ValueError:
            return status, {}

    @staticmethod
    def answer(service, data):
        """(text, tokens_in, tokens_out, model, stop) from a service's answer."""
        if service == "claude":
            text = "".join(b.get("text", "") for b in data.get("content") or [] if isinstance(b, dict) and b.get("type") == "text")
            u = data.get("usage") or {}
            tin = int(u.get("input_tokens") or 0) + int(u.get("cache_creation_input_tokens") or 0) + int(u.get("cache_read_input_tokens") or 0)
            return text, tin, int(u.get("output_tokens") or 0), data.get("model") or "", data.get("stop_reason")
        choice = (data.get("choices") or [{}])[0] if isinstance(data.get("choices"), list) else {}
        msg = choice.get("message") or {}
        text = msg.get("content") if isinstance(msg.get("content"), str) else ""
        u = data.get("usage") or {}
        return text, int(u.get("prompt_tokens") or 0), int(u.get("completion_tokens") or 0), data.get("model") or "", choice.get("finish_reason")

    @staticmethod
    def error_text(status, data):
        e = data.get("error") if isinstance(data, dict) else None
        msg = e.get("message") if isinstance(e, dict) else (e if isinstance(e, str) else "")
        return ("%s (%d)" % (msg[:160], status)) if msg else "the service answered %d" % status

    def ask(self, dev, data, now=None):
        """A Kindle's question: (status, answer). Writes the usage down whatever happens."""
        s = self.settings()
        if not self.ready(s):
            return 409, {"error": "no_gateway"}
        q, why = self.clean(data)
        if not q:
            return 400, {"error": why}
        if str(data.get("what") or "").startswith("paper") and not s["paper_on"]:
            return 403, {"error": "paper_off"}
        over = self.over(dev["user_id"], s)
        if over:
            return 402, {"error": "limit", "whose": over[0], "limit": over[1]}
        key = self.key()
        url, headers, body = self.build(s, q, key, data.get("what"))
        started = time.time()
        status, got = self.post(url, headers, body)
        tin = tout = 0
        model, text = self.model(s, data.get("what")), ""
        # (once more, changed, when that can help: an OpenAI-style model that wants max_completion_tokens, or an answer
        # cut off before any text because a model that thinks first spent the room: as the Kindle did before; twice at most)
        for attempt in range(3):
            if status is None:
                break
            text, stop = "", None
            if status == 200:
                text, i, o, m, stop = self.answer(s["service"], got)
                tin, tout, model = tin + i, tout + o, m or model
            if attempt == 2:
                break
            room = "max_tokens" if "max_tokens" in body else "max_completion_tokens"
            if status == 400 and s["service"] == "openai" and room == "max_tokens" and "max_completion_tokens" in json.dumps(got):
                body["max_completion_tokens"] = body.pop("max_tokens")
            elif status == 200 and not text.strip() and stop in ("max_tokens", "length") and body.get(room, 0) < MAX_TOKENS:
                body[room] = min(MAX_TOKENS, body[room] * 4)
            else:
                break
            status, got = self.post(url, headers, body)
        ok = status == 200 and bool(text.strip())
        cost = self.cost(model, tin, tout, s)
        now = now if now is not None else time.time()
        self.db.run("INSERT INTO ai_usage (at, user_id, device_id, what, model, tokens_in, tokens_out, cost, ms, status) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (int(now), dev["user_id"], dev["id"], q["what"], model[:80], tin, tout, cost or 0, int((time.time() - started) * 1000),
                     "ok" if ok else ("no answer" if status is None else str(status))))
        self.db.run("DELETE FROM ai_usage WHERE at < ?", (int(now) - KEEP_DAYS * 86400,))
        if status is None:
            return 502, {"error": "service", "why": "it took too long" if got == "timeout" else "the hub couldn't reach the AI service"}
        if status != 200:
            return 502, {"error": "service", "status": status, "why": self.error_text(status, got)}
        if not text.strip():
            return 502, {"error": "service", "why": "the answer had no text"}
        return 200, {"text": text, "model": model}

    def test(self, user_id, now=None):
        """Settings' "Try it": ask the service for one word with the key and model set. (ok, why); kept as `checked`,
        and written down like any request (for: Test)."""
        s = self.settings()
        if not self.key() or not self.model(s):
            return False, "a key and a model are needed first"
        url, headers, body = self.build(s, {"text": "Reply with the one word: ready", "system": None, "history": [], "pngs": [], "max_tokens": 16}, self.key())
        started = time.time()
        status, got = self.post(url, headers, body)
        text, tin, tout, model, _stop = self.answer(s["service"], got) if status == 200 else ("", 0, 0, "", None)
        model = model or self.model(s)
        ok = status == 200
        why = "the service took it" if ok else ("it couldn't be reached" if status is None else self.error_text(status, got))
        self.db.run("INSERT INTO ai_usage (at, user_id, device_id, what, model, tokens_in, tokens_out, cost, ms, status) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (int(now if now is not None else time.time()), user_id, None, "test", model[:80], tin, tout, self.cost(model, tin, tout, s) or 0,
                     int((time.time() - started) * 1000), "ok" if ok else ("no answer" if status is None else str(status))))
        s = self.settings()
        s["checked"] = {"at": int(time.time()), "ok": ok, "why": why[:200]}
        self.save(s)
        return ok, why

    # ------------------------------------------------------------------ the AI page

    @staticmethod
    def failure_name(status):
        return {"no answer": "took too long or couldn't be reached", "529": "the service was busy", "503": "the service was busy",
                "429": "too many requests", "401": "the key was refused", "403": "the key was refused", "402": "the account is out of credit",
                "400": "the service didn't take the request"}.get(status, "the service answered " + status)

    COLOURS = ("#b5583a", "#22406b", "#2f7a4a", "#c98a1c", "#6b4c9a", "#8a3f27")

    def overview(self, period, user_id=None, now=None, failed=False):
        """Everything the AI page shows for `period` ("month", "30", "all"), everyone's or one person's."""
        now = now if now is not None else time.time()
        start = month_start(now)
        since = start if period == "month" else int(now) - 30 * 86400 if period == "30" else 0
        mine = " AND a.user_id = %d" % int(user_id) if user_id is not None else ""
        u = self.usage(since, user_id, failed)
        t = u["total"]
        ms = [r["ms"] for r in self.db.all("SELECT ms FROM ai_usage a WHERE at >= ? AND status = 'ok'" + mine + " ORDER BY ms", (since,))]
        fails = [{"why": self.failure_name(r["status"]), "n": r["n"]} for r in self.db.all(
            "SELECT status, COUNT(*) AS n FROM ai_usage a WHERE at >= ? AND status != 'ok'" + mine + " GROUP BY status ORDER BY n DESC", (since,))]
        # the month so far, and where it's heading
        t_now = time.gmtime(now)
        days_in = calendar.monthrange(t_now.tm_year, t_now.tm_mon)[1]
        elapsed = max(1.0, (now - start) / 86400)
        month_spent = self.spent(user_id) if user_id is not None else self.spent_all()
        projected = month_spent / elapsed * days_in if month_spent else 0.0
        # by day (or by month, for everything kept), each person a colour
        if period == "all":
            first = self.db.one("SELECT MIN(at) AS a FROM ai_usage a WHERE 1 = 1" + mine)["a"] or int(now)
            fm = time.gmtime(first)
            buckets, y, m = [], fm.tm_year, fm.tm_mon
            while (y, m) <= (t_now.tm_year, t_now.tm_mon):
                lo = calendar.timegm((y, m, 1, 0, 0, 0))
                y2, m2 = (y + 1, 1) if m == 12 else (y, m + 1)
                buckets.append((lo, calendar.timegm((y2, m2, 1, 0, 0, 0)), time.strftime("%b %y", time.gmtime(lo)), time.strftime("%B %Y", time.gmtime(lo))))
                y, m = y2, m2
            buckets = buckets[-24:]
        else:
            day0 = calendar.timegm((t_now.tm_year, t_now.tm_mon, t_now.tm_mday, 0, 0, 0))
            n = t_now.tm_mday if period == "month" else 30
            buckets = [(day0 - i * 86400, day0 - i * 86400 + 86400, str(time.gmtime(day0 - i * 86400).tm_mday),
                        time.strftime("%-d %b", time.gmtime(day0 - i * 86400))) for i in range(n - 1, -1, -1)]
        lo_all = buckets[0][0] if buckets else since
        rows = self.db.all("SELECT a.at, a.user_id, a.cost, COALESCE(NULLIF(u.display_name, ''), u.username, 'Someone gone') AS name FROM ai_usage a "
                           "LEFT JOIN users u ON u.id = a.user_id WHERE a.at >= ?" + mine, (lo_all,))
        order = [p["k"] for p in u["people"]]
        colour = {k: self.COLOURS[i % len(self.COLOURS)] for i, k in enumerate(order)}
        names = {p["k"]: p["name"] for p in u["people"]}
        bars = []
        for lo, hi, label, long in buckets:
            parts = {}
            for r in rows:
                if lo <= r["at"] < hi:
                    parts[r["user_id"]] = parts.get(r["user_id"], 0.0) + (r["cost"] or 0)
            bars.append({"label": label, "long": long, "parts": [{"k": k, "cost": parts[k], "colour": colour.get(k, "#8d6a48"), "name": names.get(k, "")}
                                                                 for k in order if parts.get(k)], "total": sum(parts.values())})
        busiest = max(bars, key=lambda b: b["total"]) if bars else None
        # people: their Kindles, and this month against their limit
        devices = {}
        for d in u["devices"]:
            row = self.db.one("SELECT user_id FROM ai_usage WHERE device_id IS ? ORDER BY at DESC LIMIT 1", (d["k"],))
            devices.setdefault(row["user_id"] if row else None, []).append(d)
        people = []
        for p in u["people"]:
            kin = sorted(devices.get(p["k"], []), key=lambda d: -(d["cost"] or 0))
            people.append(dict(p, colour=colour.get(p["k"]), devices=kin, limit=self.limit_of(p["k"]), month=self.spent(p["k"]) if p["k"] is not None else 0.0))
        return {"total": t, "uses": u["uses"], "latest": u["latest"], "unpriced": u["unpriced"], "people": people, "bars": bars, "busiest": busiest,
                "worked": (1 - (t["failed"] or 0) / t["n_req"]) if t["n_req"] else None, "fails": fails,
                "median_ms": ms[len(ms) // 2] if ms else None, "month_spent": month_spent, "projected": projected,
                "days_in": days_in, "day": t_now.tm_mday, "month_name": time.strftime("%B", t_now)}

    def usage(self, since, user_id=None, failed=False):
        """What was used since `since` (by `user_id` alone, when given): totals by person, by device, by use, and the
        latest requests."""
        mine = " AND a.user_id = %d" % int(user_id) if user_id is not None else ""

        def rows(group, label):
            return [dict(r) for r in self.db.all(
                "SELECT %s AS k, %s AS name, COUNT(*) AS n_req, SUM(tokens_in) AS tin, SUM(tokens_out) AS tout, SUM(cost) AS cost, "
                "SUM(CASE WHEN status = 'ok' THEN 0 ELSE 1 END) AS failed FROM ai_usage a "
                "LEFT JOIN users u ON u.id = a.user_id LEFT JOIN devices d ON d.id = a.device_id "
                "WHERE a.at >= ?%s GROUP BY %s ORDER BY cost DESC, n_req DESC" % (group, label, mine, group), (since,))]
        people = rows("a.user_id", "COALESCE(NULLIF(u.display_name, ''), u.username, 'Someone gone')")
        devices = rows("a.device_id", "CASE WHEN a.device_id IS NULL THEN 'The hub' ELSE COALESCE(d.name, 'A Kindle that left') END")
        for d in devices:
            owner = self.db.one("SELECT COALESCE(NULLIF(u.display_name, ''), u.username) AS n FROM ai_usage a JOIN users u ON u.id = a.user_id "
                                "WHERE a.device_id = ? ORDER BY a.at DESC LIMIT 1", (d["k"],))
            d["owner"] = owner["n"] if owner else ""
        uses = {}
        for r in rows("a.what", "a.what"):
            name = use_name(r["k"])
            u = uses.setdefault(name, {"name": name, "n_req": 0, "tin": 0, "tout": 0, "cost": 0.0, "failed": 0})
            for f in ("n_req", "tin", "tout", "cost", "failed"):
                u[f] += r[f] or 0
        latest = [dict(r) for r in self.db.all(
            "SELECT a.*, COALESCE(NULLIF(u.display_name, ''), u.username, 'Someone gone') AS person, "
            "CASE WHEN a.device_id IS NULL THEN 'The hub' ELSE COALESCE(d.name, 'A Kindle that left') END AS device "
            "FROM ai_usage a LEFT JOIN users u ON u.id = a.user_id LEFT JOIN devices d ON d.id = a.device_id WHERE a.at >= ?%s%s ORDER BY a.at DESC, a.id DESC LIMIT 30"
            % (mine, " AND a.status != 'ok'" if failed else ""), (since,))]
        total = self.db.one("SELECT COUNT(*) AS n_req, COALESCE(SUM(tokens_in), 0) AS tin, COALESCE(SUM(tokens_out), 0) AS tout, "
                            "COALESCE(SUM(cost), 0) AS cost, COALESCE(SUM(CASE WHEN status = 'ok' THEN 0 ELSE 1 END), 0) AS failed FROM ai_usage a WHERE at >= ?" + mine, (since,))
        unpriced = [r["model"] for r in self.db.all("SELECT DISTINCT model FROM ai_usage a WHERE at >= ? AND cost = 0 AND tokens_in + tokens_out > 0" + mine, (since,))
                    if self.cost(r["model"], 1, 1) is None]
        return {"total": dict(total), "people": people, "devices": devices, "uses": sorted(uses.values(), key=lambda u: (-u["cost"], -u["n_req"])),
                "latest": latest, "unpriced": unpriced}
