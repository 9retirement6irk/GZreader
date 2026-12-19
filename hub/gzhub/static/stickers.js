/* GZreader hub: the Stickers page (managers). The Kindle's own sticker window
   (a sheet with an index tab a pack), here to edit: a tab a pack, the pack's
   stickers in rows. Drag a sticker to another place to reorder, onto another
   tab to move it there; drag a tab to reorder the packs. Upload SVG or PNG
   files (the button, or dropped on the sheet), rename by clicking a name,
   remove with the cross. Kid Pix has a tab that can't be changed: those
   stickers reach a Kindle from its Memos server, not from here.

   Every change is sent at once and the hub answers with the library as it is
   now. No markup is ever built from data: the page is made with
   createElement and textContent. */
(function () {
  "use strict";

  var root = document.getElementById("stickers");
  if (!root) { return; }
  var PREFIX = root.dataset.prefix || "";
  var CSRF = root.dataset.csrf || "";
  var MANAGER = root.dataset.manager === "1";  // (a manager's page: every pack, whose each is; a member's: their own)
  var KIDPIX = "kidpix";
  var state = null;      // the library, as the hub last sent it
  var current = null;    // the pack shown (its id), or KIDPIX
  var said = { text: "", bad: false };
  var dragged = null;    // { kind: "sticker" | "pack", id }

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
  async function upload(files, to) {
    var done = 0, refused = [];
    for (var i = 0; i < files.length; i += 1) {
      var file = files[i];
      // (bigger than any sticker may be: not sent at all)
      if (state.limits && file.size > Math.max(state.limits.png, state.limits.svg)) {
        refused.push(file.name + ": That file is too big for a sticker (1 MB at most).");
        continue;
      }
      say("Uploading " + file.name + "…");
      var data = await ask("/stickers/upload?pack=" + encodeURIComponent(to) + "&file=" + encodeURIComponent(file.name),
        { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/octet-stream", "X-CSRF-Token": CSRF }, body: file });
      if (data) { state = data; done += 1; } else { refused.push(file.name + ": " + said.text); }
    }
    said = { text: (done ? done + (done === 1 ? " sticker added. " : " stickers added. ") : "") + refused.join(" "), bad: refused.length > 0 };
    draw();
  }

  // (names edited where they are, removals asked where they are: static/inline.js, no pop-ups)
  function newPack(target) {
    window.GZInline.edit(target, "", {
      placeholder: "New pack's name", label: "The new pack's name", cls: "tabedit",
      save: async function (name) {
        var data = await post("/stickers/pack/add", { name: name });
        if (data) { current = data.made; take(data, "Pack made. Upload stickers into it, or drag some here from another pack."); }
      },
    });
  }

  function renamePack(target, p) {
    window.GZInline.edit(target, p.name, {
      label: "The pack's name", cls: "tabedit",
      save: async function (name) { take(await post("/stickers/pack/rename", { pack: p.id, name: name }), "Renamed."); },
    });
  }

  function removePack(button, p) {
    window.GZInline.confirm(button, "Remove “" + p.name + "” and its " + p.items.length + " stickers from the hub and from the Kindles that downloaded it?",
      "Remove pack", async function () {
        var data = await post("/stickers/pack/remove", { pack: p.id });
        if (data) { current = null; take(data, "Pack removed."); }
      });
  }

  function renameSticker(target, item) {
    window.GZInline.edit(target, item.name, {
      label: "The sticker's name",
      save: async function (name) { take(await post("/stickers/rename", { sticker: item.id, name: name }), "Renamed."); },
    });
  }

  async function removeSticker(item) {
    take(await post("/stickers/remove", { sticker: item.id }), "“" + item.name + "” removed.");
  }

  /* Sticker `id` of pack `p` put before sticker `before` (null: at the end). */
  async function reorder(p, id, before) {
    var ids = p.items.map(function (item) { return item.id; }).filter(function (other) { return other !== id; });
    var at = before === null ? ids.length : ids.indexOf(before);
    ids.splice(at < 0 ? ids.length : at, 0, id);
    if (ids.join() === p.items.map(function (item) { return item.id; }).join()) { draw(); return; }
    take(await post("/stickers/order", { pack: p.id, stickers: ids }), "Order saved.");
  }

  async function reorderPacks(id, before) {
    var ids = state.packs.map(function (p) { return p.id; }).filter(function (other) { return other !== id; });
    var at = before === null ? ids.length : ids.indexOf(before);
    ids.splice(at < 0 ? ids.length : at, 0, id);
    if (ids.join() === state.packs.map(function (p) { return p.id; }).join()) { draw(); return; }
    take(await post("/stickers/pack/order", { packs: ids }), "Order saved.");
  }

  async function move(id, to) {
    var target = pack(to);
    take(await post("/stickers/move", { sticker: id, pack: to }), target ? "Moved to " + target.name + "." : undefined);
  }

  /* What the sub-packs' script (static/subpacks.js) needs of this page, for pack `p`. */
  function subOptions(p) {
    return { pack: p, el: el, cellFor: function (item) { return cellFor(p, item); }, kind: "sticker",
      dragged: function () { return dragged; }, setDragged: function (value) { dragged = value; },
      base: "/stickers", post: post, take: take, reorder: function (id, before) { return reorder(p, id, before); },
      noun: "sticker", nouns: "stickers", empty: "No stickers in this pack yet. Upload SVG or PNG files, or drop them here." };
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
      var data = await post("/stickers/pack/owner", { pack: p.id, owner: owner });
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
    tab.title = "Drag to change the packs' order; drop a sticker here to move it into this pack; double-click the open one to rename it";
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
      if (what.kind === "sticker") { move(what.id, p.id); } else if (what.id !== p.id) {
        // (dropped on a tab to its right: after it; to its left: before it)
        var ids = state.packs.map(function (other) { return other.id; });
        var after = ids.indexOf(what.id) < ids.indexOf(p.id);
        var next = ids[ids.indexOf(p.id) + 1];
        reorderPacks(what.id, after ? (next === undefined ? null : next) : p.id);
      }
    });
    return tab;
  }

  function cellFor(p, item) {
    var cell = el("figure", "cell");
    cell.dataset.sticker = String(item.id);
    cell.draggable = true;
    cell.title = "Drag to another place, or onto another pack's tab";
    var picture = el("img");
    picture.alt = item.name;
    picture.loading = "lazy";
    picture.src = PREFIX + "/stickers/file/" + item.file;
    cell.appendChild(picture);
    var name = el("span", "name", item.name);
    name.title = "Click to rename";
    name.addEventListener("click", function () { renameSticker(name, item); });
    cell.appendChild(name);
    var cross = el("button", "x", "×");
    cross.type = "button";
    cross.title = "Remove this sticker";
    cross.setAttribute("aria-label", "Remove " + item.name);
    cross.addEventListener("click", function () { removeSticker(item); });
    cell.appendChild(cross);
    function side(event) {
      var box = cell.getBoundingClientRect();
      return event.clientX > box.left + box.width / 2 ? "after" : "before";
    }
    cell.addEventListener("dragstart", function (event) {
      dragged = { kind: "sticker", id: item.id };
      event.dataTransfer.effectAllowed = "move";
      event.dataTransfer.setData("text/plain", item.name);
      window.setTimeout(function () { cell.classList.add("dragging"); }, 0);
    });
    cell.addEventListener("dragend", function () { dragged = null; draw(); });
    cell.addEventListener("dragover", function (event) {
      if (!dragged || dragged.kind !== "sticker" || dragged.id === item.id) { return; }
      event.preventDefault();
      event.stopPropagation();
      cell.classList.remove("before", "after");
      cell.classList.add(side(event));
    });
    cell.addEventListener("dragleave", function () { cell.classList.remove("before", "after"); });
    cell.addEventListener("drop", function (event) {
      if (!dragged || dragged.kind !== "sticker") { return; }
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
    if (current !== KIDPIX && !pack(current)) { current = state.packs.length ? state.packs[0].id : null; }
    var p = current === KIDPIX ? null : pack(current);
    root.textContent = "";

    var tabs = el("div", "tabs");
    state.packs.forEach(function (one) { tabs.appendChild(tabFor(one)); });
    if (MANAGER) {
      // (Kid Pix: what the household's Kindles get from their Memos; not on a member's page of their own packs)
      var kid = el("div", "tabx locked" + (current === KIDPIX ? " on" : ""), "Kid Pix");
      kid.dataset.pack = KIDPIX;
      kid.style.setProperty("--tint", "#E3F1FF");
      kid.style.setProperty("--edge", "#2F80ED");
      kid.title = "Kid Pix stickers come from Memos and can't be changed here";
      kid.addEventListener("click", function () { current = KIDPIX; say(""); draw(); });
      tabs.appendChild(kid);
    }
    var plus = el("div", "tabx new", "+ New pack");
    plus.addEventListener("click", function () { newPack(plus); });
    tabs.appendChild(plus);
    root.appendChild(tabs);

    var sheet = el("div", "sheet");
    sheet.appendChild(el("h1", "", "Stickers"));
    if (current === KIDPIX) {
      sheet.appendChild(el("p", "hint", "Kid Pix stickers"));
      sheet.appendChild(el("p", "empty", "Kid Pix stickers reach a Kindle straight from its Memos server, when that Memos has them (the Memos fork does; upstream Memos doesn't). They aren't kept on the hub, so they can't be changed here."));
    } else if (!p) {
      sheet.appendChild(el("p", "empty", MANAGER ? "No packs. Make one with “+ New pack”" + (state.missing.length ? ", or put GZreader's own packs back (below)." : ".")
        : "No sticker packs of your own yet. Make one with “+ New pack”, then upload SVG or PNG stickers into it."));
    } else {
      sheet.appendChild(el("p", "hint", p.items.length + (p.items.length === 1 ? " sticker" : " stickers") + " · drag one to change the order, into a sub-pack, or onto another tab to move it · click a name to rename it"));
      var bar = el("div", "bar");
      var input = el("input");
      input.type = "file";
      input.multiple = true;
      input.accept = ".svg,.png,image/svg+xml,image/png";
      input.hidden = true;
      input.id = "stk-files";
      input.addEventListener("change", function () { if (input.files.length) { upload(Array.prototype.slice.call(input.files), p.id); } });
      var add = el("button", "b", "Upload stickers…");
      add.type = "button";
      add.title = "SVG or PNG files (PNG up to 1 MB, SVG up to 512 kB). You can also drop files on the sheet.";
      add.addEventListener("click", function () { input.click(); });
      var rename = el("button", "b", "Rename pack");
      rename.type = "button";
      rename.addEventListener("click", function () { renamePack(rename, p); });
      var remove = el("button", "b warn", "Remove pack");
      remove.type = "button";
      remove.addEventListener("click", function () { removePack(remove, p); });
      bar.appendChild(add);
      bar.appendChild(input);
      bar.appendChild(window.GZSubpacks.button(subOptions(p)));
      bar.appendChild(el("span", "gap"));
      if (MANAGER) { bar.appendChild(whoseBox(p)); }
      bar.appendChild(rename);
      bar.appendChild(remove);
      sheet.appendChild(bar);
      sheet.appendChild(window.GZSubpacks.layout(subOptions(p)));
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
      back.addEventListener("click", async function () { take(await post("/stickers/restore", {}), "Put back."); });
      foot.appendChild(back);
      foot.appendChild(el("span", "note", "Removed: " + state.missing.join(", ") + ". This adds them again as they come with GZreader."));
      root.appendChild(foot);
    }
    // packs as a file: export this pack, these packs or everything; import one (static/packfile.js)
    if (MANAGER && window.gzPackFile) {
      root.appendChild(window.gzPackFile({ prefix: PREFIX, csrf: CSRF, kind: "stickers", nouns: "sticker packs", pack: p ? { id: p.id, name: p.name } : null,
        say: say, reload: function (words, bad) {
          ask("/stickers/data", { credentials: "same-origin" }).then(function (data) {
            if (data) { state = data; said = { text: words || "", bad: !!bad }; draw(); }
          });
        } }));
    }
  }

  ask("/stickers/data", { credentials: "same-origin" }).then(function (data) {
    if (data) { state = data; draw(); } else { root.textContent = "The stickers couldn't be loaded. Reload the page."; }
  });
}());
