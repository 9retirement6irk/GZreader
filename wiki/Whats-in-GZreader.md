GZreader is KOReader `v2026.07.1` with ZenOS `4.3.2` and GZreader's own plugin, trimmed down to reading.

## What's in it

- **ZenOS**: the interface (Home, the tabs, the setup guide, settings).
- **GZreader's plugin**: everything that talks to your servers, plus the quick panel, Notes, Calendar, Music, audiobooks, the daily paper, the game board and updates.
- KOReader's cover browser, reading statistics and auto-suspend.
- The ENABLE word list for Word Tiles.
- Emoji (OpenMoji), in colour on colour screens.
- A launcher for each device (KUAL, the home screen, NickelMenu, the Nook's app icon).

## What's left out

KOReader's other plugins, its own updater (GZreader updates itself), the large CJK font, the translations (GZreader is English only) and the first-run guide (ZenOS's setup guide replaces it).

## Downloaded when you want them

These aren't in the packages, to keep them small. A device downloads only the ones you ask for, over Wi‑Fi, and keeps them for using offline.

| What | Where you get it | Where it comes from |
| --- | --- | --- |
| **The English dictionary** (Open English WordNet, 9 MB) | Look up a word and press **Download**, or Settings → Reader → Highlight / Lookup → **Dictionary**. Without Wi‑Fi: the [sync page](Sync-with-a-Computer#the-dictionary) | GZreader's website (GitHub Pages): `…/GZreader/dictionary/`, else the `updates` branch of GZreader's repository |
| **Sticker packs** | the Stickers window's **+ Packs** tab | GZreader's website (GitHub Pages): `9retirement6irk.github.io/GZreader/stickers/` |
| **Paper packs** (Music, Games) | the Paper window's **+ Packs** tab | the same site: `…/GZreader/papers/` |
| **Wallpaper packs** | Settings → Sleep and wallpaper → Home background → Choose a wallpaper → **+ Packs** | the same site: `…/GZreader/wallpapers/` |

Each pack is a list (`index.json`) and its pictures, each named by its SHA‑256 so the device can check it got the right file. On a test build, packs come from the test builds' branch instead, so new packs can be tried before a release. A device joined to a [device hub](Device-Hub) gets its sticker, paper and wallpaper packs from the hub instead, and never from the website. It gets the dictionary from the hub too; the hub fetches it from the website once and keeps it. Whichever place it comes from, the dictionary is checked against its listed size and SHA‑256 before it's added.

Kindles that had the dictionary inside an earlier package keep it.

## The packages

Each release has one package per kind of device. [Installing](Installing) tells you which one is yours.

| Package | For |
| --- | --- |
| `gzreader-kindle-legacy-<version>.zip` | Kindle 2, Keyboard (3), DX, DX Graphite |
| `gzreader-kindle-<version>.zip` | Kindle 4, Kindle Touch |
| `gzreader-kindlepw2-<version>.zip` | touch Kindles on firmware 5.16.2 or older |
| `gzreader-kindlehf-<version>.zip` | touch Kindles on firmware 5.16.3 or newer |
| `gzreader-kobo-<version>.zip` | Kobos (test build) |
| `gzreader-nook-1st-edition-<version>.zip` | Nook 1st Edition (test build) |
| `gzreader-nook-<version>.zip` | Nook Simple Touch (test build) |
| `gzreader-update.zip` | the update every device downloads by itself |
| `gzreader-dictionary.zip` | the English dictionary, to copy by hand: unzip it into `data/dict` in GZreader's folder (on a Kindle, `GZreader/app/data/dict`) |

## Emoji

Emoji show in notes, events and titles: as black line drawings on every device, and in colour on colour Kindles and Kobos. The colour font (1.5 MB) isn't part of GZreader's updates: a colour device downloads it from GZreader's website in the background the first time it's online, and shows emoji in black until then. All emojis designed by [OpenMoji](https://openmoji.org/) – the open-source emoji and icon project. License: [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

On touch Kindles the keyboard has a ☺ key for typing emoji.
