What GZreader sends its developer (only what you choose), and how to send a log when something goes wrong.

GZreader sends no usage statistics to the developer. Optional [hub sync](Device-Hub) stores sign-ins and personal feeds in sealed form. Shared Wi-Fi profiles use a separate household key. When the hub makes a [daily paper](Daily-Paper), it receives readable feed addresses for that request. AI features send the selected content to the AI service you or your household configured.

## Debug reports

- **Send debug reports automatically** (off unless you turn it on: Settings → Privacy and diagnostics, or the setup guide): when GZreader starts, how the last run ended, and its warnings, errors, freezes and crashes. Only while Wi‑Fi is already on.
- **Send to the developer**: the whole log once, with a note from you about what went wrong.

When GZreader restarts by itself to finish installing an update, that isn't reported as a crash. A crash report has the end of the crash log as GZreader left it, without the lines of the start after it.

Reports have GZreader's version, the device model and lines of the log, which can name a book or file. The reader filters common sign-in headers, cookies and API keys from reports, including older log lines. Review a saved log before sharing it publicly. Each device is named by a random ID, not its serial number.

## Diagnostic log

Slow input warnings distinguish gestures from keypresses and can identify the slowest event handler by source file and line. A slow task during book opening can include time spent loading and laying out the book. These timings include neither typed text nor book titles.

Diagnostic logging is on by default (Settings → Privacy and diagnostics). While it's on, the quick panel has a **Diagnostics** tile:

- **Send to the developer**: describe what happened, and the log goes to the developer in the background. On the Kindle 2 and DX it goes with the [next sync](Sync-with-a-Computer#sending-diagnostics-to-the-developer). It goes in parts: if the report server refuses one, the others still go, and GZreader says how many arrived. It mentions Wi‑Fi only when the server couldn't be reached. On a touch screen a thin bar across the top of the screen shows it being sent and which part it's at ("part 3 of 8"), as a download's bar does: **Hide** puts the bar away while the sending goes on, and the bar says when it's sent. A problem too long to fit on the bar is shown in the middle of the screen. Kindles with keys show messages, as before.
- **Send to a browser (QR code)**: download the log on your phone, to attach it anywhere (like a [GitHub issue](https://github.com/9retirement6irk/GZreader/issues)). If the page won't open, check the phone is on the same Wi‑Fi as the Kindle; on an iPhone, also let the browser use the local network (Settings → the browser → Local Network).
- **Save to the Kindle**: to copy it over USB.

Turn diagnostic logging off and GZreader writes nothing to its log.

## Where sign-ins are kept

Your settings are on the device's USB drive, but your sign-ins are kept on its own disk, where a computer you plug it into can't read them. Kindles without Wi‑Fi keep them on the sync page's file, locked with your PIN. With a [Device hub](Device-Hub), the hub keeps them locked so it can't read them either.

## Sites the daily paper asks

With the [daily paper](Daily-Paper) on, the device fetches the feeds you chose straight from their sites. The weather comes from your Home Assistant, or from [Open‑Meteo](https://open-meteo.com) with your town.

## Remote debugging

A freeze alert and the message when the Kindle responds again share an incident tag. If the app exits first, the watchdog reports that the session ended. This keeps workspace administrator access off the reader. An older ongoing alert can remain on the server until its administrator reviews it.

Debug reports go to the developer's report feed (releases and test builds separately). Off by default, and Kindles without Wi‑Fi never send them by themselves.

## The Kindle's system files are never changed

Newer Kindles check their system (the root filesystem) at every start, so a changed system file can keep one from starting. GZreader keeps everything of its own on the Kindle's drive, in `/var/local` and in temporary folders, and it has a guard for anything that runs inside it, including plugins and patches you add yourself:

- From the moment GZreader starts on a Kindle, an attempt to write, remove, rename or create something in the system (`/etc`, `/usr`, `/opt`, `/lib`, `/bin`, `/sbin`, `/app`, and anything else on the root filesystem) is refused, also through a link that points there.
- Commands that would make the system writable (`mntroot rw`, `mount -o remount,rw /`) or that name a system file as their target (`rm`, `mv`, `cp`, `mkdir`, `chmod`, `sed -i`, `>` and the like) aren't run.
- Each refusal is written to the log (`root filesystem guard: refused …`, with the path), so Diagnostics shows what tried. If something outside GZreader has made the system writable, the log says that too; GZreader doesn't remount it.

Reading system files and running the Kindle's own programs work as before. The guard covers what Lua code does; it can't see inside a native library or a shell script once that runs, so it catches mistakes rather than determined code.

