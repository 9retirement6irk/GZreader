The **House** tab shows your [Home Assistant](https://www.home-assistant.io) rooms, so you can switch lights, thermostats, locks, garage doors, speakers, TVs and scenes from your e-reader. GZreader talks to Home Assistant directly over your Wi‑Fi. Not on the Kindle 2 and DX (no Wi‑Fi).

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

On a touch Kindle, **House** is one continuous board. On a Scribe, the room grid can expand to two columns beside the featured room. The thermostat and quick controls adjust to make space. If you have more rooms or devices than fit, swipe up to see the rest. Kindles with keys keep their page buttons.

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/scribe-house-board.png" alt="One House board with a featured room and two columns of room switches on an emulated Scribe" width="360">

- The header shows the indoor temperature, how many lights are on, whether the entry is secure, and when the board last refreshed.
- Use **−** and **+** to adjust the thermostat. The smaller cards control the front door, garage, porch and scenes.
- The **featured room** has direct light and speaker controls. Tap a brightness segment to set 20%, 40%, 60%, 80% or 100%.
- Tap a **room name** to open its devices. Tap the switch beside it to turn all its lights on or off. Inside the room, use **All on** or **All off** for the same action.
- The **Scents** card shows active fragrances and low stock when Fragrance Cards are installed in Home Assistant.
- On colour screens a lit room or porch has a warm tint, bulbs show their colours and the dial turns orange for heating or blue for cooling. A locked door or shut garage shows green, an unlocked or open one red, and a jammed one amber.

### Editing the board

Tap **Edit** or hold the board. On a touch Kindle, changes save as you make them. Switches in the editor only change visibility. Your lights and other devices stay as they were.

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/scribe-house-edit.png" alt="House editor with card switches, a featured room picker and room device counts" width="360">

- Under **Board cards**, use a switch to show or hide a card. Tap the name **Featured room** to choose how the board picks it.
- Under **Rooms and devices**, each room shows how many of its devices are visible. Use the switch to hide or show the whole room. Tap its name to choose individual devices. Hiding a room keeps your choices.
- Tap **Back** to keep editing or **Done** to return to House.

### The featured room follows you

**Edit → Featured room** chooses which room the big card shows:

- Choose **Follow me** and pick a **Room sensor**, a Home Assistant sensor whose state is the name of the room you're in (your phone's room sensor from Bermuda, ESPresense or the like). GZreader lists the sensors and helpers that name one of your rooms right now, or you can type an entity ID such as `sensor.phone_room`. The card then shows that room and says **You're here**; the room you left moves into the **Rooms** card. It changes once you've been in a room for a minute, or at once with **Wait a minute before switching rooms** unticked. **When away or unknown** is the room shown when the sensor says away, unknown, or a room that's hidden.
- Under **Always the same room**, tap the name of the room you want.
- **Automatic** picks the first room with a light or speaker.

The sensor is read with everything else, every 30 seconds while the tab is open, so the card can take up to half a minute (plus the minute's wait) to catch up.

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
