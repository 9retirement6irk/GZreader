/* GZreader hub: the Credentials page.

   Everything secret happens here, in the manager's browser, with WebCrypto:

   - the vault passphrase becomes a key (PBKDF2-HMAC-SHA-256);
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
    bookorbit: { name: "Books (BookOrbit)", fields: [["server", "Address"], ["api_key", "API key", true]] },
    memos: { name: "Notes (Memos)", fields: [["server", "Address"], ["token", "Access token", true]] },
    immich: { name: "Photos (Immich)", fields: [["server", "Address"], ["key", "API key", true]] },
    mealie: { name: "Recipes (Mealie)", fields: [["server", "Address"], ["token", "API token", true]] },
    homeassistant: { name: "House (Home Assistant)", fields: [["server", "Address"], ["token", "Long-lived access token", true]] },
    caldav: { name: "Calendar (CalDAV)", fields: [["server", "Address"], ["username", "User name"], ["password", "Password or app password", true]] },
    // (a field's fourth value: it may be left empty)
    ai_claude: { name: "AI (Claude)", label: "Claude", fields: [["key", "API key", true], ["model", "Model (empty: GZreader's own choice)", false, true]] },
    // (a list: calendars' secret addresses, each with a name. It has an editor of its own, linksEditor.)
    calendar_links: { name: "Calendar links", list: true, fields: [] },
    // (Plex's own sign-in in a window of Plex's, plexForm; or a token pasted)
    plex: { name: "Music (Plex)", fields: [["token", "Plex token", true]] },
    ai_openai: { name: "AI (OpenAI-compatible service)", fields: [["server", "Address (https://api.openai.com/v1, or your own)"], ["key", "API key", true], ["model", "Model"]] }
  };

  var state = null;        // what the hub holds (GET /credentials/data)
  var passKey = null;      // the passphrase's key (a CryptoKey that can't be exported)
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

  async function keyFromPassphrase(passphrase, saltHex, iterations) {
    var material = await subtle.importKey("raw", encoder.encode(passphrase), "PBKDF2", false, ["deriveKey"]);
    return subtle.deriveKey({ name: "PBKDF2", hash: "SHA-256", salt: unhex(saltHex), iterations: iterations },
      material, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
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
      var key = await keyFromPassphrase(passphrase, state.vault.salt, state.vault.iterations);
      var proof = await unseal(key, state.vault.proof, "gzhub:check");
      if (!proof || decoder.decode(proof) !== PROOF) { return false; }
      passKey = key;
    } else {
      var salt = hex(random(16));
      passKey = await keyFromPassphrase(passphrase, salt, ITERATIONS);
      await call("/credentials/start", { salt: salt, iterations: ITERATIONS, proof: await seal(passKey, encoder.encode(PROOF), "gzhub:check") });
      await refresh();
    }
    await settle();
    return true;
  }

  // Every person has a vault key, and every device of theirs that has sent a
  // public key holds a sealed copy. Returns how many devices were handed one.
  async function settle() {
    var handed = 0;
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
      for (var d = 0; d < person.devices.length; d++) {
        var device = person.devices[d];
        if (device.pubkey && !device.has_key) {
          var box = await sealForDevice(raw, device.pubkey, device.id);
          await call("/credentials/device-key", { device: device.id, pubkey: device.pubkey, epk: box.epk, wrapped: box.wrapped });
          handed++;
        }
      }
    }
    if (handed) {
      notice = handed === 1 ? "1 device was handed its person's key." : handed + " devices were handed their person's key.";
      await refresh();
    }
    return handed;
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
  function show(nodes) {
    while (root.firstChild) { root.removeChild(root.firstChild); }
    nodes.forEach(function (node) { if (node) { root.appendChild(node); } });
  }
  function field(id, label, type, extra) {
    var attrs = { id: id, type: type || "text", autocomplete: "off", autocapitalize: "none", spellcheck: "false" };
    Object.keys(extra || {}).forEach(function (name) { attrs[name] = extra[name]; });
    return [el("label", { for: id, text: label }), el("input", attrs)];
  }
  function busy(button, text) { button.disabled = true; button.textContent = text; }

  function lockScreen(error) {
    var fresh = !state.vault;
    var form = el("form", { class: "card", id: "vault-unlock" }, [].concat(
      fresh ? [el("p", { text: "Choose a vault passphrase. You type it here whenever you add or change sign-ins; it never leaves this browser." }),
               el("p", { class: "note", text: "Keep it somewhere safe. If it's lost, nobody can open the saved sign-ins, the hub included: you would enter them again." })]
            : [el("p", { text: "Type the vault passphrase to add or change sign-ins." })],
      error ? [el("p", { class: "err", id: "vault-error", text: error })] : [],
      field("vault-pass", fresh ? "Vault passphrase (12 characters or more)" : "Vault passphrase", "password", { required: "", autocomplete: "off" }),
      fresh ? field("vault-pass2", "Passphrase again", "password", { required: "", autocomplete: "off" }) : [],
      [el("p", {}, [el("button", { id: "vault-open", text: fresh ? "Start the vault" : "Unlock" })])]));
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      var pass = document.getElementById("vault-pass").value;
      if (fresh && pass.length < 12) { return lockScreen("The passphrase needs 12 characters or more."); }
      if (fresh && pass !== document.getElementById("vault-pass2").value) { return lockScreen("The two passphrases differ."); }
      busy(document.getElementById("vault-open"), "Working…");
      unlock(pass).then(function (ok) {
        if (ok) { render(); } else { lockScreen("That isn't the vault's passphrase."); }
      }).catch(function (err) { lockScreen("It didn't work: " + err.message + "."); });
    });
    show([form]);
    document.getElementById("vault-pass").focus();
  }

  async function openItem(person, item) {
    var key = await aesKey(personKeys[person.id]);
    var plain = await unseal(key, item.sealed, "gzhub:item:" + person.id + ":" + item.service);
    try { return plain ? JSON.parse(decoder.decode(plain)) : null; } catch (err) { return null; }
  }

  function host(address) { return String(address || "").replace(/^[a-z]+:\/\//i, "").replace(/\/.*$/, ""); }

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
      [el("h3", { text: service.name })], inputs, [el("p", {}, [save, document.createTextNode(" "),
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

  // ---- the page: a person at a time, their connections by category (as the Kindle's own setup page has them) ----
  // A category's services: one sign-in each. `one`: only one of them at a time (a Kindle has one library).
  var CATEGORIES = [
    { id: "books", name: "Books", services: ["bookorbit", "grimmory"], one: true,
      what: "The library this person's devices read from: BookOrbit or Grimmory, one or the other." },
    { id: "notes", name: "Notes", services: ["memos"], what: "Memos, for the Notes tab." },
    { id: "photos", name: "Photos", services: ["immich"], what: "Immich, for sleep-screen pictures." },
    { id: "recipes", name: "Recipes", services: ["mealie"], what: "Mealie, for the Recipes tab." },
    { id: "house", name: "House", services: ["homeassistant"], what: "Home Assistant, for the House tab." },
    { id: "calendar", name: "Calendar", services: ["caldav", "calendar_links"],
      what: "For the Calendar tab: calendar links (a calendar's secret address, from Google, iCloud, Proton, Outlook…) and a CalDAV account. A device can send its links here too: Device hub → Send sign-ins to the hub." },
    { id: "music", name: "Music", services: ["plex"],
      what: "A Plex account, for the Music tab (and audiobooks from Plex). Sign in at Plex: the hub never sees the password, and the token Plex gives is sealed here like any sign-in." },
    { id: "ai", name: "AI", services: ["ai_claude", "ai_openai"], what: "The AI connection's keys: Claude, or a service that speaks OpenAI's API." },
    { id: "paper", name: "Daily paper", feeds: true, what: "This person's own news feeds. Whether the paper is on, and GZreader's own feeds, are on the Daily paper page." }
  ];
  var shown = { person: null, category: {} };   // which person's card is open, and which category in each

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
    var panel = el("section", { class: "panel", "data-panel": category.id }, [
      el("h3", { text: category.name }), el("p", { class: "note", text: category.what })]);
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
    if (free.length === 1 && free[0] === "plex") {
      panel.appendChild(plexForm(person));
    } else if (free.length === 1) {
      panel.appendChild(itemForm(person, free[0], null));
    } else if (free.length > 1) {
      // (which kind: a choice first, then that kind's form)
      var holder = el("div", {}, []);
      var select = el("select", { "aria-label": "Kind", "data-kind": category.id },
        free.map(function (id) { return el("option", { value: id, text: SERVICES[id].name }); }));
      var draw = function () {
        while (holder.firstChild) { holder.removeChild(holder.firstChild); }
        holder.appendChild(itemForm(person, select.value, null));
      };
      select.addEventListener("change", draw);
      panel.appendChild(el("div", { class: "tools" }, [el("label", { text: "Kind", for: "kind-" + person.id + "-" + category.id }), select]));
      select.id = "kind-" + person.id + "-" + category.id;
      panel.appendChild(holder);
      draw();
    }
    return panel;
  }

  function personCard(person) {
    var open = !!personKeys[person.id];
    var parts = [el("h3", { text: person.name })];
    if (!open) {
      parts.push(el("p", { class: "err", text: "This person's key was sealed with another passphrase, so their sign-ins can't be opened here." }));
      return el("div", { class: "card", "data-person": person.id }, parts);
    }
    var devices = person.devices.map(function (device) {
      var status = !device.pubkey ? "hasn't sent a key yet (it does at its next check-in)"
        : device.has_key ? "has the key · " + device.fingerprint : "waiting · " + device.fingerprint;
      return el("span", { class: "pill", text: device.name + ": " + status });
    });
    parts.push(el("div", { class: "note" }, devices.length ? devices : [document.createTextNode("No devices yet.")]));
    var current = shown.category[person.id] || CATEGORIES[0].id;
    var chosen = CATEGORIES[0];
    var nav = el("nav", { class: "cats", "aria-label": "Connections" }, CATEGORIES.map(function (category) {
      if (category.id === current) { chosen = category; }
      return el("button", { type: "button", class: category.id === current ? "cat on" : "cat", "data-cat": category.id,
                            on: { click: function () { shown.category[person.id] = category.id; render(); } } },
        [document.createTextNode(category.name), el("span", { class: categorySet(person, category) ? "dot on" : "dot",
                                                               title: categorySet(person, category) ? "Kept at the hub" : "Nothing kept" })]);
    }));
    parts.push(el("div", { class: "layout" }, [nav, categoryPanel(person, chosen)]));
    return el("div", { class: "card", "data-person": person.id }, parts);
  }

  function render() {
    var nodes = [];
    if (notice) { nodes.push(el("p", { class: "note", id: "vault-notice", text: notice })); notice = ""; }
    nodes.push(el("p", {}, [
      el("button", { class: "plain", id: "vault-refresh", text: "Look for new devices", on: { click: function () {
        refresh().then(settle).then(function (handed) { if (!handed) { notice = "No device is waiting for a key."; } render(); });
      } } }), document.createTextNode(" "),
      el("button", { class: "plain", id: "vault-lock", text: "Lock", on: { click: function () { window.location.reload(); } } })]));
    var here = null;
    state.people.forEach(function (person) { if (person.id === shown.person) { here = person; } });
    if (!here && state.people.length) { here = state.people[0]; shown.person = here.id; }
    if (state.people.length > 1) {
      // one person at a time
      nodes.push(el("div", { class: "people", role: "tablist", "aria-label": "People" }, state.people.map(function (person) {
        return el("button", { type: "button", class: person.id === shown.person ? "who on" : "who", "data-who": person.id, role: "tab",
                              on: { click: function () { shown.person = person.id; render(); } } }, [document.createTextNode(person.name)]);
      })));
    }
    if (here) { nodes.push(personCard(here)); }
    show(nodes);
  }

  if (!subtle) {
    show([el("p", { class: "err", text: "This browser can't do the encryption (it needs HTTPS, or localhost)." })]);
    return;
  }
  refresh().then(function () { lockScreen(); }).catch(function (err) {
    show([el("p", { class: "err", text: "The hub didn't answer: " + err.message + "." })]);
  });
})();
