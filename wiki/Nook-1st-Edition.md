GZreader on Barnes & Noble's first Nook (2009), with its e-ink page and small colour touchscreen. **A test build:** it runs on a real Nook, but try it on one you're prepared to restore. Installing: [Install on the Nook 1st Edition](Install-Nook-1st-Edition).

Nothing on the Nook's system is changed for good: exiting GZreader or restarting the Nook brings its own software back.

## Both screens

- **The e-ink page** shows GZreader as on a Kindle 4.
- **The colour touchscreen** is how you use it, and it changes with what you're doing:
  - **Controls** (Home, menus, lists): arrows and **OK**, **Back**, **Menu** (the quick panel), **Home** and page buttons.
  - **Reading info** in a book: the chapter, page, progress, time and battery, or the book's cover. Touch it for the controls.
  - **A keyboard** when you type, so the page isn't covered.
  - Swipe left or right on it to turn pages.
- **The page buttons** on the sides turn pages, **n** is Home, and **power** sleeps and wakes.

**Settings → Display and light → Colour screen** chooses what it shows, how long until it goes dark, its brightness, and a **touch test** if the touch is the wrong way round.

## Wi‑Fi

GZreader uses the networks saved in the Nook's own settings, and turns Wi‑Fi on for you while it runs.

## Speed

While GZreader runs, the Nook's processor goes to full speed as soon as there's work (a page turn, a menu) and slows down again when there's none. The Nook's own software speeds it up only step by step, so short bursts of work began at its slowest, and many ended there; its setting comes back when you leave GZreader. The same is done on the Simple Touch. (This comes from reading the Nooks' own software; it hasn't been timed on a Nook yet.)

To keep it at full speed all the time (quicker still for short things, a little more battery), run `adb shell "echo performance > /data/gzreader/cpu-governor"` and start GZreader again; `echo keep` there leaves the Nook's own setting, and `adb shell rm /data/gzreader/cpu-governor` goes back to GZreader's choice. The `CPU:` line in `/data/gzreader/gzreader-start.log` says what was set.

## Not yet

Audiobooks and read aloud, and switching Wi‑Fi on and off from GZreader's menus.

If the screen doesn't keep up (a menu that only appears at the next flash), run `adb shell touch /data/gzreader/eink-flash` and start GZreader again; `adb shell rm /data/gzreader/eink-flash` undoes it.
