# Asked for and not finished

As of 2026-12-16. Take a line out in the PR that finishes it; add one when you leave something undone. For work in progress, look at the open pull requests instead.

## By area

- **Library:** ticking single books across pages; a read tick on the cover; a count in the title; read / unread filter; the format and on-Kindle filters inside a Browse list; keys for the A–Z strip on Kindles without touch.
- **Widget board:** swipes or page keys between pages; covers beside the Also reading rows; calendar dots in each calendar's colour; sub-parts of a card reachable with keys; wiki screenshots.
- **Players:** the wheel is two tap zones; no "end of chapter" sleep timer; no streaming of podcasts; no subscribing or queue changes on the Kindle; Music Assistant is one speaker at a time.
- **Stickers:** the Stickers window draws every sticker of a pack when its tab opens; a pack of several hundred will be slow. Not measured.
- **Journal:** the Kindle's settings don't edit causes (read-only from the Memos fork).
- **Story guide:** merge and split fixes aren't applied; a long book re-reads its text each time the guide opens.
- **Narrated books:** a moved book copied elsewhere has no narration; the move needs space for one more copy of the audio.
- **Colour:** icons outside the quick panel; CD piles and the bay in the Catalog's Bookshelf view; download windows.
- **Remotes, game pads and keyboards over Bluetooth** are switched off on Kindles (ZenOS's setup changes the root filesystem).
- **Drawings from Memos' own tools (scene format versions 2 and 3):** a shape, line or text turned about its middle (`angle`) is drawn upright; your ink is always drawn over Memos' shapes and sticky notes, whatever their order in the drawing; a dark paper is shown light; a see-through shape's outline and words are drawn at full strength; words are set in the Kindle's own font, so their lines can break elsewhere than in Memos; shapes, sticky notes and their words can't be made, moved or changed on the Kindle, and a Memos highlighter isn't a tool to draw with there; zoomed in, a page with a fill, a highlight or lined paper is drawn whole again after each rub-out (as a page with a picture is).
- **BookOrbit plan** step 8 (the sync page with BookOrbit): not started.
- README, the landing page and the setup guide's first screen still lean on Grimmory.
- Emulator scenarios that aren't in CI go stale (`live_scroll.lua` fails on main). Run the ones for the part you change.

## Never run against the real thing

Built from the other project's source or documentation and tested against a stand-in server only:

- Music Assistant and ToothSpin (speakers under House).
- PinePods (podcasts).
- BookOrbit: Library Dock upload, the story guide file, Reading Wrapped's numbers, Browse → Magazines, related books on a book's page.
- Memos' drawing engine 26.12.x (scene format versions 2 and 3): the npm releases in a browser on a computer (`tests/memos_engine.py`) and drawings made with them in the emulator; never a Memos server that has it, nor a Kindle.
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
