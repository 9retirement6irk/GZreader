// The Play tab (gzhub/play.py): the games, played in a browser in the same rooms the Kindles play in.
// The hub works out every board (with the Kindle's rules); this only draws what it's told and sends what was tapped.
(function () {
  "use strict";
  var root = document.getElementById("play");
  if (!root) return;
  var prefix = root.getAttribute("data-prefix") || "", csrf = root.getAttribute("data-csrf") || "";

  // (the hub's pages as an app on the home screen: their worker, which only says so when the hub can't be reached
  // (static/sw.js); a browser takes it over https or on localhost alone, and anything else is left as it is)
  if ("serviceWorker" in navigator) {
    try { navigator.serviceWorker.register(prefix + "/sw.js", { scope: prefix + "/" }).catch(function () { /* (not over https: no worker) */ }); } catch (e) { /* (as above) */ }
  }
  var gameId = root.getAttribute("data-game"), soloKind = root.getAttribute("data-solo");
  // (a challenge's page: the puzzle it's of, played on the player's own copy: /play/api/challenge/<id>)
  var challengeId = root.getAttribute("data-challenge");
  function soloPath() { return challengeId ? "/play/api/challenge/" + challengeId : "/play/api/solo/" + soloKind; }
  var state = null, busy = false, polling = 0, note = "";
  // A guest without a Kindle (gzhub/play.py's guest page): what their link holds is after the #, which a browser never
  // sends in an address; it goes with each request instead. They see only their own games.
  var guestLink = root.getAttribute("data-guest") ? decodeURIComponent((location.hash || "").replace(/^#/, "")) : null;
  var guestInfo = null, codeMade = null, followSince = 0;
  // (the guest links this browser was given, kept in it: the /join page, static/join.js, takes them back to their
  // games, and joins a later code as the same guest)
  var KEPT = "gzhub guest links " + prefix;
  function keptLinks() {
    try {
      var list = JSON.parse(localStorage.getItem(KEPT) || "[]");
      return Array.isArray(list) ? list.filter(function (x) { return typeof x === "string" && x; }) : [];
    } catch (e) { return []; }
  }
  function keepLinks(list) {
    try { localStorage.setItem(KEPT, JSON.stringify(list.slice(0, 8))); } catch (e) { /* (a browser that keeps nothing: the address still works) */ }
  }

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }
  function clear(e) { while (e.firstChild) e.removeChild(e.firstChild); }

  function ask(method, path, body) {
    var opts = { method: method, credentials: guestLink !== null ? "omit" : "same-origin", headers: {} };
    if (guestLink !== null) {
      // (a guest's: the same questions, asked of the guest's part of the hub, with the link)
      opts.headers["X-GZ-Guest-Link"] = guestLink;
      path = path.replace(/^\/play\/api\//, "/play/guest/api/");
    }
    if (body) {
      opts.headers["Content-Type"] = "application/json";
      if (guestLink === null) opts.headers["X-CSRF-Token"] = csrf;
      opts.body = JSON.stringify(body);
    }
    return fetch(prefix + path, opts).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (data) { return { ok: r.ok, status: r.status, data: data }; });
    });
  }

  // ------------------------------------------------------------ the game board (gzhub/gameboard.py)
  // Laid out as a Kindle's (gzreader_gameboardscreen.lua): Keep playing, the invites, three tabs of games,
  // and Trophies, This week and Friends at the foot. A card opens the game's sheet: Continue, a new game,
  // the game's rooms on the hub.
  var gb = null, gbTab = null;
  var SVG = "http://www.w3.org/2000/svg";
  function svg(tag, attrs, parent) {
    var e = document.createElementNS(SVG, tag);
    for (var k in attrs) if (Object.prototype.hasOwnProperty.call(attrs, k)) e.setAttribute(k, attrs[k]);
    if (parent) parent.appendChild(e);
    return e;
  }
  function svgText(parent, x, y, text, attrs) {
    var t = svg("text", attrs || {}, parent);
    t.setAttribute("x", x); t.setAttribute("y", y);
    t.textContent = text;
    return t;
  }
  function remember(key, value) {
    try { if (value === undefined) return window.localStorage.getItem("gzhub-play-" + key); window.localStorage.setItem("gzhub-play-" + key, value); }
    catch (e) { return null; }
    return null;
  }

  // The small pictures on the cards: each game drawn as the Kindle draws its card (a 100 × 80 picture).
  var PIC = {};
  PIC.cross = function (g) {
    var dark = [1, 3, 5, 8, 10, 12, 15, 17, 19, 29, 31, 33, 36, 38, 40, 43, 45, 47];
    for (var r = 0; r < 7; r++) for (var c = 0; c < 7; c++) {
      var i = r * 7 + c;
      svg("rect", { x: 22 + c * 8, y: 8 + r * 9, width: 8, height: 9, fill: (r === 3 && c > 0 && c < 5) || dark.indexOf(i) < 0 ? "#fff" : "#111", stroke: "#111", "stroke-width": 0.8 }, g);
    }
    "BOOK".split("").forEach(function (ch, k) { svgText(g, 34 + k * 8, 42, ch, { "font-size": 7, "font-weight": 700, "text-anchor": "middle", fill: "#111" }); });
  };
  PIC.words = function (g) {
    var rows = ["GAMEBO", "RTWORD", "AXPUZL", "SEARCH", "ZLEFUN", "MQBOOK"];
    rows.forEach(function (row, r) { row.split("").forEach(function (ch, c) { svgText(g, 26 + c * 10, 14 + r * 11, ch, { "font-size": 8.5, "font-weight": 700, "text-anchor": "middle", fill: "#111" }); }); });
    svg("rect", { x: 19, y: 39.5, width: 63, height: 12, rx: 6, fill: "none", stroke: "#111", "stroke-width": 1.2 }, g);
    svg("rect", { x: 51, y: 4, width: 10, height: 37, rx: 5, fill: "none", stroke: "#111", "stroke-width": 1.2 }, g);
  };
  PIC.scramble = function (g) {
    "PUZZLE".split("").forEach(function (ch, k) {
      var x = 22 + k * 10, y = 34 + (k % 2 ? -3 : 3), t = svg("g", { transform: "rotate(" + (k % 2 ? 8 : -8) + " " + (x + 4) + " " + (y + 5) + ")" }, g);
      svg("rect", { x: x, y: y, width: 9, height: 10, rx: 1.5, fill: "#fff", stroke: "#111", "stroke-width": 1 }, t);
      svgText(t, x + 4.5, y + 8, ch, { "font-size": 7.5, "font-weight": 700, "text-anchor": "middle", fill: "#111" });
    });
  };
  PIC.wordtiles = function (g) {
    var colours = { 0: "#e8590c", 13: "#e64980", 14: "#a5d8ff", 19: "#1c7ed6" };
    for (var r = 0; r < 5; r++) for (var c = 0; c < 5; c++) svg("rect", { x: 28 + c * 9, y: 10 + r * 12, width: 9, height: 12, fill: colours[r * 5 + c] || "#fff", stroke: "#111", "stroke-width": 0.7 }, g);
    [[1, 0, "T"], [0, 1, "W"], [1, 1, "O"], [2, 1, "R"], [3, 1, "D"], [1, 2, "Y"]].forEach(function (t) {
      svg("rect", { x: 28.8 + t[0] * 9, y: 10.8 + t[1] * 12, width: 7.4, height: 10.4, rx: 1, fill: "#f7d98b", stroke: "#111", "stroke-width": 0.7 }, g);
      svgText(g, 32.5 + t[0] * 9, 19 + t[1] * 12, t[2], { "font-size": 7, "font-weight": 700, "text-anchor": "middle", fill: "#111" });
    });
  };
  PIC.hangman = function (g) {
    svg("path", { d: "M34 60 H58 M40 60 V12 H62 V18 M40 22 L48 12", fill: "none", stroke: "#111", "stroke-width": 2.4 }, g);
    svg("circle", { cx: 62, cy: 23, r: 5, fill: "none", stroke: "#111", "stroke-width": 1.8 }, g);
    svg("path", { d: "M62 28 V40 M55 34 L62 30 L69 34", fill: "none", stroke: "#111", "stroke-width": 1.8 }, g);
    for (var k = 0; k < 5; k++) svg("rect", { x: 30 + k * 9, y: 70, width: 6, height: 1.8, fill: "#111" }, g);
  };
  PIC.wordguess = function (g) {
    [["A", "#fff", "#888"], ["R", "#f0a202", "#111"], ["T", "#2b8a3e", "#fff"], ["T", "#2b8a3e", "#fff"], ["O", "#2b8a3e", "#fff"], ["T", "#2b8a3e", "#fff"]].forEach(function (t, k) {
      var x = 26 + (k % 3) * 17, y = 14 + Math.floor(k / 3) * 24;
      svg("rect", { x: x, y: y, width: 15, height: 20, rx: 2, fill: t[1], stroke: k === 1 ? "#111" : t[1] === "#fff" ? "#888" : t[1], "stroke-width": 1.2 }, g);
      svgText(g, x + 7.5, y + 15, t[0], { "font-size": 12, "font-weight": 700, "text-anchor": "middle", fill: t[2] });
    });
  };
  PIC.groups = function (g) {
    svg("rect", { x: 24, y: 6, width: 52, height: 16, rx: 3, fill: "#e8a100" }, g);
    for (var r = 0; r < 2; r++) for (var c = 0; c < 4; c++) {
      var on = (r === 0 && c === 1) || (r === 1 && c === 2), x = 21 + c * 15, y = 30 + r * 20;
      svg("rect", { x: x, y: y, width: 13, height: 16, rx: 3, fill: on ? "#111" : "#fff", stroke: "#111", "stroke-width": 1 }, g);
      svg("rect", { x: x + 3.5, y: y + 7.5, width: 6, height: 1.2, fill: on ? "#fff" : "#888" }, g);
    }
  };
  function hex(g, cx, cy, r, fill) {
    var pts = [];
    for (var k = 0; k < 6; k++) { var a = Math.PI / 3 * k; pts.push((cx + r * Math.cos(a)).toFixed(1) + "," + (cy + r * Math.sin(a)).toFixed(1)); }
    svg("polygon", { points: pts.join(" "), fill: fill, stroke: "#111", "stroke-width": 0.8 }, g);
  }
  PIC.hive = function (g) {
    var r = 9, w = r * 1.5, h = r * Math.sqrt(3);
    [[0, -1], [-1, -0.5], [1, -0.5], [-1, 0.5], [1, 0.5], [0, 1]].forEach(function (p) { hex(g, 50 + p[0] * w, 40 + p[1] * h, r, "#fff3bf"); });
    hex(g, 50, 40, r, "#e8a100");
  };
  PIC.square = function (g) {
    svg("rect", { x: 30, y: 12, width: 40, height: 52, fill: "#fff3bf", stroke: "#111", "stroke-width": 1.5 }, g);
    svg("path", { d: "M37 12 L70 41 M37 12 L30 53 M63 12 L56 64 L30 30 M44 64 L70 23", fill: "none", stroke: "#1c7ed6", "stroke-width": 1.5 }, g);
    [[37, 12, 1], [50, 12, 0], [63, 12, 1], [30, 30, 0], [30, 41, 0], [30, 53, 1], [70, 23, 1], [70, 41, 0], [70, 53, 0], [44, 64, 0], [56, 64, 1]].forEach(function (d) {
      svg("circle", { cx: d[0], cy: d[1], r: 3, fill: d[2] ? "#111" : "#fff", stroke: "#111", "stroke-width": 1 }, g);
    });
  };
  PIC.maze = function (g) {
    svg("rect", { x: 26, y: 8, width: 48, height: 64, fill: "#fff", stroke: "#111", "stroke-width": 1.8 }, g);
    svg("path", { d: "M26 20 H50 M62 8 V32 M38 20 V44 H56 M50 32 V44 M26 56 H44 V68 M56 44 V60 H74 M62 20 H74 M44 32 H38", fill: "none", stroke: "#111", "stroke-width": 1.8 }, g);
    svg("circle", { cx: 31, cy: 13, r: 2.6, fill: "#111" }, g);
    svg("rect", { x: 67, y: 64, width: 4, height: 4, fill: "#999" }, g);
  };
  PIC.meowdoku = function (g) {
    svg("use", { href: "#cat-1", x: 16, y: 3, width: 68, height: 68 }, g);
  };
  PIC.sudoku = function (g) {
    for (var k = 0; k <= 6; k++) {
      var w = k % 3 === 0 ? 1.8 : 0.6;
      svg("path", { d: "M" + (23 + k * 9) + " 10 V64 M23 " + (10 + k * 9) + " H77", stroke: "#111", "stroke-width": w }, g);
    }
    [[0, 0, "5"], [4, 0, "7"], [2, 1, "3"], [3, 2, "1"], [1, 3, "9"], [5, 4, "4"], [0, 5, "2"], [3, 5, "8"]].forEach(function (n) {
      svgText(g, 27.5 + n[0] * 9, 17.5 + n[1] * 9, n[2], { "font-size": 7, "font-weight": 700, "text-anchor": "middle", fill: "#111" });
    });
  };
  PIC.mosaic = function (g) {
    var fills = ["#2b8a3e", "#fff", "#e9ecef", "#e8a100", "#2b8a3e", "#e9ecef", "#e9ecef", "#e9ecef", "#2b8a3e"];
    fills.forEach(function (f, k) { svg("rect", { x: 26 + (k % 3) * 16, y: 10 + Math.floor(k / 3) * 20, width: 16, height: 20, fill: f, stroke: "#111", "stroke-width": 0.6 }, g); });
    svg("circle", { cx: 50, cy: 20, r: 5, fill: "none", stroke: "#7048e8", "stroke-width": 2.4 }, g);
    svg("rect", { x: 61, y: 15, width: 8, height: 9, fill: "#d6336c" }, g);
    for (var k = 0; k < 3; k++) svg("rect", { x: 28, y: 33 + k * 5, width: 12, height: 2.4, fill: "#fff" }, g);
    svg("path", { d: "M30 54 L38 62 M38 54 L30 62", stroke: "#9c6644", "stroke-width": 1.8 }, g);
  };
  PIC.mahjong = function (g) {
    [[30, 34, "dots"], [52, 38, "bamboo"], [40, 10, "red"]].forEach(function (t) {
      svg("rect", { x: t[0] + 3, y: t[1] + 3, width: 22, height: 28, rx: 3, fill: "#555" }, g);
      svg("rect", { x: t[0], y: t[1], width: 22, height: 28, rx: 3, fill: "#fff", stroke: "#111", "stroke-width": 1.2 }, g);
      if (t[2] === "red") svgText(g, t[0] + 11, t[1] + 20, "中", { "font-size": 14, "text-anchor": "middle", fill: "#111" });
      else if (t[2] === "dots") [[6, 8, "#1c7ed6"], [12, 14, "#c92a2a"], [6, 20, "#1c7ed6"], [16, 20, "#2b8a3e"]].forEach(function (d) { svg("circle", { cx: t[0] + d[0], cy: t[1] + d[1], r: 2.2, fill: d[2] }, g); });
      else { svg("rect", { x: t[0] + 13, y: t[1] + 4, width: 3, height: 9, fill: "#c92a2a" }, g); svg("rect", { x: t[0] + 7, y: t[1] + 15, width: 3, height: 9, fill: "#2b8a3e" }, g); }
    });
  };
  PIC.pattern = function (g) {
    [[28, 8, "#d0ebff", "#c92a2a", "#d6336c"], [52, 8, "#d3f9d8", "#c92a2a", "#5c940d"], [52, 38, "#ffa94d", "#e8590c", "#862e9c"]].forEach(function (t) {
      svg("rect", { x: t[0], y: t[1], width: 21, height: 26, rx: 3, fill: t[2], stroke: "#111", "stroke-width": 1 }, g);
      svg("rect", { x: t[0] + 4.5, y: t[1] + 6, width: 12, height: 14, fill: "#fff", stroke: t[3], "stroke-width": 2.2 }, g);
      svg("circle", { cx: t[0] + 10.5, cy: t[1] + 13, r: 3, fill: t[4] }, g);
    });
    svg("rect", { x: 28, y: 38, width: 21, height: 26, rx: 3, fill: "none", stroke: "#ccc", "stroke-width": 1 }, g);
  };
  PIC.triangles = function (g) {
    svg("polygon", { points: "55,8 55,52 72,52", fill: "#c92a2a", stroke: "#111", "stroke-width": 1.2 }, g);
    svg("polygon", { points: "40,62 55,52 68,62", fill: "#343a40", stroke: "#111", "stroke-width": 1.2 }, g);
    svg("path", { d: "M30 52 H72 M40 62 L30 52 M72 52 L68 62", fill: "none", stroke: "#111", "stroke-width": 1.2 }, g);
    [[55, 8], [55, 52], [72, 52], [30, 52], [40, 62], [68, 62]].forEach(function (d) { svg("circle", { cx: d[0], cy: d[1], r: 3.5, fill: "#fff", stroke: "#111", "stroke-width": 1.2 }, g); });
  };
  PIC.bingo = function (g) {
    "BINGO".split("").forEach(function (ch, c) { svgText(g, 30 + c * 10, 14, ch, { "font-size": 8, "font-weight": 700, "text-anchor": "middle", fill: "#e8590c" }); });
    for (var r = 0; r < 5; r++) for (var c = 0; c < 5; c++) {
      svg("rect", { x: 25 + c * 10, y: 18 + r * 11, width: 10, height: 11, fill: "#fff", stroke: "#111", "stroke-width": 0.7 }, g);
      if (r === c || (r === 2 && c === 2)) svg("circle", { cx: 30 + c * 10, cy: 23.5 + r * 11, r: 3.4, fill: "#e8590c" }, g);
    }
  };
  PIC.mancala = function (g) {
    svg("rect", { x: 12, y: 22, width: 76, height: 36, rx: 18, fill: "#9c6644", stroke: "#111", "stroke-width": 1.2 }, g);
    svg("rect", { x: 17, y: 28, width: 10, height: 24, rx: 5, fill: "#f0dcb8" }, g);
    svg("rect", { x: 73, y: 28, width: 10, height: 24, rx: 5, fill: "#f0dcb8" }, g);
    for (var r = 0; r < 2; r++) for (var c = 0; c < 4; c++) {
      svg("circle", { cx: 36 + c * 9.5, cy: 33 + r * 14, r: 4, fill: "#f0dcb8" }, g);
      if ((r + c) % 2) svg("circle", { cx: 36 + c * 9.5, cy: 33 + r * 14, r: 1.4, fill: "#1c7ed6" }, g);
    }
  };
  PIC.battleship = function (g) {
    for (var r = 0; r < 6; r++) for (var c = 0; c < 6; c++) svg("rect", { x: 26 + c * 8, y: 12 + r * 9, width: 8, height: 9, fill: "#a5d8ff", stroke: "#fff", "stroke-width": 0.8 }, g);
    svg("rect", { x: 34.5, y: 21.5, width: 23, height: 7, rx: 3.5, fill: "#495057" }, g);
    svg("rect", { x: 59.5, y: 39.5, width: 7, height: 23, rx: 3.5, fill: "#495057" }, g);
    [[46, 25], [63, 44]].forEach(function (h) { svg("circle", { cx: h[0], cy: h[1], r: 2.8, fill: "#c92a2a" }, g); });
    [[30, 52], [46, 43]].forEach(function (h) { svg("circle", { cx: h[0], cy: h[1], r: 1.4, fill: "#fff" }, g); });
  };
  PIC.fivedice = function (g) {
    var pips = { 1: [[0, 0]], 3: [[-1, -1], [0, 0], [1, 1]], 5: [[-1, -1], [1, -1], [0, 0], [-1, 1], [1, 1]], 6: [[-1, -1], [1, -1], [-1, 0], [1, 0], [-1, 1], [1, 1]] };
    [[22, 18, 5, "#fff"], [54, 10, 6, "#ffe066"], [40, 44, 3, "#fff"]].forEach(function (d) {
      svg("rect", { x: d[0], y: d[1], width: 26, height: 26, rx: 5, fill: d[3], stroke: "#111", "stroke-width": 1.4 }, g);
      pips[d[2]].forEach(function (q) { svg("circle", { cx: d[0] + 13 + q[0] * 7, cy: d[1] + 13 + q[1] * 7, r: 2.4, fill: "#111" }, g); });
    });
  };
  PIC.fourinarow = function (g) {
    svg("rect", { x: 17, y: 10, width: 66, height: 60, rx: 6, fill: "#1c5fa8", stroke: "#111", "stroke-width": 1.4 }, g);
    // (as a game just won: four of the red discs on a slant)
    var R = "#e03131", Y = "#ffd43b";
    var discs = { "3,0": Y, "3,1": R, "3,2": Y, "2,2": R, "3,3": R, "2,3": Y, "1,3": R, "3,4": Y, "2,4": R, "1,4": Y, "0,4": R };
    for (var r = 0; r < 4; r++) for (var c = 0; c < 5; c++) {
      svg("circle", { cx: 26 + c * 12, cy: 19 + r * 14, r: 4.6, fill: discs[r + "," + c] || "#fffdf8", stroke: "#111", "stroke-width": 0.9 }, g);
    }
  };
  PIC.dotsandboxes = function (g) {
    // (nine dots, some lines drawn, one box taken)
    svg("rect", { x: 30, y: 20, width: 20, height: 20, fill: "#ffe066" }, g);
    [[30, 20, 50, 20], [30, 20, 30, 40], [50, 20, 50, 40], [30, 40, 50, 40], [50, 40, 70, 40], [70, 40, 70, 60], [30, 60, 50, 60]].forEach(function (l) {
      svg("path", { d: "M" + l[0] + " " + l[1] + " L" + l[2] + " " + l[3], fill: "none", stroke: "#111", "stroke-width": 2.6, "stroke-linecap": "round" }, g);
    });
    svgText(g, 40, 34.5, "A", { "font-size": 12, "font-weight": 700, "text-anchor": "middle", fill: "#111" });
    for (var r = 0; r < 3; r++) for (var c = 0; c < 3; c++) svg("circle", { cx: 30 + c * 20, cy: 20 + r * 20, r: 3.4, fill: "#111" }, g);
  };
  PIC.checkers = function (g) {
    // (a corner of the board: pieces of both sides on the dark squares, one of them a king)
    svg("rect", { x: 18, y: 8, width: 64, height: 64, rx: 4, fill: "#efe6d5", stroke: "#111", "stroke-width": 1.4 }, g);
    for (var r = 0; r < 4; r++) for (var c = 0; c < 4; c++) {
      if ((r + c) % 2) svg("rect", { x: 18 + c * 16, y: 8 + r * 16, width: 16, height: 16, fill: "#4a5560" }, g);
    }
    [[0, 1, "#ffd43b"], [1, 2, "#ffd43b"], [2, 1, "#e03131"], [3, 0, "#e03131"], [3, 2, "#e03131"]].forEach(function (p) {
      svg("circle", { cx: 26 + p[1] * 16, cy: 16 + p[0] * 16, r: 5.6, fill: p[2], stroke: "#111", "stroke-width": 1.2 }, g);
    });
    svg("path", { d: "M39.2 50.6 l-0.7 -4.6 l2.1 1.9 l1.4 -3 l1.4 3 l2.1 -1.9 l-0.7 4.6 Z", fill: "#111" }, g);
  };
  PIC.tripoly = function (g) {
    svg("rect", { x: 15, y: 5, width: 42, height: 58, rx: 5, stroke: "#111", fill: "#fffdf8", "stroke-width": 2 }, g);
    svg("path", { d: "M36 17L47 34L36 51L25 34Z", fill: "#b32337" }, g);
    svg("circle", { cx: 63, cy: 51, r: 23, stroke: "#111", fill: "#ffda65", "stroke-width": 2 }, g);
    svg("circle", { cx: 63, cy: 51, r: 14, stroke: "#51361c", fill: "none", "stroke-width": 3, "stroke-dasharray": "8 3" }, g);
  };
  PIC.rummy = function (g) {
    [14, 36, 58].forEach(function (x, i) {
      svg("rect", { x: x, y: 5 + i * 9, width: 32, height: 50, rx: 4, stroke: "#111", fill: "#fffdf8", "stroke-width": 2 }, g);
      for (var j = 0; j <= i; j++) svg("circle", { cx: x + 10, cy: 17 + i * 9 + j * 13, r: 4, fill: "#b32337" }, g);
    });
  };
  PIC.gofish = function (g) {
    svg("path", { d: "M10 20L34 40L10 60Z", fill: "#153153" }, g);
    svg("ellipse", { cx: 58, cy: 40, rx: 29, ry: 24, fill: "#226aa3", stroke: "#111", "stroke-width": 2 }, g);
    svg("circle", { cx: 70, cy: 35, r: 5, fill: "#fff" }, g);
  };
  PIC.propertysets = function (g) {
    [27, 10, 27].forEach(function (y, i) {
      svg("rect", { x: 12 + 26 * i, y: y, width: 22, height: 69 - y, fill: ["#1e7699", "#204865", "#dd8536"][i], stroke: "#111" }, g);
      for (var j = y + 6; j < 61; j += 14) svg("rect", { x: 18 + i * 26, y: j, width: 10, height: 7, fill: "white" }, g);
    });
  };
  PIC.lastcard = function (g) {
    svg("rect", { x: 28, y: 9, width: 44, height: 62, rx: 5, stroke: "#111", fill: "#265483" }, g);
    svg("circle", { cx: 50, cy: 40, r: 12, fill: "#fffdf8" }, g);
  };

  PIC.mahjongturns = function (g) {
    PIC.mahjong(g);
    svg("path", { d: "M74 57h18l-6 -6m6 6l-6 6", stroke: "#111", "stroke-width": 3, fill: "none" }, g);
  };
  PIC.sharedcross = PIC.crossrace = PIC.cross;
  PIC.wordcoop = function (g) {
    PIC.words(g);
    [66, 82].forEach(function (cx) {
      svg("circle", { cx: cx, cy: 53, r: 6, fill: "#184d48", stroke: "#fff" }, g);
      svg("rect", { x: cx - 8, y: 60, width: 16, height: 12, rx: 5, fill: "#184d48", stroke: "#fff" }, g);
    });
  };
  PIC.wordrace = function (g) {
    PIC.words(g);
    svg("path", { d: "M73 46L63 62H73L68 75L88 56H78L84 46Z", fill: "#ffd43b", stroke: "#111" }, g);
  };
  PIC.sharedhive = function (g) {
    PIC.hive(g);
    svg("path", { d: "M76 63h16 M84 55v16", stroke: "#111", "stroke-width": 4 }, g);
  };
  PIC.crazyeights = function (g) {
    [28, 50].forEach(function (x, i) {
      svg("rect", { x: x, y: 9 + i * 9, width: 35, height: 51, rx: 4, stroke: "#111", fill: i ? "#fffdf8" : "#22538a" }, g);
      if (i) [36, 51].forEach(function (y) {
        svg("circle", { cx: x + 17, cy: y, r: 7.5, stroke: "#b32337", "stroke-width": 3, fill: "none" }, g);
      });
    });
  };
  PIC.propertylane = function (g) {
    // (a corner of the board: spaces round its edge, a house on one, and the dice)
    svg("rect", { x: 14, y: 6, width: 72, height: 68, rx: 3, fill: "#fffdf8", stroke: "#111", "stroke-width": 1.4 }, g);
    svg("path", { d: "M14 56 H86 M32 56 V74 M50 56 V74 M68 56 V74 M32 6 V56 M14 38 H32 M14 20 H32", fill: "none", stroke: "#111", "stroke-width": 1.2 }, g);
    [[32, "#22b8cf"], [50, "#22b8cf"], [68, "#fd7e14"]].forEach(function (b) { svg("rect", { x: b[0], y: 68, width: 18, height: 6, fill: b[1], stroke: "#111", "stroke-width": 0.8 }, g); });
    svg("path", { d: "M36 66 v-5 l5 -4 l5 4 v5 Z", fill: "#111" }, g);
    [[46, 18, 3], [62, 30, 5]].forEach(function (d) {
      svg("rect", { x: d[0], y: d[1], width: 16, height: 16, rx: 3, fill: "#fff", stroke: "#111", "stroke-width": 1.2 }, g);
      (d[2] === 3 ? [[-1, -1], [0, 0], [1, 1]] : [[-1, -1], [1, -1], [0, 0], [-1, 1], [1, 1]]).forEach(function (q) {
        svg("circle", { cx: d[0] + 8 + q[0] * 4, cy: d[1] + 8 + q[1] * 4, r: 1.5, fill: "#111" }, g);
      });
    });
  };
  PIC.categoryrush = function (g) {
    // (a list being filled in, and the round's letter on its tile)
    svg("rect", { x: 38, y: 9, width: 46, height: 62, rx: 5, fill: "#fff", stroke: "#111", "stroke-width": 1.4 }, g);
    [21, 33, 45, 57].forEach(function (y, i) {
      svg("path", { d: "M54 " + y + " H" + (i === 3 ? 64 : 76), fill: "none", stroke: i === 3 ? "#adb5bd" : "#111", "stroke-width": 2.2, "stroke-linecap": "round" }, g);
    });
    svg("rect", { x: 14, y: 22, width: 32, height: 32, rx: 7, fill: "#ffe066", stroke: "#111", "stroke-width": 1.6 }, g);
    svgText(g, 30, 46.5, "A", { "font-size": 24, "font-weight": 700, "text-anchor": "middle", fill: "#111" });
  };
  function picture(kind, cls) {
    var s = svg("svg", { viewBox: "0 0 100 80", "class": cls || "gbpic", "aria-hidden": "true", focusable: "false" });
    (PIC[kind] || function () {})(svg("g", {}, s));
    return s;
  }
  function playMark(cls) {
    var s = svg("svg", { viewBox: "0 0 24 24", "class": cls, "aria-hidden": "true", focusable: "false" });
    svg("path", { d: "M9 6.5 L18 12 L9 17.5 Z", fill: "currentColor" }, s);
    return s;
  }

  function showBoard() {
    ask("GET", "/play/api/board").then(function (r) {
      if (!r.ok) { clear(root); root.appendChild(el("p", "flash err", "Couldn't load the game board.")); return; }
      gb = r.data;
      var hash = (location.hash || "").replace("#", "");
      var card = cardOf(hash);
      gbTab = card ? card.tab : (gb.tabs.some(function (t) { return t.id === hash; }) ? hash : (remember("tab") || gb.tabs[0].id));
      if (!gb.tabs.some(function (t) { return t.id === gbTab; })) gbTab = gb.tabs[0].id;
      drawBoard();
      if (card) openSheet(card);
    });
  }
  // (a link to /play#<game> on this page: that game's sheet; /play#<tab>: that tab)
  window.addEventListener("hashchange", function () {
    if (!gb || gameId || soloKind || !location.hash) return;
    if (sheetBack) { sheetBack.parentNode.removeChild(sheetBack); sheetBack = null; document.removeEventListener("keydown", sheetKeys); }
    showBoard();  // (fetched again: the games may have moved on since)
  });
  function cardOf(kind) {
    for (var i = 0; gb && i < gb.games.length; i++) if (gb.games[i].kind === kind) return gb.games[i];
    return null;
  }

  function drawBoard() {
    clear(root);
    var b = el("div", "gb");
    var head = el("div", "gbhead");
    head.appendChild(el("span", "gbtitle", "Game board"));
    head.appendChild(el("span", "gbdate", gb.date));
    b.appendChild(head);
    // Keep playing: the games that are going, each a tap from its game
    var going = gb.going.map(cardOf);
    if (going.length) {
      var lab = el("div", "gblabel");
      lab.appendChild(el("h2", null, "Keep playing"));
      lab.appendChild(el("span", null, (going.length === 1 ? "1 going" : going.length + " going") + (going.length > gb.keep ? " · " + (going.length - gb.keep) + " more under the tabs" : "")));
      b.appendChild(lab);
      var keep = el("div", "gbkeep");
      going.slice(0, gb.keep).forEach(function (c) {
        var a = el("a", "gbk");
        a.href = prefix + (c.href || "/play#" + c.kind);
        a.setAttribute("data-keep", c.kind);
        if (!c.href) a.addEventListener("click", function (ev) { ev.preventDefault(); openSheet(c); });
        a.appendChild(picture(c.kind, "gbkpic"));
        var words = el("span", "gbkwords");
        words.appendChild(el("b", null, c.title));
        words.appendChild(el("span", null, c.note || "Going"));
        a.appendChild(words);
        a.appendChild(playMark("gbkplay"));
        keep.appendChild(a);
      });
      b.appendChild(keep);
    }
    // the invites to you
    if (gb.friends.invites) {
      var inv = el("button", "gbinv");
      inv.type = "button";
      inv.appendChild(el("b", null, gb.friends.invites === 1 ? "1 invite" : gb.friends.invites + " invites"));
      inv.appendChild(el("span", null, gb.friends.names.join(" · ")));
      inv.appendChild(el("i", null, "›"));
      inv.addEventListener("click", function () { openFriends(); });
      b.appendChild(inv);
    }
    // the tabs
    var tabs = el("div", "gbtabs");
    tabs.setAttribute("role", "tablist");
    tabs.setAttribute("aria-label", "Kinds of game");
    gb.tabs.forEach(function (t, n) {
      var on = t.id === gbTab;
      var tab = el("button", "gbtab" + (on ? " on" : ""));
      tab.type = "button";
      tab.id = "gbtab-" + t.id;
      tab.setAttribute("role", "tab");
      tab.setAttribute("aria-selected", on ? "true" : "false");
      tab.setAttribute("aria-controls", "gbcards");
      tab.setAttribute("data-tab", t.id);
      tab.tabIndex = on ? 0 : -1;
      tab.setAttribute("data-colour", t.id);
      tab.appendChild(el("span", null, t.title));
      tab.appendChild(el("small", null, t.count));
      tab.addEventListener("click", function () { showTab(t.id); });
      tab.addEventListener("keydown", function (ev) {
        var d = ev.key === "ArrowRight" ? 1 : ev.key === "ArrowLeft" ? -1 : 0;
        if (!d) return;
        ev.preventDefault();
        showTab(gb.tabs[(n + d + gb.tabs.length) % gb.tabs.length].id, true);
      });
      tabs.appendChild(tab);
    });
    b.appendChild(tabs);
    var cards = el("div", "gbcards");
    cards.id = "gbcards";
    cards.setAttribute("role", "tabpanel");
    cards.setAttribute("aria-labelledby", "gbtab-" + gbTab);
    cards.setAttribute("data-tab", gbTab);
    gb.games.filter(function (c) { return c.tab === gbTab && !c.parent; }).forEach(function (c) {
      var card = el("button", "gbcard" + (c.how === "started" ? " going" : "") + (c.how === "done" ? " done" : ""));
      card.type = "button";
      card.setAttribute("data-card", c.kind);
      if (c.badge) card.appendChild(el("span", "gbbadge" + (c.badge === "Your turn" ? " turn" : ""), c.badge));
      if (c.how === "started") card.appendChild(playMark("gbring"));
      card.appendChild(picture(c.kind));
      card.appendChild(el("b", null, c.title));
      if (c.note) card.appendChild(el("span", "gbnote", c.note));
      card.addEventListener("click", function () { openSheet(c); });
      cards.appendChild(card);
    });
    // (a swipe sideways: the next or the last tab, as on a Kindle)
    var x0 = null, y0 = null;
    cards.addEventListener("touchstart", function (ev) { if (ev.touches.length === 1) { x0 = ev.touches[0].clientX; y0 = ev.touches[0].clientY; } }, { passive: true });
    cards.addEventListener("touchend", function (ev) {
      if (x0 === null || !ev.changedTouches.length) return;
      var dx = ev.changedTouches[0].clientX - x0, dy = ev.changedTouches[0].clientY - y0;
      x0 = null;
      if (Math.abs(dx) < 60 || Math.abs(dx) < Math.abs(dy) * 1.5) return;
      var n = 0;
      gb.tabs.forEach(function (t, k) { if (t.id === gbTab) n = k; });
      showTab(gb.tabs[(n + (dx < 0 ? 1 : -1) + gb.tabs.length) % gb.tabs.length].id);
    });
    b.appendChild(cards);
    b.appendChild(foot());
    if (!gb.synced) b.appendChild(el("p", "gbsync", "Joined Kindles with Game board enabled sync at their next check-in."));
    root.appendChild(b);
  }
  function showTab(id, focus) {
    gbTab = id;
    remember("tab", id);
    drawBoard();
    if (focus) { var t = document.getElementById("gbtab-" + id); if (t) t.focus(); }
  }

  function foot() {
    var f = el("div", "gbfoot" + (gb.friends ? "" : " two"));
    // Trophies: how many won, the latest, and the next one's progress
    var tro = gb.trophies;
    var t = el("a", "gbtile gbtro");
    t.href = prefix + "/games";
    var th = el("div", "gbtilehead");
    th.appendChild(el("h3", null, "Trophies"));
    th.appendChild(el("span", null, "all " + tro.of + " ›"));
    t.appendChild(th);
    var row = el("div", "gbtrorow");
    var cup = svg("svg", { viewBox: "0 0 48 48", "class": "gbcup", "aria-hidden": "true", focusable: "false" });
    svg("circle", { cx: 24, cy: 24, r: 22, fill: "#fff3bf", stroke: "#111", "stroke-width": 2 }, cup);
    svg("path", { d: "M16 13 H32 V20 C32 26 28 29 24 29 C20 29 16 26 16 20 Z M16 15 H12 C12 21 15 22 17 22 M32 15 H36 C36 21 33 22 31 22 M24 29 V33 M18 36 H30 V33 H18 Z", fill: "#e8a100", stroke: "#8a5a00", "stroke-width": 1.4 }, cup);
    row.appendChild(cup);
    var words = el("div");
    var big = el("p", "gbbig");
    big.appendChild(el("b", null, tro.won));
    big.appendChild(el("span", null, " of " + tro.of + " won"));
    words.appendChild(big);
    words.appendChild(el("p", null, tro.latest ? "Latest: " + tro.latest : "None yet"));
    row.appendChild(words);
    t.appendChild(row);
    var next = el("div", "gbnext");
    var nl = el("p");
    nl.appendChild(el("span", null, tro.next ? "Next: " + tro.next.title : tro.won === tro.of ? "Every trophy won!" : "Next: finish a puzzle"));
    if (tro.next) nl.appendChild(el("span", null, tro.next.have + " of " + tro.next.need));
    next.appendChild(nl);
    var bar = el("div", "gbbar");
    var fill = el("i");
    fill.style.width = tro.next ? Math.round(100 * tro.next.have / tro.next.need) + "%" : "0";
    bar.appendChild(fill);
    next.appendChild(bar);
    t.appendChild(next);
    f.appendChild(t);
    // This week: the days running, and a square a day
    var wk = gb.week;
    var w = el("a", "gbtile gbweek");
    w.href = prefix + "/games";
    w.appendChild(el("h3", null, "This week"));
    var wb = el("p", "gbbig");
    wb.appendChild(el("b", null, wk.run));
    wb.appendChild(el("span", null, wk.run === 1 ? " day running" : " days running"));
    w.appendChild(wb);
    var days = el("div", "gbdays");
    days.setAttribute("aria-label", "Days played this week");
    wk.days.forEach(function (d) {
      var sq = el("span", "gbday" + (d.played ? " on" : "") + (d.future ? " later" : "") + (d.today ? " today" : ""));
      sq.appendChild(el("i"));
      sq.appendChild(el("small", null, d.letter));
      days.appendChild(sq);
    });
    w.appendChild(days);
    w.appendChild(el("p", "gbsmall", wk.total + " finished in all"));
    f.appendChild(w);
    // Friends: what waits on you, the invites, the leaderboard
    var fr = gb.friends;
    var fb = el("div", "gbtile gbfriends");
    var fh = el("button", "gbtilehead gbfriendshead");
    fh.type = "button";
    var ft = el("h3", null, "Friends");
    if (fr.waiting || fr.invites) ft.appendChild(el("i", "gbdot", ""));
    fh.appendChild(ft);
    fh.appendChild(el("span", null, "›"));
    fh.addEventListener("click", function () { openFriends(); });
    fb.appendChild(fh);
    fb.appendChild(el("p", fr.waiting ? "gbstrong" : null, fr.waiting === 0 ? "No games waiting" : fr.waiting === 1 ? "1 game waiting on you" : fr.waiting + " games waiting on you"));
    fb.appendChild(el("p", null, fr.invites === 1 ? "1 invite to you" : fr.invites ? fr.invites + " invites to you" :
      fr.open === 1 ? "1 open game you can join" : fr.open ? fr.open + " open games you can join" : "Invite someone on your hub"));
    var lb = el("a", "gbleader", "Leaderboard ›");
    lb.href = prefix + "/games";
    fb.appendChild(lb);
    f.appendChild(fb);
    return f;
  }

  // ------------------------------------------------------------ a game's sheet
  var sheetBack = null, sheetFrom = null;
  function closeSheet() {
    if (!sheetBack) return;
    sheetBack.parentNode.removeChild(sheetBack);
    sheetBack = null;
    document.removeEventListener("keydown", sheetKeys);
    if (location.hash) try { history.replaceState(null, "", location.pathname + location.search); } catch (e) { /* (an old browser) */ }
    if (sheetFrom && sheetFrom.focus) sheetFrom.focus();
  }
  function sheetKeys(ev) {
    if (ev.key === "Escape") { ev.preventDefault(); closeSheet(); return; }
    if (ev.key !== "Tab" || !sheetBack) return;
    var can = sheetBack.querySelectorAll("button, a[href], select, input");
    if (!can.length) return;
    var first = can[0], last = can[can.length - 1];
    if (ev.shiftKey && document.activeElement === first) { ev.preventDefault(); last.focus(); }
    else if (!ev.shiftKey && document.activeElement === last) { ev.preventDefault(); first.focus(); }
  }
  function sheet(title, standing) {
    closeSheet();
    sheetFrom = document.activeElement;
    sheetBack = el("div", "gbback");
    sheetBack.addEventListener("click", function (ev) { if (ev.target === sheetBack) closeSheet(); });
    var box = el("div", "gbsheet");
    box.setAttribute("role", "dialog");
    box.setAttribute("aria-modal", "true");
    box.setAttribute("aria-labelledby", "gbsheettitle");
    var head = el("div", "gbsheethead");
    var h = el("h2", null, title);
    h.id = "gbsheettitle";
    head.appendChild(h);
    var x = el("button", "gbclose", "✕");
    x.type = "button";
    x.setAttribute("aria-label", "Close");
    x.addEventListener("click", closeSheet);
    head.appendChild(x);
    box.appendChild(head);
    if (standing) box.appendChild(el("p", "gbstanding", standing));
    sheetBack.appendChild(box);
    document.body.appendChild(sheetBack);
    document.addEventListener("keydown", sheetKeys);
    return box;
  }
  function section(box, title) {
    box.appendChild(el("h3", "gbsection", title));
  }

  // A new game's choices: a theme (the word games), a level, a layout (Mahjong); then Start.
  // `o`: { kind, themed, levels, level, layouts, themes, season }; `done(body)` starts it.
  function newChoices(o, done) {
    var wrap = el("div", "gbnew");
    var body = {};
    if (o.themed) {
      var lab = el("label", null, "Theme");
      var sel = el("select");
      sel.id = "gbtheme-" + o.kind;
      lab.htmlFor = sel.id;
      (o.themes || []).forEach(function (t) {
        var op = el("option", null, t.id === "season" && o.season ? "This season (" + o.season + ")" : t.title);
        op.value = t.id;
        sel.appendChild(op);
      });
      sel.value = remember("theme-" + o.kind) || "season";
      if (!sel.value) sel.value = "season";
      wrap.appendChild(lab);
      wrap.appendChild(sel);
      body.theme = function () { remember("theme-" + o.kind, sel.value); return sel.value; };
    }
    function seg(name, items, kept) {
      var l = el("p", "gbseglabel", name);
      wrap.appendChild(l);
      var row = el("div", "gbseg");
      row.setAttribute("role", "radiogroup");
      row.setAttribute("aria-label", name);
      var chosen = kept;
      items.forEach(function (it) {
        var b = el("button", it.id === chosen ? "on" : "", it.title);
        b.type = "button";
        b.setAttribute("role", "radio");
        b.setAttribute("aria-checked", it.id === chosen ? "true" : "false");
        b.setAttribute("data-choice", it.id);
        b.addEventListener("click", function () {
          chosen = it.id;
          Array.prototype.forEach.call(row.children, function (c) {
            var on = c.getAttribute("data-choice") === chosen;
            c.className = on ? "on" : "";
            c.setAttribute("aria-checked", on ? "true" : "false");
          });
        });
        row.appendChild(b);
      });
      wrap.appendChild(row);
      return function () { return chosen; };
    }
    if (o.levels) {
      var lv = seg("Difficulty", [{ id: "easy", title: "Easy" }, { id: "normal", title: "Normal" }, { id: "hard", title: "Hard" }],
        remember("level-" + o.kind) || o.level || "normal");
      body.level = function () { var v = lv(); remember("level-" + o.kind, v); return v; };
    }
    if (o.layouts && o.layouts.length) body.layout = seg("Layout", o.layouts, (o.layouts[0] || {}).id);
    var go = el("button", "gbstart", o.label || "Start");
    go.type = "button";
    go.setAttribute("data-start", o.kind);
    go.addEventListener("click", function () {
      var out = {};
      for (var k in body) if (Object.prototype.hasOwnProperty.call(body, k)) out[k] = body[k]();
      done(out, go);
    });
    wrap.appendChild(go);
    return wrap;
  }

  function startSolo(kind, body, going, button) {
    if (going && !window.confirm("Start a new one? The game going is left unfinished.")) return;
    if (button) button.disabled = true;
    ask("POST", "/play/api/solo/" + kind + "/new", body).then(function (r) {
      if (r.ok) { location.href = prefix + "/play/solo/" + kind; return; }
      if (button) button.disabled = false;
      window.alert((r.data && r.data.why) || "That didn't work.");
    });
  }
  function startRoom(kind, seats, button, computer, theme) {
    var body = { kind: kind, computer: computer, theme: theme };
    if (seats) body.seats = seats;
    if (button) button.disabled = true;
    ask("POST", "/play/api/start", body).then(function (s) {
      if (s.ok) { location.href = prefix + "/play/" + s.data.id; return; }
      if (button) button.disabled = false;
      window.alert((s.data && s.data.why) || "That didn't work.");
    });
  }

  // Close a game (the owner, 2026-12-21: "close games from the your games menu"): one you started, or any of them
  // when you manage the hub (`may_close`). It's over for everyone, with nobody winning. `then(answer)`: once the hub
  // has answered (not when the question is answered no).
  var CLOSE_ASK = "Close this game? It ends for everyone, and nobody wins.";
  function closeGame(id, button, then, challenge) {
    if (!window.confirm(challenge ? "Close this challenge? It ends for everyone, and nobody wins." : CLOSE_ASK)) return;
    if (button) button.disabled = true;
    ask("POST", "/play/api/" + (challenge ? "challenge/" : "") + id + "/close", {}).then(function (r) {
      if (button) button.disabled = false;
      then(r);
    });
  }
  // …from a list on the game board (a card's sheet, Friends): the board is fetched again, and the list shown again.
  function closeKey(g, again, challenge) {
    var b = el("button", "gbroomclose", challenge ? "Close challenge" : "Close game");
    b.type = "button";
    b.setAttribute("data-close", g.id);
    b.setAttribute("aria-label", (challenge ? "Close the challenge: " : "Close the game: ") + g.who);
    b.addEventListener("click", function () {
      closeGame(g.id, b, function (r) {
        if (!r.ok) { window.alert((r.data && r.data.why) || "That didn't work."); return; }
        closeSheet();
        ask("GET", "/play/api/board").then(function (s) {
          if (!s.ok) return;
          gb = s.data;
          drawBoard();
          again();
        });
      }, challenge);
    });
    return b;
  }

  // Leave a game you're in (the owner, 2026-12-21: "any player should be able to close a game their in, it should say
  // leave game, and show a message that they are forfeiting"). The hub says of each game you're in whether you can
  // leave it and what leaving would be (`leave`: { how, said }; play.py's leave_plan): forfeit, and the other wins; out
  // of it, and it goes on; out of a room that hasn't begun. The question says so before anything is done.
  function leaveAsk(who, lv) {
    return "Leave this game" + (who && !/^waiting/.test(who) ? " with " + who : "") + "?\n\n" + lv.said;
  }
  function leaveGame(id, who, lv, button, then) {
    if (!window.confirm(leaveAsk(who, lv))) return;
    if (button) button.disabled = true;
    ask("POST", "/play/api/" + id + "/leave", {}).then(function (r) {
      if (button) button.disabled = false;
      then(r);
    });
  }
  // A game's keys in a list: Leave game on one you're in; Close game on one that's yours to close (when nobody else
  // is in it, that's all leaving would be: Close alone).
  function showsLeave(g) { return !!g.leave && !(g.may_close && g.leave.how === "close"); }
  // …from a list on the game board (a card's sheet, Friends): the board is fetched again, and the list shown again.
  function leaveKey(g, again) {
    var b = el("button", "gbroomclose gbroomleave", "Leave game");
    b.type = "button";
    b.setAttribute("data-leave", g.id);
    b.setAttribute("aria-label", "Leave the game: " + g.who);
    b.addEventListener("click", function () {
      leaveGame(g.id, g.who, g.leave, b, function (r) {
        if (!r.ok) { window.alert((r.data && r.data.why) || "That didn't work."); return; }
        closeSheet();
        ask("GET", "/play/api/board").then(function (s) {
          if (!s.ok) return;
          gb = s.data;
          drawBoard();
          again();
        });
      });
    });
    return b;
  }

  // ------------------------------------------------------------ challenges
  // One puzzle for everyone asked, each on their own, fastest wins (a Kindle's Challenge friends…). On a puzzle's
  // card: Challenge friends…, and the challenges of it you're in or asked to; each opens its own page.
  function challengeLine(g, title, again) {
    var li = el("li");
    var a = el("a", null, (title ? title + " challenge · " : "") + (g.invited ? g.by + " challenges you" : "with " + g.who));
    a.href = prefix + "/play/challenge/" + g.id;
    a.setAttribute("data-challenge-game", g.id);
    li.appendChild(a);
    var tail = el("span", "gbroomtail");
    tail.appendChild(el("span", g.invited || g.my_turn ? "gbturn" : "note", g.invited ? "Answer" : g.my_turn ? "Your go" : g.done + " of " + g.of + " done"));
    if (g.may_close) tail.appendChild(closeKey(g, again, true));
    li.appendChild(tail);
    return li;
  }
  function challengeParts(box, c) {
    // (none of it when the household has challenges turned off and there's none going)
    if (!c.challenges || !(c.can_challenge || c.challenges.length)) return;
    section(box, "Challenges");
    if (c.can_challenge && c.themed && c.how === "none") {
      box.appendChild(el("p", "note", "To challenge friends, start a game first to choose its theme: the challenge is made from its words."));
    } else if (c.can_challenge) {
      var tiles = el("div", "gbtiles");
      var b = el("button", "gbtilebtn gbchallengebtn");
      b.type = "button";
      b.setAttribute("data-challenge", c.kind);
      b.appendChild(el("b", null, "Challenge friends…"));
      b.appendChild(el("span", null, c.themed ? "The same puzzle, from the theme you're playing. Fastest wins" : "The same puzzle for each of you. Fastest wins"));
      b.addEventListener("click", function () { openChallenge(c); });
      tiles.appendChild(b);
      if (c.computer_time) {
        var pace = el("button", "gbtilebtn");
        pace.type = "button";
        pace.setAttribute("data-pace", c.kind);
        computerMark(pace);
        pace.appendChild(el("b", null, "Race the computer"));
        pace.appendChild(el("span", null, "Time to beat · " + c.computer_time));
        pace.addEventListener("click", function () {
          pace.disabled = true;
          ask("POST", "/play/api/challenge/start", { kind: c.kind, invite: [], computer: true }).then(function (s) {
            if (s.ok) { location.href = prefix + "/play/challenge/" + s.data.id; return; }
            pace.disabled = false;
            window.alert((s.data && s.data.why) || "That didn't work.");
          });
        });
        tiles.appendChild(pace);
      }
      box.appendChild(tiles);
    }
    if (c.challenges.length) {
      var list = el("ul", "gbrooms");
      c.challenges.forEach(function (g) {
        list.appendChild(challengeLine(g, null, function () { var card = cardOf(c.kind); if (card) openSheet(card); }));
      });
      box.appendChild(list);
    }
  }
  // Challenge friends…: tick who (people on the hub), then the hub makes the challenge with them asked.
  function openChallenge(c) {
    var box = sheet(c.title + " challenge", "The same puzzle for each of you. Fastest wins.");
    box.setAttribute("data-sheet", c.kind + "-challenge");
    var wait = el("p", "note", "Loading the people on your hub…");
    box.appendChild(wait);
    ask("GET", "/play/api/people?kind=challenge").then(function (r) {
      if (!r.ok) { wait.textContent = (r.data && r.data.why) || "Couldn't reach the hub."; return; }
      box.removeChild(wait);
      // (people with a place on the hub: someone playing as a guest, without a Kindle, has only the games they were asked to)
      var people = r.data.people.filter(function (p) { return !p.guest; }), chosen = {}, max = r.data.max || 1, boxes = [];
      section(box, "People on your hub");
      if (!people.length) { box.appendChild(el("p", "note", "Nobody else is on your hub yet.")); return; }
      var list = el("div", "gbpeople");
      people.forEach(function (p) {
        var label = el("label", "gbperson");
        var tick = el("input");
        tick.type = "checkbox";
        tick.value = String(p.id);
        tick.setAttribute("data-person", p.id);
        tick.addEventListener("change", function () { if (tick.checked) chosen[p.id] = p.name; else delete chosen[p.id]; update(); });
        label.appendChild(tick);
        label.appendChild(el("span", null, p.name));
        list.appendChild(label);
        boxes.push(tick);
      });
      box.appendChild(list);
      box.appendChild(el("p", "note", (people.length > max ? "Up to " + max + " people. " : "") +
        "They get the challenge on their Kindle, or here on the hub's Games page. Each plays in their own time; the clock starts with the first move."));
      var go = el("button", "gbstart");
      go.type = "button";
      box.appendChild(go);
      function update() {
        var names = Object.keys(chosen).map(function (k) { return chosen[k]; });
        boxes.forEach(function (t) { t.disabled = !t.checked && names.length >= max; });
        go.disabled = !names.length;
        go.textContent = !names.length ? "Choose who to challenge" : "Challenge " + (names.length > 1 ? names.slice(0, -1).join(", ") + " and " + names[names.length - 1] : names[0]);
      }
      go.addEventListener("click", function () {
        go.disabled = true;
        ask("POST", "/play/api/challenge/start", { kind: c.kind, invite: Object.keys(chosen).map(Number) }).then(function (s) {
          if (s.ok) { location.href = prefix + "/play/challenge/" + s.data.id; return; }
          go.disabled = false;
          window.alert((s.data && s.data.why) || "That didn't work.");
        });
      });
      update();
      var first = box.querySelector("input");
      if (first) first.focus();
    });
  }
  // (a room's line in a list: what it says of whose go it is, and Close when it's yours to close)
  function roomTail(li, g, again) {
    var tail = el("span", "gbroomtail");
    tail.appendChild(el("span", g.my_turn ? "gbturn" : "note", g.my_turn ? "Your turn" : g.can_join || g.invited ? "Join" : g.no_turns ? "Going" : "Their turn"));
    if (showsLeave(g)) tail.appendChild(leaveKey(g, again));
    if (g.may_close) tail.appendChild(closeKey(g, again));
    li.appendChild(tail);
  }

  // A game with people, on its card's sheet: the game going (a table game's own key: `key`), New game (an open game, or
  // with people asked), and your games of it on the hub. A game played on your own too (Five Letters) has both.
  function computerMark(button) {
    var mark = svg("svg", { viewBox: "0 0 32 32", width: 32, height: 32, "aria-hidden": "true" }, button);
    svg("path", { d: "M3 4H29V22H3Z M16 22V27 M10 27H22 M11 11V12 M21 11V12 M13 16H19",
      fill: "none", stroke: "currentColor", "stroke-width": 2.4, "stroke-linecap": "round", "stroke-linejoin": "round" }, mark);
  }

  function roomParts(box, c, key) {
    var mine = c.rooms.filter(function (g) { return !g.invited && !g.can_join; });
    var first = c.rooms.filter(function (g) { return g.my_turn; })[0] || mine[0];
    if (first && key) {
      var go = el("a", "gbcontinue");
      go.href = prefix + "/play/" + first.id;
      go.appendChild(playMark("gbcontmark"));
      go.appendChild(el("span", null, first.my_turn ? "Your turn" : "Continue"));
      box.appendChild(go);
    }
    if (c.what) box.appendChild(el("p", "gbwhat", c.what));
    section(box, key ? "New game" : "With people");
    if (c.off) box.appendChild(el("p", "note", "This game is turned off on this hub."));
    else {
      var tiles = el("div", "gbtiles");
      var preset;
      if (c.table_themes) {
        var wrap = el("div", "gbnew");
        var label = el("label", null, "Theme");
        preset = el("select");
        label.htmlFor = preset.id = "gbtheme-" + c.kind;
        c.table_themes.forEach(function (name) { preset.appendChild(el("option", null, name)); });
        var kept = remember("theme-" + c.kind);
        if (c.table_themes.indexOf(kept) >= 0) preset.value = kept;
        preset.addEventListener("change", function () { remember("theme-" + c.kind, preset.value); });
        wrap.appendChild(label);
        wrap.appendChild(preset);
        if (!guestLink && (c.kind === "lastcard" || c.kind === "propertysets")) {
          var make = el("a", null, "Manage card themes");
          make.href = prefix + "/card-themes";
          wrap.appendChild(make);
        }
        box.appendChild(wrap);
      }
      function selectedTheme() { return preset && preset.value; }
      var shared = c.kind === "crossrace" || c.kind === "sharedhive";
      var options = c.kind === "wordcoop" || c.kind === "sharedcross" ? ["team"] : c.kind === "sharedhive" ? ["team", "versus"] : ["versus"];
      options.forEach(function (mode) {
        var cpu = el("button", "gbtilebtn");
        cpu.type = "button";
        computerMark(cpu);
        cpu.setAttribute("data-computer", mode);
        cpu.appendChild(el("b", null, mode === "team" ? "With the computer" : "Against the computer"));
        cpu.appendChild(el("span", null, mode === "team" ? "Solve together" : shared ? "One point per answer" : "Private game"));
        cpu.addEventListener("click", function () { startRoom(c.kind, 2, cpu, mode, selectedTheme()); });
        tiles.appendChild(cpu);
      });
      var seats = c.seat_choices || [null];
      seats.forEach(function (n) {
        var b = el("button", "gbtilebtn");
        b.type = "button";
        b.setAttribute("data-kind", c.kind);
        if (n) b.setAttribute("data-seats", n);
        b.appendChild(el("b", null, n ? "Open game, " + n + " players" : "Open game"));
        b.appendChild(el("span", null, "Anyone on your hub can join"));
        b.addEventListener("click", function () { startRoom(c.kind, n, b, undefined, selectedTheme()); });
        tiles.appendChild(b);
      });
      var people = el("button", "gbtilebtn gbpeoplebtn");
      people.type = "button";
      people.setAttribute("data-people", c.kind);
      people.appendChild(el("b", null, "With people…"));
      people.appendChild(el("span", null, "Invite people on your hub, or people without a Kindle"));
      people.addEventListener("click", function () { openInvite(c, selectedTheme()); });
      tiles.insertBefore(people, tiles.querySelector("[data-kind]"));
      box.appendChild(tiles);
    }
    section(box, "On your hub");
    var list = el("ul", "gbrooms");
    if (!c.rooms.length) list.appendChild(el("li", "note", "No " + c.title + " games going with you."));
    c.rooms.forEach(function (g) {
      var li = el("li");
      var a = el("a", null, g.can_join ? "Join " + g.by + "'s game" : g.invited ? g.by + " invited you" : "With " + g.who);
      a.href = prefix + "/play/" + g.id;
      a.setAttribute("data-room", g.id);
      li.appendChild(a);
      // (a game without turns, such as Bingo or Five Letters with two: it's just going)
      roomTail(li, g, function () { var card = cardOf(c.kind); if (card) openSheet(card); });
      list.appendChild(li);
    });
    box.appendChild(list);
  }

  function openSheet(c) {
    var standing = [];
    if (c.how === "started") standing.push(c.room ? "You have a game going" : "You have a game going");
    if (c.theme) standing.push("theme: " + c.theme);
    if (c.how === "done") standing.push("Finished" + (c.theme ? "" : ""));
    var box = sheet(c.title, standing.join(" · "));
    box.setAttribute("data-sheet", c.kind);
    if (c.solo) {
      if (c.how === "started" || c.how === "chosen") {
        var cont = el("a", "gbcontinue");
        cont.href = prefix + c.href;
        cont.appendChild(playMark("gbcontmark"));
        cont.appendChild(el("span", null, "Continue"));
        box.appendChild(cont);
      }
      if (c.modes) {
        var tiles = el("div", "gbtiles");
        c.modes.forEach(function (kind) {
          var mode = cardOf(kind);
          var play = el("button", "gbtilebtn gbchallengebtn");
          play.type = "button";
          play.setAttribute("data-mode", mode.kind);
          play.appendChild(el("b", null, mode.title));
          play.appendChild(el("span", null, mode.badge || mode.what));
          play.addEventListener("click", function () { openSheet(mode); });
          tiles.appendChild(play);
        });
        box.appendChild(tiles);
      }
      section(box, "New game");
      box.appendChild(newChoices({ kind: c.kind, themed: c.themed, levels: c.levels, level: c.level, themes: gb.themes, season: gb.season,
        layouts: c.kind === "mahjong" ? gb.layouts : null, label: c.how === "none" && !c.themed ? "Start" : "Start a new game" },
        function (body, button) { startSolo(c.kind, body, c.how === "started", button); }));
      if (c.with_people) roomParts(box, c, false);
      challengeParts(box, c);
    } else roomParts(box, c, true);
    var links = el("div", "gblinks");
    var lb = el("a", null, "Leaderboard ›");
    lb.href = prefix + "/games";
    links.appendChild(lb);
    box.appendChild(links);
    var f = box.querySelector(".gbcontinue, .gbstart, .gbtilebtn, select");
    if (f) f.focus();
  }

  // Keep these controls outside the checkbox label so they never select a seat.
  function guestActions(person, remove) {
    var menu = el("details");
    menu.appendChild(el("summary", null, "Manage guest"));
    var note = el("p", "note", "Use Your games here on /join in the same browser. On another device, use a private link.");
    note.setAttribute("role", "status");
    var link = el("button", "plain", "New private link");
    var forget = el("button", "plain", "Remove guest");
    link.type = forget.type = "button";
    function run(action) {
      link.disabled = forget.disabled = true;
      ask("POST", "/play/api/people/guest", { who: person.id, action: action }).then(function (r) {
        link.disabled = forget.disabled = false;
        if (!r.ok) { note.textContent = r.data.why || "Reopen the game list and try again."; return; }
        if (action === "remove") { remove(); return; }
        note.textContent = "Share only with " + person.name + ". This opens all their games.";
        var address = el("input");
        address.type = "text";
        address.readOnly = true;
        address.setAttribute("aria-label", "Private guest link");
        address.value = r.data.url || location.origin + prefix + r.data.path;
        address.addEventListener("click", function () { address.select(); });
        var copy = el("button", "plain", "Copy link");
        copy.type = "button";
        copy.addEventListener("click", function () {
          address.select();
          if (navigator.clipboard && navigator.clipboard.writeText) {
            navigator.clipboard.writeText(address.value).then(function () { copy.textContent = "Copied"; },
              function () { copy.textContent = "Copy the selected text"; });
          } else copy.textContent = "Copy the selected text";
        });
        note.appendChild(address);
        note.appendChild(copy);
      }).catch(function () {
        link.disabled = forget.disabled = false;
        note.textContent = "Couldn't reach the hub. Try again.";
      });
    }
    link.addEventListener("click", function () { run("link"); });
    forget.addEventListener("click", function () {
      if (window.confirm("Remove " + person.name + " from your guests? This cancels their invites and revokes all their links.")) run("remove");
    });
    menu.appendChild(note);
    menu.appendChild(link);
    menu.appendChild(forget);
    return menu;
  }

  // New game with people, as a Kindle's New game with friends: people on the hub to ask (they answer on their Kindle, or
  // on this page on a phone or a computer), and seats for people without a Kindle, who join with a code (their game's
  // page makes it when it opens: #code).
  function openInvite(c, theme) {
    var box = sheet("New " + c.title + " game with people", null);
    box.setAttribute("data-sheet", c.kind + "-people");
    var wait = el("p", "note", "Loading the people on your hub…");
    box.appendChild(wait);
    ask("GET", "/play/api/people?kind=" + encodeURIComponent(c.kind)).then(function (r) {
      if (!r.ok) { wait.textContent = (r.data && r.data.why) || "Couldn't reach the hub."; return; }
      box.removeChild(wait);
      var max = r.data.max || 1, chosen = {}, extra = 0, pace = r.data.paces.length ? 3 : null;
      var count = el("p", "gbstanding");
      box.appendChild(count);
      section(box, "People on your hub");
      var boxes = [];
      if (!r.data.people.length) box.appendChild(el("p", "note", "Nobody else is on your hub yet."));
      else {
        var list = el("div", "gbpeople");
        r.data.people.forEach(function (p) {
          var label = el("label", "gbperson");
          var tick = el("input");
          tick.type = "checkbox";
          tick.value = String(p.id);
          tick.setAttribute("data-person", p.id);
          tick.addEventListener("change", function () { if (tick.checked) chosen[p.id] = p.name; else delete chosen[p.id]; update(); });
          label.appendChild(tick);
          label.appendChild(el("span", null, p.name + (p.guest ? " · your guest" : "")));
          if (p.guest) {
            var entry = el("div");
            entry.appendChild(label);
            entry.appendChild(guestActions(p, function () {
              delete chosen[p.id];
              boxes.splice(boxes.indexOf(tick), 1);
              entry.remove();
              update();
            }));
            list.appendChild(entry);
          } else list.appendChild(label);
          boxes.push(tick);
        });
        box.appendChild(list);
        box.appendChild(el("p", "note", "They get the invite on their Kindle, or here on the hub's Games page, on a phone too."));
      }
      section(box, "People without a Kindle");
      var step = el("div", "gbstepper");
      var less = el("button", "plain", "−");
      less.type = "button";
      less.setAttribute("aria-label", "One less");
      var shown = el("output", "gbextra", "0");
      shown.id = "gbextra";
      var more = el("button", "plain", "+");
      more.type = "button";
      more.setAttribute("aria-label", "One more");
      less.addEventListener("click", function () { if (extra > 0) { extra -= 1; update(); } });
      more.addEventListener("click", function () { extra += 1; update(); });
      step.appendChild(less);
      step.appendChild(shown);
      step.appendChild(more);
      box.appendChild(step);
      box.appendChild(el("p", "note", "Seats kept for them: they join on a phone or a computer with the game's code, and their own name. No account needed."));
      if (r.data.paces.length) {
        section(box, "A turn within");
        var limit = el("select");
        limit.id = "gbpace";
        [[1, "a day"], [3, "3 days"], [7, "a week"], ["", "no limit"]].forEach(function (one) {
          var o = el("option", null, one[1]);
          o.value = String(one[0]);
          o.selected = one[0] === pace;
          limit.appendChild(o);
        });
        limit.addEventListener("change", function () { pace = limit.value ? Number(limit.value) : null; });
        box.appendChild(limit);
      }
      var go = el("button", "gbstart");
      go.type = "button";
      box.appendChild(go);
      function update() {
        var names = Object.keys(chosen).map(function (k) { return chosen[k]; });
        var n = names.length + extra;
        count.textContent = "Up to " + max + " · " + n + " chosen";
        boxes.forEach(function (b) { b.disabled = !b.checked && n >= max; });
        more.disabled = n >= max;
        less.disabled = extra === 0;
        shown.textContent = String(extra);
        if (extra === 1) names.push("someone without a Kindle");
        else if (extra > 1) names.push(extra + " people without a Kindle");
        go.textContent = !n ? "Choose who to invite" : "Invite " + (names.length > 1 ? names.slice(0, -1).join(", ") + " and " + names[names.length - 1] : names[0]);
        go.disabled = !n;
      }
      go.addEventListener("click", function () {
        var ids = Object.keys(chosen).map(Number);
        go.disabled = true;
        ask("POST", "/play/api/start", { kind: c.kind, invite: ids, extra: extra, pace: pace, theme: theme }).then(function (s) {
          if (s.ok) { location.href = prefix + "/play/" + s.data.id + (extra ? "#code" : ""); return; }
          go.disabled = false;
          window.alert((s.data && s.data.why) || "That didn't work.");
        });
      });
      update();
      var first = box.querySelector("input, .gbstepper button");
      if (first) first.focus();
    });
  }

  function openFriends() {
    var box = sheet("Friends", (gb.friends.waiting ? gb.friends.waiting + " waiting on you" : "No games waiting") + " · " +
      (gb.friends.invites === 1 ? "1 invite" : gb.friends.invites + " invites"));
    var list = el("ul", "gbrooms");
    var any = false;
    gb.games.forEach(function (c) {
      (c.rooms || []).forEach(function (g) {
        any = true;
        var li = el("li");
        var a = el("a", null, c.title + " · " + (g.can_join ? "join " + g.by + "'s game" : g.invited ? g.by + " invited you" : "with " + g.who));
        a.href = prefix + "/play/" + g.id;
        li.appendChild(a);
        roomTail(li, g, openFriends);
        list.appendChild(li);
      });
      (c.challenges || []).forEach(function (g) {
        any = true;
        list.appendChild(challengeLine(g, c.title, openFriends));
      });
    });
    if (!any) list.appendChild(el("li", "note", "No games with anyone yet. Open a game from a table game's card, or invite someone from your Kindle."));
    box.appendChild(list);
    var links = el("div", "gblinks");
    var lb = el("a", null, "Leaderboard and rooms ›");
    lb.href = prefix + "/games";
    links.appendChild(lb);
    box.appendChild(links);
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
    followSince = 0;
    // (a game just made with seats for people without a Kindle, New game with people: its code at once)
    var wantCode = guestLink === null && location.hash === "#code";
    if (wantCode && history.replaceState) history.replaceState(null, "", location.pathname + location.search);
    ask("GET", "/play/api/" + gameId).then(function (r) {
      if (!r.ok) { clear(root); root.appendChild(el("p", "flash err", (r.data && r.data.why) || "Couldn't load the game.")); return; }
      state = r.data;
      draw();
      poll();
      if (wantCode && state.can_invite_guest) makeCode();
    });
  }

  // ------------------------------------------------------------ a guest without a Kindle
  // Their games (those they play in or are asked to), the one that wants them first; then that game as anyone's.
  function guestStart(id) {
    if (!guestLink) {
      clear(root);
      root.appendChild(el("p", "flash err", "This page needs the whole link you were sent: the part after the # is missing."));
      return;
    }
    ask("GET", "/play/api/games").then(function (r) {
      if (r.data && r.data.error === "no_link") keepLinks(keptLinks().filter(function (x) { return x !== guestLink; }));
      if (!r.ok) { clear(root); root.appendChild(el("p", "flash err", (r.data && r.data.why) || "Couldn't reach the hub.")); return; }
      keepLinks([guestLink].concat(keptLinks().filter(function (x) { return x !== guestLink; })));
      guestInfo = r.data;
      gameId = String(id || r.data.current);
      load();
    });
  }

  // Another game on this page: a guest's in place (their link is the page's), anyone else's at its own address.
  function openGame(id) {
    if (guestLink !== null) { polling++; state = null; note = ""; guestStart(id); window.scrollTo(0, 0); return; }
    location.href = prefix + "/play/" + id;
  }

  // After the end: wait for a game made after it (as a Kindle's table does), half an hour at most; then draw again.
  function follow(mine) {
    var a = state && state.again;
    if (!a || (a.next && !a.next.over)) return;
    if (!followSince) followSince = Date.now();
    if (Date.now() - followSince > 30 * 60 * 1000) return;
    ask("GET", "/play/api/" + gameId + "?follow=1&wait=25").then(function (r) {
      if (mine !== polling) return;
      if (r.ok) {
        if (r.data.again && r.data.again.next) { state = r.data; draw(); return; }
        follow(mine);
      } else {
        setTimeout(function () { if (mine === polling) follow(mine); }, 5000);
      }
    }, function () { setTimeout(function () { if (mine === polling) follow(mine); }, 5000); });
  }

  // Wait for the next event (the hub holds the question up to 25 seconds), then draw again.
  function poll() {
    var mine = ++polling;
    if (state && state.state === "over") return follow(mine);
    if (!state) return;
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
    if (state.can_join && (state.asked || guestLink !== null)) return state.by + " asks you to play " + state.title + ".";
    if (state.can_join) return "You can join this game.";
    return state.status || "";
  }

  // Join a game (yours to answer), then show it.
  function joinGame(id) {
    if (busy) return;
    busy = true;
    ask("POST", "/play/api/" + id + "/join", {}).then(function (r) {
      busy = false;
      if (r.ok) { openGame(id); return; }
      note = (r.data && r.data.why) || "That didn't work.";
      draw();
    });
  }

  // Say no to a game you're asked to; then what's left (a guest: their next game).
  function declineGame(id) {
    if (busy) return;
    busy = true;
    ask("POST", "/play/api/" + id + "/decline", {}).then(function (r) {
      busy = false;
      if (!r.ok) { note = (r.data && r.data.why) || "That didn't work."; draw(); return; }
      if (String(id) !== String(gameId)) { note = "You said no."; ask("GET", "/play/api/" + gameId).then(function (s) { if (s.ok) state = s.data; draw(); }); return; }
      if (guestLink !== null) { polling++; guestStart(); return; }
      location.href = prefix + "/play";
    });
  }

  // Play again (or another game) with the same people, after this one; someone asked first: their game, drawn.
  function playAgain(kind) {
    if (busy) return;
    busy = true;
    ask("POST", "/play/api/" + gameId + "/again", { kind: kind, theme: remember("theme-" + kind) }).then(function (r) {
      busy = false;
      if (r.ok) { openGame(r.data.id); return; }
      note = r.data && r.data.error === "next_taken" ? "" : (r.data && r.data.why) || "That didn't work.";
      ask("GET", "/play/api/" + gameId).then(function (s) { if (s.ok) state = s.data; draw(); poll(); });
    });
  }

  // The end of a game with people (state.again): an invite to the game made after it, that game, or Play again.
  var againCategory = null;
  function drawAgain() {
    var a = state.again, nx = a.next, end = el("div", "card pad again");
    if (!nx && !a.kinds.length) return null;
    var tools = el("div", "tools playkinds");
    if (nx && nx.asked && !nx.over) {
      end.appendChild(el("h2", null, nx.kind === state.kind ? nx.by + " wants to play again" : nx.by + " asks you to play " + nx.title));
      var play = el("button", null, "Play");
      play.addEventListener("click", function () { joinGame(nx.id); });
      var no = el("button", "plain", "No thanks");
      no.addEventListener("click", function () { declineGame(nx.id); });
      tools.appendChild(play);
      tools.appendChild(no);
    } else if (nx && (nx.playing || nx.mine) && !nx.over) {
      end.appendChild(el("h2", null, nx.mine ? "You asked to play " + nx.title + " again" : "You're playing " + nx.title + " again"));
      var go = el("button", null, "Open it");
      go.addEventListener("click", function () { openGame(nx.id); });
      tools.appendChild(go);
    } else {
      end.appendChild(el("h2", null, "Play again?"));
      end.appendChild(el("p", "note", "With " + a["with"].join(" and ")));
      var tabs = a.categories || [];
      var chosen = (againCategory && againCategory.game === state.id) ? againCategory.id : a.category;
      if (!tabs.some(function (t) { return t.id === chosen; }) && tabs.length) chosen = tabs[0].id;
      var bar = el("div", "again-tabs");
      var grid = el("div", "again-grid");
      function select(id) {
        againCategory = { game: state.id, id: id };
        var tab = tabs.filter(function (t) { return t.id === id; })[0];
        Array.prototype.forEach.call(bar.children, function (b) {
          b.setAttribute("aria-pressed", String(b.getAttribute("data-again-tab") === id));
        });
        Array.prototype.forEach.call(grid.children, function (b) {
          b.hidden = !!tab && tab.kinds.indexOf(b.getAttribute("data-again")) < 0;
        });
      }
      a.kinds.forEach(function (k) {
        var same = k.kind === state.kind;
        var b = el("button", same ? "again-same" : "plain", same ? "Play again" : k.title);
        b.setAttribute("data-again", k.kind);
        b.addEventListener("click", function () { playAgain(k.kind); });
        if (!same) b.insertBefore(picture(k.kind), b.firstChild);
        (same ? tools : grid).appendChild(b);
      });
      if (tabs.length > 1) {
        tabs.forEach(function (tab) {
          var b = el("button", "plain", tab.title);
          b.setAttribute("data-again-tab", tab.id);
          b.addEventListener("click", function () { select(tab.id); });
          bar.appendChild(b);
        });
        tools.appendChild(bar);
      }
      if (grid.children.length) {
        select(chosen);
        tools.appendChild(grid);
      }
    }
    end.appendChild(tools);
    return end;
  }

  // People without a Kindle: a code for this game (made here, not by a guest), typed with their own name on the hub's
  // /join page in any browser. Each is then a guest of yours with a link of their own, until the seats are taken.
  function spaced(code) { return code.slice(0, 3) + " " + code.slice(3); }
  function drawGuestInvite() {
    var box = el("div", "card pad guestinvite");
    box.appendChild(el("h2", null, "People without a Kindle?"));
    if (codeMade && codeMade.game === state.id) {
      box.appendChild(el("p", null, "On a phone or a computer, they go to"));
      box.appendChild(el("p", "joinaddr", codeMade.address.replace(/^https:\/\//, "")));
      box.appendChild(el("p", null, "and type the code"));
      box.appendChild(el("p", "joincode", spaced(codeMade.code)));
      box.appendChild(el("p", null, "then their own name. No account needed."));
      var tools = el("div", "tools");
      var copy = el("button", null, "Copy the link");
      copy.addEventListener("click", function () {
        var done = function () { copy.textContent = "Copied"; };
        var fallback = function () {
          var t = el("textarea");
          t.value = codeMade.url;
          document.body.appendChild(t);
          t.select();
          try { document.execCommand("copy"); done(); } catch (e) { /* (they can type the address and code) */ }
          document.body.removeChild(t);
        };
        if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(codeMade.url).then(done, fallback);
        else fallback();
      });
      tools.appendChild(copy);
      if (navigator.share) {
        var share = el("button", "plain", "Share…");
        share.addEventListener("click", function () {
          navigator.share({ title: state.title, text: "Play " + state.title + " with me: the code is " + spaced(codeMade.code), url: codeMade.url }).catch(function () {});
        });
        tools.appendChild(share);
      }
      box.appendChild(tools);
      box.appendChild(el("p", "note", "The link has the code in it. The code works for a day, until the game's seats are taken. Their phone or computer must reach this hub."));
      return box;
    }
    box.appendChild(el("p", "note", "Make a code: they type it, and their own name, in a browser to join this game. No account needed."));
    var make = el("button", null, "Make a code");
    make.addEventListener("click", makeCode);
    var row = el("div", "tools");
    row.appendChild(make);
    box.appendChild(row);
    return box;
  }
  function makeCode() {
    if (busy) return;
    busy = true;
    ask("POST", "/play/api/" + gameId + "/code", {}).then(function (r) {
      busy = false;
      if (!r.ok) { note = (r.data && r.data.why) || "That didn't work."; draw(); return; }
      var address = r.data.address || (location.origin + prefix + "/join");
      codeMade = { game: state.id, code: r.data.code, address: address, url: r.data.url || (location.origin + prefix + r.data.path) };
      note = "";
      draw();
      var card = root.querySelector(".guestinvite");
      if (card && card.scrollIntoView) card.scrollIntoView({ block: "nearest" });
    });
  }

  // A guest's games, when there's more than one going: a strip to switch between them.
  function guestStrip() {
    var bar = el("div", "guesthead");
    bar.appendChild(el("p", "note", "Hello " + guestInfo.name + ". You're playing as " + guestInfo.host + "'s guest."));
    var going = guestInfo.games.filter(function (x) { return x.state !== "over" || String(x.id) === String(gameId); });
    if (going.length > 1) {
      var list = el("div", "tools guestgames");
      going.forEach(function (x) {
        var b = el("button", String(x.id) === String(gameId) ? null : "plain", x.title + (x.asked ? " · asked" : x.my_turn ? " · your turn" : ""));
        b.addEventListener("click", function () { if (String(x.id) !== String(gameId)) openGame(x.id); });
        list.appendChild(b);
      });
      bar.appendChild(list);
    }
    return bar;
  }

  // ------------------------------------------------------------ a table the hub referees (gzhub/tables.py)
  // One drawing for every such game: the hub says what's on the table for this player (`areas`: dice, a score sheet,
  // text…) and what they may do (an area's `act`s, the `buttons`); the page draws it and sends back what was tapped,
  // with the table's number as it was seen (`rev`). What the player has picked for a button that asks (the dice kept
  // for Roll again) is kept here while the table hasn't moved on.
  var tablePick = { rev: -1, id: null, set: {} };
  function tableSend(t, act, pick) {
    var body = { act: act, rev: t.rev };
    if (pick !== undefined && pick !== null) body.pick = pick;
    send("/act", body);
  }
  function picked(t, area) {
    if (tablePick.rev !== t.rev || tablePick.id !== area.id) {
      tablePick = { rev: t.rev, id: area.id, set: {} };
      (area.dice || []).forEach(function (d, i) { if (d.held) tablePick.set[i] = true; });
    }
    return tablePick.set;
  }
  var PIPS = { 1: [4], 2: [0, 8], 3: [0, 4, 8], 4: [0, 2, 6, 8], 5: [0, 2, 4, 6, 8], 6: [0, 2, 3, 5, 6, 8] };
  function dieFace(v) {
    var face = el("span", "tdface");
    for (var i = 0; i < 9; i++) face.appendChild(el("i", (PIPS[v] || []).indexOf(i) >= 0 ? "on" : null));
    return face;
  }
  var AREAS = {};
  AREAS.dice = function (t, a, board) {
    var row = el("div", "tdice");
    var keep = a.pick ? picked(t, a) : {};
    a.dice.forEach(function (d, i) {
      var b = el(a.pick ? "button" : "span", "tdie" + (d.v ? "" : " blank") + ((a.pick ? keep[i] : d.held) ? " held" : ""));
      b.setAttribute("data-die", i);
      b.appendChild(dieFace(d.v));
      if (a.pick) {
        b.type = "button";
        b.setAttribute("aria-pressed", keep[i] ? "true" : "false");
        b.setAttribute("aria-label", "A " + d.v + (keep[i] ? ", kept" : ", to roll again"));
        b.addEventListener("click", function () { if (keep[i]) delete keep[i]; else keep[i] = true; draw(); });
        b.appendChild(el("small", null, keep[i] ? "Kept" : ""));
      } else b.setAttribute("aria-label", d.v ? "A " + d.v : "A die not rolled yet");
      row.appendChild(b);
    });
    board.appendChild(row);
    if (a.pick) board.appendChild(el("p", "note", "Tap the dice to keep. The others are rolled again."));
  };
  var endpoint = null;
  function raceGrid(t, a, board) {
    var grid = el("div", "wsgrid tletters"), n = a.cols, cells = [];
    grid.style.setProperty("--n", n);
    if (endpoint && (endpoint.game !== gameId || !a.act)) endpoint = null;
    function index(c) { return (c[1] - 1) * n + c[0] - 1; }
    function select(i) {
      var first = endpoint && endpoint.i;
      if (endpoint) cells[first].setAttribute("aria-pressed", "false");
      endpoint = null;
      if (first === null) {
        endpoint = { game: gameId, i: i };
        cells[i].setAttribute("aria-pressed", "true");
      } else if (first !== i) tableSend(t, a.act, [first, i]);
    }
    a.cells.split("").forEach(function (ch, i) {
      var cell = el(a.act ? "button" : "span", "wsc" + (a.marked.indexOf(i) >= 0 ? " found" : ""), ch);
      cell.setAttribute("data-x", i % n + 1);
      cell.setAttribute("data-y", Math.floor(i / n) + 1);
      if (a.act) {
        cell.type = "button";
        cell.setAttribute("data-cell", i);
        cell.setAttribute("aria-label", ch + " " + String.fromCharCode(65 + i % n) + (Math.floor(i / n) + 1));
        cell.setAttribute("aria-pressed", endpoint && endpoint.i === i ? "true" : "false");
        cell.addEventListener("click", function (ev) { if (ev.detail === 0) select(i); });
      }
      cells.push(cell);
      grid.appendChild(cell);
    });
    if (a.act) wordGestures(grid, cells, n, function (first, last) {
      endpoint = null;
      tableSend(t, a.act, [index(first), index(last)]);
    }, function (c) { select(index(c)); });
    board.appendChild(grid);
    var list = el("ul", "wslist");
    a.words.forEach(function (w) { list.appendChild(el("li", w.x ? "found" : "", w.word)); });
    board.appendChild(list);
  }
  AREAS.letters = function (t, a, board) {
    if (a.words) return raceGrid(t, a, board);
    var grid = el("div", "tletters");
    grid.style.gridTemplateColumns = "repeat(" + a.cols + ", minmax(0, 1fr))";
    if (endpoint && (endpoint.game !== gameId || !a.act)) endpoint = null;
    a.cells.split("").forEach(function (ch, i) {
      if (ch === "#") {
        grid.appendChild(el("span", "tlettercell blocked"));
        return;
      }
      var cell = el(a.act ? "button" : "span", "tlettercell" + (a.marked.indexOf(i) >= 0 ? " found" : ""), ch === "." ? "" : ch);
      if (a.act) {
        cell.type = "button";
        cell.setAttribute("data-cell", i);
        cell.setAttribute("aria-label", ch + " " + String.fromCharCode(65 + i % a.cols) + (Math.floor(i / a.cols) + 1));
        cell.setAttribute("aria-pressed", endpoint && endpoint.i === i ? "true" : "false");
        cell.addEventListener("click", function () {
          if (a.type === "crossgrid") { tableSend(t, a.act, i); return; }
          if (!endpoint) {
            endpoint = { game: gameId, i: i };
            cell.setAttribute("aria-pressed", "true");
            return;
          }
          var first = endpoint.i;
          endpoint = null;
          grid.children[first].setAttribute("aria-pressed", "false");
          if (first !== i) tableSend(t, a.act, [first, i]);
        });
      }
      grid.appendChild(cell);
    });
    board.appendChild(grid);
  };
  AREAS.crossgrid = AREAS.letters;
  var tableTile = null;
  AREAS.tiles = function (t, a, board) {
    var area = el("div", "mjboard");
    area.style.setProperty("--cols", a.cols);
    area.style.setProperty("--rows", a.rows);
    if (tableTile && (tableTile.game !== gameId || tableTile.rev !== t.rev)) tableTile = null;
    a.tiles.forEach(function (tile) {
      var active = tile.free && a.act;
      var b = el(active ? "button" : "span", "mjt" + (tile.free ? " free" : "") + (tile.s === "chars" ? " red" : ""));
      b.style.setProperty("--x", tile.x);
      b.style.setProperty("--y", tile.y);
      b.style.setProperty("--z", tile.z);
      b.setAttribute("data-tile", tile.id);
      if (tile.s) {
        mjFace(tile, b);
        b.setAttribute("aria-label", mjName(tile));
      } else b.setAttribute("aria-hidden", "true");
      if (active) {
        b.type = "button";
        if (tableTile && tableTile.id === tile.id) b.classList.add("picked");
        b.addEventListener("click", function () {
          if (!tableTile) {
            tableTile = { game: gameId, rev: t.rev, id: tile.id };
            b.classList.add("picked");
            return;
          }
          var first = tableTile.id;
          tableTile = null;
          area.querySelector(".picked").classList.remove("picked");
          if (first !== tile.id) tableSend(t, a.act, [first, tile.id]);
        });
      }
      area.appendChild(b);
    });
    board.appendChild(area);
  };
  // The printed mat, clockwise from Ten. Turn the lettering on the upper half,
  // but keep every chip count upright, including the pot in the middle.
  var suitPaths = {
    H: "M0 10C-3 6-10 2-10-4C-10-10-3-12 0-6C3-12 10-10 10-4C10 2 3 6 0 10Z",
    D: "M0-11L8 0 0 11-8 0Z",
    S: "M0-11C-3-7-10-3-10 2C-10 8-3 9-1 4Q-1 8-5 10H5Q1 8 1 4C3 9 10 8 10 2C10-3 3-7 0-11Z",
    C: "M-2-1A5.5 5.5 0 1 1 2-1A5.5 5.5 0 1 1 1 5Q1 8 5 11H-5Q-1 8-1 5A5.5 5.5 0 1 1-2-1Z"
  };
  function pip(g, code, x, y, size, edge) {
    svg("path", { d: suitPaths[code], transform: "translate(" + x + " " + y + ") scale(" + size + ")",
      stroke: edge ? "white" : "none", "stroke-width": .85 }, g);
  }
  function tripolyMat(a, board) {
    var root = svg("svg", { viewBox: "-200 -200 400 400", class: "tmat tripoly", role: "img",
      "font-weight": 700, "text-anchor": "middle", fill: "white" }, board);
    var values = a.cards.map(function (c) { return c.chips; }).concat([a.run, a.pair, a.kitty]);
    var labels = ["Ten", "Jack", "Queen", "King", "Ace", "8·9·10 one suit", "King–Queen", "Kitty"];
    root.setAttribute("aria-label", "Pot " + a.pot + ". " + labels.map(function (label, i) {
      return label + " " + values[i];
    }).join(", "));
    function chip(g, amount, transform) {
      var group = svg("g", { transform: transform, class: "chip" }, g);
      svg("circle", { r: 17, fill: amount ? "#ffc857" : "#315c49", stroke: "white", "stroke-width": 1.5 }, group);
      svg("circle", { r: 14, fill: "#fff9e5", stroke: "#513e22", "stroke-width": 2.5, "stroke-dasharray": "5 6" }, group);
      svgText(group, 0, 6, amount, { "font-size": amount >= 100 ? 12 : 18, fill: "#111" });
    }
    svg("circle", { r: 199, fill: "#144c36" }, root);
    svg("circle", { r: 193, fill: "#27653d", stroke: "white", "stroke-width": 3 }, root);
    svg("circle", { r: 81, fill: "#195337", stroke: "white", "stroke-width": 3 }, root);
    labels.forEach(function (label, i) {
      var angle = i * 45 - 67.5, flip = i >= 4 ? 180 : 0;
      var g = svg("g", { transform: "rotate(" + angle + ")" }, root);
      svg("path", { d: "M0 81V193", transform: "rotate(-22.5)", stroke: "white", "stroke-width": 3 }, g);
      var size = i === 6 ? 14 : i === 5 ? 16 : 20;
      svgText(g, 0, size * .34, i === 5 ? "ONE SUIT" : label.toUpperCase(), { "font-size": size,
        transform: "translate(0 " + (i === 7 ? 152 : 168) + ") rotate(" + flip + ")" });
      var mark = svg("g", { transform: "translate(0 139) rotate(" + flip + ")",
        fill: a.suit === "H" || a.suit === "D" ? "#ff172b" : "#111" }, g);
      if (i < 5) pip(mark, a.suit, 0, 0, 1.48, true);
      if (i === 5) svgText(mark, 0, 7, "8·9·10", { "font-size": 20, fill: "white" });
      if (i === 6) [-15, 15].forEach(function (x) { pip(mark, a.suit, x, 0, 1.3, true); });
      chip(g, values[i], "translate(0 105) rotate(" + -angle + ")");
    });
    svgText(root, 0, -10, "POT", { "font-size": 36 });
    chip(root, a.pot, "translate(0 26) scale(1.4)");
  }

  function portrait(g, rank) {
    svg("rect", { x: 27, y: 10, width: 46, height: 120, fill: "#fff4ce", stroke: "#172644", "stroke-width": 2 }, g);
    var half = svg("g", { stroke: "#101a30", "stroke-linejoin": "round", "stroke-width": 1.7 }, g);
    function path(fill, d) { svg("path", { fill: fill, d: d }, half); }
    path("#172c58", "M28 70V54L40 48H60L72 54V70Z");
    path("#e22b36", "M29 54L50 65 71 54V64L60 70H40L29 64Z");
    path("#ffcf50", "M33 51L50 61 67 51 62 48H38Z");
    path("#152242", "M32 52Q34 23 50 23Q66 23 68 52Z");
    path("#ffe0ae", "M38 29H62V41Q50 64 38 41Z");
    path("none", "M41 36H46M54 36H59M50 36L48 42H51M46 46H54");
    if (rank === "K") {
      path("#172644", "M38 40L50 48 62 40 59 53 50 59 41 53Z");
      path("#ffcf50", "M33 16L42 25 50 13 58 25 67 16 63 33H37Z");
      path("#ce2639", "M38 29H62V32H38Z");
    } else if (rank === "Q") {
      path("#ffcf50", "M34 24L44 27 50 14 56 27 66 24 62 33H38Z");
      svg("circle", { cx: 50, cy: 26, r: 4, fill: "#ce2639" }, half);
    } else {
      path("#ce2639", "M33 30Q26 15 53 17L68 26 62 32Z");
      path("#ffcf50", "M44 28Q30 8 25 16L32 26Z");
    }
    svg("g", { transform: "rotate(180 50 70)" }, g).appendChild(half.cloneNode(true));
  }
  function cardFace(card, c) {
    if (!c.act) card.setAttribute("role", "img");
    card.setAttribute("aria-label", c.t + " of " + c.suit);
    var g = svg("svg", { viewBox: "0 0 100 140", "aria-hidden": "true", "font-weight": 700,
      "text-anchor": "middle", fill: c.code === "H" || c.code === "D" ? "#c81029" : "#10151e" }, card);
    var corner = svg("g", {}, g);
    svgText(corner, 14, 26, c.t, { "font-size": c.t === "10" ? 21 : 28 });
    pip(corner, c.code, 14, 39, .88);
    svg("g", { transform: "rotate(180 50 70)" }, g).appendChild(corner.cloneNode(true));
    if (c.t === "A") return pip(g, c.code, 50, 70, 2.65);
    if (/^[JQK]$/.test(c.t)) return portrait(g, c.t);
    var n = Number(c.t), sides = n >= 9 ? [22, 54, 86, 118] : n >= 6 ? [22, 70, 118] : n >= 4 ? [22, 118] : [];
    var middle = { 2: [22, 118], 3: [22, 70, 118], 5: [70], 7: [46], 8: [46, 94], 9: [70], 10: [38, 102] };
    var size = n >= 9 ? .79 : .92;
    sides.forEach(function (y) {
      pip(g, c.code, 36, y, y > 70 ? -size : size);
      pip(g, c.code, 64, y, y > 70 ? -size : size);
    });
    (middle[n] || []).forEach(function (y) { pip(g, c.code, 50, y, y > 70 ? -size : size); });
  }
  function standardCard(card, c, fish) {
    // Go Fish groups cards by rank. The suit on the front is decorative.
    var i = "A23456789TJQK".indexOf(c.t === "10" ? "T" : c.t);
    cardFace(card, { t: c.t, suit: c.suit, act: c.act, code: fish ? "SHCD"[i % 4] : c.suit[0] });
    if (fish) {
      card.setAttribute("aria-label", c.t + " " + c.suit);
      card.appendChild(el("b", "fish-count", c.suit));
    }
  }
  AREAS.hand = function (t, a, board) {
    if (a.id === "tripoly" && a.mat) return tripolyMat(a, board);
    if (a.caption) board.appendChild(el("p", "note", a.caption));
    var hand = el("div", a.mat ? "tmat" : "thand");
    var fish = t.kind === "gofish";
    var classic = (fish || t.kind === "crazyeights" || t.kind === "rummy") && a.cards.length && a.cards[0].suit;
    if (classic || a.id === "tripoly") hand.classList.add("deck");
    if (classic) hand.classList.add("standard");
    if (fish && classic) hand.classList.add("fish");
    if (a.id === "tripoly") hand.classList.add("tripoly");
    if (a.upcard) {
      var top = el("div", "upcard");
      standardCard(top, a.upcard, false);
      board.appendChild(top);
    }
    var themed = (t.kind === "lastcard" || t.kind === "propertysets") && window.cardArt;
    if (themed) hand.classList.add("illustrated", t.kind);
    if (a.id === "discard") {
      hand.classList.add("tdiscard");
      hand.setAttribute("role", "group");
      hand.setAttribute("aria-label", "Top discard");
    }
    a.cards.forEach(function (c) {
      var card = el(c.act ? "button" : "span", "tcard");
      if (c.selected) card.classList.add("selected");
      if (c.suit === "Hearts" || c.suit === "Diamonds") card.classList.add("red");
      if (a.mat && c.chips === 0) card.classList.add("empty");
      if (c.act && typeof c.selected === "boolean") card.setAttribute("aria-pressed", String(c.selected));
      if (a.id === "tripoly") {
        cardFace(card, c);
      } else if (classic) {
        standardCard(card, c, fish);
      } else if (themed) {
        window.cardArt(card, c.t, c.suit, a.suits || [], t.kind === "lastcard", a);
      } else {
        var action = a.id === "discard" && /^(\d+) (.+)$/.exec(c.t);
        card.appendChild(el("strong", null, action ? action[1] : c.t));
        if (action) card.appendChild(el("b", null, action[2]));
        if (a.mat || c.suit) card.appendChild(el("span", null, a.mat ? String(c.chips) : c.suit));
      }
      if (c.act) {
        card.type = "button";
        card.setAttribute("data-act", c.act);
        card.addEventListener("click", function () { tableSend(t, c.act); });
      }
      hand.appendChild(card);
    });
    board.appendChild(hand);
  };
  AREAS.sheet = function (t, a, board) {
    var wrap = el("div", "tsheetwrap");
    var table = el("table", "tsheet");
    var head = el("tr");
    head.appendChild(el("th"));
    a.cols.forEach(function (c) { head.appendChild(el("th", (c.me ? "me" : "") + (c.turn ? " turn" : ""), c.me ? "You" : c.t)); });
    table.appendChild(head);
    a.rows.forEach(function (r, row) {
      var tr = el("tr", (r.bold ? "bold" : "") + (r.rule ? " rule" : ""));
      var heading = el("th", null, r.t);
      if (t.kind === "propertysets" && row < 4 && window.cardArt) {
        heading.style.borderLeft = "8px solid " + window.cardArt.districts[row];
      }
      tr.appendChild(heading);
      r.cells.forEach(function (c, i) {
        var td = el("td", a.cols[i] && a.cols[i].me ? "me" : null);
        if (c.act) {
          var b = el("button", "tscore", c.t);
          b.type = "button";
          b.setAttribute("data-act", c.act);
          b.setAttribute("aria-label", r.t + ": score " + c.t);
          b.addEventListener("click", function () { tableSend(t, c.act); });
          td.appendChild(b);
        } else td.textContent = c.t;
        tr.appendChild(td);
      });
      table.appendChild(tr);
    });
    wrap.appendChild(table);
    board.appendChild(wrap);
  };
  AREAS.text = function (t, a, board) { if (a.id !== "remaining") board.appendChild(el("p", "note", a.t)); };
  // A form to fill in (tables.py's "form": Category Rush). A row with `press` is a choice that goes round its values
  // at a tap; one with `max` is typed into. What's typed is kept here (formDraft), so a page drawn again loses
  // nothing, and goes to the hub as it's written, quietly: nobody else is told, and the page isn't drawn again for
  // it. The button that names the form (Done) sends all of it. A form with a clock (`left`) counts down; when the
  // time runs out the page asks for the table again, which is when the hub ends the round.
  var formDraft = { key: null, vals: {}, sent: {}, busy: false };
  var formClock = { of: null, ends: 0, timer: 0, asked: false };
  var formSoon = 0;
  var drawWaits = false;
  function formKey(a) { return gameId + ":" + (a.key || a.id || ""); }
  function formTyped(a) { return a.type === "form" && (a.rows || []).some(function (r) { return r.act && r.max; }); }
  function formNow() {
    var t = state && state.table;
    return (t && (t.areas || []).filter(function (a) { return formTyped(a) && formKey(a) === formDraft.key; })[0]) || null;
  }
  function formValue(a, i) {
    var v = formDraft.key === formKey(a) ? formDraft.vals[i] : undefined;
    return v !== undefined ? v : (a.rows[i].v || "");
  }
  function tableAgain() {
    ask("GET", "/play/api/" + gameId).then(function (s) { if (s.ok) { state = s.data; draw(); poll(); } });
  }
  // What's typed and not yet with the hub: one answer at a time.
  function formFlush() {
    var a = formNow();
    if (formDraft.busy || !a || a.local_only) return;
    var at = -1;
    a.rows.forEach(function (r, i) {
      if (at < 0 && r.act && r.max && formDraft.vals[i] !== undefined && formDraft.vals[i] !== formDraft.sent[i]) at = i;
    });
    if (at < 0) return;
    var text = formDraft.vals[at], key = formDraft.key;
    formDraft.busy = true;
    ask("POST", "/play/api/" + gameId + "/act", { act: a.rows[at].act, pick: text }).then(function (r) {
      if (formDraft.key !== key) return;
      formDraft.busy = false;
      if (r.ok) { formDraft.sent[at] = text; formFlush(); return; }
      tableAgain();  // (refused: the round has ended, most likely. The table as it is now.)
    }, function () { if (formDraft.key === key) formDraft.busy = false; });
  }
  // Is someone typing into a form the table still has? Then the page isn't drawn again under them (a phone would put
  // its keyboard away): it's drawn when they leave the box, or when the form has gone.
  function typing() {
    var at = document.activeElement;
    return !!(at && at.getAttribute && at.getAttribute("data-form-row") !== null && root.contains(at) && formNow());
  }
  // Leaving a box by pressing a button (Done) leaves it at the press's start, and a page drawn again then would take
  // the button from under the finger before the press ends: the press would do nothing. So while a finger or the
  // mouse is down the page that waits to be drawn goes on waiting, till just after the press is over.
  var pressing = false;
  function pressOver() {
    pressing = false;
    if (drawWaits) setTimeout(function () { if (drawWaits && !pressing) draw(); }, 60);
  }
  document.addEventListener("pointerdown", function () { pressing = true; }, true);
  document.addEventListener("pointerup", pressOver, true);
  document.addEventListener("pointercancel", pressOver, true);
  function clockText(ms) {
    var secs = Math.max(0, Math.ceil(ms / 1000));
    return Math.floor(secs / 60) + ":" + ("0" + (secs % 60)).slice(-2);
  }
  function clockTick() {
    var node = root.querySelector(".tclock b");
    if (!node || !formClock.ends) { clearInterval(formClock.timer); formClock.timer = 0; return; }
    var left = formClock.ends - Date.now();
    node.textContent = clockText(left);
    node.parentNode.classList.toggle("soon", left <= 30000);
    if (left <= 2500) formFlush();  // (what's typed, in before the time is up)
    if (left <= -1000 && !formClock.asked) { formClock.asked = true; tableAgain(); }
  }
  AREAS.form = function (t, a, board) {
    var box = el("div", "tform");
    box.setAttribute("data-form", a.id || "");
    if (formTyped(a) && formDraft.key !== formKey(a)) formDraft = { key: formKey(a), vals: {}, sent: {}, busy: false };
    if (a.head || typeof a.left === "number") {
      var top = el("div", "tformhead");
      if (a.head) {
        var big = el("span", "tletter", a.head);
        big.setAttribute("role", "img");
        big.setAttribute("aria-label", "The letter " + a.head);
        top.appendChild(big);
      }
      if (typeof a.left === "number") {
        // (the time left is the hub's, counted from when this table came: not from each drawing of it)
        if (formClock.of !== t) { formClock.of = t; formClock.ends = Date.now() + a.left * 1000; formClock.asked = false; }
        var clock = el("span", "tclock");
        clock.appendChild(el("b", null, clockText(formClock.ends - Date.now())));
        clock.appendChild(document.createTextNode(" left"));
        if (formClock.ends - Date.now() <= 30000) clock.classList.add("soon");
        top.appendChild(clock);
        if (!formClock.timer) formClock.timer = setInterval(clockTick, 500);
      }
      box.appendChild(top);
    }
    (a.rows || []).forEach(function (r, i) {
      if (r.act && r.press) {
        var b = el("button", "tformrow press");
        b.type = "button";
        b.setAttribute("data-act", r.act);
        b.setAttribute("aria-label", r.t + ": " + r.v + ". Press to change it");
        b.appendChild(el("span", "tformq", r.t));
        b.appendChild(el("span", "tformv", r.v));
        b.addEventListener("click", function () { tableSend(t, r.act); });
        box.appendChild(b);
        return;
      }
      var typed = !!(r.act && r.max);
      var row = el(typed ? "label" : "div", "tformrow");
      row.appendChild(el("span", "tformq", r.t));
      if (typed) {
        var input = el("input");
        input.type = "text";
        input.maxLength = r.max;
        input.value = formValue(a, i);
        input.autocomplete = "off";
        input.setAttribute("autocapitalize", "sentences");
        input.setAttribute("enterkeyhint", i + 1 < a.rows.length ? "next" : "done");
        input.setAttribute("data-form-row", i);
        input.addEventListener("input", function () {
          formDraft.vals[i] = input.value;
          // (sent a moment after the typing stops, too: a box nobody leaves isn't lost with a page that's closed)
          clearTimeout(formSoon);
          formSoon = setTimeout(formFlush, 1500);
        });
        input.addEventListener("change", formFlush);
        input.addEventListener("keydown", function (e) {
          if (e.key !== "Enter") return;
          e.preventDefault();
          var next = box.querySelector('input[data-form-row="' + (i + 1) + '"]');
          if (next) next.focus(); else input.blur();
        });
        input.addEventListener("blur", function () {
          formFlush();
          if (drawWaits && !pressing) setTimeout(function () { if (drawWaits && !pressing) draw(); }, 0);
        });
        row.appendChild(input);
      } else row.appendChild(el("span", "tformv" + (r.v ? "" : " none"), r.v || "\u2014"));
      box.appendChild(row);
    });
    board.appendChild(box);
  };
  // A round's answers (tables.py's "answers"): a category, and under it what each player put. One that scores has
  // its point; one that doesn't says why. Someone else's answer that stands is a button: press it to object, and
  // again to take that back.
  var WHY_NOT = { letter: "not the letter", same: "same as another", struck: "struck out" };
  AREAS.answers = function (t, a, board) {
    var box = el("div", "tanswers");
    if (a.head) {
      var top = el("div", "tformhead");
      var big = el("span", "tletter", a.head);
      big.setAttribute("role", "img");
      big.setAttribute("aria-label", "The letter " + a.head);
      top.appendChild(big);
      box.appendChild(top);
    }
    (a.rows || []).forEach(function (r) {
      var sec = el("section", "tcat");
      sec.appendChild(el("h3", null, r.t));
      var list = el("ul");
      (r.cells || []).forEach(function (c) {
        var li = el("li", (c.me ? "me " : "") + (c.why || (c.pts ? "scores" : "blank")));
        var name = c.me ? "You" : c.name;
        li.appendChild(el("span", "twho", name));
        var said = c.t || "\u2014";
        var tail = [];
        if (c.n) tail.push(c.on && c.n === 1 ? "you object" : c.on ? "you and " + (c.n - 1) + " more object" : c.n === 1 ? "1 objection" : c.n + " objections");
        if (c.why) tail.push(WHY_NOT[c.why] || c.why);
        if (c.act) {
          var b = el("button", "tsaid" + (c.on ? " on" : ""), said);
          b.type = "button";
          b.setAttribute("data-act", c.act);
          b.setAttribute("aria-pressed", c.on ? "true" : "false");
          b.setAttribute("aria-label", name + ", for " + r.t + ": " + said + (c.on ? ". You object. Press to take that back" : ". Press to object"));
          b.addEventListener("click", function () { tableSend(t, c.act); });
          li.appendChild(b);
        } else li.appendChild(el("span", "tsaid", said));
        if (tail.length) li.appendChild(el("span", "ttail", tail.join(" \u00b7 ")));
        li.appendChild(el("span", "tpts", c.pts ? "+" + c.pts : ""));
        list.appendChild(li);
      });
      sec.appendChild(list);
      box.appendChild(sec);
    });
    board.appendChild(box);
  };
  // A board of places in rows: "holes", a frame the discs drop into. A place with something to do is a button, and
  // so is every place of a column that has something to do (col_acts).
  var TONES = ["dark", "light"];
  AREAS.grid = function (t, a, board) {
    var grid = el("div", "tgrid " + (a.look === "holes" ? "holes" : "squares") + (a.mine === 0 || a.mine === 1 ? " mine" + a.mine : ""));
    grid.style.setProperty("--cols", a.cols);
    grid.setAttribute("role", "group");
    grid.setAttribute("aria-label", t.title + ": the board");
    (a.cells || []).forEach(function (row, r) {
      row.forEach(function (c, col) {
        var act = c.act || (a.col_acts && a.col_acts[col]) || null;
        var cell = el(act ? "button" : "span", "tcell" + (TONES[c.p] ? " " + TONES[c.p] : "") + (c.m ? " " + c.m : ""));
        var what = TONES[c.p] ? (c.p === a.mine ? "your disc" : a.mine === 0 || a.mine === 1 ? "their disc" : "a " + TONES[c.p] + " disc") : "empty";
        if (c.m === "win") what += ", in the winning line";
        if (c.m === "last") what += ", the last one played";
        cell.setAttribute("aria-label", "Column " + (col + 1) + ", row " + (r + 1) + ": " + what + (act ? ". Press to drop your disc in column " + (col + 1) : ""));
        cell.setAttribute("data-at", r + "," + col);
        if (act) {
          cell.type = "button";
          cell.setAttribute("data-act", act);
          cell.addEventListener("click", function () { tableSend(t, act); });
        }
        grid.appendChild(cell);
      });
    });
    board.appendChild(grid);
  };
  // A square of dots (tables.py's "dots": Dots and Boxes), laid out as a grid: a dot, a line across, a dot… and under
  // them a line down, a box, a line down… A line that can be drawn is a button between its two dots, with more room
  // to press than the line is thick; a drawn one is solid, and the last one drawn is marked. A box that's taken has
  // its owner's letter in it.
  AREAS.dots = function (t, a, board) {
    var grid = el("div", "tdots");
    grid.style.setProperty("--cols", a.cols);
    grid.style.setProperty("--rows", a.rows);
    grid.setAttribute("role", "group");
    grid.setAttribute("aria-label", t.title + ": the board");
    var names = (t.seats || []).map(function (s) { return s.me ? "you" : s.name; });
    // (a dot's name, for a line's label: its column's letter and its row's number, as on a map)
    function dot(r, c) { return "ABCDEFGHIJKL".charAt(c) + (r + 1); }
    function line(way, r, c) {
      var cell = (a[way][r] || [])[c] || {};
      var ends = way === "h" ? dot(r, c) + " to " + dot(r, c + 1) : dot(r, c) + " to " + dot(r + 1, c);
      var one = el(cell.act ? "button" : "span", "tline " + way + (cell.on ? " on" : "") + (cell.m ? " " + cell.m : ""));
      one.setAttribute("data-line", way + ":" + r + ":" + c);
      if (cell.act) {
        one.type = "button";
        one.setAttribute("data-act", cell.act);
        one.setAttribute("aria-label", "Draw the line from " + ends);
        one.addEventListener("click", function () { tableSend(t, cell.act); });
      } else if (cell.on) {
        one.setAttribute("role", "img");
        one.setAttribute("aria-label", "A line from " + ends + (cell.m === "last" ? ", the last one drawn" : ""));
      } else one.setAttribute("aria-hidden", "true");
      return one;
    }
    function box(r, c) {
      var cell = (a.boxes[r] || [])[c] || {};
      var taken = typeof cell.s === "number";
      var one = el("span", "tbox" + (taken ? " taken s" + cell.s : "") + (taken && cell.s === a.mine ? " mine" : "") + (cell.m ? " " + cell.m : ""), taken ? (a.marks || [])[cell.s] || "" : "");
      one.setAttribute("data-box", r + "," + c);
      if (taken) {
        one.setAttribute("role", "img");
        one.setAttribute("aria-label", "A box of " + (cell.s === a.mine ? "yours" : (names[cell.s] || "someone") + "'s"));
      } else one.setAttribute("aria-hidden", "true");
      return one;
    }
    for (var r = 0; r <= a.rows; r++) {
      for (var c = 0; c <= a.cols; c++) {
        var d = el("i", "tdot");
        d.setAttribute("aria-hidden", "true");
        grid.appendChild(d);
        if (c < a.cols) grid.appendChild(line("h", r, c));
      }
      if (r === a.rows) break;
      for (c = 0; c <= a.cols; c++) {
        grid.appendChild(line("v", r, c));
        if (c < a.cols) grid.appendChild(box(r, c));
      }
    }
    board.appendChild(grid);
  };
  // A board of squares (tables.py's "board": Checkers), played on its dark ones. A piece that can be moved is a
  // button: press it and the squares it can go to are buttons too (a dot; with a ring round it where it takes a piece); press one
  // and the move goes to the hub. Which piece is picked is kept here while the table hasn't moved on, since the page
  // is drawn again from nothing; with only one piece that can move (a jump to go on with) it's picked from the start.
  var boardPick = { rev: -1, id: null, at: null };
  function crown(into) {
    var s = svg("svg", { viewBox: "0 0 24 24", "class": "tcrown", "aria-hidden": "true", focusable: "false" }, into);
    svg("path", { d: "M5 17.5 L3.6 7.5 l4.9 4 l3.5 -6.5 l3.5 6.5 l4.9 -4 L19 17.5 Z" }, s);
    return s;
  }
  AREAS.board = function (t, a, board) {
    var cells = a.cells || [];
    var movers = [];
    cells.forEach(function (row, r) { row.forEach(function (c, col) { if (c.to && c.to.length) movers.push(r + "," + col); }); });
    if (boardPick.rev !== t.rev || boardPick.id !== a.id || movers.indexOf(boardPick.at) < 0) {
      boardPick = { rev: t.rev, id: a.id, at: movers.length === 1 ? movers[0] : null };
    }
    var picked = boardPick.at, goes = {};
    if (picked) {
      var from = picked.split(",");
      cells[+from[0]][+from[1]].to.forEach(function (to) { goes[to.r + "," + to.c] = to; });
    }
    var mine = a.mine === 0 || a.mine === 1;
    var grid = el("div", "tboard");
    grid.style.setProperty("--cols", a.cols);
    grid.setAttribute("role", "group");
    grid.setAttribute("aria-label", t.title + ": the board");
    // (a square's name, as on a map: its column's letter and its row's number, from the top as this player sees it)
    function square(r, c) { return "ABCDEFGHIJKL".charAt(c) + (r + 1); }
    function pick(key) {
      boardPick.at = key === boardPick.at && movers.length > 1 ? null : key;
      draw();
      var again = root.querySelector(".tboard [data-at='" + key + "']");
      if (again && again.focus) again.focus();
    }
    cells.forEach(function (row, r) {
      row.forEach(function (c, col) {
        var key = r + "," + col, to = goes[key], can = !!(c.to && c.to.length), piece = TONES[c.p];
        var sq = el(to || can ? "button" : "span", "tsq " + ((r + col) % 2 === (a.shade === 0 ? 0 : 1) ? "dk" : "lt") + (c.m ? " " + c.m : "")
          + (can ? " can" : "") + (key === picked ? " picked" : "") + (to ? " to" + (to.x ? " takes" : "") : ""));
        sq.setAttribute("data-at", key);
        var what = piece ? (c.p === a.mine ? "your " : mine ? "their " : "a " + piece + " ") + (c.k ? "king" : "piece") : "";
        if (piece) {
          var disc = el("i", "tpiece " + piece + (c.k ? " king" : ""));
          if (c.k) crown(disc);
          sq.appendChild(disc);
        }
        if (to) {
          sq.type = "button";
          sq.setAttribute("data-act", to.act);
          sq.setAttribute("aria-label", (to.x ? "Jump to " : "Move to ") + square(r, col) + (to.x ? ", taking a piece" : ""));
          sq.addEventListener("click", function () { tableSend(t, to.act); });
        } else if (can) {
          sq.type = "button";
          sq.setAttribute("aria-pressed", key === picked ? "true" : "false");
          sq.setAttribute("aria-label", square(r, col) + ": " + what + (key === picked ? ", picked up. Choose a marked square for it" : ". Press to pick it up"));
          sq.addEventListener("click", function () { pick(key); });
        } else if (piece) {
          sq.setAttribute("role", "img");
          sq.setAttribute("aria-label", square(r, col) + ": " + what + (c.m === "last" ? ", the last one moved" : ""));
        } else sq.setAttribute("aria-hidden", "true");
        grid.appendChild(sq);
      });
    });
    board.appendChild(grid);
  };
  // The board of Property Lane (tables.py's "track"): forty spaces round a square, each a button, and in the middle
  // what the space chosen is: its name, who owns it, what it costs, and what its owner may do with it now (the hub's
  // `acts`). The space shown is the one the hub points at (where someone just landed) until another is pressed; the
  // one pressed is kept here, and let go when the hub points somewhere new.
  var trackPick = { id: null, at: null, focus: null };
  var SET_HUES = ["#868e96", "#22b8cf", "#be4bdb", "#fd7e14", "#12b886", "#fab005", "#e64980", "#4c6ef5"];
  var DICE_FACES = ["", "\u2680", "\u2681", "\u2682", "\u2683", "\u2684", "\u2685"];
  // (where space i sits in a grid of eleven by eleven: its row, its column, and which side of the board it's on)
  function trackCell(i) {
    if (i % 10 === 0) return [i === 0 || i === 10 ? 11 : 1, i === 0 || i === 30 ? 11 : 1, "corner"];
    if (i < 10) return [11, 11 - i, "s0"];
    if (i < 20) return [21 - i, 1, "s1"];
    if (i < 30) return [1, i - 19, "s2"];
    return [i - 29, 11, "s3"];
  }
  function trackSign(kind, into) {
    // (a station: rails and sleepers; one of the works: a wheel)
    var s = svg("svg", { viewBox: "0 0 20 20", "class": "tsign", "aria-hidden": "true", focusable: "false" }, into);
    if (kind === "station") svg("path", { d: "M6 2 V18 M14 2 V18 M3 5 H17 M3 10 H17 M3 15 H17", fill: "none", stroke: "#111", "stroke-width": 1.8 }, s);
    else { svg("circle", { cx: 10, cy: 10, r: 6.5, fill: "none", stroke: "#111", "stroke-width": 2 }, s); svg("path", { d: "M10 3.5 V16.5 M3.5 10 H16.5", stroke: "#111", "stroke-width": 1.6 }, s); }
  }
  AREAS.track = function (t, a, board) {
    var spaces = a.spaces || [], marks = a.marks || [], money = a.money || "", players = a.players || [];
    var names = (t.seats || []).map(function (s) { return s.me ? "You" : s.name; });
    if (trackPick.id !== a.id || trackPick.focus !== a.focus) trackPick = { id: a.id, at: null, focus: a.focus };
    var shown = trackPick.at !== null ? trackPick.at : (typeof a.focus === "number" ? a.focus : null);
    var grid = el("div", "ttrack");
    grid.setAttribute("role", "group");
    grid.setAttribute("aria-label", t.title + ": the board");
    spaces.forEach(function (sp, i) {
      var at = trackCell(i), owned = typeof sp.o === "number";
      var cell = el("button", "tspace " + at[2] + " k-" + sp.k + (i === shown ? " shown" : "") + (sp.m ? " mort" : "") + (a.last && a.last[1] === i ? " last" : ""));
      cell.type = "button";
      cell.style.gridRow = at[0];
      cell.style.gridColumn = at[1];
      cell.setAttribute("data-space", i);
      cell.setAttribute("aria-pressed", i === shown ? "true" : "false");
      if (typeof sp.g === "number") {
        var band = el("i", "tband");
        band.style.background = SET_HUES[sp.g % SET_HUES.length];
        for (var h = 0; h < (sp.h === 5 ? 1 : sp.h || 0); h++) band.appendChild(el("b", sp.h === 5 ? "hotel" : "house"));
        cell.appendChild(band);
      }
      var inside = el("span", "tin");
      var label = el("span", "tlabel");
      if (at[2] === "corner") label.appendChild(document.createTextNode(sp.t));
      else if (owned) label.appendChild(el("b", "towner", marks[sp.o] || "?"));
      else if (sp.k === "station" || sp.k === "works") trackSign(sp.k, label);
      else if (sp.k === "luck") label.appendChild(document.createTextNode("?"));
      else if (sp.k === "fund") label.appendChild(document.createTextNode("!"));
      else if (sp.k === "tax") label.appendChild(document.createTextNode("\u2212" + (sp.pay || "")));
      else if (sp.p) label.appendChild(document.createTextNode(String(sp.p)));
      inside.appendChild(label);
      var here = sp.w || [];
      if (here.length) {
        var tokens = el("span", "ttokens");
        // (whoever is held in the jail, not visiting it: their token is squared off, a cell round it)
        here.forEach(function (s) { tokens.appendChild(el("i", "ttoken" + (s === a.mine ? " me" : "") + (players[s] && players[s].jail ? " held" : ""), marks[s] || "")); });
        inside.appendChild(tokens);
      }
      cell.appendChild(inside);
      cell.setAttribute("aria-label", sp.t + (sp.p ? ", " + money + sp.p : "") + (sp.st ? ". " + sp.st : ".")
        + (here.length ? " Here: " + here.map(function (s) { return names[s] || "someone"; }).join(", ") + "." : ""));
      cell.addEventListener("click", function () {
        trackPick.at = shown === i && trackPick.at === i ? null : i;
        draw();
        var again = root.querySelector(".ttrack [data-space='" + i + "']");
        if (again && again.focus) again.focus();
      });
      grid.appendChild(cell);
    });
    // the middle: the dice, the card just turned over, and the space chosen
    var panel = el("div", "tpanel");
    panel.setAttribute("role", "region");
    panel.setAttribute("aria-label", "The dice, and the space chosen");
    if (a.dice && a.dice.length === 2) {
      var roll = el("p", "troll", (DICE_FACES[a.dice[0]] || "") + " " + (DICE_FACES[a.dice[1]] || ""));
      roll.setAttribute("role", "img");
      roll.setAttribute("aria-label", "The dice: " + a.dice[0] + " and " + a.dice[1]);
      panel.appendChild(roll);
    }
    if (a.card && trackPick.at === null) {
      var card = el("p", "tcard");
      card.appendChild(el("b", null, a.card.t + ": "));
      card.appendChild(document.createTextNode(a.card.x));
      panel.appendChild(card);
    }
    var sp = shown !== null ? spaces[shown] : null;
    if (sp) {
      var head = el("h3", "tdeed", sp.t);
      if (typeof sp.g === "number") head.style.borderColor = SET_HUES[sp.g % SET_HUES.length];
      panel.appendChild(head);
      if (sp.st) panel.appendChild(el("p", "tstate", sp.st));
      (sp.lines || []).forEach(function (line) { panel.appendChild(el("p", "tfact", line)); });
      (sp.acts || []).forEach(function (act) {
        var key = el("button", "plain tact", act.label);
        key.type = "button";
        key.setAttribute("data-act", act.id);
        key.addEventListener("click", function () { tableSend(t, act.id); });
        panel.appendChild(key);
      });
    } else panel.appendChild(el("p", "tfact", "Press a space to see what it is."));
    grid.appendChild(panel);
    board.appendChild(grid);
    // who is where
    var who = el("ul", "tplayers");
    players.forEach(function (p, s) {
      var li = el("li", (a.turn === s ? "turn" : "") + (p.gone ? " gone" : ""));
      li.appendChild(el("i", "ttoken" + (s === a.mine ? " me" : "") + (p.jail ? " held" : ""), marks[s] || ""));
      var where = p.gone ? p.gone : (p.jail ? "held in " : "on ") + (spaces[p.at] ? spaces[p.at].t : "");
      li.appendChild(document.createTextNode(" " + (names[s] || "") + ": " + where));
      who.appendChild(li);
    });
    board.appendChild(who);
  };
  // Who's at the table: in a game with pieces, a disc of each seat's tone by its name; in one that keeps score with
  // no sheet to show it, each seat's score. Whose turn it is is underlined (everyone the table waits for, in a game
  // where all play at once).
  function tableSeats(t, board) {
    var toned = (t.seats || []).some(function (s) { return s.tone === 0 || s.tone === 1; });
    var scored = (t.seats || []).some(function (s) { return s.text; }) && !(t.areas || []).some(function (a) { return a.type === "sheet"; });
    if (!toned && !scored) return;
    var row = el("p", "tseats");
    t.seats.forEach(function (s) {
      var one = el("span", "tseat" + (s.turn ? " turn" : "") + (s.out ? " out" : ""));
      if (toned) one.appendChild(el("i", "tdisc " + (TONES[s.tone] || "")));
      one.appendChild(document.createTextNode((s.me ? "You" : s.name) + (s.text ? " " + s.text : "") + (s.out ? " (gave up)" : "")));
      row.appendChild(one);
    });
    board.appendChild(row);
  }
  // The seats run clockwise starting just after the viewer at the bottom.
  function rally(t, board) {
    var pile = t.areas.find(a => a.id === "discard");
    var hand = t.areas.find(a => a.id === "lastcard");
    if (!pile || !pile.cards.length || !hand || !window.cardArt) return false;
    var field = el("div", "rally");
    board.appendChild(field);
    function at(node, x, y, angle) {
      node.style.left = x / 6 + "%";
      node.style.top = y / 4.9 + "%";
      node.style.transform = "translate(-50%,-50%) rotate(" + angle + "deg)";
      field.appendChild(node);
      return node;
    }
    var rays = svg("svg", {viewBox:"0 0 600 490", "aria-hidden":"true"}, field);
    for (var r = 0; r < 38; r++) {
      svg("path", {d:"M-25 -570L0 -" + (155 + r % 5 * 37) + " 33 -550Z",
        transform:"translate(300 263) rotate(" + r*360/38 + ")", fill:"#270721", opacity:r%2 ? .32 : .14}, rays);
    }
    var arc = svg("g", {transform:"translate(120 124)" + (pile.backwards ? " translate(360 0) scale(-1 1)" : "")}, rays);
    [0,180].forEach(function (angle) {
      svg("path", {transform:"rotate("+angle+" 180 145)", fill:"#ffcf62",
        d:"M18 119C44 -5 257 -34 331 83L351 66 340 127 282 103 307 94C256 -3 63 2 18 119Z"}, arc);
    });
    function back(x,y,angle,cls,draw) {
      var node = at(el(draw ? "button" : "div","rback "+cls),x,y,angle);
      if (draw) {
        node.type="button";
        node.setAttribute("aria-label",draw.label);
        node.onclick = function () { tableSend(t,draw.id); };
      } else node.setAttribute("aria-hidden","true");
    }
    var others = t.seats.slice(t.me+1).concat(t.seats.slice(0,t.me));
    var sides = others.length >= 3;
    var across = others.length - (sides ? 2 : 0);
    others.forEach(function (p,i) {
      var side = sides && (i===0 || i===others.length-1);
      var x = side ? (i ? 518 : 82) : (i-(sides ? 1 : 0)+.5)*600/across;
      var n = p.out ? 0 : Math.min(5,parseInt(p.text,10)||0);
      for (var j=0;j<n;j++) {
        var d = j-(n-1)/2;
        back(side ? (i ? 545 : 55)+d*5 : x+d*24,side ? 232+d*22 : 87+d*d,
          (side ? (i ? -75 : 75) : 0)+6*d,"");
      }
      var seat = at(el("div","rseat"+(p.turn ? " active" : "")),x,side ? 120 : 33,0);
      var badge = svg("svg",{viewBox:"0 0 40 40","aria-hidden":"true"},seat);
      var id = (t.me+i+1)%t.seats.length;
      svg("circle",{cx:20,cy:20,r:20,fill:["#e57940","#80b3dc","#c895d4","#60c69e","#ffce63","#fa8491"][id]},badge);
      svg("path",{fill:"#fff6dc",stroke:"#141521","stroke-width":2,d:[
        "M5 6L15 12H25L35 6 31 27 20 35 9 27Z","M6 9L20 14 34 9V22A14 14 0 0 1 6 22Z",
        "M12 17Q4 -2 14 4L20 15 26 4Q36 -2 28 17Q40 34 20 35Q0 34 12 17"][id%3]},badge);
      svg("path",{d:"M14 19V22M26 19V22M18 26H22L20 28Z",stroke:"#141521","stroke-width":3},badge);
      seat.appendChild(el("span",null,p.name));
      seat.appendChild(el("b",null,p.out ? "–" : p.text));
    });
    var draw = (t.buttons || []).find(b => b.id==="draw" && b.label!=="Pass");
    for (var k=3;k>=0;k--) back(230+k,265+k*3,-9,"stock",k===0 && draw);
    AREAS.hand(t,pile,field);
    var who = others.find(p => p.turn);
    at(el("div","rturn",t.state==="over" ? "GAME OVER" : t.my_turn ? "YOUR TURN" : (who ? who.name + "’s turn" : "Waiting")),300,418,-3);
    at(el("div","rmatch",t.status),300,466,0);
    var rack = el("div","rack");
    board.appendChild(rack);
    AREAS.hand(t,hand,rack);
    var cards = rack.querySelectorAll(".tcard");
    if (cards.length<=5) cards.forEach(function (c,i) {
      var d=i-(cards.length-1)/2;
      c.style.transform="translateY("+ (d*d*3-(c.tagName==="BUTTON"?10:0)) +"%) rotate("+d*6+"deg)";
    });
    rack.appendChild(el("div","rcount","You · "+cards.length+(cards.length===1?" card":" cards")+(pile.theme ? "   /   "+pile.theme : "")));
    return true;
  }
  function tableBoard(s, board) {
    var t = s.table;
    board.classList.add("ttable");
    if (t.note && t.state !== "lobby") board.appendChild(el("p", "tnote", t.note));
    if (t.kind === "lastcard" && rally(t, board)) return;
    if (t.state !== "lobby") tableSeats(t, board);
    (t.areas || []).forEach(function (a) { (AREAS[a.type] || function () {})(t, a, board); });
  }
  // The browser's own model, if installed. Never send a provider key or the host's prompt to the Hub.
  async function makeTableTheme(t, b) {
    var model = window.LanguageModel;
    var game = gameId, answer = "";
    var saving = !guestLink && (t.kind === "lastcard" || t.kind === "propertysets");
    if (model && model.create) {
      var wish = window.prompt("Describe the theme for your browser's AI.");
      if (!wish) return;
      var session;
      try {
        session = await model.create();
        answer = await session.prompt(b.generate + wish.slice(0, 200));
      } catch (e) {
        window.alert("The browser could not generate a theme. You can enter the names yourself.");
      } finally {
        if (session) session.destroy();
      }
    }
    if (gameId !== game || !state.table || state.table.rev !== t.rev) return;
    var text = window.prompt((answer ? "Check the names before sharing." : "Enter your own theme. AI generation needs a supported browser or Kindle.") +
      (saving ? " Save to Customization and share at this table." : "") +
      " Enter the title and four short names separated by commas.", answer.trim().split(/\r?\n/).join(", "));
    if (text && text.trim()) tableSend(t, b.id, text.split(",").map(function (s) { return s.trim(); }).join("\n"));
  }

  function tableButtons(t, tools) {
    (t.buttons || []).forEach(function (b) {
      var key = el("button", b.main ? null : "plain", b.label);
      key.type = "button";
      key.setAttribute("data-act", b.id);
      key.addEventListener("click", function () {
        var pick = null;
        if (b.generate) { makeTableTheme(t, b); return; }
        // (a button that can't be taken back, Property Lane's Go bankrupt: the hub words what to ask first)
        if (b.ask && !window.confirm(b.ask)) return;
        if (b.pick) {
          var area = (t.areas || []).filter(function (a) { return a.id === b.pick; })[0];
          pick = area && area.pick ? Object.keys(picked(t, area)).map(Number) : [];
          // (a form's button: everything on it, as it's typed now. With boxes still empty it asks first: Done can't
          // be taken back)
          if (area && area.type === "form") {
            pick = area.rows.map(function (r, i) { return formValue(area, i).trim(); });
            var empty = pick.filter(function (v) { return !v; }).length;
            var said = empty === pick.length ? "Nothing is written yet." : empty === 1 ? "1 of " + pick.length + " is still empty." : empty + " of " + pick.length + " are still empty.";
            if (empty && !window.confirm(said + " " + b.label + " anyway?")) return;
          }
        }
        tableSend(t, b.id, pick);
      });
      tools.appendChild(key);
    });
    if (t.rules) {
      var how = el("button", "plain", "Rules");
      how.type = "button";
      how.addEventListener("click", function () {
        var box = sheet(t.title + ": the rules", null);
        t.rules.split("\n\n").forEach(function (para) { box.appendChild(el("p", "trules", para)); });
      });
      tools.appendChild(how);
    }
  }

  function draw() {
    if (typing()) { drawWaits = true; return; }
    drawWaits = false;
    clear(root);
    var head = el("div", "userhead");
    if (guestLink === null) {
      var back = el("a", "iconbtn", "×");
      back.href = prefix + "/play";
      back.setAttribute("aria-label", "Back to Games");
      head.appendChild(back);
    }
    head.appendChild(el("h1", null, state.title));
    root.appendChild(head);
    if (guestLink !== null && guestInfo) root.appendChild(guestStrip());
    if (note) { var n = el("p", "flash err", note); n.setAttribute("role", "alert"); root.appendChild(n); }
    var card = el("div", "card pad playcard");
    var line = el("p", "status" + (state.my_turn ? " go" : ""), status());
    line.setAttribute("role", "status");
    line.setAttribute("aria-live", "polite");
    card.appendChild(line);
    var board = el("div", "playboard");
    board.setAttribute("data-board", state.kind);
    (BOARDS[state.kind] || (state.table ? tableBoard : function () {}))(state, board);
    card.appendChild(board);
    var tools = el("div", "tools");
    if (state.table) tableButtons(state.table, tools);
    if (state.can_join) {
      var j = el("button", null, state.asked || guestLink !== null ? "Play" : "Join this game");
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
      if (state.asked) {
        var nope = el("button", "plain", "No thanks");
        nope.addEventListener("click", function () { declineGame(gameId); });
        tools.appendChild(nope);
      }
    }
    if (state.may_resign) {
      var g = el("button", "plain", "Give up");
      g.addEventListener("click", function () {
        if (window.confirm("Give up this game?")) send("/resign", {});
      });
      tools.appendChild(g);
    }
    if (showsLeave(state) && !state.may_resign) {
      // (Leave game where the game has no Give up of its own: a Bingo room, one guesser of several, a table that
      // hasn't begun, a game you're out of already. Where it has one, Give up is what leaving does.)
      var out = el("button", "plain", "Leave game");
      out.setAttribute("data-leave", gameId);
      out.addEventListener("click", function () {
        if (busy) return;
        leaveGame(gameId, others().join(", "), state.leave, out, function (r) {
          if (!r.ok) { note = (r.data && r.data.why) || "That didn't work."; draw(); return; }
          // (it ended with their leaving: the page shows how. Else they're out of it and it goes on: back to the
          // games; a guest has no board, so their next game, or the hub's word that there's none)
          if (r.data.left === "forfeit" || r.data.left === "end") { state = r.data; note = ""; draw(); poll(); return; }
          if (guestLink !== null) { polling++; state = null; note = ""; guestStart(); return; }
          location.href = prefix + "/play";
        });
      });
      tools.appendChild(out);
    }
    if (state.may_close) {
      // (yours to close: you started it, or you manage the hub. Over for everyone, nobody winning.)
      var shut = el("button", "plain", "Close game");
      shut.setAttribute("data-close", gameId);
      shut.addEventListener("click", function () {
        if (busy) return;
        closeGame(gameId, shut, function (r) {
          if (r.ok) { state = r.data; note = ""; } else note = (r.data && r.data.why) || "That didn't work.";
          draw(); poll();
        });
      });
      tools.appendChild(shut);
    }
    if (tools.firstChild) card.appendChild(tools);
    root.appendChild(card);
    var end = state.again && drawAgain();
    if (end) root.appendChild(end);
    if (state.can_invite_guest) root.appendChild(drawGuestInvite());
    var who = el("div", "card pad");
    who.appendChild(el("h2", null, "Playing"));
    var ul = el("ul", "rooms");
    state.players.forEach(function (p) { ul.appendChild(el("li", null, p.me ? p.name + " (you)" : p.name)); });
    (state.invited || []).forEach(function (p) { ul.appendChild(el("li", "asked", p.me ? p.name + " (you: asked)" : p.name + " (asked)")); });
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

  // Five Letters, head to head: choose a word for the other, then guess theirs: your guesses with the hub's marks, the
  // keyboard with what's known of each letter, and how the other is getting on with your word beside it.
  var duelTyped = "";
  function duelGrid(rows, tries, typed, small) {
    var grid = el("div", "fl" + (small ? " flsmall" : ""));
    for (var i = 0; i < tries; i++) {
      var row = el("div", "flrow"), guess = rows[i];
      for (var j = 0; j < 5; j++) {
        var m = guess ? guess.marks.charAt(j) : "";
        var ch = guess ? guess.word.charAt(j) : (typed !== null && i === rows.length ? typed.charAt(j) : "");
        row.appendChild(el("span", "flsq" + (m === "g" ? " g" : m === "y" ? " y" : guess ? " n" : ""), ch));
      }
      grid.appendChild(row);
    }
    return grid;
  }
  BOARDS.wordguess = function (s, board) {
    if (!s.seat) return;
    var typing = s.choose || s.can_guess;
    if (!typing) duelTyped = "";
    if (s.my_word) board.appendChild(el("p", "note", "Your word for " + (s.them || "the other player") + ": " + s.my_word));
    if (s.choose) {
      var pick = el("div", "fl");
      var prow = el("div", "flrow");
      for (var p = 0; p < 5; p++) prow.appendChild(el("span", "flsq", duelTyped.charAt(p)));
      pick.appendChild(prow);
      board.appendChild(pick);
    } else {
      board.appendChild(duelGrid(s.rows, s.tries, s.can_guess ? duelTyped : null, false));
    }
    if (typing) {
      var form = el("form", "wordform");
      var input = el("input");
      input.id = "duelword";
      input.type = "text";
      input.maxLength = 5;
      input.autocomplete = "off";
      input.spellcheck = false;
      input.autocapitalize = "characters";
      input.enterKeyHint = "go";
      input.value = duelTyped;
      input.setAttribute("aria-label", s.choose ? "Your word for the other player" : "Your guess");
      input.placeholder = s.choose ? "Your word" : "Your guess";
      input.addEventListener("input", function () { duelTyped = input.value.toUpperCase().replace(/[^A-Z]/g, "").slice(0, 5); });
      form.appendChild(input);
      var go = el("button", null, s.choose ? "Choose this word" : "Guess");
      go.type = "submit";
      form.appendChild(go);
      form.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var word = input.value;
        duelTyped = "";
        send(s.choose ? "/word" : "/guess", { word: word });
      });
      board.appendChild(form);
      if (s.choose) board.appendChild(el("p", "note", "Only you and the hub know it until the game is over. A real five-letter word" + (s.listed ? "." : ": an everyday one.")));
      var keys = el("div", "flkeys");
      ["QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"].forEach(function (letters, i) {
        var line = el("div", "flkeysrow");
        letters.split("").forEach(function (l) {
          var m = s.choose ? "" : s.letters[l];
          var key = el("button", "flkey" + (m === "g" ? " g" : m === "y" ? " y" : m === "." ? " n" : ""), l);
          key.type = "button";
          key.setAttribute("data-letter", l);
          key.addEventListener("click", function () {
            if (input.value.length < 5) { input.value += l; duelTyped = input.value; }
          });
          line.appendChild(key);
        });
        if (i === 2) {
          var del = el("button", "flkey erase", "⌫");
          del.type = "button";
          del.setAttribute("aria-label", "Delete last letter");
          del.addEventListener("click", function () { input.value = input.value.slice(0, -1); duelTyped = input.value; });
          line.appendChild(del);
        }
        keys.appendChild(line);
      });
      board.appendChild(keys);
    }
    // the other's guesses at your word (they can't see yours either way: only how each was marked)
    if (s.their_chosen && (s.their_rows.length || s.over)) {
      var side = el("div", "flthem");
      side.appendChild(el("p", "note", (s.them || "The other player") + " on your word" + (s.their_done === "won" ? ": got it in " + s.their_rows.length : s.their_done === "lost" ? ": didn't get it" : "") + ":"));
      side.appendChild(duelGrid(s.their_rows, Math.max(s.their_rows.length, 1), null, true));
      board.appendChild(side);
    }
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
  // The ships, drawn as ships seen from above, each lying across its own squares (the owner, 2026-12-21: "can you
  // make battleship show actual ships"; a Kindle draws the same: gzreader_battleshipscreen.lua). Across the sea the
  // bow points right; down it, up.
  var SHIP_NAMES = { 1: "Carrier", 2: "Battleship", 3: "Cruiser", 4: "Submarine", 5: "Destroyer" };
  var SHIP_HALF = { 1: 44, 2: 40, 3: 36, 4: 29, 5: 33 }; // half a hull's width, a square being 100 across
  // The ships among squares: `ids` says the ship at each square (a list or a text of a hundred; 0 or "." or "o":
  // none), `shots` the shots at them (a text of a hundred: a digit where one hit). [{ id, cells, hits, sunk }].
  function shipsIn(ids, shots) {
    var by = {};
    for (var c = 1; c <= 100; c++) {
      var id = Number(typeof ids === "string" ? ids.charAt(c - 1) : ids[c - 1]) || 0;
      if (id >= 1 && id <= 5) (by[id] = by[id] || []).push(c);
    }
    return SHIPS.filter(function (ship) { return by[ship[0]] && by[ship[0]].length === ship[1]; }).map(function (ship) {
      var cells = by[ship[0]];
      var hits = cells.filter(function (c) { return shots && /[1-5]/.test(shots.charAt(c - 1)); });
      return { id: ship[0], cells: cells, hits: hits, sunk: hits.length === cells.length };
    });
  }
  // One ship, in its own picture: `u` runs along it from the stern (0) to the bow (n × 100), `v` across it (0 to 100).
  function shipArt(g, ship) {
    var n = ship.cells.length, L = n * 100, h = SHIP_HALF[ship.id] || 30, sunk = ship.sunk;
    var hull = sunk ? "#212529" : "#868e96", edge = sunk ? "#000" : "#212529", dark = sunk ? "#495057" : "#343a40", light = sunk ? "#868e96" : "#f1f3f5";
    function hullOf(tag, attrs) {
      attrs.fill = hull; attrs.stroke = edge; attrs["stroke-width"] = 5; attrs["stroke-linejoin"] = "round"; attrs["class"] = "hull";
      svg(tag, attrs, g);
    }
    function box(u, w, half) { svg("rect", { x: u, y: 50 - half, width: w, height: half * 2, rx: 6, fill: dark }, g); }
    function turret(u, aft) {
      var r = h * 0.46, reach = r * 1.9;
      [-r * 0.4, r * 0.4].forEach(function (off) {
        svg("line", { x1: u, y1: 50 + off, x2: aft ? u - reach : u + reach, y2: 50 + off, stroke: dark, "stroke-width": 5, "stroke-linecap": "round" }, g);
      });
      svg("circle", { cx: u, cy: 50, r: r, fill: light, stroke: dark, "stroke-width": 5 }, g);
    }
    if (ship.id === 1) {
      // a carrier: a flight deck, the line down it, the island on one side
      hullOf("path", { d: "M10 " + (50 - h * 0.8) + " L14 " + (50 - h) + " L" + (L - 62) + " " + (50 - h) + " L" + (L - 8) + " " + (50 - h * 0.55) + " L" + (L - 8) + " " + (50 + h * 0.55) +
        " L" + (L - 62) + " " + (50 + h) + " L14 " + (50 + h) + " L10 " + (50 + h * 0.8) + " Z" });
      svg("line", { x1: 45, y1: 50, x2: L - 70, y2: 50, stroke: light, "stroke-width": 6, "stroke-dasharray": "28 20" }, g);
      svg("rect", { x: L * 0.5, y: 50 + h * 0.3, width: 75, height: h * 0.5, rx: 5, fill: dark }, g);
    } else if (ship.id === 4) {
      // a submarine: round at both ends, its tower, a hatch forward
      hullOf("rect", { x: 8, y: 50 - h, width: L - 16, height: h * 2, rx: h });
      box(L * 0.4, L * 0.2, h * 0.55);
      svg("circle", { cx: L * 0.72, cy: 50, r: h * 0.3, fill: dark }, g);
    } else {
      // a round stern and a pointed bow
      var bow = Math.min(105, L * 0.6);
      hullOf("path", { d: "M30 " + (50 - h) + " L" + (L - 8 - bow) + " " + (50 - h) + " Q" + (L - 8 - bow * 0.3) + " " + (50 - h * 0.85) + " " + (L - 8) + " 50" +
        " Q" + (L - 8 - bow * 0.3) + " " + (50 + h * 0.85) + " " + (L - 8 - bow) + " " + (50 + h) + " L30 " + (50 + h) +
        " Q8 " + (50 + h) + " 8 " + (50 + h * 0.5) + " L8 " + (50 - h * 0.5) + " Q8 " + (50 - h) + " 30 " + (50 - h) + " Z" });
      if (ship.id === 2) { box(L * 0.36, L * 0.2, h * 0.55); turret(L * 0.2, true); turret(L * 0.64, false); turret(L * 0.79, false); }
      else if (ship.id === 3) { box(L * 0.4, L * 0.18, h * 0.5); turret(L * 0.22, true); turret(L * 0.72, false); }
      else { box(L * 0.26, L * 0.22, h * 0.5); turret(L * 0.66, false); }
    }
  }
  // A ship laid over its squares of a sea's grid (which has the letters and numbers as its first row and column):
  // the picture, and on it a cross for each of its squares that's been hit.
  function shipOver(ship) {
    var n = ship.cells.length, first = ship.cells[0], down = n > 1 && ship.cells[1] - first === 10;
    var row = Math.floor((first - 1) / 10), col = (first - 1) % 10;
    var over = el("span", "bsship" + (ship.sunk ? " sunk" : ""));
    over.setAttribute("data-ship", ship.id);
    over.setAttribute("aria-hidden", "true");
    over.style.gridColumn = (col + 2) + " / span " + (down ? 1 : n);
    over.style.gridRow = (row + 2) + " / span " + (down ? n : 1);
    var pic = svg("svg", { viewBox: down ? "0 0 100 " + n * 100 : "0 0 " + n * 100 + " 100", preserveAspectRatio: "none", focusable: "false" }, over);
    // (down the sea the same picture is turned so its bow points up)
    var g = svg("g", down ? { transform: "translate(0 " + n * 100 + ") rotate(-90)" } : {}, pic);
    shipArt(g, ship);
    ship.hits.forEach(function (c) {
      var k = ship.cells.indexOf(c), u = (down ? n - 1 - k : k) * 100 + 50;
      svg("circle", { cx: u, cy: 50, r: 27, fill: "#e03131", stroke: "#fff", "stroke-width": 5 }, g).setAttribute("class", "burn");
      [[-13, -13, 13, 13], [-13, 13, 13, -13]].forEach(function (q) {
        svg("line", { x1: u + q[0], y1: 50 + q[1], x2: u + q[2], y2: 50 + q[3], stroke: "#fff", "stroke-width": 7, "stroke-linecap": "round" }, g);
      });
    });
    return over;
  }
  // A sea: its squares (cells(at) says how each looks), and over them the `ships` to show ([{ id, cells, hits, sunk }]).
  function sea(title, cells, click, ships) {
    var fig = el("figure", "sea");
    fig.appendChild(el("figcaption", null, title));
    var grid = el("div", "bsgrid");
    var under = {};
    (ships || []).forEach(function (ship) { ship.cells.forEach(function (c) { under[c] = ship; }); });
    grid.appendChild(el("span", "h"));
    "ABCDEFGHIJ".split("").forEach(function (c) { grid.appendChild(el("span", "h", c)); });
    for (var r = 0; r < 10; r++) {
      grid.appendChild(el("span", "h", r + 1));
      for (var c = 0; c < 10; c++) {
        var at = r * 10 + c + 1, look = cells(at);
        // (a square a ship is drawn over: its own mark and colour give way to the ship's)
        var sq = el(click && look.can ? "button" : "span", "sq " + look.cls + (under[at] ? " under" : ""), look.mark || "");
        sq.setAttribute("data-at", at);
        sq.setAttribute("aria-label", "ABCDEFGHIJ".charAt(c) + (r + 1) + (look.label ? ": " + look.label : ""));
        if (click && look.can) (function (cell) { sq.addEventListener("click", function () { click(cell); }); })(at);
        grid.appendChild(sq);
      }
    }
    (ships || []).forEach(function (ship) { grid.appendChild(shipOver(ship)); });
    fig.appendChild(grid);
    return fig;
  }
  BOARDS.battleship = function (s, board) {
    var wrap = el("div", "seas");
    if (s.seat && !s.placed) {
      if (!proposal) proposal = randomFleet();
      var at = {};
      proposal.forEach(function (ship) { ship.cells.forEach(function (c) { at[c] = ship.id; }); });
      wrap.appendChild(sea("Your fleet", function (c) { return { cls: at[c] ? "ship" : "", label: at[c] ? "your " + SHIP_NAMES[at[c]] : "" }; }, null,
        proposal.map(function (ship) { return { id: ship.id, cells: ship.cells.slice().sort(function (x, y) { return x - y; }), hits: [], sunk: false }; })));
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
    // (their ships: the ones you've sunk, which your own hits place; and once it's over the rest, as the hub shows them)
    var theirs = shipsIn(s.revealed || s.out, s.out).filter(function (ship) { return s.revealed || ship.sunk; });
    var sunkAt = {};
    theirs.forEach(function (ship) { if (ship.sunk) ship.cells.forEach(function (c) { sunkAt[c] = ship.id; }); });
    wrap.appendChild(sea("Their sea · " + s.down + " of 5 sunk", function (c) {
      var o = s.out.charAt(c - 1), shown = s.revealed ? s.revealed[c - 1] : 0;
      var lastCls = last.mine && last.cell === c ? " last" : "";
      if (o === "o") return { cls: "miss" + lastCls, mark: "○", label: "a miss" };
      // (a hit says whose ship it was once that's known: sunk, or shown at the end)
      if (o !== ".") return { cls: "hit" + (sunkAt[c] ? " sunk" : "") + lastCls, mark: "✕",
        label: sunkAt[c] ? "a hit: their " + SHIP_NAMES[sunkAt[c]] + ", sunk" : shown ? "a hit: their " + SHIP_NAMES[shown] : "a hit" };
      return { cls: shown ? "ship" : "", can: s.my_turn, label: shown ? "their " + SHIP_NAMES[shown] : "" };
    }, s.my_turn ? function (c) { send("/move", { at: c }); } : null, theirs));
    var mine = shipsIn(s.mine, s.back);
    wrap.appendChild(sea("Your fleet · " + s.lost + " of 5 sunk", function (c) {
      var b = s.back.charAt(c - 1), ship = s.mine[c - 1];
      var lastCls = last.mine === false && last.cell === c ? " last" : "";
      if (b === "o") return { cls: "miss" + lastCls, mark: "○", label: "their miss" };
      if (b !== ".") return { cls: "hit ship" + lastCls, mark: "✕", label: "your " + SHIP_NAMES[ship] + ": hit" };
      return { cls: ship ? "ship" : "", label: ship ? "your " + SHIP_NAMES[ship] : "" };
    }, null, mine));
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
    // Ready (a room made now): everyone says they're ready, and the hub calls the first ball once all are
    if (s.readying) {
      var who = function (list) { return list.map(function (p) { return p.name + (p.me ? " (you)" : "") + (p.asked ? " (asked)" : ""); }).join(", "); };
      var readyBox = el("div", "bready");
      readyBox.appendChild(el("p", null, s.ready.length ? "Ready: " + who(s.ready) : "Nobody's ready yet."));
      if (s.waiting.length) readyBox.appendChild(el("p", "note", "Not yet: " + who(s.waiting)));
      if (s.can_ready) {
        var go = el("button", null, "Ready");
        go.addEventListener("click", function () { send("/ready", {}); });
        var row = el("div", "tools");
        row.appendChild(go);
        readyBox.appendChild(row);
      }
      if (s.can_start) {
        // (Start anyway: whoever made the room, once they're ready, begins the calling without the ones it waits on)
        var any = el("button", "plain", "Start anyway");
        any.setAttribute("data-start", "anyway");
        any.addEventListener("click", function () {
          if (window.confirm("Start calling now, without waiting for " + who(s.waiting) + "?")) send("/start", {});
        });
        var anyRow = el("div", "tools");
        anyRow.appendChild(any);
        readyBox.appendChild(anyRow);
        readyBox.appendChild(el("p", "note", "Whoever was asked can still come in after it starts."));
      }
      board.appendChild(readyBox);
    }
    // the room's maker: how often a ball comes, before and while it's on
    if (s.every_choices && s.every_choices.length) {
      var pace = el("label", "bpace");
      pace.appendChild(el("span", null, "Call time: a ball every"));
      var pick = el("select");
      pick.id = "bingo-every";
      s.every_choices.forEach(function (n) {
        var o = el("option", null, n + " seconds");
        o.value = String(n);
        o.selected = n === s.every;
        pick.appendChild(o);
      });
      if (s.every_choices.indexOf(s.every) < 0) {
        var odd = el("option", null, s.every + " seconds");
        odd.value = String(s.every);
        odd.selected = true;
        pick.insertBefore(odd, pick.firstChild);
      }
      pick.addEventListener("change", function () {
        if (busy) return;
        busy = true;
        ask("POST", "/play/api/" + gameId + "/every", { every: Number(pick.value) }).then(function (r) {
          busy = false;
          if (r.ok) { state = r.data; note = "A ball every " + pick.value + " seconds now."; }
          else note = (r.data && r.data.why) || "That didn't work.";
          draw();
        });
      });
      pace.appendChild(pick);
      board.appendChild(pace);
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
  // (`quiet`: a challenge's page looking again while it waits on the others: drawn again only when something has
  // changed, so the page keeps its place; a look that gets no answer leaves the page as it is. soloSeq: an answer
  // that something newer has overtaken is dropped.)
  var soloSeq = 0;
  function soloLoad(quiet) {
    var seq = ++soloSeq;
    quiet = quiet === true;
    ask("GET", soloPath()).then(function (r) {
      if (seq !== soloSeq) return;
      if (!r.ok) {
        if (quiet) { challengeWatch(); return; }
        clear(root);
        root.appendChild(el("p", "flash err", (challengeId && r.data && r.data.why) || "Couldn't load the puzzle."));
        return;
      }
      var same = quiet && solo && JSON.stringify(r.data) === JSON.stringify(solo);
      solo = r.data;
      if (same) challengeWatch(); else soloDraw();
    }, function () { if (quiet && seq === soloSeq) challengeWatch(); });
  }
  function soloSend(act, body, then) {
    if (soloBusy || (solo && solo.challenge && !challengeLive())) return;  // (a challenge's puzzle that's only there to look at)
    soloBusy = true;
    ask("POST", soloPath() + "/" + act, body || {}).then(function (r) {
      soloBusy = false;
      soloSeq++;
      if (r.ok) { solo = r.data; soloNote = ""; if (then) then(r.data.result || {}); }
      else soloNote = (r.data && r.data.why) || "That didn't work.";
      soloDraw();
    });
  }
  function soloDraw() {
    clear(root);
    var head = el("div", "userhead");
    var back = el("a", "iconbtn", "×");
    back.href = prefix + "/play";
    back.setAttribute("aria-label", "Back to the games");
    head.appendChild(back);
    head.appendChild(el("h1", null, solo.title));
    root.appendChild(head);
    if (soloNote) { var n = el("p", "flash err", soloNote); n.setAttribute("role", "alert"); root.appendChild(n); }
    if (solo.challenge) { challengeDraw(); return; }
    var card = el("div", "card pad playcard");
    var board = el("div", "playboard");
    board.setAttribute("data-board", solo.kind);
    var choices = { kind: solo.kind, themed: solo.themed, levels: solo.levels, level: solo.set_level || solo.level, themes: solo.themes, season: solo.season,
      layouts: solo.layouts };
    function fresh(body) {
      soloSend("new", body, function () { if (SOLO_FRESH[solo.kind]) SOLO_FRESH[solo.kind](); });
    }
    if (!solo.game) {
      card.appendChild(el("p", "status", solo.what));
      if (solo.lists === false) card.appendChild(el("p", "note", "This puzzle needs GZreader's word lists, which the hub downloads from GZreader's site."));
      if (solo.themed || solo.levels || solo.layouts) card.appendChild(newChoices(choices, function (body) { fresh(body); }));
    } else {
      SOLO[solo.kind](solo, board, card);
    }
    card.appendChild(board);
    var tools = el("div", "tools");
    if (solo.game || !(solo.themed || solo.levels || solo.layouts)) {
      var again = el("button", solo.game && !solo.game.over && !solo.game.done ? "plain" : null, solo.game ? "New game" : "Start");
      again.setAttribute("data-new", solo.kind);
      again.addEventListener("click", function () {
        var going = solo.game && !solo.game.over && !solo.game.done && solo.how !== "chosen";
        if (!(solo.themed || solo.levels || solo.layouts)) {
          if (going && !window.confirm("Start a new one? This one is left unfinished.")) return;
          fresh({});
          return;
        }
        var box = sheet(solo.title, solo.theme ? "theme: " + solo.theme : null);
        section(box, "New game");
        box.appendChild(newChoices(choices, function (body) {
          if (going && !window.confirm("Start a new one? This one is left unfinished.")) return;
          closeSheet();
          fresh(body);
        }));
        var f = box.querySelector("select, .gbstart");
        if (f) f.focus();
      });
      tools.appendChild(again);
    }
    (SOLO_TOOLS[solo.kind] || function () {})(solo, tools);
    card.appendChild(tools);
    root.appendChild(card);
    if (solo.played) root.appendChild(el("p", "note", solo.wins + " won of " + solo.played + " played" + (solo.run ? " · " + solo.run + " in a row" : "")));
    if (SOLO_AFTER[solo.kind]) SOLO_AFTER[solo.kind]();
  }
  // A challenge's page (under the heading soloDraw made): how it stands, who it's with, the puzzle (the player's own
  // copy, drawn and played as the puzzle on your own is) while it's theirs to play, and the results once they're theirs
  // to see. When they've finished, the puzzle stays under the results as they left it, to look at.
  var challengeTimer = null;
  function challengeLive() { return !!(solo && solo.challenge && solo.challenge.live && solo.game); }
  function challengeDraw() {
    var ch = solo.challenge, live = challengeLive();
    function took(r) { soloBusy = false; soloSeq++; if (r.ok) { solo = r.data; soloNote = ""; } else soloNote = (r.data && r.data.why) || "That didn't work."; soloDraw(); }
    var card = el("div", "card pad playcard");
    var line = el("p", "status chstatus" + (ch.asked || live ? " go" : ""), ch.status);
    line.setAttribute("role", "status");
    line.setAttribute("aria-live", "polite");
    card.appendChild(line);
    var plain = solo.title.replace(/ challenge$/, "");
    // (what it's of, where the puzzle under it doesn't say: its theme or layout; whose it is, unless that's plain: yours, or the one other person's)
    card.appendChild(el("p", "note", (ch.name && ch.name !== plain && !live ? ch.name + " · " : "") + (ch.with.length ? "With " + ch.with.join(", ") : "Nobody else yet") +
      (ch.mine || (ch.with.length === 1 && ch.with[0] === ch.by) ? "" : " · " + ch.by + "'s challenge")));
    if (live) {
      var board = el("div", "playboard");
      board.setAttribute("data-board", solo.kind);
      SOLO[solo.kind](solo, board, card);
      card.appendChild(board);
    }
    var tools = el("div", "tools");
    if (ch.asked && !ch.over) {
      var yes = el("button", null, "Play");
      yes.setAttribute("data-challenge-play", ch.id);
      yes.addEventListener("click", function () {
        if (soloBusy) return;
        soloBusy = true;
        ask("POST", soloPath() + "/join", {}).then(took);
      });
      tools.appendChild(yes);
      var no = el("button", "plain", "No thanks");
      no.addEventListener("click", function () {
        if (soloBusy) return;
        soloBusy = true;
        ask("POST", soloPath() + "/decline", {}).then(function (r) {
          if (r.ok) { location.href = prefix + "/play"; return; }
          took(r);
        });
      });
      tools.appendChild(no);
    }
    if (live) (SOLO_TOOLS[solo.kind] || function () {})(solo, tools);
    if (ch.may_close) {
      var shut = el("button", "plain", "Close challenge");
      shut.setAttribute("data-close", ch.id);
      shut.addEventListener("click", function () { closeGame(ch.id, shut, took, true); });
      tools.appendChild(shut);
    }
    if (tools.firstChild) card.appendChild(tools);
    root.appendChild(card);
    if (ch.results && (ch.standings.length || ch.waiting.length)) {
      var res = el("div", "card pad chres");
      res.appendChild(el("h2", null, ch.over ? "Results" : "So far"));
      if (ch.standings.length) {
        var table = el("table", "chtable");
        ch.standings.forEach(function (r) {
          var tr = el("tr", r.me ? "me" : null);
          tr.appendChild(el("td", "chplace", r.place ? r.place + "." : ""));
          tr.appendChild(el("td", "chname", r.me ? "You" : r.name));
          tr.appendChild(el("td", "chtime", r.done ? (r.time || "finished") : "didn't finish"));
          tr.appendChild(el("td", "chhelp", r.done && r.helps ? (r.helps === 1 ? "1 help" : r.helps + " helps") : ""));
          table.appendChild(tr);
        });
        res.appendChild(table);
      } else res.appendChild(el("p", "note", "Nobody has finished yet."));
      if (ch.waiting.length) res.appendChild(el("p", "note", "Still to finish: " + ch.waiting.join(", ")));
      res.appendChild(el("p", "note", "Finished first, then the fastest: each help counts as " + ch.help + " seconds more."));
      root.appendChild(res);
    }
    if (solo.game && !live) {
      // (theirs as they left it: nothing on it answers any more, and nothing's picked on it. A table that's been
      // cleared has nothing on it to show: what the game says of it, without the empty table.)
      if (SOLO_FRESH[solo.kind]) SOLO_FRESH[solo.kind]();
      var left = el("div", "card pad playcard chleft");
      left.appendChild(el("h2", null, "Your " + plain));
      var shown = el("div", "playboard chdone");
      shown.setAttribute("data-board", solo.kind);
      SOLO[solo.kind](solo, shown, left);
      if (!(solo.game.over && (solo.kind === "mahjong" || solo.kind === "pattern"))) left.appendChild(shown);
      Array.prototype.forEach.call(left.querySelectorAll("button, input, select, [tabindex]"), function (c) {
        if ("disabled" in c) c.disabled = true;
        c.setAttribute("tabindex", "-1");
      });
      root.appendChild(left);
    }
    if (live && SOLO_AFTER[solo.kind]) SOLO_AFTER[solo.kind]();
    challengeWatch();
  }
  // (waiting on your answer or on the others: looked at again now and then, and when the page is come back to; never
  // while you're at the puzzle)
  function challengeWatch() {
    if (challengeTimer) clearTimeout(challengeTimer);
    var ch = solo && solo.challenge;
    challengeTimer = ch && !ch.over && !challengeLive() ? setTimeout(function () { soloLoad(true); }, 20000) : null;
  }
  document.addEventListener("visibilitychange", function () { if (!document.hidden && challengeTimer) soloLoad(true); });

  // (a game's own keys beside New game; what's done once it's on the page; what's forgotten for a new one)
  var SOLO_TOOLS = {}, SOLO_AFTER = {}, SOLO_FRESH = {};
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
    // Leave the board visible until a touch player asks for the system keyboard.
    if (!window.matchMedia("(pointer: coarse)").matches) {
      setTimeout(function () { input.focus({ preventScroll: true }); }, 0);
    }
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
    var input;
    if (!g.over) {
      var form = wordForm("Your guess", "guess");
      input = form.querySelector("input");
      input.maxLength = 5;
      input.enterKeyHint = "go";
      input.autocapitalize = "characters";
      board.appendChild(form);
    }
    var keys = el("div", "flkeys");
    ["QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"].forEach(function (letters, i) {
      var line = el("div", "flkeysrow");
      letters.split("").forEach(function (l) {
        var m = g.letters[l];
        var key = el(input ? "button" : "span", "flkey" + (m === "g" ? " g" : m === "y" ? " y" : m === "." ? " n" : ""), l);
        if (input) key.addEventListener("click", function () {
          if (input.value.length < 5) input.value += l;
        });
        line.appendChild(key);
      });
      if (input && i === 2) {
        var del = el("button", "flkey erase", "⌫");
        del.setAttribute("aria-label", "Delete last letter");
        del.addEventListener("click", function () { input.value = input.value.slice(0, -1); });
        line.appendChild(del);
      }
      keys.appendChild(line);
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
      c.addEventListener("click", function () { var inp = root.querySelector(".wordform input"); if (inp) { inp.value += g.letters.charAt(i); if (!window.matchMedia("(pointer: coarse)").matches) inp.focus(); } });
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

  // ------------------------------------------------------------ the board's own puzzles (gzhub/puzzles.py, gzhub/tilegames.py)
  // Moves sent one after another without waiting to draw (a letter typed, a number written): the page shows them at
  // once, and takes the hub's answer when nothing more is on its way.
  var queue = [], queueBusy = false;
  function soloPush(act, body, after) {
    if (solo && solo.challenge && !challengeLive()) return;
    queue.push({ act: act, body: body || {}, after: after });
    if (!queueBusy) nextPush();
  }
  function nextPush() {
    var item = queue.shift();
    if (!item) { queueBusy = false; return; }
    queueBusy = true;
    ask("POST", soloPath() + "/" + item.act, item.body).then(function (r) {
      if (!r.ok) {
        queue = [];
        queueBusy = false;
        soloNote = (r.data && r.data.why) || "That didn't work.";
        soloLoad();
        return;
      }
      if (item.after) item.after(r.data.result || {}, r.data);
      if (!queue.length) {
        queueBusy = false;
        var was = solo;
        solo = r.data;
        // (drawn again when that finished it; a challenge's puzzle is gone from its page once it's finished: its results instead)
        var ended = r.data.game && (r.data.game.done || r.data.game.over) && !(was.game && (was.game.done || was.game.over));
        // (a challenge's puzzle finished: its page turns to the results, and what was said of the puzzle goes)
        if (r.data.challenge && !r.data.challenge.live && was.challenge && was.challenge.live) { ended = true; soloNote = ""; }
        if (ended) soloDraw();
        return;
      }
      nextPush();
    }, function () { queue = []; queueBusy = false; soloNote = "The hub didn't answer."; soloLoad(); });
  }
  function statusLine(card, text, go) {
    var p = el("p", "status" + (go ? " go" : ""), text);
    p.setAttribute("role", "status");
    p.setAttribute("aria-live", "polite");
    card.appendChild(p);
    return p;
  }
  function themeLine(card, s) {
    if (s.theme) card.appendChild(el("p", "note", "Theme: " + s.theme + (s.set_level && s.set_level !== "normal" ? " · " + s.set_level : "")));
    else if (s.set_level && s.set_level !== "normal") card.appendChild(el("p", "note", s.set_level.charAt(0).toUpperCase() + s.set_level.slice(1)));
  }

  // The crossword: tap a square (again to turn across/down), type; the clue you're on above the grid.
  var cw = { cell: null, dir: "a", wrong: {} };
  SOLO_FRESH.cross = function () { cw = { cell: null, dir: "a", wrong: {} }; };
  SOLO.cross = function (s, board, card) {
    var g = s.game, fill = g.fill.split(""), squares = {}, word = { a: {}, d: {} };
    g.squares.forEach(function (c) { squares[c] = true; });
    g.across.forEach(function (w) { w.cells.forEach(function (c) { word.a[c] = w; }); });
    g.down.forEach(function (w) { w.cells.forEach(function (c) { word.d[c] = w; }); });
    themeLine(card, s);
    var line = statusLine(card, "", !g.done);
    var clue = el("p", "cwclue");
    if (!g.done) card.appendChild(clue);
    if (!cw.cell || !squares[cw.cell]) { cw.cell = (g.across[0] || g.down[0]).cells[0]; cw.dir = g.across.length ? "a" : "d"; }
    if (!word[cw.dir][cw.cell]) cw.dir = cw.dir === "a" ? "d" : "a";
    var grid = el("div", "cwgrid");
    grid.style.setProperty("--cols", g.cols);
    var boxes = {};
    for (var i = 1; i <= g.cols * g.rows; i++) {
      if (!squares[i]) { grid.appendChild(el("span", "cwblock")); continue; }
      (function (cell) {
        var b = el("button", "cwsq");
        b.type = "button";
        b.setAttribute("data-cell", cell);
        if (g.numbers[cell]) b.appendChild(el("small", null, g.numbers[cell]));
        b.appendChild(el("span", "cwl"));
        b.addEventListener("click", function () {
          if (g.done) return;
          if (cw.cell === cell && word[cw.dir === "a" ? "d" : "a"][cell]) cw.dir = cw.dir === "a" ? "d" : "a";
          else if (!word[cw.dir][cell]) cw.dir = cw.dir === "a" ? "d" : "a";
          cw.cell = cell;
          paint();
          typing.focus();
        });
        boxes[cell] = b;
        grid.appendChild(b);
      })(i);
    }
    board.appendChild(grid);
    // (a box to type into, so a phone shows its keyboard)
    var typing = el("input", "cwtype");
    typing.type = "text";
    typing.autocomplete = "off";
    typing.setAttribute("autocapitalize", "characters");
    typing.spellcheck = false;
    typing.setAttribute("aria-label", "Type a letter into the crossword");
    if (!g.done) board.appendChild(typing);
    function cur() { return word[cw.dir][cw.cell]; }
    function step(d) {
      var w = cur(), k = w.cells.indexOf(cw.cell) + d;
      if (k >= 0 && k < w.cells.length) cw.cell = w.cells[k];
    }
    function put(letter) {
      if (g.done || !cw.cell) return;
      fill[cw.cell - 1] = letter || ".";
      delete cw.wrong[cw.cell];
      soloPush("set", { cell: cw.cell, letter: letter || "" });
      if (letter) {
        var w = cur(), k = w.cells.indexOf(cw.cell);
        // (on to the next empty square of the word, or the next square)
        for (var j = k + 1; j < w.cells.length; j++) if (fill[w.cells[j] - 1] === ".") { cw.cell = w.cells[j]; paint(); return; }
        step(1);
      }
      paint();
    }
    function nextWord(d) {
      var all = g.across.map(function (w) { return ["a", w]; }).concat(g.down.map(function (w) { return ["d", w]; }));
      var at = 0;
      all.forEach(function (x, k) { if (x[0] === cw.dir && x[1] === cur()) at = k; });
      var n = all[(at + d + all.length) % all.length];
      cw.dir = n[0];
      cw.cell = n[1].cells[0];
      paint();
    }
    typing.addEventListener("keydown", function (ev) {
      var k = ev.key;
      if (/^[a-zA-Z]$/.test(k)) { ev.preventDefault(); put(k.toUpperCase()); return; }
      if (k === "Backspace" || k === "Delete") {
        ev.preventDefault();
        if (fill[cw.cell - 1] === "." && k === "Backspace") { step(-1); }
        put("");
        return;
      }
      var moves = { ArrowRight: ["a", 1], ArrowLeft: ["a", -1], ArrowDown: ["d", 1], ArrowUp: ["d", -1] };
      if (moves[k]) {
        ev.preventDefault();
        var dir = moves[k][0], d = moves[k][1];
        if (cw.dir !== dir && word[dir][cw.cell]) { cw.dir = dir; paint(); return; }
        var c = cw.cell, x = (c - 1) % g.cols, y = Math.floor((c - 1) / g.cols);
        do { if (dir === "a") x += d; else y += d; c = y * g.cols + x + 1; } while (x >= 0 && x < g.cols && y >= 0 && y < g.rows && !squares[c]);
        if (x >= 0 && x < g.cols && y >= 0 && y < g.rows) { cw.cell = c; if (!word[cw.dir][c]) cw.dir = dir; paint(); }
        return;
      }
      if (k === "Tab" || k === "Enter") { ev.preventDefault(); nextWord(ev.shiftKey ? -1 : 1); }
    });
    typing.addEventListener("input", function () {
      var v = typing.value.replace(/[^a-zA-Z]/g, "");
      typing.value = "";
      if (v) put(v.charAt(v.length - 1).toUpperCase());
    });
    function paint() {
      var w = cur(), inWord = {}, left = 0;
      if (w) w.cells.forEach(function (c) { inWord[c] = true; });
      Object.keys(boxes).forEach(function (c) {
        var b = boxes[c], ch = fill[c - 1];
        if (ch === ".") left++;
        b.querySelector(".cwl").textContent = ch === "." ? "" : ch;
        b.className = "cwsq" + (+c === cw.cell && !g.done ? " sel" : inWord[c] && !g.done ? " word" : "") + (cw.wrong[c] ? " wrong" : "") + (g.done ? " done" : "");
        b.setAttribute("aria-label", (g.numbers[c] ? g.numbers[c] + ", " : "") + (ch === "." ? "empty" : ch));
      });
      line.textContent = g.done ? "Solved!" : left === 0 ? "Every square filled: Check to see what's wrong." : left + (left === 1 ? " square" : " squares") + " to fill";
      if (w) clue.textContent = w.n + (cw.dir === "a" ? " Across: " : " Down: ") + w.clue + " (" + w.len + ")";
      Array.prototype.forEach.call(board.querySelectorAll(".cwclues li"), function (li) {
        li.className = li.getAttribute("data-word") === (cw.dir + (w ? w.i : "")) ? "on" : "";
      });
    }
    var clues = el("div", "cwclues");
    [["Across", g.across, "a"], ["Down", g.down, "d"]].forEach(function (part) {
      var col = el("div");
      col.appendChild(el("h3", null, part[0]));
      var ol = el("ol");
      part[1].forEach(function (w) {
        var li = el("li");
        li.setAttribute("data-word", part[2] + w.i);
        var b = el("button", null, w.n + ". " + w.clue + " (" + w.len + ")");
        b.type = "button";
        b.addEventListener("click", function () {
          cw.dir = part[2];
          cw.cell = w.cells.filter(function (c) { return fill[c - 1] === "."; })[0] || w.cells[0];
          paint();
          typing.focus();
        });
        li.appendChild(b);
        ol.appendChild(li);
      });
      col.appendChild(ol);
      clues.appendChild(col);
    });
    board.appendChild(clues);
    paint();
  };
  SOLO_TOOLS.cross = function (s, tools) {
    if (!s.game || s.game.done) return;
    var c = el("button", "plain", "Check");
    c.addEventListener("click", function () {
      soloPush("check", {}, function (res) {
        cw.wrong = {};
        (res.wrong || []).forEach(function (n) { cw.wrong[n] = true; });
        soloNote = res.wrong && res.wrong.length ? res.wrong.length + (res.wrong.length === 1 ? " square is wrong." : " squares are wrong.") : res.left ? "Nothing wrong so far." : "";
      });
      setTimeout(function () { if (!queueBusy) soloDraw(); }, 400);
    });
    tools.appendChild(c);
    var a = el("button", "plain", "Start again");
    a.addEventListener("click", function () { if (window.confirm("Clear every square?")) { cw.wrong = {}; soloSend("clear"); } });
    tools.appendChild(a);
  };

  // The word search: drag across a word (or tap its first letter, then its last).
  function wordGestures(grid, cells, n, send, tap) {
    function at(ev) {
      var e = document.elementFromPoint(ev.clientX, ev.clientY);
      if (!e || !grid.contains(e) || !e.getAttribute || e.getAttribute("data-x") === null) return null;
      return [+e.getAttribute("data-x"), +e.getAttribute("data-y")];
    }
    function inLine(a, b) {
      var dx = b[0] - a[0], dy = b[1] - a[1];
      return dx === 0 || dy === 0 || Math.abs(dx) === Math.abs(dy);
    }
    function mark(a, b) {
      cells.forEach(function (c) { c.classList.remove("sel"); });
      if (!a || !b || !inLine(a, b)) return;
      var dx = Math.sign(b[0] - a[0]), dy = Math.sign(b[1] - a[1]), len = Math.max(Math.abs(b[0] - a[0]), Math.abs(b[1] - a[1]));
      for (var k = 0; k <= len; k++) cells[(a[1] + dy * k - 1) * n + a[0] + dx * k - 1].classList.add("sel");
    }
    var from = null, pointer;
    grid.addEventListener("pointerdown", function (ev) {
      var c = at(ev);
      if (!c || from || ev.button !== 0) return;
      ev.preventDefault();
      from = c;
      pointer = ev.pointerId;
      try { grid.setPointerCapture(ev.pointerId); } catch (e) { /* (not every browser) */ }
      mark(c, c);
    });
    grid.addEventListener("pointermove", function (ev) {
      if (!from || pointer !== ev.pointerId) return;
      var c = at(ev);
      if (!c) return;
      mark(from, c);
    });
    grid.addEventListener("pointerup", function (ev) {
      if (!from || pointer !== ev.pointerId) return;
      var c = at(ev), a = from;
      from = null;
      if (!c) { mark(null, null); return; }
      if (c[0] !== a[0] || c[1] !== a[1]) {
        if (inLine(a, c)) send(a, c); else mark(null, null);
        return;
      }
      mark(null, null);
      tap(c, inLine);
    });
    grid.addEventListener("pointercancel", function (ev) {
      if (ev.pointerId === pointer) { from = null; mark(null, null); }
    });
  }
  var wsFirst = null;
  SOLO_FRESH.words = function () { wsFirst = null; };
  SOLO.words = function (s, board, card) {
    var g = s.game, n = g.size, found = {};
    themeLine(card, s);
    var left = g.words.filter(function (w) { return !w.found; }).length;
    statusLine(card, g.done ? "Every word found!" : left + (left === 1 ? " word" : " words") + " to find", !g.done);
    g.words.forEach(function (w) {
      if (!w.found) return;
      var dx = Math.sign(w.to[0] - w.from[0]), dy = Math.sign(w.to[1] - w.from[1]);
      for (var k = 0; k < w.word.length; k++) found[(w.from[1] + dy * k) + ":" + (w.from[0] + dx * k)] = true;
    });
    var grid = el("div", "wsgrid");
    grid.style.setProperty("--n", n);
    var cells = [];
    for (var y = 1; y <= n; y++) for (var x = 1; x <= n; x++) {
      var c = el("span", "wsc" + (found[y + ":" + x] ? " found" : "") + (wsFirst && wsFirst[0] === x && wsFirst[1] === y ? " first" : ""), g.grid.charAt((y - 1) * n + x - 1));
      c.setAttribute("data-x", x);
      c.setAttribute("data-y", y);
      cells.push(c);
      grid.appendChild(c);
    }
    board.appendChild(grid);
    function send(a, b) {
      wsFirst = null;
      soloSend("find", { x1: a[0], y1: a[1], x2: b[0], y2: b[1] }, function (res) { if (res.again) soloNote = "You've found " + res.word + " already."; });
    }
    if (!g.done) {
      wordGestures(grid, cells, n, send, function (c, inLine) {
        // a tap: the first letter, then the last
        if (wsFirst && (wsFirst[0] !== c[0] || wsFirst[1] !== c[1])) {
          if (inLine(wsFirst, c)) send(wsFirst, c);
          else { soloNote = "A word runs across, down or on the slant."; wsFirst = null; soloDraw(); }
          return;
        }
        wsFirst = wsFirst ? null : c;
        soloDraw();
      });
    }
    var list = el("ul", "wslist");
    g.words.forEach(function (w) { list.appendChild(el("li", w.found ? "found" : "", w.word)); });
    board.appendChild(list);
    if (wsFirst) board.appendChild(el("p", "note", "Now tap the word's last letter."));
  };
  SOLO_TOOLS.words = function (s, tools) {
    if (!s.game || s.game.done) return;
    var a = el("button", "plain", "Start again");
    a.addEventListener("click", function () { if (window.confirm("Forget the words found?")) soloSend("clear"); });
    tools.appendChild(a);
  };

  // The scramble: tap two letters to swap them; each word in turn.
  var scPick = null;
  SOLO_FRESH.scramble = function () { scPick = null; };
  SOLO.scramble = function (s, board, card) {
    var g = s.game, done = g.words.filter(function (w) { return w.done; }).length;
    themeLine(card, s);
    statusLine(card, g.done ? "Every word put right!" : "Word " + g.at + " of " + g.words.length + " · " + done + " done", !g.done);
    var tabs = el("div", "sctabs");
    g.words.forEach(function (w, k) {
      var b = el("button", (k + 1 === g.at ? "on" : "") + (w.done ? " done" : ""), (k + 1) + (w.done ? " ✓" : ""));
      b.type = "button";
      b.setAttribute("aria-label", "Word " + (k + 1) + (w.done ? ", done" : ""));
      b.addEventListener("click", function () { scPick = null; soloSend("go", { n: k + 1 }); });
      tabs.appendChild(b);
    });
    board.appendChild(tabs);
    var w = g.words[g.at - 1];
    if (w.clue) board.appendChild(el("p", "scclue", w.clue));
    var row = el("div", "scword" + (w.done ? " done" : ""));
    w.cur.split("").forEach(function (ch, k) {
      var b = el("button", "sct" + (scPick === k + 1 ? " picked" : "") + (g.first && k === 0 ? " fixed" : ""), ch);
      b.type = "button";
      b.setAttribute("data-letter", k + 1);
      b.disabled = w.done || (g.first && k === 0);
      b.addEventListener("click", function () {
        if (scPick === null) { scPick = k + 1; soloDraw(); return; }
        var a = scPick;
        scPick = null;
        if (a === k + 1) { soloDraw(); return; }
        soloSend("swap", { a: a, b: k + 1 }, function (res) { if (res.spelled) soloNote = ""; });
      });
      row.appendChild(b);
    });
    board.appendChild(row);
    board.appendChild(el("p", "note", w.done ? "That one's right." : scPick ? "Now tap the letter to swap it with." : "Tap a letter, then the one to swap it with."));
  };
  SOLO_TOOLS.scramble = function (s, tools) {
    if (!s.game || s.game.done) return;
    var h = el("button", "plain", "Hint");
    h.addEventListener("click", function () { scPick = null; soloSend("hint"); });
    tools.appendChild(h);
    var a = el("button", "plain", "Start again");
    a.addEventListener("click", function () { if (window.confirm("Mix every word up again?")) { scPick = null; soloSend("clear"); } });
    tools.appendChild(a);
  };

  // The maze: the arrows (keys or the buttons) walk to the next turning; or draw your way with a finger.
  SOLO.maze = function (s, board, card) {
    var g = s.game, cols = g.cols, rows = g.rows, last = cols * rows;
    themeLine(card, s);
    statusLine(card, g.done ? "Out! You found the way." : "From the dot at the top left to the square at the bottom right.", !g.done);
    var box = svg("svg", { viewBox: "-0.2 -0.2 " + (cols + 0.4) + " " + (rows + 0.4), "class": "mzsvg", role: "img", "aria-label": "The maze" });
    box.style.setProperty("--ar", ((cols + 0.4) / (rows + 0.4)).toFixed(4));
    var seen = {};
    g.seen.forEach(function (c) { seen[c] = true; });
    g.seen.forEach(function (c) { svg("rect", { x: (c - 1) % cols, y: Math.floor((c - 1) / cols), width: 1, height: 1, "class": "mzseen" }, box); });
    svg("rect", { x: cols - 0.8, y: rows - 0.8, width: 0.6, height: 0.6, "class": "mzout" }, box);
    var d = "";
    for (var c = 1; c <= last; c++) {
      var x = (c - 1) % cols, y = Math.floor((c - 1) / cols), o = g.cells[c - 1];
      if (!(o & 1)) d += "M" + x + " " + y + "h1";
      if (!(o & 8)) d += "M" + x + " " + y + "v1";
      if (x === cols - 1 && !(o & 2)) d += "M" + (x + 1) + " " + y + "v1";
      if (y === rows - 1 && !(o & 4)) d += "M" + x + " " + (y + 1) + "h1";
    }
    svg("path", { d: d, "class": "mzwall", "stroke-width": Math.max(0.08, 0.14 * Math.min(1, 14 / cols)) }, box);
    svg("circle", { cx: (g.at - 1) % cols + 0.5, cy: Math.floor((g.at - 1) / cols) + 0.5, r: 0.33, "class": "mzme" }, box);
    board.appendChild(box);
    if (g.done) return;
    function cellAt(ev) {
      var m = box.getScreenCTM();
      if (!m) return null;
      var pt = box.createSVGPoint();
      pt.x = ev.clientX;
      pt.y = ev.clientY;
      pt = pt.matrixTransform(m.inverse());
      if (pt.x < 0 || pt.y < 0 || pt.x >= cols || pt.y >= rows) return null;
      return Math.floor(pt.y) * cols + Math.floor(pt.x) + 1;
    }
    var trail = null;
    box.addEventListener("pointerdown", function (ev) {
      ev.preventDefault();
      trail = [];
      try { box.setPointerCapture(ev.pointerId); } catch (e) { /* (not every browser) */ }
      var c = cellAt(ev);
      if (c) trail.push(c);
    });
    box.addEventListener("pointermove", function (ev) {
      if (!trail) return;
      var c = cellAt(ev);
      if (c && trail[trail.length - 1] !== c) trail.push(c);
    });
    box.addEventListener("pointerup", function () {
      var t = trail;
      trail = null;
      if (t && t.length) soloSend("trace", { cells: t.slice(0, 400) });
    });
    var pad = el("div", "mzpad");
    [["n", "↑", "Up"], ["w", "←", "Left"], ["e", "→", "Right"], ["s", "↓", "Down"]].forEach(function (k) {
      var b = el("button", "mz" + k[0], k[1]);
      b.type = "button";
      b.setAttribute("aria-label", k[2]);
      b.setAttribute("data-side", k[0]);
      b.addEventListener("click", function () { soloSend("walk", { side: k[0] }); });
      pad.appendChild(b);
    });
    board.appendChild(pad);
    board.appendChild(el("p", "note", "The arrows (on the keys too) walk to the next turning. Or draw your way through with a finger or the mouse."));
  };
  SOLO_AFTER.maze = function () {
    if (window.__gzMazeKeys) return;
    window.__gzMazeKeys = true;
    document.addEventListener("keydown", function (ev) {
      if (soloKind !== "maze" || !solo || !solo.game || solo.game.done || sheetBack) return;
      var side = { ArrowUp: "n", ArrowDown: "s", ArrowLeft: "w", ArrowRight: "e" }[ev.key];
      if (!side) return;
      ev.preventDefault();
      soloSend("walk", { side: side });
    });
  };
  SOLO_TOOLS.maze = function (s, tools) {
    if (!s.game || s.game.done) return;
    var a = el("button", "plain", "Start again");
    a.addEventListener("click", function () { if (window.confirm("Back to the start of the maze?")) soloSend("clear"); });
    tools.appendChild(a);
  };

  // Meowdoku. Pencil marks are reversible. A guess either finds a cat or costs a fish.
  var meow;
  SOLO_FRESH.meowdoku = function () { meow = {tool:"mark", last:0, note:""}; };
  function catIcon(parent, shape) {
    var icon = svg("svg", { viewBox:"0 0 100 100", "aria-hidden":"true" }, parent);
    svg("use", { href:"#cat-" + shape, width:100, height:100 }, icon);
    return icon;
  }
  SOLO.meowdoku = function (s, board) {
    if (!meow) SOLO_FRESH.meowdoku();
    var g = s.game, n = g.n, fill = g.fill.split(""), found = {}, buttons = [];
    var names = ["pink", "green", "orange", "violet", "teal", "brown", "slate", "yellow", "blue", "magenta"];
    var box = el("div", "meow");
    box.style.setProperty("--n", n);
    board.appendChild(box);
    var stats = el("div", "mstats");
    function stat(title, value) {
      var badge = el("div", "", title);
      badge.appendChild(el("b", "", value));
      stats.appendChild(badge);
    }
    stat("Level", g.stage);
    var lives = el("div", "mfish");
    lives.setAttribute("aria-label", g.lives + " of 3 lives left");
    for (var k = 0; k < 3; k++) {
      var fish = catIcon(lives, 2);
      if (k >= g.lives) fish.style.opacity = ".16";
    }
    stats.appendChild(lives);
    stat("Score", g.score);
    box.appendChild(stats);
    var rules = el("div", "mrules");
    ["One per color", "One per row and column", "No touching, even diagonally"].forEach(function (rule, k) {
      var item = el("div"), demo = el("span");
      demo.setAttribute("aria-hidden", "true");
      for (var i = 0; i < 9; i++) {
        var blocked = k === 0 ? i < 4 || i === 6 : k === 1 ? i % 3 === 1 || Math.floor(i / 3) === 1 : true;
        var square = el("i", blocked || i === 4 ? "dark" : "");
        if (i === 4) catIcon(square, 1);
        else if (blocked) catIcon(square, 3);
        demo.appendChild(square);
      }
      item.appendChild(demo);
      item.appendChild(el("b", "", rule));
      rules.appendChild(item);
    });
    box.appendChild(rules);
    var track = el("div", "mtrack"), grid = el("div", "mgrid");
    fill.forEach(function (v, i) { if (v === "C") found[g.regions[i]] = true; });
    track.setAttribute("aria-label", Object.keys(found).length + " of " + n + " cats found");
    for (var j = 0; j < n; j++) {
      var slot = el("span", found[j] ? "found" : "");
      slot.style.color = g.palette[j];
      catIcon(slot, found[j] ? 1 : 5);
      track.appendChild(slot);
    }
    box.appendChild(track);
    grid.setAttribute("aria-label", "Find the " + n + " cats");
    box.appendChild(grid);
    var feedback = el("p", "mnote");
    feedback.setAttribute("role", "status");
    function message() {
      feedback.textContent = g.done ? "All " + n + " cats found! Level complete." : !g.lives ? "Out of fish! Retry this level." :
        meow.note || (meow.tool === "cat" ? "Choose a square to look for a cat." : "Tap to mark or erase. Double-tap to find a cat.");
    }
    message();
    function paint(b, i) {
      var v = fill[i];
      clear(b);
      b.dataset.state = v;
      b.setAttribute("aria-label", "Row " + (Math.floor(i / n) + 1) + ", column " + (i % n + 1) + ", " + names[g.regions[i]] +
        ", " + (v === "C" ? "cat" : v === "X" ? "ruled out" : v === "x" ? "marked" : "empty"));
      if (v !== ".") catIcon(b, v === "C" ? 1 : v === "X" ? 3 : 4);
    }
    function play(i, action) {
      if (soloBusy || !g.lives || g.done || (s.challenge && !challengeLive())) return;
      if (action !== "hint" && (fill[i] === "X" || fill[i] === "C")) return;
      meow.note = "";
      if (action === "mark") {
        fill[i] = fill[i] === "." ? "x" : ".";
        paint(buttons[i], i);
        message();
        soloPush(action, {i:i + 1});
      } else {
        meow.last = 0;
        var keyboard = buttons[i] && buttons[i].matches(":focus-visible");
        soloPush(action, action === "hint" ? {} : {i:i + 1}, function (result) {
          meow.note = result.miss ? "No cat there. You lost a fish." : action === "hint" ? "One cat revealed." : "Found a cat! +25";
          meow.focus = result.i;
          setTimeout(function () {
            if (queueBusy || soloBusy) return;
            soloDraw();
            var recent = keyboard && root.querySelector(".mcell.recent");
            if (recent) recent.focus();
          }, 0);
        });
      }
    }
    var drag;
    fill.forEach(function (v, i) {
      var b = el("button", "mcell");
      b.type = "button";
      b.dataset.cell = i + 1;
      b.style.backgroundColor = g.palette[g.regions[i]];
      b.disabled = g.done || !g.lives;
      if (meow.focus === i + 1) b.classList.add("recent");
      buttons.push(b);
      paint(b, i);
      b.addEventListener("click", function (e) {
        if (e.detail && drag && drag.moved) return;
        var now = Date.now();
        var twice = e.detail && meow.last === i + 1 && now - meow.time < 415;
        meow.last = i + 1;
        meow.time = now;
        play(i, twice ? "cat" : meow.tool);
      });
      b.addEventListener("pointerdown", function () {
        drag = {start:i, mark:fill[i] !== "x", moved:false};
      });
      b.addEventListener("keydown", function (e) {
        var next = {ArrowLeft:i-1, ArrowRight:i+1, ArrowUp:i-n, ArrowDown:i+n}[e.key];
        if (next !== undefined) { e.preventDefault(); if (buttons[next]) buttons[next].focus(); }
        else if (e.key.toLowerCase() === "c") play(i, "cat");
        else if (e.key.toLowerCase() === "x") play(i, "mark");
      });
      grid.appendChild(b);
    });
    grid.addEventListener("pointermove", function (e) {
      if (!drag || !e.buttons || meow.tool !== "mark") return;
      var target = document.elementFromPoint(e.clientX, e.clientY);
      var cell = target && target.closest(".mcell");
      if (!cell) return;
      var i = Number(cell.dataset.cell) - 1;
      if (drag.start === i && !drag.moved) return;
      function stroke(k) { if (fill[k] === (drag.mark ? "." : "x")) play(k, "mark"); }
      if (!drag.moved) { stroke(drag.start); drag.moved = true; meow.last = 0; }
      stroke(i);
    });
    if (g.lives && !g.done) {
      var actions = el("div", "mactions");
      [["mark", "Mark", 4], ["cat", "Find cat", 1], ["hint", "Hint"]].forEach(function (a) {
        var btn = el("button", "plain");
        btn.dataset.tool = a[0];
        if (a[2]) { catIcon(btn, a[2]); btn.setAttribute("aria-pressed", String(a[0] === meow.tool)); }
        btn.appendChild(el("span", "", a[1]));
        btn.addEventListener("click", function () {
          if (a[0] === "hint") { play(null, "hint"); return; }
          meow.last = 0;
          meow.note = "";
          meow.tool = a[0];
          Array.from(actions.querySelectorAll("[aria-pressed]")).forEach(function (key) {
            key.setAttribute("aria-pressed", String(key === btn));
          });
          message();
        });
        actions.appendChild(btn);
      });
      box.appendChild(actions);
    }
    box.appendChild(feedback);
  };
  SOLO_TOOLS.meowdoku = function (s, tools) {
    if (!s.game || s.game.done) return;
    var retry = el("button", s.game.lives ? "plain" : "", s.game.lives ? "Start again" : "Retry level");
    retry.addEventListener("click", function () {
      if (queueBusy || (s.game.lives && !window.confirm("Clear this board and get three fish back?"))) return;
      soloSend("clear", {}, SOLO_FRESH.meowdoku);
    });
    tools.appendChild(retry);
  };

  // The sudoku: choose a square, then a number (the pad, or the keys).
  var su = { cell: null, wrong: {} };
  SOLO_FRESH.sudoku = function () { su = { cell: null, wrong: {} }; };
  SOLO.sudoku = function (s, board, card) {
    var g = s.game, fill = g.fill.split("");
    themeLine(card, s);
    var line = statusLine(card, "", !g.done);
    var grid = el("div", "sugrid");
    var boxes = [];
    for (var i = 1; i <= 81; i++) {
      (function (cell) {
        var given = g.given.charAt(cell - 1) !== "0";
        var r = Math.floor((cell - 1) / 9), c = (cell - 1) % 9;
        var b = el("button", "susq" + (given ? " given" : "") + (c % 3 === 2 && c < 8 ? " rb" : "") + (r % 3 === 2 && r < 8 ? " bb" : ""));
        b.type = "button";
        b.setAttribute("data-cell", cell);
        b.addEventListener("click", function () { if (!g.done) { su.cell = cell; paint(); b.focus(); } });
        b.addEventListener("keydown", key);
        boxes.push(b);
        grid.appendChild(b);
      })(i);
    }
    board.appendChild(grid);
    function write(v) {
      if (g.done || !su.cell || g.given.charAt(su.cell - 1) !== "0") return;
      if (fill[su.cell - 1] === String(v)) return;
      fill[su.cell - 1] = String(v);
      delete su.wrong[su.cell];
      soloPush("set", { i: su.cell, v: v });
      paint();
    }
    function key(ev) {
      if (/^[1-9]$/.test(ev.key)) { ev.preventDefault(); write(+ev.key); return; }
      if (ev.key === "0" || ev.key === "Backspace" || ev.key === "Delete") { ev.preventDefault(); write(0); return; }
      var m = { ArrowRight: 1, ArrowLeft: -1, ArrowDown: 9, ArrowUp: -9 }[ev.key];
      if (m && su.cell) {
        ev.preventDefault();
        var n = su.cell + m;
        if (n >= 1 && n <= 81 && !(m === 1 && su.cell % 9 === 0) && !(m === -1 && su.cell % 9 === 1)) { su.cell = n; paint(); boxes[n - 1].focus(); }
      }
    }
    function paint() {
      var left = 0, same = su.cell ? fill[su.cell - 1] : "0";
      boxes.forEach(function (b, k) {
        var v = fill[k], cell = k + 1;
        if (v === "0") left++;
        b.textContent = v === "0" ? "" : v;
        b.classList.toggle("sel", cell === su.cell);
        b.classList.toggle("same", same !== "0" && v === same && cell !== su.cell);
        b.classList.toggle("wrong", !!su.wrong[cell]);
        b.setAttribute("aria-label", "Row " + (Math.floor(k / 9) + 1) + ", column " + (k % 9 + 1) + ": " + (v === "0" ? "empty" : v));
      });
      line.textContent = g.done ? "Solved!" : left + (left === 1 ? " square" : " squares") + " to fill";
    }
    if (!g.done) {
      var pad = el("div", "supad");
      for (var v = 1; v <= 10; v++) {
        (function (n) {
          var b = el("button", n === 10 ? "plain" : "", n === 10 ? "Rub out" : String(n));
          b.type = "button";
          b.setAttribute("data-number", n === 10 ? 0 : n);
          b.addEventListener("click", function () { write(n === 10 ? 0 : n); });
          pad.appendChild(b);
        })(v);
      }
      board.appendChild(pad);
    }
    paint();
  };
  SOLO_TOOLS.sudoku = function (s, tools) {
    if (!s.game || s.game.done) return;
    var c = el("button", "plain", "Check");
    c.addEventListener("click", function () {
      soloPush("check", {}, function (res) {
        su.wrong = {};
        (res.wrong || []).forEach(function (n) { su.wrong[n] = true; });
        soloNote = res.wrong && res.wrong.length ? res.wrong.length + (res.wrong.length === 1 ? " number is wrong." : " numbers are wrong.") : "Nothing wrong so far.";
      });
      setTimeout(function () { if (!queueBusy) soloDraw(); }, 400);
    });
    tools.appendChild(c);
    var a = el("button", "plain", "Start again");
    a.addEventListener("click", function () { if (window.confirm("Rub out every number you've written?")) { su.wrong = {}; soloSend("clear"); } });
    tools.appendChild(a);
  };

  // Mahjong: tap a free tile, then its match.
  var mj = { pick: null, hint: null };
  SOLO_FRESH.mahjong = function () { mj = { pick: null, hint: null }; };
  var WINDS = ["東", "南", "西", "北"], DRAGONS = ["中", "發", "白"];
  function mjFace(t, b) {
    if (t.s === "dots") { b.appendChild(el("b", "mjn", t.n)); b.appendChild(el("i", "mjdots", "●")); }
    else if (t.s === "bamboo") { b.appendChild(el("b", "mjn", t.n)); b.appendChild(el("i", "mjbam", "‖")); }
    else if (t.s === "chars") { b.appendChild(el("b", "mjn", t.n)); b.appendChild(el("i", "mjchar", "萬")); }
    else if (t.s === "wind") b.appendChild(el("b", "mjbig", WINDS[t.n - 1] || "?"));
    else if (t.s === "dragon") b.appendChild(el("b", "mjbig mjd" + t.n, DRAGONS[t.n - 1] || "?"));
    else if (t.s === "flower") { b.appendChild(el("b", "mjbig mjflower", "✿")); b.appendChild(el("i", "mjsmall", t.n)); }
    else { b.appendChild(el("b", "mjbig mjseason", "❄")); b.appendChild(el("i", "mjsmall", t.n)); }
  }
  function mjName(t) {
    if (t.s === "dots" || t.s === "bamboo") return t.n + " " + t.s;
    if (t.s === "chars") return t.n + " characters";
    if (t.s === "wind") return ["East", "South", "West", "North"][t.n - 1] + " wind";
    if (t.s === "dragon") return ["Red", "Green", "White"][t.n - 1] + " dragon";
    return t.s + " " + t.n;
  }
  SOLO.mahjong = function (s, board, card) {
    var g = s.game;
    statusLine(card, g.over ? "Cleared! Every tile taken." : g.stuck ? "No pairs left to take: Shuffle mixes up the tiles left." :
      g.left + " tiles left · " + g.pairs + (g.pairs === 1 ? " pair" : " pairs") + " free now", !g.over && !g.stuck);
    card.appendChild(el("p", "note", g.name));
    var area = el("div", "mjboard");
    area.style.setProperty("--cols", g.cols);
    area.style.setProperty("--rows", g.rows);
    var order = g.tiles.map(function (t, k) { return k; }).filter(function (k) { return !g.tiles[k].gone; });
    order.sort(function (a, b) { var p = g.tiles[a], q = g.tiles[b]; return p.z - q.z || p.y - q.y || q.x - p.x; });
    order.forEach(function (k) {
      var t = g.tiles[k], i = k + 1;
      var b = el("button", "mjt" + (t.free ? " free" : "") + (mj.pick === i ? " picked" : "") + (mj.hint && mj.hint.indexOf(i) >= 0 ? " hint" : "") + (t.s === "chars" ? " red" : ""));
      b.type = "button";
      b.style.setProperty("--x", t.x);
      b.style.setProperty("--y", t.y);
      b.style.setProperty("--z", t.z);
      b.setAttribute("data-tile", i);
      b.setAttribute("aria-label", mjName(t) + (t.free ? "" : ", not free"));
      mjFace(t, b);
      b.addEventListener("click", function () {
        if (g.over) return;
        if (!t.free) { soloNote = "That tile isn't free: something is on it, or both its sides are closed."; soloDraw(); return; }
        mj.hint = null;
        if (mj.pick === null || mj.pick === i) { mj.pick = mj.pick === i ? null : i; soloNote = ""; soloDraw(); return; }
        var a = mj.pick;
        mj.pick = null;
        soloSend("take", { a: a, b: i });
      });
      area.appendChild(b);
    });
    board.appendChild(area);
  };
  SOLO_TOOLS.mahjong = function (s, tools) {
    if (!s.game || s.game.over) return;
    var h = el("button", "plain", "Hint");
    h.addEventListener("click", function () { soloSend("hint", {}, function (res) { mj.pick = null; mj.hint = res.pair || null; if (res.stuck) soloNote = "No pair to take: Shuffle."; }); });
    tools.appendChild(h);
    var sh = el("button", "plain", "Shuffle");
    sh.addEventListener("click", function () { mj.pick = mj.hint = null; soloSend("shuffle"); });
    tools.appendChild(sh);
    if (s.game.moves) {
      var u = el("button", "plain", "Undo");
      u.addEventListener("click", function () { mj.pick = mj.hint = null; soloSend("undo"); });
      tools.appendChild(u);
    }
  };

  // Pattern Tiles: tiles of a ground, a frame and a heart; tap one, then another that shares something.
  var PT = { ground: [["#d0ebff", "#4dabf7"], ["#ffe3e3", "#ff8787"], ["#d3f9d8", "#51cf66"], ["#fff3bf", "#fcc419"], ["#e5dbff", "#9775fa"], ["#ffe8cc", "#ffa94d"]],
    frame: ["#1c7ed6", "#c92a2a", "#2b8a3e", "#7048e8", "#e8590c"], heart: ["#d6336c", "#e8a100", "#0b7285", "#5c940d", "#862e9c"] };
  var ptHint = null;
  SOLO_FRESH.pattern = function () { ptHint = null; };
  function ptTile(cell) {
    var t = svg("svg", { viewBox: "0 0 40 40", "aria-hidden": "true", focusable: "false" });
    if (cell === "---") { svg("rect", { x: 2, y: 2, width: 36, height: 36, rx: 4, fill: "none", stroke: "#bbb", "stroke-dasharray": "3 3" }, t); return t; }
    svg("rect", { x: 2, y: 2, width: 36, height: 36, rx: 4, fill: "#fff" }, t);
    var gd = cell.charCodeAt(0) - 96, fr = cell.charCodeAt(1) - 96, ht = cell.charCodeAt(2) - 96;
    if (gd >= 1) {
      var tint = PT.ground[gd - 1][0], mark = PT.ground[gd - 1][1];
      svg("rect", { x: 2, y: 2, width: 36, height: 36, rx: 4, fill: tint }, t);
      var k, j;
      if (gd === 1) for (k = 0; k < 5; k++) svg("rect", { x: 4, y: 4 + k * 7, width: 32, height: 3.5, fill: mark }, t);
      else if (gd === 2) for (k = 0; k < 5; k++) svg("rect", { x: 4 + k * 7, y: 4, width: 3.5, height: 32, fill: mark }, t);
      else if (gd === 3) for (k = 0; k < 5; k++) for (j = 0; j < 5; j++) svg("circle", { cx: 6 + k * 7, cy: 6 + j * 7, r: 1.8, fill: mark }, t);
      else if (gd === 4) for (k = 0; k < 6; k++) for (j = 0; j < 6; j++) { if ((k + j) % 2 === 0) svg("rect", { x: 4 + k * 5.33, y: 4 + j * 5.33, width: 5.33, height: 5.33, fill: mark }, t); }
      else if (gd === 5) for (k = 0; k < 12; k++) for (j = 0; j < 12; j++) { if ((k + j) % 4 === 0) svg("rect", { x: 4 + k * 2.67, y: 4 + j * 2.67, width: 2.67, height: 2.67, fill: mark }, t); }
      else svg("rect", { x: 4, y: 4, width: 32, height: 32, fill: mark }, t);
    }
    svg("rect", { x: 2, y: 2, width: 36, height: 36, rx: 4, fill: "none", stroke: "#111", "stroke-width": 1.2 }, t);
    if (fr >= 1) {
      var hx = PT.frame[fr - 1];
      if (fr === 1) { svg("circle", { cx: 20, cy: 20, r: 12, fill: "#fff", stroke: hx, "stroke-width": 3 }, t); }
      else if (fr === 2) svg("rect", { x: 8, y: 8, width: 24, height: 24, fill: "#fff", stroke: hx, "stroke-width": 3 }, t);
      else if (fr === 3) svg("polygon", { points: "20,7 33,20 20,33 7,20", fill: "#fff", stroke: hx, "stroke-width": 3 }, t);
      else if (fr === 4) svg("path", { d: "M16 8 H24 V16 H32 V24 H24 V32 H16 V24 H8 V16 H16 Z", fill: hx, stroke: "#fff", "stroke-width": 1 }, t);
      else { svg("path", { d: "M9 9 L31 31 M9 31 L31 9", stroke: "#fff", "stroke-width": 7 }, t); svg("path", { d: "M9 9 L31 31 M9 31 L31 9", stroke: hx, "stroke-width": 3.5 }, t); }
    }
    if (ht >= 1) {
      var hc = PT.heart[ht - 1];
      if (ht === 1) svg("circle", { cx: 20, cy: 20, r: 4.6, fill: hc, stroke: "#fff", "stroke-width": 1.5 }, t);
      else if (ht === 2) svg("rect", { x: 15.5, y: 15.5, width: 9, height: 9, fill: hc, stroke: "#fff", "stroke-width": 1.5 }, t);
      else if (ht === 3) svg("polygon", { points: "20,14 26,20 20,26 14,20", fill: hc, stroke: "#fff", "stroke-width": 1.5 }, t);
      else if (ht === 4) svg("rect", { x: 13, y: 17.5, width: 14, height: 5, fill: hc, stroke: "#fff", "stroke-width": 1.5 }, t);
      else svg("polygon", { points: "20,14 26,25 14,25", fill: hc, stroke: "#fff", "stroke-width": 1.5 }, t);
    }
    return t;
  }
  SOLO.pattern = function (s, board, card) {
    var g = s.game;
    statusLine(card, g.over ? (g.breaks ? "Cleared! Your longest run: " + g.best + "." : "Cleared in one unbroken run of " + g.best + "!") :
      "Run " + g.run + " · best " + g.best + " · " + g.left + " left", !g.over);
    var grid = el("div", "ptgrid");
    grid.style.setProperty("--cols", g.cols);
    g.cells.forEach(function (cell, k) {
      var i = k + 1;
      var b = el("button", "ptt" + (g.at === i ? " at" : "") + (ptHint === i ? " hint" : "") + (cell === "---" ? " bare" : ""));
      b.type = "button";
      b.setAttribute("data-tile", i);
      b.setAttribute("aria-label", "Tile " + i + (cell === "---" ? ", bare" : "") + (g.at === i ? ", the one you're on" : ""));
      b.disabled = g.over || cell === "---";
      b.appendChild(ptTile(cell));
      b.addEventListener("click", function () {
        ptHint = null;
        soloSend("choose", { i: i }, function (res) {
          soloNote = res.won ? "" : res.broke ? "Nothing shared: the run starts again from this tile." : res.free ? "A bare tile: go on from any tile. The run goes on." : "";
        });
      });
      grid.appendChild(b);
    });
    board.appendChild(grid);
    if (!g.over) board.appendChild(el("p", "note", g.at ? "Now a tile with the same ground, frame or heart." : "Choose a tile to start from."));
  };
  SOLO_TOOLS.pattern = function (s, tools) {
    if (!s.game || s.game.over) return;
    var h = el("button", "plain", "Hint");
    h.addEventListener("click", function () {
      ask("POST", soloPath() + "/hint", {}).then(function (r) {
        var res = (r.data && r.data.result) || {};
        ptHint = res.tile || null;
        soloNote = res.tile ? "" : "Choose any tile: there's nothing to match yet.";
        soloDraw();
      });
    });
    tools.appendChild(h);
  };

  // Triangles: tap a dot, then another, to draw the picture's lines.
  var trPick = null;
  SOLO_FRESH.triangles = function () { trPick = null; };
  SOLO.triangles = function (s, board, card) {
    var g = s.game, colours = s.colours || {};
    statusLine(card, g.over ? "It's a " + (g.title || "picture") + "!" : g.drawn.length + " of " + g.lines + " lines drawn" + (g.misses ? " · " + g.misses + (g.misses === 1 ? " miss" : " misses") : ""), !g.over);
    var box = svg("svg", { viewBox: "-1 -1 14 14", "class": "trsvg", role: "img", "aria-label": "The dots" });
    g.filled.forEach(function (n) {
      var t = g.tris[n - 1], a = g.dots[t[0] - 1], b = g.dots[t[1] - 1], c = g.dots[t[2] - 1];
      svg("polygon", { points: a.join(",") + " " + b.join(",") + " " + c.join(","), fill: (colours[t[3]] || ["#ccc"])[0], stroke: "none" }, box);
    });
    g.drawn.forEach(function (l) {
      var a = g.dots[l[0] - 1], b = g.dots[l[1] - 1];
      svg("line", { x1: a[0], y1: a[1], x2: b[0], y2: b[1], "class": "trline" }, box);
    });
    g.dots.forEach(function (d, k) {
      var i = k + 1, left = g.counts[k];
      var dot = svg("g", { "class": "trdot" + (trPick === i ? " picked" : "") + (left ? "" : " full"), "data-dot": i, tabindex: g.over ? -1 : 0, role: "button",
        "aria-label": "Dot " + i + ": " + left + (left === 1 ? " line" : " lines") + " still to draw" }, box);
      svg("circle", { cx: d[0], cy: d[1], r: 0.62 }, dot);
      if (left && !g.over) svgText(dot, d[0], d[1] + 0.27, left, { "text-anchor": "middle", "font-size": 0.75, "font-weight": 700 });
      function choose() {
        if (g.over) return;
        if (trPick === null || trPick === i) { trPick = trPick === i ? null : i; soloDraw(); return; }
        var a = trPick;
        trPick = null;
        soloSend("join", { a: a, b: i }, function (res) { soloNote = res.miss ? "No line of the picture joins those two." : res.filled ? "" : ""; });
      }
      dot.addEventListener("click", choose);
      dot.addEventListener("keydown", function (ev) { if (ev.key === "Enter" || ev.key === " ") { ev.preventDefault(); choose(); } });
    });
    board.appendChild(box);
    if (!g.over) board.appendChild(el("p", "note", trPick ? "Now the dot to join it to." : "The number on a dot: how many lines still start there."));
  };
  SOLO_TOOLS.triangles = function (s, tools) {
    if (!s.game || s.game.over) return;
    var h = el("button", "plain", "Hint");
    h.addEventListener("click", function () { var f = trPick; trPick = null; soloSend("hint", f ? { from: f } : {}); });
    tools.appendChild(h);
  };

  if (guestLink !== null) guestStart(); else if (soloKind) soloLoad(); else if (gameId) load(); else showBoard();
})();
