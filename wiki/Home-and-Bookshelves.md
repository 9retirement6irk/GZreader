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

With BookOrbit and an API key, the page has a **Friends** tab too: your friends' reading. → [BookOrbit](BookOrbit#friends-reading)

Grimmory needs your user to be allowed to see statistics (Grimmory → user settings → permissions).

## Home as a widget board

Home can be a board of cards with your day on it, in place of the shelves. It's one of Home's views: on the Home tab open the quick panel → **View** → **Widget board** (it's listed after Bookshelf, and only on the Home tab). Choosing Bookshelf, a list or Tiles there gives Home its shelves back.

The cards:

- **The book you're reading**, the large dark card: its cover, how far through, and **Resume**.
- **Calendar**: today, and what's coming up.
- **Daily paper**: the front page's headline and how its story starts.
- **Notes**: your latest notes and how many there are, with **Write**, **Draw** and **Journal** along the foot. Tap a note to open it, the card to open Notes.
- **House**: the thermostat's temperature and target, what's unlocked or open, the lights, what's playing. It's asked again every two minutes while the board is shown and Wi‑Fi is already on.
- **Recipes**: the first few recipes of your box.
- **Game board**: the games you've begun, with a tick on one that's finished.
- **Read lately**: the other books you've been reading, each with how far through. Tap one to open it.

A card for something you haven't set up (no Memos, no Home Assistant…) isn't there, and the rest take its room. Home keeps its status bar and the tab bar.

**Hold the board** to choose its cards: **On the board** lists every card this Kindle's board can show, with ✓ on what's there. Tap one to take it off or put it back, then **Done**.

Tap a card to open it; on keys, move to it with the 5-way and press, or use its letter.

The widget board took the place of the **Desk** view. If your Home was a desk, it's the widget board now, with the same things on it.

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
