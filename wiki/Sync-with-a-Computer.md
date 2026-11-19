For the Kindle 2 and DX (no Wi‑Fi), and any Kindle (or Kobo) that prefers it.

The Kindle 2 and the Kindle DX have no Wi‑Fi. GZreader notices (from the
model) and syncs through a web page on a computer instead, with the Kindle
plugged in over USB: <https://9retirement6irk.github.io/GZreader/sync/>
(Chrome or Edge, on Windows, Mac, Linux or a Chromebook; other browsers can't
write to a USB drive). Any other Kindle can sync this way too: Settings → General → Transfer or reset → Sync through a computer.

1. On the Kindle: Menu (the quick panel) → **Sync** → **Connect to computer (USB drive)**. KOReader turns the
   Kindle's USB drive off while it runs, so GZreader steps aside and waits;
   after you eject the Kindle it starts again by itself. (Or Menu → Exit to
   the Kindle.) On a Kobo, KOReader's own USB mode shares the drive the same
   way, and GZreader comes back after you eject it.
2. Plug the Kindle into the computer (unplug and plug it again if it was
   already plugged in), open the page and choose the Kindle's
   drive (or its `documents/GZreader` folder). Nothing else can be set up
   before a Kindle is chosen.
3. Enter the Kindle's **PIN**. The first time, you choose one (8 characters
   at least: digits, letters or a few words): the sign-ins
   (Grimmory, Memos, Plex, Immich, calendars) are kept on the Kindle, encrypted with
   it, so any computer can sync the Kindle with just the PIN. (Or "Don't keep
   sign-ins on the Kindle": they last until the tab is closed.)
4. Three tabs:
   - **Connections**: Grimmory (password or single sign-on), Notes (a Memos
     access token), calendars, Immich (an API key and an album), Plex.
   - **Content**: what to bring, browsed as in the Kindle's Catalog tab:
     Books and Audiobooks (Recently added, A–Z, Libraries, Shelves, Authors,
     Series, search) and Music (Plex albums A–Z, playlists, search). With
     audiobooks from Plex on the Kindle (Settings → Accounts and services → Music →
     Audiobooks), Audiobooks lists that Plex library (Recently added, A–Z,
     Authors, search); *Audiobooks from…* switches between Grimmory and the
     server's libraries on the page. Each is
     marked when it's on the Kindle or in its queue already; "Coming with the
     next sync" lists the Kindle's queue and what was chosen here.
   - **Sync**: how much room is left on the Kindle and what takes it (books,
     audiobooks, music, the library copy, notes' pictures), how much the next
     sync brings, and **Sync**.
5. Eject the Kindle and unplug it; GZreader starts again (or start it) and
   takes in what was brought ("Synced with your computer"). Books and
   audiobooks open at their place on Grimmory the first time, and Home's
   Grimmory reading stats show Grimmory's numbers as of the sync.

Immich: **Connections → Immich (Photos)** takes your Immich address (or an
album's address) and an API key, then the album, how many pictures the
Kindle keeps (10, 20 or 50) and whether one is the Home wallpaper. Each sync
brings new pictures from the album (about half of them swapped each time),
made on the computer to fit the Kindle's screen in grey; the Content tab's
**Sleep screen pictures** then also offers *the book's cover while reading, a
picture from Immich elsewhere* and *a picture from Immich, always*. The API
key stays in the page's locked sign-ins (`keys.json`), not in GZreader.
Immich has to be told to answer the page: see
[Immich from the sync page](Home-and-Bookshelves#immich-from-the-sync-page).
*Disconnect* there takes the pictures off the Kindle at the next sync.

Sleep screen pictures: the Content tab's **Sleep screen pictures** adds your
own (made to fit the Kindle's screen, in grey, or in colour for a colour Kindle) to the drive's `screensavers`
folder with the sync, takes off ones that are there, and chooses when they
show: the book's cover while reading and a picture from Home and menus, or a
picture always. Any picture the browser can open works, and iPhone photos
(HEIC/HEIF) too in every browser: the page converts them itself, in the
browser (the photo isn't sent anywhere), with
[libheif](https://github.com/strukturag/libheif) (LGPL 3.0), which it loads
only when you add one (about 2 MB, once).

GZreader sends no usage statistics. If an older GZreader (up to 1.28.1) left
some in `.gzsync/usage/`, the page deletes them without sending them.

## Sending diagnostics to the developer

A Kindle without Wi‑Fi sends its diagnostic log through the page, the same
report a Wi‑Fi Kindle sends with **Send to the developer**:

- **On the Kindle:** Diagnostics (quick panel) → **Send to the developer (at
  the next sync)**, or Settings → Privacy and diagnostics → Send diagnostic log to the
  developer. A box asks what you were doing and what went wrong; the log and
  what you typed are saved in `.gzsync/reports/` (the newest three). At your
  next sync the page sends them and deletes them; if it can't reach the
  developer, they wait for the next sync.
- **On the page:** the Sync tab's **Diagnostics** box. Type what happened and
  press **Send to the developer**: the page sends the Kindle's log with it
  (and any reports the Kindle saved). With diagnostic logging on, pressing
  **Sync** in the Kindle's quick panel exports a fresh, complete log first
  (`.gzsync/reports/latest.txt`), and the page sends that one; otherwise it
  reads `GZreader/app/gzreader.log` and the tail of `crash.log` from the drive.
  Use this when the Kindle can't get as far as its menus.

Passwords and tokens are never in the log; it can name books and files.
Reports go to the developer's report feed, like a Wi‑Fi Kindle's, tagged
`sync-page` ([Privacy and diagnostics](Privacy-and-Diagnostics#diagnostic-log)).
The page sends them only to that feed's server, whatever the Kindle's
outbox says.

What the page sends to Grimmory for the Kindle is limited the same way:
only GZreader's reading updates (`POST`, `PUT` or `DELETE` to Grimmory's
`/api/v1/…`). Anything else found in `.gzsync/outbox.json` (which anyone
with the Kindle's drive could edit) is left out and the page says so; your
sign-in never goes anywhere but your Grimmory.

**Test mode**: <https://9retirement6irk.github.io/GZreader/sync/?test> works
with a pretend Kindle kept in the browser, to try the page (and your
connections) without a Kindle.

The PIN: the sign-ins file (`.gzsync/keys.json`) is encrypted with AES-256-GCM
under a key made from the PIN (PBKDF2-SHA-256, 600 000 rounds). Grimmory's
password is never kept, only its sign-in token. Someone who copies the file
off the Kindle can try PINs on their own computer, as many as they like: every
4-digit PIN in seconds on a graphics card. So a new PIN needs 8 characters at
least, and a few words are better still. A Kindle locked with a shorter PIN
before still unlocks with it (Start over to choose a longer one). GZreader on the
Kindle never reads the file. Forgot the PIN: "Start over" deletes the file;
connect again.

Updates: when a newer GZreader is out, the page offers it ("Update GZreader
on the Kindle to …", on by default) and brings it with the sync; GZreader
installs it as it starts, restarts, then takes in the rest. The page fetches
the update from the repository's `updates` branch, which the release workflow
fills (GitHub's release downloads can't be read by a web page). If it isn't
there yet, download `gzreader-update.zip` from the latest release and add it
with **Use a downloaded update file…**. The page checks the file is a GZreader
update, and its size and SHA-256 when it fetched it itself.

What a sync does:

| | Kindle → computer | Computer → Kindle |
| --- | --- | --- |
| Grimmory | Reading positions (with their exact place for the web reader), reading time, ratings, bookmarks, highlights and notes made, changed or deleted, books put on or taken off your shelves | A copy of your library for the Grimmory tab: every book and audiobook, libraries, shelves (which are yours, and the books on them: the book menu's [Add to shelf](Grimmory-Library#putting-a-book-on-a-shelf)), Continue reading, Recently added, small covers, book descriptions, where you are in the books on the Kindle elsewhere, and their bookmarks, highlights and notes |
| Downloads | The **sync queue**: in the Catalog tab, Download (or an audiobook's Add to sync queue) puts a book there | The books and audiobooks in the queue or chosen on the page, and new books on the auto-download shelf (up to 20 a sync) |
| GZreader | Its version | A newer GZreader, installed at the next start |
| Notes | Notes written, edited, ticked or pinned on the Kindle | Your notes (the synced tags, as many as Settings → Notes keeps) and their pictures |
| Calendars | | Calendar links, CalDAV calendars and `.ics` files, as the Calendar tab's events |
| Music | | The Plex albums and playlists chosen on the page, and Plex audiobooks (Kindles with a speaker, headphone jack or Bluetooth) |
| Daily paper | The feeds you ticked (when the [daily paper](Daily-Paper#without-wifi) is on) | Those feeds, and whole stories' pages, from the sites that let a web page read them; the Kindle makes the paper from them |

What's already on the Kindle is never brought again: the page shows it as **On the Kindle**, and a pick that reached the Kindle another way (a sync from another computer, a download over Wi‑Fi) comes off the page's list, so it doesn't come back after you delete it from the Kindle.

The small covers the page brings are grey for a grey Kindle (smaller files)
and in colour for a colour one (Colorsoft, Scribe Colorsoft, with KOReader's
colour rendering on). Covers already on the Kindle stay as they are until the
book's cover changes.

The Catalog tab works from the copy: browse, search, Libraries, Shelves,
Authors and Series, a book's page with its description. Download puts the
book in the sync queue (a book's page says "Add to sync queue"; selecting a
queued book offers to take it off; Settings → General → Transfer or reset → Sync through a
computer → Sync queue lists them). The quick panel's **Sync** tile shows the
steps, what's waiting to be sent and the queue, with **Exit GZreader now**.

Bookmarks, highlights and notes sync as with Wi-Fi, a sync later: what you
add, change or delete on the Kindle is kept in a journal
(`.gzsync/journal.jsonl`, in order) that the page sends to Grimmory; something
made on the Kindle gets a temporary id until then, and Grimmory's own after
the next start. The page brings each downloaded book's bookmarks, highlights
and notes, which GZreader compares and merges when the book opens (a
highlight or note changed in both places since the last sync is left as it is
in each, as with Wi-Fi). Notes include the ones in the Notes tab of
Grimmory's web reader ([Grimmory Sync](Grimmory-Sync#highlight-and-note-sync)):
a note typed on the Kindle shows there after the sync, and one written there
comes to the Kindle with the next sync (merged when the book opens).

Covers: Grimmory doesn't let other web pages read its covers (only show
them), so the page takes an EPUB's cover from the book itself and an
audiobook's from its audio cover; PDFs and comics have no cover in the copy.

Big pictures in EPUBs (*Big pictures in EPUBs made the Kindle's size*, on
by default): before a book is copied, each JPEG or PNG in it over 64 KB is
made at most the Kindle's screen size (grey, or in colour on a colour Kindle),
in its own format and under its own name, if that makes it smaller. Nothing else in the book changes
(text, pages, reading positions and highlights stay as they are), Grimmory
keeps the original, and the page's log says how much smaller each book got.
Picture-heavy books (scans, comics as EPUB, photo books) open much faster on
a Kindle 3 or DX, which otherwise decode and scale every picture each time
they lay the book out.

Daily paper: many news sites don't let a web page read their feeds. The
page names each one it couldn't read, and the paper comes from the others.

Calendars: many calendar servers (Google, Proton) don't let a web page read
their links, and most CalDAV servers don't either. The page says so; then
save the calendar as an `.ics` file and add the file instead (the page
remembers it and reads it again at each sync: keep it up to date where it is).

How it works: GZreader writes `documents/GZreader/.gzsync/outbox.json`
whenever it saves its settings (the requests to send to Grimmory, ready-made,
the queue, what's on the Kindle, the notes written here). The page writes the
library copy (`library.json`, `covers/`, `details/`, and `marks/`: each
book's bookmarks and highlights in a file of its own), the books and audio
under `in/`, and `inbox.json` last; at the next start GZreader takes them in,
moves the books into the GZreader folder, prepares M4B/M4A audio (as for a
download) and deletes the inbox. The page prepares M4B/M4A audiobooks and
music itself, on the computer (the same pieces GZreader would make), so the
Kindle has nothing to convert; only if that fails does the file go to the
Kindle as it is, for GZreader to prepare. The download waits in the
browser's own storage meanwhile, so leave some room on the computer (as much
as the biggest audiobook). Syncing twice before starting GZreader adds
to the same inbox. On the Kindle, the library copy is read into memory only
while it's used (browsing the Grimmory tab, a book's sync) and let go a minute
after, and as soon as a book starts to open, so a DX keeps that memory for
the book. Nothing is sent anywhere but your own servers (and
plex.tv for the Plex sign-in). The page is plain HTML and JavaScript in
`docs/sync/` and can be hosted anywhere on HTTPS.
