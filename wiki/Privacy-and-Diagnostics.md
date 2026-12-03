What GZreader sends its developer (only what you choose), and how to send a log when something goes wrong.

Passwords, tokens and your Wi‑Fi network's name stay on the device and are never written to the log. GZreader sends no usage statistics. Servers see only that the request comes from GZreader and which version.

## Debug reports

- **Send debug reports automatically** (off unless you turn it on: Settings → Privacy and diagnostics, or the setup guide): when GZreader starts, how the last run ended, and its warnings, errors, freezes and crashes. Only while Wi‑Fi is already on.
- **Send to the developer**: the whole log once, with a note from you about what went wrong.

Reports have GZreader's version, the device model and lines of the log, which can name a book or file. Each device is named by a random ID, not its serial number.

## Diagnostic log

Diagnostic logging is on by default (Settings → Privacy and diagnostics). While it's on, the quick panel has a **Diagnostics** tile:

- **Send to the developer**: describe what happened, and the log goes to the developer in the background. On the Kindle 2 and DX it goes with the [next sync](Sync-with-a-Computer#sending-diagnostics-to-the-developer).
- **Send to a browser (QR code)**: download the log on your phone, to attach it anywhere (like a [GitHub issue](https://github.com/9retirement6irk/GZreader/issues)). If the page won't open, check the phone is on the same Wi‑Fi as the Kindle; on an iPhone, also let the browser use the local network (Settings → the browser → Local Network).
- **Save to the Kindle**: to copy it over USB.

Turn diagnostic logging off and GZreader writes nothing to its log.

## Where sign-ins are kept

Your settings are on the device's USB drive, but your sign-ins are kept on its own disk, where a computer you plug it into can't read them. Kindles without Wi‑Fi keep them on the sync page's file, locked with your PIN. With a [Device hub](Device-Hub), the hub keeps them locked so it can't read them either.

## Sites the daily paper asks

With the [daily paper](Daily-Paper) on, the device fetches the feeds you chose straight from their sites. The weather comes from your Home Assistant, or from [Open‑Meteo](https://open-meteo.com) with your town.

## Remote debugging

Debug reports go to the developer's report feed (releases and test builds separately). Off by default, and Kindles without Wi‑Fi never send them by themselves.
