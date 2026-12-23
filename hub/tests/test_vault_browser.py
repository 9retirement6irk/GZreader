#!/usr/bin/env python3
"""The hub's vault (a manager's Users page) in a real browser (Chromium, through Playwright).

The page's script does all the encryption, so this is the only place it
can be tested: a manager starts the vault, saves a sign-in, and a device's
side of the exchange (done here with the browser's own WebCrypto, from the
device's private key) opens exactly what was typed. Then: nothing readable
is in the hub's database, a wrong passphrase opens nothing, and a device
that joins later is handed its key.

    python3 hub/tests/test_vault_browser.py      (needs: pip install playwright; playwright install chromium)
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
    print("vault browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import Client, Provider, start_hub  # noqa: E402

PASSPHRASE = "correct horse battery staple"
SECRET = "IMMICH-SECRET-KEY-0123456789"
SECRET2 = "IMMICH-SECOND-KEY-9876543210"

passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL " + what)


# The device's side, written again here with WebCrypto (the real one is
# gzreader_hubvault.lua): open the vault key with the private key, then an item.
DEVICE_JS = """
async ([privateJwk, pubHex, vault]) => {
  const unhex = (t) => Uint8Array.from(t.match(/../g).map((b) => parseInt(b, 16)));
  const enc = new TextEncoder();
  const open = async (key, sealed, label) => {
    const raw = unhex(sealed);
    return new Uint8Array(await crypto.subtle.decrypt({ name: "AES-GCM", iv: raw.slice(0, 12), additionalData: enc.encode(label) }, key, raw.slice(12)));
  };
  const curve = { name: "ECDH", namedCurve: "P-256" };
  const mine = await crypto.subtle.importKey("jwk", privateJwk, curve, false, ["deriveBits"]);
  const epk = unhex(vault.key.epk);
  const theirs = await crypto.subtle.importKey("raw", epk, curve, false, []);
  const shared = await crypto.subtle.deriveBits({ name: "ECDH", public: theirs }, mine, 256);
  const material = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
  const label = enc.encode("gzhub-vault-wrap-v1");
  const pub = unhex(pubHex);
  const info = new Uint8Array(label.length + epk.length + pub.length);
  info.set(label); info.set(epk, label.length); info.set(pub, label.length + epk.length);
  const wrapKey = await crypto.subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(32), info },
    material, { name: "AES-GCM", length: 256 }, false, ["decrypt"]);
  const vaultKey = await crypto.subtle.importKey("raw", await open(wrapKey, vault.key.wrapped, "gzhub:device:" + vault.device), "AES-GCM", false, ["decrypt"]);
  const out = {};
  for (const item of vault.items) {
    out[item.service] = JSON.parse(new TextDecoder().decode(await open(vaultKey, item.sealed, "gzhub:item:" + vault.person + ":" + item.service)));
  }
  return out;
}
"""

# The household key (the vault's answer's `house`, sealed under the person's key) and with it the Wi-Fi networks every
# Kindle of the hub shares (`shared`), opened the way gzreader_hubwifi.lua does.
HOUSE_JS = DEVICE_JS.replace("""  const out = {};
  for (const item of vault.items) {
    out[item.service] = JSON.parse(new TextDecoder().decode(await open(vaultKey, item.sealed, "gzhub:item:" + vault.person + ":" + item.service)));
  }
  return out;""", """  const house = JSON.parse(new TextDecoder().decode(await open(vaultKey, vault.house.sealed, "gzhub:item:" + vault.person + ":house")));
  const houseKey = await crypto.subtle.importKey("raw", unhex(house.key), "AES-GCM", false, ["decrypt"]);
  return JSON.parse(new TextDecoder().decode(await open(houseKey, vault.shared[0].sealed, "gzhub:shared:wifi")));""")

# GZreader's own Kindle side (gzreader_hubwifi.lua) for the same, with luajit: open the list, or seal one of its own
WIFI_LUA = """
local plugin, lib, what, priv, pub, dump, more = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6], arg[7]
package.path = plugin .. "/?.lua;" .. lib .. "/?.lua;" .. package.path
local dk = require("dkjson")
package.loaded["gzreader_json"] = { decode = function(s) return (dk.decode(s)) end, encode = function(v) return dk.encode(v) end, list = function(t) return t end }
package.loaded["gzreader_log"] = { info = function() end, warn = function() end }
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s) return s end }
package.loaded["ui/uimanager"] = {}
local Vault, HubWifi, Spake = require("gzreader_hubvault"), require("gzreader_hubwifi"), require("gzreader_spake")
local f = assert(io.open(dump)); local v = dk.decode(f:read("*a")); f:close()
local key = Vault.openKey(priv, pub, v.key, v.device)
local house = key and HubWifi.houseKey(key, v.person, v.house)
if not house then print("NO HOUSE KEY"); os.exit(1) end
if what == "open" then
    local list = HubWifi.open(house, v.shared[1].sealed)
    print(list and dk.encode(list.networks) or "NOT OPENED")
else
    local item = HubWifi.item({ [more] = { psk = "KINDLE-WIFI-PASS" } })
    print(Spake.seal(house, dk.encode(item), HubWifi.LABEL))
end
"""

NEW_KEY_JS = """
async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]);
  const raw = new Uint8Array(await crypto.subtle.exportKey("raw", pair.publicKey));
  return [await crypto.subtle.exportKey("jwk", pair.privateKey), Array.from(raw).map((b) => b.toString(16).padStart(2, "0")).join("")];
}
"""


def main():
    tmp = tempfile.TemporaryDirectory()
    hub, server, log = start_hub(tmp.name)
    port = server.server_address[1]
    base = "http://127.0.0.1:%d" % port
    web = Client(port)
    web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
    web.post("/people/add", {"csrf": web.csrf(), "username": "maya", "display_name": "Maya"})
    me, maya = hub.db.user_by_name("will")["id"], hub.db.user_by_name("maya")["id"]

    def code_for(person):
        _s, text, _h = web.post("/devices/add", {"csrf": web.csrf(), "person": str(person)})
        return re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)

    def vault_of(token):
        _s, text, _h = Client(port).request("GET", "/api/v1/vault", headers={"Authorization": "Bearer " + token})
        return json.loads(text)

    with sync_playwright() as play:
        browser = play.chromium.launch()
        context = browser.new_context()
        context.add_cookies([{"name": "gzhub_session", "value": web.cookie, "url": base}])
        page = context.new_page()
        # (the vault seals and opens keys in the browser, 600,000 PBKDF2 rounds each: a slow CI runner
        # can take longer than Playwright's usual 30 s for a step that waits on one)
        page.set_default_timeout(120000)
        problems = []
        page.on("console", lambda msg: problems.append(msg.text) if msg.type == "error" else None)
        page.on("pageerror", lambda err: problems.append(str(err)))

        def notice(words):
            """Wait for the page's notice to say `words` (an older notice can still be showing)."""
            try:
                page.wait_for_function("(w) => { const n = document.getElementById('vault-notice'); return !!n && n.textContent.includes(w); }",
                                       arg=words, timeout=60000)
            except Exception:
                print("  (waited for %r; the notice says %r; the page's errors: %r)" % (words, page.inner_text("#vault-notice"), problems))
                raise
            return page.inner_text("#vault-notice")

        # two devices: mine with a key pair made now, Maya's still without one
        page.goto(base + "/login")
        private, public = page.evaluate(NEW_KEY_JS)
        _s, mine = Client(port).api("/api/v1/enrol", {"code": code_for(me), "name": "Kitchen Kindle", "model": "Kindle Keyboard", "version": "1", "pubkey": public})
        _s, hers = Client(port).api("/api/v1/enrol", {"code": code_for(maya), "name": "Maya's Kindle", "model": "Kindle 4", "version": "1"})

        # starting the vault: the padlock at the top
        page.goto(base + "/")
        page.wait_for_selector("#vault-padlock")
        check(page.inner_text("#vault-padlock").strip() == "Locked" and page.locator('[data-view="grid"]').is_visible(),
              "the padlock shows Locked; the grid of users is what's shown")
        page.click("#vault-padlock")
        page.wait_for_selector("#vault-unlock")
        check("Choose a passphrase" in page.inner_text("#vault-pop") and page.locator("#vault-pass2").count() == 1,
              "no vault yet: the padlock asks for a new passphrase, twice")
        page.fill("#vault-pass", "too short")
        page.fill("#vault-pass2", "too short")
        page.click("#vault-open")
        check("12 characters" in page.inner_text("#vault-error"), "a short passphrase is refused")
        page.fill("#vault-pass", PASSPHRASE)
        page.fill("#vault-pass2", PASSPHRASE + "x")
        page.click("#vault-open")
        check("differ" in page.inner_text("#vault-error"), "two different passphrases are refused")
        check(hub.db.vault() is None, "…and nothing was started")
        page.fill("#vault-pass", PASSPHRASE)
        page.fill("#vault-pass2", PASSPHRASE)
        page.click("#vault-open")
        page.wait_for_selector("#vault-padlock.open", timeout=60000)

        def go(person, category):
            """Show a person's page at one of its parts, the way a person would: within the page, which the vault stays open in."""
            side = page.locator('[data-view="%d"] nav.side a[data-go="%d:%s"]' % (person, person, category))
            if not side.is_visible():
                if not page.locator('[data-view="grid"]').is_visible():
                    page.locator('a[data-go="grid"]:visible').click()
                page.locator('[data-view="grid"] a.who[data-go="%d"]' % person).click()
            side.click()
            page.locator('[data-panel="%d:%s"]' % (person, category)).wait_for(state="visible")

        def padlock():
            """The padlock's panel, open."""
            if not page.locator("#vault-pop").count():
                page.click("#vault-padlock")
            page.wait_for_selector("#vault-pop")

        def look_for_kindles():
            padlock()
            page.click("#vault-refresh")

        def give_key(device_id):
            """Hand a waiting Kindle its key the way a manager does: Give it the key…, check the key name, It says …"""
            padlock()
            # (a notice from the hand-over before can still be showing: wait for this one's own)
            page.evaluate("() => { const n = document.getElementById('vault-notice'); if (n) n.textContent = ''; }")
            page.click('[data-give="%d"]' % device_id)
            asked = page.inner_text('[data-checking="%d"]' % device_id)
            page.click('[data-matches="%d"]' % device_id)
            notice("was handed the key")
            return asked

        text = page.inner_text("#vault")
        check("1 Kindle is waiting for its key" in text and page.inner_text("#vault-padlock").strip() == "Unlocked"
              and not vault_of(mine["token"])["key"],
              "started: the padlock shows Unlocked, and the Kindle that had sent a public key waits: no key is handed without asking")
        padlock()
        fp = page.inner_text('#vault-pop [data-kindle="%d"]' % mine["device"]["id"]).split("waiting · ")[-1].strip()
        asked = give_key(mine["device"]["id"])
        check(fp in asked and "This device's key" in asked and vault_of(mine["token"])["key"],
              "Give it the key…: the padlock asks whether the Kindle shows that key name, and hands it only after It says …")
        page.keyboard.press("Escape")
        go(me, "books")
        check(page.locator("[data-view]:visible").count() == 1 and page.url.endswith("/users/%d?s=books" % me)
              and [c.inner_text().strip() for c in page.locator('[data-view="%d"] nav.side a' % me).all()]
              == ["Kindles", "Books", "Notes", "Photos", "Recipes", "House", "Calendar", "Music", "Podcasts", "AI", "Daily paper", "Account"],
              "a person's page, moved to within the page: their Kindles, sign-ins by category (as on the Kindle's own setup page), paper and account")
        page.go_back()
        page.locator('[data-panel="%d:kindles"]' % me).wait_for(state="visible")
        page.go_back()
        page.locator('[data-view="grid"]').wait_for(state="visible")
        check(page.inner_text("#vault-padlock").strip() == "Unlocked", "the browser's Back: the person's page, then the grid again, and the vault still open")
        page.go_forward()
        page.go_forward()
        page.locator('[data-panel="%d:books"]' % me).wait_for(state="visible")
        padlock()
        kindles = page.inner_text("#vault-pop")
        check("will · Kitchen Kindle" in kindles and "✓ " in kindles and "Maya · Maya's Kindle" in kindles and "no key yet" in kindles,
              "the padlock lists each Kindle and whether it has the key, with the key's short name")
        check("dot good" in page.locator('[data-view="%d"] .pill [data-key-device="%d"]' % (me, mine["device"]["id"])).get_attribute("class"),
              "…and the Kindle's dot on the page turns to has-the-key")
        page.keyboard.press("Escape")

        # Books: BookOrbit or Grimmory, one or the other
        panel = page.locator('[data-panel="%d:books"]' % me)
        kinds = [o.get_attribute("value") for o in panel.locator('[data-kind="books"] option').all()]
        check(kinds == ["bookorbit", "grimmory"] and panel.locator('form[data-service="bookorbit"]').count() == 1 and panel.locator('form[data-service="grimmory"]').count() == 0,
              "Books asks which kind of library, and shows that kind's form")
        orbit_needs = panel.locator('form[data-service="bookorbit"] [data-needs]')
        check(orbit_needs.count() == 1 and "Settings → You → API keys" in orbit_needs.inner_text() and "Read and write" in orbit_needs.inner_text()
              and "KOReader sync" in orbit_needs.inner_text() and "Request books" in orbit_needs.inner_text() and "View user activity" in orbit_needs.inner_text()
              and orbit_needs.is_visible(),
              "BookOrbit's form says what its API key needs: where to make it, read and write, KOReader sync, Request books, View user activity")
        panel.locator('[data-kind="books"]').select_option("grimmory")
        check(panel.locator('form[data-service="grimmory"] [name="username"]').count() == 1 and panel.locator('form[data-service="bookorbit"]').count() == 0
              and panel.locator("[data-needs]").count() == 0,
              "the other kind: its own form in its place (a user name and password: nothing to say about a key)")
        form = panel.locator('form[data-service="grimmory"]')
        form.locator('[name="server"]').fill("https://books.example.com")
        form.locator('[name="username"]').fill("will")
        form.locator('[name="password"]').fill("GRIMMORY-PASSWORD-1")
        form.get_by_text("Save", exact=True).click()
        notice("Books (Grimmory) saved for will")
        panel = page.locator('[data-panel="%d:books"]' % me)
        check(panel.locator('[data-item="grimmory"]').count() == 1 and panel.locator("form").count() == 0 and panel.locator("select").count() == 0
              and "One library at a time" in panel.inner_text()
              and "dot good" in page.locator('[data-dot="%d:books"]' % me).get_attribute("class")
              and "dot good" not in page.locator('[data-dot="%d:notes"]' % me).get_attribute("class"),
              "saved: the library is listed, the other kind isn't offered beside it, and Books is marked as kept")
        panel.locator('[data-item="grimmory"]').get_by_text("Remove", exact=True).click()
        panel.locator('[data-item="grimmory"]').wait_for(state="detached")
        check(hub.db.vault()["iterations"] == 600000 and hub.db.person_key(me) and hub.db.person_key(maya), "the hub holds the vault's settings and each person's sealed key")

        # a sign-in saved for me
        go(me, "photos")
        form = page.locator('form[data-person="%d"][data-service="immich"]' % me)
        needs = form.locator("[data-needs]").inner_text()
        check("API Keys → New API Key" in needs and "album.read, asset.read and asset.view" in needs and "user.read" in needs,
              "Immich's form says what its API key needs: album.read, asset.read and asset.view (user.read if you like)")
        form.locator('[name="server"]').fill("https://photos.example.com")
        form.locator('[name="key"]').fill(SECRET)
        check(form.locator('[name="key"]').get_attribute("type") == "password", "the secret is typed hidden")
        form.get_by_text("Save", exact=True).click()
        check("pick it up at their next check-in" in notice("Photos (Immich) saved for will"), "saved, and the page says the devices pick it up")
        check("photos.example.com" in page.inner_text('[data-view="%d"]' % me), "the list shows the service and its address")
        check(page.locator('[data-tile="%d:photos"]' % me).get_attribute("class") == "tile on"
              and page.locator('[data-dot="%d:photos"]' % me).get_attribute("class") == "dot good",
              "…and Photos is marked as kept, on the grid's tile and down the side")

        # the device's side opens exactly what was typed
        got = vault_of(mine["token"])
        check(got["key"] is not None and len(got["items"]) == 1 and got["items"][0]["rev"] >= 1, "the device gets its sealed key and one sealed sign-in")
        first_rev = got["items"][0]["rev"]
        opened = page.evaluate(DEVICE_JS, [private, public, got])
        check(opened == {"immich": {"v": 1, "service": "immich", "server": "https://photos.example.com", "key": SECRET}},
              "opened with the device's private key: the address and the key as typed " + json.dumps(opened)[:80])
        check(vault_of(hers["token"]) == {"person": maya, "device": hers["device"]["id"], "key": None, "items": []},
              "Maya's device gets nothing of mine (and has no key yet)")

        # nothing readable at the hub
        hub.db.run("PRAGMA wal_checkpoint(FULL)")
        stored = b""
        for folder, _dirs, names in os.walk(tmp.name):
            for name in names:
                with open(os.path.join(folder, name), "rb") as handle:
                    stored += handle.read()
        check(SECRET.encode() not in stored and PASSPHRASE.encode() not in stored and b"https://photos.example.com" not in stored,
              "the hub's database has neither the key, the passphrase nor the full address")
        check(SECRET not in "\n".join(log) and PASSPHRASE not in "\n".join(log), "…and neither has its log")

        # locked again; a wrong passphrase opens nothing
        padlock()
        page.click("#vault-lock")
        page.wait_for_selector("#vault-unlock")
        check("Vault locked" in page.inner_text("#vault-pop") and page.inner_text("#vault-padlock").strip() == "Locked" and SECRET not in page.content()
              and "Unlock the padlock" in page.inner_text('[data-panel="%d:photos"]' % me),
              "Lock: the padlock asks for the passphrase again, and the sign-ins are gone from the page")
        page.fill("#vault-pass", "not the passphrase at all")
        page.click("#vault-open")
        page.wait_for_selector("#vault-error", timeout=60000)
        check("isn't the passphrase" in page.inner_text("#vault-error"), "a wrong passphrase is refused")
        page.fill("#vault-pass", PASSPHRASE)
        page.click("#vault-open")
        page.wait_for_selector("#vault-padlock.open", timeout=60000)

        # changing it: the address is shown again, the secret never
        go(me, "photos")
        card = page.locator('[data-panel="%d:photos"]' % me)
        card.get_by_text("Change", exact=True).click()
        form = page.locator('form[data-person="%d"][data-service="immich"]' % me)
        form.wait_for()
        check(form.locator('[name="server"]').input_value() == "https://photos.example.com" and form.locator('[name="key"]').input_value() == "",
              "Change: the address is filled in, the key has to be typed again")
        form.locator('[name="key"]').fill(SECRET2)
        form.get_by_text("Save the change").click()
        notice("Photos (Immich) saved for will")
        got = vault_of(mine["token"])
        opened = page.evaluate(DEVICE_JS, [private, public, got])
        check(got["items"][0]["rev"] == first_rev + 1 and opened["immich"]["key"] == SECRET2, "changed: a higher number, and the device opens the new key")
        _s, seen = Client(port).api("/api/v1/checkin", {"battery": 50}, mine["token"])
        check(seen["vault"]["rev"] == first_rev + 1 and seen["vault"]["key"] is True and seen["vault"]["box"]["wrapped"] == got["key"]["wrapped"],
              "the device's next check-in says there's something newer, and carries its sealed copy of the key")

        # a device that joins (or sends its key) later
        private2, public2 = page.evaluate(NEW_KEY_JS)
        Client(port).api("/api/v1/checkin", {"pubkey": public2}, hers["token"])
        look_for_kindles()
        waiting = notice("1 Kindle is waiting for its key")
        padlock()
        page.click('[data-give="%d"]' % hers["device"]["id"])
        page.locator('[data-checking="%d"]' % hers["device"]["id"]).get_by_text("No: don't", exact=True).click()
        check(waiting and page.locator('[data-give="%d"]' % hers["device"]["id"]).count() == 1 and not vault_of(hers["token"])["key"],
              "a Kindle whose key name isn't the one on its screen: No: don't hands nothing")
        give_key(hers["device"]["id"])
        go(maya, "notes")
        padlock()
        check(page.locator('#vault-pop [data-kindle="%d"] .ok' % hers["device"]["id"]).count() == 1,
              "Look for new Kindles, then the key name checked: Maya's device, which has now sent a key, is handed hers")
        form = page.locator('form[data-person="%d"][data-service="memos"]' % maya)
        form.locator('[name="server"]').fill("memos.example.com")
        form.locator('[name="token"]').fill("MAYAS-MEMOS-TOKEN")
        form.get_by_text("Save", exact=True).click()
        notice("Notes (Memos) saved for Maya")
        opened = page.evaluate(DEVICE_JS, [private2, public2, vault_of(hers["token"])])
        check(opened == {"memos": {"v": 1, "service": "memos", "server": "memos.example.com", "token": "MAYAS-MEMOS-TOKEN"}}, "Maya's device opens Maya's sign-in")
        crossed = None
        try:
            crossed = page.evaluate(DEVICE_JS, [private, public, vault_of(hers["token"])])
        except Exception:
            pass
        check(crossed is None, "my device's private key can't open Maya's")

        # the real thing: GZreader's own code on the Kindle's side (gzreader_hubvault.lua, with luajit) opens what this browser sealed
        plugin = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "plugins", "gzreader.koplugin")
        side = os.path.join(os.path.dirname(os.path.abspath(__file__)), "kindle_side.lua")
        if shutil.which("luajit") and os.path.exists(os.path.join(plugin, "gzreader_hubvault.lua")):
            kpriv, kpub = subprocess.run(["luajit", side, plugin, "keypair"], capture_output=True, text=True, check=True).stdout.split()
            _s, kindle = Client(port).api("/api/v1/enrol", {"code": code_for(me), "name": "Real Kindle", "model": "Kindle 4", "version": "1", "pubkey": kpub})
            look_for_kindles()
            give_key(kindle["device"]["id"])
            dump = os.path.join(tmp.name, "kindle-vault.json")
            with open(dump, "w") as handle:
                json.dump(vault_of(kindle["token"]), handle)
            out = subprocess.run(["luajit", side, plugin, "open", kpriv, kpub, dump], capture_output=True, text=True)
            lines = [json.loads(line) for line in out.stdout.splitlines() if line.startswith("{")]
            check(out.returncode == 0 and lines == [{"v": 1, "service": "immich", "server": "https://photos.example.com", "key": SECRET2}],
                  "GZreader's own code opens what the browser sealed, with a key pair it made itself " + (out.stdout + out.stderr)[:200])
            os.remove(dump)
            wrong = subprocess.run(["luajit", side, plugin, "keypair"], capture_output=True, text=True, check=True).stdout.split()
            with open(dump, "w") as handle:
                json.dump(vault_of(kindle["token"]), handle)
            out = subprocess.run(["luajit", side, plugin, "open", wrong[0], wrong[1], dump], capture_output=True, text=True)
            check(out.returncode != 0 and "NO KEY" in out.stdout, "…and another key pair opens nothing")
            os.remove(dump)

            # the other way: the Kindle seals a sign-in of its own, sends it, and this page opens it
            own = os.path.join(tmp.name, "kindle-own.json")
            with open(dump, "w") as handle:
                json.dump(vault_of(kindle["token"]), handle)
            with open(own, "w") as handle:
                json.dump({"v": 1, "service": "mealie", "server": "https://recipes.example.com", "token": SECRET}, handle)
            out = subprocess.run(["luajit", side, plugin, "seal", kpriv, kpub, dump, "mealie", own], capture_output=True, text=True)
            os.remove(dump)
            os.remove(own)
            status, sent = Client(port).api("/api/v1/vault/item", {"service": "mealie", "label": "recipes.example.com", "sealed": out.stdout.strip()}, kindle["token"])
            check(out.returncode == 0 and status == 200 and sent.get("rev"), "the Kindle seals one of its own sign-ins and the hub takes it " + (out.stdout + out.stderr)[:120])
            look_for_kindles()
            go(me, "recipes")
            line = page.locator('[data-view="%d"] [data-item="mealie"]' % me)
            line.wait_for()
            check("recipes.example.com" in line.inner_text(), "the Credentials page lists the sign-in the Kindle sent")
            line.get_by_text("Change", exact=True).click()
            form = page.locator('form[data-person="%d"][data-service="mealie"]' % me)
            form.wait_for()
            check(form.locator('[name="server"]').input_value() == "https://recipes.example.com",
                  "…and opens it: what GZreader sealed on the Kindle, this browser reads")
            check(SECRET not in "\n".join(log), "…and the hub's log has nothing of it")
            # calendar links come from a device: listed under Calendar, removed here, never typed or shown
            with open(dump, "w") as handle:
                json.dump(vault_of(kindle["token"]), handle)
            with open(own, "w") as handle:
                json.dump({"v": 1, "service": "calendar_links", "links": [{"url": "https://cal.example.com/a.ics?key=CAL-KEY-9", "name": "Family"}]}, handle)
            out = subprocess.run(["luajit", side, plugin, "seal", kpriv, kpub, dump, "calendar_links", own], capture_output=True, text=True)
            os.remove(dump)
            os.remove(own)
            status, sent = Client(port).api("/api/v1/vault/item", {"service": "calendar_links", "label": "1 calendars", "sealed": out.stdout.strip()}, kindle["token"])
            look_for_kindles()
            go(me, "calendar")
            editor = page.locator('[data-view="%d"] [data-links="%d"]' % (me, me))
            editor.wait_for()
            rows = editor.locator("[data-link]")
            check(status == 200 and rows.count() == 1 and rows.nth(0).locator('[name="name"]').input_value() == "Family"
                  and rows.nth(0).locator('[name="url"]').input_value() == "https://cal.example.com/a.ics?key=CAL-KEY-9"
                  and page.locator('[data-view="%d"] form[data-service="caldav"]' % me).count() == 1,
                  "calendar links a Kindle sent are shown under Calendar once the vault is open: each one's name and address, to change")
            # rename it, change its address, add two more (one given twice), then remove one again
            rows.nth(0).locator('[name="name"]').fill("Home")
            rows.nth(0).locator('[name="url"]').fill("webcal://cal.example.com/b.ics?key=CAL-KEY-10")
            for name, address in (("School", "cal.example.com/school.ics"), ("Twice", "https://cal.example.com/school.ics"), ("Gone", "https://cal.example.com/gone.ics")):
                editor.get_by_text("Add a link", exact=True).click()
                last = editor.locator("[data-link]").last
                last.locator('[name="name"]').fill(name)
                last.locator('[name="url"]').fill(address)
            editor.locator("[data-link]").last.get_by_text("Remove", exact=True).click()
            editor.get_by_text("Save links", exact=True).click()
            said = notice("Calendar links saved for will")
            with open(dump, "w") as handle:
                json.dump(vault_of(kindle["token"]), handle)
            out = subprocess.run(["luajit", side, plugin, "open", kpriv, kpub, dump], capture_output=True, text=True)
            os.remove(dump)
            opened_links = [json.loads(line) for line in out.stdout.splitlines() if '"calendar_links"' in line]
            check("(2)" in said and opened_links == [{"v": 1, "service": "calendar_links", "links": [
                {"url": "https://cal.example.com/b.ics?key=CAL-KEY-10", "name": "Home"}, {"url": "https://cal.example.com/school.ics", "name": "School"}]}],
                  "renamed, its address changed, one added, one given twice and one removed: saved as the new list, which the Kindle's own code opens")
            raw = b""
            for fname in os.listdir(tmp.name):
                if fname.startswith("hub.sqlite3"):
                    with open(os.path.join(tmp.name, fname), "rb") as handle:
                        raw += handle.read()
            check(b"CAL-KEY-10" not in raw and b"cal.example.com" not in raw and "CAL-KEY" not in "\n".join(log) and b"2 calendars" in raw,
                  "the hub's own files and log have no link in them: only that there are 2")
            # an address that isn't one: nothing is saved
            editor = page.locator('[data-view="%d"] [data-links="%d"]' % (me, me))
            editor.wait_for()
            editor.get_by_text("Add a link", exact=True).click()
            editor.locator("[data-link]").last.locator('[name="url"]').fill("not a link")
            editor.get_by_text("Save links", exact=True).click()
            editor.locator(".err").get_by_text("Nothing was saved").wait_for()
            check(len([i for i in vault_of(kindle["token"])["items"] if i["service"] == "calendar_links"]) == 1, "an address that isn't a link: said so, nothing saved")
            # every one removed: the list is gone from the hub
            for _n in range(editor.locator("[data-link]").count()):
                editor.locator("[data-link]").first.get_by_text("Remove", exact=True).click()
            editor.get_by_text("Save links", exact=True).click()
            notice("Calendar links saved for will (0)")
            check(not [i for i in vault_of(kindle["token"])["items"] if i["service"] == "calendar_links"], "all removed and saved: the hub keeps no list")
            go(me, "recipes")

            look_for_kindles()
            page.locator('[data-view="%d"] [data-item="mealie"]' % me).get_by_text("Remove", exact=True).click()
            notice("Removed from the hub")
            page.locator('[data-view="%d"] [data-item="mealie"]' % me).wait_for(state="detached")

            # a new key for a person (a Kindle of theirs lost): everything sealed again, every Kindle handed it again
            before = vault_of(kindle["token"])
            go(me, "account")
            page.click('[data-rekey-start="%d"]' % me)
            page.click('[data-rekey-go="%d"]' % me)
            notice("has a new key")
            after = vault_of(kindle["token"])
            check(after["key"] is None and vault_of(mine["token"])["key"] is None and vault_of(hers["token"])["key"],
                  "a new key: every Kindle of that person loses its copy (another person's keeps theirs)")
            go(me, "photos")
            check("photos.example.com" in page.inner_text('[data-panel="%d:photos"]' % me), "…and the page still opens their sign-ins, under the new key")
            give_key(kindle["device"]["id"])
            fresh = vault_of(kindle["token"])
            with open(dump, "w") as handle:
                json.dump(fresh, handle)
            out = subprocess.run(["luajit", side, plugin, "open", kpriv, kpub, dump], capture_output=True, text=True)
            lines = [json.loads(line) for line in out.stdout.splitlines() if line.startswith("{")]
            check(out.returncode == 0 and {"v": 1, "service": "immich", "server": "https://photos.example.com", "key": SECRET2} in lines
                  and fresh["items"][0]["sealed"] != before["items"][0]["sealed"],
                  "handed the new key, the Kindle opens everything again: sealed anew " + (out.stdout + out.stderr)[:160])
            stale = dict(fresh, key=before["key"])  # (a copy of the old key, as a lost Kindle has it)
            with open(dump, "w") as handle:
                json.dump(stale, handle)
            out = subprocess.run(["luajit", side, plugin, "open", kpriv, kpub, dump], capture_output=True, text=True)
            check(not [line for line in out.stdout.splitlines() if line.startswith("{")], "…and the old key opens none of what's kept now")
            os.remove(dump)
            give_key(mine["device"]["id"])  # (and the other Kindle of theirs, checked the same way)
            page.keyboard.press("Escape")
        else:
            print("  (no luajit or no gzreader_hubvault.lua here: the browser-to-Kindle check was skipped)")

        # an AI key: no address, and the model may be left empty
        go(me, "ai")
        form = page.locator('form[data-person="%d"][data-service="ai_claude"]' % me)
        form.wait_for()
        check(form.locator('[name="server"]').count() == 0 and form.locator('[name="model"]').get_attribute("required") is None
              and form.locator('[name="key"]').get_attribute("required") is not None, "AI (Claude): a key, and a model that may be left empty; no address")
        form.locator('[name="key"]').fill("CLAUDE-KEY-0001")
        form.get_by_text("Save", exact=True).click()
        line = page.locator('[data-view="%d"] [data-item="ai_claude"]' % me)
        try:
            line.wait_for()
        except Exception:
            # (CI only so far: what the page showed instead; test values only, no real keys)
            print("  AI key not saved. Errors: %r" % problems[-5:])
            print("  notice: %r" % page.evaluate("() => (document.getElementById('vault-notice') || {}).textContent"))
            print("  form errors: %r" % form.locator(".err").all_inner_texts() if form.count() else "  (the form is gone)")
            print("  padlock open: %r, pop: %r" % (page.locator("#vault-padlock.open").count(), page.locator("#vault-pop").count()))
            raise
        opened = page.evaluate(DEVICE_JS, [private, public, vault_of(mine["token"])])
        check("Claude" in line.inner_text() and opened["ai_claude"] == {"v": 1, "service": "ai_claude", "key": "CLAUDE-KEY-0001", "model": ""},
              "saved under the name Claude, and the device opens the key")
        check("CLAUDE-KEY-0001" not in "\n".join(log), "…which the hub's log doesn't have")
        line.get_by_text("Remove", exact=True).click()
        line.wait_for(state="detached")

        # the household key: made when the vault opened, and sealed for each person as their vault item "house"; with it this
        # page opens the Wi-Fi networks every Kindle of the hub shares (gzreader_hubwifi.lua), and changes them
        houses = [[item for item in hub.db.vault_items(pid) if item["service"] == "house"] for pid in (me, maya)]
        check(all(len(h) == 1 and h[0]["label"] == "Household key" for h in houses), "opening the vault made the household key, sealed for each person")
        page.locator('a[data-go="grid"]:visible').click()
        card = page.locator("[data-vault-wifi] [data-wifi]")
        card.wait_for()
        check("None yet" in card.inner_text(), "the users page's Wi-Fi networks: none yet")
        card.locator('[name="name"]').fill("Example Home")
        card.locator('[name="psk"]').fill("WIFI-PASS-0001")
        card.locator("form[data-wifi-add] button").click()
        page.locator('[data-vault-wifi] [data-network="Example Home"]').wait_for()
        card = page.locator("[data-vault-wifi] [data-wifi]")
        card.locator('[name="name"]').fill("Example Guest")
        card.locator("form[data-wifi-add] button").click()
        page.locator('[data-vault-wifi] [data-network="Example Guest"]').wait_for()
        card = page.locator("[data-vault-wifi] [data-wifi]")
        card.locator('[name="name"]').fill("Short")
        card.locator('[name="psk"]').fill("1234")
        card.locator("form[data-wifi-add] button").click()
        check("8 to 63 characters" in card.locator(".err").inner_text() and page.locator('[data-vault-wifi] [data-network="Short"]').count() == 0,
              "a password too short isn't saved")
        row = hub.db.shared_item("wifi")
        check(row is not None and row["label"] == "2 networks" and "WIFI-PASS" not in row["sealed"] and "Example" not in row["sealed"],
              "the hub keeps the list sealed, and a count")
        shared = page.evaluate(HOUSE_JS, [private, public, vault_of(mine["token"])])
        check(shared == {"v": 1, "service": "wifi", "networks": [{"name": "Example Guest", "open": True}, {"name": "Example Home", "psk": "WIFI-PASS-0001"}]},
              "a Kindle opens the household key with its person's key, and the list with that: exactly what was typed")
        maya_house = vault_of(hers["token"])
        check(maya_house["key"] is None or maya_house.get("house"), "…and someone else's Kindle gets the household key too, once it's handed its own")
        page.locator('[data-vault-wifi] [data-network="Example Guest"]').get_by_text("Remove", exact=True).click()
        page.locator('[data-vault-wifi] [data-network="Example Guest"]').wait_for(state="detached")
        shared = page.evaluate(HOUSE_JS, [private, public, vault_of(mine["token"])])
        check([n["name"] for n in shared["networks"]] == ["Example Home"] and hub.db.shared_item("wifi")["label"] == "1 network",
              "taken off the list on the page: the Kindles' list has it no more")
        hub.db.run("PRAGMA wal_checkpoint(FULL)")
        raw = b""
        for name in os.listdir(tmp.name):
            if os.path.isfile(os.path.join(tmp.name, name)):
                with open(os.path.join(tmp.name, name), "rb") as handle:
                    raw += handle.read()
        check(len(raw) > 1000 and b"WIFI-PASS-0001" not in raw and b"Example Home" not in raw and b"Example Guest" not in raw,
              "the hub's database has neither a password nor a network's name")
        if shutil.which("luajit") and os.path.exists(os.path.join(plugin, "gzreader_hubwifi.lua")):
            # GZreader's own Kindle side opens the list this page sealed, and seals one of its own that this page opens
            script = os.path.join(tmp.name, "wifi_side.lua")
            with open(script, "w") as handle:
                handle.write(WIFI_LUA)
            lib = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools", "gzreader", "tests", "lib")
            dump = os.path.join(tmp.name, "kindle-wifi.json")
            with open(dump, "w") as handle:
                json.dump(vault_of(kindle["token"]), handle)
            out = subprocess.run(["luajit", script, plugin, lib, "open", kpriv, kpub, dump], capture_output=True, text=True)
            check(out.returncode == 0 and json.loads(out.stdout.strip() or "null") == [{"name": "Example Home", "psk": "WIFI-PASS-0001"}],
                  "GZreader's own code opens the list this page sealed " + (out.stdout + out.stderr)[:160])
            out = subprocess.run(["luajit", script, plugin, lib, "seal", kpriv, kpub, dump, "Example Attic"], capture_output=True, text=True)
            os.remove(dump)
            status, sent = Client(port).api("/api/v1/vault/item", {"service": "wifi", "sealed": out.stdout.strip(), "base": hub.db.shared_item("wifi")["rev"],
                                                                   "label": "1 network"}, kindle["token"])
            look_for_kindles()
            page.keyboard.press("Escape")
            page.locator('[data-vault-wifi] [data-network="Example Attic"]').wait_for()
            check(status == 200 and "password kept" in page.locator('[data-vault-wifi] [data-network="Example Attic"]').inner_text(),
                  "…and this page opens the list a Kindle sealed " + (out.stderr or "")[:120])

        # a person's own daily paper feeds: typed here, sealed here, and all the hub gets is the sealed list
        go(me, "paper")
        editor = page.locator('[data-feeds="%d"]' % me)
        editor.wait_for()
        check("None yet." in editor.inner_text(), "Daily paper feeds: none kept for me yet")
        feed = "https://news.example.com/feed.xml?key=FEED-KEY-7"
        editor.locator("textarea").fill("Local | Town Crier | %s\nexample.org/rss\nnot one\n%s" % (feed, feed))
        editor.get_by_text("Save feeds").click()
        said = notice("Feeds saved for will")
        check("(2 added)" in said and "2 lines not added" in said, "two feeds saved; the line that isn't an address and the one given twice are counted")
        blob = hub.db.paper_feeds(me)
        check(blob[1] == 2 and blob[2] == 1 and re.fullmatch(r"[0-9a-f]+", blob[0]) and "FEED-KEY-7" not in blob[0], "the hub holds a sealed list, and that there are 2")
        raw = b""
        for name in os.listdir(tmp.name):
            if name.startswith("hub.sqlite3"):
                with open(os.path.join(tmp.name, name), "rb") as handle:
                    raw += handle.read()
        check(len(raw) > 1000 and b"FEED-KEY-7" not in raw and b"news.example.com" not in raw and b"Town Crier" not in raw
              and "FEED-KEY-7" not in "\n".join(log) and "news.example.com" not in "\n".join(log),
              "nothing of a feed can be read in the hub's database files or its log: not the address, the site or the name")
        go(me, "books")
        check("Town Crier" not in page.inner_text('[data-panel="%d:books"]' % me),
              "the page shows them only in their own section")
        go(me, "paper")
        editor = page.locator('[data-feeds="%d"]' % me)
        editor.wait_for()
        text = editor.inner_text()
        check("Town Crier" in text and "news.example.com · Local" in text and "example.org · Your feeds" in text and "FEED-KEY-7" not in text,
              "opened: each feed by its name, site and section; the address isn't shown again")
        editor.locator('[data-feed="0"] input[type="checkbox"]').uncheck()
        editor.locator('[data-feed="1"]').get_by_text("Remove", exact=True).click()
        editor = page.locator('[data-feeds="%d"]' % me)
        editor.get_by_text("Save feeds").click()
        notice("Feeds saved for will")
        check(hub.db.paper_feeds(me)[1:] == (1, 2), "unticked and removed: saved as a new sealed list")
        if shutil.which("luajit") and os.path.exists(os.path.join(plugin, "gzreader_hubvault.lua")):
            # GZreader's own code, with the Kindle's key pair from above, opens the list this browser sealed
            dump = os.path.join(tmp.name, "kindle-vault.json")
            sealed_file = os.path.join(tmp.name, "kindle-feeds.hex")
            with open(dump, "w") as handle:
                json.dump(vault_of(kindle["token"]), handle)
            with open(sealed_file, "w") as handle:
                handle.write(hub.db.paper_feeds(me)[0])
            out = subprocess.run(["luajit", side, plugin, "feeds", kpriv, kpub, dump, sealed_file], capture_output=True, text=True)
            os.remove(dump)
            os.remove(sealed_file)
            opened_list = json.loads(out.stdout) if out.stdout.startswith("[") else None
            check(opened_list == [{"url": feed, "on": False, "name": "Town Crier", "topic": "Local"}],
                  "GZreader's own code opens the list the browser sealed " + (out.stdout + out.stderr)[:160])

        # House: Home Assistant's and Music Assistant's sign-ins side by side, each with what it's for (not one kind at a time)
        go(me, "house")
        panel = page.locator('[data-panel="%d:house"]' % me)
        parts = panel.locator(".kind")
        check(parts.count() == 2 and panel.locator('select').count() == 0
              and [parts.nth(i).get_attribute("data-service") for i in range(2)] == ["homeassistant", "musicassistant"]
              and parts.nth(0).locator("form").count() == 1 and parts.nth(1).locator("form").count() == 1,
              "House: Home Assistant and Music Assistant each with its own sign-in form, no Kind to choose between them")
        ma_text = parts.nth(1).inner_text()
        check("Speakers (Music Assistant)" in ma_text and "Bluetooth" in ma_text and "ToothSpin" in ma_text and "Not for the House tab" in ma_text,
              "House: Music Assistant says it's for a Bluetooth Kindle playing on a speaker (through ToothSpin), not the House tab")
        go(me, "music")
        check("Music Assistant" not in page.locator('[data-panel="%d:music"]' % me).inner_text(), "Music: Plex only, no Music Assistant")

        # Music: Plex's own sign-in, all in this browser (plex.tv and Plex's sign-in page are stood in for here)
        plex_seen = []

        def plex(route):
            req = route.request
            url = req.url
            plex_seen.append((req.method, url.split("?")[0], req.headers.get("x-plex-token")))
            cors = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET, POST",
                    "Content-Type": "application/json"}
            if req.method == "OPTIONS":
                return route.fulfill(status=204, headers=cors)
            if url.startswith("https://app.plex.tv/"):
                return route.fulfill(status=200, headers={"Content-Type": "text/html"}, body="<p>Plex sign-in (stood in for)</p>")
            if req.method == "POST" and "/api/v2/pins" in url:
                return route.fulfill(status=201, headers=cors, body=json.dumps({"id": 4242, "code": "pin-code-1"}))
            if "/api/v2/pins/4242" in url:
                done = sum(1 for m, u, _t in plex_seen if "/api/v2/pins/4242" in u) >= 2
                return route.fulfill(status=200, headers=cors, body=json.dumps({"id": 4242, "code": "pin-code-1", "authToken": "PLEX-TOKEN-77" if done else None}))
            if "/api/v2/user" in url:
                if req.headers.get("x-plex-token") != "PLEX-TOKEN-77":
                    return route.fulfill(status=401, headers=cors, body="{}")
                return route.fulfill(status=200, headers=cors, body=json.dumps({"username": "willplex"}))
            return route.fulfill(status=404, headers=cors, body="{}")

        page.context.route("https://plex.tv/**", plex)
        page.context.route("https://app.plex.tv/**", plex)
        go(me, "music")
        panel = page.locator('[data-panel="%d:music"]' % me)
        check(panel.locator('[data-plex="signin"]').count() == 1 and "Or paste a Plex token" in panel.inner_text(),
              "Music: Sign in with Plex, or paste a token")
        with page.expect_popup() as popup_info:
            panel.locator('[data-plex="signin"]').click()
        popup = popup_info.value
        said = notice("Music (Plex) saved for will")
        pin_asks = [u for m, u, _t in plex_seen if "/api/v2/pins" in u]
        check("signed in to Plex as willplex" in said and popup.is_closed() and len(pin_asks) >= 3
              and all(t is None for m, u, t in plex_seen if "/pins" in u),
              "Plex's sign-in opened in its own window; once Plex says yes the window closes and the account is saved, with its name")
        got = page.evaluate(DEVICE_JS, [private, public, vault_of(mine["token"])])
        raw = b""
        for fname in os.listdir(tmp.name):
            if fname.startswith("hub.sqlite3"):
                with open(os.path.join(tmp.name, fname), "rb") as handle:
                    raw += handle.read()
        check(got.get("plex") == {"v": 1, "service": "plex", "token": "PLEX-TOKEN-77", "username": "willplex"}
              and b"PLEX-TOKEN-77" not in raw and "PLEX-TOKEN-77" not in "\n".join(log)
              and not [u for m, u, t in plex_seen if "PLEX-TOKEN-77" in u],
              "the token is sealed in the browser: the device opens it; the hub's files and log, and every address asked, are without it")
        line = page.locator('[data-view="%d"] [data-item="plex"]' % me)
        check("willplex" in line.inner_text() and "dot good" in page.locator('[data-dot="%d:music"]' % me).get_attribute("class"),
              "listed under Music by the account's name")
        line.get_by_text("Remove", exact=True).click()
        line.wait_for(state="detached")
        # pasted instead
        panel = page.locator('[data-panel="%d:music"]' % me)
        panel.get_by_text("Or paste a Plex token").click()
        panel.locator('[name="token"]').fill("not a token!")
        panel.get_by_text("Save the token", exact=True).click()
        panel.get_by_text("That isn't a Plex token.").wait_for()
        panel.locator('[name="token"]').fill("PastedToken_123456")
        panel.get_by_text("Save the token", exact=True).click()
        notice("Music (Plex) saved for will")
        got = page.evaluate(DEVICE_JS, [private, public, vault_of(mine["token"])])
        check(got.get("plex") == {"v": 1, "service": "plex", "token": "PastedToken_123456"}, "a pasted token: checked for shape, sealed and saved")
        page.locator('[data-view="%d"] [data-item="plex"]' % me).get_by_text("Remove", exact=True).click()
        page.locator('[data-view="%d"] [data-item="plex"]' % me).wait_for(state="detached")
        page.context.unroute("https://plex.tv/**")
        page.context.unroute("https://app.plex.tv/**")

        # removing
        go(me, "photos")
        page.locator('[data-view="%d"] [data-item="immich"]' % me).get_by_text("Remove", exact=True).click()
        page.locator('[data-view="%d"] [data-item="immich"]' % me).wait_for(state="detached")
        check("stay connected" in notice("Removed from the hub") and vault_of(mine["token"])["items"] == [], "Remove takes the sign-in off the hub")

        # the hub's AI on: everyone's AI is connected through it, and the vault's script (unlocked or not) keeps it so
        s = hub.ai.settings()
        s["on"] = True
        hub.ai.save(s)
        hub.ai.set_key("sk-test-key-not-real")
        page.goto(base + "/users/%d?s=ai" % me)
        page.locator("#vault-padlock").wait_for()
        page.wait_for_function("document.querySelector('[data-unlock]') && !document.querySelector('[data-unlock]').hidden")  # (the script has drawn)
        check(page.locator('[data-dot="%d:ai"]' % me).get_attribute("class") == "dot good" and page.locator('[data-dot="%d:notes"]' % me).get_attribute("class") == "dot"
              and page.locator('[data-tile="%d:ai"]' % me).get_attribute("class") == "tile on hub"
              and "Connected through the hub's AI" in page.locator('[data-panel="%d:ai"]' % me).inner_text(),
              "the hub's AI on: AI connected on the person's page (its dot, its tile, its section), after the vault's script drew the marks")
        hub.ai.set_key("")

        check(problems == [], "no script errors or blocked requests " + "; ".join(problems)[:200])
        # Linking single sign-on, in a real browser: the pages' Content-Security-Policy only lets a form go
        # to the hub itself, so the trip to the provider can't be a form's redirect (it was once: nothing happened).
        provider = Provider()
        tmp2 = tempfile.TemporaryDirectory()
        hub2, server2, _log2 = start_hub(tmp2.name, HUB_BASE_URL="http://127.0.0.1:0", HUB_OIDC_ISSUER=provider.issuer, HUB_OIDC_CLIENT_ID="hub",
                                         HUB_OIDC_CLIENT_SECRET="hub-secret", HUB_OIDC_NAME="Authentik", HUB_OIDC_INSECURE="1")
        port2 = server2.server_address[1]
        hub2.config.base_url = "http://127.0.0.1:%d" % port2
        blocked = []
        context2 = browser.new_context()
        page2 = context2.new_page()
        page2.on("console", lambda msg: blocked.append(msg.text) if "Content Security Policy" in msg.text or "form-action" in msg.text else None)
        page2.goto("http://127.0.0.1:%d/setup" % port2)
        page2.fill('[name="username"]', "will")
        page2.fill('[name="password"]', "a long password")
        page2.fill('[name="password2"]', "a long password")
        page2.click("button")
        if page2.locator('[name="password"]').count():
            page2.fill('[name="username"]', "will")
            page2.fill('[name="password"]', "a long password")
            page2.click("form:not([action$=\"/logout\"]) button")
        page2.goto("http://127.0.0.1:%d/users/%d?s=account" % (port2, hub2.db.user_by_name("will")["id"]))  # (Link is on your own Account)
        page2.locator("#link-oidc button").click()
        page2.locator("#link-go").wait_for()
        check("Authentik" in page2.inner_text("main") and page2.url.endswith("/account/link-oidc"), "Link: the hub answers with a page of its own, with the way on to the provider")
        page2.locator("#link-go").click()
        page2.wait_for_url("**/oidc/callback**")
        check("Single sign-on now signs in to this account (will)." in page2.inner_text("main") and not blocked,
              "…and the link goes through in a browser: to the provider and back, nothing refused by the pages' policy " + " | ".join(blocked)[:200])
        check(hub2.db.user_by_name("will")["oidc_sub"] == "sub-will", "the account has the provider's sign-in")
        context2.close()
        server2.shutdown()
        server2.server_close()
        hub2.db.close()
        provider.close()
        tmp2.cleanup()

        browser.close()

    server.shutdown()
    server.server_close()
    hub.db.close()
    tmp.cleanup()
    print("%d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
