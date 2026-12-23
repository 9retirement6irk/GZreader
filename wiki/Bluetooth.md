Bluetooth headphones and speakers, on the Kindles that have Bluetooth: the Kindle 8th generation and later, Oasis, Paperwhite 4 and newer, Scribe and Colorsoft. (Kobos and Nooks don't have it in GZreader.)

## Settings → Audio → Bluetooth

- **The tick** turns Bluetooth on or off.
- **Tap the row** to open **Bluetooth devices**. The Kindle searches for about ten seconds and lists what it finds.
- **Tap a device** to **Pair** it (put it in pairing mode first), **Connect**, **Disconnect** or **Forget** it.

Devices paired here are paired in Amazon's own settings too. Like Amazon's settings, it pairs audio devices; a device that asks you to type a code may not pair.

## Remotes and controllers (page turners, game pads, keyboards)

These aren't supported in GZreader. Making their buttons reach a reading app needs changes to the Kindle's system files, and GZreader never changes the Kindle's root filesystem: newer Kindles check it at every start (dm-verity), and a changed system file can keep the Kindle from starting. So GZreader doesn't offer the setup ZenOS has for them, and it doesn't run other programs' installers or uninstallers either. Everything GZreader writes is on the Kindle's drive, in `/var/local` and in `/tmp`. Bluetooth audio (headphones and speakers) is unaffected.

If **Kindle HID Passthrough** is installed on the Kindle, GZreader leaves it alone: it doesn't ask about it and doesn't uninstall it (ZenOS offers to; its uninstaller changes system files).

When Wi-Fi turns off or the Kindle wakes, GZreader restores Bluetooth if it was on. It checks again before asking the previous audio device to reconnect. A newer connection or turning Bluetooth off cancels that request. Bluetooth that was on without an active device can stay idle.

## The quick panel's Bluetooth tile

Tap it to turn Bluetooth on or off; hold it to open Bluetooth devices. While headphones or a speaker are connected, the quick panel also has a volume slider.

## What GZreader plays over it

Audiobooks, music and read aloud. → [Audiobooks and read aloud](Audiobooks-and-Read-Aloud#on-kindles-with-bluetooth-scribe-paperwhite-5-and-newer), [Music](Music)

Device names and addresses are never written to the log.

## Playing on your house's speakers (Music Assistant and ToothSpin)

With [Music Assistant](https://music-assistant.io) and [ToothSpin](https://github.com/eknoes/toothspin) (a Bluetooth receiver for it) in your house, a Kindle that plays over Bluetooth can play on any of Music Assistant's speakers. Music Assistant is used only for that here: it isn't where the Music tab's music comes from (that's Plex), and the House tab's switches come from Home Assistant. That's why it sits under House, as a sign-in of its own beside Home Assistant's.

1. **Pair the Kindle with ToothSpin** as you would with headphones (Settings → Audio → Bluetooth). ToothSpin then gives the Kindle an input in Music Assistant, named after the Kindle and ending "(Bluetooth)".
2. **Connect GZreader to Music Assistant:** Settings → Accounts and services → House → **Speakers (Music Assistant)** → Connect by typing, or on the phone setup page's **House** tab, under Speakers (Music Assistant). It asks for Music Assistant's address (for example `homeassistant.local:8095`) and a long-lived token (in Music Assistant: Settings → your profile → Long-lived access tokens). The token is long: the [device hub](Device-Hub) can send it to the Kindle instead (a person's page → House → Speakers (Music Assistant)).
3. **Play something** (music, an audiobook, read aloud or a narrated book) with the Kindle's Bluetooth connected to ToothSpin. The quick panel now has an **Output** tile.
4. **Tap Output** and choose a speaker. Music Assistant plays the Kindle's sound there; the tile then says where ("Output: Bedroom"). Choosing another speaker moves it; **Stop on the speakers** ends it.

The first time, if Music Assistant has several Bluetooth inputs and GZreader can't tell which is this Kindle (one with "Kindle" in its name is taken), it asks. Change it later in the same box (**This Kindle is: …**) or in Settings → House → Speakers (Music Assistant).

Good to know:

- The sound goes Kindle → Bluetooth → ToothSpin → Music Assistant → the speaker, so it reaches the speaker a moment later than the page.
- One speaker at a time from the Kindle. Group speakers in Music Assistant itself and choose the group.
- The Output tile only shows while something of GZreader's plays, Bluetooth is connected and Music Assistant is signed in. It can be hidden with the other tiles (Settings → Home and tabs → Quick panel).
- Music Assistant 2.10.7 or newer is what ToothSpin needs.

