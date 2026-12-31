How GZreader turns Wi‑Fi on and off to save battery.

Wi‑Fi is **On**, **Off** or **Auto** (the default):

| Mode | What it does |
| --- | --- |
| **On** | Wi‑Fi stays on. |
| **Off** | Wi‑Fi stays off. Syncing waits until you turn it on; anything you ask for (a download, an update) asks to turn it on. |
| **Auto** | GZreader turns Wi‑Fi on when something needs it (browsing, downloading, syncing a book you open or close) and off again a minute after. Page turns and highlights wait for the next sync. |

To change it, tap the quick panel's **Wi‑Fi** tile (it goes on → off → auto), or use **Settings → Wi‑Fi**. On Auto, an **A** follows the Wi‑Fi icon in the status bar.

**Connecting, on a touch screen,** shows on a thin bar across the top of the screen, as printing and downloads do, instead of a message in the middle: **Connecting to Wi‑Fi…** when something you asked for needs it, **Turning on Wi‑Fi…** and the network it's joining when you turn it on from the quick panel. The bar goes once Wi‑Fi is connected, or says for a few seconds that it couldn't connect. **Hide** puts it away.

- Background syncs still connect without saying anything.
- ZenOS's **Hide connection alerts** hides the everyday ones on the bar too; problems are still shown.
- A problem too long to fit on the bar is shown in the middle of the screen, as before.
- Kindles with keys show the messages as before.

**Settings → Wi‑Fi** also has **Networks**, **HTTP proxy** and **Network info**.

On Kindle, if the Wi‑Fi service reports an error starting or checking a scan, GZreader ends that attempt immediately. Open **Networks** again to retry. A scan still in progress gets up to 20 seconds to finish.

## Good to know

- If the first scan finds nothing, GZreader scans a few more times before giving up.
- While waiting for Wi-Fi, GZreader checks every five seconds whether the Kindle joined on its own. After 25 seconds it tries a saved network again if the radio is on.
- When retrying a saved network, Kindle uses the last scan to choose between networks. A single saved network needs no extra scan. Opening **Networks** still requests a fresh scan.
- While a download or playback keeps a Kindle awake, the reader skips redundant screensaver timer checks. Normal checks resume after the last activity finishes.
- Auto keeps Wi-Fi on during a reconnect or an active transfer. A failed attempt that leaves the radio on returns to the idle timer. Sleep cancels unused Auto retries.
- On supported drivers, transfers temporarily disable Wi-Fi power saving. A Kindle's own Wi-Fi service turns it back on a few seconds after connecting, so GZreader looks every 5 seconds while something transfers and turns it off again. GZreader restores it 30 seconds after the last transfer, or sooner if the Kindle goes to sleep or GZreader closes or restarts, and checks that it is back on. Where a Kindle won't turn it back on, GZreader stops turning it off. Kindle 3 keeps its driver settings. On a Paperwhite 3, whose driver has no such switch for GZreader to reach directly, GZreader asks through the Kindle's own `iw` program.
- The Kindle 2 and DX have no Wi‑Fi: they [sync with a computer](Sync-with-a-Computer).

## Add a network from your phone

Typing a long Wi‑Fi password on a Kindle's keyboard is slow. Once the Kindle is on any Wi‑Fi, open the [setup page](Setup-Page-and-Connections#the-setup-page) on your phone (quick panel → **Send books**, then scan the QR code) and use its **Wi‑Fi** tab:

- **Saved on this Kindle** lists the networks the Kindle joins by itself, each with **Forget**, except the one it's on now (the page reaches the Kindle through it).
- **Add a network**: pick a name in range, or type a hidden network's name exactly, and its password; leave the password empty for an open network. **Look for networks again** asks the Kindle to scan.

The Kindle keeps its networks itself. The page never shows a saved password, and GZreader's log never has a network's name or password. The page needs the Kindle on Wi‑Fi already, so a Kindle's very first network is still typed on the Kindle.

## Every Kindle on your hub shares its networks

With a [Device hub](Device-Hub#wifi-networks-every-kindle-shares), every Kindle on the hub shares the Wi‑Fi networks saved on it, whoever's Kindle it is:

- A network saved on one Kindle (in its own Wi‑Fi settings, or on the setup page) is saved on all the others at their next check‑in, and a changed password reaches them too.
- A network forgotten on a Kindle comes off the hub's list: the other Kindles keep theirs, but a new Kindle doesn't get it.
- The setup page and hub leave the current connection alone. A password update from the hub waits until the Kindle is on a different network. If the Kindle cannot identify the current network, try again once the connection is stable.
- The Kindle needs to return a readable list of saved networks. Profiles with masked passwords and networks identified as enterprise, WEP, OWE or WAPI stay local. If a password consists entirely of asterisks, it looks masked too.
- Kindle 2 and DX models use USB sync. Older Wi-Fi models need a working Kindle network service. Each Kindle still needs its first connection before it can reach the hub.
- Only open and WPA networks whose password the Kindle can read are shared. Some firmware doesn't hand back the password of a network saved with Amazon's own setup: that one stays on its Kindle.

The list is sealed with the household key before it leaves a Kindle: the hub keeps it but can't read it. Sharing starts once a manager has opened the padlock on the hub's page (that's when the household key is made), and each Kindle needs its own key from the hub, as for [sign-ins](Device-Hub#credentials-sign-ins-kept-for-each-persons-devices). **Settings → Device hub → Share Wi‑Fi networks** turns it off on a Kindle.
