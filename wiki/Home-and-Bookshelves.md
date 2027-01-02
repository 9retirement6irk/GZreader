Home, the bookshelves, reading stats and the sleep screen.

## Bookshelves (the View)

Your books stand on shelves, spines out, on Home and in the Downloads tab. Tap a book (or move to it with the 5-way) and it turns to show its cover; tap again to open it, or hold it for its menu.

![Downloads as bookshelves](https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/colour/downloads-shelf.png)

- **Audiobooks** stand on the shelf as a cassette walkman, and **music** as a CD player. Choose one and its player opens: the audiobook player on its Shelf of your audiobooks, the music player on what's playing or its Collection.
- **Magazines** lie on their side among the books, a little taller.
- **Sort** and **View** are in the quick panel. View offers **Bookshelf**, **Widget board**, **List with details**, **Simple list** and **Tiles**, the same on every tab. Bookshelf, the lists and Tiles show Home, Downloads and the Catalog that way. Widget board is Home as cards with Downloads and the Catalog together as one **Library** tab (described below). On the Notes tab they open the notes' own **Sort notes by** and **Layout**.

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
  Wrapped counts January sessions even when BookOrbit lists them in December’s last week. Only sessions that started during the selected year count.
- **Grimmory:** needs your user to be allowed to see statistics, like the page. Grimmory counts which days you read, not how long, so the best month is the one you read on most days, and the biggest day is this Kindle's.
- **Offline:** Wrapped asks the server when it opens, if Wi-Fi is on and it last asked over an hour ago. Otherwise it uses what it got last time, or only this Kindle's numbers if it never got any.

With BookOrbit and an API key, the page has a **Friends** tab too: your friends' reading. → [BookOrbit](BookOrbit#friends-reading)

Grimmory needs your user to be allowed to see statistics (Grimmory → user settings → permissions).

## Home as a widget board

Home can show your day as cards, in place of the shelves, laid out like the Home of BookOrbit's own KOReader plugin. It's one of the views: open the quick panel → **View** → **Widget board** (listed after Bookshelf, on any tab). It brings the **Library** with it: Downloads and the Catalog as one tab (below). Choosing Bookshelf, a list or Tiles gives Home its shelves back and makes Downloads and the Catalog two tabs again. There is no separate Unified view: the Library is part of the widget board.

If you use the device hub, the widget board greets you by the first name in your profile, for example **Good evening, Alex**. It remembers the name offline and updates it at check-in. If you have no display name, it uses your username unless it looks like an email address.

Under a greeting and the day, each card says one thing and opens what it is:

| Card | What it shows | A tap opens |
|---|---|---|
| **Continue reading** (the black card) | the book you're reading: its cover, name, how far through, and **Resume** | the book |
| **Streak** | your reading streak in days, with a dot for each of the last seven | the reading stats |
| **This week** | the week's reading time, with a bar for each day so far | the reading stats |
| **Goal** | the year's goal: books finished out of the goal | the reading stats |
| **House** | the house's temperature, and Heating, Cooling, or what's unlocked or open | the House page |
| **Also reading** | the books you read lately, each with its cover and how far through | that book; elsewhere on the card, Downloads |
| **Music** | what's playing and who by, or Nothing playing | the music player; **⏮ ⏯ ⏭** on the card work from Home |
| **Calendar** | the day, and the next things coming up (up to three) | the calendar |
| **Daily paper** (the grey card) | the paper's headline and how many stories | the paper |
| **Notes** | your latest notes, a line each, and how many there are | that note; the **T** key starts a new note to type, the **pencil** key a new drawing (where the Kindle can draw); elsewhere, Notes |
| **Discover** | books from your BookOrbit library side by side, another first each day | that book's page; the card's title (**All ›**): every one of them in the Library tab, under its row of keys |
| **Recipes** | how many recipes are in your box | Recipes |
| **Podcasts** | the episode playing or to go on with, and how much is left | the Podcasts tab; **⏯** on the card plays it from Home (with back 15 s and on 30 s while it plays) |
| **Games** | how many games are in play | the game board |
| **Year in reading** | a square for each day of your reading year in weeks side by side, darker the more you read that day; the hours, the days read, your longest run and the time on a day you read | the reading stats |
| **Quick keys** | the quick panel's switches as round keys: Wi‑Fi, Bluetooth, night mode, auto light, rotate, sleep (the first four your Kindle has); black when on | that switch; elsewhere on the card, the quick panel |

The book has up to four small tiles beside it; the wide cards go two to a row; any more small tiles sit in a row at the foot. A card for something you haven't set up isn't there, and the rest take its room. The streak and the week need a book server (BookOrbit or Grimmory); the goal and Discover are BookOrbit's. The house is asked again every two minutes while the board is shown and Wi‑Fi is already on; nothing else is fetched for the board.

The book you're reading shows its cover on its card, and so do the books under Also reading. A cover comes from the book itself; for a book just added it can take a few seconds to appear the first time.

Every card has a small picture by its name. On a colour Kindle each card has its own colour: its picture, the streak's dots in orange, the week's bars and Also reading's tracks in blue, the goal's track in green, the calendar's leaf in red, the year's squares in greens, and a quick key that's on in blue; grey Kindles draw the same in black and greys. The book's card has a round play key and a track for how far you are; the Calendar shows the day as a leaf of a tear-off calendar; Discover shows the books' covers once the Library has fetched them (their names on plain books until then).

**Pages in place of tabs.** While Home is the widget board, the tab bar is pages: in the middle a dot for each page (the one you're on filled) and that page's name, with an arrow each side. Tap anywhere left of the dots for the page before, anywhere right of the name for the page after, or a dot for its page; on keys, Z X C V B go to the first five pages as before.

**Library: Downloads and the Catalog as one page.** While Home is the widget board there is no Downloads page; the Catalog's page is named **Library** and opens on your server's books as a **list that scrolls** (covers, four across, are one key away). Over the books is a row of drop-downs and keys:

- **the order** (it says the one in use, such as "Last read"): title, date added, last read, series, your rating, Goodreads rating, publication date, page count, or **Reverse order**;
- **what's shown**: **All books**, **On this Kindle** (the downloaded books, and any book in the books folder that didn't come from the server) or **Not on this Kindle**; and under those, **which format**: **All formats** (audiobooks among the books, where the server lists them together), **EPUB**, **Narrated EPUB** (EPUBs with their own narration; with BookOrbit, which is asked about each EPUB once as a page loads, so the first look is slower) or **Audiobooks (M4B)**. A format you've chosen shows beside what's shown ("All books · EPUB");
- **Browse**: Search, and the Catalog's lists (Libraries, Authors, Series, Genres…);
- a **search** key, and **List / Covers**.

In Covers, under each cover is its name, then how far you are ("4%") or **Read** and when you last read it (a book not begun shows its author), with a track under the cover while you're reading it. A small device at the right of that line means the book is on this Kindle; an arrow down means it's waiting to download. On this Kindle can be ordered by title, date added (the newest file first) or last read; the other orders show it by title.

**The Library scrolls**, as a list and as covers: swipe up or down and it moves by as many rows (of books, or of covers) as your finger went; swipe left or right for a whole screen. There are no page numbers at the foot: their room goes to the books. A book's line in the list names every format it comes in ("EPUB · M4B", "Narrated EPUB"). As you reach the end, the next books are fetched by themselves. With **BookOrbit**, a **request key** (a book with a plus) sits beside search: type a title and, if you like, the author, choose Book or Audiobook, and it goes to BookOrbit's Requests. Your requests and their state are listed afterwards, and under **Browse → Book requests**, where a waiting one can be cancelled. Sending one needs BookOrbit's API key with “Request books” ticked (see [BookOrbit](BookOrbit)).

An **A–Z strip** runs down the right edge of every list: tap a letter, or run a finger along the strip and lift, and the list goes to the first book filed there (**#** is for names that start with a digit or another sign). That's in **Title** and **Series** order (in Series order the letters go by series name, among the books loaded so far) and beside lists of authors, series or magazines. In any other order (date added, last read, rating, pages…) the edge is a **scroll bar** instead: its thumb shows which part of the list is on screen, and a tap, or a finger run along it and lifted, takes the list there. The letter of the book at the top is marked. With a big library on the server the strip finds the letter in a few requests and shows the list from there. Over **Covers** the strip is there too, and a letter brings that book's row of covers to the top. The strip isn't shown in the other orders.

Tap a book that's on the Kindle to open it; tap another for its page with **Download**. **Hold** a book that's on the Kindle for its menu, as in Downloads (Open, Delete from this Kindle, Details, Add to shelf, Read status); hold one that isn't to download it, or every book on the page that isn't here yet. A book with its own narration is one book here (not a second time as its audiobook): opening it asks Read, Read with narration or Listen. The Library is the tab's own page: there is no back arrow at its top. What **Browse** or a search opens (libraries, collections, authors, series, genres, your magazines…) is the Library itself showing those entries: the top still says Library, with no back arrow, and the same row of keys is over them: the order, what's shown (All books, On this Kindle…, a format), Browse, the request key, search and Covers / List. **Browse** says which list you're in ("Authors", "Ada Marsh"); open it for that list's own **Search authors…** and **Refresh**, **‹** one step back (from an author's books to Authors), **Library** for your books again, and the other lists. A list of authors, series or genres has its own order: **Name** or **Most books** (and Reverse order); a list of books is in the order chosen, and what's shown applies to it too. Pick another from Browse and it takes that list's place.

**Pictures**: authors show their photo where the book server has one (Grimmory's and BookOrbit's author photos), otherwise their initials in a circle; a series shows the cover of its first book, a magazine the cover of its newest issue. They come in the background, as covers do. After updating, the pictures of authors and series appear once the library index has been made again (by itself, in the background, the first time the Library is used). The quick panel opens as everywhere: a tap or a swipe down at the top of the screen, or the Menu key. Without a book server, Library shows what's on the Kindle.

**Hold the board** to choose what's on it: **On the board** lists every card this Kindle's board can show, with ✓ on what's there. Tap one to take it off or put it back, then **Done**. With everything on, cards are small on a 6-inch screen; take off what you don't use.

Tap a card to open it; on keys, move to it with the 5-way and press, or use its letter.

**The end of a book, as the board.** While Home is the widget board, the page you get at the end of a book is cards in the same style (with Home in any other view it's the page it always was):

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/colour/end-of-book.png" alt="The end of a book as the widget board" width="300">

- **The end** and the day you finished it, where the board has its greeting;
- the book on the **black card**: its cover, Finished, how far, and your stars when **Rating** is on (tap a star to rate it); a tap elsewhere shows its cover;
- **small tiles** beside it: the days it took, the time, the time a day (or a page), as Settings → Reader → Closing a book → **End of book** chooses them, and the year's **goal** when your book server has one;
- **Highlight** on the grey card: one of your highlights in the book, with its page; **›** at its top right shows the next one, a tap opens the book there;
- **Also reading**: the books you're reading, with how far; a tap opens one, **All ›** the Library;
- **What's next**: covers of books to read next, with a key for each choice at the top right (**More by** the author, **Next in series**, and **Other series** when it's switched on); tap a key to see its books, a cover to open it;
- the page's keys (**Library**, **Series**, **To Be Read**, **Home**, or what you chose) as a row of small tiles at the foot.

A part switched off in **End of book** isn't there, and the rest take its room; **hold a card** for its settings. On keys the 5-way moves between the cards, each cover and each key. On a colour Kindle each card has its colour, as on the board (the stars gold); grey Kindles draw it in black and greys.

**What's next comes from your book server too**, on this page and on the end-of-book page of Home's other views. When a book ends, GZreader asks BookOrbit or Grimmory (in the background, once a book, while Wi‑Fi is on) for the rest of its series and more by its author, and mixes them in with the books on the Kindle: **Next in series** starts at the book after the one you finished, in series order, and **More by** the author lists the server's other books by them (the widget board also has **Similar**, what the server recommends). A book that isn't on the Kindle yet has a small **arrow** on its cover; tap it for its page, with **Download** and **Download & open** (Back returns to the end of the book). Books on the Kindle open as before. The server is asked about the book it sent you; for a book copied onto the Kindle another way, by its series and author. A Kindle that syncs through a computer, or one without a server, shows the books on the Kindle only.

The widget board took the place of the **Desk** view. If your Home was a desk, it's the widget board now.

## The daily paper on Home

A folded newspaper can stand on Home's shelf with the day's headlines. Turn it on in Settings → Home and tabs → Daily paper. → [Daily paper](Daily-Paper)

## The game board on Home

A game box can stand beside it, with seven games. Turn it on in Settings → Home and tabs → Game board. → [Game board](Game-Board)


## Home background (wallpaper)

A picture behind Home and the tabs: **Settings → Sleep and wallpaper → Home background → Choose a wallpaper**. The window has two tabs:

- **Yours**: **None**, and your own pictures: sent from the [setup page](Setup-Page-and-Connections) in a browser (its Sleep screen tab), or JPEG or PNG files put in the `resources/wallpapers` folder.
- **+ Packs**: wallpaper packs, which don't come with GZreader. **Get packs** lists them over Wi‑Fi, each with **Download**: **Desk** (light oak, walnut, a leather blotter, green felt, a cutting mat) and **Paper and cloth** (linen, kraft paper, cork, marble, a composition book). A pack on the Kindle has **Remove**, and **Update** when there's a newer one.

Tap one and choose **Done**. They're in colour on colour screens and grey elsewhere. If the page is harder to read over a dark one, lower **Opacity** in the same menu. On a Kindle joined to a [device hub](Device-Hub) the packs are the hub's, which can include packs of your own photos.

With a device hub, the wallpaper and the sleep screen are the same on all your Kindles, and the hub's **Customization → Sleep and wallpaper** page sets them too: [Sleep and wallpaper](Device-Hub#sleep-and-wallpaper-the-same-on-all-your-kindles).

## Sleep screen

While a book is open the sleep screen shows its cover. Elsewhere it shows one of your pictures. Choose in **Settings → Sleep and wallpaper → Wallpaper**:

- a picture from the `screensavers` folder (send them from the setup page's **Sleep screen** tab);
- a picture from Immich (below);
- with a [device hub](Device-Hub#sleep-and-wallpaper-the-same-on-all-your-kindles), a picture from one of its wallpaper packs, chosen on the hub;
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
