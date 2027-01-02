# BookOrbit

[BookOrbit](https://github.com/bookorbit/bookorbit) is one of GZreader's two book servers, with [Grimmory](https://grimmory.org). A device is signed in to one of them at a time.

## Grimmory or BookOrbit

Both give you the Catalog, downloads, an auto-download shelf, your place, highlights, notes, bookmarks and ratings kept in sync, and reading stats on Home. Where they differ:

| | Grimmory | BookOrbit |
|---|---|---|
| Signing in | its password, or single sign-on | an API key (or its KOReader sync user) |
| Shelves | shelves and magic shelves | collections and SmartScopes |
| Request books it doesn't have | no | yes |
| Upload books from the Kindle to it | no | yes (to its Library Dock) |
| Friends' reading stats | no | yes |
| Story guide of a book (who's who, up to your page) | no | yes |
| Kindles without Wi‑Fi (the sync page) | yes | not yet |

Grimmory has its own pages: [Library and Catalog](Grimmory-Library) and [Grimmory sync](Grimmory-Sync).

## What you need in BookOrbit

The easiest way is one **API key**: in BookOrbit, **Settings → You → API keys → Create API key**, set up as in [The API key: what to tick](#the-api-key-what-to-tick).

Or use BookOrbit's e-reader sign-in: **Settings → Devices → KOReader**, make a sync user name and password, and keep sync switched on. Your website password won't work here.

## Signing in

- **From your phone**: on the setup page's **Books** tab, choose **BookOrbit**, enter its address and paste the API key.
- **On the device**: Settings → Accounts and services → Books → **Connect to BookOrbit by typing**.

Switching from Grimmory? The books you already have stay, and GZreader matches them to BookOrbit's copies by themselves.

## The API key: what to tick

| On BookOrbit's page | Choose |
|---|---|
| Name | something like "Kindle" |
| Expires after | your choice (**Never** means nothing to redo) |
| Access | **Read and write** |
| Libraries | **All my libraries** |
| Administrator access | off |
| Extra permissions | **KOReader sync** (to sign in with the key alone), **Request books** (for requests), **Library Dock** (to upload books), **View user activity** (for friends' reading), **Build story guides** (for [story guides](#story-guide)). Leave the rest off. |

The key is kept on the device and never shown again. When it expires, make a new one and enter it.

## What syncs

- **Your place**, while you read and when you close the book. If another device is further on, GZreader goes there; if it's behind, it asks.
- **Highlights and notes**, both ways (EPUBs and other reflowable books).
- **Bookmarks**, both ways.
- **Reading time and ratings.**

Each can be switched off in Settings → Accounts and services → Books.

## Audiobooks

With the API key, the Catalog's **Audiobooks** page lists BookOrbit's audiobooks. They download, play by chapter and keep your place. → [Audiobooks and read aloud](Audiobooks-and-Read-Aloud)

The key also lets you add books to your **collections** and take them off, from a book's menu.

## Uploading books to BookOrbit

Books on the Kindle that BookOrbit doesn't have (copied over USB, sent from a browser, or downloaded from another server) can be uploaded to BookOrbit's **Library Dock**, where uploads wait to be checked and filed into a library.

- **One book**: hold it on Home or in Downloads (or the quick panel's **Manage**) → **Upload to BookOrbit…**
- **Several**: **Settings → Accounts and services → Books → Connected to BookOrbit as … → Upload books to BookOrbit…** lists every book BookOrbit doesn't have. **Upload all** sends the ones not sent yet; tap one to send just that.

It asks which library the books are for (the libraries with a dock turned on in BookOrbit), or **Unsorted** to choose in BookOrbit. Books are sent in the background, one after another; press any key to hide the progress window. A book BookOrbit already has isn't sent, and an upload that stopped (Wi-Fi dropped) carries on where it was the next time.

Afterwards the books wait in BookOrbit's Library Dock: BookOrbit files them by itself if it's set to, or you do it on its Library Dock page. Once a book is filed, the copy on the Kindle is tied to it like a download, so its progress syncs. A sent book is marked *sent* in the list for 30 days; **Upload to BookOrbit again…** sends it once more.

It needs the API key with **Read and write** access and the **Library Dock** permission, on the key and on your BookOrbit account (an admin gives it). EPUB, KEPUB, PDF, DjVu, MOBI, AZW, AZW3, CBZ, CBR, CB7 and FB2 files can be sent, up to BookOrbit's upload size limit.

## Read-along books

Some EPUBs come with narration. On a Kindle without audio playback, GZreader downloads **Book only** automatically and skips audiobook choices. On a Kindle with audio playback, including Bluetooth, choose **With narration** or **Book only**. Opening it asks: **Read**, **Read with narration** (the sentence highlighted as it's read) or **Listen as audiobook**. Narrated books are also on the audiobook player's Shelf (the cassette walkman opens it).

**Free space for narration.** Before preparing a new audiobook or moving audio out of an EPUB, GZreader checks available space using the list of files in the book. If space is tight, free up the amount shown and try again. The original EPUB stays readable. Tracks already copied count toward the space needed.

**Big narrated books.** The reader reads a whole book file every time it opens, so a book with hundreds of megabytes of narration inside is slow to open (a minute or more on a Kindle 3). When a book has 20 MB or more of narration inside, opening it offers **Move it**: the narration is moved beside the book, once, in the background (a few minutes on an old Kindle; it needs free space for one more copy of the audio while it runs). A book you download is moved without asking. Afterwards the book is a small text-only file that opens in seconds, and its narration is its audiobook in Audiobooks; reading with narration, the walkman and progress sync work as before. Deleting the book removes its narration too; the narration can't be deleted on its own. If you copy the book file somewhere else afterwards, the copy has no narration.

On a Kindle 3 or DX, the first **Read with narration** in a book shows "Preparing … for the Kindle…" while that part's audio is converted, then the narration starts by itself. Each of the book's audio files (usually one per chapter) is converted once, the first time the narration reaches it, so there's a short pause the first time it moves into a new one. These Kindles need Settings → Audio → **Test audiobook playback** run once first.

For this, set BookOrbit's **Read-aloud EPUB delivery** (Settings → Devices → KOReader) to *Original EPUB with narration* on a device with sound.

## Book requests

Ask for a book or audiobook your BookOrbit doesn't have: Catalog → **Requests** → **Request a book…**. Type the title, choose Book or Audiobook, and follow it on the order desk until it arrives. Tap a request for its details, or to cancel it.

## Story guide

In a book from BookOrbit that has a story guide, the quick panel has **Story guide**: BookOrbit's guide to the book, shown only up to your page:
- the people, places, groups, events and terms, each with what's known about them so far;
- how they're tied to each other;
- a summary of each chapter you've read.

The guide never names anyone before the book does. Someone who turns out to be someone else (a nickname, a disguise) stays separate until the book says so.

- **Which books:** books that have a guide in BookOrbit, built there or imported (BookOrbit → the book → Story guide). The tile shows only for those, and only while GZreader is signed in to BookOrbit with an API key. Without a guide there's no Story guide tile.
- **What it needs:** your BookOrbit account and the API key both need the **Build story guides** permission; an admin gives it to the account, and you tick it on the key ([The API key: what to tick](#the-api-key-what-to-tick)).
- **When it downloads:** when you open the book with Wi-Fi on, at most once a day. If BookOrbit has a newer guide, the new one is downloaded. If the guide was deleted in BookOrbit, it's removed here too. It's kept with the book, so it works offline.
- **What's sent:** nothing about your reading. GZreader finds your place in the guide on the Kindle.
- Corrections people made to the guide in BookOrbit are applied.

## Friends' reading

Tap Home's reading stats widget, then **Friends**. You'll see the people on your BookOrbit who share their reading: their reading time, days, sessions and books over 7, 30 or 90 days or the year, with a chart. People who share **Detailed** also show what they've read.

- BookOrbit records each look, and the person can see who looked.
- **What you share** (Private, Summary or Detailed) is at the foot of the list.
- Nothing about your friends is kept on the device.

It needs the **View user activity** permission on your account (an admin gives it) and on your API key.

## Kindles without Wi‑Fi

The sync page for the Kindle 2 and DX ([Sync with a computer](Sync-with-a-Computer)) doesn't work with BookOrbit yet.

## If it doesn't connect

- **"Wrong user name or password"**: it wants the KOReader sync user, not your website login.
- **"BookOrbit has sync switched off"**: turn on **Progress sync** in BookOrbit's Settings → Devices → KOReader.
- **"Something in front of BookOrbit refused this"**: a firewall or proxy blocked it, not BookOrbit.
- Otherwise, send the diagnostic log (Settings → Privacy and diagnostics).

GZreader isn't part of BookOrbit and isn't endorsed by it.
