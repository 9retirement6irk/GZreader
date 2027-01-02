# Settings

Open Settings from the quick panel's **Settings** tile. Each thing has one place:

| Row | What's in it |
|---|---|
| **Wi‑Fi** | On, Off or Auto ([Wi‑Fi](Wi-Fi)), and your networks |
| **General** | About, Software update, Storage, Battery, Time and date, Transfer or reset, Add-ons, [Printing](Printing), Setup Guide |
| **Display and light** | the screen's flashing, brightness and warmth, Dark mode, **Color → Vivid colors** on supported colour screens (off by default), the menu text's size and font, the menu style |
| **Sleep and wallpaper** | the sleep screen, Home background, sleep timer and [Lock screen](#lock-screen) |
| **Audio** | [Bluetooth](Bluetooth), read aloud, the headphone jack (devices with sound) |
| **Home and tabs** | Home's widgets, the tabs, the quick panel, the Catalog's pages, the daily paper, the game board |
| **Reader** | status bars (including bold text on the top bar), highlights and lookup, gestures, closing a book |
| **Accounts and services** | every connection: Books, Audiobooks, Music, Podcasts, Notes, Calendar, Photos, House, Recipes, AI, and the [Device hub](Device-Hub) |
| **Privacy and diagnostics** | reports and the diagnostic log ([Privacy and diagnostics](Privacy-and-Diagnostics)), and Advanced → KOReader settings |

## Lock screen

Open **Sleep and wallpaper → Lock screen** and choose a mode. The default is **Off**.

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/lock-screen.png" alt="Lock screen choices on a Scribe" width="280">

- **All of GZreader** asks for your passcode at startup and when you wake the reader.
- **Notes only** asks when you open Notes, including Quick note, drawings, journal entries and Notes beside a book. The lock returns when you close the last note window or put the device to sleep. If you wake to an open note, enter your code to continue. Home, Calendar, Recipes and the game board hide note previews while this mode is enabled. The Notes card stays on Home: it says Notes are locked, and a tap, Write or Draw asks for your code first.

The keypad shows over your Home wallpaper, if you have one. For quicker feedback, only the row of dots and the keys that change redraw as you type. Each key you tap turns black for a moment and its digit shows in the row of dots, then becomes a dot. While the reader sleeps its sleep screen shows as usual, and the keypad comes up when you wake it. Where the sleep screen doesn't fill the screen (a message with no background, say), the keypad shows around it rather than what you were looking at. With **Leave the screen as it is** and no message, the keypad covers the screen while it sleeps.

Enter six digits twice. To change the code, switch modes or turn the lock off, enter your current code first. Five wrong attempts start a 30-second wait. Keep your code somewhere safe. There is no recovery code.

This protects the GZreader interface. It does not encrypt files, stop background sync, lock the native device menus or prevent access over USB. The passcode stays local to this reader.

## Dictionary

The English dictionary (Open English WordNet) doesn't come with GZreader: it's a 9 MB download. Look up a word with none on the device and GZreader offers it (**Download** or **Not now**), then looks the word up as soon as it's in. Or go to **Reader → Highlight / Lookup → Dictionary** to download or remove it. It comes from GZreader's website, where the sticker and paper packs are, or from your [device hub](Device-Hub#the-dictionary) if the Kindle is joined to one, and is checked before it's added. Kindles without Wi‑Fi get it from the [sync page](Sync-with-a-Computer#the-dictionary). A dictionary you added yourself works as before.

## Accounts and services

Each service's page starts with what it's connected to, or **Not connected**. Tap that row to connect, sign in again or disconnect. A service your [hub](Device-Hub) signed in says **Managed by hub**.

## AI

**Accounts and services → AI** takes one key of your own (Claude, or another AI service), or uses **Your hub's AI** when your [device hub](Device-Hub) has one, for everything that uses AI: handwriting to text, explaining a passage, flashcards and the daily paper's AI edition. More: [Setup page and connections](Setup-Page-and-Connections#ai).

## Menu style

**Display and light → Menu style** chooses how Settings' pages are drawn. **Classic**: rows from edge to edge with a line between them. **Cards**: the rows sit inside a rounded card, and each row says in small type under its name what it's set to, or what's inside it ("About, Software update, Storage…"). A Cards page shows as many rows as a Classic one, and letters and the 5-way work the same. Cards also adds a card for the book you're reading to the quick panel ([Using GZreader](Using-GZreader)).

## Dark mode

**Display and light → Dark mode** has everything about dark mode in one place: its schedule, how books look, and the colours.

## Storage

**General → Storage** shows what takes up space. Tap a book, audiobook or album to delete it from the device. Your server keeps its copy.

## Add-ons and ZenPM

**General → Add-ons** installs [ZenPM](https://github.com/xZenLabs/zen-pm), a package manager for KOReader plugins. Plugins you add are kept through updates. To open one, add it to the quick panel: Home and tabs → Quick panel → Your tiles → **Add a plugin's screen**.

ZenPM lists GZreader's own ZenOS as "GZreader". Leave it alone there. If it gets changed, GZreader offers to **Put back** its own.

Plugins that sync progress or download books (like KOReader's progress sync or OPDS) do what GZreader already does, and two of them can disagree.

## KOReader's settings

Everything KOReader has is in **Privacy and diagnostics → Advanced → KOReader settings**.
