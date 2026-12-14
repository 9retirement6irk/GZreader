Home, the bookshelves, reading stats and the sleep screen.

## Bookshelves (the View)

Your books stand on shelves, spines out, on Home and in the Downloads tab. Tap a book (or move to it with the 5-way) and it turns to show its cover; tap again to open it, or hold it for its menu.

![Downloads as bookshelves](https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/downloads-shelf.png)

- **Audiobooks** stand on the shelf as a cassette walkman, and **music** as a CD player. Inside, each audiobook is a cassette and each album a CD.
- **Magazines** lie on their side among the books, a little taller.
- **Sort** and **View** are in the quick panel. Besides the bookshelf you can choose lists or tiles. On the Notes tab they open the notes' own **Sort notes by** and **Layout**.

### Bookshelf theme

**Settings → Home and tabs → Downloads tab → Appearance → Bookshelf theme** (or hold an ornament):

- the wood: oak, walnut or plain;
- **ornaments** on the shelves' free ends. They don't come with GZreader: **Ornament packs…** lists the packs to download over Wi‑Fi: **Plants**, **Clocks and lights**, **Vases and jugs**, **Curios** (Figures and Seaside: a stone cat, a tabby cat, a bust, a model ship, a seashell…) and **Seasonal** (a pumpkin in autumn, a Christmas tree at Christmas). Download the ones you want, and **Remove** or **Update** them there. On a Kindle joined to a [device hub](Device-Hub#ornaments) the packs are the hub's. Then choose which ones stand (**Which ornaments**), how many and where;
- **your own ornaments**: put PNG pictures with a transparent background in `GZreader/app/settings/gzreader/ornaments`.

On a colour Kindle the ornaments and players are in colour, each book's spine takes the main colour of its cover (a black-and-white cover keeps a grey spine), and the shelves and the Catalog's bookcase are wood-coloured.

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/pw-bookshelf-theme.png" alt="The Bookshelf theme screen" width="300">

Ornament pictures are from [Poly Haven](https://polyhaven.com) (CC0). The spines are drawn after AndyHazz's [Bookshelf](https://github.com/AndyHazz/bookshelf.koplugin) plugin.

## Recently read on every device

Home can also show what you're in the middle of on your other devices, even books that aren't on this one: **Settings → Home and tabs → Home → Widgets → Featured book → Recently read on every device**. A book that isn't here has a small arrow; tap it to download it. An issue of your magazine library stands as a magazine (the tall thin spine) whether or not it's downloaded.

## Reading stats on Home

Home's notebook page shows three numbers from your book server, counted across all your devices: time read this week, your day streak, books finished, and more. Choose them in Settings → Home and tabs → Home → Widgets → Reading stats. On a colour Kindle the page is an exercise book's: blue lines, a red margin, and the numbers in red ink.

**Tap the widget** for the reading stats page: charts of your week, your year and your books.

**Reading Wrapped: your year ›** at the bottom of the page (tap it, or press Down on a Kindle with keys) opens Reading Wrapped: slides of your year in reading, counted from your book server, so they include what you read on your phone, the web reader and your other Kindles. The slides cover:
- the time you spent reading and the books you read, with your top book;
- your favourite author, top genre and top series;
- your biggest day, best month and longest streak;
- when in the day you read most, and the books you finished.

Pages turned and your most highlighted book are counted on this Kindle only, and those slides say so. It's also in Settings → Extras → Reading Wrapped.

- **BookOrbit:** the days you read and the books you finished come with your Kindle's sign-in. Your books, authors, genres and reading hours need the API key you signed in with (→ [BookOrbit](BookOrbit#the-api-key-what-to-tick)); without one, those slides use this Kindle's.
- **Grimmory:** needs your user to be allowed to see statistics, like the page. Grimmory counts which days you read, not how long, so the best month is the one you read on most days, and the biggest day is this Kindle's.
- **Offline:** Wrapped asks the server when it opens, if Wi-Fi is on and it last asked over an hour ago. Otherwise it uses what it got last time, or only this Kindle's numbers if it never got any.

With BookOrbit and an API key, the page has a **Friends** tab too: your friends' reading. → [BookOrbit](BookOrbit#friends-reading)

Grimmory needs your user to be allowed to see statistics (Grimmory → user settings → permissions).

## Home as a desk

Home can be a desk with your day laid out on it, in place of the shelves. It's one of Home's views: on the Home tab open the quick panel → **View** and choose **Desk** (beside Bookshelf, the lists and Tiles). Choose Bookshelf or another view there to have the shelves back. View offers Desk only on the Home tab; on Downloads and the other tabs it changes how books are shown and leaves Home as it is.

- **The book you're reading** lies open: its cover, how far you are, and Continue.
- **Today's paper**, with its lead headline and how that story starts.
- **A pen tray**: Write (a new note on a page of its own), Draw (pen and touch devices) and Journal.
- **A flip clock and an AA battery cell** at the tray's right. The desk has no status bar across the top; the flip clock shows the hour and the minutes on two cards (AM or PM in its corner on a 12-hour clock), and the cell, as tall as the clock, shows its charge through a window in its wrapper with the percent printed under it (the window turns red at 15% and under, and a lead is plugged into it while it charges). Tap either to open the menu with the quick panel (the book and the paper now reach the top of the screen, so a tap there opens them).
- **Your two latest notes** as sticky notes, **the pad of all your notes** beside them, and **a desk calendar** with today and your next events.
- **The game board**, **the recipe box** (its first few recipes written on the card) and **the house**: its thermostat's dial with the temperature and the target (orange while it heats, blue while it cools), then what's unlocked or open, how many lights are on and what's playing. While the desk is on the screen and Wi‑Fi is on, it asks Home Assistant again every two minutes and changes as the house does; with Wi‑Fi off it shows the last it knew, and says how long ago when that's over 15 minutes.
- **A short shelf of the books you've read lately**, each a spine with its title (tap one to open it), with **Downloads** at its end, which opens the Downloads tab, and beside it **the Catalog**, a card catalogue's drawers.

While Home is a desk it's the whole screen and the way to everything: **the tab bar at the bottom is hidden**, on Home and on every other page. The pad beside the sticky notes opens **all your notes**; audiobooks are in Downloads and the Catalog, and settings are in the quick panel (tap the desk's clock or battery). Every other page (Downloads, the Catalog, Notes, Calendar, House, Recipes, History…) has an **✕ at the top right**, where the daily paper and the game board have theirs: tap it to come back to the desk. Choose another view on Home and the tab bar is back.

**Hold the desk** to choose what's on it: **On the desk** lists everything this Kindle's desk can show, with ✓ on what's there. Tap one to take it off or put it back, then **Done**; the rest of the desk spreads out to fill the room. Downloads and the Catalog always stay, since they're the way to your books with the tab bar hidden.

Tap a thing to open it; on keys, move to it with the 5-way and press, or use its letter. A thing you haven't set up (no Memos, no calendar, no Home Assistant…) isn't on the desk, and the rest close up. In colour on a colour screen. Everything is drawn from what's already on the device, so it needs no Wi‑Fi.

## The daily paper on Home

A folded newspaper can stand on Home's shelf with the day's headlines. Turn it on in Settings → Home and tabs → Daily paper. → [Daily paper](Daily-Paper)

## The game board on Home

A game box can stand beside it, with seven games. Turn it on in Settings → Home and tabs → Game board. → [Game board](Game-Board)


## Home background (wallpaper)

A picture behind Home and the tabs: **Settings → Sleep and wallpaper → Home background → Choose a wallpaper**. The window has two tabs:

- **Yours**: **None**, and your own pictures: sent from the [setup page](Setup-Page-and-Connections) in a browser (its Sleep screen tab), or JPEG or PNG files put in the `resources/wallpapers` folder.
- **+ Packs**: wallpaper packs, which don't come with GZreader. **Get packs** lists them over Wi‑Fi, each with **Download**: **Desk** (light oak, walnut, a leather blotter, green felt, a cutting mat) and **Paper and cloth** (linen, kraft paper, cork, marble, a composition book). A pack on the Kindle has **Remove**, and **Update** when there's a newer one.

Tap one and choose **Done**. They're in colour on colour screens and grey elsewhere. If the page is harder to read over a dark one, lower **Opacity** in the same menu. On a Kindle joined to a [device hub](Device-Hub) the packs are the hub's, which can include packs of your own photos.

## Sleep screen

While a book is open the sleep screen shows its cover. Elsewhere it shows one of your pictures. Choose in **Settings → Sleep and wallpaper → Wallpaper**:

- a picture from the `screensavers` folder (send them from the setup page's **Sleep screen** tab);
- a picture from Immich (below);
- **Today's calendar** or **This week's calendar** ([Calendar](Calendar#on-the-sleep-screen));
- the last book's cover, your reading progress, and more.

You can also lay a small calendar card over any picture: Settings → Sleep and wallpaper → Sleep → **Calendar on the wallpaper**.

To make covers fill the whole screen: Wallpaper options → **Scale cover to fill screen**.

### Pictures from Immich

Your own photos on the sleep screen and behind Home, from an [Immich](https://immich.app) album:

1. Connect in **Settings → Accounts and services → Photos** (or on the [setup page](Setup-Page-and-Connections#immich)).
2. Pick an **album**.
3. Choose whether its pictures are the **sleep screen**, the **Home wallpaper**, or both.

GZreader keeps 10, 20 or 50 pictures on the device, so they show without Wi‑Fi, and swaps some for new ones every few hours. The same connection lets you add photos to notes.

### Immich from the sync page

The sync page ([Sync with a computer](Sync-with-a-Computer)) runs in your browser, so Immich must allow it. Add this to your reverse proxy (Caddy shown; Immich must be on `https://`):

    photos.example.com {
        @gzsync header Origin https://9retirement6irk.github.io
        header @gzsync Access-Control-Allow-Origin "https://9retirement6irk.github.io"
        header @gzsync Access-Control-Allow-Headers "x-api-key, content-type"
        header @gzsync Access-Control-Allow-Methods "GET, POST, OPTIONS"
        @gzsync_preflight {
            method OPTIONS
            header Origin https://9retirement6irk.github.io
        }
        respond @gzsync_preflight 204
        reverse_proxy immich-server:2283
    }

Other proxies need the same headers for that address.
