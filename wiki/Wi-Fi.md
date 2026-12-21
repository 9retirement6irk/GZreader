How GZreader turns Wi‑Fi on and off to save battery.

Wi‑Fi is **On**, **Off** or **Auto** (the default):

| Mode | What it does |
| --- | --- |
| **On** | Wi‑Fi stays on. |
| **Off** | Wi‑Fi stays off. Syncing waits until you turn it on; anything you ask for (a download, an update) asks to turn it on. |
| **Auto** | GZreader turns Wi‑Fi on when something needs it (browsing, downloading, syncing a book you open or close) and off again a minute after. Page turns and highlights wait for the next sync. |

To change it, tap the quick panel's **Wi‑Fi** tile (it goes on → off → auto), or use **Settings → Wi‑Fi**. On Auto, an **A** follows the Wi‑Fi icon in the status bar.

**Settings → Wi‑Fi** also has **Networks**, **HTTP proxy** and **Network info**.

## Good to know

- If the first scan finds nothing, GZreader scans a few more times before giving up.
- While waiting for Wi-Fi, GZreader checks every five seconds whether the Kindle joined on its own. After 25 seconds it tries a saved network again if the radio is on.
- When retrying a saved network, Kindle uses the last scan to choose between networks. A single saved network needs no extra scan. Opening **Networks** still requests a fresh scan.
- Auto keeps Wi-Fi on during a reconnect or an active transfer. A failed attempt that leaves the radio on returns to the idle timer. Sleep cancels unused Auto retries.
- On supported drivers, transfers temporarily disable Wi-Fi power saving. A Kindle's own Wi-Fi service turns it back on a few seconds after connecting, so GZreader looks every 5 seconds while something transfers and turns it off again. GZreader restores it 30 seconds after the last transfer, or sooner if the Kindle goes to sleep or GZreader closes or restarts, and checks that it is back on. Where a Kindle won't turn it back on, GZreader stops turning it off. Kindle 3 keeps its driver settings. On a Paperwhite 3, whose driver has no such switch for GZreader to reach directly, GZreader asks through the Kindle's own `iw` program.
- The Kindle 2 and DX have no Wi‑Fi: they [sync with a computer](Sync-with-a-Computer).
