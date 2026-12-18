// The Play tab (gzhub/play.py): the games, played in a browser in the same rooms the Kindles play in.
// The hub works out every board (with the Kindle's rules); this only draws what it's told and sends what was tapped.
(function () {
  "use strict";
  var root = document.getElementById("play");
  if (!root) return;
  var prefix = root.getAttribute("data-prefix") || "", csrf = root.getAttribute("data-csrf") || "";
  var gameId = root.getAttribute("data-game");
  var state = null, busy = false, polling = 0, note = "";

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }
  function clear(e) { while (e.firstChild) e.removeChild(e.firstChild); }

  function ask(method, path, body) {
    var opts = { method: method, credentials: "same-origin", headers: {} };
    if (body) {
      opts.headers["Content-Type"] = "application/json";
      opts.headers["X-CSRF-Token"] = csrf;
      opts.body = JSON.stringify(body);
    }
    return fetch(prefix + path, opts).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (data) { return { ok: r.ok, status: r.status, data: data }; });
    });
  }

  // ------------------------------------------------------------ the list of games
  function showList() {
    ask("GET", "/play/api/rooms").then(function (r) {
      clear(root);
      if (!r.ok) { root.appendChild(el("p", "flash err", "Couldn't load the games.")); return; }
      var head = el("div", "userhead");
      head.appendChild(el("h1", null, "Play"));
      root.appendChild(head);
      root.appendChild(el("p", "note", "Play here in your browser with the people on this hub. Your games are the same ones your Kindle shows: start one here and go on there, or the other way round."));
      var start = el("div", "card pad");
      start.appendChild(el("h2", null, "Start a game"));
      var row = el("div", "tools playkinds");
      r.data.kinds.forEach(function (k) {
        var b = el("button", "kind", k.title);
        b.setAttribute("data-kind", k.kind);
        b.addEventListener("click", function () {
          if (busy) return;
          busy = true;
          ask("POST", "/play/api/start", { kind: k.kind }).then(function (s) {
            busy = false;
            if (s.ok) location.href = prefix + "/play/" + s.data.id;
            else flash(s.data.why || "That didn't work.");
          });
        });
        row.appendChild(b);
      });
      if (!r.data.kinds.length) row.appendChild(el("p", "note", "No games are turned on on this hub."));
      start.appendChild(row);
      start.appendChild(el("p", "note", "A new game is open to anyone on the hub: whoever joins first plays you."));
      root.appendChild(start);
      var going = r.data.rooms.filter(function (g) { return g.state !== "over" && (g.mine || g.can_join); });
      var done = r.data.rooms.filter(function (g) { return g.state === "over" && g.mine; });
      root.appendChild(roomList("Your games and open rooms", going, "Nothing going on. Start a game above."));
      if (done.length) root.appendChild(roomList("Finished lately", done, ""));
    });
  }

  function roomList(title, rooms, empty) {
    var card = el("div", "card pad");
    card.appendChild(el("h2", null, title));
    if (!rooms.length) { card.appendChild(el("p", "note", empty)); return card; }
    var list = el("ul", "rooms");
    rooms.forEach(function (g) {
      var li = el("li", g.my_turn ? "yours" : "");
      var a = el("a", null, g.title);
      a.href = prefix + "/play/" + g.id;
      li.appendChild(a);
      var who = g.players.join(", ");
      var what = g.state === "over" ? "over" : g.can_join ? "join " + g.by + "'s game" : g.my_turn ? "your turn" : g.players.length < 2 ? "waiting for someone to join" : "their turn";
      li.appendChild(el("span", "note", " · " + who + " · " + what));
      list.appendChild(li);
    });
    card.appendChild(list);
    return card;
  }

  function flash(text) {
    var old = root.querySelector(".flash");
    if (old) old.parentNode.removeChild(old);
    if (!text) return;
    var f = el("p", "flash err", text);
    f.setAttribute("role", "alert");
    root.insertBefore(f, root.firstChild);
  }

  // ------------------------------------------------------------ one game
  function load() {
    ask("GET", "/play/api/" + gameId).then(function (r) {
      if (!r.ok) { clear(root); root.appendChild(el("p", "flash err", (r.data && r.data.why) || "Couldn't load the game.")); return; }
      state = r.data;
      draw();
      poll();
    });
  }

  // Wait for the next event (the hub holds the question up to 25 seconds), then draw again.
  function poll() {
    var mine = ++polling;
    if (!state || state.state === "over") return;
    ask("GET", "/play/api/" + gameId + "?after=" + state.seq + "&wait=25").then(function (r) {
      if (mine !== polling) return;
      if (r.ok) {
        if (r.data.seq !== state.seq || r.data.state !== state.state) { state = r.data; draw(); }
        poll();
      } else {
        setTimeout(function () { if (mine === polling) poll(); }, 5000);
      }
    }, function () { setTimeout(function () { if (mine === polling) poll(); }, 5000); });
  }

  function send(part, body) {
    if (busy) return;
    busy = true;
    body.after = state.seq;
    ask("POST", "/play/api/" + gameId + part, body).then(function (r) {
      busy = false;
      if (r.ok) { state = r.data; note = ""; draw(); poll(); return; }
      note = (r.data && r.data.why) || "That didn't work.";
      ask("GET", "/play/api/" + gameId).then(function (s) { if (s.ok) state = s.data; draw(); poll(); });
    });
  }

  function others() {
    return state.players.filter(function (p) { return !p.me; }).map(function (p) { return p.name; });
  }

  function status() {
    var them = others().join(", ") || "someone";
    if (state.broken) return "A move in this game doesn't follow the rules here. Update GZreader and start a new game.";
    if (state.over) {
      if (state.resigned) return state.winner === 1 ? them + " gave up. You win!" : "You gave up. " + them + " wins.";
      if (state.winner === 1) return "The game is over. You win!";
      if (state.winner === 2) return "The game is over. " + them + " wins.";
      if (state.winner === 0) return "The game is over. A draw.";
      return "The game is over.";
    }
    if (!state.seat) return state.can_join ? "You can join this game." : "You're watching this game.";
    if (!state.full) return "Waiting for someone to join. Anyone on the hub can join from their Kindle or this page.";
    return state.my_turn ? "Your turn." : "Waiting for " + them + ".";
  }

  function draw() {
    clear(root);
    var head = el("div", "userhead");
    var back = el("a", "iconbtn", "‹");
    back.href = prefix + "/play";
    back.setAttribute("aria-label", "Back to the games");
    head.appendChild(back);
    head.appendChild(el("h1", null, state.title));
    root.appendChild(head);
    if (note) { var n = el("p", "flash err", note); n.setAttribute("role", "alert"); root.appendChild(n); }
    var card = el("div", "card pad playcard");
    var line = el("p", "status" + (state.my_turn ? " go" : ""), status());
    line.setAttribute("role", "status");
    line.setAttribute("aria-live", "polite");
    card.appendChild(line);
    var board = el("div", "playboard");
    board.setAttribute("data-board", state.kind);
    (BOARDS[state.kind] || function () {})(state, board);
    card.appendChild(board);
    var tools = el("div", "tools");
    if (state.can_join) {
      var j = el("button", null, "Join this game");
      j.addEventListener("click", function () {
        if (busy) return;
        busy = true;
        ask("POST", "/play/api/" + gameId + "/join", {}).then(function (r) {
          busy = false;
          if (r.ok) { state = r.data; note = ""; } else note = (r.data && r.data.why) || "That didn't work.";
          draw(); poll();
        });
      });
      tools.appendChild(j);
    }
    if (state.seat && !state.over && state.full) {
      var g = el("button", "plain", "Give up");
      g.addEventListener("click", function () {
        if (window.confirm("Give up this game? " + (others().join(", ") || "The other player") + " wins.")) send("/resign", {});
      });
      tools.appendChild(g);
    }
    if (tools.firstChild) card.appendChild(tools);
    root.appendChild(card);
    var who = el("div", "card pad");
    who.appendChild(el("h2", null, "Playing"));
    var ul = el("ul", "rooms");
    state.players.forEach(function (p) { ul.appendChild(el("li", null, p.me ? p.name + " (you)" : p.name)); });
    who.appendChild(ul);
    if (state.lines && state.lines.length) {
      who.appendChild(el("h3", null, "What happened"));
      var ol = el("ol", "plays");
      ol.setAttribute("reversed", "");
      state.lines.slice().reverse().forEach(function (l) { ol.appendChild(el("li", null, l.text)); });
      who.appendChild(ol);
    }
    root.appendChild(who);
  }

  // ------------------------------------------------------------ the boards
  var BOARDS = {};

  // Mancala: your pits along the bottom (1-6, left to right) and your store on the right; theirs along the top.
  BOARDS.mancala = function (s, board) {
    var p = s.pits;
    var t = el("div", "mancala");
    var theirs = el("div", "store left", p[13]);
    theirs.setAttribute("aria-label", "Their store: " + p[13]);
    t.appendChild(theirs);
    var mid = el("div", "rows");
    var top = el("div", "row top");
    for (var i = 13; i >= 8; i--) {
      var c = el("div", "pit" + (s.last === i ? " last" : ""), p[i - 1]);
      c.setAttribute("aria-label", "Their pit: " + p[i - 1]);
      top.appendChild(c);
    }
    var bottom = el("div", "row bottom");
    for (var j = 1; j <= 6; j++) {
      (function (pit) {
        var can = s.moves.indexOf(pit) >= 0;
        var b = el("button", "pit" + (s.last === pit ? " last" : ""), p[pit - 1]);
        b.setAttribute("data-pit", pit);
        b.setAttribute("aria-label", "Your pit " + pit + ": " + p[pit - 1] + (can ? ", sow from it" : ""));
        b.disabled = !can;
        b.addEventListener("click", function () { send("/move", { pit: pit }); });
        bottom.appendChild(b);
      })(j);
    }
    mid.appendChild(top);
    mid.appendChild(bottom);
    t.appendChild(mid);
    var mine = el("div", "store right", p[6]);
    mine.setAttribute("aria-label", "Your store: " + p[6]);
    t.appendChild(mine);
    board.appendChild(t);
    board.appendChild(el("p", "note", "Your pits are the bottom row and your store is on the right. Tap a pit to sow its stones."));
  };

  if (gameId) load(); else showList();
})();
