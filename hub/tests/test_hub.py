#!/usr/bin/env python3
"""GZreader's device hub, end to end: a real hub on a free port, a stand-in
identity provider beside it, and plain HTTP requests as a browser and a
Kindle would make them.

    python3 hub/tests/test_hub.py
"""
import base64
import datetime
import hashlib
import html
import http.client
import json
import os
import re
import secrets
import shutil
import sys
import tempfile
import threading
import time
import unittest
import unittest.mock
from http.server import BaseHTTPRequestHandler, HTTPServer, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from gzhub import auth, games, pages, paper  # noqa: E402
from gzhub.config import Config  # noqa: E402
from gzhub.db import Database, digest  # noqa: E402
from gzhub.server import Hub, clean_accounts, clean_name, sign_reply, sign_request  # noqa: E402


# ---------------------------------------------------------------- a stand-in identity provider
class Provider:
    """OIDC as the hub uses it: discovery, authorize, token, userinfo."""

    def __init__(self):
        self.people = {"will": {"sub": "sub-will", "preferred_username": "will", "name": "Will", "email": "will@example.com", "groups": ["family"]}}
        self.who = "will"
        self.deny = False
        self.break_nonce = False
        self.token_error, self.token_text = "invalid_grant", "Refused"
        self.codes, self.tokens, self.seen = {}, {}, []
        provider = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_a):
                pass

            def send(self, status, obj=None, location=None):
                body = json.dumps(obj).encode() if obj is not None else b""
                self.send_response(status)
                if location:
                    self.send_header("Location", location)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):
                u = urlparse(self.path)
                q = {k: v[0] for k, v in parse_qs(u.query).items()}
                if u.path == "/.well-known/openid-configuration":
                    base = provider.issuer
                    return self.send(200, {"issuer": base, "authorization_endpoint": base + "/authorize",
                                           "token_endpoint": base + "/token", "userinfo_endpoint": base + "/userinfo"})
                if u.path == "/authorize":
                    provider.seen.append(q)
                    if q.get("response_type") != "code" or q.get("client_id") != "hub" or q.get("code_challenge_method") != "S256":
                        return self.send(400, {"error": "invalid_request"})
                    if provider.deny:
                        return self.send(302, location=q["redirect_uri"] + "?" + urlencode({"error": "access_denied", "error_description": "User cancelled", "state": q["state"]}))
                    code = "code-%d" % (len(provider.codes) + 1)
                    provider.codes[code] = dict(q, who=provider.who)
                    return self.send(302, location=q["redirect_uri"] + "?" + urlencode({"code": code, "state": q["state"]}))
                if u.path == "/userinfo":
                    who = provider.tokens.get((self.headers.get("Authorization") or "")[7:])
                    return self.send(200, provider.people[who]) if who else self.send(401, {"error": "invalid_token"})
                return self.send(404, {})

            def do_POST(self):
                form = {k: v[0] for k, v in parse_qs(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()).items()}
                grant = provider.codes.pop(form.get("code"), None)
                proof = base64.urlsafe_b64encode(hashlib.sha256((form.get("code_verifier") or "").encode()).digest()).decode().rstrip("=")
                if (self.path != "/token" or not grant or form.get("client_secret") != "hub-secret"
                        or grant["redirect_uri"] != form.get("redirect_uri") or grant["code_challenge"] != proof):
                    return self.send(400, {"error": provider.token_error, "error_description": provider.token_text})
                person = provider.people[grant["who"]]
                claims = {"iss": provider.issuer, "aud": "hub", "sub": person["sub"], "exp": int(time.time()) + 300,
                          "nonce": "wrong" if provider.break_nonce else grant["nonce"]}
                payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
                access = "access-%d" % (len(provider.tokens) + 1)
                provider.tokens[access] = grant["who"]
                return self.send(200, {"access_token": access, "token_type": "Bearer", "id_token": "e30." + payload + ".sig"})

        class Quiet(ThreadingHTTPServer):
            def handle_error(self, _request, _address):
                pass

        self.server = Quiet(("127.0.0.1", 0), Handler)
        self.server.daemon_threads = True
        self.issuer = "http://127.0.0.1:%d" % self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


# ---------------------------------------------------------------- a browser, a Kindle
class Client:
    """Requests against the hub, keeping the session cookie like a browser."""

    def __init__(self, port, prefix=""):
        self.port, self.prefix, self.cookie = port, prefix, None

    def request(self, method, path, body=None, headers=None, raw_path=False):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        headers = dict(headers or {})
        if self.cookie:
            headers["Cookie"] = "gzhub_session=" + self.cookie
        if isinstance(body, dict) and headers.get("Content-Type") == "application/json":
            body = json.dumps(body)
        elif isinstance(body, dict):
            body = urlencode(body)
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        conn.request(method, path if raw_path else self.prefix + path, body=body, headers=headers)
        resp = conn.getresponse()
        text = resp.read().decode()
        for value in resp.headers.get_all("Set-Cookie") or []:
            found = re.match(r"gzhub_session=([^;]*)", value)
            if found:
                self.cookie = found.group(1) or None
        conn.close()
        return resp.status, text, resp.headers

    def get(self, path, **kw):
        return self.request("GET", path, **kw)

    def post(self, path, form=None, **kw):
        return self.request("POST", path, body=form or {}, **kw)

    def api(self, path, data, token=None):
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        status, text, _h = self.request("POST", path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def csrf(self):
        _s, text, _h = self.get("/")
        found = re.search(r'name="csrf" value="([^"]+)"', text)
        return found.group(1) if found else ""


def start_hub(tmp, **env):
    values = {"HUB_DATA": tmp, "HUB_HOST": "127.0.0.1", "HUB_PORT": "0"}
    values.update(env)
    hub = Hub(Config(values))
    lines = []
    hub.log = lines.append
    server = hub.serve()
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return hub, server, lines


class HubCase(unittest.TestCase):
    env = {}

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.hub, self.server, self.log = start_hub(self.tmp.name, **self.env)
        self.port = self.server.server_address[1]
        self.web = Client(self.port, self.hub.config.prefix)

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.hub.db.close()
        self.tmp.cleanup()

    def make_admin(self, client=None, username="will", password="a long password"):
        client = client or self.web
        status, _t, headers = client.post("/setup", {"username": username, "password": password, "password2": password})
        self.assertEqual(status, 303)
        return headers

    def new_code(self, client=None):
        client = client or self.web
        _s, text, _h = client.post("/devices/add", {"csrf": client.csrf()})
        return re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)

    def enrol(self, code=None, **more):
        data = {"code": code or self.new_code(), "model": "Kindle Keyboard", "version": "2026.11.26", "name": "Kitchen Kindle"}
        data.update(more)
        return Client(self.port, self.hub.config.prefix).api("/api/v1/enrol", data)


# ---------------------------------------------------------------- the tests
class Units(unittest.TestCase):
    def test_passwords(self):
        stored = auth.hash_password("correct horse battery")
        self.assertTrue(stored.startswith("scrypt$"))
        self.assertNotIn("correct horse", stored)
        self.assertTrue(auth.check_password("correct horse battery", stored))
        self.assertFalse(auth.check_password("correct horse batterx", stored))
        self.assertFalse(auth.check_password("x", None))
        self.assertFalse(auth.check_password("x", "plain$a$b"))
        self.assertNotEqual(stored, auth.hash_password("correct horse battery"))

    def test_codes(self):
        code = auth.new_code()
        self.assertRegex(code, r"^[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$")
        self.assertEqual(auth.clean_code(" " + code.lower().replace("-", " ") + " "), code)
        self.assertEqual(auth.clean_code("abc"), "ABC")
        self.assertNotEqual(auth.new_code(), auth.new_code())

    def test_attempts(self):
        tries = auth.Attempts(limit=2, wait=60)
        self.assertFalse(tries.blocked("k"))
        tries.failed("k")
        tries.failed("k")
        self.assertTrue(tries.blocked("k"))
        self.assertFalse(tries.blocked("other"))
        tries.passed("k")
        self.assertFalse(tries.blocked("k"))

    def test_ago(self):
        now = 1_000_000
        self.assertEqual(pages.ago(None, now), "never")
        self.assertEqual(pages.ago(now - 30, now), "just now")
        self.assertEqual(pages.ago(now - 60 * 5, now), "5 minutes ago")
        self.assertEqual(pages.ago(now - 3600, now), "1 hour ago")
        self.assertEqual(pages.ago(now - 86400 * 3, now), "3 days ago")
        self.assertEqual(pages.ago(now + 500, now), "just now")  # (a clock ahead)

    def test_cleaning(self):
        self.assertEqual(clean_name("  Kitchen\nKindle\x00 "), "Kitchen Kindle")
        self.assertEqual(len(clean_name("x" * 200)), 60)
        got = clean_accounts([{"service": "photos", "host": "photos.example.com", "user": "Will", "key": "SECRET"},
                              {"service": "nonsense", "user": "x"}, "junk", {"service": "notes"}])
        self.assertEqual(got, [{"service": "photos", "user": "Will", "host": "photos.example.com"}, {"service": "notes"}])
        self.assertNotIn("SECRET", json.dumps(got))
        self.assertEqual(clean_accounts("no"), [])

    def test_config(self):
        cfg = Config({"HUB_BASE_URL": "https://example.com/hub/"})
        self.assertEqual((cfg.prefix, cfg.secure, cfg.url("/oidc/callback")), ("/hub", True, "https://example.com/hub/oidc/callback"))
        self.assertEqual(Config({}).problems(), [])
        self.assertTrue(Config({"HUB_OIDC_ISSUER": "https://auth.example.com", "HUB_OIDC_CLIENT_ID": "hub"}).problems())
        self.assertTrue(Config({"HUB_OIDC_ISSUER": "http://auth.example.com", "HUB_OIDC_CLIENT_ID": "hub", "HUB_BASE_URL": "https://hub.example.com"}).problems())
        self.assertTrue(Config({"HUB_PASSWORD_LOGIN": "off"}).problems())
        ok = Config({"HUB_OIDC_ISSUER": "https://auth.example.com/", "HUB_OIDC_CLIENT_ID": "hub", "HUB_BASE_URL": "https://hub.example.com", "HUB_PASSWORD_LOGIN": "off"})
        self.assertEqual((ok.problems(), ok.oidc_issuer, ok.oidc), ([], "https://auth.example.com", True))


    def test_device_status_and_versions(self):
        from gzhub import pages
        now = 1_000_000_000
        self.assertEqual(pages.device_status({"last_seen": None}, now), ("never", "Never checked in"))
        self.assertEqual(pages.device_status({"last_seen": now - 60}, now)[0], "on")
        self.assertEqual(pages.device_status({"last_seen": now - 3 * 3600}, now), ("today", "Seen 3 hours ago"))
        self.assertEqual(pages.device_status({"last_seen": now - 2 * 86400}, now)[0], "lately")
        self.assertEqual(pages.device_status({"last_seen": now - 5 * 86400}, now), ("quiet", "Not seen for 5 days"))
        self.assertEqual(pages.version_key("2026.12.14-beta.1a2b3c"), (2026, 12, 14))
        self.assertLess(pages.version_key("2026.12.9"), pages.version_key("2026.12.14"))
        self.assertEqual(pages.version_key(None), ())
        fine = {"last_seen": now - 60, "battery": 80, "charging": 0, "version": "2026.12.14", "health": "{}"}
        broke = dict(fine, health=json.dumps({"problem": {"level": "error", "text": "x", "at": now - 5}}))
        warned = dict(fine, version="2026.12.1", health=json.dumps({"problem": {"level": "warning", "text": "x", "at": now - 5}}))
        self.assertEqual(pages.devices_summary([fine, broke, warned], now),
                         {"total": 3, "on": 3, "today": 3, "look": 1, "behind": 1, "newest": "2026.12.14"})
        self.assertEqual(pages.devices_summary([], now), {"total": 0, "on": 0, "today": 0, "look": 0, "behind": 0, "newest": ""})


class FirstRunAndPasswords(HubCase):
    def test_setup_then_sign_in(self):
        status, _t, headers = self.web.get("/")
        self.assertEqual((status, headers["Location"]), (303, "/setup"))
        status, text, _h = self.web.get("/setup")
        self.assertIn("first one", text)
        status, text, _h = self.web.post("/setup", {"username": "will", "password": "short", "password2": "short"})
        self.assertEqual(status, 400)
        self.assertIn("12 characters", text)
        status, text, _h = self.web.post("/setup", {"username": "will", "password": "a long password", "password2": "another long one"})
        self.assertIn("differ", text)
        headers = self.make_admin()
        cookie = headers["Set-Cookie"]
        self.assertIn("HttpOnly", cookie)
        self.assertIn("SameSite=Lax", cookie)
        self.assertNotIn("Secure", cookie)  # (no https base address in this test)
        status, text, _h = self.web.get("/")
        self.assertEqual(status, 200)
        self.assertIn("No Kindle yet", text)
        # the account is there once; setup is closed
        other = Client(self.port)
        status, _t, headers = other.get("/setup")
        self.assertEqual((status, headers["Location"]), (303, "/login"))
        status, _t, _h = other.post("/setup", {"username": "eve", "password": "a long password", "password2": "a long password"})
        self.assertEqual(self.hub.db.user_count(), 1)
        # what's kept
        row = self.hub.db.user_by_name("WILL")
        self.assertTrue(row["is_admin"] and row["pw_hash"].startswith("scrypt$"))
        session = self.hub.db.one("SELECT * FROM sessions")
        self.assertEqual(session["token_hash"], digest(self.web.cookie))
        self.assertNotEqual(session["token_hash"], self.web.cookie)

    def test_sign_in_out_and_wrong_passwords(self):
        self.make_admin()
        status, _t, headers = self.web.post("/logout", {"csrf": self.web.csrf()})
        self.assertEqual((status, headers["Location"]), (303, "/login"))
        self.assertIsNone(self.web.cookie)
        self.assertEqual(self.web.get("/")[0], 303)
        status, text, _h = self.web.post("/login", {"username": "will", "password": "not it"})
        self.assertEqual(status, 401)
        self.assertIn("don't match", text.replace("&#x27;", "'"))
        status, text, _h = self.web.post("/login", {"username": "nobody", "password": "a long password"})
        self.assertEqual(status, 401)
        status, _t, headers = self.web.post("/login", {"username": "Will", "password": "a long password"})
        self.assertEqual((status, headers["Location"]), (303, "/"))
        # five wrong tries: a minute's wait, even with the right password
        other = Client(self.port)
        for _ in range(5):
            other.post("/login", {"username": "will", "password": "wrong"})
        status, text, _h = other.post("/login", {"username": "will", "password": "a long password"})
        self.assertEqual(status, 429)
        self.assertIn("Too many tries", text)

    def test_forms_need_their_token(self):
        self.make_admin()
        status, _t, _h = self.web.post("/devices/add", {"csrf": "made-up"})
        self.assertEqual(status, 403)
        status, _t, _h = self.web.post("/devices/add", {})
        self.assertEqual(status, 403)
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM enrol_codes")["n"], 0)
        stranger = Client(self.port)
        self.assertEqual(stranger.post("/devices/add", {"csrf": "x"})[0], 403)

    def test_headers_and_health(self):
        status, text, headers = self.web.get("/healthz")
        self.assertEqual((status, text), (200, "ok"))
        status, _t, headers = self.web.get("/login")
        self.assertEqual(headers["X-Frame-Options"], "DENY")
        self.assertIn("default-src 'none'", headers["Content-Security-Policy"])
        self.assertEqual(headers["Cache-Control"], "no-store")
        self.assertEqual(self.web.get("/nothing-here")[0], 303)  # (signed out: to sign-in)

    def test_the_pages_own_fonts(self):
        # Lora and Patrick Hand come from the hub itself (the policy lets in no other), before signing in too
        status, _t, headers = self.web.get("/login")
        self.assertIn("font-src 'self'", headers["Content-Security-Policy"])
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        conn.request("GET", "/static/fonts/patrick-hand.woff2")
        resp = conn.getresponse()
        body = resp.read()
        conn.close()
        self.assertEqual((resp.status, resp.headers["Content-Type"], body[:4]), (200, "font/woff2", b"wOF2"))
        self.assertIn("max-age", resp.headers["Cache-Control"])
        def status_of(path):
            conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
            conn.request("GET", path)
            resp = conn.getresponse()
            resp.read()
            conn.close()
            return resp.status
        for path in ("/static/fonts/lora-400.woff2", "/static/fonts/lora-700.woff2", "/static/fonts/lora-400-italic.woff2"):
            self.assertEqual(status_of(path), 200, path)
        for bad in ("/static/fonts/nothing.woff2", "/static/fonts/../vault.js", "/static/fonts/Lora-OFL.txt"):
            self.assertNotEqual(status_of(bad), 200, bad)
        self.assertIn('src: url("/static/fonts/lora-400.woff2")', self.web.get("/setup")[1])

    def test_the_pages_as_an_app_on_the_home_screen(self):
        """A manifest, icons and a worker, so a phone offers Add to Home Screen (the owner, 2026-12-21: "make the web
        ui a PWA so users can add it to home"): all public; the worker keeps nothing; the app opens at Play, and
        someone signed out is taken on to Play once they've signed in."""
        def fetch(path, cookie=None):
            conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
            conn.request("GET", path, headers={"Cookie": cookie} if cookie else {})
            resp = conn.getresponse()
            body = resp.read()
            conn.close()
            return resp.status, resp.headers, body
        self.make_admin()
        # the hub's own manifest, and a guest's: with nobody signed in
        status, headers, body = fetch("/manifest.webmanifest")
        mine = json.loads(body)
        self.assertEqual((status, headers["Content-Type"]), (200, "application/manifest+json; charset=utf-8"))
        self.assertEqual((mine["start_url"], mine["scope"], mine["display"], mine["id"], mine["short_name"]), ("/play", "/", "standalone", "/", "GZreader"))
        self.assertEqual([s["url"] for s in mine["shortcuts"]], ["/play", "/join"])
        guest = json.loads(fetch("/join/manifest.webmanifest")[2])
        self.assertEqual((guest["start_url"], guest["scope"], guest["id"], "shortcuts" in guest), ("/join", "/", "/join", False))
        # every icon it names is there, a PNG of the size it says; one for a launcher that cuts its own shape
        self.assertEqual(sorted((i["sizes"], i["purpose"]) for i in mine["icons"]), [("192x192", "any"), ("512x512", "any"), ("512x512", "maskable")])
        for icon in mine["icons"] + [{"src": "/static/icons/apple-touch-icon.png", "sizes": "180x180"}]:
            status, headers, body = fetch(icon["src"])
            self.assertEqual((status, headers["Content-Type"], body[:8]), (200, "image/png", b"\x89PNG\r\n\x1a\n"), icon["src"])
            width, height = int.from_bytes(body[16:20], "big"), int.from_bytes(body[20:24], "big")
            self.assertEqual("%dx%d" % (width, height), icon["sizes"], icon["src"])
            self.assertIn("max-age", headers["Cache-Control"])
        for bad in ("/static/icons/nothing.png", "/static/icons/../sw.js", "/static/icons/ICON-192.PNG"):
            self.assertNotEqual(fetch(bad)[0], 200, bad)
        # the worker: the hub's own script, asked for anew each time; it keeps nothing and leaves forms and scripts alone
        status, headers, body = fetch("/sw.js")
        worker = body.decode()
        self.assertEqual((status, headers["Content-Type"], headers["Cache-Control"]), (200, "text/javascript; charset=utf-8", "no-cache"))
        # (a worker's policy is its script's: it may ask the hub for the page it was asked for, and nothing else)
        self.assertEqual(headers["Content-Security-Policy"], "default-src 'none'; connect-src 'self'")
        self.assertNotIn("caches", worker)
        self.assertIn('e.request.mode !== "navigate" || e.request.method !== "GET"', worker)
        # every page says so in its head, before signing in too; a guest's pages name the guest's manifest
        status, text, headers = Client(self.port).get("/login")
        for tag in ('<link rel="manifest" href="/manifest.webmanifest">', '<meta name="theme-color" content="#3d2b22">',
                    '<link rel="apple-touch-icon" href="/static/icons/apple-touch-icon.png">', '<meta name="apple-mobile-web-app-capable" content="yes">'):
            self.assertIn(tag, text)
        self.assertIn("manifest-src 'self'", headers["Content-Security-Policy"])
        self.assertIn("img-src 'self'", headers["Content-Security-Policy"])
        self.assertNotIn("worker-src", headers["Content-Security-Policy"])  # (no script on this page: no worker either)
        status, text, headers = Client(self.port).get("/join")
        self.assertIn('<link rel="manifest" href="/join/manifest.webmanifest">', text)
        self.assertIn('<meta name="apple-mobile-web-app-title" content="GZ games">', text)
        self.assertIn("worker-src 'self'", headers["Content-Security-Policy"])
        self.assertIn('navigator.serviceWorker.register(prefix + "/sw.js", { scope: prefix + "/" })', fetch("/static/join.js")[2].decode())
        # signed out at a Play page (where the app opens): remembered, and signing in goes on to it, once
        self.assertIn('<link rel="manifest" href="/manifest.webmanifest">', self.web.get("/play")[1])
        self.assertIn('navigator.serviceWorker.register(prefix + "/sw.js"', self.web.get("/static/play.js")[1])
        stranger = Client(self.port)
        status, _t, headers = stranger.get("/play/solo/sudoku")
        kept = [v for v in headers.get_all("Set-Cookie") or [] if v.startswith("gzhub_next=")]
        self.assertEqual((status, headers["Location"], len(kept)), (303, "/login", 1))
        self.assertIn("gzhub_next=/play/solo/sudoku; Path=/; HttpOnly; SameSite=Lax; Max-Age=900", kept[0])
        status, _t, headers = stranger.post("/login", {"username": "will", "password": "a long password"}, headers={"Cookie": "gzhub_next=/play/solo/sudoku"})
        self.assertEqual((status, headers["Location"]), (303, "/play/solo/sudoku"))
        self.assertTrue(any(v.startswith("gzhub_next=;") and "Max-Age=0" in v for v in headers.get_all("Set-Cookie")))
        # any other page isn't remembered, and nothing but a Play page is gone on to
        other = Client(self.port)
        status, _t, headers = other.get("/devices")
        self.assertEqual((status, [v for v in headers.get_all("Set-Cookie") or [] if v.startswith("gzhub_next=")]), (303, []))
        for bad in ("https://example.com/", "//example.com/play", "/devices", "/play/../devices", "/play?x=1"):
            visitor = Client(self.port)
            status, _t, headers = visitor.post("/login", {"username": "will", "password": "a long password"}, headers={"Cookie": "gzhub_next=" + bad})
            self.assertEqual((status, headers["Location"]), (303, "/"), bad)
        self.assertEqual(Client(self.port).post("/login", {"username": "will", "password": "a long password"})[2]["Location"], "/")



class Devices(HubCase):
    def setUp(self):
        super().setUp()
        self.make_admin()

    def test_enrol_check_in_last_seen(self):
        code = self.new_code()
        self.assertRegex(code, r"^[A-Z0-9]{4}-[A-Z0-9]{4}$")
        self.assertIsNone(self.hub.db.one("SELECT * FROM enrol_codes WHERE code_hash = ?", (code,)))  # (kept hashed)
        status, got = self.enrol(code.lower().replace("-", ""))
        self.assertEqual(status, 201)
        token = got["token"]
        self.assertTrue(token.startswith("gzh_") and len(token) > 40)
        self.assertEqual(got["device"]["name"], "Kitchen Kindle")
        self.assertEqual(got["owner"], "will")
        row = self.hub.db.one("SELECT * FROM devices")
        self.assertEqual(row["token_hash"], digest(token))
        # the code worked once
        status, got2 = self.enrol(code)
        self.assertEqual((status, got2), (403, {"error": "bad_code"}))
        # the portal lists it
        _s, text, _h = self.web.get("/")
        self.assertIn("Kitchen Kindle", text)
        self.assertIn("Kindle Keyboard", text)
        self.assertIn("GZreader 2026.11.26", text)
        self.assertIn("Last seen", text)
        self.assertIn("just now", text)
        self.assertIn("No accounts connected", text)
        # a check-in: what the device reports
        kindle = Client(self.port)
        self.hub.db.update_device(row["id"], last_seen=int(time.time()) - 7200)
        self.assertIn("2 hours ago", self.web.get("/")[1])
        status, got = kindle.api("/api/v1/checkin", {
            "version": "2026.11.27", "model": "Kindle Keyboard", "battery": 64, "charging": True,
            "accounts": [{"service": "books", "server": "BookOrbit", "user": "will", "host": "books.example.com", "token": "SECRET-TOKEN"},
                         {"service": "photos", "host": "photos.example.com"}]}, token)
        self.assertEqual(status, 200)
        self.assertEqual(got["device"], {"id": row["id"], "name": "Kitchen Kindle", "auto_update": False, "backup_every": "off"})
        self.assertAlmostEqual(got["time"], time.time(), delta=5)
        self.assertEqual(got["owner"], "will")
        self.hub.db.update_user(row["user_id"], display_name="Alex Rose")
        self.assertEqual(kindle.api("/api/v1/checkin", {}, token)[1]["owner"], "Alex Rose")
        _s, text, _h = self.web.get("/")
        for want in ("just now", "GZreader 2026.11.27", "<em>64% · charging</em>", "Books: BookOrbit · will · books.example.com", "Photos: photos.example.com"):
            self.assertIn(want, text)
        self.assertNotIn("SECRET-TOKEN", text)
        self.assertNotIn("SECRET-TOKEN", self.hub.db.one("SELECT accounts FROM devices")["accounts"])

    def test_health_on_its_card(self):
        """A check-in's `health`: storage, memory, firmware, uptime and the last problem in its log, shown on the card;
        low battery, a nearly full Kindle and one not seen for days are marked; nothing else of what's sent is kept."""
        _s, got = self.enrol()
        token, dev = got["token"], got["device"]["id"]
        kindle = Client(self.port)
        status, _a = kindle.api("/api/v1/checkin", {"battery": 9, "charging": False, "health": {
            "free": 150 * 1024 * 1024, "total": 3 * 1024 ** 3, "memory": 42, "firmware": "Kindle 5.16.2.1.1 (4612010043)", "uptime": 7200,
            "problem": {"level": "warning", "text": "slow: a screen repaint took 7 s (7.2 s CPU, memory 95 MB)\x00", "ago": 600},
            "token": "SECRET-TOKEN", "free_extra": "x"}}, token)
        self.assertEqual(status, 200)
        kept = json.loads(self.hub.db.device(dev)["health"])
        self.assertEqual(set(kept), {"free", "total", "memory", "firmware", "uptime", "problem"})
        self.assertAlmostEqual(kept["problem"]["at"], time.time() - 600, delta=5)  # (by the hub's clock)
        self.assertEqual(kept["problem"]["text"], "slow: a screen repaint took 7 s (7.2 s CPU, memory 95 MB)")
        _s, text, _h = self.web.get("/users/%d?s=kindles" % self.hub.db.user_by_name("will")["id"])
        for want in ('<span class="look">low battery</span>', '<span class="look">nearly full</span>', "150 MB free of 3 GB", "42 MB memory free",
                     "firmware Kindle 5.16.2.1.1 (4612010043)", "up 2 hours", "Last warning in its log, 10 minutes ago", "slow: a screen repaint took 7 s"):
            self.assertIn(want, html.unescape(text))
        self.assertNotIn("SECRET-TOKEN", text + self.hub.db.device(dev)["health"])
        self.assertIn("low battery, nearly full", html.unescape(self.web.get("/")[1]))  # (the row on the Users page too)
        # charging, room again, and silent for four days: only that
        kindle.api("/api/v1/checkin", {"battery": 9, "charging": True, "health": {"free": 2 * 1024 ** 3, "total": 3 * 1024 ** 3}}, token)
        self.hub.db.update_device(dev, last_seen=int(time.time()) - 4 * 86400)
        text = html.unescape(self.web.get("/users/%d?s=kindles" % self.hub.db.user_by_name("will")["id"])[1])
        self.assertIn('<span class="look">not seen for 4 days</span>', text)
        self.assertNotIn("low battery", text)
        self.assertNotIn("nearly full", text)
        self.assertNotIn("Last warning", text)  # (a check-in without a problem: none kept)
        # a GZreader from before this: no health, nothing changes; junk is refused quietly
        self.assertEqual(kindle.api("/api/v1/checkin", {"battery": 50}, token)[0], 200)
        self.assertEqual(json.loads(self.hub.db.device(dev)["health"])["free"], 2 * 1024 ** 3)
        self.assertEqual(kindle.api("/api/v1/checkin", {"health": {"free": -5, "memory": "lots", "problem": {"text": ""}}}, token)[0], 200)
        self.assertEqual(json.loads(self.hub.db.device(dev)["health"]), {})

    def test_actions_from_the_hub(self):
        """A card's buttons: the action waits for the device's next check-in, goes in its answer once, and how it went
        comes back with a later check-in; one of a kind waits at a time; a waiting one can be taken back."""
        _s, got = self.enrol()
        token, dev = got["token"], got["device"]["id"]
        me = self.hub.db.user_by_name("will")["id"]
        csrf = self.web.csrf()
        status, text, _h = self.web.post("/devices/%d/do" % dev, {"csrf": csrf, "action": "update"})
        self.assertEqual(status, 200)
        self.assertIn("will install an update at its next check-in", html.unescape(text))
        self.web.post("/devices/%d/do" % dev, {"csrf": csrf, "action": "update"})  # (pressed twice: still one)
        self.web.post("/devices/%d/do" % dev, {"csrf": csrf, "action": "restart"})
        self.assertEqual(self.web.post("/devices/%d/do" % dev, {"csrf": csrf, "action": "format-it"})[0], 303)  # (unknown: nothing)
        rows = self.hub.db.actions(dev)
        self.assertEqual([(r["action"], r["state"]) for r in rows], [("restart", "waiting"), ("update", "waiting")])
        text = html.unescape(self.web.get("/users/%d?s=kindles" % me)[1])
        self.assertIn("Install update</b> · waiting for its next check-in", text)
        # taken back before the device came
        self.web.post("/devices/%d/cancel" % dev, {"csrf": csrf, "id": str(rows[0]["id"])})
        kindle = Client(self.port)
        _s, answer = kindle.api("/api/v1/checkin", {"battery": 50}, token)
        update_id = rows[1]["id"]
        self.assertEqual(answer["actions"], [{"id": update_id, "action": "update"}])
        _s, answer = kindle.api("/api/v1/checkin", {"battery": 50}, token)
        self.assertNotIn("actions", answer)  # (handed over once)
        self.assertIn("Install update</b> · sent to it", html.unescape(self.web.get("/users/%d?s=kindles" % me)[1]))
        # how it went; another device's or an unknown id is ignored
        other = self.enrol()[1]
        kindle.api("/api/v1/checkin", {"actions_done": [{"id": update_id, "ok": True, "note": "already up to date (2026.11.30)"}]}, other["token"])
        self.assertEqual(self.hub.db.actions(dev)[0]["state"], "sent")
        kindle.api("/api/v1/checkin", {"actions_done": [{"id": update_id, "ok": True, "note": "already up to date (2026.11.30)"}, {"id": 999, "ok": True}, "junk"]}, token)
        row = self.hub.db.actions(dev)[0]
        self.assertEqual((row["state"], row["note"]), ("done", "already up to date (2026.11.30)"))
        text = html.unescape(self.web.get("/users/%d?s=kindles" % me)[1])
        self.assertIn("Install update</b> · done: already up to date (2026.11.30)", text)
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertIn('The Kindle "Kitchen Kindle" did as asked: install an update (already up to date (2026.11.30))', said)
        self.assertIn('will asked the Kindle "Kitchen Kindle" to install an update.', said)
        self.assertIn('will asked the Kindle "Kitchen Kindle" to restart GZreader.', said)
        self.assertIn('will took back an action for the Kindle "Kitchen Kindle".', said)
        # someone else's device: not theirs to ask
        csrf = self.web.csrf()
        self.web.post("/people/add", {"csrf": csrf, "username": "maya", "password": "maya's long password"})
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "maya's long password"})
        self.assertEqual(member.post("/devices/%d/do" % dev, {"csrf": member.csrf(), "action": "restart"})[0], 404)
        self.assertEqual(len(self.hub.db.actions(dev, 50)), 1)

    def test_an_older_database_gets_the_new_column(self):
        path = os.path.join(self.tmp.name, "old.sqlite3")
        import sqlite3
        conn = sqlite3.connect(path)
        conn.execute("CREATE TABLE devices (id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, token_hash TEXT NOT NULL UNIQUE, name TEXT NOT NULL, "
                     "model TEXT NOT NULL DEFAULT '', version TEXT NOT NULL DEFAULT '', battery INTEGER, charging INTEGER, accounts TEXT NOT NULL DEFAULT '[]', "
                     "auto_update INTEGER NOT NULL DEFAULT 0, enrolled INTEGER NOT NULL, last_seen INTEGER)")
        conn.execute("INSERT INTO devices (user_id, token_hash, name, enrolled) VALUES (1, 'x', 'Old Kindle', 1)")
        conn.commit()
        conn.close()
        db = Database(path)
        self.assertEqual(db.one("SELECT health FROM devices")["health"], "{}")
        db.close()

    def test_name_and_auto_update_both_ways(self):
        _s, got = self.enrol()
        token, dev_id = got["token"], got["device"]["id"]
        kindle = Client(self.port)
        # from the portal to the device
        self.web.post("/devices/%d/rename" % dev_id, {"csrf": self.web.csrf(), "name": "  Nook by the\nbed "})
        self.web.post("/devices/%d/auto-update" % dev_id, {"csrf": self.web.csrf(), "on": "1"})
        _s, got = kindle.api("/api/v1/checkin", {"name": "Kitchen Kindle", "auto_update": False}, token)
        self.assertEqual(got["device"], {"id": dev_id, "name": "Nook by the bed", "auto_update": True, "backup_every": "off"})
        text = self.web.get("/")[1]
        self.assertIn("Nook by the bed", text)
        self.assertIn("Automatic updates: <strong>on</strong>", text)
        self.assertIn("Turn automatic updates off", text)
        # from the device to the portal: only what it says it changed
        _s, got = kindle.api("/api/v1/checkin", {"name": "Will's Kindle", "auto_update": False, "changed": ["name"]}, token)
        self.assertEqual(got["device"], {"id": dev_id, "name": "Will's Kindle", "auto_update": True, "backup_every": "off"})
        _s, got = kindle.api("/api/v1/checkin", {"name": "ignored", "auto_update": False, "changed": ["auto_update"]}, token)
        self.assertEqual(got["device"], {"id": dev_id, "name": "Will's Kindle", "auto_update": False, "backup_every": "off"})
        self.assertIn("Will&#x27;s Kindle", self.web.get("/")[1])
        # an empty name is not a name
        self.web.post("/devices/%d/rename" % dev_id, {"csrf": self.web.csrf(), "name": "   "})
        self.assertEqual(self.hub.db.device(dev_id)["name"], "Will's Kindle")
        # a name can't bring markup into the page
        kindle.api("/api/v1/checkin", {"name": "<script>alert(1)</script>", "changed": ["name"]}, token)
        text = self.web.get("/")[1]
        self.assertNotIn("<script>", text)
        self.assertIn("&lt;script&gt;", text)

    def test_remove_leave_and_strangers(self):
        _s, got = self.enrol()
        token, dev_id = got["token"], got["device"]["id"]
        kindle = Client(self.port)
        self.assertEqual(kindle.api("/api/v1/checkin", {}, "gzh_made-up-token")[0], 401)
        self.assertEqual(kindle.api("/api/v1/checkin", {}, None)[0], 401)
        self.assertEqual(kindle.api("/api/v1/checkin", {}, token)[0], 200)
        self.web.post("/devices/%d/remove" % dev_id, {"csrf": self.web.csrf()})
        self.assertEqual(kindle.api("/api/v1/checkin", {}, token), (401, {"error": "unknown_device"}))
        self.assertNotIn('id="device-%d"' % dev_id, self.web.get("/")[1])
        # a device leaves by itself (Disconnect on the Kindle)
        _s, got = self.enrol()
        self.assertEqual(kindle.api("/api/v1/leave", {}, got["token"])[0], 200)
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM devices")["n"], 0)
        # bad requests
        self.assertEqual(kindle.api("/api/v1/enrol", {"code": "AAAA-AAAA"})[0], 403)
        status, _t, _h = kindle.request("POST", "/api/v1/enrol", body="not json", headers={"Content-Type": "application/json"})
        self.assertEqual(status, 400)
        status, _t, _h = kindle.request("POST", "/api/v1/enrol", body="x" * 70000, headers={"Content-Type": "application/json"})
        self.assertEqual(status, 400)
        status, text, _h = kindle.get("/api/v1/hub")
        self.assertEqual((status, json.loads(text)["api"]), (200, 1))

    def test_code_expires_and_guessing_stops(self):
        code = self.new_code()
        self.hub.db.run("UPDATE enrol_codes SET expires = ?", (int(time.time()) - 1,))
        self.assertEqual(self.enrol(code)[0], 403)
        for _ in range(9):
            self.enrol("ZZZZ-ZZZZ")
        self.assertEqual(self.enrol(self.new_code())[0], 429)

    def test_each_person_sees_their_own(self):
        _s, mine = self.enrol(name="Will's Kindle")
        other_id = self.hub.db.add_user("sam", "Sam", pw_hash=auth.hash_password("another long password"))
        sam = Client(self.port)
        sam.post("/login", {"username": "sam", "password": "another long password"})
        _s, theirs = self.enrol(self.new_code(sam), name="Sam's Kindle")
        self.assertEqual(self.hub.db.device(theirs["device"]["id"])["user_id"], other_id)
        sam_page = sam.get("/")[1]
        self.assertIn("Sam&#x27;s Kindle", sam_page)
        self.assertNotIn("Will&#x27;s Kindle", sam_page)
        admin_page = self.web.get("/")[1]
        self.assertIn("Sam&#x27;s Kindle", admin_page)
        self.assertIn('<section data-view="%d" hidden>' % other_id, admin_page)  # (a manager's page has everyone's, one at a time)
        self.assertIn("<h1>Sam</h1>", self.web.get("/users/%d?s=kindles" % other_id)[1])
        self.assertEqual(sam.get("/users/%d" % self.hub.db.user_by_name("will")["id"])[0], 404)  # (a member: only their own)
        # Sam can't touch Will's device; the admin can touch Sam's
        status, _t, _h = sam.post("/devices/%d/rename" % mine["device"]["id"], {"csrf": sam.csrf(), "name": "Mine now"})
        self.assertEqual(status, 404)
        self.assertEqual(self.hub.db.device(mine["device"]["id"])["name"], "Will's Kindle")
        self.web.post("/devices/%d/rename" % theirs["device"]["id"], {"csrf": self.web.csrf(), "name": "Sam's Paperwhite"})
        self.assertEqual(self.hub.db.device(theirs["device"]["id"])["name"], "Sam's Paperwhite")

    def test_the_log_has_no_secrets(self):
        code = self.new_code()
        _s, got = self.enrol(code)
        Client(self.port).api("/api/v1/checkin", {"battery": 50}, got["token"])
        text = "\n".join(self.log)
        self.assertIn("POST /api/v1/checkin 200", text)
        self.assertIn("enrol: device", text)
        for secret in (code, got["token"], self.web.cookie, "a long password"):
            self.assertNotIn(secret, text)


class ActivityLog(HubCase):
    """The Activity page: what happened, by whom, to whom, from where; a member sees only theirs; never a secret."""

    def lines(self, client=None, query=""):
        status, text, _h = (client or self.web).get("/activity" + query)
        self.assertEqual(status, 200)
        rows = re.findall(r'<tr data-kind="([a-z_]+)">.*?<td>(?:<span[^>]*>[^<]*</span>)</td><td>(.*?)</td>', text, re.S)
        return [(kind, html.unescape(said)) for kind, said in rows], text

    def test_what_is_kept_and_shown(self):
        self.make_admin()
        csrf = self.web.csrf()
        self.web.post("/people/add", {"csrf": csrf, "username": "maya", "display_name": "Maya", "password": "maya's long password"})
        maya = self.hub.db.user_by_name("maya")["id"]
        status, body = self.enrol(name="Hall Kindle")
        self.assertEqual(status, 201)
        dev = body["device"]["id"]
        self.web.post("/devices/%d/rename" % dev, {"csrf": csrf, "name": "Bedroom Kindle"})
        self.web.post("/devices/%d/move" % dev, {"csrf": csrf, "person": str(maya)})
        stranger = Client(self.port)
        stranger.post("/login", {"username": "maya", "password": "wrong guess, a long one"})
        stranger.post("/login", {"username": "nobody-here", "password": "my real password typed here"})
        Client(self.port).api("/api/v1/enrol", {"code": "AAAA-BBBB", "model": "Kindle"})
        got, text = self.lines()
        said = [line for _k, line in got]
        self.assertEqual([kind for kind, _l in got][:7], ["enrol_failed", "signin_failed", "signin_failed", "device_moved", "device_renamed", "device_joined", "device_code"])
        self.assertIn('will moved the Kindle "Bedroom Kindle" from will to Maya.', said)
        self.assertIn('will renamed the Kindle "Hall Kindle" to "Bedroom Kindle".', said)
        self.assertIn('The Kindle "Hall Kindle" joined as will\'s.', said)
        self.assertIn("A password sign-in for Maya failed.", said)
        self.assertIn("A password sign-in for an unknown user name failed.", said)  # (what was typed stays out)
        self.assertIn("will added Maya.", said)
        self.assertIn("will made the hub's first account.", said)
        self.assertIn("will signed in with a password.", said)
        for secret in ("nobody-here", "my real password", "wrong guess", "AAAA-BBBB", "maya's long password"):
            self.assertNotIn(secret, text)
            self.assertNotIn(secret, json.dumps([dict(r) for r in self.hub.db.activity()]))
        self.assertIn("127.0.0.1", text)  # (where from, for a manager)
        # the hub's own log names the kind, not the line
        self.assertIn("activity: device_moved", self.log)
        self.assertFalse(any("Bedroom" in line for line in self.log))
        # one person's lines; paging
        only, _t = self.lines(query="?person=%d" % maya)
        self.assertTrue(only and all("Maya" in line for _k, line in only))
        first = self.hub.db.activity()[3]["id"]
        older, _t = self.lines(query="?before=%d" % first)
        self.assertEqual(len(older), len(got) - 4)

    def test_a_member_sees_their_own(self):
        self.make_admin()
        csrf = self.web.csrf()
        self.web.post("/people/add", {"csrf": csrf, "username": "maya", "display_name": "Maya", "password": "maya's long password"})
        self.web.post("/people/add", {"csrf": csrf, "username": "sam", "display_name": "Sam", "password": "sam's long password"})
        sam = self.hub.db.user_by_name("sam")["id"]
        self.web.post("/people/%d/rename" % sam, {"csrf": csrf, "display_name": "Samuel"})
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "maya's long password"})
        got, text = self.lines(member)
        self.assertEqual([line for _k, line in got], ["Maya signed in with a password.", "will added Maya."])
        self.assertNotIn("Samuel", text)
        self.assertNotIn("127.0.0.1", text)  # (addresses are for managers)
        self.assertNotIn('name="person"', text)
        # (a member can't ask for someone else's)
        got, text = self.lines(member, "?person=%d" % sam)
        self.assertNotIn("Samuel", text)

    def test_the_vault_and_devices_are_logged(self):
        self.make_admin()
        csrf = self.web.csrf()
        status, body = self.enrol(name="Hall Kindle", pubkey="04" + "11" * 64)
        dev = body["device"]["id"]
        headers = {"Content-Type": "application/json", "X-CSRF-Token": csrf}
        def call(path, data):
            return self.web.request("POST", path, body=data, headers=headers)[0]
        self.assertEqual(call("/credentials/start", {"salt": "00" * 16, "iterations": 600000, "proof": "ab" * 40}), 200)
        me = self.hub.db.user_by_name("will")["id"]
        self.assertEqual(call("/credentials/person-key", {"person": me, "wrapped": "cd" * 60}), 200)
        self.assertEqual(call("/credentials/device-key", {"device": dev, "pubkey": "04" + "11" * 64, "epk": "04" + "22" * 64, "wrapped": "ef" * 60}), 200)
        self.assertEqual(call("/credentials/item", {"person": me, "service": "immich", "label": "photos.example.com", "sealed": "aa" * 40}), 200)
        self.assertEqual(call("/credentials/item/remove", {"person": me, "service": "immich"}), 200)
        Client(self.port).api("/api/v1/leave", {"leave": True}, body["token"])
        said = [line for _k, line in self.lines()[0]]
        self.assertEqual(said[:6], ['The Kindle "Hall Kindle" left the hub (will\'s).', "will removed their sign-in for Immich.",
                                    "will saved their sign-in for Immich.", 'will handed their key to the Kindle "Hall Kindle" (key %s).' % self.fingerprint("04" + "11" * 64),
                                    "will made their own vault key.", "will set up the padlock (the vault's passphrase)."])
        self.assertNotIn("aa" * 40, json.dumps([dict(r) for r in self.hub.db.activity()]))

    def fingerprint(self, pubkey):
        from gzhub.server import fingerprint
        return fingerprint(pubkey)

    def test_a_stranger_cannot_fill_it(self):
        self.make_admin()
        self.hub.NOISY_MAX = 5
        for n in range(12):
            Client(self.port).post("/login", {"username": "guess%d" % n, "password": "x"})
        failed = [r for r in self.hub.db.activity() if r["kind"] == "signin_failed"]
        self.assertEqual(len(failed), 5)
        self.assertIn("aren't kept", failed[0]["text"])

    def test_old_lines_go_and_the_proxy_is_believed_only_from_inside(self):
        db = self.hub.db
        old = db.add_activity("signin", "Long ago.", now=time.time() - 400 * 86400)
        for n in range(150):
            db.add_activity("signin", "Line %d." % n, keep_days=365)
        self.assertIsNone(db.one("SELECT id FROM activity WHERE id = ?", (old,)))
        self.make_admin()
        self.web.post("/logout", {"csrf": self.web.csrf()})
        self.web.post("/login", {"username": "will", "password": "a long password"}, headers={"X-Forwarded-For": "198.51.100.7, 203.0.113.9"})
        row = [r for r in db.activity() if r["kind"] == "signin"][0]
        self.assertEqual(row["origin"], "203.0.113.9")  # (the last hop: the one the proxy added)


class KindleBackups(HubCase):
    """A Kindle's backups: only a Kindle holding its person's key sends one; kept as a file the hub can't open; the
    last few of each Kindle; listed and taken by the person's Kindles; deleted from the page; the schedule both ways."""
    env = {"HUB_BACKUPS_KEEP": "2", "HUB_BACKUP_MAX_MB": "1"}

    def setUp(self):
        super().setUp()
        self.make_admin()
        _s, got = self.enrol(name="Will's Scribe", pubkey="04" + "11" * 64)
        self.token, self.dev = got["token"], got["device"]["id"]
        self.kindle = Client(self.port)

    def send(self, blob=b"x" * 200, token=None, **more):
        data = {"sealed": base64.b64encode(blob).decode(), "kind": "auto", "what": ["state", "statistics", "BAD WORD"]}
        data.update(more)
        return self.kindle.api("/api/v1/backups", data, token or self.token)

    def give_key(self, dev):
        self.hub.db.hand_device_key(dev, "04" + "11" * 64, "04" + "22" * 64, "ef" * 60)

    def test_kept_listed_taken_deleted(self):
        self.assertEqual(self.send(), (409, {"error": "no_key"}))  # (no key yet: it couldn't have sealed one)
        self.give_key(self.dev)
        status, got = self.send(b"sealed-bytes-1" * 10)
        self.assertEqual(status, 200)
        first = got["id"]
        row = self.hub.backups.get(first)
        with open(self.hub.backups.path(row["user_id"], first), "rb") as handle:
            self.assertEqual(handle.read(), b"sealed-bytes-1" * 10)
        self.assertEqual((row["kind"], json.loads(row["what"]), row["device_name"]), ("auto", ["state", "statistics"], "Will's Scribe"))
        self.assertEqual(os.stat(self.hub.backups.path(row["user_id"], first)).st_mode & 0o777, 0o600)
        # the last two of this Kindle are kept
        second = self.send(b"two" * 20)[1]["id"]
        third = self.send(b"three" * 20)[1]["id"]
        self.assertIsNone(self.hub.backups.get(first))
        self.assertFalse(os.path.exists(self.hub.backups.path(row["user_id"], first)))
        # listed for the person's Kindles; taken by another of theirs; and its last one's age in a check-in
        _s, other = self.enrol(name="Hall Kindle")
        status, text, _h = self.kindle.request("GET", "/api/v1/backups", headers={"Authorization": "Bearer " + other["token"]})
        listed = json.loads(text)["backups"]
        self.assertEqual([(b["id"], b["device"], b["mine"]) for b in listed], [(third, "Will's Scribe", False), (second, "Will's Scribe", False)])
        status, text, _h = self.kindle.request("GET", "/api/v1/backups/%d" % third, headers={"Authorization": "Bearer " + other["token"]})
        self.assertEqual(base64.b64decode(json.loads(text)["sealed"]), b"three" * 20)
        self.assertEqual(self.kindle.api("/api/v1/backups/%d/taken" % third, {"taken": True}, other["token"])[0], 200)
        _s, answer = self.kindle.api("/api/v1/checkin", {"battery": 50}, self.token)
        self.assertLess(answer["backup"]["ago"], 5)
        self.assertIsNone(self.kindle.api("/api/v1/checkin", {"battery": 50}, other["token"])[1]["backup"]["ago"])
        # someone else's: not found
        csrf = self.web.csrf()
        self.web.post("/people/add", {"csrf": csrf, "username": "maya", "password": "maya's long password"})
        maya = Client(self.port)
        maya.post("/login", {"username": "maya", "password": "maya's long password"})
        code = re.search(r'class="code">([A-Z0-9-]+)<', maya.post("/devices/add", {"csrf": maya.csrf()})[1]).group(1)
        theirs = self.enrol(code)[1]
        status, _t, _h = self.kindle.request("GET", "/api/v1/backups/%d" % third, headers={"Authorization": "Bearer " + theirs["token"]})
        self.assertEqual(status, 404)
        self.assertEqual(maya.post("/backups/%d/delete" % third, {"csrf": maya.csrf()})[0], 404)
        # on the page; deleted from it
        text = html.unescape(self.web.get("/users/%d?s=kindles" % self.hub.db.user_by_name("will")["id"])[1])
        self.assertIn('data-backup="%d"' % third, text)
        self.assertIn("GZreader's settings and game progress, reading statistics", text)
        self.web.post("/backups/%d/delete" % third, {"csrf": self.web.csrf()})
        self.assertIsNone(self.hub.backups.get(third))
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertIn('The Kindle "Will\'s Scribe" backed up to the hub by itself (200 B).'.replace("200 B", self.size(b"sealed-bytes-1" * 10)), said)
        self.assertTrue(any(line.startswith('The Kindle "Hall Kindle" took the backup of "Will\'s Scribe"') for line in said))
        self.assertTrue(any(line.startswith('will deleted a backup of "Will\'s Scribe"') for line in said))

    def size(self, blob):
        return pages.size_text(len(blob))

    def test_refusals_and_a_removed_kindles_backups(self):
        self.give_key(self.dev)
        self.assertEqual(self.send(b"tiny"), (400, {"error": "bad_request"}))
        self.assertEqual(self.kindle.api("/api/v1/backups", {"sealed": "not base64!"}, self.token), (400, {"error": "bad_request"}))
        status, _got = self.send(b"y" * (1024 * 1024 + 10))
        self.assertIn(status, (400, 413))  # (over HUB_BACKUP_MAX_MB: refused, by its size or the body's)
        self.assertEqual(self.hub.backups.of_device(self.dev), [])
        kept = self.send(b"z" * 300)[1]["id"]
        # the Kindle removed: its backups stay, for a new Kindle of theirs
        self.web.post("/devices/%d/remove" % self.dev, {"csrf": self.web.csrf()})
        row = self.hub.backups.get(kept)
        self.assertEqual((row["device_id"], row["device_name"]), (None, "Will's Scribe"))
        # the person removed: theirs go, files too
        csrf = self.web.csrf()
        self.web.post("/people/add", {"csrf": csrf, "username": "maya", "password": "maya's long password"})
        maya_id = self.hub.db.user_by_name("maya")["id"]
        code = re.search(r'class="code">([A-Z0-9-]+)<', self.web.post("/devices/add", {"csrf": csrf, "person": str(maya_id)})[1]).group(1)
        theirs = self.enrol(code, pubkey="04" + "11" * 64)[1]
        self.give_key(theirs["device"]["id"])
        sent = self.send(b"m" * 300, token=theirs["token"])
        self.assertEqual(sent[0], 200, sent)
        mine = sent[1]["id"]
        where = self.hub.backups.path(maya_id, mine)
        self.assertTrue(os.path.exists(where))
        self.web.post("/people/%d/remove" % maya_id, {"csrf": self.web.csrf()})
        self.assertFalse(os.path.exists(where))
        self.assertIsNone(self.hub.backups.get(mine))

    def test_how_often_both_ways(self):
        csrf = self.web.csrf()
        self.web.post("/devices/%d/backup-every" % self.dev, {"csrf": csrf, "every": "week"})
        self.web.post("/devices/%d/backup-every" % self.dev, {"csrf": csrf, "every": "hourly"})  # (not one: nothing)
        _s, answer = self.kindle.api("/api/v1/checkin", {"battery": 50}, self.token)
        self.assertEqual(answer["device"]["backup_every"], "week")
        _s, answer = self.kindle.api("/api/v1/checkin", {"backup_every": "day", "changed": ["backup_every"]}, self.token)
        self.assertEqual(answer["device"]["backup_every"], "day")
        _s, answer = self.kindle.api("/api/v1/checkin", {"backup_every": "off"}, self.token)  # (not changed there: the hub's stands)
        self.assertEqual(answer["device"]["backup_every"], "day")
        text = html.unescape(self.web.get("/users/%d?s=kindles" % self.hub.db.user_by_name("will")["id"])[1])
        self.assertIn('<option value="day" selected>Every day</option>', text)
        self.assertIn("none yet", text)
        # Back up now: an action like the others
        self.web.post("/devices/%d/do" % self.dev, {"csrf": self.web.csrf(), "action": "backup"})
        _s, answer = self.kindle.api("/api/v1/checkin", {"battery": 50}, self.token)
        self.assertEqual([a["action"] for a in answer["actions"]], ["backup"])


class HubDatabaseCopies(HubCase):
    """Copies of the hub's own database: made by a manager or each night; checked, kept to HUB_DB_BACKUPS_KEEP;
    downloaded by managers only; a copy is a database that opens with everything in it."""
    env = {"HUB_DB_BACKUPS_KEEP": "2", "HUB_DB_BACKUP_HOUR": "3"}

    def test_made_kept_downloaded(self):
        self.make_admin()
        self.assertIn("No copy yet.", self.web.get("/")[1])
        status, text, _h = self.web.post("/hub/backup-now", {"csrf": self.web.csrf()})
        self.assertEqual(status, 200)
        self.assertIn("A copy of the hub&#x27;s database was made.", text)
        copies = self.hub.dbbackups.list()
        self.assertEqual(len(copies), 1)
        where = self.hub.dbbackups.path(copies[0]["name"])
        self.assertEqual(os.stat(where).st_mode & 0o777, 0o600)
        import sqlite3
        conn = sqlite3.connect(where)
        self.assertEqual(conn.execute("SELECT username FROM users").fetchone()[0], "will")
        conn.close()
        # downloaded by a manager; a member, a stranger and a made-up name get nothing
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        conn.request("GET", "/hub/backups/" + copies[0]["name"], headers={"Cookie": "gzhub_session=" + self.web.cookie})
        resp = conn.getresponse()
        status, data, headers = resp.status, resp.read(), resp.headers
        conn.close()
        self.assertEqual((status, headers["Content-Type"]), (200, "application/vnd.sqlite3"))
        self.assertTrue(data.startswith(b"SQLite format 3"))
        self.assertIn('attachment; filename="%s"' % copies[0]["name"], headers["Content-Disposition"])
        self.assertEqual(self.web.get("/hub/backups/../hub.sqlite3")[0], 404)
        self.assertEqual(self.web.get("/hub/backups/hub-2026-01-01-000000.sqlite3")[0], 404)
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "password": "maya's long password"})
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "maya's long password"})
        self.assertNotEqual(member.get("/hub/backups/" + copies[0]["name"])[0], 200)
        self.assertNotIn("This hub", member.get("/")[1])
        self.assertNotEqual(member.post("/hub/backup-now", {"csrf": member.csrf()})[0], 200)
        self.assertEqual(len(self.hub.dbbackups.list()), 1)
        self.assertNotEqual(Client(self.port).get("/hub/backups/" + copies[0]["name"])[0], 200)
        # the last two kept
        for n in range(3):
            self.hub.dbbackups.make(now=time.time() + 10 * (n + 1))
        self.assertEqual(len(self.hub.dbbackups.list()), 2)
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertTrue(any(t.startswith("will made a copy of the hub's database") for t in said))
        self.assertTrue(any(t.startswith("will downloaded a copy of the hub's database") for t in said))

    def test_due_each_night(self):
        b = self.hub.dbbackups
        night = time.mktime((2026, 12, 1, 2, 30, 0, 0, 0, 0)) - time.timezone  # (02:30 UTC)
        self.assertFalse(b.due(night))                 # (before the hour)
        self.assertTrue(b.due(night + 3600))           # (03:30, none today)
        b.make(now=night + 3600)
        self.assertFalse(b.due(night + 4 * 3600))      # (made today)
        self.assertTrue(b.due(night + 25 * 3600))      # (the next night)
        self.hub.config.db_backup_hour = None
        self.assertFalse(b.due(night + 49 * 3600))     # (off)
        self.assertIsNone(Config({"HUB_DB_BACKUP_HOUR": "off"}).db_backup_hour)
        self.assertEqual(Config({"HUB_DB_BACKUP_HOUR": "99"}).db_backup_hour, 23)


class FamilyManager(HubCase):
    """A manager looks after the household: people, and the devices attached to them."""

    def setUp(self):
        super().setUp()
        self.make_admin()

    def add_person(self, **form):
        data = {"csrf": self.web.csrf()}
        data.update(form)
        return self.web.post("/people/add", data)

    def test_people_added_renamed_promoted_removed(self):
        status, text, _h = self.web.get("/")
        self.assertEqual(status, 200)
        self.assertIn("will · manager · signs in with a password", text)
        self.assertIn('href="/">', text)
        self.assertIn('<span class="l">Users</span></a>', text)
        self.assertEqual(self.web.get("/people")[:1] + (self.web.get("/people")[2]["Location"], ), (303, "/"))  # (the old page: to Users)
        # a child with no sign-in, and an adult with a password
        status, _t, headers = self.add_person(username="maya", display_name="Maya")
        self.assertEqual(status, 303)
        self.assertEqual(headers["Location"], "/users/%d?s=kindles" % self.hub.db.user_by_name("maya")["id"])
        self.assertEqual(self.add_person(username="sam", display_name="Sam", password="another long password")[0], 303)
        text = self.web.get("/")[1]
        self.assertIn("maya · member · no sign-in", text)
        self.assertIn("sam · member · signs in with a password", text)
        maya, sam = self.hub.db.user_by_name("maya"), self.hub.db.user_by_name("sam")
        self.assertEqual((maya["pw_hash"], maya["is_admin"], maya["display_name"]), (None, 0, "Maya"))
        # refusals
        status, text, _h = self.add_person(username="Maya")
        self.assertEqual(status, 400)
        self.assertIn("already has that user name", text)
        self.assertEqual(self.add_person(username="x")[0], 400)
        self.assertEqual(self.add_person(username="kim", password="short")[0], 400)
        self.assertEqual(self.hub.db.user_count(), 3)
        # rename, promote, a new password (which signs them out)
        sam_web = Client(self.port)
        sam_web.post("/login", {"username": "sam", "password": "another long password"})
        self.assertEqual(sam_web.get("/")[0], 200)
        self.web.post("/people/%d/rename" % sam["id"], {"csrf": self.web.csrf(), "display_name": "Samuel"})
        self.web.post("/people/%d/role" % sam["id"], {"csrf": self.web.csrf(), "manager": "1"})
        self.web.post("/people/%d/password" % sam["id"], {"csrf": self.web.csrf(), "password": "a third long password"})
        sam = self.hub.db.user(sam["id"])
        self.assertEqual((sam["display_name"], sam["is_admin"]), ("Samuel", 1))
        self.assertEqual(sam_web.get("/")[0], 303)
        self.assertEqual(sam_web.post("/login", {"username": "sam", "password": "another long password"})[0], 401)
        self.assertEqual(sam_web.post("/login", {"username": "sam", "password": "a third long password"})[0], 303)
        self.assertEqual(self.web.post("/people/%d/password" % maya["id"], {"csrf": self.web.csrf(), "password": "short"})[0], 400)
        # not to yourself: your role and your own removal need another manager
        me = self.hub.db.user_by_name("will")
        self.assertEqual(self.web.post("/people/%d/role" % me["id"], {"csrf": self.web.csrf(), "manager": "0"})[0], 400)
        self.assertEqual(self.web.post("/people/%d/remove" % me["id"], {"csrf": self.web.csrf()})[0], 400)
        self.assertEqual(self.hub.db.user(me["id"])["is_admin"], 1)
        # a removed person's devices go with them, and stop checking in
        _s, got = self.enrol(self.new_code_for(maya["id"]), name="Maya's Kindle")
        self.assertEqual(self.hub.db.device(got["device"]["id"])["user_id"], maya["id"])
        self.web.post("/people/%d/remove" % maya["id"], {"csrf": self.web.csrf()})
        self.assertIsNone(self.hub.db.user(maya["id"]))
        self.assertEqual(Client(self.port).api("/api/v1/checkin", {"battery": 1}, got["token"])[0], 401)

    def new_code_for(self, person_id, client=None):
        client = client or self.web
        _s, text, _h = client.post("/devices/add", {"csrf": client.csrf(), "person": str(person_id)})
        self.last_added = text
        return re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)

    def test_devices_for_someone_and_moved(self):
        self.add_person(username="maya", display_name="Maya")
        maya = self.hub.db.user_by_name("maya")
        me = self.hub.db.user_by_name("will")
        code = self.new_code_for(maya["id"])
        self.assertIn("joins as Maya's", self.last_added)
        _s, got = self.enrol(code, name="Maya's Kindle")
        dev_id = got["device"]["id"]
        self.assertEqual((self.hub.db.device(dev_id)["user_id"], got["owner"]), (maya["id"], "Maya"))
        text = self.web.get("/")[1]
        self.assertIn("<h1>Maya</h1>", text)
        self.assertIn('action="/devices/%d/move"' % dev_id, text)
        self.assertIn("1 Kindle<", text)
        # moved to another person; the device keeps checking in with the same token
        status, _t, headers = self.web.post("/devices/%d/move" % dev_id, {"csrf": self.web.csrf(), "person": str(me["id"])})
        self.assertEqual((status, headers["Location"]), (303, "/users/%d?s=kindles" % me["id"]))
        self.assertEqual(self.hub.db.device(dev_id)["user_id"], me["id"])
        self.assertEqual(Client(self.port).api("/api/v1/checkin", {"battery": 70}, got["token"])[0], 200)
        self.web.post("/devices/%d/move" % dev_id, {"csrf": self.web.csrf(), "person": "999"})
        self.assertEqual(self.hub.db.device(dev_id)["user_id"], me["id"])

    def test_the_devices_tab_shows_every_kindle_and_how_it_is(self):
        self.add_person(username="maya", display_name="Maya", password="another long password")
        maya = self.hub.db.user_by_name("maya")
        _s, mine = self.enrol(name="Will's Kindle", version="2026.12.14")
        _s, hers = self.enrol(self.new_code_for(maya["id"]), name="Maya's Kindle", version="2026.12.1")
        _s, quiet = self.enrol(name="Attic Kindle", version="2026.12.14")
        api = Client(self.port)
        gb = 1024 * 1024 * 1024
        self.assertEqual(api.api("/api/v1/checkin", {"battery": 82, "charging": True, "version": "2026.12.14",
                                                     "health": {"free": 2 * gb, "total": 4 * gb, "firmware": "5.16.2"}}, mine["token"])[0], 200)
        self.assertEqual(api.api("/api/v1/checkin", {"battery": 9, "version": "2026.12.1",
                                                     "health": {"free": 50 * 1024 * 1024, "total": 4 * gb}}, hers["token"])[0], 200)
        self.hub.db.update_device(quiet["device"]["id"], last_seen=time.time() - 6 * 86400)
        self.web.post("/devices/%d/do" % mine["device"]["id"], {"csrf": self.web.csrf(), "action": "restart"})
        status, text, _h = self.web.get("/devices")
        self.assertEqual(status, 200)
        self.assertIn('href="/devices"', self.web.get("/")[1])
        for name in ("Will&#x27;s Kindle", "Maya&#x27;s Kindle", "Attic Kindle"):
            self.assertIn(name, text)

        def card(dev):
            return re.search(r'<a class="card devline"[^>]*data-device="%d".*?</a>' % dev["device"]["id"], text, re.S).group(0)

        def stat(name):
            return int(re.search(r'data-stat="%s"><b>(\d+)</b>' % name, text).group(1))
        self.assertEqual((stat("kindles"), stat("on-now"), stat("seen-today"), stat("want-a-look"), stat("behind")), (3, 2, 2, 2, 1))
        own = card(mine)
        self.assertIn('data-status="on"', own)
        self.assertIn("On now", own)
        self.assertIn("82% · charging", own)
        self.assertIn("2 GB free", own)
        self.assertIn("GZreader 2026.12.14", own)
        self.assertIn("firmware 5.16.2", own)
        self.assertIn("Asked: Restart GZreader", own)
        self.assertNotIn("behind", own)
        self.assertIn('href="/users/%d?s=kindles#device-%d"' % (self.hub.db.user_by_name("will")["id"], mine["device"]["id"]), own)
        other = card(hers)
        self.assertIn("<small>Maya</small>", other)
        self.assertIn(">low battery<", other)
        self.assertIn(">nearly full<", other)
        self.assertIn(">behind<", other)
        attic = card(quiet)
        self.assertIn('data-status="quiet"', attic)
        self.assertIn("Not seen for 6 days", attic)
        # those that want a look come first; the one that's fine last
        order = [int(n) for n in re.findall(r'class="card devline"[^>]*data-device="(\d+)"', text)]
        self.assertEqual(order[-1], mine["device"]["id"])
        # the filters
        look = self.web.get("/devices?show=look")[1]
        self.assertEqual(sorted(int(n) for n in re.findall(r'data-device="(\d+)"', look)), sorted([hers["device"]["id"], quiet["device"]["id"]]))
        away = self.web.get("/devices?show=quiet")[1]
        self.assertEqual([int(n) for n in re.findall(r'data-device="(\d+)"', away)], [quiet["device"]["id"]])
        # a member sees only their own, with no owner line
        maya_web = Client(self.port)
        maya_web.post("/login", {"username": "maya", "password": "another long password"})
        status, theirs, _h = maya_web.get("/devices")
        self.assertEqual(status, 200)
        self.assertIn("Maya&#x27;s Kindle", theirs)
        self.assertNotIn("Attic Kindle", theirs)
        self.assertNotIn("<small>Maya</small>", theirs)
        # nobody signed in is sent to sign in
        self.assertEqual(Client(self.port).get("/devices")[0], 303)

    def test_the_devices_tab_with_no_kindles(self):
        status, text, _h = self.web.get("/devices")
        self.assertEqual(status, 200)
        self.assertIn("No Kindle has joined yet", text)

    def test_members_cannot_manage(self):
        self.add_person(username="sam", display_name="Sam", password="another long password")
        sam = self.hub.db.user_by_name("sam")
        me = self.hub.db.user_by_name("will")
        _s, mine = self.enrol(name="Will's Kindle")
        sam_web = Client(self.port)
        sam_web.post("/login", {"username": "sam", "password": "another long password"})
        status, _t, headers = sam_web.get("/people")
        self.assertEqual((status, headers["Location"]), (303, "/users/%d?s=kindles" % sam["id"]))
        page = sam_web.get("/")[1]
        self.assertNotIn('data-view="grid"', page)  # (no one else's card)
        self.assertNotIn("/people/add", page)
        self.assertNotIn("vault.js", page)
        self.assertNotIn('id="lock"', page)
        self.assertEqual(sam_web.post("/people/add", {"csrf": sam_web.csrf(), "username": "eve"})[0], 404)
        self.assertEqual(sam_web.post("/people/%d/role" % sam["id"], {"csrf": sam_web.csrf(), "manager": "1"})[0], 404)
        self.assertEqual(sam_web.post("/people/%d/remove" % me["id"], {"csrf": sam_web.csrf()})[0], 404)
        self.assertEqual((self.hub.db.user_count(), self.hub.db.user(sam["id"])["is_admin"]), (2, 0))
        # a member's "for someone else" is ignored: the device is theirs
        _s, text, _h = sam_web.post("/devices/add", {"csrf": sam_web.csrf(), "person": str(me["id"])})
        code = re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)
        _s, got = self.enrol(code, name="Sam's Kindle")
        self.assertEqual(self.hub.db.device(got["device"]["id"])["user_id"], sam["id"])
        # and they can't take someone else's device
        sam_web.post("/devices/%d/move" % mine["device"]["id"], {"csrf": sam_web.csrf(), "person": str(sam["id"])})
        self.assertEqual(self.hub.db.device(mine["device"]["id"])["user_id"], me["id"])


PUB = "04" + "ab" * 64    # (shaped like a P-256 public key; the hub never does arithmetic with it)
PUB2 = "04" + "cd" * 64
SEALED = "5e" * 60         # (shaped like a sealed 32-byte key: nonce 12 + 32 + tag 16)


class Vault(HubCase):
    """What the hub does for the vault: keep sealed blobs and public keys, and hand them to the right browser or device."""

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.me = self.hub.db.user_by_name("will")["id"]

    def call(self, path, body=None, client=None, csrf=None):
        client = client or self.web
        headers = {"Content-Type": "application/json", "X-CSRF-Token": client.csrf() if csrf is None else csrf}
        if body is None:
            status, text, _h = client.get(path)
        else:
            status, text, _h = client.request("POST", path, body=body, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def start(self):
        return self.call("/credentials/start", {"salt": "0a" * 16, "iterations": 600000, "proof": "5e" * 39})

    def test_the_page_and_its_script(self):
        # the vault's script is on a manager's Users page (the padlock, and a place for each sign-in)
        status, text, headers = self.web.get("/")
        self.assertEqual(status, 200)
        self.assertIn('<script src="/static/vault.js">', text)
        self.assertIn('<span id="lock"></span>', text)
        self.assertIn('data-vault="notes" data-person="%d"' % self.me, text)
        self.assertIn("script-src 'self'", headers["Content-Security-Policy"])
        self.assertIn("connect-src 'self'", headers["Content-Security-Policy"])
        self.assertNotIn("unsafe-eval", headers["Content-Security-Policy"])
        self.assertIn("script-src 'self'", self.web.get("/users/%d?s=notes" % self.me)[2]["Content-Security-Policy"])
        self.assertEqual(self.web.get("/credentials")[2]["Location"], "/")  # (the old page: to Users)
        # no other page may run a script
        self.assertNotIn("script-src", self.web.get("/games")[2]["Content-Security-Policy"])
        status, text, headers = self.web.get("/static/vault.js")
        self.assertEqual((status, headers["Content-Type"]), (200, "text/javascript; charset=utf-8"))
        self.assertIn("gzhub-vault-wrap-v1", text)
        self.assertNotIn("innerHTML", text)

    def test_passkeys_that_unlock_the_vault(self):
        cred = "AbCd-_" * 6
        add = {"credential": cred, "salt": "5a" * 32, "sealed": "c3" * 60, "name": "Will's phone"}
        self.assertEqual(self.call("/credentials/passkey", add), (409, {"error": "not_started"}))  # (no vault yet)
        self.start()
        self.assertEqual(self.call("/credentials/data")[1]["passkeys"], [])
        status, made = self.call("/credentials/passkey", add)
        self.assertEqual(status, 200)
        data = self.call("/credentials/data")[1]
        self.assertEqual(data["me"]["id"], self.me)
        [kept] = data["passkeys"]
        self.assertEqual((kept["id"], kept["credential"], kept["salt"], kept["sealed"], kept["name"], kept["used"]),
                         (made["id"], cred, "5a" * 32, "c3" * 60, "Will's phone", None))
        # the same passkey twice, and nonsense, refused
        self.assertEqual(self.call("/credentials/passkey", add), (409, {"error": "too_many"}))
        for bad in ({**add, "credential": "not base64url!" * 3}, {**add, "credential": "short"}, {**add, "salt": "5a" * 16},
                    {**add, "sealed": "c3" * 20}, {**add, "sealed": "NOT HEX"}, {**add, "credential": 7}):
            self.assertEqual(self.call("/credentials/passkey", {**bad, "credential": bad["credential"]})[0], 400, bad)
        self.assertEqual(self.call("/credentials/passkey", {**add, "credential": "Zz" * 20}, csrf="wrong")[0], 403)
        # no name: "Passkey"; a name of control characters cleaned
        self.call("/credentials/passkey", {**add, "credential": "Yy" * 20, "name": "\x00\n"})
        self.assertEqual(self.call("/credentials/data")[1]["passkeys"][1]["name"], "Passkey")
        # used: the date kept
        self.assertEqual(self.call("/credentials/passkey/used", {"id": made["id"]})[0], 200)
        self.assertIsNotNone(self.call("/credentials/data")[1]["passkeys"][0]["used"])
        # another manager's passkeys are theirs: not listed, not removable or usable from here
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya"})
        maya = self.hub.db.user_by_name("maya")["id"]
        theirs = self.hub.db.add_vault_passkey(maya, "Xx" * 20, "5a" * 32, "c3" * 60, "Maya's key")
        self.assertEqual(len(self.call("/credentials/data")[1]["passkeys"]), 2)
        self.assertEqual(self.call("/credentials/passkey/remove", {"id": theirs})[0], 404)
        self.assertEqual(self.call("/credentials/passkey/used", {"id": theirs})[0], 404)
        self.assertEqual(len(self.hub.db.vault_passkeys(maya)), 1)
        # at most ten each
        for n in range(8):
            self.assertEqual(self.call("/credentials/passkey", {**add, "credential": "Ww%02d" % n * 5})[0], 200)
        self.assertEqual(self.call("/credentials/passkey", {**add, "credential": "Vv" * 20}), (409, {"error": "too_many"}))
        # removed
        self.assertEqual(self.call("/credentials/passkey/remove", {"id": made["id"]}), (200, {}))
        self.assertNotIn(cred, [p["credential"] for p in self.call("/credentials/data")[1]["passkeys"]])
        self.assertEqual(self.call("/credentials/passkey/remove", {"id": made["id"]})[0], 404)
        # a person removed: their passkeys go too
        self.hub.db.run("DELETE FROM users WHERE id = ?", (maya,))
        self.assertEqual(self.hub.db.vault_passkeys(maya), [])
        # a member (not a manager) can't reach any of it
        self.hub.db.add_user("sam", "Sam", pw_hash=auth.hash_password("another long password"))
        sam = Client(self.port)
        sam.post("/login", {"username": "sam", "password": "another long password"})
        for path in ("/credentials/passkey", "/credentials/passkey/remove", "/credentials/passkey/used"):
            self.assertEqual(self.call(path, {**add, "credential": "Uu" * 20, "id": 1}, client=sam)[0], 404, path)
        # the script has the passkey parts, and still builds no markup from data
        text = self.web.get("/static/vault.js")[1]
        self.assertIn("gzhub-vault-passkey-v1", text)
        self.assertIn("evalByCredential", text)
        self.assertNotIn("innerHTML", text)

    def test_a_new_key_for_a_person(self):
        self.start()
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        self.call("/credentials/item", {"person": self.me, "service": "memos", "label": "notes.example.com", "sealed": "aa" * 80})
        self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "photos.example.com", "sealed": "bb" * 80})
        _s, data = self.enrol(pubkey=PUB)
        dev_id = data["device"]["id"]
        self.call("/credentials/device-key", {"device": dev_id, "pubkey": PUB, "epk": PUB2, "wrapped": SEALED})
        rev_before = self.hub.db.vault_rev(self.me)
        # what's sent must be everything they have, sealed again: no more, no less
        self.assertEqual(self.call("/credentials/person-rekey", {"person": self.me, "wrapped": "6e" * 60, "items": {"memos": "cc" * 80}, "feeds": None}),
                         (409, {"error": "changed"}))
        self.assertEqual(self.call("/credentials/person-rekey", {"person": self.me, "wrapped": "6e" * 60,
                                                                  "items": {"memos": "cc" * 80, "immich": "dd" * 80, "plex": "ee" * 80}, "feeds": None})[0], 409)
        self.assertEqual(self.call("/credentials/person-rekey", {"person": self.me, "wrapped": "6e" * 60,
                                                                  "items": {"memos": "cc" * 80, "immich": "dd" * 80}, "feeds": "ff" * 40})[0], 409)  # (no feeds kept)
        self.assertEqual(self.call("/credentials/person-rekey", {"person": self.me, "wrapped": "nope", "items": {}, "feeds": None})[0], 400)
        self.assertEqual(self.hub.db.person_key(self.me), SEALED)  # (nothing changed by those)
        status, _d = self.call("/credentials/person-rekey", {"person": self.me, "wrapped": "6e" * 60,
                                                              "items": {"memos": "cc" * 80, "immich": "dd" * 80}, "feeds": None})
        self.assertEqual(status, 200)
        self.assertEqual(self.hub.db.person_key(self.me), "6e" * 60)
        self.assertEqual({row["service"]: row["sealed"] for row in self.hub.db.vault_items(self.me)}, {"memos": "cc" * 80, "immich": "dd" * 80})
        self.assertGreater(self.hub.db.vault_rev(self.me), rev_before)  # (devices fetch again once they have the new key)
        key = self.hub.db.device_key(dev_id)
        self.assertEqual((key["pubkey"], key["wrapped"]), (PUB, None))  # (its old copy dropped: waiting to be handed the new)
        _s, seen = Client(self.port).api("/api/v1/checkin", {}, data["token"])
        self.assertEqual((seen["vault"]["key"], seen["vault"]["box"]), (False, None))
        # with feeds: those are sealed again too
        self.hub.db.set_paper_feeds(self.me, "12" * 40, 2)
        self.assertEqual(self.call("/credentials/person-rekey", {"person": self.me, "wrapped": "7e" * 60,
                                                                  "items": {"memos": "cc" * 80, "immich": "dd" * 80}, "feeds": "34" * 40})[0], 200)
        self.assertEqual(self.hub.db.paper_feeds(self.me)[:2], ("34" * 40, 2))

    def test_the_users_page_marks_what_is_kept(self):
        # what's kept at the hub shows on the page as it's drawn: a tile on the grid, a dot down the person's side
        self.start()
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        self.call("/credentials/item", {"person": self.me, "service": "memos", "label": "notes.example.com", "sealed": "dd" * 80})
        self.call("/credentials/item", {"person": self.me, "service": "calendar_links", "label": "2 calendars", "sealed": "dd" * 80})
        text = self.web.get("/")[1]
        self.assertIn('class="tile on" data-tile="%d:notes" aria-label="Notes: kept at the hub" title="notes.example.com"' % self.me, text)
        self.assertIn('class="tile on" data-tile="%d:calendar"' % self.me, text)
        self.assertIn('class="tile" data-tile="%d:photos" aria-label="Photos: not set"' % self.me, text)
        self.assertIn('class="tile" data-tile="%d:paper" aria-label="Paper: off"' % self.me, text)
        self.assertIn('<span class="dot good" data-dot="%d:notes">' % self.me, text)
        self.assertNotIn("dd" * 80, text)  # (never the sealed blob itself)
        # one page shown at a time, chosen by the address; an unknown part is their Kindles
        text = self.web.get("/users/%d?s=notes" % self.me)[1]
        self.assertIn('<section data-view="grid" hidden>', text)
        self.assertIn('<section data-view="%d">' % self.me, text)
        self.assertIn('data-panel="%d:notes"><div class="ph">' % self.me, text)
        self.assertIn('data-panel="%d:kindles" hidden>' % self.me, text)
        self.assertIn('href="/users/%d?s=notes" data-go="%d:notes" class="on"' % (self.me, self.me), text)
        self.assertIn('data-panel="%d:kindles"><div class="ph">' % self.me, self.web.get("/users/%d?s=nonsense" % self.me)[1])
        self.assertEqual(self.web.get("/users/999")[0], 404)
        # the paper's tile is whether it's on
        self.web.post("/paper/%d/save" % self.me, {"csrf": self.web.csrf(), "enabled": "1"})
        self.assertIn('class="tile on" data-tile="%d:paper" aria-label="Paper: on"' % self.me, self.web.get("/")[1])
        # a member's page: their own, without the vault's parts
        self.hub.db.add_user("sam", "Sam", pw_hash=auth.hash_password("another long password"))
        sam = Client(self.port)
        sam.post("/login", {"username": "sam", "password": "another long password"})
        text = sam.get("/")[1]
        for absent in ("data-vault=", 'data-go="%d:notes"' % self.me, "data-tile=", 'id="lock"'):
            self.assertNotIn(absent, text)
        self.assertIn('data-panel="%d:paper"' % self.hub.db.user_by_name("sam")["id"], text)

    def test_every_kind_of_sign_in_has_its_place(self):
        # each kind the vault keeps sits under one heading of a person's page, and each heading has its icon
        # (a heading without one broke every page: PinePods' Podcasts)
        from gzhub import server
        placed = [service for _c, _n, services, _w in pages.CATEGORIES for service in services]
        # (the household key is kept like a sign-in but isn't one: the Wi-Fi networks' card has it, HouseholdWifi)
        self.assertEqual(sorted(placed), sorted(s for s in server.VAULT_SERVICES if s not in server.UNLISTED))
        for cat, _name, _services, _what in pages.CATEGORIES:
            self.assertIn(cat, pages.ICONS)
        for service in server.VAULT_SERVICES:
            self.assertIn(service, server.SERVICE_NAMES)
        text = self.web.get("/")[1]
        self.assertIn('data-go="%d:podcasts"' % self.me, text)
        self.assertIn("PinePods, for the Podcasts tab.", text)

    def test_music_assistant_is_under_house(self):
        from gzhub import pages
        cats = {cat: services for cat, _name, services, _what in pages.CATEGORIES}
        self.assertEqual(cats["house"], ("homeassistant", "musicassistant"))
        self.assertEqual(cats["music"], ("plex",))

    def test_start_keys_items(self):
        status, state = self.call("/credentials/data")
        self.assertEqual((status, state["vault"]), (200, None))
        self.assertEqual(state["services"], ["grimmory", "bookorbit", "memos", "immich", "mealie", "homeassistant", "caldav", "ai_claude", "ai_openai", "calendar_links", "plex", "musicassistant", "pinepods"])
        self.assertEqual(self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "x", "sealed": SEALED})[0], 409)  # (no vault yet)
        self.assertEqual(self.start()[0], 200)
        self.assertEqual(self.start(), (409, {"error": "already_started"}))
        self.assertEqual(self.call("/credentials/data")[1]["vault"], {"salt": "0a" * 16, "iterations": 600000, "proof": "5e" * 39})
        # a person's key: once
        self.assertEqual(self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "x", "sealed": SEALED})[0], 400)  # (no key yet)
        self.assertEqual(self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})[0], 200)
        self.assertEqual(self.call("/credentials/person-key", {"person": self.me, "wrapped": "6f" * 60}), (409, {"error": "has_key"}))
        # items: a number that only goes up, replaced in place, removed
        _s, first = self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "photos.example.com", "sealed": "aa" * 80})
        _s, second = self.call("/credentials/item", {"person": self.me, "service": "memos", "label": "memos.example.com", "sealed": "bb" * 80})
        _s, third = self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "photos.example.com", "sealed": "cc" * 80})
        self.assertEqual((first["rev"], second["rev"], third["rev"]), (1, 2, 3))
        person = self.call("/credentials/data")[1]["people"][0]
        self.assertEqual(person["wrapped"], SEALED)
        self.assertEqual(person["items"], [{"service": "immich", "label": "photos.example.com", "sealed": "cc" * 80, "rev": 3},
                                           {"service": "memos", "label": "memos.example.com", "sealed": "bb" * 80, "rev": 2}])
        self.assertEqual(self.call("/credentials/item/remove", {"person": self.me, "service": "immich"})[0], 200)
        _s, fourth = self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "", "sealed": "dd" * 80})
        self.assertEqual(fourth["rev"], 4)  # (not 3 again)

    def test_refusals(self):
        self.start()
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        ok = {"person": self.me, "service": "immich", "label": "x", "sealed": "aa" * 80}
        for change in ({"service": "nonsense"}, {"sealed": "not hex"}, {"sealed": "AA" * 80}, {"sealed": "aa" * 9000}, {"sealed": "aaa"},
                       {"person": 999}, {"person": "1"}, {"person": True}):
            self.assertEqual(self.call("/credentials/item", dict(ok, **change))[0], 400, change)
        for bad in ({"salt": "zz" * 16, "iterations": 600000, "proof": "5e" * 39}, {"salt": "0a" * 16, "iterations": 10, "proof": "5e" * 39}):
            self.assertEqual(self.call("/credentials/start", bad)[0] in (400, 409), True)
        # the form token is needed, in its header
        self.assertEqual(self.call("/credentials/item", ok, csrf="made-up")[0], 403)
        self.assertEqual(self.call("/credentials/item", ok, csrf="")[0], 403)
        # members have no Credentials page at all
        self.hub.db.add_user("sam", "Sam", pw_hash=auth.hash_password("another long password"))
        sam = Client(self.port)
        sam.post("/login", {"username": "sam", "password": "another long password"})
        self.assertEqual(sam.get("/credentials")[0], 303)  # (to their own page)
        self.assertEqual(sam.get("/credentials/data")[0], 404)
        self.assertEqual(sam.get("/static/vault.js")[0], 404)
        self.assertEqual(self.call("/credentials/item", ok, client=sam)[0], 404)
        self.assertNotIn("data-vault=", sam.get("/")[1])
        # (their own page runs one script: connecting a service themselves, sealed for their Kindles: MemberConnect)
        status, text, headers = sam.get("/")
        self.assertIn('<script src="/static/connect.js">', text)
        self.assertNotIn("vault.js", text)
        self.assertEqual(Client(self.port).get("/credentials/data")[0], 303)  # (signed out)

    def test_devices_keys_and_what_a_device_gets(self):
        self.start()
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "photos.example.com", "sealed": "aa" * 80})
        # a device joins with its public key
        _s, got = self.enrol(pubkey=PUB)
        token, dev_id = got["token"], got["device"]["id"]
        kindle = Client(self.port)

        def vault():
            status, text, _h = kindle.request("GET", "/api/v1/vault", headers={"Authorization": "Bearer " + token})
            return status, json.loads(text)

        dev = self.call("/credentials/data")[1]["people"][0]["devices"][0]
        self.assertEqual((dev["pubkey"], dev["has_key"]), (PUB, False))
        self.assertRegex(dev["fingerprint"], r"^[0-9A-F]{4}-[0-9A-F]{4}$")
        # before it's handed the key: nothing to open, so nothing is sent
        self.assertEqual(vault(), (200, {"person": self.me, "device": dev_id, "key": None, "items": []}))
        _s, seen = kindle.api("/api/v1/checkin", {"battery": 50}, token)
        self.assertEqual(seen["vault"], {"rev": 1, "key": False, "person": self.me, "box": None})
        # the browser hands it the key: sealed for exactly the public key it saw
        self.assertEqual(self.call("/credentials/device-key", {"device": dev_id, "pubkey": PUB2, "epk": PUB2, "wrapped": SEALED}), (409, {"error": "key_changed"}))
        self.assertEqual(self.call("/credentials/device-key", {"device": dev_id, "pubkey": PUB, "epk": "nope", "wrapped": SEALED})[0], 400)
        self.assertEqual(self.call("/credentials/device-key", {"device": dev_id, "pubkey": PUB, "epk": PUB2, "wrapped": SEALED})[0], 200)
        self.assertEqual(vault()[1], {"person": self.me, "device": dev_id, "key": {"epk": PUB2, "wrapped": SEALED},
                                      "items": [{"service": "immich", "sealed": "aa" * 80, "rev": 1}]})
        self.assertEqual(kindle.api("/api/v1/checkin", {}, token)[1]["vault"]["key"], True)
        # a changed sign-in shows in the next check-in
        self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "photos.example.com", "sealed": "bb" * 80})
        self.assertEqual(kindle.api("/api/v1/checkin", {}, token)[1]["vault"]["rev"], 2)
        # a new key pair on the device (reset, say): the old hand-over is dropped
        kindle.api("/api/v1/checkin", {"pubkey": PUB2}, token)
        self.assertEqual(vault()[1]["key"], None)
        self.assertEqual(self.call("/credentials/data")[1]["people"][0]["devices"][0]["has_key"], False)
        kindle.api("/api/v1/checkin", {"pubkey": "04" + "zz" * 64}, token)  # (not a key: ignored)
        self.assertEqual(self.hub.db.device_key(dev_id)["pubkey"], PUB2)
        # moved to another person: their sign-ins, once their key is handed over; never the old person's
        self.call("/credentials/device-key", {"device": dev_id, "pubkey": PUB2, "epk": PUB, "wrapped": SEALED})
        other = self.hub.db.add_user("maya", "Maya")
        self.web.post("/devices/%d/move" % dev_id, {"csrf": self.web.csrf(), "person": str(other)})
        self.assertEqual(vault()[1], {"person": other, "device": dev_id, "key": None, "items": []})
        # strangers
        status, _t, _h = kindle.request("GET", "/api/v1/vault", headers={"Authorization": "Bearer gzh_made-up"})
        self.assertEqual(status, 401)
        self.assertEqual(kindle.request("GET", "/api/v1/vault")[0], 401)
        # removing a person takes their vault with them
        self.web.post("/people/%d/remove" % other, {"csrf": self.web.csrf()})
        self.assertIsNone(self.hub.db.device_key(dev_id))

    def test_a_device_sends_a_sign_in(self):
        self.start()
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        token = self.enrol(pubkey=PUB)[1]["token"]
        dev = self.hub.db.devices()[0]["id"]
        send = lambda **body: Client(self.port).api("/api/v1/vault/item", body, token)  # noqa: E731
        # not before it has been handed its person's key
        self.assertEqual(send(service="immich", label="photos.example.com", sealed=SEALED), (409, {"error": "no_key"}))
        self.call("/credentials/device-key", {"device": dev, "pubkey": PUB, "epk": PUB, "wrapped": SEALED})
        self.assertEqual(send(service="immich", label="photos.example.com", sealed=SEALED), (200, {"rev": 1}))
        item = self.hub.db.vault_items(self.me)[0]
        self.assertEqual((item["service"], item["label"], item["sealed"]), ("immich", "photos.example.com", SEALED))
        # one the hub has stays, unless the device says to replace it
        other = "ab" * 40
        self.assertEqual(send(service="immich", label="x", sealed=other), (409, {"error": "have"}))
        self.assertEqual(self.hub.db.vault_items(self.me)[0]["sealed"], SEALED)
        self.assertEqual(send(service="immich", label="x", sealed=other, replace=True), (200, {"rev": 2}))
        self.assertEqual(self.hub.db.vault_items(self.me)[0]["sealed"], other)
        # refusals
        self.assertEqual(send(service="nothing", sealed=SEALED)[0], 400)
        self.assertEqual(send(service="memos", sealed="not hex")[0], 400)
        self.assertEqual(send(service="memos", sealed="ab" * 9000)[0], 400)
        self.assertEqual(Client(self.port).api("/api/v1/vault/item", {"service": "memos", "sealed": SEALED}, "gzh_nobody")[0], 401)
        # the person's other devices are told there's something newer; another person's device can't put it there
        self.assertEqual(Client(self.port).api("/api/v1/checkin", {"battery": 5}, token)[1]["vault"],
                         {"rev": 2, "key": True, "person": self.me, "box": {"epk": PUB, "wrapped": SEALED}})
        text = "\n".join(self.log)
        self.assertIn("vault: a sign-in was sent by a device (immich)", text)
        self.assertNotIn(SEALED, text)

    def test_one_library_at_a_time(self):
        self.start()
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        kinds = lambda: sorted(item["service"] for item in self.hub.db.vault_items(self.me))  # noqa: E731
        self.call("/credentials/item", {"person": self.me, "service": "bookorbit", "label": "books.example.com", "sealed": SEALED})
        self.call("/credentials/item", {"person": self.me, "service": "memos", "label": "notes.example.com", "sealed": SEALED})
        self.assertEqual(kinds(), ["bookorbit", "memos"])
        # saving the other kind of Books takes the first away, and nothing else
        self.assertEqual(self.call("/credentials/item", {"person": self.me, "service": "grimmory", "label": "books.example.com", "sealed": SEALED})[0], 200)
        self.assertEqual(kinds(), ["grimmory", "memos"])
        # a device: the other kind counts as "the hub has one"; told to replace, it takes its place
        token = self.enrol(pubkey=PUB)[1]["token"]
        dev = self.hub.db.devices()[0]["id"]
        self.call("/credentials/device-key", {"device": dev, "pubkey": PUB, "epk": PUB, "wrapped": SEALED})
        send = lambda **body: Client(self.port).api("/api/v1/vault/item", body, token)  # noqa: E731
        self.assertEqual(send(service="bookorbit", label="b", sealed=SEALED), (409, {"error": "have"}))
        self.assertEqual(kinds(), ["grimmory", "memos"])
        self.assertEqual(send(service="bookorbit", label="b", sealed=SEALED, replace=True)[0], 200)
        self.assertEqual(kinds(), ["bookorbit", "memos"])

    def test_the_log_names_services_only(self):
        self.start()
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        self.call("/credentials/item", {"person": self.me, "service": "immich", "label": "photos.example.com", "sealed": "aa" * 80})
        text = "\n".join(self.log)
        self.assertIn("vault: started", text)
        self.assertIn("vault: a sign-in was saved (immich)", text)
        for hidden in ("aa" * 80, SEALED, "0a" * 16, "photos.example.com"):
            self.assertNotIn(hidden, text)


class MemberConnect(HubCase):
    """A member sees which services their Kindles are connected to, and connects one themselves: sealed in their browser
    for their own Kindles' keys (static/connect.js), handed to each Kindle as a "connect" action."""

    PUB = "04" + "ab" * 64

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long password"})
        self.maya = self.hub.db.user_by_name("maya")["id"]
        self.will = self.hub.db.user_by_name("will")["id"]
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(self.maya)})
        got = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), name="Maya's Kindle")[1]
        self.token, self.dev = got["token"], got["device"]["id"]
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(self.will)})
        self.wills_dev = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), name="Will's Kindle", pubkey="04" + "cd" * 64)[1]["device"]["id"]
        self.member = Client(self.port)
        self.member.post("/login", {"username": "maya", "password": "another long password"})

    def checkin(self, **body):
        return Client(self.port).api("/api/v1/checkin", body, self.token)[1]

    def send(self, body, csrf=None):
        headers = {"Content-Type": "application/json", "X-CSRF-Token": self.member.csrf() if csrf is None else csrf}
        status, text, _h = self.member.request("POST", "/connect", body=body, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def offer(self, **more):
        one = {"device": self.dev, "pub": self.PUB, "epk": "04" + "ee" * 64, "sealed": "5e" * 60}
        one.update(more)
        return one

    def test_what_a_member_sees(self):
        # no key yet: the Kindle hasn't sent one
        status, text, headers = self.member.get("/users/%d?s=books" % self.maya)
        self.assertEqual(status, 200)
        text = html.unescape(text)
        for part in ("Books", "Notes", "Photos", "Recipes", "House", "Calendar", "Music", "Podcasts", "AI", "Daily paper", "Account"):
            self.assertIn('<span class="l">%s</span>' % part, text)
        self.assertIn("Not connected on any of your Kindles.", text)
        self.assertIn("can't take a sign-in yet", text)
        self.assertNotIn("/static/vault.js", text)
        self.assertNotIn("data-vault=", text)
        # what the Kindle says it's connected to; its key
        self.checkin(pubkey=self.PUB, accounts=[{"service": "books", "server": "BookOrbit", "user": "maya", "host": "books.example.com"}])
        status, text, headers = self.member.get("/users/%d?s=books" % self.maya)
        text = html.unescape(text)
        self.assertIn("<b>Maya's Kindle</b>: BookOrbit · maya · books.example.com", text)
        self.assertIn('data-dot="%d:books"' % self.maya, text)
        self.assertIn('<span class="dot good" data-dot="%d:books">' % self.maya, text)
        self.assertIn('data-connect="bookorbit"', text)
        self.assertIn('<summary>Or Grimmory</summary>', text)
        self.assertIn("Connecting again replaces", text)
        self.assertIn('<script src="/static/connect.js">', text)
        self.assertIn(self.PUB, text)
        self.assertNotIn("cd" * 64, text)   # (not Will's Kindle's key)
        self.assertIn("script-src 'self'", headers["Content-Security-Policy"])
        # (no form: without the script nothing is sent)
        books = text[text.index('data-connect="bookorbit"'):]
        self.assertNotIn("<form", books[:books.index("</div>")])
        status, js, headers = self.member.get("/static/connect.js")
        self.assertEqual((status, headers["Content-Type"]), (200, "text/javascript; charset=utf-8"))
        self.assertIn("gzhub-vault-offer-v1", js)
        self.assertNotIn("innerHTML", js)
        # a manager's own pages: the vault as before
        self.assertIn('data-vault="notes" data-person="%d"' % self.will, self.web.get("/users/%d?s=notes" % self.will)[1])

    def test_the_fields_are_the_vaults(self):
        from gzhub import pages
        with open(os.path.join(os.path.dirname(pages.__file__), "static", "vault.js")) as f:
            vault = f.read()
        for service, (_name, fields) in pages.CONNECT_FIELDS.items():
            line = re.search(r"\n    %s: \{.*?fields: \[(.*?\])\]" % service, vault, re.S)
            self.assertTrue(line, service)
            self.assertEqual(re.findall(r'\["(\w+)"', line.group(1)), [f[0] for f in fields], service)

    def test_sent_to_the_kindle_and_connected(self):
        self.checkin(pubkey=self.PUB)
        self.assertEqual(self.send({"service": "bookorbit", "offers": [self.offer()]}, csrf="nope")[0], 403)
        self.assertEqual(self.send({"service": "bookorbit", "offers": [self.offer(pub="04" + "aa" * 64)]})[0], 400)   # (not the key the hub has)
        self.assertEqual(self.send({"service": "bookorbit", "offers": [self.offer(device=self.wills_dev, pub="04" + "cd" * 64)]})[0], 400)  # (not hers)
        self.assertEqual(self.send({"service": "calendar_links", "offers": [self.offer()]})[0], 400)
        self.assertEqual(self.send({"service": "bookorbit", "offers": [self.offer(sealed="nothex")]})[0], 400)
        self.assertEqual(self.send({"service": "bookorbit", "offers": [self.offer()]}), (200, {"sent": ["Maya's Kindle"]}))
        self.assertEqual(self.send({"service": "bookorbit", "offers": [self.offer(sealed="6f" * 60)]})[0], 200)  # (again: replaces the waiting one)
        # the Kindle's next check-in: one connect action, carrying the sealed sign-in
        actions = self.checkin()["actions"]
        self.assertEqual(len(actions), 1)
        self.assertEqual(actions[0]["action"], "connect")
        self.assertEqual((actions[0]["service"], actions[0]["epk"], actions[0]["sealed"]), ("bookorbit", "04" + "ee" * 64, "6f" * 60))
        self.assertFalse(self.checkin().get("actions"))   # (once)
        # its card says so, by the service's name
        page = html.unescape(self.member.get("/users/%d?s=kindles" % self.maya)[1])
        self.assertIn("<b>Connect BookOrbit</b> · sent to it", page)
        # how it went: the sealed sign-in isn't kept once it's taken
        self.checkin(actions_done=[{"id": actions[0]["id"], "ok": True, "note": "connected"}])
        row = self.hub.db.one("SELECT state, payload FROM device_actions WHERE id = ?", (actions[0]["id"],))
        self.assertEqual((row["state"], json.loads(row["payload"])), ("done", {"service": "bookorbit"}))
        log = " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity"))
        self.assertIn("Maya sent a sign-in for BookOrbit to \"Maya's Kindle\".", log)
        self.assertIn("did as asked: connect BookOrbit (connected)", log)
        self.assertNotIn("6f" * 10, log)

    def test_a_feed_for_their_own_paper(self):
        # her page → Daily paper: Add a feed, once her Kindle can take one
        page = html.unescape(self.member.get("/users/%d?s=paper" % self.maya)[1])
        self.assertIn("they can't take a feed yet", page)
        self.checkin(pubkey=self.PUB)
        page = html.unescape(self.member.get("/users/%d?s=paper" % self.maya)[1])
        for part in ('data-connect="paper_feed"', "<h3>Add a feed</h3>", 'data-field="url" required', 'data-field="topic"',
                     "locked in this browser for \"Maya's Kindle\" alone", "Change or remove them on your Kindle.", "static/connect.js"):
            self.assertIn(part, page)
        self.assertNotIn("<form", page[page.index("<h3>Add a feed</h3>"):page.index("data-status")])
        self.assertNotIn('data-connect="paper_feed"', html.unescape(self.web.get("/users/%d?s=paper" % self.maya)[1]))   # (a manager: the vault)
        # sent: each feed its own (two waiting, none replaced), never to another's Kindle
        self.assertEqual(self.send({"service": "paper_feed", "offers": [self.offer(device=self.wills_dev, pub="04" + "cd" * 64)]})[0], 400)
        self.assertEqual(self.send({"service": "paper_feed", "offers": [self.offer()]}), (200, {"sent": ["Maya's Kindle"]}))
        self.assertEqual(self.send({"service": "paper_feed", "offers": [self.offer(sealed="6f" * 60)]})[0], 200)
        actions = self.checkin()["actions"]
        self.assertEqual([(a["action"], a["service"], a["sealed"]) for a in actions], [("connect", "paper_feed", "5e" * 60), ("connect", "paper_feed", "6f" * 60)])
        self.assertIn("<b>Add a feed to the daily paper</b> · sent to it", html.unescape(self.member.get("/users/%d?s=kindles" % self.maya)[1]))
        self.checkin(actions_done=[{"id": actions[0]["id"], "ok": True, "note": "added to the paper"}])
        log = " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity"))
        self.assertIn("Maya sent a feed for their daily paper to \"Maya's Kindle\".", log)
        self.assertNotIn("5e" * 10, log)


class DailyPaper(HubCase):
    """Each person's daily paper: set at the hub or on a device, the same on all of that person's devices. Their own feeds only ever sealed."""

    FEEDS = "f0" * 80   # (shaped like a sealed list of feeds: the hub can't tell what's in it)
    FEEDS2 = "f1" * 90

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.me = self.hub.db.user_by_name("will")["id"]

    def checkin(self, token, **body):
        answer = Client(self.port).api("/api/v1/checkin", body, token)[1]
        # (the paper made on the hub: tested in DailyPaperOnHub)
        if isinstance(answer.get("paper"), dict):
            self.assertNotIn("list", answer["paper"])
            self.assertIs(answer["paper"].pop("edition", None), self.hub.paper.settings()["on"])
            answer["paper"].pop("controls", None)
        return answer

    def form(self, path, client=None, **fields):
        client = client or self.web
        fields["csrf"] = client.csrf()
        return client.post(path, fields)

    def call(self, path, body):
        headers = {"Content-Type": "application/json", "X-CSRF-Token": self.web.csrf()}
        status, text, _h = self.web.request("POST", path, body=body, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def with_key(self, token):
        """A device that has been handed its person's key (as the Credentials page does)."""
        dev = self.hub.db.device_by_token(token)["id"]
        if not self.hub.db.vault():
            self.call("/credentials/start", {"salt": "0a" * 16, "iterations": 600000, "proof": "5e" * 39})
            self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        Client(self.port).api("/api/v1/checkin", {"pubkey": PUB}, token)
        self.assertEqual(self.call("/credentials/device-key", {"device": dev, "pubkey": PUB, "epk": PUB, "wrapped": SEALED})[0], 200)

    def test_the_built_in_feeds_are_gzreaders(self):
        here = os.path.dirname(os.path.abspath(__file__))
        with open(os.path.join(here, "..", "..", "plugins", "gzreader.koplugin", "gzreader_daily.lua"), encoding="utf-8") as handle:
            lua = handle.read()
        block = lua[lua.index("Daily.DEFAULT_FEEDS = {"):]
        block = block[:block.index("\n}\n")]
        theirs = []
        for line in block.splitlines():
            match = re.search(r'id = "([^"]+)", topic = "([^"]+)", name = "([^"]+)", url = "https?://([^/"]+)[^"]*"(, off = true)?', line)
            if match:
                site = re.sub(r"^feeds?\.", "", re.sub(r"^www\.", "", match.group(4)))
                theirs.append((match.group(1), match.group(2), match.group(3), site, bool(match.group(5))))
        self.assertGreater(len(theirs), 10)
        self.assertEqual(theirs, paper.DEFAULT_FEEDS)
        self.assertEqual(paper.MAX_FEEDS, int(re.search(r"MAX_FEEDS = (\d+)", lua).group(1)))

    def test_the_plain_part_is_kept_to_shape(self):
        self.assertIsNone(paper.clean("x"))
        cleaned = paper.clean({"enabled": 1, "defaults": {"ars": False, "BAD ID": True, "hn": "yes"}, "feeds": [{"url": "https://example.com/a?key=K"}]})
        self.assertEqual(cleaned, {"enabled": False, "defaults": {"ars": False}})  # (no feeds: never readable here)

    def test_the_page(self):
        status, _t, headers = self.web.get("/paper")
        self.assertEqual((status, headers["Location"]), (303, "/"))  # (the old page: the paper is on each user's page now)
        status, text, headers = self.web.get("/users/%d?s=paper" % self.me)
        self.assertEqual(status, 200)
        self.assertIn('data-panel="%d:paper"><div class="ph">' % self.me, text)  # (the one shown)
        self.assertIn("not kept here yet", text)
        self.assertIn('name="d_bbc-world" value="1" checked', text)
        self.assertIn('name="d_hn" value="1">', text)  # (there to tick on)
        self.assertNotIn('name="enabled" value="1" checked', text)
        self.assertNotIn("<textarea", text)  # (their own feeds aren't typed into this page)
        self.assertIn('data-vault="paper" data-person="%d"' % self.me, text)  # (their own feeds: the vault's, in the browser)
        base = "/paper/%d" % self.me
        ticks = {"d_" + f[0]: "1" for f in paper.DEFAULT_FEEDS if not f[4]}
        del ticks["d_ars"]
        status, text, _h = self.form(base + "/save", enabled="1", d_hn="1", **ticks)
        self.assertEqual(status, 200)
        self.assertIn("Saved. will&#x27;s Kindles take it at their next check-in.", text)
        self.assertIn('name="enabled" value="1" checked', text)
        self.assertIn('name="d_ars" value="1">', text)
        self.assertIn('name="d_hn" value="1" checked', text)
        self.assertNotIn("not kept here yet", text)
        self.assertIn("None of their own feeds here.", text)
        before = self.hub.db.paper(self.me)[1]
        self.form(base + "/save", enabled="1", d_hn="1", **ticks)  # (the same again isn't a change)
        self.assertEqual(self.hub.db.paper(self.me)[1], before)
        self.assertEqual(self.web.post(base + "/save", {"enabled": "1"})[0], 403)  # (no form token)
        self.assertEqual(self.form("/paper/999/save", enabled="1")[0], 404)
        for gone in ("/add", "/remove"):
            self.assertEqual(self.form(base + gone, feeds="https://example.com/a", n="1", count="1")[0], 404)

    def test_their_own_feeds_are_only_ever_sealed(self):
        self.hub.paper.save({"on": False})  # disabling editions does not disable sealed sync
        # from the Credentials page: a sealed blob and how many, nothing else
        self.assertEqual(self.call("/credentials/paper", {"person": self.me, "sealed": self.FEEDS, "count": 2})[0], 409)  # (no vault yet)
        self.call("/credentials/start", {"salt": "0a" * 16, "iterations": 600000, "proof": "5e" * 39})
        self.assertEqual(self.call("/credentials/paper", {"person": self.me, "sealed": self.FEEDS, "count": 2})[0], 400)  # (no key for this person yet)
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        self.assertEqual(self.call("/credentials/paper", {"person": self.me, "sealed": self.FEEDS, "count": 2}), (200, {"rev": 1}))
        for bad in ({"person": self.me, "sealed": "not hex", "count": 1}, {"person": self.me, "sealed": self.FEEDS, "count": 99},
                    {"person": self.me, "sealed": "ab" * 30000, "count": 1}, {"person": 999, "sealed": self.FEEDS, "count": 1},
                    {"person": self.me, "sealed": self.FEEDS}):
            self.assertEqual(self.call("/credentials/paper", bad)[0], 400, bad)
        _s, state, _h = self.web.get("/credentials/data")
        self.assertEqual(json.loads(state)["people"][0]["paper_feeds"], self.FEEDS)
        self.assertIn("2 of their own feeds, sealed.", self.web.get("/users/%d?s=paper" % self.me)[1])
        # a member can't reach it
        self.form("/people/add", username="maya", display_name="Maya", password="another long password")
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        status, _t, _h = member.request("POST", "/credentials/paper", body={"person": self.me, "sealed": self.FEEDS2, "count": 1},
                                        headers={"Content-Type": "application/json", "X-CSRF-Token": member.csrf()})
        self.assertEqual(status, 404)
        self.assertIn("Change or remove them on your Kindle.", member.get("/")[1])   # (adding one: Add a feed, below it)
        # devices: only one that holds the key gets the sealed list, or may put one there
        token = self.enrol()[1]["token"]
        got = self.checkin(token, paper={"rev": 0, "feeds_rev": 0, "key": False})["paper"]
        self.assertEqual(got, {"rev": 0, "feeds_rev": 1})
        self.assertEqual(self.checkin(token, paper={"rev": 0, "feeds_rev": 0, "key": True, "feeds": self.FEEDS2, "count": 1}, changed=["paper_feeds"])["paper"],
                         {"rev": 0, "feeds_rev": 1})
        self.assertEqual(self.hub.db.paper_feeds(self.me), (self.FEEDS, 2, 1))
        self.with_key(token)
        vault = self.checkin(token)["vault"]
        self.assertEqual((vault["key"], vault["person"], vault["box"]), (True, self.me, {"epk": PUB, "wrapped": SEALED}))
        self.assertEqual(self.checkin(token, paper={"rev": 0, "feeds_rev": 0, "key": True})["paper"], {"rev": 0, "feeds_rev": 1, "feeds": self.FEEDS})
        self.assertEqual(self.checkin(token, paper={"rev": 0, "feeds_rev": 1, "key": True})["paper"], {"rev": 0, "feeds_rev": 1})
        # never set up with the hub's (feeds_rev 0) but bringing its own: the hub's stand
        self.assertEqual(self.checkin(token, paper={"rev": 0, "feeds_rev": 0, "key": True, "feeds": self.FEEDS2, "count": 1})["paper"]["feeds"], self.FEEDS)
        # changed on the device: taken, and the person's other device gets it
        self.assertEqual(self.checkin(token, paper={"rev": 0, "feeds_rev": 1, "key": True, "feeds": self.FEEDS2, "count": 1}, changed=["paper_feeds"])["paper"],
                         {"rev": 0, "feeds_rev": 2})
        self.assertEqual(self.hub.db.paper_feeds(self.me), (self.FEEDS2, 1, 2))
        other = self.enrol()[1]["token"]
        self.with_key(other)
        self.assertEqual(self.checkin(other, paper={"rev": 0, "feeds_rev": 0, "key": True})["paper"]["feeds"], self.FEEDS2)
        self.assertEqual(self.checkin(token, paper={"rev": 0, "feeds_rev": 2, "key": True, "feeds": "zz", "count": 1}, changed=["paper_feeds"])["paper"]["feeds_rev"], 2)
        # nothing of it in the log, and nothing readable in the database
        text = "\n".join(self.log)
        self.assertIn("paper: a person's own feeds were changed at the hub", text)
        self.assertNotIn(self.FEEDS, text)
        self.assertNotIn(self.FEEDS2, text)

    def test_a_hub_with_no_feeds_takes_a_devices(self):
        token = self.enrol()[1]["token"]
        self.with_key(token)
        self.assertEqual(self.checkin(token, paper={"rev": 0, "feeds_rev": 0, "key": True, "feeds": self.FEEDS, "count": 3})["paper"], {"rev": 0, "feeds_rev": 1})
        self.assertEqual(self.hub.db.paper_feeds(self.me), (self.FEEDS, 3, 1))

    def test_the_plain_part_both_ways(self):
        token = self.enrol()[1]["token"]
        other = self.enrol()[1]["token"]
        self.assertNotIn("paper", self.checkin(token, battery=50))  # (a GZreader from before this)
        self.assertEqual(self.checkin(token, paper={"rev": 0})["paper"], {"rev": 0, "feeds_rev": 0})
        # a Kindle that was set up before it joined: the hub has none, so it brings its own
        mine = {"enabled": True, "defaults": {"ars": False}}
        self.assertEqual(self.checkin(token, paper={"rev": 0, "state": dict(mine, feeds=[{"url": "https://news.example.com/a?key=FEED-KEY-1"}])})["paper"]["rev"], 1)
        self.assertNotIn("FEED-KEY-1", self.hub.db.paper(self.me)[0])  # (readable feeds a device might send are dropped)
        # the person's other device, also set up before: the hub's stands
        self.assertEqual(self.checkin(other, paper={"rev": 0, "state": {"enabled": False, "defaults": {}}})["paper"], {"rev": 1, "state": mine, "feeds_rev": 0})
        # changed on a device: the hub takes it, the other device gets it
        mine["defaults"]["hn"] = True
        self.assertEqual(self.checkin(other, paper={"rev": 1, "state": mine}, changed=["paper"])["paper"]["rev"], 2)
        self.assertEqual(self.checkin(token, paper={"rev": 1})["paper"], {"rev": 2, "state": mine, "feeds_rev": 0})
        self.assertEqual(self.checkin(token, paper={"rev": 2, "state": {"enabled": False}})["paper"]["rev"], 2)  # (not without saying so)
        self.assertEqual(self.checkin(token, paper={"rev": 2, "state": "x"}, changed=["paper"])["paper"]["rev"], 2)
        # changed at the hub: both get it
        self.form("/paper/%d/save" % self.me, d_nasa="1")
        got = self.checkin(token, paper={"rev": 2})["paper"]
        self.assertEqual((got["rev"], got["state"]["enabled"], got["state"]["defaults"]["nasa"], got["state"]["defaults"]["ars"]), (3, False, True, False))
        self.assertEqual(self.checkin(other, paper={"rev": 2})["paper"]["rev"], 3)

    def test_sections_set_on_the_hub_kept_through_check_ins(self):
        token = self.enrol()[1]["token"]
        mine = {"enabled": True, "defaults": {"ars": False}}
        self.assertEqual(self.checkin(token, paper={"rev": 0, "state": mine})["paper"]["rev"], 1)
        # only those turned off kept, by name
        self.assertEqual(paper.clean({"enabled": True, "defaults": {}, "sections": {"Books": False, "World": True, "": False, "x" * 41: False, "y": "no"}}),
                         {"enabled": True, "defaults": {}, "sections": {"Books": False}})
        self.assertEqual(paper.clean({"enabled": True, "defaults": {}, "sections": ["Books"]}), {"enabled": True, "defaults": {}})
        # the person's page lists the sections, each on or off; GZreader's feeds ticked on the Kindle folded under them
        page = html.unescape(self.web.get("/users/%d?s=paper" % self.me)[1])
        names = re.findall(r'name="sec_name_(\d+)" value="([^"]+)"', page)
        self.assertEqual([n for _i, n in names], ["World", "Technology", "Science", "Books", "Curiosities", "Good news"])
        self.assertIn("GZreader's feeds on their Kindle</summary>", page)
        self.assertIn('name="d_bbc-world" value="1" checked', page)
        books = dict((n, i) for i, n in names)["Books"]
        form = {"sections_form": "1", "enabled": "1"}
        for i, n in names:
            form["sec_name_" + i] = n
            if n != "Books":
                form["sec_on_" + i] = "1"
        self.form("/paper/%d/save" % self.me, **form)
        self.assertEqual(json.loads(self.hub.db.paper(self.me)[0])["sections"], {"Books": False})
        page = html.unescape(self.web.get("/users/%d?s=paper" % self.me)[1])
        self.assertIn('name="sec_on_%s" value="1"> Books' % books, page)
        self.assertIn('name="sec_on_0" value="1" checked> World', page)
        # the device takes them with the rest
        got = self.checkin(token, paper={"rev": 1})["paper"]
        self.assertEqual((got["rev"], got["state"]["sections"]), (2, {"Books": False}))
        # a device's own change: the hub takes its ticks, keeps the sections (a device's never count), and sends them back
        mine["defaults"]["hn"] = True
        got = self.checkin(token, paper={"rev": 2, "state": dict(mine, sections={"Books": True, "World": False})}, changed=["paper"])["paper"]
        self.assertEqual((got["rev"], got["state"]), (3, dict(mine, sections={"Books": False})))
        # a form from a page before the sections: they stay as they were
        self.form("/paper/%d/save" % self.me, enabled="1", d_nasa="1")
        self.assertEqual(json.loads(self.hub.db.paper(self.me)[0])["sections"], {"Books": False})
        # all on again: none kept, and a device's change is answered as before
        form["sec_on_" + books] = "1"
        self.form("/paper/%d/save" % self.me, **form)
        self.assertNotIn("sections", json.loads(self.hub.db.paper(self.me)[0]))
        got = self.checkin(token, paper={"rev": 9, "state": mine}, changed=["paper"])["paper"]
        self.assertNotIn("state", got)

    def test_readable_feeds_from_an_earlier_hub_are_scrubbed(self):
        old = json.dumps({"enabled": True, "defaults": {"ars": False}, "feeds": [{"url": "https://news.example.com/a?key=FEED-KEY-1", "on": True}]})
        self.hub.db.run("INSERT INTO papers (user_id, state, rev) VALUES (?, ?, 4)", (self.me, old))
        paper.scrub(self.hub.db)
        state, rev = self.hub.db.paper(self.me)
        self.assertEqual((json.loads(state), rev), ({"enabled": True, "defaults": {"ars": False}}, 5))
        self.hub.db.conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        with open(self.hub.config.db_path, "rb") as handle:
            self.assertNotIn(b"FEED-KEY-1", handle.read())

    def test_each_person_their_own(self):
        self.form("/people/add", username="maya", display_name="Maya", password="another long password")
        maya = self.hub.db.user_by_name("maya")["id"]
        self.assertIn('id="paper-%d"' % maya, self.web.get("/")[1])
        self.form("/paper/%d/save" % maya, enabled="1")
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(maya)})
        hers = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1))[1]["token"]
        mine = self.enrol()[1]["token"]
        self.assertEqual(self.checkin(hers, paper={"rev": 0})["paper"]["state"]["enabled"], True)
        self.assertEqual(self.checkin(mine, paper={"rev": 0})["paper"], {"rev": 0, "feeds_rev": 0})
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        text = member.get("/")[1]
        self.assertIn('id="paper-%d"' % maya, text)
        self.assertNotIn('id="paper-%d"' % self.me, text)
        self.assertEqual(self.form("/paper/%d/save" % self.me, client=member, enabled="1")[0], 404)
        self.assertEqual(self.hub.db.paper(self.me), (None, 0))
        self.assertEqual(self.form("/paper/%d/save" % maya, client=member)[0], 200)
        self.form("/people/%d/remove" % maya)
        self.assertEqual(self.hub.db.paper(maya), (None, 0))


class GameServer(HubCase):
    """The hub as a game server: totals, messages, and games as numbered lists of events. The rules are the devices'."""

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long password"})
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "sam", "display_name": "Sam"})
        self.ids = {name: self.hub.db.user_by_name(name)["id"] for name in ("will", "maya", "sam")}
        self.tokens = {name: self.device_of(name) for name in ("will", "maya", "sam")}

    def device_of(self, name):
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(self.ids[name])})
        return self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1))[1]["token"]

    def call(self, who, path, data=None):
        headers = {"Authorization": "Bearer " + self.tokens[who], "Content-Type": "application/json"}
        client = Client(self.port)
        status, text, _h = client.request("GET" if data is None else "POST", path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def maya_web(self):
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        return member

    def test_the_games_page_and_a_games_page(self):
        """Games by what they want, what happened in them lately in words, a game's page; a manager sees every game."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        bingo = self.call("maya", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"rules": 1, "deck": {"size": 75}, "every": 8}})[1]["game"]
        self.call("sam", "/api/v1/games/%d/join" % bingo["id"], {"join": True})
        self.assertEqual(self.call("sam", "/api/v1/games/%d/draw" % bingo["id"], {})[0], 200)
        mancala = self.call("sam", "/api/v1/games", {"kind": "mancala", "players": [maya], "turn": maya, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        self.call("sam", "/api/v1/games/%d/glance" % mancala["id"], {"glance": {"scores": {str(maya): 12, str(sam): 9}}})
        # maya: her turn first, the Bingo room she's in going on; the feed in words
        member = self.maya_web()
        text = html.unescape(member.get("/games")[1])
        self.assertLess(text.index('data-shelf="yours"'), text.index('data-shelf="on"'))
        self.assertIn('data-game="%d"' % mancala["id"], text[text.index('data-shelf="yours"'):text.index('data-shelf="on"')])
        # the activity: its heading, and a card of its own height that scrolls (not the whole page)
        self.assertIn("Activity</h2>", text)
        self.assertNotIn("Lately</h2>", text)
        self.assertRegex(text, r"aside\.feed ul\.feed \{ max-height: [^}]*overflow-y: auto")
        self.assertRegex(text, r"Ball \d+ called\.")
        self.assertIn("Sam joined.", text)
        self.assertIn("<span>Maya</span><b>12</b>", text)
        self.assertNotIn('id="game-settings"', text)  # (the household's settings: managers')
        # will (a manager) sees both, though he plays in neither; his own page for each
        text = html.unescape(self.web.get("/games")[1])
        self.assertIn('data-game="%d"' % bingo["id"], text)
        self.assertIn('data-game="%d"' % mancala["id"], text)
        self.assertIn('id="game-settings"', text)
        page = html.unescape(self.web.get("/games/%d" % bingo["id"])[1])
        self.assertIn("Room and settings", page)
        self.assertIn('name="every" inputmode="numeric" value="8"', page)
        # a game maya can't see: not hers, not open
        private = self.call("will", "/api/v1/games", {"kind": "mancala", "players": [sam], "turn": will, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        self.assertEqual(member.get("/games/%d" % private["id"])[0], 404)
        self.assertNotIn('data-game="%d"' % private["id"], member.get("/games")[1])

    def test_mosaic_played_on_the_hub(self):
        """Mosaic for two: a seed for both, moves taken in turn, the move in words on the game's page."""
        maya, sam = self.ids["maya"], self.ids["sam"]
        game = self.call("maya", "/api/v1/games", {"kind": "mosaic", "open": True, "turn": maya, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        gid = game["id"]
        self.assertIsInstance(game["hub_seed"], int)
        joined = self.call("sam", "/api/v1/games/%d/join" % gid, {"join": True})[1]["game"]
        self.assertEqual(joined["hub_seed"], game["hub_seed"])  # (the same tiles on both Kindles)
        # sam can't move first; maya can, then it's sam's
        self.assertEqual(self.call("sam", "/api/v1/games/%d/events" % gid, {"kind": "move", "after": 1, "body": {"from": 1, "kind": 2, "row": 1}, "turn": maya})[1],
                         {"error": "not_your_turn"})
        status, _got = self.call("maya", "/api/v1/games/%d/events" % gid, {"kind": "move", "after": 1, "body": {"from": 3, "kind": 2, "row": 1}, "turn": sam})
        self.assertEqual(status, 200)
        self.assertEqual(self.hub.games.game(gid)["turn"], sam)
        self.call("maya", "/api/v1/games/%d/glance" % gid, {"glance": {"scores": {str(maya): 0, str(sam): 0}, "round": 1}})
        page = html.unescape(self.maya_web().get("/games/%d" % gid)[1])
        self.assertIn("Maya took tiles from tray 3 for row 1.", page)
        self.assertIn("Mosaic", page)

    def test_a_room_opened_closed_changed_and_closed(self):
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        room = self.call("maya", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"rules": 1, "deck": {"size": 75}, "every": 8}})[1]["game"]
        rid = room["id"]
        member = self.maya_web()  # (its maker)
        # closed to new players: Sam can't come in now
        self.assertEqual(member.post("/games/%d/shut" % rid, {"csrf": member.csrf()})[0], 200)
        self.assertEqual(self.call("sam", "/api/v1/games/%d/join" % rid, {"join": True}), (404, {"error": "not_found"}))
        member.post("/games/%d/open" % rid, {"csrf": member.csrf()})
        self.assertEqual(self.call("sam", "/api/v1/games/%d/join" % rid, {"join": True})[0], 200)
        # settings: the pace changed live (the hub's own draws follow it), too few seats refused
        status, text, _h = member.post("/games/%d/settings" % rid, {"csrf": member.csrf(), "every": "20", "seats": "4"})
        self.assertEqual(status, 200)
        got = self.hub.games.game(rid)
        self.assertEqual((got["setup"]["every"], got["seats"]), (20, 4))
        self.call("sam", "/api/v1/games/%d/draw" % rid, {})
        first = self.hub.games.last_draw(rid)
        self.assertAlmostEqual(self.hub.games.auto(rid, now=first + 5), 15, delta=0.01)
        self.assertEqual(member.post("/games/%d/settings" % rid, {"csrf": member.csrf(), "seats": "1"})[0], 400)
        self.assertEqual(member.post("/games/%d/settings" % rid, {"csrf": member.csrf(), "every": "500"})[0], 400)
        # someone else who isn't a manager: not theirs to change
        sam_web = Client(self.port)
        self.hub.db.update_user(sam, pw_hash=auth.hash_password("sam's long password"))
        sam_web.post("/login", {"username": "sam", "password": "sam's long password"})
        self.assertEqual(sam_web.post("/games/%d/shut" % rid, {"csrf": sam_web.csrf()})[0], 404)
        # what the Kindles see: the hub's events
        _s, events = self.call("sam", "/api/v1/games/%d/events?after=0" % rid)
        kinds = [(e["kind"], e["body"]) for e in events["events"] if e["kind"] in ("lobby", "settings")]
        self.assertEqual(kinds, [("lobby", {"open": False}), ("lobby", {"open": True}), ("settings", {"every": 20, "seats": 4})])
        # a manager closes it: over for everyone, nobody winning
        self.assertEqual(self.web.post("/games/%d/close" % rid, {"csrf": self.web.csrf()})[0], 200)
        got = self.hub.games.game(rid)
        self.assertEqual((got["state"], got["result"]), ("over", {"by": will, "closed": True}))
        self.assertEqual(self.call("sam", "/api/v1/games/%d/draw" % rid, {}), (409, {"error": "over"}))
        page = html.unescape(self.web.get("/games/%d" % rid)[1])
        self.assertIn("will closed the game.", page)
        self.assertIn("Maya changed the settings: a ball every 20 seconds, 4 seats.", page)
        self.assertNotIn("Room and settings", page)  # (over: nothing to change)
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertIn("will closed a game of Bingo (game %d)." % rid, said)
        self.assertIn("Maya closed the Bingo room to new players (game %d)." % rid, said)

    def test_a_game_closed_from_your_games(self):
        """Your games on a Kindle (the owner, 2026-12-21: "close games from the your games menu"): whoever started a
        game, or a manager of the hub, closes it: over for everyone, with nobody winning. The list says which games
        are theirs to close (`may_close`)."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        gid = self.call("maya", "/api/v1/games", {"kind": "mancala", "players": [sam], "turn": maya, "setup": {"rules": 1, "seats": 2}})[1]["game"]["id"]
        path = "/api/v1/games/%d" % gid

        def may(who, game_id=gid):
            return {x["id"]: x["may_close"] for x in self.call(who, "/api/v1/games")[1]["games"]}.get(game_id)
        self.assertEqual((may("maya"), may("sam"), may("will")), (True, False, None))  # (its maker; a player who isn't; not in Will's list)
        self.assertEqual((self.call("maya", path)[1]["game"]["may_close"], self.call("sam", path)[1]["game"]["may_close"]), (True, False))
        # a player who didn't start it can't, a manager who can't see it gets nothing of it, and nothing changes
        self.assertEqual(self.call("sam", path + "/close", {"close": True}), (409, {"error": "not_closer"}))
        self.assertEqual(self.call("will", path + "/close", {"close": True}), (404, {"error": "not_found"}))
        self.assertEqual(self.hub.games.game(gid)["state"], "playing")
        # Maya closes her own: over, nobody's
        status, got = self.call("maya", path + "/close", {"close": True})
        self.assertEqual((status, got["game"]["state"], got["game"]["result"]), (200, "over", {"by": maya, "closed": True}))
        self.assertEqual(self.call("maya", path + "/close", {"close": True}), (409, {"error": "over"}))
        self.assertEqual((may("maya"), may("sam")), (False, False))  # (over: nothing to close)
        # the other's Kindle hears it with its next news, and no more moves are taken
        events = self.call("sam", path + "/events?after=0")[1]
        self.assertEqual(([(e["kind"], e["by"]) for e in events["events"] if e["kind"] == "closed"], events["state"]), ([("closed", maya)], "over"))
        self.assertEqual(self.call("sam", path + "/events", {"kind": "move", "after": events["seq"], "body": {"pit": 1}, "turn": maya}), (409, {"error": "over"}))
        # a manager closes anyone's game that's in their list (an open room of Maya's); someone else doesn't
        room = self.call("maya", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"rules": 1, "deck": {"size": 75}}})[1]["game"]["id"]
        self.assertEqual((may("will", room), may("sam", room), may("maya", room)), (True, False, True))
        # …but not a friend handed the manager's Kindle: a guest is never a manager
        zoe = self.guest("will", "Zoë", "/api/v1/people")[1]["me"]
        listed = {x["id"]: x["may_close"] for x in self.guest("will", "Zoë", "/api/v1/games")[1]["games"]}
        self.assertEqual((listed.get(room), self.guest("will", "Zoë", "/api/v1/games/%d/close" % room, {"close": True})), (False, (409, {"error": "not_closer"})))
        self.assertEqual(self.call("sam", "/api/v1/games/%d/close" % room, {"close": True}), (409, {"error": "not_closer"}))
        self.assertEqual(self.call("will", "/api/v1/games/%d/close" % room, {"close": True})[0], 200)
        self.assertEqual(self.hub.games.game(room)["result"], {"by": will, "closed": True})
        # a guest closes a game they started themselves
        theirs = self.guest("will", "Zoë", "/api/v1/games", {"kind": "mancala", "open": True, "turn": zoe, "setup": {"rules": 1, "seats": 2}})[1]["game"]["id"]
        self.assertEqual(self.guest("will", "Zoë", "/api/v1/games/%d/close" % theirs, {"close": True})[0], 200)
        # a game that isn't there; and the activity log says who closed what, and from where
        self.assertEqual(self.call("maya", "/api/v1/games/99999/close", {"close": True}), (404, {"error": "not_found"}))
        said = [r["text"] for r in self.hub.db.activity()]
        self.assertTrue("Maya closed a game of Mancala (game %d) from a Kindle." % gid in said and "will closed a game of Bingo (game %d) from a Kindle." % room in said, said[:6])

    def test_a_games_page_shows_its_board(self):
        """A game's page draws what its events say: Word Tiles' board and words, Battleship's seas, Hangman's word,
        Bingo's balls, Mancala's pits, a challenge's times; and a Details card. Nothing kept is shown before the end."""
        from gzhub import boards
        will, maya = self.ids["will"], self.ids["maya"]

        def page(gid):
            return html.unescape(self.web.get("/games/%d" % gid)[1])

        def events(gid):
            return "/api/v1/games/%d/events" % gid
        # Word Tiles: READER across the middle, then DESK down from its D, its S a blank
        wt = self.call("will", "/api/v1/games", {"kind": "wordtiles", "players": [maya], "turn": will, "setup": {"rules": 1, "seats": 2, "hands": True,
                                                                                                           "deck": {"items": list("READERDESKAAAAAAAA")}}})[1]["game"]
        first = [{"i": 7 * 15 + c, "l": letter} for c, letter in zip(range(5, 11), "READER")]
        self.assertEqual(self.call("will", events(wt["id"]), {"kind": "move", "after": 0, "body": {"type": "play", "tiles": first}, "turn": maya})[0], 200)
        second = [{"i": 8 * 15 + 8, "l": "E"}, {"i": 9 * 15 + 8, "l": "S", "b": True}, {"i": 10 * 15 + 8, "l": "K"}]
        self.assertEqual(self.call("maya", events(wt["id"]), {"kind": "move", "after": 1, "body": {"type": "play", "tiles": second}, "turn": will})[0], 200)
        self.assertEqual(self.call("will", events(wt["id"]), {"kind": "move", "after": 2, "body": {"type": "pass"}, "turn": maya})[0], 200)
        text = page(wt["id"])
        self.assertIn('data-board="wordtiles"', text)
        self.assertIn("How it stands", text)
        self.assertEqual(text.count('class="wtile'), 9)
        self.assertEqual(text.count('class="wtile new'), 3)                    # (the last play's tiles)
        self.assertIn('<td class="wtile new blank">S</td>', text)
        self.assertIn("Words played (2)", text)
        self.assertLess(text.index("<b>DESK</b>"), text.index("<b>READER</b>"))  # (newest first)
        self.assertIn("3W", text)
        board, plays, last = boards.wordtiles_plays([{"kind": "move", "by": 1, "body": {"type": "play", "tiles": [{"i": 113, "l": "a"}, {"i": 999, "l": "B"},
                                                                                                                 {"i": 114, "l": "??"}, {"i": True, "l": "C"}]}}])
        self.assertEqual((board, plays[0]["word"], last), ({113: ("A", False)}, "A", {113}))  # (tiles off the board or not a letter: left out)
        self.assertEqual(len(boards.BONUS), 48)
        # the Details card: when, how long, each player's turns
        self.assertIn('id="details"', text)
        self.assertIn("<dt>Turns</dt><dd>will 2, Maya 1</dd>", text)
        self.assertIn("<dt>Going for</dt>", text)
        # Battleship: shots on each sea; the fleets only once it's over
        bs = self.call("will", "/api/v1/games", {"kind": "battleship", "players": [maya], "turn": will, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        self.call("will", events(bs["id"]), {"kind": "fleet", "body": {"ships": 5}, "keep": {"1": 5, "2": 5, "50": 3}})
        self.call("maya", events(bs["id"]), {"kind": "fleet", "body": {"ships": 5}, "keep": {"34": 5, "35": 5, "77": 2}})
        self.call("will", events(bs["id"]), {"kind": "move", "after": 2, "body": {"at": 34}, "probe": {"of": maya, "key": "34"}, "turn": maya})
        self.call("maya", events(bs["id"]), {"kind": "move", "after": 3, "body": {"at": 9}, "probe": {"of": will, "key": "9"}, "turn": will})
        self.call("will", events(bs["id"]), {"kind": "move", "after": 4, "body": {"at": 35}, "probe": {"of": maya, "key": "35"}, "turn": maya})
        text = page(bs["id"])
        mayas = text[text.index('data-sea="%d"' % maya):]
        wills = text[text.index('data-sea="%d"' % will):text.index('data-sea="%d"' % maya)]
        self.assertEqual((mayas.count('class="sunk"'), mayas.count('class="miss"'), wills.count('class="miss"'), text.count('class="ship"')), (2, 0, 1, 0))
        self.assertIn("sunk: Destroyer", mayas)
        self.assertIn("The ships aren't shown while the game is on", text)
        self.call("will", events(bs["id"]), {"kind": "end", "body": {"winner": will}, "over": {"winner": will}})
        text = page(bs["id"])
        self.assertEqual(text.count('class="ship"'), 4)                        # (what was left: Will's three, Maya's one)
        self.assertIn("How it ended", text)
        self.assertIn("<dt>Result</dt><dd>will won</dd>", text)
        # Hangman: the dashes, the wrong letters; the word once it's over
        hm = self.call("will", "/api/v1/games", {"kind": "hangman", "players": [maya], "setup": {"rules": 1, "seats": 4}})[1]["game"]
        self.assertIn("will hasn't chosen the word yet.", page(hm["id"]))
        self.call("will", events(hm["id"]), {"kind": "word", "body": {"len": 3, "gaps": []}, "keep": {"C": [1], "A": [2], "T": [3]}})
        self.call("maya", events(hm["id"]), {"kind": "move", "after": 1, "body": {"l": "A"}, "probe": {"of": will, "key": "A"}, "turn": maya})
        self.call("maya", events(hm["id"]), {"kind": "move", "after": 2, "body": {"l": "Z"}, "probe": {"of": will, "key": "Z"}, "turn": maya})
        text = page(hm["id"])
        self.assertIn('<span class="l"></span><span class="l">A</span><span class="l"></span>', text)
        self.assertIn("<b>1 of 6</b> wrong letters: Z", text)
        self.assertNotIn(">C</span>", text)
        self.assertIn("Guesses (2)", text)
        self.call("maya", events(hm["id"]), {"kind": "resign", "body": {"by": maya}, "over": {"winner": will, "resigned": maya}})
        text = page(hm["id"])
        self.assertIn('<span class="l late">C</span><span class="l">A</span><span class="l late">T</span>', text)
        self.assertIn("<dt>Result</dt><dd>Maya gave up</dd>", text)
        # Five Letters with two: each player's guesses as the hub marked them; the words once it's over
        fl = self.call("will", "/api/v1/games", {"kind": "wordguess", "players": [maya], "setup": {"rules": 1, "seats": 2, "tries": 6}})[1]["game"]
        self.call("will", events(fl["id"]), {"kind": "word", "body": {"len": 5}, "keep": {"w": {"match": "CRANE"}}})
        text = page(fl["id"])
        self.assertTrue('data-board="wordguess"' in text and "<b>Maya</b> hasn't chosen a word yet." in text, "who has still to choose")
        self.call("maya", events(fl["id"]), {"kind": "word", "body": {"len": 5}, "keep": {"w": {"match": "TOOTH"}}})
        self.call("will", events(fl["id"]), {"kind": "move", "after": 2, "body": {"g": "TOUCH"}, "probe": {"of": maya, "key": "w", "match": "TOUCH"}})
        self.call("maya", events(fl["id"]), {"kind": "move", "after": 3, "body": {"g": "CROWN"}, "probe": {"of": will, "key": "w", "match": "CROWN"}})
        self.call("will", events(fl["id"]), {"kind": "move", "after": 4, "body": {"g": "TOOTH"}, "probe": {"of": maya, "key": "w", "match": "TOOTH"}})
        text = page(fl["id"])
        wills = text[text.index('data-five="%d"' % will):text.index('data-five="%d"' % maya)]
        mayas = text[text.index('data-five="%d"' % maya):]
        self.assertTrue("<b>will</b> at Maya's word · got it in 2" in wills and '<tr><td class="g">T</td><td class="g">O</td><td class="n">U</td><td class="n">C</td><td class="g">H</td></tr>' in wills,
                        "Will's guesses with the hub's marks")
        self.assertTrue("<b>Maya</b> at will's word · 1 guess so far" in mayas and '<td class="y">N</td>' in mayas, "Maya's")
        self.assertTrue("CRANE" not in text and "The hub shows the words to nobody until the game is over." in text, "the game on: no word that's still hidden")
        said = text[text.index("guessed TOOTH") - 40:text.index("guessed TOOTH") + 40] if "guessed TOOTH" in text else text[-300:]
        self.assertTrue("will guessed TOOTH: that&#x27;s it." in text or "will guessed TOOTH: that's it." in text, "what happened, said: %r" % said)
        self.assertTrue("will guessed TOUCH: 3 in place." in text and "Maya guessed CROWN: 2 in place, 1 elsewhere." in text, "…a guess's marks, as the Kindles say them")
        self.call("maya", events(fl["id"]), {"kind": "resign", "body": {"by": maya}, "over": {"winner": will, "resigned": maya}})
        text = page(fl["id"])
        self.assertTrue("at Maya's word (TOOTH) · got it in 2" in text and "at will's word (CRANE) · 1 guess so far" in text and "until the game is over" not in text,
                        "over: both words shown")
        # Mancala: sown again from the moves (pit 3: the last stone in the store, the same player again)
        ma = self.call("will", "/api/v1/games", {"kind": "mancala", "players": [maya], "turn": will, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        self.call("will", events(ma["id"]), {"kind": "move", "after": 0, "body": {"pit": 3}, "turn": will})
        self.call("will", events(ma["id"]), {"kind": "move", "after": 1, "body": {"pit": 6}, "turn": maya})
        got = self.hub.games.events(ma["id"], 0)
        pits, done = boards.mancala_pits(self.hub.games.game(ma["id"]), got)
        self.assertEqual((pits[1:], done), ([4, 4, 0, 5, 5, 0, 2, 5, 5, 5, 5, 4, 4, 0], 2))
        self.assertIn('data-board="mancala"', page(ma["id"]))
        self.assertIsNone(boards.mancala_pits(self.hub.games.game(ma["id"]), got + [{"kind": "move", "by": will, "body": {"pit": 1}}]))  # (not Will's turn)
        # Bingo: the balls called
        bingo = self.call("maya", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"rules": 1, "deck": {"size": 75}}})[1]["game"]
        self.call("maya", "/api/v1/games/%d/draw" % bingo["id"], {"count": 3})
        text = page(bingo["id"])
        self.assertEqual(text.count('class="called"'), 3)
        self.assertIn("3 of 75 called", text)
        # a game with no board here (Mosaic) still has its Details; events that can't be followed draw nothing
        mo = self.call("will", "/api/v1/games", {"kind": "mosaic", "players": [maya], "turn": will, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        text = page(mo["id"])
        self.assertNotIn('id="board"', text)
        self.assertIn('id="details"', text)
        self.assertEqual(boards.board_html({"kind": "battleship", "players": None, "state": "playing"}, [], {}), "")

    def test_a_persons_stats(self):
        """Each person has a page of stats: what the hub saw of their games with people (won, lost, by game, against
        each person, the latest) and the totals their Kindles send. Someone off the leaderboard: themselves and managers only."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]

        def game(kind, maker, other, winner=None, closed=False, resigned=None):
            made = self.call(maker, "/api/v1/games", {"kind": kind, "players": [self.ids[other]], "turn": self.ids[maker], "setup": {"rules": 1, "seats": 2}})[1]["game"]
            if closed:
                self.hub.games.close(made["id"], self.ids[maker])
            elif winner is not None:
                over = {"winner": winner}
                if resigned:
                    over["resigned"] = resigned
                self.call(maker, "/api/v1/games/%d/events" % made["id"], {"kind": "end", "body": {}, "over": over})
            return made["id"]
        game("mancala", "will", "maya", will)
        game("mancala", "maya", "will", maya)
        game("mancala", "will", "maya", 0)                       # (a draw)
        last = game("battleship", "will", "sam", will)
        game("battleship", "will", "sam")                        # (going on)
        game("mancala", "will", "maya", closed=True)             # (closed on the hub: not a game played)
        self.call("will", "/api/v1/games", {"kind": "mancala", "open": True, "turn": will, "setup": {"rules": 1, "seats": 2}})  # (a room nobody joined)
        stats = self.hub.games.person_stats(will)
        self.assertEqual({k: stats["online"][k] for k in ("played", "won", "lost", "drawn", "going")}, {"played": 4, "won": 2, "lost": 1, "drawn": 1, "going": 2})
        self.assertEqual(stats["online"]["kinds"], {"mancala": {"played": 3, "won": 1, "lost": 1, "drawn": 1}, "battleship": {"played": 1, "won": 1, "lost": 0, "drawn": 0}})
        self.assertEqual(stats["versus"], [{"id": maya, "played": 3, "won": 1, "lost": 1}, {"id": sam, "played": 1, "won": 1, "lost": 0}])
        self.assertEqual((stats["recent"][0]["id"], stats["recent"][0]["how"], len(stats["recent"])), (last, "won", 4))
        self.assertEqual(self.hub.games.person_stats(maya)["online"]["won"], 1)
        # what the Kindles sent
        self.call("will", "/api/v1/checkin", {"game_stats": {"cross": {"played": 12, "week": "x", "wk": 3, "best": 185}, "all": {"played": 40, "run": 5, "best_run": 9, "trophies": 7}}})
        text = html.unescape(self.web.get("/games/player/%d" % will)[1])
        for said in ('data-stat="games-finished"><b>40</b>', 'data-stat="played-with-people"><b>4</b>', 'data-stat="won"><b>2</b>', "50% of those",
                     'data-stat="days-running"><b>5</b>', "best 9", 'data-stat="trophies"><b>7</b>', "2 going on now"):
            self.assertIn(said, text)
        self.assertIn("Mancala</td><td>3</td><td>1</td><td>1</td><td>1</td><td>33%</td>", text)
        self.assertIn('/games/player/%d">Maya</a></td><td>3</td><td>1</td><td>1</td>' % maya, text)
        self.assertIn("Crossword</td><td>12</td><td>0</td><td>0</td><td>3:05</td>", text)   # (a week that isn't this one: not counted as this week's)
        self.assertIn('href="/games/%d"' % last, text)
        self.assertRegex(text, "Won · with [Ss]am")
        # the Games page lists everyone, each with their page
        listed = html.unescape(self.web.get("/games")[1])
        self.assertIn('id="players"', listed)
        self.assertIn('data-player="%d"><b>will</b><span>4 played · 2 won · 2 going</span>' % will, listed)
        self.assertIn('data-player="%d"' % maya, listed)
        # off the leaderboard: her page is hers and the managers'; the others don't have it, or her name on the list
        self.call("maya", "/api/v1/checkin", {"game_stats": {"all": {"played": 3, "hide": 1}}})
        member = self.maya_web()
        self.assertEqual(member.get("/games/player/%d" % maya)[0], 200)
        self.assertIn("Off the leaderboard", self.web.get("/games/player/%d" % maya)[1])
        self.assertIn("You won", html.unescape(member.get("/games/player/%d" % maya)[1]))
        sams = Client(self.port)
        self.web.post("/people/password", {"csrf": self.web.csrf(), "person": str(sam), "password": "sam's long password"})
        sams.post("/login", {"username": "sam", "password": "sam's long password"})
        if sams.get("/games")[0] == 200:
            self.assertEqual(sams.get("/games/player/%d" % maya)[0], 404)
            self.assertNotIn('data-player="%d"' % maya, sams.get("/games")[1])
            self.assertEqual(sams.get("/games/player/%d" % will)[0], 200)
        self.assertEqual(self.web.get("/games/player/99999")[0], 404)

    def test_keeps_and_probes(self):
        """What a player has the hub keep (Battleship's fleet, Hangman's word): unseen by the others until the game is over;
        a move may look one key up, and only the hub says what it found."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        game = self.call("will", "/api/v1/games", {"kind": "battleship", "players": [maya], "turn": will, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        gid = game["id"]
        events = "/api/v1/games/%d/events" % gid
        self.assertEqual((game["keeps"], game["keepers"], game["kept"], game["my_keep"] if "my_keep" in game else None), (True, [], None, None))
        # a move can't ask before there's a keep; a keep must be a small table with plain keys
        self.assertEqual(self.call("will", events, {"kind": "move", "after": 0, "body": {"at": 1}, "probe": {"of": maya, "key": "1"}, "turn": maya}),
                         (409, {"error": "no_keep"}))
        for bad in ({}, [1], "x", {"a b": 1}, {"k" * 17: 1}, {str(i): 1 for i in range(129)}, {"a": "x" * 3000}):
            self.assertEqual(self.call("maya", events, {"kind": "fleet", "body": {}, "keep": bad})[0], 400, bad)
        self.assertEqual(self.call("maya", events, {"kind": "fleet", "body": {}, "keep": {"34": 2, "35": 2, "9": 5}})[0], 200)
        self.assertEqual(self.call("maya", events, {"kind": "fleet", "body": {}, "keep": {"1": 1}}), (409, {"error": "kept_already"}))
        self.assertEqual(self.call("will", events, {"kind": "fleet", "body": {}, "keep": {"50": 1}})[0], 200)
        # each is given their own, nobody the other's; the events carry nothing of it
        mine = self.call("maya", "/api/v1/games/%d" % gid)[1]["game"]
        theirs = self.call("will", "/api/v1/games/%d" % gid)[1]["game"]
        self.assertEqual((mine["my_keep"], theirs["my_keep"], mine["kept"], theirs["keepers"]), ({"34": 2, "35": 2, "9": 5}, {"50": 1}, None, sorted([will, maya])))
        listed = self.call("will", events + "?after=0")[1]
        self.assertEqual(listed["kept"], None)
        self.assertEqual([e["body"] for e in listed["events"]], [{}, {}])   # (nothing of what's kept; not a search of the text: a time can hold any digits)
        self.assertFalse(any("keep" in e or "mine" in e for e in listed["events"]))
        self.assertEqual(self.call("will", "/api/v1/games")[1]["games"][0]["kept"], None)
        # a probe: only on a move, of another player's keep; the hub writes what it found, for everyone
        self.assertEqual(self.call("will", events, {"kind": "chat", "body": {"text": "?"}, "probe": {"of": maya, "key": "34"}})[0], 400)
        self.assertEqual(self.call("will", events, {"kind": "move", "after": 2, "body": {"at": 50}, "probe": {"of": will, "key": "50"}, "turn": maya}),
                         (409, {"error": "no_keep"}))
        self.assertEqual(self.call("will", events, {"kind": "move", "after": 2, "body": {"at": 50}, "probe": {"of": sam, "key": "50"}, "turn": maya}),
                         (409, {"error": "no_keep"}))
        self.assertEqual(self.call("will", events, {"kind": "move", "after": 2, "body": {"at": 34}, "probe": {"of": maya, "key": "a b"}, "turn": maya})[0], 400)
        self.assertEqual(self.call("will", events, {"kind": "move", "after": 2, "body": {"at": 34, "found": 9}, "probe": {"of": maya, "key": "34"}, "turn": maya})[0], 200)
        self.assertEqual(self.call("maya", events, {"kind": "move", "after": 3, "body": {"at": 7}, "probe": {"of": will, "key": "7"}, "turn": will})[0], 200)
        # ...and a body's own `found` is never taken
        self.assertEqual(self.call("will", events, {"kind": "move", "after": 4, "body": {"at": 35, "found": 5}, "turn": maya})[0], 200)
        bodies = [e["body"] for e in self.call("maya", events + "?after=2")[1]["events"]]
        self.assertEqual(bodies, [{"at": 34, "found": 2}, {"at": 7, "found": None}, {"at": 35}])
        # over: every keep is shown
        self.assertEqual(self.call("maya", events, {"kind": "end", "body": {}, "over": {"winner": will}})[0], 200)
        ended = self.call("maya", events + "?after=99")[1]
        self.assertEqual(ended["kept"], {str(will): {"50": 1}, str(maya): {"34": 2, "35": 2, "9": 5}})
        self.assertEqual(self.call("will", "/api/v1/games/%d" % gid)[1]["game"]["kept"][str(maya)], {"34": 2, "35": 2, "9": 5})
        # the Games page says a shot in words (the square and what the hub found), and never what's kept
        text = html.unescape(self.web.get("/games/%d" % gid)[1])
        self.assertIn("will fired at D4: a hit.", text)
        self.assertIn("maya fired at G1: a miss.", text.replace("Maya", "maya"))
        self.assertIn("placed their fleet.", text)
        # Hangman's: letters and where they stand
        word = self.call("will", "/api/v1/games", {"kind": "hangman", "players": [maya], "setup": {"rules": 1, "seats": 4}})[1]["game"]
        wev = "/api/v1/games/%d/events" % word["id"]
        self.assertEqual(word["turn"], None)
        self.assertEqual(self.call("will", wev, {"kind": "word", "body": {"len": 3, "gaps": []}, "keep": {"C": [1], "A": [2], "T": [3]}})[0], 200)
        self.assertEqual(self.call("maya", wev, {"kind": "move", "after": 1, "body": {"l": "A"}, "probe": {"of": will, "key": "A"}, "turn": maya})[0], 200)
        self.assertEqual(self.call("maya", wev, {"kind": "move", "after": 2, "body": {"l": "Z"}, "probe": {"of": will, "key": "Z"}, "turn": maya})[0], 200)
        self.assertEqual([e["body"] for e in self.call("maya", wev + "?after=1")[1]["events"]], [{"l": "A", "found": [2]}, {"l": "Z", "found": None}])
        text = html.unescape(self.web.get("/games/%d" % word["id"])[1]).replace("Maya", "maya")
        self.assertIn("maya guessed A: it's in the word.", text)
        self.assertIn("maya guessed Z: not in the word.", text)
        self.assertIn("will chose the word.", text)

    def test_a_kept_text_is_only_guessed_at(self):
        """A text kept as {match: …} (Five Letters with people: the word each chose for the other) is never read: a
        move guesses at it, and the hub marks the guess a letter at a time."""
        from gzhub import games as games_
        will, maya = self.ids["will"], self.ids["maya"]
        for text, guess, marks in (("CRANE", "CRANE", "ggggg"), ("CRANE", "REACT", "yygy."), ("CRANE", "SLOTH", "....."), ("ROBOT", "BOOTH", "ygyy."),
                                   ("SPEED", "ERASE", "y..yy"), ("ABBEY", "BABES", "yygg."), ("LEVEL", "EEEEE", ".g.g.")):
            self.assertEqual(games_.match_marks(text, guess), marks, (text, guess))
        game = self.call("will", "/api/v1/games", {"kind": "wordguess", "players": [maya], "setup": {"rules": 1, "seats": 2}})[1]["game"]
        ev = "/api/v1/games/%d/events" % game["id"]
        self.assertTrue(game["matches"])
        self.assertEqual(self.call("will", ev, {"kind": "word", "body": {"len": 5}, "keep": {"w": {"match": "CRANE"}}})[0], 200)
        self.assertEqual(self.call("maya", ev, {"kind": "word", "body": {"len": 5}, "keep": {"w": {"match": "ROBOT"}}})[0], 200)
        guess = lambda who, of, after, word: self.call(who, ev, {"kind": "move", "after": after, "body": {"g": word}, "probe": {"of": of, "key": "w", "match": word}})
        # a game without turns says who it waits on in its glance (`wait`): counted as "your turn" at a check-in
        turns = lambda who: self.call(who, "/api/v1/checkin", {})[1]["games"]["your_turn"]
        self.assertEqual((turns("will"), turns("maya")), (0, 0))
        self.assertEqual(self.call("will", "/api/v1/games/%d/glance" % game["id"], {"glance": {"tries": [0, 0], "wait": [will, maya]}})[0], 200)
        self.assertEqual((turns("will"), turns("maya"), turns("sam")), (1, 1, 0))
        self.call("maya", "/api/v1/games/%d/glance" % game["id"], {"glance": {"tries": [0, 0], "wait": [maya]}})
        self.assertEqual((turns("will"), turns("maya")), (0, 1))
        self.call("maya", "/api/v1/games/%d/glance" % game["id"], {"glance": {"tries": [0, 0], "wait": "maya"}})
        self.assertEqual((turns("will"), turns("maya")), (0, 0), "a wait that isn't a list of people: nobody's")
        self.call("maya", "/api/v1/games/%d/glance" % game["id"], {"glance": {"tries": [0, 0], "wait": [will, maya]}})
        self.assertEqual(guess("maya", will, 2, "REACT")[0], 200)
        self.assertEqual(guess("will", maya, 3, "BOOTH")[0], 200)
        self.assertEqual(guess("maya", will, 4, "CRANE")[0], 200)
        # read plainly: nothing; a guess of another length: nothing; a guess too long, or not a text: refused
        self.assertEqual(self.call("maya", ev, {"kind": "move", "after": 5, "body": {"peek": True}, "probe": {"of": will, "key": "w"}})[0], 200)
        self.assertEqual(guess("maya", will, 6, "CRAN")[0], 200)
        self.assertEqual(guess("maya", will, 7, "X" * 33)[0], 400)
        self.assertEqual(self.call("maya", ev, {"kind": "move", "after": 7, "body": {"g": "x"}, "probe": {"of": will, "key": "w", "match": 5}})[0], 400)
        listed = self.call("will", ev + "?after=2")[1]
        self.assertEqual([e["body"] for e in listed["events"]],
                         [{"g": "REACT", "found": "yygy."}, {"g": "BOOTH", "found": "ygyy."}, {"g": "CRANE", "found": "ggggg"}, {"peek": True, "found": None},
                          {"g": "CRAN", "found": None}])
        self.assertNotIn("ROBOT", json.dumps(listed))
        self.assertNotIn("ROBOT", json.dumps(self.call("will", "/api/v1/games/%d" % game["id"])[1]))
        # a plain keep is read as before, and a guess at one finds nothing
        self.assertEqual(self.call("maya", "/api/v1/games/%d" % game["id"])[1]["game"]["my_keep"], {"w": {"match": "ROBOT"}})
        other = self.call("will", "/api/v1/games", {"kind": "hangman", "players": [maya], "setup": {"rules": 1, "seats": 4}})[1]["game"]
        oev = "/api/v1/games/%d/events" % other["id"]
        self.call("will", oev, {"kind": "word", "body": {"len": 3, "gaps": []}, "keep": {"C": [1], "A": [2], "T": [3]}})
        self.assertEqual(self.call("maya", oev, {"kind": "move", "after": 1, "body": {"l": "A"}, "probe": {"of": will, "key": "A", "match": "A"}})[0], 200)
        self.assertEqual(self.call("maya", oev + "?after=1")[1]["events"][0]["body"], {"l": "A", "found": None})
        # over: the words are shown, as kept
        self.call("will", ev, {"kind": "end", "body": {}, "over": {"winner": maya}})
        self.assertEqual(self.call("will", ev + "?after=99")[1]["kept"], {str(will): {"w": {"match": "CRANE"}}, str(maya): {"w": {"match": "ROBOT"}}})
        self.assertEqual((turns("will"), turns("maya")), (0, 0), "a finished game waits on nobody, whatever its glance still says")

    def test_the_households_game_settings(self):
        will, maya = self.ids["will"], self.ids["maya"]
        csrf = self.web.csrf()
        status, text, _h = self.web.post("/games/settings", {"csrf": csrf, "on_bingo": "1", "on_mancala": "1", "bingo_every": "12", "pace": "3"})
        self.assertEqual(status, 200)
        from gzhub import games as hub_games
        self.assertEqual(self.hub.games.household(), {"off": [k for k in hub_games.KINDS if k not in ("bingo", "mancala")], "bingo_every": 12, "pace": 3})
        self.assertEqual(self.call("maya", "/api/v1/games", {"kind": "wordtiles", "setup": {"rules": 1}}), (409, {"error": "kind_off"}))
        room = self.call("maya", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"rules": 1, "deck": {"size": 75}, "every": 8}})[1]["game"]
        self.assertEqual(self.hub.games.game(room["id"])["setup"]["every"], 12)
        duel = self.call("maya", "/api/v1/games", {"kind": "mancala", "players": [will], "turn": maya, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        self.assertEqual(duel["pace"], 3)
        # a member can't change them; nonsense is ignored
        member = self.maya_web()
        self.assertNotEqual(member.post("/games/settings", {"csrf": member.csrf(), "on_bingo": "1"})[0], 200)
        self.web.post("/games/settings", dict({"on_" + k: "1" for k in hub_games.KINDS}, csrf=csrf, bingo_every="1", pace="x"))
        self.assertEqual(self.hub.games.household(), {"off": [], "bingo_every": None, "pace": None})

    def test_totals_at_check_in(self):
        got = self.call("will", "/api/v1/checkin", {"game_stats": {"mancala": {"played": 7, "wins": 4, "best": "12-3", "bad field!": 1, "flag": True},
                                                                   "Bad Game": {"played": 1}, "bingo": "x"}})[1]
        self.assertEqual(got["games"], {"unread": 0, "your_turn": 0, "invites": 0, "invite_ids": []})
        self.call("maya", "/api/v1/checkin", {"game_stats": {"mancala": {"played": 2, "wins": 1}}})
        status, got = self.call("sam", "/api/v1/people")
        self.assertEqual((status, got["me"]), (200, self.ids["sam"]))
        by_name = {person["name"]: person for person in got["people"]}
        self.assertEqual(by_name["will"]["stats"], {"mancala": {"played": 7, "wins": 4, "best": "12-3"}})
        self.assertEqual(by_name["Maya"]["stats"], {"mancala": {"played": 2, "wins": 1}})
        self.assertEqual(by_name["Sam"], {"id": self.ids["sam"], "name": "Sam", "stats": {}, "together": 0, "wins": 0, "losses": 0})
        self.assertEqual(Client(self.port).request("GET", "/api/v1/people")[0], 401)
        text = self.web.get("/games")[1]
        self.assertIn('<a class="tab" href="/play" title="Games">', self.web.get("/")[1])
        self.assertIn('<a class="tab on" href="/play" title="Games">', text)
        self.assertRegex(text, r'<a class="subtab on" href="/games" aria-current="page">.*Rooms and scores</a>')
        # (the Games page's leaderboard: all time, Mancala's top three)
        self.assertIn("Leaderboard</h2>", text)
        self.assertIn("<h4>Mancala</h4>", text)
        self.assertRegex(text, r"<h3>All time</h3>.*<h4>Mancala</h4><ol class=\"board\"><li class=\"me\"><span class=\"place\">1</span>will<b>7</b></li><li><span class=\"place\">2</span>Maya<b>2</b>")

    def guest(self, who, name, path, data=None):
        """A request from `who`'s device, played by their guest `name`."""
        from urllib.parse import quote
        headers = {"Authorization": "Bearer " + self.tokens[who], "Content-Type": "application/json", "X-GZ-Guest": quote(name)}
        status, text, _h = Client(self.port).request("GET" if data is None else "POST", path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def test_a_guest_on_a_second_device(self):
        # two of Will's devices: one handed to a friend, who plays Will as a player of their own
        will = self.ids["will"]
        status, got = self.guest("will", "Zoë", "/api/v1/people")
        zoe = got["me"]
        self.assertEqual(status, 200)
        self.assertNotIn(zoe, self.ids.values())
        self.assertIn({"id": zoe, "name": "Zoë (will's guest)", "stats": {}, "together": 0, "wins": 0, "losses": 0, "guest_of": will}, got["people"])
        self.assertEqual(self.guest("will", "zoë", "/api/v1/people")[1]["me"], zoe)  # (the same name: the same guest)
        game = self.call("will", "/api/v1/games", {"kind": "mancala", "players": [], "setup": {"seed": 1}, "turn": will, "open": True})[1]["game"]
        path = "/api/v1/games/%d" % game["id"]
        self.assertEqual(self.guest("will", "Zoë", path + "/join", {"join": True})[0], 200)
        seen = self.call("will", path)[1]["game"]
        self.assertEqual(sorted(seen["players"]), sorted([will, zoe]))
        at = seen["seq"]
        self.assertEqual(self.call("will", path + "/events", {"after": at, "kind": "move", "body": {"pit": 3}, "turn": zoe}), (200, {"seq": at + 1}))
        self.assertEqual(self.call("will", path + "/events", {"after": at + 1, "kind": "move", "body": {"pit": 4}, "turn": will})[0], 409)  # (Zoë's turn, not Will's)
        self.assertEqual(self.guest("will", "Zoë", path + "/events", {"after": at + 1, "kind": "move", "body": {"pit": 4}, "turn": will}), (200, {"seq": at + 2}))
        # a guest isn't one of the household: not on Users, can't sign in; and goes with their host
        self.assertNotIn("Zoë", self.web.get("/")[1])
        self.assertTrue(self.hub.db.is_guest(zoe) and not self.hub.db.user(zoe)["pw_hash"] and not self.hub.db.user(zoe)["oidc_sub"])
        self.assertNotIn(zoe, [row["id"] for row in self.hub.db.people()])
        # names: one line, kept short; none at all is refused; and a person has at most GUESTS_EACH guests
        self.assertEqual(self.guest("will", "   ", "/api/v1/people")[0], 400)
        for n in range(self.hub.db.GUESTS_EACH - 1):
            self.assertEqual(self.guest("will", "Friend %d" % n, "/api/v1/people")[0], 200)
        self.assertEqual(self.guest("will", "One too many", "/api/v1/people"), (409, {"error": "too_many_guests"}))
        self.assertEqual(self.guest("maya", "One too many", "/api/v1/people")[0], 200)  # (Maya's guests are hers)
        # a guest not played as for a month is forgotten
        self.hub.db.run("UPDATE guests SET last_used = 0 WHERE name = 'Friend 0'")
        self.guest("will", "Zoë", "/api/v1/people")
        self.assertIsNone(self.hub.db.one("SELECT 1 FROM guests WHERE name = 'Friend 0'"))
        # removing Will removes his guests too (they don't become people of the household)
        before = self.hub.db.one("SELECT COUNT(*) AS n FROM users")["n"]
        maya_guests = self.hub.db.one("SELECT COUNT(*) AS n FROM guests WHERE host = ?", (self.ids["maya"],))["n"]
        self.hub.db.remove_user(self.ids["maya"])
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM users")["n"], before - 1 - maya_guests)

    def test_messages(self):
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        status, first = self.call("will", "/api/v1/messages", {"to": maya, "text": "  Did you finish\x07 the crossword?  "})
        self.assertEqual(status, 200)
        self.call("maya", "/api/v1/messages", {"to": will, "text": "Yes!"})
        for bad in ({"to": will, "text": "to myself"}, {"to": 999, "text": "nobody"}, {"to": maya, "text": "   "}, {"text": "no one"}):
            self.assertEqual(self.call("will", "/api/v1/messages", bad)[0], 400)
        long = self.call("will", "/api/v1/messages", {"to": maya, "text": "x" * 2000})[1]["id"]
        got = self.call("maya", "/api/v1/messages")[1]["messages"]
        self.assertEqual([(m["from"], m["to"], m["text"][:30], m["read"]) for m in got],
                         [(will, maya, "Did you finish the crossword?", False), (maya, will, "Yes!", False), (will, maya, "x" * 30, False)])
        self.assertEqual(len(got[2]["text"]), 500)
        self.assertEqual(self.call("sam", "/api/v1/messages")[1], {"messages": []})  # (not Sam's to see)
        self.assertEqual(self.call("maya", "/api/v1/checkin", {"battery": 9})[1]["games"]["unread"], 2)
        self.assertEqual(self.call("maya", "/api/v1/messages/read", {"upto": first["id"]})[1], {"unread": 1})
        self.assertEqual(self.call("sam", "/api/v1/messages/read", {"upto": long})[1], {"unread": 0})  # (someone else's aren't marked)
        self.assertEqual(self.call("maya", "/api/v1/messages?after=%d" % first["id"])[1]["messages"][0]["text"], "Yes!")
        self.assertEqual(self.call("maya", "/api/v1/checkin", {})[1]["games"]["unread"], 1)
        self.assertNotIn("crossword", "\n".join(self.log))

    def test_a_game_with_turns(self):
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        status, got = self.call("will", "/api/v1/games", {"kind": "words", "players": [maya], "setup": {"seed": 42, "board": "classic"}, "turn": will})
        self.assertEqual(status, 200)
        game = got["game"]
        self.assertEqual((game["kind"], game["players"], game["turn"], game["seq"], game["state"], game["setup"]),
                         ("words", [will, maya], will, 0, "playing", {"board": "classic", "seed": 42}))
        path = "/api/v1/games/%d" % game["id"]
        # not Maya's turn; then Will's move, which says who's next
        self.assertEqual(self.call("maya", path + "/events", {"after": 0, "kind": "move", "body": {"word": "HELLO"}, "turn": will}), (409, {"error": "not_your_turn"}))
        self.assertEqual(self.call("will", path + "/events", {"after": 0, "kind": "move", "body": {"word": "HELLO", "at": "h8"}, "turn": maya}), (200, {"seq": 1}))
        # a second device of Will's, still on move 0, can't move again; nor can Will on a list he hasn't seen the end of
        self.assertEqual(self.call("will", path + "/events", {"after": 0, "kind": "move", "body": {}, "turn": maya}), (409, {"error": "not_your_turn"}))
        self.assertEqual(self.call("maya", path + "/events", {"after": 0, "kind": "move", "body": {}, "turn": will}), (409, {"error": "stale", "seq": 1}))
        self.assertEqual(self.call("maya", path + "/checkin-nothing", {})[0], 404)
        self.assertEqual(self.call("maya", "/api/v1/checkin", {})[1]["games"]["your_turn"], 1)
        self.assertEqual(self.call("will", "/api/v1/checkin", {})[1]["games"]["your_turn"], 0)
        # chat doesn't take a turn; the turn can only pass to a player
        self.assertEqual(self.call("will", path + "/events", {"kind": "chat", "body": {"text": "your go"}}), (200, {"seq": 2}))
        self.assertEqual(self.call("maya", path + "/events", {"after": 2, "kind": "move", "body": {}, "turn": sam}), (400, {"error": "bad_turn"}))
        self.assertEqual(self.call("maya", path + "/events", {"after": 2, "kind": "move", "body": {"word": "LOW"}, "turn": will}), (200, {"seq": 3}))
        got = self.call("will", path + "/events?after=1")[1]
        self.assertEqual((got["seq"], got["turn"], got["state"], [(e["seq"], e["by"], e["kind"], e["body"]) for e in got["events"]]),
                         (3, will, "playing", [(2, will, "chat", {"text": "your go"}), (3, maya, "move", {"word": "LOW"})]))
        # a stranger sees none of it
        for attempt in (self.call("sam", path), self.call("sam", path + "/events"), self.call("sam", path + "/events", {"kind": "chat", "body": {}}),
                        self.call("sam", path + "/join", {"join": True}), self.call("sam", "/api/v1/games/999")):
            self.assertEqual(attempt, (404, {"error": "not_found"}))
        self.assertEqual(self.call("sam", "/api/v1/games")[1]["games"], [])
        listed = self.call("maya", "/api/v1/games")[1]["games"]
        self.assertEqual((len(listed), listed[0]["id"], "setup" in listed[0]), (1, game["id"], False))
        # the last move ends it
        self.assertEqual(self.call("will", path + "/events", {"after": 3, "kind": "move", "body": {"word": "END"}, "over": {"winner": will, "scores": [120, 98]}}), (200, {"seq": 4}))
        got = self.call("maya", path)[1]["game"]
        self.assertEqual((got["state"], got["turn"], got["result"]), ("over", None, {"scores": [120, 98], "winner": will}))
        self.assertEqual(self.call("maya", path + "/events", {"kind": "chat", "body": {}}), (409, {"error": "over"}))
        self.assertEqual(self.call("will", "/api/v1/checkin", {})[1]["games"]["your_turn"], 0)
        self.assertIn("<b>Word search</b>", self.web.get("/games")[1])  # (a one-player game's name, as challenges and the leaderboard show it)
        text = "\n".join(self.log)
        for secret in ("HELLO", "your go"):
            self.assertNotIn(secret, text)

    def test_refusals(self):
        will, maya = self.ids["will"], self.ids["maya"]
        for bad in ({"kind": "Bad Kind"}, {"kind": "words", "players": [999]}, {"kind": "words", "setup": "x"}, {"kind": "words", "setup": {"big": "x" * 9000}},
                    {"kind": "words", "players": [maya], "turn": 999}, {}):
            self.assertEqual(self.call("will", "/api/v1/games", bad)[0], 400, bad)
        game = self.call("will", "/api/v1/games", {"kind": "words", "players": [maya, maya, will, True]})[1]["game"]
        self.assertEqual((game["players"], game["turn"]), ([will, maya], None))
        path = "/api/v1/games/%d/events" % game["id"]
        self.assertEqual(self.call("will", path, {"kind": "Bad", "body": {}})[0], 400)
        self.assertEqual(self.call("will", path, {"kind": "move", "after": 0, "body": {"big": "x" * 5000}})[0], 400)
        self.assertEqual(self.call("will", path, {"kind": "move", "after": 0, "body": [1]})[0], 400)
        # (no turns set: either may move, still only on top of the newest)
        self.assertEqual(self.call("maya", path, {"kind": "move", "after": 0})[1], {"seq": 1})
        self.assertEqual(self.call("will", path, {"kind": "move", "after": 0})[0], 409)
        old = games.MAX_OPEN_GAMES
        games.MAX_OPEN_GAMES = 2
        try:
            self.assertEqual(self.call("will", "/api/v1/games", {"kind": "words"})[0], 200)
            self.assertEqual(self.call("will", "/api/v1/games", {"kind": "words"}), (409, {"error": "too_many"}))
        finally:
            games.MAX_OPEN_GAMES = old

    def test_a_live_room_and_held_requests(self):
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        room = self.call("will", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"seed": 7}})[1]["game"]
        path = "/api/v1/games/%d" % room["id"]
        # anyone on the hub sees an open room and may join; a room that isn't open can't be joined
        self.assertEqual([g["id"] for g in self.call("maya", "/api/v1/games")[1]["games"]], [room["id"]])
        self.assertEqual(self.call("maya", path + "/join", {"join": True})[1]["game"]["players"], [will, maya])
        self.assertEqual(self.call("maya", path + "/join", {"join": True})[1]["game"]["seq"], 1)  # (again: nothing more)
        self.assertEqual(self.call("sam", path + "/events", {"kind": "claim", "body": {}})[0], 404)  # (looking isn't playing)
        # nothing new: a held request comes back empty when its time is up
        started = time.monotonic()
        got = self.call("maya", path + "/events?after=1&wait=1")[1]
        self.assertEqual((got["events"], got["seq"]), ([], 1))
        self.assertGreaterEqual(time.monotonic() - started, 0.9)
        # held, then answered the moment the caller draws a ball
        answers = []
        waiter = threading.Thread(target=lambda: answers.append((time.monotonic(), self.call("maya", path + "/events?after=1&wait=8")[1])))
        started = time.monotonic()
        waiter.start()
        time.sleep(0.5)
        self.assertEqual(answers, [])
        self.assertEqual(self.call("will", path + "/events", {"kind": "call", "body": {"ball": 42}})[1], {"seq": 2})
        waiter.join(5)
        self.assertEqual(len(answers), 1)
        self.assertLess(answers[0][0] - started, 3)
        self.assertEqual([(e["kind"], e["by"], e["body"]) for e in answers[0][1]["events"]], [("call", will, {"ball": 42})])
        # something already there: no waiting
        started = time.monotonic()
        self.assertEqual(len(self.call("maya", path + "/events?after=0&wait=8")[1]["events"]), 2)
        self.assertLess(time.monotonic() - started, 1)
        # both may speak at once (no turns), and the caller ends it; a finished room isn't held on
        self.assertEqual(self.call("maya", path + "/events", {"kind": "claim", "body": {"line": 3}})[1], {"seq": 3})
        self.assertEqual(self.call("will", path + "/events", {"kind": "end", "body": {}, "over": {"winner": maya}})[1], {"seq": 4})
        started = time.monotonic()
        self.assertEqual(self.call("maya", path + "/events?after=4&wait=8")[1]["state"], "over")
        self.assertLess(time.monotonic() - started, 1)
        self.assertEqual(self.call("sam", "/api/v1/games")[1]["games"], [])  # (over: no longer offered to join)
        self.assertEqual(self.hub.games.waiting, 0)

    def test_the_hub_calls_at_its_own_pace(self):
        """setup.every: once a player draws the first ball, the hub draws the next by itself every that many seconds,
        and refuses a player's own; it draws only while someone asks for news, and a held request wakes for it."""
        will, maya = self.ids["will"], self.ids["maya"]
        room = self.call("will", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"rules": 1, "deck": {"size": 75}, "every": 3}})[1]["game"]
        path = "/api/v1/games/%d" % room["id"]
        self.call("maya", path + "/join", {"join": True})
        g = self.hub.games
        self.assertIsNone(g.auto(room["id"]))  # (not begun: nothing of its own)
        self.assertEqual(self.call("maya", path + "/draw", {})[0], 200)  # (the first: anyone, to begin)
        self.assertEqual(self.call("will", path + "/draw", {}), (409, {"error": "auto"}))  # (then nobody calls faster)
        self.assertEqual(self.call("will", path + "/draw", {"count": 5}), (409, {"error": "auto"}))
        first = g.last_draw(room["id"])
        self.assertAlmostEqual(g.auto(room["id"], now=first + 1), 2, delta=0.01)  # (not due: how long until it is)
        self.assertEqual(g.seq(room["id"]), 2)
        self.assertEqual(g.auto(room["id"], now=first + 3), 3)  # (due: drawn, the next in a whole three seconds)
        self.assertEqual(g.seq(room["id"]), 3)
        events = self.call("will", path + "/events?after=2")[1]["events"]
        self.assertEqual([(e["kind"], e["by"], e["body"]["left"]) for e in events], [("draw", will, 73)])
        # a request held for news is woken by the hub's own next ball
        started = time.monotonic()
        held = self.call("will", path + "/events?after=3&wait=10")[1]
        self.assertEqual([e["kind"] for e in held["events"]], ["draw"])
        self.assertLess(time.monotonic() - started, 6)
        # over: no more of its own; bad paces
        self.call("will", path + "/events", {"kind": "end", "body": {}, "over": {"winner": will}})
        self.assertIsNone(g.auto(room["id"], now=time.time() + 60))
        for bad in ({"deck": {"size": 75}, "every": 1}, {"deck": {"size": 75}, "every": 600}, {"deck": {"size": 75}, "every": "8"}, {"every": 8}):
            self.assertEqual(self.call("will", "/api/v1/games", {"kind": "bingo", "setup": bad}), (400, {"error": "bad_setup"}), bad)
        self.assertEqual(maya, self.ids["maya"])

    def test_ready_starts_the_calling(self):
        """setup.ready (Bingo's Ready, the owner, 2026-12-21): nobody draws the first; each player says they're ready,
        and the hub draws the first once all of them are, there are two or more, and nobody asked is still to answer."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        g = self.hub.games
        made = lambda **more: self.call("will", "/api/v1/games", dict({"kind": "bingo", "setup": {"rules": 1, "deck": {"size": 75}, "every": 3, "ready": True}},
                                                                      **more))[1]["game"]
        ready = lambda who, gid: self.call(who, "/api/v1/games/%d/events" % gid, {"kind": "ready", "body": {"ready": True}})
        kinds = lambda gid: [(e["kind"], e["by"]) for e in self.call("will", "/api/v1/games/%d/events" % gid)[1]["events"]]
        room = made(open=True)
        path = "/api/v1/games/%d" % room["id"]
        # alone in the room: ready, but no ball; once only
        self.assertEqual(ready("will", room["id"]), (200, {"seq": 1}))
        self.assertEqual(ready("will", room["id"]), (200, {"seq": 1}))
        self.assertEqual(kinds(room["id"]), [("ready", will)])
        # Maya joins: not ready yet, still no ball; then she is: the hub draws the first, and calls on by itself
        self.call("maya", path + "/join", {"join": True})
        self.assertIsNone(g.last_draw(room["id"]))
        self.assertEqual(ready("maya", room["id"])[0], 200)
        self.assertEqual(kinds(room["id"]), [("ready", will), ("join", maya), ("ready", maya), ("draw", will)])
        first = g.last_draw(room["id"])
        self.assertEqual(g.auto(room["id"], now=first + 3), 3)
        # once it's begun: a Ready changes nothing, and nobody draws
        self.assertEqual(ready("maya", room["id"]), (200, {"seq": 5}))
        self.assertEqual(self.call("maya", path + "/draw", {}), (409, {"error": "auto"}))
        self.assertEqual(len(kinds(room["id"])), 5)
        # someone asked and still to answer holds it; their No (or the invite taken back) lets it start
        for answer in ("decline", "uninvite"):
            asked = made(players=[maya], invite=[sam])
            self.assertEqual(self.call("will", "/api/v1/games/%d/events" % asked["id"])[1]["invited"], [sam])
            ready("will", asked["id"]), ready("maya", asked["id"])
            self.assertIsNone(g.last_draw(asked["id"]), answer)
            if answer == "decline":
                self.call("sam", "/api/v1/games/%d/decline" % asked["id"], {"no": True})
            else:
                self.call("will", "/api/v1/games/%d/uninvite" % asked["id"], {"who": sam})
            self.assertEqual(kinds(asked["id"])[-1], ("draw", will), answer)
        # a GZreader from before Ready presses Start calling: that's its Ready (the hub's `auto`: as it was)
        older = made(players=[maya])
        ready("will", older["id"])
        self.assertEqual(self.call("maya", "/api/v1/games/%d/draw" % older["id"], {}), (409, {"error": "auto"}))
        self.assertEqual(kinds(older["id"]), [("ready", will), ("ready", maya), ("draw", will)])
        # a room without Ready (an older GZreader's) is as it was: anyone draws the first
        plain = self.call("will", "/api/v1/games", {"kind": "bingo", "players": [maya], "setup": {"rules": 1, "deck": {"size": 75}, "every": 3}})[1]["game"]
        self.assertEqual(self.call("maya", "/api/v1/games/%d/draw" % plain["id"], {})[0], 200)
        # Ready only with the hub's own draws
        for bad in ({"deck": {"size": 75}, "ready": True}, {"deck": {"size": 75}, "every": 8, "ready": "yes"}, {"deck": {"size": 75}, "every": 8, "ready": False}):
            self.assertEqual(self.call("will", "/api/v1/games", {"kind": "bingo", "setup": bad}), (400, {"error": "bad_setup"}), bad)

    def test_the_maker_starts_the_calling_anyway(self):
        """Bingo's Start anyway (the owner, 2026-12-21: "Yes start anyway for bingo"): whoever made a room with Ready
        starts the calling without waiting for someone who hasn't pressed Ready or hasn't answered; two in the room at
        least; nobody else can; once only. Whoever was asked can still come in."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        g = self.hub.games
        setup = {"rules": 1, "deck": {"size": 75}, "every": 3, "ready": True}
        kinds = lambda gid: [(e["kind"], e["by"]) for e in self.call("will", "/api/v1/games/%d/events" % gid)[1]["events"]]
        room = self.call("will", "/api/v1/games", {"kind": "bingo", "invite": [maya, sam], "setup": setup})[1]["game"]
        path = "/api/v1/games/%d" % room["id"]
        self.call("will", path + "/events", {"kind": "ready", "body": {"ready": True}})
        # alone in the room: not yet
        self.assertEqual(self.call("will", path + "/start", {"anyway": True}), (409, {"error": "too_few"}))
        # Maya comes in and doesn't press Ready; Sam hasn't answered: only whoever made the room starts it
        self.call("maya", path + "/join", {"join": True})
        self.assertEqual(self.call("maya", path + "/start", {"anyway": True}), (409, {"error": "not_maker"}))
        self.assertEqual(self.call("sam", path + "/start", {"anyway": True})[0], 404)
        self.assertIsNone(g.last_draw(room["id"]))
        status, started = self.call("will", path + "/start", {"anyway": True})
        self.assertEqual((status, started["game"]["invited"], started["game"]["players"]), (200, [sam], [will, maya]))
        self.assertEqual(kinds(room["id"])[-2:], [("start", will), ("draw", will)])
        self.assertEqual(self.call("will", path + "/events?after=0")[1]["events"][-2]["body"], {"anyway": True})
        # once only; and the hub calls on by itself, at the room's pace
        self.assertEqual(self.call("will", path + "/start", {"anyway": True}), (409, {"error": "started"}))
        self.assertEqual(g.auto(room["id"], now=g.last_draw(room["id"]) + 3), 3)
        # Sam, asked before it began, still comes in, and has every ball called so far
        self.assertEqual(self.call("sam", path + "/join", {"join": True})[0], 200)
        self.assertEqual(len([e for e in self.call("sam", path + "/events?after=0")[1]["events"] if e["kind"] == "draw"]), 2)
        # nobody but the hub says a game was started: a device's own `start` event is refused
        self.assertEqual(self.call("maya", path + "/events", {"kind": "start", "body": {"anyway": True}})[1]["error"], "bad_kind")
        # a room without Ready has no Start anyway (anyone calls its first ball); a game that's over neither
        plain = self.call("will", "/api/v1/games", {"kind": "bingo", "players": [maya], "setup": {"rules": 1, "deck": {"size": 75}, "every": 3}})[1]["game"]
        self.assertEqual(self.call("will", "/api/v1/games/%d/start" % plain["id"], {"anyway": True}), (409, {"error": "no_ready"}))
        self.call("will", path + "/close", {})
        self.assertEqual(self.call("will", path + "/start", {"anyway": True}), (409, {"error": "over"}))

    def test_leaving_a_game(self):
        """Leave game (the owner, 2026-12-21: "any player should be able to close a game their in, it should say leave
        game"): POST /api/v1/games/<id>/leave. In a room that keeps no place for whoever left (Bingo), they're a player
        no more: their seat is free again, what the hub held for them goes with them, and the room passes on when it
        was theirs. A game that keeps their place (they gave up, and it goes on) only comes off their lists."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        g = self.hub.games
        listed = lambda who: {x["id"]: x for x in self.call(who, "/api/v1/games")[1]["games"]}
        seats = lambda gid: [(r["user_id"], r["seat"]) for r in self.hub.db.all("SELECT user_id, seat FROM game_players WHERE game_id = ? ORDER BY seat", (gid,))]
        room = self.call("will", "/api/v1/games", {"kind": "bingo", "invite": [maya, sam], "setup": {"rules": 1, "deck": {"size": 75}, "every": 3, "ready": True}})[1]["game"]
        gid, path = room["id"], "/api/v1/games/%d" % room["id"]
        self.call("maya", path + "/join", {"join": True})
        self.call("sam", path + "/join", {"join": True})
        nothing = "It hasn't begun, so there's nothing to forfeit: you just leave it."
        self.assertEqual((listed("will")[gid]["leave"], listed("sam")[gid]["leave"]),
                         ({"how": "room", "to": None, "heir": maya, "said": nothing + " You made it, so it passes to Maya."}, {"how": "room", "to": None, "heir": None, "said": nothing}))
        # Maya leaves: a player no more, the seats closed up, the room off her list and no longer hers to see
        status, left = self.call("maya", path + "/leave", {"leave": True})
        self.assertEqual((status, left["left"], left["game"]["players"], left["game"]["by"]), (200, "room", [will, sam], will))
        self.assertEqual((seats(gid), gid in listed("maya"), self.call("maya", path)[0], self.call("maya", path + "/leave", {"leave": True})[0]),
                         ([(will, 0), (sam, 1)], False, 404, 404))
        self.assertEqual(self.call("will", path + "/events?after=0")[1]["events"][-1], dict(self.call("will", path + "/events?after=0")[1]["events"][-1], kind="left", by=maya, body={"who": maya}))
        # (not open, and she isn't asked any more: no way back in; opened, she takes the last seat)
        self.assertEqual(self.call("maya", path + "/join", {"join": True})[0], 404)
        g.set_open(gid, will, True)
        self.assertEqual((self.call("maya", path + "/join", {"join": True})[0], seats(gid)), (200, [(will, 0), (sam, 1), (maya, 2)]))
        # whoever made it leaves: it's the next player's, who the hub's own events are now put in the name of
        status, left = self.call("will", path + "/leave", {"leave": True})
        self.assertEqual((status, left["left"], left["game"]["players"], left["game"]["by"], seats(gid)), (200, "room", [sam, maya], sam, [(sam, 0), (maya, 1)]))
        self.assertEqual(self.call("sam", path + "/events?after=0")[1]["events"][-1]["body"], {"who": will, "by": sam})
        self.assertEqual((self.call("sam", path)[1]["game"]["may_close"], self.call("maya", path)[1]["game"]["may_close"]), (True, False))
        self.assertEqual((self.call("maya", path + "/settings", {"every": 10})[0], self.call("sam", path + "/settings", {"every": 10})[0]), (404, 200))
        for who in ("sam", "maya"):
            self.call(who, path + "/events", {"kind": "ready", "body": {"ready": True}})
        events = self.call("sam", path + "/events?after=0")[1]["events"]
        self.assertEqual((events[-1]["kind"], events[-1]["by"], g.auto(gid, now=g.last_draw(gid) + 10)), ("draw", sam, 10))
        # with balls called it's a forfeit, and still just out of the room; the last one out closes it
        self.assertEqual(listed("maya")[gid]["leave"]["how"], "out")
        self.assertEqual(self.call("maya", path + "/leave", {"leave": True})[1]["left"], "out")
        self.assertEqual((listed("sam")[gid]["leave"]["how"], self.call("sam", path + "/leave", {"leave": True})[1]["left"]), ("close", "close"))
        self.assertEqual((g.game(gid)["state"], g.game(gid)["result"]), ("over", {"closed": True, "by": sam}))
        self.assertEqual(self.call("sam", path + "/leave", {"leave": True}), (409, {"error": "over"}))
        # what the hub held for someone goes with them (a hand, a keep), and a turn that was theirs is nobody's
        game = self.call("will", "/api/v1/games", {"kind": "mygame", "players": [maya, sam], "setup": {"hands": True, "deck": {"items": list("abcdefgh")}}, "turn": maya})[1]["game"]
        other = game["id"]
        self.assertEqual(self.call("maya", "/api/v1/games/%d/draw" % other, {"count": 3, "private": True})[0], 200)
        self.assertEqual(self.call("maya", "/api/v1/games/%d/events" % other, {"kind": "word", "body": {}, "keep": {"a": 1}})[0], 200)
        self.assertEqual((len(g.hand(other, maya)), g.keep_of(other, maya), g.game(other)["turn"]), (3, {"a": 1}, maya))
        self.assertEqual((g.unseat(other, maya, turn=maya, set_turn=True)[1], g.unseat(other, maya, turn=99999, set_turn=True)[1], g.unseat(other, 99999)[1]),
                         ("bad_turn", "bad_turn", "not_found"))
        after, why = g.unseat(other, maya)
        self.assertEqual((why, after["players"], after["turn"], g.hand(other, maya), g.keep_of(other, maya)), (None, [will, sam], None, [], None))
        after, why = g.unseat(other, will, turn=sam, set_turn=True)
        self.assertEqual((why, after["players"], after["turn"], after["by"]), (None, [sam], sam, sam))
        # a game that keeps a place for whoever left: off their lists and their count of games going, and that's all
        kept = self.call("will", "/api/v1/games", {"kind": "mygame", "players": [maya, sam], "setup": {}})[1]["game"]["id"]
        going = g.person_stats(maya)["online"]["going"]
        self.assertEqual((g.hide(kept, 99999), g.hide(kept, maya), g.hide(kept, maya)), (False, True, True))
        self.assertEqual((kept in listed("maya"), kept in listed("will"), g.game(kept)["players"], g.hidden(maya), g.person_stats(maya)["online"]["going"]),
                         (False, True, [will, maya, sam], {kept}, going - 1))
        self.assertEqual(self.call("maya", "/api/v1/games/%d" % kept)[0], 200)  # (still theirs to look at, by its number)

    def test_the_maker_sets_the_call_time(self):
        """The game's maker changes how often the hub draws (Bingo's call time: the owner, 2026-12-21, "the host of the
        game can set the call time"), before it starts and while it's on; nobody else can."""
        will, maya = self.ids["will"], self.ids["maya"]
        room = self.call("will", "/api/v1/games", {"kind": "bingo", "players": [maya], "setup": {"rules": 1, "deck": {"size": 75}, "every": 8, "ready": True}})[1]["game"]
        path = "/api/v1/games/%d" % room["id"]
        self.assertEqual(self.call("maya", path + "/settings", {"every": 10}), (404, {"error": "not_found"}))
        for bad, why in ((2, "bad_setup"), (121, "bad_setup"), ("10", "bad_request"), (True, "bad_request")):
            self.assertEqual(self.call("will", path + "/settings", {"every": bad}), (400, {"error": why}), bad)
        status, said = self.call("will", path + "/settings", {"every": 15})
        self.assertEqual((status, said["game"]["setup"]["every"]), (200, 15))
        events = self.call("maya", path + "/events")[1]["events"]
        self.assertEqual([(e["kind"], e["by"], e["body"]) for e in events], [("settings", will, {"every": 15})])
        self.assertIn("will changed the settings: a ball every 15 seconds.", html.unescape(self.web.get("/games/%d" % room["id"])[1]))
        # while it's on: the hub's next ball follows the new time
        for who in ("will", "maya"):
            self.call(who, path + "/events", {"kind": "ready", "body": {"ready": True}})
        self.assertIn("maya is ready.", html.unescape(self.web.get("/games/%d" % room["id"])[1]).lower())
        self.assertEqual(self.call("will", path + "/settings", {"every": 5})[0], 200)
        first = self.hub.games.last_draw(room["id"])
        self.assertAlmostEqual(self.hub.games.auto(room["id"], now=first + 1), 4, delta=0.01)
        # a game without the hub's own draws has no call time; one that's over can't change
        other = self.call("will", "/api/v1/games", {"kind": "tiles", "players": [maya], "setup": {"deck": {"size": 9}}})[1]["game"]
        self.assertEqual(self.call("will", "/api/v1/games/%d/settings" % other["id"], {"every": 8}), (400, {"error": "bad_setup"}))
        self.call("will", path + "/events", {"kind": "end", "body": {}, "over": {"winner": will}})
        self.assertEqual(self.call("will", path + "/settings", {"every": 8}), (409, {"error": "over"}))

    def test_the_hub_draws(self):
        """The luck is the hub's: a seed it hands to every player alike, and a deck it shuffles, keeps and draws from."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        room = self.call("will", "/api/v1/games", {"kind": "bingo", "open": True, "setup": {"rules": 1, "deck": {"size": 75}}})[1]["game"]
        path = "/api/v1/games/%d" % room["id"]
        self.assertTrue(isinstance(room["hub_seed"], int) and room["hub_seed"] > 0)
        self.assertEqual((room["deck_left"], room["setup"]), (75, {"deck": {"size": 75}, "rules": 1}))
        self.call("maya", path + "/join", {"join": True})
        self.assertEqual(self.call("maya", path)[1]["game"]["hub_seed"], room["hub_seed"])  # (the same seed for everyone)
        # a player asks; the hub draws and puts it on the list for everyone
        status, first = self.call("maya", path + "/draw", {})
        self.assertEqual((status, first["seq"], len(first["items"]), first["left"]), (200, 2, 1, 74))
        events = self.call("will", path + "/events?after=1")[1]["events"]
        self.assertEqual([(e["kind"], e["by"], e["body"]) for e in events], [("draw", maya, {"items": first["items"], "left": 74})])
        # two asking at once on the same list: one draw only
        self.assertEqual(self.call("will", path + "/draw", {"after": 1}), (409, {"error": "stale", "seq": 2}))
        self.assertEqual(self.call("will", path + "/draw", {"after": 2})[0], 200)
        # a device can't put a ball (or a join) on the list itself, nor can someone who isn't playing draw
        self.assertEqual(self.call("will", path + "/events", {"kind": "draw", "body": {"items": [1]}}), (400, {"error": "bad_kind"}))
        self.assertEqual(self.call("will", path + "/events", {"kind": "join", "body": {}}), (400, {"error": "bad_kind"}))
        self.assertEqual(self.call("sam", path + "/draw", {})[0], 404)
        # the whole cage: every number once, in no order a device knew beforehand; then it's empty
        rest = self.call("will", path + "/draw", {"count": 73})[1]
        self.assertEqual(rest["left"], 0)
        drawn = [i for e in self.call("will", path + "/events")[1]["events"] if e["kind"] == "draw" for i in e["body"]["items"]]
        self.assertEqual(sorted(drawn), list(range(1, 76)))
        self.assertNotEqual(drawn, list(range(1, 76)))
        self.assertEqual(self.call("will", path + "/draw", {}), (409, {"error": "empty"}))
        self.assertEqual(self.call("will", path)[1]["game"]["deck_left"], 0)
        self.assertNotIn("deck", json.dumps(self.call("will", path)[1]["game"]).replace('"deck": {"size": 75}', "").replace('"deck_left"', ""))
        # who may draw; a list of items; bad decks; a game without one
        mine = self.call("will", "/api/v1/games", {"kind": "tiles", "players": [maya], "turn": maya,
                                                     "setup": {"deck": {"items": ["red", "blue", "red", 7]}, "draw": "turn"}})[1]["game"]
        self.assertEqual(self.call("will", "/api/v1/games/%d/draw" % mine["id"], {}), (409, {"error": "not_yours"}))
        self.assertEqual(sorted(map(str, self.call("maya", "/api/v1/games/%d/draw" % mine["id"], {"count": 4})[1]["items"])), ["7", "blue", "red", "red"])
        host = self.call("will", "/api/v1/games", {"kind": "bingo", "players": [maya], "setup": {"deck": {"size": 3}, "draw": "creator"}})[1]["game"]
        self.assertEqual(self.call("maya", "/api/v1/games/%d/draw" % host["id"], {}), (409, {"error": "not_yours"}))
        self.assertEqual(self.call("will", "/api/v1/games/%d/draw" % host["id"], {})[0], 200)
        for bad in ({"deck": {"size": 0}}, {"deck": {"size": 501}}, {"deck": {"items": []}}, {"deck": {"items": [[1]]}},
                    {"deck": {"size": 3, "items": [1]}}, {"deck": 75}, {"draw": "anyone"}, {"deck": {"items": ["x" * 30]}}):
            self.assertEqual(self.call("will", "/api/v1/games", {"kind": "bingo", "setup": bad}), (400, {"error": "bad_setup"}), bad)
        plain = self.call("will", "/api/v1/games", {"kind": "mancala", "players": [maya]})[1]["game"]
        self.assertEqual((plain["deck_left"], plain["hub_seed"] > 0), (None, True))
        self.assertEqual(self.call("will", "/api/v1/games/%d/draw" % plain["id"], {}), (400, {"error": "no_deck"}))
        self.assertEqual(self.call("will", "/api/v1/games/%d/draw" % plain["id"], {"count": 0}), (400, {"error": "bad_request"}))
        # over: no more draws
        self.call("will", path + "/events", {"kind": "end", "body": {}, "over": {"winner": will}})
        self.assertEqual(self.call("will", path + "/draw", {}), (409, {"error": "over"}))

    def test_a_bingo_room_takes_twelve(self):
        """Eleven asked and whoever made it (the owner, 2026-12-21: "Raise the bingo limit to 11"): the hub's twelve to
        a room. One more asked is one too many, and with the twelve in it there's no seat for anyone else."""
        others = [self.hub.db.add_user("friend%d" % n) for n in range(1, 13)]
        setup = {"rules": 1, "deck": {"size": 75}, "draw": "any", "every": 8, "ready": True}
        status, made = self.call("will", "/api/v1/games", {"kind": "bingo", "invite": others[:11], "setup": setup})
        self.assertEqual((status, len(made["game"]["invited"]), made["game"]["seats"]), (200, 11, 12))
        status, why = self.call("will", "/api/v1/games", {"kind": "bingo", "invite": others, "setup": setup})
        self.assertEqual((status, why["error"]), (400, "bad_players"))
        for other in others[:11]:
            self.assertTrue(self.hub.games.join(made["game"]["id"], other)[0])
        room = self.hub.games.game(made["game"]["id"])
        self.assertEqual((len(room["players"]), room["invited"]), (12, []))
        # (not open: someone not asked can't see it; opened to everyone: it's full)
        self.assertEqual(self.hub.games.join(room["id"], others[11])[1], "not_found")
        self.hub.games.set_open(room["id"], self.ids["will"], True)
        self.assertEqual(self.hub.games.join(room["id"], others[11])[1], "full")

    def test_a_room_for_two(self):
        """setup.seats: a room that fills up (Mancala's two)."""
        will, maya = self.ids["will"], self.ids["maya"]
        room = self.call("will", "/api/v1/games", {"kind": "mancala", "open": True, "turn": will, "setup": {"rules": 1, "seats": 2}})[1]["game"]
        self.assertEqual(room["seats"], 2)
        path = "/api/v1/games/%d" % room["id"]
        self.assertEqual(self.call("maya", path + "/join", {"join": True})[0], 200)
        self.assertEqual(self.call("sam", path + "/join", {"join": True}), (409, {"error": "full"}))
        self.assertEqual(self.call("maya", path + "/join", {"join": True})[0], 200)  # (already in: fine)
        self.assertEqual([g["seats"] for g in self.call("sam", "/api/v1/games")[1]["games"] if g["id"] == room["id"]], [2])
        for bad in (1, 13, "2", True):
            self.assertEqual(self.call("will", "/api/v1/games", {"kind": "mancala", "setup": {"seats": bad}}), (400, {"error": "bad_setup"}), bad)
        self.assertEqual(self.call("will", "/api/v1/games", {"kind": "mancala", "players": [maya, self.ids["sam"]], "setup": {"seats": 2}}),
                         (400, {"error": "bad_players"}))
        self.assertEqual(self.call("will", "/api/v1/games", {"kind": "bingo"})[1]["game"]["seats"], 12)
        # moves in turn; the last one ends it
        self.assertEqual(self.call("maya", path + "/events", {"kind": "move", "after": 1, "body": {"pit": 8}, "turn": will}), (409, {"error": "not_your_turn"}))
        self.assertEqual(self.call("will", path + "/events", {"kind": "move", "after": 1, "body": {"pit": 3}, "turn": will})[0], 200)
        self.assertEqual(self.call("will", path + "/events", {"kind": "move", "after": 2, "body": {"pit": 1}, "turn": maya})[0], 200)
        self.assertEqual(self.call("maya", path + "/events", {"kind": "resign", "body": {"pit": 0}, "over": {"winner": will, "resigned": maya}})[0], 200)
        self.assertEqual(self.call("will", path)[1]["game"]["result"], {"winner": will, "resigned": maya})

    def test_invites(self):
        """A game made for people asked by name: they see it, join it or say no; its maker can take an invite back; nobody else may join."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        status, data = self.call("will", "/api/v1/games", {"kind": "wordtiles", "turn": will, "invite": [maya, sam], "setup": {"rules": 1, "seats": 3}})
        self.assertEqual(status, 200)
        game = data["game"]
        self.assertEqual((game["players"], game["invited"], game["open"]), ([will], [maya, sam], False))
        path = "/api/v1/games/%d" % game["id"]
        # those asked see it among their games, and in their check-in
        self.assertIn(game["id"], [g["id"] for g in self.call("maya", "/api/v1/games")[1]["games"]])
        self.assertEqual(self.call("maya", path)[0], 200)
        summary = self.call("maya", "/api/v1/checkin", {})[1]["games"]
        self.assertEqual((summary["invites"], summary["invite_ids"]), (1, [game["id"]]))
        poll = "/api/v1/games/invites"
        self.assertEqual(Client(self.port).request("GET", poll)[0], 401)
        self.assertEqual(self.call("maya", poll), (200, {"invite_ids": [game["id"]]}))
        self.assertEqual(self.call("will", poll), (200, {"invite_ids": []}))
        # bad invites
        for bad in ([], [will], [maya, maya], [9999], ["2"], "x"):
            self.assertEqual(self.call("will", "/api/v1/games", {"kind": "wordtiles", "invite": bad, "setup": {"seats": 4}}), (400, {"error": "bad_players"}), bad)
        self.assertEqual(self.call("will", "/api/v1/games", {"kind": "wordtiles", "invite": [maya, sam], "setup": {"seats": 2}}), (400, {"error": "bad_players"}))
        # maya joins; sam says no
        self.assertEqual(self.call("maya", path + "/join", {"join": True})[0], 200)
        status, data = self.call("sam", path + "/decline", {})
        self.assertEqual((status, data["game"]["players"], data["game"]["invited"]), (200, [will, maya], []))
        self.assertEqual(self.call("sam", path + "/join", {"join": True}), (404, {"error": "not_found"}))
        self.assertEqual(self.call("sam", path)[0], 404)
        self.assertEqual(self.call("sam", path + "/decline", {}), (404, {"error": "not_found"}))
        kinds = [(e["kind"], e["body"]) for e in self.call("will", path + "/events")[1]["events"]]
        self.assertEqual(kinds, [("join", {}), ("decline", {"who": sam})])
        for person in ("maya", "sam"):
            self.assertEqual(self.call(person, poll)[1]["invite_ids"], [])
        # a device can't put the hub's own kinds on the list
        self.assertEqual(self.call("will", path + "/events", {"kind": "decline", "body": {"who": maya}}), (400, {"error": "bad_kind"}))
        # taking an invite back: only the maker, only someone still asked
        game2 = self.call("will", "/api/v1/games", {"kind": "mancala", "turn": will, "invite": [sam], "setup": {"rules": 1, "seats": 2}})[1]["game"]
        path2 = "/api/v1/games/%d" % game2["id"]
        self.assertEqual(self.call("sam", path2 + "/uninvite", {"who": sam}), (404, {"error": "not_found"}))
        self.assertEqual(self.call("will", path2 + "/uninvite", {"who": maya}), (404, {"error": "not_found"}))
        status, data = self.call("will", path2 + "/uninvite", {"who": sam})
        self.assertEqual((status, data["game"]["invited"]), (200, []))
        self.assertNotIn(game2["id"], [g["id"] for g in self.call("sam", "/api/v1/games")[1]["games"]])
        self.assertEqual(self.call("sam", poll)[1]["invite_ids"], [])
        # an open game keeps a seat for each one asked
        game3 = self.call("will", "/api/v1/games", {"kind": "bingo", "turn": will, "invite": [sam], "setup": {"seats": 2}})[1]["game"]
        self.assertEqual(self.call("maya", "/api/v1/games/%d/join" % game3["id"], {"join": True}), (404, {"error": "not_found"}))
        self.assertEqual(self.call("sam", "/api/v1/games/%d/join" % game3["id"], {"join": True})[0], 200)
        # people: how many games each has finished with me
        self.call("will", path + "/events", {"kind": "resign", "body": {}, "over": {"winner": maya}})
        people = {p["id"]: p for p in self.call("maya", "/api/v1/people")[1]["people"]}
        self.assertEqual((people[will]["together"], people[sam]["together"], people[maya]["together"]), (1, 0, 0))

    def test_playing_again(self):
        """A game made after another (Play again): tied to it as its `next`, seen in its news, a finished game's news held till
        there's one; two who press at once get one game; only a player of the game before may ask; the latest one made wins."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        first = self.call("will", "/api/v1/games", {"kind": "battleship", "turn": will, "invite": [maya], "setup": {"rules": 1, "seats": 2}})[1]["game"]
        path = "/api/v1/games/%d" % first["id"]
        self.call("maya", path + "/join", {"join": True})
        news = self.call("maya", path + "/events")[1]
        self.assertEqual((news["follow"], news.get("next")), (True, None))
        self.call("will", path + "/events", {"kind": "resign", "body": {}, "over": {"winner": maya}})
        again = {"kind": "battleship", "turn": maya, "invite": [will], "setup": {"rules": 1, "seats": 2}, "after": first["id"]}
        # only a player of that game may ask, and only for a game that's there
        self.assertEqual(self.call("sam", "/api/v1/games", dict(again, invite=[will])), (404, {"error": "not_found"}))
        self.assertEqual(self.call("maya", "/api/v1/games", dict(again, after=99999)), (404, {"error": "not_found"}))
        self.assertEqual(self.call("maya", "/api/v1/games", dict(again, after="1")), (400, {"error": "bad_request"}))
        # a finished game's news held for a game after it: Maya asks (Play again), and Will's table, waiting, hears of it at once
        heard = {}

        def follow():
            started = time.monotonic()
            heard["news"] = self.call("will", path + "/events?after=%d&wait=10&follow=1" % news["seq"])[1]
            heard["took"] = time.monotonic() - started
        waiter = threading.Thread(target=follow)
        waiter.start()
        time.sleep(0.5)
        status, made = self.call("maya", "/api/v1/games", again)
        waiter.join(15)
        self.assertEqual(status, 200)
        second = made["game"]
        self.assertEqual((second["players"], second["invited"], second["by"]), ([maya], [will], maya))
        self.assertLess(heard["took"], 5)
        self.assertEqual(heard["news"]["next"], {"id": second["id"], "kind": "battleship", "by": maya, "players": [maya],
                                                  "invited": [will], "state": "playing"})
        # Will presses Play again too: he's asked to Maya's already, so it's that one (nothing new made)
        count = self.hub.db.one("SELECT COUNT(*) AS n FROM games")["n"]
        status, taken = self.call("will", "/api/v1/games", dict(again, turn=will, invite=[maya]))
        self.assertEqual((status, taken["error"], taken["game"]["id"]), (409, "next_taken", second["id"]))
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM games")["n"], count)
        # a finished game's news without `follow` isn't held (older devices), and with it but a game after it there, isn't either
        started = time.monotonic()
        self.assertEqual(self.call("will", path + "/events?after=%d&wait=10" % news["seq"])[1]["next"]["id"], second["id"])
        self.assertEqual(self.call("will", path + "/events?after=%d&wait=10&follow=1" % news["seq"])[1]["next"]["id"], second["id"])
        self.assertLess(time.monotonic() - started, 3)
        # with nothing after it, a held one ends when its time's up, saying so
        lone = self.call("will", "/api/v1/games", {"kind": "mancala", "turn": will, "invite": [sam], "setup": {"rules": 1, "seats": 2}})[1]["game"]
        lone_path = "/api/v1/games/%d" % lone["id"]
        self.call("sam", lone_path + "/join", {"join": True})
        self.call("sam", lone_path + "/events", {"kind": "resign", "body": {}, "over": {"winner": will}})
        started = time.monotonic()
        quiet = self.call("sam", lone_path + "/events?wait=1&follow=1")[1]
        self.assertTrue(0.8 < time.monotonic() - started < 5)
        self.assertEqual((quiet["state"], quiet.get("next"), quiet["follow"]), ("over", None, True))
        # Will says no to Maya's: it isn't his to see any more; he asks for Mancala after the same game, and that's the game after it now
        self.call("will", "/api/v1/games/%d/decline" % second["id"], {})
        self.assertIsNone(self.call("will", path + "/events")[1].get("next"))
        status, third = self.call("will", "/api/v1/games", dict(again, kind="mancala", turn=will, invite=[maya]))
        self.assertEqual(status, 200)
        self.assertEqual(self.call("maya", path + "/events")[1]["next"]["id"], third["game"]["id"])
        self.assertEqual(self.call("maya", path + "/events")[1]["next"]["kind"], "mancala")
        # a player of the game before who isn't asked to the game after it doesn't see it
        trio = self.call("will", "/api/v1/games", {"kind": "hangman", "invite": [maya, sam], "setup": {"rules": 1, "seats": 3}})[1]["game"]
        trio_path = "/api/v1/games/%d" % trio["id"]
        self.call("maya", trio_path + "/join", {"join": True})
        self.call("sam", trio_path + "/join", {"join": True})
        self.call("will", trio_path + "/events", {"kind": "end", "body": {}, "over": {"winner": will}})
        self.assertEqual(self.call("will", "/api/v1/games", {"kind": "mancala", "invite": [maya], "setup": {"rules": 1, "seats": 2}, "after": trio["id"]})[0], 200)
        self.assertEqual(self.call("maya", trio_path + "/events")[1]["next"]["kind"], "mancala")
        self.assertIsNone(self.call("sam", trio_path + "/events")[1].get("next"))

    def test_glance_wins_and_pace(self):
        """A game's glance (the latest a player's device said), wins against each friend, a turn limit and skipping a late turn."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        game = self.call("will", "/api/v1/games", {"kind": "wordtiles", "players": [will, maya, sam], "turn": will, "setup": {"seats": 3, "pace": 3}})[1]["game"]
        path = "/api/v1/games/%d" % game["id"]
        self.assertEqual((game["pace"], game["late"], game["glance"]), (3, False, None))
        # glance: a player's, the latest kept, 2 KB at most; not someone else's
        self.assertEqual(self.call("maya", path + "/glance", {"glance": {"scores": {str(will): 10}, "board": "0" * 225}}), (200, {"ok": True}))
        self.assertEqual(self.call("will", path)[1]["game"]["glance"], {"scores": {str(will): 10}, "board": "0" * 225})
        self.assertEqual(self.call("will", path + "/glance", {"glance": {"board": "x" * 3000}}), (400, {"error": "bad_body"}))
        self.assertEqual(self.call("will", path + "/glance", {"glance": "x"}), (400, {"error": "bad_body"}))
        # not late yet: no skipping
        self.assertEqual(self.call("maya", path + "/skip", {}), (409, {"error": "not_late"}))
        # four days on: Will's turn is late; he can't skip himself; Maya skips it: Maya's turn (the next seat)
        self.hub.db.run("UPDATE games SET updated_at = updated_at - 4 * 86400 WHERE id = ?", (game["id"],))
        self.assertTrue(self.call("sam", path)[1]["game"]["late"])
        self.assertEqual(self.call("will", path + "/skip", {}), (409, {"error": "your_turn"}))
        status, data = self.call("sam", path + "/skip", {})
        self.assertEqual((status, data["game"]["turn"], data["game"]["late"]), (200, maya, False))
        events = self.call("will", path + "/events")[1]["events"]
        self.assertEqual((events[-1]["kind"], events[-1]["body"], events[-1]["by"]), ("skip", {"who": will}, sam))
        self.assertEqual(self.call("will", path + "/events", {"kind": "skip", "body": {}}), (400, {"error": "bad_kind"}))
        # a pace out of range: no limit
        g2 = self.call("will", "/api/v1/games", {"kind": "wordtiles", "players": [will, maya], "setup": {"pace": 99}})[1]["game"]
        self.assertEqual(g2["pace"], None)
        # wins: the result's winner, else the glance's
        self.call("will", path + "/glance", {"glance": {"winner": maya, "final": {str(maya): 300, str(will): 200}}})
        self.call("will", path + "/events", {"kind": "resign", "body": {}, "over": {"reason": "out"}})
        g3 = self.call("will", "/api/v1/games", {"kind": "mancala", "players": [will, maya], "setup": {}})[1]["game"]
        self.call("will", "/api/v1/games/%d/events" % g3["id"], {"kind": "resign", "body": {}, "over": {"winner": will}})
        people = {p["id"]: p for p in self.call("will", "/api/v1/people")[1]["people"]}
        self.assertEqual((people[maya]["together"], people[maya]["wins"], people[maya]["losses"]), (2, 1, 1))
        self.assertEqual((people[sam]["together"], people[sam]["wins"], people[sam]["losses"]), (1, 0, 0))

    def test_hands(self):
        """A game with hands: private draws, spends checked against the hand, swaps back into the deck, the hands shown at the end."""
        will, maya = self.ids["will"], self.ids["maya"]
        tiles = ["A", "B", "C", "D", "E", "F", "G", "H", "?", "?"]
        game = self.call("will", "/api/v1/games", {"kind": "wordtiles", "open": True, "turn": will,
                                                    "setup": {"rules": 1, "seats": 2, "hands": True, "deck": {"items": tiles}}})[1]["game"]
        path = "/api/v1/games/%d" % game["id"]
        self.call("maya", path + "/join", {"join": True})
        status, mine = self.call("will", path + "/draw", {"count": 3, "private": True})
        self.assertEqual((status, len(mine["items"]), mine["left"]), (200, 3, 7))
        maya_draw = self.call("maya", path + "/draw", {"count": 3, "private": True})[1]
        # the others see how many, not what; the player sees their own
        seen_by_maya = [e for e in self.call("maya", path + "/events")[1]["events"] if e["kind"] == "draw"]
        self.assertEqual([(e["by"], e["body"], "mine" in e) for e in seen_by_maya],
                         [(will, {"count": 3, "left": 7}, False), (maya, {"count": 3, "left": 4}, True)])
        self.assertEqual(seen_by_maya[1]["mine"], {"items": maya_draw["items"]})
        self.assertNotIn(json.dumps(mine["items"]), json.dumps(self.call("maya", path + "/events")[1]))
        self.assertIsNone(self.call("maya", path)[1]["game"]["hands"])
        # spending what isn't held: refused, nothing changes
        absent = [t for t in tiles if t not in mine["items"]][0]
        seq = self.call("will", path)[1]["game"]["seq"]
        self.assertEqual(self.call("will", path + "/events", {"kind": "move", "after": seq, "body": {"type": "play"}, "turn": maya,
                                                              "spend": mine["items"] + [absent] * 3}), (409, {"error": "not_in_hand"}))
        # a play: spent for all to see, and two more drawn for Will alone, in one go
        status, played = self.call("will", path + "/events", {"kind": "move", "after": seq, "body": {"type": "play"}, "turn": maya,
                                                              "spend": mine["items"][:2], "draw": 2})
        self.assertEqual((status, played["seq"], len(played["items"])), (200, seq + 1, 2))
        events = self.call("maya", path + "/events?after=%d" % seq)[1]["events"]
        self.assertEqual([(e["kind"], e.get("spent"), e["body"]) for e in events],
                         [("move", mine["items"][:2], {"type": "play"}), ("draw", None, {"count": 2, "left": 2})])
        # a swap: secret (only Maya sees which), back into the deck, as many drawn again
        seq = self.call("maya", path)[1]["game"]["seq"]
        status, swapped = self.call("maya", path + "/events", {"kind": "move", "after": seq, "body": {"type": "swap", "n": 2}, "turn": will,
                                                               "spend": maya_draw["items"][:2], "secret": True, "back": True, "draw": 2})
        self.assertEqual((status, len(swapped["items"])), (200, 2))
        will_sees = self.call("will", path + "/events?after=%d" % seq)[1]["events"]
        maya_sees = self.call("maya", path + "/events?after=%d" % seq)[1]["events"]
        self.assertEqual(("spent" in will_sees[0], "mine" in will_sees[0], maya_sees[0]["mine"]), (False, False, {"spent": maya_draw["items"][:2]}))
        self.assertEqual(self.call("will", path)[1]["game"]["deck_left"], 2)
        # spends and draws only in a game with hands; at most MAX_REFILL; back needs a spend
        plain = self.call("will", "/api/v1/games", {"kind": "mancala", "players": [maya], "turn": will})[1]["game"]
        self.assertEqual(self.call("will", "/api/v1/games/%d/events" % plain["id"], {"kind": "move", "after": 0, "body": {}, "spend": ["A"]}),
                         (400, {"error": "no_hands"}))
        for bad in ({"draw": 21}, {"draw": -1}, {"back": True}, {"spend": []}, {"spend": [[1]]}):
            self.assertEqual(self.call("will", path + "/events", dict({"kind": "chat", "body": {"t": 1}}, **bad))[0], 400, bad)
        # over: every hand shown
        self.call("will", path + "/events", {"kind": "resign", "body": {"by": will}, "over": {"winner": maya}})
        hands = self.call("maya", path)[1]["game"]["hands"]
        self.assertEqual(sorted(hands), sorted([str(will), str(maya)]))
        self.assertEqual(sorted(hands[str(will)]), sorted(mine["items"][2:] + played["items"]))
        self.assertEqual(sorted(hands[str(maya)]), sorted(maya_draw["items"][2:] + swapped["items"]))
        self.assertEqual(self.call("maya", path + "/events?after=999")[1]["hands"], hands)

    def test_todays_word(self):
        """One Five Letters word a day for everyone on the hub; a result each (the first stands); who played, never the word, on the Games page."""
        import re as _re
        from gzhub import daily as daily_mod
        will, maya = self.ids["will"], self.ids["maya"]
        d = self.hub.daily
        # the hub's words are the Kindle's own list
        lua = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "plugins", "gzreader.koplugin", "gzreader_wordguess.lua"), encoding="utf-8").read()
        kindle = _re.search(r"G\.WORDS = \[\[\n(.*?)\]\]", lua, _re.S).group(1).split()
        self.assertEqual(sorted(daily_mod.WORDS), sorted(kindle))
        self.assertTrue(all(len(w) == 5 and w.isalpha() and w.isupper() for w in daily_mod.WORDS))
        # a word a day, none again until all have come; the same for everyone asking; another hub key, another order
        days = [(datetime.date(2026, 12, 16) + datetime.timedelta(days=i)).isoformat() for i in range(len(set(daily_mod.WORDS)))]
        words = [d.word(day) for day in days]
        self.assertEqual(len(set(words)), len(words))
        self.assertEqual(d.word(days[0]), d.word(days[0]))
        other = daily_mod.Daily(self.hub.db)
        other.key = lambda: "another hub's key"
        self.assertNotEqual([other.word(day) for day in days[:20]], words[:20])
        self.assertEqual(d.day(time.mktime((2026, 12, 16, 23, 59, 0, 0, 0, -1))), "2026-12-16")
        self.assertEqual(d.day_before("2027-01-01"), "2026-12-31")
        # from two Kindles: the same day and word
        status, mine = self.call("will", "/api/v1/daily/wordguess")
        theirs = self.call("maya", "/api/v1/daily/wordguess")[1]
        today = d.day()
        self.assertEqual((status, mine["day"], mine["word"], mine["tries"], mine["results"], mine["me"]), (200, today, d.word(today), 6, [], will))
        self.assertEqual((theirs["day"], theirs["word"], theirs["me"]), (today, mine["word"], maya))
        # a result each: the first stands; the fewest guesses first, then a word not found
        got = self.call("will", "/api/v1/daily/wordguess", {"day": today, "tries": 4, "won": True})
        self.assertEqual(got, (200, {"day": today, "me": will, "results": [{"id": will, "name": "will", "tries": 4, "won": True}]}))
        self.call("will", "/api/v1/daily/wordguess", {"day": today, "tries": 2, "won": True})
        self.call("maya", "/api/v1/daily/wordguess", {"day": today, "tries": 6, "won": False})
        results = self.call("maya", "/api/v1/daily/wordguess")[1]["results"]
        self.assertEqual([(r["id"], r["tries"], r["won"]) for r in results], [(will, 4, True), (maya, 6, False)])
        # yesterday's still counts (finished after midnight); another day, or nonsense, doesn't
        self.assertEqual(self.call("maya", "/api/v1/daily/wordguess", {"day": d.day_before(today), "tries": 3, "won": True})[0], 200)
        self.assertEqual(self.call("maya", "/api/v1/daily/wordguess", {"day": "2020-01-01", "tries": 3, "won": True}), (409, {"error": "wrong_day"}))
        for bad in ({"day": today, "tries": 0, "won": True}, {"day": today, "tries": 7, "won": True}, {"day": today, "tries": "3", "won": True},
                    {"day": today, "tries": 3, "won": 1}, {"tries": 3, "won": True}):
            self.assertEqual(self.call("will", "/api/v1/daily/wordguess", bad), (400, {"error": "bad_request"}))
        self.assertEqual(d.put(will, today, 3, True, now=time.time() + 3 * 86400), (None, "wrong_day"))
        # the Games page: who played and how; never the word. Ten of the 437 words are on the page whatever the day's
        # word is ("LABEL", "SOLID" and "TABLE" in its styles, "limit" and "start" in what it says), so looking for the word
        # among the page's words failed one run in forty-four. Instead the word is counted on the page, and counted
        # again on the same page of a hub with another key, whose word today is another one: a page that showed the
        # day's word would have it once more than that page has
        def words_on(text):
            return _re.sub(r"<[^>]+>", " ", text).upper().split()
        page = self.web.get("/games")[1]
        self.assertIn('id="daily-word"', page)
        self.assertIn('<li data-daily="%d"><b>will</b><span>4 of 6</span></li>' % will, page)
        self.assertIn("<span>not found</span>", page)
        def set_key(value):
            self.hub.db.run("INSERT OR REPLACE INTO hub_settings (key, value) VALUES ('daily_key', ?)", (value,))
            d._order = None
        key_was = d.key()
        for tried in range(1, 20):
            set_key("another hub's key %d" % tried)
            if d.word(today) != mine["word"]:
                break
        other_word, other_page = d.word(today), self.web.get("/games")[1]
        set_key(key_was)
        self.assertEqual((d.word(today), other_word != mine["word"]), (mine["word"], True))
        self.assertEqual((words_on(page).count(mine["word"]), words_on(other_page).count(other_word)),
                         (words_on(other_page).count(mine["word"]), words_on(page).count(other_word)))
        # nothing of it in the hub's activity
        self.assertFalse([row for row in self.hub.db.all("SELECT text FROM activity") if mine["word"].lower() in row["text"].lower().split()])

    def test_challenges(self):
        """The same puzzle for everyone asked: a result each (once), and the hub ranks them when everyone's done."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        spec = {"seed": "abc", "title": "Animals", "entries": [{"word": "OTTER", "clue": "River swimmer"}]}
        status, data = self.call("will", "/api/v1/games", {"kind": "challenge", "invite": [maya, sam],
                                                           "setup": {"game": "words", "title": "Animals", "spec": spec, "v": 1, "seats": 3}})
        self.assertEqual(status, 200)
        game = data["game"]
        path = "/api/v1/games/%d" % game["id"]
        # on the lists: which game, and who's done
        listed = next(g for g in self.call("maya", "/api/v1/games")[1]["games"] if g["id"] == game["id"])
        self.assertEqual(listed["challenge"], {"game": "words", "title": "Animals", "results": []})
        self.assertNotIn("setup", listed)
        self.assertEqual(self.call("maya", path)[1]["game"]["setup"]["spec"], spec)
        self.call("maya", path + "/join", {"join": True})
        self.call("sam", path + "/join", {"join": True})
        # a result each: will finishes in 300 s with one help (330), maya in 320 s (320); a second is refused
        got = self.call("will", path + "/events", {"kind": "result", "body": {"done": True, "d": 300, "h": 1}})
        self.assertEqual((got[0], got[1]["state"]), (200, "playing"))
        self.assertEqual(self.call("will", path + "/events", {"kind": "result", "body": {"done": True, "d": 1}}), (409, {"error": "done_already"}))
        self.call("maya", path + "/events", {"kind": "result", "body": {"done": True, "d": 320, "h": 0}})
        self.assertEqual(self.call("sam", path + "/events", {"kind": "settled", "body": {}}), (400, {"error": "bad_kind"}))
        status, got = self.call("sam", path + "/events", {"kind": "result", "body": {"done": False}})
        self.assertEqual((status, got["state"]), (200, "over"))
        result = got["result"]
        self.assertEqual(result["winner"], maya)
        self.assertEqual([(r["who"], r["place"], r["done"]) for r in result["ranking"]], [(maya, 1, True), (will, 2, True), (sam, 3, False)])
        events = self.call("will", path + "/events?after=0")[1]["events"]
        self.assertEqual(events[-1]["kind"], "settled")
        # the same time and help: no single winner
        g2 = self.call("will", "/api/v1/games", {"kind": "challenge", "invite": [maya], "setup": {"game": "maze", "spec": {"seed": "x"}, "seats": 2}})[1]["game"]
        p2 = "/api/v1/games/%d" % g2["id"]
        self.call("maya", p2 + "/join", {"join": True})
        self.call("will", p2 + "/events", {"kind": "result", "body": {"done": True, "d": 100, "h": 0}})
        got = self.call("maya", p2 + "/events", {"kind": "result", "body": {"done": True, "d": 100, "h": 0}})[1]
        self.assertEqual((got["result"]["winner"], [r["place"] for r in got["result"]["ranking"]]), (0, [1, 1]))
        # asked but not answered: it waits; saying no ends it
        g3 = self.call("will", "/api/v1/games", {"kind": "challenge", "invite": [sam], "setup": {"game": "mahjong", "spec": {"seed": "y"}, "seats": 2}})[1]["game"]
        p3 = "/api/v1/games/%d" % g3["id"]
        self.assertEqual(self.call("will", p3 + "/events", {"kind": "result", "body": {"done": True, "d": 50}})[1]["state"], "playing")
        self.call("sam", p3 + "/decline", {"no": True})
        over = self.call("will", p3)[1]["game"]
        self.assertEqual((over["state"], over["result"]["winner"]), ("over", 0))
        # a week on, one nobody finished ends with what there is
        g4 = self.call("will", "/api/v1/games", {"kind": "challenge", "invite": [maya], "setup": {"game": "cross", "spec": {"seed": "z"}, "seats": 2}})[1]["game"]
        self.hub.db.run("UPDATE games SET created_at = created_at - ? WHERE id = ?", (8 * 86400, g4["id"]))
        listed = next(g for g in self.call("will", "/api/v1/games")[1]["games"] if g["id"] == g4["id"])
        self.assertEqual((listed["state"], listed["result"]["winner"], listed["result"]["ranking"]), ("over", 0, []))
        # a household can turn challenges off
        self.web.post("/games/settings", {"csrf": self.web.csrf(), "on_bingo": "1", "on_mancala": "1", "on_wordtiles": "1", "on_mosaic": "1"})
        self.assertEqual(self.call("will", "/api/v1/games", {"kind": "challenge", "invite": [maya], "setup": {"game": "maze", "seats": 2}}), (409, {"error": "kind_off"}))

    def test_leaderboard(self):
        """Who's finished the most this week, this month and all told; challenges won; days running; not those who said no."""
        will, maya, sam = self.ids["will"], self.ids["maya"], self.ids["sam"]
        g = self.hub.games
        now = time.time()
        week, month = g.week_of(now), time.strftime("%Y-%m", time.localtime(now))
        self.call("will", "/api/v1/checkin", {"game_stats": {
            "words": {"played": 40, "week": week, "wk": 3, "month": month, "mo": 9, "best": 95},
            "all": {"played": 60, "week": week, "wk": 5, "month": month, "mo": 12, "run": 4, "best_run": 9}}})
        self.call("maya", "/api/v1/checkin", {"game_stats": {
            "words": {"played": 10, "week": week, "wk": 6, "month": month, "mo": 6, "best": 80},
            "all": {"played": 10, "week": week, "wk": 6, "month": month, "mo": 6, "run": 2}}})
        # sam's numbers are an old week's, and he'd rather not be on it at all
        self.call("sam", "/api/v1/checkin", {"game_stats": {"words": {"played": 99, "week": "2020-01-06", "wk": 50}, "all": {"played": 99, "hide": 1}}})
        status, b = self.call("will", "/api/v1/leaderboard?period=week")
        self.assertEqual((status, b["period"], b["me"]), (200, "week", will))
        self.assertEqual(b["total"], [{"id": maya, "n": 6}, {"id": will, "n": 5}])
        self.assertEqual(b["games"]["words"], [{"id": maya, "n": 6, "best": 80}, {"id": will, "n": 3, "best": 95}])
        self.assertEqual(b["running"], [{"id": will, "n": 4, "best": 9}, {"id": maya, "n": 2, "best": None}])
        self.assertEqual(sorted(p["name"] for p in b["people"]), ["Maya", "will"])
        b = self.call("maya", "/api/v1/leaderboard?period=all")[1]
        self.assertEqual(b["total"], [{"id": will, "n": 60}, {"id": maya, "n": 10}])
        self.assertEqual(self.call("maya", "/api/v1/leaderboard?period=nonsense")[1]["period"], "week")
        # a challenge won counts
        c = self.call("will", "/api/v1/games", {"kind": "challenge", "invite": [maya], "setup": {"game": "maze", "spec": {"seed": "q"}, "seats": 2}})[1]["game"]
        path = "/api/v1/games/%d" % c["id"]
        self.call("maya", path + "/join", {"join": True})
        self.call("will", path + "/events", {"kind": "result", "body": {"done": True, "d": 60}})
        self.call("maya", path + "/events", {"kind": "result", "body": {"done": True, "d": 90}})
        for period in ("week", "month", "all"):
            self.assertEqual(self.call("sam", "/api/v1/leaderboard?period=" + period)[1]["challenges"], [{"id": will, "n": 1}], period)
        self.assertEqual(Client(self.port).request("GET", "/api/v1/leaderboard")[0], 401)
        # on the Games page: this week and all time
        text = html.unescape(self.web.get("/games")[1])
        self.assertIn("<h3>This week</h3>", text)
        self.assertRegex(text, r"<h3>This week</h3>.*<h4>Finished</h4><ol class=\"board\"><li><span class=\"place\">1</span>Maya<b>6</b>")
        self.assertNotIn("Sam<b>", text)

    def test_gone_with_the_person(self):
        will, maya = self.ids["will"], self.ids["maya"]
        game = self.call("will", "/api/v1/games", {"kind": "words", "players": [maya], "turn": maya})[1]["game"]
        self.call("maya", "/api/v1/messages", {"to": will, "text": "hello"})
        self.call("maya", "/api/v1/checkin", {"game_stats": {"words": {"played": 1}}})
        self.web.post("/people/%d/remove" % maya, {"csrf": self.web.csrf()})
        self.assertEqual(self.call("will", "/api/v1/games/%d" % game["id"])[1]["game"]["players"], [will])
        self.assertEqual(self.call("will", "/api/v1/messages")[1]["messages"], [])
        self.assertEqual(sorted(p["name"] for p in self.call("will", "/api/v1/people")[1]["people"]), ["Sam", "will"])
        self.assertNotIn("Maya", [p["name"] for p in self.hub.games.people()])


class AiService:
    """A stand-in AI service: Claude's Messages API and OpenAI's Chat Completions, answering what it's told to; and the
    lists of models in `pages` (path → answer; none: 404), each GET kept in `gets` (not in `seen`)."""

    def __init__(self):
        self.seen, self.next, self.gets, self.pages = [], [], [], {}
        service = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_a):
                pass

            def do_GET(self):
                service.gets.append({"path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()}})
                status, answer = (200, service.pages[self.path]) if self.path in service.pages else (404, {"error": {"message": "not found"}})
                if isinstance(answer, tuple):
                    status, answer = answer
                raw = json.dumps(answer).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
                service.seen.append({"path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()}, "body": body})
                status, answer = service.next.pop(0) if service.next else (200, service.reply(self.path, body))
                raw = json.dumps(answer).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)
        self.server = HTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    @staticmethod
    def reply(path, body):
        if path.endswith("/messages"):
            return {"model": body["model"] + "-20261007", "content": [{"type": "text", "text": "An answer."}], "stop_reason": "end_turn",
                    "usage": {"input_tokens": 1000, "output_tokens": 200}}
        return {"model": body["model"], "choices": [{"message": {"content": "Another answer."}, "finish_reason": "stop"}],
                "usage": {"prompt_tokens": 3000, "completion_tokens": 500}}

    def stop(self):
        self.server.shutdown()
        self.server.server_close()


class AiModels(HubCase):
    """The service's own list of models, with prices (gzhub/aigateway.py: fetch_models, look_up): on AI → Settings for
    the household's model and the daily paper's own, and on Customization → Daily paper (owner, 2026-12-20: "enable using
    a separate ai model for generating the daily paper on the hub", "can the hub pull a list of models from the ai
    connection? with prices?")."""

    CLAUDE = {
        "/v1/models?limit=1000": {"data": [
            {"type": "model", "id": "claude-fable-5-2", "display_name": "Claude Fable 5.2", "lifecycle": "active"},
            {"type": "model", "id": "claude-haiku-5-5", "display_name": "Claude Haiku 5.5", "lifecycle": "active"}],
            "has_more": True, "first_id": "claude-fable-5-2", "last_id": "claude-haiku-5-5"},
        "/v1/models?limit=1000&after_id=claude-haiku-5-5": {"data": [
            {"type": "model", "id": "claude-sonnet-4-5-20250929", "display_name": "Claude Sonnet 4.5", "lifecycle": "deprecated"},
            {"type": "model", "id": "claude-next-6", "display_name": "Claude Next 6", "lifecycle": "active"}],
            "has_more": False, "first_id": "claude-sonnet-4-5-20250929", "last_id": "claude-next-6"},
    }

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.service = AiService()
        self.addCleanup(self.service.stop)
        self.hub.ai.claude_url = "http://127.0.0.1:%d/v1/messages" % self.service.port
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(self.hub.db.user_by_name("will")["id"])})
        self.token = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1))[1]["token"]

    def settings(self, path="/ai/settings", **fields):
        form = {"csrf": self.web.csrf(), "service": "claude", "model": "", "url": "", "limit": "", "paper_on": "1"}
        form.update(fields)
        status, text, _h = self.web.post(path, form)
        return status, html.unescape(text)

    def ask(self, what):
        status, text, _h = Client(self.port).request("POST", "/api/v1/ai/ask", body={"text": "Hello", "what": what},
                                                     headers={"Authorization": "Bearer " + self.token, "Content-Type": "application/json"})
        return status, json.loads(text)

    def last_cost(self):
        return self.hub.db.one("SELECT cost FROM ai_usage ORDER BY id DESC LIMIT 1")["cost"]

    def test_claudes_models_with_anthropics_list_prices(self):
        self.service.pages = self.CLAUDE
        status, text = self.settings(on="1", key="sk-secret-for-tests")
        self.assertIn("Saved. 4 models from the service, with Anthropic's list prices.", text)
        # each page of the list in turn, with the key
        self.assertEqual([g["path"] for g in self.service.gets], ["/v1/models?limit=1000", "/v1/models?limit=1000&after_id=claude-haiku-5-5"])
        self.assertEqual({(g["headers"].get("x-api-key"), g["headers"].get("anthropic-version")) for g in self.service.gets}, {("sk-secret-for-tests", "2023-06-01")})
        kept = self.hub.ai.models()
        self.assertEqual([(m["id"], m["price"], m["old"]) for m in kept["models"]],
                         [("claude-fable-5-2", [8.0, 40.0], None), ("claude-haiku-5-5", [0.1, 0.5], None),
                          ("claude-sonnet-4-5-20250929", [3.0, 15.0], True), ("claude-next-6", None, None)])
        # never the key in what's kept, nor on the page
        self.assertFalse([r for r in self.hub.db.all("SELECT value FROM hub_settings") if "sk-secret" in r["value"]])
        page = html.unescape(self.web.get("/ai/settings")[1])
        self.assertNotIn("sk-secret", page)
        for part in ('<option value="claude-haiku-5-5" selected>Claude Haiku 5.5 · $0.10 in, $0.50 out</option>', "Claude Fable 5.2 · $8.00 in, $40.00 out",
                     "Claude Next 6 · price not known", '<optgroup label="Older (the service is retiring them)"><option value="claude-sonnet-4-5-20250929">'
                     "Claude Sonnet 4.5 · $3.00 in, $15.00 out", "4 models from Claude, looked up just now.", "Anthropic's list prices (December 2026)"):
            self.assertIn(part, page)
        # the paper's own model, from the same list: the hub's own first
        paper = page[page.index('id="ai-paper"'):]
        self.assertIn('<option value="" selected>The hub\'s model (claude-haiku-5-5)</option>', paper)
        self.assertIn("Claude Sonnet 4.5 · $3.00 in, $15.00 out", paper)
        self.settings(on="1", model="claude-haiku-5-5", paper_model="claude-sonnet-4-5-20250929")
        s = self.hub.ai.settings()
        self.assertEqual((s["model"], s["paper_model"]), ("claude-haiku-5-5", "claude-sonnet-4-5-20250929"))
        self.assertEqual(len(self.service.gets), 2)   # (nothing changed that needs the list again)
        # the paper asks with it, and its cost is the list's price (Sonnet 4.5: $3 in, $15 out a million); anything else the hub's
        self.assertEqual(self.ask("paper")[0], 200)
        self.assertEqual(self.service.seen[-1]["body"]["model"], "claude-sonnet-4-5-20250929")
        self.assertAlmostEqual(self.last_cost(), (1000 * 3 + 200 * 15) / 1e6)
        self.ask("explain")
        self.assertEqual(self.service.seen[-1]["body"]["model"], "claude-haiku-5-5")
        # Another model…: what's typed (also when it isn't on the list); with nothing typed, the paper has no model of its own
        self.settings(on="1", model="claude-haiku-5-5", paper_model="*", paper_model_other="claude-typed-1")
        self.assertEqual(self.hub.ai.settings()["paper_model"], "claude-typed-1")
        self.assertIn('<option value="*" selected>Another model…</option></select><input type="text" name="paper_model_other" value="claude-typed-1"',
                      self.web.get("/ai/settings")[1])
        self.settings(on="1", model="claude-haiku-5-5", paper_model="*")
        self.assertEqual(self.hub.ai.settings()["paper_model"], "")
        self.settings(on="1", model="*")
        self.assertEqual(self.hub.ai.model(), "claude-haiku-5-5")  # (Claude's own when none is set)
        # a model on the list without a price: its tokens counted at $0 (the AI tab asks for one); the list's prices aren't the page's own
        self.settings(on="1", model="claude-next-6")
        self.ask("explain")
        self.assertEqual(self.last_cost(), 0)
        self.assertIn("No price is set for claude-next-6", html.unescape(self.web.get("/ai")[1]))
        self.assertNotIn("claude-sonnet-4-5-20250929", self.hub.ai.settings()["prices"])
        self.assertIn("ai: the service's models were looked up (4)", "\n".join(self.log))

    def test_an_openai_style_services_list_and_its_prices(self):
        port = self.service.port
        self.service.pages = {
            "/api/v1/models": {"data": [
                {"id": "openai/gpt-test", "name": "OpenAI: GPT Test", "pricing": {"prompt": "0.000002", "completion": "0.000008"}},
                {"id": "free/model:free", "name": "A free one", "pricing": {"prompt": "0", "completion": "0"}},
                {"id": "openrouter/auto", "name": "Auto Router", "pricing": {"prompt": "-1", "completion": "-1"}},
                {"id": "bad\nname"}, "together/one"],
                "links": {"next": "/api/v1/models?page=2"}},
            "/api/v1/models?page=2": {"data": [
                {"id": "anthropic/claude-haiku-5-5", "name": "Anthropic: Claude Haiku 5.5", "pricing": {"prompt": "0.0000001", "completion": "0.0000005"}},
                {"id": "together/two", "pricing": {"input": 0.2, "output": 0.6}}],
                "links": {"next": "https://elsewhere.example.com/api/v1/models?page=3"}},
        }
        url = "http://127.0.0.1:%d/api/v1" % port
        status, text = self.settings(on="1", service="openai", url=url, model="openai/gpt-test", key="sk-or-test")
        self.assertIn("Saved. 6 models from the service, with its prices for 4.", text)
        # (a next page only on the service's own address)
        self.assertEqual([g["path"] for g in self.service.gets], ["/api/v1/models", "/api/v1/models?page=2"])
        self.assertEqual(self.service.gets[0]["headers"].get("authorization"), "Bearer sk-or-test")
        self.assertEqual([(m["id"], m["price"]) for m in self.hub.ai.models()["models"]],
                         [("anthropic/claude-haiku-5-5", [0.1, 0.5]), ("free/model:free", [0.0, 0.0]), ("openai/gpt-test", [2.0, 8.0]),
                          ("openrouter/auto", None), ("together/one", None), ("together/two", [0.2, 0.6])])
        page = html.unescape(self.web.get("/ai/settings")[1])
        for part in ('<option value="openai/gpt-test" selected>OpenAI: GPT Test · $2.00 in, $8.00 out</option>', "A free one · free",
                     "Auto Router · price not known", "together/two · $0.20 in, $0.60 out", "6 models from the service, looked up just now.",
                     "Prices: the service's own, for 4 of them."):
            self.assertIn(part, page)
        # a request costs what the service says (3000 in, 500 out, at $2 and $8 a million)
        self.assertEqual(self.ask("explain")[0], 200)
        self.assertAlmostEqual(self.last_cost(), (3000 * 2 + 500 * 8) / 1e6)
        # a price set on the AI page wins over the list's
        self.settings(on="1", service="openai", url=url, model="openai/gpt-test", price_model="openai/gpt-test", price_in="1", price_out="1")
        self.ask("explain")
        self.assertAlmostEqual(self.last_cost(), 3500 / 1e6)
        # an address ending in /chat/completions: the list from beside it
        self.service.gets.clear()
        self.settings(path="/ai/models", on="1", service="openai", url=url + "/chat/completions", model="openai/gpt-test")
        self.assertEqual(self.service.gets[0]["path"], "/api/v1/models")

    def test_look_up_its_models(self):
        # none yet, and no key: nothing to look up
        page = html.unescape(self.web.get("/ai/settings")[1])
        self.assertIn("With a key saved, the hub looks up the service's models and their prices.", page)
        self.assertEqual(self.service.gets, [])
        # the service won't list them: said so, and the pickers offer the models with a price on the page
        self.service.pages = {"/v1/models?limit=1000": (401, {"error": {"message": "invalid x-api-key"}})}
        status, text = self.settings(on="1", key="sk-wrong")
        self.assertIn("Saved. Kindles take it at their next check-in.", text)
        status, text = self.settings(path="/ai/models", on="1")
        self.assertIn("Saved, but the service didn't give its models: invalid x-api-key (401).", text)
        self.assertIn("The service's models haven't been looked up.", text)
        self.assertIn('<option value="claude-fable-5-2">claude-fable-5-2 · $8.00 in, $40.00 out</option>', text)
        self.assertIsNone(self.hub.ai.models())
        # (not tried again in the background straight after)
        gets = len(self.service.gets)
        self.web.get("/ai/settings")
        self.assertEqual(len(self.service.gets), gets)
        # Look up its models: the list, now
        self.service.pages = self.CLAUDE
        status, text = self.settings(path="/ai/models", on="1")
        self.assertIn("Saved. 4 models from the service, with Anthropic's list prices.", text)
        self.assertIn("4 models from Claude, looked up just now.", text)
        # a day later, the page looks them up again in the background
        kept = json.loads(self.hub.db.one("SELECT value FROM hub_settings WHERE key = 'ai_models'")["value"])
        kept["at"] -= 2 * 86400
        kept["models"] = kept["models"][:1]
        self.hub.db.run("UPDATE hub_settings SET value = ? WHERE key = 'ai_models'", (json.dumps(kept),))
        self.assertIn("1 model from Claude, looked up 2 days ago.", html.unescape(self.web.get("/ai/settings")[1]))
        for _i in range(100):
            if len(self.hub.ai.models()["models"]) == 4:
                break
            time.sleep(0.05)
        self.assertEqual(len(self.hub.ai.models()["models"]), 4)
        # another service: Claude's list isn't its own
        self.hub.ai.looking.acquire()  # (none looked up for this step)
        try:
            s = self.hub.ai.settings()
            s.update(service="openai", url="http://127.0.0.1:%d/v1" % self.service.port)
            self.hub.ai.save(s)
            self.assertIsNone(self.hub.ai.models())
            self.assertIn("Looking up the service's models: reload in a moment.", html.unescape(self.web.get("/ai/settings")[1]))
        finally:
            self.hub.ai.looking.release()

    def test_the_papers_model_on_the_daily_paper_page(self):
        self.service.pages = self.CLAUDE
        # the hub's AI not set up: no picker
        self.assertNotIn('id="dp-paper-model"', self.web.get("/dailypaper")[1])
        self.settings(on="1", key="sk-test")
        page = html.unescape(self.web.get("/dailypaper")[1])
        part = page[page.index('id="panel-editor"'):]
        self.assertIn('<select id="dp-paper-model" name="paper_model"><option value="" selected>The hub\'s model (claude-haiku-5-5)</option>', part)
        self.assertIn("Claude Haiku 5.5 · $0.10 in, $0.50 out", part)
        # saved with the page's form: the AI settings' own
        self.web.post("/dailypaper/settings", {"csrf": self.web.csrf(), "on": "1", "paper_model_form": "1", "paper_model": "claude-fable-5-2"})
        self.assertEqual(self.hub.ai.settings()["paper_model"], "claude-fable-5-2")
        page = html.unescape(self.web.get("/dailypaper")[1])
        self.assertIn("Hub AI on", page)
        self.assertIn('<option value="claude-fable-5-2" selected>', page)
        self.assertIn("set the daily paper's AI model (claude-fable-5-2).", "\n".join(r["text"] for r in self.hub.db.activity()))
        # the AI settings show the same
        self.assertIn('<select id="ai-paper-model" name="paper_model"><option value="">The hub\'s model (claude-haiku-5-5)</option>',
                      html.unescape(self.web.get("/ai/settings")[1]))
        # a form without the picker leaves it as it was
        self.web.post("/dailypaper/settings", {"csrf": self.web.csrf(), "on": "1"})
        self.assertEqual(self.hub.ai.settings()["paper_model"], "claude-fable-5-2")
        self.web.post("/dailypaper/settings", {"csrf": self.web.csrf(), "on": "1", "paper_model_form": "1", "paper_model": ""})
        self.assertEqual(self.hub.ai.settings()["paper_model"], "")


class AiGateway(HubCase):
    """The hub as the household's AI gateway (gzhub/aigateway.py): one key, Kindles ask through it, what each used."""

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long password"})
        self.ids = {name: self.hub.db.user_by_name(name)["id"] for name in ("will", "maya")}
        self.tokens = {name: self.device_of(name) for name in ("will", "maya")}
        self.service = AiService()
        self.addCleanup(self.service.stop)
        self.hub.ai.claude_url = "http://127.0.0.1:%d/v1/messages" % self.service.port

    def device_of(self, name):
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(self.ids[name])})
        return self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1))[1]["token"]

    def call(self, who, path, data=None):
        headers = {"Authorization": "Bearer " + self.tokens[who], "Content-Type": "application/json"}
        status, text, _h = Client(self.port).request("GET" if data is None else "POST", path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def settings(self, **fields):
        form = {"csrf": self.web.csrf(), "service": "claude", "model": "", "url": "", "limit": ""}
        form.update(fields)
        return self.web.post("/ai/settings", form)

    def test_one_key_kindles_ask_through_the_hub(self):
        will, maya = self.ids["will"], self.ids["maya"]
        # off: nothing at check-in, and asking says so
        self.assertEqual(self.call("will", "/api/v1/checkin", {})[1]["ai"], {"on": False})
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": "Hello"}), (409, {"error": "no_gateway"}))
        # on without a key: saved, but it says it isn't working
        status, text, _h = self.settings(on="1")
        self.assertEqual(status, 200)
        self.assertIn("isn&#x27;t working yet", text)
        self.assertEqual(self.call("will", "/api/v1/checkin", {})[1]["ai"], {"on": False})
        # the key: kept in a file of its own (the hub alone can read it), never in the database or the page
        self.settings(on="1", key="sk-secret-for-tests")
        path = os.path.join(self.hub.config.data_dir, "ai_key")
        with open(path) as kept:
            self.assertEqual(kept.read(), "sk-secret-for-tests")
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
        self.assertFalse([r for r in self.hub.db.all("SELECT value FROM hub_settings") if "sk-secret" in r["value"]])
        page = self.web.get("/ai/settings")[1]
        self.assertNotIn("sk-secret", page)
        self.assertIn("Kept on the hub", page)
        self.assertIn("On · Claude Haiku 5.5 through the hub", html.unescape(self.web.get("/ai")[1]))
        self.assertEqual(self.call("maya", "/api/v1/checkin", {})[1]["ai"], {"on": True, "name": "Claude", "model": "claude-haiku-5-5"})
        # Maya's Kindle asks: the hub asks Claude with the key, in Claude's shape, and answers with the text alone
        status, got = self.call("maya", "/api/v1/ai/ask", {"text": "What is a sonnet?", "system": "Be brief.", "what": "explain",
                                                          "history": [{"role": "user", "text": "Hi"}, {"role": "assistant", "text": "Hello"}],
                                                          "pngs": ["aGVsbG8="], "max_tokens": 300})
        self.assertEqual((status, got), (200, {"text": "An answer.", "model": "claude-haiku-5-5-20261007"}))
        sent = self.service.seen[-1]
        self.assertEqual(sent["headers"].get("x-api-key"), "sk-secret-for-tests")
        self.assertEqual(sent["body"]["model"], "claude-haiku-5-5")
        self.assertEqual(sent["body"]["system"], "Be brief.")
        self.assertEqual(sent["body"]["max_tokens"], 300)
        self.assertEqual([m["role"] for m in sent["body"]["messages"]], ["user", "assistant", "user"])
        self.assertEqual(sent["body"]["messages"][-1]["content"][0]["source"]["data"], "aGVsbG8=")
        # written down: who, which Kindle, what for, tokens, cost (Haiku 5.5: $0.10 in, $0.50 out a million); never the question
        row = dict(self.hub.db.one("SELECT * FROM ai_usage ORDER BY id DESC LIMIT 1"))
        self.assertEqual((row["user_id"], row["what"], row["tokens_in"], row["tokens_out"], row["status"]), (maya, "explain", 1000, 200, "ok"))
        self.assertAlmostEqual(row["cost"], (1000 * 0.10 + 200 * 0.50) / 1e6)
        self.assertFalse([r for r in self.hub.db.all("SELECT * FROM ai_usage") if "sonnet" in json.dumps(dict(r)).lower()])
        # an OpenAI-style service, at its address with its model
        self.settings(on="1", service="openai", url="http://127.0.0.1:%d/v1" % self.service.port, model="gpt-test")
        self.assertEqual(self.call("will", "/api/v1/checkin", {})[1]["ai"], {"on": True, "name": "an online service", "model": "gpt-test"})
        status, got = self.call("will", "/api/v1/ai/ask", {"text": "Read this", "what": "handwriting", "png": "aGk="})
        self.assertEqual((status, got["text"]), (200, "Another answer."))
        sent = self.service.seen[-1]
        self.assertEqual((sent["path"], sent["headers"].get("authorization"), sent["body"]["model"]), ("/v1/chat/completions", "Bearer sk-secret-for-tests", "gpt-test"))
        self.assertEqual(sent["body"]["messages"][-1]["content"][1]["image_url"]["url"], "data:image/png;base64,aGk=")
        # a model with no price: tokens counted, $0, and the page says to add one
        self.assertEqual(self.hub.db.one("SELECT cost FROM ai_usage ORDER BY id DESC LIMIT 1")["cost"], 0)
        self.assertIn("No price is set for gpt-test", html.unescape(self.web.get("/ai")[1]))
        self.settings(on="1", service="openai", url="http://127.0.0.1:%d/v1" % self.service.port, model="gpt-test", price_model="gpt-test", price_in="1", price_out="4")
        self.call("will", "/api/v1/ai/ask", {"text": "Again", "what": "handwriting"})
        self.assertAlmostEqual(self.hub.db.one("SELECT cost FROM ai_usage ORDER BY id DESC LIMIT 1")["cost"], (3000 * 1 + 500 * 4) / 1e6)
        # a model that wants max_completion_tokens: asked once more, changed
        self.service.next = [(400, {"error": {"message": "Unsupported parameter: 'max_tokens'. Use 'max_completion_tokens' instead."}})]
        status, got = self.call("will", "/api/v1/ai/ask", {"text": "Once more", "what": "explain"})
        self.assertEqual(status, 200)
        self.assertIn("max_completion_tokens", self.service.seen[-1]["body"])
        # the service refuses: the Kindle is told why (not the key), and it's written down as not working
        self.service.next = [(401, {"error": {"message": "invalid x-api-key"}})]
        status, got = self.call("will", "/api/v1/ai/ask", {"text": "Bad", "what": "explain"})
        self.assertEqual((status, got["error"], got["status"]), (502, "service", 401))
        self.assertNotIn("sk-secret", json.dumps(got))
        self.assertEqual(self.hub.db.one("SELECT status FROM ai_usage ORDER BY id DESC LIMIT 1")["status"], "401")
        # nonsense isn't sent on
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": ""}), (400, {"error": "bad_request"}))
        # the AI tab: what each person and Kindle used, and the latest requests, never a question
        text = html.unescape(self.web.get("/ai")[1])
        for part in ("Spent in", "Requests", "How it went", "the key was refused", "Spending by day", "People and their Kindles", "What it was for",
                     "Explain and Translate", "Handwriting", "Maya", 'id="ai-latest"', "Usually answers in"):
            self.assertIn(part, text)
        self.assertNotIn("What is a sonnet", text)
        for period in ("30", "all"):
            self.assertIn("Explain and Translate", html.unescape(self.web.get("/ai?period=" + period)[1]))
        # only those that didn't work
        failed = html.unescape(self.web.get("/ai?failed=1")[1])
        latest = failed[failed.index('id="ai-latest"'):]
        self.assertIn("the key was refused", latest)
        self.assertNotIn('class="st ok"', latest)
        # Settings: the key is kept (who set it shows, never the key), the models with their prices
        sett = html.unescape(self.web.get("/ai/settings")[1])
        for part in ('id="ai-settings"', "Kept on the hub", "set by", "claude-haiku-5-5", "Monthly limits", "Household", "Try it"):
            self.assertIn(part, sett)
        self.assertNotIn("sk-secret", sett)
        # Try it: one word with the saved key and model
        self.hub.ai.claude_url = "http://127.0.0.1:%d/v1/messages" % self.service.port
        self.service.next = [(200, {"content": [{"type": "text", "text": "ready"}], "model": "claude-haiku-5-5", "stop_reason": "end_turn",
                                    "usage": {"input_tokens": 12, "output_tokens": 2}})]
        tried = html.unescape(self.web.post("/ai/test", {"csrf": self.web.csrf()})[1])
        self.assertIn("It works", tried)
        self.assertIn("Last tried", tried)
        self.assertEqual(self.hub.db.one("SELECT what, device_id FROM ai_usage ORDER BY id DESC LIMIT 1")["what"], "test")
        # Maya sees her own use only, and no settings
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        mine = html.unescape(member.get("/ai")[1])
        self.assertIn("Your AI use", mine)
        self.assertIn("Explain and Translate", mine)
        self.assertNotIn("Handwriting", mine)
        self.assertNotIn('id="ai-settings"', mine)
        self.assertNotEqual(member.get("/ai/settings")[0], 200)
        self.assertNotEqual(member.post("/ai/settings", {"csrf": member.csrf(), "on": "1"})[0], 200)
        self.assertNotEqual(member.post("/ai/test", {"csrf": member.csrf()})[0], 200)
        # limits: each person's own, and the household's (everyone together)
        self.settings(on="1", service="openai", url="http://127.0.0.1:%d/v1" % self.service.port, model="gpt-test",
                      alert="1", **{"limit_%d" % maya: "0.01", "limit_%d" % will: "5"})
        self.assertEqual(self.hub.ai.limit_of(maya), 0.01)
        self.assertEqual(self.hub.ai.limit_of(will), 5)
        self.hub.db.run("UPDATE ai_usage SET cost = 0.02 WHERE user_id = ?", (maya,))
        self.assertEqual(self.call("maya", "/api/v1/ai/ask", {"text": "More"}), (402, {"error": "limit", "whose": "person", "limit": 0.01}))
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": "More"})[0], 200)
        self.hub.db.run("UPDATE ai_usage SET cost = 0 WHERE user_id = ?", (maya,))
        self.hub.db.run("UPDATE ai_usage SET cost = 4.5 WHERE id = (SELECT MAX(id) FROM ai_usage)")
        # past 80% of his own limit: the activity log says so, once a month
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": "Still more"})[0], 200)
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": "And more"})[0], 200)
        notes = [r["text"] for r in self.hub.db.all("SELECT text FROM activity WHERE kind = 'ai_limit'")]
        self.assertEqual(len(notes), 1)
        self.assertIn("80%", notes[0])
        self.settings(on="1", service="openai", url="http://127.0.0.1:%d/v1" % self.service.port, model="gpt-test", limit="1")
        self.assertEqual(self.call("maya", "/api/v1/ai/ask", {"text": "More"}), (402, {"error": "limit", "whose": "household", "limit": 1}))
        self.assertIsNone(self.hub.ai.limit_of(maya))
        # forgetting the key turns it off for the Kindles; the activity log says the key was set and taken, never the key
        self.settings(on="1", forget_key="1")
        self.assertFalse(os.path.exists(path))
        self.assertEqual(self.call("will", "/api/v1/checkin", {})[1]["ai"], {"on": False})
        log = " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity"))
        self.assertIn("set the hub's AI key", log)
        self.assertIn("took the hub's AI key away", log)
        self.assertNotIn("sk-secret", log)

    def test_peoples_pages_say_ai_is_connected(self):
        """While the hub's AI is on, everyone's AI is connected through it: their page's dot, its AI section, the tile."""
        will, maya = self.ids["will"], self.ids["maya"]
        page = self.web.get("/users/%d?s=ai" % maya)[1]
        self.assertIn('<span class="dot" data-dot="%d:ai"></span>' % maya, page)
        self.assertNotIn("data-hub-ai", page)
        # on (a key; Maya with a limit of her own): connected, for everyone
        self.settings(on="1", key="sk-secret-for-tests", **{"limit_%d" % maya: "5"})
        page = html.unescape(self.web.get("/users/%d?s=ai" % maya)[1])
        self.assertIn('<span class="dot good" data-dot="%d:ai" data-hub="good"></span>' % maya, page)
        self.assertIn("Connected through the hub's AI (Claude Haiku 5.5).", page)
        self.assertIn("Their Kindles ask through the hub, with its key: nothing to set up on them. This month: $0.00 of their $5.00 limit.", page)
        self.assertIn("A key of their own instead", page)  # (the vault's part: a key of their own, still)
        self.assertNotIn("sk-secret", page)
        self.assertIn('<span class="dot good" data-dot="%d:ai" data-hub="good"></span>' % will, page)  # (Will's page, in the same document)
        page = html.unescape(self.web.get("/users/%d?s=ai" % will)[1])
        self.assertIn("Your Kindles ask through the hub", page)
        self.assertRegex(page, r'class="tile on hub" data-tile="%d:ai" aria-label="AI: through the hub\'s AI" data-hub="good"' % will)
        # a key of Will's own kept too: kept (the vault's), and still connected
        self.hub.db.run("INSERT INTO vault_items (user_id, service, label, sealed, rev) VALUES (?, 'ai_claude', 'Claude', 'x', 1)", (will,))
        page = html.unescape(self.web.get("/users/%d?s=ai" % will)[1])
        self.assertIn('<span class="dot good" data-dot="%d:ai" data-hub="good"></span>' % will, page)
        self.assertRegex(page, r'class="tile on" data-tile="%d:ai"' % will)
        self.assertIn("Your Kindles can ask through the hub, with its key; one set to your own key (kept below) uses that instead.", page)
        # Maya sees it on her own page (a member's: what's connected, first)
        mine = Client(self.port, self.hub.config.prefix)
        mine.post("/login", {"username": "maya", "password": "another long password"})
        page = html.unescape(mine.get("/users/%d?s=ai" % maya)[1])
        self.assertIn('data-dot="%d:ai" data-hub="good"' % maya, page)
        self.assertIn("Connected through the hub's AI (Claude Haiku 5.5).", page)
        self.assertIn("Your Kindles ask through the hub", page)
        self.assertNotIn("Not connected on any of your Kindles", page.split('data-panel="%d:ai"' % maya)[1].split("</section>")[0])
        # (her Kindle ready for a sign-in: a key of her own offered after, folded away)
        self.call("maya", "/api/v1/checkin", {"pubkey": "04" + "11" * 64})
        panel = html.unescape(mine.get("/users/%d?s=ai" % maya)[1]).split('data-panel="%d:ai"' % maya)[1].split("</section>")[0]
        self.assertIn("A key of your own instead, if you'd rather (Claude, or a service that speaks OpenAI's API).", panel)
        self.assertIn('<details class="connect card" data-connect="ai_claude"', panel)
        self.assertNotIn('<div class="connect card"', panel)
        self.assertLess(panel.index("Connected through the hub's AI"), panel.index("A key of your own instead"))
        # her month's limit reached: still connected, but she's told her Kindles can't ask
        self.hub.db.run("INSERT INTO ai_usage (at, user_id, device_id, what, model, tokens_in, tokens_out, cost, ms, status) VALUES (?, ?, NULL, 'explain', 'claude-haiku-5-5', 1, 1, 6.0, 1, 'ok')",
                        (int(time.time()), maya))
        page = html.unescape(mine.get("/users/%d?s=ai" % maya)[1])
        self.assertIn('<span class="dot wait" data-dot="%d:ai" data-hub="wait"></span>' % maya, page)
        self.assertIn("but your limit for this month ($5.00) is reached: your Kindles can't ask until the month changes.", page)
        # off again: not connected
        self.settings(key="")
        page = self.web.get("/users/%d?s=ai" % maya)[1]
        self.assertIn('<span class="dot" data-dot="%d:ai"></span>' % maya, page)
        self.assertNotIn("data-hub-ai", page)

    def test_a_key_in_the_environment(self):
        from gzhub import aigateway
        g = aigateway.Gateway(self.hub.db, self.hub.config, env={"HUB_AI_KEY": "sk-from-env"})
        self.assertEqual((g.key(), g.key_from_env()), ("sk-from-env", True))
        self.hub.ai = g
        g.claude_url = "http://127.0.0.1:%d/v1/messages" % self.service.port
        self.settings(on="1", key="typed-one")
        self.assertFalse(os.path.exists(os.path.join(self.hub.config.data_dir, "ai_key")))
        self.assertIn("HUB_AI_KEY", self.web.get("/ai/settings")[1])
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": "Hi"})[0], 200)
        self.assertEqual(self.service.seen[-1]["headers"].get("x-api-key"), "sk-from-env")

    def test_units(self):
        from gzhub import aigateway as A
        self.assertEqual(A.use_name("drawing: pen pal"), "Pen pal")
        self.assertEqual(A.use_name("explain translate"), "Explain and Translate")
        self.assertEqual(A.use_name("explain define"), "Dictionary")
        self.assertEqual(A.use_name("game board theme"), "Games")
        self.assertEqual(A.use_name("something new"), "Something new")
        self.assertEqual(A.use_name(""), "Other")
        self.assertEqual(A.month_start(1797595200), 1796083200)  # 2026-12-18 noon → 2026-12-01 (UTC)
        g = self.hub.ai
        self.assertAlmostEqual(g.cost("claude-opus-5-5", 1_000_000, 1_000_000), 24.0)
        self.assertAlmostEqual(g.cost("claude-sonnet-5-5-20260928", 1_000_000, 0), 2.0)
        self.assertIsNone(g.cost("something-else", 10, 10))
        q, _ = A.Gateway.clean({"text": "x", "max_tokens": 999999, "pngs": ["a"] * 20, "history": [{"role": "system", "text": "no"}]})
        self.assertEqual((q["max_tokens"], len(q["pngs"]), q["history"]), (A.MAX_TOKENS, A.MAX_PICTURES, []))


class DailyPaperOnHub(HubCase):
    """The daily paper made on the hub (gzhub/dailypaper.py): the Kindles send their person's feeds, the hub fetches
    once for the household, lays it out for the Kindle, and summarises through the hub's AI once."""

    RSS = ("<?xml version=\"1.0\"?><rss><channel><title>World Desk</title>"
           "<item><title>Bridge opens</title><link>https://news.example.com/bridge</link><pubDate>{d}</pubDate>"
           "<description>A short line.</description>"
           "<media:content url=\"https://img.example.com/b-240.jpg\" width=\"240\" medium=\"image\"/>"
           "<media:content url=\"https://img.example.com/b-1200.jpg\" width=\"1200\" medium=\"image\"/></item>"
           "<item><title>Rain &amp; wind</title><link>https://news.example.com/rain</link><pubDate>{d}</pubDate>"
           "<description><![CDATA[<p>{long}</p>]]></description></item>"
           "</channel></rss>")
    ATOM = ("<feed xmlns=\"http://www.w3.org/2005/Atom\"><title>My blog</title><entry><title>My own post</title>"
            "<link href=\"https://blog.example.com/post\"/><updated>{d}</updated><content type=\"html\">&lt;p&gt;Hello there.&lt;/p&gt;</content></entry></feed>")
    PAGE = "<html><head><meta property=\"og:image\" content=\"https://img.example.com/lead.png\"></head><body><nav>Menu</nav><article>%s</article></body></html>" % (
        "".join("<p>Paragraph %d of the story about the bridge, which opened today after years of work by the town.</p>" % n for n in range(12)))
    JPEG = b"\xff\xd8\xff\xe0" + b"0" * 64
    PNG = b"\x89PNG\r\n\x1a\n" + b"0" * 64

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long password"})
        self.ids = {name: self.hub.db.user_by_name(name)["id"] for name in ("will", "maya")}
        self.tokens = {"will": self.device_of("will"), "will2": self.device_of("will"), "maya": self.device_of("maya")}
        self.service = AiService()
        self.addCleanup(self.service.stop)
        self.hub.ai.claude_url = "http://127.0.0.1:%d/v1/messages" % self.service.port
        self.fetched = []
        stamp = time.strftime("%a, %d %b %Y %H:%M:%S GMT", time.gmtime())

        def fetch(url, accept, limit, timeout=30):
            self.fetched.append(url)
            if url == "https://feeds.example.com/world.xml":
                return self.RSS.format(d=stamp, long="Long text. " * 400).encode(), "application/rss+xml"
            if url == "https://blog.example.com/feed?key=secret-in-address":
                return self.ATOM.format(d=time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())).encode(), "application/atom+xml"
            if url == "https://local.example.com/rss":
                return ("<rss><channel><title>Town News</title><item><title>Fair on Saturday</title><link>https://local.example.com/fair</link>"
                        "<description>The fair opens at noon.</description></item></channel></rss>").encode(), "application/rss+xml"
            if url == "https://news.example.com/bridge":
                return self.PAGE.encode(), "text/html; charset=utf-8"
            if url.endswith(".jpg"):
                return self.JPEG, "image/jpeg"
            if url.endswith(".png"):
                return self.PNG, "image/png"
            return None, "http_404"
        self.hub.paper.fetch = fetch
        # (the household's sources: GZreader's own feeds, out of reach here, off unless a test turns them on)
        self.hub.paper.save(dict(self.hub.paper.settings(), sources={fid: False for fid in self.hub.paper.settings()["sources"]}))

    device_of = AiGateway.device_of
    call = AiGateway.call

    FEEDS = [{"url": "https://feeds.example.com/world.xml", "name": "World Desk", "topic": "World"},
             {"url": "https://blog.example.com/feed?key=secret-in-address", "name": "My blog", "topic": None},
             {"url": "https://gone.example.com/rss", "name": "Gone", "topic": "Science"}]

    def ask(self, who, **more):
        body = {"day": time.strftime("%Y-%m-%d"), "tz": -5 * 3600, "feeds": self.FEEDS, "screen": {"w": 1986, "h": 2648, "colour": True}}
        body.update(more)
        for _try in range(30):
            status, got = self.call(who, "/api/v1/paper/edition", body)
            if status != 202:
                return status, got
            time.sleep(0.2)
        return status, got

    def test_only_household_feeds(self):
        self.assertEqual(self.ask("will", feeds=[])[0], 400)
        self.hub.paper.save(dict(self.hub.paper.settings(), feeds=[dict(self.FEEDS[0], on=True)]))
        self.assertEqual(self.ask("will", feeds=[])[0], 200)

    def test_reader_paper_controls(self):
        def controls():
            return self.call("will", "/api/v1/checkin", {"paper": {"rev": 0}})[1]["paper"]
        self.hub.paper.save({"on": True, "order": "sections", "full": False})
        self.assertEqual(controls()["controls"], {"order": "sections", "full": False})
        self.hub.paper.save({"on": False})
        self.assertNotIn("controls", controls())

    def test_readable_feeds_only_kept_for_an_edition(self):
        will = self.ids["will"]
        path = self.hub.paper._path(will)
        endpoint = "/api/v1/paper/status"
        self.assertEqual(Client(self.port).get(endpoint)[0], 401)
        self.assertEqual(self.call("will", endpoint), (200, {"on": True}))
        legacy = {"paper": {"rev": 0, "list": self.FEEDS}}
        status, got = self.call("will", "/api/v1/checkin", legacy)
        self.assertEqual(status, 200)
        self.assertTrue(got["paper"]["edition"])
        self.assertFalse(os.path.exists(path))
        self.assertEqual(self.ask("will")[0], 200)
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
        with open(path) as kept:
            self.assertIn("secret-in-address", kept.read())
        # The Hub's database holds only sealed personal feed sync, not the readable copy.
        sealed = "ab" * 80
        self.hub.db.set_paper_feeds(will, sealed, 1)
        before = self.hub.db.paper_feeds(will)
        self.assertFalse([1 for t in self.hub.db.all("SELECT name FROM sqlite_master WHERE type = 'table'")
                          for r in self.hub.db.all("SELECT * FROM %s" % t["name"])
                          if "secret-in-address" in json.dumps([str(v) for v in tuple(r)])])

        preview = "/paper/%d/preview" % will
        self.assertIn("My own post", self.preview(preview)[1])
        self.web.post("/dailypaper/settings", {"csrf": self.web.csrf()})
        self.assertEqual(self.call("will", endpoint), (200, {"on": False}))
        self.assertFalse(os.path.exists(path))
        self.assertFalse(self.hub.paper.jobs)
        self.assertFalse(self.hub.paper.previews)
        self.assertFalse(self.hub.paper.feeds)
        self.assertEqual(self.hub.db.paper_feeds(will), before)
        self.assertFalse(self.call("will", "/api/v1/checkin", legacy)[1]["paper"]["edition"])
        self.assertEqual(self.ask("will"), (409, {"error": "off"}))
        self.assertFalse(os.path.exists(path))
        self.fetched.clear()
        self.assertNotIn("My own post", self.preview(preview)[1])
        self.assertNotIn(self.FEEDS[1]["url"], self.fetched)

        self.web.post("/dailypaper/settings", {"csrf": self.web.csrf(), "on": "1"})
        self.assertEqual(self.call("will", endpoint), (200, {"on": True}))
        self.assertFalse(os.path.exists(path))
        self.assertEqual(self.ask("will")[0], 200)
        self.assertTrue(os.path.exists(path))

    def test_startup_cleans_readable_feeds_for_a_hub_already_off(self):
        from gzhub.dailypaper import Paper
        self.hub.paper.save({"on": False})
        path = self.hub.paper._path(self.ids["will"])
        for name in (path, path + ".tmp"):
            with open(name, "w") as f:
                json.dump({"feeds": self.FEEDS}, f)
        paper_after_upgrade = Paper(self.hub.db, self.hub.config)
        self.assertFalse(paper_after_upgrade.settings()["on"])
        self.assertFalse(os.path.exists(path))
        self.assertFalse(os.path.exists(path + ".tmp"))

    def test_disabling_drops_an_in_flight_edition(self):
        started, resume = threading.Event(), threading.Event()
        fetch = self.hub.paper.fetch
        secret_url = self.FEEDS[1]["url"]

        def pause(url, *args):
            if url == secret_url:
                started.set()
                resume.wait(10)
            return fetch(url, *args)

        self.hub.paper.fetch = pause
        result = []
        worker = threading.Thread(target=lambda: result.append(self.ask("will")))
        worker.start()
        try:
            self.assertTrue(started.wait(5))
            self.web.post("/dailypaper/settings", {"csrf": self.web.csrf()})
        finally:
            resume.set()
            worker.join(10)
        self.assertEqual(result, [(409, {"error": "off"})])
        self.assertFalse(self.hub.paper.kept(self.ids["will"]))
        self.assertNotIn(secret_url, self.hub.paper.feeds)

    def test_an_edition_made_on_the_hub(self):
        status, ed = self.ask("will")
        self.assertEqual(status, 200, ed)
        self.assertEqual(ed["made_by"], "hub")
        topics = [s["topic"] for s in ed["sections"]]
        self.assertEqual(topics, ["World", "Your feeds"])
        self.assertEqual(ed["failed"], ["Gone"])
        world = ed["sections"][0]["items"]
        self.assertEqual([i["title"] for i in world], ["Bridge opens", "Rain & wind"])
        self.assertEqual(world[0]["source"], "World Desk")
        # the short story's own page, its article only
        self.assertTrue(world[0]["full"])
        self.assertIn("Paragraph 11 of the story", world[0]["text"])
        self.assertNotIn("Menu", world[0]["text"])
        self.assertEqual(ed["full"], 1)
        # its picture: of the sizes offered, the one for the Scribe's width, fetched by the hub and served by it
        self.assertIn("https://img.example.com/b-1200.jpg", self.fetched)
        self.assertNotIn("https://img.example.com/b-240.jpg", self.fetched)
        pic = world[0]["pic"]
        self.assertEqual(pic["kind"], "jpg")
        self.assertNotIn("pictures", world[0])
        import http.client
        conn = http.client.HTTPConnection("127.0.0.1", self.port)
        conn.request("GET", "/api/v1/paper/pictures/" + pic["id"], headers={"Authorization": "Bearer " + self.tokens["will"]})
        got = conn.getresponse()
        self.assertEqual((got.status, got.getheader("Content-Type"), got.read()), (200, "image/jpeg", self.JPEG))
        conn.close()
        # (no AI asked: the hub's is off)
        self.assertNotIn("summaries", ed)
        self.assertEqual(self.service.seen, [])
        # a second Kindle of the household: nothing fetched again
        before = len(self.fetched)
        status, ed2 = self.ask("maya", screen={"w": 300})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.fetched) - before, 1)   # (the smaller picture, for the small screen: that's all)
        self.assertIn("https://img.example.com/b-240.jpg", self.fetched[before:])
        # an address never logged
        self.assertNotIn("secret-in-address", "\n".join(self.log))
        # nonsense
        self.assertEqual(self.call("will", "/api/v1/paper/edition", {"day": "today", "feeds": []})[0], 400)
        self.assertEqual(self.call("will", "/api/v1/paper/pictures/zz")[0], 404)

    def test_summaries_once_through_the_hubs_ai(self):
        self.hub.ai.set_key("sk-test")
        s = self.hub.ai.settings()
        s.update(on=True)
        self.hub.ai.save(s)
        self.service.next = [(200, {"model": "claude-haiku-5-5", "content": [{"type": "text", "text": '{"order":[3,1,2]}'}], "stop_reason": "end_turn",
                                    "usage": {"input_tokens": 500, "output_tokens": 20}})]
        summary = "A bridge opened today after years of work by the town, and the first people walked across it."
        self.service.reply = lambda path, body: {"model": body["model"], "content": [{"type": "text", "text": summary}], "stop_reason": "end_turn",
                                                 "usage": {"input_tokens": 1500, "output_tokens": 90}}
        status, ed = self.ask("will", ai=True)
        self.assertEqual(status, 200, ed)
        self.assertEqual(ed["ai"], "hub")
        self.assertEqual(ed["ai_order"][0], {"s": 2, "i": 1})
        ordering = json.dumps(self.service.seen[0]["body"])
        self.assertIn("(picture)", ordering)
        self.assertIn("opens with one of them", ordering)
        self.assertNotIn("secret-in-address", json.dumps(self.service.seen))
        summed = [i for s in ed["sections"] for i in s["items"] if i.get("summary")]
        self.assertEqual(len(summed), 2)   # (the bridge's whole page, and the long rain story; "Hello there." is its own summary)
        self.assertEqual(summed[0]["summary"], summary)
        self.assertEqual((ed["summaries"], ed["summaries_asked"]), (2, 2))
        rows = self.hub.db.all("SELECT what, device_id, user_id FROM ai_usage")
        self.assertEqual(len(rows), 3)
        self.assertEqual({r["what"] for r in rows}, {"paper"})
        self.assertEqual({r["user_id"] for r in rows}, {self.ids["will"]})
        # Maya's Kindle: the summaries already made aren't asked for again (her own order is)
        asked = len(self.service.seen)
        status, ed2 = self.ask("maya", ai=True, good=False)
        self.assertEqual(status, 200)
        self.assertEqual(len(self.service.seen) - asked, 1)
        self.assertEqual(ed2["summaries"], 2)
        self.assertIn("mix the sections", json.dumps(self.service.seen[-1]["body"]))
        # without the AI edition ticked, none
        status, ed3 = self.ask("will2")
        self.assertNotIn("summaries", ed3)
        # past the person's limit: the paper still comes, without new summaries
        self.hub.db.run("DELETE FROM paper_summaries")
        s = self.hub.ai.settings()
        s["limits"] = {str(self.ids["will"]): 0.000001}
        self.hub.ai.save(s)
        status, ed4 = self.ask("will", ai=True, full=False)
        self.assertEqual(status, 200)
        self.assertEqual(ed4["summaries"], 0)

    def test_made_ahead_in_the_morning(self):
        from gzhub import dailypaper
        self.assertEqual(self.ask("will")[0], 200)
        now = time.time()
        tz = (4 * 3600 + 1800 - int(now) % 86400) % 86400
        tz = tz - 86400 if tz > 43200 else tz
        kept = self.hub.paper.kept(self.ids["will"])
        kept["tz"] = tz
        self.hub.paper._keep(self.ids["will"], kept)
        self.hub.paper.feeds.clear()
        self.hub.paper.pages.clear()
        before = len(self.fetched)
        self.assertEqual(self.hub.paper.warm(now), 1)
        self.assertIn("https://feeds.example.com/world.xml", self.fetched[before:])
        self.assertEqual(self.hub.paper.warm(now), 0)      # (once a day)
        self.assertEqual(self.hub.paper.warm(now + 3 * 3600), 0)  # (outside the hours)
        # someone who hasn't read one here in a week: not made
        kept = self.hub.paper.kept(self.ids["will"])
        kept.update(read=int(now) - dailypaper.WARM_READERS - 60, warmed=None)
        self.hub.paper._keep(self.ids["will"], kept)
        self.assertEqual(self.hub.paper.warm(now), 0)

    def preview(self, path, client=None):
        client = client or self.web
        for _try in range(40):
            status, text, headers = client.get(path)
            if "Making it" not in text:
                return status, html.unescape(text), headers
            time.sleep(0.2)
        return status, html.unescape(text), headers

    def test_draft_preview_and_prompts_are_private_and_never_save(self):
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        for path in ("/dailypaper/preview", "/dailypaper/prompts"):
            self.assertEqual(member.post(path, {"csrf": member.csrf()})[0], 404)
            self.assertEqual(self.web.post(path, {"csrf": "expired"})[0], 403)
        self.assertEqual(member.get("/dailypaper/editor.js")[0], 404)
        settings = self.hub.paper.settings()
        form = {"csrf": self.web.csrf(), "on": "1", "switches": "1", "ai_pick": "1", "editor_notes": "Local news first.",
                "paper_model_form": "1", "paper_model": "stand-in", "per_feed": "2"}
        text = self.web.post("/dailypaper/prompts", form)[1]
        self.assertIn("Local news first.", json.loads(text)[0])
        self.assertIn("Select a source", json.loads(self.web.post("/dailypaper/preview", form)[1])["error"])
        self.assertFalse(self.fetched)
        form.update(f_url_0="local.example.com/rss", f_on_0="1", f_name_0="My local feed")
        status, text, headers = self.web.post("/dailypaper/preview", form)
        self.assertEqual((status, headers["Content-Type"]), (200, "application/json"))
        self.assertEqual(json.loads(text)["stories"][0]["title"], "Fair on Saturday")
        self.assertNotIn("/rss", text)
        self.assertEqual(self.hub.paper.settings(), settings)
        self.assertFalse(self.hub.ai.settings()["paper_model"])
        self.assertFalse(self.service.seen)
        self.assertIn("no feeds ticked", self.preview("/dailypaper/preview")[1])

    def test_household_settings_and_previews(self):
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        page = html.unescape(self.web.get("/dailypaper")[1])
        for part in ("Make the paper on the hub", "Prepare each morning", "Fetch full articles", "Household feeds", "Preview paper",
                     'href="/dailypaper"'):
            self.assertIn(part, page)
        self.assertEqual(member.get("/dailypaper")[0], 404)
        # the household's own feed, fewer stories a feed
        form = {"csrf": self.web.csrf(), "on": "1", "ahead": "1", "hour": "5", "full": "1", "per_feed": "1", "per_section": "8",
                "f_name_0": "Town News", "f_topic_0": "", "f_url_0": "local.example.com/rss", "f_url_1": "not an address"}
        status, text, _h = self.web.post("/dailypaper/settings", form)
        self.assertIn("Saved.", html.unescape(text))
        self.assertIn("1 address wasn't one", html.unescape(text))
        st = self.hub.paper.settings()
        self.assertEqual((st["hour"], st["per_feed"], st["feeds"]),
                         (5, 1, [{"url": "https://local.example.com/rss", "name": "Town News", "topic": "Around here", "on": True}]))
        status, ed = self.ask("will")
        self.assertEqual(status, 200)
        self.assertEqual([s["topic"] for s in ed["sections"]], ["World", "Your feeds", "Around here"])
        self.assertEqual(len(ed["sections"][0]["items"]), 1)
        # a person's preview: their paper as a newspaper page, its pictures from the hub
        status, text, headers = self.preview("/paper/%d/preview" % self.ids["will"])
        self.assertEqual(status, 200)
        for part in ("The Daily Paper", "Made on the hub", "Bridge opens", "Fair on Saturday", "Read it at World Desk", "Couldn't be reached: Gone."):
            self.assertIn(part, text)
        pic = re.search(r'<img src="/paper/pictures/([0-9a-f]{16})"', text)
        self.assertTrue(pic)
        self.assertIn("img-src 'self'", headers["Content-Security-Policy"])
        conn = http.client.HTTPConnection("127.0.0.1", self.port)
        conn.request("GET", "/paper/pictures/" + pic.group(1), headers={"Cookie": "gzhub_session=" + self.web.cookie})
        got = conn.getresponse()
        self.assertEqual((got.status, got.getheader("Content-Type"), got.read()), (200, "image/jpeg", self.JPEG))
        conn.close()
        self.assertIn("Preview will's paper", html.unescape(self.web.get("/users/%d?s=paper" % self.ids["will"])[1]))
        # a member: their own, not someone else's
        self.assertEqual(member.get("/paper/%d/preview" % self.ids["will"])[0], 404)
        self.assertIn("Preview your paper", html.unescape(member.get("/users/%d?s=paper" % self.ids["maya"])[1]))
        status, text, _h = self.preview("/paper/%d/preview" % self.ids["maya"], member)
        self.assertEqual(status, 200)
        self.assertIn("Your paper", text)
        # the household's: its sources (GZreader's own all off here) and its own feeds
        status, text, _h = self.preview("/dailypaper/preview")
        self.assertIn("Fair on Saturday", text)
        self.assertNotIn("BBC News", text)
        # turned off: Kindles make their own
        self.web.post("/dailypaper/settings", {"csrf": self.web.csrf(), "hour": "4", "per_feed": "5", "per_section": "8"})
        self.assertEqual(self.call("will", "/api/v1/paper/edition", {"day": time.strftime("%Y-%m-%d"), "feeds": self.FEEDS}), (409, {"error": "off"}))
        self.assertFalse(self.call("will", "/api/v1/checkin", {"paper": {"rev": 0}})[1]["paper"]["edition"])
        self.assertIn("changed the household's daily paper", " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity")))

    def test_the_households_sources(self):
        from gzhub import dailypaper as D, paper as plain
        # never set: GZreader's own feeds as they come (three there to tick on)
        fresh = D.clean_settings({})
        self.assertEqual(fresh["sources"], {fid: not off for fid, _t, _n, _s, off in plain.DEFAULT_FEEDS})
        self.assertFalse(fresh["sources"]["hn"])
        self.assertTrue(fresh["sources"]["bbc-world"])
        self.assertEqual(D.clean_settings({"sources": {"hn": True, "bbc-world": "yes", "nobody": True}})["sources"]["hn"], True)
        self.assertEqual(D.clean_settings({"sources": {"bbc-world": "yes"}})["sources"]["bbc-world"], True)   # (not a switch: as it comes)
        self.assertNotIn("nobody", D.clean_settings({"sources": {"nobody": True}})["sources"])
        bbc, npr = D.DEFAULT_URLS["bbc-world"], D.DEFAULT_URLS["npr-news"]
        fetch = self.hub.paper.fetch

        def with_bbc(url, *args):
            if url in (bbc, npr):
                self.fetched.append(url)
                name = "BBC" if url == bbc else "NPR"
                return ("<rss><channel><title>%s</title><item><title>%s story</title><link>https://%s.example.com/1</link>"
                        "<description>Something happened.</description></item></channel></rss>" % (name, name, name.lower())).encode(), "application/rss+xml"
            return fetch(url, *args)
        self.hub.paper.fetch = with_bbc
        # the page: Sources by section, each of GZreader's feeds a switch; the household's own feeds each with one
        page = html.unescape(self.web.get("/dailypaper")[1])
        self.assertIn("Sources", page)
        self.assertIn('name="switches" value="1"', page)
        for part in ('name="src_bbc-world" value="1">', 'name="src_hn" value="1">', '<h3>Good news</h3>', 'name="f_on_0" value="1" checked'):
            self.assertIn(part, page)
        # BBC on, the rest off; the household's own feed there but off
        status, text, _h = self.paper_form(switches="1", **{"src_bbc-world": "1"})
        self.assertIn("Saved.", html.unescape(text))
        st = self.hub.paper.settings()
        self.assertEqual([fid for fid, on in st["sources"].items() if on], ["bbc-world"])
        self.assertEqual(st["feeds"], [{"url": "https://local.example.com/rss", "name": "Town News", "topic": "Around here", "on": False}])
        self.assertNotIn("local.example.com", " ".join(D.house_of(st)["household"]))
        page = html.unescape(self.web.get("/dailypaper")[1])
        self.assertIn('name="src_bbc-world" value="1" checked', page)
        self.assertIn('name="src_npr-news" value="1">', page)
        self.assertIn('name="f_on_0" value="1" aria-label', page)
        # a Kindle that ticked NPR (and not BBC): the household's sources instead; its own feeds kept; the household's feed left out
        feeds = self.FEEDS + [{"url": npr, "name": "NPR", "topic": "World"}]
        status, ed = self.ask("will", feeds=feeds)
        self.assertEqual(status, 200, ed)
        titles = [i["title"] for s in ed["sections"] for i in s["items"]]
        self.assertIn("BBC story", titles)
        self.assertIn("My own post", titles)
        self.assertNotIn("NPR story", titles)
        self.assertNotIn("Fair on Saturday", titles)
        self.assertNotIn(npr, self.fetched)
        self.assertNotIn("https://local.example.com/rss", self.fetched)
        self.assertEqual(ed["sections"][0]["topic"], "World")
        # the household's feed turned on, NPR too: a new edition for the same Kindle with both
        self.paper_form(switches="1", f_on_0="1", **{"src_bbc-world": "1", "src_npr-news": "1"})
        status, ed = self.ask("will", feeds=feeds)
        titles = [i["title"] for s in ed["sections"] for i in s["items"]]
        for title in ("BBC story", "NPR story", "Fair on Saturday", "My own post"):
            self.assertIn(title, titles)
        self.assertEqual([s["topic"] for s in ed["sections"]], ["World", "Your feeds", "Around here"])
        # a form from a page before the switches: the sources as they were, its feeds on
        self.paper_form(f_name_0="Town News")
        st = self.hub.paper.settings()
        self.assertEqual(sorted(fid for fid, on in st["sources"].items() if on), ["bbc-world", "npr-news"])
        self.assertTrue(st["feeds"][0]["on"])
        # the household's preview: its sources
        status, text, _h = self.preview("/dailypaper/preview?again=1")
        self.assertIn("BBC story", text)
        self.assertIn("NPR story", text)
        # each person's page says GZreader's feeds come from here while the hub makes the paper
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        self.assertIn("GZreader's own feeds in it are the household's", html.unescape(member.get("/users/%d?s=paper" % self.ids["maya"])[1]))
        self.assertIn('href="/dailypaper">Customization → Daily paper</a>', html.unescape(self.web.get("/users/%d?s=paper" % self.ids["maya"])[1]))
        self.paper_form(on="")
        self.assertNotIn("GZreader's own feeds in it are the household's", html.unescape(member.get("/users/%d?s=paper" % self.ids["maya"])[1]))
        self.assertIn("2 of GZreader's feeds", " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity")))

    def test_each_persons_sections_in_their_paper(self):
        from gzhub import dailypaper as D
        bbc = D.DEFAULT_URLS["bbc-world"]
        fetch = self.hub.paper.fetch

        def with_bbc(url, *args):
            if url == bbc:
                self.fetched.append(url)
                return ("<rss><channel><title>BBC</title><item><title>BBC story</title><link>https://bbc.example.com/1</link>"
                        "<description>Something happened.</description></item></channel></rss>").encode(), "application/rss+xml"
            return fetch(url, *args)
        self.hub.paper.fetch = with_bbc
        # the household: BBC's World feed and its own local feed on
        self.paper_form(switches="1", f_on_0="1", **{"src_bbc-world": "1"})
        maya = self.ids["maya"]
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        page = html.unescape(member.get("/users/%d?s=paper" % maya)[1])
        names = re.findall(r'name="sec_name_(\d+)" value="([^"]+)"', page)
        self.assertEqual([n for _i, n in names], ["World", "Technology", "Science", "Books", "Curiosities", "Good news", "Around here"])
        self.assertIn("Technology <small>none of its feeds is on for the household</small>", page)
        self.assertNotIn("World <small>", page)
        self.assertIn("GZreader's feeds on your Kindle</summary>", page)
        # she turns World off on her own page
        form = {"csrf": member.csrf(), "sections_form": "1", "enabled": "1"}
        for i, n in names:
            form["sec_name_" + i] = n
            if n != "World":
                form["sec_on_" + i] = "1"
        member.post("/paper/%d/save" % maya, form)
        self.assertEqual(json.loads(self.hub.db.paper(maya)[0])["sections"], {"World": False})
        # her paper: no World, neither BBC's nor her own World feed; the rest as it was
        status, ed = self.ask("maya")
        self.assertEqual(status, 200, ed)
        self.assertEqual([s["topic"] for s in ed["sections"]], ["Your feeds", "Around here"])
        self.assertNotIn(bbc, self.fetched)
        self.assertNotIn("https://feeds.example.com/world.xml", self.fetched)
        # Will's: World as before
        status, ed = self.ask("will")
        self.assertEqual([s["topic"] for s in ed["sections"]], ["World", "Your feeds", "Around here"])
        self.assertIn("BBC story", [i["title"] for i in ed["sections"][0]["items"]])
        # her preview: hers
        status, text, _h = self.preview("/paper/%d/preview?again=1" % maya, member)
        self.assertNotIn("BBC story", text)
        self.assertIn("Fair on Saturday", text)

    def test_sections_the_ai_writes(self):
        from gzhub import dailypaper as D
        # kept to shape: a name of its own (not one of GZreader's sections, not twice) and what to write; six at most
        got = D.clean_settings({"ai_sections": [{"name": " Horoscope ", "prompt": "Today's horoscope for each sign."},
                                                {"name": "World", "prompt": "x"}, {"name": "horoscope", "prompt": "again"},
                                                {"name": "No prompt", "prompt": "  "}, {"name": "Joke", "prompt": "A joke.", "on": False}]
                               + [{"name": "S%d" % n, "prompt": "p"} for n in range(9)]})["ai_sections"]
        self.assertEqual([a["name"] for a in got], ["Horoscope", "Joke", "S0", "S1", "S2", "S3"])
        self.assertEqual((got[0]["prompt"], got[0]["on"], got[1]["on"]), ("Today's horoscope for each sign.", True, False))
        # the page: a row each, and while the hub's AI is off it says so
        page = html.unescape(self.web.get("/dailypaper")[1])
        for part in ("AI sections", "To write these sections, enable the daily paper", 'name="a_name_0" value="" maxlength="40" placeholder="Horoscope"'):
            self.assertIn(part, page)
        self.paper_form(switches="1", a_on_0="1", a_name_0="Horoscope", a_prompt_0="Today's horoscope for each of the twelve signs.",
                        a_name_1="Joke", a_prompt_1="A joke for the day.")
        self.assertEqual([(a["name"], a["on"]) for a in self.hub.paper.settings()["ai_sections"]], [("Horoscope", True), ("Joke", False)])
        page = html.unescape(self.web.get("/dailypaper")[1])
        self.assertIn('name="a_name_2" value="" maxlength="40" placeholder="Joke of the day"', page)   # (an example not taken yet)
        self.assertIn("not written: the hub's AI for the paper is off", page)
        self.assertNotIn("/dailypaper/ai-write", page)
        self.paper_form(f_name_0="Town News")   # (a form from a page before them: they stay)
        self.assertEqual(len(self.hub.paper.settings()["ai_sections"]), 2)
        day = time.strftime("%Y-%m-%d", time.gmtime())
        # the hub's AI off: none in a paper, nothing asked
        status, ed = self.ask("will", day=day, tz=0)
        self.assertNotIn("Horoscope", [x["topic"] for x in ed["sections"]])
        self.assertEqual(self.service.seen, [])
        # on: written once for the household, at the back of everyone's paper
        self.hub.ai.set_key("sk-test")
        a = self.hub.ai.settings()
        a.update(on=True)
        self.hub.ai.save(a)
        pieces = {"items": [{"title": "Aries", "text": "A bright day for new starts."}, {"title": "", "text": "Patience pays, Taurus."}]}
        self.service.reply = lambda path, body: {"model": body["model"], "content": [{"type": "text", "text": "Here: " + json.dumps(pieces)}],
                                                 "stop_reason": "end_turn", "usage": {"input_tokens": 300, "output_tokens": 120}}
        status, ed = self.ask("will", day=day, tz=0)
        self.assertEqual(status, 200, ed)
        last = ed["sections"][-1]
        self.assertEqual((last["topic"], last["back"], [i["title"] for i in last["items"]]), ("Horoscope", True, ["Aries", "Horoscope"]))
        self.assertTrue(all(i["ai_written"] and i["full"] and i["source"] == "Written by the hub's AI" and "link" not in i for i in last["items"]))
        self.assertEqual(len(self.service.seen), 1)
        asked = json.dumps(self.service.seen[0]["body"])
        for part in ("Today is " + D.date_text(day), "Horoscope", "Today's horoscope for each of the twelve signs.", "Reply with JSON only"):
            self.assertIn(part, asked)
        self.assertNotIn("A joke", asked)
        self.assertEqual([(r["what"], r["device_id"]) for r in self.hub.db.all("SELECT what, device_id FROM ai_usage")], [("paper", None)])
        self.assertEqual([it["title"] for it in self.hub.paper.front(ed)][-2:], ["Aries", "Horoscope"])
        # Maya's: the same pieces, nothing asked again; she can turn it off on her page
        status, ed2 = self.ask("maya", day=day, tz=0)
        self.assertEqual([i["title"] for i in ed2["sections"][-1]["items"]], ["Aries", "Horoscope"])
        self.assertEqual(len(self.service.seen), 1)
        member = Client(self.port)
        member.post("/login", {"username": "maya", "password": "another long password"})
        names = re.findall(r'name="sec_name_(\d+)" value="([^"]+)"', html.unescape(member.get("/users/%d?s=paper" % self.ids["maya"])[1]))
        self.assertEqual(names[-1][1], "Horoscope")
        form = {"csrf": member.csrf(), "sections_form": "1", "enabled": "1"}
        for i, n in names:
            form["sec_name_" + i] = n
            if n != "Horoscope":
                form["sec_on_" + i] = "1"
        member.post("/paper/%d/save" % self.ids["maya"], form)
        status, ed3 = self.ask("maya", day=day, tz=0)
        self.assertNotIn("Horoscope", [x["topic"] for x in ed3["sections"]])
        # the page: today's as written; Write it again now asks again (a manager only)
        page = html.unescape(self.web.get("/dailypaper")[1])
        self.assertIn("Today's AI sections", page)
        self.assertIn("written for " + D.date_text(day), page)
        self.assertIn("<h4>Aries</h4>", page)
        pieces = {"items": [{"title": "Gemini", "text": "Talk it through."}]}
        status, text, _h = self.web.post("/dailypaper/ai-write", {"csrf": self.web.csrf(), "n": "0"})
        self.assertIn("Written: Horoscope, 1 piece.", html.unescape(text))
        self.assertIn("<h4>Gemini</h4>", html.unescape(text))
        self.assertEqual(len(self.service.seen), 2)
        self.assertEqual(member.post("/dailypaper/ai-write", {"csrf": member.csrf(), "n": "0"})[0], 404)
        self.assertIn("had the hub's AI write today's Horoscope", " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity")))
        # an answer it can't use: no section, and not asked again at once
        self.service.reply = lambda path, body: {"model": body["model"], "content": [{"type": "text", "text": "Sorry."}], "stop_reason": "end_turn",
                                                 "usage": {"input_tokens": 300, "output_tokens": 3}}
        status, ed4 = self.ask("will", day="2030-01-01", tz=0)
        self.assertNotIn("Horoscope", [x["topic"] for x in ed4["sections"]])
        seen = len(self.service.seen)
        self.ask("will", day="2030-01-01", tz=0, full=False)
        self.assertEqual(len(self.service.seen), seen)

    def paper_form(self, **more):
        """Customization → Daily paper's form as the page sends it (on, the household's feed, the usual numbers)."""
        form = {"csrf": self.web.csrf(), "on": "1", "ahead": "1", "hour": "4", "full": "1", "per_feed": "5", "per_section": "8",
                "f_name_0": "Town News", "f_topic_0": "", "f_url_0": "https://local.example.com/rss", "order": "kindle", "lead_words": "",
                "leave_out": "", "fresh_hours": "36", "ai_good": "1", "editor_notes": "", "summary_length": "usual", "summary_style": "neutral",
                "summary_notes": ""}
        form.update(more)
        return self.web.post("/dailypaper/settings", form)

    def test_the_households_order_and_choice_of_stories(self):
        status, text, _h = self.paper_form(order="newest", lead_words="bridge, Bridge,  ", lead_household="1", leave_out="rain", fresh_hours="24")
        self.assertIn("Saved.", html.unescape(text))
        st = self.hub.paper.settings()
        self.assertEqual((st["order"], st["lead_words"], st["lead_household"], st["leave_out"], st["fresh_hours"]),
                         ("newest", ["bridge"], True, ["rain"], 24))
        status, ed = self.ask("will")
        self.assertEqual(status, 200, ed)
        titles = [i["title"] for s in ed["sections"] for i in s["items"]]
        self.assertEqual(titles, ["Bridge opens", "My own post", "Fair on Saturday"])   # (the rain left out)
        self.assertEqual(ed["left_out"], 1)
        # the household's order for the Kindle: newest first, never the AI's; the bridge (mentioned) and the town's feed first
        self.assertEqual(ed["house"], {"style": "newest", "ai": False, "lead": [{"s": 1, "i": 1}, {"s": 3, "i": 1}]})
        from gzhub.dailypaper import reading_order
        self.assertEqual(reading_order(ed), [(1, 1), (3, 1), (2, 1)])
        # the page shows what's set; the preview is in that order and says so
        page = html.unescape(self.web.get("/dailypaper")[1])
        for part in ('<option value="newest" selected>Newest first</option>', 'name="lead_words" value="bridge"', 'name="leave_out" value="rain"',
                     '<option value="24" selected>a day</option>', "Story selection", "AI editor", "View prompts"):
            self.assertIn(part, page)
        status, text, _h = self.preview("/paper/%d/preview" % self.ids["will"])
        self.assertIn("In the household's order: newest first, the stories it leads with first.", text)
        self.assertIn("1 left out for what they mention.", text)
        self.assertLess(text.index("Bridge opens"), text.index("Fair on Saturday"))
        self.assertLess(text.index("Fair on Saturday"), text.index("My own post"))
        # changed: the next edition is made anew, in the new order; back to each Kindle's own, nothing said
        self.paper_form(order="sections")
        status, ed = self.ask("will")
        self.assertEqual(ed["house"], {"style": "sections", "ai": False})
        self.assertEqual(len([i for s in ed["sections"] for i in s["items"]]), 4)
        self.paper_form()
        status, ed = self.ask("will")
        self.assertNotIn("house", ed)
        self.assertNotIn("left_out", ed)
        # nonsense kept out
        self.paper_form(order="random", fresh_hours="5", summary_length="huge", summary_style="<b>", lead_words=",".join("w%d" % n for n in range(40)))
        st = self.hub.paper.settings()
        self.assertEqual((st["order"], st["fresh_hours"], st["summary_length"], st["summary_style"], len(st["lead_words"])),
                         ("kindle", 36, "usual", "neutral", 20))

    def test_the_ai_editor_settings(self):
        self.hub.ai.set_key("sk-test")
        s = self.hub.ai.settings()
        s.update(on=True)
        self.hub.ai.save(s)
        summary = "A bridge opened today after years of work by the town, and the first people walked across it."

        def reply(path, body):
            text = '{"order":[3,2,1,4]}' if "Reply with JSON only" in json.dumps(body) else summary
            return {"model": body["model"], "content": [{"type": "text", "text": text}], "stop_reason": "end_turn",
                    "usage": {"input_tokens": 500, "output_tokens": 40}}
        self.service.reply = reply
        notes = "Lead with town news.\n\n\n\nKeep sports near the end." + "x" * 600
        self.paper_form(order="ai", ai_good="", editor_notes=notes, summary_length="short", summary_style="young",
                        summary_notes="Explain any jargon.")
        st = self.hub.paper.settings()
        self.assertEqual(st["editor_notes"], ("Lead with town news.\n\nKeep sports near the end." + "x" * 600)[:500])
        self.assertFalse(st["ai_good"])
        # the AI editor's order for everyone: asked even for a Kindle without the AI edition (no summaries for it)
        status, ed = self.ask("will2")
        self.assertEqual(status, 200, ed)
        self.assertEqual(ed["house"], {"style": "mixed", "ai": True})
        self.assertEqual(ed["ai_order"][0], {"s": 2, "i": 1})
        self.assertNotIn("summaries", ed)
        self.assertEqual(len(self.service.seen), 1)
        asked = json.dumps(self.service.seen[0]["body"])
        self.assertIn("Lead with town news.", asked)
        self.assertIn("The household's notes for the editor", asked)
        self.assertNotIn("good, hopeful", asked)                  # (good news near the front: off)
        # the AI edition's summaries: short, for young readers, with the household's notes
        status, ed = self.ask("maya", ai=True)
        sums = [x["body"] for x in self.service.seen if "Reply with JSON only" not in json.dumps(x["body"])]
        self.assertEqual(len(sums), 2)
        asked = json.dumps(sums[0])
        for part in ("about 30 to 45 words", "a reader of about ten", "Explain any jargon."):
            self.assertIn(part, asked)
        self.assertEqual(sums[0]["max_tokens"], 200)
        self.assertEqual(ed["summaries"], 2)
        # written another way, they're new ones (the short ones not given for the usual)
        self.paper_form(order="ai", ai_good="1")
        before = len(self.service.seen)
        status, ed = self.ask("maya", ai=True)
        self.assertEqual(len([x for x in self.service.seen[before:] if "Reply with JSON only" not in json.dumps(x["body"])]), 2)
        self.assertIn("good, hopeful", json.dumps(self.service.seen[before]["body"]))
        # each Kindle's own order: the AI orders only a Kindle that asks for it, with the household's notes
        self.paper_form(editor_notes="Town news first.")
        before = len(self.service.seen)
        status, ed = self.ask("will", ai=False)
        self.assertNotIn("ai_order", ed)
        self.assertEqual(len(self.service.seen), before)
        status, ed = self.ask("will", ai=True)
        self.assertIn("Town news first.", json.dumps(self.service.seen[before]["body"]))
        # the page shows what's asked
        page = html.unescape(self.web.get("/dailypaper")[1])
        self.assertIn("Town news first.</textarea>", page)
        self.assertIn("The household's notes for the editor (follow them for the order", page)
        self.assertIn('href="/dailypaper#dp-order"', self.web.get("/ai/settings")[1])

    WIRE = ("<rss><channel><title>City Wire</title>"
            "<item><title>SHOCK as bridge finally opens!!</title><link>https://wire.example.com/bridge</link><description>You won't believe it.</description></item>"
            "<item><title>Rain &amp; wind</title><link>https://wire.example.com/rain</link><description>Rain again.</description></item>"
            "<item><title>Council meets</title><link>https://wire.example.com/council</link><description>Minutes.</description></item>"
            "</channel></rss>")

    def test_the_ai_editor_picks_the_stories(self):
        self.hub.ai.set_key("sk-test")
        s = self.hub.ai.settings()
        s.update(on=True)
        self.hub.ai.save(s)
        base = self.hub.paper.fetch

        def fetch(url, *more):
            if url == "https://wire.example.com/rss":
                self.fetched.append(url)
                return self.WIRE.encode(), "application/rss+xml"
            return base(url, *more)
        self.hub.paper.fetch = fetch
        feeds = self.FEEDS + [{"url": "https://wire.example.com/rss", "name": "City Wire", "topic": "World"}]
        answer = {"good": True}

        def reply(path, body):
            if "Choose the stories the paper prints" in json.dumps(body):
                lines = body["messages"][-1]["content"][-1]["text"]
                num = {m.group(2): int(m.group(1)) for m in re.finditer(r"^(\d+)\. \[[^\]]+\] [^:]+: (.+?)(?: \u2014 |$)", lines, re.M)}
                text = json.dumps({"pick": [num["Bridge opens"], num["Fair on Saturday"], num["Rain & wind"], num["My own post"]],
                                   "same": {str(num["Bridge opens"]): [num["SHOCK as bridge finally opens!!"]]},
                                   "feed_only": [num["Bridge opens"]]}) if answer["good"] else "I'd rather not."
            else:
                text = "A bridge opened today after years of work by the town, and the first people walked across it."
            return {"model": body["model"], "content": [{"type": "text", "text": text}], "stop_reason": "end_turn",
                    "usage": {"input_tokens": 900, "output_tokens": 60}}
        self.service.reply = reply

        def picks():
            return [x["body"] for x in self.service.seen if "Choose the stories the paper prints" in json.dumps(x["body"])]
        # off (as it comes): the newest from each feed, nothing asked
        status, ed = self.ask("will", feeds=feeds)
        self.assertIn("SHOCK as bridge finally opens!!", [i["title"] for s in ed["sections"] for i in s["items"]])
        self.assertNotIn("picked", ed)
        self.assertEqual(picks(), [])
        # on: the AI editor picks, one report of the bridge (the plainer one), the City Wire named under it
        self.paper_form(ai_pick="1", editor_notes="Nothing about councils.")
        self.assertTrue(self.hub.paper.settings()["ai_pick"])
        self.fetched.clear()
        status, ed = self.ask("will", feeds=feeds)
        self.assertEqual(status, 200, ed)
        self.assertEqual([(s["topic"], [i["title"] for i in s["items"]]) for s in ed["sections"]],
                         [("World", ["Bridge opens", "Rain & wind"]), ("Your feeds", ["My own post"]), ("Around here", ["Fair on Saturday"])])
        world = ed["sections"][0]["items"]
        self.assertEqual((world[0]["also"], world[1]["also"]), (["City Wire"], ["City Wire"]))   # (the rain: the same headline from both)
        self.assertEqual(ed["picked"], {"by": "ai", "from": 6, "kept": 4, "same": 2})
        # its page not worth fetching, said the AI: not fetched
        self.assertNotIn("https://news.example.com/bridge", self.fetched)
        self.assertNotIn("full", world[0])
        asked = picks()
        self.assertEqual(len(asked), 1)
        system = json.dumps(asked[0])
        for part in ("at most 5 from any one outlet and 8 in any one section", "would print 6 today", "but at least 5", "Nothing about councils.",
                     "most factual, complete and even-handed", "judge how each is written, not which outlet wrote it"):
            self.assertIn(part, system)
        self.assertEqual(asked[0]["max_tokens"], 1200)
        self.assertEqual({r["what"] for r in self.hub.db.all("SELECT what FROM ai_usage")}, {"paper"})
        # another Kindle with the same stories: the same pick, not asked again; the preview shows it, asking nothing
        status, ed2 = self.ask("maya", feeds=feeds)
        self.assertEqual([i["title"] for s in ed2["sections"] for i in s["items"]], ["Bridge opens", "Rain & wind", "My own post", "Fair on Saturday"])
        self.assertEqual(len(picks()), 1)
        status, text, _h = self.preview("/paper/%d/preview" % self.ids["will"])
        self.assertIn("also reported by City Wire", text)
        self.assertIn("The AI editor picked 4 of 6 stories, 2 of them other outlets' reports of a story it printed.", text)
        self.assertEqual(len(picks()), 1)
        # the household's numbers are its limits: one from a feed
        self.paper_form(ai_pick="1", editor_notes="Nothing about councils.", per_feed="1")
        status, ed = self.ask("will", feeds=feeds)
        self.assertEqual([i["title"] for i in ed["sections"][0]["items"]], ["Bridge opens"])
        self.assertEqual(len(picks()), 2)
        # an answer it can't use: the newest from each feed, as without it
        answer["good"] = False
        self.paper_form(ai_pick="1", editor_notes="Something else.")
        status, ed = self.ask("will", feeds=feeds)
        self.assertEqual(status, 200)
        self.assertIn("SHOCK as bridge finally opens!!", [i["title"] for s in ed["sections"] for i in s["items"]])
        self.assertEqual(ed["picked"], {"by": None})
        # the page: the switch, and what it's asked
        page = html.unescape(self.web.get("/dailypaper")[1])
        self.assertIn('aria-label="Let AI choose the stories" name="ai_pick" value="1" checked>', page)
        self.assertIn("Picking stories", page)
        self.assertIn("would print N today; print fewer on a quiet day, but at least a third of N (5 at least)", page)
        # without the hub's AI: nothing asked, the paper as usual
        s = self.hub.ai.settings()
        s.update(on=False)
        self.hub.ai.save(s)
        before = len(self.service.seen)
        status, ed = self.ask("will", feeds=feeds, day="2030-01-01")
        self.assertNotIn("picked", ed)
        self.assertEqual(len(self.service.seen), before)

    def test_the_papers_ai_setting(self):
        self.hub.ai.set_key("sk-test")
        s = self.hub.ai.settings()
        s.update(on=True, paper_model="claude-haiku-5-5-cheap")
        self.hub.ai.save(s)
        summary = "A bridge opened today after years of work by the town, and the first people walked across it."
        self.service.reply = lambda path, body: {"model": body["model"], "content": [{"type": "text", "text": summary}], "stop_reason": "end_turn",
                                                 "usage": {"input_tokens": 1500, "output_tokens": 90}}
        status, ed = self.ask("will", ai=True, ai_order=False)
        self.assertEqual(ed["summaries"], 2)
        self.assertEqual({x["body"]["model"] for x in self.service.seen}, {"claude-haiku-5-5-cheap"})
        self.assertIn('id="ai-paper"', self.web.get("/ai/settings")[1])
        self.assertIn("Daily paper summaries", self.web.get("/ai/settings")[1])
        # a preview asks for nothing: the summaries already written only
        asked = len(self.service.seen)
        status, text, _h = self.preview("/paper/%d/preview" % self.ids["will"])
        self.assertIn(summary, text)
        self.assertEqual(len(self.service.seen), asked)
        # off: no summaries for the paper through the hub's AI, even a Kindle's own ask
        form = {"csrf": self.web.csrf(), "on": "1", "service": "claude", "model": "", "url": "", "limit": "", "paper_model": ""}
        self.web.post("/ai/settings", form)
        self.assertFalse(self.hub.ai.settings()["paper_on"])
        self.hub.db.run("DELETE FROM paper_summaries")
        status, ed = self.ask("will", ai=True, full=False)
        self.assertNotIn("summaries", ed)
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": "Sum it up", "what": "paper"}), (403, {"error": "paper_off"}))
        self.assertEqual(self.call("will", "/api/v1/ai/ask", {"text": "Explain", "what": "explain"})[0], 200)

    def test_units(self):
        from gzhub import dailypaper as P
        self.assertEqual(P.date("Tue, 17 Nov 2026 07:05:00 GMT"), 1794899100)
        self.assertEqual(P.date("2026-11-17T08:05:00+01:00"), 1794899100)
        self.assertEqual(P.date("Tue, 17 Nov 26 02:05:00 EST"), 1794899100)
        self.assertIsNone(P.date("yesterday"))
        self.assertEqual(P.cut("one two three", 100), "one two three")
        self.assertEqual(P.cut("one two three four", 15), "one two three\u2026")
        self.assertEqual(P.cut("one two three four", 12), "one two thre\u2026")
        self.assertEqual(P.text("<p>A &amp; B</p><ul><li>one</li></ul><script>x()</script>"), "A & B\n\n\u2022 one")
        feed = P.parse(b"<rss><channel><title>T</title><item><title>A</title><guid>https://x.example.com/a</guid>"
                       b"<description>The text. The post A appeared first on T.</description></item></channel></rss>")
        self.assertEqual(feed["items"][0]["link"], "https://x.example.com/a")
        self.assertEqual(feed["items"][0]["text"], "The text.")
        self.assertIsNone(P.parse(b"<html><body>no</body></html>"))
        self.assertIsNone(P.extract("<html><body><p>Too short.</p></body></html>"))
        self.assertEqual(P.choose_picture([("a", 240), ("b", 800), ("c", 1600)], 1000), "b")
        self.assertEqual(P.choose_picture([("a", 240), ("b", 400)], 1986), "b")
        self.assertEqual(P.choose_picture([("a", 0)], 600), "a")
        lst = [(1, 1, "W", {}), (1, 2, "W", {}), (2, 1, "S", {})]
        self.assertEqual(P.order_from('Sure: {"order": [3, 1]}', lst), [{"s": 2, "i": 1}, {"s": 1, "i": 1}, {"s": 1, "i": 2}])
        self.assertIsNone(P.order_from("no", lst))
        self.assertEqual(P.picture_kind(b"RIFF0000WEBP00000000"), "webp")
        # the household's order: the same mix as the Kindle's (daily_test.lua pins the same four orders)
        ed = {"day": "2026-12-03", "sections": [{"topic": "World", "items": [{"title": "w1"}, {"title": "w2"}, {"title": "w3"}]},
                                                {"topic": "Science", "items": [{"title": "s1"}, {"title": "s2"}]},
                                                {"topic": "Good news", "items": [{"title": "g1"}, {"title": "g2"}]}]}

        def titles(order):
            return " ".join(ed["sections"][o["s"] - 1]["items"][o["i"] - 1]["title"] for o in order)
        self.assertEqual([titles(P.mix(ed, day, good)) for good in (True, False) for day in ("2026-12-03", "2026-12-18")],
                         ["g1 w1 g2 w2 s1 w3 s2", "g1 w1 g2 s1 w2 s2 w3", "w1 s1 w2 g1 w3 s2 g2", "s1 g1 s2 w1 g2 w2 w3"])
        ed["sections"][0]["items"][0]["at"], ed["sections"][0]["items"][1]["at"] = 100, 300
        ed["sections"][1]["items"][0]["at"], ed["sections"][2]["items"][1]["at"] = 500, 400
        self.assertEqual(titles(P.newest(ed)), "s1 g2 w2 w1 g1 s2 w3")
        ed["house"] = {"style": "sections", "ai": False, "lead": [{"s": 2, "i": 2}, {"s": 1, "i": 3}]}
        ed["ai_order"] = [{"s": 3, "i": 1}]
        self.assertEqual(P.reading_order(ed), [(1, 3), (2, 2), (1, 1), (1, 2), (2, 1), (3, 1), (3, 2)])
        ed["house"] = {"style": "mixed_good", "ai": True}
        self.assertEqual(P.reading_order(ed)[:2], [(3, 1), (1, 1)])
        self.assertIsNone(P.house_view({"order": "kindle"}, []))
        self.assertEqual(P.house_view({"order": "ai", "ai_good": False}, [{"s": 1, "i": 1}]), {"style": "mixed", "ai": True, "lead": [{"s": 1, "i": 1}]})
        # words, and what a story mentions (whole words, any case: its headline or how it begins)
        self.assertEqual(P.words(" Richmond, henrico ,RICHMOND,,\x00a "), ["Richmond", "henrico", "a"])
        self.assertTrue(P.mentions({"title": "Henrico schools reopen"}, ["henrico"]))
        self.assertFalse(P.mentions({"title": "Henricos"}, ["henrico"]))
        self.assertTrue(P.mentions({"title": "News", "text": "In C++ today"}, ["C++"]))
        self.assertFalse(P.mentions({"title": "News", "text": "x" * 500 + " rain"}, ["rain"]))
        # what the AI is asked: the usual as before, the household's ways and notes added
        self.assertEqual(P.summary_system(), P.SUMMARY_SYSTEM)
        self.assertIn("Neutral tone, no opinion, no preamble", P.SUMMARY_SYSTEM)
        self.assertTrue(P.summary_system("long", "plain", "Spell out abbreviations.").endswith("(the reply is still only the summary):\nSpell out abbreviations."))
        self.assertEqual(P.summary_key({"link": "https://x.example.com/a", "title": "A"}, ["usual", "neutral", ""]),
                         P._id("https://x.example.com/a|A"))
        self.assertNotEqual(P.summary_key({"link": "https://x.example.com/a", "title": "A"}, ["short", "neutral", ""]), P._id("https://x.example.com/a|A"))
        self.assertEqual(P.order_system(True, False, ""), P.ORDER_SYSTEM)
        # the AI editor's pick, read from its answer: each story once, the set-aside ones only for printed ones, never twice
        got = P.pick_from('Here: {"pick":[3, "1", 3, 9, true], "same":{"3":[2, 1, 4], "5":[6], "x":[7]}, "feed_only":[1, 2]}', 8)
        self.assertEqual(got, {"pick": [3, 1], "same": {3: [2, 4]}, "feed_only": {1}})
        self.assertIsNone(P.pick_from('{"pick":[]}', 8))
        self.assertIsNone(P.pick_from("no", 8))
        self.assertIsNone(P.pick_from('{"pick":[12]}', 8))
        self.assertEqual((P.least_of(3), P.least_of(9), P.least_of(30)), (3, 5, 10))
        self.assertIn("at most 2 from any one outlet and 6 in any one section", P.pick_system(2, 6, 20, 6))
        self.assertTrue(P.pick_system(2, 6, 20, 6, "No sport.").endswith("the reply is still JSON only):\nNo sport."))
        # without it: each section's feeds taking turns, each feed's number at most, each story once
        a = [{"title": "A1"}, {"title": "A2"}, {"title": "A3"}]
        b = [{"title": "B1"}, {"title": "a1"}]
        got = P.plain_sections({"World": [a, b], "Science": [[{"title": "S1"}]]}, ["World", "Science"], 2, 3)
        self.assertEqual([(s["topic"], [i["title"] for i in s["items"]]) for s in got], [("World", ["A1", "B1", "A2"]), ("Science", ["S1"])])
        self.assertEqual(P.notes_text("a\r\n\r\n\r\nb\x07", 10), "a\n\nb")
        # GZreader's own feeds: the same numbers as the Kindle's
        with open(os.path.join(os.path.dirname(__file__), "..", "..", "plugins", "gzreader.koplugin", "gzreader_daily.lua")) as f:
            lua = f.read()
        for name in ("PER_FEED", "PER_SECTION", "MAX_TEXT", "FULL_ENOUGH", "MAX_FULL", "AI_MAX", "AI_TEXT", "AI_MIN", "AI_SUMMARY", "MAX_PICTURES"):
            self.assertRegex(lua, r"%s = %s\b" % (name, getattr(P, name) if name not in ("MAX_TEXT",) else 16000))
        self.assertIn(P.SUMMARY_SYSTEM[:60], lua.replace('"\n    .. "', ""))
        for fid, url in P.DEFAULT_URLS.items():
            self.assertRegex(lua, r'id = "%s",[^}]*url = "%s"' % (re.escape(fid), re.escape(url)))


class SharedState(HubCase):
    """What a person's devices keep the same between them: documents the hub passes on without looking inside."""

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.me = self.hub.db.user_by_name("will")["id"]
        self.one = self.enrol()[1]["token"]
        self.two = self.enrol()[1]["token"]

    def sync(self, token, **docs):
        return Client(self.port).api("/api/v1/checkin", {"state": docs}, token)[1].get("state")

    def test_taken_passed_on_and_never_overwritten_unseen(self):
        self.assertNotIn("state", Client(self.port).api("/api/v1/checkin", {"battery": 5}, self.one)[1])  # (a GZreader from before this)
        board = {"history": [{"t": 1, "k": "maze"}], "stats": {"total": 1}}
        # the first device brings its own; the second, which never had the hub's, gets the hub's back to put together with its own
        self.assertEqual(self.sync(self.one, games={"rev": 0, "value": board}), {"games": {"rev": 1}})
        mine = {"history": [{"t": 2, "k": "words"}], "stats": {"total": 1}}
        self.assertEqual(self.sync(self.two, games={"rev": 0, "value": mine}), {"games": {"rev": 1, "value": board, "conflict": True}})
        self.assertEqual(json.loads(self.hub.db.state(self.me, "games")[0]), board)
        # … and sends what it made of the two, on top of the rev it saw
        both = {"history": [{"t": 1, "k": "maze"}, {"t": 2, "k": "words"}], "stats": {"total": 2}}
        self.assertEqual(self.sync(self.two, games={"rev": 1, "value": both}), {"games": {"rev": 2}})
        # the first device, with nothing changed, gets the newer one; then both are level
        self.assertEqual(self.sync(self.one, games={"rev": 1}), {"games": {"rev": 2, "value": both}})
        self.assertEqual(self.sync(self.one, games={"rev": 2}), {"games": {"rev": 2}})
        # both change it: the first to check in is taken, the other gets a conflict and nothing is lost
        a = dict(both, stats={"total": 3})
        b = dict(both, stats={"total": 4})
        self.assertEqual(self.sync(self.one, games={"rev": 2, "value": a}), {"games": {"rev": 3}})
        self.assertEqual(self.sync(self.two, games={"rev": 2, "value": b}), {"games": {"rev": 3, "value": a, "conflict": True}})
        self.assertEqual(json.loads(self.hub.db.state(self.me, "games")[0]), a)
        # the same again isn't a change; documents are apart from each other
        self.assertEqual(self.sync(self.one, games={"rev": 3, "value": a}), {"games": {"rev": 3}})
        self.assertEqual(self.sync(self.one, games={"rev": 3}, paper_settings={"rev": 0, "value": {"pictures": False}}),
                         {"games": {"rev": 3}, "paper_settings": {"rev": 1}})
        self.assertEqual(self.sync(self.two, paper_settings={"rev": 0}), {"paper_settings": {"rev": 1, "value": {"pictures": False}}})

    def test_kept_to_shape_and_to_the_person(self):
        self.assertEqual(self.sync(self.one, **{"Bad Key": {"rev": 0, "value": {}}}), {})
        self.assertEqual(self.sync(self.one, games="x"), {})
        self.assertEqual(self.sync(self.one, games={"rev": 0, "value": [1, 2]}), {"games": {"rev": 0}})  # (not a document)
        self.assertEqual(self.sync(self.one, games={"rev": 0, "value": {"big": "x" * 400000}}), {"games": {"rev": 0, "refused": True}})
        self.assertEqual(self.hub.db.state(self.me, "games"), (None, 0))
        many = {"k%d" % n: {"rev": 0, "value": {"n": n}} for n in range(30)}
        got = self.sync(self.one, **many)
        self.assertEqual(len(self.hub.db.state_keys(self.me)), 24)
        self.assertEqual(sum(1 for v in got.values() if v.get("refused")), 0)  # (past 24 they aren't answered at all)
        self.assertEqual(self.sync(self.one, another={"rev": 0, "value": {"n": 1}}), {"another": {"rev": 0, "refused": True}})
        # another person's device sees none of it
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya"})
        maya = self.hub.db.user_by_name("maya")["id"]
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(maya)})
        hers = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1))[1]["token"]
        self.assertEqual(self.sync(hers, k1={"rev": 0}), {"k1": {"rev": 0}})
        # and it goes with the person
        self.hub.db.remove_user(self.me)
        self.assertEqual(self.hub.db.state_keys(self.me), [])
        self.assertNotIn('"n"', "\n".join(self.log))


class TestBuild(HubCase):
    """A test image says which build it is; a release's says nothing."""
    env = {"HUB_BUILD": "beta-0123456789ab"}

    def test_the_build_is_named(self):
        self.make_admin()
        self.assertIn('<p class="note" id="build" style="margin-top:32px">Test build beta-0123456789ab</p>', self.web.get("/")[1])
        self.assertIn("Test build beta-0123456789ab", Client(self.port).get("/login")[1])
        status, text, _h = Client(self.port).get("/api/v1/hub")
        self.assertEqual(json.loads(text)["build"], "beta-0123456789ab")

    def test_only_a_plain_name(self):
        self.assertEqual(Config({"HUB_BUILD": "<script>"}).build, "")
        self.assertEqual(Config({"HUB_BUILD": "x" * 60}).build, "")
        self.assertEqual(Config({}).build, "")
        self.assertNotIn('id="build"', pages.login(Config({})))


class SignedRequests(HubCase):
    """GZH1: a device signs each request with the SHA-256 of its token (the token itself never travels again after
    joining), and the hub signs its answer back, so the device takes answers only from the hub it joined."""

    def setUp(self):
        super().setUp()
        self.make_admin()
        status, data = self.enrol()
        self.assertEqual(status, 201)
        self.token, self.dev = data["token"], data["device"]["id"]
        self.key = hashlib.sha256(self.token.encode()).digest()

    def signed(self, method, path, body=b"", nonce=None, sig=None, device=None):
        nonce = nonce or secrets.token_hex(16)
        headers = {"Authorization": "GZH1 %d.%s.%s" % (device or self.dev, nonce, sig or sign_request(self.key, method, path, nonce, body))}
        if body:
            headers["Content-Type"] = "application/json"
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        conn.request(method, path, body=body or None, headers=headers)
        resp = conn.getresponse()
        raw = resp.read()
        conn.close()
        return resp.status, raw, resp.headers, nonce

    def test_signed_checkin_and_proof(self):
        body = json.dumps({"version": "2026.11.30", "changed": []}).encode()
        status, raw, headers, nonce = self.signed("POST", "/api/v1/checkin", body)
        self.assertEqual(status, 200)
        self.assertEqual(headers["X-GZ-Proof"], sign_reply(self.key, nonce, 200, raw))  # (the answer, signed back)
        self.assertEqual(self.hub.db.device(self.dev)["version"], "2026.11.30")
        # a GET is signed the same way (its path without the query)
        status, raw, headers, nonce = self.signed("GET", "/api/v1/vault")
        self.assertEqual((status, headers["X-GZ-Proof"]), (200, sign_reply(self.key, nonce, 200, raw)))

    def test_refused(self):
        body = json.dumps({"changed": []}).encode()
        nonce = secrets.token_hex(16)
        self.assertEqual(self.signed("POST", "/api/v1/checkin", body, nonce=nonce)[0], 200)
        # the same request again (captured and sent on): refused
        status, _raw, headers, _n = self.signed("POST", "/api/v1/checkin", body, nonce=nonce)
        self.assertEqual(status, 401)
        self.assertIsNone(headers["X-GZ-Proof"])  # (no proof on an answer to a request that wasn't taken)
        # a changed body, another path, a wrong key, another device's number, a malformed header
        good = sign_request(self.key, "POST", "/api/v1/checkin", "ab" * 16, body)
        self.assertEqual(self.signed("POST", "/api/v1/checkin", body + b" ", nonce="ab" * 16, sig=good)[0], 401)
        self.assertEqual(self.signed("POST", "/api/v1/leave", body, nonce="cd" * 16,
                                     sig=sign_request(self.key, "POST", "/api/v1/checkin", "cd" * 16, body))[0], 401)
        wrong = hashlib.sha256(b"not the token").digest()
        self.assertEqual(self.signed("POST", "/api/v1/checkin", body, sig=sign_request(wrong, "POST", "/api/v1/checkin", "ef" * 16, body),
                                     nonce="ef" * 16)[0], 401)
        self.assertEqual(self.signed("POST", "/api/v1/checkin", body, device=self.dev + 1)[0], 401)
        for bad in ("GZH1 x.y.z", "GZH1 %d.%s" % (self.dev, "ab" * 16), "GZH1 %d.zz.%s" % (self.dev, "00" * 32)):
            self.assertEqual(Client(self.port).request("POST", "/api/v1/checkin", body=b"{}", headers={"Authorization": bad})[0], 401)
        # a removed device's signature is no good any more
        self.hub.db.remove_device(self.dev)
        self.assertEqual(self.signed("POST", "/api/v1/checkin", body)[0], 401)

    def test_the_token_still_works(self):
        # (GZreaders from before signing send the token; their answers carry no proof)
        status, text, headers = Client(self.port).request("POST", "/api/v1/checkin", body={"changed": []},
                                                          headers={"Content-Type": "application/json", "Authorization": "Bearer " + self.token})
        self.assertEqual(status, 200)
        self.assertIsNone(headers["X-GZ-Proof"])


class HouseholdWifi(HubCase):
    """The Wi-Fi networks every Kindle of the hub shares (gzreader_hubwifi.lua): one list, sealed with the household key that
    the vault's page makes and seals for each person (their vault item "house"). The hub keeps both and can read neither."""

    WIFI = "a1" * 90   # (shaped like a sealed list: the hub can't tell what's in it)
    WIFI2 = "a2" * 95

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.me = self.hub.db.user_by_name("will")["id"]
        self.call("/credentials/start", {"salt": "0a" * 16, "iterations": 600000, "proof": "5e" * 39})
        self.call("/credentials/person-key", {"person": self.me, "wrapped": SEALED})
        self.token = self.enrol(pubkey=PUB)[1]["token"]
        self.dev = self.hub.db.devices()[0]["id"]

    def call(self, path, body=None):
        headers = {"Content-Type": "application/json", "X-CSRF-Token": self.web.csrf()}
        if body is None:
            status, text, _h = self.web.get(path)
        else:
            status, text, _h = self.web.request("POST", path, body=body, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def device(self, path, body=None, token=None):
        token = token or self.token
        if body is None:
            status, text, _h = Client(self.port).request("GET", path, headers={"Authorization": "Bearer " + token})
            return status, json.loads(text)
        return Client(self.port).api(path, body, token)

    def test_the_household_key_and_the_list_every_kindle_shares(self):
        send = lambda token=None, **body: self.device("/api/v1/vault/item", body, token)  # noqa: E731
        # a Kindle that hasn't been handed its key: nothing to do with either
        self.assertEqual(send(service="wifi", sealed=self.WIFI, base=0), (409, {"error": "no_key"}))
        self.call("/credentials/device-key", {"device": self.dev, "pubkey": PUB, "epk": PUB2, "wrapped": SEALED})
        # no household key yet: the vault's answer and the check-in as they were
        status, got = self.device("/api/v1/vault")
        self.assertEqual((status, "house" in got, "shared" in got), (200, False, False))
        seen = self.device("/api/v1/checkin", {"battery": 50})[1]["vault"]
        self.assertEqual(("house" in seen, "shared" in seen), (False, False))
        # the vault's page seals it for each person: kept as their vault item "house"
        self.assertEqual(self.call("/credentials/house", {"items": [{"person": self.me, "sealed": "c0" * 70}]}), (200, {}))
        house = {item["service"]: item for item in self.hub.db.vault_items(self.me)}["house"]
        self.assertEqual((house["label"], house["sealed"]), ("Household key", "c0" * 70))
        # a Kindle gets it apart from its sign-ins (a GZreader before this one would call it a sign-in that didn't work)
        got = self.device("/api/v1/vault")[1]
        self.assertEqual(got["house"], {"sealed": "c0" * 70, "rev": house["rev"]})
        self.assertNotIn("house", [item["service"] for item in got["items"]])
        seen = self.device("/api/v1/checkin", {})[1]["vault"]
        self.assertEqual((seen.get("house"), "shared" in seen), (True, False))
        # the first list, sent from none (base 0)
        self.assertEqual(send(service="wifi", sealed=self.WIFI, base=5, label="2 networks"), (409, {"error": "changed"}))
        status, sent = send(service="wifi", sealed=self.WIFI, base=0, label="2 networks")
        self.assertEqual(status, 200)
        row = self.hub.db.shared_item("wifi")
        self.assertEqual((row["sealed"], row["label"], row["rev"]), (self.WIFI, "2 networks", sent["rev"]))
        self.assertEqual(self.device("/api/v1/vault")[1]["shared"], [{"service": "wifi", "sealed": self.WIFI, "rev": sent["rev"]}])
        self.assertEqual(self.device("/api/v1/checkin", {})[1]["vault"]["shared"], sent["rev"])
        # someone else's Kindle: the same list (everyone on the hub), opened with the household key sealed for its person
        maya = self.hub.db.add_user("maya", "Maya")
        self.call("/credentials/person-key", {"person": maya, "wrapped": SEALED})
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(maya)})
        theirs = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), name="Maya's Kindle", pubkey=PUB2)[1]
        self.call("/credentials/device-key", {"device": theirs["device"]["id"], "pubkey": PUB2, "epk": PUB, "wrapped": SEALED})
        self.call("/credentials/house", {"items": [{"person": maya, "sealed": "c1" * 70}]})
        got = self.device("/api/v1/vault", token=theirs["token"])[1]
        self.assertEqual((got["person"], got["house"]["sealed"], got["shared"][0]["sealed"]), (maya, "c1" * 70, self.WIFI))
        # sent from a list that isn't the hub's any more: refused, so nothing another Kindle sent is lost
        self.assertEqual(send(theirs["token"], service="wifi", sealed=self.WIFI2, base=0), (409, {"error": "changed"}))
        status, sent2 = send(theirs["token"], service="wifi", sealed=self.WIFI2, base=sent["rev"], label="3 networks")
        self.assertEqual(status, 200)
        self.assertGreater(sent2["rev"], sent["rev"])
        # a Kindle can't send the household key, or a list that isn't one
        self.assertEqual(send(service="house", sealed="c2" * 70, replace=True)[0], 400)
        self.assertEqual(send(service="wifi", sealed="not hex", base=sent2["rev"])[0], 400)
        self.assertEqual(send(service="wifi", sealed=self.WIFI, base="7")[0], 400)
        self.assertEqual(send(service="wifi", sealed=self.WIFI)[0], 400)
        self.assertEqual(self.hub.db.shared_item("wifi")["sealed"], self.WIFI2)
        # the manager's page: the list, sealed, to open with the household key; changed there only from its rev
        data = self.call("/credentials/data")[1]
        self.assertEqual(data["shared"]["wifi"], {"sealed": self.WIFI2, "label": "3 networks", "rev": sent2["rev"]})
        self.assertEqual(self.call("/credentials/shared", {"service": "wifi", "sealed": self.WIFI, "base": sent["rev"], "label": "1 network"}),
                         (409, {"error": "changed"}))
        status, saved = self.call("/credentials/shared", {"service": "wifi", "sealed": self.WIFI, "base": sent2["rev"], "label": "1 network"})
        self.assertEqual((status, self.hub.db.shared_item("wifi")["rev"]), (200, saved["rev"]))
        self.assertEqual(self.call("/credentials/shared", {"service": "memos", "sealed": self.WIFI, "base": saved["rev"]})[0], 400)
        # the household key for someone without a vault key, or not sealed: refused
        sam = self.hub.db.add_user("sam", "Sam")
        self.assertEqual(self.call("/credentials/house", {"items": [{"person": sam, "sealed": "c3" * 70}]})[0], 400)
        self.assertEqual(self.call("/credentials/house", {"items": [{"person": self.me, "sealed": "nope"}]})[0], 400)
        self.assertEqual(self.call("/credentials/house", {"items": []})[0], 400)
        # a new vault key for a person: the household key is sealed again with the rest of what's theirs
        again = {item["service"]: "d0" * 60 for item in self.hub.db.vault_items(self.me)}
        self.assertEqual(self.call("/credentials/person-rekey", {"person": self.me, "wrapped": SEALED, "items": again, "feeds": None})[0], 200)
        self.assertEqual({item["service"]: item["sealed"] for item in self.hub.db.vault_items(self.me)}["house"], "d0" * 60)
        # what's logged: what happened, never what's in it
        text = "\n".join(self.log)
        self.assertIn("vault: the household key was sealed for 1 person", text)
        self.assertIn("vault: the shared list (wifi) was sent by a device", text)
        self.assertIn("vault: the shared list (wifi) was changed at the hub", text)
        said = json.dumps([dict(row) for row in self.hub.db.activity()])
        self.assertIn("changed the Wi-Fi networks every Kindle of the hub shares", said)
        self.assertIn("sealed the household key for Maya", said)
        for hidden in (self.WIFI, self.WIFI2, "c0" * 70, "c1" * 70):
            self.assertNotIn(hidden, text)
            self.assertNotIn(hidden, said)

    def test_the_card_on_a_managers_page(self):
        # a manager's Users page: the Wi-Fi networks' card, opened by the vault's script once the padlock is open
        text = self.web.get("/")[1]
        self.assertIn('id="shared-wifi"', text)
        self.assertIn("data-vault-wifi", text)
        self.assertIn("Unlock the padlock at the top to see or change the Wi-Fi networks.", text)
        # a member: not on their page
        self.hub.db.add_user("sam", "Sam", pw_hash=auth.hash_password("another long password"))
        sam = Client(self.port)
        sam.post("/login", {"username": "sam", "password": "another long password"})
        self.assertNotIn("data-vault-wifi", sam.get("/")[1])
        # the page's script has the household key's and the list's labels the Kindle uses (gzreader_hubwifi.lua)
        script = self.web.get("/static/vault.js")[1]
        self.assertIn('"gzhub:shared:wifi"', script)
        self.assertIn('"gzhub:item:" + who.id + ":house"', script)
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "plugins", "gzreader.koplugin", "gzreader_hubwifi.lua")) as handle:
            kindle = handle.read()
        self.assertIn('LABEL = "gzhub:shared:wifi"', kindle)


class HubName(HubCase):
    """The household's own name for its hub, at the top of every page."""
    env = {"HUB_NAME": "  The <Anderson> library  "}

    def test_named(self):
        text = Client(self.port).get("/setup")[1]
        self.assertIn('<span class="t"><b>The &lt;Anderson&gt; library</b><i>GZreader hub</i></span>', text)
        self.assertIn("<title>Set up · The &lt;Anderson&gt; library</title>", text)
        self.assertEqual(Config({"HUB_NAME": "x" * 90}).name, "x" * 60)
        self.assertIn("<b>GZreader hub</b>", pages.login(Config({})))


class BehindAProxy(HubCase):
    env = {"HUB_BASE_URL": "https://example.com/hub"}

    def test_prefix_kept_or_stripped(self):
        self.assertEqual(self.hub.config.prefix, "/hub")
        # the proxy passes the path as it came…
        status, _t, headers = self.web.get("/")
        self.assertEqual((status, headers["Location"]), (303, "/hub/setup"))
        headers = self.make_admin()
        self.assertIn("Secure", headers["Set-Cookie"])
        self.assertIn("Path=/hub/", headers["Set-Cookie"])
        text = self.web.get("/")[1]
        self.assertIn('action="/hub/devices/add"', text)
        self.assertIn('action="/hub/logout"', text)
        self.assertIn('src: url("/hub/static/fonts/lora-400.woff2")', text)  # (the fonts, under the prefix too)
        # …or strips the prefix: the same pages answer
        status, text, _h = self.web.request("GET", "/", raw_path=True)
        self.assertEqual(status, 200)
        self.assertIn('action="/hub/devices/add"', text)
        self.assertEqual(self.web.request("GET", "/healthz", raw_path=True)[0], 200)
        # the address a Kindle is told to use is the outside one
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf()})
        self.assertIn("https://example.com/hub", text)


class SingleSignOn(unittest.TestCase):
    def setUp(self):
        self.provider = Provider()
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.stop()
        self.provider.close()
        self.tmp.cleanup()

    def start(self, **more):
        env = {"HUB_BASE_URL": "http://127.0.0.1:0", "HUB_OIDC_ISSUER": self.provider.issuer, "HUB_OIDC_CLIENT_ID": "hub",
               "HUB_OIDC_CLIENT_SECRET": "hub-secret", "HUB_OIDC_NAME": "Authentik", "HUB_OIDC_INSECURE": "1"}
        env.update(more)
        self.hub, self.server, self.log = start_hub(self.tmp.name, **env)
        self.port = self.server.server_address[1]
        # (the outside address is only known once the port is)
        self.hub.config.base_url = "http://127.0.0.1:%d" % self.port
        self.web = Client(self.port)

    def stop(self):
        if getattr(self, "server", None):
            self.server.shutdown()
            self.server.server_close()
            self.hub.db.close()
            self.server = None

    def through_provider(self, client):
        """The browser's trip: hub -> provider -> hub. Returns the hub's last answer."""
        status, _t, headers = client.get("/login/oidc")
        assert status == 303, status
        target = urlparse(headers["Location"])
        conn = http.client.HTTPConnection(target.hostname, target.port, timeout=10)
        conn.request("GET", target.path + "?" + target.query)
        resp = conn.getresponse()
        resp.read()
        back = urlparse(resp.headers["Location"])
        conn.close()
        return client.get(back.path + "?" + back.query)

    def test_sign_in_with_the_provider(self):
        self.start()
        text = self.web.get("/setup")[1]
        self.assertIn("Sign in with Authentik", text)
        status, _t, headers = self.through_provider(self.web)
        self.assertEqual((status, headers["Location"]), (303, "/"))
        asked = self.provider.seen[-1]
        self.assertEqual(asked["redirect_uri"], "http://127.0.0.1:%d/oidc/callback" % self.port)
        self.assertEqual((asked["scope"], asked["code_challenge_method"]), ("openid profile email", "S256"))
        self.assertTrue(asked["state"] and asked["nonce"] and asked["code_challenge"])
        user = self.hub.db.user_by_sub("sub-will")
        self.assertEqual((user["username"], user["display_name"], user["email"], user["is_admin"], user["pw_hash"]),
                         ("will", "Will", "will@example.com", 1, None))  # (the first person in is the administrator)
        self.assertIn("Will", self.web.get("/")[1])
        # a second person is an ordinary user; coming back finds the same account
        self.provider.people["sam"] = {"sub": "sub-sam", "preferred_username": "sam", "name": "Sam", "email": "sam@example.com"}
        self.provider.who = "sam"
        sam = Client(self.port)
        self.through_provider(sam)
        self.assertEqual(self.hub.db.user_by_sub("sub-sam")["is_admin"], 0)
        self.through_provider(Client(self.port))
        self.assertEqual(self.hub.db.user_count(), 2)
        # nothing of the exchange is logged
        text = "\n".join(self.log)
        self.assertIn("GET /oidc/callback 303", text)
        for secret in ("code-1", "access-1", "hub-secret", asked["state"]):
            self.assertNotIn(secret, text)

    def test_a_name_changed_on_the_hub_stays_after_single_sign_on(self):
        self.start()
        self.through_provider(self.web)
        me = self.hub.db.user_by_sub("sub-will")["id"]
        self.hub.db.update_user(me, display_name="Wilbur")
        # the provider's email still follows; its name doesn't replace the hub's
        self.provider.people["will"]["email"] = "w@example.com"
        self.through_provider(Client(self.port))
        user = self.hub.db.user(me)
        self.assertEqual((user["display_name"], user["email"]), ("Wilbur", "w@example.com"))
        # a person with no name on the hub yet gets the provider's
        self.hub.db.update_user(me, display_name="")
        self.through_provider(Client(self.port))
        self.assertEqual(self.hub.db.user(me)["display_name"], "Will")

    def test_refusals(self):
        self.start()
        # cancelled at the provider
        self.provider.deny = True
        status, text, _h = self.through_provider(self.web)
        self.assertEqual(status, 400)
        self.assertIn("User cancelled", text)
        self.provider.deny = False
        # an answer nobody asked for, and one replayed
        status, text, _h = self.web.get("/oidc/callback?code=code-9&state=made-up")
        self.assertEqual(status, 400)
        self.assertIn("wasn&#x27;t started here", text)
        status, _t, headers = self.web.get("/login/oidc")
        state = parse_qs(urlparse(headers["Location"]).query)["state"][0]
        self.assertEqual(self.web.get("/oidc/callback?code=wrong-code&state=" + state)[0], 400)
        self.assertEqual(self.web.get("/oidc/callback?code=wrong-code&state=" + state)[0], 400)
        # an ID token for another sign-in
        self.provider.break_nonce = True
        status, text, _h = self.through_provider(self.web)
        self.assertEqual(status, 400)
        self.assertIn("belong to this sign-in", text)
        self.assertEqual(self.hub.db.user_count(), 0)

    def test_admin_group_and_password_login_off(self):
        self.start(HUB_OIDC_ADMIN_GROUP="hub-admins", HUB_PASSWORD_LOGIN="off")
        self.assertEqual(self.web.get("/")[2]["Location"], "/login")
        text = self.web.get("/login")[1]
        self.assertIn("Sign in with Authentik", text)
        self.assertNotIn('type="password"', text)
        self.assertEqual(self.web.post("/login", {"username": "will", "password": "a long password"})[0], 403)
        self.assertEqual(self.web.get("/setup")[2]["Location"], "/login")
        # the first person is the administrator even outside the group…
        self.through_provider(self.web)
        self.assertEqual(self.hub.db.user_by_sub("sub-will")["is_admin"], 1)
        # …after that the group decides, at every sign-in
        self.provider.people["sam"] = {"sub": "sub-sam", "preferred_username": "sam", "name": "Sam", "groups": ["hub-admins"]}
        self.provider.who = "sam"
        self.through_provider(Client(self.port))
        self.assertEqual(self.hub.db.user_by_sub("sub-sam")["is_admin"], 1)
        self.provider.who = "will"
        self.through_provider(Client(self.port))
        self.assertEqual(self.hub.db.user_by_sub("sub-will")["is_admin"], 0)

    def test_a_managed_person_claims_their_account(self):
        self.start()
        manager = self.hub.db.add_user("dad", pw_hash=auth.hash_password("a long password"), is_admin=True)
        waiting = self.hub.db.add_user("will", "Will")  # (added by a manager: no sign-in yet)
        device = self.hub.db.add_device(waiting, "gzh_token", "Will's Kindle", "Kindle 4", "1")
        self.through_provider(self.web)
        user = self.hub.db.user_by_sub("sub-will")
        self.assertEqual((user["id"], user["username"], user["is_admin"]), (waiting, "will", 0))
        self.assertEqual(self.hub.db.user_count(), 2)
        page = self.web.get("/")[1]
        self.assertIn("Will&#x27;s Kindle", page)  # (the devices the manager attached are theirs)
        self.assertNotIn("People", page)
        self.assertEqual(self.hub.db.device(device)["user_id"], waiting)
        self.assertTrue(self.hub.db.user(manager)["is_admin"])

    def test_a_taken_user_name(self):
        self.start()
        self.hub.db.add_user("will", pw_hash=auth.hash_password("a long password"), is_admin=True)
        self.through_provider(self.web)
        self.assertEqual(self.hub.db.user_by_sub("sub-will")["username"], "will-2")

    def link(self, client):
        """Press "Link" and make the trip to the provider and back. Returns the hub's last answer."""
        status, text, headers = client.post("/account/link-oidc", {"csrf": client.csrf()})
        # (a page with a link, never a redirect: a form may only lead to the hub itself)
        assert status == 200 and "Location" not in headers and "form-action 'self'" in headers["Content-Security-Policy"], status
        target = urlparse(html.unescape(re.search(r'id="link-go" href="([^"]+)"', text).group(1)))
        conn = http.client.HTTPConnection(target.hostname, target.port, timeout=10)
        conn.request("GET", target.path + "?" + target.query)
        resp = conn.getresponse()
        resp.read()
        back = urlparse(resp.headers["Location"])
        conn.close()
        return client.get(back.path + "?" + back.query)

    def test_linking_single_sign_on_to_a_password_account(self):
        self.start()
        # the hub's own account first, as the owner did; then a single sign-on, which makes a second account
        self.web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
        self.web.post("/login", {"username": "will", "password": "a long password"})
        me = self.hub.db.user_by_name("will")["id"]
        other = Client(self.port)
        self.through_provider(other)
        second = self.hub.db.user_by_name("will-2")
        self.assertEqual((second["oidc_sub"], second["is_admin"]), ("sub-will", 0))
        # the password account offers to link, and linking takes the unused second account out
        text = self.web.get("/")[1]
        self.assertIn('id="link-oidc"', text)
        self.assertIn("Link Authentik", text)
        status, text, _h = self.link(self.web)
        self.assertEqual(status, 200)
        self.assertIn("Single sign-on now signs in to this account (will).", text)
        self.assertEqual(self.hub.db.user(me)["oidc_sub"], "sub-will")
        self.assertIsNone(self.hub.db.user_by_name("will-2"))
        self.assertNotIn('id="link-oidc"', self.web.get("/")[1])
        # from now on the provider signs in to the first account, still a manager, password still good
        fresh = Client(self.port)
        self.through_provider(fresh)
        self.assertIn('action="/people/add"', fresh.get("/")[1])
        self.assertEqual(len(self.hub.db.people()), 1)
        again = Client(self.port)
        self.assertEqual(again.post("/login", {"username": "will", "password": "a long password"})[0], 303)
        text = "\n".join(self.log)
        self.assertIn("people: a person linked single sign-on to their account", text)
        self.assertIn("people: an unused account made by single sign-on was removed for a link", text)

    def test_linking_refusals(self):
        self.start()
        self.web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
        self.web.post("/login", {"username": "will", "password": "a long password"})
        me = self.hub.db.user_by_name("will")["id"]
        # the second account has a device: it isn't taken out, and nothing is linked
        other = Client(self.port)
        self.through_provider(other)
        second = self.hub.db.user_by_name("will-2")["id"]
        _s, text, _h = other.post("/devices/add", {"csrf": other.csrf()})
        Client(self.port).api("/api/v1/enrol", {"code": re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), "name": "Theirs", "model": "K", "version": "1"})
        status, text, _h = self.link(self.web)
        self.assertEqual(status, 409)
        self.assertIn("already belongs to the account &quot;will-2&quot;", text)
        self.assertIsNone(self.hub.db.user(me)["oidc_sub"])
        self.assertIsNotNone(self.hub.db.user(second))
        # the link has to come back to the account that asked: signed out meanwhile, nothing happens
        status, text, _h = self.web.post("/account/link-oidc", {"csrf": self.web.csrf()})
        target = urlparse(html.unescape(re.search(r'id="link-go" href="([^"]+)"', text).group(1)))
        conn = http.client.HTTPConnection(target.hostname, target.port, timeout=10)
        conn.request("GET", target.path + "?" + target.query)
        resp = conn.getresponse()
        resp.read()
        back = urlparse(resp.headers["Location"])
        conn.close()
        stranger = Client(self.port)
        status, text, _h = stranger.get(back.path + "?" + back.query)
        self.assertEqual(status, 403)
        self.assertIsNone(stranger.cookie)
        self.assertIsNone(self.hub.db.user(me)["oidc_sub"])
        # no form token, no link; an account that has single sign-on isn't offered it
        self.assertEqual(self.web.post("/account/link-oidc", {})[0], 403)
        self.assertNotIn('id="link-oidc"', other.get("/")[1])
        self.assertEqual(other.post("/account/link-oidc", {"csrf": other.csrf()})[2]["Location"], "/")

    def test_the_providers_reason_is_passed_on(self):
        # a wrong client secret: the provider says so with a code, and the hub says what to check
        self.start(HUB_OIDC_CLIENT_SECRET="not-the-secret")
        self.provider.token_error = "invalid_client"
        status, text, _h = self.through_provider(self.web)
        self.assertEqual(status, 400)
        self.assertIn("the provider&#x27;s token address answered 400 (invalid_client)", text)
        self.assertIn("check HUB_OIDC_CLIENT_ID and HUB_OIDC_CLIENT_SECRET", text)
        self.assertIn("oidc: a sign-in didn't complete: the provider's token address answered 400 (invalid_client)", "\n".join(self.log))
        self.assertNotIn("not-the-secret", "\n".join(self.log))
        # only a plain code is passed on, never the provider's free text
        self.provider.token_error = "<b>Bad Things</b>"
        self.provider.token_text = "secret details"
        status, text, _h = self.through_provider(self.web)
        self.assertIn("the provider&#x27;s token address answered 400.", text)
        self.assertNotIn("Bad Things", text)
        self.assertNotIn("secret details", text)
        self.provider.token_error = "invalid_grant"
        self.assertIn("ending /oidc/callback", self.through_provider(self.web)[1])

    def test_provider_down(self):
        self.start()
        self.provider.close()
        self.provider = Provider()  # (another port: the hub's issuer now answers nothing)
        status, text, _h = self.web.get("/login/oidc")
        self.assertEqual(status, 502)
        self.assertIn("Single sign-on isn&#x27;t working", text)


class Storage(unittest.TestCase):
    def test_private_database_and_live_journal(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "data", "hub.sqlite3")
            for reopening in (False, True):
                if reopening:
                    os.chmod(path, 0o644)
                db = Database(path)
                try:
                    self.assertEqual(os.stat(os.path.dirname(path)).st_mode & 0o077, 0)
                    for suffix in ("", "-wal", "-shm"):
                        self.assertEqual(os.stat(path + suffix).st_mode & 0o777, 0o600)
                finally:
                    db.close()

    def test_database_survives_a_restart(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "sub", "hub.sqlite3")
            db = Database(path)
            uid = db.add_user("will", pw_hash="x", is_admin=True)
            did = db.add_device(uid, "gzh_token", "Kindle", "Kindle 4", "1")
            db.close()
            db = Database(path)
            self.assertEqual(db.device_by_token("gzh_token")["id"], did)
            self.assertEqual(oct(os.stat(path).st_mode & 0o777), "0o600")
            db.run("DELETE FROM users WHERE id = ?", (uid,))
            self.assertIsNone(db.device(did))  # (a person's devices go with them)
            db.close()


class DictionarySite:
    """GZreader's site as far as the dictionary goes (docs/dictionary): index.json and the zip, served on 127.0.0.1."""

    def __init__(self, body=b"PK fake dictionary zip", version="oewn-2025-abc"):
        self.files, self.asked = {}, []
        self.put(body, version)
        site = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                site.asked.append(self.path)
                data = site.files.get(self.path)
                self.send_response(200 if data is not None else 404)
                self.send_header("Content-Length", str(len(data or b"")))
                self.end_headers()
                self.wfile.write(data or b"")

            def log_message(self, *a):
                pass
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = "http://127.0.0.1:%d/dictionary" % self.server.server_address[1]

    def put(self, body, version, listed=None):
        self.body = body
        info = listed or {"version": version, "size": len(body), "sha256": hashlib.sha256(body).hexdigest(), "file": "gzreader-dictionary.zip"}
        self.files = {"/dictionary/index.json": json.dumps(info).encode(), "/dictionary/gzreader-dictionary.zip": body}

    def stop(self):
        self.server.shutdown()
        self.server.server_close()


class DictionaryForKindles(HubCase):
    """GZreader's English dictionary for the hub's Kindles (gzhub/dictionary.py): fetched from the site once, checked,
    kept, served as the site serves it."""

    def setUp(self):
        self.site = DictionarySite()
        self.env = {"HUB_DICTIONARY_SITE": self.site.url}
        super().setUp()
        self.make_admin()
        _s, joined = self.enrol()
        self.token = joined["token"]
        self.now = 1000000.0
        self.hub.dictionary.clock = lambda: self.now

    def tearDown(self):
        super().tearDown()
        self.site.stop()

    def get(self, name, token=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=30)
        headers = {"Authorization": "Bearer " + token} if token else {}
        conn.request("GET", "/api/v1/dictionary/" + name, headers=headers)
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        return resp.status, data, resp.headers

    def test_served_as_the_site_serves_it(self):
        status, data, _h = self.get("index.json", self.token)
        listed = json.loads(data)
        self.assertEqual(status, 200)
        self.assertEqual(listed, {"version": "oewn-2025-abc", "size": len(self.site.body), "sha256": hashlib.sha256(self.site.body).hexdigest(),
                                  "file": "gzreader-dictionary.zip"})
        status, data, headers = self.get("gzreader-dictionary.zip", self.token)
        self.assertEqual((status, data, headers["Content-Type"]), (200, self.site.body, "application/zip"))
        kept = os.path.join(self.tmp.name, "dictionary", "oewn-2025-abc.zip")
        with open(kept, "rb") as fh:
            self.assertEqual(fh.read(), self.site.body)
        self.assertTrue(any("kept for the Kindles" in line for line in self.log))
        # (kept: the next Kindle's from the hub's copy, the site not asked again for it)
        zips = self.site.asked.count("/dictionary/gzreader-dictionary.zip")
        self.assertEqual(self.get("gzreader-dictionary.zip", self.token)[1], self.site.body)
        self.assertEqual(self.site.asked.count("/dictionary/gzreader-dictionary.zip"), zips)

    def test_only_to_its_own_kindles(self):
        self.assertEqual(self.get("index.json")[0], 401)
        self.assertEqual(self.get("gzreader-dictionary.zip", "not-a-token")[0], 401)
        self.assertEqual(self.get("../hub.sqlite3", self.token)[0], 404)

    def test_what_isnt_the_one_listed_isnt_kept(self):
        self.site.put(b"PK the real one", "oewn-2025-abc")
        self.site.files["/dictionary/gzreader-dictionary.zip"] = b"PK not the one"
        self.assertEqual(self.get("gzreader-dictionary.zip", self.token)[0], 503)
        self.assertFalse(os.path.exists(os.path.join(self.tmp.name, "dictionary", "oewn-2025-abc.zip")))
        self.assertTrue(any("isn't the one its list names" in line for line in self.log))
        # (a list that isn't one: none given)
        self.hub.dictionary.listed = None
        self.site.put(b"PK x", "x", listed={"version": "../../x", "size": 4, "sha256": "0" * 64, "file": "evil.zip"})
        self.now += 7 * 3600
        self.assertEqual(self.get("index.json", self.token)[0], 503)

    def test_the_site_away_its_copy_served_and_a_new_one_taken(self):
        self.assertEqual(self.get("gzreader-dictionary.zip", self.token)[0], 200)
        self.site.stop()
        self.now += 7 * 3600
        self.hub.dictionary.listed = None
        status, data, _h = self.get("index.json", self.token)
        self.assertEqual((status, json.loads(data)["version"]), (200, "oewn-2025-abc"))
        self.assertEqual(self.get("gzreader-dictionary.zip", self.token)[1], self.site.body)
        # a new edition on the site: taken once the list is asked for again, the old one taken away
        self.site = DictionarySite(b"PK the 2026 edition", "oewn-2026-def")
        self.hub.dictionary.site = self.site.url
        self.now += 7 * 3600
        self.assertEqual(json.loads(self.get("index.json", self.token)[1])["version"], "oewn-2026-def")
        self.assertEqual(self.get("gzreader-dictionary.zip", self.token)[1], b"PK the 2026 edition")
        self.assertEqual(sorted(os.listdir(os.path.join(self.tmp.name, "dictionary"))), ["kept.json", "oewn-2026-def.zip"])

    def test_list_asked_again_only_every_few_hours(self):
        self.get("index.json", self.token)
        self.get("index.json", self.token)
        self.now += 3600
        self.get("index.json", self.token)
        self.assertEqual(self.site.asked.count("/dictionary/index.json"), 1)
        self.now += 6 * 3600
        self.get("index.json", self.token)
        self.assertEqual(self.site.asked.count("/dictionary/index.json"), 2)


class DictionaryUnits(unittest.TestCase):
    def test_parse_list(self):
        from gzhub import dictionary
        good = {"version": "oewn-2025-908d550855", "size": 8787976, "sha256": "a" * 64, "file": "gzreader-dictionary.zip"}
        self.assertEqual(dictionary.parse_list(good), good)
        for bad in ({**good, "file": "x.zip"}, {**good, "size": 0}, {**good, "size": True}, {**good, "size": 41 * 1024 * 1024},
                    {**good, "sha256": "A" * 64}, {**good, "version": "../x"}, [], None):
            self.assertIsNone(dictionary.parse_list(bad))

    def test_no_site_none_given(self):
        from gzhub import dictionary
        with tempfile.TemporaryDirectory() as tmp:
            d = dictionary.Dictionary(tmp, "")
            self.assertIsNone(d.index())
            self.assertIsNone(d.file())
        self.assertEqual(Config({}).dictionary_site, "https://9retirement6irk.github.io/GZreader/dictionary")
        self.assertEqual(Config({"HUB_DICTIONARY_SITE": ""}).dictionary_site, "")

    def test_https_only(self):
        from gzhub import dictionary
        with tempfile.TemporaryDirectory() as tmp:
            d = dictionary.Dictionary(tmp, "http://example.com/dictionary")
            with self.assertRaises(OSError):
                d._fetch("http://example.com/dictionary/index.json", 100)


def linked_pdf():
    """Two pages, with a GoTo link from the cover to page two."""
    data = bytearray(b"%PDF-1.4\n")
    offsets = []
    for obj in (b"/Type /Catalog /Pages 2 0 R",
                b"/Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 300 400]",
                b"/Type /Page /Parent 2 0 R /Resources <<>> /Annots [5 0 R]",
                b"/Type /Page /Parent 2 0 R /Resources <<>>",
                b"/Type /Annot /Subtype /Link /Rect [20 30 60 70] /A << /S /GoTo /D [4 0 R /Fit] >>"):
        offsets.append(len(data))
        data.extend(b"%d 0 obj\n<< %s >>\nendobj\n" % (len(offsets), obj))
    start = len(data)
    data.extend(b"xref\n0 6\n0000000000 65535 f \n")
    for offset in offsets:
        data.extend(b"%010d 00000 n \n" % offset)
    data.extend(b"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n%d\n" % start + b"%%EOF\n")
    return bytes(data)


HAS_POPPLER = shutil.which("pdfinfo") and shutil.which("pdftoppm")


class Papers(HubCase):
    """The hub's paper packs (gzhub/pictures.py): what a manager's Papers page asks for, and what devices are served.
    (These are about the site's packs and your own: GZreader's own papers are taken out first. BuiltinPapers has them.)"""

    def setUp(self):
        super().setUp()
        self.make_admin()
        _s, joined = self.enrol()
        self.token = joined["token"]
        library = self.hub.papers
        library.what = dict(library.what, builtin=False)
        for pack in library.packs():
            if pack["origin"] == "gzreader-builtin":
                library.remove_pack(pack["id"])

    def call(self, path, body=None, client=None, csrf=None, raw=None, ctype="application/json"):
        client = client or self.web
        if body is None and raw is None:
            status, text, _h = client.get(path)
        else:
            headers = {"Content-Type": ctype, "X-CSRF-Token": client.csrf() if csrf is None else csrf}
            status, text, _h = client.request("POST", path, body=raw if raw is not None else body, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def index(self, token=None):
        status, text, _h = Client(self.port).request("GET", "/api/v1/papers/index.json", headers={"Authorization": "Bearer " + (token or self.token)})
        return status, (json.loads(text) if text.startswith("{") else text)

    def fetch(self, path, headers=None, cookie=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        headers = dict(headers or {})
        if cookie:
            headers["Cookie"] = "gzhub_session=" + cookie
        conn.request("GET", path, headers=headers)
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        return resp.status, data, resp.headers

    @staticmethod
    def png(width, height, shade=0x20):
        import struct
        import zlib

        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
        rows = b"".join(b"\x00" + bytes([shade]) * width for _ in range(height))
        return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")

    def test_paper_tags(self):
        made = self.call("/papers/pack/add", {"name": "Sketches"})[1]["made"]
        pic = self.call("/papers/upload?pack=%d&file=rose.png" % made, raw=self.png(90, 100))[1]["made"]
        rev = self.index()[1]["rev"]
        p = {"pack": made, "tags": "#coloring, art, #coloring   birds/été"}
        self.assertEqual(self.call("/papers/pack/tags", p, csrf="old")[0], 403)
        self.assertEqual(self.call("/wallpapers/pack/tags", p)[0], 404)
        for bad in ("#", "a b c d e f g h i", "z" * 161, "foo#bad", ["bad"], {}, False):
            self.assertEqual(self.call("/papers/tags", {"picture": pic, "tags": bad})[0], 400)
        self.assertEqual(self.call("/papers/tags", {"picture": pic})[0], 400)
        self.assertEqual(self.index()[1]["rev"], rev)
        status, page = self.call("/papers/pack/tags", p)
        self.assertEqual((status, page["packs"][-1]["tags"]), (200, "coloring art birds/été"))
        self.assertNotIn("tags", page["packs"][-1]["items"][0])
        self.assertEqual(self.call("/papers/tags", {"picture": pic, "tags": ""})[0], 200)
        index = self.index()[1]
        self.assertGreater(index["rev"], rev)
        self.assertEqual(index["packs"][-1]["tags"], "coloring art birds/été")
        self.assertEqual(index["packs"][-1]["items"][0]["tags"], "")
        dest = self.call("/papers/pack/add", {"name": "Garden"})[1]["made"]
        self.assertEqual(self.call("/papers/move", {"picture": pic, "pack": dest})[0], 200)
        self.assertEqual(self.index()[1]["packs"][-1]["items"][0]["tags"], "")
        self.assertEqual(self.call("/papers/tags", {"picture": pic, "tags": None})[0], 200)
        self.assertNotIn("tags", self.index()[1]["packs"][-1]["items"][0])
        self.assertEqual(self.call("/papers/pack/tags", {"pack": made, "tags": None})[0], 200)
        self.assertNotIn("tags", self.index()[1]["packs"][-2])

    def test_book_upload_checks(self):
        from gzhub import pictures
        pid = self.call("/papers/pack/add", {"name": "Books"})[1]["made"]
        url = "/papers/book?pack=%d&file=week.pdf" % pid
        pdf = linked_pdf()
        self.assertEqual(self.call(url, raw=pdf, csrf="expired")[0], 403)
        self.assertEqual(self.call(url, raw=self.png(10, 10))[0], 400)
        self.assertEqual(self.call(url, raw=pdf[:-10])[0], 400)
        self.assertEqual(self.call(url, raw=b"%PDF-1.5\nbroken\n%%EOF")[0], 400)
        self.assertEqual(self.call(url.replace("/book", "/upload"), raw=pdf)[0], 400)
        with unittest.mock.patch.object(pictures, "MAX_BOOK", len(pdf) - 1):
            self.assertEqual(self.call(url, raw=pdf)[0], 413)
        self.assertEqual(self.hub.papers.items(pid), [])

    @unittest.skipUnless(HAS_POPPLER, "PDF covers need poppler-utils")
    def test_book_and_cover(self):
        from gzhub import packfile
        pid = self.call("/papers/pack/add", {"name": "Books"})[1]["made"]
        pdf = linked_pdf()
        status, state = self.call("/papers/book?pack=%d&file=my_week.pdf" % pid, raw=pdf, ctype="application/pdf")
        self.assertEqual(status, 200)
        item = self.index()[1]["packs"][-1]["items"][0]
        self.assertEqual((item["type"], item["name"], item["h"]), ("pdf", "My week", 240))
        self.assertAlmostEqual(item["w"], 180, delta=1)
        portal = state["packs"][-1]["items"][0]
        self.assertTrue(portal["book"] and not portal["builtin"])
        self.assertEqual(portal["file"], item["tile"] + ".png")
        url = "/api/v1/papers/files/" + item["id"] + ".pdf"
        authz = {"Authorization": "Bearer " + self.token}
        status, data, headers = self.fetch(url, authz)
        self.assertEqual((status, data, headers["Content-Type"]), (200, pdf, "application/pdf"))
        self.assertEqual(self.fetch(url[:-3] + "png", authz)[0], 404)
        self.assertEqual(self.fetch(url.replace("papers", "wallpapers"), authz)[0], 404)
        self.assertNotEqual(self.fetch(url)[0], 200)
        self.assertTrue(self.fetch("/api/v1/papers/files/" + portal["file"], authz)[1].startswith(b"\x89PNG"))
        self.hub.papers.set_owner(pid, self.hub.db.add_user("sam"))
        self.assertEqual(self.fetch(url, authz)[0], 404)
        self.assertEqual(self.fetch("/api/v1/papers/files/" + portal["file"], authz)[0], 404)
        self.hub.papers.set_owner(pid, None)
        self.assertEqual(self.call("/papers/pack/tags", {"pack": pid, "tags": "books"})[0], 200)
        self.assertEqual(self.call("/papers/tags", {"picture": portal["id"], "tags": "#coloring #garden"})[0], 200)
        with tempfile.TemporaryFile() as handle:
            packfile.export(self.hub, handle, "papers", pid)
            self.hub.papers.remove_pack(pid)
            self.assertEqual(self.fetch(url, authz)[0], 404)
            handle.seek(0)
            self.assertEqual(packfile.load(self.hub, handle)["items"], 1)
            self.assertEqual(self.fetch(url, authz)[1], pdf)
            restored = self.index()[1]["packs"][-1]
            self.assertEqual((restored["tags"], restored["items"][0]["tags"]), ("books", "coloring garden"))

    def test_sub_packs_of_papers(self):
        """Paper packs have sub-packs too (the same code as the stickers'): devices read them; a page moved into one."""
        made = self.call("/papers/pack/add", {"name": "Mine"})[1]["made"]
        for n in range(2):
            self.assertEqual(self.call("/papers/upload?pack=%d&file=p%d.png" % (made, n), raw=self.png(30, 40, 0x20 + n), ctype="image/png")[0], 200)
        lines = self.call("/papers/group/add", {"pack": made, "name": "Lines"})[1]["made_group"]
        pack = [p for p in self.call("/papers/data")[1]["packs"] if p["id"] == made][0]
        first, second = [item["id"] for item in pack["items"]]
        self.assertEqual(self.call("/papers/move", {"picture": second, "pack": made, "group": lines})[0], 200)
        dev = [p for p in self.index()[1]["packs"] if p["name"] == "Mine"][0]
        self.assertEqual((dev["groups"], [item.get("group") for item in dev["items"]]), (["Lines"], [None, "Lines"]))
        # a grid pack's page moved into it, at the front of the sub-pack
        grids = self.call("/papers/data")[1]["packs"][0]
        self.call("/papers/move", {"picture": grids["items"][0]["id"], "pack": made, "group": lines, "before": second})
        pack = [p for p in self.call("/papers/data")[1]["packs"] if p["id"] == made][0]
        self.assertEqual([(item["id"], item["group"]) for item in pack["items"]], [(first, None), (grids["items"][0]["id"], lines), (second, lines)])
        # the wallpapers' sub-packs aren't the papers'
        self.assertEqual(self.call("/wallpapers/move", {"picture": first, "pack": made, "group": lines})[0], 400)
        self.assertEqual(self.call("/papers/group/rename", {"group": lines, "name": "Ruled"})[0], 200)
        self.assertEqual(self.call("/papers/group/remove", {"group": lines})[0], 200)
        self.assertEqual({item.get("group") for item in [p for p in self.index()[1]["packs"] if p["name"] == "Mine"][0]["items"]}, {None})

    def test_sub_packs_inside_sub_packs(self):
        """A sub-pack can hold sub-packs (3 deep at most): devices read them as "Lines › Wide", each after the one it's in;
        moved, with what's inside it, but never into itself; removed, its pages and sub-packs stay where it was."""
        made = self.call("/papers/pack/add", {"name": "Nested"})[1]["made"]
        for n in range(3):
            self.call("/papers/upload?pack=%d&file=n%d.png" % (made, n), raw=self.png(30, 40, 0x40 + n), ctype="image/png")
        add = lambda name, parent=None: self.call("/papers/group/add", {"pack": made, "name": name, "parent": parent})
        lines = add("Lines")[1]["made_group"]
        dots = add("Dots")[1]["made_group"]
        wide = add("Wide", lines)[1]["made_group"]
        narrow = add("Narrow", lines)[1]["made_group"]
        tiny = add("Tiny", narrow)[1]["made_group"]
        status, out = add("Too deep", tiny)
        self.assertEqual((status, out.get("why")), (400, "Sub-packs go 3 deep at most."))
        self.assertEqual(add("Wide", dots)[1].get("why"), "This pack has a sub-pack called “Wide” already.")
        pack = [p for p in self.call("/papers/data")[1]["packs"] if p["id"] == made][0]
        self.assertEqual([(g["name"], g["parent"], g["depth"]) for g in pack["groups"]],
                         [("Lines", None, 1), ("Wide", lines, 2), ("Narrow", lines, 2), ("Tiny", narrow, 3), ("Dots", None, 1)])
        a, b, c = [item["id"] for item in pack["items"]]
        self.call("/papers/move", {"picture": a, "pack": made, "group": wide})
        self.call("/papers/move", {"picture": b, "pack": made, "group": tiny})
        dev = [p for p in self.index()[1]["packs"] if p["name"] == "Nested"][0]
        self.assertEqual(dev["groups"], ["Lines", "Lines › Wide", "Lines › Narrow", "Lines › Narrow › Tiny", "Dots"])
        self.assertEqual({item["name"]: item.get("group") for item in dev["items"]},
                         {"N0": "Lines › Wide", "N1": "Lines › Narrow › Tiny", "N2": None})
        # moved: Narrow (with Tiny) into Dots, before nothing; not into itself or Tiny; not too deep
        self.assertEqual(self.call("/papers/group/move", {"group": narrow, "parent": tiny})[1].get("why"), "A sub-pack can't go inside itself.")
        self.assertEqual(self.call("/papers/group/move", {"group": lines, "parent": dots})[1].get("why"),
                         "Sub-packs go 3 deep at most: that would make them deeper.")
        self.assertEqual(self.call("/papers/group/move", {"group": narrow, "parent": dots})[0], 200)
        self.assertEqual(self.call("/papers/group/move", {"group": dots, "parent": None, "before": lines})[0], 200)
        dev = [p for p in self.index()[1]["packs"] if p["name"] == "Nested"][0]
        self.assertEqual(dev["groups"], ["Dots", "Dots › Narrow", "Dots › Narrow › Tiny", "Lines", "Lines › Wide"])
        # removed: Narrow's sub-pack and pages stay in Dots
        self.call("/papers/move", {"picture": c, "pack": made, "group": narrow})
        self.assertEqual(self.call("/papers/group/remove", {"group": narrow})[0], 200)
        dev = [p for p in self.index()[1]["packs"] if p["name"] == "Nested"][0]
        self.assertEqual(dev["groups"], ["Dots", "Dots › Tiny", "Lines", "Lines › Wide"])
        self.assertEqual({item["name"]: item.get("group") for item in dev["items"]}, {"N0": "Lines › Wide", "N1": "Dots › Tiny", "N2": "Dots"})
        # a long name kept to the 60 bytes a Kindle keeps, the same in the list and on the page's item
        long_one = add("Ä" * 40, wide)[1]["made_group"]
        self.call("/papers/move", {"picture": a, "pack": made, "group": long_one})
        dev = [p for p in self.index()[1]["packs"] if p["name"] == "Nested"][0]
        longest = [g for g in dev["groups"] if g.startswith("Lines › Wide › ")][0]
        self.assertTrue(len(longest.encode("utf-8")) <= 60 and longest in dev["groups"])
        self.assertEqual([item.get("group") for item in dev["items"] if item["name"] == "N0"], [longest])

    def test_gzreaders_own_packs_come_first_and_devices_read_them(self):
        from gzhub import pictures
        status, index = self.index()
        self.assertEqual(status, 200)
        self.assertEqual([(pack["slug"], pack["name"], len(pack["items"])) for pack in index["packs"]],
                         [("music", "Music", 7), ("games", "Games", 6)])
        self.assertEqual(index["version"], 1)
        self.assertGreater(index["rev"], 0)
        # (Music starts with GZreader's own music page: a Kindle draws it, so no file and no tile for it)
        music_page = index["packs"][0]["items"][0]
        self.assertEqual((music_page["name"], music_page["type"], music_page["ref"]), ("Music", "builtin", "music"))
        self.assertNotIn("tile", music_page)
        first = index["packs"][0]["items"][1]
        self.assertEqual((first["name"], first["type"], first["w"], first["h"]), ("Guitar tab", "png", 1113, 1440))
        # the same packs GZreader's site has, file for file, tiles too (a Kindle moving to a hub downloads nothing again)
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "docs", "papers", "index.json")) as handle:
            site = json.load(handle)
        self.assertEqual([[(item["id"], item.get("tile")) for item in pack["items"] if item["type"] != "builtin"] for pack in index["packs"]],
                         [[(item["id"], item["tile"]) for item in pack["items"] if item["type"] != "builtin"] for pack in site["packs"]])
        self.assertEqual([[item["id"] for item in pack["items"]] for pack in index["packs"]], [[item["id"] for item in pack["items"]] for pack in site["packs"]])
        # the hub image's copy is the site's
        here = os.path.dirname(os.path.abspath(__file__))
        with open(os.path.join(here, "..", "gzhub", "paper_packs", "index.json")) as handle:
            self.assertEqual(json.load(handle), site)
        self.assertEqual(sorted(os.listdir(os.path.join(here, "..", "gzhub", "paper_packs", "files"))),
                         sorted(os.listdir(os.path.join(here, "..", "..", "docs", "papers", "files"))))
        # a page and its tile: the files whose SHA-256 their ids start
        for name in (first["id"], first["tile"]):
            status, data, headers = self.fetch("/api/v1/papers/files/%s.png" % name, {"Authorization": "Bearer " + self.token})
            self.assertEqual((status, headers["Content-Type"]), (200, "image/png"))
            self.assertEqual(hashlib.sha256(data).hexdigest()[:16], name)
        # only for the hub's devices; nothing but <16 hex>.png is looked up; a sticker isn't a paper
        self.assertEqual(self.fetch("/api/v1/papers/index.json")[0], 401)
        self.assertEqual(self.fetch("/api/v1/papers/files/%s.png" % first["id"], {"Authorization": "Bearer gzh_nope"})[0], 401)
        for odd in ("../../hub.sqlite3", first["id"] + ".svg", first["id"].upper() + ".png", first["id"], "0" * 16 + ".png"):
            self.assertEqual(self.fetch("/api/v1/papers/files/" + odd, {"Authorization": "Bearer " + self.token})[0], 404, odd)
        # each check-in says which version of the library the hub has, beside the stickers'
        _s, answer = Client(self.port).api("/api/v1/checkin", {"version": "1"}, self.token)
        self.assertEqual(answer["papers"], {"rev": index["rev"]})
        self.assertIn("stickers", answer)
        # a hub started again doesn't put the packs in a second time, or back after they were removed
        state = self.call("/papers/data")[1]
        self.call("/papers/pack/remove", {"pack": state["packs"][0]["id"]})
        again = pictures.Library(self.hub.db, "papers")
        self.assertEqual([pack["slug"] for pack in again.index()["packs"]], ["games"])
        # … and the stickers are as they were
        self.assertEqual(len(self.hub.stickers.index()["packs"]), 3)

    def test_the_page_is_the_managers(self):
        status, text, headers = self.web.get("/papers")
        self.assertEqual(status, 200)
        self.assertIn('<script src="/static/pictures.js">', text)
        self.assertIn('id="pictures"', text)
        self.assertIn('data-kind="papers"', text)
        # (one Notes tab at the top for stickers and paper; Paper is its sub-tab here)
        self.assertIn('<a class="tab on" href="/sleep-and-wallpaper" title="Customization">', text)
        self.assertNotIn('class="tab" href="/papers"', text)
        self.assertRegex(text, r'<a class="subtab on" href="/papers" aria-current="page">.*Paper</a>')
        self.assertIn('<a class="subtab" href="/stickers">', text)
        policy = headers["Content-Security-Policy"]
        self.assertIn("script-src 'self'", policy)
        self.assertIn("img-src 'self'", policy)
        status, text, headers = self.web.get("/static/pictures.js")
        self.assertEqual((status, headers["Content-Type"]), (200, "text/javascript; charset=utf-8"))
        self.assertNotIn("innerHTML", text)
        status, state = self.call("/papers/data")
        self.assertEqual([(pack["name"], pack["own"], len(pack["items"])) for pack in state["packs"]],
                         [("Music", True, 7), ("Games", True, 6)])
        self.assertEqual(state["missing"], [])
        self.assertEqual(state["limits"], {"packs": 40, "items": 60, "bytes": 700 * 1024, "side": 1440, "book": 24 * 1024 * 1024})
        # a picture for the page (a page's tile): only with the manager's session
        name = state["packs"][0]["items"][0]["file"]
        status, data, headers = self.fetch("/papers/file/" + name, cookie=self.web.cookie)
        self.assertEqual((status, headers["Content-Type"], headers["X-Content-Type-Options"]), (200, "image/png", "nosniff"))
        self.assertEqual(data[16:24], b"\x00\x00\x00\xc8\x00\x00\x00\xc8")  # (200 x 200)
        self.assertEqual(self.fetch("/papers/file/" + name)[0], 303)  # (signed out: to the sign-in page)
        # the old address of a person's daily paper still goes where it went
        self.assertEqual(self.web.get("/paper")[0], 303)
        # someone who isn't a manager: the page of their own packs (none yet), not the household's (PersonalPacks has more)
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        maya = Client(self.port)
        maya.post("/login", {"username": "maya", "password": "another long one"})
        status, text, _h = maya.get("/papers")
        self.assertEqual(status, 200)
        self.assertIn('data-manager=""', text)
        self.assertIn("Your own paper packs", text)
        self.assertNotIn('href="/dailypaper"', text)
        self.assertIn('class="tab" href="/sleep-and-wallpaper" title="Customization"', maya.get("/games")[1])
        mine = maya.get("/papers/data")[1]
        self.assertEqual((json.loads(mine)["packs"], json.loads(mine)["missing"]), ([], []))
        self.assertEqual(self.call("/papers/pack/rename", {"pack": state["packs"][0]["id"], "name": "Mine"}, client=maya)[0], 400)
        self.assertEqual(self.call("/papers/restore", {}, client=maya)[0], 404)
        # a change needs the page's token
        self.assertEqual(self.call("/papers/pack/add", {"name": "Mine"}, csrf="wrong")[0], 403)

    def test_a_pack_of_your_own_backgrounds(self):
        before = self.index()[1]["rev"]
        status, state = self.call("/papers/pack/add", {"name": "Our family"})
        self.assertEqual(status, 200)
        pack = state["made"]
        self.assertEqual((state["packs"][-1]["name"], state["packs"][-1]["slug"], state["packs"][-1]["own"]), ("Our family", "our-family", False))
        page = self.png(1113, 1440)
        status, state = self.call("/papers/upload?pack=%d&file=beach_day.png" % pack, raw=page, ctype="application/octet-stream")
        self.assertEqual(status, 200)
        made = state["made"]
        item = state["packs"][-1]["items"][0]
        self.assertEqual((item["name"], item["file"]), ("Beach day", hashlib.sha256(page).hexdigest()[:16] + ".png"))
        # its tile, made by the page: shown on the page and listed for devices
        tile = self.png(200, 200, 0x80)
        status, state = self.call("/papers/tile?picture=%d" % made, raw=tile, ctype="application/octet-stream")
        self.assertEqual(status, 200)
        self.assertEqual(state["packs"][-1]["items"][0]["file"], hashlib.sha256(tile).hexdigest()[:16] + ".png")
        index = self.index()[1]
        mine = index["packs"][-1]
        self.assertEqual((mine["slug"], mine["items"]), ("our-family", [{"id": hashlib.sha256(page).hexdigest()[:16], "name": "Beach day", "type": "png",
                                                                      "w": 1113, "h": 1440, "tile": hashlib.sha256(tile).hexdigest()[:16]}]))
        self.assertGreater(index["rev"], before)
        for name, want in ((mine["items"][0]["id"], page), (mine["items"][0]["tile"], tile)):
            self.assertEqual(self.fetch("/api/v1/papers/files/%s.png" % name, {"Authorization": "Bearer " + self.token})[1], want)
        # what isn't a page isn't kept: not a PNG, too wide, too big, a tile that's too big a picture, no such pack
        for raw, why in ((b"<svg xmlns='http://www.w3.org/2000/svg'/>", "isn't a PNG"), (b"\xff\xd8\xff\xe0JFIF", "isn't a PNG"),
                         (self.png(1441, 10), "1440 pixels"), (self.png(1113, 1440)[:60], "can't be read")):
            status, answer = self.call("/papers/upload?pack=%d&file=x.png" % pack, raw=raw, ctype="application/octet-stream")
            self.assertEqual((status, answer["error"]), (400, "refused"), why)
            self.assertIn(why, answer["why"])
        status, answer = self.call("/papers/upload?pack=%d&file=x.png" % pack, raw=self.png(8, 8) + b"\x00" * (701 * 1024), ctype="application/octet-stream")
        self.assertEqual((status, answer["why"]), (400, "A page can be 700 kB at most."))
        status, answer = self.call("/papers/upload?pack=%d&file=x.png" % pack, raw=b"\x00" * (1024 * 1024 + 10), ctype="application/octet-stream")
        self.assertEqual((status, answer["why"]), (413, "A page can be 700 kB at most."))
        self.assertEqual(self.call("/papers/tile?picture=%d" % made, raw=self.png(500, 500), ctype="application/octet-stream")[0], 400)
        self.assertEqual(self.call("/papers/upload?pack=999&file=x.png", raw=page, ctype="application/octet-stream")[0], 400)
        self.assertEqual(len(self.call("/papers/data")[1]["packs"][-1]["items"]), 1)
        # a second page; order, rename, move, remove
        other = self.png(1113, 1440, 0x60)
        state = self.call("/papers/upload?pack=%d&name=Hills&file=h.png" % pack, raw=other, ctype="application/octet-stream")[1]
        ids = [one["id"] for one in state["packs"][-1]["items"]]
        state = self.call("/papers/order", {"pack": pack, "pictures": ids[::-1]})[1]
        self.assertEqual([one["name"] for one in state["packs"][-1]["items"]], ["Hills", "Beach day"])
        self.assertEqual(self.call("/papers/order", {"pack": pack, "pictures": ids[:1]})[0], 400)
        state = self.call("/papers/rename", {"picture": ids[0], "name": "  The   beach "})[1]
        self.assertEqual(state["packs"][-1]["items"][1]["name"], "The beach")
        first_pack = state["packs"][0]["id"]
        state = self.call("/papers/move", {"picture": ids[1], "pack": first_pack})[1]
        self.assertEqual((state["packs"][0]["items"][-1]["name"], len(state["packs"][-1]["items"])), ("Hills", 1))
        state = self.call("/papers/remove", {"picture": ids[1]})[1]
        self.assertEqual(len(state["packs"][0]["items"]), 7)
        state = self.call("/papers/pack/rename", {"pack": pack, "name": "Family"})[1]
        self.assertEqual((state["packs"][-1]["name"], state["packs"][-1]["slug"]), ("Family", "our-family"))
        order = [one["id"] for one in state["packs"]]
        state = self.call("/papers/pack/order", {"packs": order[-1:] + order[:-1]})[1]
        self.assertEqual(state["packs"][0]["name"], "Family")
        # one of GZreader's removed: listed as missing, put back as it comes
        state = self.call("/papers/pack/remove", {"pack": first_pack})[1]
        self.assertEqual(state["missing"], ["Music"])
        state = self.call("/papers/restore", {})[1]
        self.assertEqual((state["missing"], state["packs"][-1]["name"], len(state["packs"][-1]["items"])), ([], "Music", 7))
        # the hub's log has no file names
        self.assertNotIn("beach", "\n".join(self.hub.log_lines()) if hasattr(self.hub, "log_lines") else "")


class Ornaments(HubCase):
    """The hub's ornament packs (the owner, 2026-12-01): the papers' library for the bookshelves' ornaments, GZreader's own
    packs first, each ornament a grey PNG with its colour picture as its tile and its height, season and key kept."""

    call, fetch, png = Papers.call, Papers.fetch, staticmethod(Papers.png)

    def setUp(self):
        super().setUp()
        self.make_admin()
        _s, joined = self.enrol()
        self.token = joined["token"]

    def index(self):
        status, text, _h = Client(self.port).request("GET", "/api/v1/ornaments/index.json", headers={"Authorization": "Bearer " + self.token})
        return status, json.loads(text)

    def test_gzreaders_own_packs_come_first_and_devices_read_them(self):
        status, index = self.index()
        self.assertEqual(status, 200)
        self.assertEqual([(pack["slug"], pack["name"], len(pack["items"])) for pack in index["packs"]],
                         [("plants", "Plants", 3), ("clocks-and-lights", "Clocks and lights", 4), ("vases", "Vases and jugs", 3),
                          ("curios", "Curios", 7), ("seasonal", "Seasonal", 2)])
        curios = index["packs"][3]
        self.assertEqual((curios["groups"], [item["group"] for item in curios["items"]]), (["Figures", "Seaside"], ["Figures"] * 4 + ["Seaside"] * 3))
        tree = index["packs"][4]["items"][1]
        self.assertEqual((tree["name"], tree["tall"], tree["season"], tree["when"], tree["key"]),
                         ("Christmas tree", 0.95, [11, 20, 1, 6], "20 November to 6 January", "ornament-photo-christmas-tree.png"))
        self.assertNotIn("season", index["packs"][0]["items"][0])
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "docs", "ornaments", "index.json")) as handle:
            site = json.load(handle)
        self.assertEqual([[(item["id"], item["tile"], item.get("tall"), item["key"]) for item in pack["items"]] for pack in index["packs"]],
                         [[(item["id"], item["tile"], item.get("tall"), item["key"]) for item in pack["items"]] for pack in site["packs"]])
        here = os.path.dirname(os.path.abspath(__file__))
        with open(os.path.join(here, "..", "gzhub", "ornament_packs", "index.json")) as handle:
            self.assertEqual(json.load(handle), site)
        # the grey picture and its colour one, named by what's in them; for the hub's devices only
        for name in (tree["id"], tree["tile"]):
            status, data, headers = self.fetch("/api/v1/ornaments/files/%s.png" % name, {"Authorization": "Bearer " + self.token})
            self.assertEqual((status, headers["Content-Type"], hashlib.sha256(data).hexdigest()[:16]), (200, "image/png", name))
        self.assertEqual(self.fetch("/api/v1/ornaments/index.json")[0], 401)
        _s, answer = Client(self.port).api("/api/v1/checkin", {"version": "1"}, self.token)
        self.assertEqual(answer["ornaments"], {"rev": index["rev"]})

    def test_managed_as_the_stickers_are(self):
        status, text, _h = self.web.get("/ornaments")
        self.assertEqual(status, 200)
        self.assertIn('data-kind="ornaments"', text)
        self.assertIn('data-format="ornament"', text)
        self.assertIn('class="subtab on" href="/ornaments"', text)
        self.assertIn('href="/wallpapers"', text)
        state = self.call("/ornaments/data")[1]
        self.assertEqual(len(state["packs"]), 5)
        made = self.call("/ornaments/pack/add", {"name": "Our things"})[1]["made"]
        status, out = self.call("/ornaments/upload?pack=%d&file=teapot.png" % made, raw=self.png(120, 200), ctype="image/png")
        self.assertEqual(status, 200)
        picture = out["made"]
        self.call("/ornaments/tile?picture=%d" % picture, raw=self.png(120, 200, 0x80), ctype="image/png")
        self.call("/ornaments/rename", {"picture": picture, "name": "Teapot"})
        _s, index = self.index()
        ours = [pack for pack in index["packs"] if pack["name"] == "Our things"][0]
        self.assertEqual([(item["name"], item["w"], item["h"], "tile" in item, "tall" in item) for item in ours["items"]], [("Teapot", 120, 200, True, False)])
        # moved into Curios' Figures: its extras (none) go with it; GZreader's keep theirs when moved
        curios = [pack for pack in self.call("/ornaments/data")[1]["packs"] if pack["slug"] == "curios"][0]
        figures = curios["groups"][0]["id"]
        self.assertEqual(self.call("/ornaments/move", {"picture": picture, "pack": curios["id"], "group": figures})[0], 200)
        tree = [pack for pack in self.call("/ornaments/data")[1]["packs"] if pack["slug"] == "seasonal"][0]["items"][1]["id"]
        self.assertEqual(self.call("/ornaments/move", {"picture": tree, "pack": made})[0], 200)
        _s, index = self.index()
        ours = [pack for pack in index["packs"] if pack["name"] == "Our things"][0]
        self.assertEqual((ours["items"][0]["name"], ours["items"][0]["season"]), ("Christmas tree", [11, 20, 1, 6]))
        self.assertIn("Teapot", [item["name"] for item in [p for p in index["packs"] if p["slug"] == "curios"][0]["items"]])
        # an ornament too big, or not a PNG, isn't kept
        self.assertEqual(self.call("/ornaments/upload?pack=%d&file=big.png" % made, raw=self.png(1100, 40), ctype="image/png")[1]["why"],
                         "An ornament can be 1024 pixels a side at most.")
        self.assertEqual(self.call("/ornaments/upload?pack=%d&file=x.jpg" % made, raw=b"\xff\xd8\xff" + b"0" * 100, ctype="image/jpeg")[0], 400)
        # removed and put back: GZreader's own packs as they come
        seasonal = [pack for pack in self.call("/ornaments/data")[1]["packs"] if pack["slug"] == "seasonal"][0]["id"]
        self.call("/ornaments/pack/remove", {"pack": seasonal})
        self.assertIn("Seasonal", self.call("/ornaments/data")[1]["missing"])
        self.call("/ornaments/restore", {})
        _s, index = self.index()
        self.assertEqual([len(p["items"]) for p in index["packs"] if p["slug"] == "seasonal"], [2])

    def test_seasons_changed_and_new_ones_with_dates(self):
        """An ornament's season (the owner, 2026-12-20: "Allow changing the date for seasonal ornaments in the hub and
        enable adding new seasonal ornaments with dates"): changed on the page, or all year; new ones uploaded with
        one; its words made from the dates; the Kindles read it from the index."""
        def item(slug, n, index=None):
            index = index or self.index()[1]
            return [pack for pack in index["packs"] if pack["slug"] == slug][0]["items"][n]
        state = self.call("/ornaments/data")[1]
        tree = [pack for pack in state["packs"] if pack["slug"] == "seasonal"][0]["items"][1]
        plant = [pack for pack in state["packs"] if pack["slug"] == "plants"][0]["items"][0]
        # the page shows each one's season and its words (none: all year)
        self.assertEqual((tree["name"], tree["season"], tree["when"]), ("Christmas tree", [11, 20, 1, 6], "20 November to 6 January"))
        self.assertNotIn("season", plant)
        rev = self.index()[1]["rev"]
        # the tree from 1 December to Twelfth Night: its height and key stay; the Kindles see a new rev
        status, out = self.call("/ornaments/season", {"picture": tree["id"], "season": [12, 1, 1, 6]})
        self.assertEqual(status, 200)
        self.assertEqual([it for p in out["packs"] for it in p["items"] if it["id"] == tree["id"]][0]["when"], "1 December to 6 January")
        index = self.index()[1]
        self.assertEqual([(it["season"], it["when"], it["tall"], it["key"]) for it in [item("seasonal", 1, index)]],
                         [([12, 1, 1, 6], "1 December to 6 January", 0.95, "ornament-photo-christmas-tree.png")])
        self.assertGreater(index["rev"], rev)
        # a plant for the spring, then all year again
        self.call("/ornaments/season", {"picture": plant["id"], "season": [3, 1, 5, 31]})
        self.assertEqual((item("plants", 0)["season"], item("plants", 0)["when"]), ([3, 1, 5, 31], "March to May"))
        self.assertEqual(self.call("/ornaments/season", {"picture": plant["id"], "season": None})[0], 200)
        self.assertFalse({"season", "when"} & set(item("plants", 0)))
        self.assertEqual(self.call("/ornaments/season", {"picture": plant["id"], "season": [12, 25, 12, 25]})[0], 200)
        self.assertEqual(item("plants", 0)["when"], "25 December")
        # what isn't a season; and the papers have none
        for bad in ([2, 30, 3, 1], [4, 31, 5, 1], [13, 1, 1, 1], [1, 1, 1], ["12", 1, 1, 6], [12, 0, 1, 6], "winter", [True, 1, 1, 1]):
            status, said = self.call("/ornaments/season", {"picture": tree["id"], "season": bad})
            self.assertEqual((status, said["why"]), (400, "That isn't a season: a day it starts and a day it ends."), bad)
        self.assertEqual(self.call("/ornaments/season", {"picture": 999999, "season": None})[1]["why"], "That ornament is gone.")
        page = self.call("/papers/data")[1]["packs"][0]["items"][0]
        self.assertEqual(self.call("/papers/season", {"picture": page["id"], "season": [1, 1, 1, 2]})[1]["why"], "Only ornaments have seasons.")
        # a new seasonal ornament: uploaded with its dates (29 February is a day)
        made = self.call("/ornaments/pack/add", {"name": "Our seasons"})[1]["made"]
        status, out = self.call("/ornaments/upload?pack=%d&file=lantern.png&season=12-14-12-22" % made, raw=self.png(120, 200), ctype="image/png")
        self.assertEqual(status, 200)
        self.assertEqual([(it["name"], it["season"], it["when"]) for p in out["packs"] if p["id"] == made for it in p["items"]],
                         [("Lantern", [12, 14, 12, 22], "14 December to 22 December")])
        self.assertEqual(self.call("/ornaments/upload?pack=%d&file=leap.png&season=2-29-2-29" % made, raw=self.png(60, 80), ctype="image/png")[0], 200)
        ours = [pack for pack in self.index()[1]["packs"] if pack["name"] == "Our seasons"][0]["items"]
        self.assertEqual([(it["season"], it["when"]) for it in ours], [([12, 14, 12, 22], "14 December to 22 December"), ([2, 29, 2, 29], "29 February")])
        self.assertEqual(self.call("/ornaments/upload?pack=%d&file=x.png&season=2-30-3-1" % made, raw=self.png(60, 80), ctype="image/png")[0], 400)
        self.assertEqual(self.call("/ornaments/upload?pack=%d&file=x.png&season=spring" % made, raw=self.png(60, 80), ctype="image/png")[0], 400)
        self.assertEqual(len(ours), 2)
        # (the page's token is needed, as for any change)
        self.assertEqual(self.call("/ornaments/season", {"picture": tree["id"], "season": None}, csrf="wrong")[0], 403)


class Wallpapers(Papers):
    """The hub's wallpaper packs: the same library as the papers', for JPEG and PNG pictures (gzhub/pictures.py)."""

    JPEG = (b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
            b"\xff\xc0\x00\x11\x08\x05\xa8\x04\x30\x03\x01\x22\x00\x02\x11\x01\x03\x11\x01" + b"\x00" * 64 + b"\xff\xd9")  # (a header saying 1072 x 1448)

    def test_gzreaders_own_packs_come_first_and_devices_read_them(self):
        status, text, _h = Client(self.port).request("GET", "/api/v1/wallpapers/index.json", headers={"Authorization": "Bearer " + self.token})
        index = json.loads(text)
        self.assertEqual([(pack["slug"], pack["name"], len(pack["items"])) for pack in index["packs"]], [("desk", "Desk", 5), ("paper-cloth", "Paper and cloth", 5)])
        first = index["packs"][0]["items"][0]
        self.assertEqual((first["name"], first["type"], first["w"], first["h"]), ("Light oak", "jpg", 900, 1200))
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "docs", "wallpapers", "index.json")) as handle:
            site = json.load(handle)
        self.assertEqual([[(item["id"], item["tile"]) for item in pack["items"]] for pack in index["packs"]],
                         [[(item["id"], item["tile"]) for item in pack["items"]] for pack in site["packs"]])
        status, data, headers = self.fetch("/api/v1/wallpapers/files/%s.jpg" % first["id"], {"Authorization": "Bearer " + self.token})
        self.assertEqual((status, headers["Content-Type"], hashlib.sha256(data).hexdigest()[:16]), (200, "image/jpeg", first["id"]))
        status, data, headers = self.fetch("/api/v1/wallpapers/files/%s.png" % first["tile"], {"Authorization": "Bearer " + self.token})
        self.assertEqual((status, headers["Content-Type"]), (200, "image/png"))
        # a wallpaper isn't a paper, nor a paper a wallpaper
        self.assertEqual(self.fetch("/api/v1/papers/files/%s.jpg" % first["id"], {"Authorization": "Bearer " + self.token})[0], 404)
        paper = self.index()[1]["packs"][0]["items"][0]["id"]
        self.assertEqual(self.fetch("/api/v1/wallpapers/files/%s.png" % paper, {"Authorization": "Bearer " + self.token})[0], 404)
        self.assertEqual(self.fetch("/api/v1/wallpapers/index.json")[0], 401)
        _s, answer = Client(self.port).api("/api/v1/checkin", {"version": "1"}, self.token)
        self.assertEqual(answer["wallpapers"], {"rev": index["rev"]})

    def test_the_page_is_the_managers(self):
        status, text, headers = self.web.get("/wallpapers")
        self.assertEqual(status, 200)
        self.assertIn('data-kind="wallpapers"', text)
        self.assertIn('data-format="jpeg"', text)
        self.assertIn('data-fit="1072x1448"', text)
        self.assertIn('<a class="tab on" href="/sleep-and-wallpaper" title="Customization">', text)  # (a sub-tab of Customization)
        self.assertRegex(text, r'<a class="subtab on" href="/wallpapers" aria-current="page">.*Wallpapers</a>')
        self.assertIn("img-src 'self'", headers["Content-Security-Policy"])
        state = self.call("/wallpapers/data")[1]
        self.assertEqual([(pack["name"], len(pack["items"])) for pack in state["packs"]], [("Desk", 5), ("Paper and cloth", 5)])
        self.assertEqual(state["limits"]["bytes"], 1000 * 1024)
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        maya = Client(self.port)
        maya.post("/login", {"username": "maya", "password": "another long one"})
        self.assertIn("Your own wallpaper packs", maya.get("/wallpapers")[1])  # (a member's: their own packs only)
        self.assertEqual(json.loads(maya.get("/wallpapers/data")[1])["packs"], [])

    def test_a_pack_of_your_own_backgrounds(self):
        pack = self.call("/wallpapers/pack/add", {"name": "Holidays"})[1]["made"]
        status, state = self.call("/wallpapers/upload?pack=%d&file=lake.jpg" % pack, raw=self.JPEG, ctype="application/octet-stream")
        self.assertEqual(status, 200)
        self.assertEqual(state["packs"][-1]["items"][0]["name"], "Lake")
        _s, text, _h = Client(self.port).request("GET", "/api/v1/wallpapers/index.json", headers={"Authorization": "Bearer " + self.token})
        item = json.loads(text)["packs"][-1]["items"][0]
        self.assertEqual((item["type"], item["w"], item["h"], item["id"]), ("jpg", 1072, 1448, hashlib.sha256(self.JPEG).hexdigest()[:16]))
        self.assertEqual(self.fetch("/api/v1/wallpapers/files/%s.jpg" % item["id"], {"Authorization": "Bearer " + self.token})[1], self.JPEG)
        # a PNG too; not an SVG, not a JPEG without a size; a JPEG isn't a paper
        self.assertEqual(self.call("/wallpapers/upload?pack=%d&file=p.png" % pack, raw=self.png(600, 800), ctype="application/octet-stream")[0], 200)
        for raw, why in ((b"<svg xmlns='http://www.w3.org/2000/svg'/>", "isn't a JPEG or PNG"), (b"\xff\xd8\xff\xe0\x00\x02", "can't be read"),
                         (self.png(4097, 8), "4096 pixels")):
            status, answer = self.call("/wallpapers/upload?pack=%d&file=x" % pack, raw=raw, ctype="application/octet-stream")
            self.assertEqual(status, 400, why)
            self.assertIn(why, answer["why"])
        papers = self.call("/papers/data")[1]["packs"][0]["id"]
        status, answer = self.call("/papers/upload?pack=%d&file=lake.jpg" % papers, raw=self.JPEG, ctype="application/octet-stream")
        self.assertEqual((status, answer["why"]), (400, "That isn't a PNG picture."))
        # a paper pack's id isn't a wallpaper pack's
        self.assertEqual(self.call("/wallpapers/upload?pack=%d&file=lake.jpg" % papers, raw=self.JPEG, ctype="application/octet-stream")[0], 400)


class BuiltinPapers(HubCase):
    """GZreader's own papers as the hub's first paper packs (Paper, Planners, Health, Money): the hub arranges them, a Kindle draws them."""

    def setUp(self):
        super().setUp()
        self.make_admin()
        _s, joined = self.enrol()
        self.token = joined["token"]

    def call(self, path, body=None):
        if body is None:
            status, text, _h = self.web.get(path)
        else:
            status, text, _h = self.web.request("POST", path, body=body, headers={"Content-Type": "application/json", "X-CSRF-Token": self.web.csrf()})
        return status, (json.loads(text) if text.startswith("{") else text)

    def index(self):
        _s, text, _h = Client(self.port).request("GET", "/api/v1/papers/index.json", headers={"Authorization": "Bearer " + self.token})
        return json.loads(text)

    def test_gzreaders_own_papers_come_first_as_packs_with_sub_packs(self):
        index = self.index()
        head = [(p["slug"], p["name"], len(p["items"])) for p in index["packs"][:4]]
        self.assertEqual(head, [("gzreader-paper", "Paper", 43), ("gzreader-planners", "Planners", 18), ("gzreader-health", "Health", 21), ("gzreader-money", "Money", 10)])
        self.assertEqual(index["packs"][4]["slug"], "music")  # (the site's packs after them)
        paper = index["packs"][0]
        self.assertEqual(paper["groups"], ["Lines", "Grids and dots", "Layouts", "Goals", "Reviews", "Lists"])
        graph = [item for item in paper["items"] if item["ref"] == "graph"][0]
        self.assertEqual((graph["name"], graph["type"], graph["w"], graph["h"], graph["group"]), ("Graph", "builtin", 1113, 1440, "Grids and dots"))
        self.assertNotIn("tile", graph)  # (nothing for a Kindle to download: it draws the page)
        self.assertEqual(graph["id"], hashlib.sha256(b"builtin:graph").hexdigest()[:16])
        self.assertTrue(any(item["ref"].startswith("tpl:") for item in index["packs"][1]["items"]))  # (the planner pages the Kindle draws, dated)
        self.assertEqual(index["packs"][1]["groups"], ["Day", "Week", "Month", "Books"])
        # the planner books (notes of many linked pages) are in Planners' Books, marked so on the page
        books = [item for item in index["packs"][1]["items"] if item["ref"].startswith("planner:")]
        self.assertEqual(([item["name"] for item in books][:2], {item["group"] for item in books}), (["Year planner", "Daily planner book"], {"Books"}))
        self.assertEqual([i["name"] for i in self.call("/papers/data")[1]["packs"][1]["items"] if i["book"]][:1], ["Year planner"])
        # Music is in GZreader's Music pack now, not Paper's Layouts (the owner, 2026-12-01)
        music_pack = [p for p in index["packs"] if p["slug"] == "music"][0]
        self.assertEqual((music_pack["items"][0]["ref"], music_pack["items"][0]["name"]), ("music", "Music"))
        self.assertNotIn("music", [item["ref"] for item in index["packs"][0]["items"]])
        # a Kindle can't fetch one as a picture (the hub keeps only its name); the page shows its tile
        status, _d, _h = Client(self.port).request("GET", "/api/v1/papers/files/%s.png" % graph["id"], headers={"Authorization": "Bearer " + self.token})
        self.assertEqual(status, 404)
        state = self.call("/papers/data")[1]
        item = [i for i in state["packs"][0]["items"] if i["name"] == "Graph"][0]
        self.assertTrue(item["builtin"] and state["packs"][0]["own"])
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        conn.request("GET", "/papers/file/" + item["file"], headers={"Cookie": "gzhub_session=" + self.web.cookie})
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        self.assertEqual((resp.status, resp.headers["Content-Type"], data[:8]), (200, "image/png", b"\x89PNG\r\n\x1a\n"))

    def test_arranged_at_the_hub(self):
        state = self.call("/papers/data")[1]
        paper, health = state["packs"][0], state["packs"][2]
        graph = [i for i in paper["items"] if i["name"] == "Graph"][0]
        # renamed, moved to another pack (Health, no sub-pack), left out (removed)
        self.assertEqual(self.call("/papers/rename", {"picture": graph["id"], "name": "Squares"})[0], 200)
        mine = self.call("/papers/pack/add", {"name": "Mine"})[1]["made"]
        self.assertEqual(self.call("/papers/move", {"picture": graph["id"], "pack": mine})[0], 200)
        legal = [i for i in paper["items"] if i["name"] == "Legal pad"][0]
        self.assertEqual(self.call("/papers/remove", {"picture": legal["id"]})[0], 200)
        index = self.index()
        packs = {p["name"]: p for p in index["packs"]}
        self.assertEqual([(i["ref"], i["name"]) for i in packs["Mine"]["items"]], [("graph", "Squares")])
        self.assertNotIn("legal", [i["ref"] for i in packs["Paper"]["items"]])
        self.assertEqual(len(packs["Paper"]["items"]), 41)
        # Health removed, then put back as it comes with GZreader
        self.call("/papers/pack/remove", {"pack": health["id"]})
        state = self.call("/papers/data")[1]
        self.assertIn("Health", state["missing"])
        self.call("/papers/restore", {})
        packs = {p["name"]: p for p in self.index()["packs"]}
        self.assertEqual((len(packs["Health"]["items"]), packs["Health"]["groups"][0]), (21, "Habits"))
        self.assertNotIn("legal", [i["ref"] for i in packs["Paper"]["items"]])  # (Paper wasn't missing: left as arranged)

    def test_a_page_left_out_is_put_back(self):
        state = self.call("/papers/data")[1]
        paper, planners = state["packs"][0], state["packs"][1]
        self.assertEqual((paper["left_out"], planners["left_out"]), ([], []))
        graph = [i for i in paper["items"] if i["name"] == "Graph"][0]
        year = [i for i in planners["items"] if i["name"] == "Year planner"][0]
        self.call("/papers/remove", {"picture": graph["id"]})
        self.call("/papers/remove", {"picture": year["id"]})
        # its sub-pack taken away too: put back makes it again
        lines = [g for g in paper["groups"] if g["name"] == "Grids and dots"][0]
        self.call("/papers/group/remove", {"group": lines["id"]})
        state = self.call("/papers/data")[1]
        self.assertEqual([(i["ref"], i["name"], i["group"]) for i in state["packs"][0]["left_out"]], [("graph", "Graph", "Grids and dots")])
        self.assertEqual([(i["ref"], i["book"]) for i in state["packs"][1]["left_out"]], [("planner:year", True)])
        status, state = self.call("/papers/put-back", {"pack": paper["id"], "ref": "graph"})
        self.assertEqual(status, 200)
        packs = {p["name"]: p for p in self.index()["packs"]}
        self.assertEqual([i["group"] for i in packs["Paper"]["items"] if i["ref"] == "graph"], ["Grids and dots"])
        self.assertIn("Grids and dots", packs["Paper"]["groups"])
        self.assertEqual(state["packs"][0]["left_out"], [])
        # a page that's in a pack (any) isn't offered, and can't be put back twice
        self.assertEqual(self.call("/papers/put-back", {"pack": paper["id"], "ref": "graph"})[1]["why"], "That page is in a pack already.")
        dots = [i for i in state["packs"][0]["items"] if i["name"] == "Dotted"][0]
        mine = self.call("/papers/pack/add", {"name": "Mine"})[1]["made"]
        self.call("/papers/move", {"picture": dots["id"], "pack": mine})
        self.assertEqual(self.call("/papers/data")[1]["packs"][0]["left_out"], [])
        self.assertEqual(self.call("/papers/put-back", {"pack": planners["id"], "ref": "planner:year"})[0], 200)
        self.assertEqual(self.call("/papers/put-back", {"pack": paper["id"], "ref": "nope"})[0], 400)

    def test_pages_gzreader_gains_reach_a_hub_once(self):
        from gzhub import pictures
        db, library = self.hub.db, self.hub.papers
        # (a hub that knew GZreader's pages before the planner books were among them)
        books = [i for i in library.items(library.packs()[1]["id"]) if i["type"] == "builtin" and bytes(i["ref"]).startswith(b"planner:")]
        for item in books:
            library.remove_picture(item["id"])
        known = [ref for ref in library.here_refs()]
        library.set_meta("builtin_known", json.dumps(sorted(known)))
        again = pictures.Library(db, "papers")
        planners = [p for p in again.state()["packs"] if p["slug"] == "gzreader-planners"][0]
        self.assertEqual(len([i for i in planners["items"] if i["book"]]), 6)
        self.assertEqual(planners["left_out"], [])
        # once: taken out again, they stay out (Put back offers them)
        for item in [i for i in planners["items"] if i["book"]]:
            again.remove_picture(item["id"])
        third = pictures.Library(db, "papers")
        planners = [p for p in third.state()["packs"] if p["slug"] == "gzreader-planners"][0]
        self.assertEqual((len([i for i in planners["items"] if i["book"]]), len(planners["left_out"])), (0, 6))

    def test_a_hub_from_before_gets_them_once_first(self):
        from gzhub import pictures
        db, library = self.hub.db, self.hub.papers
        for pack in library.packs():
            if pack["origin"] == "gzreader-builtin":
                library.remove_pack(pack["id"])
        db.run("DELETE FROM meta WHERE key = 'papers_builtin_seeded'")
        again = pictures.Library(db, "papers")
        self.assertEqual([p["slug"] for p in again.packs()][:5], ["gzreader-paper", "gzreader-planners", "gzreader-health", "gzreader-money", "music"])
        # once: removed again, they stay removed (Put GZreader's packs back offers them)
        for pack in again.packs()[:4]:
            again.remove_pack(pack["id"])
        third = pictures.Library(db, "papers")
        self.assertEqual(third.packs()[0]["slug"], "music")
        self.assertEqual(third.state()["missing"][:4], ["Paper", "Planners", "Health", "Money"])
        # the wallpapers have none
        self.assertFalse(any(p["origin"] == "gzreader-builtin" for p in self.hub.wallpapers.packs()))

    def test_the_list_is_gzreaders(self):
        """hub/gzhub/builtin_papers names only pages GZreader has (each once), with a tile each."""
        here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "gzhub", "builtin_papers")
        with open(os.path.join(here, "index.json")) as handle:
            listed = json.load(handle)
        refs = [item["ref"] for pack in listed["packs"] for item in pack["items"]]
        self.assertEqual(len(refs), len(set(refs)))
        for pack in listed["packs"]:
            for item in pack["items"]:
                self.assertIn(item["group"], pack["groups"])
                self.assertTrue(os.path.isfile(os.path.join(here, "tiles", item["tile"] + ".png")))


class Stickers(HubCase):
    """The hub's sticker library (gzhub/stickers.py): what a manager's Stickers page asks for, and what devices are served."""

    SVG = b'<svg xmlns="http://www.w3.org/2000/svg" width="200" height="50"><rect width="200" height="50" fill="#123456"/></svg>'

    def setUp(self):
        super().setUp()
        self.make_admin()
        _s, joined = self.enrol()
        self.token = joined["token"]

    def call(self, path, body=None, client=None, csrf=None, raw=None, ctype="application/json"):
        client = client or self.web
        if body is None and raw is None:
            status, text, _h = client.get(path)
        else:
            headers = {"Content-Type": ctype, "X-CSRF-Token": client.csrf() if csrf is None else csrf}
            status, text, _h = client.request("POST", path, body=raw if raw is not None else body, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def index(self, token=None):
        status, text, _h = Client(self.port).request("GET", "/api/v1/stickers/index.json", headers={"Authorization": "Bearer " + (token or self.token)})
        return status, (json.loads(text) if text.startswith("{") else text)

    def fetch(self, path, headers=None, cookie=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        headers = dict(headers or {})
        if cookie:
            headers["Cookie"] = "gzhub_session=" + cookie
        conn.request("GET", path, headers=headers)
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        return resp.status, data, resp.headers

    @staticmethod
    def png(width, height):
        import struct
        import zlib

        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
        rows = b"".join(b"\x00" + b"\x10\x20\x30\xff" * width for _ in range(height))
        return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")

    def test_sub_packs(self):
        """A pack's sub-packs: made, named, ordered, removed; stickers put in one, moved to another pack's; what devices read."""
        _s, made = self.call("/stickers/pack/add", {"name": "Garden"})
        garden = made["made"]
        ids = []
        for n in range(4):
            svg = self.SVG.replace(b"#123456", b"#12345%d" % n)
            status, _st = self.call("/stickers/upload?pack=%d&file=s%d.svg" % (garden, n), raw=svg, ctype="image/svg+xml")
            self.assertEqual(status, 200)
        state = self.call("/stickers/data")[1]
        pack = [p for p in state["packs"] if p["id"] == garden][0]
        ids = [item["id"] for item in pack["items"]]
        self.assertEqual((pack["groups"], {item["group"] for item in pack["items"]}), ([], {None}))
        # two sub-packs; a name twice (any case), an empty one, refused
        status, made = self.call("/stickers/group/add", {"pack": garden, "name": "Flowers"})
        flowers = made["made_group"]
        trees = self.call("/stickers/group/add", {"pack": garden, "name": "Trees"})[1]["made_group"]
        self.assertEqual(self.call("/stickers/group/add", {"pack": garden, "name": "flowers"})[1]["why"], "This pack has a sub-pack called “Flowers” already.")
        self.assertEqual(self.call("/stickers/group/add", {"pack": garden, "name": "  "})[1]["why"], "Give the sub-pack a name.")
        self.assertEqual(self.call("/stickers/group/add", {"pack": 9999, "name": "X"})[0], 400)
        # stickers put in them: s1 and s3 in Trees (s3 first), s2 in Flowers; s0 in none
        self.assertEqual(self.call("/stickers/move", {"sticker": ids[1], "pack": garden, "group": trees})[0], 200)
        self.call("/stickers/move", {"sticker": ids[3], "pack": garden, "group": trees, "before": ids[1]})
        self.call("/stickers/move", {"sticker": ids[2], "pack": garden, "group": flowers})
        pack = [p for p in self.call("/stickers/data")[1]["packs"] if p["id"] == garden][0]
        self.assertEqual([(item["id"], item["group"]) for item in pack["items"]],
                         [(ids[0], None), (ids[3], trees), (ids[1], trees), (ids[2], flowers)])
        # devices: the sub-packs' names, in order, and each sticker's
        index = self.index()[1]
        dev = [p for p in index["packs"] if p["name"] == "Garden"][0]
        self.assertEqual(dev["groups"], ["Flowers", "Trees"])
        self.assertEqual([item.get("group") for item in dev["items"]], [None, "Trees", "Trees", "Flowers"])
        self.assertNotIn("groups", index["packs"][0])  # (a pack without sub-packs reads as before)
        # ordered and renamed
        rev = index["rev"]
        self.assertEqual(self.call("/stickers/group/order", {"pack": garden, "groups": [trees, flowers]})[0], 200)
        self.assertEqual(self.call("/stickers/group/order", {"pack": garden, "groups": [trees]})[1]["why"], "The sub-packs changed meanwhile. Look again.")
        self.assertEqual(self.call("/stickers/group/rename", {"group": trees, "name": "Big trees"})[0], 200)
        self.assertEqual(self.call("/stickers/group/rename", {"group": trees, "name": "FLOWERS"})[0], 400)
        index = self.index()[1]
        self.assertEqual([p for p in index["packs"] if p["name"] == "Garden"][0]["groups"], ["Big trees", "Flowers"])
        self.assertGreater(index["rev"], rev)  # (each check-in's answer tells the Kindles)
        # a sub-pack of another pack isn't this one's
        other = self.call("/stickers/pack/add", {"name": "Sea"})[1]["made"]
        fish = self.call("/stickers/group/add", {"pack": other, "name": "Fish"})[1]["made_group"]
        self.assertEqual(self.call("/stickers/move", {"sticker": ids[0], "pack": garden, "group": fish})[1]["why"], "That sub-pack is gone.")
        # moved to another pack's sub-pack: it leaves Garden and its sub-pack
        self.assertEqual(self.call("/stickers/move", {"sticker": ids[2], "pack": other, "group": fish})[0], 200)
        state = self.call("/stickers/data")[1]
        sea = [p for p in state["packs"] if p["id"] == other][0]
        self.assertEqual([(item["id"], item["group"]) for item in sea["items"]], [(ids[2], fish)])
        # moved to another pack in no sub-pack (dropped on its tab, as before)
        # (at the end of the pack's stickers in no sub-pack, which come first)
        self.call("/stickers/move", {"sticker": ids[2], "pack": garden})
        pack = [p for p in self.call("/stickers/data")[1]["packs"] if p["id"] == garden][0]
        self.assertEqual([(item["id"], item["group"]) for item in pack["items"]],
                         [(ids[0], None), (ids[2], None), (ids[3], trees), (ids[1], trees)])
        # removed: its stickers stay, in no sub-pack
        self.assertEqual(self.call("/stickers/group/remove", {"group": trees})[0], 200)
        pack = [p for p in self.call("/stickers/data")[1]["packs"] if p["id"] == garden][0]
        self.assertEqual(([g["name"] for g in pack["groups"]], len(pack["items"]), {item["group"] for item in pack["items"]}), (["Flowers"], 4, {None}))
        self.assertEqual(self.call("/stickers/group/remove", {"group": trees})[0], 400)
        # a pack removed takes its sub-packs; at most 100 in a pack
        self.call("/stickers/pack/remove", {"pack": other})
        self.assertIsNone(self.hub.db.one("SELECT 1 FROM sticker_groups WHERE id = ?", (fish,)))
        for n in range(99):
            self.assertEqual(self.call("/stickers/group/add", {"pack": garden, "name": "G%d" % n})[0], 200)
        self.assertEqual(self.call("/stickers/group/add", {"pack": garden, "name": "One more"})[1]["why"], "That's as many sub-packs as a pack holds (100).")
        # managers only, with the page's token
        self.assertEqual(self.call("/stickers/group/add", {"pack": garden, "name": "Z"}, csrf="wrong")[0], 403)

    def test_gzreaders_own_packs_come_first_and_devices_read_them(self):
        from gzhub import stickers
        status, index = self.index()
        self.assertEqual(status, 200)
        self.assertEqual([(pack["slug"], pack["name"], len(pack["items"])) for pack in index["packs"]],
                         [("whimsy", "Whimsy", 21), ("neon-dream", "Neon dream", 15), ("planner", "Planner", 17)])
        self.assertEqual(index["version"], 1)
        self.assertGreater(index["rev"], 0)
        first = index["packs"][0]["items"][0]
        self.assertEqual((first["name"], first["type"], first["w"], first["h"]), ("Rainbow", "svg", 72, 72))
        self.assertRegex(first["id"], r"^[0-9a-f]{16}$")
        # the same packs GZreader's site has, file for file (a Kindle moving to a hub downloads nothing again)
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "docs", "stickers", "index.json")) as handle:
            site = json.load(handle)
        self.assertEqual([[item["id"] for item in pack["items"]] for pack in index["packs"]], [[item["id"] for item in pack["items"]] for pack in site["packs"]])
        self.assertEqual((index["packs"][0]["tint"], index["packs"][0]["edge"]), (site["packs"][0]["tint"], site["packs"][0]["edge"]))
        # a picture: the file whose SHA-256 its id starts
        status, data, headers = self.fetch("/api/v1/stickers/files/%s.svg" % first["id"], {"Authorization": "Bearer " + self.token})
        self.assertEqual((status, headers["Content-Type"]), (200, "image/svg+xml"))
        self.assertEqual(hashlib.sha256(data).hexdigest()[:16], first["id"])
        self.assertTrue(data.startswith(b"<svg "))
        # only for the hub's devices; nothing but <16 hex>.<svg|png> is looked up
        self.assertEqual(self.fetch("/api/v1/stickers/index.json")[0], 401)
        self.assertEqual(self.fetch("/api/v1/stickers/files/%s.svg" % first["id"], {"Authorization": "Bearer gzh_nope"})[0], 401)
        for odd in ("../../hub.sqlite3", first["id"] + ".png", first["id"].upper() + ".svg", first["id"], "0" * 16 + ".svg"):
            self.assertEqual(self.fetch("/api/v1/stickers/files/" + odd, {"Authorization": "Bearer " + self.token})[0], 404, odd)
        # each check-in says which version of the library the hub has
        _s, answer = Client(self.port).api("/api/v1/checkin", {"version": "1"}, self.token)
        self.assertEqual(answer["stickers"], {"rev": index["rev"]})
        # a hub started again doesn't put the packs in a second time, or back after they were removed
        self.call("/stickers/pack/remove", {"pack": 1})
        again = stickers.Library(self.hub.db)
        self.assertEqual([pack["slug"] for pack in again.index()["packs"]], ["neon-dream", "planner"])

    def test_the_page_is_the_managers(self):
        status, text, headers = self.web.get("/stickers")
        self.assertEqual(status, 200)
        self.assertIn('<script src="/static/stickers.js">', text)
        self.assertIn('id="stickers"', text)
        self.assertIn('<a class="tab on" href="/sleep-and-wallpaper" title="Customization">', text)
        self.assertRegex(text, r'<a class="subtab on" href="/stickers" aria-current="page">.*Stickers</a>')
        self.assertIn('<a class="subtab" href="/papers">', text)
        self.assertEqual(self.web.get("/notes")[0], 303)  # (the Notes tab's own address: to Stickers)
        policy = headers["Content-Security-Policy"]
        self.assertIn("script-src 'self'", policy)
        self.assertIn("img-src 'self'", policy)
        # (every page may show the hub's own pictures now, for its home-screen icons: nobody else's, and no script where there was none)
        other = self.web.get("/games")[2]["Content-Security-Policy"]
        self.assertIn("img-src 'self';", other)
        self.assertNotIn("script-src", other)
        self.assertNotIn("http", other)
        status, text, headers = self.web.get("/static/stickers.js")
        self.assertEqual((status, headers["Content-Type"]), (200, "text/javascript; charset=utf-8"))
        self.assertNotIn("innerHTML", text)
        status, state = self.call("/stickers/data")
        self.assertEqual([(pack["name"], pack["own"], len(pack["items"])) for pack in state["packs"]], [("Whimsy", True, 21), ("Neon dream", True, 15), ("Planner", True, 17)])
        self.assertEqual(state["missing"], [])
        # a picture for the page: only with the manager's session, served as a picture nothing in which can run
        name = state["packs"][0]["items"][0]["file"]
        status, data, headers = self.fetch("/stickers/file/" + name, cookie=self.web.cookie)
        self.assertEqual((status, headers["Content-Type"], headers["X-Content-Type-Options"]), (200, "image/svg+xml", "nosniff"))
        self.assertIn("default-src 'none'", headers["Content-Security-Policy"])
        self.assertNotIn("script-src", headers["Content-Security-Policy"])
        self.assertEqual(self.fetch("/stickers/file/" + name)[0], 303)  # (signed out: to the sign-in page)
        # someone who isn't a manager: the page of their own packs (none yet), not the household's (PersonalPacks has more)
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        maya = Client(self.port)
        maya.post("/login", {"username": "maya", "password": "another long one"})
        status, text, _h = maya.get("/stickers")
        self.assertEqual(status, 200)
        self.assertIn('data-manager=""', text)
        self.assertIn("Your own sticker packs", text)
        self.assertIn('class="tab" href="/sleep-and-wallpaper" title="Customization"', maya.get("/games")[1])
        mine = json.loads(maya.get("/stickers/data")[1])
        self.assertEqual((mine["packs"], mine["missing"], "people" in mine), ([], [], False))
        self.assertEqual(self.call("/stickers/pack/remove", {"pack": state["packs"][0]["id"]}, client=maya)[0], 400)
        self.assertEqual(self.call("/stickers/restore", {}, client=maya)[0], 404)
        self.assertEqual(len(self.call("/stickers/data")[1]["packs"]), 3)
        # a change needs the page's token
        self.assertEqual(self.call("/stickers/pack/add", {"name": "X"}, csrf="wrong")[0], 403)
        self.assertEqual(self.call("/stickers/upload?pack=1&file=a.svg", raw=self.SVG, csrf="wrong", ctype="application/octet-stream")[0], 403)
        self.assertEqual(len(self.call("/stickers/data")[1]["packs"]), 3)

    def test_packs_made_renamed_ordered_removed_put_back(self):
        rev = self.index()[1]["rev"]
        status, state = self.call("/stickers/pack/add", {"name": "  Our\tfamily  "})
        self.assertEqual(status, 200)
        made = state["made"]
        self.assertEqual([(pack["name"], pack["slug"], pack["own"]) for pack in state["packs"]][3], ("Our family", "our-family", False))
        self.assertRegex(state["packs"][3]["tint"], r"^#[0-9A-F]{6}$")
        # a name used twice: another slug (a Kindle keeps packs by it); no name: refused
        self.assertEqual(self.call("/stickers/pack/add", {"name": "Our family"})[1]["packs"][4]["slug"], "our-family-2")
        self.assertEqual(self.call("/stickers/pack/add", {"name": "Whimsy"})[1]["packs"][5]["slug"], "whimsy-2")
        status, answer = self.call("/stickers/pack/add", {"name": "   "})
        self.assertEqual((status, answer["error"]), (400, "refused"))
        self.assertIn("name", answer["why"])
        self.assertEqual(self.call("/stickers/pack/rename", {"pack": made, "name": "Family"})[1]["packs"][3]["name"], "Family")
        self.assertEqual(self.index()[1]["packs"][3]["slug"], "our-family")  # (renamed: still the same pack to a Kindle)
        self.assertEqual(self.call("/stickers/pack/rename", {"pack": 999, "name": "x"})[0], 400)
        # the packs' order: every pack once, or refused
        ids = [pack["id"] for pack in self.call("/stickers/data")[1]["packs"]]
        status, state = self.call("/stickers/pack/order", {"packs": [ids[3]] + ids[:3] + ids[4:]})
        self.assertEqual([pack["name"] for pack in state["packs"]][:4], ["Family", "Whimsy", "Neon dream", "Planner"])
        self.assertEqual([pack["name"] for pack in self.index()[1]["packs"]][:2], ["Family", "Whimsy"])
        for bad in (ids[:3], ids + [ids[0]], [ids[0]] * len(ids), "x", [ids[0], "2"] + ids[2:]):
            self.assertEqual(self.call("/stickers/pack/order", {"packs": bad})[0], 400, bad)
        # removed: its stickers too; GZreader's own can be put back, the others left as they are
        status, state = self.call("/stickers/pack/remove", {"pack": ids[0]})
        self.assertEqual(state["missing"], ["Whimsy"])
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM stickers WHERE pack_id = ?", (ids[0],))["n"], 0)
        self.assertEqual(self.call("/stickers/pack/remove", {"pack": ids[0]})[0], 400)
        status, state = self.call("/stickers/restore", {})
        self.assertEqual(([pack["name"] for pack in state["packs"]][-1], len(state["packs"][-1]["items"]), state["missing"]), ("Whimsy", 21, []))
        self.assertEqual(len(self.call("/stickers/restore", {})[1]["packs"]), len(state["packs"]))  # (nothing missing: nothing added)
        self.assertGreater(self.index()[1]["rev"], rev)
        self.assertEqual(self.call("/stickers/nothing", {})[0], 404)
        # as many packs as a hub keeps, and no more
        from gzhub import stickers
        for n in range(stickers.MAX_PACKS - len(state["packs"])):
            self.assertEqual(self.call("/stickers/pack/add", {"name": "Pack %d" % n})[0], 200)
        status, answer = self.call("/stickers/pack/add", {"name": "One too many"})
        self.assertEqual(status, 400)
        self.assertIn(str(stickers.MAX_PACKS), answer["why"])

    def test_stickers_uploaded_checked_ordered_moved_removed(self):
        from gzhub import stickers
        _s, state = self.call("/stickers/pack/add", {"name": "Ours"})
        ours = state["made"]

        def upload(data, file="pic.svg", pack=ours, name=None):
            path = "/stickers/upload?pack=%s&file=%s" % (pack, file) + ("&name=" + name if name else "")
            return self.call(path, raw=data, ctype="application/octet-stream")

        status, state = upload(self.SVG, "gold_star-2.svg")
        self.assertEqual(status, 200)
        self.assertEqual([item["name"] for item in state["packs"][3]["items"]], ["Gold star 2"])
        status, state = upload(self.png(30, 60), "tall.png", name="Tall+one")
        self.assertEqual([item["name"] for item in state["packs"][3]["items"]], ["Gold star 2", "Tall one"])
        served = self.index()[1]["packs"][3]["items"]
        self.assertEqual([(item["type"], item["w"], item["h"]) for item in served], [("svg", 72, 18), ("png", 36, 72)])
        self.assertEqual(served[0]["id"], hashlib.sha256(self.SVG).hexdigest()[:16])
        status, data, headers = self.fetch("/api/v1/stickers/files/%s.png" % served[1]["id"], {"Authorization": "Bearer " + self.token})
        self.assertEqual((status, headers["Content-Type"], data), (200, "image/png", self.png(30, 60)))
        # what isn't a sticker is refused, with words for the page; nothing of it is kept
        refused = {
            b"just some text": "SVG or PNG",
            b"": "Nothing arrived",
            b"\x89PNG\r\n\x1a\n" + b"\x00" * 60: "PNG can't be read",
            b"<html><body>hello</body></html>": "isn't an SVG",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><script>alert(1)</script></svg>': "scripts",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1" onload="alert(1)"/>': "scripts",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><rect ONCLICK="x()"/></svg>': "scripts",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><foreignObject><p>x</p></foreignObject></svg>': "scripts",
            b'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 1 1"><image xlink:href="https://example.com/a.png"/></svg>': "links",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><a href="javascript:alert(1)"><rect/></a></svg>': "links",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><rect fill="url(https://example.com/x)"/></svg>': "links",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><style>@import url(https://example.com/a.css);</style></svg>': "links",
            b'<?xml version="1.0"?><!DOCTYPE svg [<!ENTITY a "aaaa">]><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1">&a;</svg>': "DOCTYPE",
            b'<svg xmlns="http://www.w3.org/2000/svg"><rect/></svg>': "how big",
            b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><rect>': "can't be read",
            b"<svg " + b"x" * stickers.MAX_SVG + b">": "512 kB",
        }
        for data, words in refused.items():
            status, answer = upload(data)
            self.assertEqual((status, answer.get("error")), (400, "refused"), data[:60])
            self.assertIn(words, answer["why"], data[:60])
        self.assertEqual(upload(self.SVG, pack=999)[0], 400)
        self.assertEqual(upload(self.SVG, pack="x")[0], 400)
        # more than a sticker may be: read and thrown away, and said so (the browser hears the answer)
        status, answer = upload(b"\x89PNG\r\n\x1a\n" + b"0" * (1024 * 1024))
        self.assertEqual((status, answer["error"]), (413, "refused"))
        self.assertIn("too big", answer["why"])
        self.assertEqual(upload(self.SVG, "after.svg", pack=999)[0], 400)  # (the hub is still answering)
        self.assertEqual(len(self.call("/stickers/data")[1]["packs"][3]["items"]), 2)
        # an SVG that uses its own gradients and clip paths (links inside itself) is fine
        inside = (b'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><linearGradient id="g"><stop offset="0%"/></linearGradient></defs>'
                  b'<rect width="10" height="10" fill="url(#g)"/><use xlink:href="#g"/></svg>')
        status, state = upload(inside, "inside.svg")
        self.assertEqual(status, 200)
        items = state["packs"][3]["items"]
        ids = [item["id"] for item in items]
        # the order: every sticker of the pack once
        status, state = self.call("/stickers/order", {"pack": ours, "stickers": [ids[2], ids[0], ids[1]]})
        self.assertEqual([item["name"] for item in state["packs"][3]["items"]], ["Inside", "Gold star 2", "Tall one"])
        self.assertEqual([item["name"] for item in self.index()[1]["packs"][3]["items"]], ["Inside", "Gold star 2", "Tall one"])
        whimsy = state["packs"][0]
        for bad in (ids[:2], ids + [ids[0]], ids[:2] + [whimsy["items"][0]["id"]], None, [str(i) for i in ids]):
            self.assertEqual(self.call("/stickers/order", {"pack": ours, "stickers": bad})[0], 400, bad)
        # renamed, moved to another pack (at its end), removed
        self.assertEqual(self.call("/stickers/rename", {"sticker": ids[0], "name": " Star <b> "})[1]["packs"][3]["items"][1]["name"], "Star <b>")
        self.assertEqual(self.call("/stickers/rename", {"sticker": ids[0], "name": ""})[0], 400)
        status, state = self.call("/stickers/move", {"sticker": ids[0], "pack": whimsy["id"]})
        self.assertEqual((state["packs"][0]["items"][-1]["name"], len(state["packs"][0]["items"]), len(state["packs"][3]["items"])), ("Star <b>", 22, 2))
        self.assertEqual(self.call("/stickers/move", {"sticker": ids[0], "pack": 999})[0], 400)
        status, state = self.call("/stickers/remove", {"sticker": ids[1]})
        self.assertEqual([item["name"] for item in state["packs"][3]["items"]], ["Inside"])
        self.assertEqual(self.call("/stickers/remove", {"sticker": ids[1]})[0], 400)
        self.assertEqual(self.fetch("/api/v1/stickers/files/%s.png" % served[1]["id"], {"Authorization": "Bearer " + self.token})[0], 404)
        # a pack holds so many stickers (1,000; the hub 512 MB of them in all)
        self.assertEqual((stickers.MAX_STICKERS, stickers.MAX_TOTAL), (1000, 512 * 1024 * 1024))
        self.assertEqual(self.call("/stickers/data")[1]["limits"]["stickers"], 1000)
        was = stickers.MAX_STICKERS
        stickers.MAX_STICKERS = 1
        try:
            status, answer = upload(self.SVG)
            self.assertEqual(status, 400)
            self.assertIn("as many stickers", answer["why"])
            self.assertEqual(self.call("/stickers/move", {"sticker": ids[0], "pack": ours})[0], 400)
        finally:
            stickers.MAX_STICKERS = was
        # the log says what was done, never a name
        logged = "\n".join(self.log)
        self.assertIn("stickers: a sticker was added", logged)
        for word in ("gold_star", "Tall", "Ours", "Inside"):
            self.assertNotIn(word, logged)

    def test_what_an_upload_is(self):
        from gzhub import stickers
        self.assertEqual(stickers.inspect(self.SVG), ("svg", 72, 18))
        self.assertEqual(stickers.inspect(b'  \n<svg xmlns="http://www.w3.org/2000/svg" width="10px" height="40px"/>'), ("svg", 18, 72))
        self.assertEqual(stickers.inspect(b'<svg xmlns="http://www.w3.org/2000/svg" width="100%" height="100%" viewBox="0 0 30 30"/>'), ("svg", 72, 72))
        self.assertEqual(stickers.inspect(self.png(1000, 10)), ("png", 72, 1))
        self.assertIsNone(stickers.png_size(self.png(10, 10)[:30]))
        self.assertEqual(stickers.name_from_file("C:\\pics\\my_cat-01.PNG"), "My cat 01")
        self.assertEqual(stickers.name_from_file(""), "Sticker")
        self.assertEqual(stickers.slugify("  Crème Brûlée & Co!  "), "cr-me-br-l-e-co")
        self.assertEqual(stickers.slugify("!!!"), "pack")
        self.assertEqual(stickers.clean("a\x00b\n c   d" + "e" * 100), "ab c d" + "e" * 34)
        # the hub image's copy of GZreader's packs is the site's, file for file
        root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
        mine, site = os.path.join(root, "hub", "gzhub", "sticker_packs"), os.path.join(root, "docs", "stickers")
        with open(os.path.join(mine, "index.json"), "rb") as a, open(os.path.join(site, "index.json"), "rb") as b:
            self.assertEqual(a.read(), b.read())
        self.assertEqual(sorted(os.listdir(os.path.join(mine, "files"))), sorted(os.listdir(os.path.join(site, "files"))))
        self.assertEqual(os.path.realpath(stickers.default_dir()), os.path.realpath(mine))


class PersonalPacks(HubCase):
    """A person's own packs (gzhub/stickers.py `scope`, `set_owner`): a member's Customization pages show and change only
    theirs, only their Kindles get them; a manager sees every pack, makes one a person's own and the household's again."""

    SVG = Stickers.SVG
    JPEG = Wallpapers.JPEG

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.will = self.hub.db.user_by_name("will")["id"]
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        self.maya = self.hub.db.user_by_name("maya")["id"]
        self.maya_web = Client(self.port)
        self.maya_web.post("/login", {"username": "maya", "password": "another long one"})
        self.mine = self.enrol(name="Will's Kindle")[1]["token"]
        _s, text, _h = self.maya_web.post("/devices/add", {"csrf": self.maya_web.csrf()})
        self.hers = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), name="Maya's Kindle")[1]["token"]

    call = Stickers.call

    def device(self, path, token):
        status, data, _h = Stickers.fetch(self, path, headers={"Authorization": "Bearer " + token})
        return status, (json.loads(data) if data[:1] == b"{" else data)

    def slugs(self, kind, token):
        return [pack["slug"] for pack in self.device("/api/v1/%s/index.json" % kind, token)[1]["packs"]]

    def test_a_members_paper_tags(self):
        shared = self.call("/papers/data")[1]["packs"][0]
        self.assertEqual(self.call("/papers/pack/tags", {"pack": shared["id"], "tags": "mine"}, client=self.maya_web)[0], 400)
        self.assertEqual(self.call("/papers/tags", {"picture": shared["items"][0]["id"], "tags": "mine"}, client=self.maya_web)[0], 400)
        own = self.call("/papers/pack/add", {"name": "Garden"}, client=self.maya_web)[1]["made"]
        self.assertEqual(self.call("/papers/pack/tags", {"pack": own, "tags": "garden"}, client=self.maya_web)[0], 200)
        self.assertEqual(self.device("/api/v1/papers/index.json", self.hers)[1]["packs"][-1]["tags"], "garden")

    def test_a_members_ornament_seasons(self):
        # her own ornaments' seasons, not the household's; uploaded with one
        made = self.call("/ornaments/pack/add", {"name": "Maya's holidays"}, client=self.maya_web)[1]["made"]
        status, state = self.call("/ornaments/upload?pack=%d&file=dreidel.png&season=12-14-12-22" % made, raw=Papers.png(80, 100), client=self.maya_web,
                                  ctype="image/png")
        self.assertEqual(status, 200)
        hers = state["packs"][0]["items"][0]
        self.assertEqual((hers["season"], hers["when"]), ([12, 14, 12, 22], "14 December to 22 December"))
        self.assertEqual(self.call("/ornaments/season", {"picture": hers["id"], "season": [12, 1, 12, 31]}, client=self.maya_web)[0], 200)
        tree = [it for p in self.call("/ornaments/data")[1]["packs"] if p["slug"] == "seasonal" for it in p["items"]][1]
        self.assertEqual(self.call("/ornaments/season", {"picture": tree["id"], "season": None}, client=self.maya_web)[1]["why"], "That ornament is gone.")
        index = self.device("/api/v1/ornaments/index.json", self.hers)[1]
        self.assertEqual([(it["season"], it["when"]) for p in index["packs"] if p["name"] == "Maya's holidays" for it in p["items"]], [([12, 1, 12, 31], "December")])
        self.assertEqual([it["season"] for p in index["packs"] if p["slug"] == "seasonal" for it in p["items"]][1], [11, 20, 1, 6])

    def test_a_members_own_sticker_packs(self):
        household = [pack["slug"] for pack in self.call("/stickers/data")[1]["packs"]]
        made = self.call("/stickers/pack/add", {"name": "Maya's doodles"}, client=self.maya_web)[1]
        self.assertEqual([(pack["name"], pack["owner"]) for pack in made["packs"]], [("Maya's doodles", self.maya)])
        self.assertEqual(made["me"], {"id": self.maya, "manager": False})
        self.assertNotIn("people", made)
        pack = made["made"]
        status, state = self.call("/stickers/upload?pack=%d&file=leaf.svg" % pack, raw=self.SVG, client=self.maya_web, ctype="application/octet-stream")
        self.assertEqual((status, state["packs"][0]["items"][0]["name"]), (200, "Leaf"))
        file = state["packs"][0]["items"][0]["file"]
        # her Kindle: the household's packs and hers; everyone else's: the household's only, and not her stickers' files
        self.assertEqual(self.slugs("stickers", self.hers), household + ["maya-s-doodles"])
        self.assertEqual(self.slugs("stickers", self.mine), household)
        self.assertEqual(self.device("/api/v1/stickers/files/" + file, self.hers)[0], 200)
        self.assertEqual(self.device("/api/v1/stickers/files/" + file, self.mine)[0], 404)
        # a manager's page: every pack, hers marked as hers, and who can be given one
        state = self.call("/stickers/data")[1]
        self.assertEqual([(p["slug"], p["owner"]) for p in state["packs"]][-1], ("maya-s-doodles", self.maya))
        self.assertEqual([one["name"] for one in state["people"]], ["will", "Maya"])
        self.assertEqual(state["me"], {"id": self.will, "manager": True})
        # the household's packs aren't hers to change, nor anything in them; hers are
        whimsy = state["packs"][0]
        sticker = whimsy["items"][0]["id"]
        group = self.call("/stickers/group/add", {"pack": whimsy["id"], "name": "Kept"})[1]["made_group"]
        for path, body in (("/stickers/pack/rename", {"pack": whimsy["id"], "name": "Mine"}), ("/stickers/pack/remove", {"pack": whimsy["id"]}),
                           ("/stickers/rename", {"sticker": sticker, "name": "Mine"}), ("/stickers/remove", {"sticker": sticker}),
                           ("/stickers/move", {"sticker": sticker, "pack": pack}), ("/stickers/order", {"pack": whimsy["id"], "stickers": [sticker]}),
                           ("/stickers/group/add", {"pack": whimsy["id"], "name": "Mine"}), ("/stickers/group/rename", {"group": group, "name": "Mine"}),
                           ("/stickers/group/remove", {"group": group}), ("/stickers/pack/owner", {"pack": pack, "owner": None})):
            self.assertEqual(self.call(path, body, client=self.maya_web)[0], 400, path)
        self.assertEqual(self.call("/stickers/upload?pack=%d&file=x.svg" % whimsy["id"], raw=self.SVG, client=self.maya_web, ctype="application/octet-stream")[0], 400)
        self.assertEqual(self.call("/stickers/data")[1]["packs"][0]["items"][0]["name"], whimsy["items"][0]["name"])
        self.assertEqual(self.call("/stickers/group/rename", {"group": group, "name": "Still kept"})[0], 200)
        # her packs, in her order; the household's keep their places
        second = self.call("/stickers/pack/add", {"name": "Second"}, client=self.maya_web)[1]["made"]
        self.assertEqual(self.call("/stickers/pack/order", {"packs": [second, pack]}, client=self.maya_web)[0], 200)
        self.assertEqual(self.call("/stickers/pack/order", {"packs": [whimsy["id"], second, pack]}, client=self.maya_web)[0], 400)
        self.assertEqual(self.slugs("stickers", self.hers), household + ["second", "maya-s-doodles"])
        self.assertEqual(self.call("/stickers/group/add", {"pack": pack, "name": "Leaves"}, client=self.maya_web)[0], 200)
        self.assertEqual(self.call("/stickers/move", {"sticker": state["packs"][-1]["items"][0]["id"], "pack": second}, client=self.maya_web)[0], 200)
        # a manager's own work on her pack, and her file served to her page but not another member's
        self.assertEqual(self.call("/stickers/pack/rename", {"pack": pack, "name": "Doodles"})[0], 200)
        self.assertEqual(Stickers.fetch(self, "/stickers/file/" + file, cookie=self.maya_web.cookie)[0], 200)

    def test_a_manager_makes_a_pack_a_persons_own_and_back(self):
        household = self.call("/stickers/data")[1]["packs"]
        planner = household[2]
        status, state = self.call("/stickers/pack/owner", {"pack": planner["id"], "owner": self.maya})
        self.assertEqual((status, state["packs"][2]["owner"]), (200, self.maya))
        self.assertIn("stickers: a pack was made a person's own", self.log)
        self.assertEqual(self.slugs("stickers", self.mine), [household[0]["slug"], household[1]["slug"]])
        self.assertEqual(self.slugs("stickers", self.hers)[-1], planner["slug"])
        self.assertEqual([p["name"] for p in self.call("/stickers/data", client=self.maya_web)[1]["packs"]], ["Planner"])
        # every change tells the Kindles to look again (one number for every Kindle: a Kindle drops what it may no longer have)
        rev = self.hub.stickers.rev()
        self.assertEqual(self.call("/stickers/pack/owner", {"pack": planner["id"], "owner": None})[0], 200)
        self.assertGreater(self.hub.stickers.rev(), rev)
        self.assertEqual(self.slugs("stickers", self.mine), [p["slug"] for p in household])
        self.assertEqual(self.call("/stickers/data", client=self.maya_web)[1]["packs"], [])
        # the manager's own; no one who isn't a person of the household
        self.assertEqual(self.call("/stickers/pack/owner", {"pack": planner["id"], "owner": self.will})[0], 200)
        self.assertEqual(self.slugs("stickers", self.mine), [p["slug"] for p in household])
        self.assertEqual(self.slugs("stickers", self.hers), [household[0]["slug"], household[1]["slug"]])
        for nobody in (9999, "2", True):
            self.assertEqual(self.call("/stickers/pack/owner", {"pack": planner["id"], "owner": nobody})[0], 400)
        # a pack made a member's own on a paper, wallpaper or ornament page, the same way
        wall = self.call("/wallpapers/data")[1]["packs"][0]
        self.assertEqual(self.call("/wallpapers/pack/owner", {"pack": wall["id"], "owner": self.maya})[0], 200)
        self.assertEqual(self.slugs("wallpapers", self.mine), [p["slug"] for p in self.call("/wallpapers/data")[1]["packs"][1:]])
        self.assertEqual(self.slugs("wallpapers", self.hers), [p["slug"] for p in self.call("/wallpapers/data")[1]["packs"]])  # (in its place)
        self.assertEqual(self.device("/api/v1/wallpapers/files/%s.jpg" % self.hub.wallpapers.items(wall["id"])[0]["file"], self.mine)[0], 404)
        self.assertEqual(self.device("/api/v1/wallpapers/files/%s.jpg" % self.hub.wallpapers.items(wall["id"])[0]["file"], self.hers)[0], 200)

    def test_a_members_own_wallpapers_and_limits(self):
        made = self.call("/wallpapers/pack/add", {"name": "Holidays"}, client=self.maya_web)[1]["made"]
        status, state = self.call("/wallpapers/upload?pack=%d&file=lake.jpg" % made, raw=self.JPEG, client=self.maya_web, ctype="application/octet-stream")
        self.assertEqual((status, [p["name"] for p in state["packs"]]), (200, ["Holidays"]))
        self.assertEqual(self.slugs("wallpapers", self.hers)[-1], "holidays")
        self.assertNotIn("holidays", self.slugs("wallpapers", self.mine))
        # her page doesn't put GZreader's packs back, nor take or give packs as a file
        self.assertEqual(self.call("/wallpapers/restore", {}, client=self.maya_web)[0], 404)
        self.assertEqual(self.maya_web.get("/packs/export")[0], 404)
        # as many packs of her own as a person keeps; a person's own pictures, a share of the hub's
        from gzhub import stickers
        was = (stickers.MAX_OWN_PACKS, stickers.MAX_OWN_TOTAL)
        try:
            stickers.MAX_OWN_PACKS, stickers.MAX_OWN_TOTAL = 2, len(self.SVG) + 10
            one = self.call("/stickers/pack/add", {"name": "One"}, client=self.maya_web)[1]["made"]
            self.call("/stickers/pack/add", {"name": "Two"}, client=self.maya_web)
            status, refused = self.call("/stickers/pack/add", {"name": "Three"}, client=self.maya_web)
            self.assertEqual((status, refused["why"]), (400, "That's as many packs of their own as a person keeps (2)."))
            self.assertEqual(self.call("/stickers/pack/owner", {"pack": self.call("/stickers/data")[1]["packs"][0]["id"], "owner": self.maya})[1]["why"],
                             "They have as many packs of their own as a person keeps (2).")
            self.assertEqual(self.call("/stickers/upload?pack=%d&file=a.svg" % one, raw=self.SVG, client=self.maya_web, ctype="application/octet-stream")[0], 200)
            status, refused = self.call("/stickers/upload?pack=%d&file=b.svg" % one, raw=self.SVG.replace(b"123456", b"654321"), client=self.maya_web,
                                        ctype="application/octet-stream")
            self.assertEqual((status, refused["why"]), (400, "A person's own stickers can be 0 MB together at most. Remove some first."))
        finally:
            stickers.MAX_OWN_PACKS, stickers.MAX_OWN_TOTAL = was
        # a manager's packs are the household's (as before), and the household's limit is the household's packs alone
        self.assertEqual(self.call("/stickers/pack/add", {"name": "Ours"})[1]["packs"][-1]["owner"], None)

    def test_a_persons_packs_go_with_them(self):
        made = self.call("/stickers/pack/add", {"name": "Hers"}, client=self.maya_web)[1]["made"]
        self.call("/stickers/upload?pack=%d&file=leaf.svg" % made, raw=self.SVG, client=self.maya_web, ctype="application/octet-stream")
        wall = self.call("/wallpapers/pack/add", {"name": "Hers"}, client=self.maya_web)[1]["made"]
        self.hub.db.remove_user(self.maya)
        self.assertIsNone(self.hub.stickers.pack(made))
        self.assertIsNone(self.hub.wallpapers.pack(wall))
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM stickers WHERE pack_id = ?", (made,))["n"], 0)


class SleepAndWallpaper(HubCase):
    """Customization → Sleep and wallpaper (gzhub/sleepwall.py): a person's Home background and sleep screen, kept in the
    "wallpaper" document their Kindles share at check-in, read and changed on the page."""

    JPEG = Wallpapers.JPEG

    def setUp(self):
        super().setUp()
        self.make_admin()
        self.will = self.hub.db.user_by_name("will")["id"]
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        self.maya = self.hub.db.user_by_name("maya")["id"]
        self.maya_web = Client(self.port)
        self.maya_web.post("/login", {"username": "maya", "password": "another long one"})
        self.mine = self.enrol(name="Will's Kindle")[1]["token"]
        _s, text, _h = self.maya_web.post("/devices/add", {"csrf": self.maya_web.csrf()})
        self.hers = self.enrol(re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), name="Maya's Kindle")[1]["token"]

    call = Stickers.call

    def sync(self, token, **docs):
        return Client(self.port).api("/api/v1/checkin", {"state": docs}, token)[1].get("state")

    @staticmethod
    def packed(doc):
        from gzhub import solo
        return {"v": 1, "data": solo.pack(doc)}

    @staticmethod
    def unpacked(value):
        from gzhub import solo
        return solo.unpack(value["data"])

    def test_the_page_and_its_first_settings(self):
        status, text, headers = self.web.get("/sleep-and-wallpaper")
        self.assertEqual(status, 200)
        self.assertIn('<script src="/static/sleepwall.js">', text)
        self.assertIn('<a class="tab on" href="/sleep-and-wallpaper" title="Customization">', text)
        self.assertRegex(text, r'<a class="subtab on" href="/sleep-and-wallpaper" aria-current="page">.*Sleep and wallpaper</a>')
        self.assertIn('<option value="%d">Maya</option>' % self.maya, text)  # (a manager chooses whose)
        self.assertIn("img-src 'self'", headers["Content-Security-Policy"])
        status, text, headers = self.web.get("/static/sleepwall.js")
        self.assertEqual((status, headers["Content-Type"]), (200, "text/javascript; charset=utf-8"))
        self.assertNotIn("innerHTML", text)
        got = self.call("/sleep-and-wallpaper/data")[1]
        self.assertEqual((got["rev"], got["known"], got["upload"]), (0, False, None))
        self.assertEqual(got["settings"], {"home": {"pic": "none", "opacity": 100, "invert": True}, "sleep": {"mode": "auto", "source": "folder"}})
        self.assertEqual([(p["slug"], p["own"], len(p["items"])) for p in got["packs"]], [("desk", False, 5), ("paper-cloth", False, 5)])
        self.assertEqual(sorted(got["packs"][0]["items"][0]), ["id", "name", "tile", "type"])
        self.assertEqual(got["person"], {"id": self.will, "name": "will", "mine": True})
        # a member: their own page, nobody else's
        status, text, _h = self.maya_web.get("/sleep-and-wallpaper")
        self.assertEqual(status, 200)
        self.assertNotIn('name="person"', text)
        self.assertNotIn('href="/dailypaper"', text)
        self.assertEqual(self.maya_web.get("/sleep-and-wallpaper?person=%d" % self.will)[0], 404)
        self.assertEqual(self.call("/sleep-and-wallpaper/data?person=%d" % self.will, client=self.maya_web)[0], 404)
        self.assertEqual(self.call("/sleep-and-wallpaper/save", {"person": self.will, "rev": 0, "home": {"pic": "none"}, "sleep": {}}, client=self.maya_web)[0], 404)
        self.assertEqual(self.call("/sleep-and-wallpaper/save", {"rev": 0, "home": {"pic": "none"}, "sleep": {}}, csrf="wrong")[0], 403)

    def test_chosen_here_taken_by_the_kindles_and_back(self):
        desk = self.call("/sleep-and-wallpaper/data")[1]["packs"][0]
        oak = desk["items"][0]["id"]
        status, got = self.call("/sleep-and-wallpaper/save", {"rev": 0, "home": {"pic": "pack", "pack": "desk", "id": oak, "opacity": 70, "invert": False},
                                                              "sleep": {"mode": "random_image", "source": "hub", "pack": "paper-cloth"}})
        self.assertEqual((status, got["rev"], got["known"]), (200, 1, True))
        self.assertEqual(got["settings"]["home"], {"pic": "pack", "pack": "desk", "id": oak, "opacity": 70, "invert": False})
        self.assertIn("wallpaper: a person's sleep and wallpaper settings were changed at the hub", self.log)
        self.assertIn("will changed their sleep and wallpaper settings.", [row["text"] for row in self.hub.db.activity()])
        # his Kindle, which never had the hub's, sends its own and gets the hub's back to take; then they're level
        here = {"v": 1, "home": {"pic": "none", "opacity": 100, "invert": True}, "sleep": {"mode": "auto", "source": "folder"}}
        answer = self.sync(self.mine, wallpaper={"rev": 0, "value": self.packed(here)})["wallpaper"]
        self.assertEqual((answer["rev"], answer["conflict"]), (1, True))
        taken = self.unpacked(answer["value"])
        self.assertEqual((taken["home"]["pic"], taken["home"]["id"], taken["home"]["opacity"], taken["sleep"]["pack"]), ("pack", oak, 70, "paper-cloth"))
        self.assertEqual(self.sync(self.mine, wallpaper={"rev": 1}), {"wallpaper": {"rev": 1}})
        # changed on the Kindle (a picture of its own, kept as it is): the page shows it, and keeps what it doesn't know
        own = dict(taken, home={"pic": "file", "name": "Lake at dawn.jpg", "opacity": 70, "invert": False, "later": "kept"})
        self.assertEqual(self.sync(self.mine, wallpaper={"rev": 1, "value": self.packed(own)}), {"wallpaper": {"rev": 2}})
        got = self.call("/sleep-and-wallpaper/data")[1]
        self.assertEqual((got["rev"], got["settings"]["home"]), (2, {"pic": "file", "name": "Lake at dawn.jpg", "opacity": 70, "invert": False}))
        # a page still showing version 1: told to look again, and given what's there now
        status, stale = self.call("/sleep-and-wallpaper/save", {"rev": 1, "home": {"pic": "none"}, "sleep": {}})
        self.assertEqual((status, stale["error"], stale["rev"], stale["settings"]["home"]["pic"]), (409, "changed", 2, "file"))
        # the Kindle's own picture can be kept (its opacity changed), not chosen anew; a change keeps what the page doesn't know
        self.assertEqual(self.call("/sleep-and-wallpaper/save", {"rev": 2, "home": {"pic": "file", "name": "Another.jpg"}, "sleep": {}})[0], 400)
        status, got = self.call("/sleep-and-wallpaper/save", {"rev": 2, "home": dict(got["settings"]["home"], opacity=40), "sleep": got["settings"]["sleep"]})
        self.assertEqual((status, got["rev"]), (200, 3))
        kept = self.unpacked(json.loads(self.hub.db.state(self.will, "wallpaper")[0]))
        self.assertEqual((kept["home"]["later"], kept["home"]["opacity"], kept["home"]["name"]), ("kept", 40, "Lake at dawn.jpg"))
        # only what his Kindles can have
        for home, sleep in (({"pic": "pack", "pack": "desk", "id": "0" * 16}, {}), ({"pic": "pack", "pack": "nope", "id": oak}, {}),
                            ({"pic": "none"}, {"mode": "auto", "source": "hub", "pack": "nope"})):
            self.assertEqual(self.call("/sleep-and-wallpaper/save", {"rev": 3, "home": home, "sleep": sleep})[0], 400, (home, sleep))
        # her Kindle: none of his
        self.assertEqual(self.sync(self.hers, wallpaper={"rev": 0}), {"wallpaper": {"rev": 0}})

    def test_her_own_pictures_and_a_manager_for_her(self):
        status, made = self.call("/sleep-and-wallpaper/pack", {}, client=self.maya_web)
        self.assertEqual(status, 200)
        pack = made["pack"]
        self.assertEqual(self.call("/sleep-and-wallpaper/pack", {}, client=self.maya_web)[1]["pack"], pack)  # (one, made once)
        status, up = self.call("/wallpapers/upload?pack=%d&file=lake.jpg" % pack, raw=self.JPEG, client=self.maya_web, ctype="application/octet-stream")
        self.assertEqual(status, 200)
        got = self.call("/sleep-and-wallpaper/data", client=self.maya_web)[1]
        self.assertEqual([(p["name"], p["own"], len(p["items"])) for p in got["packs"]], [("Your pictures", True, 1), ("Desk", False, 5), ("Paper and cloth", False, 5)])
        self.assertEqual(got["upload"], pack)
        lake = got["packs"][0]["items"][0]["id"]
        status, got = self.call("/sleep-and-wallpaper/save", {"rev": 0, "home": {"pic": "pack", "pack": "your-pictures", "id": lake}, "sleep": {"mode": "auto"}},
                                client=self.maya_web)
        self.assertEqual((status, got["settings"]["home"]["id"]), (200, lake))
        # her Kindle can download it; his can't, nor choose it
        index = json.loads(Client(self.port).request("GET", "/api/v1/wallpapers/index.json", headers={"Authorization": "Bearer " + self.hers})[1])
        self.assertIn("your-pictures", [p["slug"] for p in index["packs"]])
        index = json.loads(Client(self.port).request("GET", "/api/v1/wallpapers/index.json", headers={"Authorization": "Bearer " + self.mine})[1])
        self.assertNotIn("your-pictures", [p["slug"] for p in index["packs"]])
        self.assertEqual(self.call("/sleep-and-wallpaper/save", {"rev": 0, "home": {"pic": "pack", "pack": "your-pictures", "id": lake}, "sleep": {}})[0], 400)
        # a manager: her page, her pictures, and a change for her (in the activity log as such)
        status, text, _h = self.web.get("/sleep-and-wallpaper?person=%d" % self.maya)
        self.assertEqual(status, 200)
        self.assertIn('data-person="%d" data-mine=""' % self.maya, text)
        self.assertIn('<option value="%d" selected>Maya</option>' % self.maya, text)
        got = self.call("/sleep-and-wallpaper/data?person=%d" % self.maya)[1]
        self.assertEqual((got["person"]["mine"], got["upload"], got["settings"]["home"]["id"]), (False, pack, lake))
        status, got = self.call("/sleep-and-wallpaper/save", {"person": self.maya, "rev": 1, "home": dict(got["settings"]["home"], opacity=55),
                                                              "sleep": {"mode": "cover"}})
        self.assertEqual((status, got["settings"]["home"]["opacity"], got["settings"]["sleep"]["mode"]), (200, 55, "cover"))
        self.assertIn("will changed Maya's sleep and wallpaper settings.", [row["text"] for row in self.hub.db.activity()])
        self.assertEqual(self.unpacked(self.sync(self.hers, wallpaper={"rev": 0})["wallpaper"]["value"])["sleep"]["mode"], "cover")
        self.assertEqual(self.call("/sleep-and-wallpaper/data?person=9999")[0], 404)


class PackFiles(HubCase):
    """Packs as a file (gzhub/packfile.py): one pack, a kind's packs or everything written out, and read back in."""

    SVG = b'<svg xmlns="http://www.w3.org/2000/svg" width="200" height="50"><rect width="200" height="50" fill="#123456"/></svg>'

    def setUp(self):
        super().setUp()
        self.make_admin()

    def call(self, path, body=None, raw=None, client=None, csrf=None, ctype="application/json"):
        client = client or self.web
        if body is None and raw is None:
            status, text, _h = client.get(path)
        else:
            headers = {"Content-Type": ctype, "X-CSRF-Token": client.csrf() if csrf is None else csrf}
            status, text, _h = client.request("POST", path, body=raw if raw is not None else body, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def download(self, path, client=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=30)
        conn.request("GET", path, headers={"Cookie": "gzhub_session=" + (client or self.web).cookie})
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        return resp.status, data, resp.headers

    @staticmethod
    def png(width, height, grey=0x30):
        import struct
        import zlib

        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
        rows = b"".join(b"\x00" + bytes([grey]) * width for _ in range(height))
        return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")

    @staticmethod
    def unzip(data):
        import io
        import zipfile
        archive = zipfile.ZipFile(io.BytesIO(data))
        return archive, json.loads(archive.read("packs.json"))

    @staticmethod
    def zipped(manifest, files=None):
        import io
        import zipfile
        out = io.BytesIO()
        with zipfile.ZipFile(out, "w") as archive:
            if manifest is not None:
                archive.writestr("packs.json", manifest if isinstance(manifest, (str, bytes)) else json.dumps(manifest))
            for name, data in (files or {}).items():
                archive.writestr(name, data)
        return out.getvalue()

    def own_pack(self):
        """A sticker pack of the manager's own: two sub-packs (one inside the other), three stickers. Its id."""
        made = self.call("/stickers/pack/add", {"name": "Our garden"})[1]["made"]
        trees = self.call("/stickers/group/add", {"pack": made, "name": "Trees"})[1]["made_group"]
        oaks = self.call("/stickers/group/add", {"pack": made, "name": "Oaks", "parent": trees})[1]["made_group"]
        for n, name in enumerate(("leaf.svg", "oak.png", "acorn.png")):
            data = self.SVG if name.endswith(".svg") else self.png(20 + n, 40)
            self.assertEqual(self.call("/stickers/upload?pack=%d&file=%s" % (made, name), raw=data, ctype="application/octet-stream")[0], 200)
        pack = [p for p in self.call("/stickers/data")[1]["packs"] if p["id"] == made][0]
        ids = [item["id"] for item in pack["items"]]
        self.assertEqual(self.call("/stickers/move", {"sticker": ids[1], "pack": made, "group": trees})[0], 200)
        self.assertEqual(self.call("/stickers/move", {"sticker": ids[2], "pack": made, "group": oaks})[0], 200)
        return made

    def served(self, kind, slug):
        """A pack as devices are served it (without the library's rev)."""
        index = getattr(self.hub, kind).index()
        return next((pack for pack in index["packs"] if pack["slug"] == slug), None)

    def test_one_pack_out_and_in_again(self):
        made = self.own_pack()
        before = self.served("stickers", "our-garden")
        status, data, headers = self.download("/packs/export?kind=stickers&pack=%d" % made)
        self.assertEqual((status, headers["Content-Type"]), (200, "application/zip"))
        self.assertEqual(headers["Content-Disposition"], 'attachment; filename="gzreader-sticker-our-garden.zip"')
        self.assertEqual(int(headers["Content-Length"]), len(data))
        archive, manifest = self.unzip(data)
        self.assertEqual((manifest["format"], manifest["version"], list(manifest["libraries"])), ("gzreader-packs", 1, ["stickers"]))
        pack = manifest["libraries"]["stickers"][0]
        self.assertEqual((pack["slug"], pack["name"], pack["own"]), ("our-garden", "Our garden", False))
        self.assertEqual(pack["groups"], [{"name": "Trees", "in": None}, {"name": "Oaks", "in": 0}])
        self.assertEqual([(item["name"], item["group"]) for item in pack["items"]], [("Leaf", None), ("Oak", 0), ("Acorn", 1)])
        # each picture is in the file once, as it was uploaded, under the name its SHA-256 starts
        self.assertEqual(sorted(archive.namelist()), sorted(["packs.json"] + ["files/stickers/" + item["file"] for item in pack["items"]]))
        self.assertEqual(archive.read("files/stickers/" + pack["items"][0]["file"]), self.SVG)
        self.assertEqual(hashlib.sha256(archive.read("files/stickers/" + pack["items"][1]["file"])).hexdigest()[:16], pack["items"][1]["file"][:16])
        self.assertNotIn(b"will", data.lower())  # (nothing about people in it)
        # read in beside the pack that's here: a second pack, another slug, the same stickers and sub-packs
        status, result = self.call("/packs/import", raw=data, ctype="application/zip")
        self.assertEqual(status, 200)
        self.assertEqual((result["packs"], result["items"], result["replaced"], result["left"]), ({"stickers": 1}, 3, 0, 0))
        self.assertEqual(result["words"], "Imported 1 pack (1 sticker), 3 pictures.")
        copy = self.served("stickers", "our-garden-2")
        self.assertEqual((copy["name"], copy["groups"], copy["items"]), (before["name"], before["groups"], before["items"]))
        self.assertEqual(copy["groups"], ["Trees", "Trees › Oaks"])
        # read in to replace: the same slug (a Kindle that downloaded it follows), in its old place among the packs
        self.call("/stickers/pack/rename", {"pack": made, "name": "Changed since"})
        order = [pack["slug"] for pack in self.hub.stickers.index()["packs"]]
        status, result = self.call("/packs/import?replace=1", raw=data, ctype="application/zip")
        self.assertEqual((status, result["replaced"], result["packs"]), (200, 1, {"stickers": 1}))
        self.assertIn("1 replaced the pack that was here.", result["words"])
        after = self.served("stickers", "our-garden")
        self.assertEqual((after["name"], after["groups"], after["items"]), (before["name"], before["groups"], before["items"]))
        self.assertEqual([pack["slug"] for pack in self.hub.stickers.index()["packs"]], order)
        self.assertIsNone(self.hub.stickers.pack(made))
        # the activity log says who did it, with no pack or file names
        logged = " ".join(row["text"] for row in self.hub.db.activity(None, None, 20))
        self.assertIn("exported a pack as a file", logged)
        self.assertIn("imported a packs file: 1 packs, 3 pictures", logged)
        self.assertNotIn("garden", logged.lower())

    def test_everything_out_and_into_another_hub(self):
        self.own_pack()
        paper = self.call("/papers/pack/add", {"name": "My pages"})[1]["made"]
        page = self.call("/papers/upload?pack=%d&file=lined.png" % paper, raw=self.png(60, 80), ctype="application/octet-stream")[1]["made"]
        self.assertEqual(self.call("/papers/tile?picture=%d" % page, raw=self.png(30, 40, 0x80), ctype="application/octet-stream")[0], 200)
        # a kind's packs; everything
        status, data, headers = self.download("/packs/export?kind=papers")
        archive, manifest = self.unzip(data)
        self.assertEqual(list(manifest["libraries"]), ["papers"])
        self.assertRegex(headers["Content-Disposition"], r'filename="gzreader-paper-packs-\d{4}-\d\d-\d\d\.zip"')
        status, everything, headers = self.download("/packs/export")
        self.assertRegex(headers["Content-Disposition"], r'filename="gzreader-packs-\d{4}-\d\d-\d\d\.zip"')
        archive, manifest = self.unzip(everything)
        self.assertEqual(list(manifest["libraries"]), ["stickers", "papers", "wallpapers", "ornaments"])
        mine = [pack for pack in manifest["libraries"]["papers"] if pack["slug"] == "my-pages"][0]
        self.assertEqual(archive.read("files/papers/" + mine["items"][0]["file"]), self.png(60, 80))
        self.assertEqual(archive.read("tiles/papers/" + mine["items"][0]["tile"]), self.png(30, 40, 0x80))
        builtin = [item for pack in manifest["libraries"]["papers"] for item in pack["items"] if item.get("ref")]
        self.assertTrue(builtin and all("file" not in item for item in builtin))  # (GZreader's own pages: named, not carried)
        self.assertTrue(any(pack["own"] for pack in manifest["libraries"]["stickers"]))
        before = {kind: getattr(self.hub, kind).index()["packs"] for kind in ("stickers", "papers", "wallpapers", "ornaments")}
        # into a new hub, replacing what it starts with: the same packs, in the same order, served the same
        import tempfile
        other_dir = tempfile.TemporaryDirectory()
        other, server, _log = start_hub(other_dir.name)
        try:
            web = Client(server.server_address[1])
            web.post("/setup", {"username": "ada", "password": "a long password", "password2": "a long password"})
            port, self.port = self.port, server.server_address[1]
            try:
                status, result = self.call("/packs/import?replace=1", raw=everything, client=web, ctype="application/zip")
            finally:
                self.port = port
            self.assertEqual(status, 200)
            self.assertEqual(result["left"], 0, result)
            self.assertEqual(result["left_packs"], 0, result)
            self.assertEqual(sum(result["packs"].values()), sum(len(packs) for packs in before.values()))
            for kind, packs in before.items():
                self.assertEqual(getattr(other, kind).index()["packs"], packs, kind)
            # GZreader's own are still GZreader's own there (nothing "missing" to put back)
            state = other.stickers.state()
            self.assertEqual(state["missing"], [])
            self.assertTrue([pack for pack in state["packs"] if pack["slug"] == "whimsy"][0]["own"])
            self.assertFalse([pack for pack in state["packs"] if pack["slug"] == "our-garden"][0]["own"])
        finally:
            server.shutdown()
            server.server_close()
            other_dir.cleanup()

    def test_what_is_read_in_is_checked(self):
        from gzhub import packfile, stickers
        count = len(self.hub.stickers.index()["packs"])

        def refused(raw, words, code=400):
            status, answer = self.call("/packs/import", raw=raw, ctype="application/zip")
            self.assertEqual((status, answer.get("error")), (code, "refused"), answer)
            self.assertIn(words, answer["why"])

        refused(b"this is not a zip file", "isn't a GZreader packs file")
        refused(self.zipped(None, {"readme.txt": b"hello"}), "isn't a GZreader packs file")
        refused(self.zipped("{not json"), "isn't a GZreader packs file")
        refused(self.zipped({"format": "something-else", "version": 1, "libraries": {}}), "isn't a GZreader packs file")
        refused(self.zipped({"format": "gzreader-packs", "version": 2, "libraries": {}}), "newer GZreader hub")
        refused(self.zipped({"format": "gzreader-packs", "version": 1, "libraries": {"stickers": []}}), "no packs in it")
        refused(self.zipped({"format": "gzreader-packs", "version": 1, "libraries": {"people": [{"name": "x", "items": []}]}}), "no packs in it")
        self.assertEqual(len(self.hub.stickers.index()["packs"]), count)
        good = hashlib.sha256(self.SVG).hexdigest()[:16] + ".svg"
        script = b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"><script>alert(1)</script></svg>'
        bad = hashlib.sha256(script).hexdigest()[:16] + ".svg"
        big = b"\x89PNG\r\n\x1a\n" + b"0" * (stickers.MAX_PNG + 10)
        manifest = {"format": "gzreader-packs", "version": 1, "libraries": {"stickers": [
            {"slug": "../../Etc Passwd", "name": "  Odd\tone  ", "tint": "red", "edge": "#12345", "own": True,
             "groups": [{"name": "A", "in": None}, {"name": "B", "in": 5}, "nonsense", {"name": "A", "in": None}, {"name": "C", "in": 0}],
             "items": [
                 {"name": "Fine", "file": good, "group": 4},
                 {"name": "Script", "file": bad},
                 {"name": "Not there", "file": "0" * 16 + ".svg"},
                 {"name": "Up", "file": "../../../hub.sqlite3"},
                 {"name": "Big", "file": "1" * 16 + ".png"},
                 {"name": "A ref", "ref": "ruled"},
                 "nonsense",
                 {"name": "Fine again", "file": good, "group": 99}]},
            {"name": "", "items": []}, {"name": "No items"}, "nonsense"]}}
        raw = self.zipped(manifest, {"files/stickers/" + good: self.SVG, "files/stickers/" + bad: script, "files/stickers/" + "1" * 16 + ".png": big,
                                     "files/stickers/../../evil.svg": self.SVG})
        status, result = self.call("/packs/import", raw=raw, ctype="application/zip")
        self.assertEqual(status, 200, result)
        self.assertEqual((result["packs"], result["items"], result["left"], result["left_packs"]), ({"stickers": 1}, 2, 6, 3))
        self.assertIn("6 pictures were left out", result["words"])
        self.assertIn("3 packs couldn't be added", result["words"])
        pack = self.served("stickers", "etc-passwd")
        self.assertEqual((pack["name"], pack["groups"]), ("Odd one", ["A", "A › C", "B"]))
        self.assertEqual([(item["name"], item.get("group")) for item in pack["items"]], [("Fine", "A › C"), ("Fine again", None)])
        self.assertRegex(pack["tint"], r"^#[0-9A-F]{6}$")  # (not a colour in the file: the hub's own)
        state = [p for p in self.hub.stickers.state()["packs"] if p["slug"] == "etc-passwd"][0]
        self.assertFalse(state["own"])  # (marked GZreader's own, but it isn't one of GZreader's)
        # the limits of a page's uploads hold for a file's pictures too
        was = stickers.MAX_STICKERS
        stickers.MAX_STICKERS = 1
        try:
            status, result = self.call("/packs/import", raw=raw, ctype="application/zip")
            self.assertEqual((result["items"], result["packs"]), (1, {"stickers": 1}))
        finally:
            stickers.MAX_STICKERS = was
        # too big to be read at all; nothing sent
        self.assertEqual(packfile.MAX_IMPORT, 1024 * 1024 * 1024)
        was = packfile.MAX_IMPORT
        packfile.MAX_IMPORT = 100
        try:
            conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
            conn.putrequest("POST", "/packs/import")
            conn.putheader("Cookie", "gzhub_session=" + self.web.cookie)
            conn.putheader("X-CSRF-Token", self.web.csrf())
            conn.putheader("Content-Length", "101")
            conn.endheaders()
            resp = conn.getresponse()
            answer = json.loads(resp.read())
            conn.close()
            self.assertEqual((resp.status, answer["why"]), (413, "A packs file can be 1 GB at most."))
        finally:
            packfile.MAX_IMPORT = was
        self.assertEqual(self.call("/packs/import", raw=b"", ctype="application/zip")[0], 400)

    def test_managers_only(self):
        made = self.own_pack()
        _s, data, _h = self.download("/packs/export?kind=stickers&pack=%d" % made)
        count = len(self.hub.stickers.index()["packs"])
        # the page's token is needed to read a file in
        self.assertEqual(self.call("/packs/import", raw=data, csrf="wrong", ctype="application/zip")[0], 403)
        # someone who isn't a manager: nothing out, nothing in
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        maya = Client(self.port)
        maya.post("/login", {"username": "maya", "password": "another long one"})
        self.assertEqual(self.download("/packs/export", client=maya)[0], 404)
        self.assertEqual(self.call("/packs/import", raw=data, client=maya, ctype="application/zip")[0], 404)
        # signed out: to the sign-in page
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        conn.request("GET", "/packs/export")
        resp = conn.getresponse()
        resp.read()
        conn.close()
        self.assertEqual(resp.status, 303)
        self.assertEqual(len(self.hub.stickers.index()["packs"]), count)
        # what can't be asked for
        self.assertEqual(self.download("/packs/export?kind=people")[0], 400)
        self.assertEqual(self.download("/packs/export?kind=stickers&pack=9999")[0], 400)
        self.assertEqual(self.download("/packs/export?pack=%d" % made)[0], 400)
        self.assertEqual(self.download("/packs/nothing")[0], 404)
        # the pages carry the controls' script
        for path in ("/stickers", "/papers", "/wallpapers", "/ornaments"):
            self.assertIn('/static/packfile.js"></script>', self.web.get(path)[1], path)
        status, text, headers = self.web.get("/static/packfile.js")
        self.assertEqual((status, headers["Content-Type"]), (200, "text/javascript; charset=utf-8"))
        self.assertNotIn("innerHTML", text)


if __name__ == "__main__":
    unittest.main(verbosity=1)
