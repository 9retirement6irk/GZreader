/* GZreader hub: the Papers page (managers): packs of pictures other than
   stickers (gzhub/pictures.py), edited as the Stickers page edits stickers
   (static/stickers.js, which this follows): a tab a pack, the pack's pictures
   in rows. Drag a picture to another place to reorder, onto another tab to
   move it there; drag a tab to reorder the packs. Rename by clicking a name,
   remove with the cross.

   Uploading: any picture this browser can open. It is made to fit here, in
   the browser (a page's size; grey with few shades unless "In colour", pale
   when "Pale, to write over"), and sent as a PNG with a small picture of it
   for the Kindle's window. A PNG that is a page's size already is sent as it
   is. Nothing is sent anywhere but to the hub.

   Ornaments have a season: when one stands on the Kindles' shelves (the
   owner, 2026-12-20: "Allow changing the date for seasonal ornaments in the
   hub and enable adding new seasonal ornaments with dates"). Its chip under
   its name opens the season's editor (all year, or from a day to a day, which
   may run over New Year); new ones are uploaded with the season chosen above
   the sheet.

   Every change is sent at once and the hub answers with the library as it is
   now. No markup is ever built from data: the page is made with
   createElement and textContent. */
(function () {
  "use strict";

  var root = document.getElementById("pictures");
  if (!root) { return; }
  var PREFIX = root.dataset.prefix || "";
  var CSRF = root.dataset.csrf || "";
  var MANAGER = root.dataset.manager === "1";  // (a manager's page: every pack, whose each is; a member's: their own)
  var BASE = "/" + (root.dataset.kind || "papers");
  var TITLE = root.dataset.title || "Papers";
  var NOUN = root.dataset.noun || "page";
  var NOUNS = root.dataset.nouns || "pages";
  var FIT = (root.dataset.fit || "1113x1440").split("x").map(Number);
  var JPEG = root.dataset.format === "jpeg";   // (wallpapers: a JPEG in colour, a screen's size; papers: a PNG in few shades)
  var ORNAMENT = root.dataset.format === "ornament";  // (ornaments: a PNG in greys with its transparency, FIT at most; its colour picture as its tile)
  var options = { fit: "cover", pale: false, colour: JPEG, season: null };  // (season: the one new ornaments are uploaded with)
  var state = null;      // the library, as the hub last sent it
  var current = null;    // the pack shown (its id)
  var said = { text: "", bad: false };
  var dragged = null;    // { kind: "picture" | "pack", id }
  var editing = null;    // (ornaments) the one whose season is being changed (its id)
  var MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
  var DAYS = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) { node.className = cls; }
    if (text !== undefined) { node.textContent = text; }
    return node;
  }

  function say(text, bad) {
    said = { text: text || "", bad: !!bad };
    var line = root.querySelector(".say");
    if (line) { line.textContent = said.text; line.className = "say" + (said.bad ? " bad" : ""); }
  }

  async function ask(path, options) {
    var answer;
    try {
      answer = await fetch(PREFIX + path, options);
    } catch (err) {
      say("The hub didn't answer. Check the connection and try again.", true);
      return null;
    }
    var data = null;
    try { data = await answer.json(); } catch (err) { data = null; }
    if (answer.status === 403) { say("This page is out of date. Reload it and sign in again.", true); return null; }
    if (!answer.ok || !data) {
      say((data && data.why) || "That didn't work.", true);
      return null;
    }
    return data;
  }

  function post(path, body) {
    return ask(path, { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json", "X-CSRF-Token": CSRF },
      body: JSON.stringify(body || {}) });
  }

  function take(data, words) {
    if (!data) { return false; }
    state = data;
    if (words !== undefined) { said = { text: words, bad: false }; }
    draw();
    return true;
  }

  function pack(id) {
    for (var i = 0; state && i < state.packs.length; i += 1) {
      if (state.packs[i].id === id) { return state.packs[i]; }
    }
    return null;
  }

  // ------------------------------------------------------------ changes
  function blobOf(canvas, quality) {
    return new Promise(function (ok) { canvas.toBlob(function (blob) { ok(blob); }, quality ? "image/jpeg" : "image/png", quality || undefined); });
  }

  /* The picture in `file` made to fit: a PNG FIT[0] x FIT[1], white behind it; grey unless options.colour,
     in `levels` shades a channel (fewer shades: a smaller file), pale when options.pale. Returns { page, tile } (blobs). */
  async function fitted(file, levels) {
    var img = await createImageBitmap(file);
    var W = FIT[0], H = FIT[1];
    var canvas = document.createElement("canvas");
    canvas.width = W; canvas.height = H;
    var g = canvas.getContext("2d");
    g.fillStyle = "#fff"; g.fillRect(0, 0, W, H);
    var k = options.fit === "contain" ? Math.min(W / img.width, H / img.height) : Math.max(W / img.width, H / img.height);
    g.imageSmoothingQuality = "high";
    g.drawImage(img, (W - img.width * k) / 2, (H - img.height * k) / 2, img.width * k, img.height * k);
    if (img.close) { img.close(); }
    var d = g.getImageData(0, 0, W, H), px = d.data, step = JPEG ? 1 : 255 / (levels - 1);
    for (var i = 0; i < px.length; i += 4) {
      var r = px[i], gg = px[i + 1], b = px[i + 2];
      if (!options.colour) { r = gg = b = 0.299 * r + 0.587 * gg + 0.114 * b; }
      if (options.pale) { r = 255 - (255 - r) * 0.3; gg = 255 - (255 - gg) * 0.3; b = 255 - (255 - b) * 0.3; }
      px[i] = Math.round(Math.round(r / step) * step);
      px[i + 1] = Math.round(Math.round(gg / step) * step);
      px[i + 2] = Math.round(Math.round(b / step) * step);
      px[i + 3] = 255;
    }
    g.putImageData(d, 0, 0);
    var small = document.createElement("canvas");
    small.width = 200; small.height = 200;
    var sg = small.getContext("2d");
    sg.imageSmoothingQuality = "high";
    sg.drawImage(canvas, 0, 0, W, W, 0, 0, 200, 200);  // (the page's top square)
    return { page: await blobOf(canvas, JPEG ? (levels > 16 ? 0.82 : levels > 8 ? 0.68 : 0.5) : 0), tile: await blobOf(small) };
  }

  /* A PNG's width and height from its header (null when `file` isn't one). */
  async function pngSize(file) {
    var head = new DataView(await file.slice(0, 24).arrayBuffer());
    if (head.byteLength < 24 || head.getUint32(0) !== 0x89504E47 || head.getUint32(4) !== 0x0D0A1A0A) { return null; }
    return [head.getUint32(16), head.getUint32(20)];
  }

  /* An ornament from `file`: no bigger than FIT (smaller pictures as they are), its transparency kept and its clear edges
     cut away (its bottom edge stands on the shelf), in greys; its colour picture as its tile when it has colour.
     Returns { page, tile } (blobs). */
  async function ornament(file) {
    var img = await createImageBitmap(file);
    var k = Math.min(1, FIT[0] / img.width, FIT[1] / img.height);
    var W = Math.max(1, Math.round(img.width * k)), H = Math.max(1, Math.round(img.height * k));
    var canvas = document.createElement("canvas");
    canvas.width = W; canvas.height = H;
    var g = canvas.getContext("2d");
    g.imageSmoothingQuality = "high";
    g.drawImage(img, 0, 0, W, H);
    if (img.close) { img.close(); }
    var d = g.getImageData(0, 0, W, H), px = d.data;
    // (the clear edges cut away)
    var x0 = W, y0 = H, x1 = -1, y1 = -1, coloured = false;
    for (var y = 0; y < H; y += 1) {
      for (var x = 0; x < W; x += 1) {
        var i = (y * W + x) * 4;
        if (px[i + 3] > 8) {
          if (x < x0) { x0 = x; } if (x > x1) { x1 = x; } if (y < y0) { y0 = y; } if (y > y1) { y1 = y; }
          if (Math.abs(px[i] - px[i + 1]) > 12 || Math.abs(px[i + 1] - px[i + 2]) > 12) { coloured = true; }
        }
      }
    }
    if (x1 < 0) { throw new Error("nothing to see"); }
    var cw = x1 - x0 + 1, ch = y1 - y0 + 1;
    var colour = document.createElement("canvas");
    colour.width = cw; colour.height = ch;
    colour.getContext("2d").putImageData(g.getImageData(x0, y0, cw, ch), 0, 0);
    var grey = document.createElement("canvas");
    grey.width = cw; grey.height = ch;
    var gg = grey.getContext("2d");
    var gd = g.getImageData(x0, y0, cw, ch), gp = gd.data;
    for (var j = 0; j < gp.length; j += 4) {
      var v = Math.round(0.299 * gp[j] + 0.587 * gp[j + 1] + 0.114 * gp[j + 2]);
      gp[j] = gp[j + 1] = gp[j + 2] = v;
    }
    gg.putImageData(gd, 0, 0);
    return { page: await blobOf(grey), tile: coloured ? await blobOf(colour) : null };
  }

  /* What to send for `file`: itself when it is a PNG of a page's size already and small enough;
     else made to fit, in fewer shades until it is small enough. Null: this browser can't open it. */
  async function prepared(file) {
    var limit = state.limits.bytes;
    if (ORNAMENT) {
      var orn;
      try { orn = await ornament(file); } catch (err) { return null; }
      return orn.page && orn.page.size <= limit ? orn : { tooBig: true };
    }
    var size = await pngSize(file);
    if (!JPEG && size && size[0] === FIT[0] && size[1] === FIT[1] && file.size <= limit) {
      var made = null;
      try { made = await fitted(file, 256); } catch (err) { made = null; }
      return { page: file, tile: made && made.tile };
    }
    // (a JPEG keeps every shade: the steps are its quality, lower each time; a PNG gets fewer shades each time)
    var steps = JPEG ? [256, 12, 6] : (options.colour ? [16, 8, 6, 4] : [16, 8, 4]);
    for (var i = 0; i < steps.length; i += 1) {
      var out;
      try { out = await fitted(file, steps[i]); } catch (err) { return null; }
      if (out.page && out.page.size <= limit) { return out; }
    }
    return { tooBig: true };
  }

  function send(path, blob) {
    return ask(path, { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/octet-stream", "X-CSRF-Token": CSRF }, body: blob });
  }

  async function upload(files, to) {
    var done = 0, books = 0, refused = [];
    for (var i = 0; i < files.length; i += 1) {
      var file = files[i];
      if (BASE === "/papers" && (file.type === "application/pdf" || /\.pdf$/i.test(file.name))) {
        if (file.size > state.limits.book) { refused.push(file.name + ": a PDF book can be 24 MB at most."); continue; }
        say("Uploading " + file.name + " and making its cover…");
        var book = await send(BASE + "/book?pack=" + encodeURIComponent(to) + "&file=" + encodeURIComponent(file.name), file);
        if (!book) { refused.push(file.name + ": " + said.text); continue; }
        state = book;
        books += 1;
        continue;
      }
      say("Making " + file.name + " fit…");
      var out = await prepared(file);
      if (!out) { refused.push(file.name + ": this browser can't open that picture."); continue; }
      if (out.tooBig) { refused.push(file.name + ": still too big after making it fit." + (JPEG ? "" : " Try it without “In colour”, or with “Pale”.")); continue; }
      say("Uploading " + file.name + "…");
      var data = await send(BASE + "/upload?pack=" + encodeURIComponent(to) + "&file=" + encodeURIComponent(file.name)
        + (ORNAMENT && options.season ? "&season=" + options.season.join("-") : ""), out.page);
      if (!data) { refused.push(file.name + ": " + said.text); continue; }
      state = data; done += 1;
      if (out.tile) {
        var tiled = await send(BASE + "/tile?picture=" + encodeURIComponent(data.made), out.tile);
        if (tiled) { state = tiled; }
      }
    }
    said = { text: (done ? done + " " + (done === 1 ? NOUN : NOUNS) + " added. " : "")
      + (books ? books + (books === 1 ? " book" : " books") + " added. " : "") + refused.join(" "), bad: refused.length > 0 };
    draw();
  }

  // (names edited where they are, removals asked where they are: static/inline.js, no pop-ups)
  function newPack(target) {
    window.GZInline.edit(target, "", {
      placeholder: "New pack's name", label: "The new pack's name", cls: "tabedit",
      save: async function (name) {
        var data = await post(BASE + "/pack/add", { name: name });
        if (data) { current = data.made; take(data, "Pack made. Upload " + NOUNS + " into it, or drag some here from another pack."); }
      },
    });
  }

  function renamePack(target, p) {
    window.GZInline.edit(target, p.name, {
      label: "The pack's name", cls: "tabedit",
      save: async function (name) { take(await post(BASE + "/pack/rename", { pack: p.id, name: name }), "Renamed."); },
    });
  }

  function itemCount(p) {
    var books = p.items.filter(function (item) { return item.book; }).length;
    var pages = p.items.length - books;
    var count = pages + " " + (pages === 1 ? NOUN : NOUNS);
    return books ? (pages ? count + ", " : "") + books + (books === 1 ? " book" : " books") : count;
  }

  function removePack(button, p) {
    window.GZInline.confirm(button, "Remove “" + p.name + "” and its " + itemCount(p) + " from the hub and from the Kindles that downloaded it?",
      "Remove pack", async function () {
        var data = await post(BASE + "/pack/remove", { pack: p.id });
        if (data) { current = null; take(data, "Pack removed."); }
      });
  }

  function renamePicture(target, item) {
    window.GZInline.edit(target, item.name, {
      label: "The " + (item.book ? "book" : NOUN) + "'s name",
      save: async function (name) { take(await post(BASE + "/rename", { picture: item.id, name: name }), "Renamed."); },
    });
  }

  // ------------------------------------------------------------ an ornament's season
  function shortSeason(season) {
    function day(m, d) { return d + " " + MONTHS[m - 1].slice(0, 3); }
    if (season[0] === season[2] && season[1] === season[3]) { return day(season[0], season[1]); }
    return day(season[0], season[1]) + " – " + day(season[2], season[3]);
  }

  /* A day of the year to choose: a month and its days. onChange() after each change; .get(): [month, day]. */
  function dayPicker(md, id, label, onChange) {
    var box = el("span", "daypick");
    var month = el("select");
    month.id = id + "-month";
    month.setAttribute("aria-label", label + ": month");
    MONTHS.forEach(function (name, i) {
      var o = el("option", "", name);
      o.value = String(i + 1);
      o.selected = i + 1 === md[0];
      month.appendChild(o);
    });
    var day = el("select");
    day.id = id + "-day";
    day.setAttribute("aria-label", label + ": day");
    function days(keep) {
      day.textContent = "";
      var last = DAYS[Number(month.value) - 1];
      for (var d = 1; d <= last; d += 1) {
        var o = el("option", "", String(d));
        o.value = String(d);
        o.selected = d === Math.min(keep, last);
        day.appendChild(o);
      }
    }
    days(md[1]);
    month.addEventListener("change", function () { days(Number(day.value)); onChange(); });
    day.addEventListener("change", onChange);
    box.appendChild(day);
    box.appendChild(month);
    box.get = function () { return [Number(month.value), Number(day.value)]; };
    return box;
  }

  /* A season to choose: All year, or from a day to a day. `value`: null or [month, day, month, day]; onChange(value). */
  function seasonPicker(value, id, onChange) {
    var box = el("span", "seasonpick");
    var mode = el("select");
    mode.id = id + "-mode";
    mode.setAttribute("aria-label", "When it stands");
    [["", "All year"], ["dates", "Between two dates"]].forEach(function (one) {
      var o = el("option", "", one[1]);
      o.value = one[0];
      o.selected = (one[0] === "dates") === !!value;
      mode.appendChild(o);
    });
    var dates = el("span", "dates");
    function now() { return mode.value ? from.get().concat(to.get()) : null; }
    function changed() { onChange(now()); }
    var from = dayPicker(value ? [value[0], value[1]] : [12, 1], id + "-from", "From", changed);
    var to = dayPicker(value ? [value[2], value[3]] : [12, 31], id + "-to", "To", changed);
    dates.appendChild(el("span", "", "from"));
    dates.appendChild(from);
    dates.appendChild(el("span", "", "to"));
    dates.appendChild(to);
    dates.hidden = !value;
    mode.addEventListener("change", function () { dates.hidden = !mode.value; changed(); });
    box.appendChild(mode);
    box.appendChild(dates);
    return box;
  }

  /* The season of ornament `item`, to change: above the pack's ornaments. */
  function seasonEditor(item) {
    var box = el("div", "seasonedit");
    box.setAttribute("role", "group");
    box.setAttribute("aria-label", "When " + item.name + " stands");
    box.appendChild(el("h2", "", "When “" + item.name + "” stands on the shelves"));
    var value = item.season || null;
    box.appendChild(seasonPicker(value, "season-" + item.id, function (v) { value = v; }));
    var row = el("div", "bar");
    var save = el("button", "b", "Save");
    save.type = "button";
    save.addEventListener("click", async function () {
      var data = await post(BASE + "/season", { picture: item.id, season: value });
      if (!data) { return; }
      editing = null;
      var now = null;
      data.packs.forEach(function (one) { one.items.forEach(function (it) { if (it.id === item.id) { now = it; } }); });
      take(data, now && now.when ? "“" + item.name + "” stands " + now.when + ", every year." : "“" + item.name + "” stands all year.");
    });
    var cancel = el("button", "b", "Cancel");
    cancel.type = "button";
    cancel.addEventListener("click", function () { editing = null; draw(); });
    row.appendChild(save);
    row.appendChild(cancel);
    box.appendChild(row);
    box.appendChild(el("p", "hint", "A season may run over New Year (20 November to 6 January). The Kindles take it at their next check-in; one ticked or unticked by hand on a Kindle stays so."));
    return box;
  }

  async function removePicture(item) {
    take(await post(BASE + "/remove", { picture: item.id }), "“" + item.name + "” removed.");
  }

  /* Picture `id` of pack `p` put before picture `before` (null: at the end). */
  async function reorder(p, id, before) {
    var ids = p.items.map(function (item) { return item.id; }).filter(function (other) { return other !== id; });
    var at = before === null ? ids.length : ids.indexOf(before);
    ids.splice(at < 0 ? ids.length : at, 0, id);
    if (ids.join() === p.items.map(function (item) { return item.id; }).join()) { draw(); return; }
    take(await post(BASE + "/order", { pack: p.id, pictures: ids }), "Order saved.");
  }

  async function reorderPacks(id, before) {
    var ids = state.packs.map(function (p) { return p.id; }).filter(function (other) { return other !== id; });
    var at = before === null ? ids.length : ids.indexOf(before);
    ids.splice(at < 0 ? ids.length : at, 0, id);
    if (ids.join() === state.packs.map(function (p) { return p.id; }).join()) { draw(); return; }
    take(await post(BASE + "/pack/order", { packs: ids }), "Order saved.");
  }

  async function move(id, to) {
    var target = pack(to);
    take(await post(BASE + "/move", { picture: id, pack: to }), target ? "Moved to " + target.name + "." : undefined);
  }

  /* What the sub-packs' script (static/subpacks.js) needs of this page, for pack `p`. */
  function subOptions(p) {
    return { pack: p, el: el, cellFor: function (item) { return cellFor(p, item); }, kind: "picture",
      dragged: function () { return dragged; }, setDragged: function (value) { dragged = value; },
      base: BASE, post: post, take: take, reorder: function (id, before) { return reorder(p, id, before); },
      noun: NOUN, nouns: NOUNS, empty: BASE === "/papers" ? "Upload pictures or PDF books, or drop them here."
        : "No " + NOUNS + " in this pack yet. Upload photos or pictures, or drop them here." };
  }

  /* GZreader's pages taken out of pack `p` (one of GZreader's), each with Put back. */
  function leftOut(p) {
    var box = el("details", "leftout");
    box.appendChild(el("summary", "", "GZreader's pages left out of this pack (" + p.left_out.length + ")"));
    var list = el("ul");
    p.left_out.forEach(function (one) {
      var row = el("li");
      row.appendChild(el("span", "", one.name + (one.book ? " (planner book)" : "") + (one.group ? " · " + one.group : "")));
      var back = el("button", "b", "Put back");
      back.type = "button";
      back.dataset.ref = one.ref;
      back.addEventListener("click", async function () {
        take(await post(BASE + "/put-back", { pack: p.id, ref: one.ref }), "“" + one.name + "” is back" + (one.group ? " in " + one.group : "") + ".");
      });
      row.appendChild(back);
      list.appendChild(row);
    });
    box.appendChild(list);
    return box;
  }

  /* Whose pack `p` is, in words: "" for the household's. */
  function whose(p) {
    if (p.owner === null || p.owner === undefined) { return ""; }
    if (state.me && p.owner === state.me.id) { return "Yours"; }
    for (var i = 0; state.people && i < state.people.length; i += 1) {
      if (state.people[i].id === p.owner) { return state.people[i].name + "'s"; }
    }
    return "Someone's";
  }

  /* A manager's choice of whose pack `p` is: everyone's, or one person's own (only their Kindles get it). */
  function whoseBox(p) {
    var box = el("label", "whosebox", "Whose pack ");
    var pick = el("select");
    pick.id = "whose";
    var all = el("option", "", "Everyone's");
    all.value = "";
    pick.appendChild(all);
    (state.people || []).forEach(function (one) {
      var o = el("option", "", state.me && one.id === state.me.id ? "Your own" : one.name + "'s own");
      o.value = String(one.id);
      pick.appendChild(o);
    });
    pick.value = p.owner === null || p.owner === undefined ? "" : String(p.owner);
    pick.addEventListener("change", async function () {
      var owner = pick.value === "" ? null : Number(pick.value);
      var data = await post(BASE + "/pack/owner", { pack: p.id, owner: owner });
      if (!data) { draw(); return; }
      var mine = state.me && owner === state.me.id;
      take(data, owner === null ? "“" + p.name + "” is everyone's: every Kindle of the hub can download it."
        : "“" + p.name + "” is " + (mine ? "your own now: only your Kindles" : whose({ owner: owner }) + " own now: only their Kindles") + " can download it.");
    });
    box.appendChild(pick);
    return box;
  }

  // ------------------------------------------------------------ drawing the page
  function hasFiles(event) {
    var types = event.dataTransfer && event.dataTransfer.types;
    return !!types && Array.prototype.indexOf.call(types, "Files") >= 0;
  }

  function tabFor(p) {
    var tab = el("div", "tabx" + (p.id === current ? " on" : ""), p.name);
    tab.dataset.pack = String(p.id);
    tab.style.setProperty("--tint", p.tint);
    tab.style.setProperty("--edge", p.edge);
    if (MANAGER && whose(p)) { tab.appendChild(el("span", "whose", whose(p))); }
    tab.title = "Drag to change the packs' order; drop a " + NOUN + " here to move it into this pack; double-click the open one to rename it";
    tab.draggable = true;
    tab.addEventListener("click", function () { if (current !== p.id) { current = p.id; say(""); draw(); } });
    // (the pack shown: a double-click on its tab renames it there)
    tab.addEventListener("dblclick", function () { if (current === p.id) { renamePack(tab, p); } });
    tab.addEventListener("dragstart", function (event) {
      dragged = { kind: "pack", id: p.id };
      event.dataTransfer.effectAllowed = "move";
      event.dataTransfer.setData("text/plain", p.name);
    });
    tab.addEventListener("dragend", function () { dragged = null; draw(); });
    tab.addEventListener("dragover", function (event) {
      if (!dragged || dragged.kind === "group" || (dragged.kind === "pack" && dragged.id === p.id)) { return; }
      event.preventDefault();
      tab.classList.add("over");
    });
    tab.addEventListener("dragleave", function () { tab.classList.remove("over"); });
    tab.addEventListener("drop", function (event) {
      event.preventDefault();
      var what = dragged;
      dragged = null;
      if (!what || what.kind === "group") { return; }
      if (what.kind === "picture") { move(what.id, p.id); } else if (what.id !== p.id) {
        // (dropped on a tab to its right: after it; to its left: before it)
        var ids = state.packs.map(function (other) { return other.id; });
        var after = ids.indexOf(what.id) < ids.indexOf(p.id);
        var next = ids[ids.indexOf(p.id) + 1];
        reorderPacks(what.id, after ? (next === undefined ? null : next) : p.id);
      }
    });
    return tab;
  }

  // A missing setting inherits. An empty string deliberately suppresses #planner, too.
  function tagNames(tags) {
    return tags ? "#" + tags.split(" ").join(" #") : "No tags";
  }

  function tagButton(p, item) {
    var own = item || p;
    var inherited = item && item.tags === undefined;
    var tags = inherited ? p.tags : own.tags;
    var shown = tags === undefined ? (item && item.book ? "#planner" : "+ Tags") : tagNames(tags);
    var button = el("button", (item ? "paper-tags" : "b pack-tags") + (own.tags !== undefined ? " set" : ""),
      item ? shown : "Pack tags" + (tags === undefined ? "…" : " · " + shown));
    button.type = "button";
    button.title = (item ? "Tags for " : "Pack tags for ") + own.name +
      (tags !== undefined || (item && item.book) ? " · " + shown : "") + (inherited && p.tags !== undefined ? " (from pack)" : "");
    button.setAttribute("aria-label", button.title);
    button.addEventListener("click", function () { editTags(p, item); });
    return button;
  }

  function editTags(p, item) {
    var own = item || p;
    var dialog = el("dialog", "tag-editor");
    dialog.setAttribute("aria-labelledby", "tag-title");
    var form = el("form");
    var heading = el("h2", "", (item ? "Tags for " : "Pack tags for ") + own.name);
    heading.id = "tag-title";
    form.appendChild(heading);
    form.appendChild(el("p", "hint", item ? "Applies to new drawings from this " + (item.book ? "book." : "page.") :
      "Applies to new drawings from this pack, except where a page or book has its own setting."));

    function choice(value, text, checked) {
      var label = el("label");
      var radio = el("input");
      radio.type = "radio";
      radio.name = "mode";
      radio.value = value;
      radio.checked = checked;
      label.appendChild(radio);
      label.appendChild(el("span", "", text));
      form.appendChild(label);
      return radio;
    }
    var fallback = item ? "Use pack setting · " + tagNames(p.tags === undefined && item.book ? "planner" : p.tags)
      : "Use defaults · #planner for books, no tags for pages";
    var inherit = choice("inherit", fallback, own.tags === undefined);
    var none = choice("none", "No tags", own.tags === "");
    var custom = choice("custom", "Custom tags", !!own.tags);
    var field = el("input");
    field.type = "text";
    field.setAttribute("aria-label", "Tag names");
    field.placeholder = "#coloring #art";
    field.value = own.tags ? tagNames(own.tags) : "";
    field.maxLength = 512;
    field.addEventListener("input", function () { custom.checked = true; });
    custom.addEventListener("change", function () { field.focus(); });
    form.appendChild(field);
    form.appendChild(el("p", "hint", "Separate up to eight tags with spaces or commas. The # is optional."));
    var error = el("p", "bad");
    error.setAttribute("role", "alert");
    form.appendChild(error);
    var actions = el("div", "pack-actions");
    var cancel = el("button", "b", "Cancel");
    cancel.type = "button";
    cancel.addEventListener("click", function () { dialog.close(); });
    var save = el("button", "b", "Save tags");
    save.type = "submit";
    actions.appendChild(cancel);
    actions.appendChild(save);
    form.appendChild(actions);
    form.addEventListener("submit", async function (event) {
      event.preventDefault();
      var tags = inherit.checked ? null : none.checked ? "" : field.value.trim();
      if (custom.checked && !tags) {
        error.textContent = "Enter a tag or choose No tags.";
        field.focus();
        return;
      }
      save.disabled = cancel.disabled = true;
      var data = await post(BASE + (item ? "/tags" : "/pack/tags"), item ? { picture: item.id, tags: tags } : { pack: p.id, tags: tags });
      save.disabled = cancel.disabled = false;
      if (!data) { error.textContent = said.text; return; }
      dialog.close();
      take(data, "Tags saved. Kindles get them with the next pack update.");
      var next = root.querySelector(item ? '[data-picture="' + item.id + '"] .paper-tags' : ".pack-tags");
      if (next) { next.focus({ preventScroll: true }); }
    });
    dialog.appendChild(form);
    dialog.addEventListener("cancel", function (event) { if (save.disabled) { event.preventDefault(); } });
    dialog.addEventListener("close", function () { dialog.remove(); });
    root.appendChild(dialog);
    dialog.showModal();
  }

  function cellFor(p, item) {
    var cell = el("figure", "cell");
    cell.dataset.picture = String(item.id);
    cell.draggable = true;
    cell.title = "Drag to another place, or onto another pack's tab";
    var picture = el("img");
    picture.alt = item.name;
    picture.loading = "lazy";
    picture.src = PREFIX + BASE + "/file/" + item.file;
    cell.appendChild(picture);
    if (item.builtin) {
      // (one of GZreader's own pages: the Kindle draws it; here it's only arranged)
      var gz = el("span", "gz" + (item.book ? " book" : ""), item.book ? "GZ · Book" : "GZ");
      gz.title = item.book ? "One of GZreader's planner books: a note of many linked pages, made on the Kindle for a new drawing. Rename, move or remove it here."
        : "One of GZreader's own pages: the Kindle draws it (a dated one for this month). Rename, move or remove it here.";
      cell.appendChild(gz);
    } else if (item.book) {
      cell.classList.add("pdf");
      var badge = el("span", "gz book", "PDF · Book");
      badge.title = "Start a new drawing on your Kindle and choose this cover to open a fresh copy with its links.";
      cell.appendChild(badge);
    }
    var name = el("span", "name", item.name);
    name.title = "Click to rename";
    name.addEventListener("click", function () { renamePicture(name, item); });
    cell.appendChild(name);
    if (BASE === "/papers") { cell.appendChild(tagButton(p, item)); }
    if (ORNAMENT) {
      // (when it stands: a click to change it)
      var when = el("button", "season" + (item.season ? " on" : "") + (editing === item.id ? " editing" : ""), item.season ? shortSeason(item.season) : "All year");
      when.type = "button";
      when.title = item.season ? "Stands " + (item.when || shortSeason(item.season)) + ". Click to change its season." : "Stands all year. Click to give it a season.";
      when.addEventListener("click", function () {
        editing = editing === item.id ? null : item.id;
        draw();
        var panel = root.querySelector(".seasonedit");
        if (panel) {
          panel.scrollIntoView({ block: "nearest" });
          panel.querySelector("select").focus();
        }
      });
      cell.appendChild(when);
    }
    var cross = el("button", "x", "×");
    cross.type = "button";
    cross.title = "Remove this " + (item.book ? "book" : NOUN);
    cross.setAttribute("aria-label", "Remove " + item.name);
    cross.addEventListener("click", function () { removePicture(item); });
    cell.appendChild(cross);
    function side(event) {
      var box = cell.getBoundingClientRect();
      return event.clientX > box.left + box.width / 2 ? "after" : "before";
    }
    cell.addEventListener("dragstart", function (event) {
      dragged = { kind: "picture", id: item.id };
      event.dataTransfer.effectAllowed = "move";
      event.dataTransfer.setData("text/plain", item.name);
      window.setTimeout(function () { cell.classList.add("dragging"); }, 0);
    });
    cell.addEventListener("dragend", function () { dragged = null; draw(); });
    cell.addEventListener("dragover", function (event) {
      if (!dragged || dragged.kind !== "picture" || dragged.id === item.id) { return; }
      event.preventDefault();
      event.stopPropagation();
      cell.classList.remove("before", "after");
      cell.classList.add(side(event));
    });
    cell.addEventListener("dragleave", function () { cell.classList.remove("before", "after"); });
    cell.addEventListener("drop", function (event) {
      if (!dragged || dragged.kind !== "picture") { return; }
      event.preventDefault();
      event.stopPropagation();
      var id = dragged.id;
      dragged = null;
      var before = item.id;
      if (side(event) === "after") {
        var at = p.items.indexOf(item);
        before = at + 1 < p.items.length ? p.items[at + 1].id : null;
      }
      window.GZSubpacks.place(subOptions(p), id, item, before);
    });
    return cell;
  }

  function draw() {
    if (!state) { return; }
    if (!pack(current)) { current = state.packs.length ? state.packs[0].id : null; }
    var p = pack(current);
    root.textContent = "";

    var tabs = el("div", "tabs");
    state.packs.forEach(function (one) { tabs.appendChild(tabFor(one)); });
    var plus = el("div", "tabx new", "+ New pack");
    plus.addEventListener("click", function () { newPack(plus); });
    tabs.appendChild(plus);
    root.appendChild(tabs);

    var sheet = el("div", "sheet");
    sheet.appendChild(el("h1", "", TITLE));
    if (!p) {
      sheet.appendChild(el("p", "empty", MANAGER ? "No packs. Make one with “+ New pack”" + (state.missing.length ? ", or put GZreader's own packs back (below)." : ".")
        : "No " + NOUN + " packs of your own yet. Make one with “+ New pack”, then upload " + NOUNS + " into it."));
    } else {
      sheet.appendChild(el("p", "hint", itemCount(p) + " · drag one to change the order, into a sub-pack, or onto another tab to move it · click a name to rename it"));
      var bar = el("div", "bar");
      var input = el("input");
      input.type = "file";
      input.multiple = true;
      input.accept = "image/*";
      input.hidden = true;
      input.id = "pic-files";
      input.addEventListener("change", function () { if (input.files.length) { upload(Array.prototype.slice.call(input.files), p.id); } });
      var add = el("button", "b", "Upload " + NOUNS + "…");
      add.type = "button";
      add.title = "Photos and pictures: each is made to fit here before it is sent. You can also drop files on the sheet.";
      add.addEventListener("click", function () { input.click(); });
      var rename = el("button", "b", "Rename pack");
      rename.type = "button";
      rename.addEventListener("click", function () { renamePack(rename, p); });
      var remove = el("button", "b warn", "Remove pack");
      remove.type = "button";
      remove.addEventListener("click", function () { removePack(remove, p); });
      bar.appendChild(add);
      bar.appendChild(input);
      if (BASE === "/papers") {
        var books = el("input");
        books.type = "file";
        books.multiple = true;
        books.accept = ".pdf,application/pdf";
        books.hidden = true;
        books.id = "pic-books";
        books.addEventListener("change", function () { if (books.files.length) { upload(Array.prototype.slice.call(books.files), p.id); } });
        var addBooks = el("button", "b", "Upload books…");
        addBooks.type = "button";
        addBooks.title = "PDF planners and coloring books up to 24 MB each. All pages and links are kept.";
        addBooks.addEventListener("click", function () { books.click(); });
        bar.appendChild(addBooks);
        bar.appendChild(books);
      }
      bar.appendChild(window.GZSubpacks.button(subOptions(p)));
      if (BASE === "/papers") { bar.appendChild(tagButton(p)); }
      bar.appendChild(el("span", "gap"));
      var actions = el("div", "pack-actions");
      if (MANAGER) { actions.appendChild(whoseBox(p)); }
      actions.appendChild(rename);
      actions.appendChild(remove);
      bar.appendChild(actions);
      sheet.appendChild(bar);
      // how an uploaded picture is made to fit
      var opts = el("div", "opts");
      if (BASE === "/papers") { opts.appendChild(el("strong", "", "Images only")); }
      var fit = el("select");
      fit.id = "pic-fit";
      [["cover", "Fill the " + NOUN + " (edges cropped)"], ["contain", "Whole picture (white edges)"]].forEach(function (one) {
        var o = el("option", "", one[1]);
        o.value = one[0];
        o.selected = options.fit === one[0];
        fit.appendChild(o);
      });
      fit.addEventListener("change", function () { options.fit = fit.value; });
      opts.appendChild(fit);
      (JPEG ? [["pale", "Pale, so Home stays easy to read"]] : [["pale", "Pale, to write over"], ["colour", "In colour (colour Kindles)"]]).forEach(function (one) {
        var label = el("label", "", " " + one[1]);
        var box = el("input");
        box.type = "checkbox";
        box.id = "pic-" + one[0];
        box.checked = options[one[0]];
        box.addEventListener("change", function () { options[one[0]] = box.checked; });
        label.insertBefore(box, label.firstChild);
        opts.appendChild(label);
      });
      if (ORNAMENT) {
        // (an ornament is made the one way: greys with its transparency kept, and its colour picture for colour Kindles;
        // uploaded with the season chosen here)
        sheet.appendChild(el("p", "opts", "A photo of one thing works best, on a clear background (a PNG with transparency). Each is made " + FIT[0]
          + " pixels at most, in greys, with its colour picture for colour Kindles; its bottom edge stands on the shelf."));
        var upseason = el("div", "opts upseason");
        upseason.appendChild(el("span", "", "New ones stand:"));
        upseason.appendChild(seasonPicker(options.season, "pic-season", function (v) { options.season = v; }));
        sheet.appendChild(upseason);
        var shown = null;
        p.items.forEach(function (it) { if (it.id === editing) { shown = it; } });
        if (shown) { sheet.appendChild(seasonEditor(shown)); } else { editing = null; }
      } else {
        sheet.appendChild(opts);
      }
      sheet.appendChild(window.GZSubpacks.layout(subOptions(p)));
      if (p.left_out && p.left_out.length) { sheet.appendChild(leftOut(p)); }
      // files dropped on the sheet: uploaded into this pack
      sheet.addEventListener("dragover", function (event) { if (hasFiles(event)) { event.preventDefault(); sheet.classList.add("drop"); } });
      sheet.addEventListener("dragleave", function () { sheet.classList.remove("drop"); });
      sheet.addEventListener("drop", function (event) {
        if (!hasFiles(event)) { return; }
        event.preventDefault();
        sheet.classList.remove("drop");
        upload(Array.prototype.slice.call(event.dataTransfer.files), p.id);
      });
    }
    root.appendChild(sheet);
    root.appendChild(el("p", "say" + (said.bad ? " bad" : ""), said.text));

    if (MANAGER && state.missing.length) {
      var foot = el("div", "foot");
      var back = el("button", "b", "Put GZreader's packs back");
      back.type = "button";
      back.addEventListener("click", async function () { take(await post(BASE + "/restore", {}), "Put back."); });
      foot.appendChild(back);
      foot.appendChild(el("span", "note", "Removed: " + state.missing.join(", ") + ". This adds them again as they come with GZreader."));
      root.appendChild(foot);
    }
    // packs as a file: export this pack, these packs or everything; import one (static/packfile.js)
    if (MANAGER && window.gzPackFile) {
      var shown = pack(current);
      root.appendChild(window.gzPackFile({ prefix: PREFIX, csrf: CSRF, kind: BASE.slice(1), nouns: (BASE === "/papers" ? "paper" : NOUN) + " packs", pack: shown ? { id: shown.id, name: shown.name } : null,
        say: say, reload: function (words, bad) {
          ask(BASE + "/data", { credentials: "same-origin" }).then(function (data) {
            if (data) { state = data; said = { text: words || "", bad: !!bad }; draw(); }
          });
        } }));
    }
  }

  ask(BASE + "/data", { credentials: "same-origin" }).then(function (data) {
    if (data) { state = data; draw(); } else { root.textContent = "The " + NOUNS + " couldn't be loaded. Reload the page."; }
  });
}());
