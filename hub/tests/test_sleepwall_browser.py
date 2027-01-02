#!/usr/bin/env python3
"""Customization → Sleep and wallpaper in a real browser (Chromium, through Playwright).

A person's Home background and sleep screen, the same on all their Kindles
(gzhub/sleepwall.py): a manager chooses a wallpaper among the hub's packs,
fades it, turns off inverting it in dark mode, picks a sleep screen and its
pictures, uploads a photo of his own (made to fit in the browser, then used),
is told when a Kindle changed them meanwhile, and sets another person's. A
member's page is hers alone. Each step is checked on the page and in what the
Kindles are then given at check-in.

    python3 hub/tests/test_sleepwall_browser.py      (needs: pip install playwright; playwright install chromium)
    python3 hub/tests/test_sleepwall_browser.py --shots <folder>     also saves pictures of the page
"""
import json
import os
import re
import struct
import sys
import tempfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("sleep and wallpaper browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import Client, start_hub  # noqa: E402
from gzhub import solo  # noqa: E402

passed = failed = 0
SHOTS = sys.argv[sys.argv.index("--shots") + 1] if "--shots" in sys.argv else None


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL " + what)


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def photo(width, height):
    """A colour picture with a slope of shades in it (RGB)."""
    rows = b"".join(b"\x00" + b"".join(bytes(((x * 255) // width, (y * 255) // height, 90)) for x in range(width)) for y in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def main():
    tmp = tempfile.TemporaryDirectory()
    hub, server, log = start_hub(tmp.name)
    port = server.server_address[1]
    base = "http://127.0.0.1:%d" % port
    web = Client(port)
    web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
    will = hub.db.user_by_name("will")["id"]
    web.post("/people/add", {"csrf": web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
    maya = hub.db.user_by_name("maya")["id"]
    maya_web = Client(port)
    maya_web.post("/login", {"username": "maya", "password": "another long one"})

    def enrol(client, name):
        _s, text, _h = client.post("/devices/add", {"csrf": client.csrf()})
        code = re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)
        return Client(port).api("/api/v1/enrol", {"code": code, "name": name, "model": "Kindle Scribe", "version": "1"})[1]["token"]

    his, hers = enrol(web, "Will's Kindle"), enrol(maya_web, "Maya's Kindle")

    def kept(person):
        """The person's document as their Kindles are given it at check-in (a Kindle that has none yet), unpacked."""
        token = his if person == will else hers
        answer = Client(port).api("/api/v1/checkin", {"state": {"wallpaper": {"rev": 0}}}, token)[1]["state"]["wallpaper"]
        return solo.unpack(answer["value"]["data"]) if "value" in answer else None, answer["rev"]

    def slugs(token):
        _s, text, _h = Client(port).request("GET", "/api/v1/wallpapers/index.json", headers={"Authorization": "Bearer " + token})
        return [pack["slug"] for pack in json.loads(text)["packs"]]

    with sync_playwright() as play:
        browser = play.chromium.launch()
        context = browser.new_context(viewport={"width": 1100, "height": 1000})
        context.add_cookies([{"name": "gzhub_session", "value": web.cookie, "url": base}])
        page = context.new_page()
        problems = []
        page.on("console", lambda msg: problems.append(msg.text) if msg.type == "error" else None)
        page.on("pageerror", lambda err: problems.append(str(err)))
        popups = []
        page.on("dialog", lambda dialog: (popups.append(dialog.message), dialog.dismiss()))

        def shot(name, on=None):
            if SHOTS:
                os.makedirs(SHOTS, exist_ok=True)
                (on or page).screenshot(path=os.path.join(SHOTS, name + ".png"), full_page=True)

        def says(words, on=None):
            on = on or page
            try:
                on.wait_for_function("(w) => { const n = document.querySelector('#sleepwall .say'); return !!n && n.textContent.includes(w); }", arg=words, timeout=20000)
            except Exception:
                print("  (waited for %r; the page says %r; its errors: %r)" % (words, on.inner_text("#sleepwall"), problems))
                raise

        def pictures_loaded(on=None):
            try:
                (on or page).wait_for_function("() => Array.from(document.querySelectorAll('#sleepwall img')).every(i => i.complete && i.naturalWidth > 0)", timeout=20000)
                return True
            except Exception:
                return False

        # the page: Customization's first sub-tab; nothing sent by a Kindle yet; the hub's two wallpaper packs to choose from
        page.goto(base + "/sleep-and-wallpaper")
        page.wait_for_selector("#sleepwall .pic img")
        check(page.locator("header .tab.on").inner_text().strip() == "Customization" and page.locator(".subtab.on").inner_text().strip() == "Sleep and wallpaper"
              and page.locator(".subtab").count() == 7
              and page.locator('.subtab[href$="/card-themes"]').inner_text().strip() == "Card themes" and page.locator('.subtab').first.inner_text().strip() == "Sleep and wallpaper",
              "Customization opens on Sleep and wallpaper, the first of its seven sub-tabs (a manager's)")
        check(page.locator("#sleepwall .pic:not(.add)").count() == 10 and page.locator("#sw-upload").count() == 1
              and "No wallpaper" in page.inner_text("#sleepwall .frame") and page.is_checked("#sleepwall input[value=none]")
              and "haven't sent their settings yet" in page.inner_text("#sleepwall"),
              "Home background: no wallpaper yet; + Upload pictures…, then the hub's ten wallpapers to choose from")
        check(pictures_loaded(), "the wallpapers' tiles show")
        check(page.locator("#sleepwall .mode.on").get_attribute("data-mode") == "auto" and page.locator("#sleepwall .mode").count() == 8
              and page.is_disabled("#sw-source") is False and page.eval_on_selector("#sw-source", "s => s.value") == "folder",
              "Sleep screen: GZreader's own (cover while reading, a picture elsewhere), its pictures from the Kindle's screensavers folder")
        shot("1-first")

        # a wallpaper of the hub's chosen; faded; not inverted in dark mode
        page.click('#sleepwall .pic[data-pack="desk"] >> nth=1')
        says("Saved: your Kindles take it at their next check-in.")
        doc, rev = kept(will)
        desk_two = page.get_attribute('#sleepwall .pic[data-pack="desk"] >> nth=1', "data-id")
        check(doc["home"]["pic"] == "pack" and doc["home"]["pack"] == "desk" and doc["home"]["id"] == desk_two and rev == 1
              and page.locator('#sleepwall .pic.on').get_attribute("data-id") == desk_two and page.is_checked("#sleepwall input[value=pack]"),
              "a wallpaper clicked: chosen, saved, and what his Kindles are given (version 1)")
        check(pictures_loaded() and page.locator("#sleepwall .frame img").count() == 1, "…the frame shows it behind Home's shelves")
        page.eval_on_selector("#sw-opacity", "r => { r.value = '60'; r.dispatchEvent(new Event('input')); r.dispatchEvent(new Event('change')); }")
        says("Saved")
        check(kept(will)[0]["home"]["opacity"] == 60 and page.eval_on_selector("#sleepwall .frame img", "i => i.style.opacity") == "0.6"
              and "60%" in page.inner_text("#sleepwall .row"), "Opacity moved to 60%: saved, and the frame shows it faded")
        # (two changes at once: Invert with dark mode off, and the sleep screen A picture; the second waits for the first)
        page.uncheck("#sw-invert")
        page.click('#sleepwall .mode[data-mode="random_image"]')
        page.wait_for_selector('#sleepwall .mode.on[data-mode="random_image"]')
        says("Saved")
        doc = kept(will)[0]
        check(doc["home"]["invert"] is False and doc["sleep"]["mode"] == "random_image" and not page.is_checked("#sw-invert"),
              "Invert with dark mode off, and A picture chosen straight after: both saved, one after the other")

        # the sleep screen's pictures: one of the hub's wallpaper packs
        page.select_option("#sw-source", "hub:paper-cloth")
        says("Saved")
        doc = kept(will)[0]
        check(doc["sleep"] == {"mode": "random_image", "source": "hub", "pack": "paper-cloth"}, "A picture, from the Paper and cloth pack: saved %r" % doc["sleep"])
        page.click('#sleepwall .mode[data-mode="cover"]')
        page.wait_for_selector('#sleepwall .mode.on[data-mode="cover"]')
        check(page.is_disabled("#sw-source") and kept(will)[0]["sleep"]["mode"] == "cover", "Book cover: saved; Pictures from has nothing to say then")
        shot("2-chosen")

        # a photo of his own: made to fit here, kept in his own pack, and used
        with tempfile.TemporaryDirectory() as folder:
            lake = os.path.join(folder, "lake at dawn.png")
            with open(lake, "wb") as handle:
                handle.write(photo(900, 600))
            page.set_input_files("#sw-files", lake)
            says("1 picture added to Your pictures.")
        says("Saved")
        doc = kept(will)[0]
        own = [one for one in hub.wallpapers.packs((will, False))]
        check(len(own) == 1 and own[0]["name"] == "Your pictures" and doc["home"]["pack"] == own[0]["slug"] and doc["home"]["opacity"] == 60
              and hub.wallpapers.items(own[0]["id"])[0]["file"] == doc["home"]["id"] and hub.wallpapers.items(own[0]["id"])[0]["tile_file"],
              "Upload pictures…: the photo is kept in his own pack Your pictures (with a tile) and is his wallpaper now")
        item = hub.wallpapers.items(own[0]["id"])[0]
        check((item["type"], item["w"], item["h"]) == ("jpg", 1072, 1448), "…made a JPEG the size of a screen (1072 x 1448)")
        check(own[0]["slug"] in slugs(his) and own[0]["slug"] not in slugs(hers), "his Kindles can download his pictures; hers can't")
        check(pictures_loaded() and page.locator("#sleepwall .packname").first.inner_text().startswith("Your pictures"),
              "his pictures first on the page, and the photo shows")
        shot("3-own-photo")

        # his Kindle changed them meanwhile: the page is told, and shows what the Kindle has
        _doc, rev = kept(will)
        mine = dict(kept(will)[0], home={"pic": "none", "opacity": 100, "invert": True})
        Client(port).api("/api/v1/checkin", {"state": {"wallpaper": {"rev": rev, "value": {"v": 1, "data": solo.pack(mine)}}}}, his)
        page.click('#sleepwall .pic[data-pack="paper-cloth"] >> nth=0')
        says("changed on a Kindle meanwhile")
        check(page.is_checked("#sleepwall input[value=none]") and "No wallpaper" in page.inner_text("#sleepwall .frame") and kept(will)[0]["home"]["pic"] == "none",
              "a change made on his Kindle meanwhile: the page says so and shows the Kindle's (no wallpaper); nothing of either lost")
        page.click('#sleepwall .pic[data-pack="paper-cloth"] >> nth=0')
        says("Saved")
        check(kept(will)[0]["home"]["pack"] == "paper-cloth", "chosen again: saved on top of the Kindle's")

        # a manager sets another person's: Whose
        page.select_option('select[name="person"]', str(maya))
        page.click("form.tools button")
        page.wait_for_selector("#sleepwall .pic img")
        check("Maya's Kindles" in page.inner_text("main")
              and page.eval_on_selector_all("#sleepwall .packname", "els => els.map(e => e.textContent)") == ["Your picturesMaya's", "Desk", "Paper and cloth"],
              "Whose: Maya's page: room for her own pictures, then the household's; his own aren't offered")
        page.click('#sleepwall .pic[data-pack="desk"] >> nth=0')
        says("Saved: Maya's Kindles take it at their next check-in.")
        check(kept(maya)[0]["home"]["pack"] == "desk" and kept(will)[0]["home"]["pack"] == "paper-cloth", "saved for her; his are as they were")
        check("will changed Maya's sleep and wallpaper settings." in [row["text"] for row in hub.db.activity()], "…and in the activity log as his doing")

        # her own page: hers alone
        theirs = browser.new_context(viewport={"width": 390, "height": 900}, device_scale_factor=2)
        theirs.add_cookies([{"name": "gzhub_session", "value": maya_web.cookie, "url": base}])
        mpage = theirs.new_page()
        mpage.on("pageerror", lambda err: problems.append(str(err)))
        mpage.goto(base + "/sleep-and-wallpaper")
        mpage.wait_for_selector("#sleepwall .pic img")
        check(mpage.locator('select[name="person"]').count() == 0 and mpage.locator(".subtab").count() == 6
              and mpage.locator('.subtab[href$="/card-themes"]').inner_text().strip() == "Card themes"
              and mpage.locator('#sleepwall .pic.on').get_attribute("data-pack") == "desk",
              "her page (a phone's width): no Whose, six sub-tabs (no Daily paper), the wallpaper he chose for her")
        check(mpage.evaluate("() => document.documentElement.scrollWidth <= window.innerWidth + 1"), "…nothing wider than the phone")
        shot("4-her-phone", mpage)
        theirs.close()
        others = [line for line in problems if "Failed to load resource" not in line]
        check(others == [], "no script errors %r" % others)
        check(popups == [], "nothing asked in pop-ups %r" % popups)
        browser.close()

    logged = "\n".join(log)
    check("wallpaper: a person's sleep and wallpaper settings were changed at the hub" in logged and "lake" not in logged.lower(),
          "the hub's log says the settings changed, with no names of pictures")
    server.shutdown()
    tmp.cleanup()
    print("sleep and wallpaper browser test: %d passed, %d failed" % (passed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
