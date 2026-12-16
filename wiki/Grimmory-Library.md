Browsing your book server's library and downloading books. This page uses Grimmory; [BookOrbit](BookOrbit) works the same way. Keeping things in sync: [Grimmory sync](Grimmory-Sync).

## The Catalog tab

The **Catalog** tab has a page for each kind of thing on your servers:

1. **Requests**: ask BookOrbit for books it doesn't have ([Book requests](BookOrbit#book-requests)).
2. **Magazines**: when a magazine library is selected (below).
3. **Books**: where the tab opens.
4. **Audiobooks** ([Audiobooks](Audiobooks-and-Read-Aloud)).
5. **Music** from Plex ([Music](Music)).

Swipe left and right (or use the page keys) to turn between them. To change their order: **Settings → Home and tabs → Catalog pages**. Audiobooks and Music only show on devices with sound.

![The Catalog's Books page](https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/colour/catalog-books.png) ![A book's page](https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/colour/download-confirm.png)

Not signed in yet? Tap **Connect your book server** on the Books page (once you've used one, it names it: **Sign in to Grimmory** or **Sign in to BookOrbit**).

## Browsing

The Books page is laid out like a bookshop: **Search**, Continue reading, Recently added, All books, Libraries, Shelves, Authors, Series and Genres. Lists open at once from a saved copy and update when Wi‑Fi comes on. Search looks in titles, series and authors.

If a list looks out of date: **Refresh list from Grimmory** at the top of Authors or Series, or Settings → Accounts and services → Books → **Rebuild library**.

### The library on this Kindle

GZreader keeps a copy of your BookOrbit or Grimmory library on the Kindle: every book's title, author, series and cover, your libraries, your shelves and what's on them, and Continue reading and Recently added. So the Library and the Catalog open at once, searches answer at once, and the end of a book shows what's next at once, and all of it works with Wi‑Fi off.

- **Answered from the copy:** all books, a library, a shelf, an author's or a series' books, search, the libraries, Recently added, and a book's series and author on its page and at the end of a book.
- **Asked of the server while Wi‑Fi is on** (the copy otherwise): Continue reading, your shelves, a book's own page (description, ratings), Similar, magic shelves, genres and audiobooks.
- **With Wi‑Fi off** the Library doesn't turn Wi‑Fi on to browse. Downloading a book still needs it (Download turns it on).
- **Kept up to date** in the background when it's over 6 hours old (at the start and when Wi‑Fi comes on), and at once with **Rebuild library** (the Catalog's account card, or Settings → Accounts and services → Books). That row says how many books the Kindle has and how old the copy is, e.g. "1,204 books here · 3 h ago". Covers come a few at a time while Wi‑Fi is on.
- A Kindle without Wi‑Fi keeps using the copy the sync page leaves.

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

On BookOrbit 3.13 or later, turn on **Files are magazine issues** for one library. With a BookOrbit API key, GZreader detects it at the next library refresh. To check now, use **Settings → Accounts and services → Books → Rebuild library**.

An existing manual choice stays in place. Choose **Automatic (BookOrbit)** in **Settings → Accounts and services → Books → Magazines** to follow BookOrbit instead. If several libraries are marked, choose one manually. You can also choose a library manually with Grimmory or a KOReader-only login. **Off** keeps the page hidden.

The Catalog gets a **Magazines** page drawn as a magazine stand, with the latest issues and a rack for each magazine. Magazines then stay off the Books page.

## Shelves and auto-download

Settings → Accounts and services → Books → **Auto-download shelf** picks one of your shelves. Books on it download by themselves when Wi‑Fi comes on.

- **Mirror the shelf**: books taken off the shelf move to a *Taken off the shelf* folder (nothing is deleted).
- **Keep books up to date**: a book changed on the server is downloaded again, keeping your place.

## Putting a book on a shelf

Hold a book (or quick panel → **Manage book**) → **Add to shelf** or **Remove from shelf**. Your shelves are kept on the device, so this works offline too; the change goes to Grimmory when Wi‑Fi comes on.
