# Lessons from merged work

Still true. Add to this, under the heading a lesson belongs to; don't re-learn it.

**Lua and LuaJIT**
- A function can hold 200 locals. `run_tests.lua`'s main chunk is near it: a new block goes in `;(function() … end)()`. ZenOS `navbar.lua`'s `apply_navbar` is at it: hang helpers on `navbar_layout_cache`, add no locals there.
- Declare C functions other plugins may also declare under GZreader's own names with `__asm__` (a third-party plugin's `inflateInit2_` declaration broke every gzip reply; LuaJIT keeps the first).
- The 200 counts the locals alive at once: a `do … end` block's end with it. A test block that grows past it ("has more than 200 local variables") can keep its shared locals and put a section's own in a `do` block (the live-hub Bingo block does).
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
- `bb:paintRect` given a colour (`Blitbuffer.ColorRGB32`, `gzreader_gamecolour`'s `GC.ink`) paints a grey: a colour goes through `paintRectRGB32`, or `GC.rect`/`GC.disc`, which choose. Battleship's red crosses were grey on a colour screen until its `cross` chose too.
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
- Never run `keeps.py --update` on a branch: add your file's line by hand.
- A hub port of a Kindle game is checked against the Kindle's own code with luajit (`hub/tests/puzzles_side.lua`, `solo_side.lua`): the same seed must make the same puzzle, and the record played on the hub must be what a Kindle's `Sync` and `Board` make of it.
- The hub's ports of the board games' dealing take their random numbers as an argument (`rand(n)`, or an object with `shuffle` and `randrange`): given the Kindle's generator (`puzzles.Rng`, `challenges.Dice`) they deal a Kindle's game exactly, when they draw in the same order. Before saying a game can't be dealt the same on the hub, run it through `puzzles_side.lua`'s `challenge` case. What a Kindle keeps from one call to the next (Letter Square's `order` of sides in `LS.lay`) the port must keep too, and a word chosen by a place in a file (`W.dictionary`) needs the file's own bytes (`play.words_of`'s `files`).
- Playwright's `goto` to the same page with another `#…` is a hashchange, not a load: a page that reads the hash at load needs a `hashchange` listener too.
- **Playwright's `wait_for_url` with a pattern** is already met when the page is on a matching address (`/play/*` while on `/play/12`): to wait for the next game's page, pass a function that checks the address changed.
- A test that fires into a shuffled Battleship fleet at a square of its own choosing hits a ship about one game in six, and whatever it checks afterwards then looks different (it passed on #825's own CI run and failed on the next PR's). Ask the hub where the fleets lie (`games.keep_of`) and choose every shot; say in a failing check what it saw (`%r` of the numbers), since `run.sh` and CI show only the FAIL line.
- A request the hub refuses in a browser test (a 400) is a console error, and the browser tests end with "no errors on the pages": test refusals in `test_play.py`. After its Word Tiles step `test_play_browser.py`'s hub has a word list of four words (`hub.play_words`): a word typed later must be one of GZreader's own five-letter words.
- A new game with people whose rules can live on the hub is a table the hub referees (`hub/gzhub/tables.py`): its rules once, in Python (`tables_<game>.py`), the table kept by the hub, and one screen on the Kindle (`gzreader_tablescreen.lua`) and one function on the page (`play.js`'s `tableBoard`) drawing what the hub's view says. Nothing of its rules goes in Lua or JavaScript, and the Kindle compares no rules number (a game's rules change with the hub alone); a view's `v` is the newest layout its own areas need (`tables.AREA_V`), so a new kind of area is a new number for the games that use it only. Test the rules by playing many games through with whatever the view offers (`test_play.py` `Tables.test_games_played_to_the_end_by_the_rules`): that finds the rule that can't end.
- Adding a table game: `tables_<game>.py` (rules, view; fuzz it with an independent check of who won), its kind in `games.TABLE_KINDS`, the import at the foot of `tables.py`; `PIC.<kind>` in `play.js`; on the Kindle a line each in `gzreader_tablegames.lua`'s `ORDER`, `GAMES`, `title` and `note`, and its card in `gzreader_tablescreen.lua`'s `Screen_.picture`. A new kind of area is drawn in both `AREAS` (page and Kindle), gets the next number in `tables.AREA_V`, and `VIEW` goes up on both sides. The tests that count the games (`gameboard_test.lua`, Play again's lists in `run_tests.lua`, `test_play.py`'s board and `again` lists) need the new one.
- A table where several play at once and unseen (Category Rush, `tables_categoryrush.py`): what a player writes is a `Quiet` move (kept in `table_states`, no event, `rev` as it was), the rules are `LOOSE` (nothing is `stale`), and a round's clock is `CLOCK` with `tick`, settled when anyone looks at the table or does anything at it (`tables.settle`). Nobody's device is told when a clock runs out, so each asks at its own deadline: the Kindle counts `left` from when the view came (`room.view_at`), never from when it's drawn; the page from the state object it came in (`formClock.of`). Everything the luck decides is drawn at the deal, so a round can begin after any move (`resign` and `tick` are given no dice). The same thing written twice is settled before objections are counted, or an objection to one of a pair hands the other its point.
- A board the 5-way should walk in its own way (Dots and Boxes' lines) gives its targets their area (`page:target(…, a)`) and the area a `move(page, a, key, side)`: `Page:onTbMove` asks it first, and goes to the nearest thing only when it says nil (off the board). `Screen_.nearest` alone left every line down unreachable from a line across except by way of the board's edge: straight on always won over a half step sideways. Test such a walk by reaching every target from one (`run_tests.lua`, "every one of the sixty lines").
- In a Python check, an expected value chosen with `x if c else y` needs brackets round the choice: `check(a and b == x if c else y, …)` is `(a and b == x) if c else y`, which is `y`, a list, whenever `c` is false: a check that can never fail. Found in `test_play_browser.py`'s Dots and Boxes step before it was pushed.
- A view's `null` isn't nil on every Kindle: `gzreader_json` takes nulls out with rapidjson, and LuaJSON (and `run_tests.lua`'s stand-in) leaves a placeholder that is truthy. On the table screen ask a field by its type or its value (`type(a.head) == "string"`, `cell.why == "struck"`), never `~= nil`, `== nil` or `tostring()`. The emulator has rapidjson, so only the plugin suite shows it.
- The hub's page is drawn again from nothing at every piece of news (`draw()`). Anything typed there lives outside the page (`formDraft`), and the page isn't drawn under a box someone is typing in (`typing()`: a phone would put its keyboard away); it's drawn when the box is left, or when the form has gone.
- A screen made in `run_tests.lua` (`TS.show`): by the hub sections the container modules can be `magic()` stand-ins, and a screen's class is made once, from whatever is there then. Put `widgetClass()` in `package.loaded["ui/widget/container/inputcontainer"]` around the first show. Wrap such a block's body in `pcall` and put `Log.info` and `package.loaded` back after it: an error in its middle left `Log.info` replaced, and two log checks of other features failed further down.
- In `run_tests.lua`'s live hub sections, send the hub what the app sends, and put the answer's code in a check: `HG.raw(…, {})` posts an array (an empty Lua table isn't an object), which the hub refuses without any FAIL line of yours. A Bingo room left open that way stayed in the other player's list and failed ten checks further down.
- A line of the Bingo hall (`Room.lines`: count, earlier, hint) is drawn on one line and cut short when it's long: about 46 characters fit beside the ball on a Paperwhite. Look at new wording in the emulator (`bingo_start_anyway_hub.lua`, with `bingo_hub.sh`) before trusting it.
- A game's maker is always one of its players: the hub puts its own events on a game's list in the maker's name (a ball called, `games.take`; a table dealt, `tables.start`; a decline), and `take` has already changed the deck by the time `add_event` refuses. So taking someone out of a game (`games.unseat`, Leave game) passes the game on first: `by` in the `left` event, and the game's `by` from then on. A game that replays its moves with its players (Word Tiles, a dealt table) can't lose one: whoever leaves it keeps their place, out of the game, and it's only left off their lists (`games.hide`).
- A rule that counts who's still playing must first ask whether whoever asks is one of them. Word Tiles' Give up counted the players not out; for someone already out those were the two still playing, so a second Give up ended their game with one of them the winner (the hub's `act` and the Kindle's `Room.resign` both did it).
- The hub's own `games.py` knows seats, not rules: anything it does by seat order in a game with turns (`skip`) can land on someone who's out of the game but still in their seat. Ask the game's rules who is next (`play.skip_to`, from the same replay the page and the Kindles make) and pass it in. A turn the hub holds for someone who's out stalls the game quietly: every Kindle says it's the next player's turn, and the hub refuses their move.
- JSON `null` from the hub isn't always Lua `nil`: test what a view gives with `type(x) == "string"` or `"table"`, not with `x == nil`.
- `Blitbuffer.gray(v)` is how dark: 0 is white, 1 is black. A light fill is `gray(0.08)`, not `gray(0.92)`.
- In `hub/gzhub/play.py` the hub's `games` module is imported as `hubgames`: `handle()` has a local named `games`, and an import of that name there is an UnboundLocalError on every request. In `play.js`, moves sent through the queue (`soloPush`) redraw the page only when the game they finish is still in the answer: a page that changes for another reason (a challenge that stops being `live`) needs its own test in `nextPush`.
- In a hub test never `assertIn(text, <a whole page>)`: a failure prints the page. Write `assertTrue(text in page, "what was looked for")`.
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
- A secret a web page needs from its link goes after the `#` (the hub's guest page): browsers don't send it, so it's in no server's or proxy's log and no Referer. The page sends it in a header (`X-GZ-Guest-Link`), and the hub keeps only its SHA-256.
- A game's watcher (`HG.watch`) stops by itself once the hub says the game is over, and Wi-Fi holds are kept by name (`hub game <id>`): two watchers of one game share one hold, and the first to stop drops it. To go on listening after the end (Play again's `follow`, `gzreader_gameagain.lua`), stop the table's watcher and start a new one each round.
- A game without turns (Five Letters with two) says who it waits on in its glance: `wait`, a list of people's ids, posted by a player's device (or the page) whenever it changes. The hub counts it in a check-in's `your_turn`, and the hub's board and the Kindle's lists say Your turn from it. A new game without turns posts the same.
- A text a player hides that nobody may read (Five Letters' word for the other) is kept as `{match: "…"}`; a move guesses at it with `probe.match` and the hub writes the marks into `found`. A hidden word never goes any other way, and never in a log.
- On a colour Kindle a quick panel tile that is on is a rounded accent box with a pale wash inside; labels pass the wash as `bgcolor`.
- A bar across the top (printing, downloads) lies over the top row; it lowers only small windows, never a full-screen page.
- The games record a Kindle shares with the hub packs Lua tables: an empty list comes back to the hub as an empty dict (`{}`). Hub code reading a list that can be empty (a set's `entries`, Mahjong's `moves`, Triangles' `drawn`) must take `{}` as `[]`.
- The other way, a Kindle's request body that is an empty table goes as a JSON list (`[]`), and the hub's device API refuses it (`400 bad_request`). Send a field: `{ no = true }`, `{ new = true }`.
- The record a Kindle shares has no `levels` (gzreader_hubsync.lua's `GAME_KEYS`): a level chosen on the hub goes in the set or game it makes, not in `games.levels`.

**Rules that came out of merged work**
- The dictionary is served from `docs/dictionary` only (and the hub, which copies it). Don't add it back as a release asset or on `updates`.
- A board game played from somewhere other than its own kept place (a challenge's copy, the hub's word of the day) is lent to its rules with `gzreader_gameslot.lua`: the screens ask `state()` every time, so nothing in the screens changes. It works because the rules call `G.state` through their table, never a local copy: keep it that way in a new game.
- Five Letters' word list is in two places: `gzreader_wordguess.lua` and `hub/gzhub/daily.py`. The hub's test compares them; change both.
- Game word lists and the colour emoji font are downloaded on first need (`gzreader_assets.lua`). If they change, run `tools/gzreader/make_site_assets.py`.
- Through ZenOS merges keep `common/ui/scale.lua` as GZreader's, keep GZreader's font sizes in clashing hunks, and keep `kindle_hid.lua`'s `GZ_ROOT_READ_ONLY`.
- A new heading in the hub's `pages.CATEGORIES` needs its icon in `pages.ICONS`, or every hub page fails.
- KOReader newer than October 2026 has the colour Kindles' refresh fix built in; `frontend/device/kindle/gzcolourrefresh.lua` can go after that upstream merge.
- A Kindle 3 reads storage at about 3 MB/s and KOReader reads a whole book file at every open: keep big audio out of the EPUB.
