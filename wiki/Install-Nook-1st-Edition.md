**Package:** `gzreader-nook-1st-edition-<version>.zip`, for the **Nook 1st Edition** (2009, with the small colour touchscreen). **A test build:** it runs on a real Nook, but try it on one you're prepared to restore. (`gzreader-nook-<version>.zip` is for the [Nook Simple Touch](Install-Nook-Simple-Touch) and won't start here.)

You need a rooted Nook ([how](Jailbreaking-and-Rooting#nook-1st-edition)), adb on your computer ([Android's platform tools](https://developer.android.com/tools/releases/platform-tools)), a USB cable, and preferably a microSD card in the Nook.

## Install

1. Download the package from the [releases](https://github.com/9retirement6irk/GZreader/releases) and unzip it. You get a folder, `gzreader`.
2. Check there's about 90 MB free: `adb shell df /data`
3. Copy it to the Nook:

   ```
   adb push gzreader /data/gzreader
   ```

4. Copy your books over USB as usual. GZreader keeps its `GZreader` folder on the microSD card if there is one.

The first start takes a minute or two while GZreader moves most of itself to the card. Leave the card in afterwards.

## Add an icon

To start GZreader from the Nook's app list, run this once with the Nook plugged in:

```
adb install gzreader/GZreader-launcher.apk
adb shell sh /data/gzreader/launcher.sh install
```

You can also start it from the computer: `adb shell sh /data/gzreader/gzreader.sh`

## Leaving GZreader

Quick panel (Menu on the colour screen) → **Exit to Nook**. Holding power to restart the Nook always brings its own software back.

## Updating

Over Wi‑Fi, like a Kindle (Settings → General → Software update). → [Updates and test builds](Updates-and-Test-Builds)

## If something goes wrong

Send these files (`adb pull` each) with a description of both screens: `/data/gzreader/gzreader-start.log`, `/data/gzreader/koreader/crash.log` and `/data/gzreader/koreader/gzreader.log`.

How to use GZreader on this Nook: [Nook 1st Edition](Nook-1st-Edition).
