// The Play tab (gzhub/play.py): the games, played in a browser in the same rooms the Kindles play in.
// The hub works out every board (with the Kindle's rules); this only draws what it's told and sends what was tapped.
(function () {
  "use strict";
  var root = document.getElementById("play");
  if (!root) return;
  var prefix = root.getAttribute("data-prefix") || "", csrf = root.getAttribute("data-csrf") || "";
  var gameId = root.getAttribute("data-game"), soloKind = root.getAttribute("data-solo");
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
          var body = { kind: k.kind };
          if (k.seat_choices) {
            var n = parseInt(window.prompt("How many players? (" + k.seat_choices.join(", ") + ")", String(k.seat_choices[0])) || "", 10);
            if (k.seat_choices.indexOf(n) < 0) return;
            body.seats = n;
          }
          busy = true;
          ask("POST", "/play/api/start", body).then(function (s) {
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
      ask("GET", "/play/api/solo").then(function (so) {
        if (!so.ok) return;
        so.data.groups.forEach(function (g) {
          var card = el("div", "card pad");
          card.appendChild(el("h2", null, g.title));
          card.appendChild(el("p", "note", so.data.synced ? "On your own, the same puzzles as on your Kindle: play here or there and pick up where you left off." :
            "On your own. Your Kindle takes what you play here at its next check-in (Game board on, joined to this hub)."));
          var list = el("ul", "rooms solo");
          g.puzzles.forEach(function (p) {
            var li = el("li", p.going ? "yours" : "");
            var a = el("a", null, p.title);
            a.href = prefix + "/play/solo/" + p.kind;
            a.setAttribute("data-solo", p.kind);
            li.appendChild(a);
            li.appendChild(el("span", "note", " · " + (p.going ? "going on" : p.what) + (p.played ? " · " + p.wins + " of " + p.played + " won" : "")));
            list.appendChild(li);
          });
          card.appendChild(list);
          root.appendChild(card);
        });
      });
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
    if (state.can_join) return "You can join this game.";
    return state.status || "";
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
    if (state.may_resign) {
      var g = el("button", "plain", "Give up");
      g.addEventListener("click", function () {
        if (window.confirm("Give up this game?")) send("/resign", {});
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

  // Hangman: the word as it shows, the wrong letters, the figure; a letter to tap on your turn. Whoever started it
  // chooses the word first (the hub keeps it: no other Kindle or page ever has it).
  BOARDS.hangman = function (s, board) {
    if (s.choose) {
      var form = el("form", "wordform");
      var label = el("label", null, "Your word (or a few words), for the others to guess");
      label.setAttribute("for", "hmword");
      var input = el("input");
      input.id = "hmword";
      input.type = "text";
      input.maxLength = 24;
      input.autocomplete = "off";
      input.spellcheck = false;
      form.appendChild(label);
      form.appendChild(input);
      var go = el("button", null, "Choose this word");
      go.type = "submit";
      form.appendChild(go);
      form.addEventListener("submit", function (ev) { ev.preventDefault(); send("/word", { word: input.value }); });
      board.appendChild(form);
      board.appendChild(el("p", "note", "Only you and the hub know it. Letters A to Z, 3 to 24 characters."));
      return;
    }
    if (!s.chosen) return;
    var fig = el("div", "gallows");
    fig.setAttribute("aria-label", s.misses + " of " + s.max + " wrong letters");
    for (var k = 1; k <= 6; k++) fig.appendChild(el("span", "part p" + k + (s.misses >= k ? " on" : "")));
    board.appendChild(fig);
    var word = el("div", "hword");
    word.setAttribute("aria-label", "The word so far");
    for (var i = 0; i < s.show.length; i++) {
      var ch = s.show.charAt(i);
      var whole = s.word ? s.word.charAt(i) : "";
      if (ch === " ") word.appendChild(el("span", "gap"));
      else word.appendChild(el("span", "l" + (ch === "_" && whole ? " late" : ""), ch === "_" ? (whole && (s.over || s.chooser) ? whole : "") : ch));
    }
    board.appendChild(word);
    board.appendChild(el("p", "note", s.misses + " of " + s.max + " wrong letters" + (s.wrong ? ": " + s.wrong.split("").join(" ") : "")));
    if (s.chooser && s.word && !s.over) board.appendChild(el("p", "note", "Your word: " + s.word));
    var keys = el("div", "keys");
    "ABCDEFGHIJKLMNOPQRSTUVWXYZ".split("").forEach(function (letter) {
      var tried = s.tried.indexOf(letter) >= 0;
      var b = el("button", "key" + (tried ? (s.wrong.indexOf(letter) >= 0 ? " no" : " yes") : ""), letter);
      b.setAttribute("data-letter", letter);
      b.disabled = !s.my_turn || tried;
      b.addEventListener("click", function () { send("/move", { letter: letter }); });
      keys.appendChild(b);
    });
    board.appendChild(keys);
  };

  // Battleship: their sea above (tap a square to fire on your turn), your fleet below with their shots at it.
  var SHIPS = [[1, 5], [2, 4], [3, 3], [4, 3], [5, 2]];
  var proposal = null;
  function randomFleet() {
    var taken = {}, fleet = [];
    SHIPS.forEach(function (ship) {
      var cells;
      for (;;) {
        var down = Math.random() < 0.5, size = ship[1];
        var row = 1 + Math.floor(Math.random() * (down ? 11 - size : 10)), col = 1 + Math.floor(Math.random() * (down ? 10 : 11 - size));
        cells = [];
        for (var k = 0; k < size; k++) cells.push((row - 1 + (down ? k : 0)) * 10 + col + (down ? 0 : k));
        if (!cells.some(function (c) { return taken[c]; })) break;
      }
      cells.forEach(function (c) { taken[c] = true; });
      fleet.push({ id: ship[0], cells: cells });
    });
    return fleet;
  }
  function sea(title, cells, click) {
    var fig = el("figure", "sea");
    fig.appendChild(el("figcaption", null, title));
    var grid = el("div", "bsgrid");
    grid.appendChild(el("span", "h"));
    "ABCDEFGHIJ".split("").forEach(function (c) { grid.appendChild(el("span", "h", c)); });
    for (var r = 0; r < 10; r++) {
      grid.appendChild(el("span", "h", r + 1));
      for (var c = 0; c < 10; c++) {
        var at = r * 10 + c + 1, look = cells(at);
        var sq = el(click && look.can ? "button" : "span", "sq " + look.cls, look.mark || "");
        sq.setAttribute("data-at", at);
        sq.setAttribute("aria-label", "ABCDEFGHIJ".charAt(c) + (r + 1) + (look.label ? ": " + look.label : ""));
        if (click && look.can) (function (cell) { sq.addEventListener("click", function () { click(cell); }); })(at);
        grid.appendChild(sq);
      }
    }
    fig.appendChild(grid);
    return fig;
  }
  BOARDS.battleship = function (s, board) {
    var wrap = el("div", "seas");
    if (s.seat && !s.placed) {
      if (!proposal) proposal = randomFleet();
      var at = {};
      proposal.forEach(function (ship) { ship.cells.forEach(function (c) { at[c] = ship.id; }); });
      wrap.appendChild(sea("Your fleet", function (c) { return { cls: at[c] ? "ship" : "", label: at[c] ? "a ship" : "" }; }));
      board.appendChild(wrap);
      var tools = el("div", "tools");
      var shuffle = el("button", "plain", "Shuffle");
      shuffle.addEventListener("click", function () { proposal = randomFleet(); draw(); });
      var place = el("button", null, "Put to sea");
      place.addEventListener("click", function () { send("/fleet", { fleet: proposal }); });
      tools.appendChild(shuffle);
      tools.appendChild(place);
      board.appendChild(tools);
      return;
    }
    proposal = null;
    var last = s.last || {};
    wrap.appendChild(sea("Their sea · " + s.down + " of 5 sunk", function (c) {
      var o = s.out.charAt(c - 1), shown = s.revealed ? s.revealed[c - 1] : 0;
      var lastCls = last.mine && last.cell === c ? " last" : "";
      if (o === "o") return { cls: "miss" + lastCls, mark: "○", label: "a miss" };
      if (o !== ".") return { cls: "hit" + lastCls, mark: "✕", label: "a hit" };
      return { cls: shown ? "ship" : "", can: s.my_turn, label: shown ? "a ship" : "" };
    }, s.my_turn ? function (c) { send("/move", { at: c }); } : null));
    wrap.appendChild(sea("Your fleet · " + s.lost + " of 5 sunk", function (c) {
      var b = s.back.charAt(c - 1), ship = s.mine[c - 1];
      var lastCls = last.mine === false && last.cell === c ? " last" : "";
      if (b === "o") return { cls: "miss" + lastCls, mark: "○", label: "their miss" };
      if (b !== ".") return { cls: "hit ship" + lastCls, mark: "✕", label: "hit" };
      return { cls: ship ? "ship" : "", label: ship ? "a ship" : "" };
    }));
    board.appendChild(wrap);
  };

  // Bingo: your card (tap a number once it's called), the balls the hub has called. A line of five is your BINGO.
  var LINES = [];
  (function () {
    for (var r = 0; r < 5; r++) LINES.push([1, 2, 3, 4, 5].map(function (c) { return r * 5 + c; }));
    for (var c = 1; c <= 5; c++) LINES.push([0, 1, 2, 3, 4].map(function (k) { return c + 5 * k; }));
    LINES.push([1, 7, 13, 19, 25], [5, 9, 13, 17, 21]);
  })();
  function daubs() {
    var key = "gzplay-bingo-" + gameId, marks = { 13: true };
    try { var kept = JSON.parse(window.localStorage.getItem(key) || "[]"); kept.forEach(function (sq) { marks[sq] = true; }); } catch (e) { /* (not kept: this visit only) */ }
    return {
      marks: marks,
      save: function () { try { window.localStorage.setItem(key, JSON.stringify(Object.keys(marks).map(Number))); } catch (e) { /* (as above) */ } }
    };
  }
  var bingoMarks = null;
  BOARDS.bingo = function (s, board) {
    var calls = {};
    s.calls.forEach(function (n) { calls[n] = true; });
    var name = function (n) { return "BINGO".charAt(Math.floor((n - 1) / 15)) + " " + n; };
    if (s.calls.length) {
      var ball = el("div", "ball", name(s.calls[s.calls.length - 1]));
      ball.setAttribute("aria-label", "The last ball: " + name(s.calls[s.calls.length - 1]));
      board.appendChild(ball);
      if (s.calls.length > 1) board.appendChild(el("p", "note", "Before it: " + s.calls.slice(-6, -1).reverse().map(name).join(" · ")));
    }
    if (s.card) {
      if (!bingoMarks) bingoMarks = daubs();
      var marks = bingoMarks.marks;
      var grid = el("div", "bcard");
      "BINGO".split("").forEach(function (l) { grid.appendChild(el("span", "h", l)); });
      s.card.forEach(function (n, i) {
        var sq = i + 1;
        var b = el("button", "sq" + (marks[sq] ? " on" : ""), n === 0 ? "★" : n);
        b.setAttribute("data-sq", sq);
        b.setAttribute("aria-pressed", marks[sq] ? "true" : "false");
        b.setAttribute("aria-label", n === 0 ? "The free square" : name(n) + (marks[sq] ? ", daubed" : ""));
        b.disabled = s.over || n === 0;
        b.addEventListener("click", function () {
          if (!calls[n]) { note = name(n) + " hasn't been called."; draw(); return; }
          marks[sq] = !marks[sq];
          bingoMarks.save();
          note = "";
          var line = 0;
          LINES.forEach(function (l, k) { if (!line && l.every(function (x) { return marks[x]; })) line = k + 1; });
          if (line && marks[sq]) send("/claim", { line: line }); else draw();
        });
        grid.appendChild(b);
      });
      board.appendChild(grid);
    }
    if (s.can_call) {
      var call = el("button", null, s.call_label);
      call.addEventListener("click", function () { send("/call", {}); });
      var tools = el("div", "tools");
      tools.appendChild(call);
      board.appendChild(tools);
    }
    board.appendChild(el("p", "note", s.every ? "The hub calls a ball every " + s.every + " seconds. Tap a number on your card once it's called; five in a line is BINGO." :
      "Tap a number on your card once it's called; five in a line is BINGO."));
  };

  // Word Tiles: the board; your rack below. Tap a tile on your rack, then a square (a blank asks for its letter);
  // tap a tile you laid to take it back. Play sends the turn; the hub and every Kindle check it.
  var wt = { laid: [], pick: null, swap: null, key: "" };
  var LABEL = { TW: "3W", DW: "2W", TL: "3L", DL: "2L" };
  BOARDS.wordtiles = function (s, board) {
    // (what you laid stays while the board and your rack are the same: news that changes neither, such as someone's
    // first draw, doesn't take it away)
    var key = s.board + "|" + s.rack + "|" + s.my_turn;
    if (wt.key !== key) { wt = { laid: [], pick: null, swap: null, key: key }; }
    var held = s.rack.split("");
    wt.laid.forEach(function (t) { var k = held.indexOf(t.blank ? "?" : t.l); if (k >= 0) held.splice(k, 1); });
    var scores = el("ul", "wtscores");
    s.scores.forEach(function (p) {
      scores.appendChild(el("li", (p.turn ? "turn" : "") + (p.out ? " out" : ""), p.name + " · " + p.score));
    });
    board.appendChild(scores);
    var grid = el("div", "wtboard");
    var laidAt = {};
    wt.laid.forEach(function (t) { laidAt[t.i] = t; });
    var last = {};
    (s.last || []).forEach(function (i) { last[i] = true; });
    for (var i = 1; i <= 225; i++) {
      var ch = s.board.charAt(i - 1), mine = laidAt[i], bonus = s.bonus[String(i)];
      var cls = "sq" + (bonus ? " b" + bonus : "") + (i === 113 ? " star" : "") + (last[i] ? " last" : "");
      var cell;
      if (ch !== ".") {
        cell = el("span", cls + " wtile" + (ch === ch.toLowerCase() ? " blank" : ""), ch.toUpperCase());
        cell.appendChild(el("sub", null, ch === ch.toLowerCase() ? "" : s.values[ch] || ""));
      } else if (mine) {
        cell = el("button", cls + " wtile new" + (mine.blank ? " blank" : ""), mine.l);
        cell.setAttribute("aria-label", "Take back " + mine.l);
        (function (at) { cell.addEventListener("click", function () { wt.laid = wt.laid.filter(function (t) { return t.i !== at; }); draw(); }); })(i);
      } else if (s.my_turn && wt.pick !== null && !wt.swap) {
        cell = el("button", cls, bonus ? LABEL[bonus] : (i === 113 ? "★" : ""));
        (function (at) {
          cell.addEventListener("click", function () {
            var l = held[wt.pick], blank = l === "?";
            if (blank) {
              l = (window.prompt("Which letter is the blank?") || "").trim().toUpperCase();
              if (!/^[A-Z]$/.test(l)) return;
            }
            wt.laid.push({ i: at, l: l, blank: blank });
            wt.pick = null;
            draw();
          });
        })(i);
      } else {
        cell = el("span", cls, bonus ? LABEL[bonus] : (i === 113 ? "★" : ""));
      }
      cell.setAttribute("data-i", i);
      grid.appendChild(cell);
    }
    board.appendChild(grid);
    var rack = el("div", "wtrack");
    rack.setAttribute("aria-label", "Your rack");
    held.forEach(function (l, k) {
      var picked = wt.swap ? wt.swap[k] : wt.pick === k;
      var b = el("button", "wtile" + (picked ? " picked" : "") + (l === "?" ? " blank" : ""), l === "?" ? " " : l);
      if (l !== "?") b.appendChild(el("sub", null, s.values[l]));
      b.setAttribute("aria-label", (l === "?" ? "blank" : l) + (picked ? ", chosen" : ""));
      b.setAttribute("data-l", l);
      b.disabled = !s.my_turn;
      b.addEventListener("click", function () {
        if (wt.swap) wt.swap[k] = !wt.swap[k]; else wt.pick = wt.pick === k ? null : k;
        draw();
      });
      rack.appendChild(b);
    });
    board.appendChild(rack);
    if (s.my_turn) {
      var tools = el("div", "tools");
      var button = function (label, cls, fn) { var b = el("button", cls, label); b.addEventListener("click", fn); tools.appendChild(b); return b; };
      if (wt.swap) {
        button("Swap these", null, function () {
          var letters = held.filter(function (_l, k) { return wt.swap[k]; });
          if (letters.length) send("/swap", { letters: letters });
        });
        button("Cancel", "plain", function () { wt.swap = null; draw(); });
      } else {
        var go = button("Play", null, function () { send("/play", { tiles: wt.laid }); });
        go.disabled = !wt.laid.length;
        if (wt.laid.length) button("Take back", "plain", function () { wt.laid = []; draw(); });
        if (s.can_swap && !wt.laid.length) button("Swap…", "plain", function () { wt.swap = {}; draw(); });
        if (!wt.laid.length) button("Pass", "plain", function () { if (window.confirm("Pass this turn?")) send("/pass", {}); });
      }
      board.appendChild(tools);
      if (wt.swap) board.appendChild(el("p", "note", "Tap the tiles to put back in the bag, then Swap these."));
    }
    board.appendChild(el("p", "note", s.left + " tiles in the bag."));
  };

  // Mosaic: the trays and the middle; your board (rows on the left, the wall on the right, the floor below) and theirs.
  // Tap tiles of one kind on a tray or in the middle, then one of your rows or the floor.
  var mo = { pick: null, key: "" };
  function moColumn(kind, row) { return (kind - 1 + row - 1) % 5 + 1; }
  function moTile(kind, cls) {
    var t = el("span", "motile k" + kind + (cls ? " " + cls : ""));
    t.setAttribute("aria-hidden", "true");
    return t;
  }
  function moBoard(s, b, mine, title) {
    var box = el("div", "mob" + (mine ? " mine" : ""));
    box.appendChild(el("h3", null, title + " · " + b.score));
    var body = el("div", "mobody");
    var rows = el("div", "morows");
    for (var r = 1; r <= 5; r++) {
      var kind = b.rows[r - 1][0], count = b.rows[r - 1][1];
      var fits = mine && s.my_turn && mo.pick && count < r && (count === 0 || kind === mo.pick.kind) && b.wall.charAt((r - 1) * 5 + moColumn(mo.pick.kind, r) - 1) !== "1";
      var row = el(fits ? "button" : "div", "morow" + (fits ? " can" : ""));
      row.setAttribute("data-row", r);
      row.setAttribute("aria-label", "Row " + r + ": " + count + " of " + r + (count ? " " + s.kinds[kind - 1] : ""));
      for (var k = r; k >= 1; k--) row.appendChild(k <= count ? moTile(kind) : el("span", "moslot"));
      if (fits) (function (rr) { row.addEventListener("click", function () { send("/move", { from: mo.pick.from, kind: mo.pick.kind, row: rr }); }); })(r);
      rows.appendChild(row);
    }
    body.appendChild(rows);
    var wall = el("div", "mowall");
    for (var wr = 1; wr <= 5; wr++) {
      for (var wc = 1; wc <= 5; wc++) {
        var wk = (wc - wr + 10) % 5 + 1;
        wall.appendChild(moTile(wk, b.wall.charAt((wr - 1) * 5 + wc - 1) === "1" ? "on" : "ghost"));
      }
    }
    body.appendChild(wall);
    box.appendChild(body);
    var canFloor = mine && s.my_turn && mo.pick;
    var floor = el(canFloor ? "button" : "div", "mofloor" + (canFloor ? " can" : ""));
    floor.setAttribute("data-row", 0);
    floor.setAttribute("aria-label", "The floor: " + b.floor.length);
    [-1, -1, -2, -2, -2, -3, -3].forEach(function (cost, i) {
      var k = b.floor[i];
      var slot = k === undefined ? el("span", "moslot", cost) : k === 0 ? el("span", "motile marker", "1") : moTile(k);
      floor.appendChild(slot);
    });
    if (canFloor) floor.addEventListener("click", function () { send("/move", { from: mo.pick.from, kind: mo.pick.kind, row: 0 }); });
    box.appendChild(floor);
    return box;
  }
  BOARDS.mosaic = function (s, board) {
    var key = s.seq + "|" + s.my_turn;
    if (mo.key !== key) mo = { pick: null, key: key };
    var table = el("div", "motable");
    function source(from, tiles, label) {
      var src = el("div", from === 0 ? "momiddle" : "motray");
      src.setAttribute("aria-label", label);
      tiles.forEach(function (kind) {
        var picked = mo.pick && mo.pick.from === from && mo.pick.kind === kind;
        var t = el(s.my_turn ? "button" : "span", "motile k" + kind + (picked ? " picked" : ""));
        t.setAttribute("data-from", from);
        t.setAttribute("data-kind", kind);
        t.setAttribute("aria-label", s.kinds[kind - 1]);
        if (s.my_turn) t.addEventListener("click", function () { mo.pick = picked ? null : { from: from, kind: kind }; draw(); });
        src.appendChild(t);
      });
      return src;
    }
    s.trays.forEach(function (tray, i) { if (tray.length) table.appendChild(source(i + 1, tray, "Tray " + (i + 1))); });
    var middle = [];
    s.middle.forEach(function (n, k) { for (var j = 0; j < n; j++) middle.push(k + 1); });
    var mid = source(0, middle, "The middle");
    if (s.marker) mid.insertBefore(el("span", "motile marker", "1"), mid.firstChild);
    table.appendChild(mid);
    board.appendChild(el("p", "note", "Round " + s.round + (mo.pick ? ": now tap one of your rows, or the floor." : "")));
    board.appendChild(table);
    var boards = el("div", "moboards");
    boards.appendChild(moBoard(s, s.boards[0], !!s.seat, s.seat ? "You" : s.names[0]));
    boards.appendChild(moBoard(s, s.boards[1], false, s.names[1]));
    board.appendChild(boards);
  };

  // ------------------------------------------------------------ puzzles on your own (gzhub/solo.py)
  var solo = null, soloNote = "", soloBusy = false;
  function soloLoad() {
    ask("GET", "/play/api/solo/" + soloKind).then(function (r) {
      if (!r.ok) { clear(root); root.appendChild(el("p", "flash err", "Couldn't load the puzzle.")); return; }
      solo = r.data;
      soloDraw();
    });
  }
  function soloSend(act, body, then) {
    if (soloBusy) return;
    soloBusy = true;
    ask("POST", "/play/api/solo/" + soloKind + "/" + act, body || {}).then(function (r) {
      soloBusy = false;
      if (r.ok) { solo = r.data; soloNote = ""; if (then) then(r.data.result || {}); }
      else soloNote = (r.data && r.data.why) || "That didn't work.";
      soloDraw();
    });
  }
  function soloDraw() {
    clear(root);
    var head = el("div", "userhead");
    var back = el("a", "iconbtn", "‹");
    back.href = prefix + "/play";
    back.setAttribute("aria-label", "Back to the games");
    head.appendChild(back);
    head.appendChild(el("h1", null, solo.title));
    root.appendChild(head);
    if (soloNote) { var n = el("p", "flash err", soloNote); n.setAttribute("role", "alert"); root.appendChild(n); }
    var card = el("div", "card pad playcard");
    var board = el("div", "playboard");
    board.setAttribute("data-board", solo.kind);
    if (!solo.game) {
      card.appendChild(el("p", "status", solo.what));
      if (solo.lists === false) card.appendChild(el("p", "note", "This puzzle needs GZreader's word lists, which the hub downloads from GZreader's site."));
    } else {
      SOLO[solo.kind](solo, board, card);
    }
    card.appendChild(board);
    var tools = el("div", "tools");
    var fresh = el("button", solo.game && !solo.game.over ? "plain" : null, solo.game ? "New puzzle" : "Start");
    fresh.addEventListener("click", function () {
      if (solo.game && !solo.game.over && !window.confirm("Start a new one? This one is left unfinished.")) return;
      soloSend("new");
    });
    tools.appendChild(fresh);
    card.appendChild(tools);
    root.appendChild(card);
    if (solo.played) root.appendChild(el("p", "note", solo.wins + " won of " + solo.played + " played" + (solo.run ? " · " + solo.run + " in a row" : "")));
  }
  function wordForm(label, act, after) {
    var form = el("form", "wordform");
    var input = el("input");
    input.type = "text";
    input.autocomplete = "off";
    input.spellcheck = false;
    input.setAttribute("aria-label", label);
    input.placeholder = label;
    form.appendChild(input);
    var go = el("button", null, "Enter");
    go.type = "submit";
    form.appendChild(go);
    form.addEventListener("submit", function (ev) {
      ev.preventDefault();
      var word = input.value;
      soloSend(act, { word: word }, after);
    });
    setTimeout(function () { try { input.focus(); } catch (e) { /* (not shown) */ } }, 0);
    return form;
  }
  var SOLO = {};
  SOLO.wordguess = function (s, board, card) {
    var g = s.game;
    card.appendChild(el("p", "status" + (g.over ? "" : " go"), g.over ? (g.won ? "You got it: " + g.answer + "!" : "The word was " + g.answer + ".") : "Guess the five-letter word: " + (g.tries - g.guesses.length) + " tries left."));
    var grid = el("div", "fl");
    for (var i = 0; i < g.tries; i++) {
      var row = el("div", "flrow"), guess = g.guesses[i];
      for (var j = 0; j < 5; j++) {
        var m = guess ? guess.marks.charAt(j) : "";
        row.appendChild(el("span", "flsq" + (m === "g" ? " g" : m === "y" ? " y" : guess ? " n" : ""), guess ? guess.word.charAt(j) : ""));
      }
      grid.appendChild(row);
    }
    board.appendChild(grid);
    if (!g.over) board.appendChild(wordForm("Your guess", "guess"));
    var keys = el("div", "flkeys");
    "QWERTYUIOPASDFGHJKLZXCVBNM".split("").forEach(function (l) {
      var m = g.letters[l];
      keys.appendChild(el("span", "flkey" + (m === "g" ? " g" : m === "y" ? " y" : m === "." ? " n" : ""), l));
    });
    board.appendChild(keys);
  };
  var groupsPick = {};
  SOLO.groups = function (s, board, card) {
    var g = s.game;
    card.appendChild(el("p", "status" + (g.over ? "" : " go"), g.over ? (g.won ? "All four groups found!" : "Out of tries: here are the groups.") :
      "Find four groups of four. Mistakes: " + g.mistakes + " of " + g.allowed + "."));
    g.found.forEach(function (f) {
      var row = el("div", "gfound" + (f.found ? "" : " missed"));
      row.appendChild(el("b", null, f.title));
      row.appendChild(el("span", null, f.words.join(", ")));
      board.appendChild(row);
    });
    if (!g.over) {
      var grid = el("div", "gwords");
      g.left.forEach(function (w) {
        var b = el("button", "gword" + (groupsPick[w] ? " on" : ""), w);
        b.setAttribute("aria-pressed", groupsPick[w] ? "true" : "false");
        b.addEventListener("click", function () {
          if (groupsPick[w]) delete groupsPick[w]; else if (Object.keys(groupsPick).length < 4) groupsPick[w] = true;
          soloDraw();
        });
        grid.appendChild(b);
      });
      board.appendChild(grid);
      var tools = el("div", "tools");
      var go = el("button", null, "Submit");
      go.disabled = Object.keys(groupsPick).length !== 4;
      go.addEventListener("click", function () {
        soloSend("submit", { words: Object.keys(groupsPick) }, function (res) {
          groupsPick = {};
          if (res.wrong) soloNote = res.close ? "One away!" : "Not a group.";
        });
      });
      tools.appendChild(go);
      var sh = el("button", "plain", "Shuffle");
      sh.addEventListener("click", function () { soloSend("shuffle"); });
      tools.appendChild(sh);
      board.appendChild(tools);
    }
  };
  SOLO.hive = function (s, board, card) {
    var g = s.game;
    card.appendChild(el("p", "status go", g.rank + " · " + g.score + " points" + (g.next ? " · " + (g.next - g.score) + " to the next" : "") + (g.over ? " · finished" : "")));
    var hive = el("div", "hive");
    var order = [1, 2, 3, 0, 4, 5, 6];
    order.forEach(function (i) {
      var c = el("button", "cell" + (i === 0 ? " mid" : ""), g.letters.charAt(i).toUpperCase());
      c.addEventListener("click", function () { var inp = root.querySelector(".wordform input"); if (inp) { inp.value += g.letters.charAt(i); inp.focus(); } });
      hive.appendChild(c);
    });
    board.appendChild(hive);
    board.appendChild(wordForm("A word with the middle letter", "word", function (res) {
      soloNote = "";
      if (res.pangram) soloNote = "Every letter! +" + res.points;
    }));
    var sh = el("button", "plain", "Shuffle");
    sh.addEventListener("click", function () { soloSend("shuffle"); });
    var tools = el("div", "tools");
    tools.appendChild(sh);
    board.appendChild(tools);
    board.appendChild(el("p", "note", "Found " + g.found.length + " of " + g.count + ": " + (g.found.slice().sort().join(", ") || "none yet")));
  };
  SOLO.square = function (s, board, card) {
    var g = s.game;
    card.appendChild(el("p", "status" + (g.over ? "" : " go"), g.over ? (g.won ? "Solved in " + g.words.length + (g.words.length === 1 ? " word!" : " words!") : "It could be done with " + g.answer.join(" and ") + ".") :
      (12 - g.used.length) + " letters still to use" + (g.start ? "; the next word starts with " + g.start.toUpperCase() : "") + "."));
    var sq = el("div", "lsq");
    ["top", "right", "bottom", "left"].forEach(function (side, i) {
      var row = el("div", "lside " + side);
      g.sides[i].split("").forEach(function (ch) { row.appendChild(el("span", "lch" + (g.used.indexOf(ch) >= 0 ? " used" : ""), ch.toUpperCase())); });
      sq.appendChild(row);
    });
    board.appendChild(sq);
    board.appendChild(el("p", "note", "Words: " + (g.words.join(" → ") || "none yet")));
    if (!g.over) {
      board.appendChild(wordForm("A word from the square", "word"));
      var tools = el("div", "tools");
      if (g.words.length) { var u = el("button", "plain", "Take back the last word"); u.addEventListener("click", function () { soloSend("undo"); }); tools.appendChild(u); }
      var sol = el("button", "plain", "Solution");
      sol.addEventListener("click", function () { if (window.confirm("Show the solution? This square ends unsolved.")) soloSend("solution"); });
      tools.appendChild(sol);
      board.appendChild(tools);
    }
  };

  if (soloKind) soloLoad(); else if (gameId) load(); else showList();
})();
