/* GZreader hub: packs as a file (gzhub/packfile.py), for the Stickers, Papers,
   Wallpapers and Ornaments pages. Export: the pack shown, all of this page's
   packs, or every pack of the hub (stickers, paper, wallpapers and ornaments
   together), each a download of one ZIP file. Import: such a file read back
   in, into whichever kinds it holds.

     window.gzPackFile({ prefix, csrf, kind, nouns, pack, say, reload }) -> the row of controls (an element)

   `kind`: this page's ("stickers", "papers", …); `nouns`: its packs in words
   ("sticker packs"); `pack`: the pack shown ({ id, name }) or null;
   `say(text, bad)`: the page's line of words; `reload()`: the page reads its
   packs again. No markup is built from data. */
(function () {
  "use strict";

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) { node.className = cls; }
    if (text !== undefined) { node.textContent = text; }
    return node;
  }

  var busy = false;

  window.gzPackFile = function (opts) {
    var row = el("div", "files");
    row.appendChild(el("span", "lead", "Export as a file:"));

    function link(text, query, title) {
      var a = el("a", "b", text);
      a.href = opts.prefix + "/packs/export" + query;
      a.title = title;
      a.setAttribute("download", "");
      return a;
    }
    if (opts.pack) {
      var one = link("This pack", "?kind=" + encodeURIComponent(opts.kind) + "&pack=" + encodeURIComponent(opts.pack.id),
        "“" + opts.pack.name + "” as one file, to keep or to import on another hub");
      one.dataset.export = "pack";
      row.appendChild(one);
    }
    var all = link("All " + opts.nouns, "?kind=" + encodeURIComponent(opts.kind), "Every pack on this page as one file");
    all.dataset.export = "kind";
    row.appendChild(all);
    var everything = link("Everything", "", "Every pack of the hub as one file: stickers, paper, wallpapers and ornaments");
    everything.dataset.export = "all";
    row.appendChild(everything);

    row.appendChild(el("span", "gap"));
    var input = el("input");
    input.type = "file";
    input.accept = ".zip,application/zip";
    input.hidden = true;
    input.id = "pack-file";
    var button = el("button", "b", "Import a file…");
    button.type = "button";
    button.title = "A file exported here or on another GZreader hub. Its packs are added, whichever kinds it holds.";
    button.addEventListener("click", function () { if (!busy) { input.click(); } });
    async function send(file, replace) {
      busy = true;
      opts.say("Importing " + file.name + "…");
      var answer = null, data = null;
      try {
        answer = await fetch(opts.prefix + "/packs/import" + (replace ? "?replace=1" : ""),
          { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/zip", "X-CSRF-Token": opts.csrf }, body: file });
        data = await answer.json();
      } catch (err) {
        data = null;
      }
      busy = false;
      if (answer && answer.status === 403) { opts.say("This page is out of date. Reload it and sign in again.", true); return; }
      if (!answer || !answer.ok || !data) {
        opts.say((data && data.why) || "The hub didn't take the file. Check the connection and try again.", true);
        return;
      }
      opts.reload(data.words, data.left > 0 || data.left_packs > 0);
    }
    // The file chosen: asked here, in the button's place (no pop-up), what to do with a pack that's on the hub already.
    input.addEventListener("change", function () {
      var file = input.files && input.files[0];
      input.value = "";
      if (!file || busy) { return; }
      var ask = el("span", "inline-ask");
      ask.setAttribute("role", "group");
      ask.appendChild(el("span", "q", "Import “" + file.name + "”. A pack that's on the hub already:"));
      function choice(text, cls, title, run) {
        var b = el("button", cls, text);
        b.type = "button";
        b.title = title;
        b.addEventListener("click", function () { if (ask.parentNode) { ask.replaceWith(button); } if (run) { run(); } });
        ask.appendChild(b);
        return b;
      }
      choice("Replace it", "b warn", "The file's pack takes its place. Kindles that downloaded it follow at their next check-in.", function () { send(file, true); });
      var both = choice("Keep both", "b", "The file's pack is added as a second pack.", function () { send(file, false); });
      choice("Cancel", "b", "Don't import", null);
      ask.addEventListener("keydown", function (event) { if (event.key === "Escape" && ask.parentNode) { ask.replaceWith(button); button.focus(); } });
      button.replaceWith(ask);
      both.focus();
    });
    row.appendChild(button);
    row.appendChild(input);
    return row;
  };
}());
