"""The hub's pages as an app on a phone's home screen (the owner, 2026-12-21: "make the web ui a PWA so users can add
it to home").

A browser offers "Add to Home Screen" (or "Install") for a site that names itself in a manifest and has icons: then it
opens from the home screen in a window of its own, with no address bar. Two manifests, one for each kind of visitor:

- the hub's own (`/manifest.webmanifest`), on every page: it opens at Play, a person's game board. Someone signed out
  signs in and is taken on to Play (`next_cookie`, `next_path`);
- a guest's (`/join/manifest.webmanifest`), on the pages people without a Kindle use (/join, /play/guest): it opens at
  /join, which takes a guest this browser already is back to their games.

Both are public (what they hold is on the sign-in page already: the hub's name) and the icons are too
(`static/icons/`, drawn by tools/gzreader/make_hub_icons.py). A browser installs only from https (or localhost): over
plain http it can still bookmark the page on the home screen, which then opens in the browser.

`/sw.js` (static/sw.js) is the pages' worker, registered by the pages that already run a script (Play, /join, a
guest's page). It keeps nothing of the hub's pages; see its own notes.
"""
import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
THEME = "#3d2b22"       # (the header's wood: the phone's bar over the app)
BACKGROUND = "#faf1e4"  # (the page's own: what shows while the app opens)
ICONS = {"icon-192.png": "192x192", "icon-512.png": "512x512", "icon-maskable-512.png": "512x512", "apple-touch-icon.png": "180x180"}
ICON_PATH = re.compile(r"/static/icons/([a-z0-9-]+\.png)")
NEXT_COOKIE = "gzhub_next"
NEXT_PATH = re.compile(r"/play(/[A-Za-z0-9/_-]{0,80})?")  # (where signing in may go on to: the Play pages only)
NEXT_AGE = 900


def manifest(config, guest=False):
    """The manifest a browser reads: the hub's own, or a guest's."""
    prefix = config.prefix
    name = getattr(config, "name", "") or "GZreader hub"
    icons = [{"src": "%s/static/icons/%s" % (prefix, file), "sizes": ICONS[file], "type": "image/png", "purpose": purpose}
             for file, purpose in (("icon-192.png", "any"), ("icon-512.png", "any"), ("icon-maskable-512.png", "maskable"))]
    out = {"id": prefix + ("/join" if guest else "/"), "name": ("%s games" % name) if guest else name,
           "short_name": "GZ games" if guest else "GZreader", "lang": "en", "dir": "ltr",
           "description": "Play games on %s with a code, no account needed." % name if guest else "Games, Kindles and settings on %s." % name,
           "start_url": prefix + ("/join" if guest else "/play"), "scope": prefix + "/", "display": "standalone",
           "background_color": BACKGROUND, "theme_color": THEME, "icons": icons}
    if not guest:
        out["shortcuts"] = [{"name": "Play", "url": prefix + "/play"}, {"name": "Join a game with a code", "short_name": "Join", "url": prefix + "/join"}]
    return json.dumps(out, separators=(",", ":"))


def head(config, guest=False):
    """What a page's <head> says of it: the manifest, the icons, and iOS's own names for the same."""
    from .pages import escape
    prefix = escape(config.prefix)
    title = "GZ games" if guest else "GZreader"
    return ('<link rel="manifest" href="%s%s/manifest.webmanifest">'
            '<meta name="theme-color" content="%s">'
            '<link rel="icon" type="image/png" sizes="192x192" href="%s/static/icons/icon-192.png">'
            '<link rel="apple-touch-icon" href="%s/static/icons/apple-touch-icon.png">'
            '<meta name="mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-capable" content="yes">'
            '<meta name="apple-mobile-web-app-title" content="%s"><meta name="apple-mobile-web-app-status-bar-style" content="default">'
            % (prefix, "/join" if guest else "", THEME, prefix, prefix, title))


def for_guest(config, html):
    """A page for people without a Kindle (/join, a guest's): its head names the guest's manifest, which opens at /join."""
    return html.replace(head(config), head(config, guest=True), 1)


def static_file(name):
    with open(os.path.join(HERE, "static", name), "rb") as handle:
        return handle.read()


def serve(handler, path):
    """The manifests, the icons and the worker (GET, before signing in). True when `path` was one of them."""
    config = handler.hub.config
    if path in ("/manifest.webmanifest", "/join/manifest.webmanifest"):
        handler.reply(200, manifest(config, guest=path.startswith("/join/")), "application/manifest+json; charset=utf-8", cache="no-cache")
        return True
    if path == "/sw.js":
        # (asked for again each time a page registers it: a new hub's worker takes over at once. A worker's policy is
        # the one its script comes with: it may ask the hub for the page it was asked for, and nothing else)
        handler.reply(200, static_file("sw.js"), "text/javascript; charset=utf-8", cache="no-cache", policy="default-src 'none'; connect-src 'self'")
        return True
    icon = ICON_PATH.fullmatch(path)
    if icon:
        if icon.group(1) not in ICONS:
            handler.reply(404, "Not found", "text/plain; charset=utf-8")
        else:
            handler.reply(200, static_file(os.path.join("icons", icon.group(1))), "image/png", cache="public, max-age=604800")
        return True
    return False


# ---------------------------------------------------------------- signing in, then on to where the app opens
def next_cookie(config, path):
    """A signed-out visit to a Play page: remembered for a quarter of an hour, so signing in goes on to it. The header
    to set, or None for any other page."""
    if not NEXT_PATH.fullmatch(path or ""):
        return None
    parts = ["%s=%s" % (NEXT_COOKIE, path), "Path=%s/" % config.prefix, "HttpOnly", "SameSite=Lax", "Max-Age=%d" % NEXT_AGE]
    if config.secure:
        parts.append("Secure")
    return ("Set-Cookie", "; ".join(parts))


def next_path(handler):
    """(where to go on to after signing in, the header that forgets it): ("/", None) when nothing was remembered."""
    from http.cookies import SimpleCookie
    config = handler.hub.config
    try:
        jar = SimpleCookie(handler.headers.get("Cookie") or "")
    except Exception:
        return "/", None
    if NEXT_COOKIE not in jar:
        return "/", None
    value = jar[NEXT_COOKIE].value
    forget = ("Set-Cookie", "%s=; Path=%s/; HttpOnly; SameSite=Lax; Max-Age=0" % (NEXT_COOKIE, config.prefix))
    return (value if NEXT_PATH.fullmatch(value) else "/"), forget
