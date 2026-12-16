The **House** tab shows your [Home Assistant](https://www.home-assistant.io) rooms, so you can switch lights, thermostats, locks, garage doors, speakers, TVs and scenes from your e-reader. GZreader talks to Home Assistant directly over your Wi‑Fi. Not on the Kindle 2 and DX (no Wi‑Fi).

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/pw-house.png" alt="The House tab on a Paperwhite" width="300">

The Kindle keeps a copy for the next visit. Changes are saved immediately. When nothing changes, the saved time is updated every ten minutes while the tab refreshes.

## Turning it on

1. Connect in **Settings → Accounts and services → House** (below).
2. Tick **House tab** there.

## Connecting

You need your Home Assistant address and a **long-lived access token**: in Home Assistant, your profile → **Security** → **Long-lived access tokens** → **Create token**.

- **Connect with QR code**: paste the address and token on your phone.
- **Find Home Assistant on this Wi‑Fi**: GZreader finds the address; you type the token.
- **Connect by typing**.

Use an **administrator's** token to see your rooms. Another user's token still works, grouped by kind instead.

## What the tab shows

In the Bookshelf view the tab is a wall of fittings:

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/pw-house-wall.png" alt="The hallway on a Paperwhite" width="300">

- The **hallway** has the home's thermostat, locks and garage doors, and a plate for each room showing its lights, temperature and what's playing.
- **Tap a room's plate** to open it: switches, dimmers, thermostats, sensors, locks, blinds, speakers and TVs, each drawn as itself. **All lights** turns a room's lights on or off.
- On a colour screen: a lit lamp shows its bulb's colour; a locked door is green and an unlocked one red (amber while it's on its way or jammed); the garage door's lamp and a door or window contact's lamp are green closed and red open; a room with a light on has a warm plate.
- **Scenes** are keys on a keypad.

Tap a fitting to switch it or open its controls. The other views show a plain list. The tab refreshes every 30 seconds while it's open.

### Speakers and TVs

The 30-second refresh continues with a device control panel open. Changes made elsewhere, such as speaker volume, light brightness or a thermostat target, appear on that panel.

Tap a speaker or TV for play, pause, next, volume, shuffle and repeat. On a [Music Assistant](https://www.music-assistant.io) player, **Choose music…** lets you pick a playlist, album, artist or radio station, or search (needs an administrator's token).

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/pw-house-speaker.png" alt="A speaker's buttons" width="300">

## Settings

**Settings → Accounts and services → House**:

- **House tab**: on or off.
- **Rooms and devices**: hide rooms or single devices.
- **Ask before unlocking or opening**: on by default.
- **Disconnect**. (Delete the token in Home Assistant too.)

## Privacy

The token stays on the device and is never logged. The log only says what was switched and when.
