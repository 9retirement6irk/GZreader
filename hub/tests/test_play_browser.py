#!/usr/bin/env python3
"""The Play tab in a real browser (Chromium, through Playwright): two people, each in their own browser, play a
game on the hub's page. One starts it, the other joins from the list; each tap goes to the hub, and the other's page
moves on its own (it waits for the hub's news). Desktop and phone widths.

    python3 hub/tests/test_play_browser.py      (needs: pip install playwright; playwright install chromium)
    python3 hub/tests/test_play_browser.py --shots <folder>     also saves pictures of the pages
"""
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("play browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import Client, start_hub  # noqa: E402
from gzhub import play as play_rules, solo  # noqa: E402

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
    will = Client(port)
    will.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
    will.post("/people/add", {"csrf": will.csrf(), "username": "maya", "display_name": "Maya",
                              "password": "maya's long password", "password2": "maya's long password"})
    maya = Client(port)
    maya.post("/login", {"username": "maya", "password": "maya's long password"})

    with sync_playwright() as play:
        browser = play.chromium.launch()
        problems = []

        def person(client, width, height):
            context = browser.new_context(viewport={"width": width, "height": height})
            context.add_cookies([{"name": "gzhub_session", "value": client.cookie, "url": base}])
            page = context.new_page()
            page.on("console", lambda msg: problems.append(msg.text) if msg.type == "error" else None)
            page.on("pageerror", lambda err: problems.append(str(err)))
            return page

        w = person(will, 1100, 900)
        m = person(maya, 390, 844)  # (a phone)
        w.goto(base + "/play")
        w.wait_for_selector("button[data-kind=mancala]")
        check(w.locator("h1").inner_text() == "Games" and w.locator(".subtab.on").inner_text().strip() == "Play", "the Games tab opens on Play")
        w.click("button[data-kind=mancala]")
        w.wait_for_url(base + "/play/*")
        w.wait_for_selector(".mancala")
        check("Waiting for someone to join" in w.locator(".status").inner_text(), "waiting for someone: " + w.locator(".status").inner_text())
        gid = int(w.url.rsplit("/", 1)[1])

        m.goto(base + "/play")
        m.wait_for_selector("ul.rooms:not(.solo) a")
        check("join will's game" in m.locator("ul.rooms:not(.solo)").inner_text(), "Maya sees Will's open room")
        m.click("ul.rooms:not(.solo) a")
        m.click("button:has-text('Join this game')")
        m.wait_for_selector("text=Waiting for will.")
        # Will's page learns Maya joined without being loaded again
        w.wait_for_selector("text=Your turn:", timeout=30000)
        check(w.locator("button.pit:not([disabled])").count() == 6, "six pits to sow from")
        check(m.locator("button.pit:not([disabled])").count() == 0, "none for Maya while it's Will's turn")
        if SHOTS:
            os.makedirs(SHOTS, exist_ok=True)
            m.goto(base + "/play")
            m.wait_for_selector("ul.solo")
            m.screenshot(path=os.path.join(SHOTS, "games-tab-phone.png"), full_page=True)
            m.goto(base + "/play/%d" % gid)
            m.wait_for_selector(".mancala")
            w.screenshot(path=os.path.join(SHOTS, "play-mancala-desktop.png"), full_page=True)
        # Will sows pit 3: four stones, the last in his store, so he goes again; then pit 1
        w.click("button[data-pit='3']")
        w.wait_for_selector(".store.right:text-is('1')")
        check("Your turn:" in w.locator(".status").inner_text(), "Will goes again")
        w.click("button[data-pit='1']")
        w.wait_for_selector("text=Waiting for Maya.")
        m.wait_for_selector("text=Your turn:", timeout=30000)
        check(m.locator(".store.left").inner_text() == "1", "Maya's page shows Will's store, on the left")
        check("will sowed 4 stones from pit 6." in m.locator("ol.plays").inner_text(), "Maya's page says what Will did")
        m.click("button[data-pit='6']")
        w.wait_for_selector("text=Your turn:", timeout=30000)
        events = hub.games.events(gid, 0)
        check([e["body"].get("pit") for e in events if e["kind"] == "move"] == [3, 1, 13], "the moves on the game's list")
        if SHOTS:
            m.screenshot(path=os.path.join(SHOTS, "play-mancala-phone.png"), full_page=True)
        # nothing wider than a phone's screen
        width = m.locator("html").evaluate("e => e.scrollWidth")
        check(width <= 391, "the phone page fits its width: %d" % width)
        # Maya gives up
        m.once("dialog", lambda d: d.accept())
        m.click("button:has-text('Give up')")
        m.wait_for_selector("text=You gave up. will wins.")
        w.wait_for_selector("text=Maya gave up. You win!", timeout=30000)
        check(hub.games.game(gid)["state"] == "over", "the game is over on the hub")
        w.goto(base + "/play")
        w.wait_for_selector("text=Finished lately")

        def start(kind):
            w.goto(base + "/play")
            w.click("button[data-kind=%s]" % kind)
            w.wait_for_url(base + "/play/*")
            gid = int(w.url.rsplit("/", 1)[1])
            return gid

        def join(gid):
            m.goto(base + "/play/%d" % gid)
            m.click("button:has-text('Join this game')")

        # Hangman: Will types the word; Maya guesses on her phone
        gid = start("hangman")
        w.fill("#hmword", "tea pot")
        w.click("button:has-text('Choose this word')")
        w.wait_for_selector("text=Your word: TEA POT")
        join(gid)
        m.wait_for_selector("text=Your turn: guess a letter.", timeout=30000)
        m.click("button[data-letter=T]")
        m.wait_for_selector("button.key.yes[data-letter=T]")
        check(m.locator(".hword").inner_text().replace("\n", "") == "TT", "the T's show: %r" % m.locator(".hword").inner_text())
        m.click("button[data-letter=Z]")
        m.wait_for_selector("text=Z: not in the word. 5 wrong letters left.")
        w.wait_for_selector("text=Maya guessed Z: not in the word.", timeout=30000)
        if SHOTS:
            m.screenshot(path=os.path.join(SHOTS, "play-hangman-phone.png"), full_page=True)

        # Battleship: both put their fleets to sea; Will fires
        gid = start("battleship")
        w.click("button:has-text('Shuffle')")
        w.click("button:has-text('Put to sea')")
        w.wait_for_selector("text=Waiting for someone to join", timeout=30000)
        join(gid)
        m.click("button:has-text('Put to sea')")
        m.wait_for_selector("text=will's turn.", timeout=30000)
        w.wait_for_selector("text=Your turn: fire", timeout=30000)
        w.click("figure.sea:first-child button.sq[data-at='45']")
        w.wait_for_selector("text=Maya's turn.")
        m.wait_for_selector("text=will fired at E5", timeout=30000)
        check(m.locator("figure.sea:nth-child(2) .sq[data-at='45']").inner_text() in ("○", "✕"), "Maya's fleet shows Will's shot")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-battleship-desktop.png"), full_page=True)
            m.screenshot(path=os.path.join(SHOTS, "play-battleship-phone.png"), full_page=True)
        width = m.locator("html").evaluate("e => e.scrollWidth")
        check(width <= 391, "Battleship fits a phone: %d" % width)

        # Bingo: Maya starts the calling; the ball shows on both
        gid = start("bingo")
        join(gid)
        m.click("button:has-text('Start calling')")
        m.wait_for_selector(".ball")
        w.wait_for_selector(".ball", timeout=30000)
        check(w.locator(".bcard .sq").count() == 25, "Will's card")
        if SHOTS:
            m.screenshot(path=os.path.join(SHOTS, "play-bingo-phone.png"), full_page=True)

        # Mosaic: Will takes from tray 1 for a row
        gid = start("mosaic")
        join(gid)
        w.wait_for_selector("text=Your turn: tap tiles", timeout=30000)
        w.click(".motray button.motile >> nth=0")
        w.wait_for_selector("button.morow.can")
        w.click("button.morow.can >> nth=0")
        w.wait_for_selector("text=Waiting for Maya.")
        m.wait_for_selector("text=Your turn: tap tiles", timeout=30000)
        check("will took" in m.locator("ol.plays").inner_text(), "Maya's page says what Will took")
        check(m.locator(".motray").count() == 4, "four trays left on Maya's page")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-mosaic-desktop.png"), full_page=True)
            m.screenshot(path=os.path.join(SHOTS, "play-mosaic-phone.png"), full_page=True)
        width = m.locator("html").evaluate("e => e.scrollWidth")
        check(width <= 391, "Mosaic fits a phone: %d" % width)

        # Word Tiles: a known bag; Will lays CAT on the star and plays it
        hub.play_words = {"words": frozenset(["cat", "at", "tea", "eat"]), "src": None}
        will_id, maya_id = hub.db.user_by_name("will")["id"], hub.db.user_by_name("maya")["id"]
        made, _why = hub.games.create(will_id, "wordtiles", None, play_rules.WordTiles.setup(2), will_id, True)
        bag = play_rules.WordTiles.setup(2)["deck"]["items"]
        for l in "CATSDOGTEAROSA":
            bag.remove(l)
        hub.db.run("UPDATE game_secrets SET deck = ? WHERE game_id = ?", (__import__("json").dumps(list("CATSDOGTEAROSA") + bag), made["id"]))
        w.goto(base + "/play/%d" % made["id"])
        w.wait_for_selector(".wtrack .wtile[data-l=C]")
        join(made["id"])
        w.wait_for_selector("text=Your turn: tap a tile", timeout=30000)
        for n, (letter, square) in enumerate((("C", 113), ("A", 114), ("T", 115)), 1):
            w.click(".wtrack .wtile[data-l=%s]" % letter)
            w.wait_for_selector(".wtrack .wtile.picked")
            w.click(".wtboard button.sq[data-i='%d']" % square)
            w.wait_for_selector(".wtboard .wtile.new >> nth=%d" % (n - 1))
        w.click("button:has-text('Play')")
        w.wait_for_selector("text=You played CAT for 6.")
        m.wait_for_selector("text=will played CAT for 6.", timeout=30000)
        check(m.locator(".wtboard .wtile").count() == 3, "Maya's board shows CAT")
        check(m.locator(".wtscores").inner_text().split() == ["will", "·", "6", "You", "·", "0"], "the scores: %r" % m.locator(".wtscores").inner_text())
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-wordtiles-desktop.png"), full_page=True)
            m.screenshot(path=os.path.join(SHOTS, "play-wordtiles-phone.png"), full_page=True)
        width = m.locator("html").evaluate("e => e.scrollWidth")
        check(width <= 391, "Word Tiles fits a phone: %d" % width)
        # On your own: Five Letters and Groups of Four, in the record Will's Kindles share
        solo.change(hub.db, will_id, lambda games: (None, games.update(wordguess={"played": 1, "game": {"answer": "CRANE", "guesses": []}}) or True))
        w.goto(base + "/play")
        w.wait_for_selector("a[data-solo=wordguess]")
        w.click("a[data-solo=wordguess]")
        w.wait_for_selector(".fl")
        w.fill(".wordform input", "plate")
        w.click(".wordform button")
        w.wait_for_selector(".flsq.g")
        w.fill(".wordform input", "crane")
        w.click(".wordform button")
        w.wait_for_selector("text=You got it: CRANE!")
        check(solo.read(hub.db, will_id)[0]["history"][0]["s"] == "CRANE, in 2", "the win in the board's history")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-fiveletters-desktop.png"), full_page=True)
        game = {"words": ["W%d" % i for i in range(16)], "groups": [{"title": "Group %d" % g, "words": ["W%d" % (g * 4 + i) for i in range(4)]} for g in range(4)],
                "found": [], "mistakes": 0}
        solo.change(hub.db, maya_id, lambda games: (None, games.update(groups={"played": 1, "game": game}) or True))
        m.goto(base + "/play/solo/groups")
        m.wait_for_selector(".gword")
        for word in ("W0", "W1", "W2", "W3"):
            m.click(".gword:text-is('%s')" % word)
        m.click("button:has-text('Submit')")
        m.wait_for_selector(".gfound:has-text('Group 0')")
        check(m.locator(".gword").count() == 12, "twelve words left")
        if SHOTS:
            m.screenshot(path=os.path.join(SHOTS, "play-groups-phone.png"), full_page=True)
        width = m.locator("html").evaluate("e => e.scrollWidth")
        check(width <= 391, "Groups fits a phone: %d" % width)
        check(not problems, "no errors on the pages: %s" % problems[:3])
        browser.close()
    server.shutdown()
    print("play browser test: %d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
