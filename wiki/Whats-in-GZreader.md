GZreader is KOReader `v2026.07.1` with ZenOS `4.3.2` and GZreader's own plugin, trimmed down to reading.

## What's in it

- **ZenOS**: the interface (Home, the tabs, the setup guide, settings).
- **GZreader's plugin**: everything that talks to your servers, plus the quick panel, Notes, Calendar, Music, audiobooks, the daily paper, the game board and updates.
- KOReader's cover browser, reading statistics and auto-suspend.
- An English dictionary (Open English WordNet), and the ENABLE word list for Word Tiles.
- Emoji (OpenMoji), in colour on colour screens.
- A launcher for each device (KUAL, the home screen, NickelMenu, the Nook's app icon).

## What's left out

KOReader's other plugins, its own updater (GZreader updates itself), the large CJK font, the translations (GZreader is English only) and the first-run guide (ZenOS's setup guide replaces it).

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

## Emoji

Emoji show in notes, events and titles: as black line drawings on every device, and in colour on colour Kindles and Kobos. All emojis designed by [OpenMoji](https://openmoji.org/) – the open-source emoji and icon project. License: [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

On touch Kindles the keyboard has a ☺ key for typing emoji.
