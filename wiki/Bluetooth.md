Bluetooth headphones and speakers, on the Kindles that have Bluetooth: the Kindle 8th generation and later, Oasis, Paperwhite 4 and newer, Scribe and Colorsoft. (Kobos and Nooks don't have it in GZreader.)

## Settings → Audio → Bluetooth

- **The tick** turns Bluetooth on or off.
- **Tap the row** to open **Bluetooth devices**. The Kindle searches for about ten seconds and lists what it finds.
- **Tap a device** to **Pair** it (put it in pairing mode first), **Connect**, **Disconnect** or **Forget** it.

Devices paired here are paired in Amazon's own settings too. Like Amazon's settings, it pairs audio devices; a device that asks you to type a code may not pair.

## Remotes and controllers (page turners, game pads, keyboards)

These aren't supported in GZreader. Making their buttons reach a reading app needs changes to the Kindle's system files, and GZreader never changes the Kindle's root filesystem: newer Kindles check it at every start (dm-verity), and a changed system file can keep the Kindle from starting. So GZreader doesn't offer the setup ZenOS has for them, and it doesn't run other programs' installers or uninstallers either. Everything GZreader writes is on the Kindle's drive, in `/var/local` and in `/tmp`. Bluetooth audio (headphones and speakers) is unaffected.

If **Kindle HID Passthrough** is installed on the Kindle, GZreader leaves it alone: it doesn't ask about it and doesn't uninstall it (ZenOS offers to; its uninstaller changes system files).

## The quick panel's Bluetooth tile

Tap it to turn Bluetooth on or off; hold it to open Bluetooth devices. While headphones or a speaker are connected, the quick panel also has a volume slider.

## What GZreader plays over it

Audiobooks, music and read aloud. → [Audiobooks and read aloud](Audiobooks-and-Read-Aloud#on-kindles-with-bluetooth-scribe-paperwhite-5-and-newer), [Music](Music)

Device names and addresses are never written to the log.
