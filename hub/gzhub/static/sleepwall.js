/* GZreader hub: Customization → Sleep and wallpaper. A person's Home background
   and sleep screen, the same on all their Kindles (gzhub/sleepwall.py: the
   "wallpaper" document their Kindles share through the hub).

   Every choice is sent at once; the hub answers with the settings as they are
   now and their version. When a Kindle changed them meanwhile, the hub says
   so and sends its own: the page shows those, and nothing is lost either way.

   Uploading: any picture this browser can open, made to fit a screen here (a
   JPEG, 1072 x 1448, edges cropped) with a small tile for the Kindle's
   window, and kept in the person's own wallpaper pack "Your pictures"
   (through the Wallpapers page's own upload). The last one uploaded becomes
   the Home background. Nothing is sent anywhere but to the hub.

   No markup is ever built from data: the page is made with createElement and
   textContent. */
(function () {
  "use strict";

  var root = document.getElementById("sleepwall");
  if (!root) { return; }
  var PREFIX = root.dataset.prefix || "";
  var CSRF = root.dataset.csrf || "";
  var PERSON = Number(root.dataset.person);
  var MINE = root.dataset.mine === "1";
  var NAME = root.dataset.name || "";
  var FIT = [1072, 1448];
  var data = null;      // what the hub last sent: { rev, known, settings: { home, sleep }, packs, upload, limits }
  var said = { text: "", bad: false };

  var MODES = [
    ["auto", "Book cover while reading, a picture elsewhere", "GZreader's own"],
    ["cover", "Book cover", "the last book's"],
    ["random_image", "A picture", "a different one each time"],
    ["readingprogress", "Reading progress", "with reading statistics on"],
    ["bookstatus", "Book status", "while reading"],
    ["gz_calendar", "Today's calendar", "with a calendar set up"],
    ["gz_calendar_week", "This week's calendar", "with a calendar set up"],
    ["disable", "Leave the screen as it is", "what it showed"],
  ];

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
    var got = null;
    try { got = await answer.json(); } catch (err) { got = null; }
    if (answer.status === 403) { say("This page is out of date. Reload it and sign in again.", true); return null; }
    if (answer.status === 409 && got && got.settings) {
      // (a Kindle changed them meanwhile: the hub's, as they are now)
      data = got;
      said = { text: got.why || "These changed meanwhile.", bad: true };
      draw();
      return null;
    }
    if (!answer.ok || !got) {
      say((got && got.why) || "That didn't work.", true);
      return null;
    }
    return got;
  }

  function post(path, body, raw) {
    return ask(path, { method: "POST", credentials: "same-origin",
      headers: { "Content-Type": raw ? "application/octet-stream" : "application/json", "X-CSRF-Token": CSRF },
      body: raw || JSON.stringify(body || {}) });
  }

  /* The settings with `home` and `sleep` changed as given, sent; the page redrawn with the hub's answer. One at a time:
     a change made while another is on its way goes after it, on top of what the hub answered. */
  var queue = Promise.resolve();
  function save(home, sleep, words) {
    said = { text: "Saving…", bad: false };
    say(said.text);
    var done = queue.then(function () { return send(home, sleep, words); });
    queue = done.catch(function () { return false; });
    return done;
  }

  async function send(home, sleep, words) {
    var now = data.settings;
    var body = { person: PERSON, rev: data.rev, home: Object.assign({}, now.home, home || {}), sleep: Object.assign({}, now.sleep, sleep || {}) };
    if (body.home.pic !== "pack") { delete body.home.pack; delete body.home.id; }
    if (body.sleep.source !== "hub") { delete body.sleep.pack; }
    var got = await post("/sleep-and-wallpaper/save", body);
    if (!got) { return false; }
    data = got;
    said = { text: (words ? words + " " : "") + "Saved: " + (MINE ? "your" : NAME + "'s") + " Kindles take it at their next check-in.", bad: false };
    draw();
    return true;
  }

  function findPicture(slug, id) {
    for (var i = 0; i < data.packs.length; i += 1) {
      var p = data.packs[i];
      if (p.slug !== slug) { continue; }
      for (var k = 0; k < p.items.length; k += 1) {
        if (p.items[k].id === id) { return { pack: p, item: p.items[k] }; }
      }
    }
    return null;
  }

  function fileUrl(item) { return PREFIX + "/wallpapers/file/" + item.id + "." + item.type; }
  function tileUrl(item) { return item.tile ? PREFIX + "/wallpapers/file/" + item.tile + ".png" : fileUrl(item); }

  // ------------------------------------------------------------ uploading
  function blobOf(canvas, quality) {
    return new Promise(function (ok) { canvas.toBlob(function (blob) { ok(blob); }, quality ? "image/jpeg" : "image/png", quality || undefined); });
  }

  /* `file` made to fill a screen (edges cropped): a JPEG no bigger than the hub takes, and its tile (the top square, 200 px). */
  async function fitted(file) {
    var img = await createImageBitmap(file);
    var W = FIT[0], H = FIT[1];
    var canvas = document.createElement("canvas");
    canvas.width = W; canvas.height = H;
    var g = canvas.getContext("2d");
    g.fillStyle = "#fff"; g.fillRect(0, 0, W, H);
    var k = Math.max(W / img.width, H / img.height);
    g.imageSmoothingQuality = "high";
    g.drawImage(img, (W - img.width * k) / 2, (H - img.height * k) / 2, img.width * k, img.height * k);
    if (img.close) { img.close(); }
    var small = document.createElement("canvas");
    small.width = 200; small.height = 200;
    var sg = small.getContext("2d");
    sg.imageSmoothingQuality = "high";
    sg.drawImage(canvas, 0, 0, W, W, 0, 0, 200, 200);
    var steps = [0.85, 0.72, 0.6, 0.45];
    for (var i = 0; i < steps.length; i += 1) {
      var page = await blobOf(canvas, steps[i]);
      if (page && page.size <= data.limits.bytes) { return { page: page, tile: await blobOf(small) }; }
    }
    return { tooBig: true };
  }

  async function upload(files) {
    var done = 0, refused = [], last = null, pack = data.upload;
    for (var i = 0; i < files.length; i += 1) {
      var file = files[i];
      say("Making " + file.name + " fit…");
      var out;
      try { out = await fitted(file); } catch (err) { out = null; }
      if (!out) { refused.push(file.name + ": this browser can't open that picture."); continue; }
      if (out.tooBig) { refused.push(file.name + ": still too big after making it fit."); continue; }
      if (!pack) {
        var made = await post("/sleep-and-wallpaper/pack", { person: PERSON });
        if (!made) { refused.push(file.name + ": " + said.text); break; }
        pack = made.pack;
      }
      say("Uploading " + file.name + "…");
      var got = await post("/wallpapers/upload?pack=" + encodeURIComponent(pack) + "&file=" + encodeURIComponent(file.name), null, out.page);
      if (!got) { refused.push(file.name + ": " + said.text); continue; }
      done += 1;
      for (var p = 0; p < got.packs.length; p += 1) {
        got.packs[p].items.forEach(function (item) { if (item.id === got.made) { last = item.file.split(".")[0]; } });
      }
      if (out.tile) { await post("/wallpapers/tile?picture=" + encodeURIComponent(got.made), null, out.tile); }
    }
    var fresh = await ask("/sleep-and-wallpaper/data?person=" + PERSON, { credentials: "same-origin" });
    if (fresh) { data = fresh; }
    var words = (done ? done + (done === 1 ? " picture" : " pictures") + " added to Your pictures." : "") + (refused.length ? " " + refused.join(" ") : "");
    if (last && data.upload) {
      var own = null;
      data.packs.forEach(function (one) { if (one.id === data.upload) { own = one; } });
      if (own && await save({ pic: "pack", pack: own.slug, id: last }, null, words.trim())) {
        if (refused.length) { said.bad = true; say(said.text, true); }
        return;
      }
    }
    said = { text: words.trim(), bad: refused.length > 0 };
    draw();
  }

  // ------------------------------------------------------------ drawing the page
  function frame(home) {
    var box = el("div", "frame");
    box.setAttribute("aria-label", "How Home looks");
    var shown = home.pic === "pack" ? findPicture(home.pack, home.id) : null;
    if (shown) {
      var img = el("img");
      img.alt = shown.item.name;
      img.src = fileUrl(shown.item);
      img.style.opacity = String(home.opacity / 100);
      box.appendChild(img);
      [0.34, 0.6, 0.86].forEach(function (y) {
        var shelf = el("span", "shelf");
        shelf.style.top = (y * 100) + "%";
        box.appendChild(shelf);
      });
    } else {
      var word = home.pic === "immich" ? "A picture from your Immich album" : home.pic === "file" ? "A picture of a Kindle's own: " + home.name
        : home.pic === "other" ? "A picture chosen on a Kindle" : home.pic === "pack" ? "A picture that isn't on the hub any more" : "No wallpaper";
      box.appendChild(el("span", "word", word));
    }
    return box;
  }

  function radio(name, value, label, checked, onpick) {
    var wrap = el("label");
    var box = el("input");
    box.type = "radio";
    box.name = name;
    box.value = value;
    box.checked = checked;
    box.addEventListener("change", function () { if (box.checked) { onpick(); } });
    wrap.appendChild(box);
    wrap.appendChild(document.createTextNode(label));
    return wrap;
  }

  function homeCard() {
    var home = data.settings.home;
    var card = el("section", "card");
    card.id = "home";
    card.appendChild(el("h2", "", "Home background"));
    card.appendChild(el("p", "lead", "The picture behind Home and the tabs."));
    var grid = el("div", "homegrid");
    grid.appendChild(frame(home));
    var right = el("div");
    var choices = el("div", "choices");
    choices.appendChild(radio("pic", "none", " No wallpaper", home.pic === "none", function () { save({ pic: "none" }); }));
    choices.appendChild(radio("pic", "immich", " A picture from your Immich album", home.pic === "immich", function () { save({ pic: "immich" }); }));
    if (home.pic === "pack") {
      choices.appendChild(radio("pic", "pack", " The picture chosen below", true, function () {}));
    } else if (home.pic === "file" || home.pic === "other") {
      // (a Kindle's own picture, or one chosen on it: kept as it is until another is chosen)
      choices.appendChild(radio("pic", home.pic, home.pic === "file" ? " A Kindle's own: " + home.name : " One chosen on a Kindle", true, function () {}));
    }
    right.appendChild(choices);
    if (home.pic === "immich") {
      right.appendChild(el("p", "note", "Another picture from the album chosen in Settings → Accounts and services → Photos each time new ones come. "
        + "A Kindle without an album keeps its own wallpaper."));
    }
    // the pictures: their own first (with Upload), then the household's packs
    var input = el("input");
    input.type = "file";
    input.multiple = true;
    input.accept = "image/*";
    input.hidden = true;
    input.id = "sw-files";
    input.addEventListener("change", function () { if (input.files.length) { upload(Array.prototype.slice.call(input.files)); } });
    right.appendChild(input);
    right.appendChild(el("p", "lead", "Choose a picture: one of " + (MINE ? "yours" : NAME + "'s") + ", or one of a wallpaper pack."));
    var ownShown = false;
    var lists = data.packs.slice();
    if (!data.packs.some(function (one) { return one.id === data.upload; })) {
      lists.unshift({ id: null, slug: "", name: "Your pictures", own: true, items: [], upload: true });
    }
    lists.forEach(function (one) {
      var isUpload = one.upload || one.id === data.upload;
      if (!one.items.length && !isUpload) { return; }
      var head = el("div", "packname", one.name);
      if (one.own) { head.appendChild(el("small", "", MINE ? "yours" : NAME + "'s")); }
      right.appendChild(head);
      var pics = el("div", "pics");
      if (isUpload && !ownShown) {
        ownShown = true;
        var add = el("button", "pic add", "+ Upload pictures…");
        add.type = "button";
        add.id = "sw-upload";
        add.title = "Photos and pictures: each is made to fit a screen here, then kept in Your pictures and used as the wallpaper.";
        add.addEventListener("click", function () { input.click(); });
        pics.appendChild(add);
      }
      one.items.forEach(function (item) {
        var on = home.pic === "pack" && home.pack === one.slug && home.id === item.id;
        var b = el("button", "pic" + (on ? " on" : ""));
        b.type = "button";
        b.title = item.name;
        b.dataset.pack = one.slug;
        b.dataset.id = item.id;
        b.setAttribute("aria-pressed", on ? "true" : "false");
        var img = el("img");
        img.alt = item.name;
        img.loading = "lazy";
        img.src = tileUrl(item);
        b.appendChild(img);
        b.addEventListener("click", function () { if (!on) { save({ pic: "pack", pack: one.slug, id: item.id }); } });
        pics.appendChild(b);
      });
      right.appendChild(pics);
    });
    // how it's drawn: its opacity, and whether dark mode inverts it with everything else
    var row = el("div", "row");
    var fade = el("label", "", "Opacity ");
    var range = el("input");
    range.type = "range";
    range.min = "0"; range.max = "100"; range.step = "5";
    range.value = String(home.opacity);
    range.id = "sw-opacity";
    var shown = el("b", "", " " + home.opacity + "%");
    range.addEventListener("input", function () {
      shown.textContent = " " + range.value + "%";
      var img = card.querySelector(".frame img");
      if (img) { img.style.opacity = String(Number(range.value) / 100); }
    });
    range.addEventListener("change", function () { save({ opacity: Number(range.value) }); });
    fade.appendChild(range);
    fade.appendChild(shown);
    row.appendChild(fade);
    var inv = el("label");
    var box = el("input");
    box.type = "checkbox";
    box.id = "sw-invert";
    box.checked = home.invert;
    box.addEventListener("change", function () { save({ invert: box.checked }); });
    inv.appendChild(box);
    inv.appendChild(document.createTextNode(" Invert with dark mode"));
    row.appendChild(inv);
    right.appendChild(row);
    grid.appendChild(right);
    card.appendChild(grid);
    return card;
  }

  function sleepCard() {
    var sleep = data.settings.sleep;
    var card = el("section", "card");
    card.id = "sleep";
    card.appendChild(el("h2", "", "Sleep screen"));
    card.appendChild(el("p", "lead", "What the screen shows while the Kindle sleeps."));
    var modes = el("div", "modes");
    var known = MODES.some(function (m) { return m[0] === sleep.mode; });
    var list = known ? MODES : MODES.concat([[sleep.mode, "One chosen on a Kindle", sleep.mode]]);
    list.forEach(function (m) {
      var on = sleep.mode === m[0];
      var b = el("button", "mode" + (on ? " on" : ""), m[1]);
      b.type = "button";
      b.dataset.mode = m[0];
      b.setAttribute("aria-pressed", on ? "true" : "false");
      b.appendChild(el("small", "", m[2]));
      b.addEventListener("click", function () { if (!on) { save(null, { mode: m[0] }); } });
      modes.appendChild(b);
    });
    card.appendChild(modes);
    var row = el("div", "row");
    var from = el("label", "", "Pictures from ");
    var pick = el("select");
    pick.id = "sw-source";
    [["folder", "The Kindle's screensavers folder"], ["immich", "Your Immich album"]].forEach(function (one) {
      var o = el("option", "", one[1]);
      o.value = one[0];
      pick.appendChild(o);
    });
    data.packs.forEach(function (one) {
      if (!one.items.length) { return; }
      var o = el("option", "", "Wallpapers: " + one.name + (one.own ? (MINE ? " (yours)" : " (" + NAME + "'s)") : ""));
      o.value = "hub:" + one.slug;
      pick.appendChild(o);
    });
    var current = sleep.source === "hub" ? "hub:" + sleep.pack : sleep.source;
    if (!Array.prototype.some.call(pick.options, function (o) { return o.value === current; })) {
      var gone = el("option", "", "A pack that isn't on the hub any more");
      gone.value = current;
      pick.appendChild(gone);
    }
    pick.value = current;
    var pictures = sleep.mode === "auto" || sleep.mode === "random_image";
    pick.disabled = !pictures;
    pick.addEventListener("change", function () {
      var v = pick.value;
      save(null, v.indexOf("hub:") === 0 ? { source: "hub", pack: v.slice(4) } : { source: v });
    });
    from.appendChild(pick);
    row.appendChild(from);
    row.appendChild(el("span", "note", pictures ? "A wallpaper pack's pictures are downloaded to each Kindle for this."
      : "Only for the picture ones: Book cover while reading, a picture elsewhere, and A picture."));
    card.appendChild(row);
    return card;
  }

  function draw() {
    if (!data) { return; }
    root.textContent = "";
    if (!data.known) {
      root.appendChild(el("p", "note", (MINE ? "Your" : NAME + "'s") + " Kindles haven't sent their settings yet (a Kindle does at its next check-in with this version of GZreader). "
        + "What's chosen here is what they take."));
    }
    root.appendChild(homeCard());
    root.appendChild(sleepCard());
    root.appendChild(el("p", "say" + (said.bad ? " bad" : ""), said.text));
  }

  ask("/sleep-and-wallpaper/data?person=" + PERSON, { credentials: "same-origin" }).then(function (got) {
    if (got) { data = got; draw(); } else if (!data) { root.textContent = "The settings couldn't be loaded. Reload the page."; }
  });
}());
