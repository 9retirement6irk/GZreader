"""The hub's web server: the portal for people and the API for devices.

The vault (the padlock on a manager's Users page): the sign-ins of a person's
services (an Immich key, a Memos token…), kept here so each of that
person's devices can pick them up, and encrypted so that this server can't
read them. A manager's browser derives a key from a vault passphrase
(PBKDF2), seals each person's own vault key under it, seals the sign-ins
under the person's key, and seals the person's key for each of their
devices' public keys (ECDH P-256). All this server ever holds is the
ciphertext, the devices' public keys and each sign-in's service name and
label. The passphrase, the keys and the sign-ins never reach it.

Standard library only. Made to sit behind a reverse proxy that ends TLS
(HUB_BASE_URL says what the outside address is; a path prefix in it is
accepted whether or not the proxy strips it).

What's logged: one line per request (method, path without its query,
status). Never a body, a cookie, a token or a code.
"""
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import sys
import tempfile
import threading
import time
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

from . import auth, backups, daily, dbbackup, dictionary, games, packfile, pages, paper, pictures, stickers, tables, webapp
from .config import Config
from . import aigateway
from . import dailypaper
from .db import Database

VERSION = "0.1.0"
API = 1
COOKIE = "gzhub_session"
CODE_MINUTES = 15
ACTIVITY_PAGE = 100  # lines of the activity log a page
# What a device can be asked to do from its card (gzreader_hubactions.lua on the device): what the button says, and the
# activity log's words for it.
ACTIONS = {
    "update": ("Install update", "install an update"),
    "restart": ("Restart GZreader", "restart GZreader"),
    "signins": ("Take sign-ins again", "take its sign-ins from the hub again"),
    "backup": ("Back up now", "back up to the hub"),
}
BACKUP_EVERY = {"off": "Off", "day": "Every day", "week": "Every week"}
MAX_BODY = 1024 * 1024   # (a check-in can carry a person's game board)
STATE_KEY = re.compile(r"[a-z0-9_.-]{1,40}")
STATE_LIMIT = 384 * 1024  # bytes of one shared document, as JSON
STATE_KEYS = 24           # documents a person
NAME_LIMIT = 60
VAULT_SERVICES = ("grimmory", "bookorbit", "memos", "immich", "mealie", "homeassistant", "caldav", "ai_claude", "ai_openai", "calendar_links", "plex", "musicassistant", "pinepods")
# Kept for each person like a sign-in, but not one: the household key, made by the vault's page (static/vault.js) and
# sealed for each person under their own key, which every Kindle of the hub opens what they all share with (SHARED). It
# isn't under a heading of a person's page, and a device can't send one.
UNLISTED = ("house",)
VAULT_SERVICES += UNLISTED
# What every device of the hub shares (the db's shared_items), sealed with the household key: the Wi-Fi networks
# (gzreader_hubwifi.lua on the Kindle). The hub keeps it and can't read it.
SHARED = ("wifi",)
# Sign-ins a person has only one of at a time (a device reads from one library).
ONE_OF = {"grimmory": ("bookorbit",), "bookorbit": ("grimmory",)}
SERVICE_NAMES = {"grimmory": "Grimmory", "bookorbit": "BookOrbit", "memos": "Memos", "immich": "Immich", "mealie": "Mealie",
                 "homeassistant": "Home Assistant", "caldav": "a CalDAV calendar", "ai_claude": "Claude", "ai_openai": "an OpenAI-style AI",
                 "calendar_links": "calendar links", "plex": "Plex", "musicassistant": "Music Assistant", "pinepods": "PinePods",
                 "house": "the household key"}
HEX = re.compile(r"[0-9a-f]+")


PASSKEY_ID = re.compile(r"[A-Za-z0-9_-]+")  # (a passkey's id, base64url without padding)


def is_hex(value, least, most=None):
    """Lower-case hex of `least` to `most` bytes (exactly `least` when no `most`)."""
    most = least if most is None else most
    return isinstance(value, str) and 2 * least <= len(value) <= 2 * most and len(value) % 2 == 0 and bool(HEX.fullmatch(value))


def is_pubkey(value):
    """A P-256 public key as a device sends it: 65 bytes, uncompressed, in hex."""
    return is_hex(value, 65) and value.startswith("04")


def fingerprint(pubkey):
    """A public key's short name, the same on the device's screen: AB12-CD34."""
    digest = hashlib.sha256(bytes.fromhex(pubkey)).hexdigest().upper()
    return digest[:4] + "-" + digest[4:8]
SERVICES = set(pages.SERVICES)


def clean_name(text):
    """A device's name as kept: one line, no control characters, at most NAME_LIMIT."""
    text = re.sub(r"[\x00-\x1f\x7f]+", " ", str(text or "")).strip()
    return text[:NAME_LIMIT]


def clean_accounts(value):
    """What a device says is connected, kept to known shapes: never a secret."""
    out = []
    for item in value if isinstance(value, list) else []:
        if not isinstance(item, dict) or item.get("service") not in SERVICES:
            continue
        entry = {"service": item["service"]}
        for key in ("server", "user", "host"):
            if isinstance(item.get(key), str) and item[key]:
                entry[key] = clean_name(item[key])
        out.append(entry)
        if len(out) >= 20:
            break
    return out


def clean_health(value, now=None):
    """How a device says it is (its card's health), kept to known shapes: storage and memory, firmware, uptime, and the
    last warning or error in its log, whose `ago` (seconds before the check-in) becomes `problem_at` by the hub's clock."""
    if not isinstance(value, dict):
        return {}
    now = int(time.time() if now is None else now)

    def number(key, most):
        got = value.get(key)
        return int(got) if isinstance(got, (int, float)) and not isinstance(got, bool) and 0 <= got <= most else None

    out = {}
    for key, most in (("free", 1 << 50), ("total", 1 << 50), ("memory", 1 << 20), ("uptime", 10 * 365 * 86400)):
        got = number(key, most)
        if got is not None:
            out[key] = got
    if isinstance(value.get("firmware"), str) and clean_name(value["firmware"]):
        out["firmware"] = clean_name(value["firmware"])
    problem = value.get("problem")
    if isinstance(problem, dict) and isinstance(problem.get("text"), str) and clean_name(problem["text"]):
        ago = problem.get("ago")
        ago = int(ago) if isinstance(ago, (int, float)) and not isinstance(ago, bool) and 0 <= ago <= 10 * 365 * 86400 else 0
        out["problem"] = {"level": "error" if problem.get("level") == "error" else "warning",
                          "text": re.sub(r"[\x00-\x1f\x7f]+", " ", problem["text"]).strip()[:200], "at": now - ago}
    return out


def sign_request(key, method, path, nonce, body):
    """GZH1: a device's request, signed with the SHA-256 of its token (the hub keeps only that)."""
    text = "GZH1 request\n%s\n%s\n%s\n%s" % (method, path, nonce, hashlib.sha256(body).hexdigest())
    return hmac.new(key, text.encode(), hashlib.sha256).hexdigest()


def sign_reply(key, nonce, status, body):
    """GZH1: the hub's answer to a signed request, so the device knows it came from the hub it joined."""
    text = "GZH1 reply\n%s\n%d\n%s" % (nonce, status, hashlib.sha256(body).hexdigest())
    return hmac.new(key, text.encode(), hashlib.sha256).hexdigest()


class Hub:
    """Everything one running hub shares between requests."""

    def __init__(self, config=None, db=None):
        self.config = config or Config()
        self.db = db or Database(self.config.db_path)
        self.oidc = auth.Oidc(self.config) if self.config.oidc else None
        self.logins = auth.Attempts(limit=5, wait=60)
        self.codes = auth.Attempts(limit=10, wait=60)
        # (wrong codes typed on the /join page: from one address, and from everywhere; gzhub/play.py)
        self.join_tries = auth.Attempts(limit=8, wait=300)
        self.join_tries_all = auth.Attempts(limit=40, wait=600)
        self.games = games.Games(self.db)
        self.daily = daily.Daily(self.db)
        self.stickers = stickers.Library(self.db)
        self.ai = aigateway.Gateway(self.db, config)  # (the household's AI gateway: gzhub/aigateway.py)
        self.papers = pictures.Library(self.db, "papers")
        self.wallpapers = pictures.Library(self.db, "wallpapers")
        self.ornaments = pictures.Library(self.db, "ornaments")
        self.dictionary = dictionary.Dictionary(self.config.data_dir, self.config.dictionary_site, lambda line: self.log(line))
        self.backups = backups.Backups(self.db, self.config)
        self.dbbackups = dbbackup.DbBackups(self.db, self.config, lambda line: self.log(line))
        paper.scrub(self.db)
        self.log = lambda line: print(line, file=sys.stderr, flush=True)
        self.noisy, self.noisy_lock = [], threading.Lock()
        # (the daily paper made on the hub: gzhub/dailypaper.py)
        self.paper = dailypaper.Paper(self.db, config, self.ai, lambda line: self.log(line))

    NOISY = ("signin_failed", "signin_held", "enrol_failed")  # (kinds a stranger can cause: at most NOISY_MAX in NOISY_SECONDS)
    NOISY_MAX, NOISY_SECONDS = 30, 600

    def activity(self, kind, text, actor=None, person=None, device=None, origin=""):
        """A line in the activity log (the Activity page), and in the hub's own log (without its text: names stay out of
        the container's log). `actor`: who did it (a user id; None: a device or the hub); `person`: whose it is.
        Failed sign-ins and the like are kept to NOISY_MAX lines in NOISY_SECONDS, so a stranger can't fill the log."""
        if kind in self.NOISY:
            now = time.monotonic()
            with self.noisy_lock:
                self.noisy = [t for t in self.noisy if now - t < self.NOISY_SECONDS]
                if len(self.noisy) >= self.NOISY_MAX:
                    self.log("activity: %s (not kept: too many)" % kind)
                    return
                self.noisy.append(now)
                if len(self.noisy) == self.NOISY_MAX:
                    text += " (More like this in the next minutes aren't kept.)"
        self.db.add_activity(kind, text, actor, person, device, origin, self.config.activity_days)
        self.log("activity: %s" % kind)

    def serve(self):
        hub = self

        class Handler(RequestHandler):
            pass

        class Server(ThreadingHTTPServer):
            def handle_error(self, _request, _address):
                kind = sys.exc_info()[0]
                if kind and not issubclass(kind, (BrokenPipeError, ConnectionResetError, TimeoutError)):
                    hub.log("error: a request ended with %s" % kind.__name__)

        Handler.hub = hub
        server = Server((self.config.host, self.config.port), Handler)
        server.daemon_threads = True
        return server


class RequestHandler(BaseHTTPRequestHandler):
    hub = None
    server_version = "gzhub"
    sys_version = ""
    protocol_version = "HTTP/1.1"

    # ------------------------------------------------------------ plumbing
    def log_message(self, *_args):
        pass

    def finish_log(self, status):
        self.hub.log("%s %s %d" % (self.command, self.route, status))

    def reply(self, status, body=b"", ctype="text/html; charset=utf-8", headers=None, scripted=False, cache=None, pictures=False, policy=None):
        if isinstance(body, str):
            body = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache or "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        # (only a manager's Users page runs a script: the hub's own file, talking to the hub and to plex.tv for Plex's sign-in.
        # Every page names the hub's manifest and its icons, for a phone's home screen: gzhub/webapp.py; so the hub's own
        # pictures are allowed everywhere, as they were on the Stickers page (`pictures`), and a page with a script may
        # start the hub's worker)
        # (`policy`: the worker's own, which only passes requests on to the hub)
        self.send_header("Content-Security-Policy", policy or (
                         "default-src 'none'; style-src 'unsafe-inline'; font-src 'self'; img-src 'self'; manifest-src 'self'; form-action 'self'; "
                         "base-uri 'none'; frame-ancestors 'none'"
                         + ("; script-src 'self'; worker-src 'self'; connect-src 'self' https://plex.tv" if scripted else "")))
        for name, value in headers or []:
            self.send_header(name, value)
        signed = getattr(self, "signed", None)
        if signed:
            # (the answer to a signed request, signed back: the device takes it only from the hub it joined)
            self.send_header("X-GZ-Proof", sign_reply(signed[0], signed[1], status, body))
        self.end_headers()
        self.finish_log(status)  # (before the body: whoever got the answer finds it in the log)
        if self.command != "HEAD":
            self.wfile.write(body)

    def json(self, status, obj):
        self.reply(status, json.dumps(obj), "application/json")

    def redirect(self, path, headers=None, outside=False):
        target = path if outside else (self.hub.config.prefix + path)
        self.reply(303, b"", headers=[("Location", target)] + list(headers or []))

    def read_body(self):
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length < 0 or length > getattr(self, "body_limit", MAX_BODY):
            self.close_connection = True  # (not read: nothing more on this connection)
            return None
        self.raw_body = self.rfile.read(length) if length else b""
        return self.raw_body

    def form(self):
        raw = self.read_body()
        if raw is None:
            return None
        return {k: v[0] for k, v in parse_qs(raw.decode("utf-8", "replace"), keep_blank_values=True).items()}

    def body_json(self):
        raw = self.read_body()
        if raw is None:
            return None
        try:
            data = json.loads(raw.decode("utf-8") or "{}")
        except (ValueError, UnicodeDecodeError):
            return None
        return data if isinstance(data, dict) else None

    def cookie(self):
        try:
            jar = SimpleCookie(self.headers.get("Cookie") or "")
        except Exception:  # (a cookie header this parser won't take: no session)
            return None
        return jar[COOKIE].value if COOKIE in jar else None

    def session_cookie(self, token, age):
        config = self.hub.config
        parts = ["%s=%s" % (COOKIE, token), "Path=%s/" % config.prefix, "HttpOnly", "SameSite=Lax", "Max-Age=%d" % age]
        if config.secure:
            parts.append("Secure")
        return ("Set-Cookie", "; ".join(parts))

    def origin(self):
        """Where a request came from, for the activity log: the address the reverse proxy says (the last one in
        X-Forwarded-For, which the proxy itself adds) when the request came from a private address, else the peer's."""
        peer = self.client_address[0] if self.client_address else ""
        try:
            private = ipaddress.ip_address(peer).is_private or ipaddress.ip_address(peer).is_loopback
        except ValueError:
            private = False
        forwarded = [part.strip() for part in (self.headers.get("X-Forwarded-For") or "").split(",") if part.strip()]
        if private and forwarded:
            try:
                return str(ipaddress.ip_address(forwarded[-1]))
            except ValueError:
                return peer
        return peer

    def note(self, kind, text, actor=None, person=None, device=None):
        self.hub.activity(kind, text, actor, person, device, self.origin())

    def who(self, user_or_id):
        user = self.hub.db.user(user_or_id) if isinstance(user_or_id, int) else user_or_id
        return pages.person_name(user) if user else "someone"

    def current(self):
        """(user, session) for the cookie that came, or (None, None)."""
        token = self.cookie()
        session = self.hub.db.session(token) if token else None
        user = self.hub.db.user(session["user_id"]) if session else None
        return (user, session) if user else (None, None)

    def sign_in(self, user_id, how=None):
        if how:
            self.note("signin", "%s signed in %s." % (self.who(user_id), how), user_id, user_id)
        token, csrf = auth.new_token(), secrets.token_urlsafe(24)
        age = self.hub.config.session_days * 86400
        self.hub.db.add_session(token, user_id, csrf, age)
        # (signed out at a Play page a moment ago: on to it, once)
        to, forget = webapp.next_path(self)
        self.redirect(to, [self.session_cookie(token, age)] + ([forget] if forget else []))

    # ------------------------------------------------------------ routing
    def do_GET(self):
        self.handle_route()

    def do_HEAD(self):
        self.handle_route()

    def do_POST(self):
        self.handle_route()

    def handle_route(self):
        config = self.hub.config
        parsed = urlparse(self.path)
        path = parsed.path
        if config.prefix and (path == config.prefix or path.startswith(config.prefix + "/")):
            path = path[len(config.prefix):] or "/"
        self.route = path
        self.query = {k: v[0] for k, v in parse_qs(parsed.query).items()}
        self.signed, self.raw_body, self.body_limit = None, b"", MAX_BODY  # (a connection kept open carries several requests: nothing from the one before)
        try:
            self.dispatch(path)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as err:  # (never a traceback to the outside)
            self.hub.log("error %s %s: %s" % (self.command, path, type(err).__name__))
            try:
                self.reply(500, "Something went wrong.", "text/plain; charset=utf-8")
            except Exception:
                pass

    def dispatch(self, path):
        get = self.command in ("GET", "HEAD")
        if path == "/healthz" and get:
            return self.reply(200, "ok", "text/plain; charset=utf-8")
        font = re.fullmatch(r"/static/fonts/([a-z0-9-]+\.(woff2|ttf))", path)
        if font and get:
            # The pages' own fonts (SIL Open Font License), also before signing in.
            where = os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "fonts", font.group(1))
            if not os.path.isfile(where):
                return self.reply(404, "Not found", "text/plain; charset=utf-8")
            with open(where, "rb") as handle:
                return self.reply(200, handle.read(), "font/" + font.group(2), cache="public, max-age=604800")
        if path.startswith("/api/"):
            return self.api(path)
        if get and webapp.serve(self, path):
            return  # (the home-screen app's manifest, icons and worker: gzhub/webapp.py)
        if path == "/play/guest" or path.startswith("/play/guest/") or (path in ("/static/play.js", "/static/cardart.js") and get):
            # (a guest without a Kindle, with a link: no account, only their games; gzhub/play.py)
            from . import play
            return play.guest(self, path, get)
        if path == "/join" or path.startswith("/join/") or (path == "/static/join.js" and get):
            # (people without a Kindle joining a game with a code; gzhub/play.py)
            from . import play
            return play.join(self, path, get)
        if path == "/setup":
            return self.first_run()
        if path == "/login":
            return self.login()
        if path == "/login/oidc" and get:
            return self.oidc_start()
        if path == "/oidc/callback" and get:
            return self.oidc_finish()
        user, session = self.current()
        if not user:
            if get:
                # (a Play page, where the home-screen app opens: signing in goes on to it)
                remember = webapp.next_cookie(self.hub.config, path)
                return self.redirect("/setup" if self.needs_setup() and self.hub.config.password_login else "/login", [remember] if remember else None)
            return self.reply(403, pages.message(self.hub.config, "Signed out", "Sign in again."))
        if path == "/" and get:
            return self.users(user, session)
        if path == "/users/guests" and get:
            return self.guest_profiles(user, session)
        match = re.fullmatch(r"/users/(\d+)", path)
        if match and get:
            return self.users(user, session, int(match.group(1)), self.query.get("s"))
        # (the pages there were before Users: to where they are now)
        if path in ("/people", "/paper", "/credentials") and get:
            return self.redirect("/" if user["is_admin"] else "/users/%d?s=%s" % (user["id"], "paper" if path == "/paper" else "kindles"))
        if path.startswith("/credentials") or path == "/static/vault.js":
            return self.credentials(path, get, user, session)
        if path == "/static/connect.js" and get:
            with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "connect.js"), "rb") as handle:
                return self.reply(200, handle.read(), "text/javascript; charset=utf-8")
        if path == "/connect" and not get:
            return self.connect_offer(user, session)
        if path == "/notes" and get:  # (the Notes tab: its first sub-tab)
            return self.redirect("/stickers")
        if path.startswith("/packs/"):
            return self.packs_portal(path, get, user, session)
        if path.startswith("/stickers") or path in ("/static/stickers.js", "/static/subpacks.js", "/static/inline.js", "/static/packfile.js"):
            return self.stickers_portal(path, get, user, session)
        if path == "/papers" or path.startswith("/papers/") or path == "/static/pictures.js":
            return self.pictures_portal("papers", path, get, user, session)
        if path == "/wallpapers" or path.startswith("/wallpapers/"):
            return self.pictures_portal("wallpapers", path, get, user, session)
        if path == "/ornaments" or path.startswith("/ornaments/"):
            return self.pictures_portal("ornaments", path, get, user, session)
        if path == "/card-themes":
            from . import card_themes
            return card_themes.portal(self, get, user, session)
        if path == "/sleep-and-wallpaper" or path.startswith("/sleep-and-wallpaper/") or path == "/static/sleepwall.js":
            return self.sleepwall_portal(path, get, user, session)
        if path == "/dailypaper" or path.startswith("/dailypaper/") or (get and re.fullmatch(r"/paper/(\d+/preview|pictures/[0-9a-f]{16})", path)):
            return self.dailypaper_portal(path, get, user, session)
        if path == "/play" or path.startswith("/play/") or path == "/static/play.js":
            from . import play  # (playing the games on these pages: gzhub/play.py)
            return play.handle(self, path, get, user, session)
        match = re.fullmatch(r"/hub/backups/([A-Za-z0-9._-]+)", path)
        if match and get and user["is_admin"]:
            return self.hub_backup_download(user, match.group(1))
        if path == "/devices" and get:
            return self.devices_page(user, session)
        if path.startswith("/integrations/") and not get:
            from . import integrations
            return integrations.portal(self, path, user, session)
        if path == "/activity" and get:
            return self.activity_page(user, session)
        if path == "/ai" and get:
            return self.ai_page(user, session)
        if path == "/ai/settings" and get and user["is_admin"]:
            return self.ai_settings_page(user, session)
        if path == "/games" and get:
            return self.games_page(user, session)
        match = re.fullmatch(r"/games/(\d+)", path)
        if match and get:
            return self.game_page(user, session, int(match.group(1)))
        match = re.fullmatch(r"/games/player/(\d+)", path)
        if match and get:
            return self.player_page(user, session, int(match.group(1)))
        if not get:
            data = self.form()
            if data is None or not secrets.compare_digest(data.get("csrf", ""), session["csrf"]):
                return self.reply(403, pages.message(self.hub.config, "Not done", "The form was out of date. Go back and try again.", user, session["csrf"]))
            if path == "/users/guests/remove":
                return self.remove_guest_profile(user, session, data)
            if path == "/games/settings" and user["is_admin"]:
                return self.games_settings(user, session, data)
            if path == "/ai/settings" and user["is_admin"]:
                return self.ai_settings(user, session, data)
            if path == "/ai/test" and user["is_admin"]:
                return self.ai_test(user, session)
            if path == "/ai/models" and user["is_admin"]:
                return self.ai_settings(user, session, data, look_up=True)
            match = re.fullmatch(r"/games/(\d+)/(open|shut|settings|close)", path)
            if match:
                return self.game_action(user, session, int(match.group(1)), match.group(2), data)
            if path == "/logout":
                self.hub.db.end_session(self.cookie())
                self.note("signout", "%s signed out." % self.who(user), user["id"], user["id"])
                return self.redirect("/login", [self.session_cookie("", 0)])
            if path == "/account/link-oidc":
                # add the provider's sign-in to the account that's signed in now
                if not self.hub.oidc or user["oidc_sub"]:
                    return self.redirect("/")
                try:
                    # Not a redirect: the pages' Content-Security-Policy lets a form go only to the hub
                    # itself, and browsers hold a form's redirects to that too. A page with a link instead.
                    return self.reply(200, pages.link_oidc(self.hub.config, user, session["csrf"], self.hub.oidc.start(link=user["id"])))
                except auth.OidcError as err:
                    return self.reply(502, pages.message(self.hub.config, "Not linked", "Single sign-on isn't working: %s." % err, user, session["csrf"]))
            if path == "/devices/add":
                # (a manager can add a device for anyone)
                owner = user
                if user["is_admin"] and data.get("person", "").isdigit():
                    owner = self.hub.db.user(int(data["person"])) or user
                code = auth.new_code()
                self.hub.db.add_code(code, owner["id"], CODE_MINUTES * 60)
                self.note("device_code", "%s made a code to add a Kindle%s." % (self.who(user), "" if owner["id"] == user["id"] else " for " + self.who(owner)),
                          user["id"], owner["id"])
                return self.reply(200, pages.added(self.hub.config, user, session["csrf"], code, CODE_MINUTES,
                                                   None if owner["id"] == user["id"] else pages.person_name(owner)))
            match = re.fullmatch(r"/devices/(\d+)/(rename|auto-update|remove|move|do|cancel|backup-every)", path)
            if match:
                return self.device_action(user, session, int(match.group(1)), match.group(2), data)
            match = re.fullmatch(r"/backups/(\d+)/delete", path)
            if match:
                return self.backup_delete(user, session, int(match.group(1)))
            match = re.fullmatch(r"/paper/(\d+)/(save)", path)
            if match:
                return self.paper_action(user, session, int(match.group(1)), match.group(2), data)
            if user["is_admin"]:
                if path == "/hub/backup-now":
                    name = self.hub.dbbackups.make()
                    if not name:
                        return self.users(user, session, status=500, error="The copy couldn't be made: the hub's log says why.")
                    self.note("hub_backup", "%s made a copy of the hub's database (%s)." % (self.who(user), name), user["id"])
                    return self.users(user, session, notice="A copy of the hub's database was made.")
                if path == "/people/add":
                    return self.person_add(user, session, data)
                match = re.fullmatch(r"/people/(\d+)/(rename|role|password|remove)", path)
                if match:
                    return self.person_action(user, session, int(match.group(1)), match.group(2), data)
        return self.reply(404, pages.message(self.hub.config, "Not found", "There's nothing at this address.", user, session["csrf"]))

    # ------------------------------------------------------------ people
    def needs_setup(self):
        return self.hub.db.user_count() == 0

    def first_run(self):
        config = self.hub.config
        if not self.needs_setup() or not config.password_login:
            return self.redirect("/login")
        if self.command in ("GET", "HEAD"):
            return self.reply(200, pages.setup(config))
        data = self.form() or {}
        username = clean_name(data.get("username"))[:40]
        password = data.get("password") or ""
        error = None
        if not re.fullmatch(r"[A-Za-z0-9._@-]{2,40}", username):
            error = "A user name is 2 to 40 letters, digits, dots, dashes or underscores."
        elif len(password) < 12:
            error = "The password needs 12 characters or more."
        elif password != data.get("password2"):
            error = "The two passwords differ."
        if error:
            return self.reply(400, pages.setup(config, error, username))
        with self.hub.db.lock:
            if not self.needs_setup():
                return self.redirect("/login")
            user_id = self.hub.db.add_user(username, pw_hash=auth.hash_password(password), is_admin=True)
        self.hub.log("setup: the first account was made")
        self.note("setup", "%s made the hub's first account." % self.who(user_id), user_id, user_id)
        return self.sign_in(user_id, "with a password")

    def login(self):
        config = self.hub.config
        if self.command in ("GET", "HEAD"):
            if self.current()[0]:
                return self.redirect("/")
            if self.needs_setup() and config.password_login:
                return self.redirect("/setup")
            return self.reply(200, pages.login(config))
        if not config.password_login:
            return self.reply(403, pages.login(config, "Password sign-in is turned off."))
        data = self.form() or {}
        username = clean_name(data.get("username"))[:80]
        key = username.lower()
        user = self.hub.db.user_by_name(username)
        if self.hub.logins.blocked(key):
            self.note("signin_held", "A password sign-in for %s was held back: too many wrong tries in a minute." % (self.who(user) if user else "an unknown user name"),
                      None, user["id"] if user else None)
            return self.reply(429, pages.login(config, "Too many tries. Wait a minute.", username))
        if not user or not user["pw_hash"] or not auth.check_password(data.get("password") or "", user["pw_hash"]):
            self.hub.logins.failed(key)
            # (the name typed is kept only when it's someone's: a password typed into the wrong box stays out)
            self.note("signin_failed", "A password sign-in for %s failed." % (self.who(user) if user else "an unknown user name"),
                      None, user["id"] if user else None)
            return self.reply(401, pages.login(config, "That user name and password don't match.", username))
        self.hub.logins.passed(key)
        return self.sign_in(user["id"], "with a password")

    def oidc_start(self):
        if not self.hub.oidc:
            return self.redirect("/login")
        try:
            return self.redirect(self.hub.oidc.start(), outside=True)
        except auth.OidcError as err:
            return self.reply(502, pages.login(self.hub.config, "Single sign-on isn't working: %s." % err))

    def oidc_finish(self):
        config = self.hub.config
        if not self.hub.oidc:
            return self.redirect("/login")
        if self.query.get("error"):
            return self.reply(400, pages.login(config, "The sign-in didn't complete: %s."
                                               % clean_name(self.query.get("error_description") or self.query["error"])))
        try:
            who = self.hub.oidc.finish(self.query.get("state"), self.query.get("code"))
        except auth.OidcError as err:
            self.hub.log("oidc: a sign-in didn't complete: %s" % err)
            self.note("signin_failed", "A sign-in with %s didn't complete." % config.oidc_name)
            return self.reply(400, pages.login(config, "The sign-in didn't complete: %s." % err))
        db = self.hub.db
        if who.get("link"):
            return self.oidc_link(who)
        with db.lock:
            user = db.user_by_sub(who["sub"])
            admin = bool(config.oidc_admin_group and config.oidc_admin_group in who["groups"])
            waiting = None if user else db.user_by_name(re.sub(r"[^A-Za-z0-9._@-]", "-", who["username"])[:40] or "user")
            if waiting and not waiting["oidc_sub"] and not waiting["pw_hash"]:
                # a person a manager added, with no sign-in of their own yet: this is them
                db.update_user(waiting["id"], oidc_sub=who["sub"])
                user = db.user(waiting["id"])
            if not user:
                username = re.sub(r"[^A-Za-z0-9._@-]", "-", who["username"])[:40] or "user"
                base, n = username, 1
                while db.user_by_name(username):
                    n += 1
                    username = "%s-%d" % (base[:36], n)
                user_id = db.add_user(username, who["name"], who["email"], oidc_sub=who["sub"],
                                      is_admin=admin or db.user_count() == 0)
                self.note("person_added", "%s's account was made by their first sign-in with %s." % (self.who(user_id), config.oidc_name), user_id, user_id)
            else:
                user_id = user["id"]
                # (the name is the provider's only until the hub has one: a name changed on the hub stays,
                # where every sign-in used to put the provider's back)
                db.run("UPDATE users SET display_name = ?, email = ?, is_admin = ? WHERE id = ?",
                       (user["display_name"] or who["name"], who["email"],
                        1 if (admin or (user["is_admin"] and not config.oidc_admin_group)) else 0, user_id))
        return self.sign_in(user_id, "with " + config.oidc_name)

    def oidc_link(self, who):
        """The provider's answer to "Link single sign-on": the sign-in is added to the account that asked, which must still be the one signed in."""
        config, db = self.hub.config, self.hub.db
        user, session = self.current()
        if not user or user["id"] != who["link"]:
            return self.reply(403, pages.login(config, "Sign in to the account you want to link, then try again."))
        with db.lock:
            other = db.user_by_sub(who["sub"])
            if other and other["id"] != user["id"]:
                # the account an earlier single sign-on made by itself: taken out if nothing was ever done with it
                if not db.is_unused(other["id"]):
                    return self.reply(409, pages.message(
                        config, "Not linked",
                        "That single sign-on already belongs to the account \"%s\", which has devices or sign-ins of its own. "
                        "A manager can remove that account on the People page; then link again." % other["username"], user, session["csrf"]))
                db.remove_user(other["id"])
                self.hub.log("people: an unused account made by single sign-on was removed for a link")
            db.update_user(user["id"], oidc_sub=who["sub"])
        self.hub.log("people: a person linked single sign-on to their account")
        self.note("oidc_link", "%s linked %s to their account." % (self.who(user), config.oidc_name), user["id"], user["id"])
        return self.reply(200, pages.message(config, "Linked", "Single sign-on now signs in to this account (%s)." % user["username"], user, session["csrf"]))

    # ------------------------------------------------------------ devices (portal)
    def users(self, user, session, view=None, section=None, status=200, notice=None, error=None):
        """The Users page (a manager: everyone; a member: themselves), at a person's page when `view` is given."""
        db = self.hub.db
        people = db.people() if user["is_admin"] else [db.user(user["id"])]
        if view is not None and not any(person["id"] == view for person in people):
            return self.reply(404, pages.message(self.hub.config, "Not found", "There's no such person.", user, session["csrf"]))
        devices = db.devices(None if user["is_admin"] else user["id"])
        cats = {service: cat for cat, _name, services, _what in pages.CATEGORIES for service in services}
        # (the hub's AI, when it's on: everyone's Kindles ask through it, so each person's AI is connected)
        g = self.hub.ai
        ai = g.settings()
        ai_on = g.ready(ai)
        paper_s = self.hub.paper.settings()
        hub_paper, listed = paper_s["on"], dailypaper.Paper.sections_listed(paper_s)
        entries = []
        for person in people:
            theirs = []
            for dev in devices:
                if dev["user_id"] == person["id"]:
                    key = db.device_key(dev["id"])
                    last = self.hub.backups.last_of_device(dev["id"])
                    theirs.append(dict(dev, key="good" if key and key["wrapped"] else "wait" if key else "none",
                                       actions=[dict(row) for row in db.actions(dev["id"])], last_backup=dict(last) if last else None))
            kept = {}
            for item in db.vault_items(person["id"]):
                if item["service"] in cats:
                    kept.setdefault(cats[item["service"]], item["label"])
            # (a member's own page: what each Kindle says it's connected to, and the Kindles' public keys, to seal a sign-in for)
            linked, kindles = {}, []
            if not user["is_admin"]:
                for dev in theirs:
                    for acc in json.loads(dev["accounts"] or "[]"):
                        if isinstance(acc, dict) and acc.get("service") in pages.ACCOUNT_CATEGORIES:
                            linked.setdefault(pages.ACCOUNT_CATEGORIES[acc["service"]], []).append((dev["name"], acc))
                    key = db.device_key(dev["id"])
                    kindles.append({"id": dev["id"], "name": dev["name"], "pub": key["pubkey"] if key and is_pubkey(key["pubkey"]) else None})
            hub_ai = None
            if ai_on:
                over = g.over(person["id"], ai)
                hub_ai = {"service": ai["service"], "model": g.model(ai), "over": over[0] if over else None, "limit_reached": over[1] if over else None,
                          "limit": g.limit_of(person["id"], ai), "spent": g.spent(person["id"])}
            entries.append({"person": person, "devices": theirs, "kept": kept, "linked": linked, "kindles": kindles, "hub_ai": hub_ai,
                            "backups": [dict(row) for row in self.hub.backups.of_person(person["id"])],
                            "paper": self.paper_of(person["id"]) + (db.paper_feeds(person["id"])[1], ), "hub_paper": hub_paper,
                            "paper_sections": listed})
        page = pages.users_page(self.hub.config, user, session["csrf"], entries, view, section, notice, error,
                                hub_backups=self.hub.dbbackups.list() if user["is_admin"] else None)
        return self.reply(status, page, scripted=True)

    def guest_profiles(self, user, session, status=200, error=None):
        """Guests are players, separate from the household accounts and the computer."""
        db = self.hub.db
        guests = db.all(
            "SELECT g.name, g.host, g.user_id, g.last_used, u.username AS profile, "
            "coalesce(nullif(h.display_name, ''), h.username) AS host_name "
            "FROM guests g JOIN users h ON h.id = g.host JOIN users u ON u.id = g.user_id "
            "WHERE g.host != g.user_id AND (? OR g.host = ?) ORDER BY host_name COLLATE NOCASE, g.name COLLATE NOCASE",
            (user["is_admin"], user["id"]))
        profiles = []
        for guest in guests:
            active = db.all("SELECT g.id, g.kind FROM game_players p JOIN games g ON g.id = p.game_id "
                            "WHERE p.user_id = ? AND g.state != 'over' ORDER BY g.id DESC", (guest["user_id"],))
            # Hosts may not be able to see a private room their guest joined.
            visible = [game for game in active if user["is_admin"] or
                       self.hub.games.may_see(self.hub.games.game(game["id"]), user["id"])]
            profiles.append(dict(guest, playing=bool(active), games=visible))
        return self.reply(status, pages.guest_profiles(self.hub.config, user, session["csrf"], profiles,
                                                      removed=self.query.get("removed") == "1", error=error))

    def remove_guest_profile(self, user, session, data):
        # A deleted guest's numeric id may be reused. The generated username identifies
        # this particular profile even if the same host adds the same name again.
        db = self.hub.db
        with db.lock:
            guest = db.one("SELECT g.host, g.user_id FROM guests g JOIN users u ON u.id = g.user_id "
                           "WHERE u.username = ? AND g.host != g.user_id AND (? OR g.host = ?)",
                           (data.get("profile"), user["is_admin"], user["id"]))
            if guest:
                status, result = self.guest_result(guest["host"], {"who": guest["user_id"], "action": "remove"})
            else:
                status, result = 404, {}
        if status != 200:
            return self.guest_profiles(user, session, status, error=result.get("why", "Guest profile not found."))
        return self.redirect("/users/guests?removed=1")

    def devices_page(self, user, session, made=None):
        """The Devices tab: every Kindle (a manager: everyone's; a member: their own) and how each is. `made`: a token
        just made for Home Assistant, shown this once."""
        db = self.hub.db
        show = self.query.get("show") if self.query.get("show") in ("look", "quiet") else "all"
        devices = []
        for dev in db.devices(None if user["is_admin"] else user["id"]):
            key = db.device_key(dev["id"])
            last = self.hub.backups.last_of_device(dev["id"])
            devices.append(dict(dev, key="good" if key and key["wrapped"] else "wait" if key else "none",
                                actions=[dict(row) for row in db.actions(dev["id"])], last_backup=dict(last) if last else None))
        extra = ""
        if user["is_admin"]:
            from . import integrations
            extra = integrations.card(self.hub, session["csrf"], made)
        return self.reply(200, pages.devices_page(self.hub.config, user, session["csrf"], devices, show, extra=extra))

    # ------------------------------------------------------------ games (the portal)
    GAME_NAMES = dict({"bingo": "Bingo", "mancala": "Mancala", "wordtiles": "Word Tiles", "mosaic": "Mosaic", "hangman": "Hangman",
                       "battleship": "Battleship", "wordguess": "Five Letters", "challenge": "Challenge"},
                      **{kind: rules.TITLE for kind, rules in tables.GAMES.items()})

    def games_page(self, user, session, status=200, notice=None, error=None):
        """The Games tab: the games (a manager: everyone's), what happened in them lately, everyone's totals, and for a
        manager the household's game settings."""
        g = self.hub.games
        manager = bool(user["is_admin"])
        games = g.all_games() if manager else g.mine(user["id"])
        boards = [("This week", g.leaderboard("week")), ("All time", g.leaderboard("all"))]
        players = [dict(id=p["id"], name=p["name"], guest="guest_of" in p, **{k: g.person_stats(p["id"], 0)["online"][k] for k in ("played", "won", "going")})
                   for p in g.people() if p["id"] == user["id"] or manager or not g.hides(p["id"])]
        return self.reply(status, pages.games_page(self.hub.config, user, session["csrf"], g.people(), games, players=players,
                                                   recent=g.recent(None if manager else user["id"]), household=g.household() if manager else None,
                                                   notice=notice, error=error, boards=boards, daily=self.daily_for_page()))

    def daily_for_page(self):
        """Today's word for the Games page: who has played and how (never the word itself)."""
        today = self.hub.daily.today()
        return {"day": today["day"], "tries": today["tries"], "results": today["results"]}

    def player_page(self, user, session, person_id):
        """One person's games and totals. Someone who's off the leaderboard is shown only to themselves and managers."""
        g = self.hub.games
        person = self.hub.db.user(person_id)
        if not person or (g.hides(person_id) and person_id != user["id"] and not user["is_admin"]):
            return self.reply(404, pages.message(self.hub.config, "Not found", "There's nobody to show here.", user, session["csrf"]))
        names = {p["id"]: p["name"] for p in g.people()}
        return self.reply(200, pages.player_page(self.hub.config, user, session["csrf"], g.person_stats(person_id), names, hidden=g.hides(person_id)))

    def may_change(self, user, game):
        return bool(game) and (user["is_admin"] or game["by"] == user["id"])

    def close_game(self, me, game, manager, where):
        """Close a game for the one asking (`me`; `manager`: they manage the hub), from a Kindle's Your games or a
        person's Play page (`where`, for the activity log): (game, None) or (None, why)."""
        g = self.hub.games
        if game["state"] == "over":
            return None, "over"
        if not g.may_close(game, me, manager):
            return None, "not_closer"
        closed, why = g.close(game["id"], me)
        if closed:
            self.note("game_close", "%s closed a game of %s (game %d) from %s." % (self.who(me), self.GAME_NAMES.get(game["kind"], game["kind"]), game["id"], where), me)
        return closed, why

    def game_page(self, user, session, game_id, status=200, notice=None, error=None):
        g = self.hub.games
        game = g.game(game_id)
        if not game or not (user["is_admin"] or g.may_see(game, user["id"])):
            return self.reply(404, pages.message(self.hub.config, "Not found", "There's no such game.", user, session["csrf"]))
        # (every event: the page draws the game's board from them; the list beside it shows the newest)
        events, after = [], 0
        while after < game["seq"]:
            more = g.events(game_id, after)
            if not more:
                break
            events += more
            after = more[-1]["seq"]
        return self.reply(status, pages.game_page(self.hub.config, user, session["csrf"], game, events, {p["id"]: p["name"] for p in g.people()},
                                                  self.may_change(user, game), notice=notice, error=error))

    def game_action(self, user, session, game_id, action, data):
        g = self.hub.games
        game = g.game(game_id)
        if not self.may_change(user, game):
            return self.reply(404, pages.message(self.hub.config, "Not found", "There's no such game.", user, session["csrf"]))
        name = self.GAME_NAMES.get(game["kind"], game["kind"])

        def number(key):
            value = (data.get(key) or "").strip()
            return int(value) if value.isdigit() else None
        if action in ("open", "shut"):
            got, why = g.set_open(game_id, user["id"], action == "open")
            said = "opened the %s room to anyone" % name if action == "open" else "closed the %s room to new players" % name
        elif action == "settings":
            got, why = g.set_settings(game_id, user["id"], every=number("every") if data.get("every") else None,
                                      pace=number("pace") if data.get("pace") not in (None, "", "none") else None,
                                      no_pace=data.get("pace") == "none", seats=number("seats") if data.get("seats") else None)
            said = "changed the %s game's settings" % name
        else:
            got, why = g.close(game_id, user["id"])
            said = "closed a game of %s" % name
        if not got:
            return self.game_page(user, session, game_id, 400, error={"over": "That game is over already.",
                                                                      "bad_setup": "Those settings can't be: see the limits beside each."}.get(why, "Not done."))
        self.note("game_" + action, "%s %s (game %d)." % (self.who(user), said, game_id), user["id"])
        return self.game_page(user, session, game_id, notice="Done. The players' Kindles see it with their next news.")

    def games_settings(self, user, session, data):
        g = self.hub.games

        def number(key):
            value = (data.get(key) or "").strip()
            return int(value) if value.isdigit() else None
        off = [kind for kind in games.KINDS if data.get("on_" + kind) != "1"]
        g.set_household(off=off, bingo_every=number("bingo_every"), pace=number("pace"))
        self.note("games_settings", "%s changed the household's game settings." % self.who(user), user["id"])
        return self.games_page(user, session, notice="Saved. New games follow them; games going on keep theirs.")

    def ai_page(self, user, session, notice=None, error=None):
        """The AI tab: what the household (a manager) or this person (a member) used through the hub's AI."""
        g = self.hub.ai
        period = self.query.get("period") if self.query.get("period") in ("month", "30", "all") else "month"
        failed = self.query.get("failed") == "1"
        s = g.settings()
        view = g.overview(period, None if user["is_admin"] else user["id"], failed=failed)
        return self.reply(200, pages.ai_page(self.hub.config, user, session["csrf"], s, view, period, failed, ready=g.ready(s), model=g.model(s),
                                             my_limit=g.limit_of(user["id"], s), notice=notice, error=error))

    def ai_settings_page(self, user, session, notice=None, error=None):
        g = self.hub.ai
        s = g.settings()
        people = [{"id": p["id"], "name": pages.person_name(p), "limit": g.limit_of(p["id"], s), "spent": g.spent(p["id"])} for p in self.hub.db.people()]
        # (the service's models with their prices: looked up in the background when there are none yet, or they're a day old)
        looking = g.look_up_later(s) or g.looking.locked()
        return self.reply(200, pages.ai_settings_page(self.hub.config, user, session["csrf"], s, people, ready=g.ready(s), key_set=bool(g.key()),
                                                      key_env=g.key_from_env(), model=g.model(s), spent_all=g.spent_all(), notice=notice, error=error,
                                                      kept=g.models(s), looking=looking))

    @staticmethod
    def chosen_model(data, name):
        """A model picker's choice (pages.model_picker): the name typed in its box, else the one picked; "" for the first
        choice (the hub's model, for the paper's) or "Another model…" with nothing typed."""
        typed, picked = (data.get(name + "_other") or "").strip(), (data.get(name) or "").strip()
        return (typed or ("" if picked == "*" else picked))[:80]

    def ai_settings(self, user, session, data, look_up=False):
        """AI → Settings saved; `look_up` (Look up its models): then the service's models asked for, with the key just saved."""
        g = self.hub.ai
        s = g.settings()
        was = (s["service"], s["url"], g.key())

        def money(key):
            value = (data.get(key) or "").strip().lstrip("$")
            try:
                return round(float(value), 2) if value and float(value) > 0 else None
            except ValueError:
                return None
        service = data.get("service") if data.get("service") in ("claude", "openai") else s["service"]
        url = (data.get("url") or "").strip()
        if service == "openai" and url and not (url.startswith("https://") or url.startswith("http://")):
            return self.ai_settings_page(user, session, error="The service's address has to start with https:// (or http:// on your own network).")
        s.update(on=data.get("on") == "1", service=service, url=url if service == "openai" else "", model=self.chosen_model(data, "model"), limit=money("limit"),
                 alert=data.get("alert") == "1", paper_on=data.get("paper_on") == "1", paper_model=self.chosen_model(data, "paper_model"))
        for p in self.hub.db.people():
            v = (data.get("limit_%d" % p["id"]) or "").strip()
            if v == "" or not money("limit_%d" % p["id"]):
                s["limits"].pop(str(p["id"]), None)
            else:
                s["limits"][str(p["id"])] = money("limit_%d" % p["id"])
        name, pin, pout = (data.get("price_model") or "").strip()[:80], money("price_in"), money("price_out")
        if name and pin is not None and pout is not None:
            s["prices"][name] = [pin, pout]
        g.save(s)
        if data.get("forget_key") == "1" and not g.key_from_env():
            g.set_key("")
            self.note("ai_key", "%s took the hub's AI key away." % self.who(user), user["id"])
        elif (data.get("key") or "").strip() and not g.key_from_env():
            g.set_key(data["key"].strip(), by=self.who(user))
            self.note("ai_key", "%s set the hub's AI key." % self.who(user), user["id"])
        self.note("ai_settings", "%s changed the hub's AI (%s, %s)." % (self.who(user), "on" if s["on"] else "off", g.name(s)), user["id"])
        s = g.settings()
        listed = None
        if g.key() and (look_up or (s["service"], s["url"], g.key()) != was):
            # (a new service, address or key: its models now, so the pickers have them; otherwise the page looks them up
            # in the background when they're a day old)
            n, why = g.look_up(s)
            self.hub.log("ai: the service's models were looked up (%s)" % (n if n is not None else "not given"))
            listed = ("Saved. %d model%s from the service, with %s." % (n, "" if n == 1 else "s", "Anthropic's list prices" if s["service"] == "claude"
                      else "its prices for %d" % len(g.listed()) if g.listed() else "no prices from it")) if n is not None else None
            if n is None and look_up:
                return self.ai_settings_page(user, session, error="Saved, but the service didn't give its models: %s." % why)
        if s["on"] and not g.ready():
            return self.ai_settings_page(user, session, error="Saved, but the hub's AI isn't working yet: it needs a key, a model, and for an online service its address.")
        return self.ai_settings_page(user, session, notice=listed or "Saved. Kindles take it at their next check-in.")

    def ai_test(self, user, session):
        ok, why = self.hub.ai.test(user["id"])
        if ok:
            return self.ai_settings_page(user, session, notice="It works: %s." % why)
        return self.ai_settings_page(user, session, error="It didn't work: %s." % why)

    def hub_backup_download(self, user, name):
        """A copy of the hub's database, to keep somewhere else (managers only)."""
        where = self.hub.dbbackups.path(name)
        if not where:
            return self.reply(404, "Not found", "text/plain; charset=utf-8")
        with open(where, "rb") as handle:
            data = handle.read()
        self.note("hub_backup_downloaded", "%s downloaded a copy of the hub's database (%s)." % (self.who(user), name), user["id"])
        return self.reply(200, data, "application/vnd.sqlite3", headers=[("Content-Disposition", 'attachment; filename="%s"' % name)])

    def activity_page(self, user, session):
        """The activity log: a manager sees everything (or one person's, `?person=`), a member what was done by or to them."""
        db = self.hub.db
        person = user["id"]
        if user["is_admin"]:
            wanted = self.query.get("person") or ""
            person = int(wanted) if wanted.isdigit() else None
        before = self.query.get("before") or ""
        rows = db.activity(person, int(before) if before.isdigit() else None, ACTIVITY_PAGE + 1)
        names = {p["id"]: pages.person_name(p) for p in db.people()}
        return self.reply(200, pages.activity_page(self.hub.config, user, session["csrf"], rows[:ACTIVITY_PAGE], len(rows) > ACTIVITY_PAGE,
                                                   names, person, bool(user["is_admin"])))

    # ------------------------------------------------------------ people (managers)
    def people_error(self, user, session, status, text, person_id=None):
        return self.users(user, session, person_id, "account" if person_id else None, status, error=text)

    def person_add(self, user, session, data):
        db = self.hub.db
        username = clean_name(data.get("username"))[:40]
        password = data.get("password") or ""
        if not re.fullmatch(r"[A-Za-z0-9._@-]{2,40}", username):
            return self.people_error(user, session, 400, "A user name is 2 to 40 letters, digits, dots, dashes or underscores.")
        if password and not self.hub.config.password_login:
            password = ""
        if password and len(password) < 12:
            return self.people_error(user, session, 400, "The password needs 12 characters or more.")
        with db.lock:
            if db.user_by_name(username):
                return self.people_error(user, session, 400, "Someone already has that user name.")
            new_id = db.add_user(username, clean_name(data.get("display_name")), pw_hash=auth.hash_password(password) if password else None)
        self.hub.log("people: a person was added")
        self.note("person_added", "%s added %s." % (self.who(user), self.who(new_id)), user["id"], new_id)
        return self.redirect("/users/%d?s=kindles" % db.user_by_name(username)["id"])

    def person_action(self, user, session, person_id, action, data):
        db = self.hub.db
        person = db.user(person_id)
        if not person or db.is_guest(person_id):
            return self.people_error(user, session, 404, "There's no such person.")
        def refuse(text):
            return self.people_error(user, session, 400, text, person_id)
        if action == "rename":
            name = clean_name(data.get("display_name"))
            if name:
                before = self.who(person)
                db.update_user(person_id, display_name=name)
                self.note("person_renamed", "%s renamed %s to %s." % (self.who(user), before, name), user["id"], person_id)
        elif action == "password":
            password = data.get("password") or ""
            if not self.hub.config.password_login:
                return refuse("Password sign-in is turned off.")
            if len(password) < 12:
                return refuse("The password needs 12 characters or more.")
            db.update_user(person_id, pw_hash=auth.hash_password(password))
            if person_id != user["id"]:
                db.end_sessions_of(person_id)  # (signed in with the old one: out)
            self.note("password", "%s set %s password." % (self.who(user), "their own" if person_id == user["id"] else self.who(person) + "'s"), user["id"], person_id)
        elif person_id == user["id"]:
            return refuse("That can't be done to your own account: ask another manager.")
        elif action == "role":
            manager = data.get("manager") == "1"
            db.update_user(person_id, is_admin=1 if manager else 0)
            self.note("role", "%s made %s %s." % (self.who(user), self.who(person), "a manager" if manager else "a member"), user["id"], person_id)
        elif action == "remove":
            self.note("person_removed", "%s removed %s, with their Kindles." % (self.who(user), self.who(person)), user["id"], person_id)
            db.remove_user(person_id)
            self.hub.backups.forget_person(person_id)
            self.hub.paper.forget(person_id)
            self.hub.log("people: a person was removed, with their devices")
            return self.redirect("/")
        return self.redirect("/users/%d?s=account" % person_id)

    # ------------------------------------------------------------ daily paper
    def paper_of(self, person_id):
        """A person's paper as the hub has it (nothing kept yet: off, GZreader's own feeds as they come), and its rev."""
        text, rev = self.hub.db.paper(person_id)
        try:
            state = paper.clean(json.loads(text)) if text else None
        except ValueError:
            state = None
        return state or paper.empty(), rev

    def dailypaper_portal(self, path, get, user, session):
        """The paper made on the hub, on the hub's pages: Customization → Daily paper (managers), and previews: the
        household's (managers), a person's (managers; a member their own)."""
        config, P = self.hub.config, self.hub.paper
        if path.startswith("/paper/pictures/"):
            data, kind = P.picture_file(path.rsplit("/", 1)[1])
            if not data:
                return self.reply(404, b"", "text/plain")
            return self.reply(200, data, "image/" + ("jpeg" if kind == "jpg" else kind), cache="private, max-age=86400")
        match = re.fullmatch(r"/paper/(\d+)/preview", path)
        if match:
            person = self.hub.db.user(int(match.group(1)))
            if not person or not (user["is_admin"] or person["id"] == user["id"]):
                return self.reply(404, pages.message(config, "Not found", "There's no such person.", user, session["csrf"]))
            # (their own feeds as their Kindle last sent them, with the household's sources and feeds: P.with_household)
            edition, why, making = P.preview("person:%d" % person["id"], [], {"ai": True},
                                             restart=self.query.get("again") == "1", user_id=person["id"])
            mine = person["id"] == user["id"]
            title = "Your paper" if mine else "%s's paper" % pages.person_name(person)
            return self.reply(200, pages.paper_preview_page(config, user, session["csrf"], title, "%s/users/%d?s=paper" % (config.prefix, person["id"]),
                                                            "Back to the daily paper's settings", edition, making, why, "users",
                                                            "%s/paper/%d/preview?again=1" % (config.prefix, person["id"])), pictures=True)
        if not user["is_admin"]:
            return self.reply(404, pages.message(config, "Not found", "There's nothing at this address.", user, session["csrf"]))
        from . import papereditor
        if get and path in papereditor.ASSETS:
            name, mime = papereditor.ASSETS[path]
            with open(os.path.join(os.path.dirname(__file__), "static", name), "rb") as asset:
                return self.reply(200, asset.read(), mime)
        if path == "/dailypaper/preview" and get:
            edition, why, making = P.preview("household", [], {"ai": True}, restart=self.query.get("again") == "1")
            return self.reply(200, pages.paper_preview_page(config, user, session["csrf"], "The household's paper", config.prefix + "/dailypaper",
                                                            "Back to Daily paper", edition, making, why, "dailypaper",
                                                            config.prefix + "/dailypaper/preview?again=1"), pictures=True)
        if path in ("/dailypaper/settings", "/dailypaper/preview", "/dailypaper/prompts") and not get:
            data = self.form()
            if data is None or not secrets.compare_digest(data.get("csrf", ""), session["csrf"]):
                return self.reply(403, pages.message(config, "Not done", "The form was out of date. Go back and try again.", user, session["csrf"]))

            def num(key):
                v = (data.get(key) or "").strip()
                return int(v) if v.isdigit() else None
            # (a form with the switches: Sources and each feed of the household's own on or off; one from a page before
            # them leaves the sources as they were and its feeds on)
            switches = data.get("switches") == "1"
            feeds, bad = [], 0
            for i in range(30):
                url = (data.get("f_url_%d" % i) or "").strip()
                if not url:
                    continue
                url = url if re.match(r"^https?://", url) else "https://" + url
                one = dailypaper.clean_feeds([{"url": url, "name": (data.get("f_name_%d" % i) or "").strip() or None,
                                               "topic": (data.get("f_topic_%d" % i) or "").strip() or None}])
                if one:
                    one[0]["on"] = data.get("f_on_%d" % i) == "1" or not switches
                    feeds += one
                else:
                    bad += 1
            sources = {fid: data.get("src_" + fid) == "1" for fid, _t, _n, _s, _o in paper.DEFAULT_FEEDS} if switches else P.settings()["sources"]
            # (the sections its AI writes: a row each; a form from a page before them leaves them as they were)
            ai_sections = [{"name": data.get("a_name_%d" % i) or "", "prompt": data.get("a_prompt_%d" % i) or "", "on": data.get("a_on_%d" % i) == "1"}
                           for i in range(12) if (data.get("a_name_%d" % i) or "").strip()] if switches else P.settings()["ai_sections"]
            draft = dailypaper.clean_settings({
                    "on": data.get("on") == "1", "ahead": data.get("ahead") == "1", "hour": num("hour"), "full": data.get("full") == "1",
                    "per_feed": num("per_feed"), "per_section": num("per_section"), "feeds": feeds, "sources": sources, "ai_sections": ai_sections,
                    # (the order and choice of stories, and what the hub's AI is asked: dailypaper.clean_settings keeps them to known shapes)
                    "order": data.get("order"), "lead_words": data.get("lead_words") or "", "lead_household": data.get("lead_household") == "1",
                    "leave_out": data.get("leave_out") or "", "fresh_hours": num("fresh_hours"), "ai_good": data.get("ai_good") == "1",
                    "ai_pick": data.get("ai_pick") == "1",
                    "editor_notes": data.get("editor_notes") or "", "summary_length": data.get("summary_length"),
                    "summary_style": data.get("summary_style"), "summary_notes": data.get("summary_notes") or ""})
            if path == "/dailypaper/prompts":
                return self.json(200, papereditor.prompts(draft))
            if path == "/dailypaper/preview":
                if bad or not draft["on"]:
                    return self.json(400, {"error": "Check your feed addresses and turn on hub delivery to preview."})
                edition, why, making = P.preview("draft:%d" % user["id"], [], {"ai": True}, draft=draft)
                return self.json(200, papereditor.preview(edition, why, making))
            P.save(draft)
            if data.get("paper_model_form") == "1":
                # (the model the hub's AI writes the paper with: AI → Settings' own, shown on this page too)
                a = self.hub.ai.settings()
                if a["paper_model"] != self.chosen_model(data, "paper_model"):
                    a["paper_model"] = self.chosen_model(data, "paper_model")
                    self.hub.ai.save(a)
                    self.note("ai_settings", "%s set the daily paper's AI model (%s)." % (self.who(user), a["paper_model"] or "the hub's own"), user["id"])
            s = P.settings()
            self.note("paper_hub", "%s changed the household's daily paper (made on the hub %s, %d of GZreader's feeds, %d feed%s of its own)."
                      % (self.who(user), "on" if s["on"] else "off", sum(1 for on in s["sources"].values() if on), len(s["feeds"]),
                         "" if len(s["feeds"]) == 1 else "s"), user["id"])
            return self.dailypaper_page(user, session, notice="Saved. Kindles take it with their next paper.",
                                        error="%d address%s wasn't one: left out." % (bad, "" if bad == 1 else "es") if bad else None)
        if path == "/dailypaper/ai-write" and not get:
            # (Write it now: one of the AI's sections written for today, now, through the hub's AI, counted under "The hub")
            data = self.form()
            if data is None or not secrets.compare_digest(data.get("csrf", ""), session["csrf"]):
                return self.reply(403, pages.message(config, "Not done", "The form was out of date. Go back and try again.", user, session["csrf"]))
            n = int(data["n"]) if (data.get("n") or "").isdigit() else -1
            pieces, why = P.write_now(n, {"user_id": user["id"], "device_id": None}, P.today(user["id"]))
            s = P.settings()
            name = s["ai_sections"][n]["name"] if 0 <= n < len(s["ai_sections"]) else "?"
            if pieces:
                self.note("paper_hub", "%s had the hub's AI write today's %s." % (self.who(user), name), user["id"])
                return self.dailypaper_page(user, session, notice="Written: %s, %d piece%s." % (name, len(pieces), "" if len(pieces) == 1 else "s"))
            return self.dailypaper_page(user, session, error={"ai off": "The hub's AI for the paper is off (AI → Settings).",
                                                              "none": "There's no such section."}.get(why, "The hub's AI didn't write it. Try again in a while."))
        if path == "/dailypaper" and get:
            return self.dailypaper_page(user, session)
        return self.reply(404, pages.message(config, "Not found", "There's nothing at this address.", user, session["csrf"]))

    def dailypaper_page(self, user, session, notice=None, error=None):
        P, now = self.hub.paper, time.time()
        readers = 0
        for name in os.listdir(os.path.join(P.dir, "feeds")):
            if re.fullmatch(r"\d+\.json", name) and now - P.kept(int(name[:-5])).get("read", 0) <= dailypaper.WARM_READERS:
                readers += 1
        g = self.hub.ai
        ai = g.paper() if g.ready() else None
        s, day = P.settings(), P.today(user["id"])
        # (each AI section as written for today: only looked up, nothing asked)
        written = [(n, a, P.ai_section(a, day, None)) for n, a in enumerate(s["ai_sections"])]
        # (the model it writes the paper with, picked from the service's list as on AI → Settings)
        a = g.settings()
        kept = g.models(a) if ai else None
        models = {"listed": kept["models"] if kept else None, "priced": a["prices"], "chosen": a["paper_model"], "hub": g.model(a)} if ai else None
        from . import papereditor
        return self.reply(200, papereditor.page(self.hub.config, user, session["csrf"], s, ai, readers, notice, error,
                                                written, dailypaper.date_text(day), models), policy=papereditor.POLICY)

    def paper_action(self, user, session, person_id, action, data):
        db = self.hub.db
        person = db.user(person_id)
        if not person or not (user["is_admin"] or person_id == user["id"]) or action != "save":
            return self.reply(404, pages.message(self.hub.config, "Not found", "There's no such person.", user, session["csrf"]))
        with db.lock:
            state, _rev = self.paper_of(person_id)
            state["enabled"] = data.get("enabled") == "1"
            for feed_id, _topic, _name, _site, _off in paper.DEFAULT_FEEDS:
                state["defaults"][feed_id] = data.get("d_" + feed_id) == "1"
            if data.get("sections_form") == "1":
                # (the sections listed on the page, each on or off; one the page didn't list stays as it was)
                off = paper.sections_off(state)
                for i in range(60):
                    name = (data.get("sec_name_%d" % i) or "").strip()
                    if not name:
                        continue
                    if data.get("sec_on_%d" % i) == "1":
                        off.discard(name)
                    else:
                        off.add(name)
                state["sections"] = {name: False for name in off}
            db.set_paper(person_id, json.dumps(paper.clean(state), sort_keys=True))
        self.hub.log("paper: a person's daily paper was changed at the hub")
        self.note("paper", "%s changed %s daily paper." % (self.who(user), "their" if person_id == user["id"] else self.who(person) + "'s"), user["id"], person_id)
        return self.users(user, session, person_id, "paper", notice="Saved. %s's Kindles take it at their next check-in." % pages.person_name(person))

    def state_checkin(self, dev, data):
        """What a person's devices keep the same between them: the answer's `state`, or None.

        A device sends `state: { <key>: { rev, value? } }`: for each
        document the hub's rev it last had, and the document itself when it
        changed there (or it never had the hub's). The hub takes a document
        only on top of the rev the device names (or when it has none): two
        devices that both changed it can't overwrite each other unseen. The
        second one gets the hub's back, marked `conflict`, puts the two
        together and sends the result at its next check-in. The hub never
        looks inside a document.
        """
        sent = data.get("state")
        if not isinstance(sent, dict):
            return None
        db, me, answer = self.hub.db, dev["user_id"], {}
        with db.lock:
            have = set(db.state_keys(me))
            for key, entry in sent.items():
                if not (isinstance(key, str) and STATE_KEY.fullmatch(key) and isinstance(entry, dict)) or len(answer) >= STATE_KEYS:
                    continue
                text, rev = db.state(me, key)
                theirs = entry.get("rev") if isinstance(entry.get("rev"), int) and not isinstance(entry.get("rev"), bool) else 0
                value = entry.get("value")
                packed = None
                if isinstance(value, dict):
                    packed = json.dumps(value, separators=(",", ":"), sort_keys=True)
                    if len(packed.encode()) > STATE_LIMIT or (key not in have and len(have) >= STATE_KEYS):
                        answer[key] = {"rev": rev, "refused": True}
                        continue
                if packed is not None and (rev == 0 or theirs == rev):
                    answer[key] = {"rev": db.set_state(me, key, packed)}
                    have.add(key)
                elif packed is not None:
                    answer[key] = {"rev": rev, "value": json.loads(text), "conflict": True}
                elif rev and theirs != rev:
                    answer[key] = {"rev": rev, "value": json.loads(text)}
                else:
                    answer[key] = {"rev": rev}
        return answer

    def paper_checkin(self, dev, data, changed):
        """The daily paper's part of a check-in: what the answer carries, or None.

        A device sends `paper: { rev, feeds_rev, key, state?, feeds?, count? }`.
        The plain part (`state`) is taken when the device says it changed
        there ("paper" in `changed`) or the hub has none for this person;
        otherwise the hub's goes back when the device's `rev` is another.
        The person's own feeds (`feeds`: sealed under their vault key, which
        the hub can't open) go the same way under "paper_feeds" and
        `feeds_rev`, and only to and from a device that holds the key.
        """
        sent = data.get("paper")
        if not isinstance(sent, dict):
            return None  # (a GZreader from before this)
        db = self.hub.db
        with db.lock:
            answer = {}
            _text, rev = db.paper(dev["user_id"])
            state = paper.clean(sent.get("state")) if "state" in sent else None
            if state is not None and ("paper" in changed or rev == 0):
                # (the sections a person turned off are set only here, on their page: a device's state keeps them)
                state.pop("sections", None)
                off = paper.sections_off(self.paper_of(dev["user_id"])[0])
                if off:
                    state["sections"] = {name: False for name in sorted(off)}
                    answer["state"] = state  # (back with them, for a device that hadn't had them yet)
                rev = db.set_paper(dev["user_id"], json.dumps(state, sort_keys=True))
            elif rev and sent.get("rev") != rev:
                answer["state"] = self.paper_of(dev["user_id"])[0]
            answer["rev"] = rev
            holder = db.device_key(dev["id"])
            has_key = bool(holder and holder["wrapped"])
            sealed, _count, feeds_rev = db.paper_feeds(dev["user_id"])
            theirs = sent.get("feeds")
            count = sent.get("count") if isinstance(sent.get("count"), int) and not isinstance(sent.get("count"), bool) else 0
            if has_key and is_hex(theirs, 29, paper.SEALED_LIMIT) and ("paper_feeds" in changed or feeds_rev == 0):
                feeds_rev = db.set_paper_feeds(dev["user_id"], theirs, max(0, min(count, paper.MAX_FEEDS)))
            elif has_key and sent.get("key") is True and feeds_rev and sent.get("feeds_rev") != feeds_rev:
                answer["feeds"] = sealed
            answer["feeds_rev"] = feeds_rev
            # Ignore readable lists in older Kindles' check-ins; sealed sync above still works.
            settings = self.hub.paper.settings()
            answer["edition"] = settings["on"]
            if settings["on"]:
                # The Kindle needs just these two limits, never the household feed URLs.
                answer["controls"] = {"order": settings["order"], "full": settings["full"]}
            return answer

    def backup_delete(self, user, session, backup_id):
        b = self.hub.backups
        row = b.get(backup_id)
        if not row or not (user["is_admin"] or row["user_id"] == user["id"]):
            return self.reply(404, pages.message(self.hub.config, "Not found", "There's no such backup.", user, session["csrf"]))
        b.remove(backup_id)
        self.note("backup_deleted", "%s deleted a backup of \"%s\" from %s." % (self.who(user), row["device_name"], pages.stamp(row["made_at"])), user["id"], row["user_id"])
        return self.redirect("/users/%d?s=kindles" % row["user_id"])

    def device_action(self, user, session, device_id, action, data):
        db = self.hub.db
        dev = db.device(device_id)
        if not dev or not (user["is_admin"] or dev["user_id"] == user["id"]):
            return self.reply(404, pages.message(self.hub.config, "Not found", "There's no such device.", user, session["csrf"]))
        if action == "rename":
            name = clean_name(data.get("name"))
            if name and name != dev["name"]:
                db.update_device(device_id, name=name)
                self.note("device_renamed", "%s renamed the Kindle \"%s\" to \"%s\"." % (self.who(user), dev["name"], name), user["id"], dev["user_id"], device_id)
        elif action == "auto-update":
            on = data.get("on") == "1"
            db.update_device(device_id, auto_update=1 if on else 0)
            self.note("device_auto_update", "%s turned automatic updates %s on \"%s\"." % (self.who(user), "on" if on else "off", dev["name"]), user["id"], dev["user_id"], device_id)
        elif action == "backup-every" and data.get("every") in BACKUP_EVERY:
            db.update_device(device_id, backup_every=data["every"])
            self.note("backup_every", "%s set backups of \"%s\" to %s." % (self.who(user), dev["name"], BACKUP_EVERY[data["every"]].lower()), user["id"], dev["user_id"], device_id)
        elif action == "do" and data.get("action") in ACTIONS:
            _id, new = db.ask_action(device_id, data["action"], user["id"])
            if new:
                self.note("action_asked", "%s asked the Kindle \"%s\" to %s." % (self.who(user), dev["name"], ACTIONS[data["action"]][1]), user["id"], dev["user_id"], device_id)
            return self.users(user, session, dev["user_id"], "kindles",
                              notice="\"%s\" will %s at its next check-in (when its Wi-Fi next comes on)." % (dev["name"], ACTIONS[data["action"]][1]))
        elif action == "cancel" and data.get("id", "").isdigit():
            if db.cancel_action(device_id, int(data["id"])):
                self.note("action_cancelled", "%s took back an action for the Kindle \"%s\"." % (self.who(user), dev["name"]), user["id"], dev["user_id"], device_id)
        elif action == "remove":
            self.note("device_removed", "%s removed the Kindle \"%s\" (%s's)." % (self.who(user), dev["name"], self.who(dev["user_id"])), user["id"], dev["user_id"], device_id)
            db.remove_device(device_id)
        elif action == "move" and user["is_admin"] and data.get("person", "").isdigit() and db.user(int(data["person"])):
            db.move_device(device_id, int(data["person"]))
            self.note("device_moved", "%s moved the Kindle \"%s\" from %s to %s." % (self.who(user), dev["name"], self.who(dev["user_id"]), self.who(int(data["person"]))),
                      user["id"], int(data["person"]), device_id)
            return self.redirect("/users/%d?s=kindles" % int(data["person"]))
        return self.redirect("/users/%d?s=kindles" % dev["user_id"])

    # ------------------------------------------------------------ a person connecting a service themselves
    def connect_offer(self, user, session):
        """POST /connect (the person's own page's script, static/connect.js): a sign-in a person typed, sealed in their
        browser for each of their Kindles' own keys (the hub can't open it), handed to each Kindle as a "connect"
        action. The Kindle connects with it and, when it holds the person's vault key, puts it in the vault."""
        db = self.hub.db
        data = self.body_json()
        if data is None or not secrets.compare_digest(self.headers.get("X-CSRF-Token") or "", session["csrf"]):
            return self.json(403, {"error": "out_of_date"})
        service, offers = data.get("service"), data.get("offers")
        # (a sign-in, or a feed for the person's own daily paper: pages.PAPER_FEED)
        if (service not in pages.CONNECT_FIELDS and service != pages.PAPER_FEED) or not isinstance(offers, list) or not 0 < len(offers) <= 20:
            return self.json(400, {"error": "bad_request"})
        sent = []
        for offer in offers:
            dev = db.device(offer.get("device")) if isinstance(offer, dict) and isinstance(offer.get("device"), int) and not isinstance(offer.get("device"), bool) else None
            key = db.device_key(dev["id"]) if dev else None
            # (only to one's own Kindles, sealed for the key the hub holds for each)
            if not dev or dev["user_id"] != user["id"] or not key or not is_pubkey(key["pubkey"]) or offer.get("pub") != key["pubkey"] \
                    or not is_pubkey(offer.get("epk")) or not is_hex(offer.get("sealed"), 30, 8192):
                return self.json(400, {"error": "bad_request"})
            db.ask_connect(dev["id"], {"service": service, "epk": offer["epk"], "sealed": offer["sealed"]}, user["id"])
            sent.append(dev["name"])
        self.hub.log("connect: a sign-in was sealed for a person's devices (%s)" % service)
        what = "a feed for their daily paper" if service == pages.PAPER_FEED else "a sign-in for %s" % pages.CONNECT_FIELDS[service][0]
        self.note("connect_sent", "%s sent %s to %s." % (self.who(user), what, ", ".join('"%s"' % n for n in sent)), user["id"], user["id"])
        return self.json(200, {"sent": sent})

    # ------------------------------------------------------------ the vault (managers, from the Users page's script)
    def credentials(self, path, get, user, session):
        config, db = self.hub.config, self.hub.db
        if not user["is_admin"]:
            return self.reply(404, pages.message(config, "Not found", "There's nothing at this address.", user, session["csrf"]))
        if get:
            if path == "/static/vault.js":
                with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "vault.js"), "rb") as handle:
                    return self.reply(200, handle.read(), "text/javascript; charset=utf-8")
            if path == "/credentials/data":
                return self.json(200, self.vault_state(user))
            return self.json(404, {"error": "not_found"})
        data = self.body_json()
        if data is None or not secrets.compare_digest(self.headers.get("X-CSRF-Token") or "", session["csrf"]):
            return self.json(403, {"error": "out_of_date"})
        if path == "/credentials/start":
            if not (is_hex(data.get("salt"), 16) and isinstance(data.get("iterations"), int) and not isinstance(data.get("iterations"), bool)
                    and 100000 <= data["iterations"] <= 10000000 and is_hex(data.get("proof"), 29, 200)):
                return self.json(400, {"error": "bad_request"})
            if not db.start_vault(data["salt"], data["iterations"], data["proof"]):
                return self.json(409, {"error": "already_started"})
            self.hub.log("vault: started")
            self.note("vault_started", "%s set up the padlock (the vault's passphrase)." % self.who(user), user["id"])
            return self.json(200, {})
        if not db.vault():
            return self.json(409, {"error": "not_started"})
        if path.startswith("/credentials/passkey"):
            return self.vault_passkey(path, data, user)
        person = db.user(data["person"]) if isinstance(data.get("person"), int) and not isinstance(data.get("person"), bool) else None
        if path == "/credentials/person-key":
            if not person or not is_hex(data.get("wrapped"), 60):
                return self.json(400, {"error": "bad_request"})
            if not db.set_person_key(person["id"], data["wrapped"]):
                return self.json(409, {"error": "has_key"})
            self.note("person_key", "%s made %s vault key." % (self.who(user), "their own" if person["id"] == user["id"] else self.who(person) + "'s"), user["id"], person["id"])
            return self.json(200, {})
        if path == "/credentials/device-key":
            dev = db.device(data["device"]) if isinstance(data.get("device"), int) and not isinstance(data.get("device"), bool) else None
            if not dev or not is_pubkey(data.get("pubkey")) or not is_pubkey(data.get("epk")) or not is_hex(data.get("wrapped"), 60):
                return self.json(400, {"error": "bad_request"})
            # (sealed for the public key the browser saw: refused if the device has sent another since)
            if not db.hand_device_key(dev["id"], data["pubkey"], data["epk"], data["wrapped"]):
                return self.json(409, {"error": "key_changed"})
            self.note("key_handed", "%s handed %s key to the Kindle \"%s\" (key %s)." % (self.who(user), "their" if dev["user_id"] == user["id"] else self.who(dev["user_id"]) + "'s",
                                                                                         dev["name"], fingerprint(data["pubkey"])),
                      user["id"], dev["user_id"], dev["id"])
            return self.json(200, {})
        if path == "/credentials/item":
            label = clean_name(data.get("label"))
            if not person or data.get("service") not in VAULT_SERVICES or not is_hex(data.get("sealed"), 30, 8192) or not db.person_key(person["id"]):
                return self.json(400, {"error": "bad_request"})
            with db.lock:
                # (one library at a time: saving one kind of Books takes the other away)
                for other in ONE_OF.get(data["service"], ()):
                    db.remove_vault_item(person["id"], other)
                rev = db.put_vault_item(person["id"], data["service"], label, data["sealed"])
            self.hub.log("vault: a sign-in was saved (%s)" % data["service"])
            self.note("signin_saved", "%s saved %s sign-in for %s." % (self.who(user), "their" if person["id"] == user["id"] else self.who(person) + "'s", SERVICE_NAMES.get(data["service"], data["service"])),
                      user["id"], person["id"])
            return self.json(200, {"rev": rev})
        if path == "/credentials/house":
            # the household key, sealed in this page for each person under their own key ({person, sealed} each): kept as
            # their vault item "house", which their Kindles open the Wi-Fi networks every Kindle of the hub shares with
            items = data.get("items")
            if not isinstance(items, list) or not 1 <= len(items) <= 500:
                return self.json(400, {"error": "bad_request"})
            people = []
            for entry in items:
                who = entry.get("person") if isinstance(entry, dict) else None
                someone = db.user(who) if isinstance(who, int) and not isinstance(who, bool) else None
                if not someone or not db.person_key(someone["id"]) or not is_hex(entry.get("sealed"), 30, 8192):
                    return self.json(400, {"error": "bad_request"})
                people.append((someone, entry["sealed"]))
            with db.lock:
                for someone, sealed in people:
                    db.put_vault_item(someone["id"], "house", "Household key", sealed)
            self.hub.log("vault: the household key was sealed for %d %s" % (len(people), "person" if len(people) == 1 else "people"))
            self.note("person_key", "%s sealed the household key for %s: their Kindles can open the Wi-Fi networks the hub's Kindles share."
                      % (self.who(user), ", ".join(self.who(someone) for someone, _sealed in people)), user["id"])
            return self.json(200, {})
        if path == "/credentials/shared":
            # what every device shares, changed on this page (the Wi-Fi networks): sealed here with the household key;
            # `base` is the rev it was opened at (409 changed: a Kindle sent its own meanwhile)
            base = data.get("base")
            if data.get("service") not in SHARED or not is_hex(data.get("sealed"), 30, 8192) or not isinstance(base, int) or isinstance(base, bool):
                return self.json(400, {"error": "bad_request"})
            rev = db.put_shared_item(data["service"], clean_name(data.get("label")), data["sealed"], base)
            if rev is None:
                return self.json(409, {"error": "changed"})
            self.hub.log("vault: the shared list (%s) was changed at the hub" % data["service"])
            self.note("signin_saved", "%s changed the Wi-Fi networks every Kindle of the hub shares." % self.who(user), user["id"])
            return self.json(200, {"rev": rev})
        if path == "/credentials/paper":
            # a person's own daily paper feeds, sealed in the browser under their vault key
            count = data.get("count") if isinstance(data.get("count"), int) and not isinstance(data.get("count"), bool) else -1
            if not person or not is_hex(data.get("sealed"), 29, paper.SEALED_LIMIT) or not 0 <= count <= paper.MAX_FEEDS or not db.person_key(person["id"]):
                return self.json(400, {"error": "bad_request"})
            rev = db.set_paper_feeds(person["id"], data["sealed"], count)
            self.hub.log("paper: a person's own feeds were changed at the hub")
            self.note("paper_feeds", "%s changed %s own daily paper feeds." % (self.who(user), "their" if person["id"] == user["id"] else self.who(person) + "'s"), user["id"], person["id"])
            return self.json(200, {"rev": rev})
        if path == "/credentials/person-rekey":
            # a new key for a person: everything of theirs sealed again under it, and their devices' copies of the old dropped
            items = data.get("items")
            feeds = data.get("feeds")
            if (not person or not is_hex(data.get("wrapped"), 60) or not isinstance(items, dict)
                    or not all(service in VAULT_SERVICES and is_hex(sealed, 30, 8192) for service, sealed in items.items())
                    or not (feeds is None or is_hex(feeds, 29, paper.SEALED_LIMIT))):
                return self.json(400, {"error": "bad_request"})
            if not db.rekey_person(person["id"], data["wrapped"], items, feeds):
                return self.json(409, {"error": "changed"})
            self.hub.log("vault: a person was given a new key; their devices are handed it again")
            self.note("person_rekey", "%s gave %s a new vault key; their Kindles are handed it again." % (self.who(user), self.who(person)), user["id"], person["id"])
            return self.json(200, {})
        if path == "/credentials/item/remove":
            if not person or data.get("service") not in VAULT_SERVICES:
                return self.json(400, {"error": "bad_request"})
            db.remove_vault_item(person["id"], data["service"])
            self.note("signin_removed", "%s removed %s sign-in for %s." % (self.who(user), "their" if person["id"] == user["id"] else self.who(person) + "'s", SERVICE_NAMES.get(data["service"], data["service"])),
                      user["id"], person["id"])
            return self.json(200, {})
        return self.json(404, {"error": "not_found"})

    # ------------------------------------------------------------ whose packs (the Customization tab's pages)
    @staticmethod
    def pack_scope(user):
        """Whose packs `user`'s Customization pages show and change (stickers.scope_where): a manager's every pack, a
        member's own."""
        return None if user["is_admin"] else (user["id"], False)

    def pack_state(self, library, user, **more):
        """A library as `user`'s page shows it; a manager's with the people a pack can be made the own of."""
        out = library.state(self.pack_scope(user))
        out["me"] = {"id": user["id"], "manager": bool(user["is_admin"])}
        if user["is_admin"]:
            out["people"] = [{"id": one["id"], "name": pages.person_name(one)} for one in self.hub.db.people()]
        out.update(more)
        return out

    def pack_owner(self, user, value):
        """Whom a manager makes a pack the own of: a person of the household's id, or None (the household's). Raises Refused."""
        if not user["is_admin"]:
            raise stickers.Refused("Only a manager can say whose a pack is.")
        if value is None:
            return None
        person = self.hub.db.user(value) if type(value) is int else None
        if not person or self.hub.db.is_guest(person["id"]):
            raise stickers.Refused("There's no such person.")
        return person["id"]

    # ------------------------------------------------------------ stickers (from the Stickers page's script: a manager's every pack, a member's own)
    def stickers_portal(self, path, get, user, session):
        """The Stickers page and what its script asks for (gzhub/stickers.py). Every change answers with the library as it is now."""
        config, library = self.hub.config, self.hub.stickers
        scope = self.pack_scope(user)
        if get:
            if path == "/stickers":
                return self.reply(200, pages.stickers_page(config, user, session["csrf"]), scripted=True, pictures=True)
            if path in ("/static/stickers.js", "/static/subpacks.js", "/static/inline.js", "/static/packfile.js"):
                with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", path.rsplit("/", 1)[1]), "rb") as handle:
                    return self.reply(200, handle.read(), "text/javascript; charset=utf-8")
            if path == "/stickers/data":
                return self.json(200, self.pack_state(library, user))
            match = re.fullmatch(r"/stickers/file/([0-9a-f]{16}\.(?:svg|png))", path)
            # (a member: their own, and the household's their Kindles have anyway)
            found = library.file(match.group(1), None if scope is None else (user["id"], True)) if match else None
            if found:
                # (named by what's in it: it never changes. The reply's policy lets nothing inside an SVG run or load.)
                return self.reply(200, found[0], found[1], cache="private, max-age=31536000, immutable")
            return self.json(404, {"error": "not_found"})
        upload = path == "/stickers/upload"
        if upload:
            # A file somewhat too big is read and thrown away, so the browser gets the answer that says so
            # (an answer sent while it is still uploading is lost to it). Far too big: the connection is closed.
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                length = 0
            if MAX_BODY < length <= 16 * MAX_BODY:
                while length > 0:
                    chunk = self.rfile.read(min(65536, length))
                    if not chunk:
                        break
                    length -= len(chunk)
                data = None
            else:
                data = self.read_body()
        else:
            data = self.body_json()
        if not secrets.compare_digest(self.headers.get("X-CSRF-Token") or "", session["csrf"]):
            return self.json(403, {"error": "out_of_date"})
        if data is None:
            return self.json(413 if upload else 400, {"error": "refused", "why": "That file is too big for a sticker (1 MB at most)."} if upload else {"error": "bad_request"})

        def number(value):
            return value if isinstance(value, int) and not isinstance(value, bool) else (int(value) if isinstance(value, str) and value.isdigit() else None)

        def theirs(pack_id):
            # (a pack this page may change, for what's done to its sub-packs)
            if not library.pack(pack_id, scope):
                raise stickers.Refused("That pack is gone.")
            return pack_id

        try:
            if upload:
                name = stickers.clean(self.query.get("name")) or stickers.name_from_file(self.query.get("file"))
                library.add_sticker(number(self.query.get("pack")), name, data, scope)
                self.hub.log("stickers: a sticker was added")
            elif path == "/stickers/pack/add":
                made = library.add_pack(data.get("name"), owner=None if scope is None else user["id"])
                self.hub.log("stickers: a pack was made" + ("" if scope is None else " (a person's own)"))
                return self.json(200, self.pack_state(library, user, made=made))
            elif path == "/stickers/pack/rename":
                library.rename_pack(number(data.get("pack")), data.get("name"), scope)
            elif path == "/stickers/pack/remove":
                library.remove_pack(number(data.get("pack")), scope)
                self.hub.log("stickers: a pack was removed")
            elif path == "/stickers/pack/owner":
                library.set_owner(number(data.get("pack")), self.pack_owner(user, data.get("owner")))
                self.hub.log("stickers: a pack was made %s" % ("the household's" if data.get("owner") is None else "a person's own"))
            elif path == "/stickers/pack/order":
                library.order_packs(data.get("packs"), scope)
            elif path == "/stickers/order":
                library.order_stickers(number(data.get("pack")), data.get("stickers"), scope)
            elif path == "/stickers/rename":
                library.rename_sticker(number(data.get("sticker")), data.get("name"), scope)
            elif path == "/stickers/remove":
                library.remove_sticker(number(data.get("sticker")), scope)
                self.hub.log("stickers: a sticker was removed")
            elif path == "/stickers/move":
                library.move_sticker(number(data.get("sticker")), number(data.get("pack")), number(data.get("group")), number(data.get("before")), scope)
            elif path == "/stickers/group/add":
                made = library.groups.add(theirs(number(data.get("pack"))), data.get("name"), number(data.get("parent")))
                return self.json(200, self.pack_state(library, user, made_group=made))
            elif path == "/stickers/group/rename":
                library.check_group(number(data.get("group")), scope)
                library.groups.rename(number(data.get("group")), data.get("name"))
            elif path == "/stickers/group/remove":
                library.check_group(number(data.get("group")), scope)
                library.groups.remove(number(data.get("group")))
            elif path == "/stickers/group/order":
                library.groups.order(theirs(number(data.get("pack"))), data.get("groups"))
            elif path == "/stickers/group/move":
                library.check_group(number(data.get("group")), scope)
                library.groups.move(number(data.get("group")), number(data.get("parent")), number(data.get("before")))
            elif path == "/stickers/restore" and scope is None:
                self.hub.log("stickers: GZreader's packs put back (%d)" % library.restore())
            else:
                return self.json(404, {"error": "not_found"})
        except stickers.Refused as err:
            return self.json(400, {"error": "refused", "why": str(err.args[0]) if err.args else "That can't be done."})
        return self.json(200, self.pack_state(library, user))

    # ------------------------------------------------------------ paper packs (managers, from the Papers page's script)
    # ------------------------------------------------------------ packs as a file (managers)
    def packs_portal(self, path, get, user, session):
        """Packs written out as a file and read back in (gzhub/packfile.py): GET /packs/export (everything; `?kind=` a
        kind's packs; `&pack=` one pack), POST /packs/import (the file as the body; `?replace=1` puts a pack in the
        place of the one with its slug)."""
        config = self.hub.config
        if not user["is_admin"]:
            return self.reply(404, pages.message(config, "Not found", "There's nothing at this address.", user, session["csrf"]))
        os.makedirs(config.data_dir, exist_ok=True)
        if get:
            if path != "/packs/export":
                return self.json(404, {"error": "not_found"})
            kind = self.query.get("kind") or None
            wanted = self.query.get("pack") or ""
            if wanted and (not kind or not wanted.isdigit()):
                return self.json(400, {"error": "refused", "why": "That pack is gone."})
            # (written beside the database, not in memory: every pack together can be hundreds of megabytes)
            with tempfile.TemporaryFile(dir=config.data_dir) as out:
                try:
                    count, name = packfile.export(self.hub, out, kind, int(wanted) if wanted else None)
                except stickers.Refused as err:
                    return self.json(400, {"error": "refused", "why": str(err.args[0])})
                length = out.tell()
                out.seek(0)
                self.note("packs_exported", "%s exported %s as a file." % (self.who(user), "a pack" if wanted else "%d packs" % count), user["id"])
                return self.reply_file(out, length, "application/zip", name)
        if path != "/packs/import":
            return self.json(404, {"error": "not_found"})
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length <= 0 or length > packfile.MAX_IMPORT:
            self.close_connection = True  # (not read)
            return self.json(413 if length > 0 else 400, {"error": "refused", "why": "A packs file can be 1 GB at most." if length > 0 else "Nothing arrived."})
        with tempfile.TemporaryFile(dir=config.data_dir) as kept:
            left = length
            while left > 0:
                chunk = self.rfile.read(min(1024 * 1024, left))
                if not chunk:
                    break
                kept.write(chunk)
                left -= len(chunk)
            if not secrets.compare_digest(self.headers.get("X-CSRF-Token") or "", session["csrf"]):
                return self.json(403, {"error": "out_of_date"})
            if left:
                return self.json(400, {"error": "refused", "why": "The file didn't arrive whole. Try again."})
            kept.seek(0)
            try:
                result = packfile.load(self.hub, kept, self.query.get("replace") == "1")
            except stickers.Refused as err:
                return self.json(400, {"error": "refused", "why": str(err.args[0])})
        self.note("packs_imported", "%s imported a packs file: %d packs, %d pictures." % (self.who(user), sum(result["packs"].values()), result["items"]), user["id"])
        return self.json(200, result)

    def reply_file(self, handle, length, ctype, name):
        """A file sent as a download, a piece at a time (the reply's headers as every answer's)."""
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(length))
        self.send_header("Content-Disposition", 'attachment; filename="%s"' % re.sub(r"[^A-Za-z0-9._-]", "-", name))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'none'; base-uri 'none'; frame-ancestors 'none'")
        self.end_headers()
        self.finish_log(200)
        if self.command != "HEAD":
            while True:
                chunk = handle.read(1024 * 1024)
                if not chunk:
                    break
                self.wfile.write(chunk)

    def pictures_portal(self, kind, path, get, user, session):
        """The Papers page and what its script asks for (gzhub/pictures.py). Every change answers with the library as it is now."""
        config, library = self.hub.config, getattr(self.hub, kind)
        base = "/" + kind
        scope = self.pack_scope(user)
        if get:
            if path == base:
                return self.reply(200, pages.pictures_page(config, user, session["csrf"], kind), scripted=True, pictures=True)
            if path == "/static/pictures.js":
                with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "pictures.js"), "rb") as handle:
                    return self.reply(200, handle.read(), "text/javascript; charset=utf-8")
            if path == base + "/data":
                return self.json(200, self.pack_state(library, user))
            match = re.fullmatch(re.escape(base) + r"/file/([0-9a-f]{16}\.(?:png|jpg))", path)
            # (a member: their own, and the household's their Kindles have anyway)
            found = library.file(match.group(1), None if scope is None else (user["id"], True)) if match else None
            if found:
                return self.reply(200, found[0], found[1], cache="private, max-age=31536000, immutable")
            return self.json(404, {"error": "not_found"})
        if not secrets.compare_digest(self.headers.get("X-CSRF-Token") or "", session["csrf"]):
            self.close_connection = True
            return self.json(403, {"error": "out_of_date"})
        book = kind == "papers" and path == "/papers/book"
        upload = book or path in (base + "/upload", base + "/tile")
        if book:
            self.body_limit = pictures.MAX_BOOK
            data = self.read_body()
            if data is None:
                return self.json(413, {"error": "refused", "why": pictures.BOOK_TOO_BIG})
            if data and len(data) != int(self.headers.get("Content-Length") or 0):
                return self.json(400, {"error": "refused", "why": "The PDF didn't arrive whole. Try again."})
        elif upload:
            # (as the Stickers page's uploads: a file somewhat too big is read and thrown away, so the browser gets the answer that says so)
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                length = 0
            if MAX_BODY < length <= 16 * MAX_BODY:
                while length > 0:
                    chunk = self.rfile.read(min(65536, length))
                    if not chunk:
                        break
                    length -= len(chunk)
                data = None
            else:
                data = self.read_body()
        else:
            data = self.body_json()
        if data is None:
            return self.json(413 if upload else 400, {"error": "refused", "why": library.what["why_big"]} if upload else {"error": "bad_request"})

        def number(value):
            return value if isinstance(value, int) and not isinstance(value, bool) else (int(value) if isinstance(value, str) and value.isdigit() else None)

        def theirs(pack_id):
            # (a pack this page may change, for what's done to its sub-packs)
            if not library.pack(pack_id, scope):
                raise pictures.Refused("That pack is gone.")
            return pack_id

        try:
            if book or path == base + "/upload":
                name = pictures.clean(self.query.get("name")) or pictures.name_from_file(self.query.get("file"))
                # (an ornament with its season: ?season=<from month>-<day>-<to month>-<day>)
                said = self.query.get("season")
                season = pictures.season_of([number(n) for n in said.split("-")] if said else None) if library.what.get("extras") else None
                made = library.add_picture(number(self.query.get("pack")), name, data, scope=scope, book=book,
                                           meta={"season": season, "when": pictures.season_words(season)} if season else None)
                self.hub.log("papers: a PDF book was added" if book else "%s: a picture was added" % kind)
                return self.json(200, self.pack_state(library, user, made=made))
            elif path == base + "/tile":
                library.set_tile(number(self.query.get("picture")), data, scope=scope)
            elif path == base + "/pack/add":
                made = library.add_pack(data.get("name"), owner=None if scope is None else user["id"])
                self.hub.log("%s: a pack was made%s" % (kind, "" if scope is None else " (a person's own)"))
                return self.json(200, self.pack_state(library, user, made=made))
            elif path == base + "/pack/rename":
                library.rename_pack(number(data.get("pack")), data.get("name"), scope)
            elif path == base + "/pack/remove":
                library.remove_pack(number(data.get("pack")), scope)
                self.hub.log("%s: a pack was removed" % kind)
            elif path == base + "/pack/owner":
                library.set_owner(number(data.get("pack")), self.pack_owner(user, data.get("owner")))
                self.hub.log("%s: a pack was made %s" % (kind, "the household's" if data.get("owner") is None else "a person's own"))
            elif path == base + "/pack/order":
                library.order_packs(data.get("packs"), scope)
            elif path == base + "/order":
                library.order_pictures(number(data.get("pack")), data.get("pictures"), scope)
            elif path == base + "/rename":
                library.rename_picture(number(data.get("picture")), data.get("name"), scope)
            elif kind == "papers" and path in ("/papers/tags", "/papers/pack/tags"):
                if "tags" not in data:
                    raise pictures.Refused("Choose how to tag new drawings.")
                pack = path == "/papers/pack/tags"
                library.set_tags(number(data.get("pack" if pack else "picture")), data["tags"], scope, pack=pack)
            elif path == base + "/season":
                # (an ornament's: [from month, day, to month, day], or null for all year)
                library.set_season(number(data.get("picture")), data.get("season"), scope)
            elif path == base + "/remove":
                library.remove_picture(number(data.get("picture")), scope)
                self.hub.log("%s: a picture was removed" % kind)
            elif path == base + "/move":
                library.move_picture(number(data.get("picture")), number(data.get("pack")), number(data.get("group")), number(data.get("before")), scope)
            elif path == base + "/group/add":
                made = library.groups.add(theirs(number(data.get("pack"))), data.get("name"), number(data.get("parent")))
                return self.json(200, self.pack_state(library, user, made_group=made))
            elif path == base + "/group/rename":
                library.check_group(number(data.get("group")), scope)
                library.groups.rename(number(data.get("group")), data.get("name"))
            elif path == base + "/group/remove":
                library.check_group(number(data.get("group")), scope)
                library.groups.remove(number(data.get("group")))
            elif path == base + "/group/order":
                library.groups.order(theirs(number(data.get("pack"))), data.get("groups"))
            elif path == base + "/group/move":
                library.check_group(number(data.get("group")), scope)
                library.groups.move(number(data.get("group")), number(data.get("parent")), number(data.get("before")))
            elif path == base + "/put-back":
                library.put_back(number(data.get("pack")), data.get("ref"), scope)
            elif path == base + "/restore" and scope is None:
                self.hub.log("%s: GZreader's packs put back (%d)" % (kind, library.restore()))
            else:
                return self.json(404, {"error": "not_found"})
        except pictures.Refused as err:
            return self.json(400, {"error": "refused", "why": str(err.args[0]) if err.args else "That can't be done."})
        return self.json(200, self.pack_state(library, user))

    # ------------------------------------------------------------ sleep and wallpaper (each person's own; a manager's for anyone)
    def sleepwall_portal(self, path, get, user, session):
        """Customization → Sleep and wallpaper (gzhub/sleepwall.py): the page, its data (`?person=`: whose, a manager's
        choice), a change (`POST /save {person, rev, home, sleep}`) and the person's own pack for uploads (`POST /pack
        {person}`: its id; the pictures go there through the Wallpapers page's /wallpapers/upload)."""
        from . import sleepwall
        config, db = self.hub.config, self.hub.db
        if get and path == "/static/sleepwall.js":
            with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "sleepwall.js"), "rb") as handle:
                return self.reply(200, handle.read(), "text/javascript; charset=utf-8")
        data = {} if get else self.body_json()
        if data is None:
            return self.json(400, {"error": "bad_request"})
        asked = self.query.get("person") if get else data.get("person")
        number = int(asked) if isinstance(asked, str) and asked.isdigit() else asked if type(asked) is int else None
        person = user if asked in (None, "") or number == user["id"] else (db.user(number) if user["is_admin"] and number is not None else None)
        if not person or db.is_guest(person["id"]):
            return self.reply(404, pages.message(config, "Not found", "There's no such person.", user, session["csrf"])) if get and path == "/sleep-and-wallpaper" \
                else self.json(404, {"error": "not_found"})

        def view():
            return dict(sleepwall.view(self.hub, person), person={"id": person["id"], "name": pages.person_name(person), "mine": person["id"] == user["id"]})

        if get:
            if path == "/sleep-and-wallpaper":
                people = db.people() if user["is_admin"] else [user]
                return self.reply(200, pages.sleepwall_page(config, user, session["csrf"], person, people), scripted=True, pictures=True)
            if path == "/sleep-and-wallpaper/data":
                return self.json(200, view())
            return self.json(404, {"error": "not_found"})
        if not secrets.compare_digest(self.headers.get("X-CSRF-Token") or "", session["csrf"]):
            return self.json(403, {"error": "out_of_date"})
        if path == "/sleep-and-wallpaper/pack":
            try:
                made = sleepwall.own_pack(self.hub.wallpapers, person["id"], make=True)
            except pictures.Refused as err:
                return self.json(400, {"error": "refused", "why": str(err.args[0])})
            return self.json(200, dict(view(), pack=made))
        if path != "/sleep-and-wallpaper/save":
            return self.json(404, {"error": "not_found"})
        home, sleep = sleepwall.clean_home(data.get("home")), sleepwall.clean_sleep(data.get("sleep"))
        # (only what this person's Kindles can have: a picture of a wallpaper pack of theirs or the household's; a Kindle's own
        # picture, or one chosen on it, only kept as it was)
        packs = {one["slug"]: one for one in self.hub.wallpapers.packs((person["id"], True))}
        before = sleepwall.shown(sleepwall.read(db, person["id"])[0])["home"]
        if home["pic"] == "pack" and not (home["pack"] in packs and any(item["file"] == home["id"] for item in self.hub.wallpapers.items(packs[home["pack"]]["id"]))):
            return self.json(400, {"error": "refused", "why": "That picture isn't on the hub any more. Choose another."})
        if home["pic"] in ("file", "other") and (home["pic"], home.get("name")) != (before["pic"], before.get("name")):
            return self.json(400, {"error": "refused", "why": "That picture is a Kindle's own: choose it on the Kindle."})
        if sleep["source"] == "hub" and sleep["pack"] not in packs:
            return self.json(400, {"error": "refused", "why": "That pack isn't on the hub any more. Choose another."})
        rev = data.get("rev") if type(data.get("rev")) is int else -1
        try:
            sleepwall.save(db, person["id"], rev, home, sleep)
        except sleepwall.Stale:
            return self.json(409, dict(view(), error="changed", why="These changed on a Kindle meanwhile: here they are now. Choose again."))
        except ValueError:
            return self.json(400, {"error": "refused", "why": "That can't be kept."})
        self.hub.log("wallpaper: a person's sleep and wallpaper settings were changed at the hub")
        self.note("wallpaper", "%s changed %s sleep and wallpaper settings." % (self.who(user), "their" if person["id"] == user["id"] else self.who(person) + "'s"),
                  user["id"], person["id"])
        return self.json(200, view())

    def api_pictures(self, kind, path, dev):
        """A device reads the hub's packs of `kind`, shaped as GZreader's site serves its own (gzhub/pictures.py): the
        household's and its person's own."""
        library, scope = getattr(self.hub, kind), (dev["user_id"], True)
        if path == "/api/v1/%s/index.json" % kind:
            return self.json(200, library.index(scope))
        match = re.fullmatch(r"/api/v1/%s/files/([0-9a-f]{16}\.(?:png|jpg|pdf))" % kind, path)
        found = library.file(match.group(1), scope) if match else None
        if not found:
            return self.json(404, {"error": "not_found"})
        return self.reply(200, found[0], found[1])

    def api_dictionary(self, path):
        """A device reads GZreader's English dictionary, shaped as GZreader's site serves it (gzhub/dictionary.py)."""
        if path == "/api/v1/dictionary/index.json":
            info = self.hub.dictionary.index()
            return self.json(200, info) if info else self.json(503, {"error": "not_available"})
        if path == "/api/v1/dictionary/" + dictionary.FILE:
            body = self.hub.dictionary.file()
            if body is None:
                return self.json(503, {"error": "not_available"})
            return self.reply(200, body, "application/zip")
        return self.json(404, {"error": "not_found"})

    def api_stickers(self, path, dev):
        """A device reads the hub's sticker packs, shaped as GZreader's site serves its own (gzhub/stickers.py): the
        household's and its person's own."""
        library, scope = self.hub.stickers, (dev["user_id"], True)
        if path == "/api/v1/stickers/index.json":
            return self.json(200, library.index(scope))
        match = re.fullmatch(r"/api/v1/stickers/files/([0-9a-f]{16}\.(?:svg|png))", path)
        found = library.file(match.group(1), scope) if match else None
        if not found:
            return self.json(404, {"error": "not_found"})
        return self.reply(200, found[0], found[1])

    def vault_passkey(self, path, data, user):
        """A manager's passkeys that unlock the vault. The browser seals the passphrase's key under what the passkey's PRF
        gives (WebAuthn's prf extension, from the passkey's own device): the hub keeps the passkey's id, the PRF's salt
        and the sealed key, none of which opens anything without the passkey itself."""
        db = self.hub.db
        number = data.get("id") if isinstance(data.get("id"), int) and not isinstance(data.get("id"), bool) else None
        if path == "/credentials/passkey":
            credential = data.get("credential")
            if (not isinstance(credential, str) or not 16 <= len(credential) <= 1366 or not PASSKEY_ID.fullmatch(credential)
                    or not is_hex(data.get("salt"), 32) or not is_hex(data.get("sealed"), 60, 200)):
                return self.json(400, {"error": "bad_request"})
            name = clean_name(data.get("name")) or "Passkey"
            new = db.add_vault_passkey(user["id"], credential, data["salt"], data["sealed"], name)
            if new is None:
                return self.json(409, {"error": "too_many"})
            self.hub.log("vault: a manager added a passkey that unlocks it")
            return self.json(200, {"id": new})
        if path == "/credentials/passkey/remove":
            if number is None or not db.remove_vault_passkey(user["id"], number):
                return self.json(404, {"error": "not_found"})
            self.hub.log("vault: a manager removed a passkey")
            return self.json(200, {})
        if path == "/credentials/passkey/used":
            if number is None or not db.used_vault_passkey(user["id"], number):
                return self.json(404, {"error": "not_found"})
            return self.json(200, {})
        return self.json(404, {"error": "not_found"})

    def vault_state(self, user):
        """Everything the vault's script works from. Nothing in it is readable without the passphrase (or one of this
        manager's passkeys)."""
        db = self.hub.db
        vault = db.vault()
        devices = db.devices()
        people = []
        for person in db.people():
            theirs = []
            for dev in devices:
                if dev["user_id"] != person["id"]:
                    continue
                key = db.device_key(dev["id"])
                theirs.append({"id": dev["id"], "name": dev["name"], "pubkey": key["pubkey"] if key else None,
                               "fingerprint": fingerprint(key["pubkey"]) if key else None, "has_key": bool(key and key["wrapped"])})
            people.append({"id": person["id"], "name": pages.person_name(person), "wrapped": db.person_key(person["id"]), "devices": theirs,
                           "paper_feeds": db.paper_feeds(person["id"])[0],
                           "items": [{"service": item["service"], "label": item["label"], "sealed": item["sealed"], "rev": item["rev"]}
                                     for item in db.vault_items(person["id"])]})
        shared = {service: {"sealed": row["sealed"], "label": row["label"], "rev": row["rev"]}
                  for service, row in ((service, db.shared_item(service)) for service in SHARED) if row}
        return {"vault": {"salt": vault["salt"], "iterations": vault["iterations"], "proof": vault["proof"]} if vault else None,
                "people": people, "services": [service for service in VAULT_SERVICES if service not in UNLISTED], "shared": shared,
                "me": {"id": user["id"], "name": pages.person_name(user)},
                "passkeys": [{"id": row["id"], "credential": row["credential"], "salt": row["salt"], "sealed": row["sealed"],
                              "name": row["name"], "created": row["created"], "used": row["used"]} for row in db.vault_passkeys(user["id"])]}

    # ------------------------------------------------------------ devices (API)
    def api(self, path):
        get = self.command in ("GET", "HEAD")
        if path.startswith("/api/v1/ha/"):
            from . import integrations  # (Home Assistant: gzhub/integrations.py)
            return integrations.api(self, path, get)
        if path == "/api/v1/hub" and get:
            return self.json(200, {"name": "GZreader hub", "version": VERSION, "api": API, "build": self.hub.config.build or None})
        if path == "/api/v1/vault" and get:
            return self.api_vault()
        if get:
            dev = self.bearer_device(path)
            if not dev:
                return self.json(401, {"error": "unknown_device"})
            if path.startswith("/api/v1/stickers/"):
                return self.api_stickers(path, dev)
            if path.startswith("/api/v1/papers/"):
                return self.api_pictures("papers", path, dev)
            if path.startswith("/api/v1/wallpapers/"):
                return self.api_pictures("wallpapers", path, dev)
            if path.startswith("/api/v1/ornaments/"):
                return self.api_pictures("ornaments", path, dev)
            if path.startswith("/api/v1/dictionary/"):
                return self.api_dictionary(path)
            if path == "/api/v1/paper/status":
                return self.json(200, {"on": self.hub.paper.settings()["on"]})
            if path.startswith("/api/v1/paper/pictures/"):
                data, kind = self.hub.paper.picture_file(path.rsplit("/", 1)[1])
                if not data:
                    return self.json(404, {"error": "not_found"})
                return self.reply(200, data, "image/" + ("jpeg" if kind == "jpg" else kind))
            if path.startswith("/api/v1/backups"):
                return self.api_backups(dev, path, True, {})
            return self.api_games(dev, path, True, {})
        if path == "/api/v1/backups":
            # (a backup is bigger than anything else a device sends: base64 of up to HUB_BACKUP_MAX_MB, sealed)
            self.body_limit = self.hub.config.backup_max_mb * 1024 * 1024 * 4 // 3 + 64 * 1024
        data = self.body_json()
        if data is None:
            return self.json(400, {"error": "bad_request"})
        if path == "/api/v1/enrol":
            return self.api_enrol(data)
        dev = self.bearer_device(path)
        if not dev:
            return self.json(401, {"error": "unknown_device"})
        if path == "/api/v1/checkin":
            return self.api_checkin(dev, data)
        if path == "/api/v1/ai/ask":
            # (the hub as the household's AI gateway: gzhub/aigateway.py; nothing of it logged)
            status, answer = self.hub.ai.ask(dev, data)
            if status == 200:
                for line in self.hub.ai.alerts(dev["user_id"], self.who(dev["user_id"])):
                    self.note("ai_limit", line, None, dev["user_id"], dev["id"])
            return self.json(status, answer)
        if path == "/api/v1/paper/edition":
            # (the daily paper made on the hub: gzhub/dailypaper.py; the feeds' addresses never logged)
            status, answer = self.hub.paper.request(dev, data)
            return self.json(status, answer)
        if path == "/api/v1/vault/item":
            return self.api_vault_item(dev, data)
        if path.startswith("/api/v1/backups"):
            return self.api_backups(dev, path, False, data)
        if path == "/api/v1/leave":
            self.note("device_left", "The Kindle \"%s\" left the hub (%s's)." % (dev["name"], self.who(dev["user_id"])), None, dev["user_id"], dev["id"])
            self.hub.db.remove_device(dev["id"])
            return self.json(200, {})
        return self.api_games(dev, path, False, data)

    def api_backups(self, dev, path, get, data):
        """A Kindle's backups (gzhub/backups.py): sending one (only a Kindle holding its person's key can seal one), the
        list of its person's (from any of their Kindles), fetching one to take, and saying it was taken."""
        b, db = self.hub.backups, self.hub.db
        if path == "/api/v1/backups":
            if get:
                return self.json(200, {"backups": [{"id": row["id"], "device": row["device_name"], "model": row["model"], "version": row["version"],
                                                    "kind": row["kind"], "ago": max(0, int(time.time()) - row["made_at"]), "size": row["size"],
                                                    "what": json.loads(row["what"] or "[]"), "mine": row["device_id"] == dev["id"]}
                                                   for row in b.of_person(dev["user_id"])]})
            key = db.device_key(dev["id"])
            if not (key and key["wrapped"]):
                return self.json(409, {"error": "no_key"})
            row, why = b.add(dev, data.get("sealed"), data.get("kind"), data.get("what"))
            if not row:
                return self.json(413 if why == "too_big" else 400, {"error": why})
            self.note("backup_made", "The Kindle \"%s\" backed up to the hub%s (%s)." % (
                dev["name"], {"auto": " by itself", "asked": " as asked"}.get(row["kind"], ""), pages.size_text(row["size"])), None, dev["user_id"], dev["id"])
            return self.json(200, {"id": row["id"], "size": row["size"]})
        match = re.fullmatch(r"/api/v1/backups/(\d+)(/taken)?", path)
        row = b.get(int(match.group(1))) if match else None
        if not row or row["user_id"] != dev["user_id"]:
            return self.json(404, {"error": "not_found"})
        if get and not match.group(2):
            sealed = b.read(row["id"])
            if sealed is None:
                return self.json(404, {"error": "not_found"})
            return self.json(200, {"id": row["id"], "sealed": sealed, "device": row["device_name"], "model": row["model"], "what": json.loads(row["what"] or "[]")})
        if not get and match.group(2):
            self.note("backup_taken", "The Kindle \"%s\" took the backup of \"%s\" from %s." % (dev["name"], row["device_name"], pages.stamp(row["made_at"])),
                      None, dev["user_id"], dev["id"])
            return self.json(200, {})
        return self.json(404, {"error": "not_found"})

    def api_games(self, dev, path, get, data):
        """The game server's part of the device API (gzhub/games.py). A device acts for its person, or for a guest
        of theirs when it says so (X-GZ-Guest: the guest's name): a friend handed the device plays as themselves."""
        g, me = self.hub.games, dev["user_id"]
        if "X-GZ-Guest" in self.headers:
            # (percent-encoded UTF-8: a header carries only plain characters)
            name = clean_name(unquote(self.headers.get("X-GZ-Guest") or "", errors="replace"))[:30]
            if not name:
                return self.json(400, {"error": "bad_request"})
            me = self.hub.db.guest_for(dev["user_id"], name)
            if me is None:
                return self.json(409, {"error": "too_many_guests"})

        def number(value, default=0):
            return value if isinstance(value, int) and not isinstance(value, bool) else (int(value) if isinstance(value, str) and value.isdigit() else default)

        # (a device's own person may manage the hub; a guest handed the device never does)
        manager = me == dev["user_id"] and bool((self.hub.db.user(me) or {"is_admin": 0})["is_admin"])

        def refuse(why):
            return self.json(404 if why == "not_found" else 409 if why in ("over", "not_your_turn", "stale", "full", "too_many", "not_yours", "not_closer", "empty", "not_in_hand", "auto", "not_late", "your_turn", "kind_off", "done_already", "kept_already", "no_keep") else 400, {"error": why})

        if path == "/api/v1/people/guest" and not get:
            return self.manage_guest(me, data)
        if path == "/api/v1/people" and get:
            return self.json(200, {"me": me, "people": g.people(me)})
        if path == "/api/v1/games/card-theme" and not get:
            from . import table_themes
            if me != dev["user_id"]:
                return self.json(403, {"error": "not_yours"})
            try:
                names = table_themes.checked(data.get("names"))
            except tables.Refused:
                return refuse("bad_move")
            with self.hub.db.lock:
                if not table_themes.save(self.hub.db, me, names):
                    return refuse("theme_limit")
                saved = table_themes.collection(self.hub.db, me)
            label = next(item["label"] for item in saved if item["names"] == names)
            return self.json(200, dict(card_themes=saved, selected=label))
        if path == "/api/v1/games/invites" and get:
            return self.json(200, {"invite_ids": g.invite_ids(me)})
        if path == "/api/v1/leaderboard" and get:
            return self.json(200, dict(g.leaderboard(self.query.get("period") or "week"), me=me))
        # today's word (gzhub/daily.py): the same Five Letters word for everyone, and how each did
        if path == "/api/v1/daily/wordguess":
            daily = self.hub.daily
            if get:
                return self.json(200, dict(daily.today(), me=me))
            results, why = daily.put(me, data.get("day"), data.get("tries"), data.get("won"))
            if results is None:
                return self.json(409 if why == "wrong_day" else 400, {"error": why})
            return self.json(200, {"day": data.get("day"), "results": results, "me": me})
        if path == "/api/v1/messages":
            if get:
                return self.json(200, {"messages": g.messages(me, number(self.query.get("after")))})
            sent = g.send(me, number(data.get("to"), -1), data.get("text"))
            return self.json(200, {"id": sent}) if sent else self.json(400, {"error": "bad_request"})
        if path == "/api/v1/messages/read" and not get:
            g.read(me, number(data.get("upto")))
            return self.json(200, {"unread": g.unread(me)})
        if path == "/api/v1/games":
            if get:
                # (`may_close`: this person may close it from Your games: the maker's, or a manager's)
                # (`leave`: what leaving it would be, when they can, Leave game: {how, to, heir}; play.leave_plan)
                from . import play
                names = {p["id"]: p["name"] for p in g.people()}
                return self.json(200, {"me": me, "games": [dict(game, may_close=g.may_close(game, me, manager),
                                                                leave=play.leave_word(self.hub, game, me, names)) for game in g.mine(me)]})
            if data.get("computer") in ("team", "versus") and isinstance(data.get("kind"), str):
                from . import computer, play
                game, why = computer.create(self.hub, me, play.rules(data["kind"]), data["computer"])
                return self.json(200, {"game": game}) if game else refuse(why)
            asked, turn = data.get("setup"), data.get("turn")
            if isinstance(data.get("kind"), str) and tables.is_table(data["kind"]):
                # (a table the hub referees: its rules are the hub's, and the first turn is whoever they say)
                asked, turn = tables.setup_for(data["kind"], asked, self.hub, me), None
            game, why = g.create(me, data.get("kind"), data.get("players"), asked, turn, data.get("open") is True,
                                 data.get("invite"), after=data.get("after"))
            if why == "next_taken":
                # (playing again: they're asked to the game after that one already; it's that one they answer)
                return self.json(409, {"error": why, "game": g.next_of(data.get("after"), me)})
            return self.json(200, {"game": game}) if game else refuse(why)
        match = re.fullmatch(r"/api/v1/games/(\d+)(/events|/join|/draw|/decline|/uninvite|/glance|/skip|/guest|/code|/settings|/close|/table|/start|/leave)?", path)
        if not match:
            return self.json(404, {"error": "not_found"})
        game_id, part = int(match.group(1)), match.group(2)
        game = g.game(game_id)
        if not g.may_see(game, me):
            return self.json(404, {"error": "not_found"})
        if get and game["setup"].get("computer"):
            from . import computer
            game = computer.advance(self.hub, game)
        if game["state"] != "over" and game["setup"].get("every"):
            g.auto(game_id)  # (a ball the hub owes, before what's asked)
            game = g.game(game_id)
        if game["kind"] == "challenge" and game["state"] != "over":
            game = g.settle(game_id) or game  # (one that's run its time ends when looked at)
        if part is None and get:
            from . import play
            return self.json(200, {"me": me, "game": dict(game, my_keep=g.keep_of(game_id, me), may_close=g.may_close(game, me, manager),
                                                           leave=play.leave_word(self.hub, game, me))})
        if tables.is_table(game["kind"]) and not get and part in ("/events", "/draw", "/glance", "/skip"):
            # (a table the hub referees: a device says what its player did at /table, and puts nothing on the list itself)
            return self.json(409, {"error": "hub_referees"})
        if part == "/table":
            # a table the hub referees (gzhub/tables.py): the table as this player sees it, and what they did at it
            if not tables.is_table(game["kind"]):
                return self.json(404, {"error": "not_found"})
            if get:
                return self.json(200, {"me": me, "table": tables.view(self.hub, game, me)})
            table, why = tables.act(self.hub, game_id, me, data)
            if table is None:
                return self.json(404 if why == "not_found" else 409, {"error": why, "why": tables.WHY.get(why)})
            return self.json(200, {"me": me, "table": table})
        if part == "/leave" and not get:
            # (Leave game, from a Kindle's Your online games: forfeit, or out of a room; play.leave. The hub knows each
            # game's rule for giving up (its Play page's), so a Kindle needn't open a game to leave it)
            from . import play
            how, after = play.leave(self.hub, game, me)
            if how is None:
                return self.json(404 if after == "not_found" else 409, {"error": after})
            self.note("game_leave", "%s left a game of %s (game %d) from a Kindle." % (self.who(me), self.GAME_NAMES.get(game["kind"], game["kind"]), game_id), me)
            return self.json(200, {"left": how, "game": after})
        if part == "/start" and not get:
            # (Bingo's Start anyway: whoever made a room with Ready starts the calling without waiting for everyone)
            started, why = g.start_anyway(game_id, me)
            if not started:
                return self.json(404 if why == "not_found" else 409, {"error": why})
            self.hub.log("games: game %d's calling started by whoever made it, without waiting" % game_id)
            return self.json(200, {"game": started})
        if part == "/close" and not get:
            # (Your games on a Kindle: the game's maker, or a manager, closes it: over for everyone, nobody winning)
            closed, why = self.close_game(me, game, manager, "a Kindle")
            return self.json(200, {"game": closed}) if closed else refuse(why)
        if part == "/join" and not get:
            game, why = g.join(game_id, me)
            if game and tables.is_table(game["kind"]):
                game = tables.begin(self.hub, game)[0]  # (the last seat taken: the hub deals)
            return self.json(200, {"game": game}) if game else refuse(why)
        if part == "/glance" and not get:
            ok, why = g.set_glance(game_id, me, data.get("glance"))
            return self.json(200, {"ok": True}) if ok else refuse(why)
        if part == "/guest" and not get:
            # a guest without a Kindle asked to the game, and a link for them to play on the hub's page (gzhub/play.py)
            return self.guest_link(me, game, data.get("name"), data.get("who"))
        if part == "/code" and not get:
            # a code for people without a Kindle to join it with on the hub's /join page (gzhub/play.py)
            return self.game_code(me, game)
        if part == "/skip" and not get:
            # (the turn passes to whoever is next still in the game: its rules know who gave up; play.skip_to)
            from . import play
            game, why = g.skip(game_id, me, to=play.skip_to(self.hub, game, me))
            return self.json(200, {"game": game}) if game else refuse(why)
        if part == "/decline" and not get:
            game, why = g.decline(game_id, me)
            return self.json(200, {"game": game}) if game else refuse(why)
        if part == "/uninvite" and not get:
            game, why = g.uninvite(game_id, me, number(data.get("who"), -1))
            return self.json(200, {"game": game}) if game else refuse(why)
        if part == "/settings" and not get:
            # (the game's maker changes its pace while it's on: Bingo's ball every `every` seconds, games.py's set_settings)
            every = data.get("every")
            if game["by"] != me:
                return self.json(404, {"error": "not_found"})
            if not (isinstance(every, int) and not isinstance(every, bool)):
                return self.json(400, {"error": "bad_request"})
            game, why = g.set_settings(game_id, me, every=every)
            return self.json(200, {"game": game}) if game else refuse(why)
        if part == "/events" and get:
            after = number(self.query.get("after"))
            wait = number(self.query.get("wait"))
            if wait and game["state"] != "over":
                g.wait(game_id, after, wait)
                game = g.game(game_id)
            elif wait and self.query.get("follow") == "1":
                g.wait_next(game_id, me, wait)  # (a finished game's table, till a game after it is made: playing again)
            return self.json(200, {"seq": game["seq"], "turn": game["turn"], "state": game["state"], "result": game["result"],
                                   "players": game["players"], "invited": game["invited"], "hands": game["hands"], "events": g.events(game_id, after, me),
                                   "keepers": game["keepers"], "kept": game["kept"], "next": g.next_of(game_id, me), "follow": True})
        if part == "/draw" and not get:
            after = data.get("after")
            drawn = g.draw(game_id, me, number(data.get("count"), 1) if "count" in data else 1,
                           after if isinstance(after, int) and not isinstance(after, bool) else None, data.get("private") is True)
            if drawn[0] is None:
                if drawn[1] == "stale":
                    return self.json(409, {"error": "stale", "seq": drawn[2]})
                return refuse(drawn[1])
            seq, items, left = drawn[0]
            return self.json(200, {"seq": seq, "items": items, "left": left})
        if part == "/events" and not get:
            drawn = []
            seq, why = g.add_event(game_id, me, data.get("after"), data.get("kind"), data.get("body"),
                                   turn=data.get("turn"), over=data.get("over"), set_turn="turn" in data,
                                   spend=data.get("spend"), secret=data.get("secret") is True, back=data.get("back") is True,
                                   refill=data.get("draw", 0), drawn=drawn, keep=data.get("keep"), probe=data.get("probe"))
            if seq is None:
                if why == "stale":
                    return self.json(409, {"error": "stale", "seq": g.seq(game_id)})
                return refuse(why)
            if game["kind"] == "challenge" and data.get("kind") == "result":
                settled = g.settle(game_id)
                return self.json(200, {"seq": seq, "state": settled["state"], "result": settled["result"]})
            return self.json(200, {"seq": seq, "items": drawn} if data.get("draw") else {"seq": seq})
        return self.json(404, {"error": "not_found"})

    def manage_guest(self, me, data):
        """Only the host can issue a personal return link or forget this guest."""
        return self.json(*self.guest_result(me, data))

    def guest_result(self, me, data):
        # Finish the database operation before writing to a network socket.
        db, games = self.hub.db, self.hub.games
        who, action = data.get("who"), data.get("action")
        if type(who) is not int or not 0 < who < 2**63 or action not in ("link", "remove"):
            return (400, {"error": "bad_request"})
        with db.lock:
            if who == me or db.is_guest(me) or not db.one("SELECT 1 FROM guests WHERE host = ? AND user_id = ?", (me, who)):
                return (404, {"error": "not_found"})
            if action == "link":
                from .play import KIND_RULES
                game = next((x for x in games.guest_games(who) if x["kind"] in KIND_RULES), None)
                if not game:
                    return (409, {"error": "no_games", "why": "Invite this guest to a game first."})
                path = "/play/guest#" + games.make_link(who, game["id"], me)
                return (200, {"path": path, "url": self.hub.config.url(path) if self.hub.config.base_url else None})
            # Removing a seated player would change turn order and break replay.
            if db.one("SELECT 1 FROM game_players p JOIN games g ON g.id = p.game_id WHERE p.user_id = ? AND g.state != 'over'", (who,)):
                return (409, {"error": "playing", "why": "Finish or close this guest's games before removing them."})
            for row in db.all("SELECT game_id FROM game_invites WHERE user_id = ?", (who,)):
                games.decline(row["game_id"], who)
            # Same cleanup as expiry. Foreign keys revoke every guest link.
            db.run("DELETE FROM users WHERE id = ?", (who,))
        return (200, {"removed": True})

    def guest_link(self, me, game, name, who):
        """A guest of `me` (by `name`), or one already asked (`who`), asked to `game` with a new link to play it on the
        hub's guest page: {guest: {id, name}, path, url}. What the link holds goes back here once and is never kept or
        logged (only its SHA-256 is kept)."""
        g = self.hub.games
        guest, why = g.add_guest(game["id"], me, name=name if who is None else None, who=who)
        if guest is None:
            status = 404 if why == "not_found" else 400 if why == "bad_request" else 409
            return self.json(status, {"error": why})
        token = g.make_link(guest, game["id"], me)
        path = "/play/guest#" + token
        from . import play  # (the games' names)
        title = play.KIND_RULES[game["kind"]].TITLE if game["kind"] in play.KIND_RULES else game["kind"]
        self.note("guest_link", "%s asked %s to %s with a link to play on the hub's page." % (self.who(me), self.who(guest), title), me, guest)
        return self.json(200, {"guest": {"id": guest, "name": self.who(guest)}, "path": path,
                               "url": self.hub.config.url(path) if self.hub.config.base_url else None})

    def game_code(self, me, game):
        """A code for people without a Kindle to join `game` with (gzhub/games.py's make_code): {code, path (/join#
        the code, for a QR code), address and url (the same, whole, when the hub knows its outside address), left
        (seats), expires}. The code goes back here once; only a SHA-256 of it is kept, and it isn't logged."""
        from . import play  # (the games the hub's pages play)
        if game["kind"] not in play.KIND_RULES:
            return self.json(404, {"error": "not_found"})
        made, why = self.hub.games.make_code(game["id"], me)
        if why:
            return self.json(404 if why == "not_found" else 409, {"error": why})
        title = play.KIND_RULES[game["kind"]].TITLE
        self.note("game_code", "%s made a code for people without a Kindle to join their %s game." % (self.who(me), title), me, me)
        config = self.hub.config
        path = "/join#" + made["code"]
        return self.json(200, {"code": made["code"], "path": path, "left": made["left"], "expires": made["expires"],
                               "address": config.url("/join") if config.base_url else None,
                               "url": config.url(path) if config.base_url else None})

    def bearer_device(self, path=None):
        """The device a request comes from: signed (GZH1, every GZreader from this one on; the token itself isn't sent),
        or with its token (GZreaders before it). None for neither, a wrong signature, or a nonce sent before."""
        auth = self.headers.get("Authorization") or ""
        if auth.startswith("GZH1 "):
            parts = auth[5:].strip().split(".")
            if len(parts) != 3 or not parts[0].isdigit() or not is_hex(parts[1], 16, 64) or not is_hex(parts[2], 32, 32):
                return None
            dev = self.hub.db.device(int(parts[0]))
            if not dev:
                return None
            key = bytes.fromhex(dev["token_hash"])
            want = sign_request(key, self.command, path or "", parts[1], getattr(self, "raw_body", b"") or b"")
            if not secrets.compare_digest(want, parts[2]) or not self.hub.db.use_nonce(dev["id"], parts[1]):
                return None
            self.signed = (key, parts[1])
            return dev
        return self.hub.db.device_by_token(auth[7:]) if auth.startswith("Bearer ") and len(auth) > 7 else None

    def api_vault(self):
        """A device asks for its person's sign-ins: its sealed copy of their vault key, and what's sealed under that."""
        dev = self.bearer_device("/api/v1/vault")
        if not dev:
            return self.json(401, {"error": "unknown_device"})
        key = self.hub.db.device_key(dev["id"])
        handed = {"epk": key["epk"], "wrapped": key["wrapped"]} if key and key["wrapped"] else None
        items = self.hub.db.vault_items(dev["user_id"]) if handed else []
        answer = {"person": dev["user_id"], "device": dev["id"], "key": handed,
                  "items": [{"service": item["service"], "sealed": item["sealed"], "rev": item["rev"]} for item in items if item["service"] not in UNLISTED]}
        # (`house`: the household key, sealed under the person's key; `shared`: what every device of the hub shares, sealed with
        # it; each only when there is one. Apart from the sign-ins: a GZreader before them took every item for a sign-in, and
        # said this one didn't work.)
        house = next(({"sealed": item["sealed"], "rev": item["rev"]} for item in items if item["service"] == "house"), None)
        shared = [row for row in (self.hub.db.shared_item(service) for service in SHARED) if row] if handed else []
        if house:
            answer["house"] = house
        if shared:
            answer["shared"] = [{"service": row["service"], "sealed": row["sealed"], "rev": row["rev"]} for row in shared]
        return self.json(200, answer)

    def api_vault_item(self, dev, data):
        """A device that holds its person's key sends one of its own sign-ins, sealed under that key, to be kept for the person's other devices.

        The hub can't tell what's in it. One the hub already has for that
        service stays unless the device says `replace`."""
        db = self.hub.db
        key = db.device_key(dev["id"])
        if not (key and key["wrapped"]):
            return self.json(409, {"error": "no_key"})
        service = data.get("service")
        if service in SHARED:
            # what every device of the hub shares (the Wi-Fi networks), sealed with the household key: replaced with what this
            # device merged in, only if it's still the one it started from (`base`: its rev, 0 for none)
            base = data.get("base")
            if not is_hex(data.get("sealed"), 30, 8192) or not isinstance(base, int) or isinstance(base, bool):
                return self.json(400, {"error": "bad_request"})
            rev = db.put_shared_item(service, clean_name(data.get("label")), data["sealed"], base)
            if rev is None:
                return self.json(409, {"error": "changed"})
            self.hub.log("vault: the shared list (%s) was sent by a device" % service)
            self.note("signin_saved", "The Kindle \"%s\" changed the Wi-Fi networks every Kindle of the hub shares." % dev["name"], None, dev["user_id"], dev["id"])
            return self.json(200, {"rev": rev})
        if service not in VAULT_SERVICES or service in UNLISTED or not is_hex(data.get("sealed"), 30, 8192):
            return self.json(400, {"error": "bad_request"})
        with db.lock:
            # (the other kind of Books counts as having one: a person has one library)
            taken = {service} | set(ONE_OF.get(service, ()))
            if data.get("replace") is not True and any(item["service"] in taken for item in db.vault_items(dev["user_id"])):
                return self.json(409, {"error": "have"})
            for other in ONE_OF.get(service, ()):
                db.remove_vault_item(dev["user_id"], other)
            rev = db.put_vault_item(dev["user_id"], service, clean_name(data.get("label")), data["sealed"])
        self.hub.log("vault: a sign-in was sent by a device (%s)" % service)
        self.note("signin_saved", "The Kindle \"%s\" sent %s sign-in for %s." % (dev["name"], self.who(dev["user_id"]) + "'s", SERVICE_NAMES.get(service, service)),
                  None, dev["user_id"], dev["id"])
        return self.json(200, {"rev": rev})

    def vault_summary(self, dev):
        key = self.hub.db.device_key(dev["id"])
        handed = bool(key and key["wrapped"])
        # (`box`: the device's own sealed copy of its person's key, so it can seal and open their daily paper feeds)
        summary = {"rev": self.hub.db.vault_rev(dev["user_id"]), "key": handed, "person": dev["user_id"],
                   "box": {"epk": key["epk"], "wrapped": key["wrapped"]} if handed else None}
        # (`house`: the person has the household key; `shared`: the rev of what every device of the hub shares, the Wi-Fi
        # networks: a device looks again when either changes. Each only when there is one.)
        wifi = self.hub.db.shared_item("wifi") if handed else None
        if handed and any(item["service"] == "house" for item in self.hub.db.vault_items(dev["user_id"])):
            summary["house"] = True
        if wifi:
            summary["shared"] = wifi["rev"]
        return summary

    def api_enrol(self, data):
        if self.hub.codes.blocked("enrol"):
            return self.json(429, {"error": "too_many_tries"})
        code = auth.clean_code(data.get("code") if isinstance(data.get("code"), str) else "")
        user_id = self.hub.db.take_code(code) if code else None
        if not user_id:
            self.hub.codes.failed("enrol")
            self.note("enrol_failed", "A Kindle tried to join with a wrong or used code.")
            return self.json(403, {"error": "bad_code"})
        token = auth.new_token("gzh_")
        model = clean_name(data.get("model"))
        name = clean_name(data.get("name")) or model or "GZreader"
        device_id = self.hub.db.add_device(user_id, token, name, model, clean_name(data.get("version"))[:40])
        if is_pubkey(data.get("pubkey")):
            self.hub.db.set_device_pubkey(device_id, data["pubkey"])
        owner = self.hub.db.user(user_id)
        self.hub.log("enrol: device %d joined" % device_id)
        self.note("device_joined", "The Kindle \"%s\" joined as %s's." % (name, self.who(user_id)), None, user_id, device_id)
        return self.json(201, {"token": token, "device": {"id": device_id, "name": name, "auto_update": False},
                               "owner": owner["display_name"] or owner["username"]})

    def api_checkin(self, dev, data):
        """A device says how it is; the hub answers with what it should be.

        `changed` lists what was changed on the device since its last
        check-in ("name", "auto_update", "paper"): those the hub takes; for the rest
        the hub's value stands and is sent back. No clocks are compared (a
        Kindle's can be years off).
        """
        changed = data.get("changed") if isinstance(data.get("changed"), list) else []
        fields = {"last_seen": int(time.time())}
        if isinstance(data.get("version"), str):
            fields["version"] = clean_name(data["version"])[:40]
        if isinstance(data.get("model"), str):
            fields["model"] = clean_name(data["model"])
        battery = data.get("battery")
        if isinstance(battery, (int, float)) and not isinstance(battery, bool) and 0 <= battery <= 100:
            fields["battery"] = int(battery)
            fields["charging"] = 1 if data.get("charging") is True else 0
        if "accounts" in data:
            fields["accounts"] = json.dumps(clean_accounts(data["accounts"]))
        if isinstance(data.get("health"), dict):
            fields["health"] = json.dumps(clean_health(data["health"]), sort_keys=True)
        for done in data.get("actions_done") if isinstance(data.get("actions_done"), list) else []:
            if not (isinstance(done, dict) and isinstance(done.get("id"), int) and not isinstance(done.get("id"), bool)):
                continue
            note = clean_name(done.get("note")) if isinstance(done.get("note"), str) else ""
            row = self.hub.db.finish_action(dev["id"], done["id"], done.get("ok") is True, note)
            if row:
                what = ACTIONS.get(row["action"], ("", row["action"]))[1]
                if row["action"] == "connect":
                    what = "connect " + pages.action_name(row)[len("Connect "):]
                self.note("action_done" if done.get("ok") is True else "action_failed", "The Kindle \"%s\" %s: %s%s" % (
                    dev["name"], "did as asked" if done.get("ok") is True else "couldn't", what,
                    (" (" + note + ")") if note else "."), None, dev["user_id"], dev["id"])
        if "name" in changed and clean_name(data.get("name")):
            fields["name"] = clean_name(data["name"])
        if "auto_update" in changed and isinstance(data.get("auto_update"), bool):
            fields["auto_update"] = 1 if data["auto_update"] else 0
        if "backup_every" in changed and data.get("backup_every") in BACKUP_EVERY:
            fields["backup_every"] = data["backup_every"]
        self.hub.db.update_device(dev["id"], **fields)
        if is_pubkey(data.get("pubkey")):
            self.hub.db.set_device_pubkey(dev["id"], data["pubkey"])
        dev = self.hub.db.device(dev["id"])
        last = self.hub.backups.last_of_device(dev["id"])
        owner = self.hub.db.user(dev["user_id"])
        answer = {"owner": owner["display_name"] or owner["username"],
                  "device": {"id": dev["id"], "name": dev["name"], "auto_update": bool(dev["auto_update"]), "backup_every": dev["backup_every"]},
                  # (how long ago this Kindle's last backup was made, by the hub's clock: when the next is due)
                  "backup": {"ago": max(0, int(time.time()) - last["made_at"]) if last else None},
                  "vault": self.vault_summary(dev), "time": int(time.time())}
        asked = self.hub.db.send_actions(dev["id"])
        if asked:
            answer["actions"] = asked
        if isinstance(data.get("game_stats"), dict):
            self.hub.games.put_stats(dev["user_id"], data["game_stats"])
        answer["games"] = self.hub.games.summary(dev["user_id"])
        from . import table_themes
        answer["card_themes"] = table_themes.collection(self.hub.db, dev["user_id"])
        # (the hub's sticker packs: a device fetches them when this number isn't the one it has)
        answer["stickers"] = {"rev": self.hub.stickers.rev()}
        # (… and its paper packs, the same way)
        answer["papers"] = {"rev": self.hub.papers.rev()}
        answer["wallpapers"] = {"rev": self.hub.wallpapers.rev()}
        answer["ornaments"] = {"rev": self.hub.ornaments.rev()}
        # (the hub's AI, when a manager has set one up: the Kindle asks through the hub, the key stays here)
        answer["ai"] = self.hub.ai.for_device() or {"on": False}
        shared = self.state_checkin(dev, data)
        if shared is not None:
            answer["state"] = shared
        papers = self.paper_checkin(dev, data, changed)
        if papers:
            answer["paper"] = papers
        from . import integrations  # (Home Assistant's notifications for this Kindle, and the ones it showed)
        integrations.checkin(self, dev, data, answer)
        return self.json(200, answer)


def main():
    config = Config()
    for problem in config.problems():
        print("gzhub: " + problem, file=sys.stderr)
    if config.problems():
        return 2
    hub = Hub(config)
    server = hub.serve()
    hub.paper.start()
    hub.dbbackups.start(lambda name: hub.activity("hub_backup", "A copy of the hub's database was made, as each night (%s)." % name))
    print("gzhub %s%s listening on %s:%d%s" % (VERSION, (" (" + config.build + ")") if config.build else "", config.host, config.port,
                                              (", at " + config.base_url) if config.base_url else ""), file=sys.stderr, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        hub.db.close()
    return 0
