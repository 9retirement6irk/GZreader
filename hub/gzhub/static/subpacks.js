/* GZreader hub: sub-packs on the Stickers, Papers and Wallpapers pages.

   A pack with sub-packs shows a section each (the Kindle's own Paper window
   has them as chips: Lines, Grids and dots, Layouts), after the pack's items
   that are in none. Drag a sticker or page into a section to put it in that
   sub-pack (onto another one to place it before it), or onto another pack's
   tab to move it there; drag a section's heading onto another to reorder the
   sub-packs; click its name to rename it; the cross takes it away (its items
   stay in the pack). "New sub-pack" makes one.

   No markup is ever built from data: createElement and textContent only. */
(function () {
  "use strict";

  /* What the page gives:
       pack       the pack shown ({ id, groups: [ { id, name } ], items: [ { id, group } ] })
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
    async function add() {
      var name = window.prompt("The new sub-pack's name (for example Lines, or Animals):", "");
      if (name === null || !name.trim()) { return; }
      o.take(await o.post(o.base + "/group/add", { pack: o.pack.id, name: name }), "Sub-pack made. Drag " + o.nouns + " into it.");
    }
    async function rename(g) {
      var name = window.prompt("The sub-pack's name:", g.name);
      if (name === null || !name.trim() || name.trim() === g.name) { return; }
      o.take(await o.post(o.base + "/group/rename", { group: g.id, name: name }), "Renamed.");
    }
    async function remove(g) {
      var n = o.pack.items.filter(function (item) { return item.group === g.id; }).length;
      if (n && !window.confirm("Take away the sub-pack “" + g.name + "”? Its " + n + " " + (n === 1 ? o.noun : o.nouns) + " stay in the pack.")) { return; }
      o.take(await o.post(o.base + "/group/remove", { group: g.id }), "Sub-pack “" + g.name + "” taken away.");
    }
    async function order(id, before) {
      var ids = o.pack.groups.map(function (g) { return g.id; }).filter(function (other) { return other !== id; });
      var at = before === null ? ids.length : ids.indexOf(before);
      ids.splice(at < 0 ? ids.length : at, 0, id);
      if (ids.join() === o.pack.groups.map(function (g) { return g.id; }).join()) { return; }
      o.take(await o.post(o.base + "/group/order", { pack: o.pack.id, groups: ids }), "Order saved.");
    }
    return { put: put, add: add, rename: rename, remove: remove, order: order, group: group };
  }

  /* Item `id` dropped on `item` of the pack (before it): into item's sub-pack when the pack has any, else reordered. */
  function place(o, id, item, before) {
    if (o.pack.groups && o.pack.groups.length) { return api(o).put(id, item.group, before); }
    return o.reorder(id, before);
  }

  function section(o, a, g) {
    var el = o.el;
    var items = o.pack.items.filter(function (item) { return item.group === (g ? g.id : null); });
    var box = el("section", "sub" + (g ? "" : " none"));
    box.dataset.group = g ? String(g.id) : "";
    var head = el("div", "subhead");
    if (g) {
      var name = el("button", "subname", g.name);
      name.type = "button";
      name.title = "Click to rename; drag onto another sub-pack to change their order";
      name.addEventListener("click", function () { a.rename(g); });
      head.appendChild(name);
      head.draggable = true;
      head.addEventListener("dragstart", function (event) {
        o.setDragged({ kind: "group", id: g.id });
        event.dataTransfer.effectAllowed = "move";
        event.dataTransfer.setData("text/plain", g.name);
      });
      head.addEventListener("dragend", function () { o.setDragged(null); });
    } else {
      head.appendChild(el("span", "subname plain", "Not in a sub-pack"));
    }
    head.appendChild(el("span", "count", String(items.length)));
    if (g) {
      var cross = el("button", "x", "×");
      cross.type = "button";
      cross.title = "Take this sub-pack away (its " + o.nouns + " stay in the pack)";
      cross.setAttribute("aria-label", "Take away the sub-pack " + g.name);
      cross.addEventListener("click", function () { a.remove(g); });
      head.appendChild(cross);
    }
    box.appendChild(head);
    var grid = el("div", "grid");
    items.forEach(function (item) { grid.appendChild(o.cellFor(item)); });
    if (!items.length) {
      grid.appendChild(el("p", "subempty", g ? "Drag " + o.nouns + " here." : "Drag one here to take it out of its sub-pack."));
    }
    box.appendChild(grid);
    // dropped in the section (not on one of its items): at the end of it; a heading dropped on a heading: before it
    box.addEventListener("dragover", function (event) {
      var d = o.dragged();
      if (!d || (d.kind !== o.kind && !(d.kind === "group" && g && d.id !== g.id))) { return; }
      event.preventDefault();
      box.classList.add("over");
    });
    box.addEventListener("dragleave", function (event) { if (!box.contains(event.relatedTarget)) { box.classList.remove("over"); } });
    box.addEventListener("drop", function (event) {
      var d = o.dragged();
      if (!d) { return; }
      event.preventDefault();
      o.setDragged(null);
      if (d.kind === o.kind) { a.put(d.id, g ? g.id : null, null); } else if (d.kind === "group" && g && d.id !== g.id) {
        var ids = o.pack.groups.map(function (one) { return one.id; });
        var after = ids.indexOf(d.id) < ids.indexOf(g.id);
        var next = ids[ids.indexOf(g.id) + 1];
        a.order(d.id, after ? (next === undefined ? null : next) : g.id);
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
    var a = api(o);
    var all = el("div", "subs");
    all.appendChild(section(o, a, null));
    o.pack.groups.forEach(function (g) { all.appendChild(section(o, a, g)); });
    return all;
  }

  /* The bar's "New sub-pack" button. */
  function button(o) {
    var b = o.el("button", "b", "New sub-pack");
    b.type = "button";
    b.id = "new-subpack";
    b.title = "A group inside this pack, as the Kindle's Paper tab has Lines and Grids and dots";
    b.addEventListener("click", function () { api(o).add(); });
    return b;
  }

  window.GZSubpacks = { layout: layout, button: button, place: place };
}());
