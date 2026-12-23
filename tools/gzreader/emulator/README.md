# GZreader on an emulated Kindle 3

Runs the real KOReader + ZenOS + GZreader Lua, with the Kindle 3's own ARM
binaries (LuaJIT, crengine, SQLite…) under `qemu-arm`, headless:

- the Kindle 3 device class itself (`/proc/usid` answers a K3 serial), so
  every `Device:hasKeyboard()` / non-touch branch is the real one;
- a fake framebuffer that also keeps **what the e-ink panel would show**
  (only refreshed regions are copied), saved as PNGs;
- scripted key presses (Kindle 3 key codes);
- networking reported as connected; Grimmory = `mock_grimmory.py` from the
  test suite on 127.0.0.1:18080; remote debugging can post to `feed.py`;
- GZreader's watchdog and background processes really run (through qemu);
- optionally a CPU quota (cgroup) so it runs about as slowly as a Kindle 3
  (20 % ≈ a Kindle 3 here).

`GZ_EMU_MODEL` picks the Kindle (default `k3`): `k2` (Kindle 2), `dx` (the
DX: KOReader's Kindle 2 class at 824 × 1200), `dxg` (DX Graphite), `k4`
(Kindle 4: 5-way, no keyboard, an 8-bit framebuffer with inverted levels),
`kt` (Kindle Touch: touch at 600 × 800, its panel's 0–4095 coordinates),
`pw3` or `scribe`, each with its serial, framebuffer and key codes (the model's own
event map, so a key it doesn't have fails the step).

`GZ_EMU_MODEL=scribe` runs it as a **Kindle Scribe** (also the Scribe 2 to
KOReader): its serial (device code 27J, so the real `KindleScribe` class: MTK
display, touch, a pen, 300 dpi), an 8-bit 1860 × 2480 framebuffer, touches as
on the Paperwhite, and the pen as KOReader's wacom protocol sends it
(`BTN_TOOL_PEN` / `BTN_TOOL_RUBBER`, `ABS_X` / `ABS_Y` / `ABS_PRESSURE`,
`BTN_TOUCH`): `{ pen = { { x, y }, … }, sec = s, eraser = true }` or
`E.pen(points, sec, eraser)`, `E.penTap(what)`. KOReader puts the pen in its
own slot (`input.pen_slot`), tagged 1 (pen) or 2 (eraser), and hands each
frame to `Input:registerStylusCallback` when one is registered (a drawing
screen's way in). The emulator runs the kindle-legacy binaries; a real Scribe
runs the `kindlehf` package. It can't tell how the pen feels on the device
(lag, accuracy, the panel's refresh). `scribe_tour.lua` (with the demo
library: `GZ_SCRIBE_LIB=<library dir>`, `demo/demo_grimmory.py` on 18080,
`demo/demo_plex.py` on 18090): screenshots of reading, the quick panel, Home,
Downloads, the Catalog, a book's page, Notes and Settings at the Scribe's
size, a pen tap on a quick panel tile, and a pen stroke and the eraser
through a stylus callback; its checks go to `<out>/scribe-checks.txt`. CI
doesn't run this tour (it needs the demo servers); it runs `keeps.lua` on the
Scribe, as on every model (`tools/gzreader/ci-test.sh`), which takes under
three minutes there.

`colour_shots.lua` (pw3): the screenshots in colour (`docs/screenshots/colour/`,
`docs/screenshots/models/colorsoft/`), as a colour Kindle shows GZreader. The emulator's
screen is grey, so each shot is the screen painted again onto a colour canvas with colour
switched on; its header says which demo servers it needs.

`model_shots.lua` (any model): the landing page's screenshots for its model
picker (`docs/index.html` #devices): Home, a page of a book, the quick panel
in it, the Catalog's Books page, the Notes tab (not on the Kindle 2 or DX,
which have no Wi-Fi), Settings and, on touch and pen models, a drawing. It
gets there through GZreader's own calls, not keys or taps, so the same tour
runs everywhere. `model_shots.sh <tree>/koreader <library> [out] [models…]`
starts the demo servers (`demo/demo_grimmory.py` 18080, `demo/demo_plex.py`
18090, `demo/mock_memos.py --sample` 18091; the library from
`demo/make_library.py`), runs it on k3 dx k4 kt pw3 scribe libra condor nook
nst, and writes the pictures (at most 900 px wide) to
`docs/screenshots/models/<model>/`. Not beside `tests/run.sh` (port 18080).

`drawing_tour.lua` (any touch model; `demo/mock_memos.py 18090` running): a
new note's Draw, the drawing screen, Done, Save and the note in Memos with
its drawing. On pw3/kt it draws with `E.finger(points, sec)`; on scribe only
the pen draws, and it checks palm rejection with `E.fingerDown(x, y, dt)` /
`E.fingerUp(dt)` (a hand resting on the screen) and `E.penHover(x, y, dt)` /
`E.penAway(dt)` (the pen near the screen without touching). It keeps the
PNG it sent as `<out>/drawing-sent.canvas.png`; checks go to
`<out>/drawing-checks.txt`.

`memos_drawing.lua` (scribe, pw3 or kt; `GZ_MEMOS_MEDIA=<repo>/tools/gzreader/tests/media`;
no server): the drawing screen on drawings made with memos' own engine for
scene format versions 2 and 3 (sticky notes, words in shapes and on arrows,
its highlighter, strokes its eraser cut, a curved arrow, ruled paper, a step
marker) and on one stored as a later version, which is shown as its picture
and can't be written on. It draws a stroke on the first and taps Done. With
`GZ_MEMOS_COLOUR=1` colour is switched on first and each shot is the screen
painted again in colour. The pages as they were handed back are kept as
`<out>/page-<n>.canvas.png` (open them in memos' engines:
`tests/memos_engine.py check <out>`); checks go to
`<out>/memos-drawing-checks.txt`.

`pdf_markup.lua` (pw3 or kt; `demo/mock_memos.py 18090` running): Mark up a
PDF. It makes a note in the mock, puts a two-page PDF it writes itself where
the Notes tab keeps attachments, taps it (Open / Mark up pages), asks for
pages 1-2, draws on page 1 over the page the Kindle's MuPDF rendered, then
Done and Save. It checks that only the page drawn on is kept, that it is a
Memos drawing with the PDF's page locked underneath, and that it reaches the
note in Memos. It keeps the PNG it sent as `<out>/markup-sent.canvas.png`;
checks go to `<out>/pdf-markup-checks.txt`.

`notes_drawings.lua` (`demo/mock_memos.py 18090 --sample`): puts two notes
with drawings in Memos ("# Garden plan" with a small drawing, and one with a
big drawing; `GZ_DRAWING_SMALL` / `GZ_DRAWING_BIG`, by default
`tests/media/memos-drawing.canvas.png`), then shoots the board (Compact and
Full) and both notes' pages, then Edit on the big one (it opens the drawing,
scaled to fit, with memos' ellipse and text), a finger stroke, Done, Save,
and checks Memos has the new file under the same attachment; checks go to
`<out>/notes-drawings-checks.txt`.

`notes_scribe.lua` (pw3 or kt; `demo/mock_memos.py 18090 --sample --spaces
--journal`): the Notes tab after the Scribe / reMarkable rework: the home's
buttons and tag chips, Drawings, scrolling up and down, a journal entry
(checked in Memos), the drawing screen (thicknesses, undo / redo, the toolbar
on the other side and hidden), All pages (duplicate, move, add, delete),
Paper, the editor's sheets strip and the formatting bar at a selection; checks
in `notes-scribe-checks.txt`.

`notes_scrollbar.lua` (scribe; `demo/mock_memos.py 18090 --sample --many
150`, `--drawings` too if you like; `GZ_EMU_COLOUR=1` draws the notes in
colour, as on a Colorsoft): taps on the Notes board's scroll bar, one before
any note is measured and the others after the board was still, each with its
CPU time split into measuring notes, their pictures and their tilt; in
`notes-scrollbar.txt`. `notes_measure_profile.lua` (the same server): what
measuring one long note and one short note costs, whether every note on the
board measures as tall as it's drawn, and whether a long note's card from its
start and the tilt's copied pixels are the same pixels as before (grey and
colour); in `notes-measure.txt`.

`pen_pressure.lua` (scribe): the pen's pressure and tilt in the drawing
screen (`E.pen` points take a pressure and a tilt): strokes as wide as they're
pressed, memos' pressures in the drawing, Pressure and tilt off; checks in
`pen-pressure-checks.txt`.

`notes_keys.lua` (k3, or `GZ_EMU_MODEL=k4`; `demo/mock_memos.py 18090 --sample
--drawings --journal`): the Notes tab without a touch screen: the keys (J, K,
G, D, A, H; Menu on a Kindle 4), a note with two sheets shown and its text
edited (no drawing screen), and a journal entry made with the 5-way and keys;
checks in `notes-keys-checks.txt`.

`notes_limit.lua` (scribe, pw3 or kt; `demo/mock_memos.py 18090 --sample
--pictures 12 1500`: twelve notes with a 1.5 MB picture each): the Notes tab
when its page's pictures are more than the attachment limit holds (set to 10
MB here). It opens the tab, lets it settle, and watches it for 20 seconds:
every picture of the page on the Kindle, each downloaded once, nothing of
the page removed for the limit, the tab not drawn again while it's left
alone. (Before the fix: the pictures pushed each other out, and the tab was
drawn thousands of times.) Checks go to `<out>/notes-limit-checks.txt`. Stop
the mock before `tests/run.sh`: the suites use its port.

`notes_pages.lua` (pw3 or kt; `demo/mock_memos.py 18090 --sample`): the
Notes tab's Draw button opens a new note on a page (the text page isn't
drawn first); Paper → College ruled, a stroke, + New page (on College ruled
too), Paper → Graph, a stroke, + New page → Dot grid and a stroke off the
paper's edge (it stops there), ◀ ◀, Done: the editor says Drawings (3), each
page's file has its paper as Memos keeps a background. Save: one note in
Memos with three drawings in page order (the mock lists a note's attachments
newest first, as Memos does). Edit opens the pages again, in order. It keeps
the PNGs as `<out>/page-<n>.canvas.png`; checks go to
`<out>/notes-pages-checks.txt`.

`notes_richedit.lua` (pw3 or kt; `demo/mock_memos.py 18090 --sample`): puts a
note written in Memos' rich editor in Memos (a heading, bold and italic, an
`&nbsp;` line, a checklist, a numbered list, code and a tag), then Edit: it
opens formatted on one page with no Markdown or `&nbsp;` to see. The tour taps
into a word and an item's ☐, taps the keyboard's ⮠ and types on its keys,
holds and drags over the heading (`E.holdDrag`, in real time: KOReader's hold
comes from a timer) and taps Head, B on a word, and saves. It checks that
Memos gets exactly the Markdown Memos' own editor would write, and that a
one-line box keeps ZenOS' short bottom row; checks go to
`<out>/notes-richedit-checks.txt`.

`GZ_EMU_MODEL=pw3` runs it as a **Kindle Paperwhite 3**: its serial
(so the real `KindlePaperWhite3` device class, touch, no keys, 300 dpi), an
8-bit 1072 × 1448 framebuffer, and scripted touches sent as the panel's
multitouch frames through KOReader's own gesture detection:
`{ tap = { x, y } }`, `{ tap = "Save" }` (the innermost tappable widget
showing that text), `{ hold = … }`, `{ swipe = { x1, y1, x2, y2 } }`. Text
painted straight onto the screen (ZenOS's setup guide) isn't found by text:
tap its coordinates. Same tree and binaries as the Kindle 3 (the Lua is what
differs).

It caught what the Lua tests can't: the setup's touch tours opening the
Menu, KOReader's "Styles have changed…" box over picture books (which only
Press/Back answer), and the order things happen in on a first start.

## Setup

1. A tree: the official kindle-legacy release's `koreader/` folder, with this
   branch's `frontend/`, `reader.lua`, `platform/kindle/koreader.sh` (as
   `koreader.sh`), `GZREADER_VERSION` (as `gzreader-version`) and the five
   kept plugins copied over (what `package-kindle.sh` does). Point
   `GZ_EMU_TREE` at it.
2. `qemu-arm-static` and the ARM loader in `/usr/arm-linux-gnueabi`.
3. The mock Grimmory: `python3 mock_grimmory.py 18080` (test suite).
4. Optional remote debugging: `python3 feed.py 18091 feed.log` and
   `GZ_REMOTE_FEED=http://127.0.0.1:18091/open/feed/test` in the environment
   (and debug reports on: `GZ_EMU_DEBUG_REPORTS=1`). `feed.py` also takes the
   seconds to wait before each answer and a part to refuse: `report_bar.lua`
   (`GZ_EMU_MODEL=scribe` or `pw3`) sends the diagnostic log to two such feeds
   (`feed.py 18091 <log> 1.5` and `feed.py 18092 <log> 1 2`) for Send to the
   developer's bar across the top: the parts, sent, Hide, a part refused.
   Checks in `<out>/rb-checks.txt`.

## E-ink ghosting and the Kindle's Wi-Fi services

- `GZ_EMU_GHOST=1`: the panel as an e-ink screen shows it. A flashing
  update (full, flashui, flashpartial) leaves it clean; the others leave a
  trace of what was there (the Kindle 3's partial update a lot, the
  Paperwhite's REAGL little, GL16 more, A2/DU most), and traces add up until
  the next flash. Each shot gets a `<name>-ghost.png` beside it and its line
  in the output says how much of the screen has a visible ghost;
  `<out>/ghosts.tsv` lists every update (kind, area, ghosting after it).
  `ghost_tour.lua` walks the tabs, the menu, a book's pages and back on a
  Kindle 3 (needs the demo Grimmory on 18200).
- `GZ_EMU_WIFID=1`: a stand-in for the Kindle's Wi-Fi services over lipc
  (what libopenlipclua reaches on a Kindle): two networks in range, "Home"
  saved. The calls made print as `[emu] wifid: …` (the network page
  connects in a subprocess). `wifi_tour.lua` opens the Wi-Fi networks page
  and joins "Home". `wifi_update_bar.lua` (`GZ_EMU_MODEL=scribe` or `pw3`,
  `GZ_EMU_BOOK` an EPUB) — connecting to Wi-Fi and updating GZreader on the
  bar across the top: GZreader connecting for something asked for (connected,
  then not), the quick panel's tile, ZenOS's notices, checking for an update,
  a stand-in download, "ready" over an open book, Install (nothing is
  installed). Checks in `<out>/wub-checks.txt`.
  `update_ask.lua` (`GZ_EMU_MODEL=scribe` or `pw3`) — an update that's there,
  asked on the bar with Changelog, Update and Cancel: the three keys tapped as a
  finger would, Changelog's window under the bar, Update (a stand-in download,
  then Stop), a book's "Downloaded" bar over the question and the question back
  after it, Cancel, and a test build's name. Nothing is asked of GitHub and
  nothing is installed. Checks in `<out>/ua-checks.txt`.
  `bar_messages.lua` (`GZ_EMU_MODEL=scribe` or `pw3`, `GZ_EMU_BOOK` an EPUB) —
  the messages on the bar (gzreader_noticebar.lua): a notice, a wait with Hide,
  the diagnostic log being saved (through its menu function, the picture taken
  while the Kindle is held), how far an upload is, the question to restart, a
  notification from the device hub (one line on the bar, a long one in the middle), and
  over an open book Jumped to … and the server's earlier place with Go back and
  Stay here (gzreader_sync.lua's own applyRemote; the server's place is a
  stand-in). Checks in `<out>/bm-checks.txt`; `<out>/bm-fits.txt` lists which of
  the messages fit on that screen's bar.

## Scripts

- `setup_qr.lua` — first start: setup guide, the phone page connects
  Grimmory (the phone's GET and POST are sent straight to the Kindle's page
  server), Back, the rest of the guide, keys on Home.
- `pw3_tour.lua` (with `GZ_EMU_MODEL=pw3` or `kt` and `phone_drive.js`, servers as
  for `phone_shots.lua`) — a Paperwhite's first start by touch: the phone
  page, the setup guide, ZenOS's touch tips, every tab, the launcher
  (GZreader menu, Send books), a note ticked by tapping, the note editor,
  the calendar's buttons and an event, a book read by tapping.
- `layout_reuse.lua` (`GZ_EMU_BIG` an EPUB) — a book laid out in the
  background (gzreader_layout.lua) opens without being laid out again: the
  render time compared with a copy that wasn't.
- `picture_book.lua` — open `GZ_EMU_BOOK` (e.g. Diary of a Wimpy Kid), turn
  pages, close.
- `stress_reading.lua` (any model; `GZ_STRESS_HUGE` a big EPUB, e.g. 30 MB
  and 20,000 pages, `GZ_STRESS_PICS` a big picture book) — the big book
  opened and timed, a page turn, jumps to 50 % and 95 %, a highlight and a
  highlight with a note, two bookmarks, read aloud across pages and through a
  manual page turn (models with the Kindle voice; emu.lua's lipc stand-in),
  closed and opened again (the layout cache; the marks and the place kept);
  then the picture book opened (timed to its reopening after it's fitted),
  five page turns, opened again. Checks and times in `<out>/stress.txt`.
- `settings_walk.lua` (any model) — every Settings menu as GZreader builds it
  (`zen_settings.build`): each submenu opened down to 8 levels and every
  row's `text_func`, `checked_func`, `enabled_func`, `mandatory_func`,
  `help_text_func` run (callbacks aren't: they change settings), any error
  with its menu path; then the first 40 first- and second-level menus
  (`GZ_WALK_SHOTS`) opened on the screen through Settings' own page and shot.
  Checks in `<out>/settings_walk.txt` (2026-11-16, 1.31.0: about 290 menus
  and 1,850 rows on k3, pw3 and k4, no errors).
- `downloads_status.lua` — the download status in the status bar changing
  (Downloads tab and Home) and a book arriving on the Downloads tab with no key
  pressed: what reaches the screen, after GZreader's e-ink rules (no flash),
  and a tab switch by key (still a flash).
- `audio_keys.lua` — the audiobook player: pause / play again, the volume
  rocker (VPlus / VMinus) in the player and on Home, D (the description), the
  Home key from the player and Settings, sleep and closing GZreader. Needs a
  stand-in `gst-launch-0.10` (see the script).
- `menu_rows.lua` (any model) — GZreader's menus as ZenOS rows: the
  Calendar and Notes connect lists, Music's Plex sign-in (a model with a
  speaker), Downloads with a made-up queue, copying from another GZreader;
  a shot of each, and a check that every row is a ZenOS row with its label
  not cut off.
- `note_toolbar.lua` — the note editor's Menu key: to the toolbar and back,
  the cursor kept in place.
- `screen_check.lua` — what the panel shows (the emulator's framebuffer is
  4-bit and inverted like the Kindle 3's; `GZ_EMU_FB8=1` for a plain 8-bit
  one) on Home, Settings, a book page, rotated and in night mode.
- `setup_books.lua`, then `run_keep.sh startup.lua <out>` (keeps the
  install) a few times — start-up time to Home, CPU, Lua memory, modules.
- `shadow_test.lua`, `bytecode_test.lua` — run with the tree's own luajit
  (`qemu-arm-static -L /usr/arm-linux-gnueabi ./luajit <test>` in the tree):
  the shadow screen gives the same framebuffer bytes as drawing in Lua; the
  bytecode cache.
- `perf.lua` (`GZ_EMU_BOOK` an EPUB; CI runs it on the Kindle 3) — CPU
  time of a first start, opening a book, 20 page turns, back to Home, the
  quick panel three times and ten moves on Home, plus a calibration (a fixed
  piece of Lua) into `perf.json`. `perf_check.py <perf.json>
  perf_baseline.json` compares it with the baseline per model (more than 25%
  more CPU: flagged; 50%: CI fails); `--update` records a run as the
  baseline, for a change that costs more on purpose.
- `speed.lua` — CPU time, screen refreshes (mode, share of the screen),
  forks and files opened for everyday keys on Home, the tabs, the Home menu
  and Settings, twice; a sampling profiler shows where the CPU went. Needs
  the demo library server on 18080.
- `grimmory_browse.lua` (demo library on 18080) — the Grimmory tab's
  selection kept when the page is drawn again and after Download, a book's
  page with its cover, and the Downloads tab taking in a finished download.
- `catalog_shots.lua` — the README's, the landing page's and the wiki's
  screenshots (`docs/screenshots/`): the setup guide's first pages, the
  Catalog's Books, Audiobooks and Music pages, a book, an audiobook and an
  album downloaded from them, Home, Downloads on shelves, a book and the
  quick panel, the CD player, Settings. Needs a library from
  `demo/make_library.py` (it also writes `audio.json`: made-up audiobooks
  and albums with square covers), `demo/demo_grimmory.py` on 18080 and
  `demo/demo_plex.py` on 18090 (the test suite's `mock_plex.py` with the demo
  albums). `GZ_SHOTS_SET=kt` (with `GZ_EMU_MODEL=kt`) or `pw` (`pw3`): the
  touch set, named `kt-…` / `pw-…` (a Paperwhite has no audio: Books only).
- `dx_shelves.lua` (`GZ_EMU_MODEL=dx`, `GZ_EMU_BOOKS` a folder of EPUBs, e.g.
  the demo library's) — the DX's Home with two shelves and Downloads with four.
- `shelf_fill.lua` (`GZ_EMU_BOOK` an EPUB) — Downloads in the bookshelf view
  with 40 books: a page takes as many as fit, none hidden, letters Q to L only,
  Del opens nothing, L opens its book.
- `shelf_theme_tiles.lua` (`GZ_EMU_MODEL=pw3` taps, `k3` the 5-way) — the
  Bookshelf theme screen and Which ornaments (`gzreader_shelfpreview.lua`):
  Walnut and On every page chosen, an ornament ticked off and on, the
  shelves held until the screen closes; checks in
  `<out>/shelf_theme_tiles.txt`.
- `grimmory_memory.lua` (best with `GZ_EMU_MODEL=pw3`, and
  `demo/big_grimmory.py <tests/mock_grimmory.py> 18080 6000`: thousands of
  books with real covers) — Lua memory and RSS while paging through All
  books with Load more (`GZ_MEM_LOADS`, default 16), the tiles, the title's
  back arrow, Authors and Series (the library index) and a search; writes
  `memory.txt`.
- `music_tour.lua` (with `tests/mock_plex.py 18090`) — the tab bar with 5, 6
  and 7 tabs; the Music tab: signing in with a code, Artists → an album → Play
  (downloads, plays; the player stubbed), Now playing, the Home and Reading
  menus' Music line. Writes `music.txt`.
- `music_player_tabs.lua` (any model with audio: `kt` for touch, `k3`/`dx` for
  keys; no servers) — music's player and its tabs: an album stood in for as
  playing, Now playing (◀ ▶ seeking gathered), Queue (▲ ▼), Library (its first
  list, a list inside it, Back). `GZ_PLAYER_COVER=<a JPEG>` puts a cover on the
  disc (`docs/screenshots/cd-player.png`, `music-queue.png`, `music-library.png`
  were taken on `kt` with one). Writes `player-tabs.txt`.
- `copy_send.lua` + `copy_receive.lua` — copying connections between two
  emulators at once (e.g. `GZ_EMU_MODEL=pw3` sending, `k3` receiving, each
  with its own `GZ_EMU_TREE`, the same `GZ_COPY_PIN` file; servers: the mock
  Grimmory on 18080, `demo/mock_memos.py 18082 --sample`,
  `demo/demo_caldav.py 18083 <dir>`): found by mDNS, the PIN, what's copied,
  Grimmory's sign-in filled in. The receiver writes `copy.txt`.

```
tools/gzreader/emulator/run.sh tools/gzreader/emulator/setup_qr.lua /tmp/emu/setup 20
GZ_EMU_BOOK=/path/wimpy.epub EMU_TIMEOUT=900 tools/gzreader/emulator/run.sh tools/gzreader/emulator/picture_book.lua /tmp/emu/pb 20
```

Each step logs the window stack and the panel's refresh count; a key that
leaves the refresh count unchanged changed nothing on screen.

## README screenshots

`catalog_shots.lua` takes most of `docs/screenshots/` (see its bullet
above). A full set takes longer than the emulator's default 400 s: pass
`EMU_TIMEOUT=3300` (it opens several books). The rest, all on `pw3`:
`drawing_shots.lua` (`pw-drawing*.png`; Memos with `--sample --drawings`,
whose "Shelf sketch" note gets the two pages `demo/make_sketches.py` draws),
`notes_scribe.lua`'s `17-format-bar.png` (`pw-note-editor.png`),
`shelf_theme_tiles.lua` (`pw-bookshelf-theme.png`, `pw-which-ornaments.png`)
and `house_tab.lua` with `demo/mock_homeassistant.py` (`pw-house*.png`; on
`k3`, `house.png`). Memos runs with `--drawings` for the Notes sets too. Servers: the demo library and the demo Plex, and for
`GZ_SHOTS_SET=more`/`k4`/`pwmore` Memos and CalDAV too. NLTK's downloader refuses to
go through the session's proxy; its Gutenberg zip is at
`raw.githubusercontent.com/nltk/nltk_data/gh-pages/packages/corpora/gutenberg.zip`.
Write a `gzreader-version` into the tree (the test build's version), or
Settings shows "Update available".

```
python3 tools/gzreader/emulator/demo/make_library.py <nltk gutenberg dir> <koreader>/fonts/noto /tmp/demo-lib
python3 tools/gzreader/emulator/demo/demo_grimmory.py tools/gzreader/tests/mock_grimmory.py /tmp/demo-lib 18080 &
python3 tools/gzreader/emulator/demo/demo_plex.py tools/gzreader/tests/mock_plex.py /tmp/demo-lib 18090 &
python3 tools/gzreader/emulator/demo/mock_memos.py 18097 --sample --drawings &
python3 -I tools/gzreader/emulator/demo/demo_caldav.py 18095 /tmp/caldav-demo &
EMU_TIMEOUT=3300 tools/gzreader/emulator/run.sh tools/gzreader/emulator/catalog_shots.lua /tmp/emu/k3
EMU_TIMEOUT=3300 GZ_SHOTS_SET=more tools/gzreader/emulator/run.sh tools/gzreader/emulator/catalog_shots.lua /tmp/emu/more
GZ_EMU_MODEL=k4 GZ_SHOTS_SET=k4 tools/gzreader/emulator/run.sh tools/gzreader/emulator/catalog_shots.lua /tmp/emu/k4
GZ_EMU_MODEL=pw3 GZ_SHOTS_SET=pwmore tools/gzreader/emulator/run.sh tools/gzreader/emulator/catalog_shots.lua /tmp/emu/pwmore
GZ_EMU_MODEL=kt GZ_SHOTS_SET=kt tools/gzreader/emulator/run.sh tools/gzreader/emulator/catalog_shots.lua /tmp/emu/kt
GZ_EMU_MODEL=pw3 GZ_SHOTS_SET=pw tools/gzreader/emulator/run.sh tools/gzreader/emulator/catalog_shots.lua /tmp/emu/pw
```

`readme_shots.lua`, the older walk through setup with the QR sign-in, no
longer completes the sign-in (the setup guide changed); `notes_tab.lua` and
`calendar_tab.lua` still start from it.

`phone_shots.lua` with `phone_drive.js` is the phone page, driven by a real
browser (Playwright's Chromium at a phone's size) talking to the emulated
Kindle: Grimmory, Notes, a CalDAV account, two calendar links, editing a
calendar, sending two books, then Back (the summary), Downloads, Calendar and
Notes. It also checks the log never has the token, passwords or the links'
keys. Servers: the demo library (18080), `demo/mock_memos.py 18097 --sample
--prefix /api --memos26`, `demo/demo_caldav.py 18095 <dir>` and `demo/` served
on 18096 (`python3 -m http.server 18096 --bind 127.0.0.1`). Start both:

```
tools/gzreader/emulator/run.sh tools/gzreader/emulator/phone_shots.lua /tmp/emu/phone &
node tools/gzreader/emulator/phone_drive.js /tmp/emu/phone book1.epub book2.epub
```

A step `{ wait_for = function(E) ... end, timeout = s }` waits (the Kindle's
UI keeps running) until the function returns true; here, files the browser
writes as it goes.

The books are Project Gutenberg texts (NLTK's `gutenberg` corpus) with plain
generated covers. Read aloud is stubbed (no speech daemon in the emulator), so
the highlight stays on the first sentence.

`fixed_layout_book.lua` (any model; `GZ_EMU_BOOK` = a fixed-layout EPUB made from a PDF, a page picture plus an invisible text layer per page): the book's page count and pages before and after Fit pictures, in `<out>/fixed_layout.txt` and shots `fixed-*`.

`fit_pictures_bars.lua` (any touch model; `GZ_EMU_BOOK` = a picture book, e.g. a fixed-layout EPUB): Fit pictures → Bigger when the bars are hidden. The book's margins with the bars shown, hidden with a tap, with the option off, and shown again, in `<out>/fit_bars.txt`, with shots `bars-*`.

`fit_pictures_fill.lua` (any touch model; `GZ_EMU_BOOK` = a picture book whose pages aren't the screen's shape): Fit pictures → Fill. The book fitted in its own shape, stretched to the whole screen, back, then Fill from Settings' default, in `<out>/fit_fill.txt`, with shots `fill-*` (with On the page has white at its sides, with Fill none).

`home_server_recent.lua` (any model; `demo/demo_grimmory.py` on 18080): Home's *Recently read on every device*. Signs in, downloads one book and reads it here, turns the option on: the current book and the Recent strip then also show what Grimmory has in progress (books that aren't here with an arrow, audiobooks as cassettes), then a tap on a book that isn't here (its page) and on an audiobook (its question). `GZ_EMU_TAPE=1`: one audiobook is on the Kindle too; `GZ_EMU_NO_BOOK=1`: nothing read here; `GZ_EMU_VIEW=covers`: the strip as covers; `GZ_EMU_PICK="x,y"`: a tap there first (a cassette on the shelf turns to face out). Prints the merged list and what each tap opened.

`panel_everywhere.lua` (a touch model): opens GZreader's full-screen pages one after another,
swipes down from the top of the screen and writes whether the quick panel opened to
`<out>/panel-everywhere.txt` (`GZ_GATE_OFF=1`: with `gzreader_panelgate.lua` switched off). Add a
new page to its `PAGES` list.
