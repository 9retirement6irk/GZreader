# GZreader now

*What GZreader is and how it's laid out, checked 2026-11-20 at version 1.35.0. The wiki (`wiki/`) is kept current with every PR and the code on `main` is the final word: when either disagrees with this page, they win. Newer features are in the changelog and the wiki's Feature overview.*

**Before stating how GZreader works, check it.** The repo's `wiki/` folder is the user documentation and is kept current with every PR; the code on `main` is the final word. Everything else in this project is history: this guide's tables and Device facts, and the per-PR and release notes (`claude/pr*-status.md`, `claude/release-*-status.md`, …). They describe things as they were when written, so menu paths, folder names and version numbers in them are often out of date. When the wiki or the code disagrees with a note, the wiki or the code wins.

- **What it is:** KOReader (`v2026.07.1`) trimmed to reading, with ZenOS (`4.3.2`) as its interface and GZreader's own plugin (`gzreader.koplugin`). The plugin connects it to the owner's self-hosted services:
  - Grimmory: books, audiobooks, sync;
  - Memos: notes, drawings, journal (the owner's fork is github.com/9retirement6irk/memos);
  - Plex: music, audiobooks;
  - CalDAV and calendar links;
  - Immich: photos;
  - Home Assistant: the House tab.
  
  Upstream versions are in `tools/gzreader/UPSTREAM`; GZreader's own version is in `GZREADER_VERSION` (1.35.0 on main).
- **Devices** (wiki: Device-Compatibility), by package:
  - `kindle-legacy`: Kindle 2, Keyboard (3), DX and DX Graphite. The Kindle 2 and DX have no Wi‑Fi; they sync through the sync page over USB.
  - `kindle`: Kindle 4 and Touch.
  - `kindlepw2`: Paperwhite 2 and newer on firmware ≤ 5.16.2.
  - `kindlehf`: any Kindle on firmware 5.16.3+, including the Scribe and Colorsoft.
  - Test builds: Kobos (`kobo`, since 1.34; emulator only so far), the Nook 1st Edition and the Nook Simple Touch.
  
  The owner has tested on hardware: Kindle 3, DX, 4, Touch, Paperwhite 3, Scribe (firmware 5.20.2) and Nook 1st Edition. The owner also has a **Kindle Scribe Colorsoft**, used for the colour work (2026-11-20). Every PR is checked in the emulator: qemu running the real KOReader binaries for each model. CI runs k3, k4, dx, dxg, kt, pw3, nook, nst and Kobo models; a `scribe` model exists for tours.
- **Where it lives on the device (since 1.35, #310):** its own `GZreader/` folder at the top of the drive, **beside** KOReader, never in its place.
  - `GZreader/app`: the program, settings, `gzreader.log`, `crash.log` and `plugins/`.
  - `GZreader/books`: KOReader's home folder; each book has its `.sdr` folder.
  - `GZreader/music`, `GZreader/audiobooks`, `GZreader/notes`.
  - Sign-ins are kept on the device's own disk (`gzreader_secrets.lua`).
  - A stock KOReader keeps `koreader/` and its own launcher, so both can be installed. GZreader does **not** see `koreader/plugins` or `koreader/settings`.
  - Nook: the same folder on the card, but the program, settings and logs are in `/data/gzreader`.
  - `gzreader_places.lua` says where each thing is.
  
  Launchers:
  - the KUAL entry **GZreader** (`extensions/gzreader`);
  - the Kindle 2/3/DX launchpad (Shift G G);
  - a home-screen item on touch Kindles (`documents/GZreader.sh`);
  - NickelMenu or KFMon on Kobos;
  - an app icon on the Nook 1st Edition.
- **Plugins:**
  - The package keeps only `gzreader`, `zenos`, `coverbrowser`, `statistics` and `autosuspend`.
  - Left out: KOReader's other bundled plugins (progress sync, OPDS, news, SSH, terminal…), its OTA updater, the CJK font and the UI translations.
  - KOReader's plugin loader is unchanged, so a third-party `.koplugin` copied into `GZreader/app/plugins/` loads.
  - GZreader's updater leaves such a plugin alone; it only replaces the plugin folders it ships.
  - Its menu entries are another matter. Plugin management is hidden, and GZreader's quick panel replaces KOReader's top menu, so they're only reachable through KOReader's menu: Settings → Privacy and diagnostics → Advanced → KOReader settings, or a bottom swipe in a book. Which entries actually show there is untested (2026-11-20).
- **Settings** (wiki: Settings) has nine rows:
  1. Wi‑Fi.
  2. General: About, Software update, Storage, Battery, Time and date, Language, Transfer, Setup Guide, Performance.
  3. Display and light.
  4. Sleep and wallpaper.
  5. Audio.
  6. Home and tabs: Home, Status bar, Tab bar, Quick panel, Downloads tab.
  7. Reader.
  8. Accounts and services, one row per service: Books (Grimmory), Audiobooks, Music (Plex), Notes (Memos), Calendar, Photos (Immich), House (Home Assistant).
  9. Privacy and diagnostics: logging, debug reports, Report a problem; Advanced → KOReader settings.
  
  Paths in older notes such as "Settings → General → Advanced", "Settings → Downloads", "Settings → Connections" or "Settings → Interface" come from before this layout (1.32.x, #266).
- **Tabs and features** (wiki: Feature-Overview):
  - **Tabs:** Home (bookshelves, Grimmory stats), Downloads, Catalog (Books, Audiobooks and Music pages), Notes (sticky notes, the rich-text editor, drawing with pressure and the pen, the journal), Calendar, Music, Audiobooks, House.
  - **Also:**
    - the Daily paper (from RSS);
    - read aloud;
    - Bluetooth audio (Scribe and newer);
    - the quick panel on every device (Menu, or a swipe down);
    - the setup page (QR code: connections, sending books);
    - the sync page (`docs/sync/`) for Kindles without Wi‑Fi;
    - Wi‑Fi On / Off / Auto;
    - updates from GitHub releases, with **test builds** (the `beta` label);
    - debug reports only when the user chooses them (no usage statistics since 1.28.3).
- **Releases:** the owner tags them. **v1.35.0** (2026-11-19) is the latest. Main's version commit came after the tag (b468b86a, 2026-11-20), so test builds are named `1.35.0-beta.<commit>`. When a release is tagged, check that main's `GZREADER_VERSION` matches.
- **Emoji:** #335 (open) adds OpenMoji's fonts: black emoji on every device, colour on colour screens. Before it, emoji show as boxes.
- **Colour:** colour Kindles (Colorsoft, Scribe Colorsoft) get colour where it means something (the rule is under Rules for every change). The colour PRs #321–#330 are open and not in a release yet.
- **No migrations:** the owner is the only user, so don't add steps that convert what older builds left (rule below). #332 removes the old ones.
