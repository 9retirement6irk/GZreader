#!/usr/bin/env python3
"""The feature video's hub chapter: the hub's own web page in a browser
(Playwright), recorded as make_video.py reads it: f<n>.png screens and
events.tsv (frame, tap, chapter, caption, hold; device browser).

    hub_video.py <hub address> <username> <password> <out folder>

Run while the hub feature_video.sh made is still up (its Kindles joined).
Only example.com addresses are typed in."""
import os, sys, time
from playwright.sync_api import sync_playwright

HUB, USER, PASSWORD, OUT = sys.argv[1:5]
PASSPHRASE = "a household passphrase, long enough"
os.makedirs(OUT, exist_ok=True)
log = open(os.path.join(OUT, "events.tsv"), "w")
clock = [0.0]
n = [0]


def event(*parts):
    log.write("\t".join(["%.3f" % clock[0]] + [str(p) for p in parts]) + "\n")
    log.flush()


def shot(page, wait=1.6):
    page.wait_for_timeout(250)
    n[0] += 1
    page.screenshot(path=os.path.join(OUT, "f%05d.png" % n[0]))
    event("frame", n[0])
    clock[0] += wait


def tap(page, locator, wait=1.2):
    box = locator.bounding_box()
    if box:
        event("tap", int(box["x"] + box["width"] / 2), int(box["y"] + box["height"] / 2))
    locator.click()
    page.wait_for_timeout(400)
    shot(page, wait)


def typed(page, locator, text):
    locator.click()
    for k in range(0, len(text), 6):
        locator.press_sequentially(text[k:k + 6])
        shot(page, 0.25)


with sync_playwright() as play:
    browser = play.chromium.launch()
    page = browser.new_context(viewport={"width": 1440, "height": 900}).new_page()
    event("size", 1440, 900)
    event("device", "browser")
    page.goto(HUB + "/login")
    page.fill('[name="username"]', USER)
    page.fill('[name="password"]', PASSWORD)
    page.get_by_role("button", name="Sign in").click()
    page.wait_for_selector("#vault-padlock")
    event("start")
    event("caption", "The hub's own page: everyone in your household and their Kindles, from any browser")
    shot(page)
    event("hold", 5)

    me = page.locator('[data-view="grid"] a.who').first
    event("caption", "A person's page: their Kindles, with when each last checked in")
    tap(page, me, 1.5)
    event("hold", 4)

    # the vault: a passphrase of the household's own
    event("caption", "Sign-ins are kept in a vault only you can open: the hub stores them sealed, and each Kindle has its own key")
    tap(page, page.locator("#vault-padlock"), 1.2)
    if page.locator("#vault-pass2").count():
        page.fill("#vault-pass", PASSPHRASE)
        page.fill("#vault-pass2", PASSPHRASE)
        shot(page, 1.0)
        tap(page, page.locator("#vault-open"), 1.0)
        page.wait_for_selector("#vault-padlock.open", timeout=120000)
        page.wait_for_timeout(800)
        shot(page, 1.5)
    event("hold", 4)
    if not page.locator("#vault-pop").count():
        page.click("#vault-padlock")
        page.wait_for_timeout(500)
        shot(page, 1.0)
    give = page.locator("[data-give]")
    if give.count():
        event("caption", "A new Kindle asks for the key; you check its key name matches, and hand it over")
        tap(page, give.first, 1.5)
        ok = page.locator("[data-matches]")
        if ok.count():
            tap(page, ok.first, 1.5)
            page.wait_for_timeout(4000)
            shot(page, 1.5)
        event("hold", 3)
    page.keyboard.press("Escape")
    page.wait_for_timeout(300)

    # a sign-in saved once, for every Kindle of this person
    side = page.locator("nav.side a:visible", has_text="Books")
    if side.count():
        event("caption", "Save a sign-in once, and every Kindle of that person gets it: here, the book server")
        tap(page, side.first, 1.2)
        panel = page.locator("[data-panel]:visible").first
        form = panel.locator("form").first
        boxes = form.locator("input:visible:not([type=hidden]):not([type=checkbox])")
        values = ["https://books.example.com", "example-key-0000-0000"]
        for k in range(min(boxes.count(), 3)):
            value = values[0] if k == 0 else ("will" if k == 1 and boxes.count() == 3 else values[-1])
            if boxes.nth(k).get_attribute("type") == "password" or k > 0:
                boxes.nth(k).fill(value)
                shot(page, 0.6)
            else:
                typed(page, boxes.nth(k), value)
        save = form.get_by_text("Save", exact=True)
        if save.count():
            tap(page, save, 2.0)
        page.wait_for_timeout(2500)
        shot(page, 1.5)
        event("hold", 4)

    side = page.locator("nav.side a:visible", has_text="Daily paper")
    if side.count():
        event("caption", "The daily paper's feeds, chosen for the whole household or each person")
        tap(page, side.first, 1.5)
        event("hold", 4)

    event("caption", "Games: who's playing what with whom, across every Kindle on the hub")
    tap(page, page.locator('a[href$="/games"]').first, 1.5)
    event("hold", 4)
    event("end")
    browser.close()
print("hub video: %d screens" % n[0])
