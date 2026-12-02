/* GZreader hub: editing in place on the Stickers, Papers and Wallpapers pages,
   instead of the browser's own pop-ups (the owner, 2026-12-01).

   GZInline.edit(target, value, opts): `target` (a name, a tab, a heading)
   becomes a text box holding `value`. Enter or clicking away saves (opts.save(text),
   only when it changed and isn't empty), Esc puts it back as it was.
   opts.placeholder, opts.label (for screen readers), opts.cls.

   GZInline.confirm(button, question, yes, done): `button` (a cross, Remove pack)
   becomes "question  [yes] [Keep]"; `done()` runs on yes, Keep or Esc puts the
   button back.

   No markup is ever built from data: createElement and textContent only. */
(function () {
  "use strict";

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) { e.className = cls; }
    if (text !== undefined && text !== null) { e.textContent = text; }
    return e;
  }

  function edit(target, value, opts) {
    opts = opts || {};
    if (!target || !target.parentNode || target.dataset.editing) { return null; }
    var box = el("input", "inline-edit" + (opts.cls ? " " + opts.cls : ""));
    box.type = "text";
    box.value = value || "";
    box.maxLength = 80;
    box.placeholder = opts.placeholder || "";
    box.setAttribute("aria-label", opts.label || opts.placeholder || "Name");
    box.size = Math.max(8, Math.min(40, (value || opts.placeholder || "").length + 2));
    // (inside something draggable: typing and selecting text mustn't start a drag)
    box.draggable = false;
    ["mousedown", "click", "dragstart", "pointerdown"].forEach(function (name) {
      box.addEventListener(name, function (event) { event.stopPropagation(); if (name === "dragstart") { event.preventDefault(); } });
    });
    var finished = false;
    var parent = target.parentNode;
    var wasDraggable = parent.draggable;
    parent.draggable = false;
    target.dataset.editing = "1";
    target.replaceWith(box);
    function back() {
      if (box.parentNode) { box.replaceWith(target); }
      delete target.dataset.editing;
      parent.draggable = wasDraggable;
    }
    function finish(save) {
      if (finished) { return; }
      finished = true;
      var text = box.value.trim();
      back();
      if (save && text && text !== (value || "").trim() && opts.save) { opts.save(text); } else if (opts.cancel) { opts.cancel(); }
    }
    box.addEventListener("keydown", function (event) {
      if (event.key === "Enter") { event.preventDefault(); finish(true); }
      if (event.key === "Escape") { event.preventDefault(); finish(false); }
    });
    box.addEventListener("blur", function () { finish(true); });
    box.focus();
    box.select();
    return box;
  }

  function confirm(button, question, yes, done) {
    if (!button || !button.parentNode) { return null; }
    var ask = el("span", "inline-ask");
    ask.setAttribute("role", "group");
    ask.appendChild(el("span", "q", question));
    var ok = el("button", "b warn", yes || "Remove");
    ok.type = "button";
    var keep = el("button", "b", "Keep");
    keep.type = "button";
    ask.appendChild(ok);
    ask.appendChild(keep);
    ["mousedown", "click", "dragstart"].forEach(function (name) { ask.addEventListener(name, function (event) { event.stopPropagation(); }); });
    function undo() { if (ask.parentNode) { ask.replaceWith(button); } }
    ok.addEventListener("click", function () { undo(); done(); });
    keep.addEventListener("click", undo);
    ask.addEventListener("keydown", function (event) { if (event.key === "Escape") { undo(); button.focus(); } });
    button.replaceWith(ask);
    keep.focus();
    return ask;
  }

  window.GZInline = { edit: edit, confirm: confirm };
}());
