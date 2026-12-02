/* GZreader hub: sub-packs on the Stickers, Papers and Wallpapers pages.

   A pack with sub-packs shows a section each (the Kindle's own Paper window
   has them as chips: Lines, Grids and dots, Layouts), after the pack's items
   that are in none. A sub-pack can hold sub-packs of its own, three deep (the
   owner, 2026-12-01), shown inside it. Each section folds away with its ▾ (and
   stays folded in this browser).

   Drag a sticker or page into a section to put it in that sub-pack (onto
   another one to place it before it), or onto another pack's tab to move it
   there. Drag a sub-pack's heading onto another heading to put it before that
   one, or into another sub-pack to put it inside. Click a name to rename it
   there and then; "+ Sub-pack" makes one inside; the cross takes it away (its
   items and sub-packs stay where it was). "New sub-pack" makes one in the pack.

   No markup is ever built from data: createElement and textContent only. */
(function () {
  "use strict";

  var MAX_DEPTH = 3;

  /* What the page gives:
       pack       the pack shown ({ id, groups: [ { id, name, parent, depth } ], items: [ { id, group } ] })
       el         the page's el(tag, cls, text)
       cellFor    item -> its cell (its own drop calls place)
       kind       "sticker" | "picture": what's dragged (the page's own dragged.kind)
       dragged / setDragged   the page's drag in progress
       base       "/stickers", "/papers" or "/wallpapers"
       post, take the page's own
       reorder    (id, before) for a pack without sub-packs
       noun, nouns, empty   words */
  function api(o) {
    function group(id) {
      for (var i = 0; i < o.pack.groups.length; i += 1) { if (o.pack.groups[i].id === id) { return o.pack.groups[i]; } }
      return null;
    }
    async function put(id, groupId, before) {
      var g = group(groupId);
      var body = { pack: o.pack.id, group: groupId, before: before };
      body[o.kind] = id;
      o.take(await o.post(o.base + "/move", body), g ? "Put in “" + g.name + "”." : "Taken out of its sub-pack.");
    }
    /* A box for the new sub-pack's name where `button` was; made inside `parent` (null: in the pack). */
    function add(button, parent) {
      window.GZInline.edit(button, "", {
        placeholder: parent ? "Name (inside " + parent.name + ")" : "New sub-pack's name, e.g. Lines",
        label: "The new sub-pack's name",
        save: async function (name) {
          o.take(await o.post(o.base + "/group/add", { pack: o.pack.id, name: name, parent: parent ? parent.id : null }),
            "Sub-pack made" + (parent ? " inside “" + parent.name + "”" : "") + ". Drag " + o.nouns + " into it.");
        },
      });
    }
    function rename(target, g) {
      window.GZInline.edit(target, g.name, {
        label: "The sub-pack's name",
        save: async function (name) { o.take(await o.post(o.base + "/group/rename", { group: g.id, name: name }), "Renamed."); },
      });
    }
    async function drop(g) { o.take(await o.post(o.base + "/group/remove", { group: g.id }), "Sub-pack “" + g.name + "” taken away."); }
    function remove(button, g) {
      var n = o.pack.items.filter(function (item) { return item.group === g.id; }).length;
      var kids = o.pack.groups.filter(function (one) { return one.parent === g.id; }).length;
      if (!n && !kids) { return drop(g); }
      var where = g.parent ? "“" + group(g.parent).name + "”" : "the pack";
      var what = [n ? n + " " + (n === 1 ? o.noun : o.nouns) : "", kids ? kids + " sub-pack" + (kids === 1 ? "" : "s") : ""].filter(Boolean).join(" and ");
      window.GZInline.confirm(button, "Take away “" + g.name + "”? Its " + what + " stay in " + where + ".", "Take away", function () { drop(g); });
    }
    /* Sub-pack `id` put inside `parent` (null: the pack), before `before` (null: last there). */
    async function move(id, parent, before) {
      var g = group(id);
      if (!g || (g.parent === parent && before === id)) { return; }
      var p = parent === null ? null : group(parent);
      o.take(await o.post(o.base + "/group/move", { group: id, parent: parent, before: before }),
        p ? "“" + g.name + "” is inside “" + p.name + "” now." : "Order saved.");
    }
    return { put: put, add: add, rename: rename, remove: remove, move: move, group: group };
  }

  /* Folded sections, kept in this browser per pack: { group id (or "none"): true }. */
  function folded(o) {
    var key = "gzhub.folded." + o.base + "." + o.pack.id;
    var got = {};
    try { got = JSON.parse(window.localStorage.getItem(key) || "{}") || {}; } catch (e) { got = {}; }
    return {
      is: function (id) { return !!got[id]; },
      set: function (id, on) {
        if (on) { got[id] = true; } else { delete got[id]; }
        try { window.localStorage.setItem(key, JSON.stringify(got)); } catch (e) { /* (private window: for this visit only) */ }
      },
    };
  }

  /* Item `id` dropped on `item` of the pack (before it): into item's sub-pack when the pack has any, else reordered. */
  function place(o, id, item, before) {
    if (o.pack.groups && o.pack.groups.length) { return api(o).put(id, item.group, before); }
    return o.reorder(id, before);
  }

  function inside(o, g) {
    // (sub-packs at any depth inside g: a heading can't be dropped into one of them)
    var out = {}, todo = [g.id];
    while (todo.length) {
      var one = todo.pop();
      o.pack.groups.forEach(function (x) { if (x.parent === one && !out[x.id]) { out[x.id] = true; todo.push(x.id); } });
    }
    return out;
  }

  function section(o, a, fold, g) {
    var el = o.el;
    var key = g ? String(g.id) : "none";
    var items = o.pack.items.filter(function (item) { return item.group === (g ? g.id : null); });
    var kids = g ? o.pack.groups.filter(function (one) { return one.parent === g.id; }) : [];
    var box = el("section", "sub" + (g ? " depth" + g.depth : " none"));
    box.dataset.group = g ? String(g.id) : "";
    var isFolded = fold.is(key);
    if (isFolded) { box.classList.add("folded"); }
    var head = el("div", "subhead");
    var toggle = el("button", "fold", isFolded ? "▸" : "▾");
    toggle.type = "button";
    toggle.title = isFolded ? "Open this sub-pack" : "Fold this sub-pack away";
    toggle.setAttribute("aria-expanded", isFolded ? "false" : "true");
    toggle.setAttribute("aria-label", (isFolded ? "Open " : "Fold ") + (g ? g.name : "Not in a sub-pack"));
    toggle.addEventListener("click", function () {
      var now = !box.classList.contains("folded");
      fold.set(key, now);
      box.classList.toggle("folded", now);
      toggle.textContent = now ? "▸" : "▾";
      toggle.title = now ? "Open this sub-pack" : "Fold this sub-pack away";
      toggle.setAttribute("aria-expanded", now ? "false" : "true");
      toggle.setAttribute("aria-label", (now ? "Open " : "Fold ") + (g ? g.name : "Not in a sub-pack"));
    });
    head.appendChild(toggle);
    if (g) {
      var name = el("button", "subname", g.name);
      name.type = "button";
      name.title = "Click to rename; drag onto another sub-pack's name to put it before that one, or into a sub-pack to put it inside";
      name.addEventListener("click", function () { a.rename(name, g); });
      head.appendChild(name);
      head.draggable = true;
      head.addEventListener("dragstart", function (event) {
        o.setDragged({ kind: "group", id: g.id });
        event.dataTransfer.effectAllowed = "move";
        event.dataTransfer.setData("text/plain", g.name);
      });
      head.addEventListener("dragend", function () { o.setDragged(null); });
      // a heading dropped on this heading: before this sub-pack, beside it
      head.addEventListener("dragover", function (event) {
        var d = o.dragged();
        if (!d || d.kind !== "group" || d.id === g.id || inside(o, a.group(d.id))[g.id]) { return; }
        event.preventDefault();
        event.stopPropagation();
        head.classList.add("before");
      });
      head.addEventListener("dragleave", function () { head.classList.remove("before"); });
      head.addEventListener("drop", function (event) {
        var d = o.dragged();
        if (!d || d.kind !== "group") { return; }
        event.preventDefault();
        event.stopPropagation();
        o.setDragged(null);
        if (d.id !== g.id) { a.move(d.id, g.parent, g.id); }
      });
    } else {
      head.appendChild(el("span", "subname plain", "Not in a sub-pack"));
    }
    head.appendChild(el("span", "count", String(items.length)));
    if (g) {
      head.appendChild(el("span", "gap"));
      if (g.depth < MAX_DEPTH) {
        var sub = el("button", "addsub", "+ Sub-pack");
        sub.type = "button";
        sub.title = "A sub-pack inside “" + g.name + "”";
        sub.addEventListener("click", function () { a.add(sub, g); });
        head.appendChild(sub);
      }
      var cross = el("button", "x", "×");
      cross.type = "button";
      cross.title = "Take this sub-pack away (what's in it stays)";
      cross.setAttribute("aria-label", "Take away the sub-pack " + g.name);
      cross.addEventListener("click", function () { a.remove(cross, g); });
      head.appendChild(cross);
    }
    box.appendChild(head);
    var body = el("div", "subbody");
    var grid = el("div", "grid");
    items.forEach(function (item) { grid.appendChild(o.cellFor(item)); });
    if (!items.length && !kids.length) {
      grid.appendChild(el("p", "subempty", g ? "Drag " + o.nouns + " here." : "Drag one here to take it out of its sub-pack."));
    }
    body.appendChild(grid);
    kids.forEach(function (kid) { body.appendChild(section(o, a, fold, kid)); });
    box.appendChild(body);
    // dropped in the section (not on one of its items or headings): at the end of it; a heading: inside it
    box.addEventListener("dragover", function (event) {
      var d = o.dragged();
      if (!d) { return; }
      if (d.kind === "group") {
        var moving = a.group(d.id);
        if (!moving || (g && (d.id === g.id || inside(o, moving)[g.id] || g.depth >= MAX_DEPTH))) { return; }
      } else if (d.kind !== o.kind) { return; }
      event.preventDefault();
      event.stopPropagation();
      box.classList.add("over");
    });
    box.addEventListener("dragleave", function (event) { if (!box.contains(event.relatedTarget)) { box.classList.remove("over"); } });
    box.addEventListener("drop", function (event) {
      var d = o.dragged();
      if (!d) { return; }
      event.preventDefault();
      event.stopPropagation();
      o.setDragged(null);
      if (d.kind === o.kind) { a.put(d.id, g ? g.id : null, null); } else if (d.kind === "group" && (!g || d.id !== g.id)) {
        a.move(d.id, g ? g.id : null, null);
      }
    });
    return box;
  }

  /* The pack's items: one grid when it has no sub-packs (as before), else a section each. */
  function layout(o) {
    var el = o.el;
    if (!o.pack.groups || !o.pack.groups.length) {
      if (!o.pack.items.length) { return el("p", "empty", o.empty); }
      var grid = el("div", "grid");
      o.pack.items.forEach(function (item) { grid.appendChild(o.cellFor(item)); });
      // (dropped on the grid past the last one: to the end)
      grid.addEventListener("dragover", function (event) { var d = o.dragged(); if (d && d.kind === o.kind) { event.preventDefault(); } });
      grid.addEventListener("drop", function (event) {
        var d = o.dragged();
        if (!d || d.kind !== o.kind) { return; }
        event.preventDefault();
        o.setDragged(null);
        o.reorder(d.id, null);
      });
      return grid;
    }
    var a = api(o), fold = folded(o);
    var all = el("div", "subs");
    all.appendChild(section(o, a, fold, null));
    o.pack.groups.forEach(function (g) { if (!g.parent) { all.appendChild(section(o, a, fold, g)); } });
    return all;
  }

  /* The bar's "New sub-pack" button: a box for its name, there. */
  function button(o) {
    var b = o.el("button", "b", "New sub-pack");
    b.type = "button";
    b.id = "new-subpack";
    b.title = "A group inside this pack, as the Kindle's Paper tab has Lines and Grids and dots";
    b.addEventListener("click", function () { api(o).add(b, null); });
    return b;
  }

  window.GZSubpacks = { layout: layout, button: button, place: place, MAX_DEPTH: MAX_DEPTH };
}());
