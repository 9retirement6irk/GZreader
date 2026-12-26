#!/usr/bin/env python3
"""The hub's Stickers page in a real browser (Chromium, through Playwright).

The page is its script: the Kindle's sticker window to edit, a tab a pack.
A manager sees GZreader's packs, drags a sticker to another place with the
mouse, makes a pack, uploads an SVG and a PNG into it, renames, moves a
sticker to another pack by dropping it on its tab, drags a tab, removes a
sticker and a pack and puts GZreader's packs back. Each step is checked on
the page and in what a device is then served.

    python3 hub/tests/test_stickers_browser.py      (needs: pip install playwright; playwright install chromium)
    python3 hub/tests/test_stickers_browser.py --shots <folder>     also saves pictures of the page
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
    print("stickers browser test: skipped (Playwright isn't installed)")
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


def png(width, height, rgba=(240, 120, 40, 255)):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    rows = b"".join(b"\x00" + bytes(rgba) * width for _ in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


SVG = b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50"><rect width="100" height="50" rx="8" fill="#2f9e5b"/></svg>'
BAD_SVG = b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><script>alert(1)</script></svg>'


def main():
    tmp = tempfile.TemporaryDirectory()
    hub, server, log = start_hub(tmp.name)
    port = server.server_address[1]
    base = "http://127.0.0.1:%d" % port
    web = Client(port)
    web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
    _s, text, _h = web.post("/devices/add", {"csrf": web.csrf()})
    code = re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)
    _s, joined = Client(port).api("/api/v1/enrol", {"code": code, "name": "Kitchen Kindle", "model": "Kindle Scribe", "version": "1"})

    def served():
        """The library as a device is served it: { pack name: [sticker names] } in order, and its rev."""
        _s, text, _h = Client(port).request("GET", "/api/v1/stickers/index.json", headers={"Authorization": "Bearer " + joined["token"]})
        index = json.loads(text)
        return [(pack["name"], [item["name"] for item in pack["items"]]) for pack in index["packs"]], index["rev"], index

    with sync_playwright() as play:
        browser = play.chromium.launch()
        context = browser.new_context(viewport={"width": 1100, "height": 900})
        context.add_cookies([{"name": "gzhub_session", "value": web.cookie, "url": base}])
        page = context.new_page()
        problems = []
        page.on("console", lambda msg: problems.append(msg.text) if msg.type == "error" else None)
        page.on("pageerror", lambda err: problems.append(str(err)))
        popups = []  # (the page asks nothing in pop-ups any more: names are typed where they are, removals asked there)
        page.on("dialog", lambda dialog: (popups.append(dialog.message), dialog.dismiss()))

        def inline(selector, text):
            """Click `selector` (a name, + New pack, Rename pack, New sub-pack…), type `text` in the box that opens there, Enter."""
            page.click(selector)
            box = page.locator("#stickers input.inline-edit")
            box.wait_for()
            box.fill(text)
            box.press("Enter")


        def shot(name):
            if SHOTS:
                os.makedirs(SHOTS, exist_ok=True)
                page.screenshot(path=os.path.join(SHOTS, name + ".png"), full_page=True)

        def says(words):
            try:
                page.wait_for_function("(w) => { const n = document.querySelector('#stickers .say'); return !!n && n.textContent.includes(w); }", arg=words, timeout=15000)
            except Exception:
                print("  (waited for %r; the page says %r; its errors: %r)" % (words, page.inner_text("#stickers"), problems))
                raise

        def names():
            return page.eval_on_selector_all("#stickers .cell .name", "els => els.map(e => e.textContent)")

        def tabs():
            return page.eval_on_selector_all("#stickers .tabx", "els => els.map(e => e.textContent)")

        def drag(source, target, where="left"):
            """A mouse drag from the middle of `source` to the left or right part of `target`."""
            a, b = page.locator(source).bounding_box(), page.locator(target).bounding_box()
            page.mouse.move(a["x"] + a["width"] / 2, a["y"] + a["height"] / 2)
            page.mouse.down()
            x = b["x"] + b["width"] * (0.25 if where == "left" else 0.75)
            page.mouse.move(x - 4, b["y"] + b["height"] / 2, steps=6)
            page.mouse.move(x, b["y"] + b["height"] / 2, steps=3)
            page.mouse.up()

        page.goto(base + "/stickers")
        page.wait_for_selector("#stickers .cell")
        packs, rev0, index = served()
        check(tabs() == ["Whimsy", "Neon dream", "Planner", "Kid Pix", "+ New pack"] and len(names()) == 21 and names()[:3] == ["Rainbow", "Sun", "Cloud"]
              and page.inner_text("#stickers h1") == "Stickers" and page.locator("header .tab.on").inner_text().strip() == "Customization"
              and page.locator(".subtab.on").inner_text().strip() == "Stickers" and page.locator(".subtab").count() == 7
              and page.locator('.subtab[href$="/card-themes"]').inner_text().strip() == "Card themes",
              "the page: the Kindle's sticker window, a tab a pack (GZreader's three), Kid Pix, + New pack; Whimsy's 21 stickers")
        check([(name, len(items)) for name, items in packs] == [("Whimsy", 21), ("Neon dream", 15), ("Planner", 17)],
              "…and a device is served the same packs")
        try:
            page.wait_for_function("() => Array.from(document.querySelectorAll('#stickers .cell img')).slice(0, 6).every(i => i.complete && i.naturalWidth > 0)", timeout=20000)
            loaded = True
        except Exception:
            loaded = False
        check(loaded, "the stickers' pictures show (the hub's own files)")
        shot("1-whimsy")

        # drag with the mouse: the third sticker to the front; the first behind the fourth
        drag("#stickers .cell:nth-child(3)", "#stickers .cell:nth-child(1)", "left")
        says("Order saved")
        check(names()[:4] == ["Cloud", "Rainbow", "Sun", "Star"], "a sticker dragged with the mouse onto the first one's left half: it's first now %r" % names()[:4])
        drag("#stickers .cell:nth-child(1)", "#stickers .cell:nth-child(4)", "right")
        page.wait_for_function("() => document.querySelector('#stickers .cell .name').textContent === 'Rainbow'")
        check(names()[:5] == ["Rainbow", "Sun", "Star", "Cloud", "Heart"], "…and dragged onto the fourth one's right half: it goes after it %r" % names()[:5])
        packs, rev1, _i = served()
        check(packs[0][1][:5] == ["Rainbow", "Sun", "Star", "Cloud", "Heart"] and rev1 > rev0, "the new order is what a device is served, and the library's number went up")

        # a new pack, with an SVG and a PNG uploaded into it
        inline("#stickers .tabx.new", "  Our family  ")
        says("Pack made")
        check(tabs()[:4] == ["Whimsy", "Neon dream", "Planner", "Our family"] and page.inner_text("#stickers .tabx.on") == "Our family" and names() == [],
              "+ New pack asks its name: a new tab after the others, shown, empty")
        page.set_input_files("#stk-files", [{"name": "green_card.svg", "mimeType": "image/svg+xml", "buffer": SVG},
                                            {"name": "orange-dot.png", "mimeType": "image/png", "buffer": png(40, 80)},
                                            {"name": "sneaky.svg", "mimeType": "image/svg+xml", "buffer": BAD_SVG},
                                            {"name": "notes.txt", "mimeType": "text/plain", "buffer": b"hello"},
                                            {"name": "huge.png", "mimeType": "image/png", "buffer": png(700, 700) + b"\x00" * (1024 * 1024)}])
        says("2 stickers added")
        said = page.inner_text("#stickers .say")
        check(names() == ["Green card", "Orange dot"] and "sneaky.svg" in said and "scripts" in said and "notes.txt" in said and "SVG or PNG" in said
              and "huge.png: That file is too big" in said,
              "an SVG and a PNG uploaded: both in the pack, named from their files; an SVG with a script, a text file and a file over 1 MB refused, and said why")
        packs, _r, index = served()
        ours = index["packs"][3]
        check(ours["slug"] == "our-family" and [(i["type"], i["w"], i["h"]) for i in ours["items"]] == [("svg", 72, 36), ("png", 36, 72)],
              "…served to devices with their kind and their size on the page (the longer side 72)")
        _s, body, headers = Client(port).request("GET", "/api/v1/stickers/files/%s.svg" % ours["items"][0]["id"], headers={"Authorization": "Bearer " + joined["token"]})
        check(body.encode() == SVG, "…and the file a device fetches is the file that was uploaded")
        try:
            page.wait_for_function("() => Array.from(document.querySelectorAll('#stickers .cell img')).every(i => i.complete && i.naturalWidth > 0)", timeout=10000)
            shown = True
        except Exception:
            shown = False
        check(shown, "…and both show on the page")
        shot("2-own-pack")

        # rename a sticker (a click on its name) and the pack
        inline("#stickers .cell:nth-child(1) .name", "Thumbs up")
        page.wait_for_function("() => document.querySelector('#stickers .cell .name').textContent === 'Thumbs up'")
        inline("text=Rename pack", "Family")
        page.wait_for_function("() => document.querySelector('#stickers .tabx.on').textContent === 'Family'")
        check(names() == ["Thumbs up", "Orange dot"] and served()[0][3] == ("Family", ["Thumbs up", "Orange dot"]), "a sticker and the pack renamed")

        # a sticker dropped on another pack's tab moves there; a tab dragged changes the packs' order
        page.click("#stickers .tabx[data-pack='1']")
        page.wait_for_selector("#stickers .cell")
        drag("#stickers .cell:nth-child(2)", "#stickers .tabx:nth-child(4)", "left")
        says("Moved to Family")
        packs = served()[0]
        check(packs[3] == ("Family", ["Thumbs up", "Orange dot", "Sun"]) and len(packs[0][1]) == 20 and "Sun" not in names(),
              "a sticker dragged onto another pack's tab: moved into that pack (at its end)")
        drag("#stickers .tabx:nth-child(4)", "#stickers .tabx:nth-child(1)", "left")
        says("Order saved")
        check(tabs()[:4] == ["Family", "Whimsy", "Neon dream", "Planner"] and [name for name, _i in served()[0]] == ["Family", "Whimsy", "Neon dream", "Planner"],
              "a tab dragged onto the first: the packs' order changes, for devices too")

        # remove a sticker (its cross), a pack; Kid Pix can't be changed; GZreader's packs put back
        page.click("#stickers .tabx:nth-child(1)")
        page.wait_for_selector("#stickers .cell")
        page.hover("#stickers .cell:nth-child(2)")
        page.click("#stickers .cell:nth-child(2) .x")
        says("removed")
        check(names() == ["Thumbs up", "Sun"], "a sticker's cross removes it")
        page.click("#stickers .tabx.locked")
        check("Memos" in page.inner_text("#stickers .sheet") and page.locator("#stickers .cell").count() == 0 and page.locator("#stickers .bar").count() == 0
              and page.locator("#stickers .tabx.locked").get_attribute("draggable") is None,
              "Kid Pix: a tab that says its stickers come from Memos; nothing to upload, rename, remove or drag")
        shot("3-kidpix")
        page.click("#stickers .tabx[data-pack='3']")
        page.wait_for_selector("#stickers .cell")
        page.click("text=Remove pack")
        check("from the Kindles that downloaded it?" in page.inner_text("#stickers .inline-ask"), "Remove pack asks there, on the page (no pop-up)")
        page.click("#stickers .inline-ask .b.warn")
        says("Pack removed")
        check("Planner" not in tabs() and "Planner" in page.inner_text("#stickers .foot") and [name for name, _i in served()[0]] == ["Family", "Whimsy", "Neon dream"],
              "a pack of GZreader's removed (after asking): gone for devices; the page offers to put it back")
        page.click("text=Put GZreader's packs back")
        says("Put back")
        packs = served()[0]
        check(packs[3][0] == "Planner" and len(packs[3][1]) == 17 and len(packs[1][1]) == 20 and page.locator("#stickers .foot").count() == 0,
              "Put GZreader's packs back: Planner is there again as it comes; the edited Whimsy is left as it is")
        shot("4-after")

        # a member's own packs: their page shows only theirs; only their Kindles get them; a manager says whose a pack is
        web.post("/people/add", {"csrf": web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        maya = Client(port)
        maya.post("/login", {"username": "maya", "password": "another long one"})
        _s, text, _h = maya.post("/devices/add", {"csrf": maya.csrf()})
        _s, hers = Client(port).api("/api/v1/enrol", {"code": re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), "name": "Maya's Kindle",
                                                       "model": "Kindle Paperwhite", "version": "1"})

        def served_to(token):
            _s, text, _h = Client(port).request("GET", "/api/v1/stickers/index.json", headers={"Authorization": "Bearer " + token})
            return [pack["name"] for pack in json.loads(text)["packs"]]

        theirs = browser.new_context(viewport={"width": 900, "height": 800})
        theirs.add_cookies([{"name": "gzhub_session", "value": maya.cookie, "url": base}])
        mpage = theirs.new_page()
        mpage.on("pageerror", lambda err: problems.append(str(err)))
        mpage.goto(base + "/stickers")
        mpage.wait_for_selector("#stickers .tabx.new")
        check(mpage.eval_on_selector_all("#stickers .tabx", "els => els.map(e => e.textContent)") == ["+ New pack"]
              and "No sticker packs of your own yet" in mpage.inner_text("#stickers .sheet") and mpage.locator("#stickers .files").count() == 0
              and mpage.locator("#stickers .foot").count() == 0 and mpage.locator(".subtab").count() == 6
              and mpage.locator('.subtab[href$="/card-themes"]').inner_text().strip() == "Card themes" and "Your own sticker packs" in mpage.inner_text("main"),
              "a member's Stickers page: none of the household's packs, no Kid Pix, no files or putting back; six sub-tabs (no Daily paper)")
        mpage.click("#stickers .tabx.new")
        mpage.locator("#stickers input.inline-edit").fill("Maya's doodles")
        mpage.locator("#stickers input.inline-edit").press("Enter")
        mpage.wait_for_function("() => (document.querySelector('#stickers .say') || {}).textContent.includes('Pack made')")
        mpage.set_input_files("#stk-files", [{"name": "leaf.svg", "mimeType": "image/svg+xml", "buffer": SVG}])
        mpage.wait_for_function("() => (document.querySelector('#stickers .say') || {}).textContent.includes('1 sticker added')")
        try:
            mpage.wait_for_function("() => Array.from(document.querySelectorAll('#stickers .cell img')).every(i => i.complete && i.naturalWidth > 0)", timeout=10000)
            loaded = True
        except Exception:
            loaded = False
        check(loaded, "her sticker's picture shows on her page")
        check(mpage.locator("#whose").count() == 0 and served_to(hers["token"])[-1] == "Maya's doodles" and "Maya's doodles" not in served_to(joined["token"]),
              "she makes a pack and uploads into it: her Kindle gets it, the kitchen's doesn't; no Whose pack on her page")
        if SHOTS:
            mpage.screenshot(path=os.path.join(SHOTS, "4b-member.png"), full_page=True)
        page.reload()
        page.wait_for_selector("#stickers .tabx .whose")
        check(page.inner_text("#stickers .tabx:has(.whose) .whose") == "Maya's", "the manager's page: her pack, its tab marked Maya's")
        page.click("#stickers .tabx:has(.whose)")
        page.wait_for_selector("#whose")
        check(page.eval_on_selector("#whose", "s => s.options[s.selectedIndex].textContent") == "Maya's own"
              and page.eval_on_selector_all("#whose option", "os => os.map(o => o.textContent)") == ["Everyone's", "Your own", "Maya's own"],
              "Whose pack: Maya's own chosen; everyone's, or any person's own")
        page.select_option("#whose", "")
        says("is everyone's")
        check("Maya's doodles" in served_to(joined["token"]) and page.locator("#stickers .tabx .whose").count() == 0,
              "made everyone's: the kitchen's Kindle gets it too, and its tab isn't marked")
        page.select_option("#whose", label="Maya's own")
        says("is Maya's own now")
        check("Maya's doodles" not in served_to(joined["token"]) and served_to(hers["token"])[-1] == "Maya's doodles", "…and Maya's own again")
        shot("4c-whose")
        theirs.close()

        # sub-packs: made, filled by dragging, ordered by their headings, renamed, emptied by a move to another pack, taken away
        def section_names(group):
            sel = '#stickers .sub[data-group="%s"] .cell .name' % group
            return page.eval_on_selector_all(sel, "els => els.map(e => e.textContent)")

        def headings():
            return page.eval_on_selector_all("#stickers .sub .subname", "els => els.map(e => e.textContent)")

        def sections(n):
            page.wait_for_function("(n) => document.querySelectorAll('#stickers .sub').length === n", arg=n, timeout=15000)

        page.click("#stickers .tabx:has-text('Family')")
        page.wait_for_selector("#stickers .cell")
        two = names()
        inline("#new-subpack", "Weather")
        sections(2)
        inline("#new-subpack", "Hearts")
        sections(3)
        check(headings() == ["Not in a sub-pack", "Weather", "Hearts"] and page.locator("#stickers .sub[data-group] .subempty").count() == 2
              and "Sub-pack made" in page.inner_text("#stickers .say"),
              "New sub-pack (twice): a section each after the stickers in none, empty ones saying to drag stickers there %r" % headings())
        weather = page.get_attribute("#stickers .sub:nth-child(2)", "data-group")
        hearts = page.get_attribute("#stickers .sub:nth-child(3)", "data-group")
        drag('#stickers .sub[data-group=""] .cell:nth-child(1)', '#stickers .sub[data-group="%s"] .subempty' % weather)
        says("Put in “Weather”")
        drag('#stickers .sub[data-group=""] .cell:nth-child(1)', '#stickers .sub[data-group="%s"] .cell:nth-child(1)' % weather, "left")
        page.wait_for_function("(g) => document.querySelectorAll('#stickers .sub[data-group=\"' + g + '\"] .cell').length === 2", arg=weather, timeout=15000)
        check(section_names(weather) == [two[1], two[0]] and section_names("") == [] and page.locator('#stickers .sub[data-group=""] .subempty').count() == 1,
              "both stickers dragged into Weather: into its empty space, then the other before it %r" % section_names(weather))
        family = [one for one in served()[2]["packs"] if one["name"] == "Family"][0]
        check(family["groups"] == ["Weather", "Hearts"] and [(i["name"], i.get("group")) for i in family["items"]] == [(two[1], "Weather"), (two[0], "Weather")],
              "…what a device is served: Family's sub-packs in order, and each sticker's %r" % family)
        drag('#stickers .sub[data-group="%s"] .subhead' % hearts, '#stickers .sub[data-group="%s"] .subhead' % weather)
        says("Order saved")
        check(headings() == ["Not in a sub-pack", "Hearts", "Weather"], "a heading dragged onto another: the sub-packs' order %r" % headings())
        inline('#stickers .sub[data-group="%s"] .subname' % weather, "Sky")
        says("Renamed")
        family = [one for one in served()[2]["packs"] if one["name"] == "Family"][0]
        check("Sky" in headings() and family["groups"] == ["Hearts", "Sky"], "a sub-pack's name clicked: renamed, for devices too")
        drag('#stickers .sub[data-group="%s"] .cell:nth-child(1)' % weather, "#stickers .tabx:has-text('Neon dream')")
        says("Moved to Neon dream")
        neon = [one for one in served()[2]["packs"] if one["name"] == "Neon dream"][0]
        check(neon["items"][-1]["name"] == two[1] and "group" not in neon["items"][-1] and section_names(weather) == [two[0]],
              "a sticker in a sub-pack dragged onto another pack's tab: moved there, in no sub-pack")
        shot("5-subpacks")
        page.click('#stickers .sub[data-group="%s"] .subhead .x' % hearts)
        sections(2)
        check(headings() == ["Not in a sub-pack", "Sky"] and "taken away" in page.inner_text("#stickers .say"), "an empty sub-pack's cross takes it away")
        page.click('#stickers .sub[data-group="%s"] .subhead .x' % weather)
        check("stay in the pack" in page.inner_text("#stickers .inline-ask"), "a sub-pack with a sticker: its cross asks there first")
        page.click("#stickers .inline-ask .b.warn")
        page.wait_for_selector("#stickers .sheet > .grid")
        check(page.locator("#stickers .sub").count() == 0 and names() == [two[0]],
              "the last one taken away (after asking): its sticker stays in the pack, and the pack is one grid again")
        # packs as a file: the pack shown exported (a download), then imported twice: kept beside the one here, then in its place
        import io
        import zipfile
        page.click("#stickers .tabx[data-pack='1']")
        page.wait_for_selector("#stickers .cell")
        row = page.inner_text("#stickers .files")
        check("This pack" in row and "All sticker packs" in row and "Everything" in row and "Import a file" in row,
              "under the sheet: Export as a file (This pack, All sticker packs, Everything) and Import a file…")
        with page.expect_download() as got:
            page.click("#stickers .files a[data-export='pack']")
        saved = os.path.join(tmp.name, got.value.suggested_filename)
        got.value.save_as(saved)
        with open(saved, "rb") as handle:
            exported = handle.read()
        listed = json.loads(zipfile.ZipFile(io.BytesIO(exported)).read("packs.json"))
        def whimsies():
            """Every pack called Whimsy as a device is served it, in order, and where the first is among the packs."""
            packs = served()[0]
            return [pack for pack in packs if pack[0] == "Whimsy"], [name for name, _i in packs].index("Whimsy")
        whimsy_now, whimsy_at = whimsies()[0][0], whimsies()[1]
        check(got.value.suggested_filename == "gzreader-sticker-whimsy.zip" and list(listed["libraries"]) == ["stickers"]
              and [item["name"] for item in listed["libraries"]["stickers"][0]["items"]] == whimsy_now[1],
              "This pack downloads one file (%s): the pack with its stickers in their order" % got.value.suggested_filename)
        with page.expect_download() as got_all:
            page.click("#stickers .files a[data-export='all']")
        check(re.fullmatch(r"gzreader-packs-\d{4}-\d\d-\d\d\.zip", got_all.value.suggested_filename) is not None, "Everything downloads the hub's packs of every kind as one file")
        before = [name for name, _i in served()[0]]
        page.set_input_files("#pack-file", saved)
        page.wait_for_selector("#stickers .files .inline-ask")
        check("on the hub already" in page.inner_text("#stickers .files .inline-ask"), "Import a file: asked there (no pop-up) what to do with a pack that's here already")
        page.click("#stickers .files .inline-ask >> text=Keep both")
        says("Imported 1 pack (1 sticker)")
        after = served()[0]
        check([name for name, _i in after] == before + ["Whimsy"] and after[-1][1] == whimsy_now[1] and tabs().count("Whimsy") == 2,
              "Keep both: the file's pack is added as a second Whimsy, with the same stickers")
        page.click("#stickers .tabx[data-pack='1']")
        page.wait_for_selector("#stickers .cell")
        page.hover("#stickers .cell:nth-child(1)")
        page.click("#stickers .cell:nth-child(1) .x")
        says("removed")
        check(len(whimsies()[0][0][1]) == len(whimsy_now[1]) - 1, "(a sticker removed from the first Whimsy)")
        page.set_input_files("#pack-file", saved)
        page.click("#stickers .files .inline-ask >> text=Replace it")
        says("replaced the pack that was here")
        again = served()[0]
        check(whimsies()[0][0] == whimsy_now and whimsies()[1] == whimsy_at and len(whimsies()[0]) == 2 and len(again) == len(after), "Replace it: the first Whimsy is as the file has it again, in its place; no third pack")
        page.set_input_files("#pack-file", {"name": "holiday.zip", "mimeType": "application/zip", "buffer": b"not a zip at all"})
        page.click("#stickers .files .inline-ask >> text=Keep both")
        says("isn't a GZreader packs file")
        check(len(served()[0]) == len(again), "a file that isn't a packs file: said so, nothing changed")
        shot("6-files")
        # (what the browser itself reports: the two refused uploads' 400s, and pictures of a pack removed while they loaded)
        others = [line for line in problems if "Failed to load resource" not in line]
        check(others == [], "no script errors on the page %r" % others)
        check(popups == [], "nothing asked in the browser's pop-ups %r" % popups)

        # nothing in an uploaded picture can run: the file's own policy, and the page's
        response = page.request.get(base + "/stickers/file/%s.svg" % ours["items"][0]["id"])
        policy = response.headers.get("content-security-policy", "")
        check(response.status == 200 and response.headers["content-type"] == "image/svg+xml" and "default-src 'none'" in policy and "script-src" not in policy
              and response.headers.get("x-content-type-options") == "nosniff",
              "a sticker's file is served as a picture, with a policy that lets nothing in it run")
        browser.close()

    logged = "\n".join(log)
    check("stickers: a sticker was added" in logged and "green_card" not in logged and "Thumbs" not in logged and "Family" not in logged,
          "the hub's log says a sticker was added, with no file, sticker or pack names")
    server.shutdown()
    tmp.cleanup()
    print("stickers browser test: %d passed, %d failed" % (passed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
