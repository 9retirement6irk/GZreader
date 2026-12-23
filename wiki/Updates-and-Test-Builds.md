How GZreader updates itself, and how to try new things before they're released. Updating by hand and uninstalling: [Updating and uninstalling](Updating-and-Uninstalling).

## Updates

GZreader checks for a new release once a day. When there is one, the quick panel's **Updates** tile says **Update available**: tap it to install. You can also check in **Settings → General → Software update**, where the changelog is too.

- Updates only ever come from GitHub, over a checked connection.
- After an update, a **What's new** screen shows what changed.
- Releases are named for the day they came out, like **2026.11.29**.
- A device whose clock ran down sets it as soon as Wi‑Fi connects.

**On a touch screen** checking, downloading and installing show on a thin bar across the top of the screen, as printing and downloads do: "Updating to GZreader 2026.12.21 · 34% of 9.1 MB". You can go on reading under it, and **Stop** stops the download. Installing restarts GZreader, so it waits until nothing's open (Home or Downloads on screen): until then the bar says **ready · it installs at Home**. **Install** on the bar installs it straight away (an open book is closed the usual way first); a tap elsewhere on the bar puts it away, and tapping **Updates** brings it back. Kindles with keys show the download in a window, as before.

**When a check finds an update, on a touch screen,** the bar asks, instead of a window in the middle of the screen: "GZreader 2026.12.21 is available", with three keys.

- **Changelog** opens what's new in that version, and the version you have now, in a window under the bar. **Update** and **Cancel** stay in reach while you read it.
- **Update** downloads it, on the bar as above.
- **Cancel** puts the bar away. The **Updates** tile still says **Update available**.

The bar stays until you tap **Update** or **Cancel**, and you can go on reading under it. A book that finishes downloading says so on its own bar over it, and the question is back afterwards. A test build with a long name is asked about by its last part ("Test build d6819bd is available") when the whole name doesn't fit beside the keys. Kindles with keys get the question in a window, as before.

## Installing by itself

**Settings → General → Software update → Install updates automatically** (off unless you turn it on) installs updates without asking and restarts GZreader. It only does so while Home or Downloads is on screen with nothing open: never in a book, while something downloads or plays, or on low battery.

Automatic installation waits below 15% unless the device is charging. If the battery reading is missing or invalid, it waits and tries again. On Kindle, GZreader checks the battery gauge when the power service can’t give a reading. If both fail, the last percentage stays on screen until a fresh reading comes in.

## Test builds

**Settings → General → Software update → Test builds** gets new changes before they're released, over Wi‑Fi like a release. Their version looks like `2026.11.29-beta.d6819bd`. Turn it off to go back to releases.

Kindles without Wi‑Fi get test builds through the [sync page](Sync-with-a-Computer): tick **Test builds** there.

## Kobos and Nooks

They update over Wi‑Fi from the same update as Kindles. A new KOReader version needs the full package installed again.
