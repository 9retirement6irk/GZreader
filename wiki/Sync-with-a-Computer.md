For the Kindle 2 and DX, which have no Wi‑Fi, and any Kindle or Kobo that prefers it. A web page on your computer syncs the Kindle over USB: <https://9retirement6irk.github.io/GZreader/sync/> (Chrome or Edge, on Windows, Mac, Linux or a Chromebook). Any other Kindle can use it too: Settings → General → Transfer or reset → Sync through a computer.

## How to sync

1. On the Kindle: quick panel → **Sync** → **Connect to computer (USB drive)**.
2. Plug the Kindle into the computer, open the page and choose the Kindle's drive.
3. Enter the Kindle's **PIN**. The first time, choose one (at least 8 characters). Your sign-ins are kept on the Kindle, locked with it, so any computer can sync with just the PIN.
4. Use the three tabs:
   - **Connections**: Grimmory, Notes (Memos), calendars, Immich and Plex.
   - **Content**: pick books, audiobooks, music and sleep screen pictures to bring.
   - **Sync**: how much room is left, then **Sync**.
5. Eject the Kindle. GZreader starts again and takes in what came.

Each sync sends your reading, notes and shelf changes to your servers, and brings back books, audiobooks, music, notes, calendars, the [daily paper](Daily-Paper#without-wifi) and updates.

The sync page works with Grimmory, not BookOrbit yet.

## Photos and sleep screens

- **Immich**: Connections → Immich, with an API key and an album. Each sync brings new pictures. Immich has to allow the page: see [Immich from the sync page](Home-and-Bookshelves#immich-from-the-sync-page).
- **Your own pictures**: Content → Sleep screen pictures. iPhone photos work too; they're converted in your browser.

## Updates

When there's a new GZreader, the page offers it and brings it with the sync. If it can't, download `gzreader-update.zip` from the latest release and add it with **Use a downloaded update file…**.

## The dictionary

The English dictionary isn't part of GZreader's packages. If the Kindle has none, the Sync tab shows **Add the English dictionary (9 MB)**, ticked. The page downloads it from GZreader's website, where the sticker and paper packs are, checks it, and puts it on the Kindle with the sync; GZreader adds it when it starts. You can also download `gzreader-dictionary.zip` from the website's [dictionary folder](https://9retirement6irk.github.io/GZreader/dictionary/gzreader-dictionary.zip) and unzip it into `GZreader/app/data/dict` on the Kindle.

## Sending diagnostics to the developer

- **On the Kindle**: quick panel → Diagnostics → **Send to the developer (at the next sync)**. Describe what went wrong; the next sync sends it.
- **On the page**: the Sync tab's **Diagnostics** box. Use this if the Kindle can't get as far as its menus.

Passwords are never in the log. More: [Privacy and diagnostics](Privacy-and-Diagnostics#diagnostic-log).

## Good to know

- **Forgot the PIN?** "Start over" on the page, then connect again.
- **Try it without a Kindle**: <https://9retirement6irk.github.io/GZreader/sync/?test> uses a pretend Kindle in your browser.
- The page only sends your reading updates to your own Grimmory, and reports only to the developer.
