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
- The notes queue is sent in order and stops at the first "unreachable".
- crengine: a picture keeps its shape only when one side is given; an EPUB id is `#_doc_fragment_<spine index>_ <id>` (with the space); it reads its layout cache index once per process.
- Don't copy code from Aleph or BookOrbit's KOReader plugin (AGPL; BookOrbit adds terms): look and idea only.

**Tests and the emulator**
- **Colour screenshots from the emulator:** its screen is 8-bit grey. Paint the window stack onto a `TYPE_BBRGB32` canvas and `writePNG` it, after switching colour on everywhere it is asked: `Screen.isColorEnabled`, `Screen.isColorScreen`, `Device.hasColorScreen`, `gzreader_colour.enabled`, `ffi/mupdf.color`, `ffi/pic.color`, `CanvasContext:setColorRenderingEnabled(true)` (without the last four, covers decode grey). `emulator/colour_shots.lua` (#671) does it; the demo library with colour covers is `demo/colour_covers.py`'s.
- **The landing page's gallery is the model picker** (`docs/index.html` `MODELS` + `GROUPS`; the `<figure>`s near the top are its no-script fallback). `sync_page_test.py` counts the picker's devices by maker.
- **CI's "open a book" CPU budget** sits near its +50% limit on fast runners for branches from #667 on (about 20% above #657 on like runners; local runs too noisy to confirm, cause not found). #643 fixes the check on fast runners; until it's merged, merge its branch in or rerun.
- **Before `git worktree add`, check the path and branch name don't exist**: a failed add leaves the shell in the old directory, and the next commands (merges) run on whatever is checked out there.
- `run.sh` needs the KOReader tree as its argument; without it 12 suites fail. Don't run two suites at once.
- In `run_tests.lua`: `gzreader_drawscreen` can't be `require`d (the stand-in `InputContainer:extend` returns one shared table): cut the function from the source and `load` it. `ffi/blitbuffer` is a stand-in; `ffi/archiver` has no Writer; `InfoMessage` and `FocusManager` stubs are "magic" tables.
- An emulator stand-in that runs in a process of its own (`Update.get` in an update's download, a background check) can't count in a Lua variable: count in a file under `E.out`. `Update.get` is also called without a path by the daily check about 20 s after the start.
- A run of `run_tests.lua` that stops with an error leaves its stand-in servers running (`mock_mealie.py 28115` and others): the next run talks to the old one, and the recipe and hub sign-in checks fail for no reason of yours. Look with `ps` and stop them by pid before running again.
- `run_tests.lua` has no bar widget (`preload("gzreader_printbanner", false)`): what would go on the bar is the message it was, unless a test puts a stand-in in `package.loaded["gzreader_printbanner"]`.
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
- One bar across the top never lowers another (`Banner.gz_strip`, gzreader_printbanner.lua): a bar owns taps by the screen's top rows, so drawn lower its keys didn't answer where they were seen and the tap went to the page under it. The newer lies over the older, which is back when it goes.
- `InfoMessage{ timeout = 0 }` closes itself at the screen's next round: it's only ever seen when `forceRePaint` draws it and the work then holds the screen. With its work in the background (`Async.run`, a poll) it's put away the moment it's shown, a flash at most (Looking for printers…, Mealie reading a recipe). For a message on the bar or in the middle, `require("gzreader_noticebar").message(InfoMessage, { text =, timeout = })` stands in for `InfoMessage:new{ … }`: no timeout for a wait, 0 or `held = true` for work that holds the screen, seconds for a notice.
- KOReader tells a widget it's closing (`onCloseWidget`) even when it's no longer on the screen: an `onCloseWidget` that undoes something must be safe to run twice.
- A bar across the top (printing, downloads) lies over the top row; it lowers only small windows, never a full-screen page.

**Rules that came out of merged work**
- The dictionary is served from `docs/dictionary` only (and the hub, which copies it). Don't add it back as a release asset or on `updates`.
- Game word lists and the colour emoji font are downloaded on first need (`gzreader_assets.lua`). If they change, run `tools/gzreader/make_site_assets.py`.
- Through ZenOS merges keep `common/ui/scale.lua` as GZreader's, keep GZreader's font sizes in clashing hunks, and keep `kindle_hid.lua`'s `GZ_ROOT_READ_ONLY`.
- A new heading in the hub's `pages.CATEGORIES` needs its icon in `pages.ICONS`, or every hub page fails.
- KOReader newer than October 2026 has the colour Kindles' refresh fix built in; `frontend/device/kindle/gzcolourrefresh.lua` can go after that upstream merge.
- A Kindle 3 reads storage at about 3 MB/s and KOReader reads a whole book file at every open: keep big audio out of the EPUB.
