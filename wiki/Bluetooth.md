Bluetooth headphones and speakers, on the Kindles that have Bluetooth: the Kindle 8th generation and later, Oasis, Paperwhite 4 and newer, Scribe and Colorsoft. (Kobos and Nooks don't have it in GZreader.)

## Settings → Audio → Bluetooth

- **The tick** turns Bluetooth on or off.
- **Tap the row** to open **Bluetooth devices**. The Kindle searches for about ten seconds and lists what it finds.
- **Tap a device** to **Pair** it (put it in pairing mode first), **Connect**, **Disconnect** or **Forget** it.

Devices paired here are paired in Amazon's own settings too. Like Amazon's settings, it pairs audio devices; a device that asks you to type a code may not pair.

## Remotes and controllers (page turners, game pads, keyboards)

Pairing one of these the first time asks to make a one-time change to the Kindle's system files (it's what lets their buttons reach GZreader), then to restart. After that, a remote that connects offers **Map buttons** to give its buttons actions.

While that change is in place, **Undo remote and controller setup** is at the foot of Bluetooth devices: it takes the change out and restarts the Kindle. (Remotes and controllers then need setting up again.)

If **Kindle HID Passthrough** is installed on the Kindle, it and GZreader's Bluetooth can't both handle remotes. GZreader asks once at start which to keep: **GZreader's Bluetooth** uninstalls the passthrough and restarts the Kindle (pair your remotes again afterwards); **HID Passthrough** keeps it, and GZreader then leaves remotes and their buttons to it.

## The quick panel's Bluetooth tile

Tap it to turn Bluetooth on or off; hold it to open Bluetooth devices. While headphones or a speaker are connected, the quick panel also has a volume slider.

## What GZreader plays over it

Audiobooks, music and read aloud. → [Audiobooks and read aloud](Audiobooks-and-Read-Aloud#on-kindles-with-bluetooth-scribe-paperwhite-5-and-newer), [Music](Music)

Device names and addresses are never written to the log.

## Playing on your house's speakers (Music Assistant and ToothSpin)

With [Music Assistant](https://music-assistant.io) and [ToothSpin](https://github.com/eknoes/toothspin) (a Bluetooth receiver for it) in your house, a Kindle that plays over Bluetooth can play on any of Music Assistant's speakers.

1. **Pair the Kindle with ToothSpin** as you would with headphones (Settings → Audio → Bluetooth). ToothSpin then gives the Kindle an input in Music Assistant, named after the Kindle and ending "(Bluetooth)".
2. **Connect GZreader to Music Assistant:** Settings → Accounts and services → Music → **Speakers (Music Assistant)** → Connect by typing, or on the phone setup page's **Music** tab, under Speakers (Music Assistant). It asks for Music Assistant's address (for example `homeassistant.local:8095`) and a long-lived token (in Music Assistant: Settings → your profile → Long-lived access tokens). The token is long: the [device hub](Device-Hub) can send it to the Kindle instead (a person's page → Music → Speakers (Music Assistant)).
3. **Play something** (music, an audiobook, read aloud or a narrated book) with the Kindle's Bluetooth connected to ToothSpin. The quick panel now has an **Output** tile.
4. **Tap Output** and choose a speaker. Music Assistant plays the Kindle's sound there; the tile then says where ("Output: Bedroom"). Choosing another speaker moves it; **Stop on the speakers** ends it.

The first time, if Music Assistant has several Bluetooth inputs and GZreader can't tell which is this Kindle (one with "Kindle" in its name is taken), it asks. Change it later in the same box (**This Kindle is: …**) or in Settings → Music → Speakers (Music Assistant).

Good to know:

- The sound goes Kindle → Bluetooth → ToothSpin → Music Assistant → the speaker, so it reaches the speaker a moment later than the page.
- One speaker at a time from the Kindle. Group speakers in Music Assistant itself and choose the group.
- The Output tile only shows while something of GZreader's plays, Bluetooth is connected and Music Assistant is signed in. It can be hidden with the other tiles (Settings → Home and tabs → Quick panel).
- Music Assistant 2.10.7 or newer is what ToothSpin needs.

