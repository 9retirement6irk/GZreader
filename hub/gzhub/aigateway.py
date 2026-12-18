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
- A month's spending limit can be set for each person (and one for everyone): past it, that person's Kindles are
  told so until the month changes.

Nothing here is written to the hub's log: not the key, not a question, not an answer.
"""

import calendar
import json
import os
import time
import urllib.error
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
}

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


class Gateway:
    def __init__(self, db, config, env=None):
        self.db, self.config = db, config
        env = os.environ if env is None else env
        self.env_key = (env.get("HUB_AI_KEY") or "").strip()
        # (tests point these at a stand-in service)
        self.claude_url = CLAUDE_URL
        self.opener = None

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
            "limit": s.get("limit") if isinstance(s.get("limit"), (int, float)) and s.get("limit") > 0 else None,
            "limits": {str(k): v for k, v in (s.get("limits") or {}).items() if isinstance(v, (int, float)) and v > 0},
        }

    def save(self, s):
        keep = {"on": s.get("on") is True, "service": s.get("service"), "url": s.get("url") or "", "model": s.get("model") or "",
                "prices": {k: v for k, v in (s.get("prices") or {}).items() if PRICES.get(k) is None or list(PRICES[k]) != list(v)},
                "limit": s.get("limit"), "limits": s.get("limits") or {}}
        self.db.run("INSERT INTO hub_settings (key, value) VALUES ('ai_gateway', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    (json.dumps(keep),))

    def model(self, s=None):
        s = s or self.settings()
        return s["model"] or (CLAUDE_MODEL if s["service"] == "claude" else "")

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

    def set_key(self, key):
        """Keep `key` (empty: forget it). Only the hub can read the file."""
        path = self.key_path()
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

    # ------------------------------------------------------------------ cost

    def cost(self, model, tokens_in, tokens_out, s=None):
        """USD, by the prices on the AI page (None: the model has no price)."""
        price = (s or self.settings())["prices"].get(model)
        if not price:
            # (a dated name: claude-haiku-5-5-20261007 is priced as claude-haiku-5-5)
            for name, p in (s or self.settings())["prices"].items():
                if model.startswith(name + "-"):
                    price = p
                    break
        if not price:
            return None
        return (tokens_in * price[0] + tokens_out * price[1]) / 1e6

    def spent(self, user_id, since=None):
        row = self.db.one("SELECT COALESCE(SUM(cost), 0) AS c FROM ai_usage WHERE user_id = ? AND at >= ?",
                          (user_id, since if since is not None else month_start()))
        return float(row["c"] or 0)

    def limit_of(self, user_id, s=None):
        s = s or self.settings()
        return s["limits"].get(str(user_id), s["limit"])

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

    def build(self, s, q, key):
        """The service's request: url, headers, body (a dict)."""
        model = self.model(s)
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
        limit = self.limit_of(dev["user_id"], s)
        if limit is not None and self.spent(dev["user_id"]) >= limit:
            return 402, {"error": "limit", "limit": limit}
        key = self.key()
        url, headers, body = self.build(s, q, key)
        started = time.time()
        status, got = self.post(url, headers, body)
        tin = tout = 0
        model, text = self.model(s), ""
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

    # ------------------------------------------------------------------ the AI page

    def usage(self, since, user_id=None):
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
        devices = rows("a.device_id", "COALESCE(d.name, 'A Kindle that left')")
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
            "SELECT a.*, COALESCE(NULLIF(u.display_name, ''), u.username, 'Someone gone') AS person, COALESCE(d.name, 'A Kindle that left') AS device "
            "FROM ai_usage a LEFT JOIN users u ON u.id = a.user_id LEFT JOIN devices d ON d.id = a.device_id WHERE 1 = 1%s ORDER BY a.at DESC, a.id DESC LIMIT 30" % mine)]
        total = self.db.one("SELECT COUNT(*) AS n_req, COALESCE(SUM(tokens_in), 0) AS tin, COALESCE(SUM(tokens_out), 0) AS tout, "
                            "COALESCE(SUM(cost), 0) AS cost, COALESCE(SUM(CASE WHEN status = 'ok' THEN 0 ELSE 1 END), 0) AS failed FROM ai_usage a WHERE at >= ?" + mine, (since,))
        unpriced = [r["model"] for r in self.db.all("SELECT DISTINCT model FROM ai_usage a WHERE at >= ? AND cost = 0 AND tokens_in + tokens_out > 0" + mine, (since,))
                    if self.cost(r["model"], 1, 1) is None]
        return {"total": dict(total), "people": people, "devices": devices, "uses": sorted(uses.values(), key=lambda u: (-u["cost"], -u["n_req"])),
                "latest": latest, "unpriced": unpriced}
