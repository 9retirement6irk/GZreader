#!/usr/bin/env python3
"""A member connecting a service themselves, in a real browser (Chromium, through Playwright).

On her own page, Maya types her Immich address and key; the page's script (static/connect.js) seals them in the
browser for her Kindle's own key. The hub hands the sealed sign-in to her Kindle in a check-in's answer, and
GZreader's own code on the Kindle's side (gzreader_hubvault.lua, run with luajit) opens exactly what was typed.
Nothing readable reaches the hub; another key opens nothing.

    python3 hub/tests/test_connect_browser.py      (needs: pip install playwright; playwright install chromium; luajit)
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("connect browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import Client, start_hub  # noqa: E402

SECRET = "IMMICH-MAYAS-KEY-0123456789"
FEED_KEY = "FEED-KEY-MAYA-987"
FEED = "https://news.example.com/feed.xml?key=" + FEED_KEY
HERE = os.path.dirname(os.path.abspath(__file__))
PLUGIN = os.path.join(HERE, "..", "..", "plugins", "gzreader.koplugin")
SIDE = os.path.join(HERE, "kindle_side.lua")
passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL " + what)


def lua(*args):
    return subprocess.run(["luajit", SIDE, PLUGIN] + list(args), capture_output=True, text=True)


def main():
    if not shutil.which("luajit"):
        print("connect browser test: skipped (no luajit)")
        return 0
    tmp = tempfile.TemporaryDirectory()
    hub, server, log = start_hub(tmp.name)
    port = server.server_address[1]
    base = "http://127.0.0.1:%d" % port
    web = Client(port)
    web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
    web.post("/people/add", {"csrf": web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long password"})
    maya = hub.db.user_by_name("maya")["id"]
    _s, text, _h = web.post("/devices/add", {"csrf": web.csrf(), "person": str(maya)})
    code = re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)
    kpriv, kpub = lua("keypair").stdout.split()
    _s, kindle = Client(port).api("/api/v1/enrol", {"code": code, "name": "Maya's Kindle", "model": "Kindle Scribe", "version": "1", "pubkey": kpub})
    device = kindle["device"]["id"]
    member = Client(port)
    member.post("/login", {"username": "maya", "password": "another long password"})

    with sync_playwright() as play:
        browser = play.chromium.launch()
        context = browser.new_context()
        context.add_cookies([{"name": "gzhub_session", "value": member.cookie, "url": base}])
        page = context.new_page()
        page.set_default_timeout(60000)
        problems = []
        page.on("pageerror", lambda err: problems.append(str(err)))
        page.goto(base + "/users/%d?s=photos" % maya)
        panel = page.locator('[data-panel="%d:photos"]' % maya)
        check("Not connected on any of your Kindles." in panel.inner_text() and "Maya's Kindle" in panel.inner_text(),
              "her Photos: not connected, and the form says it goes to her Kindle")
        block = panel.locator('[data-connect="immich"]')
        block.get_by_text("Send to my Kindles").click()
        check("Fill in every box" in block.locator("[data-status]").inner_text(), "nothing typed: nothing sent")
        block.locator('[data-field="server"]').fill("photos.example.com")
        block.locator('[data-field="key"]').fill(SECRET)
        check(block.locator('[data-field="key"]').get_attribute("type") == "password", "the key is typed hidden")
        block.get_by_text("Send to my Kindles").click()
        page.wait_for_function("() => document.querySelector('[data-connect=\"immich\"] [data-status]').textContent.includes('Sent to')")
        check("Sent to \u201cMaya's Kindle\u201d" in block.locator("[data-status]").inner_text() and block.locator('[data-field="key"]').input_value() == "",
              "sent to her Kindle, and the key's box emptied")
        # a feed for her own daily paper, from her Daily paper panel: locked the same way, for her Kindle alone
        page.goto(base + "/users/%d?s=paper" % maya)
        feed = page.locator('[data-panel="%d:paper"] [data-connect="paper_feed"]' % maya)
        feed.locator('[data-field="url"]').fill(FEED)
        feed.locator('[data-field="name"]').fill("Town Crier")
        feed.locator('[data-field="topic"]').fill("Around here")
        feed.get_by_text("Send to my Kindles").click()
        page.wait_for_function("() => document.querySelector('[data-connect=\"paper_feed\"] [data-status]').textContent.includes('Sent to')")
        check("Sent to \u201cMaya's Kindle\u201d" in feed.locator("[data-status]").inner_text(), "a feed for her own paper: sent to her Kindle from her Daily paper panel")
        check(not problems, "no script errors: %r" % problems)
        browser.close()

    # nothing readable at the hub
    hub.db.run("PRAGMA wal_checkpoint(FULL)")
    stored = b""
    for folder, _dirs, names in os.walk(tmp.name):
        for name in names:
            with open(os.path.join(folder, name), "rb") as handle:
                stored += handle.read()
    check(SECRET.encode() not in stored and SECRET not in "\n".join(log), "the hub has the key in neither its database, its files nor its log")
    check(FEED_KEY.encode() not in stored and FEED_KEY not in "\n".join(log), "…nor the feed's address (it carries a key)")

    # the Kindle's check-in: a connect action; GZreader's own code opens what was typed
    _s, answer = Client(port).api("/api/v1/checkin", {}, kindle["token"])
    feeds = [a for a in answer.get("actions", []) if a["action"] == "connect" and a["service"] == "paper_feed"]
    actions = [a for a in answer.get("actions", []) if a["action"] == "connect" and a["service"] != "paper_feed"]
    check(len(actions) == 1 and actions[0]["service"] == "immich", "her Kindle's next check-in carries one connect action, for Immich")
    check(len(feeds) == 1, "…and one with the feed for her paper")
    dump_feed = os.path.join(tmp.name, "feed.json")
    with open(dump_feed, "w") as handle:
        json.dump(feeds[0] if feeds else {}, handle)
    out = lua("offer", kpriv, kpub, str(device), dump_feed)
    opened = json.loads(out.stdout.strip()) if out.stdout.strip().startswith("{") else None
    check(opened == {"v": 1, "service": "paper_feed", "url": FEED, "name": "Town Crier", "topic": "Around here"},
          "gzreader_hubvault.lua opens the feed as typed: %s %s" % (out.stdout.strip()[:120], out.stderr.strip()[:200]))
    dump = os.path.join(tmp.name, "offer.json")
    with open(dump, "w") as handle:
        json.dump(actions[0], handle)
    out = lua("offer", kpriv, kpub, str(device), dump)
    opened = json.loads(out.stdout.strip()) if out.stdout.strip().startswith("{") else None
    check(opened == {"v": 1, "service": "immich", "server": "https://photos.example.com", "key": SECRET},
          "gzreader_hubvault.lua opens exactly what was typed (the address made https://): %s %s" % (out.stdout.strip()[:120], out.stderr.strip()[:200]))
    wrong = lua("keypair").stdout.split()
    check(lua("offer", wrong[0], wrong[1], str(device), dump).stdout.strip() == "NOT OPENED", "another key opens nothing")
    check(lua("offer", kpriv, kpub, str(device + 1), dump).stdout.strip() == "NOT OPENED", "…nor this key as another Kindle")

    server.shutdown()
    server.server_close()
    hub.db.close()
    tmp.cleanup()
    print("%d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
