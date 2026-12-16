# Podcasts (PinePods)

The **Podcasts** tab plays the shows of your [PinePods](https://www.pinepods.online), a podcast server you host yourself. It lists what you were listening to, your queue, the latest episodes and each of your shows; an episode is downloaded to the Kindle and played from there, and PinePods is told how far you got, so its other apps carry on from the same place.

It needs a Kindle that can play sound (a speaker, a headphone jack, or Bluetooth audio) and Wi‑Fi.

## Connecting

1. In PinePods, make an API key: **Settings → API keys**.
2. On the Kindle: **Settings → Accounts and services → Podcasts** → **Connect by typing** (PinePods' address and the key), or **Connect with QR code** to type them on your phone (the setup page's **Podcasts** tab).
3. Turn on **Podcasts tab** on the same Settings page. It can also be turned on or moved in Settings → Home and tabs → Tab bar → Tabs, and added to the quick panel as a tile.

With a [device hub](Device-Hub), you can keep the PinePods sign-in there instead (a person's page → **Podcasts**): each of their devices is then signed in by the hub. A device already signed in can send its sign-in to the hub (Settings → Accounts and services → Device hub → **Send sign-ins to the hub**).

The key is kept with GZreader's other sign-ins and never written to the log. **Disconnect** removes the address and the key from the Kindle; delete the key in PinePods too.

## The tab: the Podcasts player

The tab opens a player of its own, in the look of the [music](Music) and audiobook players: big serif names, flat keys, its pages named along the foot (**Podcasts**, **On this Kindle**, **Listening**), **✕** in the corner on touch Kindles, and the quick panel by a pull down from the top or Menu. What's playing rides on a strip above the pages' names; tap it for Listening.

The **Podcasts** page lists:

| Row | What it lists |
|---|---|
| **Refresh** | fetches the lists again (they're kept on the Kindle between visits) |
| **Now playing** | the episode in the player, when there is one; a tap opens the Listening page |
| **Continue listening** | episodes you've started and not finished |
| **Queue** | your PinePods queue, in its order |
| **Latest episodes** | the newest episodes of your shows |
| **On this Kindle** | the episodes downloaded here (this row works without Wi‑Fi) |
| your shows | each show's episodes, newest first, with **More episodes** at the end |

Your shows are drawn as a grid of tiles under those rows, each with its show's picture, its name and how many episodes are new. A show's name in a grey frame stands in until its picture has arrived (pictures are fetched in the background and kept small on the Kindle). On a Kindle with a 5-way, ▲ ▼ move through the rows and tiles and ◀ ▶ turn the page.

An episode's row says how long it is and when it came out, how much is left once you've started it, or **played**. Tap an episode for its box:

- **Play** downloads the episode if it isn't on the Kindle (Wi‑Fi is turned on for it) and starts it when it has come. You can read meanwhile. It starts where you left off, on the Kindle or in PinePods; **Play from the start** is there too.
- **Download** fetches it without playing, for later.
- **Mark as played**, **Delete from this Kindle**, **Stop downloading**.

## Playing

The **Listening** page shows the episode in the player, or the one to go on with: its picture in a radio's frame (tap it to play or pause), its name and show, how much is left, a strip you can tap to jump, and **−15** · play / pause · **+30**, with **Episode…** (its box) and **Stop** under them.

| Keys (Kindles with a keyboard) | |
|---|---|
| F / Q / G | Podcasts / On this Kindle / Listening |
| C, X, V, E | play or pause, 15 s back, 30 s on, stop |
| ▲ ▼, ◀ ▶, Press | choose a line, turn the page, open it (on Listening: ◀ ▶ skip, Press plays or pauses) |
| Back | up a list, then from Listening to the lists, then close (it keeps playing) |

Underneath, an episode is played by the same engine as music, so the quick panel's now-playing tile (it says **Podcast** while an episode plays, and opens the Listening page), the sleep timer, headphones unplugged pausing it, and one thing playing at a time (starting an audiobook or read aloud pauses the episode) all work as for music.

- Your place is kept on the Kindle as it plays, and sent to PinePods when you pause or stop **if Wi‑Fi is on**. Pausing doesn't turn Wi‑Fi on; what couldn't be sent goes the next time you tap Refresh.
- An episode heard to its end is marked as played in PinePods and deleted from the Kindle. Turn on **Keep played episodes** (Settings → Accounts and services → Podcasts) to keep them until you delete them.
- Episodes are kept in `GZreader/podcasts` on the Kindle.

## On the widget board

With [Home as a widget board](Home-and-Bookshelves#home-as-a-widget-board), a **Podcasts** card shows the episode that's playing, or the one to go on with, and how much of it is left. Its key plays or pauses it from Home; while it plays there are keys for back 15 seconds and on 30 seconds. A tap elsewhere on the card opens the Podcasts tab.

## Good to know

- Audio only: video episodes and YouTube channels are listed greyed and don't play.
- The Kindle plays MP3 and AAC. An episode in another format (Ogg, Opus) says so and isn't kept.
- An episode is fetched whole before it plays (the Kindle doesn't stream), so a long one takes a while on a slow connection.
- Subscribing to shows and changing the queue are done in PinePods.
- Episodes come from the address in the show's feed, as in any podcast app; only episodes PinePods keeps itself (local shows) come from your server.
