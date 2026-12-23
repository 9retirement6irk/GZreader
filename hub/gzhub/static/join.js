// The /join page (gzhub/play.py's join): someone without a Kindle types the code a player gave them, then their own
// name, and plays in this browser as that player's guest (gzhub/games.py's join_by_code). The guest links this browser
// is given are kept in it (localStorage, as play.js keeps them), so this page takes them back to their games, and a
// later code joins them as the same guest. A code in the address comes after the # (from a QR code), a part of the
// address a browser never sends.
(function () {
  "use strict";
  var root = document.getElementById("join");
  if (!root) return;
  var prefix = root.getAttribute("data-prefix") || "";

  // (the hub's pages as an app on the home screen: their worker, which only says so when the hub can't be reached
  // (static/sw.js); a browser takes it over https or on localhost alone, and anything else is left as it is)
  if ("serviceWorker" in navigator) {
    try { navigator.serviceWorker.register(prefix + "/sw.js", { scope: prefix + "/" }).catch(function () { /* (not over https: no worker) */ }); } catch (e) { /* (as above) */ }
  }
  var KEY = "gzhub guest links " + prefix;
  var MAX = 8;
  var step = "code", code = "", info = null, message = "", busy = false, mine = [];

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }
  function clear(e) { while (e.firstChild) e.removeChild(e.firstChild); }

  // ------------------------------------------------------------ the links this browser keeps
  function kept() {
    try {
      var list = JSON.parse(localStorage.getItem(KEY) || "[]");
      return Array.isArray(list) ? list.filter(function (x) { return typeof x === "string" && x; }).slice(0, MAX) : [];
    } catch (e) { return []; }
  }
  function keep(list) {
    try { localStorage.setItem(KEY, JSON.stringify(list.slice(0, MAX))); } catch (e) { /* (a browser that keeps nothing: the address still works) */ }
  }
  function remember(token) { keep([token].concat(kept().filter(function (x) { return x !== token; }))); }
  function forget(token) { keep(kept().filter(function (x) { return x !== token; })); }

  function answer(r) {
    return r.json().catch(function () { return {}; }).then(function (data) { return { ok: r.ok, status: r.status, data: data }; });
  }
  function send(body) {
    return fetch(prefix + "/join/api", { method: "POST", credentials: "omit", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) })
      .then(answer, function () { return { ok: false, status: 0, data: {} }; });
  }
  function gamesOf(token) {
    return fetch(prefix + "/play/guest/api/games", { credentials: "omit", headers: { "X-GZ-Guest-Link": token } })
      .then(answer, function () { return { ok: false, status: 0, data: {} }; });
  }
  function go(token) { location.href = prefix + "/play/guest#" + encodeURIComponent(token); }

  // ------------------------------------------------------------ the page
  function seats(n) { return n === 1 ? "1 seat left" : n + " seats left"; }

  function draw() {
    clear(root);
    var head = el("div", "userhead");
    head.appendChild(el("h1", null, "Join a game"));
    root.appendChild(head);
    if (message) {
      var m = el("p", "flash err", message);
      m.setAttribute("role", "alert");
      root.appendChild(m);
    }
    var card = el("div", "card pad joincard");
    var form = el("form");
    var input = el("input");
    input.type = "text";
    var button = el("button", null, step === "name" ? "Join" : "Next");
    if (step === "name") {
      card.appendChild(el("p", "joingame", info.host + "'s " + info.title + " game"));
      card.appendChild(el("p", "note", seats(info.left)));
      var label = el("label", null, "Your name, as the others will see it");
      input.maxLength = 30;
      input.autocomplete = "nickname";
      input.setAttribute("autocapitalize", "words");
      input.id = "joinname";
      label.htmlFor = "joinname";
      form.appendChild(label);
    } else {
      var said = el("label", null, "The code you were given");
      input.inputMode = "numeric";
      input.autocomplete = "one-time-code";
      input.maxLength = 11;
      input.placeholder = "123 456";
      input.value = code;
      input.className = "joincodein";
      input.id = "joincode";
      said.htmlFor = "joincode";
      form.appendChild(said);
    }
    var row = el("div", "tools");
    row.appendChild(input);
    row.appendChild(button);
    form.appendChild(row);
    form.addEventListener("submit", function (ev) {
      ev.preventDefault();
      if (busy) return;
      var value = input.value.trim();
      if (!value) return;
      if (step === "code") code = value;
      busy = true;
      button.disabled = true;
      send(step === "name" ? { code: code, name: value, known: kept() } : { code: code, known: kept() }).then(answered);
    });
    card.appendChild(form);
    if (step === "name") {
      var back = el("button", "plain", "Another code");
      back.type = "button";
      back.addEventListener("click", function () { step = "code"; info = null; message = ""; draw(); });
      card.appendChild(back);
    }
    root.appendChild(card);
    if (mine.length) root.appendChild(drawMine());
    root.appendChild(el("p", "note", "No account needed. Returning on a different browser or missing your games? Ask your host for a new private link."));
    input.focus();
  }

  // The guests this browser already is, with their games: a tap opens them.
  function drawMine() {
    var box = el("div", "card pad joinmine");
    box.appendChild(el("h2", null, "Your games here"));
    mine.forEach(function (m) {
      var going = m.games.filter(function (x) { return x.state !== "over"; }).length;
      var b = el("button", null, m.name + " · " + (going === 1 ? "1 game going" : going + " games going"));
      b.addEventListener("click", function () { go(m.token); });
      var row = el("div", "tools");
      row.appendChild(b);
      row.appendChild(el("span", "note", "as " + m.host + "'s guest"));
      box.appendChild(row);
    });
    var gone = el("button", "plain", "Not you? Forget them on this browser");
    gone.addEventListener("click", function () { keep([]); mine = []; draw(); });
    box.appendChild(gone);
    return box;
  }

  function answered(r) {
    busy = false;
    if (r.ok && r.data.joined && r.data.token) { remember(r.data.token); go(r.data.token); return; }
    if (r.ok && r.data.need_name) { info = r.data; step = "name"; message = ""; draw(); return; }
    message = (r.data && r.data.why) || "Couldn't reach the hub. Try again.";
    if (r.data && r.data.error === "bad_code") { step = "code"; info = null; }
    draw();
  }

  // Start: the guests this browser is (a link that has ended is forgotten); then a code from the address, if any.
  var tokens = kept();
  var asked = tokens.map(function (t) {
    return gamesOf(t).then(function (r) {
      if (r.ok && r.data && Array.isArray(r.data.games)) return { token: t, name: r.data.name, host: r.data.host, games: r.data.games };
      if (r.data && r.data.error === "no_link") forget(t);
      return null;
    });
  });
  Promise.all(asked).then(function (found) {
    mine = found.filter(function (x) { return x; });
    var given = decodeURIComponent((location.hash || "").replace(/^#/, "")).replace(/[^0-9]/g, "");
    if (given.length === 6) {
      code = given;
      busy = true;
      draw();
      send({ code: code, known: kept() }).then(answered);
      return;
    }
    draw();
  });
})();
