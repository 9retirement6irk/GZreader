## Before you start

1. **Jailbreak your Kindle or root your Nook**: [Jailbreaking and rooting](Jailbreaking-and-Rooting). A Kobo needs neither.
2. On a Kindle, turn on **airplane mode** first, so it doesn't update itself.
3. **Pick your package** from the [latest release](https://github.com/9retirement6irk/GZreader/releases/latest):

| Device | Firmware | Package | Steps |
| --- | --- | --- | --- |
| Kindle 2, Keyboard (3), DX, DX Graphite | any | `gzreader-kindle-legacy-<version>.zip` | [Kindle 2, 3, DX](Install-Kindle-Legacy) |
| Kindle 4, Kindle Touch, Paperwhite 1 (untested) | any | `gzreader-kindle-<version>.zip` | [Kindle 4 and Touch](Install-Kindle) |
| Paperwhite 2 and newer touch Kindles | 5.16.2.1.1 or older | `gzreader-kindlepw2-<version>.zip` | [Touch Kindles, firmware ≤ 5.16.2.1.1](Install-Kindle-PW2) |
| Any Kindle | 5.16.3 or newer | `gzreader-kindlehf-<version>.zip` | [Touch Kindles, firmware 5.16.3+](Install-Kindle-HF) |
| Kobo *(test build)* | any | `gzreader-kobo-<version>.zip` | [Kobo](Install-Kobo) |
| Nook 1st Edition *(test build)* | 1.x, rooted | `gzreader-nook-1st-edition-<version>.zip` | [Nook 1st Edition](Install-Nook-1st-Edition) |
| Nook Simple Touch *(test build)* | 1.2.x, rooted | `gzreader-nook-<version>.zip` | [Nook Simple Touch](Install-Nook-Simple-Touch) |

Your Kindle's firmware version is in **Settings → Device Options → Device Info**. You'll need a USB cable and about 100 MB free.

## The first start

A setup guide asks how you'd like to set up:

- **With my phone**: a QR code appears at the end. Scan it, and connect your servers and send books from your phone's browser.
- **On this device**: tick the services you use, then sign in to each one.
- **Skip for now**: you can connect everything later in Settings → Accounts and services.

The guide's **Tabs** page shows every tab as a tile with its icon (Home, Downloads, Catalog, Notes, Calendar, House, Recipes, Music and more): tap the ones you want along the bottom, seven at most.

The guide's **On Home** page has three ticks: the **daily paper** and the **game board** (both ticked the first time; untick what you don't want) and **Home as a widget board**, your day as cards in place of the bookshelves (not ticked unless you tick it). Each can be changed later.

You can open the phone page any time from the quick panel → **Send books**. More: [Setup page and connections](Setup-Page-and-Connections).

A Kindle 2 or DX has no Wi‑Fi, so it's set up from a computer: [Sync with a computer](Sync-with-a-Computer).

## Where your things are

Everything is in one **GZreader** folder on the device's drive:

| Folder | What's in it |
| --- | --- |
| `GZreader/books` | your books (each with its `.sdr` folder: your place, highlights, settings for that book), and the walkman's and CD player's `Audiobooks` and `Music` shelves |
| `GZreader/audiobooks` | your audiobooks |
| `GZreader/music` | your music |
| `GZreader/podcasts` | podcast episodes kept on the device |
| `GZreader/notes` | notes kept on the device |
| `GZreader/app` | GZreader itself, its settings and logs |
| `GZreader/.gzsync` | the sync page's files (hidden) |

**GZreader started from outside the drive** (an installer that keeps the program in `/var/local/gzreader`, used on newer Kindles such as the Scribe Colorsoft): there is no `GZreader/app`, and everything else is in the folders above. Until 2026-12 such a Kindle kept the books straight in `GZreader/` with hidden `.audiobooks`, `.music` and `.podcasts` folders; the first start of a newer GZreader moves them into `books`, `audiobooks`, `music` and `podcasts` once (your places, highlights and reading history kept), and moves the notes from the program's folder into `GZreader/notes`. A book already in both places is left in both and named in `crash.log` ("GZreader folder: left as it is").

Passwords and sign-ins are kept where a computer plugged into the device can't read them. If you also have KOReader, it stays as it is.

Coming from a version before 1.35? Update to 1.35 first and start it once, or install fresh.

## If something goes wrong

- **GZreader isn't in KUAL:** make sure the folder is `extensions/gzreader`, not inside another folder.
- **It flashes and goes back to the Kindle's home screen:** it's probably the package for another Kindle or firmware. `GZreader/app/crash.log` says why.
- **The phone page doesn't open:** the phone and the Kindle must be on the same Wi‑Fi. Type the address exactly as shown, starting with `http://`.
- **Anything else:** quick panel → **Diagnostics** → **Send to the developer**. → [Diagnostic log](Privacy-and-Diagnostics#diagnostic-log)

Updating and removing GZreader: [Updating and uninstalling](Updating-and-Uninstalling).
