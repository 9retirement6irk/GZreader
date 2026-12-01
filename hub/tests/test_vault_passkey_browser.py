#!/usr/bin/env python3
"""Passkeys that unlock the hub's vault, in a real browser (Chromium through Playwright, with its virtual authenticator).

The vault is started the way an older hub's script started it (the passphrase's
key derived straight to AES), so this also shows a vault from before still
opens. Then: a passkey is added (its PRF seals the passphrase's key), the vault
is locked and opened with the passkey alone, a waiting Kindle is handed its key
(so the people's keys opened too), and the refusals: the same passkey twice, a
sealed key that was changed, a passkey device without PRF, and a removed one.

WebAuthn won't take an IP address as the site, so the page is at localhost.

    python3 hub/tests/test_vault_passkey_browser.py      (needs: pip install playwright; playwright install chromium)
"""
import json
import os
import re
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("vault passkey browser test: skipped (Playwright isn't installed)")
    sys.exit(0)

from test_hub import Client, start_hub  # noqa: E402

PASSPHRASE = "correct horse battery staple"
passed = failed = 0


def check(ok, what):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL " + what)


# The vault started as the script did before passkeys: PBKDF2 straight to an AES key, the proof sealed under it.
OLD_START_JS = """
async ([passphrase]) => {
  const hex = (b) => Array.from(new Uint8Array(b)).map((x) => x.toString(16).padStart(2, "0")).join("");
  const enc = new TextEncoder();
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const material = await crypto.subtle.importKey("raw", enc.encode(passphrase), "PBKDF2", false, ["deriveKey"]);
  const key = await crypto.subtle.deriveKey({ name: "PBKDF2", hash: "SHA-256", salt, iterations: 100000 },
    material, { name: "AES-GCM", length: 256 }, false, ["encrypt"]);
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData: enc.encode("gzhub:check") }, key, enc.encode("gzhub-vault"));
  return { salt: hex(salt), iterations: 100000, proof: hex(nonce) + hex(sealed) };
}
"""

NEW_KEY_JS = """
async () => {
  const hex = (b) => Array.from(new Uint8Array(b)).map((x) => x.toString(16).padStart(2, "0")).join("");
  const pair = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]);
  return hex(await crypto.subtle.exportKey("raw", pair.publicKey));
}
"""


SHOTS = os.environ.get("GZ_SHOTS")  # (a folder: the padlock's panel is photographed there)


def shot(page, name):
    if SHOTS:
        page.locator("#vault-pop").screenshot(path=os.path.join(SHOTS, name + ".png"))


def main():
    tmp = tempfile.TemporaryDirectory()
    hub, server, _log = start_hub(tmp.name)
    port = server.server_address[1]
    base = "http://localhost:%d" % port
    web = Client(port)
    web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
    me = hub.db.user_by_name("will")["id"]

    with sync_playwright() as play:
        browser = play.chromium.launch()
        context = browser.new_context()
        context.add_cookies([{"name": "gzhub_session", "value": web.cookie, "url": base}])
        page = context.new_page()
        problems = []
        page.on("pageerror", lambda err: problems.append(str(err)))
        cdp = context.new_cdp_session(page)
        cdp.send("WebAuthn.enable")
        options = {"protocol": "ctap2", "transport": "internal", "hasResidentKey": True, "hasUserVerification": True,
                   "isUserVerified": True, "hasPrf": True, "automaticPresenceSimulation": True}
        phone = cdp.send("WebAuthn.addVirtualAuthenticator", {"options": options})["authenticatorId"]

        def notice(words):
            page.wait_for_function("(w) => { const n = document.getElementById('vault-notice'); return !!n && n.textContent.includes(w); }",
                                   arg=words, timeout=60000)
            return page.inner_text("#vault-notice")

        def padlock():
            if not page.locator("#vault-pop").count():
                page.click("#vault-padlock")
            page.wait_for_selector("#vault-pop")

        def lock():
            padlock()
            page.click("#vault-lock")
            page.wait_for_selector("#vault-padlock:not(.open)")

        # a vault started by an older hub's script, and a Kindle of mine waiting for its key
        page.goto(base + "/login")
        start = page.evaluate(OLD_START_JS, [PASSPHRASE])
        _s, text, _h = web.request("POST", "/credentials/start", body=start, headers={"Content-Type": "application/json", "X-CSRF-Token": web.csrf()})
        _s, text, _h = web.post("/devices/add", {"csrf": web.csrf(), "person": str(me)})
        code = re.search(r'class="code">([A-Z0-9-]+)<', text).group(1)
        _s, kindle = Client(port).api("/api/v1/enrol", {"code": code, "name": "Kitchen Kindle", "model": "Kindle Keyboard", "version": "1",
                                                        "pubkey": page.evaluate(NEW_KEY_JS)})

        page.goto(base + "/")
        padlock()
        check(page.locator("#vault-passkey").count() == 0, "no passkeys yet: the padlock asks only for the passphrase")
        page.fill("#vault-pass", PASSPHRASE)
        page.click("#vault-open")
        page.wait_for_selector("#vault-padlock.open", timeout=60000)
        check(True, "a vault started by the older script opens with its passphrase (the key is the same)")

        # adding a passkey
        padlock()
        shot(page, "passkeys-1-none")
        panel = page.inner_text("#vault-passkeys")
        check("Your passkeys" in panel and "Keep the passphrase too" in panel and page.locator("#vault-passkey-add").count() == 1,
              "unlocked: Your passkeys, with Add a passkey, and keep the passphrase too")
        page.fill("#vault-passkey-name", "Will's phone")
        page.click("#vault-passkey-add")
        notice("“Will's phone” unlocks the vault now.")
        [kept] = hub.db.vault_passkeys(me)
        check(kept["name"] == "Will's phone" and len(kept["sealed"]) == 120 and len(kept["salt"]) == 64,
              "the hub keeps the passkey's id, its salt and the passphrase's key sealed (32 bytes, nonce and tag)")
        dump = "\n".join(hub.db.conn.iterdump())
        check(PASSPHRASE not in dump, "…and nothing of the passphrase")
        padlock()
        shot(page, "passkeys-2-added")
        check("Will's phone" in page.inner_text("#vault-passkeys") and "added" in page.inner_text("#vault-passkeys")
              and page.get_attribute('[data-passkey-remove="%d"]' % kept["id"], "aria-label") == "Remove Will's phone",
              "the padlock lists it, with when it was added, and Remove (named for it)")
        # the same passkey again: the browser is told it's one already
        page.fill("#vault-passkey-name", "again")
        page.click("#vault-passkey-add")
        notice("already unlocks the vault")
        check(len(hub.db.vault_passkeys(me)) == 1, "the same passkey twice: refused (it already unlocks the vault)")

        # locked, then opened with the passkey alone
        lock()
        padlock()
        shot(page, "passkeys-3-locked")
        check(page.locator("#vault-passkey").count() == 1 and "Or the passphrase" in page.inner_text("#vault-pop"),
              "locked: Unlock with a passkey, or the passphrase")
        page.click("#vault-passkey")
        page.wait_for_selector("#vault-padlock.open", timeout=60000)
        for _i in range(50):  # (the page tells the hub it was used without waiting for the answer)
            if hub.db.vault_passkeys(me)[0]["used"] is not None:
                break
            page.wait_for_timeout(100)
        check(hub.db.vault_passkeys(me)[0]["used"] is not None, "the passkey opens the vault; when it was used is kept")
        # the people's keys opened too: the waiting Kindle can be handed its key
        padlock()
        page.click('[data-give="%d"]' % kindle["device"]["id"])
        page.click('[data-matches="%d"]' % kindle["device"]["id"])
        notice("was handed the key")
        _s, vault, _h = Client(port).request("GET", "/api/v1/vault", headers={"Authorization": "Bearer " + kindle["token"]})
        check(json.loads(vault)["key"], "…and with it a Kindle is handed its key (the people's keys open under it)")

        # the sealed key changed at the hub: the passkey opens nothing
        lock()
        hub.db.run("UPDATE vault_passkeys SET sealed = ?", ("00" * 60,))
        page.reload()
        padlock()
        page.click("#vault-passkey")
        page.wait_for_selector("#vault-error")
        check("doesn't open this vault" in page.inner_text("#vault-error") and page.inner_text("#vault-padlock").strip() == "Locked",
              "a sealed key that was changed: the vault stays locked, and says to use the passphrase")
        hub.db.run("UPDATE vault_passkeys SET sealed = ?", (kept["sealed"],))

        # a passkey device without PRF: it can't be added
        page.fill("#vault-pass", PASSPHRASE)
        page.click("#vault-open")
        page.wait_for_selector("#vault-padlock.open", timeout=60000)
        cdp.send("WebAuthn.removeVirtualAuthenticator", {"authenticatorId": phone})
        old_key = cdp.send("WebAuthn.addVirtualAuthenticator", {"options": dict(options, hasPrf=False)})["authenticatorId"]
        padlock()
        page.fill("#vault-passkey-name", "Old key")
        page.click("#vault-passkey-add")
        text = notice("No passkey was added")
        check("no PRF" in text and len(hub.db.vault_passkeys(me)) == 1, "a passkey device without PRF: not added, and it says why")
        cdp.send("WebAuthn.removeVirtualAuthenticator", {"authenticatorId": old_key})

        # removed: the padlock no longer offers it
        padlock()
        page.click('[data-passkey-remove="%d"]' % kept["id"])
        notice("no longer unlocks the vault")
        lock()
        padlock()
        check(hub.db.vault_passkeys(me) == [] and page.locator("#vault-passkey").count() == 0, "removed: gone from the hub and the padlock")
        check(not problems, "no errors on the page: %r" % problems)

        # over plain http at an address that isn't this computer, passkeys can't work: the padlock says so
        insecure = browser.new_context()
        insecure.add_cookies([{"name": "gzhub_session", "value": web.cookie, "url": base}])
        p2 = insecure.new_page()
        p2.add_init_script("Object.defineProperty(window, 'isSecureContext', { get: () => false });")
        p2.goto(base + "/")
        p2.click("#vault-padlock")
        p2.fill("#vault-pass", PASSPHRASE)
        p2.click("#vault-open")
        p2.wait_for_selector("#vault-padlock.open", timeout=60000)
        p2.click("#vault-padlock")
        check("https://" in p2.inner_text("#vault-passkey-https") and p2.locator("#vault-passkey-add").count() == 0,
              "not a secure page (plain http): Passkeys need the hub's address to start with https://")
        insecure.close()
        browser.close()

    server.shutdown()
    server.server_close()
    hub.db.close()
    tmp.cleanup()
    print("%d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
