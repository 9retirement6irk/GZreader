Browsing your book server's library and downloading books. This page uses Grimmory; [BookOrbit](BookOrbit) works the same way. Keeping things in sync: [Grimmory sync](Grimmory-Sync).

## The Catalog tab

The **Catalog** tab has a page for each kind of thing on your servers:

1. **Requests**: ask BookOrbit for books it doesn't have ([Book requests](BookOrbit#book-requests)).
2. **Magazines**: if you've chosen a magazine library (below).
3. **Books**: where the tab opens.
4. **Audiobooks** ([Audiobooks](Audiobooks-and-Read-Aloud)).
5. **Music** from Plex ([Music](Music)).

Swipe left and right (or use the page keys) to turn between them. To change their order: **Settings → Home and tabs → Catalog pages**. Audiobooks and Music only show on devices with sound.

![The Catalog's Books page](https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/colour/catalog-books.png) ![A book's page](https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/colour/download-confirm.png)

Not signed in yet? Tap **Connect your book server** on the Books page (once you've used one, it names it: **Sign in to Grimmory** or **Sign in to BookOrbit**).

## Browsing

The Books page is laid out like a bookshop: **Search**, Continue reading, Recently added, All books, Libraries, Shelves, Authors, Series and Genres. Lists open at once from a saved copy and update when Wi‑Fi comes on. Search looks in titles, series and authors.

If a list looks out of date: **Refresh list from Grimmory** at the top of Authors or Series, or Settings → Accounts and services → Books → **Rebuild library**.

## Downloading

Pick a book and its page fills the screen: the cover beside its title, author, the rating others gave it as stars, and the server it's on; **Not on this device** with its format and size; a row of facts (published, language, pages, file); the description (page keys or a swipe scroll it); and its genres. Press **Download** (or **Download & open**); **‹ Back**, a swipe to the right or the Back key leaves the page. Books download in the background with a progress bar; pick more and they wait in a queue. While anything downloads, the status bar shows the progress; on a touch screen the bar across the top lists them (tap it, then **All downloads**), and on a Kindle with keys the quick panel has a **Downloads** tile.

At the foot of the page are the books that go with it, as on BookOrbit's book page: **More in series**, **By author** and **Similar**, each shown only when the server has some (Similar is what the server recommends; a Kindle syncing through a computer has the first two). Tap a name to see its row of covers, **›** for more of them, and a cover to go to that book: its own page, or the book itself when it's already on the device (marked ✓). With the 5-way, go down past the Download buttons to reach them.

**While it downloads, on a touch screen,** a thin bar across the top of the screen says what's coming and how far it is, with how many more wait: "Dune · 41% of 8.1 MB · 2 more waiting". You can go on reading or browsing under it.

- **Stop** on the bar stops that download. A tap anywhere else on the bar gives **Stop this download**, **Hide the bar** (the downloads go on; it stays away until they're all done), **All downloads** and, with books waiting, **Empty the book queue**.
- When a book is here the bar says **Downloaded** for a few seconds, with **Open**. It isn't opened by itself.
- Audiobooks, music and an audiobook being prepared show on the same bar. One that can't be stopped from the bar has **Hide** instead of Stop.
- The bar lies over the page's top row (the time, the page's name, the battery); the page itself doesn't move, so toolbars at its foot stay in reach. A menu that drops down from the top (KOReader's menu) is drawn just below the bar.

On a Kindle with keys a download shows its progress window as before; any key gives its options.

If a download is cut off (the battery ran out, the device restarted), GZreader asks at the next start whether to **Continue** it.

Downloaded books are in `GZreader/books` and show in the **Downloads** tab. If a book is replaced on Grimmory with a new copy, GZreader offers to download the new one when you open it.

## Magazines

Keep your magazines in their own library on Grimmory or BookOrbit, then choose it in **Settings → Accounts and services → Books → Magazines**. The Catalog gets a **Magazines** page drawn as a magazine stand, with the latest issues and a rack for each magazine. Magazines then stay off the Books page.

## Shelves and auto-download

Settings → Accounts and services → Books → **Auto-download shelf** picks one of your shelves. Books on it download by themselves when Wi‑Fi comes on.

- **Mirror the shelf**: books taken off the shelf move to a *Taken off the shelf* folder (nothing is deleted).
- **Keep books up to date**: a book changed on the server is downloaded again, keeping your place.

## Putting a book on a shelf

Hold a book (or quick panel → **Manage book**) → **Add to shelf** or **Remove from shelf**. Your shelves are kept on the device, so this works offline too; the change goes to Grimmory when Wi‑Fi comes on.
