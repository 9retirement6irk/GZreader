<p align="center">
  <img src="docs/gzreader-logo.svg" alt="GZreader logo" width="120">
</p>

<h1 align="center">GZreader</h1>

<p align="center">
  <b>Your self-hosted library on a Kindle.</b><br>
  An e-reader for the services you run yourself: books from
  <a href="https://grimmory.org">Grimmory</a> or <a href="https://github.com/bookorbit/bookorbit">BookOrbit</a>, notes from Memos, music from Plex, photos from Immich,
  your calendars, Home Assistant and Mealie, plus a daily paper and a game board. On Kindles from the Kindle 2 to the Scribe, on Kobos, and on
  the first Nooks. Every connection is optional.
</p>

<p align="center">
  <a href="https://github.com/9retirement6irk/GZreader/releases/latest"><b>Download the latest release</b></a> ·
  <a href="https://github.com/9retirement6irk/GZreader/wiki"><b>Wiki</b></a> ·
  <a href="https://github.com/9retirement6irk/GZreader/wiki/Installing">Install</a> ·
  <a href="plugins/gzreader.koplugin/gzreader_changelog.lua">Changelog</a>
</p>

---

GZreader is [KOReader](https://github.com/koreader/koreader) trimmed down to
reading, with the [ZenOS](https://github.com/xZenLabs/zen-os) interface and
built-in connections to the servers a self-hoster already runs. The name is
where it started (**G**rimmory + **Z**enOS + KO**reader**); it has grown past
books since:

| Your server | What the e-reader does with it |
|---|---|
| [Grimmory](https://grimmory.org) or [BookOrbit](https://github.com/bookorbit/bookorbit) (your book server: either one) | browse and download your books and audiobooks; keep your place, bookmarks, highlights, notes and ratings in sync; request books (BookOrbit) |
| [Memos](https://usememos.com) | sticky notes, a rich text editor, drawings, a journal |
| [Plex](https://www.plex.tv) | music, and audiobooks from a Plex library |
| [PinePods](https://www.pinepods.online) | podcasts and your listening queue on supported Kindles |
| [Immich](https://immich.app) | your photos as the sleep screen and wallpaper, and in notes |
| CalDAV and calendar links (Nextcloud, Radicale, Baïkal, any `.ics` link) | your calendars |
| [Home Assistant](https://www.home-assistant.io) | lights, switches and the weather on the House tab |
| [Mealie](https://mealie.io) | your recipes on the Recipes tab |
| A [GZreader hub](https://github.com/9retirement6irk/GZreader/wiki/Device-Hub) of your own | each person’s sign-ins and settings, a daily paper, shared AI and games with friends |

None of them is required. Without any server it's still a reader you can send
books to from your browser; each one you connect adds its part.

It runs on Kindles with a keyboard, a 5-way, a touchscreen or a pen, from the
Kindle 2 to the Kindle Scribe, and as test builds on Kobos, the Nook 1st Edition
and the Nook Simple Touch: which ones have been tried is in
[device compatibility](https://github.com/9retirement6irk/GZreader/wiki/Device-Compatibility).

<table>
<tr><td align="center" width="25%"><img src="docs/screenshots/colour/home.png" alt="Home: the book you're reading and your shelf" width="200"><br><sub>Home</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/catalog-books.png" alt="The Catalog's Books page, laid out like a bookshop" width="200"><br><sub>Catalog: books</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/catalog-audiobooks.png" alt="The Catalog's Audiobooks page: Continue listening, Recently added" width="200"><br><sub>Catalog: audiobooks</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/catalog-music.png" alt="The Catalog's Music page: Plex albums as CD cases" width="200"><br><sub>Catalog: music</sub></td></tr>
<tr><td align="center" width="25%"><img src="docs/screenshots/colour/downloads-shelf.png" alt="Downloads on shelves: books, the audiobook walkman and the CD player" width="200"><br><sub>Downloads on shelves</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/cd-player.png" alt="Music playing: the album as a disc, big keys, the progress strip" width="200"><br><sub>Music from Plex</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/audiobook-player.png" alt="The audiobook player: the cover on a cassette, chapters, a sleep timer" width="200"><br><sub>Audiobooks</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/notes-board.png" alt="Notes from Memos" width="200"><br><sub>Notes from Memos</sub></td></tr>
<tr><td align="center" width="25%"><img src="docs/screenshots/colour/bookshelf-theme.png" alt="The Bookshelf theme screen: plank, ornaments and a preview of your shelf" width="200"><br><sub>Bookshelf theme and ornaments</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/drawing.png" alt="Drawing in a note: pen, eraser, undo, paper, pages" width="200"><br><sub>Drawing notes</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/library.png" alt="The Library: your downloads and the server's books in one list, with an A–Z strip" width="200"><br><sub>The Library</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/house.png" alt="The House tab: Home Assistant rooms, lights and a thermostat" width="200"><br><sub>House: Home Assistant</sub></td></tr>
<tr><td align="center" width="25%"><img src="docs/screenshots/colour/games.png" alt="The Words tab of the game board, with puzzle tiles and progress" width="200"><br><sub>Game board</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/word-tiles.png" alt="Word Tiles: a crossword game with letter tiles, against the computer" width="200"><br><sub>Word Tiles</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/paper.png" alt="The daily paper: the day's stories from your feeds" width="200"><br><sub>Daily paper</sub></td><td align="center" width="25%"><img src="docs/screenshots/colour/board.png" alt="Home as a widget board: the book you are reading, your streak, the daily paper, notes" width="200"><br><sub>Home as a widget board</sub></td></tr>
</table>

<sub>Captured in the GZreader emulator with a demo library. Colours look stronger here than on colour e-ink. Monochrome Kindles show shades of grey.</sub>

[More screenshots](docs/screenshots/)

## What it does

- 📖 **Reading:** EPUB, PDF, MOBI, AZW3, FB2, CBZ and more. Your place, bookmarks, highlights, notes and ratings sync both ways with Grimmory or BookOrbit, so you can carry on in its web reader or on another device.
- 📚 **The Catalog:** your books, audiobooks, magazines and Plex music, laid out like a shop. Pick something and it downloads in the background. With BookOrbit, ask for books it doesn't have yet.
- 🗄️ **Bookshelves:** books stand on shelves, spines out, with ornaments on the free ends; audiobooks are a cassette walkman, music a CD player, magazines lie on their side.
- 📊 **Reading stats** from your book server, across every device, and with BookOrbit your **friends' reading** too.
- ✨ **AI while reading** *(your own key or the hub’s AI)*: explain a passage, a dictionary that reads the sentence, and flashcards with a quiz.
- 📝 **Notes:** your Memos notes as sticky notes, a rich text editor, checklists and a journal. **Drawing** with a finger or the Scribe's pen, handwriting to text, and an AI pen pal that writes back. On supported devices you can record while you draw.
- 🔒 **[Lock screen](https://github.com/9retirement6irk/GZreader/wiki/Settings#lock-screen)** lets you protect all of GZreader or just Notes with a six-digit passcode.
- 📰 **Daily paper** from your Kindle or hub. Pick your feeds and sections, add AI summaries if you want them and read offline.
- 🎲 **[Game board](https://github.com/9retirement6irk/GZreader/wiki/Game-Board)**. Choose Words, Puzzles, Tables or Cards. Solve a crossword together, race through a word search or play Tripoly. Play offline against the computer in supported games, or invite friends to join from a Kindle or browser.
- 📅 **Calendars:** calendar links and CalDAV, in agenda, day, week and month, and on the sleep screen.
- 🏠 **House:** your Home Assistant rooms, lights, locks and speakers. 🍳 **Recipes:** your Mealie recipe box.
- 🎵 **Music and audiobooks** *(Kindles with audio or Bluetooth)*: Plex music in a CD player, audiobooks in a walkman with your place kept, and **read aloud** in the Kindle's own voice.
- 🌐 **Set up from your phone:** scan one QR code to connect everything and send books. Or copy a set-up device's connections, settings and games to another.
- 🗂️ **Device hub**. Share settings across your own readers, manage household Wi-Fi and preview the daily paper. Each person has their own profile.
- 🔌 **No Wi‑Fi?** The Kindle 2 and DX sync through a [web page](https://9retirement6irk.github.io/GZreader/sync/) on your computer.
- ⚡ **The quick panel** for everything, with your own tiles; Wi‑Fi only when needed; updates by themselves.

All the details are in **[the wiki](https://github.com/9retirement6irk/GZreader/wiki)**:
[feature overview](https://github.com/9retirement6irk/GZreader/wiki/Feature-Overview),
[device compatibility](https://github.com/9retirement6irk/GZreader/wiki/Device-Compatibility),
[what's changed from KOReader and ZenOS](https://github.com/9retirement6irk/GZreader/wiki/Changes-from-KOReader-and-ZenOS).

## Install

1. **Jailbreak** the Kindle (and install **KUAL** on the Kindle 2, 3, DX, 4 and Touch):
   [Jailbreaking and rooting](https://github.com/9retirement6irk/GZreader/wiki/Jailbreaking-and-Rooting),
   or [kindlemodding.org's Jailbreak Wizard](https://kindlemodding.org/jailbreak-wizard.html).
2. **Download** the package for your Kindle from the
   [latest release](https://github.com/9retirement6irk/GZreader/releases/latest):

   | Kindle | Package |
   | --- | --- |
   | Kindle 2, Keyboard (3), DX | `gzreader-kindle-legacy-<version>.zip` |
   | Kindle 4, Kindle Touch, Paperwhite 1 *(untested)* | `gzreader-kindle-<version>.zip` |
   | Any Kindle on firmware 5.16.3 or newer: Paperwhite 3, Scribe, Scribe Colorsoft, *untested:* Paperwhite 4, 5, 6, Kindle 2019, 2022, 2024, Oasis 3, Colorsoft | `gzreader-kindlehf-<version>.zip` |
   | Paperwhite 2 and newer on firmware 5.16.2.1.1 or older: Paperwhite 3, *untested:* Paperwhite 2, 4, 5, Voyage, Oasis 1–3, Kindle 2014, 2016, 2019, 2022 | `gzreader-kindlepw2-<version>.zip` |

   The firmware version is in the Kindle's Settings → Device Info.

   **Kobos** (test build): `gzreader-kobo-<version>.zip`, for every Kobo KOReader runs on.
   No jailbreak: install [NickelMenu](https://pgaskin.net/NickelMenu/) or KFMon, unzip the package
   onto the Kobo's drive, eject, and start **GZreader** from NickelMenu (or the GZreader book with KFMon):
   [Kobo](https://github.com/9retirement6irk/GZreader/wiki/Install-Kobo) in the wiki.

   **Rooted Nooks** (test builds) use separate packages and install steps for the [1st Edition](https://github.com/9retirement6irk/GZreader/wiki/Install-Nook-1st-Edition) and [Simple Touch](https://github.com/9retirement6irk/GZreader/wiki/Install-Nook-Simple-Touch).

3. **Unzip** it and copy its folders to the top of the Kindle's USB drive, merging
   with what's there (your books stay). Eject.
4. **Start** it: KUAL → **GZreader → Start GZreader**, or on a Paperwhite or
   newer the **GZreader** item on the Kindle's home screen. The setup
   guide shows a QR code for your phone, and an address and PIN for any browser.

Updates come by themselves (Settings → General → Software update). Step-by-step help
for each package, uninstalling, Kobos and the Nooks: [Installing](https://github.com/9retirement6irk/GZreader/wiki/Installing) in the wiki.

## Privacy

Sign-ins stay on the reader unless you choose to copy or sync them. The [device hub](https://github.com/9retirement6irk/GZreader/wiki/Device-Hub) stores synced sign-ins and personal feeds in a sealed vault. When you request a hub-made paper, the hub receives the feed addresses it needs to fetch.
GZreader sends no usage statistics. It can send debug reports (errors,
freezes, crashes; their log lines can name a book) to help fix problems,
only if you choose: the setup guide or Settings → Privacy and diagnostics →
Send debug reports automatically ([what's sent](https://github.com/9retirement6irk/GZreader/wiki/Privacy-and-Diagnostics#debug-reports)).

## More

- [The wiki](https://github.com/9retirement6irk/GZreader/wiki) ([edit it in `wiki/`](wiki/)) · [Changelog](plugins/gzreader.koplugin/gzreader_changelog.lua)
- [Developing GZreader](DEVELOPING.md): building, tests, releases, keeping up with KOReader and ZenOS

## Credits and license

Built on **[KOReader](https://github.com/koreader/koreader)** (AGPL-3.0) and
**[ZenOS](https://github.com/xZenLabs/zen-os)**, connecting to
**[Grimmory](https://grimmory.org)** and **[BookOrbit](https://github.com/bookorbit/bookorbit)**. Dictionary (a download of its own): [Open English WordNet](https://en-word.net); Word Tiles' words: ENABLE (public domain)
(CC BY 4.0). All emojis designed by [OpenMoji](https://openmoji.org/) – the
open-source emoji and icon project. License: [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
GZreader is free software under the
[GNU Affero General Public License v3](COPYING); KOReader's README is
[README.koreader.md](README.koreader.md).
