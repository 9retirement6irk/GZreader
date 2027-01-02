#!/usr/bin/env python3
"""The Play tab in a real browser (Chromium, through Playwright): two people, each in their own browser, play a
game on the hub's page. One starts it from the game board, the other joins from its card; each tap goes to the hub,
and the other's page moves on its own (it waits for the hub's news). Then the board's puzzles on your own, typed,
tapped and drawn. Desktop and phone widths.

    python3 hub/tests/test_play_browser.py      (needs: pip install playwright; playwright install chromium)
    python3 hub/tests/test_play_browser.py --shots <folder>     also saves pictures of the pages
"""
import os
import re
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
from gzhub import play as play_rules, puzzles, solo, tilegames  # noqa: E402
from gzhub.tables_categoryrush import CATEGORIES as tables_categoryrush_cats  # noqa: E402

passed = failed = 0
SHOTS = sys.argv[sys.argv.index("--shots") + 1] if "--shots" in sys.argv else None
STEP = ["starting"]  # (what the test is doing: said when something times out)


def step_is(step):
    STEP[0] = step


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
            context = browser.new_context(has_touch=width < 600, is_mobile=width < 600, viewport={"width": width, "height": height})
            context.add_cookies([{"name": "gzhub_session", "value": client.cookie, "url": base}])
            page = context.new_page()
            page.on("console", lambda msg: problems.append(msg.text) if msg.type == "error" else None)
            page.on("pageerror", lambda err: problems.append(str(err)))
            waits = page.wait_for_selector

            def waiting(selector, **kw):
                # (a wait that times out says what the page showed, while it still can: run.sh shows only FAIL lines)
                try:
                    return waits(selector, **kw)
                except Exception:
                    try:
                        said = " | ".join(t.strip() for t in page.locator(".status, .flash, .gbsheet").all_inner_texts())
                    except Exception:  # noqa: BLE001
                        said = "?"
                    print("  FAIL waiting for %s on /%s: the page said %r; errors: %s" % (selector, page.url.split("/", 3)[-1], said[:300], problems[:3]))
                    raise
            page.wait_for_selector = waiting
            return page

        w = person(will, 1100, 900)
        m = person(maya, 390, 844)  # (a phone)
        w.goto(base + "/play")
        w.wait_for_selector(".gbcard")
        check(w.locator("h1").inner_text() == "Games" and w.locator(".subtab.on").inner_text().strip() == "Play", "the Games tab opens on Play")
        # the game board, as a Kindle's: four tabs, a card each game
        check([t.inner_text().split()[0] for t in w.locator(".gbtab").all()] == ["Words", "Puzzles", "Tables", "Cards"], "the board's tabs")
        check(w.locator(".gbcard").count() == 9 and w.locator(".gbtab.on").get_attribute("data-tab") == "words", "the Words tab: nine games")
        check(w.locator(".gbfoot .gbtile").count() == 3, "Trophies, This week, Friends")
        w.keyboard.press("Tab")
        w.locator(".gbtab.on").focus()
        w.keyboard.press("ArrowRight")
        w.wait_for_selector(".gbtab.on[data-tab=puzzles]")
        check(w.locator(".gbcard").count() == 7 and w.locator(".gbcard[data-card=meowdoku] use").count() == 1,
              "the Puzzles tab, by the arrow key, includes Meowdoku")
        w.click(".gbtab[data-tab=tables]")
        w.click(".gbcard[data-card=mancala]")
        w.wait_for_selector(".gbsheet")
        check(w.locator(".gbsheet h2").inner_text() == "Mancala", "the card's sheet")
        w.click("button[data-kind=mancala]")
        w.wait_for_url(base + "/play/*")
        w.wait_for_selector(".mancala")
        check("Waiting for someone to join" in w.locator(".status").inner_text(), "waiting for someone: " + w.locator(".status").inner_text())
        gid = int(w.url.rsplit("/", 1)[1])

        m.goto(base + "/play")
        m.wait_for_selector(".gbcard")
        for width in (320, 390):
            m.set_viewport_size({"width": width, "height": 844})
            check(m.locator(".gbcard").evaluate_all("cards => cards[0].offsetTop === cards[2].offsetTop && cards[3].offsetTop > cards[2].offsetTop")
                  and m.locator("html").evaluate("e => e.scrollWidth") <= width, "three game cards across at %d" % width)
        if SHOTS:
            m.screenshot(path=os.path.join(SHOTS, "play-words-phone.png"))
        check(m.locator(".gbfriends").inner_text().find("1 open game you can join") >= 0, "Maya's Friends tile: an open game")
        m.click(".gbtab[data-tab=tables]")
        check(m.locator(".gbcard[data-card=mancala] .gbbadge").inner_text() == "Open game", "the Mancala card says so")
        m.click(".gbcard[data-card=mancala]")
        m.wait_for_selector(".gbsheet a[data-room]")
        check("Join will's game" in m.locator(".gbsheet .gbrooms").inner_text(), "Maya sees Will's open room")
        m.click(".gbsheet a[data-room]")
        m.click("button:has-text('Join this game')")
        m.wait_for_selector("text=Waiting for will.")
        # Will's page learns Maya joined without being loaded again
        w.wait_for_selector("text=Your turn:", timeout=30000)
        check(w.locator("button.pit:not([disabled])").count() == 6, "six pits to sow from")
        check(m.locator("button.pit:not([disabled])").count() == 0, "none for Maya while it's Will's turn")
        if SHOTS:
            os.makedirs(SHOTS, exist_ok=True)
            m.goto(base + "/play")
            m.wait_for_selector(".gbcard")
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
        step_is("Play again")
        # the end of a game with people: each page asks; Will plays again, and Maya's page, following, asks her
        w.wait_for_selector(".again button[data-again=mancala]", timeout=30000)
        m.wait_for_selector(".again button[data-again=mancala]", timeout=30000)
        check(w.locator(".again [data-again]").count() == len(play_rules.AGAIN_ORDER) and "With Maya" in w.locator(".again .note").inner_text(),
              "Will's page asks: Play again, or another game for two")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-again-desktop.png"), full_page=True)
        check(m.locator(".again [aria-pressed=true]").inner_text() == "Tables", "Rematch starts with Tables")
        m.tap(".again [data-again-tab=cards]")
        check(m.locator(".again-grid button:visible").count() == 6 and m.locator("[data-again=lastcard]").is_visible()
              and m.locator("[data-again=tripoly]").is_visible()
              and m.locator("[data-again=mancala]").is_visible(), "Cards and the rematch fit together")
        check(m.evaluate("document.documentElement.scrollWidth <= innerWidth"), "Play again fits on a phone")
        w.click(".again button[data-again=mancala]")
        w.wait_for_url(lambda url: url.rsplit("/", 1)[1] != str(gid))
        again_id = int(w.url.rsplit("/", 1)[1])
        m.wait_for_selector("text=will wants to play again", timeout=40000)
        if SHOTS:
            m.screenshot(path=os.path.join(SHOTS, "play-again-asked-phone.png"), full_page=True)
        m.click(".again button:text-is('Play')")
        m.wait_for_url(base + "/play/%d" % again_id)
        check(again_id != gid and hub.games.game(again_id)["players"] == [hub.games.game(gid)["players"][0], hub.games.game(gid)["players"][1]]
              and hub.games.next_of(gid, hub.games.game(gid)["players"][0])["id"] == again_id, "Maya says yes: the new game, the one after the last")
        w.goto(base + "/play")
        w.wait_for_selector(".gbcard")

        def start(kind):
            w.goto(base + "/play#" + kind)
            w.wait_for_selector(".gbsheet")
            w.click("button[data-kind=%s]" % kind)
            w.wait_for_url(base + "/play/*")
            gid = int(w.url.rsplit("/", 1)[1])
            return gid

        def join(gid):
            m.goto(base + "/play/%d" % gid)
            m.click("button:has-text('Join this game')")

        step_is("People without a Kindle")
        # Will makes a code on his game's page; Grandma types it, and her name, on her phone's /join page, and plays
        gid = start("mancala")
        w.wait_for_selector(".guestinvite button:has-text('Make a code')")
        w.click(".guestinvite button:has-text('Make a code')")
        w.wait_for_selector(".guestinvite .joincode")
        code = w.locator(".guestinvite .joincode").inner_text().replace(" ", "")
        address = w.locator(".guestinvite .joinaddr").inner_text()
        check(re.fullmatch(r"[0-9]{6}", code) is not None and address == base.replace("https://", "") + "/join",
              "a code, and where to type it: %s %s" % (address, code))
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-code-desktop.png"), full_page=True)
        gctx = browser.new_context(has_touch=True, is_mobile=True, viewport={"width": 390, "height": 844})
        gp = gctx.new_page()
        # (a wrong code is answered 404, which the browser reports: that one is expected)
        wrong_code = [True]
        gp.on("console", lambda msg: problems.append(msg.text) if msg.type == "error" and not (wrong_code[0] and "status of 404" in msg.text) else None)
        gp.on("pageerror", lambda err: problems.append(str(err)))
        gp.goto(base + "/join")
        gp.wait_for_selector("#joincode")
        gp.fill("#joincode", "999 999" if code != "999999" else "111 111")
        gp.click("button:text-is('Next')")
        gp.wait_for_selector("text=That code isn't right")
        wrong_code[0] = False
        gp.fill("#joincode", code[:3] + " " + code[3:])
        if SHOTS:
            gp.screenshot(path=os.path.join(SHOTS, "join-code-phone.png"), full_page=True)
        gp.click("button:text-is('Next')")
        gp.wait_for_selector("#joinname")
        check("will's Mancala game" in gp.locator(".joincard").inner_text(), "her code is for Will's Mancala: " + gp.locator(".joincard").inner_text().replace("\n", " | "))
        gp.fill("#joinname", "Grandma")
        if SHOTS:
            gp.screenshot(path=os.path.join(SHOTS, "join-name-phone.png"), full_page=True)
        gp.click("button:text-is('Join')")
        gp.wait_for_selector("text=Waiting for will.", timeout=30000)
        link = gp.url
        check("/play/guest#" in link and "Hello Grandma" in gp.locator(".guesthead").inner_text() and gp.locator("a.iconbtn").count() == 0,
              "in: her own link's page, whose guest she is, and no way into the rest of the hub")
        if SHOTS:
            gp.screenshot(path=os.path.join(SHOTS, "play-guest-joined-phone.png"), full_page=True)
        w.wait_for_selector("text=Your turn:", timeout=30000)
        check(w.locator(".guestinvite").count() == 0, "the seats are taken: no code on Will's page")
        w.click("button[data-pit='2']")
        gp.wait_for_selector("text=Your turn:", timeout=30000)
        gp.click("button.pit:not([disabled]) >> nth=0")
        gp.wait_for_function("() => !document.querySelector('.status').textContent.startsWith('Your turn')", timeout=30000)
        check([e["kind"] for e in hub.games.events(gid, 0)].count("move") >= 2, "Grandma's move on the game's list")
        width = gp.locator("html").evaluate("e => e.scrollWidth")
        check(width <= 391, "her page fits her phone: %d" % width)
        gp.once("dialog", lambda d: d.accept())
        gp.click("button:has-text('Give up')")
        gp.wait_for_selector(".again button[data-again=mancala]", timeout=30000)
        check(gp.locator(".again button").count() == 1, "the end, for a guest: Play again, the same game")
        w.wait_for_selector(".again button[data-again=mancala]", timeout=30000)
        w.click(".again button[data-again=mancala]")
        w.wait_for_url(lambda url: url.rsplit("/", 1)[1] != str(gid))
        gp.wait_for_selector("text=will wants to play again", timeout=40000)
        gp.click(".again button:text-is('Play')")
        gp.wait_for_selector("text=Waiting for will.", timeout=30000)
        check(gp.url == link and gctx.cookies() == [], "still her link's page, and no cookie in her browser")
        if SHOTS:
            gp.screenshot(path=os.path.join(SHOTS, "play-guest-again-phone.png"), full_page=True)
        # the /join page again: her browser knows her, and takes her back to her games
        gp.goto(base + "/join")
        gp.wait_for_selector(".joinmine button:has-text('Grandma')")
        if SHOTS:
            gp.screenshot(path=os.path.join(SHOTS, "join-again-phone.png"), full_page=True)
        gp.click(".joinmine button:has-text('Grandma')")
        gp.wait_for_selector("text=Waiting for will.", timeout=30000)
        check(gp.url == link, "back to her games from /join: " + gp.url)
        gctx.close()

        step_is("New game with people")
        temporary = hub.db.guest_for(hub.db.user_by_name("will")["id"], "Pat")
        # Will's Word Tiles sheet: With people…: Maya ticked, a seat for someone without a Kindle, a turn within a week
        maya = hub.db.user_by_name("maya")["id"]
        w.goto(base + "/play#wordtiles")
        w.wait_for_selector(".gbsheet")
        w.click("button[data-people=wordtiles]")
        w.wait_for_selector(".gbsheet .gbperson")
        w.check(".gbsheet input[data-person='%d']" % temporary)
        options = w.locator(".gbsheet .gbpeople > div").filter(has_text="Pat · your guest")
        options.locator("summary").click()
        w.once("dialog", lambda dialog: dialog.accept())
        options.get_by_text("Remove guest", exact=True).click()
        options.wait_for(state="detached")
        check(not hub.db.is_guest(temporary), "removing a selected guest clears the seat and removes their profile")
        check(w.inner_text(".gbsheet .gbstart") == "Choose who to invite" and w.locator(".gbsheet .gbstart").is_disabled()
              and w.locator(".gbsheet .gbperson").all_inner_texts() == ["Maya", "Grandma · your guest"],
              "With people…: the people on the hub and your guests, nobody chosen yet: %r" % w.locator(".gbsheet .gbperson").all_inner_texts())
        w.click(".gbsheet summary:has-text('Manage guest')")
        w.click(".gbsheet button:has-text('New private link')")
        address = w.locator(".gbsheet input[aria-label='Private guest link']").input_value()
        check("/play/guest#" in address and address != link and w.locator(".gbsheet .gbstart").is_disabled(),
              "a new return link for a guest without selecting them for this game")
        w.click(".gbsheet summary:has-text('Manage guest')")
        w.check(".gbsheet input[data-person='%d']" % maya)
        w.click(".gbsheet .gbstepper button[aria-label='One more']")
        w.select_option("#gbpace", "7")
        check(w.inner_text(".gbsheet .gbstart") == "Invite Maya and someone without a Kindle" and "Up to 3 · 2 chosen" in w.inner_text(".gbsheet .gbstanding"),
              "…Maya and a seat for someone without a Kindle: " + w.inner_text(".gbsheet .gbstart"))
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-with-people-desktop.png"), full_page=True)
        w.click(".gbsheet .gbstart")
        w.wait_for_url(lambda url: re.search(r"/play/[0-9]+$", url) is not None)
        w.wait_for_selector(".guestinvite .joincode")
        gid = int(w.url.rsplit("/", 1)[1])
        game = hub.games.game(gid)
        check(game["invited"] == [maya] and game["seats"] == 3 and game["setup"].get("pace") == 7 and not game["open"]
              and re.fullmatch(r"[0-9]{3} [0-9]{3}", w.inner_text(".guestinvite .joincode")) is not None,
              "…the game made with Maya asked, and its code made at once on its page")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-with-people-code-desktop.png"), full_page=True)
        m.goto(base + "/play/%d" % gid)
        m.wait_for_selector("text=will asks you to play Word Tiles.")
        m.click(".again button:text-is('Play'), button:text-is('Play')")
        m.wait_for_function("() => !document.body.innerText.includes('asks you to play')", timeout=30000)
        check(maya in hub.games.game(gid)["players"], "Maya says yes on her page (a phone's too)")

        step_is("Hangman")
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

        step_is("Battleship")
        # Battleship: both put their fleets to sea; Will fires
        gid = start("battleship")
        w.click("button:has-text('Shuffle')")
        # the fleet is drawn as five ships, each lying over its own squares, with the squares under it left as sea
        ships_fit = """() => {
          const names = {1: 'Carrier', 2: 'Battleship', 3: 'Cruiser', 4: 'Submarine', 5: 'Destroyer'};
          const sizes = {1: 5, 2: 4, 3: 3, 4: 3, 5: 2};
          const seas = [...document.querySelectorAll('figure.sea')].filter(f => f.querySelector('.bsship'));
          return seas.length > 0 && seas.every(f => [...f.querySelectorAll('.bsship')].every(s => {
            const id = s.dataset.ship, b = s.getBoundingClientRect();
            const sqs = [...f.querySelectorAll('.sq.under')].filter(q => (q.getAttribute('aria-label') || '').includes(names[id]));
            if (sqs.length !== sizes[id] || !s.querySelector('svg .hull')) return false;
            const r = sqs.map(q => q.getBoundingClientRect());
            const near = (a, c) => Math.abs(a - c) < 1.5;
            return near(b.left, Math.min(...r.map(x => x.left))) && near(b.right, Math.max(...r.map(x => x.right)))
              && near(b.top, Math.min(...r.map(x => x.top))) && near(b.bottom, Math.max(...r.map(x => x.bottom)));
          }));
        }"""
        w.wait_for_selector(".bsship")
        check(w.locator(".bsship").count() == 5 and sorted(w.locator(".bsship").evaluate_all("l => l.map(e => e.dataset.ship)")) == ["1", "2", "3", "4", "5"]
              and w.locator(".sq.ship").count() == 17 and w.locator(".sq.ship.under").count() == 17 and w.evaluate(ships_fit),
              "placing a fleet: five ships drawn, each over its own squares (17 in all)")
        check(w.locator(".sq.ship").first.evaluate("e => getComputedStyle(e).backgroundColor") == w.locator(".sq:not(.ship)").first.evaluate("e => getComputedStyle(e).backgroundColor")
              and "your " in w.locator(".sq.ship").first.get_attribute("aria-label"), "the squares under a ship are sea, and say which ship is there")
        before = w.locator(".bsship").evaluate_all("l => l.map(e => e.style.gridRow + '|' + e.style.gridColumn).join(';')")
        for _try in range(4):
            w.click("button:has-text('Shuffle')")
            if w.locator(".bsship").evaluate_all("l => l.map(e => e.style.gridRow + '|' + e.style.gridColumn).join(';')") != before:
                break
        check(w.locator(".bsship").evaluate_all("l => l.map(e => e.style.gridRow + '|' + e.style.gridColumn).join(';')") != before and w.evaluate(ships_fit),
              "Shuffle moves the ships")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-battleship-placing-desktop.png"), full_page=True)
        w.click("button:has-text('Put to sea')")
        w.wait_for_selector("text=Waiting for someone to join", timeout=30000)
        join(gid)
        m.click("button:has-text('Put to sea')")
        m.wait_for_selector("text=will's turn.", timeout=30000)
        w.wait_for_selector("text=Your turn: fire", timeout=30000)
        # (the fleets are shuffled, so the hub is asked where they lie: Will's first shot is at Maya's Cruiser, a hit on
        # a ship that stays afloat to the end. Fired at a square of the test's own choosing it was a hit one game in
        # six, and the end then looked different.)
        hers = {int(c): ship for c, ship in hub.games.keep_of(gid, maya).items()}
        his = {int(c): ship for c, ship in hub.games.keep_of(gid, hub.db.user_by_name("will")["id"]).items()}
        first = min(c for c, ship in hers.items() if ship == 3)
        named = "ABCDEFGHIJ"[(first - 1) % 10] + str((first - 1) // 10 + 1)
        w.click("figure.sea:first-child button.sq[data-at='%d']" % first)
        w.wait_for_selector("text=Maya's turn.")
        m.wait_for_selector("text=will fired at %s" % named, timeout=30000)
        check(m.locator("figure.sea:nth-child(2) .sq[data-at='%d']" % first).inner_text() == "✕"
              and w.locator("figure.sea:first-child .sq[data-at='%d']" % first).get_attribute("aria-label") == named + ": a hit", "Maya's fleet shows Will's shot: a hit, and he isn't told on what")
        # each page draws its own fleet as ships; of the other's sea nothing is drawn till a ship is sunk
        check(m.locator("figure.sea:nth-child(2) .bsship").count() == 5 and m.locator("figure.sea:nth-child(1) .bsship").count() == 0
              and w.locator("figure.sea:nth-child(2) .bsship").count() == 5 and w.locator("figure.sea:nth-child(1) .bsship").count() == 0
              and m.evaluate(ships_fit) and w.evaluate(ships_fit), "each sees their own fleet as ships, and none of the other's")
        check(m.locator("figure.sea:nth-child(2) .bsship .burn").count() == 1 and m.locator("figure.sea:nth-child(2) .bsship[data-ship='3'] .burn").count() == 1,
              "a hit is a cross on the ship's deck (Will's first shot hit her Cruiser)")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-battleship-desktop.png"), full_page=True)
            m.screenshot(path=os.path.join(SHOTS, "play-battleship-phone.png"), full_page=True)
        width = m.locator("html").evaluate("e => e.scrollWidth")
        check(width <= 391, "Battleship fits a phone: %d" % width)
        # Will sinks Maya's Destroyer (she fires at water in between): it's drawn where it lay, sunk, on both pages
        destroyer = sorted(c for c, ship in hers.items() if ship == 5)
        water = [c for c in range(1, 101) if c not in his]
        for n, target in enumerate(destroyer):
            m.wait_for_selector("text=Your turn: fire", timeout=30000)
            m.locator("figure.sea:first-child button.sq[data-at='%d']" % water[n]).tap()
            w.wait_for_selector("text=Your turn: fire", timeout=30000)
            w.click("figure.sea:first-child button.sq[data-at='%d']" % target)
        w.wait_for_selector("figure.sea:first-child .bsship.sunk[data-ship='5']", timeout=30000)
        m.wait_for_selector("figure.sea:nth-child(2) .bsship.sunk[data-ship='5']", timeout=30000)
        check(w.locator("figure.sea:first-child .bsship").count() == 1 and w.locator("figure.sea:first-child .bsship.sunk .burn").count() == 2
              and w.locator("figure.sea:first-child .sq.hit.sunk.under").count() == 2 and "1 of 5 sunk" in w.locator("figure.sea:first-child figcaption").inner_text()
              and "their Destroyer, sunk" in w.locator("figure.sea:first-child .sq.sunk").first.get_attribute("aria-label") and w.evaluate(ships_fit),
              "a sunk ship is drawn where it lay in their sea, with a cross on each of its squares")
        check(m.locator("figure.sea:nth-child(2) .bsship.sunk").count() == 1 and m.locator("figure.sea:nth-child(2) .bsship:not(.sunk)").count() == 4
              and m.locator("figure.sea:nth-child(2) .bsship.sunk .burn").count() == 2 and m.evaluate(ships_fit), "and on her own page it's her sunk ship among the four afloat")
        check(m.locator("html").evaluate("e => e.scrollWidth") <= 391, "Battleship with a ship sunk fits a phone")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-battleship-sunk-desktop.png"), full_page=True)
            m.screenshot(path=os.path.join(SHOTS, "play-battleship-sunk-phone.png"), full_page=True)
        # the game given up: the hub shows what was left of the other's fleet, as ships too
        m.wait_for_selector("text=Your turn: fire", timeout=30000)
        m.once("dialog", lambda d: d.accept())
        m.click("button:has-text('Give up')")
        w.wait_for_selector("figure.sea:first-child .bsship:not(.sunk)", timeout=30000)
        shown = (w.locator("figure.sea:first-child .bsship").count(), w.locator("figure.sea:first-child .bsship.sunk").count(),
                 w.locator("figure.sea:first-child button.sq").count(), w.evaluate(ships_fit))
        check(shown == (5, 1, 0, True), "over: the rest of Maya's fleet is shown as ships; nothing left to fire at: %r" % (shown,))
        check(w.locator("figure.sea:first-child .bsship[data-ship='3']:not(.sunk) .burn").count() == 1
              and w.locator("figure.sea:first-child .sq[data-at='%d']" % first).get_attribute("aria-label") == named + ": a hit: their Cruiser",
              "…her Cruiser afloat with Will's hit on its deck, and the square now says which ship he hit")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-battleship-over-desktop.png"), full_page=True)

        step_is("Bingo")
        # Bingo: Will sets the call time; both press Ready, and the hub starts calling once both are
        gid = start("bingo")
        join(gid)
        m.wait_for_selector(".bready button:has-text('Ready')", timeout=30000)
        check(m.locator("#bingo-every").count() == 0, "only whoever made the game sets the call time")
        w.wait_for_selector("#bingo-every", timeout=30000)
        w.select_option("#bingo-every", "10")
        w.wait_for_selector("text=A ball every 10 seconds now.")
        m.click(".bready button:has-text('Ready')")
        m.wait_for_selector("text=You're ready. Calling starts when everyone is: a ball every 10 seconds.", timeout=30000)
        w.wait_for_selector("text=Ready: Maya", timeout=30000)
        check(w.locator(".ball").count() == 0, "no ball till everyone's ready")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-bingo-ready-desktop.png"), full_page=True)
            m.screenshot(path=os.path.join(SHOTS, "play-bingo-ready-phone.png"), full_page=True)
        w.click(".bready button:has-text('Ready')")
        w.wait_for_selector(".ball", timeout=30000)
        m.wait_for_selector(".ball", timeout=30000)
        check(w.locator(".bcard .sq").count() == 25, "Will's card")
        if SHOTS:
            m.screenshot(path=os.path.join(SHOTS, "play-bingo-phone.png"), full_page=True)
        # Start anyway: another room, Will ready and Maya in it but not; Will starts the calling without her Ready
        gid = start("bingo")
        join(gid)
        m.wait_for_selector(".bready button:has-text('Ready')", timeout=30000)
        w.wait_for_selector(".bready button:has-text('Ready')", timeout=30000)
        check(w.locator("button[data-start]").count() == 0, "no Start anyway before whoever made the room is ready")
        w.click(".bready button:has-text('Ready')")
        w.wait_for_selector("button[data-start]", timeout=30000)
        check(m.locator("button[data-start]").count() == 0 and w.locator(".ball").count() == 0 and "Not yet: Maya" in w.locator(".bready").inner_text(),
              "Will, ready, is offered Start anyway; Maya isn't; no ball yet")
        if SHOTS:
            w.screenshot(path=os.path.join(SHOTS, "play-bingo-start-anyway-desktop.png"), full_page=True)
        asked = []
        w.once("dialog", lambda d: (asked.append(d.message), d.dismiss()))
        w.click("button[data-start]")
        check(asked == ["Start calling now, without waiting for Maya?"] and w.locator(".ball").count() == 0, "it asks first, naming who it won't wait for; No leaves it be")
        w.once("dialog", lambda d: d.accept())
        w.click("button[data-start]")
        w.wait_for_selector(".ball", timeout=30000)
        m.wait_for_selector(".ball", timeout=30000)
        check(w.locator("button[data-start]").count() == 0 and w.locator(".bready").count() == 0 and "will started the calling." in m.locator(".plays").inner_text(),
              "started: a ball on both pages, and Maya's says who started the calling")

        step_is("Mosaic")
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

        step_is("Word Tiles")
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
        check(m.locator(".playboard").evaluate("e => e.scrollWidth <= e.clientWidth"), "no sideways scrolling inside Word Tiles")
        check(m.locator(".wtrack").evaluate("e => e.offsetHeight < 60"), "all seven tiles fit on one row")
        check(width <= 391, "Word Tiles fits a phone: %d" % width)
        # The board's own puzzles (gzhub/puzzles.py, gzhub/tilegames.py): each started from its card's sheet, played by
        # tapping, typing and drawing; Will on a desktop, Maya on her phone
        def new_game(page, kind, theme=None, level=None):
            page.goto(base + "/play#" + kind)
            page.wait_for_selector(".gbsheet")
            if theme:
                page.select_option("#gbtheme-" + kind, theme)
            if level:
                page.click(".gbsheet .gbseg button[data-choice=%s]" % level)
            page.click(".gbsheet .gbstart")
            page.wait_for_url("**/play/solo/" + kind)
            page.wait_for_selector(".playboard > *")

        def sent(page, what):
            """Do `what` and wait for the hub's answer to the move it sends."""
            with page.expect_response(lambda r: "/play/api/solo/" in r.url and r.request.method == "POST"):
                what()

        def kept(uid, kind=None):
            games = solo.read(hub.db, uid)[0]
            return games["play"][kind] if kind else games

        def fits(page, what):
            width = page.locator("html").evaluate("e => e.scrollWidth")
            if page.locator(".playboard").count():
                check(page.locator(".playboard").evaluate("e => e.scrollWidth <= e.clientWidth"), "no sideways scrolling inside " + what)
            check(width <= 391, "%s fits a phone: %d" % (what, width))

        def shot(page, name):
            if SHOTS:
                page.screenshot(path=os.path.join(SHOTS, name + ".png"), full_page=True)

        step_is("the crossword")
        # the crossword, typed on Maya's phone: an easy one (each word's first letter printed); a word at a time from its clue
        new_game(m, "cross", "space", "easy")
        cw, _fill = puzzles.set_cross(kept(maya_id, "cross"))
        cells = puzzles.cross_cells(cw)
        check(len(cells) == m.locator(".cwsq").count(), "a square on the page for each of the crossword's")
        filled = {(w["y"] - 1) * cw["cols"] + w["x"] for w in cw["words"]}
        shot(m, "play-crossword-phone")
        fits(m, "The crossword")
        for i, word in enumerate(cw["words"], 1):
            m.click(".cwclues li[data-word=%s%d] button" % (word["d"], i))
            for k in range(len(word["word"])):
                cell = (word["y"] + (k if word["d"] == "d" else 0) - 1) * cw["cols"] + word["x"] + (k if word["d"] == "a" else 0)
                if cell not in filled:
                    m.keyboard.type(word["word"][k].lower())
                    filled.add(cell)
        m.wait_for_selector("text=Solved!", timeout=30000)
        check(kept(maya_id)["history"][0]["k"] == "cross", "the crossword in Maya's history")

        step_is("the word search")
        # the word search, on Will's desktop: dragged across each word; the last one tapped, first letter then last
        new_game(w, "words", "food")
        ws, _found = puzzles.set_words(kept(will_id, "words"))

        def middle(page, sel):
            box = page.locator(sel).bounding_box()
            return box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
        for n, word in enumerate(ws["words"]):
            end = (word["x"] + word["dx"] * (len(word["word"]) - 1), word["y"] + word["dy"] * (len(word["word"]) - 1))
            first, last = ".wsc[data-x='%d'][data-y='%d']" % (word["x"], word["y"]), ".wsc[data-x='%d'][data-y='%d']" % end
            if n < len(ws["words"]) - 1:
                x, y = middle(w, first)
                w.mouse.move(x, y)
                w.mouse.down()
                x, y = middle(w, last)
                w.mouse.move(x, y, steps=6)
                sent(w, w.mouse.up)
            else:
                w.click(first)
                w.wait_for_selector(".wsc.first")
                sent(w, lambda: w.click(last))
            w.wait_for_selector(".wslist li.found:text-is('%s')" % word["word"])
        w.wait_for_selector("text=Every word found!")
        shot(w, "play-wordsearch-desktop")

        step_is("the scramble")
        # the scramble, on Maya's phone: two letters tapped to swap them
        new_game(m, "scramble", "animals")
        for _i in range(60):
            sc = kept(maya_id, "scramble")["scramble"]
            if puzzles.scramble_done(sc):
                break
            e = sc["words"][sc["at"] - 1]
            i = [k for k in range(len(e["w"])) if e["cur"][k] != e["w"][k]][0]
            j = [k for k in range(i + 1, len(e["w"])) if e["cur"][k] == e["w"][i]][0]
            m.click(".sct[data-letter='%d']" % (i + 1))
            m.wait_for_selector(".sct.picked")
            sent(m, lambda: m.click(".sct[data-letter='%d']" % (j + 1)))
        m.wait_for_selector("text=Every word put right!")
        fits(m, "The scramble")

        step_is("the maze")
        # the maze, on Will's desktop: an arrow key walks; then the way out drawn with the mouse
        new_game(w, "maze", level="easy")
        mzs = kept(will_id, "maze")
        cols, rows = mzs["maze_size"]["cols"], mzs["maze_size"]["rows"]
        mz = puzzles.maze(mzs["day"], cols, rows)
        side = [d for d in "es" if puzzles.maze_open(mz, 1, d)][0]
        w.locator(".mzsvg").evaluate("e => e.scrollIntoView({block: 'center'})")
        sent(w, lambda: w.keyboard.press("ArrowRight" if side == "e" else "ArrowDown"))
        w.wait_for_timeout(200)  # (drawn again)
        at = kept(will_id, "maze")["maze"]["at"]
        check(at != 1, "an arrow key walks the maze")
        prev, todo = {at: 0}, [at]
        while todo:
            c = todo.pop(0)
            for d in "nesw":
                if puzzles.maze_open(mz, c, d):
                    nxt = c + puzzles.SIDES[d][2] * cols + puzzles.SIDES[d][1]
                    if nxt not in prev:
                        prev[nxt] = c
                        todo.append(nxt)
        route, c = [], cols * rows
        while c:
            route.insert(0, c)
            c = prev[c]
        box = w.locator(".mzsvg").bounding_box()

        def centre(cell):
            return (box["x"] + ((cell - 1) % cols + 0.7) / (cols + 0.4) * box["width"], box["y"] + ((cell - 1) // cols + 0.7) / (rows + 0.4) * box["height"])
        w.mouse.move(*centre(route[0]))
        w.mouse.down()
        for cell in route[1:]:
            w.mouse.move(*centre(cell), steps=2)
        sent(w, w.mouse.up)
        w.wait_for_selector("text=Out! You found the way.")
        shot(w, "play-maze-desktop")

        step_is("Meowdoku")
        new_game(m, "meowdoku", level="normal")
        cats = kept(maya_id, "meowdoku")["meowdoku"]
        check(m.locator(".mtrack svg").count() == 10 and m.locator(".mcell").count() == 100,
              "one cat per color on a ten by ten board")
        fits(m, "Meowdoku")
        cell = ".mcell[data-cell='%d']" % (cats["answer"].index("C") + 1)
        m.tap(cell)
        m.wait_for_selector(cell + "[data-state=x]")
        m.tap("[data-tool=cat]")
        m.tap(cell)
        m.wait_for_selector(cell + "[data-state=C]")
        check(m.locator(".mcell[data-state=X]").count() >= 18, "row and column crossed off")
        check(m.locator(".mcell use[href='#cat-1']").first.evaluate("e => e.getBBox().width > 0"), "cat artwork visible")
        m.tap("[data-tool=hint]")
        m.wait_for_selector(":nth-match(.mtrack .found, 2)")
        shot(m, "play-meowdoku-phone")
        m.reload()
        m.wait_for_selector(cell + "[data-state=C]")

        step_is("the sudoku")
        # the sudoku, on Maya's phone: a square, then a number on the pad (or the keys)
        new_game(m, "sudoku", level="easy")
        su = kept(maya_id, "sudoku")["sudoku"]
        blanks = [i + 1 for i in range(81) if su["given"][i] == "0"]
        fits(m, "The sudoku")
        shot(m, "play-sudoku-phone")
        for n, i in enumerate(blanks):
            m.click(".susq[data-cell='%d']" % i)
            if n < 3:
                m.click(".supad button[data-number='%s']" % su["answer"][i - 1])
            else:
                m.keyboard.press(su["answer"][i - 1])
        m.wait_for_selector("text=Solved!", timeout=30000)

        step_is("Mahjong")
        # Mahjong, on Will's desktop: a tile that isn't free; then three pairs
        new_game(w, "mahjong")
        mjg = kept(will_id)["mahjong"]["game"]
        on = {(t["x"], t["y"], t["z"]) for t in mjg["tiles"]}
        # (one held by both its sides, with nothing on top: a click on one under another would land on the one on top)
        blocked = [i + 1 for i, t in enumerate(mjg["tiles"]) if not tilegames.free(mjg["tiles"], i + 1) and (t["x"], t["y"], t["z"] + 1) not in on][0]
        w.locator(".mjt[data-tile='%d']" % blocked).click(force=True)
        w.wait_for_selector("text=That tile isn't free")
        for a, b2 in mjg["plan"][:3]:
            w.click(".mjt[data-tile='%d']" % a)
            w.wait_for_selector(".mjt.picked")
            sent(w, lambda: w.click(".mjt[data-tile='%d']" % b2))
            # The HTTP response can arrive before the page has removed the pair.
            w.wait_for_selector(".mjt[data-tile='%d']" % b2, state="detached")
        check(w.locator(".mjt").count() == len(mjg["tiles"]) - 6, "three pairs taken off")
        check(kept(will_id)["mahjong"]["game"]["moves"] == mjg["plan"][:3], "the pairs in Will's record")
        shot(w, "play-mahjong-desktop")

        step_is("Pattern Tiles")
        # Pattern Tiles, on Maya's phone: a tile, a hint, the tile it marks
        new_game(m, "pattern")
        sent(m, lambda: m.click(".ptt[data-tile='1']"))
        m.wait_for_selector(".ptt.at[data-tile='1']")
        m.click("button:has-text('Hint')")
        m.wait_for_selector(".ptt.hint")
        sent(m, lambda: m.click(".ptt.hint"))
        m.wait_for_selector("text=Run 1")
        fits(m, "Pattern Tiles")
        shot(m, "play-pattern-phone")

        step_is("Triangles")
        # Triangles, on Will's desktop: every line, a dot then another
        new_game(w, "triangles")
        tk = kept(will_id)["triangles"]["game"]
        for line in tilegames.build(tilegames.picture(tk["pic"]))["lines"]:
            w.click("g.trdot[data-dot='%d']" % line["a"])
            w.wait_for_selector("g.trdot.picked")
            sent(w, lambda: w.click("g.trdot[data-dot='%d']" % line["b"]))
        w.wait_for_selector("text=It's a %s!" % tilegames.picture(tk["pic"])["title"])
        shot(w, "play-triangles-desktop")

        step_is("the board again")
        # the board again: Will's Mahjong is going (its card's ring), with his rooms in Keep playing; Maya's week counts her puzzles
        w.goto(base + "/play#puzzles")
        w.wait_for_selector(".gbcard.going[data-card=mahjong]")
        check(sorted(c.get_attribute("data-card") for c in w.locator(".gbcard.going").all()) == ["mahjong", "mosaic"], "Mahjong and Will's Mosaic room going under Puzzles")
        check("more under the tabs" in w.locator(".gblabel").inner_text(), "Keep playing: %r" % w.locator(".gblabel").inner_text())
        m.goto(base + "/play")
        m.wait_for_selector(".gbweek")
        check("3 finished in all" in m.locator(".gbweek").inner_text(), "Maya's week: %r" % m.locator(".gbweek").inner_text())
        check(m.locator(".gbweek .gbday.on").count() == 1, "today played")
        fits(m, "The board")
        shot(m, "play-board-phone")
        shot(w, "play-board-desktop")

        step_is("Five Letters with two")
        # Five Letters head to head: Will chooses a word on his page, Maya hers on her phone; each guesses the other's,
        # the hub marking every guess; neither page has the other's word until the end
        w.goto(base + "/play#wordguess")
        w.wait_for_selector(".gbsheet .gbpeoplebtn")
        sheet = w.locator(".gbsheet").inner_text()
        check("with people" in sheet.lower() and "on your hub" in sheet.lower() and w.locator(".gbsheet button[data-kind=wordguess]").count() == 1,
              "Five Letters' card: on your own as before, and with people: %r" % sheet[:300])
        w.click(".gbsheet button[data-kind=wordguess]")
        w.wait_for_url(base + "/play/*")
        gid = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector("#duelword")
        check("Choose a five-letter word for whoever joins to guess." in w.locator(".status").inner_text(), "Will chooses first: " + w.locator(".status").inner_text())
        w.fill("#duelword", "crane")
        w.click("button:has-text('Choose this word')")
        w.wait_for_selector("text=Your word for the other player: CRANE")
        join(gid)
        m.wait_for_selector("#duelword", timeout=30000)
        check(not m.locator("#duelword").evaluate("e => e === document.activeElement"), "the phone's own keyboard stays closed")
        # (this hub's word list is four short words: both choose from GZreader's own everyday words)
        for letter in "TOOTH":
            m.locator("button.flkey[data-letter=%s]" % letter).tap()
        check(m.input_value("#duelword") == "TOOTH", "a word typed on the page's keys")
        m.locator("button:has-text('Choose this word')").tap()
        m.wait_for_selector("button:has-text('Guess')", timeout=30000)
        w.wait_for_selector("button:has-text('Guess')", timeout=30000)
        check("CRANE" not in m.content() and "TOOTH" not in w.content(), "neither page has the other's word")
        w.fill("#duelword", "other")
        w.click("button:has-text('Guess')")
        w.wait_for_selector(".fl:not(.flsmall) .flrow:first-child .flsq.y")
        w.fill("#duelword", "touch")
        w.click("button:has-text('Guess')")
        w.wait_for_selector(".fl:not(.flsmall) .flrow:nth-child(2) .flsq.g")
        marks = w.locator(".fl:not(.flsmall) .flrow:nth-child(-n+2) .flsq").evaluate_all("l => l.map(e => e.classList.contains('g') ? 'g' : e.classList.contains('y') ? 'y' : '.').join('')")
        check(marks == "yyy..gg..g", "OTHER and TOUCH against TOOTH, marked by the hub: " + marks)
        check(w.locator("button.flkey.g[data-letter=O]").count() == 1 and w.locator("button.flkey.n[data-letter=E]").count() == 1, "the keyboard knows O and E")
        m.wait_for_selector("text=will guessed TOUCH: 3 in place.", timeout=30000)
        check(m.locator(".flthem .flsmall .flsq").count() == 10 and "will on your word" in m.locator(".flthem").inner_text(), "Maya sees how Will's guesses at her word were marked")
        for word in ("crown", "plate"):
            for letter in word.upper():
                m.locator("button.flkey[data-letter=%s]" % letter).tap()
            m.locator("button:has-text('Guess')").tap()
            m.wait_for_selector(".fl:not(.flsmall) .flrow:nth-child(%d) .flsq.g" % (1 if word == "crown" else 2))
        check("Guess will's word: 4 guesses left." in m.locator(".status").inner_text(), "Maya guesses twice running (no turns): " + m.locator(".status").inner_text())
        fits(m, "Five Letters with two")
        shot(m, "play-fiveletters-two-phone")
        w.fill("#duelword", "tooth")
        w.click("button:has-text('Guess')")
        w.wait_for_selector("text=You got it in 3 guesses. Maya is still guessing your word.")
        check(w.locator("#duelword").count() == 0 and w.locator("button:has-text('Give up')").count() == 0 and m.locator("button:has-text('Give up')").count() == 1,
              "Will has finished: nothing more to type, and nothing to give up (Maya, still guessing, may)")
        shot(w, "play-fiveletters-two-desktop")
        for n, word in enumerate(("GRADE", "CRANE"), 3):
            for letter in word:
                m.locator("button.flkey[data-letter=%s]" % letter).tap()
            m.locator("button:has-text('Guess')").tap()
            m.wait_for_selector(".fl:not(.flsmall) .flrow:nth-child(%d) .flsq.g" % n)
        m.wait_for_selector("text=will wins. You: 4 guesses. will: 3 guesses. will's word was CRANE.", timeout=30000)
        w.wait_for_selector("text=You win! You: 3 guesses. Maya: 4 guesses. Maya's word was TOOTH.", timeout=30000)
        over = hub.games.game(gid)
        check(over["state"] == "over" and over["result"] == {"winner": will_id, "tries": [3, 4]}, "over on the hub, Will's in fewer guesses: %r" % (over["result"],))
        check(w.locator(".again button").count() >= 1, "the end asks to play again")

        step_is("Closing a game")
        # Close a game from the lists (a card's sheet, Friends) and from the game's own page: whoever started it, or a
        # manager of the hub (Will). It's over for everyone, with nobody winning.
        m.goto(base + "/play#mancala")
        m.wait_for_selector(".gbsheet button[data-kind=mancala]")
        m.locator(".gbsheet button[data-kind=mancala]").tap()
        m.wait_for_url(base + "/play/*")
        closing = int(m.url.rsplit("/", 1)[1])
        m.wait_for_selector("button[data-close='%d']" % closing)
        check(m.locator("button[data-close='%d']" % closing).inner_text() == "Close game", "Maya's own game: Close game on its page")
        # (Maya's open game is in Will's lists, to join; and his to close: he manages the hub)
        key = ".gbsheet .gbrooms button[data-close='%d']" % closing
        w.goto(base + "/play#mancala")
        w.wait_for_selector(key)
        w.once("dialog", lambda d: d.dismiss())
        w.click(key)
        check(hub.games.game(closing)["state"] == "playing", "it asks first: answering no closes nothing")
        w.once("dialog", lambda d: d.accept())
        w.click(key)
        w.wait_for_function("k => document.querySelector('.gbsheet[data-sheet=mancala]') && !document.querySelector(k)", arg=key)
        got = hub.games.game(closing)
        check(got["state"] == "over" and got["result"] == {"by": will_id, "closed": True}, "Will closes it from the Mancala card's list: over on the hub, nobody's: %r" % (got["result"],))
        m.wait_for_selector("text=This game was closed on the hub. Nobody wins.", timeout=30000)
        check(m.locator("button[data-close]").count() == 0 and m.locator(".again").count() == 0, "Maya's page says it was closed: nothing left to close, and no Play again")
        # from the game's own page
        gid = start("mancala")
        w.wait_for_selector("button[data-close='%d']" % gid)
        w.once("dialog", lambda d: d.accept())
        w.click("button[data-close='%d']" % gid)
        w.wait_for_selector("text=This game was closed on the hub. Nobody wins.")
        check(hub.games.game(gid)["result"] == {"by": will_id, "closed": True} and w.locator("button[data-close]").count() == 0, "Will closes one of his own from its page")
        # Friends lists every game: Close on the ones that are yours to close
        gid = start("mancala")
        join(gid)
        m.wait_for_selector("text=Waiting for will.", timeout=30000)
        m.goto(base + "/play")
        m.wait_for_selector(".gbfriendshead")
        m.locator(".gbfriendshead").tap()
        m.wait_for_selector(".gbsheet .gbrooms a")
        check(m.locator(".gbsheet .gbrooms button[data-close='%d']" % gid).count() == 0, "a game Will started: no Close for Maya")
        fits(m, "Friends")
        key = ".gbsheet .gbrooms button[data-close='%d']" % gid
        w.goto(base + "/play")
        w.wait_for_selector(".gbfriendshead")
        w.click(".gbfriendshead")
        w.wait_for_selector(key)
        shot(w, "play-friends-close-desktop")
        # (as narrow as a phone: the name, whose go it is and Close still fit on a line's width)
        w.set_viewport_size({"width": 390, "height": 844})
        narrow = w.locator("html").evaluate("e => e.scrollWidth")
        inside = w.locator(".gbsheet .gbrooms li").evaluate_all("l => l.every(e => e.scrollWidth <= e.clientWidth + 1)")
        check(narrow <= 391 and inside, "Friends with Close fits a phone: %d" % narrow)
        shot(w, "play-friends-close-phone")
        w.set_viewport_size({"width": 1100, "height": 900})
        w.once("dialog", lambda d: d.accept())
        w.click(key)
        w.wait_for_function("k => document.querySelector('.gbsheet') && !document.querySelector(k)", arg=key)
        check(hub.games.game(gid)["state"] == "over" and "Friends" in w.locator(".gbsheet h2").inner_text(), "Will closes it from Friends, and the list comes back without it")

        step_is("Leaving a game")
        # Leave game (the owner, 2026-12-21: "any player should be able to close a game their in, it should say leave
        # game, and show a message that they are forfeiting"): beside every game you're in, in the lists; and on a
        # game's own page where the game has no Give up. It says what leaving does before it's done.
        gid = start("mancala")
        join(gid)
        m.wait_for_selector("text=Waiting for will.", timeout=30000)
        check(m.locator("button:has-text('Give up')").count() == 1 and m.locator("button[data-leave]").count() == 0,
              "a game for two has Give up on its page: that's what leaving it is, so there's no second key there")
        m.goto(base + "/play")
        m.wait_for_selector(".gbfriendshead")
        m.locator(".gbfriendshead").tap()
        key = ".gbsheet .gbrooms button[data-leave='%d']" % gid
        m.wait_for_selector(key)
        check(m.locator(key).inner_text() == "Leave game" and m.locator(".gbsheet .gbrooms button[data-close='%d']" % gid).count() == 0,
              "Friends, a game Will started: Leave game for Maya, and no Close")
        fits(m, "Friends with Leave game")
        shot(m, "play-friends-leave-phone")
        asked = []
        m.once("dialog", lambda d: (asked.append(d.message), d.dismiss()))
        m.locator(key).tap()
        check(asked == ["Leave this game with will?\n\nYou forfeit the game, and will wins."] and hub.games.game(gid)["state"] == "playing",
              "Leave game asks first, saying it's a forfeit and who wins; answering no leaves nothing: %r" % (asked,))
        m.once("dialog", lambda d: d.accept())
        m.locator(key).tap()
        m.wait_for_function("k => document.querySelector('.gbsheet') && !document.querySelector(k)", arg=key)
        got = hub.games.game(gid)
        check(got["state"] == "over" and got["result"] == {"winner": will_id, "resigned": maya_id} and "Friends" in m.locator(".gbsheet h2").inner_text(),
              "Maya leaves it from Friends: over on the hub, Will's win, and the list comes back without it: %r" % (got["result"],))
        w.wait_for_selector("text=Maya gave up. You win!", timeout=30000)
        # one that's yours to close has both keys, and they fit a phone's width
        gid = start("mancala")
        join(gid)
        m.wait_for_selector("text=Waiting for will.", timeout=30000)
        w.goto(base + "/play")
        w.wait_for_selector(".gbfriendshead")
        w.click(".gbfriendshead")
        w.wait_for_selector(".gbsheet .gbrooms button[data-leave='%d']" % gid)
        check(w.locator(".gbsheet .gbrooms button[data-close='%d']" % gid).count() == 1, "a game Will started with Maya in it: Leave game and Close game, both")
        shot(w, "play-friends-leave-close-desktop")
        w.set_viewport_size({"width": 390, "height": 844})
        narrow = w.locator("html").evaluate("e => e.scrollWidth")
        inside = w.locator(".gbsheet .gbrooms li").evaluate_all("l => l.every(e => e.scrollWidth <= e.clientWidth + 1)")
        check(narrow <= 391 and inside, "Friends with Leave game and Close game fits a phone: %d" % narrow)
        shot(w, "play-friends-leave-close-phone")
        w.set_viewport_size({"width": 1100, "height": 900})
        asked = []
        w.once("dialog", lambda d: (asked.append(d.message), d.accept()))
        w.click(".gbsheet .gbrooms button[data-leave='%d']" % gid)
        w.wait_for_function("k => document.querySelector('.gbsheet') && !document.querySelector(k)", arg=".gbsheet .gbrooms button[data-leave='%d']" % gid)
        got = hub.games.game(gid)
        check(asked == ["Leave this game with Maya?\n\nYou forfeit the game, and Maya wins."] and got["result"] == {"winner": maya_id, "resigned": will_id},
              "Will leaves his own game: a forfeit, Maya's win, not a closed game: %r" % (got["result"],))
        # a Bingo room has no Give up: Leave game is on its page. Maya's out of the room, and back at the games
        gid = start("bingo")
        join(gid)
        m.wait_for_selector("button[data-leave='%d']" % gid)
        check(m.locator("button:has-text('Give up')").count() == 0 and m.locator("button[data-leave='%d']" % gid).inner_text() == "Leave game",
              "a Bingo room's page: Leave game, in place of a Give up it doesn't have")
        shot(m, "play-bingo-leave-phone")
        asked = []
        m.once("dialog", lambda d: (asked.append(d.message), d.accept()))
        m.locator("button[data-leave='%d']" % gid).tap()
        m.wait_for_url(base + "/play")
        room = hub.games.game(gid)
        check(asked == ["Leave this game with will?\n\nIt hasn't begun, so there's nothing to forfeit: you just leave it."]
              and room["state"] == "playing" and room["players"] == [will_id],
              "Maya leaves the room before a ball is called: nothing to forfeit, she's out of it and back at the games: %r" % (asked,))
        w.wait_for_selector("text=Maya left the room.", timeout=30000)
        # (Will, alone in his own room now: closing is all leaving would be, so Close game alone)
        w.wait_for_function("() => !document.querySelector('button[data-leave]')")
        check(w.locator("button[data-close='%d']" % gid).count() == 1, "alone in a room that's yours: Close game, and no Leave game beside it")
        w.once("dialog", lambda d: d.accept())
        w.click("button[data-close='%d']" % gid)
        w.wait_for_selector("text=This game was closed on the hub. Nobody wins.")

        step_is("A challenge")
        # A challenge from the page: Will challenges Maya to a sudoku from its card; she answers on her phone; each
        # plays their own copy of the same puzzle; the hub ranks the times
        from gzhub import challenges
        w.goto(base + "/play#sudoku")
        w.wait_for_selector(".gbsheet button[data-challenge=sudoku]")
        w.click(".gbsheet button[data-challenge=sudoku]")
        w.wait_for_selector(".gbsheet input[data-person='%d']" % maya_id)
        check(w.inner_text(".gbsheet .gbstart") == "Choose who to challenge" and w.locator(".gbsheet .gbstart").is_disabled(), "nobody ticked: nothing to send")
        w.check(".gbsheet input[data-person='%d']" % maya_id)
        check(w.inner_text(".gbsheet .gbstart") == "Challenge Maya", "Maya ticked: %r" % w.inner_text(".gbsheet .gbstart"))
        shot(w, "play-challenge-who-desktop")
        w.click(".gbsheet .gbstart")
        w.wait_for_url(base + "/play/challenge/*")
        cid = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector(".susq")
        check(w.locator("h1").inner_text().lower() == "sudoku challenge" and w.locator(".chres").count() == 0 and "fastest wins" in w.locator(".chstatus").inner_text() and w.locator("button[data-new]").count() == 0,
              "Will's page: the sudoku as a challenge, with no New game and no results yet: %r" % w.locator(".chstatus").inner_text())
        shot(w, "play-challenge-desktop")
        # its line on his Sudoku card and in his Friends list, with Close challenge (he made it): as narrow as a phone they still fit
        w.goto(base + "/play#sudoku")
        mine = ".gbsheet a[data-challenge-game='%d']" % cid
        w.wait_for_selector(mine)
        check(w.locator(mine).inner_text().lower() == "with maya" and w.locator(".gbsheet button[data-close='%d']" % cid).inner_text().lower() == "close challenge",
              "Will's card lists his challenge, with Close challenge: %r" % w.locator(".gbsheet .gbrooms").inner_text())
        w.keyboard.press("Escape")
        w.click(".gbfriendshead")
        w.wait_for_selector(mine)
        check(w.locator(mine).inner_text().lower() == "sudoku challenge · with maya", "…and so does Friends, saying what it's of: %r" % w.locator(mine).inner_text())
        w.set_viewport_size({"width": 390, "height": 844})
        narrow = w.locator("html").evaluate("e => e.scrollWidth")
        inside = w.locator(".gbsheet .gbrooms li").evaluate_all("l => l.every(e => e.scrollWidth <= e.clientWidth + 1)")
        check(narrow <= 391 and inside, "Friends with a challenge and its Close fits a phone: %d" % narrow)
        shot(w, "play-challenge-friends-narrow")
        w.set_viewport_size({"width": 1100, "height": 900})
        w.locator(mine).click()
        w.wait_for_url(base + "/play/challenge/%d" % cid)
        w.wait_for_selector(".susq")
        # Maya: her Sudoku card lists it; its page asks her; Play gives her the same sudoku
        m.goto(base + "/play#sudoku")
        m.wait_for_selector(".gbsheet a[data-challenge-game='%d']" % cid)
        check("will challenges you" in m.locator(".gbsheet a[data-challenge-game='%d']" % cid).inner_text(), "Maya's Sudoku card lists Will's challenge")
        shot(m, "play-challenge-card-phone")
        m.locator(".gbsheet a[data-challenge-game='%d']" % cid).tap()
        m.wait_for_selector("button[data-challenge-play]")
        check("will challenges you: Sudoku." in m.locator(".chstatus").inner_text() and m.locator(".susq").count() == 0, "its page asks her first: " + m.locator(".chstatus").inner_text())
        fits(m, "Being asked to a challenge")
        shot(m, "play-challenge-asked-phone")
        m.locator("button[data-challenge-play]").tap()
        m.wait_for_selector(".susq")
        fits(m, "A sudoku challenge")
        shot(m, "play-challenge-phone")
        # (the challenge's sudoku is the one its seed makes on a Kindle: test_play.py compares them)
        from gzhub import puzzles as hub_puzzles
        made = hub_puzzles.sudoku("challenge:" + hub.games.game(cid)["setup"]["spec"]["seed"], 34)
        answer, given = "".join(str(v) for v in made["answer"]), "".join(str(v) for v in made["given"])
        blanks = [i + 1 for i in range(81) if given[i] == "0"]
        for page, who in ((w, "Will"), (m, "Maya")):
            check(page.locator(".susq").evaluate_all("l => l.map(e => e.textContent.trim() || '0').join('')") == given, "the same printed numbers on %s's page" % who)

        def write(page, i):
            page.click(".susq[data-cell='%d']" % i)
            page.click(".supad button[data-number='%s']" % answer[i - 1])
        # (the first and the last number on the page; the ones between straight at the hub, as the page would send them)
        for page, who in ((m, maya_id), (w, will_id)):
            write(page, blanks[0])
            page.wait_for_function("i => (document.querySelector(\".susq[data-cell='\" + i + \"']\") || {}).textContent.trim() !== ''", arg=blanks[0])
            for i in blanks[1:-1]:
                challenges.act(hub, hub.games.game(cid), who, "set", {"i": i, "v": int(answer[i - 1])})
            page.reload()
            page.wait_for_selector(".susq")
            if page is m:
                # (Maya has it checked once: a help, 30 seconds on her time)
                m.locator(".tools button", has_text="Check").tap()
                m.wait_for_selector("text=Nothing wrong so far.")
                check(m.locator(".chres").count() == 0, "still at the puzzle: no results on her page")
            write(page, blanks[-1])
            page.wait_for_selector(".chres")
            if page is m:
                check("Your time: " in m.locator(".chstatus").inner_text() and "still to finish: will" in m.locator(".chres").inner_text().lower()
                      and m.locator(".chtable tr").count() == 1 and "1 help" in m.locator(".chtable tr.me").inner_text() and m.locator(".flash").count() == 0,
                      "Maya has finished: her time with its help, and who's still to finish: %r %r" % (m.locator(".chstatus").inner_text(), m.locator(".chres").inner_text()))
                # (her sudoku stays under the results as she left it, to look at: nothing on it answers any more)
                check(m.locator(".chleft .susq").count() == 81 and "Solved!" in m.locator(".chleft").inner_text() and m.locator(".chleft .supad").count() == 0
                      and m.locator(".chleft .tools button").count() == 0 and m.locator(".chleft .playboard.chdone").count() == 1 and m.locator(".chleft .susq.sel").count() == 0,
                      "her finished sudoku is under the results, with nothing to press: %r" % m.locator(".chleft").inner_text()[:60])
                fits(m, "A challenge's results so far")
                shot(m, "play-challenge-sofar-phone")
        over = hub.games.game(cid)
        check(over["state"] == "over" and [(r["who"], r["h"], r["place"]) for r in over["result"]["ranking"]] == [(will_id, 0, 1), (maya_id, 1, 2)] and over["result"]["winner"] == will_id,
              "both in: the hub has ranked it, Will first (Maya took a help): %r" % (over["result"],))
        check(w.locator(".chstatus").inner_text() == "You won!" and w.locator(".chtable tr").count() == 2 and w.locator(".chres h2").inner_text().lower() == "results"
              and w.locator(".chleft .susq").count() == 81, "Will's page says how it came out, with both times: %r" % w.locator(".chres").inner_text())
        shot(w, "play-challenge-results-desktop")
        # (Maya's page was waiting on Will: it looks again by itself, and turns to the results where she is on the page)
        m.evaluate("window.scrollTo(0, 200)")
        m.wait_for_function("() => (document.querySelector('.chstatus') || {}).textContent === 'will won.'", timeout=40000)
        check(m.locator(".chtable tr").count() == 2 and m.locator(".chtable tr.me").count() == 1 and m.locator("button[data-close]").count() == 0
              and m.locator(".chres h2").inner_text().lower() == "results" and m.locator(".chleft .susq").count() == 81,
              "Maya's page has the results by itself, her own row marked: %r" % m.locator(".chres").inner_text())
        fits(m, "A challenge's results")
        # ...and the board has let go of it: nothing waiting on either card
        w.goto(base + "/play#sudoku")
        w.wait_for_selector(".gbsheet button[data-challenge=sudoku]")
        check(w.locator(".gbsheet a[data-challenge-game='%d']" % cid).count() == 0, "a finished challenge isn't listed on the card any more")
        w.keyboard.press("Escape")

        step_is("A Mahjong challenge")
        # One the hub deals with the Kindle's own numbers: Maya challenges Will from her phone; the same table for both;
        # a hint is a help; the table cleared, the cleared table stays to look at
        m.goto(base + "/play#mahjong")
        m.wait_for_selector(".gbsheet button[data-challenge=mahjong]")
        m.locator(".gbsheet button[data-challenge=mahjong]").tap()
        m.wait_for_selector(".gbsheet input[data-person='%d']" % will_id)
        m.locator(".gbsheet input[data-person='%d']" % will_id).check()
        check(m.inner_text(".gbsheet .gbstart") == "Challenge will", "Will ticked on her phone: %r" % m.inner_text(".gbsheet .gbstart"))
        m.locator(".gbsheet .gbstart").tap()
        m.wait_for_url(base + "/play/challenge/*")
        mid = int(m.url.rsplit("/", 1)[1])
        m.wait_for_selector(".mjt")
        deal = challenges.mine(hub.db, hub.games.game(mid), maya_id)[0]["record"]["mahjong"]["game"]
        check(m.locator("h1").inner_text().lower() == "mahjong challenge" and m.locator(".mjt").count() == len(deal["tiles"])
              and [n for n in m.locator(".playcard .note").all_inner_texts() if tilegames.LAYOUT_NAMES[deal["layout"]] in n] == [tilegames.LAYOUT_NAMES[deal["layout"]]],
              "Maya's page: the table, on the layout the challenge names (said once): %r" % m.locator(".playcard .note").all_inner_texts())
        fits(m, "A Mahjong challenge")
        shot(m, "play-challenge-mahjong-phone")
        w.goto(base + "/play/challenge/%d" % mid)
        w.wait_for_selector("button[data-challenge-play]")
        w.click("button[data-challenge-play]")
        w.wait_for_selector(".mjt")
        faces = "l => l.map(e => e.getAttribute('data-tile') + e.textContent).join('|')"
        check(w.locator(".mjt").evaluate_all(faces) == m.locator(".mjt").evaluate_all(faces), "the same tiles in the same places for both")
        # (Will takes a hint; then the pairs in the order it was dealt: the first and the last on the page)
        w.locator(".tools button", has_text="Hint").click()
        w.wait_for_selector(".mjt.hint")
        for page, who in ((w, will_id), (m, maya_id)):
            a, b2 = deal["plan"][0]
            page.click(".mjt[data-tile='%d']" % a)
            page.wait_for_selector(".mjt.picked")
            page.click(".mjt[data-tile='%d']" % b2)
            page.wait_for_selector(".mjt[data-tile='%d']" % b2, state="detached")
            for a, b2 in deal["plan"][1:-1]:
                challenges.act(hub, hub.games.game(mid), who, "take", {"a": a, "b": b2})
            page.reload()
            page.wait_for_selector(".mjt")
            check(page.locator(".mjt").count() == 2, "two tiles left on the table")
            a, b2 = deal["plan"][-1]
            page.click(".mjt[data-tile='%d']" % a)
            page.wait_for_selector(".mjt.picked")
            page.click(".mjt[data-tile='%d']" % b2)
            page.wait_for_selector(".chres")
        over = hub.games.game(mid)
        check(over["state"] == "over" and [(r["who"], r["h"]) for r in over["result"]["ranking"]] == [(maya_id, 0), (will_id, 1)], "Maya first: Will took a hint: %r" % (over["result"],))
        check(m.locator(".chstatus").inner_text() == "You won!" and "Cleared!" in m.locator(".chleft").inner_text() and m.locator(".chleft .mjboard").count() == 0
              and m.locator(".chleft button").count() == 0, "Maya's page: she won, and under the results what her table came to (cleared: no empty table): %r" % m.locator(".chleft").inner_text()[:50])
        fits(m, "A Mahjong challenge's results")
        shot(m, "play-challenge-mahjong-results-phone")

        step_is("Five Dice")
        # A table the hub referees: Will starts Five Dice from its card, Maya joins on her phone; the dice are the hub's;
        # each page draws what the hub says is on the table for its player
        import random
        from gzhub import tables, tables_fivedice
        hub.table_rng = random.Random(7)
        w.goto(base + "/play#fivedice")
        w.wait_for_selector(".gbsheet button[data-kind=fivedice][data-seats='2']")
        check(tables.GAMES["fivedice"].WHAT in w.locator(".gbsheet .gbwhat").inner_text() and w.locator(".gbsheet [data-computer=versus]").inner_text().startswith("Against the computer")
              and w.locator(".gbsheet button[data-kind=fivedice]").count() == 3, "Five Dice offers computer play and open games for 2, 3 or 4")
        w.click(".gbsheet button[data-kind=fivedice][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None and not u.endswith("/play/%d" % gid))
        dice_id = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector(".playboard.ttable")
        check("Waiting for 1 more to join" in w.locator(".status").inner_text() and w.locator(".tdie").count() == 0, "its lobby: " + w.locator(".status").inner_text())
        m.goto(base + "/play#fivedice")
        m.wait_for_selector(".gbsheet a[data-room='%d']" % dice_id)
        m.locator(".gbsheet a[data-room='%d']" % dice_id).tap()
        m.wait_for_selector("text=Join this game")
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tdie")
        check(m.locator(".status").inner_text() == "will's turn." and m.locator(".tdie").count() == 5 and m.locator("button.tdie").count() == 0
              and m.locator(".tscore").count() == 0 and m.locator("button[data-act=roll]").count() == 0, "Maya's phone: the table, Will to roll; nothing for her to press")
        # Will's page hears she joined and offers the roll; he rolls, keeps two dice, rolls the rest again
        w.wait_for_selector("button[data-act=roll]")
        check(w.locator(".status").inner_text() == "Your turn: roll the dice." and w.locator(".tdie.blank").count() == 5, "Will's turn: five dice not rolled yet")
        w.click("button[data-act=roll]")
        w.wait_for_selector("button.tdie")
        first = [len(d.locator("i.on").all()) for d in w.locator(".tdie").all()]
        check(all(1 <= v <= 6 for v in first) and w.locator(".tscore").count() == 13 and "Roll again (2 left)" in w.locator("button[data-act=roll]").inner_text(),
              "rolled: five dice, a score offered in each of the thirteen boxes: %r" % first)
        w.click(".tdie[data-die='1']")
        w.click(".tdie[data-die='4']")
        check(w.locator(".tdie.held").count() == 2 and w.locator(".tdie[data-die='1']").get_attribute("aria-pressed") == "true", "two dice kept")
        shot(w, "play-fivedice-desktop")
        w.click("button[data-act=roll]")
        w.wait_for_function("() => /1 left/.test((document.querySelector('button[data-act=roll]') || {}).textContent || '')")
        second = [len(d.locator("i.on").all()) for d in w.locator(".tdie").all()]
        check(second[1] == first[1] and second[4] == first[4] and w.locator(".tdie.held").count() == 2, "the kept dice stayed: %r then %r" % (first, second))
        # (the page says what a box would score: the hub's sum)
        check(w.locator("button[data-act='score:chance']").inner_text() == str(sum(second)), "Chance offers the dice's total")
        w.click("button[data-act='score:chance']")
        w.wait_for_function("() => /Maya's turn/.test((document.querySelector('.status') || {}).textContent || '')")
        check(w.locator(".tscore").count() == 0 and w.locator("button[data-act=roll]").count() == 0 and "You scored %d in Chance." % sum(second) in w.locator(".tnote").inner_text(),
              "scored: Maya's turn, nothing more for Will to press")
        # Maya's phone moves on by itself: her turn; she rolls and fills a box; the sheet fits her phone
        m.wait_for_selector("button[data-act=roll]", timeout=30000)
        check("will scored %d in Chance." % sum(second) in m.locator(".tnote").inner_text(), "her page says what he did")
        m.locator("button[data-act=roll]").tap()
        m.wait_for_selector(".tscore")
        fits(m, "Five Dice")
        shot(m, "play-fivedice-phone")
        m.locator(".tdie[data-die='0']").tap()
        check(m.locator(".tdie.held small").inner_text().lower() == "kept", "a die kept on the phone says so")
        m.locator(".tscore").first.tap()
        m.wait_for_function("() => /will's turn/.test((document.querySelector('.status') || {}).textContent || '')")
        # the rules, in a sheet
        m.locator(".tools button", has_text="Rules").tap()
        m.wait_for_selector(".gbsheet .trules")
        check(m.locator(".gbsheet .trules").count() == 5 and "FULL HOUSE" in m.locator(".gbsheet").inner_text(), "the rules open in a sheet")
        m.keyboard.press("Escape")
        # the rest by the rules themselves (a roll and the first box each turn); the very last box on Maya's phone
        while True:
            state, _rev, seats = tables.load(hub.db, dice_id)
            turn = seats[state["turn"]]
            if turn == maya_id and len(state["cards"][0]) == 13 and len(state["cards"][1]) == 12:
                break
            view = tables.act(hub, dice_id, turn, {"act": "roll"})[0]
            act = [c["act"] for a in view["areas"] if a["type"] == "sheet" for r in a["rows"] for c in r["cells"] if c.get("act")][0]
            tables.act(hub, dice_id, turn, {"act": act})
        m.wait_for_selector("button[data-act=roll]", timeout=30000)
        m.locator("button[data-act=roll]").tap()
        m.wait_for_function("() => document.querySelectorAll('.tscore').length === 1")
        check(m.locator(".tscore").count() == 1, "one box left to fill")
        m.locator(".tscore").tap()
        m.wait_for_selector(".again")
        fits(m, "Five Dice at the end")
        w.wait_for_selector(".again", timeout=30000)
        totals = [tables_fivedice.total_of(c) for c in tables.load(hub.db, dice_id)[0]["cards"]]
        said = w.locator(".status").inner_text()
        check((said.startswith("You won!") if totals[0] > totals[1] else said.startswith("Maya won.") if totals[1] > totals[0] else said.startswith("It's a tie."))
              and "will %d · Maya %d" % tuple(totals) in said and w.locator("tr.bold td").all_inner_texts() == [str(t) for t in totals],
              "the end: who won, and the totals on the sheet: %r %r" % (said, totals))
        check(w.locator(".again button").first.inner_text().lower().startswith("play again"), "and it asks to play again")
        shot(w, "play-fivedice-over-desktop")

        step_is("Four in a Row")
        # A table with a board: Will starts Four in a Row from its card, Maya joins on her phone. The hub says who goes
        # first (their discs are the red ones); a column is pressed anywhere in it
        hub.table_rng = random.Random(3)
        w.goto(base + "/play#fourinarow")
        w.wait_for_selector(".gbsheet button[data-kind=fourinarow]")
        check(tables.GAMES["fourinarow"].WHAT in w.locator(".gbsheet .gbwhat").inner_text() and w.locator(".gbsheet button[data-kind=fourinarow]").count() == 1
              and w.locator(".gbsheet button[data-kind=fourinarow] b").inner_text() == "Open game", "its card: what the game is, and one open game (it's for two)")
        w.click(".gbsheet button[data-kind=fourinarow]")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None and not u.endswith("/play/%d" % dice_id))
        four_id = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector(".playboard.ttable")
        check("Waiting for 1 more to join" in w.locator(".status").inner_text() and w.locator(".tgrid").count() == 0, "its lobby: " + w.locator(".status").inner_text())
        m.goto(base + "/play/%d" % four_id)
        m.wait_for_selector("text=Join this game")
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tgrid.holes")
        w.wait_for_selector(".tgrid.holes", timeout=30000)
        state, _rev, seats = tables.load(hub.db, four_id)
        first, other = (w, m) if seats[state["first"]] == will_id else (m, w)
        names = ("will", "Maya") if first is w else ("Maya", "will")

        def press(page, selector):
            (page.locator(selector).first.tap if page is m else page.locator(selector).first.click)()
        first.wait_for_selector(".tgrid button.tcell.drop")
        check(first.locator(".tcell").count() == 42 and first.locator("button.tcell").count() == 42 and first.locator(".tcell.drop").count() == 7
              and first.locator(".status").inner_text() == "Your turn: choose a column for your disc." and "mine0" in first.locator(".tgrid").get_attribute("class"),
              "whoever is first: an empty frame of 42 places, a place a disc would land in each column, every place of a column to press")
        check(other.locator("button.tcell").count() == 0 and other.locator(".tcell.drop").count() == 0 and other.locator(".status").inner_text() == "%s's turn." % names[0]
              and "mine1" in other.locator(".tgrid").get_attribute("class"), "the other: the frame, and nothing to press")
        check(first.locator(".tseat").count() == 2 and first.locator(".tseat.turn").inner_text() == "You" and first.locator(".tseat.turn .tdisc.dark").count() == 1
              and other.locator(".tseat.turn").inner_text() == names[0] and other.locator(".tseat:not(.turn) .tdisc.light").count() == 1,
              "who has which discs, by their names; whose turn it is underlined")
        fits(m, "Four in a Row")
        # the top place of column 4 pressed: the disc falls to the bottom, and is marked as the last one played
        press(first, ".tcell[data-at='0,3']")
        first.wait_for_selector(".tcell.dark.last[data-at='5,3']")
        other.wait_for_selector(".tcell.dark.last[data-at='5,3']", timeout=30000)
        other.wait_for_selector("button.tcell.drop")
        check(first.locator("button.tcell").count() == 0 and "You dropped a disc in column 4." in first.locator(".tnote").inner_text()
              and "%s dropped a disc in column 4." % names[0] in other.locator(".tnote").inner_text() and other.locator(".tcell.drop[data-at='4,3']").count() == 1,
              "the disc fell to the bottom of column 4 on both pages; the other's next would land on top of it")
        check("your disc" in first.locator(".tcell[data-at='5,3']").get_attribute("aria-label") and "their disc" in other.locator(".tcell[data-at='5,3']").get_attribute("aria-label")
              and "Press to drop your disc in column 1" in other.locator(".tcell[data-at='5,0']").get_attribute("aria-label"), "each place says what's in it")
        # the other answers beside it; then three more each, the first's on column 4: four up and down
        press(other, ".tcell.drop[data-at='5,4']")
        first.wait_for_selector("button.tcell.drop", timeout=30000)
        shot(m, "play-fourinarow-phone")
        for n in range(2):
            press(first, ".tcell.drop[data-at='%d,3']" % (4 - n))
            other.wait_for_selector("button.tcell.drop", timeout=30000)
            press(other, ".tcell.drop[data-at='%d,4']" % (4 - n))
            first.wait_for_selector("button.tcell.drop", timeout=30000)
        shot(w, "play-fourinarow-desktop")
        press(first, ".tcell.drop[data-at='2,3']")
        first.wait_for_selector(".again")
        other.wait_for_selector(".again", timeout=30000)
        check(first.locator(".status").inner_text() == "You won!" and other.locator(".status").inner_text() == "%s won." % names[0]
              and first.locator(".tcell.win").count() == 4 and other.locator(".tcell.dark.win").count() == 4 and other.locator("button.tcell").count() == 0
              and first.locator(".tcell.last").count() == 0, "four up and down: both pages say who won and mark the line; nothing left to press")
        check(hub.games.game(four_id)["result"] == {"winner": will_id if first is w else maya_id}, "the hub has the winner")
        fits(m, "Four in a Row at the end")
        shot(m, "play-fourinarow-over-phone")
        shot(w, "play-fourinarow-over-desktop")
        m.locator(".tools button", has_text="Rules").tap()
        m.wait_for_selector(".gbsheet .trules")
        check(m.locator(".gbsheet .trules").count() == 4 and "WHO GOES FIRST" in m.locator(".gbsheet").inner_text(), "its rules open in a sheet")
        m.keyboard.press("Escape")

        step_is("Category Rush")
        # A table where everyone writes at once and unseen: Will starts Category Rush for two from its card and Maya
        # joins on her phone. Will, who made it, sets it up; both say Ready; each types on their own page, and what's
        # typed goes to the hub quietly; the answers are shown when both are done; an objection; the end
        import json
        hub.table_rng = random.Random(5)
        w.goto(base + "/play#categoryrush")
        w.wait_for_selector(".gbsheet button[data-kind=categoryrush][data-seats='2']")
        check(tables.GAMES["categoryrush"].WHAT in w.locator(".gbsheet .gbwhat").inner_text() and w.locator(".gbsheet button[data-kind=categoryrush]").count() == 5
              and w.locator(".gbcard[data-card=categoryrush] svg.gbpic rect").count() == 2, "its card says what the game is, with open games for 2 to 6, and has its picture")
        w.click(".gbsheet button[data-kind=categoryrush][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None and not u.endswith("/play/%d" % four_id))
        rush_id = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector(".playboard.ttable")
        m.goto(base + "/play/%d" % rush_id)
        m.wait_for_selector("text=Join this game")
        m.locator("button", has_text="Join this game").tap()
        # dealt: Will's page has the setup to press; Maya's phone says what's set, with nothing of it to press
        w.wait_for_selector("button.tformrow.press", timeout=30000)
        m.wait_for_selector(".tform")
        check(w.locator("button.tformrow.press .tformv").all_inner_texts() == ["5 minutes", "6", "3"]
              and w.locator(".status").inner_text() == "Yours to set up: press a line to change it. Then press Ready."
              and m.locator("button.tformrow").count() == 0 and m.locator(".tformrow .tformv").all_inner_texts() == ["5 minutes", "6", "3"]
              and m.locator(".status").inner_text() == "will sets the game up. Press Ready when you are." and m.locator("button[data-act=go]").count() == 0
              and w.locator("button[data-act=go]").inner_text() == "Start anyway", "dealt: Will sets it up and could start anyway; Maya's phone only says what's set")
        check(w.locator(".tseat").count() == 2 and w.locator(".tseat.turn").count() == 2 and w.locator(".tseat .tdisc").count() == 0
              and w.locator(".tseat").all_inner_texts() == ["You 0", "Maya 0"], "the seats and their scores; both are waited for")

        def presses(option, times):
            for _press in range(times):
                was = w.locator("button[data-act='opt:%s'] .tformv" % option).inner_text()
                w.click("button[data-act='opt:%s']" % option)
                w.wait_for_function("(a) => (document.querySelector(\"button[data-act='opt:\" + a[0] + \"'] .tformv\") || {}).textContent !== a[1]", arg=[option, was])
        presses("rounds", 3)   # (3, 4, 5, 1)
        presses("count", 4)    # (6, 8, 10, 12, 4)
        check(w.locator("button.tformrow.press .tformv").all_inner_texts() == ["5 minutes", "4", "1"] and "You set 4 categories a round." in w.locator(".tnote").inner_text(),
              "each press goes round a setting's values: four categories, one round")
        shot(w, "play-categoryrush-setup-desktop")
        w.click("button[data-act=ready]")
        w.wait_for_function("() => /You're ready/.test((document.querySelector('.status') || {}).textContent || '')")
        m.wait_for_function("() => /Ready: will/.test((document.querySelector('.playboard') || {}).textContent || '')", timeout=30000)
        check(m.locator(".tformrow .tformv").all_inner_texts() == ["5 minutes", "4", "1"], "Maya's phone has what Will set, by itself")
        m.locator("button[data-act=ready]").tap()
        # the round: the letter on its tile, the clock, a box to type in for each category, on both pages
        m.wait_for_selector(".tform input[data-form-row='0']")
        w.wait_for_selector(".tform input[data-form-row='0']", timeout=30000)
        state, _rev, seats = tables.load(hub.db, rush_id)
        letter, hers, his = state["letters"][0], seats.index(maya_id), seats.index(will_id)
        check(m.locator(".tletter").inner_text() == letter and w.locator(".tletter").inner_text() == letter and m.locator(".tform input").count() == 4
              and re.fullmatch(r"[45]:\d\d", m.locator(".tclock b").inner_text()) is not None and m.locator("button[data-act=done]").count() == 1
              and m.locator(".status").inner_text() == "Round 1 of 1. Write something beginning with %s for each of the 4." % letter
              and m.locator(".tform input").first.get_attribute("maxlength") == "40",
              "round 1 on both pages: the letter %s, the clock, four boxes to type in: %r" % (letter, m.locator(".tclock").inner_text()))
        fits(m, "Category Rush")
        # Maya types on her phone: each answer is with the hub when she leaves its box, and Will's page is given none of it
        first, second = letter + "pple pie", letter + "ntelope"
        m.locator(".tform input[data-form-row='0']").fill(first)
        m.locator(".tform input[data-form-row='1']").fill(second)
        m.locator(".tform input[data-form-row='2']").focus()

        def answers_of(seat):
            return tables.load(hub.db, rush_id)[0]["answers"][seat]
        for _try in range(60):
            if answers_of(hers)[:2] == [first, second]:
                break
            m.wait_for_timeout(100)
        seq_then = hub.games.game(rush_id)["seq"]
        check(answers_of(hers) == [first, second, "", ""], "each answer is with the hub when its box is left: %r" % answers_of(hers))
        told = w.content() + json.dumps(hub.games.events(rush_id, 0, will_id)) + json.dumps(play_rules.room_state(hub, hub.games.game(rush_id), will_id))
        check("pple pie" not in told and "ntelope" not in told, "and Will is given nothing of them: not on his page, not in the game's list")
        shot(m, "play-categoryrush-phone")
        # Will writes the first the same thing another way, one of his own, and is typing one under another letter
        # when Maya finishes: his page isn't drawn again under the box he's in
        w.locator(".tform input[data-form-row='0']").fill("the %sPPLE PIE!" % letter.lower())
        w.locator(".tform input[data-form-row='2']").fill(letter + "rchway")
        w.locator(".tform input[data-form-row='3']").evaluate("e => { e.focus(); e.__same = true; }")
        w.keyboard.type("Zebra")
        shot(w, "play-categoryrush-desktop")
        m.locator(".tform input[data-form-row='2']").fill(letter + "gg")
        asked = []
        m.once("dialog", lambda d: (asked.append(d.message), d.accept()))
        m.locator("button[data-act=done]").tap()
        m.wait_for_function("() => /You're done\\. Waiting for will\\./.test((document.querySelector('.status') || {}).textContent || '')")
        check(asked == ["1 of 4 is still empty. Done anyway?"] and m.locator(".tform input").count() == 0
              and m.locator(".tformrow .tformv").all_inner_texts() == [first, second, letter + "gg", "\u2014"] and m.locator("button[data-act=done]").count() == 0,
              "Maya's Done with a box empty asks first; then her answers as the hub has them, and nothing more to type: %r" % asked)
        for _try in range(60):
            if hub.games.game(rush_id)["seq"] > seq_then:
                break
            w.wait_for_timeout(100)
        w.wait_for_timeout(1200)   # (longer than his page takes to hear of it)
        check(hub.games.game(rush_id)["seq"] > seq_then
              and w.locator(".tform input[data-form-row='3']").evaluate("e => e.__same === true && e === document.activeElement && e.value") == "Zebra"
              and "Maya finished writing" not in w.locator(".playboard").inner_text(), "Will's page isn't drawn again while he types: the same box, still his")
        # he presses Done straight from the box, the mouse held a moment as a hand holds it: the page catches up only
        # once the press has landed, so the press isn't lost. A box is empty, so it asks; he goes back to writing
        asked = []
        w.once("dialog", lambda d: (asked.append(d.message), d.dismiss()))
        w.click("button[data-act=done]", delay=150)
        w.wait_for_function("() => /Maya finished writing/.test((document.querySelector('.tnote') || {}).textContent || '')")
        check(asked == ["1 of 4 is still empty. Done anyway?"], "a press on Done straight from a box isn't lost to the page catching up: %r" % asked)
        check(w.locator(".tform input").evaluate_all("list => list.map(e => e.value)") == ["the %sPPLE PIE!" % letter.lower(), "", letter + "rchway", "Zebra"]
              and "Done: Maya" in w.locator(".playboard").inner_text() and w.locator(".tform input[data-form-row='3']").evaluate("e => e.__same") is None,
              "the page has caught up (Maya is done), drawn again with everything he typed still in its boxes")
        w.once("dialog", lambda d: d.accept())
        w.click("button[data-act=done]")
        # both done: the answers, on both pages
        m.wait_for_selector(".tanswers")
        w.wait_for_selector(".tanswers", timeout=30000)
        cats = [tables_categoryrush_cats[i] for i in tables.GAMES["categoryrush"].cats(tables.load(hub.db, rush_id)[0])]
        check(w.locator(".tcat h3").all_inner_texts() == cats and w.locator(".tcat").count() == 4 and w.locator(".tcat li").count() == 8
              and w.locator(".tcat").nth(0).locator("li.same").count() == 2 and w.locator(".tcat").nth(0).locator("button").count() == 0
              and "same as another" in w.locator(".tcat").nth(0).locator("li").first.inner_text()
              and w.locator(".tcat").nth(3).locator("li.letter .ttail").inner_text() == "not the letter"
              and w.locator(".tcat").nth(2).locator("li.me .tpts").inner_text() == "+1",
              "the answers: the same thing from both scores for neither, the wrong letter nothing, Will's own a point")
        check(w.locator(".tseat").all_inner_texts() == ["You 1", "Maya 2"] and m.locator(".tseat").all_inner_texts() == ["will 1", "You 2"]
              and w.locator(".status").inner_text() == "Round 1, the letter %s. Press an answer you don't accept. Then press Ready to see who won." % letter,
              "the scores as they stand, on both pages")
        fits(m, "Category Rush's answers")
        shot(m, "play-categoryrush-answers-phone")
        # Will objects to Maya's second answer (with two at the table that strikes it); her phone shows it by itself
        mine = w.locator("button.tsaid[data-act='object:1:%d']" % hers)
        check(w.locator("button.tsaid").count() == 2 and mine.inner_text() == second and mine.get_attribute("aria-pressed") == "false"
              and "Press to object" in mine.get_attribute("aria-label") and m.locator("button.tsaid").count() == 1, "an answer of someone else's that stands is a button to object with")
        mine.click()
        w.wait_for_selector("li.struck button.tsaid.on")
        m.wait_for_selector("li.struck", timeout=30000)
        check(w.locator("li.struck .ttail").inner_text() == "you object \u00b7 struck out" and w.locator("li.struck button").get_attribute("aria-pressed") == "true"
              and m.locator("li.struck .ttail").inner_text() == "1 objection \u00b7 struck out" and m.locator("li.struck.me button").count() == 0
              and w.locator(".tseat").all_inner_texts() == ["You 1", "Maya 1"] and "will objected to an answer." in m.locator(".tnote").inner_text(),
              "Will objects: her answer is struck on both pages, and her score goes down")
        shot(w, "play-categoryrush-answers-desktop")
        w.locator("li.struck button.tsaid.on").click()
        w.wait_for_function("() => !document.querySelector('li.struck')")
        check(w.locator(".tseat").all_inner_texts() == ["You 1", "Maya 2"], "pressed again: the objection is taken back")
        # Ready from both: the game is over, and both pages say who won
        w.click("button[data-act=ready]")
        m.wait_for_function("() => /Ready: will/.test((document.querySelector('.playboard') || {}).textContent || '')", timeout=30000)
        m.locator("button[data-act=ready]").tap()
        m.wait_for_selector(".again")
        w.wait_for_selector(".again", timeout=30000)
        check(m.locator(".status").inner_text().startswith("You won!") and w.locator(".status").inner_text().startswith("Maya won.") and "will 1 \u00b7 Maya 2" in w.locator(".status").inner_text()
              and w.locator(".tanswers").count() == 1 and w.locator("button.tsaid").count() == 0 and w.locator("button[data-act=ready]").count() == 0
              and hub.games.game(rush_id)["result"]["winner"] == maya_id, "after the last round both pages say Maya won, with the answers still to read and nothing left to press")
        everything = json.dumps(hub.games.events(rush_id, 0, will_id))
        check(not any(word in everything for word in ("pple", "ntelope", "rchway", "Zebra", letter + "gg")), "no answer was ever put on the game's list")
        shot(m, "play-categoryrush-over-phone")
        m.locator(".tools button", has_text="Rules").tap()
        m.wait_for_selector(".gbsheet .trules")
        check(m.locator(".gbsheet .trules").count() == 6 and "OBJECT." in m.locator(".gbsheet").inner_text(), "its rules open in a sheet")
        m.keyboard.press("Escape")

        step_is("Dots and Boxes")
        # A square of dots: Will starts Dots and Boxes for two from its card and Maya joins on her phone. The hub says
        # who goes first; a line is a button between its two dots; the fourth side of a box takes it, and whoever
        # took it goes again
        hub.table_rng = random.Random(6)
        w.goto(base + "/play#dotsandboxes")
        w.wait_for_selector(".gbsheet button[data-kind=dotsandboxes][data-seats='2']")
        check(tables.GAMES["dotsandboxes"].WHAT in w.locator(".gbsheet .gbwhat").inner_text() and w.locator(".gbsheet button[data-kind=dotsandboxes]").count() == 3
              and w.locator(".gbcard[data-card=dotsandboxes] svg.gbpic circle").count() == 9, "its card says what the game is, with open games for 2, 3 or 4, and has its picture")
        w.click(".gbsheet button[data-kind=dotsandboxes][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None and not u.endswith("/play/%d" % rush_id))
        dots_id = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector(".playboard.ttable")
        m.goto(base + "/play/%d" % dots_id)
        m.wait_for_selector("text=Join this game")
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tdots")
        w.wait_for_selector(".tdots", timeout=30000)
        state, _rev, seats = tables.load(hub.db, dots_id)
        first, other = (w, m) if seats[state["first"]] == will_id else (m, w)
        names = ("will", "Maya") if first is w else ("Maya", "will")
        marks = ("W", "M") if first is w else ("M", "W")

        def draw(page, line):
            one = page.locator(".tdots button.tline[data-line='%s']" % line) if line else page.locator(".tdots button.tline").first
            (one.tap if page is m else one.click)()

        def lines_drawn():
            return tables.load(hub.db, dots_id)[0]["lines"]
        first.wait_for_selector(".tdots button.tline")
        check(first.locator(".tdot").count() == 36 and first.locator(".tdots button.tline").count() == 60 and first.locator(".tbox").count() == 25
              and first.locator(".status").inner_text() == "Your turn: draw a line between two dots." and other.locator(".tdots button.tline").count() == 0
              and other.locator(".tdots .tline").count() == 60 and other.locator(".status").inner_text() == "%s's turn." % names[0],
              "whoever is first: thirty-six dots and every one of the sixty lines to draw; the other: the dots, and nothing to press")
        check(first.locator("[data-line='h:0:0']").get_attribute("aria-label") == "Draw the line from A1 to B1"
              and first.locator("[data-line='v:0:0']").get_attribute("aria-label") == "Draw the line from A1 to A2"
              and first.locator("[data-line='h:5:4']").get_attribute("aria-label") == "Draw the line from E6 to F6", "each line says which two dots it joins")
        fits(m, "Dots and Boxes")
        # three sides of the top left box, a line each in turn: no box yet
        draw(first, "h:0:0")
        other.wait_for_selector(".tdots button.tline", timeout=30000)
        check(first.locator("span.tline.on.last[data-line='h:0:0']").count() == 1 and first.locator(".tdots button.tline").count() == 0
              and other.locator("span.tline.on.last").get_attribute("data-line") == "h:0:0" and other.locator(".tdots button.tline").count() == 59
              and "You drew a line." in first.locator(".tnote").inner_text() and "%s drew a line." % names[0] in other.locator(".tnote").inner_text()
              and "the last one drawn" in other.locator("[data-line='h:0:0']").get_attribute("aria-label"),
              "a line drawn: solid on both pages and marked as the last; the turn is the other's, with fifty-nine left to draw")
        draw(other, "v:0:0")
        first.wait_for_selector(".tdots button.tline", timeout=30000)
        draw(first, "h:1:0")
        other.wait_for_selector(".tdots button.tline", timeout=30000)
        check(other.locator(".tline.on").count() == 3 and other.locator(".tline.last").count() == 1 and other.locator(".tbox.taken").count() == 0, "three sides of the first box: no box yet")
        shot(m, "play-dotsandboxes-phone")
        # the fourth side: the box is theirs, with their letter in it, and they go again
        draw(other, "v:0:1")
        other.wait_for_selector(".tbox.taken.mine.new")
        first.wait_for_selector(".tbox.taken", timeout=30000)
        check(other.locator(".status").inner_text() == "Your turn again: you took a box. Draw another line." and other.locator(".tbox.taken").inner_text() == marks[1]
              and other.locator(".tbox.taken").get_attribute("data-box") == "0,0" and other.locator(".tdots button.tline").count() == 56
              and other.locator(".tbox.taken").get_attribute("aria-label") == "A box of yours",
              "the fourth side: the box is theirs, with their letter, and they go again: " + other.locator(".status").inner_text())
        check(first.locator(".tbox.taken:not(.mine)").count() == 1 and first.locator(".tbox.taken").get_attribute("aria-label") == "A box of %s's" % names[1]
              and first.locator(".tdots button.tline").count() == 0 and "%s drew a line and took a box." % names[1] in first.locator(".tnote").inner_text()
              and first.locator(".tseat").all_inner_texts() == (["You 0", "%s 1" % names[1]] if first is w else ["%s 1" % names[1], "You 0"]),
              "the other page shows whose box it is, and the score")
        shot(w, "play-dotsandboxes-desktop")
        # the rest, each drawing the first line still free when it's their turn, to the end
        rules = tables.GAMES["dotsandboxes"]
        for _move in range(56):
            state = tables.load(hub.db, dots_id)[0]
            seat = rules.turn(state)
            if seat is None:
                break
            page = w if seats[seat] == will_id else m
            page.wait_for_selector(".tdots button.tline", timeout=30000)
            before = state["lines"]
            draw(page, None)
            # Completing a box leaves the same page in play. Wait for its new board before
            # selecting another free line, even if the database already has this move.
            page.wait_for_function("n => document.querySelectorAll('.tdots .tline.on').length === n", arg=before + 1)
        m.wait_for_selector(".again", timeout=30000)
        w.wait_for_selector(".again", timeout=30000)
        totals = rules.scores(tables.load(hub.db, dots_id)[0])
        won = w if totals[seats.index(will_id)] > totals[seats.index(maya_id)] else m
        lost = m if won is w else w
        check(lines_drawn() == 60 and sum(totals) == 25 and w.locator(".tbox.taken").count() == 25 and m.locator(".tbox.taken").count() == 25
              and w.locator(".tdots button.tline").count() == 0 and m.locator(".tdots button.tline").count() == 0
              and won.locator(".status").inner_text().startswith("You won!") and lost.locator(".status").inner_text().startswith(("will" if won is w else "Maya") + " won.")
              and w.locator(".tbox.mine").count() == totals[seats.index(will_id)]
              and hub.games.game(dots_id)["result"]["winner"] == (will_id if won is w else maya_id),
              "sixty lines: every box taken on both pages, and whoever has more won: %r" % totals)
        fits(m, "Dots and Boxes at the end")
        shot(m, "play-dotsandboxes-over-phone")
        m.locator(".tools button", has_text="Rules").tap()
        m.wait_for_selector(".gbsheet .trules")
        check(m.locator(".gbsheet .trules").count() == 5 and "A BOX." in m.locator(".gbsheet").inner_text(), "its rules open in a sheet")
        m.keyboard.press("Escape")

        step_is("Checkers")
        # A board of squares: Will starts Checkers from its card and Maya joins on her phone. The hub says who goes
        # first, with the dark pieces; each sees their own pieces at the foot of the board. A piece is pressed, then
        # the square it goes to. A jump must be made, and a piece that can jump again does
        from gzhub import tables_checkers, tables_propertylane
        hub.table_rng = random.Random(6)
        w.goto(base + "/play#checkers")
        w.wait_for_selector(".gbsheet button[data-kind=checkers]")
        check(tables.GAMES["checkers"].WHAT in w.locator(".gbsheet .gbwhat").inner_text() and w.locator(".gbsheet button[data-kind=checkers]").count() == 1
              and w.locator(".gbsheet button[data-kind=checkers] b").inner_text() == "Open game" and w.locator(".gbcard[data-card=checkers] svg.gbpic circle").count() == 5,
              "its card: what the game is, one open game (it's for two), and its picture")
        w.click(".gbsheet button[data-kind=checkers]")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None and not u.endswith("/play/%d" % dots_id))
        ck_id = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector(".playboard.ttable")
        m.goto(base + "/play/%d" % ck_id)
        m.wait_for_selector("text=Join this game")
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tboard")
        w.wait_for_selector(".tboard", timeout=30000)
        ck_rules = tables.GAMES["checkers"]
        state, _rev, seats = tables.load(hub.db, ck_id)
        first, other = (w, m) if seats[state["first"]] == will_id else (m, w)
        names = ("will", "Maya") if first is w else ("Maya", "will")

        def ck_state():
            return tables.load(hub.db, ck_id)[0]

        def ck_at(page, row, col):
            # (a square of the hub's board as this page shows it: the light side's is turned round)
            return "%d,%d" % ((7 - row, 7 - col) if page is other else (row, col))

        def ck_sq(page, row, col, more=""):
            return page.locator(".tboard .tsq%s[data-at='%s']" % (more, ck_at(page, row, col)))

        def ck_move(page, came, went):
            # (the piece, unless it's picked up already, then the square: by where the hub has them. The piece is waited
            # for as one that can move: after a jump that goes on, the page may not have drawn the new table yet)
            before = ck_state()["moves"]
            piece = ck_sq(page, *came, more=".can")
            piece.wait_for(timeout=30000)
            if "picked" not in piece.get_attribute("class"):
                (piece.tap if page is m else piece.click)()
            target = ck_sq(page, *went, more=".to")
            target.wait_for()
            (target.tap if page is m else target.click)()
            for _try in range(200):
                if ck_state()["moves"] > before:
                    return True
                page.wait_for_timeout(50)
            return False
        first.wait_for_selector(".tboard button.tsq.can")
        check(first.locator(".tsq").count() == 64 and first.locator(".tsq.dk").count() == 32 and first.locator(".tpiece.dark").count() == 12 and first.locator(".tpiece.light").count() == 12
              and first.locator("button.tsq.can").count() == 4 and first.locator(".tsq.to").count() == 0 and first.locator(".tsq.picked").count() == 0
              and first.locator(".status").inner_text() == "Your turn: choose a piece, then the square it goes to.",
              "whoever is first: twelve pieces a side on the dark squares, and the four in front to choose from; nothing picked yet")
        check(first.locator(".tsq[data-at='7,0'] .tpiece.dark").count() == 1 and first.locator(".tsq[data-at='0,1'] .tpiece.light").count() == 1
              and other.locator(".tsq[data-at='7,0'] .tpiece.light").count() == 1 and other.locator(".tsq[data-at='0,1'] .tpiece.dark").count() == 1
              and other.locator(".tboard button").count() == 0 and other.locator(".status").inner_text() == "%s's turn." % names[0],
              "each sees their own pieces at the foot of the board; the other has nothing to press")
        check(first.locator(".tseat").all_inner_texts() == (["You 12", "%s 12" % names[1]] if first is w else ["%s 12" % names[1], "You 12"])
              and first.locator(".tseat.turn .tdisc.dark").count() == 1 and other.locator(".tseat:not(.turn) .tdisc.light").count() == 1,
              "who has which pieces and how many, by their names; whose turn it is underlined")
        check(ck_sq(first, 5, 2).get_attribute("aria-label") == "C6: your piece. Press to pick it up" and ck_sq(first, 5, 2).get_attribute("aria-pressed") == "false"
              and ck_sq(first, 2, 1).get_attribute("aria-label") == "B3: their piece" and ck_sq(other, 5, 2).get_attribute("aria-label") == "F3: their piece"
              and ck_sq(first, 4, 3).get_attribute("aria-hidden") == "true", "each square says what's on it, by its letter and number as its player sees the board")
        fits(m, "Checkers")
        # a piece pressed is picked up, and the squares it can go to are marked; pressed again, it's put down
        (ck_sq(first, 5, 2).tap if first is m else ck_sq(first, 5, 2).click)()
        first.wait_for_selector(".tboard .tsq.picked")
        check(ck_sq(first, 5, 2).get_attribute("aria-pressed") == "true" and first.locator("button.tsq.to").count() == 2 and first.locator(".tsq.to.takes").count() == 0
              and ck_sq(first, 4, 3).get_attribute("aria-label") == "Move to D5" and ck_sq(first, 4, 1).get_attribute("aria-label") == "Move to B5"
              and first.locator("button.tsq.can").count() == 4 and first.evaluate("document.activeElement && document.activeElement.getAttribute('data-at')") == "5,2",
              "a piece pressed: picked up, its two squares marked, and still where the keyboard is")
        if first is w:
            w.keyboard.press("Enter")
        else:
            ck_sq(first, 5, 2).tap()
        first.wait_for_selector(".tboard .tsq.picked", state="detached")
        check(first.locator("button.tsq.to").count() == 0 and ck_state()["moves"] == 0, "pressed again: put down, and nothing has moved")
        shot(first, "play-checkers-start-" + ("desktop" if first is w else "phone"))
        # the first move, and the other's answer, which leaves a piece to be taken
        check(ck_move(first, (5, 2), (4, 3)), "the first move goes to the hub")
        other.wait_for_selector(".tboard button.tsq.can", timeout=30000)
        check(ck_sq(first, 4, 3, ".last").locator(".tpiece.dark").count() == 1 and ck_sq(first, 5, 2, ".from").count() == 1 and first.locator(".tboard button").count() == 0
              and ck_sq(other, 4, 3, ".last").locator(".tpiece.dark").count() == 1 and ck_sq(other, 5, 2, ".from").count() == 1
              and "You moved a piece." in first.locator(".tnote").inner_text() and "%s moved a piece." % names[0] in other.locator(".tnote").inner_text()
              and "the last one moved" in ck_sq(other, 4, 3).get_attribute("aria-label"),
              "a piece moved: on both pages, each from its own side, with where it came from and where it is marked")
        check(ck_move(other, (2, 5), (3, 4)), "the other's move goes to the hub")
        # a jump must be made: the only piece that can is picked up already, and the square beyond is ringed
        first.wait_for_selector(".tboard button.tsq.to.takes", timeout=30000)
        check(first.locator(".status").inner_text() == "Your turn: you must jump. Choose the piece, then where it lands." and first.locator("button.tsq.can").count() == 1
              and "picked" in ck_sq(first, 4, 3).get_attribute("class") and first.locator("button.tsq.to").count() == 1
              and ck_sq(first, 2, 5).get_attribute("aria-label") == "Jump to F3, taking a piece",
              "a jump to make: only that piece can move, it's picked up already, and where it lands is marked: " + first.locator(".status").inner_text())
        shot(first, "play-checkers-jump-" + ("desktop" if first is w else "phone"))
        check(ck_move(first, (4, 3), (2, 5)), "the jump goes to the hub")
        other.wait_for_selector(".tboard button.tsq.can", timeout=30000)
        check(ck_rules.left(ck_state())[seats.index(will_id if other is w else maya_id)] == 11 and first.locator(".tpiece.light").count() == 11 and other.locator(".tpiece.light").count() == 11
              and ck_sq(first, 3, 4, ".gone").count() == 1 and ck_sq(other, 3, 4, ".gone").count() == 1 and ck_sq(other, 2, 5, ".last").locator(".tpiece.dark").count() == 1
              and "You took a piece." in first.locator(".tnote").inner_text() and "%s took a piece." % names[0] in other.locator(".tnote").inner_text()
              and other.locator(".tseat").all_inner_texts() == (["%s 12" % names[0], "You 11"] if first is w else ["You 11", "%s 12" % names[0]]),
              "the piece jumped over is off both boards, a cross where it stood, and the count by its owner's name is one less")
        # the other must take it back, with either of two pieces: nothing is picked up for them
        check(other.locator(".status").inner_text() == "Your turn: you must jump. Choose the piece, then where it lands." and other.locator("button.tsq.can").count() == 2
              and other.locator(".tsq.picked").count() == 0 and other.locator(".tsq.to").count() == 0, "two pieces can jump: the player chooses which")
        check(ck_move(other, (1, 6), (3, 4)), "the jump back goes to the hub")
        first.wait_for_selector(".tboard button.tsq.can", timeout=30000)
        check(first.locator(".tpiece.dark").count() == 11 and first.locator(".tpiece.light").count() == 11 and ck_sq(first, 2, 5, ".gone").count() == 1, "eleven a side")
        shot(m, "play-checkers-phone")
        # the rest by chance, each move one of those the rules allow, pressed on the page of whoever's turn it is
        rng, again_seen, kings_seen = random.Random(165), 0, 0
        for _move in range(400):
            state = ck_state()
            seat = ck_rules.turn(state)
            if seat is None:
                break
            page = w if seats[seat] == will_id else m
            came, went = rng.choice(sorted((piece, (to[0], to[1])) for piece, tos in tables_checkers.legal(state).items() for to in tos))
            ck_sq(page, *came, more=".can").wait_for(timeout=30000)
            if state.get("must"):
                # (a piece that jumped and can jump again: it's the only one, picked up already)
                again_seen += 1 if (page.locator(".status").inner_text() == "Your turn again: jump again with the same piece." and page.locator("button.tsq.can").count() == 1
                                    and "picked" in ck_sq(page, *state["must"]).get_attribute("class")) else -100
            if not ck_move(page, came, went):
                check(False, "a move pressed on the page didn't reach the hub: %r to %r" % (came, went))
                break
            kings_seen = max(kings_seen, sum(1 for row in ck_state()["board"] for p in row if p and p[1]))
        m.wait_for_selector(".again", timeout=30000)
        w.wait_for_selector(".again", timeout=30000)
        state = ck_state()
        left = ck_rules.left(state)
        won = w if seats[state["won"]] == will_id else m
        lost = m if won is w else w
        kings = sum(1 for row in state["board"] for p in row if p and p[1])
        check(state["moves"] == 39 and sorted(left) == [1, 10] and again_seen == 2 and kings_seen >= 1, "the game by chance: 39 moves, two jumps that went on, a king: %r" % ((state["moves"], left, again_seen, kings_seen),))
        check(w.locator(".tpiece").count() == 11 and m.locator(".tpiece").count() == 11 and w.locator(".tpiece.king").count() == kings and m.locator(".tcrown").count() == kings
              and w.locator(".tboard button").count() == 0 and m.locator(".tboard button").count() == 0,
              "at the end both pages show the pieces left and the kings crowned, with nothing to press")
        check(won.locator(".status").inner_text() == "You won!" and lost.locator(".status").inner_text() == ("will" if won is w else "Maya") + " won."
              and lost.locator(".tnote").inner_text().endswith("left the other side no move.") and hub.games.game(ck_id)["result"] == {"winner": will_id if won is w else maya_id},
              "whoever can't move loses, with a piece still on the board: both pages say who won and why: " + lost.locator(".tnote").inner_text())
        fits(m, "Checkers at the end")
        shot(w, "play-checkers-over-desktop")
        shot(m, "play-checkers-over-phone")
        m.locator(".tools button", has_text="Rules").tap()
        m.wait_for_selector(".gbsheet .trules")
        check(m.locator(".gbsheet .trules").count() == 6 and "A KING." in m.locator(".gbsheet").inner_text(), "its rules open in a sheet")
        m.keyboard.press("Escape")

        step_is("Property Lane")
        # A board to go round: Will starts Property Lane for two from its card and Maya joins on her phone. Will sets
        # the game up (a press on a line changes it) and starts it. The hub's dice are loaded here, so the game is the
        # same every time: a street bought, mortgaged and paid off; rent; a card; a space pressed shows its card;
        # Maya buys two stations with two doubles. Then Will, made short of money, owes rent: he mortgages to pay
        # it, owes again with nothing left to raise, and goes bankrupt, which asks first
        import time

        class LoadedDice:
            """The hub's dice, loaded: the numbers to come, in order. A deck isn't shuffled, and whoever sat down first
            goes first."""
            def __init__(self, *rolls):
                self.rolls = list(rolls)

            def randint(self, _low, _high):
                return self.rolls.pop(0)

            def shuffle(self, _items):
                pass

            def choice(self, items):
                return items[0]
        hub.table_rng = LoadedDice(1, 2, 2, 1, 2, 2, 1, 2, 1, 1, 5, 5, 1, 2, 1, 1, 5, 5)
        lane = tables.GAMES["propertylane"]
        w.goto(base + "/play#propertylane")
        w.wait_for_selector(".gbsheet button[data-kind=propertylane][data-seats='2']")
        check(lane.WHAT in w.locator(".gbsheet .gbwhat").inner_text() and w.locator(".gbsheet button[data-kind=propertylane]").count() == 5
              and w.locator(".gbcard[data-card=propertylane] svg.gbpic rect").count() == 6, "its card says what the game is, with open games for 2 to 6, and has its picture")
        w.click(".gbsheet button[data-kind=propertylane][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None and not u.endswith("/play/%d" % ck_id))
        lane_id = int(w.url.rsplit("/", 1)[1])
        w.wait_for_selector(".playboard.ttable")
        m.goto(base + "/play/%d" % lane_id)
        m.wait_for_selector("text=Join this game")
        m.locator("button", has_text="Join this game").tap()

        def lane_state():
            return tables.load(hub.db, lane_id)[0]

        def space(page, at, more=""):
            return page.locator(".ttrack .tspace%s[data-space='%d']" % (more, at))

        def did(page, act):
            # (a button of the table's, or of the space shown, pressed; then the hub's table is waited for)
            before = tables.load(hub.db, lane_id)[1]
            key = page.locator("button[data-act='%s']" % act)
            key.wait_for(timeout=30000)
            (key.tap if page is m else key.click)()
            for _try in range(200):
                if tables.load(hub.db, lane_id)[1] > before:
                    return True
                page.wait_for_timeout(50)
            return False

        def told(page, text):
            # (the page has heard of it: the line is in its note)
            page.wait_for_function("(t) => ((document.querySelector('.tnote') || {}).textContent || '').indexOf(t) >= 0", arg=text, timeout=30000)

        def money(page):
            return page.locator(".tseat").all_inner_texts()

        def whereabouts(page, more=""):
            # (the list under the board of who is where: a token, a name and a place, a line each)
            return [" ".join(text.split()) for text in page.locator(".tplayers li" + more).all_inner_texts()]
        # set up: Will's page has the two lines to press, and Start; Maya's phone says what's set
        w.wait_for_selector("button.tformrow.press", timeout=30000)
        m.wait_for_selector(".tform")
        check(w.locator("button.tformrow.press .tformv").all_inner_texts() == ["Harbour Town", "Until one player is left"]
              and w.locator(".status").inner_text() == "Yours to set up: press a line to change it. Then press Start."
              and m.locator("button.tformrow").count() == 0 and m.locator(".tformrow .tformv").all_inner_texts() == ["Harbour Town", "Until one player is left"]
              and m.locator(".status").inner_text() == "will sets the game up." and m.locator("button[data-act=go]").count() == 0
              and w.locator("button[data-act=go]").inner_text() == "Start", "set up: Will chooses the theme and how the game ends; Maya's phone only says what's set")
        check(did(w, "opt:theme"), "a press on the Theme line goes to the hub")
        w.wait_for_function("() => (document.querySelector(\"button[data-act='opt:theme'] .tformv\") || {}).textContent === 'Outer Space'")
        told(m, "will chose the theme Outer Space.")
        check("Outer Space: from Dust Crater to Milky Way." in w.locator(".playboard").inner_text() and m.locator(".tformrow .tformv").all_inner_texts()[0] == "Outer Space",
              "the next theme, with its first and last streets; Maya's phone hears of it")
        check(did(w, "go"), "Start goes to the hub")
        w.wait_for_selector(".ttrack button.tspace")
        m.wait_for_selector(".ttrack button.tspace", timeout=30000)
        check(w.locator(".ttrack button.tspace").count() == 40 and w.locator(".tspace.corner").count() == 4 and w.locator(".tspace .tband").count() == 22
              and w.locator(".tspace .tsign").count() == 6 and space(w, 0).locator(".ttoken").count() == 2 and space(w, 0).locator(".ttoken.me").inner_text() == "W"
              and space(m, 0).locator(".ttoken.me").inner_text() == "M" and w.locator(".status").inner_text() == "Your turn: roll the dice."
              and m.locator(".status").inner_text() == "will's turn." and w.locator(".tools button[data-act]").all_inner_texts() == ["Roll"]
              and m.locator(".tools button[data-act]").count() == 0 and money(w) == ["You $1500", "Maya $1500"] and money(m) == ["will $1500", "You $1500"]
              and whereabouts(w) == ["W You: on Launch Pad", "M Maya: on Launch Pad"],
              "started: forty spaces round the board, both tokens on the first corner, 1500 each, and Will to roll")
        check(space(w, 3).get_attribute("aria-label") == "Rubble Ridge, $60. Nobody owns it." and space(w, 0).get_attribute("aria-label") == "Launch Pad. Here: You, Maya."
              and space(m, 0).get_attribute("aria-label") == "Launch Pad. Here: will, You." and space(w, 4).inner_text().strip() == "\u2212200"
              and w.locator(".tpanel").inner_text().strip() == "Press a space to see what it is.", "each space says what it is, what it costs and who is on it")
        fits(m, "Property Lane")
        shot(m, "play-propertylane-start-phone")
        # Will rolls 1 and 2: a street nobody owns. Its card is in the board's middle; he buys it
        check(did(w, "roll"), "Will's roll goes to the hub")
        w.wait_for_selector(".tools button[data-act=buy]")
        check(w.locator(".troll").get_attribute("aria-label") == "The dice: 1 and 2" and "shown" in space(w, 3).get_attribute("class") and "last" in space(w, 3).get_attribute("class")
              and space(w, 3).locator(".ttoken.me").count() == 1 and space(w, 0).locator(".ttoken").count() == 1 and w.locator(".tdeed").inner_text() == "Rubble Ridge"
              and w.locator(".tstate").inner_text() == "Nobody owns it." and w.locator(".tfact").count() == 7 and w.locator(".tfact").first.inner_text() == "Price $60"
              and w.locator("button.tact").count() == 0 and w.locator(".status").inner_text() == "Rubble Ridge is for sale at $60. You have $1500."
              and w.locator(".tools button[data-act]").all_inner_texts() == ["Buy ($60)", "Don't buy"],
              "rolled: the dice, his token moved, and where he landed in the board's middle with what it costs and earns; Buy or Don't buy")
        told(m, "will rolled 1 and 2, landed on Rubble Ridge.")
        check(space(m, 3).locator(".ttoken").inner_text() == "W" and m.locator(".tdeed").inner_text() == "Rubble Ridge" and m.locator(".tools button[data-act]").count() == 0,
              "Maya's phone shows it by itself, with nothing for her to press")
        check(did(w, "buy"), "Buy goes to the hub")
        w.wait_for_selector(".ttrack .tspace[data-space='3'] .towner")
        check(space(w, 3).locator(".towner").inner_text() == "W" and w.locator(".tstate").inner_text() == "Yours." and w.locator("button.tact").all_inner_texts() == ["Mortgage (+$30)"]
              and money(w) == ["You $1440", "Maya $1500"] and space(w, 3).get_attribute("aria-label") == "Rubble Ridge, $60. Yours. Here: You."
              and w.locator(".tools button[data-act]").all_inner_texts() == ["End turn"], "bought: his letter on it, 60 less, and its card now has a button to mortgage it")
        m.wait_for_selector(".ttrack .tspace[data-space='3'] .towner", timeout=30000)
        check(m.locator(".tstate").inner_text() == "will's." and m.locator("button.tact").count() == 0 and space(m, 3).locator(".towner").inner_text() == "W",
              "on Maya's phone it's Will's, and nothing of it is hers to press")
        # another space pressed: its card instead; pressed again, back to where the roll ended
        space(w, 5).click()
        w.wait_for_selector(".ttrack .tspace.shown[data-space='5']")
        check(w.locator(".tdeed").inner_text() == "Alpha Spaceport" and w.locator(".tstate").inner_text() == "Nobody owns it." and w.locator("button.tact").count() == 0
              and w.locator(".tfact").all_inner_texts() == ["Price $200", "Rent $25 with one station, $50 with two", "$100 with three, $200 with all four", "Mortgage $100"]
              and space(w, 5).get_attribute("aria-pressed") == "true" and space(w, 3).get_attribute("aria-pressed") == "false"
              and w.evaluate("document.activeElement && document.activeElement.getAttribute('data-space')") == "5",
              "a space pressed: its card in the middle, and still where the keyboard is")
        w.keyboard.press("Enter")
        w.wait_for_selector(".ttrack .tspace.shown[data-space='3']")
        check(w.locator(".tdeed").inner_text() == "Rubble Ridge" and w.locator("button.tact").count() == 1, "pressed again: back to where the roll ended")
        space(m, 39).tap()
        m.wait_for_selector(".ttrack .tspace.shown[data-space='39']")
        check(m.locator(".tdeed").inner_text() == "Milky Way" and m.locator(".tfact").first.inner_text() == "Price $400" and m.locator(".tfact").last.inner_text() == "A set with Cosmos Heights",
              "Maya looks at a street on her phone while she waits")
        fits(m, "Property Lane, a card shown")
        # mortgaged, and paid off again for a tenth more
        check(did(w, "mortgage:3"), "Mortgage goes to the hub")
        w.wait_for_selector(".ttrack .tspace.mort[data-space='3']")
        check(w.locator(".tstate").inner_text() == "Yours, mortgaged." and w.locator("button.tact").all_inner_texts() == ["Pay off the mortgage ($33)"] and money(w) == ["You $1470", "Maya $1500"],
              "mortgaged: half its price back, and the button is now to pay it off")
        check(did(w, "redeem:3"), "paying it off goes to the hub")
        w.wait_for_selector("button.tact[data-act='mortgage:3']")
        check(w.locator(".ttrack .tspace.mort").count() == 0 and money(w) == ["You $1437", "Maya $1500"], "paid off, for a tenth more")
        shot(w, "play-propertylane-desktop")
        check(did(w, "end"), "End turn goes to the hub")
        # Maya lands on it: rent, and each page says it with the other's name
        m.wait_for_selector(".tools button[data-act=roll]", timeout=30000)
        check(did(m, "roll"), "Maya's roll goes to the hub")
        m.wait_for_selector(".tools button[data-act=end]")
        told(w, "paid you $4 rent")
        check("You rolled 2 and 1, landed on Rubble Ridge, paid will $4 rent." in m.locator(".tnote").inner_text()
              and "Maya rolled 2 and 1, landed on Rubble Ridge, paid you $4 rent." in w.locator(".tnote").inner_text() and money(w) == ["You $1441", "Maya $1496"]
              and space(w, 3).locator(".ttoken").count() == 2, "rent: 4 from Maya to Will, said on each page with the other's name")
        check(did(m, "end"), "Maya ends her turn")
        # a double and a card: the first corner and 200, then another roll
        w.wait_for_selector(".tools button[data-act=roll]", timeout=30000)
        check(did(w, "roll"), "Will rolls a double")
        w.wait_for_selector(".tcard")
        said = tables_propertylane.themes.by_id("space").get("cards", {}).get("L1") or tables_propertylane.CARDS["L1"][2]
        check(w.locator(".tcard").inner_text() == "Signal: %s Go on to Launch Pad and collect $200." % said and space(w, 0).locator(".ttoken.me").count() == 1
              and w.locator(".status").inner_text() == "You rolled a double: roll again." and w.locator(".tools button[data-act]").all_inner_texts() == ["Roll again"]
              and money(w) == ["You $1641", "Maya $1496"] and "You rolled 2 and 2, drew a Signal card, reached Launch Pad (+$200)." in w.locator(".tnote").inner_text(),
              "a double onto a deck's space: the card is read out in the middle, done, and he rolls again")
        m.wait_for_selector(".tcard", timeout=30000)
        check(m.locator(".tcard").inner_text().startswith("Signal: ") and space(m, 0).locator(".ttoken").inner_text() == "W", "Maya's phone shows the card too")
        check(did(w, "roll"), "Will rolls again")
        w.wait_for_selector(".tools button[data-act=end]")
        check(w.locator(".tcard").count() == 0 and "You rolled 1 and 2, landed on Rubble Ridge." in w.locator(".tnote").inner_text(), "on his own street: nothing to pay")
        check(did(w, "end"), "Will ends his turn")
        # Maya: two doubles, a station bought each time; then a street she leaves
        m.wait_for_selector(".tools button[data-act=roll]", timeout=30000)
        for act, then in (("roll", "buy"), ("buy", "roll"), ("roll", "buy"), ("buy", "roll"), ("roll", "pass"), ("pass", "end")):
            check(did(m, act), "Maya: " + act)
            m.wait_for_selector(".tools button[data-act=%s]" % then, timeout=30000)
        check(space(m, 5).locator(".towner").inner_text() == "M" and space(m, 15).locator(".towner").inner_text() == "M" and money(m) == ["will $1641", "You $1096"]
              and space(m, 18).locator(".ttoken.me").count() == 1 and m.locator(".tdeed").inner_text() == "Booster Lane" and m.locator("button.tact").count() == 0,
              "Maya's two doubles: two stations bought, and a street left for the bank")
        space(m, 5).tap()
        m.wait_for_selector("button.tact[data-act='mortgage:5']")
        check(m.locator(".tstate").inner_text() == "Yours." and m.locator("button.tact").all_inner_texts() == ["Mortgage (+$100)"], "a place of her own pressed: what she may do with it")
        fits(m, "Property Lane, her place shown")
        shot(m, "play-propertylane-phone")
        check(did(m, "end"), "Maya ends her turn")
        # (Will is made short of money, on the hub: the table is kept one number on, and the pages are opened again)
        w.wait_for_selector(".tools button[data-act=roll]", timeout=30000)
        state, rev, seats = tables.load(hub.db, lane_id)
        state["cash"][seats.index(will_id)] = 30
        tables.save(hub.db, lane_id, state, rev + 1, seats, int(time.time()))
        w.reload()
        m.reload()
        w.wait_for_selector(".tools button[data-act=roll]", timeout=30000)
        m.wait_for_selector(".ttrack button.tspace", timeout=30000)
        check(money(w) == ["You $30", "Maya $1096"], "(Will has 30 now)")
        # he lands on a station of Maya's two: 50, and he has 30. Going bankrupt asks first; he mortgages his street instead
        check(did(w, "roll"), "Will rolls onto Maya's station")
        w.wait_for_selector(".tools button[data-act=bust]")
        m.wait_for_function("() => (document.querySelector('.status') || {}).textContent === 'Waiting for will, who owes you $50.'", timeout=30000)
        check(w.locator(".status").inner_text() == "You owe Maya $50 and have $30. Press your places to sell houses or mortgage, until you have it."
              and "You rolled 1 and 1, landed on Alpha Spaceport, couldn't pay Maya $50 rent." in w.locator(".tnote").inner_text()
              and w.locator(".tools button[data-act]").all_inner_texts() == ["Go bankrupt"] and "plain" in w.locator(".tools button[data-act=bust]").get_attribute("class")
              and m.locator(".tools button[data-act]").count() == 0, "owing more than he has: the game waits for him, and says so on both pages")
        asked = []
        w.once("dialog", lambda d: (asked.append(d.message), d.dismiss()))
        w.click(".tools button[data-act=bust]")
        w.wait_for_timeout(300)
        check(asked == ["Go bankrupt? Everything you own goes to Maya, and you are out of the game."] and lane_state()["debts"] == [[0, 1, 50]] and lane_state()["bust"] == [],
              "Go bankrupt asks first; not now, and nothing has happened: %r" % asked)
        space(w, 3).click()
        w.wait_for_selector("button.tact[data-act='mortgage:3']")
        check(w.locator("button.tact").all_inner_texts() == ["Mortgage (+$30)"], "his street pressed: he can mortgage it")
        check(did(w, "mortgage:3"), "the mortgage goes to the hub")
        w.wait_for_selector(".tools button[data-act=roll]")
        told(m, "paid you $50")
        check(money(w) == ["You $10", "Maya $1146"] and w.locator(".status").inner_text() == "You rolled a double: roll again." and lane_state()["debts"] == []
              and "You mortgaged Rubble Ridge, paid Maya $50." in w.locator(".tnote").inner_text() and "will mortgaged Rubble Ridge, paid you $50." in m.locator(".tnote").inner_text(),
              "with the mortgage he has enough: the rent is paid at once, and both pages say so")
        # the double's second roll: her other station, and nothing left to raise. He goes bankrupt
        check(did(w, "roll"), "Will rolls again, onto Maya's other station")
        w.wait_for_selector(".tools button[data-act=bust]:not(.plain)")
        check(w.locator(".status").inner_text() == "You owe Maya $50 and have $10. You can't raise that much." and w.locator(".tools button[data-act]").all_inner_texts() == ["Go bankrupt"],
              "owing again with nothing left to raise: Go bankrupt is what's left")
        shot(w, "play-propertylane-owing-desktop")
        asked = []
        w.once("dialog", lambda d: (asked.append(d.message), d.accept()))
        w.click(".tools button[data-act=bust]")
        m.wait_for_selector(".again", timeout=30000)
        w.wait_for_selector(".again", timeout=30000)
        check(len(asked) == 1 and w.locator(".status").inner_text() == "Maya won." and m.locator(".status").inner_text() == "You won!"
              and "You went bankrupt, owing Maya $50." in w.locator(".tnote").inner_text() and "will went bankrupt, owing you $50." in m.locator(".tnote").inner_text()
              and hub.games.game(lane_id)["result"]["winner"] == maya_id and lane_state()["over"] == {"winner": 1, "why": "last"},
              "bankrupt: the last one left has won, and both pages say who and why")
        check(w.locator(".ttrack button.tact").count() == 0 and w.locator(".tools button[data-act]").count() == 0 and m.locator(".tools button[data-act]").count() == 0
              and space(w, 3).locator(".towner").inner_text() == "M" and "mort" in space(w, 3).get_attribute("class") and w.locator(".ttrack .ttoken").count() == 1
              and whereabouts(w, ".gone") == ["W You: bankrupt"] and whereabouts(m) == ["W will: bankrupt", "M You: on Booster Lane"] and money(m) == ["will bankrupt", "You $1156"],
              "what he had is Maya's, his street still mortgaged; his token is off the board, and nothing is left to press")
        fits(m, "Property Lane at the end")
        shot(w, "play-propertylane-over-desktop")
        shot(m, "play-propertylane-over-phone")
        m.locator(".tools button", has_text="Rules").tap()
        m.wait_for_selector(".gbsheet .trules")
        check(m.locator(".gbsheet .trules").count() == len(lane.RULES.split("\n\n")) == 10 and "MORTGAGES." in m.locator(".gbsheet").inner_text(), "its rules open in a sheet")
        m.keyboard.press("Escape")

        step_is("Crazy Eights")
        hub.table_rng = random.Random(0)
        w.goto(base + "/play#crazyeights")
        w.click(".gbsheet button[data-kind=crazyeights][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector("button[data-act='play:8S']")
        w.wait_for_selector(".thand")
        check(w.locator(".tcard").count() == m.locator(".tcard").count() == 7 and not w.locator(".thand button").count(),
              "both have seven cards, only the phone can play")
        check(m.locator(".standard svg").count() == 7 and m.locator(".upcard svg").count() == 1, "seven faces and the top discard")
        fits(m, "Crazy Eights")
        shot(m, "play-eights-phone")
        m.tap("button[data-act='play:8S']")
        m.tap("button[data-act='suit:C']")
        w.wait_for_selector("button[data-act='play:3C']")
        w.click("button[data-act='play:3C']")
        m.wait_for_selector(".tnote:has-text('3 of Clubs')")

        step_is("Go Fish")
        hub.table_rng = random.Random(0)
        w.goto(base + "/play#gofish")
        w.click(".gbsheet button[data-kind=gofish][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector("button[data-act='ask:Q']")
        m.tap("button[data-act='ask:Q']")
        m.wait_for_selector("button[data-act='ask:Q']:has-text('× 2')")
        w.wait_for_selector(".tnote:has-text('got 1')")
        check(w.locator(".thand .tcard").count() == 6, "the other player's queen changed hands")
        check(m.locator(".fish svg").count() == m.locator(".fish-count").count() > 0, "one count per illustrated rank")
        fits(m, "Go Fish")
        shot(m, "play-gofish-phone")

        step_is("Rummy")
        hub.table_rng = random.Random(0)
        w.goto(base + "/play#rummy")
        w.click(".gbsheet button[data-kind=rummy][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.tap("button[data-act='pile']")
        m.wait_for_selector(".thand button[data-act='drop:9C']")
        check(m.locator(".thand .tcard").count() == 11 and m.locator(".thand button").count() == 10,
              "a picked-up discard must stay in hand")
        check(m.locator(".standard svg").count() == 11, "Rummy private hand is illustrated")
        fits(m, "Rummy")
        shot(m, "play-rummy-phone")
        m.tap("button[data-act='drop:9C']")
        w.wait_for_selector("button[data-act='deck']")
        check("9 of Clubs" in w.locator(".playboard").inner_text(), "the new discard is on top")

        step_is("Tripoly")
        w.goto(base + "/play#tripoly")
        w.click(".gbsheet button[data-kind=tripoly][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        w.click("button[data-act='sell']")
        m.tap("button[data-act='bid:1']")
        w.click("button[data-act='bid:5']")
        m.wait_for_selector(".status:has-text('High bid')")
        m.tap("button[data-act='pass']")
        w.click("button[data-act='suit:H']")
        m.wait_for_selector(".thand button.selected")
        check(m.locator(".tmat .chip").count() == 9 and "King–Queen 2" in m.locator(".tmat").get_attribute("aria-label")
              and m.locator(".thand .selected").count() == 5 and m.locator(".thand .tcard[aria-label] svg").count() == 17,
              "Tripoly shows the eight spaces, poker pot and private card faces with the best five marked")
        check(m.locator(".thand .tcard").evaluate_all("""cards => cards.every(c => {
            const rank = c.getAttribute('aria-label').split(' ')[0];
            return c.querySelectorAll('text').length === 2 &&
              (isNaN(+rank) || c.querySelectorAll('path').length === 2 + Number(rank));
        })"""), "two corner indices and the right number of suit pips")
        m.locator(".thand button.selected").first.tap()
        m.tap("button[data-act='best']")
        m.wait_for_selector("button[data-act='call']")
        fits(m, "Tripoly")
        shot(m, "play-tripoly-phone")
        m.tap("button[data-act='bet:1']")
        w.wait_for_selector(".tmat[aria-label^='Pot 1.']")
        w.click("button[data-act='call']")
        m.wait_for_selector("button[data-act='rummy']")
        check(m.locator(".thand .tcard").count() == 10 and not m.locator(".thand button").count(),
              "showdown reveals two five-card hands with no moves")
        m.tap("button[data-act='rummy']")
        w.wait_for_selector(".tnote:has-text('ready')")
        w.click("button[data-act='rummy']")
        m.wait_for_selector(".thand button[data-act^='play:']")
        check(m.locator(".thand button").count() == 17, "the purchased hand opens Michigan Rummy")

        step_is("Hive Together")
        w.goto(base + "/play#hive")
        w.click(".gbsheet button[data-mode=sharedhive]")
        w.click(".gbsheet button[data-kind=sharedhive][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tform input")
        w.wait_for_selector(".tform input")
        hive_id = int(w.url.rsplit("/", 1)[1])
        words = tables.load(hub.db, hive_id)[0]["game"]["words"]
        w.fill(".tform input", words[0])
        w.click("button[data-act='add']")
        m.wait_for_selector(".tnote:has-text('%s')" % words[0].upper())
        m.fill(".tform input", words[1])
        m.tap("button[data-act='add']")
        w.wait_for_selector(".tnote:has-text('%s')" % words[1].upper())
        check(all(word.upper() in w.locator(".playboard").inner_text() for word in words[:2]), "one word list across both screens")
        fits(m, "Hive Together")
        shot(m, "play-sharedhive-phone")

        step_is("Co-op Word Search")
        w.goto(base + "/play#words")
        w.wait_for_selector("button[data-mode=wordcoop]")
        check(w.locator(".gbsheet [data-mode]").evaluate_all("buttons => buttons.map(b => b.dataset.mode)") == ["wordcoop", "wordrace"]
              and not w.locator(".gbsheet [data-pace=words]").count(), "Word search offers co-op and race without a second computer tile")
        w.click("button[data-mode=wordcoop]")
        w.wait_for_selector("button[data-computer=team]")
        check(not w.locator(".gbsheet [data-computer=versus]").count(), "Co-op offers a teammate only")
        w.click(".gbsheet button[data-kind=wordcoop][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tletters button")
        coop = tables.load(hub.db, int(w.url.rsplit("/", 1)[1]))[0]["puzzle"]
        for n, entry in enumerate(coop["words"], 1):
            start = (entry["y"] - 1) * coop["size"] + entry["x"] - 1
            finish = start + (entry["dx"] + coop["size"] * entry["dy"]) * (len(entry["word"]) - 1)
            p = m if n % 2 else w
            for index in (start, finish):
                p.click(".tletters button[data-cell='%d']" % index)
            for p in (w, m):
                p.wait_for_selector(".status:has-text('%d of 8 found')" % n)
            if n == 2:
                check(m.locator(".wslist .found").count() == w.locator(".wslist .found").count() == 2,
                      "teammates see the same two words crossed off")
                fits(m, "Co-op Word Search")
                shot(m, "play-wordcoop-phone")
        check(all("Solved together!" in p.locator(".status").inner_text() for p in (w, m)), "both teammates finish together")

        step_is("Word Search Race")
        w.goto(base + "/play#words")
        w.click(".gbsheet button[data-mode=wordrace]")
        w.wait_for_selector("button[data-computer=versus]")
        w.click(".gbsheet button[data-kind=wordrace][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tletters button")
        race_id = int(w.url.rsplit("/", 1)[1])
        race = tables.load(hub.db, race_id)[0]["puzzle"]
        entry = race["words"][0]
        start = (entry["y"] - 1) * race["size"] + entry["x"] - 1
        finish = start + (entry["dx"] + race["size"] * entry["dy"]) * (len(entry["word"]) - 1)
        m.tap(".tletters button[data-cell='%d']" % finish)
        m.tap(".tletters button[data-cell='%d']" % start)
        w.wait_for_selector(".tletters .found")
        m.wait_for_selector(".tletters .found")
        check(w.locator(".tletters .found").count() == len(entry["word"]), "claimed backwards, the same letters marked on the desktop")
        check(m.locator(".wslist li").count() == 8 and m.locator(".wslist .found").inner_text() == entry["word"],
              "race keeps all eight words and crosses out the claim")
        entry = race["words"][1]
        start = (entry["y"] - 1) * race["size"] + entry["x"] - 1
        finish = start + (entry["dx"] + race["size"] * entry["dy"]) * (len(entry["word"]) - 1)
        def race_point(i):
            rect = w.locator(".wsgrid [data-cell='%d']" % i).bounding_box()
            return rect["x"] + rect["width"]/2, rect["y"] + rect["height"]/2
        w.mouse.move(*race_point(start))
        w.mouse.down()
        w.mouse.move(*race_point(finish), steps=5)
        w.mouse.up()
        m.wait_for_selector(".wslist .found:has-text('%s')" % entry["word"])
        check(m.locator(".wslist .found").count() == 2, "one drag claims one word")
        fits(m, "Word Search Race")
        shot(m, "play-wordrace-phone")

        step_is("Crossword Together")
        hub.table_rng = random.Random(0)
        w.goto(base + "/play#cross")
        w.click(".gbsheet button[data-mode=sharedcross]")
        w.click(".gbsheet button[data-kind=sharedcross][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".tform input")
        w.wait_for_selector(".tform input")
        w.fill(".tform input", "BEACON")
        w.click("button[data-act='solve:0']")
        m.wait_for_selector(".tletters [data-cell='1']:has-text('B')")
        m.fill(".tform input", "BOTTLE")
        m.tap("button[data-act='solve:1']")
        w.wait_for_selector(".tletters [data-cell='16']:has-text('B')")
        fits(m, "Crossword Together")
        shot(m, "play-sharedcross-phone")

        step_is("Mahjong Turns")
        w.goto(base + "/play#mahjong")
        w.click(".gbsheet button[data-mode=mahjongturns]")
        w.click(".gbsheet button[data-kind=mahjongturns][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        m.wait_for_selector(".mjboard .mjt")
        w.wait_for_selector(".mjboard .mjt")
        tiles_id = int(w.url.rsplit("/", 1)[1])
        for turn in range(2):
            tiles_state, _, players = tables.load(hub.db, tiles_id)
            player = w if players[tiles_state["turn"]] == will_id else m
            pair = tilegames.pairs_now(tiles_state["game"]["tiles"])[0]
            for tile_id in pair:
                b = player.locator("button[data-tile='%d']" % tile_id)
                (b.tap if player is m else b.click)()
            for page in (w, m):
                page.wait_for_function("n => document.querySelectorAll('.mjboard .mjt').length === n", arg=78 - 2 * turn)
        fits(m, "Mahjong Turns")
        shot(m, "play-mahjongturns-phone")

        step_is("Last Card")
        hub.table_rng = random.Random(1)
        w.goto(base + "/play#lastcard")
        w.select_option("#gbtheme-lastcard", "Night Sky")
        check(w.locator(".gbsheet .gbtiles button").first.get_attribute("data-computer") == "versus", "Computer comes first")
        w.click(".gbsheet button[data-kind=lastcard][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        w.wait_for_selector("button[data-act='custom']")
        w.wait_for_selector(".tformv:has-text('Night Sky')")
        w.evaluate("""() => {
            Object.defineProperty(window, 'LanguageModel', { configurable: true, value: {
                create: async () => ({prompt: async () => 'Garden\\nLeaf\\nRose\\nVine\\nBee', destroy: () => {}})
            } });
        }""")
        w.once("dialog", lambda d: d.accept("flowers"))

        def confirm_theme(dialog):
            if "Check the names" in dialog.message:
                dialog.accept(dialog.default_value)
        w.on("dialog", confirm_theme)
        w.click("button[data-act='custom']")
        m.wait_for_selector(".tformv:has-text('Garden')")
        w.remove_listener("dialog", confirm_theme)
        w.click("button[data-act='startgame']")
        w.click("button[data-act='48']")
        m.wait_for_selector(".tnote:has-text('played Leaf 6')")
        check(m.locator(".tdiscard .tcard").count() == 1 and m.locator(".tdiscard svg").count() == 1
              and m.locator(".tdiscard .tcard").get_attribute("aria-label") == "6 · Leaf", "Last Card shows one shared discard")
        check(w.locator(".tdiscard button").count() == 0, "The shared card cannot be played from the table")
        fits(m, "Last Card")
        check(m.locator(".rally .rseat b").inner_text() == "4" and m.locator(".rack .tcard").count() == 5,
              "Rally shows the opponent count and my hand")
        shot(m, "play-lastcard-phone")
        m.get_by_role("button", name="Rules", exact=True).click()
        effects = m.locator(".trules", has_text="Card effects").text_content()
        check(all(line in effects for line in ("1  Skip", "3  Reverse", "5  Give", "7  Play")),
              "Rules lists all four Last Card effects")

        step_is("Card themes")
        w.goto(base + "/card-themes")
        check(w.locator("article [data-preview] svg").count() == 4 and "Garden" in w.locator("article").inner_text(),
              "the approved AI set is saved with previews")
        w.click("button[value=generate]")
        w.wait_for_selector("#deckeditor input[name=Title]:not([value=''])")
        # The response contains the title. The external card script draws the previews afterwards.
        w.wait_for_selector("#deckeditor [data-preview] > div:nth-child(4) svg")
        check(w.locator("#deckeditor input[name=Title]").input_value() and w.locator("#deckeditor [data-preview] svg").count() == 4,
              "local generator previews the set")
        shot(w, "card-themes")

        step_is("Property Sets")
        w.goto(base + "/play#propertysets")
        w.select_option("#gbtheme-propertysets", index=4)
        w.click(".gbsheet button[data-kind=propertysets][data-seats='2']")
        w.wait_for_url(lambda u: re.search(r"/play/\d+$", u) is not None)
        m.goto(w.url)
        m.locator("button", has_text="Join this game").tap()
        w.click("button[data-act='startgame']")
        w.click("button[data-act='bank']")
        w.wait_for_selector("button[data-act='bank']:text-is('Cancel')")
        check(w.locator('.propertysets button[aria-label*="BANK 2 COINS"]').count() == 4 and
              w.locator(".propertysets svg circle").count() == 8, "both corners show the value of each bankable card")
        w.click("button[data-act='play:0']")
        m.tap("button[data-act='bank']")
        m.wait_for_selector("button[data-act='bank']:text-is('Cancel')")
        m.tap("button[data-act='play:1']")
        w.wait_for_selector("button[data-act='play:0']")
        check(w.locator(".tsheet tr").last.locator("td").all_text_contents() == ["2", "2"], "both banked a card")
        check(m.locator(".propertysets svg").count() == 4 and "Leaf" in m.locator(".tsheet").inner_text(),
              "Property Sets uses the saved deck from Last Card")
        check(w.locator('.propertysets button[aria-label*="Bank for 2 coins"]').count() == 4 and
              w.locator('.tsheet th[style*="border-left"]').count() == 4, "return to play with matching district colours")
        check(m.locator(".propertysets .tcard").evaluate_all(
            "cards => cards.filter(c => c.offsetTop === cards[0].offsetTop).length") == 2, "two cards per row on a phone")
        fits(m, "Property Sets")
        shot(m, "play-propertysets-phone")

        step_is("Five Letters and Groups")
        # On your own: Five Letters and Groups of Four, in the record Will's Kindles share
        solo.change(hub.db, will_id, lambda games: (None, games.update(wordguess={"played": 1, "game": {"answer": "CRANE", "guesses": ["SLATE"]}}) or True))
        solo.change(hub.db, maya_id, lambda games: (None, games.update(wordguess={"played": 1, "game": {"answer": "CRANE", "guesses": []}}) or True))
        m.goto(base + "/play/solo/wordguess")
        m.wait_for_selector("button.flkey")
        check(not m.locator(".wordform input").evaluate("e => e === document.activeElement"), "the system keyboard stays closed on touch")
        m.set_viewport_size({"width": 320, "height": 640})
        check(m.locator(".playboard").evaluate("e => e.scrollWidth <= e.clientWidth && e.getBoundingClientRect().bottom <= innerHeight"),
              "grid, entry and keyboard fit a short phone")
        for letter in "CRANX":
            m.get_by_role("button", name=letter, exact=True).tap()
        m.locator(".erase").tap()
        m.get_by_role("button", name="E", exact=True).tap()
        check(m.input_value(".wordform input") == "CRANE", "type and correct a guess by tapping the keys")
        m.set_viewport_size({"width": 390, "height": 844})
        shot(m, "play-fiveletters-phone")
        m.locator(".wordform button").tap()
        m.wait_for_selector("text=You got it: CRANE!")
        m.locator(".userhead a").tap()
        m.wait_for_selector(".gbcard")
        check(m.locator("header.top").is_visible(), "back from a game restores the hub navigation")
        w.goto(base + "/play#wordguess")
        w.wait_for_selector(".gbsheet .gbcontinue")  # (a game going: Continue)
        w.click(".gbsheet .gbcontinue")
        w.wait_for_selector(".fl")
        w.fill(".wordform input", "plate")
        w.click(".wordform button")
        w.wait_for_selector("text=4 tries left")  # (PLATE's row is there: SLATE's already had green squares)
        w.fill(".wordform input", "crane")
        w.click(".wordform button")
        w.wait_for_selector("text=You got it: CRANE!")
        check(solo.read(hub.db, will_id)[0]["history"][0]["s"] == "CRANE, in 3", "the win in the board's history")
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
        step_is("Computer time trial")
        w.goto(base + "/play#sudoku")
        w.click("[data-pace=sudoku]")
        w.wait_for_url(lambda u: re.search(r"/play/challenge/\d+$", u) is not None)
        w.wait_for_selector("text=Beat the computer time", timeout=15000)
        step_is("Practice with the computer")
        m.goto(base + "/play#hive")
        m.tap("[data-mode=sharedhive]")
        check(m.locator("[data-computer]").count() == 2, "Hive offers a teammate and an opponent")
        m.tap("[data-computer=team]")
        m.wait_for_selector(".tform input")
        gid = int(m.url.rsplit("/", 1)[1])
        word = tables.load(hub.db, gid)[0]["game"]["words"][0]
        m.fill(".tform input", word)
        m.tap("button[data-act=add]")
        m.wait_for_selector(".tnote:has-text('Computer')")
        check(tables.load(hub.db, gid)[0]["points"] == [1, 1], "One word each in cooperative Hive")
        fits(m, "Computer teammate")
        w.goto(base + "/play#cross")
        w.wait_for_selector("[data-mode=crossrace]")
        check(w.locator(".gbsheet [data-mode]").evaluate_all("buttons => buttons.map(b => b.dataset.mode)") == ["sharedcross", "crossrace"],
              "Crossword offers co-op and race in order")
        w.click("[data-mode=crossrace]")
        w.click("[data-computer=versus]")
        w.wait_for_selector(".tform input")
        gid = int(w.url.rsplit("/", 1)[1])
        check(tables.load(hub.db, gid)[0]["race"], "Crossword versus the computer")
        check(not problems, "no errors on the pages: %s" % problems[:3])
        browser.close()
    server.shutdown()
    print("play browser test: %d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as err:  # (run.sh shows only FAIL lines: say where it stopped)
        print("  FAIL during %s: %s" % (STEP[0], str(err).splitlines()[0] if str(err) else type(err).__name__))
        raise
