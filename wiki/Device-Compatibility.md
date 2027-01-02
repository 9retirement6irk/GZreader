GZreader runs on most Kindles, on Kobos and on two Nooks. Each kind of device has its own [package](Whats-in-GZreader#the-packages).

## Tried and working

| Device | Package | You use it with |
| --- | --- | --- |
| Kindle Keyboard (3), DX | `kindle-legacy` | keyboard and 5-way |
| Kindle 4 | `kindle` | 5-way and Menu |
| Kindle Touch | `kindle` | touch |
| Paperwhite 3 | `kindlepw2` or `kindlehf` (by firmware) | touch |
| Kindle Scribe and Scribe Colorsoft | `kindlehf` | touch and pen |
| Nook 1st Edition *(test build)* | `nook-1st-edition` | its colour touchscreen |

So far, only the emulator has been used to check the Kindle 2 and DX Graphite (`kindle-legacy`), the Nook Simple Touch (`nook`), the Kobo Clara HD and Libra 2 (`kobo`). Reports from real devices are welcome.

## Should work

These use the same support as the Kindles above but haven't been tried. [Tell us](https://github.com/9retirement6irk/GZreader/issues) how it goes.

| Kindle | Package |
| --- | --- |
| Paperwhite 1 | `kindle` |
| Paperwhite 2, Voyage, Oasis 1–2, Kindle 2014 and 2016 | `kindlepw2` |
| Paperwhite 4 and 5, Oasis 3, Kindle 2019 and 2022 | `kindlepw2` (firmware 5.16.2.1.1 or older) or `kindlehf` (5.16.3 or newer) |
| Paperwhite 6, Kindle 2024, Colorsoft | `kindlehf` |

Every Kobo KOReader runs on uses the `kobo` package. More: [Kobo](Kobo).

Your Kindle's firmware version is in its Settings → Device Options → Device Info.

## What each device can do

| | Wi‑Fi | Sound (audiobooks, music) | Read aloud |
| --- | --- | --- | --- |
| Kindle 2, DX | no: [sync with a computer](Sync-with-a-Computer) | yes | yes |
| Kindle Keyboard (3) | yes | yes | yes |
| Kindle 4 | yes | no | no |
| Kindle Touch | yes | yes | yes |
| Paperwhite 3 | yes | no | no |
| Scribe, newer Paperwhites | yes | with Bluetooth | with Bluetooth |
| Kobo | yes | no | no |
| Nooks | yes | no | no |

Colour Kindles and Kobos show covers, games and emoji in colour. GZreader's own screens use colour there too, and look exactly as before on grey screens:

- **One accent colour for what's on or chosen**: the key that's down and how far along in the music, audiobook and podcast players; in the Library, a book's progress, the letter chosen on the A–Z strip, the scroll bar and Covers / List; a quick panel tile that's on (a ring in the accent round a pale wash of it); tabs and buttons on the Friends pages. It is ZenOS's accent colour when you've chosen one, else a deep blue.
- **Things with a colour of their own**: the quick panel's light bar is yellow and its warmth bar runs from cool blue to warm orange (they stay in colour while you drag them); a finished book's line and the on-this-Kindle mark are green; rating stars on a book's page are gold; first, second and third on the leaderboard are gold, silver and bronze; the weather's sun is yellow and its rain blue; each event on the widget board's calendar card has its calendar's colour; the magazine stand's awning is red and the Catalog's cassettes come in colours.

## Tips

- **Ghosting** on the Kindle 2, 3, DX and 4: GZreader flashes the screen at every page turn to keep it clean. Turn it off in Settings → Display and light → Screen → E-ink settings → Flash on every page turn.
- **Darker text** (Kindles, experimental): Settings → Display and light → Screen → E-ink settings → Darker text.
- **Big screens** (Scribe, DX): menus and books are sized to look the same as on a 6" Kindle. Settings → Display and light → Menu text changes the menu size.
- **The clock** on the Kindle 2, 3, DX and 4: set your time zone in Settings → General → Time and date.
