#!/usr/bin/env python3
"""The hub's Papers page in a real browser (Chromium, through Playwright).

The page is its script (static/pictures.js): packs of pages, a tab a pack.
A manager sees GZreader's packs, makes a pack of the family's own
backgrounds, uploads a photo (made to fit a page in the browser: its size,
grey, few shades) and a PNG that is a page already (sent as it is), renames,
drags a page to another place and onto another pack's tab, removes a pack
and puts GZreader's packs back. Each step is checked on the page and in what
a device is then served.

    python3 hub/tests/test_papers_browser.py      (needs: pip install playwright; playwright install chromium)
    python3 hub/tests/test_papers_browser.py --shots <folder>     also saves pictures of the page
"""
import hashlib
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
    print("papers browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import Client, HAS_POPPLER, linked_pdf, start_hub  # noqa: E402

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


def grey_page(shade=0xD0):
    rows = b"".join(b"\x00" + bytes([shade]) * 1113 for _ in range(1440))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1113, 1440, 8, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def decode(data):
    """A PNG's (width, height, colour type, rows of bytes as they are after unfiltering: only for 8-bit RGBA)."""
    width, height, depth, colour = struct.unpack(">IIBB", data[16:26])
    at, raw = 8, b""
    while at < len(data):
        size, kind = struct.unpack(">I", data[at:at + 4])[0], data[at + 4:at + 8]
        if kind == b"IDAT":
            raw += data[at + 8:at + 8 + size]
        at += 12 + size
    raw = zlib.decompress(raw)
    bpp = {0: 1, 2: 3, 6: 4}[colour]
    stride = width * bpp
    rows, prev = [], bytearray(stride)
    for y in range(height):
        f = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if f == 1:
                line[i] = (line[i] + a) & 255
            elif f == 2:
                line[i] = (line[i] + b) & 255
            elif f == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else (b if pb <= pc else c))) & 255
        rows.append(line)
        prev = line
    return width, height, bpp, rows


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
    auth = {"Authorization": "Bearer " + joined["token"]}

    def served():
        _s, text, _h = Client(port).request("GET", "/api/v1/papers/index.json", headers=auth)
        index = json.loads(text)
        return [(pack["name"], [item["name"] for item in pack["items"]]) for pack in index["packs"]], index

    def file(name):
        import http.client
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        conn.request("GET", "/api/v1/papers/files/%s.png" % name, headers=auth)
        data = conn.getresponse().read()
        conn.close()
        return data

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
            box = page.locator("#pictures input.inline-edit")
            box.wait_for()
            box.fill(text)
            box.press("Enter")


        def shot(name):
            if SHOTS:
                os.makedirs(SHOTS, exist_ok=True)
                page.screenshot(path=os.path.join(SHOTS, name + ".png"), full_page=True)

        def says(words):
            try:
                page.wait_for_function("(w) => { const n = document.querySelector('#pictures .say'); return !!n && n.textContent.includes(w); }", arg=words, timeout=20000)
            except Exception:
                print("  (waited for %r; the page says %r; its errors: %r)" % (words, page.inner_text("#pictures"), problems))
                raise

        def names():
            return page.eval_on_selector_all("#pictures .cell .name", "els => els.map(e => e.textContent)")

        def tabs():
            return page.eval_on_selector_all("#pictures .tabx", "els => els.map(e => e.textContent)")

        def drag(source, target, where="left"):
            # (both on the screen: the target scrolled to the middle, the source with it when it's near)
            page.locator(target).evaluate("e => e.scrollIntoView({ block: 'center' })")
            a, b = page.locator(source).bounding_box(), page.locator(target).bounding_box()
            page.mouse.move(a["x"] + a["width"] / 2, a["y"] + a["height"] / 2)
            page.mouse.down()
            x = b["x"] + b["width"] * (0.25 if where == "left" else 0.75)
            page.mouse.move(x - 4, b["y"] + b["height"] / 2, steps=6)
            page.mouse.move(x, b["y"] + b["height"] / 2, steps=3)
            page.mouse.up()

        page.goto(base + "/papers")
        page.wait_for_selector("#pictures .cell")
        check(tabs() == ["Paper", "Planners", "Health", "Money", "Music", "Games", "+ New pack"]
              and len(names()) == 43 and names()[:2] == ["Blank", "Narrow ruled"],
              "the page: GZreader's own papers first (Paper, Planners, Health, Money), then its paper packs, then + New pack (%r)" % tabs())
        check(page.locator("#pictures .sub").count() == 7 and page.locator("#pictures .sub .subname").nth(2).inner_text() == "Grids and dots"
              and page.locator("#pictures .cell .gz").count() == 43
              and page.eval_on_selector_all('#pictures .sub:nth-child(3) .cell .name', "els => els.map(e => e.textContent)")[-3:] == ["Isometric grid", "Isometric dots", "Maths squares"],
              "…Paper's groups are its sub-packs (Grids and dots ends with the isometric grid, isometric dots and maths squares), each page marked GZ")
        # (the pictures load after the cells are there: wait for the first one)
        page.wait_for_function("() => { const i = document.querySelector('#pictures .cell img'); return !!i && i.complete && i.naturalWidth > 0; }", timeout=15000)
        check(page.locator("#pictures .cell img").first.evaluate("i => i.naturalWidth") == 200, "a page is shown by its tile (200 px)")
        try:
            page.wait_for_function("() => Array.from(document.querySelectorAll('#pictures .cell img')).slice(0, 10).every(i => i.complete && i.naturalWidth > 0)", timeout=15000)
        except Exception:
            pass
        shot("0-gzreader-paper")
        page.click('#pictures .tabx >> text="Music"')
        page.wait_for_function("() => document.querySelectorAll('#pictures .cell').length === 7")
        check(names()[:2] == ["Music", "Guitar tab"] and page.locator("#pictures .cell .gz").count() == 1, "Music: GZreader's own music page first (GZ), then its six pictures")
        check(page.locator("header .tab.on").inner_text().strip() == "Customization" and page.locator('header a.tab[href="/papers"]').count() == 0
              and page.locator(".subtab.on").inner_text().strip() == "Paper",
              "Paper is a sub-tab of Customization (beside Stickers), not a tab of its own")
        page.click(".subtab >> text=Stickers")
        page.wait_for_selector("#stickers .tabx")
        check(page.locator(".subtab.on").inner_text().strip() == "Stickers" and page.locator("header .tab.on").inner_text().strip() == "Customization",
              "…its Stickers sub-tab opens the stickers, still under Customization")
        page.go_back()
        page.wait_for_selector("#pictures .tabx")
        shot("1-papers")

        # a pack of the family's own backgrounds
        inline("#pictures .tabx.new", "Our family")
        says("Pack made")
        check(tabs()[6] == "Our family" and names() == [], "+ New pack: the new pack is made and shown, empty")

        # a photo: made to fit a page here (grey, few shades), with its tile
        with tempfile.TemporaryDirectory() as folder:
            beach = os.path.join(folder, "beach_day.png")
            with open(beach, "wb") as handle:
                handle.write(photo(600, 400))
            ready = os.path.join(folder, "lined.png")
            ready_bytes = grey_page()
            with open(ready, "wb") as handle:
                handle.write(ready_bytes)
            page.set_input_files("#pic-files", beach)
            says("1 page added")
            listed, index = served()
            item = index["packs"][-1]["items"][0]
            data = file(item["id"])
            width, height, bpp, rows = decode(data)
            middle = rows[720]
            shades = {middle[x * bpp] for x in range(0, width, 7)}
            grey = all(middle[x * bpp] == middle[x * bpp + 1] == middle[x * bpp + 2] for x in range(0, width, 11))
            check(listed[-1] == ("Our family", ["Beach day"]) and (item["w"], item["h"], item["type"]) == (1113, 1440, "png") and (width, height) == (1113, 1440)
                  and hashlib.sha256(data).hexdigest()[:16] == item["id"] and len(data) <= 700 * 1024,
                  "a photo uploaded: a device is served a page-sized PNG named from its file (%d x %d, %d kB)" % (width, height, len(data) // 1024))
            check(grey and 2 < len(shades) <= 16, "…made grey in the browser, in at most 16 shades (%d across its middle)" % len(shades))
            tile = file(item.get("tile", "0" * 16))
            check(tile[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", tile[16:24]) == (200, 200), "…with a 200 px tile for the Kindle's window")
            # pale, to write over: nothing darker than a light grey
            page.check("#pic-pale")
            page.set_input_files("#pic-files", beach)
            says("1 page added")
            _l, index = served()
            pale = file(index["packs"][-1]["items"][1]["id"])
            _w, _h, pbpp, prows = decode(pale)
            darkest = min(prows[y][x * pbpp] for y in range(0, 1440, 97) for x in range(0, 1113, 53))
            check(darkest >= 170, "Pale, to write over: the page's darkest shade is a light grey (%d of 255)" % darkest)
            page.uncheck("#pic-pale")
            # a PNG that is a page already: sent as it is
            page.set_input_files("#pic-files", ready)
            says("1 page added")
            _l, index = served()
            third = index["packs"][-1]["items"][2]
            check(third["name"] == "Lined" and file(third["id"]) == ready_bytes and "tile" in third, "a PNG that is a page already is kept as it is (the same bytes), with a tile")
            _tw, _th, tbpp, trows = decode(file(third["tile"]))
            check(abs(trows[100][100 * tbpp] - 0xD0) <= 2, "…its tile shows the page (its grey: %d)" % trows[100][100 * tbpp])
            # what no browser opens as a picture
            junk = os.path.join(folder, "notes.png")
            with open(junk, "wb") as handle:
                handle.write(b"not a picture at all")
            page.set_input_files("#pic-files", junk)
            says("can't open that picture")
            check(len(names()) == 3, "a file that isn't a picture: said so, nothing added")
        shot("2-our-family")

        # rename a page; drag it to another place; drop one on another pack's tab
        inline("#pictures .cell .name >> nth=0", "The beach")
        says("Renamed")
        check(names()[0] == "The beach", "a click on a name renames the page")
        drag("#pictures .cell >> nth=2", "#pictures .cell >> nth=0", "left")
        says("Order saved")
        listed, _i = served()
        check(names()[0] == "Lined" and listed[-1][1][0] == "Lined", "a page dragged to the front: first on the page and for devices (%r)" % names())
        drag("#pictures .cell >> nth=0", '#pictures .tabx >> text="Music"')
        says("Moved to Music")
        listed, _i = served()
        check(len(names()) == 2 and dict(listed)["Music"][-1] == "Lined", "a page dropped on another pack's tab moves into that pack")
        # a sub-pack in Our family, a page dragged into it (the Stickers page's code, here for pages)
        inline("#new-subpack", "Beach days")
        page.wait_for_selector("#pictures .sub[data-group] .subempty")
        group = page.get_attribute("#pictures .sub:nth-child(2)", "data-group")
        drag('#pictures .sub[data-group=""] .cell >> nth=0', '#pictures .sub[data-group="%s"] .subempty' % group)
        says("Put in “Beach days”")
        _l, index = served()
        ours = [one for one in index["packs"] if one["name"] == "Our family"][0]
        check(ours["groups"] == ["Beach days"] and [item.get("group") for item in ours["items"]].count("Beach days") == 1
              and page.locator('#pictures .sub[data-group="%s"] .cell' % group).count() == 1,
              "New sub-pack on the Papers page, and a page dragged into it: devices are served its name and the page's")
        # a sub-pack inside it (+ Sub-pack on its heading, the name typed there), a page dragged into that
        check(page.locator("#pictures input.inline-edit").count() == 0, "the name box closes once it's saved")
        inline('#pictures .sub[data-group="%s"] .addsub' % group, "Sunsets")
        page.wait_for_selector('#pictures .sub[data-group="%s"] .sub[data-group]' % group)
        inner = page.get_attribute('#pictures .sub[data-group="%s"] .sub[data-group]' % group, "data-group")
        drag('#pictures .sub[data-group="%s"] > .subbody > .grid > .cell >> nth=0' % group, '#pictures .sub[data-group="%s"] .subempty' % inner)
        says("Put in “Sunsets”")
        _l, index = served()
        ours = [one for one in index["packs"] if one["name"] == "Our family"][0]
        check(ours["groups"] == ["Beach days", "Beach days › Sunsets"] and [item.get("group") for item in ours["items"]].count("Beach days › Sunsets") == 1,
              "a sub-pack inside a sub-pack, shown inside it; devices read it as “Beach days › Sunsets” %r" % (ours["groups"],))
        shot("6-nested-subpacks")
        # folded away: its pages and the sub-pack inside it hidden, and still folded after a reload
        page.click('#pictures .sub[data-group="%s"] > .subhead .fold' % group)
        check(not page.locator('#pictures .sub[data-group="%s"] > .subbody' % group).is_visible()
              and page.get_attribute('#pictures .sub[data-group="%s"] > .subhead .fold' % group, "aria-expanded") == "false",
              "▾ folds a sub-pack away (with what's inside it)")
        page.reload()
        page.click('#pictures .tabx >> text="Our family"')
        page.wait_for_selector('#pictures .sub[data-group="%s"]' % group)
        check(not page.locator('#pictures .sub[data-group="%s"] > .subbody' % group).is_visible(), "…and stays folded in this browser")
        page.click('#pictures .sub[data-group="%s"] > .subhead .fold' % group)
        check(page.locator('#pictures .sub[data-group="%s"] .sub[data-group="%s"]' % (group, inner)).is_visible(), "▸ opens it again")
        # a name being typed: Esc puts it back as it was, nothing sent
        page.click('#pictures .sub[data-group="%s"] .subname' % inner)
        page.fill("#pictures input.inline-edit", "Not this")
        page.press("#pictures input.inline-edit", "Escape")
        check(page.inner_text('#pictures .sub[data-group="%s"] .subname' % inner) == "Sunsets" and page.locator("#pictures input.inline-edit").count() == 0,
              "Esc in a name's box: as it was")
        # its heading dragged out into the pack (the "Not in a sub-pack" section): a sub-pack of the pack's own, after the others
        drag('#pictures .sub[data-group="%s"] .subhead' % inner, '#pictures .sub[data-group=""]')
        says("Order saved")
        _l, index = served()
        ours = [one for one in index["packs"] if one["name"] == "Our family"][0]
        check(ours["groups"] == ["Beach days", "Sunsets"] and page.locator('#pictures .subs > .sub[data-group="%s"]' % inner).count() == 1,
              "a sub-pack's heading dragged into the pack: one of its own sub-packs now %r" % (ours["groups"],))
        # one of GZreader's pages taken out of Paper, and put back from the list of those left out
        page.click('#pictures .tabx >> text="Paper"')
        page.wait_for_selector('#pictures .cell:has-text("Graph")')
        check(page.locator("#pictures .leftout").count() == 0, "nothing left out of Paper: no list of them")
        graph = page.locator('#pictures .cell').filter(has_text="Graph").first
        graph.hover()
        graph.locator(".x").click()
        says("removed")
        page.click("#pictures .leftout summary")
        check("Graph" in page.inner_text("#pictures .leftout") and "Grids and dots" in page.inner_text("#pictures .leftout"),
              "a page of GZreader's removed: listed under the pack as left out, with its sub-pack")
        page.click('#pictures .leftout button[data-ref="graph"]')
        says("is back in Grids and dots")
        listed, _i = served()
        check("Graph" in dict(listed)["Paper"] and page.locator("#pictures .leftout").count() == 0, "Put back: in Paper again, for devices too")
        page.click('#pictures .tabx >> text="Planners"')
        page.wait_for_selector('#pictures .cell .gz.book')
        check(page.locator("#pictures .cell .gz.book").count() == 6 and page.locator('#pictures .sub .subname').last.inner_text() == "Books",
              "Planners: the six planner books in Books, marked as books")
        shot("5-planners-books")
        with page.expect_file_chooser() as choosing:
            page.get_by_role("button", name="Upload books…").click()
        picker = choosing.value
        check(picker.is_multiple() and picker.element.get_attribute("accept") == ".pdf,application/pdf"
              and page.get_attribute("#pic-files", "accept") == "image/*", "separate pickers for PDF books and individual images")
        if HAS_POPPLER:
            pdf = linked_pdf()
            picker.set_files({"name": "garden.pdf", "mimeType": "application/pdf", "buffer": pdf})
            says("1 book added")
            _listed, index = served()
            book = next(item for pack in index["packs"] for item in pack["items"] if item["name"] == "Garden" and item["type"] == "pdf")
            check(book["id"] == hashlib.sha256(pdf).hexdigest()[:16] and page.locator('#pictures .gz.book', has_text="PDF").count() == 1,
                  "the PDF arrives unchanged and its cover is marked as a PDF book")
        # Defaults apply to pages and books. A cover can override them, or opt out.
        books = page.locator("#pictures .cell").filter(has=page.locator(".gz.book"))
        cover = (books.filter(has_text="Garden") if HAS_POPPLER else books.last).locator(".paper-tags")
        check(cover.inner_text() == "#planner", "books show the existing default before tags are configured")
        page.click("#pictures .pack-tags")
        page.fill(".tag-editor input[type=text]", "#books, #art")
        page.click(".tag-editor button[type=submit]")
        page.wait_for_selector(".tag-editor", state="detached")
        check(cover.inner_text() == "#books #art" and page.locator(".paper-tags").first.inner_text() == "#books #art",
              "pack tags appear on books and pages")
        cover.click()
        page.fill(".tag-editor input[type=text]", "#coloring #flowers")
        if SHOTS:
            page.screenshot(path=os.path.join(SHOTS, "5b-book-tags.png"))
        page.click(".tag-editor button[type=submit]")
        page.wait_for_selector(".tag-editor", state="detached")
        pack = next(p for p in served()[1]["packs"] if p["name"] == "Planners")
        check(cover.inner_text() == "#coloring #flowers" and pack["tags"] == "books art"
              and sum(item.get("tags") == "coloring flowers" for item in pack["items"]) == 1, "only the selected book overrides the pack")
        cover.click()
        page.check('.tag-editor input[value="none"]')
        page.click(".tag-editor button[type=submit]")
        page.wait_for_selector(".tag-editor", state="detached")
        check(cover.inner_text() == "No tags", "opt out of pack and planner tags")
        page.set_viewport_size({"width": 390, "height": 780})
        cover.click()
        page.check('.tag-editor input[value="custom"]')
        page.click(".tag-editor button[type=submit]")
        page.wait_for_selector(".tag-editor [role=alert]:not(:empty)")
        bounds = page.locator(".tag-editor").bounding_box()
        check(bounds["x"] >= 0 and bounds["x"] + bounds["width"] <= 390, "a phone can edit tags and see validation errors")
        page.click(".tag-editor button[type=button]")
        check(cover.inner_text() == "No tags", "cancel leaves tags untouched")
        page.set_viewport_size({"width": 1100, "height": 900})
        cover.click()
        page.check('.tag-editor input[value="inherit"]')
        page.click(".tag-editor button[type=submit]")
        page.wait_for_selector(".tag-editor", state="detached")
        check(cover.inner_text() == "#books #art", "use the pack setting again")
        # a pack removed; GZreader's put back
        page.click('#pictures .tabx >> text="Games"')
        # (its tiles loaded first: a picture still on its way when its pack goes is a 404, not the page's error)
        page.wait_for_function("() => [...document.querySelectorAll('#pictures img')].every(i => i.complete)")
        page.click('#pictures button >> text="Remove pack"')
        page.click("#pictures .inline-ask .b.warn")
        says("Pack removed")
        listed, _i = served()
        check("Games" not in dict(listed) and page.locator('#pictures button >> text="Put GZreader\'s packs back"').count() == 1,
              "Remove pack: gone for devices; GZreader's own can be put back")
        page.click('#pictures button >> text="Put GZreader\'s packs back"')
        says("Put back")
        listed, _i = served()
        check(len(dict(listed)["Games"]) == 6, "Put GZreader's packs back: Games is there again, as it comes")
        # the Wallpapers page: the same page for wallpapers; a photo becomes a JPEG the size of a screen, in colour
        page.goto(base + "/wallpapers")
        page.wait_for_selector("#pictures .cell")
        check(page.locator("#pic-books, .pack-tags, .paper-tags").count() == 0, "no PDF picker or drawing tags for wallpapers")
        check(tabs() == ["Desk", "Paper and cloth", "+ New pack"] and names()[0] == "Light oak" and page.locator("#pic-colour").count() == 0,
              "the Wallpapers page: GZreader's two wallpaper packs (%r)" % tabs())
        inline("#pictures .tabx.new", "Holidays")
        says("Pack made")
        with tempfile.TemporaryDirectory() as folder:
            lake = os.path.join(folder, "lake.png")
            with open(lake, "wb") as handle:
                handle.write(photo(600, 400))
            page.set_input_files("#pic-files", lake)
            says("1 wallpaper added")
        _s, text, _h = Client(port).request("GET", "/api/v1/wallpapers/index.json", headers=auth)
        mine = json.loads(text)["packs"][-1]
        import http.client
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        conn.request("GET", "/api/v1/wallpapers/files/%s.jpg" % mine["items"][0]["id"], headers=auth)
        picture = conn.getresponse().read()
        conn.close()
        check(mine["name"] == "Holidays" and (mine["items"][0]["name"], mine["items"][0]["type"], mine["items"][0]["w"], mine["items"][0]["h"]) == ("Lake", "jpg", 1072, 1448)
              and picture[:3] == b"\xff\xd8\xff" and hashlib.sha256(picture).hexdigest()[:16] == mine["items"][0]["id"] and "tile" in mine["items"][0],
              "a photo uploaded there: a device is served a JPEG the size of a screen (1072 x 1448, %d kB), with a tile" % (len(picture) // 1024))
        shot("4-wallpapers")
        # a pack made a member's own (Whose pack): only her Kindles get it; her page shows it, and none of the household's
        web.post("/people/add", {"csrf": web.csrf(), "username": "maya", "display_name": "Maya", "password": "another long one", "password2": "another long one"})
        maya = Client(port)
        maya.post("/login", {"username": "maya", "password": "another long one"})
        page.reload()
        page.wait_for_selector("#pictures .cell")
        page.click("#pictures .tabx:has-text('Holidays')")
        page.wait_for_selector("#whose")
        page.select_option("#whose", label="Maya's own")
        says("is Maya's own now")
        _s, text, _h = Client(port).request("GET", "/api/v1/wallpapers/index.json", headers=auth)
        check([pack["name"] for pack in json.loads(text)["packs"]] == ["Desk", "Paper and cloth"] and page.inner_text("#pictures .tabx.on .whose") == "Maya's",
              "a wallpaper pack made Maya's own: the kitchen's Kindle no longer gets it; its tab is marked hers")
        theirs = browser.new_context(viewport={"width": 900, "height": 800})
        theirs.add_cookies([{"name": "gzhub_session", "value": maya.cookie, "url": base}])
        mpage = theirs.new_page()
        mpage.on("pageerror", lambda err: problems.append(str(err)))
        mpage.goto(base + "/wallpapers")
        mpage.wait_for_selector("#pictures .cell img")
        check(mpage.eval_on_selector_all("#pictures .tabx", "els => els.map(e => e.textContent)") == ["Holidays", "+ New pack"]
              and mpage.locator("#whose").count() == 0 and mpage.locator("#pictures .files").count() == 0 and "Your own wallpaper packs" in mpage.inner_text("main"),
              "her Wallpapers page: her own pack only, no Whose pack, no files")
        if SHOTS:
            mpage.screenshot(path=os.path.join(SHOTS, "4b-member-wallpapers.png"), full_page=True)
        theirs.close()
        # the Ornaments page (Customization's last sub-tab): GZreader's five packs; a coloured thing on a clear ground uploaded
        page.click('.subtab >> text="Ornaments"')
        page.wait_for_selector("#pictures .cell")
        check(tabs() == ["Plants", "Clocks and lights", "Vases and jugs", "Curios", "Seasonal", "+ New pack"] and names()[0] == "Potted plant"
              and page.locator("#pic-fit").count() == 0, "the Ornaments page: GZreader's five ornament packs, no paper options (%r)" % tabs())
        page.click('#pictures .tabx >> text="Curios"')
        page.wait_for_selector('#pictures .sub .subname >> text="Seaside"')
        check([t for t in page.locator("#pictures .sub .subname").all_inner_texts()] == ["Not in a sub-pack", "Figures", "Seaside"],
              "…Curios with its sub-packs, Figures and Seaside")
        inline("#pictures .tabx.new", "Our things")
        says("Pack made")

        def rgba_png(w, h, box):
            import struct as st
            import zlib as zl

            def chunk(kind, data):
                return st.pack(">I", len(data)) + kind + data + st.pack(">I", zl.crc32(kind + data) & 0xFFFFFFFF)
            rows = []
            for y in range(h):
                row = bytearray(b"\x00")
                for x in range(w):
                    inside = box[0] <= x < box[2] and box[1] <= y < box[3]
                    row += bytes((200, 40, 40, 255) if inside else (0, 0, 0, 0))
                rows.append(bytes(row))
            return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", st.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zl.compress(b"".join(rows))) + chunk(b"IEND", b"")
        with tempfile.TemporaryDirectory() as folder:
            pot = os.path.join(folder, "red_pot.png")
            with open(pot, "wb") as handle:
                handle.write(rgba_png(800, 600, (300, 100, 500, 500)))  # (a red thing 200 x 400 in a clear 800 x 600)
            page.set_input_files("#pic-files", pot)
            says("1 ornament added")
        _s, text, _h = Client(port).request("GET", "/api/v1/ornaments/index.json", headers=auth)
        mine = json.loads(text)["packs"][-1]
        item = mine["items"][0]
        import http.client
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        conn.request("GET", "/api/v1/ornaments/files/%s.png" % item["tile"], headers=auth)
        tile = conn.getresponse().read()
        conn.close()
        check(mine["name"] == "Our things" and (item["name"], item["type"]) == ("Red pot", "png") and (item["w"], item["h"]) == (100, 200)
              and tile[:4] == b"\x89PNG",
              "an ornament uploaded: its clear edges cut away and made 400 pixels at most (%dx%d), in greys, its colour picture its tile" % (item["w"], item["h"]))
        page.wait_for_function("() => [...document.querySelectorAll('#pictures .cell img')].every(i => i.complete)")
        check(page.evaluate("() => document.querySelector('#pictures .cell img').naturalWidth") == 100,
              "…the page shows it (its colour picture)")
        check(page.inner_text("#pictures .cell .season") == "All year", "…standing all year, as new ones do unless a season is chosen")
        # a new seasonal ornament: uploaded with its dates (31 October to 2 November)
        page.select_option("#pic-season-mode", "dates")
        page.select_option("#pic-season-from-month", "10")
        page.select_option("#pic-season-from-day", "31")
        page.select_option("#pic-season-to-month", "11")
        page.select_option("#pic-season-to-day", "2")
        with tempfile.TemporaryDirectory() as folder:
            lantern = os.path.join(folder, "paper_lantern.png")
            with open(lantern, "wb") as handle:
                handle.write(rgba_png(300, 300, (100, 50, 200, 280)))
            page.set_input_files("#pic-files", lantern)
            says("1 ornament added")
        _s, text, _h = Client(port).request("GET", "/api/v1/ornaments/index.json", headers=auth)
        made = json.loads(text)["packs"][-1]["items"][-1]
        check((made["name"], made["season"], made["when"]) == ("Paper lantern", [10, 31, 11, 2], "31 October to 2 November")
              and page.locator("#pictures .cell .season").all_inner_texts() == ["All year", "31 Oct – 2 Nov"],
              "a new ornament uploaded with its season: %r" % [made.get("season"), made.get("when")])
        # the Christmas tree's season changed: from 1 December; the pumpkin all year
        page.click('#pictures .tabx >> text="Seasonal"')
        page.wait_for_selector('#pictures .cell .season >> text="20 Nov – 6 Jan"')
        check(page.locator("#pictures .cell .season").all_inner_texts() == ["15 Sep – 30 Nov", "20 Nov – 6 Jan"], "Seasonal: each one's dates under it")
        page.click('#pictures .cell .season >> text="20 Nov – 6 Jan"')
        page.wait_for_selector("#pictures .seasonedit")
        editor = "#pictures .seasonedit"
        check("Christmas tree" in page.inner_text(editor + " h2") and page.input_value(editor + " select[id$='-mode']") == "dates"
              and (page.input_value(editor + " select[id$='-from-month']"), page.input_value(editor + " select[id$='-from-day']")) == ("11", "20")
              and (page.input_value(editor + " select[id$='-to-month']"), page.input_value(editor + " select[id$='-to-day']")) == ("1", "6"),
              "its season to change, above the ornaments: 20 November to 6 January")
        page.select_option(editor + " select[id$='-from-month']", "12")
        page.select_option(editor + " select[id$='-from-day']", "1")
        if SHOTS:
            page.screenshot(path=os.path.join(SHOTS, "6-ornament-season.png"), full_page=True)
        page.click(editor + ' button >> text="Save"')
        says("“Christmas tree” stands 1 December to 6 January, every year.")
        page.click('#pictures .cell .season >> text="15 Sep – 30 Nov"')
        page.select_option("#pictures .seasonedit select[id$='-mode']", "")
        page.click('#pictures .seasonedit button >> text="Save"')
        says("“Pumpkin” stands all year.")
        _s, text, _h = Client(port).request("GET", "/api/v1/ornaments/index.json", headers=auth)
        seasonal = [p for p in json.loads(text)["packs"] if p["slug"] == "seasonal"][0]["items"]
        check([(it["name"], it.get("season"), it.get("when")) for it in seasonal] == [("Pumpkin", None, None), ("Christmas tree", [12, 1, 1, 6], "1 December to 6 January")]
              and page.locator("#pictures .cell .season").all_inner_texts() == ["All year", "1 Dec – 6 Jan"] and page.locator("#pictures .seasonedit").count() == 0,
              "the Kindles read the new seasons: %r" % [(it["name"], it.get("season")) for it in seasonal])
        shot("5-ornaments")
        check(problems == [], "the page's script ran without errors (%r)" % problems)
        check(popups == [], "nothing asked in the browser's pop-ups %r" % popups)
        shot("3-after")
        browser.close()

    server.shutdown()
    hub.db.close()
    print("papers browser: %d passed, %d failed" % (passed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
