/* GZreader hub: the vault, on a manager's Users page (the padlock, and each person's sign-ins).

   Everything secret happens here, in the manager's browser, with WebCrypto:

   - the vault passphrase becomes a key (PBKDF2-HMAC-SHA-256);
   - a manager's passkey can stand in for the passphrase: what the passkey's
     PRF gives (WebAuthn's prf extension, worked out on the passkey's own
     device from a salt) becomes a key (HKDF-SHA-256), and the passphrase's
     key is sealed under it. The hub keeps the passkey's id, the salt and
     that sealed key, and opens none of it;
   - each person has a random 256-bit vault key, sealed under that key;
   - a person's sign-ins are sealed under their vault key;
   - their vault key is sealed for each of their devices' public keys
     (ECDH P-256 with a one-time key, HKDF-SHA-256).

   "Sealed" is AES-256-GCM, written as hex(nonce 12 | ciphertext | tag 16),
   with a label as additional data so a blob can't be put in another's
   place. The hub gets only sealed blobs. gzreader_hubvault.lua on the
   device opens the same formats. No markup is ever built from data: the
   page is made with createElement and textContent. */
(function () {
  "use strict";

  var root = document.getElementById("vault");
  if (!root) { return; }
  var PREFIX = root.dataset.prefix || "";
  var CSRF = root.dataset.csrf || "";
  var ITERATIONS = 600000;
  var PROOF = "gzhub-vault";
  var subtle = window.crypto && window.crypto.subtle;
  var encoder = new TextEncoder();
  var decoder = new TextDecoder();

  // What each service's sign-in is made of. `secret` fields are typed hidden
  // and never shown again. The device connects with exactly these names.
  var SERVICES = {
    grimmory: { name: "Books (Grimmory)", fields: [["server", "Address"], ["username", "User name"], ["password", "Password", true]] },
    // (`needs`: where the key is made, and what to give it: shown above the form. Keep in step with the wiki's
    // BookOrbit and Sleep-screen pages and the Kindle's own setup page.)
    bookorbit: { name: "Books (BookOrbit)", fields: [["server", "Address"], ["api_key", "API key", true]],
      needs: { where: "In BookOrbit: Settings → You → API keys → Create API key.", rows: [
        ["Access", "Read and write"],
        ["Libraries", "All my libraries"],
        ["Administrator access", "off"],
        ["Extra permissions", "KOReader sync (to sign in with the key alone), Request books (for requests), View user activity (for friends' reading). Leave the rest off."],
        ["Expires after", "your choice (Never: nothing to redo)"]] } },
    memos: { name: "Notes (Memos)", fields: [["server", "Address"], ["token", "Access token", true]] },
    immich: { name: "Photos (Immich)", fields: [["server", "Address"], ["key", "API key", true]],
      needs: { where: "In Immich: your picture (top right) → Account Settings → API Keys → New API Key.", rows: [
        ["Permissions", "album.read, asset.read and asset.view (or all permissions)"],
        ["Also, if you like", "user.read: the Kindle shows whose key it is"]] } },
    mealie: { name: "Recipes (Mealie)", fields: [["server", "Address"], ["token", "API token", true]] },
    homeassistant: { name: "House (Home Assistant)", fields: [["server", "Address"], ["token", "Long-lived access token", true]] },
    caldav: { name: "Calendar (CalDAV)", fields: [["server", "Address"], ["username", "User name"], ["password", "Password or app password", true]] },
    // (a field's fourth value: it may be left empty)
    ai_claude: { name: "AI (Claude)", label: "Claude", fields: [["key", "API key", true], ["model", "Model (empty: GZreader's own choice)", false, true]] },
    // (a list: calendars' secret addresses, each with a name. It has an editor of its own, linksEditor.)
    calendar_links: { name: "Calendar links", list: true, fields: [] },
    // (Plex's own sign-in in a window of Plex's, plexForm; or a token pasted)
    plex: { name: "Music (Plex)", fields: [["token", "Plex token", true]] },
    // (Music Assistant, under House: a Kindle that plays over Bluetooth through ToothSpin chooses one of its speakers;
    // it isn't a music library: the Music tab's music comes from Plex)
    musicassistant: { name: "Speakers (Music Assistant)", fields: [["server", "Address"], ["token", "Long-lived token", true]],
      what: "Not for the House tab's own switches, and not a music library: with it, a Kindle that plays over Bluetooth (music, an audiobook, read aloud) "
        + "can send that sound to one of Music Assistant's speakers, from the quick panel's Output tile. It needs ToothSpin, with the Kindle's Bluetooth connected to it.",
      needs: { where: "In Music Assistant: Settings → your profile → Long-lived access tokens → create one.", rows: [
        ["Address", "the one you open Music Assistant with, e.g. homeassistant.local:8095"],
        ["Also needed", "ToothSpin, with the Kindle's Bluetooth connected to it: the Kindle then shows in Music Assistant as an input"]] } },
    // (PinePods: the Podcasts tab; an API key of the person's, made in PinePods)
    pinepods: { name: "Podcasts (PinePods)", fields: [["server", "Address"], ["key", "API key", true]],
      needs: { where: "In PinePods: Settings → API keys → create one (it's shown once).", rows: [
        ["Address", "the one you open PinePods with, e.g. pinepods.example.com"]] } },
    ai_openai: { name: "AI (OpenAI-compatible service)", fields: [["server", "Address (https://api.openai.com/v1, or your own)"], ["key", "API key", true], ["model", "Model"]] }
  };

  var state = null;        // what the hub holds (GET /credentials/data)
  var passKey = null;      // the passphrase's key (a CryptoKey that can't be exported)
  var passRaw = null;      // …and its bytes, while the vault is open (to seal for a new passkey)
  var personKeys = {};     // person id -> their vault key (raw bytes), while this page is open
  var notice = "";

  // ---------------------------------------------------------------- bytes
  function hex(bytes) {
    var out = "";
    var view = new Uint8Array(bytes);
    for (var i = 0; i < view.length; i++) { out += (view[i] < 16 ? "0" : "") + view[i].toString(16); }
    return out;
  }
  function unhex(text) {
    var out = new Uint8Array(text.length / 2);
    for (var i = 0; i < out.length; i++) { out[i] = parseInt(text.substr(i * 2, 2), 16); }
    return out;
  }
  function random(n) { return window.crypto.getRandomValues(new Uint8Array(n)); }
  function concat() {
    var total = 0, i;
    for (i = 0; i < arguments.length; i++) { total += arguments[i].length; }
    var out = new Uint8Array(total), at = 0;
    for (i = 0; i < arguments.length; i++) { out.set(arguments[i], at); at += arguments[i].length; }
    return out;
  }

  // ---------------------------------------------------------------- sealing
  function aesKey(raw) { return subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]); }

  async function seal(key, plain, label) {
    var nonce = random(12);
    var sealed = await subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData: encoder.encode(label) }, key, plain);
    return hex(nonce) + hex(sealed);
  }

  async function unseal(key, sealedHex, label) {
    try {
      var raw = unhex(sealedHex);
      var plain = await subtle.decrypt({ name: "AES-GCM", iv: raw.slice(0, 12), additionalData: encoder.encode(label) }, key, raw.slice(12));
      return new Uint8Array(plain);
    } catch (err) {
      return null;
    }
  }

  // The passphrase's key, as bytes (the same 256 bits as an AES key derived from it straight away).
  async function rawFromPassphrase(passphrase, saltHex, iterations) {
    var material = await subtle.importKey("raw", encoder.encode(passphrase), "PBKDF2", false, ["deriveBits"]);
    return new Uint8Array(await subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt: unhex(saltHex), iterations: iterations }, material, 256));
  }

  // ---------------------------------------------------------------- passkeys
  function b64url(bytes) {
    var view = new Uint8Array(bytes), text = "";
    for (var i = 0; i < view.length; i++) { text += String.fromCharCode(view[i]); }
    return btoa(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  }
  function unb64url(text) {
    var plain = atob(text.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((text.length + 3) % 4));
    var out = new Uint8Array(plain.length);
    for (var i = 0; i < plain.length; i++) { out[i] = plain.charCodeAt(i); }
    return out;
  }
  // (WebAuthn needs the hub at https://, or at localhost)
  function passkeysHere() { return !!(window.PublicKeyCredential && navigator.credentials && window.isSecureContext); }

  async function keyFromPrf(output) {
    var material = await subtle.importKey("raw", new Uint8Array(output), "HKDF", false, ["deriveKey"]);
    return subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(32), info: encoder.encode("gzhub-vault-passkey-v1") },
      material, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
  }
  function prfOf(credential) {
    var results = credential && credential.getClientExtensionResults ? credential.getClientExtensionResults() : {};
    return results.prf || null;
  }
  var NO_PRF = "this passkey's device can't unlock things with it (it has no PRF). Try another passkey, such as your phone's";

  // A new passkey for this manager: asked of the browser, then its PRF (from a fresh salt) seals the passphrase's key.
  async function addPasskey(name) {
    var salt = random(32);
    var made;
    try {
      made = await navigator.credentials.create({ publicKey: {
        rp: { name: "GZreader hub" },
        user: { id: encoder.encode("gzhub:" + state.me.id), name: state.me.name, displayName: state.me.name + " (GZreader hub's vault)" },
        challenge: random(32),
        pubKeyCredParams: [{ type: "public-key", alg: -7 }, { type: "public-key", alg: -257 }],
        authenticatorSelection: { residentKey: "preferred", userVerification: "required" },
        excludeCredentials: state.passkeys.map(function (p) { return { type: "public-key", id: unb64url(p.credential) }; }),
        extensions: { prf: { eval: { first: salt } } } } });
    } catch (err) {
      if (err && err.name === "InvalidStateError") { throw new Error("that passkey already unlocks the vault"); }
      if (err && err.name === "NotAllowedError") { throw new Error("no passkey was made"); }
      throw err;
    }
    var prf = prfOf(made);
    if (!prf || prf.enabled === false) { throw new Error(NO_PRF); }
    var output = prf.results && prf.results.first;
    if (!output) {
      // (most passkeys give the PRF only when used, not when made: used once now)
      var used = await navigator.credentials.get({ publicKey: { challenge: random(32), userVerification: "required",
        allowCredentials: [{ type: "public-key", id: made.rawId }], extensions: { prf: { eval: { first: salt } } } } });
      prf = prfOf(used);
      output = prf && prf.results && prf.results.first;
    }
    if (!output) { throw new Error(NO_PRF); }
    var id = b64url(made.rawId);
    var sealed = await seal(await keyFromPrf(output), passRaw, "gzhub:passkey:" + id);
    await call("/credentials/passkey", { credential: id, salt: hex(salt), sealed: sealed, name: name });
    await refresh();
  }

  // Unlocking with one of this manager's passkeys. Returns true when it opened the vault.
  async function unlockWithPasskey() {
    var salts = {};
    state.passkeys.forEach(function (p) { salts[p.credential] = { first: unhex(p.salt) }; });
    var got = await navigator.credentials.get({ publicKey: { challenge: random(32), userVerification: "required",
      allowCredentials: state.passkeys.map(function (p) { return { type: "public-key", id: unb64url(p.credential) }; }),
      extensions: { prf: { evalByCredential: salts } } } });
    var id = b64url(got.rawId);
    var entry = state.passkeys.filter(function (p) { return p.credential === id; })[0];
    var prf = prfOf(got);
    var output = prf && prf.results && prf.results.first;
    if (!entry) { return false; }
    if (!output) { throw new Error(NO_PRF); }
    var raw = await unseal(await keyFromPrf(output), entry.sealed, "gzhub:passkey:" + id);
    if (!raw || !await opens(raw)) { return false; }
    await settle();
    call("/credentials/passkey/used", { id: entry.id }).catch(function () {});
    return true;
  }

  // The passphrase's key, if it's the vault's (its proof opens): kept for as long as the vault is open.
  async function opens(raw) {
    var key = await aesKey(raw);
    var proof = await unseal(key, state.vault.proof, "gzhub:check");
    if (!proof || decoder.decode(proof) !== PROOF) { return false; }
    passKey = key;
    passRaw = raw;
    return true;
  }

  // A person's vault key, sealed so only the device with this public key opens it.
  async function sealForDevice(vaultKey, pubkeyHex, deviceId) {
    var curve = { name: "ECDH", namedCurve: "P-256" };
    var once = await subtle.generateKey(curve, true, ["deriveBits"]);
    var epk = new Uint8Array(await subtle.exportKey("raw", once.publicKey));
    var theirs = await subtle.importKey("raw", unhex(pubkeyHex), curve, false, []);
    var shared = await subtle.deriveBits({ name: "ECDH", public: theirs }, once.privateKey, 256);
    var material = await subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
    var info = concat(encoder.encode("gzhub-vault-wrap-v1"), epk, unhex(pubkeyHex));
    var key = await subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(32), info: info },
      material, { name: "AES-GCM", length: 256 }, false, ["encrypt"]);
    return { epk: hex(epk), wrapped: await seal(key, vaultKey, "gzhub:device:" + deviceId) };
  }

  // ---------------------------------------------------------------- the hub
  async function call(path, body) {
    var options = { credentials: "same-origin", headers: { "X-CSRF-Token": CSRF } };
    if (body) {
      options.method = "POST";
      options.headers["Content-Type"] = "application/json";
      options.body = JSON.stringify(body);
    }
    var answer = await fetch(PREFIX + path, options);
    var data = {};
    try { data = await answer.json(); } catch (err) { data = {}; }
    if (!answer.ok) { throw new Error(data.error || ("the hub answered " + answer.status)); }
    return data;
  }

  async function refresh() { state = await call("/credentials/data"); }

  // ---------------------------------------------------------------- unlocking
  async function unlock(passphrase) {
    if (state.vault) {
      if (!await opens(await rawFromPassphrase(passphrase, state.vault.salt, state.vault.iterations))) { return false; }
    } else {
      var salt = hex(random(16));
      passRaw = await rawFromPassphrase(passphrase, salt, ITERATIONS);
      passKey = await aesKey(passRaw);
      await call("/credentials/start", { salt: salt, iterations: ITERATIONS, proof: await seal(passKey, encoder.encode(PROOF), "gzhub:check") });
      await refresh();
    }
    await settle();
    return true;
  }

  // Every person has a vault key, and every device of theirs that has sent a
  // public key holds a sealed copy. Returns how many devices were handed one.
  async function settle() {
    var waiting = 0;
    for (var p = 0; p < state.people.length; p++) {
      var person = state.people[p];
      var label = "gzhub:person:" + person.id;
      var raw = personKeys[person.id];
      if (!raw && person.wrapped) { raw = await unseal(passKey, person.wrapped, label); }
      if (!raw && !person.wrapped) {
        raw = random(32);
        await call("/credentials/person-key", { person: person.id, wrapped: await seal(passKey, raw, label) });
      }
      if (!raw) { continue; } // (sealed under another passphrase: left alone)
      personKeys[person.id] = raw;
      // (a Kindle waiting for the key isn't handed it here: only when a manager has checked its key name, below)
      person.devices.forEach(function (device) { if (device.pubkey && !device.has_key) { waiting++; } });
    }
    if (waiting) {
      notice = waiting === 1 ? "1 Kindle is waiting for its key: open the padlock and check its key name."
        : waiting + " Kindles are waiting for their key: open the padlock and check their key names.";
    }
    await spreadHouse();
    return waiting;
  }

  // The household key: what every Kindle of the hub opens the Wi-Fi networks they share with (gzreader_hubwifi.lua).
  // Made here once, and sealed for each person under their own key, as their vault item "house": each of their Kindles
  // opens it with the key it was handed. Anyone without it (new, or given a new key) gets it the next time the vault
  // opens here.
  var houseRaw = null; // (its bytes, while the vault is open)
  var WIFI_LABEL = "gzhub:shared:wifi", WIFI_MAX = 30;
  async function spreadHouse() {
    var found = null, missing = [];
    for (var p = 0; p < state.people.length; p++) {
      var person = state.people[p];
      if (!personKeys[person.id]) { continue; }
      var item = itemOf(person, "house");
      var opened = item ? await openItem(person, item) : null;
      var key = opened && typeof opened.key === "string" && /^[0-9a-f]{64}$/.test(opened.key) ? opened.key : null;
      if (key && !found) { found = key; }
      if (!key || key !== found) { missing.push(person); }
    }
    if (!found) { found = hex(random(32)); }
    houseRaw = unhex(found);
    if (!missing.length) { return; }
    var items = [];
    for (var m = 0; m < missing.length; m++) {
      var who = missing[m];
      items.push({ person: who.id, sealed: await seal(await aesKey(personKeys[who.id]),
        encoder.encode(JSON.stringify({ v: 1, service: "house", key: found })), "gzhub:item:" + who.id + ":house") });
    }
    await call("/credentials/house", { items: items });
    await refresh();
  }

  // Hand a person's key to one of their Kindles: only after a manager has checked that the key name shown here is
  // the one on the Kindle's own screen (a code read by someone else could have joined a Kindle of theirs instead).
  var checking = {}; // device id -> true while asked "does the Kindle show this key name?"
  async function give(person, device) {
    var raw = personKeys[person.id];
    if (!raw) { return; }
    var box = await sealForDevice(raw, device.pubkey, device.id);
    await call("/credentials/device-key", { device: device.id, pubkey: device.pubkey, epk: box.epk, wrapped: box.wrapped });
    delete checking[device.id];
    notice = person.name + "'s " + device.name + " was handed the key.";
    await refresh();
    render();
  }

  // A new key for a person: everything of theirs sealed again under it here, and every Kindle of theirs handed it
  // again (each after its key name is checked). Their Kindles' copies of the old key are no good after this.
  async function rekey(person) {
    if (!personKeys[person.id]) { return; }
    var raw = random(32);
    var old = await aesKey(personKeys[person.id]), fresh = await aesKey(raw);
    var items = {};
    for (var n = 0; n < person.items.length; n++) {
      var item = person.items[n];
      var label = "gzhub:item:" + person.id + ":" + item.service;
      var plain = await unseal(old, item.sealed, label);
      if (!plain) { throw new Error("one of the sign-ins couldn't be opened"); }
      items[item.service] = await seal(fresh, plain, label);
    }
    var feeds = null;
    if (person.paper_feeds) {
      var list = await unseal(old, person.paper_feeds, "gzhub:paper:" + person.id);
      if (!list) { throw new Error("the paper's feeds couldn't be opened"); }
      feeds = await seal(fresh, list, "gzhub:paper:" + person.id);
    }
    await call("/credentials/person-rekey", { person: person.id, wrapped: await seal(passKey, raw, "gzhub:person:" + person.id),
                                              items: items, feeds: feeds });
    personKeys[person.id] = raw;
    var count = person.devices.filter(function (device) { return device.pubkey; }).length;
    notice = person.name + " has a new key." + (count ? " Their Kindles need it again: open the padlock and give it to each after checking its key name." : "");
    await refresh();
    render();
  }

  // ---------------------------------------------------------------- the page
  function el(tag, attrs, children) {
    var node = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (name) {
      if (name === "text") { node.textContent = attrs[name]; } else if (name === "on") {
        Object.keys(attrs.on).forEach(function (event) { node.addEventListener(event, attrs.on[event]); });
      } else { node.setAttribute(name, attrs[name]); }
    });
    (children || []).forEach(function (child) { if (child) { node.appendChild(child); } });
    return node;
  }
  function field(id, label, type, extra) {
    var attrs = { id: id, type: type || "text", autocomplete: "off", autocapitalize: "none", spellcheck: "false" };
    Object.keys(extra || {}).forEach(function (name) { attrs[name] = extra[name]; });
    return [el("label", { for: id, text: label }), el("input", attrs)];
  }
  function busy(button, text) { button.disabled = true; button.textContent = text; }

  // ---------------------------------------------------------------- the padlock
  // At the top of the page: Locked or Unlocked. It opens a small panel: the passphrase (or Lock), and the
  // Kindles with their person's key. Unlocked, the keys are in this page only; Lock forgets them.
  var lockSlot = document.getElementById("lock");
  var pop = { open: false, error: "" };

  function svg(path) {
    var ns = "http://www.w3.org/2000/svg";
    var node = document.createElementNS(ns, "svg");
    [["width", "20"], ["height", "20"], ["viewBox", "0 0 24 24"], ["fill", "none"], ["stroke", "currentColor"], ["stroke-width", "1.8"],
     ["stroke-linecap", "round"], ["stroke-linejoin", "round"], ["aria-hidden", "true"]].forEach(function (a) { node.setAttribute(a[0], a[1]); });
    var line = document.createElementNS(ns, "path");
    line.setAttribute("d", path);
    node.appendChild(line);
    return node;
  }
  var LOCKED = "M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4", UNLOCKED = "M5 11h14v10H5zM8 11V7a4 4 0 0 1 7.5-2";

  function openPop(error) { pop.open = true; pop.error = error || ""; drawLock(); var f = document.getElementById("vault-pass"); if (f) { f.focus(); } }
  function closePop() { if (pop.open) { pop.open = false; pop.error = ""; drawLock(); } }

  function lock() { passKey = null; passRaw = null; personKeys = {}; houseRaw = null; notice = "Locked."; render(); }

  function when(seconds) { return new Date(seconds * 1000).toLocaleDateString(undefined, { day: "numeric", month: "short" }); }

  // The padlock's passkeys (unlocked): this manager's, each with Remove, and Add a passkey.
  function passkeyLines() {
    var parts = [el("b", { text: "Your passkeys" }),
      el("p", { class: "note", text: "A passkey unlocks the vault without the passphrase, with your phone, computer or security key. "
        + "Keep the passphrase too: it opens the vault if every passkey is lost." })];
    state.passkeys.forEach(function (p) {
      parts.push(el("div", { class: "kindle", "data-passkey": p.id }, [svg("M15 7a3 3 0 1 1-3 3M12 10H4v3M7 10v2M18 10a6 6 0 0 1-6 6"),
        el("span", { class: "n", text: p.name }),
        el("span", { class: "note", text: (p.used ? "used " + when(p.used) : "added " + when(p.created)) }),
        el("button", { type: "button", class: "iconbtn", "data-passkey-remove": p.id, "aria-label": "Remove " + p.name, title: "Remove",
                       on: { click: function (event) {
          event.currentTarget.disabled = true;
          call("/credentials/passkey/remove", { id: p.id }).then(refresh).then(function () {
            notice = "“" + p.name + "” no longer unlocks the vault."; render();
          }).catch(function (err) { notice = "It wasn't removed: " + err.message + "."; render(); });
        } } }, [svg("M6 6l12 12M18 6L6 18")])]));
    });
    if (!passkeysHere()) {
      parts.push(el("p", { class: "note", id: "vault-passkey-https", text: "Passkeys need the hub's address to start with https://." }));
    } else if (state.passkeys.length < 10) {
      var form = el("form", { id: "vault-passkey-form", class: "tools" }, [
        el("input", { id: "vault-passkey-name", type: "text", maxlength: "64", placeholder: "Name it: Will's phone", "aria-label": "The passkey's name",
                      autocomplete: "off" }),
        el("button", { id: "vault-passkey-add" }, [document.createTextNode("Add a passkey")])]);
      form.addEventListener("submit", function (event) {
        event.preventDefault();
        var name = document.getElementById("vault-passkey-name").value.trim() || "Passkey";
        busy(document.getElementById("vault-passkey-add"), "Waiting for the passkey…");
        addPasskey(name).then(function () {
          notice = "“" + name + "” unlocks the vault now."; render();
        }).catch(function (err) { notice = "No passkey was added: " + err.message + "."; render(); });
      });
      parts.push(form);
    }
    return el("div", { id: "vault-passkeys" }, parts);
  }

  function kindleLines() {
    var lines = [];
    state.people.forEach(function (person) {
      person.devices.forEach(function (device) {
        var what = !device.pubkey ? el("span", { class: "note", text: "no key yet" })
          : device.has_key ? el("span", { class: "ok", text: "✓ " + device.fingerprint })
          : el("span", { class: "note", text: "waiting · " + device.fingerprint });
        lines.push(el("div", { class: "kindle", "data-kindle": device.id }, [svg("M7 2h10a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zM11 18h2"),
          el("span", { class: "n", text: person.name + " · " + device.name }), what]));
        if (passKey && personKeys[person.id] && device.pubkey && !device.has_key) {
          if (!checking[device.id]) {
            lines.push(el("button", { type: "button", class: "plain", "data-give": device.id,
                                      on: { click: function () { checking[device.id] = true; drawLock(); } } }, [document.createTextNode("Give it the key…")]));
          } else {
            lines.push(el("div", { class: "check", "data-checking": device.id }, [
              el("p", { class: "note", text: "On " + device.name + ": Settings → Device hub → This device's key. Does it say " + device.fingerprint + "?" }),
              el("div", { class: "tools" }, [
                el("button", { type: "button", "data-matches": device.id, on: { click: function (event) {
                  busy(event.currentTarget, "Handing it over…");
                  give(person, device).catch(function (err) { notice = "It didn't work: " + err.message + "."; render(); });
                } } }, [document.createTextNode("It says " + device.fingerprint)]),
                el("button", { type: "button", class: "plain", on: { click: function () { delete checking[device.id]; drawLock(); } } },
                  [document.createTextNode("No: don't")])])]));
          }
        }
      });
    });
    return lines.length ? lines : [el("p", { class: "note", text: "No Kindles yet." })];
  }

  function popPanel() {
    var fresh = !state.vault;
    var parts = [el("h2", {}, [svg(passKey ? UNLOCKED : LOCKED), document.createTextNode(passKey ? "Vault open" : fresh ? "Start the vault" : "Vault locked")])];
    if (pop.error) { parts.push(el("p", { class: "err", id: "vault-error", role: "alert", text: pop.error })); }
    if (passKey) {
      parts.push(el("button", { type: "button", class: "plain", id: "vault-lock", on: { click: lock } }, [svg(LOCKED), document.createTextNode("Lock")]));
      parts.push(passkeyLines());
    } else {
      if (!fresh && state.passkeys.length && passkeysHere()) {
        parts.push(el("p", {}, [el("button", { type: "button", id: "vault-passkey", on: { click: function (event) {
          busy(event.currentTarget, "Waiting for the passkey…");
          unlockWithPasskey().then(function (ok) {
            if (ok) { pop.open = false; render(); } else { openPop("That passkey doesn't open this vault. Use the passphrase."); }
          }).catch(function (err) {
            openPop(err && err.name === "NotAllowedError" ? "The passkey wasn't used." : "It didn't work: " + err.message + ".");
          });
        } } }, [svg("M15 7a3 3 0 1 1-3 3M12 10H4v3M7 10v2M18 10a6 6 0 0 1-6 6"), document.createTextNode("Unlock with a passkey")])]));
        parts.push(el("p", { class: "note", text: "Or the passphrase:" }));
      }
      var form = el("form", { id: "vault-unlock" }, [].concat(
        fresh ? [el("p", { class: "note", text: "Choose a passphrase. It never leaves this browser; if it's lost, the sign-ins are entered again." })] : [],
        field("vault-pass", fresh ? "Passphrase (12 characters or more)" : "Passphrase", "password", { required: "", autocomplete: "off" }),
        fresh ? field("vault-pass2", "Again", "password", { required: "", autocomplete: "off" }) : [],
        [el("p", {}, [el("button", { id: "vault-open" }, [svg(UNLOCKED), document.createTextNode(fresh ? "Start" : "Unlock")])])]));
      form.addEventListener("submit", function (event) {
        event.preventDefault();
        var pass = document.getElementById("vault-pass").value;
        if (fresh && pass.length < 12) { return openPop("The passphrase needs 12 characters or more."); }
        if (fresh && pass !== document.getElementById("vault-pass2").value) { return openPop("The two passphrases differ."); }
        busy(document.getElementById("vault-open"), "Working…");
        unlock(pass).then(function (ok) {
          if (ok) { pop.open = false; render(); } else { openPop("That isn't the passphrase."); }
        }).catch(function (err) { openPop("It didn't work: " + err.message + "."); });
      });
      parts.push(form);
    }
    parts.push(el("div", { class: "tools", style: "justify-content:space-between;margin:4px 0 0" }, [el("b", { text: "Kindles with the key" }),
      passKey ? el("button", { type: "button", class: "iconbtn", id: "vault-refresh", "aria-label": "Look for new Kindles", title: "Look for new Kindles",
        on: { click: function () {
          refresh().then(settle).then(function (waiting) { if (!waiting) { notice = "No Kindle is waiting for a key."; } render(); });
        } } }, [svg("M21 12a9 9 0 1 1-3-6.7L21 8M21 3v5h-5")]) : null]));
    parts.push(el("div", {}, kindleLines()));
    return el("div", { class: "pop", role: "dialog", "aria-label": "Vault", id: "vault-pop" }, parts);
  }

  // A brass padlock: its shackle, its body, its keyhole.
  function brass(open) {
    var ns = "http://www.w3.org/2000/svg";
    var node = document.createElementNS(ns, "svg");
    node.setAttribute("viewBox", "0 0 24 24");
    node.setAttribute("aria-hidden", "true");
    [["path", { d: open ? "M8 11V7a4 4 0 0 1 7.6-1.8" : "M8 11V7a4 4 0 0 1 8 0v4", fill: "none", stroke: "#6b4a1c", "stroke-width": "2.2", "stroke-linecap": "round" }],
     ["rect", { x: "4.5", y: "10.5", width: "15", height: "11", rx: "2.5", fill: "#8a6326", stroke: "#5c3f14" }],
     ["circle", { cx: "12", cy: "15.4", r: "1.6", fill: "#2e211b" }],
     ["path", { d: "M12 16.4v2.4", stroke: "#2e211b", "stroke-width": "1.4" }]].forEach(function (part) {
      var piece = document.createElementNS(ns, part[0]);
      Object.keys(part[1]).forEach(function (name) { piece.setAttribute(name, part[1][name]); });
      node.appendChild(piece);
    });
    return node;
  }

  function drawLock() {
    if (!lockSlot) { return; }
    while (lockSlot.firstChild) { lockSlot.removeChild(lockSlot.firstChild); }
    var open = !!passKey;
    lockSlot.appendChild(el("button", { type: "button", class: open ? "lockbtn open" : "lockbtn", id: "vault-padlock", "aria-expanded": pop.open ? "true" : "false",
                                       "aria-label": open ? "Vault unlocked" : "Vault locked",
                                       on: { click: function () { if (pop.open) { closePop(); } else { openPop(); } } } },
      [brass(open), el("span", { class: "l", text: open ? "Unlocked" : "Locked" })]));
    if (pop.open) { lockSlot.appendChild(popPanel()); }
  }
  document.addEventListener("keydown", function (event) { if (event.key === "Escape") { closePop(); } });
  document.addEventListener("click", function (event) {
    // (a click outside the panel closes it; a click on something the panel has just redrawn away isn't outside)
    if (pop.open && lockSlot && document.contains(event.target) && !lockSlot.contains(event.target)
        && !(event.target.closest && event.target.closest("[data-unlock]"))) { closePop(); }
  });

  async function openItem(person, item) {
    var key = await aesKey(personKeys[person.id]);
    var plain = await unseal(key, item.sealed, "gzhub:item:" + person.id + ":" + item.service);
    try { return plain ? JSON.parse(decoder.decode(plain)) : null; } catch (err) { return null; }
  }

  function host(address) { return String(address || "").replace(/^[a-z]+:\/\//i, "").replace(/\/.*$/, ""); }

  // What a service's key must be given, as its own page asks: where to make it, then a row a setting.
  function needsBox(service) {
    if (!service.needs) { return []; }
    return [el("div", { class: "needs", "data-needs": "" }, [
      el("strong", { text: "What the API key needs" }),
      el("p", { class: "note", text: service.needs.where }),
      el("dl", {}, [].concat.apply([], service.needs.rows.map(function (row) {
        return [el("dt", { text: row[0] }), el("dd", { text: row[1] })];
      })))])];
  }

  function itemForm(person, serviceId, known) {
    var service = SERVICES[serviceId];
    var inputs = [];
    service.fields.forEach(function (spec) {
      var id = "f-" + person.id + "-" + serviceId + "-" + spec[0];
      var extra = { name: spec[0] };
      if (!spec[3]) { extra.required = ""; }
      if (!spec[2] && known && known[spec[0]]) { extra.value = known[spec[0]]; }
      if (spec[0] === "server") { extra.placeholder = "service.example.com"; extra.inputmode = "url"; }
      inputs = inputs.concat(field(id, spec[1], spec[2] ? "password" : "text", extra));
    });
    var save = el("button", { text: known ? "Save the change" : "Save" });
    var form = el("form", { class: "card", "data-person": person.id, "data-service": serviceId }, [].concat(
      [el("h3", { text: service.name })], needsBox(service), inputs, [el("p", {}, [save, document.createTextNode(" "),
        el("button", { type: "button", class: "plain", text: "Cancel", on: { click: function () { render(); } } })])]));
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      var payload = { v: 1, service: serviceId };
      service.fields.forEach(function (spec) { payload[spec[0]] = form.querySelector('[name="' + spec[0] + '"]').value.trim(); });
      busy(save, "Saving…");
      aesKey(personKeys[person.id]).then(function (key) {
        return seal(key, encoder.encode(JSON.stringify(payload)), "gzhub:item:" + person.id + ":" + serviceId);
      }).then(function (sealed) {
        return call("/credentials/item", { person: person.id, service: serviceId, label: service.label || host(payload.server), sealed: sealed });
      }).then(refresh).then(function () {
        notice = service.name + " saved for " + person.name + ". Their devices pick it up at their next check-in.";
        render();
      }).catch(function (err) { notice = "It wasn't saved: " + err.message + "."; render(); });
    });
    return form;
  }

  // ---- Plex: its own sign-in (a "PIN", as Plex's web apps do), all in this browser ----
  // The browser asks plex.tv for a PIN, opens Plex's sign-in page in a window of its own, and asks plex.tv
  // every two seconds whether the PIN was signed in with; Plex then gives a token for the account. The
  // token is sealed here like any sign-in: the hub never sees it, or the Plex password.
  var PLEX = { tv: "https://plex.tv", app: "https://app.plex.tv/auth", product: "GZreader hub", wait: 2000, tries: 300 };

  function plexClient() {
    var id = null;
    try { id = window.localStorage.getItem("gzhub-plex-client"); } catch (err) { id = null; }
    if (!id) {
      var bytes = new Uint8Array(12);
      crypto.getRandomValues(bytes);
      id = "gzhub-" + Array.prototype.map.call(bytes, function (b) { return ("0" + b.toString(16)).slice(-2); }).join("");
      try { window.localStorage.setItem("gzhub-plex-client", id); } catch (err) { /* (a new one next time) */ }
    }
    return id;
  }

  // (Plex's X-Plex-… settings go in the address: the request then needs no CORS preflight)
  function plexQuery(extra) {
    var q = { "X-Plex-Product": PLEX.product, "X-Plex-Client-Identifier": plexClient(), "X-Plex-Platform": "Web", "X-Plex-Version": "1" };
    Object.keys(extra || {}).forEach(function (k) { q[k] = extra[k]; });
    return Object.keys(q).map(function (k) { return encodeURIComponent(k) + "=" + encodeURIComponent(q[k]); }).join("&");
  }

  // (a token goes in a header, never in an address)
  function plexJson(method, path, extra, token) {
    var headers = { Accept: "application/json" };
    if (token) { headers["X-Plex-Token"] = token; }
    return fetch(PLEX.tv + path + (path.indexOf("?") >= 0 ? "&" : "?") + plexQuery(extra), { method: method, headers: headers,
                                                                                            credentials: "omit", referrerPolicy: "no-referrer" })
      .then(function (r) { if (!r.ok) { throw new Error("Plex answered " + r.status); } return r.json(); });
  }

  function savePlex(person, token, username) {
    var payload = { v: 1, service: "plex", token: token };
    if (username) { payload.username = username; }
    return aesKey(personKeys[person.id]).then(function (key) {
      return seal(key, encoder.encode(JSON.stringify(payload)), "gzhub:item:" + person.id + ":plex");
    }).then(function (sealed) {
      return call("/credentials/item", { person: person.id, service: "plex", label: username || "Plex account", sealed: sealed });
    }).then(refresh).then(function () {
      notice = "Music (Plex) saved for " + person.name + (username ? " (signed in to Plex as " + username + ")" : "") +
        ". Their devices sign in at their next check-in.";
      render();
    });
  }

  function plexForm(person) {
    var said = el("p", { class: "note", role: "status" });
    var go = el("button", { type: "button", "data-plex": "signin", text: "Sign in with Plex" });
    var stop = false;
    go.addEventListener("click", function () {
      // (the window first, while this is still the click: browsers let only that open one)
      var win = window.open("", "gzhub-plex", "width=620,height=720");
      busy(go, "Waiting for Plex…");
      said.textContent = "Sign in to Plex in the window that opened, then come back here.";
      plexJson("POST", "/api/v2/pins?strong=true").then(function (pin) {
        if (!pin || !pin.id || !pin.code) { throw new Error("Plex gave no sign-in code"); }
        var address = PLEX.app + "#?" + ["clientID=" + encodeURIComponent(plexClient()), "code=" + encodeURIComponent(pin.code),
          "context%5Bdevice%5D%5Bproduct%5D=" + encodeURIComponent(PLEX.product)].join("&");
        if (win) { win.location = address; } else { said.textContent = "Your browser blocked the window: allow pop-ups for this page and try again."; throw new Error("no window"); }
        var tries = 0;
        return new Promise(function (resolve, reject) {
          (function ask() {
            if (stop) { return reject(new Error("stopped")); }
            tries += 1;
            plexJson("GET", "/api/v2/pins/" + encodeURIComponent(pin.id), { code: pin.code }).then(function (state) {
              if (state && typeof state.authToken === "string" && state.authToken) { return resolve(state.authToken); }
              if (tries >= PLEX.tries || (win && win.closed && tries > 2 && !(state && state.authToken))) {
                return reject(new Error(win && win.closed ? "the Plex window was closed before signing in" : "Plex's sign-in took too long"));
              }
              setTimeout(ask, PLEX.wait);
            }).catch(reject);
          })();
        });
      }).then(function (token) {
        try { if (win && !win.closed) { win.close(); } } catch (err) { /* (Plex's window) */ }
        said.textContent = "Signed in. Saving…";
        return plexJson("GET", "/api/v2/user", null, token).then(function (u) { return u && (u.username || u.title) || null; },
                                                                              function () { return null; })
          .then(function (username) { return savePlex(person, token, username); });
      }).catch(function (err) {
        try { if (win && !win.closed) { win.close(); } } catch (e) { /* (Plex's window) */ }
        if (err.message === "stopped") { return; }
        go.disabled = false; go.textContent = "Sign in with Plex";
        said.textContent = "Not signed in: " + err.message + ".";
      });
    });
    var token = el("input", { type: "password", name: "token", id: "plex-token-" + person.id, autocomplete: "off", spellcheck: "false" });
    var paste = el("details", {}, [el("summary", { text: "Or paste a Plex token" }),
      el("label", { for: "plex-token-" + person.id, text: "Plex token (X-Plex-Token)" }), token,
      el("p", {}, [el("button", { type: "button", class: "plain", text: "Save the token", on: { click: function (event) {
        var value = token.value.trim();
        if (!/^[A-Za-z0-9_-]{8,200}$/.test(value)) { said.textContent = "That isn't a Plex token."; return; }
        busy(event.target, "Saving…");
        savePlex(person, value, null).catch(function (err) { said.textContent = "It wasn't saved: " + err.message + "."; });
      } } })])]);
    return el("div", { class: "card", "data-person": person.id, "data-service": "plex" }, [
      el("h3", { text: "Music (Plex)" }), el("p", {}, [go, document.createTextNode(" "),
        el("button", { type: "button", class: "plain", text: "Cancel", on: { click: function () { stop = true; render(); } } })]),
      said, paste]);
  }

  // ---- a person's own daily paper feeds: a list sealed under their key (label "gzhub:paper:<id>") ----
  var MAX_FEEDS = 24;

  function feedAddress(text) {
    text = String(text || "").trim();
    if (!text || text.length > 500) { return null; }
    if (/^feed:https?:\/\//i.test(text)) { text = text.slice(5); }
    text = text.replace(/^feed:\/\//i, "https://");
    if (!/^[a-z][a-z0-9+.-]*:\/\//i.test(text)) { text = "https://" + text; }
    if (!/^https?:\/\/[^\/\s?#]+\.[^\/\s?#]+/i.test(text) || /\s/.test(text)) { return null; }
    return text;
  }
  function feedSite(url) { return host(url).replace(/:.*$/, "").replace(/^www\./, "").replace(/^feeds?\./, ""); }

  // Pasted lines: an address, "Name | address" or "Section | Name | address"; "#" starts a comment.
  function parseFeeds(text) {
    var entries = [], bad = 0;
    String(text || "").split(/\r?\n/).forEach(function (line) {
      line = line.trim();
      if (!line || line.charAt(0) === "#") { return; }
      var parts = line.split("|").map(function (part) { return part.trim(); });
      var url = feedAddress(parts[parts.length - 1]);
      if (!url) { bad += 1; return; }
      var entry = { url: url, on: true };
      if (parts.length >= 2 && parts[parts.length - 2]) { entry.name = parts[parts.length - 2].slice(0, 80); }
      if (parts.length >= 3 && parts[parts.length - 3]) { entry.topic = parts[parts.length - 3].slice(0, 40); }
      entries.push(entry);
    });
    return { entries: entries, bad: bad };
  }

  async function openFeeds(person) {
    if (!person.paper_feeds) { return []; }
    var key = await aesKey(personKeys[person.id]);
    var plain = await unseal(key, person.paper_feeds, "gzhub:paper:" + person.id);
    try {
      var list = plain ? JSON.parse(decoder.decode(plain)) : null;
      return Array.isArray(list) ? list.filter(function (feed) { return feed && typeof feed.url === "string"; }) : null;
    } catch (err) { return null; }
  }

  async function saveFeeds(person, list) {
    var key = await aesKey(personKeys[person.id]);
    var clean = list.map(function (feed) {
      var entry = { url: feed.url, on: feed.on !== false };
      if (feed.name) { entry.name = feed.name; }
      if (feed.topic) { entry.topic = feed.topic; }
      return entry;
    });
    var sealed = await seal(key, encoder.encode(JSON.stringify(clean)), "gzhub:paper:" + person.id);
    return call("/credentials/paper", { person: person.id, sealed: sealed, count: clean.length });
  }

  // ---- a person's calendar links: the sign-in "calendar_links", { v, service, links: [{ url, name }] } ----
  var MAX_LINKS = 40;

  function linkAddress(text) {
    text = String(text || "").trim();
    if (!text || text.length > 2000) { return null; }
    text = text.replace(/^webcals?:\/\//i, "https://");
    if (!/^https?:\/\//i.test(text)) { text = "https://" + text; }
    if (!/^https?:\/\/[^\/\s]+/i.test(text) || /\s/.test(text)) { return null; }
    return text;
  }

  // One row a link: its name and its address, both to change, and Remove. Nothing is saved until Save.
  function linksEditor(person, links, kept) {
    var box = el("div", { class: "card", "data-links": person.id }, []);
    var rows = el("div", {}, []);
    var error = el("p", { class: "err", role: "alert" });
    function row(link) {
      var name = el("input", { type: "text", name: "name", placeholder: "Name (as the Calendar tab shows it)", "aria-label": "Name", autocomplete: "off" });
      var url = el("input", { type: "text", name: "url", placeholder: "https://… (or webcal://…)", "aria-label": "Address", autocomplete: "off",
                              autocapitalize: "none", spellcheck: "false" });
      name.value = link.name || "";
      url.value = link.url || "";
      var line = el("div", { class: "link", "data-link": "" }, [name, url,
        el("button", { type: "button", class: "danger", text: "Remove", on: { click: function () { rows.removeChild(line); } } })]);
      return line;
    }
    links.forEach(function (link) { rows.appendChild(row(link)); });
    var save = el("button", { type: "button", text: "Save links", on: { click: function () {
      var out = [], seen = {}, bad = 0;
      [].forEach.call(rows.querySelectorAll("[data-link]"), function (line) {
        var typed = line.querySelector('[name="url"]').value;
        if (!typed.trim()) { return; }
        var address = linkAddress(typed);
        if (!address) { bad += 1; return; }
        if (seen[address]) { return; }
        seen[address] = true;
        var entry = { url: address };
        var label = line.querySelector('[name="name"]').value.trim().slice(0, 80);
        if (label) { entry.name = label; }
        out.push(entry);
      });
      error.textContent = "";
      if (bad) { error.textContent = bad + " address" + (bad === 1 ? " isn't" : "es aren't") + " a link (it starts https:// or webcal://). Nothing was saved."; return; }
      if (out.length > MAX_LINKS) { error.textContent = "At most " + MAX_LINKS + " links."; return; }
      busy(save, "Saving…");
      var done;
      if (!out.length) {
        done = kept ? call("/credentials/item/remove", { person: person.id, service: "calendar_links" }) : Promise.resolve();
      } else {
        done = aesKey(personKeys[person.id]).then(function (key) {
          return seal(key, encoder.encode(JSON.stringify({ v: 1, service: "calendar_links", links: out })), "gzhub:item:" + person.id + ":calendar_links");
        }).then(function (sealed) {
          return call("/credentials/item", { person: person.id, service: "calendar_links",
                                             label: out.length + " calendar" + (out.length === 1 ? "" : "s"), sealed: sealed });
        });
      }
      done.then(refresh).then(function () {
        notice = "Calendar links saved for " + person.name + " (" + out.length + "). Their devices take the change at their next check-in.";
        render();
      }).catch(function (err) { error.textContent = "The links weren't saved: " + err.message + "."; save.disabled = false; save.textContent = "Save links"; });
    } } });
    box.appendChild(el("h3", { text: "Calendar links" }));
    box.appendChild(el("p", { class: "note", text: links.length ? links.length + " kept. Change a name or an address, remove one, or add more; then Save links."
      : "None kept. Add a calendar's secret address here, or send them from a device." }));
    box.appendChild(rows);
    box.appendChild(el("p", {}, [
      el("button", { type: "button", class: "plain", text: "Add a link", on: { click: function () {
        var line = row({});
        rows.appendChild(line);
        line.querySelector('[name="name"]').focus();
      } } }), document.createTextNode(" "), save]));
    box.appendChild(error);
    box.appendChild(el("p", { class: "note", text: "A link is a key to the calendar, so the list is sealed like a sign-in: you see it here once the vault is open, the hub itself can't read it." }));
    return box;
  }

  function feedsEditor(person, list, box) {
    function redraw() { box.parentNode.replaceChild(feedsEditor(person, list, box), box); }
    var rows = list.map(function (feed, index) {
      var tick = el("input", { type: "checkbox", "aria-label": "In the paper" });
      tick.checked = feed.on !== false;
      tick.addEventListener("change", function () { feed.on = tick.checked; });
      return el("div", { class: "tools", "data-feed": String(index) }, [tick,
        el("strong", { text: feed.name || feedSite(feed.url) }),
        el("span", { class: "note", text: feedSite(feed.url) + " · " + (feed.topic || "Your feeds") }),
        el("button", { type: "button", class: "danger", text: "Remove", on: { click: function () { list.splice(index, 1); redraw(); } } })]);
    });
    var area = el("textarea", { rows: "3", name: "feeds", placeholder: "https://example.com/feed.xml", autocapitalize: "none", spellcheck: "false",
                                "aria-label": "Feeds to add" });
    var save = el("button", { type: "button", text: "Save feeds", on: { click: function () {
      var parsed = parseFeeds(area.value), added = 0, left = parsed.bad;
      parsed.entries.forEach(function (entry) {
        if (list.length >= MAX_FEEDS || list.some(function (feed) { return feed.url === entry.url; })) { left += 1; return; }
        list.push(entry);
        added += 1;
      });
      busy(save, "Saving…");
      saveFeeds(person, list).then(refresh).then(function () {
        notice = "Feeds saved for " + person.name + (added ? " (" + added + " added)" : "") +
          (left ? "; " + left + " line" + (left === 1 ? "" : "s") + " not added (not an address, there already, or past " + MAX_FEEDS + ")" : "") +
          ". Their devices take them at their next check-in.";
        render();
      }).catch(function (err) { notice = "The feeds weren't saved: " + err.message + "."; render(); });
    } } });
    box = el("div", { class: "card", "data-feeds": person.id }, [].concat(
      [el("h3", { text: "Daily paper: their own feeds" })],
      rows.length ? rows : [el("p", { class: "note", text: "None yet." })],
      [el("p", { class: "note", text: "Add feeds, one a line: an address, Name | address, or Section | Name | address. At most " + MAX_FEEDS + ". " +
        "An address is sealed with everything else here and isn't shown again." }), area, el("p", {}, [save])]));
    return box;
  }

  // ---- a person's sign-ins by category (as the Kindle's own setup page has them), each filling its place on their page ----
  // A category's services: one sign-in each. `one`: only one of them at a time (a Kindle has one library).
  var CATEGORIES = [
    { id: "books", name: "Books", services: ["bookorbit", "grimmory"], one: true,
      what: "The library this person's devices read from: BookOrbit or Grimmory, one or the other." },
    { id: "notes", name: "Notes", services: ["memos"], what: "Memos, for the Notes tab." },
    { id: "photos", name: "Photos", services: ["immich"], what: "Immich, for sleep-screen pictures." },
    { id: "recipes", name: "Recipes", services: ["mealie"], what: "Mealie, for the Recipes tab." },
    { id: "house", name: "House", services: ["homeassistant", "musicassistant"],
      what: "Home Assistant, for the House tab; and Music Assistant, so a Bluetooth Kindle can play on the house's speakers. Each has its own sign-in: keep one or both." },
    { id: "calendar", name: "Calendar", services: ["caldav", "calendar_links"],
      what: "For the Calendar tab: calendar links (a calendar's secret address, from Google, iCloud, Proton, Outlook…) and a CalDAV account. A device can send its links here too: Device hub → Send sign-ins to the hub." },
    { id: "music", name: "Music", services: ["plex"],
      what: "A Plex account, for the Music tab (and audiobooks from Plex). Sign in at Plex: the hub never sees the password, and the token Plex gives is sealed here like any sign-in." },
    { id: "podcasts", name: "Podcasts", services: ["pinepods"], what: "PinePods, for the Podcasts tab: its address and an API key." },
    { id: "ai", name: "AI", services: ["ai_claude", "ai_openai"], what: "The AI connection's keys: Claude, or a service that speaks OpenAI's API." },
    { id: "paper", name: "Daily paper", feeds: true, what: "This person's own news feeds." }
  ];

  function itemOf(person, service) {
    for (var n = 0; n < person.items.length; n += 1) { if (person.items[n].service === service) { return person.items[n]; } }
    return null;
  }
  function categorySet(person, category) {
    if (category.feeds) { return !!person.paper_feeds; }
    return category.services.some(function (service) { return !!itemOf(person, service); });
  }

  function itemLine(person, item, holder) {
    var line = el("div", { class: "tools", "data-item": item.service }, [
      el("strong", { text: SERVICES[item.service] ? SERVICES[item.service].name : item.service }),
      el("span", { class: "note", text: item.label }),
      el("button", { class: "plain", text: "Change", on: { click: function () {
        openItem(person, item).then(function (known) {
          holder.replaceChild(item.service === "plex" ? plexForm(person) : itemForm(person, item.service, known || {}), line);
        });
      } } }),
      el("button", { class: "danger", text: "Remove", on: { click: function () {
        call("/credentials/item/remove", { person: person.id, service: item.service }).then(refresh).then(function () {
          notice = "Removed from the hub. Devices already connected stay connected.";
          render();
        });
      } } })
    ]);
    return line;
  }

  function categoryPanel(person, category) {
    var panel = el("div", { "data-vault-panel": category.id }, []);
    if (category.feeds) {
      var waiting = el("p", { class: "note", text: "Opening…" });
      panel.appendChild(waiting);
      openFeeds(person).then(function (list) {
        if (!waiting.parentNode) { return; }
        if (!list) { waiting.textContent = "Those feeds were sealed with another key and can't be opened here."; return; }
        panel.replaceChild(feedsEditor(person, list, waiting), waiting);
      });
      return panel;
    }
    var have = category.services.filter(function (service) { return !!itemOf(person, service); });
    var free = category.services.filter(function (service) {
      return !itemOf(person, service) && SERVICES[service] && !SERVICES[service].list && state.services.indexOf(service) >= 0;
    });
    have = have.filter(function (service) { return !SERVICES[service].list; });
    if (category.services.indexOf("calendar_links") >= 0 && state.services.indexOf("calendar_links") >= 0) {
      // the links: opened here in the browser, each to rename, change or remove
      var slot = el("p", { class: "note", text: "Opening…" });
      panel.appendChild(slot);
      var kept = itemOf(person, "calendar_links");
      (kept ? openItem(person, kept) : Promise.resolve({ links: [] })).then(function (payload) {
        if (!slot.parentNode) { return; }
        if (!payload) { slot.textContent = "The calendar links were sealed with another key and can't be opened here."; return; }
        var links = Array.isArray(payload.links) ? payload.links.filter(function (l) { return l && typeof l.url === "string"; })
          .map(function (l) { return { url: l.url, name: typeof l.name === "string" ? l.name : "" }; }) : [];
        panel.replaceChild(linksEditor(person, links, !!kept), slot);
      });
    }
    have.forEach(function (service) { panel.appendChild(itemLine(person, itemOf(person, service), panel)); });
    if (category.one && have.length) {
      panel.appendChild(el("p", { class: "note", text: "One library at a time: to use the other kind, remove this one first." }));
      return panel;
    }
    var formFor = function (service) { return service === "plex" ? plexForm(person) : itemForm(person, service, null); };
    if (!category.one && category.services.length > 1) {
      // (sign-ins kept side by side, e.g. House: Home Assistant and Music Assistant: each in its own part, with what it's for)
      free.forEach(function (service) {
        var part = el("div", { class: "kind", "data-service": service }, [el("h4", { text: SERVICES[service].name })]);
        if (SERVICES[service].what) { part.appendChild(el("p", { class: "note", text: SERVICES[service].what })); }
        part.appendChild(formFor(service));
        panel.appendChild(part);
      });
    } else if (free.length === 1) {
      panel.appendChild(formFor(free[0]));
    } else if (free.length > 1) {
      // (which kind: a choice first, then that kind's form)
      var holder = el("div", {}, []);
      var select = el("select", { "aria-label": "Kind", "data-kind": category.id },
        free.map(function (id) { return el("option", { value: id, text: SERVICES[id].name }); }));
      var draw = function () {
        while (holder.firstChild) { holder.removeChild(holder.firstChild); }
        // (Plex has its own sign-in, in a window of Plex's)
        holder.appendChild(select.value === "plex" ? plexForm(person) : itemForm(person, select.value, null));
      };
      select.addEventListener("change", draw);
      panel.appendChild(el("div", { class: "tools" }, [el("label", { text: "Kind", for: "kind-" + person.id + "-" + category.id }), select]));
      select.id = "kind-" + person.id + "-" + category.id;
      panel.appendChild(holder);
      draw();
    }
    return panel;
  }

  // ---------------------------------------------------------------- the page
  function byId(id) {
    for (var n = 0; n < state.people.length; n += 1) { if (state.people[n].id === id) { return state.people[n]; } }
    return null;
  }
  function categoryById(id) {
    for (var n = 0; n < CATEGORIES.length; n += 1) { if (CATEGORIES[n].id === id) { return CATEGORIES[n]; } }
    return null;
  }

  function lockedNote(category) {
    return el("div", { class: "locked" }, [svg(LOCKED), el("span", { text: "Unlock the padlock at the top to see or change " + category.name + "." }),
      el("button", { type: "button", class: "plain", "data-unlock": "", on: { click: function () { openPop(); } } },
        [svg(UNLOCKED), document.createTextNode("Unlock")])]);
  }

  // A person's Account: a new key for them (data-rekey="<id>").
  var rekeying = {};
  function fillRekey(mount) {
    var person = byId(Number(mount.getAttribute("data-rekey")));
    while (mount.firstChild) { mount.removeChild(mount.firstChild); }
    if (!person || !passKey || !personKeys[person.id]) { return; }
    var parts = [el("h3", { text: "A new key" }),
      el("p", { class: "note", text: "If one of " + person.name + "'s Kindles was lost or someone else may have its key: remove it under Kindles, then make a new key. Their sign-ins are sealed again under it here, and each of their Kindles gets it again once you've checked its key name in the padlock. Change their passwords on the services too: a lost Kindle keeps what it already has." })];
    if (!rekeying[person.id]) {
      parts.push(el("button", { type: "button", class: "plain", "data-rekey-start": person.id,
                                on: { click: function () { rekeying[person.id] = true; render(); } } }, [document.createTextNode("Make a new key…")]));
    } else {
      parts.push(el("div", { class: "tools" }, [
        el("button", { type: "button", class: "danger", "data-rekey-go": person.id, on: { click: function (event) {
          busy(event.currentTarget, "Sealing again…");
          rekey(person).then(function () { delete rekeying[person.id]; })
            .catch(function (err) { delete rekeying[person.id]; notice = "It didn't work: " + err.message + "."; render(); });
        } } }, [document.createTextNode("Yes, a new key for " + person.name)]),
        el("button", { type: "button", class: "plain", on: { click: function () { delete rekeying[person.id]; render(); } } }, [document.createTextNode("Cancel")])]));
    }
    parts.forEach(function (node) { mount.appendChild(node); });
  }

  // Each place on the page for a person's sign-ins (data-vault="<category>" data-person="<id>").
  function fill(mount) {
    var person = byId(Number(mount.getAttribute("data-person")));
    var category = categoryById(mount.getAttribute("data-vault"));
    while (mount.firstChild) { mount.removeChild(mount.firstChild); }
    if (!person || !category) { return; }
    if (!passKey) { mount.appendChild(lockedNote(category)); return; }
    if (!personKeys[person.id]) {
      mount.appendChild(el("p", { class: "err", text: "This person's key was sealed with another passphrase, so their sign-ins can't be opened here." }));
      return;
    }
    mount.appendChild(categoryPanel(person, category));
  }

  // The marks the page was drawn with, kept up with what the hub holds now.
  function marks() {
    state.people.forEach(function (person) {
      CATEGORIES.forEach(function (category) {
        if (category.feeds) { return; } // (the paper's tile and dot are whether it's on: the page's own)
        var on = categorySet(person, category);
        // (data-hub: AI through the hub's AI, which the page was drawn with: connected whatever's kept of their own)
        [].forEach.call(document.querySelectorAll('[data-tile="' + person.id + ":" + category.id + '"]'), function (tile) {
          var hub = tile.getAttribute("data-hub");
          tile.className = on ? "tile on" : hub ? "tile on hub" : "tile";
          tile.setAttribute("aria-label", category.name + ": " + (on ? "kept at the hub" : hub ? "through the hub's AI" : "not set"));
        });
        [].forEach.call(document.querySelectorAll('[data-dot="' + person.id + ":" + category.id + '"]'), function (dot) {
          var hub = dot.getAttribute("data-hub");
          dot.className = on ? "dot good" : hub ? "dot " + hub : "dot";
        });
      });
      person.devices.forEach(function (device) {
        var kind = device.has_key ? "good" : device.pubkey ? "wait" : "";
        [].forEach.call(document.querySelectorAll('[data-key-device="' + device.id + '"]'), function (dot) { dot.className = "dot " + kind; });
      });
    });
  }

  // ---- the Wi-Fi networks every Kindle of the hub shares (gzreader_hubwifi.lua): one list, sealed with the household key ----
  // A network: { name, psk } or { name, open: true }, as the Kindles write it. Taken off here, Kindles that have it keep
  // it (it isn't given out again); added or changed here, every Kindle saves it at its next check-in.
  function wifiName(name) { return typeof name === "string" && name.length > 0 && encoder.encode(name).length <= 32 && !/[\u0000-\u001f]/.test(name); }
  function wifiPsk(psk) { return psk === "" || /^[0-9a-fA-F]{64}$/.test(psk) || (psk.length >= 8 && psk.length <= 63 && !/[\u0000-\u001f]/.test(psk)); }

  async function openWifi(item) {
    var plain = await unseal(await aesKey(houseRaw), item.sealed, WIFI_LABEL);
    var data = null;
    try { data = plain ? JSON.parse(decoder.decode(plain)) : null; } catch (err) { data = null; }
    if (!data || !Array.isArray(data.networks)) { return null; }
    return data.networks.filter(function (n) {
      return n && wifiName(n.name) && (n.open === true || (typeof n.psk === "string" && n.psk !== "" && wifiPsk(n.psk)));
    }).map(function (n) { return n.open === true ? { name: n.name, open: true } : { name: n.name, psk: n.psk }; });
  }

  function wifiEditor(list, item) {
    var nets = list || [];
    var box = el("div", { class: "card", "data-wifi": "" }, []);
    function save(next, button, text) {
      busy(button, text);
      next.sort(function (a, b) { return a.name < b.name ? -1 : a.name > b.name ? 1 : 0; });
      aesKey(houseRaw).then(function (key) {
        return seal(key, encoder.encode(JSON.stringify({ v: 1, service: "wifi", networks: next })), WIFI_LABEL);
      }).then(function (sealed) {
        return call("/credentials/shared", { service: "wifi", sealed: sealed, base: item ? item.rev : 0,
                                             label: next.length + (next.length === 1 ? " network" : " networks") });
      }).then(refresh).then(function () {
        notice = "Saved. Every Kindle on the hub takes the change at its next check-in.";
        render();
      }).catch(function (err) {
        notice = err.message === "changed" ? "A Kindle changed the list meanwhile: here it is as it is now." : "It wasn't saved: " + err.message + ".";
        refresh().then(render, render);
      });
    }
    if (!list) {
      box.appendChild(el("p", { class: "err", text: "The list was sealed with another household key and can't be opened here. Adding a network starts a new list; the Kindles send theirs again." }));
    } else if (!nets.length) {
      box.appendChild(el("p", { class: "note", text: "None yet: a Kindle sends its networks at its next check-in, or add one here." }));
    }
    nets.forEach(function (n) {
      box.appendChild(el("div", { class: "tools", "data-network": n.name }, [
        el("strong", { text: n.name }),
        el("span", { class: "note", text: n.open ? "open network" : "password kept" }),
        el("button", { type: "button", class: "danger", text: "Remove", on: { click: function (event) {
          save(nets.filter(function (o) { return o.name !== n.name; }), event.currentTarget, "Removing…");
        } } })]));
    });
    var form = el("form", { class: "tools", "data-wifi-add": "" }, [].concat(
      field("wifi-name", "Network name", "text", { name: "name", maxlength: "32", required: "" }),
      field("wifi-psk", "Password (empty: an open network)", "password", { name: "psk", maxlength: "64" }),
      [el("button", { text: "Add" })]));
    var err = el("p", { class: "err", hidden: "" });
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      var name = form.querySelector('[name="name"]').value, psk = form.querySelector('[name="psk"]').value;
      var others = nets.filter(function (o) { return o.name !== name; });
      var problem = !wifiName(name) ? "A network's name is 1 to 32 characters." : !wifiPsk(psk) ? "A Wi-Fi password is 8 to 63 characters (or 64 hex digits)."
        : others.length >= WIFI_MAX ? "At most " + WIFI_MAX + " networks." : "";
      if (problem) { err.textContent = problem; err.hidden = false; return; }
      save(others.concat([psk === "" ? { name: name, open: true } : { name: name, psk: psk }]), form.querySelector("button"), "Saving…");
    });
    box.appendChild(el("h3", { text: "Add a network" }));
    box.appendChild(form);
    box.appendChild(err);
    box.appendChild(el("p", { class: "note", text: "A network with the same name is replaced: that's how a password is changed. Taken off here, the Kindles that have it keep it; it's no longer given out." }));
    return box;
  }

  function fillWifi(mount) {
    while (mount.firstChild) { mount.removeChild(mount.firstChild); }
    if (!passKey) { mount.appendChild(lockedNote({ name: "the Wi-Fi networks" })); return; }
    if (!houseRaw) { mount.appendChild(el("p", { class: "note", text: "Opening…" })); return; }
    var item = state.shared && state.shared.wifi;
    var waiting = el("p", { class: "note", text: "Opening…" });
    mount.appendChild(waiting);
    (item ? openWifi(item) : Promise.resolve([])).then(function (list) {
      if (waiting.parentNode) { mount.replaceChild(wifiEditor(list, item), waiting); }
    });
  }

  function render() {
    var box = document.getElementById("vault-notice");
    if (box) { box.textContent = notice; box.hidden = !notice; }
    notice = "";
    drawLock();
    [].forEach.call(root.querySelectorAll("[data-vault]"), fill);
    [].forEach.call(root.querySelectorAll("[data-vault-wifi]"), fillWifi);
    [].forEach.call(root.querySelectorAll("[data-rekey]"), fillRekey);
    marks();
  }

  // ---------------------------------------------------------------- moving about the page
  // Everyone's page is in this one document: links within it (data-go) show another part of it, so the
  // vault stays open. Without this script each link is an address of its own.
  function showPart(target) {
    var parts = String(target || "grid").split(":");
    var view = parts[0], section = parts[1] || "kindles";
    var found = false;
    [].forEach.call(root.querySelectorAll("[data-view]"), function (node) {
      var on = node.getAttribute("data-view") === view;
      node.hidden = !on;
      found = found || on;
    });
    if (!found) { return false; }
    if (view !== "grid") {
      if (!root.querySelector('[data-panel="' + view + ":" + section + '"]')) { section = "kindles"; }
      [].forEach.call(root.querySelectorAll('[data-panel^="' + view + ':"]'), function (node) {
        node.hidden = node.getAttribute("data-panel") !== view + ":" + section;
      });
      [].forEach.call(root.querySelectorAll('[data-view="' + view + '"] nav.side a[data-go]'), function (a) {
        a.className = a.getAttribute("data-go") === view + ":" + section ? "on" : "";
      });
    }
    return true;
  }
  function fromAddress() {
    var match = /\/users\/(\d+)$/.exec(window.location.pathname);
    if (!match) { return "grid"; }
    var section = /[?&]s=([a-z]+)/.exec(window.location.search);
    return match[1] + (section ? ":" + section[1] : "");
  }
  root.addEventListener("click", function (event) {
    var a = event.target.closest && event.target.closest("a[data-go]");
    if (!a || event.ctrlKey || event.metaKey || event.shiftKey || event.button) { return; }
    if (showPart(a.getAttribute("data-go"))) {
      event.preventDefault();
      try { window.history.pushState(null, "", a.getAttribute("href")); } catch (err) { /* (the address stays) */ }
      window.scrollTo(0, 0);
    }
  });
  window.addEventListener("popstate", function () { showPart(fromAddress()); });

  if (!subtle) {
    if (lockSlot) { lockSlot.appendChild(el("span", { class: "err", text: "This browser can't do the encryption (it needs HTTPS, or localhost)." })); }
    return;
  }
  refresh().then(render).catch(function (err) {
    if (lockSlot) { lockSlot.appendChild(el("span", { class: "err", text: "The hub didn't answer: " + err.message + "." })); }
  });
})();
