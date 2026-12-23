# Asked for and not finished

As of 2026-12-16. Take a line out in the PR that finishes it; add one when you leave something undone. For work in progress, look at the open pull requests instead.

## By area

- **Library:** ticking single books across pages; a read tick on the cover; a count in the title; read / unread filter; the format and on-Kindle filters inside a Browse list; keys for the A–Z strip on Kindles without touch.
- **Widget board:** swipes or page keys between pages; covers beside the Also reading rows; calendar dots in each calendar's colour; sub-parts of a card reachable with keys; wiki screenshots.
- **Players:** the wheel is two tap zones; no "end of chapter" sleep timer; no streaming of podcasts; no subscribing or queue changes on the Kindle; Music Assistant is one speaker at a time.
- **Today's word (Five Letters on a hub):** the hub picks the word by itself; a manager can't choose or see it. No streak or history of past days, and it isn't on the leaderboard. Only Five Letters has a word of the day. On a Kindle handed to a guest it isn't offered.
- **Challenges for the board's own games:** a Kindle with an older GZreader asked to one says only that it can't be played. Spelling Hive and Letter Square are dealt the same by the Kindle's code and the hub's from the real word lists (test_play.py), but have never been played as a challenge on two real Kindles.
- **Stickers:** the Stickers window draws every sticker of a pack when its tab opens; a pack of several hundred will be slow. Not measured.
- **Hub AI gateway:** the setup page's AI tab doesn't offer Your hub's AI (only the Kindle's menu does); no streaming (the Kindle waits for the whole answer, as before); costs are from the prices on the hub's AI page, not the provider's bill.
- **Daily paper on the hub:** the hub can't make pictures smaller itself (standard library only): it picks among the sizes a feed or page offers. The sync page (Kindles without Wi-Fi) still fetches the feeds itself.
- **Journal:** the Kindle's settings don't edit causes (read-only from the Memos fork).
- **Play again (gzreader_gameagain.lua, and the hub's Play page):** a challenge's end doesn't ask; a Kindle with an older GZreader gets the invite with its others, not at the finished game; the hub's page asks only while it's open.
- **People without a Kindle (a code on the /join page, or a link to the guest page):** the hub's page shows the code and its link, not a QR code (the Kindle shows one); a guest can join, play and Play again the same game, but not start another kind or an open game; a guest hears of a new invite only on their open page; a code or a link can't be taken back on its own (codes end after a day or when the seats are taken; links when the guest is forgotten, 30 days unplayed); a player who joined with a code can't be removed from the game; Kindles with keys reach only a card's first key in Your games (Show code or Cancel invite, not QR code). Not tried on a real phone on the owner's network.
- **Closing and leaving a game (Your online games on a Kindle, the hub's Play page):** only whoever started a game, or a manager, closes it; anyone in it can leave it (Leave game). Leave game is on the lists, and on the hub's page of a game with no Give up; a Kindle's own room screens don't have it (in a Bingo room, or Hangman with several guessing, Leave there still only puts the game away). A game you left that goes on without you is off your lists for good: you aren't shown how it ended. A challenge has no leaving. A finished game can't be taken off the Finished list (it drops off by itself). A challenge has Close game in Your challenges like any game, and Close challenge on the hub's Play page (its results then say it was closed). A manager sees Close only on the games in their own lists (every game is on the hub's Games page).
- **Challenges on the hub's Play page (gzhub/challenges.py):** a challenge begun on the page and opened on a Kindle (or the other way) starts again there: each keeps its own copy, and the first result sent stands. One finished on a Kindle shows only its results on the page, not the puzzle. People playing as guests without a Kindle can't be asked to one. A challenge's Mahjong counts nothing towards the Mahjong trophies (as on a Kindle); the other games' trophy counts are added when the challenge is finished, not as they happen. The copies in `challenge_plays` are never cleared. Played in Chromium at a phone's and a desktop's width only: not on a real phone.
- **Table games the hub referees (Five Dice, Four in a Row; gzhub/tables.py, gzreader_tablescreen.lua):** a turn limit doesn't apply to them (a late turn can't be skipped). Nothing plays against the computer or on your own. A Kindle without a hub in reach only says so on the card. No second five of a kind bonus in Five Dice. The portal's page of a finished Four in a Row lists what happened but doesn't draw the frame. The Kindle's screen has been run in the emulator only (Paperwhite, Scribe, Kindle 3 with keys; colour painted onto a colour canvas): not on a device, and not on a Nook or a Kindle DX.
- **Category Rush (gzhub/tables_categoryrush.py; the table screen's form and answers):** nobody referees what fits a category: an answer stands unless most of the other players object. The categories are a fixed list of 124, in English (no packs, none of your own, no AI). A round can't be paused, and ends early only when everyone presses Done; its time, categories and rounds can't be changed once round 1 has begun. Someone away at Ready holds the next round up until whoever sits first presses Start anyway. The hub settles a round's clock when a device asks (each asks at its own deadline): with every device asleep, the round ends when the first one comes back. Typing has been run in the emulator only (the keyboard's dialog filled by the tour; Kindle 3 by putting the 5-way on a line): not on a device, and a Kindle 4 types with the 5-way alone. A Kindle that sleeps in the middle of a round hasn't been tried. The page's keeping of what's typed while news comes in has been run in Chromium at a phone's width, not on a real phone.
- **Story guide:** merge and split fixes aren't applied; a long book re-reads its text each time the guide opens.
- **Narrated books:** a moved book copied elsewhere has no narration; the move needs space for one more copy of the audio.
- **The hub's Play tab (game board):** the table games against the computer (Mancala, Word Tiles, Mosaic, Battleship) and Hangman and Bingo on your own are Kindle-only. A Bingo room of twelve has been tried as text and in the unit tests only: how its ready line and the hall fit a small screen with twelve in it isn't seen.
- **Colour:** icons outside the quick panel; CD piles and the bay in the Catalog's Bookshelf view; download windows.
- **The bar across the top (gzreader_noticebar.lua):** these say so on the bar but still hold the Kindle, because their work runs on the screen's thread: the dictionary and word-list downloads, the planner being made, Immich's photos and the stickers fetched, photos sent from a note, a calendar link checked, the diagnostic log saved, a narration got ready. The question about the server's earlier place stays until it's answered or the book is closed (turning pages doesn't answer it). Other messages weren't moved (Saving to Mealie…, Opening a recipe, Asking Music Assistant…, Asking the printer…, music's notices, paper packs).
- **Remotes, game pads and keyboards over Bluetooth** are switched off on Kindles (ZenOS's setup changes the root filesystem).
- **Drawings from Memos' own tools (scene format versions 2 and 3):** a shape, line or text turned about its middle (`angle`) is drawn upright; your ink is always drawn over Memos' shapes and sticky notes, whatever their order in the drawing; a dark paper is shown light; a see-through shape's outline and words are drawn at full strength; words are set in the Kindle's own font, so their lines can break elsewhere than in Memos; shapes, sticky notes and their words can't be made, moved or changed on the Kindle, and a Memos highlighter isn't a tool to draw with there; zoomed in, a page with a fill, a highlight or lined paper is drawn whole again after each rub-out (as a page with a picture is).
- **BookOrbit plan** step 8 (the sync page with BookOrbit): not started.
- README, the landing page and the setup guide's first screen still lean on Grimmory.
- Emulator scenarios that aren't in CI go stale (`live_scroll.lua` fails on main). Run the ones for the part you change.

## Never run against the real thing

Built from the other project's source or documentation and tested against a stand-in server only:

- Music Assistant and ToothSpin (speakers under House).
- PinePods (podcasts).
- A member connecting a service themselves: the browser's sealing is opened by gzreader_hubvault.lua in a test, but no real Kindle has connected that way yet.
- A member adding a feed to their own daily paper on the hub (Add a feed on their page): the same sealing, opened in a test only.
- BookOrbit: Library Dock upload, the story guide file, Reading Wrapped's numbers, Browse → Magazines, related books on a book's page.
- Memos' drawing engine 26.12.x (scene format versions 2 and 3): the npm releases in a browser on a computer (`tests/memos_engine.py`) and drawings made with them in the emulator; never a Memos server that has it, nor a Kindle.
- Voice notes: recording was untested on hardware when first built (#669); check the later voice PRs' descriptions for what the owner has since reported.
- CalDAV event creation (#701): Radicale only.
- The daily paper made on the hub: stand-in feeds, pages and pictures only; never real news sites, nor through a reverse proxy's timeouts.
- The hub's AI gateway: a stand-in Claude and OpenAI-style service only (the usage numbers come from their `usage` blocks as documented).
- The daily paper's sections the hub's AI writes (#797, a horoscope say): a stand-in AI only; how well a real model keeps to the JSON asked for is unknown.

## Unresolved

- **Slow downloads on the Scribe Colorsoft after Bluetooth audio** (20–70 KB/s against 1.6 MB/s before). Probably Bluetooth and Wi-Fi sharing 2.4 GHz; not proven.
- **Whether turning Wi-Fi power saving off helps on the Scribe and Scribe Colorsoft.** In the reports of 16 November to 20 December two Colorsoft updates read on by their end (1 and 3 s after GZreader had turned it off) and ran at 3 and 11 MB/s, a Scribe update went from 6 KB/s with it off to 683 KB/s once it read on again, and the worst crawl (a Scribe, 10 MB in 21 minutes, waits of up to 29 s, a strong signal) had it off throughout. What turned it on again is known since the firmware was read (2026-12-21, `agents/device-facts.md`): the Kindle's own Wi-Fi service, after every connection; GZreader now turns it off again during a transfer (`PS.WATCH`), which no device has run yet. Still needed: one transfer measured both ways on each of the two Kindles (the log's speed lines say which way each 15 s went), and if "off" is no faster there, the two models join `SKIP_MODELS`. Not followed in the firmware: which of the service's network events ends in its "on", and the Kindle Touch's service. The Paperwhite 3 never had it turned off (its driver answers "Operation not supported" to the ioctl); it's asked through the `iw` on the device now (`device/nook/wifi_power.lua`), which no Paperwhite has run yet: a download there with diagnostic logging on should log "wifi: power saving off while transferring", speed lines with "Wi-Fi power saving off", and "wifi: power saving back on" half a minute after it.
- **CI's "open a book" CPU budget** sits near its limit on fast runners. Rerun the job.

## Older known issues (check before quoting)

- DX slowness (2–3 MB free); the Nook opens big EPUBs slowly.
- Grimmory ignores Range on downloads; its logout signs out every device of the user.
- A fitted picture book can reopen twice on its first fit (Kindle 4).
- Dead code that could go: `gzreader_homemenu.show`, `gzreader_readmenu`; ZenOS's Controls/Launcher settings.
- Shelves: no "New shelf" on the Kindle.
- An Authors or Series search that finds nothing shows the plain "Nothing here yet."
