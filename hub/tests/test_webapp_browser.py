#!/usr/bin/env python3
"""The hub's pages as an app on a phone's home screen, in a real browser (Chromium, through Playwright;
gzhub/webapp.py, static/sw.js).

A phone opens Play: the browser reads the manifest and finds nothing against installing it; the page starts the hub's
worker and nothing the policy refuses is logged. With the hub out of reach, a page asked for says so (the worker's own
line) in place of the browser's error, and comes back once the hub does. The same for a guest's /join page, with the
guest's manifest.

    python3 hub/tests/test_webapp_browser.py      (needs: pip install playwright; playwright install chromium)
    python3 hub/tests/test_webapp_browser.py --shots <folder>     also saves pictures of the page
"""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("home-screen app browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import Client, start_hub  # noqa: E402

passed = failed = 0
SHOTS = sys.argv[sys.argv.index("--shots") + 1] if "--shots" in sys.argv else None


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL " + what)


def main():
    tmp = tempfile.TemporaryDirectory()
    hub, server, _log = start_hub(tmp.name)
    port = server.server_address[1]
    base = "http://127.0.0.1:%d" % port
    web = Client(port)
    web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
    with sync_playwright() as play:
        browser = play.chromium.launch()
        phone = browser.new_context(viewport={"width": 390, "height": 844}, device_scale_factor=2, is_mobile=True, has_touch=True)
        said = []
        page = phone.new_page()
        page.on("console", lambda m: said.append(m.text) if m.type in ("error", "warning") else None)
        # signed out at Play (where the app opens): sign in, and on to Play
        page.goto(base + "/play")
        check(page.url == base + "/login", "signed out at Play: the sign-in page (%s)" % page.url)
        page.fill("input[name=username]", "will")
        page.fill("input[name=password]", "a long password")
        page.click("button[type=submit], form.card button")
        page.wait_for_selector("#play")
        check(page.url == base + "/play", "signed in: on to Play, where the app opens (%s)" % page.url)
        # the manifest as the browser reads it, and what it has against installing the page: nothing
        cdp = phone.new_cdp_session(page)
        manifest = cdp.send("Page.getAppManifest")
        parsed = json.loads(manifest.get("data") or "{}")
        check(manifest.get("url") == base + "/manifest.webmanifest" and not manifest.get("errors"), "the browser reads the manifest: no errors (%r)" % manifest.get("errors"))
        check(parsed.get("start_url") == "/play" and parsed.get("display") == "standalone" and len(parsed.get("icons", [])) == 3, "it opens at Play, in a window of its own, with three icons")
        # the page's own worker (127.0.0.1 counts as secure, as https does)
        page.wait_for_function("navigator.serviceWorker.controller !== null || navigator.serviceWorker.ready.then(function () { return true; })", timeout=15000)
        scope = page.evaluate("navigator.serviceWorker.ready.then(function (r) { return r.scope; })")
        check(scope == base + "/", "the worker is the hub's, over all its pages (%s)" % scope)
        errors = cdp.send("Page.getInstallabilityErrors").get("installabilityErrors", [])
        # (a browser with no screen may still say it can't show the prompt itself: that isn't the page's)
        mine = [e for e in errors if e.get("errorId") not in ("in-incognito", "not-from-secure-origin", "pipeline-restarted", "platform-not-supported-on-android")]
        check(not mine, "nothing against installing it: %r" % mine)
        check(not [t for t in said if "Content Security Policy" in t or "manifest" in t.lower() or "icon" in t.lower()],
              "nothing the policy refuses, and no trouble with the manifest or its icons: %r" % said)
        if SHOTS:
            page.screenshot(path=os.path.join(SHOTS, "webapp-play-phone.png"))
        # the hub out of reach: a page asked for says so, and Try again brings it back
        page.reload()
        page.wait_for_selector("#play")
        phone.set_offline(True)
        try:
            page.goto(base + "/play", wait_until="domcontentloaded")
        except Exception as err:  # (without the worker the browser's own error comes up: said below)
            check(False, "with the hub out of reach the worker answers (%s)" % type(err).__name__)
        check("The hub can't be reached" in page.content(), "with the hub out of reach: the page says so")
        if SHOTS:
            page.screenshot(path=os.path.join(SHOTS, "webapp-offline-phone.png"))
        phone.set_offline(False)
        page.click("a:has-text('Try again')")
        page.wait_for_selector("#play")
        check(page.url == base + "/play", "Try again, with the hub back: Play")
        # a form sent is left alone by the worker: signing out works
        page.click("button[aria-label='Sign out']")
        page.wait_for_url(base + "/login")
        check(True, "a form (Sign out) goes through as before")
        # a guest's page: the guest's manifest (it opens at /join)
        guest = browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True)
        gpage = guest.new_page()
        gpage.goto(base + "/join")
        gpage.wait_for_selector("#join")
        gman = guest.new_cdp_session(gpage).send("Page.getAppManifest")
        gparsed = json.loads(gman.get("data") or "{}")
        check(gman.get("url") == base + "/join/manifest.webmanifest" and gparsed.get("start_url") == "/join" and not gman.get("errors"),
              "a guest's page: its own manifest, opening at /join")
        browser.close()
    server.shutdown()
    server.server_close()
    hub.db.close()
    tmp.cleanup()
    print("home-screen app browser test: %d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
