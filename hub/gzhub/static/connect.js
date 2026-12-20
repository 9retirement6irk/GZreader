// A person connecting a service themselves, from their own page on the hub (pages.py's member_services).
//
// What they type is sealed here, in this browser, for each of their Kindles' own keys: ECDH P-256 between a
// one-time key and the Kindle's public key, HKDF-SHA-256 (salt 32 zero bytes, info "gzhub-vault-offer-v1" | one-time
// public key | the Kindle's public key), AES-256-GCM with the label "gzhub:offer:<device id>:<service>" as additional
// data (hub/README.md, "Connecting a service yourself"). The hub keeps it only until the Kindle takes it, and can't
// open it. The Kindle connects with it (gzreader_hubactions.lua's connect) and, when it holds the person's vault
// key, puts it in the vault for the others.
(function () {
  "use strict";
  var root = document.getElementById("connect");
  var subtle = window.crypto && window.crypto.subtle;
  if (!root) { return; }
  var PREFIX = root.getAttribute("data-prefix") || "";
  var CSRF = root.getAttribute("data-csrf") || "";
  var kindles = [];
  try { kindles = JSON.parse(root.getAttribute("data-kindles") || "[]"); } catch (err) { kindles = []; }
  var encoder = new TextEncoder();

  function hex(bytes) {
    var out = "", view = new Uint8Array(bytes);
    for (var i = 0; i < view.length; i++) { out += (view[i] < 16 ? "0" : "") + view[i].toString(16); }
    return out;
  }
  function unhex(text) {
    var out = new Uint8Array(text.length / 2);
    for (var i = 0; i < out.length; i++) { out[i] = parseInt(text.substr(i * 2, 2), 16); }
    return out;
  }
  function concat() {
    var total = 0, i;
    for (i = 0; i < arguments.length; i++) { total += arguments[i].length; }
    var out = new Uint8Array(total), at = 0;
    for (i = 0; i < arguments.length; i++) { out.set(arguments[i], at); at += arguments[i].length; }
    return out;
  }

  // A sign-in sealed so only the Kindle with this public key opens it.
  async function sealFor(kindle, service, plain) {
    var curve = { name: "ECDH", namedCurve: "P-256" };
    var once = await subtle.generateKey(curve, true, ["deriveBits"]);
    var epk = new Uint8Array(await subtle.exportKey("raw", once.publicKey));
    var theirs = await subtle.importKey("raw", unhex(kindle.pub), curve, false, []);
    var shared = await subtle.deriveBits({ name: "ECDH", public: theirs }, once.privateKey, 256);
    var material = await subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
    var info = concat(encoder.encode("gzhub-vault-offer-v1"), epk, unhex(kindle.pub));
    var key = await subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(32), info: info },
      material, { name: "AES-GCM", length: 256 }, false, ["encrypt"]);
    var nonce = window.crypto.getRandomValues(new Uint8Array(12));
    var sealed = await subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData: encoder.encode("gzhub:offer:" + kindle.id + ":" + service) }, key, plain);
    return { device: kindle.id, pub: kindle.pub, epk: hex(epk), sealed: hex(nonce) + hex(sealed) };
  }

  function address(text) {
    text = String(text || "").trim().replace(/\/+$/, "");
    if (text && !/^https?:\/\//i.test(text)) { text = "https://" + text; }
    return text;
  }

  async function send(block, button) {
    var status = block.querySelector("[data-status]");
    var service = block.getAttribute("data-connect");
    var data = { v: 1, service: service };
    var inputs = block.querySelectorAll("[data-field]");
    for (var i = 0; i < inputs.length; i++) {
      var field = inputs[i].getAttribute("data-field");
      var value = String(inputs[i].value || "").trim();
      if (!value && inputs[i].required) { status.textContent = "Fill in every box (the ones marked as optional can stay empty)."; inputs[i].focus(); return; }
      if (value) { data[field] = field === "server" ? address(value) : value; }
    }
    if (!subtle) { status.textContent = "This browser can't lock it (it needs a secure https:// page)."; return; }
    if (!kindles.length) { status.textContent = "None of your Kindles can take it yet."; return; }
    button.disabled = true;
    status.textContent = "Locking it for your Kindles…";
    try {
      var plain = encoder.encode(JSON.stringify(data));
      var offers = [];
      for (var k = 0; k < kindles.length; k++) { offers.push(await sealFor(kindles[k], service, plain)); }
      var res = await fetch(PREFIX + "/connect", { method: "POST", credentials: "same-origin",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": CSRF }, body: JSON.stringify({ service: service, offers: offers }) });
      var answer = await res.json().catch(function () { return {}; });
      if (!res.ok) {
        status.textContent = res.status === 403 ? "The page is out of date: reload it and try again." : "The hub didn't take it (" + (answer.error || res.status) + ").";
        return;
      }
      for (var j = 0; j < inputs.length; j++) { if (inputs[j].type === "password") { inputs[j].value = ""; } }
      var names = (answer.sent || []).map(function (n) { return "\u201c" + n + "\u201d"; }).join(" and ");
      status.textContent = "Sent to " + names + ". " + (answer.sent && answer.sent.length > 1 ? "Each connects" : "It connects")
        + " at its next check-in (when its Wi-Fi next comes on); its card under Kindles says how it went.";
    } catch (err) {
      status.textContent = "It couldn't be locked or sent: " + (err && err.message ? err.message : "an error") + ".";
    } finally {
      button.disabled = false;
    }
  }

  var blocks = document.querySelectorAll("[data-connect]");
  for (var b = 0; b < blocks.length; b++) {
    (function (block) {
      var button = block.querySelector("[data-send]");
      if (button) { button.addEventListener("click", function () { send(block, button); }); }
    })(blocks[b]);
  }
})();
