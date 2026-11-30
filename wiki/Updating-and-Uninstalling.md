## Updating

GZreader checks for a new version once a day and offers it. To check now: **Settings → General → Software update**, or the quick panel → **Updates**. Your books, settings and sign-ins stay, and a **What's new** screen shows what changed.

- **Install updates automatically** (Settings → General → Software update) installs updates by itself, only while you're on Home.
- **Kindle 2 and DX:** updates come with the [sync page](Sync-with-a-Computer).
- **Kobos and Nooks:** over Wi‑Fi like a Kindle.

More: [Updates and test builds](Updates-and-Test-Builds).

## Starting over

**Settings → General → Transfer or reset → Reset GZreader** puts GZreader back to how it was when you installed it. It asks first. Your settings, downloads and sign-ins on this device are removed, then the setup guide opens. Nothing is changed on your servers, and changes not yet sent (like reading progress made offline) are lost.

## Uninstalling

**Kindles:** delete `GZreader/app`, `extensions/gzreader`, `launchpad/gzreader.ini` (Kindle 2, 3, DX) and `documents/GZreader.sh`. Delete the whole `GZreader` folder to remove your books and notes too.

**Kobos:** use Reset GZreader first, then delete `GZreader/app`, `.adds/nm/gzreader`, `.adds/kfmon/config/gzreader.ini` and `gzreader.png`.

**Nook 1st Edition:** remove the icon (`adb shell sh /data/gzreader/launcher.sh uninstall`, then `adb uninstall gzreader.nook.launcher`), then `adb shell rm -r /data/gzreader`, and delete `GZreader/app` on the card.

**Nook Simple Touch:** `adb shell rm -r /data/gzreader`, and delete `GZreader/app` on the card.

KOReader, if you have it, isn't touched.
