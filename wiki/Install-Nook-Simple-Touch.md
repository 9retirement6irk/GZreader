**Package:** `gzreader-nook-<version>.zip`, for the **Nook Simple Touch**, with or without GlowLight. **A test build** that has only run in GZreader's emulator: try it on a Nook you're prepared to restore, and [tell us](https://github.com/9retirement6irk/GZreader/issues) how it goes.

You need a rooted Nook ([how](Jailbreaking-and-Rooting#nook-simple-touch)) and adb on your computer ([Android's platform tools](https://developer.android.com/tools/releases/platform-tools)).

## Install and start

1. Download the package from the [latest release](https://github.com/9retirement6irk/GZreader/releases/latest) and unzip it. You get a folder, `gzreader`.
2. Copy it to the Nook: `adb push gzreader /data/gzreader`
3. Connect the Nook to Wi‑Fi in its own settings: GZreader uses that connection.
4. Start it: `adb shell sh /data/gzreader/gzreader.sh` (or `su -c "sh /data/gzreader/gzreader.sh"` in a terminal app).

GZreader keeps its `GZreader` folder on the microSD card if there is one. Quick panel → **Exit to Nook** goes back to the Nook's own software.

If something goes wrong, send the same logs as for the [Nook 1st Edition](Install-Nook-1st-Edition#if-something-goes-wrong) and a photo of the screen. How to use it: [Nook Simple Touch](Nook-Simple-Touch).
