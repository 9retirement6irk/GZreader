# Lessons from merged work

*Still true. When a PR teaches something that outlives it, add a line here in that PR; don't re-learn it.*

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
- A black `Button` needs its label's `fgcolor` set white after it's made, and its own focus mark (the default turns it inside out).

**Books and servers**
- BookOrbit's main API (`/api/v1/books/query`) counts pages from 0; its e-reader catalog (`/api/koreader/…`) from 1.
- BookOrbit's story guide and some routes refuse API keys (App Attest only).
- The notes queue is sent in order and stops at the first "unreachable".
- crengine: a picture keeps its shape only when one side is given; an EPUB id is `#_doc_fragment_<spine index>_ <id>` (with the space); it reads its layout cache index once per process.
- Don't copy code from Aleph or BookOrbit's KOReader plugin (AGPL; BookOrbit adds terms): look and idea only.

**Tests and the emulator**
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

## Known issues

*Noted around 1.28 and spot-checked 2026-11-20: check before quoting.*

- DX slowness (2–3 MB free); the Nook opens big EPUBs slowly.
- Grimmory ignores Range on downloads; its logout signs out every device of the user.
- A fitted picture book can reopen twice on its first fit (Kindle 4).
- Dead code that could go: `gzreader_homemenu.show`, `gzreader_readmenu`; ZenOS's Controls/Launcher settings.
- Shelves: no "New shelf" on the Kindle.
- An Authors or Series search that finds nothing shows the plain "Nothing here yet."
