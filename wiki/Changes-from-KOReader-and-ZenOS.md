GZreader is built on [KOReader](https://github.com/koreader/koreader) `v2026.07.1` with [ZenOS](https://github.com/xZenLabs/zen-os) `4.4.2` as its look. If you know either of them, here's what's different.

ZenOS 4.4.2 adds first and last name choices to author sorting, book count and progress sorting in the library, and right-to-left page browsing for books that use it. The reader’s top status bar can use bold text. **Settings → Display and light → Color → Vivid colors** is optional on supported screens.

## Compared with KOReader

**Added:** connections to your own servers (books, notes, music, photos, calendars, smart home, recipes), the setup page on your phone, the quick panel, the daily paper, the game board, the device hub, and GZreader's own updates.

**Left out:** most of KOReader's plugins (including its own progress sync, OPDS and news downloader), its updater, the large CJK font and the translations. Everything else in KOReader is still there: **Settings → Privacy and diagnostics → Advanced → KOReader settings** has its whole menu.

**Changed:**

- Old Kindles (2, 3, DX, 4) draw faster and flash at every page turn to stay clean.
- Home and books keep the same rotation.
- On big screens (Scribe, DX) menus and books are sized to look like a 6" Kindle's.
- The sleep screen shows the book's cover while reading and your picture elsewhere.

## Compared with ZenOS

- **The quick panel** replaces ZenOS's touch menu on every device.
- **Keys work everywhere** on keyboard Kindles, and the 5-way on the Kindle 4.
- **Home** has bookshelves, reading stats from your book server, and optional boxes for the daily paper and the game board.
- **Tabs:** Catalog, Notes and Calendar, and Music, Audiobooks, House and Recipes if you want them.
- **Settings** are rearranged, one place for each thing, like on a phone.
- **No OPDS or cloud storage pages** (ZenOS 4.4's patches for them aren't included: GZreader ships neither).
- **The setup guide** is shorter and starts by asking whether to set up with your phone or on the device.
- **Zen mode is always on**, and ZenOS's own updater is replaced by GZreader's.
- **Text sizes stay GZreader's.** ZenOS 4.4's automatic scaling and its setup pages for the interface and reading fonts aren't used, so text is the size it was before 4.4 on every Kindle.
- **Reading Wrapped** (ZenOS 4.4's year in reading) doesn't open by itself after an update or in December. It opens from the reading stats page, and signed in to BookOrbit or Grimmory it counts every device's year, not only this Kindle's. → [Home and bookshelves](Home-and-Bookshelves#reading-stats-on-home)
