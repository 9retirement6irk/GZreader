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

In the Bookshelf view the tab is a **Tactile Bento** board titled **Home Assistant**, combining widget-board cards with skeuomorphic controls:

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/pw-house-wall.png" alt="The House tab on a Paperwhite" width="300">

- **Header**: **Home Assistant** with indoor temperature, lights on, and entry security at a glance, plus **Edit** and **Refresh** buttons.
- **Climate hero & quick cards**: a black thermostat dial card with direct **−** / **+** buttons alongside 2×2 mini skeuomorphic cards for **Front door** (deadbolt), **Garage** (panelled door), **Porch** (wall toggle), and **Scenes** (quick circular buttons).
- **Rooms**: a featured room card (warm-tinted on a colour screen when lit, with an inline brightness bar and speaker play/pause strip) beside a **Rooms** card listing the other rooms with quick light toggles. The featured room also lists its other devices (thermostats, sensors, TVs…) as far as there's room; on a tall screen such as a Scribe's the board fills the screen. **Tap a room** to open its Bento view of dimmers (with colour gel swatches), switches, thermostats, sensors, locks, blinds, speakers, and TVs; **All on / All off** switches all lights in the room.
- **Scents**: a card at the foot showing your active fragrance and low-stock count (when Fragrance Cards are installed in Home Assistant).
- On a colour screen: a lit room or porch card is tinted warm; bulb indicators show the bulb's colour; a locked door or shut garage is green and an unlocked or open one red (amber while jammed); the thermostat's arc is orange while heating and blue while cooling.

Tap **Edit** (or hold the board) to show or hide individual **Board cards** or **Rooms and devices** directly from the House tab. The other views show a plain list. The tab refreshes every 30 seconds while it's open.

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
