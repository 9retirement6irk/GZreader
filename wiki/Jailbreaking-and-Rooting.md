GZreader runs next to your device's own software. A Kindle needs a **jailbreak** and a Nook needs **root** first. A Kobo needs neither (see [Kobos](#kobos)).

These are community methods, not part of GZreader. Read the linked guide for your device in full, charge the battery and back up your books first.

> Jailbreaking and rooting are at your own risk. If this page and the linked guide disagree, follow the guide.

## Kindles

Turn on **airplane mode** first, so the Kindle doesn't update to a firmware the jailbreak can't handle. Then use the **[Jailbreak Wizard](https://kindlemodding.org/jailbreak-wizard.html)** on kindlemodding.org: it picks the right method from your serial number and firmware.

### Kindle 2, Kindle Keyboard (3), DX, DX Graphite

1. Install [NiLuJe's K2/DX/DXG/K3 jailbreak](https://kindlemodding.org/jailbreaking/Legacy/K2DXDXGK3-Jailbreak/): copy its `.bin` file to the Kindle, then Menu → Settings → Menu → **Update Your Kindle**.
2. Install **KUAL**: put `KUAL-KDK-1.0.azw2` in `documents` ([how](https://kindlemodding.org/jailbreaking/Legacy/post-jailbreak/installing-kual-mrpi/)).

Then [install the `kindle-legacy` package](Install-Kindle-Legacy).

### Kindle 4

1. Install [NiLuJe's K4 jailbreak](https://kindlemodding.org/jailbreaking/Legacy/K4-Jailbreak/): copy its three files to the Kindle, restart it into diagnostics, then choose **D) Exit, Reboot or Disable Diags → R) Reboot System**.
2. Install **KUAL** ([how](https://kindlemodding.org/jailbreaking/Legacy/post-jailbreak/installing-kual-mrpi/)).

Then [install the `kindle` package](Install-Kindle).

### Kindle Touch

1. Install [NiLuJe's K5 jailbreak](https://kindlemodding.org/jailbreaking/Legacy/K5-Jailbreak/): copy its files to the Kindle, then Menu → Settings → Menu → **Update Your Kindle**.
2. Install **KUAL and MRPI** ([how](https://kindlemodding.org/jailbreaking/Legacy/post-jailbreak/installing-kual-mrpi/)) and [a hotfix](https://kindlemodding.org/jailbreaking/Legacy/post-jailbreak/setting-up-a-hotfix/), so an update doesn't undo the jailbreak.

Then [install the `kindle` package](Install-Kindle).

### Paperwhite and newer

Use the method the [Jailbreak Wizard](https://kindlemodding.org/jailbreak-wizard.html) names, for example [WinterBreak](https://kindlemodding.org/jailbreaking/WinterBreak/) on firmware below 5.18.1. GZreader's package brings its own launcher (`documents/GZreader.sh`), so nothing else is needed.

Then install [`kindlepw2`](Install-Kindle-PW2) (firmware 5.16.2.1.1 or older) or [`kindlehf`](Install-Kindle-HF) (5.16.3 or newer).

## Kobos

Nothing to jailbreak. GZreader starts from **NickelMenu** or **KFMon**, which you install by copying a file. → [Install on a Kobo](Install-Kobo)

## Nooks

You need root, and adb ([Android's platform tools](https://developer.android.com/tools/releases/platform-tools)) on your computer.

### Nook 1st Edition

1. Find the serial number (Settings → About your nook). **It decides the method**: the wrong one can brick a newer Nook.
2. Serial **below 1003**: [Softroot](https://nookdevs.com/Softroot).
3. Serial **1003 or above**: [Rooting New Hardware](https://nookdevs.com/Rooting_New_Hardware), or the [browser-based method](https://letsdecentralize.org/tutorials/root-nook.html).
4. Check that `adb shell id` says `uid=0(root)`.
5. Remove `bravo_update.dat` from the card afterwards.

Then [install the `nook-1st-edition` package](Install-Nook-1st-Edition).

### Nook Simple Touch

1. Root it with **NookManager** ([on XDA](https://forum.xda-developers.com/t/root-nookmanager-graphical-rooter-for-1-2-x-and-beyond.2040351/), [a walkthrough](https://storiesofmaria.blogspot.com/2023/03/root-nook-simple-touch-with-updated.html)). Back up the Nook with it first.
2. Connect adb and check that `adb shell id` says root.

Then [install the `nook` package](Install-Nook-Simple-Touch).
