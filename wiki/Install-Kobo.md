**Package:** `gzreader-kobo-<version>.zip`, for every Kobo KOReader runs on. **A test build:** it has only run in GZreader's emulator so far. Back up your books and [tell us](https://github.com/9retirement6irk/GZreader/issues) how it goes.

A Kobo needs no jailbreak, only **NickelMenu** (simplest) or **KFMon** to start GZreader.

## Install

1. **Install NickelMenu**: copy its `KoboRoot.tgz` into the Kobo's `.kobo` folder and eject ([pgaskin.net/NickelMenu](https://pgaskin.net/NickelMenu/)). Or install KFMon ([KOReader's Kobo guide](https://github.com/koreader/koreader/wiki/Installation-on-Kobo-devices) has both).
2. Plug the Kobo into your computer and download the package from the [latest release](https://github.com/9retirement6irk/GZreader/releases/latest).
3. **Unzip it onto the top of the Kobo's drive.** Merge the `GZreader` and hidden `.adds` folders with any already there (on a Mac, ⌘ ⇧ . shows hidden folders). KOReader, if you have it, stays as it is.
4. With NickelMenu and no KFMon, delete `gzreader.png`.
5. Eject the Kobo. It restarts the first time.
6. **Start GZreader**: the **GZreader** item in NickelMenu's menu, or the **GZreader** book with KFMon.

The setup guide runs on the first start ([what it asks](Installing#the-first-start)). To go back to the Kobo's own software: quick panel → **Exit to Kobo**. More: [Kobo](Kobo).

## If something goes wrong

- **No GZreader item:** check `GZreader/app` and `.adds/nm` are at the top of the drive. A Kobo update turns KFMon off: install it again.
- **It goes back to the Kobo's Home:** `GZreader/app/crash.log` says why. Attach it to an [issue](https://github.com/9retirement6irk/GZreader/issues).

Please send back which Kobo and firmware you have, whether it started, and a photo if the screen looks wrong.
