# Asked for and not finished

As of 2026-12-16. Take a line out in the PR that finishes it; add one when you leave something undone. For work in progress, look at the open pull requests instead.

## By area

- **Library:** ticking single books across pages; a read tick on the cover; a count in the title; read / unread filter; the format and on-Kindle filters inside a Browse list; keys for the A–Z strip on Kindles without touch.
- **Widget board:** swipes or page keys between pages; covers beside the Also reading rows; calendar dots in each calendar's colour; sub-parts of a card reachable with keys; wiki screenshots.
- **Players:** the wheel is two tap zones; no "end of chapter" sleep timer; no streaming of podcasts; no subscribing or queue changes on the Kindle; Music Assistant is one speaker at a time.
- **Today's word (Five Letters on a hub):** the hub picks the word by itself; a manager can't choose or see it. No streak or history of past days, and it isn't on the leaderboard. Only Five Letters has a word of the day. On a Kindle handed to a guest it isn't offered.
- **Challenges for the board's own games:** a Kindle with an older GZreader asked to one says only that it can't be played. Spelling Hive and Letter Square are dealt the same by the Kindle's code and the hub's from the real word lists (test_play.py), but have never been played as a challenge on two real Kindles.
- **Stickers:** the Stickers window draws every sticker of a pack when its tab opens; a pack of several hundred will be slow. Not measured.
- **Journal:** the Kindle's settings don't edit causes (read-only from the Memos fork).
- **Play again (gzreader_gameagain.lua, and the hub's Play page):** a challenge's end doesn't ask; a Kindle with an older GZreader gets the invite with its others, not at the finished game; the hub's page asks only while it's open.
- **People without a Kindle (a code on the /join page, or a link to the guest page):** the hub's page shows the code and its link, not a QR code (the Kindle shows one); a guest can join, play and Play again the same game, but not start another kind or an open game; a guest hears of a new invite only on their open page; a code or a link can't be taken back on its own (codes end after a day or when the seats are taken; links when the guest is forgotten, 30 days unplayed); a player who joined with a code can't be removed from the game; Kindles with keys reach only a card's first key in Your games (Show code or Cancel invite, not QR code). Not tried on a real phone on the owner's network.
- **Closing and leaving a game (Your online games on a Kindle, the hub's Play page):** only whoever started a game, or a manager, closes it; anyone in it can leave it (Leave game). Leave game is on the lists, and on the hub's page of a game with no Give up; a Kindle's own room screens don't have it (in a Bingo room, or Hangman with several guessing, Leave there still only puts the game away). A game you left that goes on without you is off your lists for good: you aren't shown how it ended. A challenge has no leaving. A finished game can't be taken off the Finished list (it drops off by itself). A challenge has Close game in Your challenges like any game, and Close challenge on the hub's Play page (its results then say it was closed). A manager sees Close only on the games in their own lists (every game is on the hub's Games page).
- **Challenges on the hub's Play page (gzhub/challenges.py):** a challenge begun on the page and opened on a Kindle (or the other way) starts again there: each keeps its own copy, and the first result sent stands. One finished on a Kindle shows only its results on the page, not the puzzle. People playing as guests without a Kindle can't be asked to one. A challenge's Mahjong counts nothing towards the Mahjong trophies (as on a Kindle); the other games' trophy counts are added when the challenge is finished, not as they happen. The copies in `challenge_plays` are never cleared. Played in Chromium at a phone's and a desktop's width only: not on a real phone.
- **Table games the hub referees (Five Dice, Four in a Row; gzhub/tables.py, gzreader_tablescreen.lua):** a turn limit doesn't apply to them (a late turn can't be skipped). Nothing plays against the computer or on your own. A Kindle without a hub in reach only says so on the card. No second five of a kind bonus in Five Dice. The portal's page of a finished Four in a Row lists what happened but doesn't draw the frame. The Kindle's screen has been run in the emulator only (Paperwhite, Scribe, Kindle 3 with keys; colour painted onto a colour canvas): not on a device, and not on a Nook or a Kindle DX.
- **Category Rush (gzhub/tables_categoryrush.py; the table screen's form and answers):** nobody referees what fits a category: an answer stands unless most of the other players object. The categories are a fixed list of 124, in English (no packs, none of your own, no AI). A round can't be paused, and ends early only when everyone presses Done; its time, categories and rounds can't be changed once round 1 has begun. Someone away at Ready holds the next round up until whoever sits first presses Start anyway. The hub settles a round's clock when a device asks (each asks at its own deadline): with every device asleep, the round ends when the first one comes back. Typing has been run in the emulator only (the keyboard's dialog filled by the tour; Kindle 3 by putting the 5-way on a line): not on a device, and a Kindle 4 types with the 5-way alone. A Kindle that sleeps in the middle of a round hasn't been tried. The page's keeping of what's typed while news comes in has been run in Chromium at a phone's width, not on a real phone.
- **Games with people still to build** (the owner, 2026-12-21: "are there any other games you could make multiplayer?", then "build all of those"; and "Can you also build an uno, monopoly, and monopoly deal. All with themes and ai theme generators. Take your time and make sure it works perfectly"). Each its own PR built on the one before, on Kindles and on the hub's Play page, as a table the hub referees (`hub/gzhub/tables.py`) wherever its rules can live on the hub. In the order promised: **Checkers**; **Crazy Eights**; **Go Fish**; **Rummy**; **Last Card** (the Uno game), **Property Sets** (the Monopoly Deal game) and **Property Lane** (the Monopoly game), under those names, which the owner agreed to ("Those names sound good"), each with built-in themes and an AI theme generator, and with GZreader's own card faces and wording throughout (the real names, artwork and card texts aren't ours to use); **Spelling Hive with people**; a **word search contest**; a **crossword together**; **Mahjong taking turns**. Done from that list: the Sudoku challenge, Five Letters head to head, Five Dice, Four in a Row, Category Rush (asked for separately), Dots and Boxes.
- **Dots and Boxes (gzhub/tables_dotsandboxes.py; the table screen's dots):** one board, five boxes by five, whoever plays (no choosing its size). Nothing plays against the computer. A box's owner is a letter, not a colour of its own on a grey screen. Run in the emulator only (Kindle 3 with keys, Kindle Touch, Paperwhite, Scribe; colour painted onto a colour canvas): not on a device, so how the dotted lines and the last line's white core read on e-ink, and how easy a line is to hit with a finger on a Kindle Touch, aren't seen. With three or four it has been played by the rules' own tests only, not on a screen.
- **Story guide:** merge and split fixes aren't applied; a long book re-reads its text each time the guide opens.
- **Narrated books:** a moved book copied elsewhere has no narration; the move needs space for one more copy of the audio.
- **The hub's Play tab (game board):** the table games against the computer (Mancala, Word Tiles, Mosaic, Battleship) and Hangman and Bingo on your own are Kindle-only. A Bingo room of twelve has been tried as text and in the unit tests only: how its ready line and the hall fit a small screen with twelve in it isn't seen.
- **Colour:** icons outside the quick panel; CD piles and the bay in the Catalog's Bookshelf view; download windows.
- **Remotes, game pads and keyboards over Bluetooth** are switched off on Kindles (ZenOS's setup changes the root filesystem).
- **BookOrbit plan** step 8 (the sync page with BookOrbit): not started.
- README, the landing page and the setup guide's first screen still lean on Grimmory.
- Emulator scenarios that aren't in CI go stale (`live_scroll.lua` fails on main). Run the ones for the part you change.

## Never run against the real thing

Built from the other project's source or documentation and tested against a stand-in server only:

- Music Assistant and ToothSpin (speakers under House).
- PinePods (podcasts).
- BookOrbit: Library Dock upload, the story guide file, Reading Wrapped's numbers, Browse → Magazines, related books on a book's page.
- Voice notes: recording was untested on hardware when first built (#669); check the later voice PRs' descriptions for what the owner has since reported.
- CalDAV event creation (#701): Radicale only.

## Unresolved

- **A crash at Done on a planner (a Scribe Colorsoft, December 2026).** A segmentation fault; the cause was not found. The log lost its last lines (INFO lines are written up to 5 seconds late). The writing was kept. #732 stops calls into a closed PDF, drops waiting timers before buffers are freed, and writes each step of Done to the log at once. If it recurs, the last `drawing: Done…` or `drawing: closing` line says which step: before `closing` is making the pictures; between `closing` and `Done: closed` is freeing buffers or closing the PDF; after `Done: closed` is `Notes.saveWriting` or what follows.
- **Slow downloads on the Scribe Colorsoft after Bluetooth audio** (20–70 KB/s against 1.6 MB/s before). Probably Bluetooth and Wi-Fi sharing 2.4 GHz; not proven.
- **CI's "open a book" CPU budget** sits near its limit on fast runners. Rerun the job.

## Older known issues (check before quoting)

- DX slowness (2–3 MB free); the Nook opens big EPUBs slowly.
- Grimmory ignores Range on downloads; its logout signs out every device of the user.
- A fitted picture book can reopen twice on its first fit (Kindle 4).
- Dead code that could go: `gzreader_homemenu.show`, `gzreader_readmenu`; ZenOS's Controls/Launcher settings.
- Shelves: no "New shelf" on the Kindle.
- An Authors or Series search that finds nothing shows the plain "Nothing here yet."
