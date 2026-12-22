# Lessons from merged work

Still true. Add to this, under the heading a lesson belongs to; don't re-learn it.

**Lua and LuaJIT**
- A function can hold 200 locals. `run_tests.lua`'s main chunk is near it: a new block goes in `;(function() … end)()`. ZenOS `navbar.lua`'s `apply_navbar` is at it: hang helpers on `navbar_layout_cache`, add no locals there.
- Declare C functions other plugins may also declare under GZreader's own names with `__asm__` (a third-party plugin's `inflateInit2_` declaration broke every gzip reply; LuaJIT keeps the first).
- LuaJSON encodes a table with a field `n` as an array of that length: don't name a JSON field `n`.
- `ffi/sha2`'s base64 is Lua and takes seconds a megabyte: use `gzreader_b64`.
- `frontend/gettext.lua` rebrands any string with "KOReader" or "ZenOS" in it.

**ZenOS**
- A GZreader wrapper round a function ZenOS reads upvalues from breaks ZenOS's patch (the keyboard patch, #464).
- Don't gate taps on `ctx.editMode` (it's ZenOS's standing "hold to change", on by default): only holds.
- Keep `zenos.koplugin/GZREADER` through upstream merges (ZenPM would otherwise update ZenOS to upstream).

**Widgets and the screen**
- A `HorizontalGroup`/`VerticalGroup` asked its size before it's whole keeps the wrong one: track widths by hand or `resetLayout()`.
- `TextBoxWidget` paints its own background and has no alpha; pass `bgcolor` on anything not white, or draw text as ink.
- A full-screen page sets `covers_fullscreen = true`.
- On touch Kindles (Paperwhite, Scribe) a region redrawn with `"fast"` can leave pieces of what was there: use `Touch.liveRefresh()` (`"fast"` with keys, `"ui"` on touch). The emulator can't show this.
- The file browser's list has its own `onMenuSelect` / `onMenuHold` set on the instance (ZenOS's tab bar): wrapping `FileChooser.onMenuSelect` on the class isn't reached. Wrap the instance's too (`View.hookPlayers` in `gzreader_shelfview.lua`).
- A black `Button` needs its label's `fgcolor` set white after it's made, and its own focus mark (the default turns it inside out).

**Books and servers**
- BookOrbit's main API (`/api/v1/books/query`) counts pages from 0; its e-reader catalog (`/api/koreader/…`) from 1.
- BookOrbit's story guide and some routes refuse API keys (App Attest only).
- BookOrbit sends a series number (`seriesIndex`) as text ("5", "2.5"): read it with `tonumber`. Its e-reader catalog's book page carries `relatedSections` (series, author, similar; 8 each).
- Grimmory's "Similar" is `GET /api/v1/books/{id}/recommendations?limit=` (1–25): the web app's Books (`metadata`, `primaryFile.bookType`).
- **Memos' drawings** (`gzreader_drawing.lua`): its engine (`@usememos/canvas`) writes scene format version 1 in 26.11.x, 2 in 26.12.0 and 26.12.1, 3 in 26.12.2 and 26.12.3, and each release refuses a newer version whole. A drawing read is written back in its own version; one made on the Kindle is version 1, which every release opens. `validElement` there is the engine's own check (`png/serialize.ts`), and `Drawing.encode` raises on an element it would refuse: better no file than one Memos can't open. The package's TypeScript is in its source maps (`npm pack @usememos/canvas@<v>`, `dist/index.js.map`, `sourcesContent`): read the rules there, not from memory.
- **A null isn't the same as a field that isn't there, to Memos:** its sheet can't copy a line or arrow whose `startBinding`, `endBinding` or `endArrowhead` is missing where it wrote null (nor, in 26.11.x, a text without `containerId`), and no default fills those in when a drawing is opened. `Json.decode` leaves rapidjson's nulls out, so a drawing the Kindle saved lost them. `Drawing.decode` reads with `Json.decodeNulls`, remembers which fields were null beside each table (`Drawing.nullsOf`) and writes them back. The scene's tables still have no key for a null: test `type(el.label) == "table"`, never `if el.label` (LuaJSON's placeholder for a null is a function, true in a test).
- **A drawing that can't be read is never a page to write on:** it was a blank page, and what was written there would be saved over the drawing at Done (writing on a PDF's page that was made in a newer Memos; a note's own drawing was refused before it got there, by `Editor:openDrawing`). `DrawScreen:showPage` shows its picture with `sketch.read_only`, `p.broken` says why, and `done()` hands it back as it came.
- **A stroke read from a drawing and changed here** (moved, resized, tidied, pasted, cut in pieces) is written from the element it came as (`st.source`, `Drawing.strokeAs`, `Sketch:putCopy`), not made again from its points: its element says what it is (Memos' `highlight`, `asDrawn`; our `gzTool`, widths, opacity). A new way to change strokes must keep `source` (and give `el` back on Undo: `Sketch.unplace`).
- The notes queue is sent in order and stops at the first "unreachable".
- crengine: a picture keeps its shape only when one side is given; an EPUB id is `#_doc_fragment_<spine index>_ <id>` (with the space); it reads its layout cache index once per process.
- Don't copy code from Aleph or BookOrbit's KOReader plugin (AGPL; BookOrbit adds terms): look and idea only.

**Tests and the emulator**
- **Colour screenshots from the emulator:** its screen is 8-bit grey. Paint the window stack onto a `TYPE_BBRGB32` canvas and `writePNG` it, after switching colour on everywhere it is asked: `Screen.isColorEnabled`, `Screen.isColorScreen`, `Device.hasColorScreen`, `gzreader_colour.enabled`, `ffi/mupdf.color`, `ffi/pic.color`, `CanvasContext:setColorRenderingEnabled(true)` (without the last four, covers decode grey). `emulator/colour_shots.lua` (#671) does it; the demo library with colour covers is `demo/colour_covers.py`'s.
- **The landing page's gallery is the model picker** (`docs/index.html` `MODELS` + `GROUPS`; the `<figure>`s near the top are its no-script fallback). `sync_page_test.py` counts the picker's devices by maker.
- **KOReader's real Blitbuffer runs on a computer** without its C helper (`package.preload["libs/libkoreader-lfs"] = function() return require("lfs") end`, then `require("ffi/blitbuffer")`): every operation in Lua, the same pixels. `drawshapes_test.lua` loads `gzreader_drawscreen` itself on it, with small stand-ins for the widgets (a font of blocks), and checks what's painted; `GZ_SHAPES_SHOTS=<folder>` leaves pictures of it. Its `invertRect` stops there (a loop limit that isn't a Lua number): invert a mask's bytes yourself.
- **What GZreader writes for Memos is checked in Memos' own engine:** `tools/gzreader/tests/memos_engine.py` runs the npm releases in a browser (`check <dir>`: every drawing opened in 26.11.3 and 26.12.3; `same <rewritten> <original>`: field for field as the engine holds them; `samples <dir>`: makes `media/memos-v2`, `-v3` and `-newer.canvas.png`, the last stored as version 4, which nothing reads). It needs npm and the network, so it isn't in `run.sh`: run it when `gzreader_drawing.lua` or what `Sketch:scene()` writes changes. A JSON comparison alone missed the nulls above.
- **CI's "open a book" CPU budget** sits near its +50% limit on fast runners for branches from #667 on (about 20% above #657 on like runners; local runs too noisy to confirm, cause not found). #643 fixes the check on fast runners; until it's merged, merge its branch in or rerun.
- **Before `git worktree add`, check the path and branch name don't exist**: a failed add leaves the shell in the old directory, and the next commands (merges) run on whatever is checked out there.
- `run.sh` needs the KOReader tree as its argument; without it 12 suites fail. Don't run two suites at once.
- In `run_tests.lua`: `gzreader_drawscreen` can't be `require`d (the stand-in `InputContainer:extend` returns one shared table): cut the function from the source and `load` it. `ffi/blitbuffer` is a stand-in; `ffi/archiver` has no Writer; `InfoMessage` and `FocusManager` stubs are "magic" tables.
- Never run `keeps.py --update` on a branch: add your file's line by hand.
- The emulator's pw3 and scribe have no sound (`GZ_PLAYER_ANY=1` in `music_player_tabs.lua`); its Home can still be drawing a few seconds after start and paint over a page shown too early.
- Flaky: the Word Tiles hub checks ("Will plays nil for nil"); the CPU budgets on a fast runner until #643 is merged (rerun the job).

**Beta and merging**
- The combine settles only the changelog's `next` block, `keeps.txt` and the sync page's `?v=`. Any other clash leaves the PR out, silently for the owner: after labelling, read the combine run's `beta = main + … (left out: …)` line.
- Two PRs that clash: merge the earlier branch into the later one (an ordinary push) and say "depends on" at the top of the PR.
- `origin/beta` is force-pushed: `git fetch origin '+refs/heads/beta:refs/remotes/origin/beta'`.
- Wiki lines: leave an untouched line between yours and another open PR's.

**Found in December 2026** *(some of these describe work in pull requests #725 to #733, open when this was written)*
- Fit pictures reopens the book: anything scheduled for the next tick from a reader menu row must check that the reader still has its document.
- INFO log lines are buffered for up to 5 seconds. Around a step that can stop KOReader natively, write with `Log.infoNow(false, …)`.
- A handle from `PdfMarkup.open` must not be used after `close`: MuPDF is called with empty pointers and KOReader stops; `pcall` doesn't help.
- New tests at the very end of `run_tests.lua` keep a PR out of the test build (every PR adds there). Put them beside the tests of the same feature.
- A page that should show in every View must not ask which View is chosen (`View.applies` did, and the House board showed only in the Bookshelf view).
- Notes' board draws columns on touch devices and rows of pages on Kindles with keys; keep both when changing it.
- On a colour Kindle a quick panel tile that is on is a rounded accent box with a pale wash inside; labels pass the wash as `bgcolor`.
- A bar across the top (printing, downloads) lies over the top row; it lowers only small windows, never a full-screen page.

**Rules that came out of merged work**
- The dictionary is served from `docs/dictionary` only (and the hub, which copies it). Don't add it back as a release asset or on `updates`.
- Game word lists and the colour emoji font are downloaded on first need (`gzreader_assets.lua`). If they change, run `tools/gzreader/make_site_assets.py`.
- Through ZenOS merges keep `common/ui/scale.lua` as GZreader's, keep GZreader's font sizes in clashing hunks, and keep `kindle_hid.lua`'s `GZ_ROOT_READ_ONLY`.
- A new heading in the hub's `pages.CATEGORIES` needs its icon in `pages.ICONS`, or every hub page fails.
- KOReader newer than October 2026 has the colour Kindles' refresh fix built in; `frontend/device/kindle/gzcolourrefresh.lua` can go after that upstream merge.
- A Kindle 3 reads storage at about 3 MB/s and KOReader reads a whole book file at every open: keep big audio out of the EPUB.
