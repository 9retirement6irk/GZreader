The **device hub** is a small server you run yourself, for a household with several GZreaders. Your devices check in to it, and from its web page you can:

- see every device: its name, when it was last seen, its model, version and battery.
- keep each person's **sign-ins** (books, notes, photos, music, recipes, house, calendars, AI) in one place, so every device signs in by itself.
- keep the **daily paper** and the **game board** the same on all of a person's devices.
- play puzzles, board games and card games with household members and invited guests on a Kindle or in a browser.
- share Wi-Fi networks, set up an AI service and preview a daily paper for each person.
- turn on automatic updates for each device.

It's optional: GZreader works the same without one. Kindles without Wi‑Fi (the Kindle 2 and DX) can't join.

## Running it

The hub is a Docker image, with its data in one folder:

    services:
      gzreader-hub:
        image: ghcr.io/9retirement6irk/gzreader-hub:latest
        restart: unless-stopped
        ports:
          - "127.0.0.1:8377:8377"
        volumes:
          - ./data:/data
        environment:
          HUB_BASE_URL: https://hub.example.com

Open the address: the first visit asks you to make the administrator's account.

To give the hub your household's own name at the top of every page, add `HUB_NAME: The Anderson library` (any name, 60 characters at most).

To try changes before they're released, use the `beta` tag instead of `latest`, and put your devices on [test builds](Updates-and-Test-Builds) too. Back up `/data` first: a test build can change the database.

### Keeping the image up to date

The image is Python's own Alpine image with its system packages brought up
to date when it's built, and without pip (the hub installs nothing). Each
image is scanned for known vulnerabilities before it's published, and the
images are built again every week, so fixes in Alpine, OpenSSL and the like
arrive without waiting for a change to the hub: `latest` every Monday,
`beta` with the first test build of each week. A scanner (Arcane's, say)
will still find a vulnerability now and then that was published after the
last build; redeploying after the next weekly build picks up its fix.

### Behind a reverse proxy

The hub expects a reverse proxy in front of it for HTTPS, with a real certificate (Caddy gets one by itself). **Kindles only talk to a hub over HTTPS** and check its certificate: a hub at an `http://` address, or with a self-signed certificate, can't be joined. Set `HUB_BASE_URL` to the address people and devices will use. With Caddy:

    hub.example.com {
        reverse_proxy 127.0.0.1:8377
    }

It can also live under a path (`HUB_BASE_URL: https://example.com/hub`). Your devices have to be able to reach that address. Don't put a sign-in wall in front of `/api/`: devices sign in with their own token.

Each device signs every request with its token instead of sending it, and the hub signs its answers back, so a device only takes answers from the hub it joined. A device that joined a hub at an `http://` address before this stops checking in and says why: leave the hub on it and join again with the `https://` address.

### Signing in with your identity provider (OIDC)

Add a client at your provider (Authentik, Pocket ID, Authelia, Keycloak…) with the redirect URI `<HUB_BASE_URL>/oidc/callback`, then set:

| Setting | What |
|---|---|
| `HUB_OIDC_ISSUER` | your provider's issuer address |
| `HUB_OIDC_CLIENT_ID`, `HUB_OIDC_CLIENT_SECRET` | the client's id and secret |
| `HUB_OIDC_NAME` | the button's words: "Sign in with *name*" |
| `HUB_OIDC_ADMIN_GROUP` | optional: members of this group are managers |
| `HUB_PASSWORD_LOGIN` | `off` to allow single sign-on only |

Already have an account with a password? Sign in with the password, then on the **Devices** page press **Link …** to use single sign-on for the same account.

A first sign-in with single sign-on takes your name from the provider. When a manager renames you on the hub (Users → the person's page → Account → Rename), the hub keeps that name: later sign-ins don't put the provider's name back. Your email still follows the provider.

If sign-in fails, the page gives the provider's reason. Usually the client secret is wrong, or the redirect address isn't exactly `<HUB_BASE_URL>/oidc/callback`.

## The hub's page

Tabs at the top: **Users**, **Devices**, **Games**, **AI**, **Activity** and **Customization**, then the **padlock** (managers) and Sign out. The page is dressed like a reading nook, as the GZreader website is: your services are notes pinned on a cork board, everyone else is a library card, a person's page is a card file with a notepad, and the padlock is a brass one. It follows your computer's dark mode.

- **Users** has a card for each person. Yours shows your Kindles (green dot: has its key; orange: waiting; grey: hasn't sent one) and a tile for each service: ✓ kept at the hub, + not set.
- Tap a card or a tile for that person's page: **Kindles**, the services, **Daily paper** and **Account** down the side.
- The **padlock** locks and unlocks the sign-ins. Tap it for the passphrase (or **Lock**), every Kindle and whether it has its key, and **Look for new Kindles**. It stays unlocked while you move around; saving a form locks it again.

### On your phone's home screen

The hub's pages can be added to a phone's or tablet's home screen as an app: it gets the GZ icon, opens in a window of its own without the browser's address bar, and starts at **Games → Play**.

- **iPhone or iPad (Safari):** open the hub, tap **Share**, then **Add to Home Screen**.
- **Android (Chrome):** open the hub, tap the **⋮** menu, then **Add to Home screen** or **Install app**.
- **A computer (Chrome or Edge):** the install icon at the end of the address bar.

If you were signed out, you sign in and land on Play. Someone without a Kindle can do the same from the **/join** page: their icon opens at /join, which takes them back to their games. When the phone can't reach the hub, the app says so with a **Try again** button; it keeps nothing of the hub's pages on the phone.

This needs the hub on **https** (see Behind a reverse proxy). Over plain http a phone only saves a bookmark, which opens in the browser.

## Devices: every Kindle at a glance

The **Devices** tab lists every Kindle that's joined the hub, one card each. A manager sees everyone's (with whose it is); a member sees their own.

- **When it was last seen.** A green dot and **On now** if it checked in within the last 10 minutes; otherwise "Seen 5 hours ago", **Not seen for 9 days** (three days or more), or **Never checked in** for one that joined and hasn't come back. A Kindle checks in when its Wi-Fi comes up, every half hour while it's awake with Wi-Fi on, and when it starts or wakes (turning Wi-Fi on for it after 6 hours without one), so one that's asleep or switched off isn't "on".
- **Battery and storage** as bars (red when low), its **model**, **GZreader version** and **firmware**.
- **Behind** marks a Kindle whose GZreader is older than the newest one among the hub's Kindles. Test builds count as the version they're built on.
- Whether updates are automatic, its last backup, whether it has its key, and anything it's been asked to do that hasn't happened yet.
- The same marks as its card (low battery, nearly full, not seen for), and **error in its log** or **warning in its log** with how long ago; hover for the line.

At the top: how many Kindles, how many are on now, seen today, want a look, and behind. **Want a look** and **Not seen today** filter the list; the ones that want a look always come first. Tap a Kindle for its card on its person's page, where you rename it, ask it to update, restart or back up, or remove it. The page doesn't refresh on its own: tap **Refresh**.

## How each Kindle is

Each Kindle's card (a person's page → **Kindles**) shows how it was at its last check-in: battery and storage as bars, free memory, its firmware, how long it's been on, and the **last warning or error** in its GZreader log (tap to read it). The log line is the same one in the Kindle's own log, already without passwords, tokens or Wi-Fi names, cut to 200 characters.

A card is marked when it wants a look: **low battery** (15% or less, not charging), **nearly full** (less than 200 MB free) and **not seen for** three days or more. The marks show on the Users page's Kindle rows too.

## Asking a Kindle to do something

Under each Kindle's card, **Ask it to**: **Install update**, **Restart GZreader** or **Take sign-ins again**. The Kindle does it after its next check-in, which happens when its Wi-Fi comes on (and at most every half hour while it's on), so it can take a while for a Kindle that's asleep.

- An update or a restart never interrupts: it waits until Home (or the Downloads tab) is on screen, as installing updates automatically does. An update also waits for downloads and playing to finish and for some battery. **Install update** works even when automatic updates are off for that Kindle.
- The card lists the last few actions: waiting for its next check-in (with **Take back**), sent to it, done (with what the Kindle said, "already up to date (2026.11.30)", say), or didn't work. Each is in the Activity log too.
- Pressing a button twice asks once.

## Home Assistant

Managers can let [Home Assistant](Home-Assistant-Integration) in. Make a token in the **Home Assistant** card at the bottom of **Devices**; the hub shows it once, and lists each token with when it was last used and a **Remove** button. With a token, Home Assistant reads every Kindle's battery, storage and check-ins and each person's games. It can also send notifications, which each Kindle shows at its next check-in (listed on its card as **Notification**), and press the same buttons as **Ask it to**.

## Backups of each Kindle

A Kindle can back itself up to the hub: **GZreader's settings and game progress, KOReader's settings, your reading statistics and the vocabulary builder**. Not your notes, drawings or highlights (Memos, the drawing service and BookOrbit or Grimmory keep those), and not the Kindle's sign-ins or its place on the hub.

- **How often:** on the Kindle's card, **Back up to the hub**: Off, Every day or Every week (or on the Kindle: Settings → Accounts and services → Device hub → Backups). It's made after a check-in once the last one is that old, and only when no book is open.
- **Now:** **Back up now** under the card (done after its next check-in), or **Back up now** on the Kindle.
- **Sealed:** it's sealed on the Kindle with that person's key before it leaves, like their sign-ins: the hub keeps it but can't open it, and only that person's Kindles can take it. So a Kindle needs its key (unlock the padlock once) before it can back up.
- **Taking one:** on a Kindle, Device hub → Backups → **Take a backup…**, pick one of your Kindles' backups. GZreader's settings and game progress, the reading statistics and the vocabulary builder are replaced by the backup's; KOReader's settings too when it's the same model (from another model only GZreader's own, so the screen and light stay this Kindle's). The Kindle keeps its own sign-ins and its place on the hub, and GZreader restarts. The replaced statistics are kept beside the new ones (`statistics.sqlite3.before-backup`).
- **Kept:** the last 5 of each Kindle (`HUB_BACKUPS_KEEP`), also after the Kindle is removed (so a new one can take its backup), until you delete them under the person's Kindles. They go when the person is removed. Backups are files in the hub's `/data/backups`.
- **Size:** a backup bigger than the Kindle's free memory allows leaves the reading statistics out and says so. The hub takes up to 64 MB (`HUB_BACKUP_MAX_MB`).

## Backing up the hub itself

The hub copies its own database **each night at 03:00 UTC** into its `/data/backups/hub` folder and keeps the **last 7**. A manager sees them on the **Users** page under everyone's cards (**This hub's database**), can **Download** one to keep somewhere else, and can **Make a copy now** (before updating the hub, say).

- A copy holds the accounts (passwords only as hashes), the Kindles, the sealed sign-ins and feeds, the game server's games and the activity log. Kindle backups are separate files in `/data/backups`.
- To change when or how many: `HUB_DB_BACKUP_HOUR` (0–23, UTC, or `off`) and `HUB_DB_BACKUPS_KEEP`.
- Copies are made with SQLite's own backup, so they're whole even while the hub is busy, and each is checked before it's kept.
- Downloading one is a line in the Activity log.

**To put one back:** stop the hub's container, copy the file over `data/hub.sqlite3` (and delete `hub.sqlite3-wal` and `hub.sqlite3-shm` beside it if they're there), then start it again. Kindles keep working with it: their tokens and keys are in the copy. A Kindle that joined after the copy was made has to join again.

Backing up the whole `/data` folder (with your usual backups of the Proxmox host or VM) also keeps the Kindle backups and the copies.

## Activity: what happened on the hub

The **Activity** tab lists what happened, newest first: sign-ins (and failed ones), people added, renamed or removed, passwords set, Kindles joining, leaving, renamed or moved, keys handed to Kindles, and sign-ins saved or removed at the hub or sent from a Kindle. Lines worth a look (a failed sign-in, a Kindle joining, a key handed over, someone made a manager) are marked in red.

- A manager sees everyone's, with the address each came from, and can show one person's. Everyone else sees only what was done by them or to their account and Kindles.
- It never holds a password, a code, a token or what's in a sign-in: names, Kindle names and service names only. A user name typed at the sign-in page is kept only when it's someone's, so a password typed into the wrong box stays out.
- Failed sign-ins and wrong codes are kept to 30 lines in ten minutes, so a stranger can't fill it.
- Lines are kept a year. To keep them longer or shorter, set `HUB_ACTIVITY_DAYS` (in days, a week at least).
- Behind a reverse proxy, the address is the one your proxy puts last in `X-Forwarded-For` (Caddy and nginx do), believed only when the request came from a private address.

## Wi‑Fi networks every Kindle shares

Every Kindle on the hub shares the Wi‑Fi networks saved on it, whoever's Kindle it is: a network saved on one (in its own Wi‑Fi settings, or on its [setup page's Wi‑Fi tab](Wi-Fi#add-a-network-from-your-phone)) is saved on all the others at their next check‑in, and a changed password reaches them too. A network forgotten on a Kindle comes off the hub's list; the other Kindles keep theirs.

The list is sealed with the **household key**, which the hub can't open. A manager's browser makes that key the first time the padlock is opened on the hub's page, and seals it for each person under their own key, so each Kindle opens it with the key it was handed. Someone added later gets it the next time the padlock is opened.

**Users** has a **Wi‑Fi networks** card under the people. With the padlock open it lists the networks (names only), and a manager can **Add a network** (its name and password; the same name replaces one, which is how a password is changed) or **Remove** one. Removed there, the Kindles that have it keep it, but it isn't given out again. Each change is in the Activity log, never a name or a password.

On a Kindle, **Settings → Device hub → Share Wi‑Fi networks** turns it off for that Kindle. More in [Wi‑Fi](Wi-Fi#every-kindle-on-your-hub-shares-its-networks).

## People: the household

On **Users** a manager adds the household (the last card):

- **Add a user** with a user name. A password is optional: a child can have devices without signing in.
- With single sign-on, use the user name your provider has for them.
- A person's **Account** has rename, manager or member, password and remove.
- **Managers** see and manage every device. **Members** see their own page.

### Removing a game guest

Open **Users → Guest profiles** or follow **Guest profiles** under **Games → Players**. Managers see every guest and who invited them. Members see only their own guests. The computer and household accounts stay off this list.

Choose **Remove guest → Confirm removal** to cancel pending invitations, disable the guest’s links and free up their name. If they’re playing, finish or close those games first. The profile links to any of those games you can open.

## Adding a device

1. In the hub, press **Add a Kindle** on the person's card. It shows a code (good for 15 minutes).
2. On the device: **Settings → Accounts and services → Device hub** → **Connect by typing** (or **Connect with QR code** to use your phone). The setup guide offers it too.
3. Enter the hub's address and the code.

The device checks in at most every 30 minutes: when Wi‑Fi comes on, every 30 minutes while it's awake with Wi‑Fi on, and when it starts or wakes up. At start or on waking, if its last check-in is over 6 hours old, it turns Wi‑Fi on for one by itself (quietly, and not when Wi‑Fi is set to Off). A Kindle that's asleep, switched off or out of battery doesn't check in. **Check in now** does it at once. You can rename it on the device or in the hub.

## Credentials: sign-ins kept for each person's devices

A person's page keeps their sign-ins (unlock the padlock first): Books (Grimmory or BookOrbit), Notes, Photos, Music (Plex), Recipes, House, Calendar (an account and calendar links) and AI keys. Each of their devices signs in by itself at its next check-in. AI can have a key for Claude and one for an OpenAI-compatible service at once: a device uses the one you changed most recently on the hub, and you can still pick the other on the Kindle. BookOrbit's and Immich's forms say what the API key needs, where to make it and what to tick: see [BookOrbit](BookOrbit#the-api-key-what-to-tick) for BookOrbit; Immich's needs album.read, asset.read and asset.view (or all permissions), and user.read if you want the Kindle to show whose key it is.

**The hub can't read them.** They're locked in your browser with a **vault passphrase** you choose the first time. If you lose it, nobody can open them, not even the hub: you'd enter the sign-ins again.

- **Unlock with a passkey** instead of typing the passphrase: unlock once with the passphrase, then in the padlock under **Your passkeys** name it (for example "Will's phone") and press **Add a passkey**. Your browser asks for your phone, computer or security key. From then on the padlock has **Unlock with a passkey**.
  - The hub still can't read anything. Your passkey works out a secret on its own device that never reaches the hub, and that secret unlocks the vault in your browser.
  - Each manager has their own passkeys (up to 10). Remove one with its **×**: the passphrase and your other passkeys still work.
  - Keep the passphrase somewhere safe. It's what opens the vault if every passkey is lost.
  - The passkey's device has to support this (PRF): recent iPhones, Android phones, Windows Hello, password managers such as 1Password or Bitwarden, and newer YubiKeys do. If yours doesn't, the hub says so and nothing is added.
  - Single sign-on can't unlock the vault. The hub sees the sign-in, so whatever it unlocked, the hub could unlock too.
- **Plex**: press **Sign in with Plex** and sign in in the window that opens.
- **Music Assistant** (under House, beside Home Assistant: each has its own sign-in, keep one or both): its address and a long-lived token. It isn't for the House tab or for music to play: it lets a Kindle that plays over Bluetooth, through ToothSpin, send its sound to one of Music Assistant's speakers ([Bluetooth](Bluetooth#playing-on-your-houses-speakers-music-assistant-and-toothspin)).
- **PinePods** (under Podcasts): its address and an API key (in PinePods: Settings → API keys), for the [Podcasts](Podcasts) tab. Devices that take it are signed in to PinePods, and the Podcasts sign-in on them is then the hub's to change.
- **A new device** gets its key only when you hand it over: unlock the padlock, press **Give it the key…** next to the Kindle, and check that the key name shown matches the one on the Kindle (Settings → Accounts and services → Device hub → This device's key). Only then press **It says …**. If it doesn't match, someone else may have used that Kindle's code: press **No: don't** and remove that Kindle. Until it has its key, a device has nothing to open; **Check in now** on it tells you.
- **A Kindle lost, or in someone else's hands?** Remove it under the person's **Kindles**, then on their **Account** press **Make a new key…**. Everything of theirs is locked again under a new key in your browser, and each of their Kindles needs the key again (handed over as above). The lost Kindle can't open anything kept from then on. It still has what it had already taken, so change that person's passwords on the services too.
- **Already signed in on a device?** Settings → Accounts and services → Device hub → **Send sign-ins to the hub** sends them to the hub, locked. (Grimmory passwords can't be sent: type that one on the hub.)
- A service the hub signed in says **Managed by hub** on the device. Change it at the hub, or turn off **Sign-ins from the hub** on the device.

### Members: their own services

A member (someone who isn't a manager) sees the same sections on their own page: Books, Notes, Photos, Recipes, House, Calendar, Music, Podcasts and AI, each with a dot (green: connected).

- **What's connected**: each section lists what their Kindles say they're connected to (for example "Sean's Kindle: BookOrbit · sean · books.example.com"), and whether a sign-in is kept at the hub for them.
- **Connecting one themselves**: each section has the service's form (the other kind of Books under **Or Grimmory**). They fill it in and press **Send to my Kindles**.
  - What they type is locked in their browser for their own Kindles' keys. The hub can't read it, and keeps it only until the Kindle takes it.
  - Each Kindle connects at its next check-in, once Home is on screen. Its card under **Kindles** shows **Connect BookOrbit**, sent to it, then done or why not, and the Activity log says so too.
  - A Kindle that has the person's key (handed over by a manager) also keeps it at the hub, locked, so their other Kindles and new ones get it too.
  - Connecting again replaces what the Kindle had.
  - A Kindle has to have checked in once since joining (it sends its key then). Calendar links are added on the Kindle's setup page or by a manager.

The page needs HTTPS (passkeys too, and the hub's address must be a name, not a bare IP address). Passkeys belong to that address: if the hub moves to another one, add them again. Each device's key has a short name (like `16C0-6010`) shown on the hub and on the device: if they match, it's the right device.

## AI: one key for the household

The hub can hold one AI key for everyone, so no Kindle needs a key of its own. Managers set it up on the hub's **AI** tab:

1. Choose the service: **Claude**, or a service that speaks OpenAI's Chat Completions API (give its address).
2. Type the model (Claude's default is `claude-haiku-5-5`) and paste the key.
3. Tick **Kindles ask through the hub** and **Save**.

At their next check-in the Kindles on the hub use it for everything that uses AI: handwriting, Explain and Translate, the dictionary, flashcards, pen pals and the daily paper's AI edition. On the Kindle it shows as **Your hub's AI** under Settings → Accounts and services → AI. Someone can still choose their own key there, and turning the hub's AI off goes back to it.

While it's on, everyone's page on the hub shows their AI as connected: a green dot by **AI**, and at the top of its section "Connected through the hub's AI" with the model, and what they've spent this month against their limit. Once their month's limit (or the household's) is reached, the dot turns amber and says their Kindles can't ask until the month changes. A key of their own can still be kept for them below it (a member: "A key of your own instead").

The key stays on the hub (in a file of its own in the data folder, not in the database). Or set `HUB_AI_KEY` in the hub's environment and it's used instead.

The **AI** tab shows what was used this month, in the last 30 days, or for everything kept:

- what was spent against the household's limit, and about where the month will end at this pace;
- how many requests and tokens, how many were answered, why the others weren't (busy, refused key, took too long), and how long an answer usually takes;
- spending by day (by month for everything kept), a colour for each person;
- each person with their Kindles: what they spent, and this month against their own limit;
- what it was for (handwriting, Explain and Translate, the dictionary, flashcards, pen pals, the daily paper…);
- the latest requests: when, who, which Kindle, what for, tokens and cost. **Only those that didn't work** narrows the list to failures.

**Settings** (the button at the top, managers only) turns it on or off and sets the service, the model, the key (who set it and when shows; never the key), the limits and the prices. **Try it** asks the service for one word with what's saved and says whether it worked.

What was asked and answered is never kept. The cost comes from the prices on the page: Claude's are Anthropic's list prices from December 2026, and you can change them or add another model's. Check them against your bill.

**The service's models**: with a key saved, the hub asks the service for its list of models, and the **Model** picker offers them with what a million tokens cost, in and out. For Claude, the prices are Anthropic's list prices, matched by each model's name; an OpenAI-style service's are its own when it gives them (OpenRouter does), and otherwise **price not known** (add one under **Prices**). The list is looked up again when the service, its address or the key changes, once a day when Settings is opened, and with **Look up its models again**. Models the service is retiring are grouped as **Older**. A price set under **Prices** is used instead of the list's.

**Model for the paper** (under **Daily paper summaries**) is the model everything the hub's AI writes for the [daily paper](Daily-Paper) uses: the summaries, the order, the stories it picks and its own sections. Pick one from the same list, or keep **The hub's model**; a cheaper one is usually enough. The same picker is on **Customization → Daily paper** under **The AI editor**.

**Monthly limits** (in dollars): one for the household (everyone together) and one for each person. Past the household's, every Kindle says so; past a person's, their Kindles do, until the month changes (UTC). With the box ticked, the Activity tab notes it once a month when someone, or the household, reaches 80% of their limit (the hub doesn't send email). Members see their own use on the AI tab, but not the settings.

## The daily paper and the game board, the same everywhere

With nothing to set up, a person's devices share:

- **the game board**: games in progress (pick up a crossword on another device), the history and achievements;
- **the daily paper**: on or off, the feeds and the paper's settings. **Daily paper** on each person's page changes them. Your own feeds are locked like a sign-in for the other Kindles.

The hub also **makes the paper** each Kindle reads: see [Made on the hub](Daily-Paper#made-on-the-hub). For that a Kindle sends it the feeds, your own included, readable, when it asks for its paper (not at check-in), and only while the hub makes papers.

Each device brings its changes when it checks in and takes the others'. If you played on two devices in between, nothing is lost.

## Computer games

For puzzles that offer **Race the computer**, you see a fixed time to beat before you start. Word Search Race and Crossword Race use points instead. Each help adds 30 seconds to your time. On Kindle, choose the same option again to resume the offline trial. A themed puzzle uses the theme of your solo game.

Open a game and choose **Against the computer** on the hub’s Play page or on the Kindle. On a Kindle this works offline. Mancala, Mosaic, Battleship and Word Tiles use their existing local opponents. Install the Word Tiles dictionary before going offline. Offline saves stay on that Kindle. Choose **Continue with computer** in the same menu to return to a practice table.

For Word Search Race, Hive Together, Co-op Crossword and Mahjong Turns, first open Word search, Spelling Hive, Crossword or Mahjong. In Crossword choose Co-op for a teammate or Race for an opponent. Hive offers both options together. **With the computer** gives you a partner who adds an answer after each of yours. **Against the computer** awards a point per answer. The computer searches every 35 seconds, or every 18 seconds in Word Search Race.

The offline version of Property Lane is a short 15-round game scored by cash and sites. Category Rush uses three untimed rounds. Offline Five Letters gives both players the same word. In Hangman, hide a word for the computer. In Bingo, both cards mark automatically. The Hub uses its regular game rules and keeps computer rooms private.

## Games with each other

People on the same hub can play [Bingo, Mosaic, Mancala, Word Tiles, Hangman, Battleship and Five Letters](Game-Board#playing-with-people-on-your-hub) together, each on their own device. The game's rules are on the devices; the hub keeps who's playing, the moves in order, and the luck: it shuffles and draws Bingo's balls and Word Tiles' tiles and deals Mosaic's trays, so no device knows them in advance, and nobody's device is told anyone else's tiles. For Hangman, Battleship and Five Letters the hub also keeps what each player hides (the word, each fleet, the word each chose for the other) and answers each guess or shot itself, so no other device ever has it; it's shown to the players when the game is over. Finished games drop off the list after a while.

### The Games tab

The Games tab has two sub-tabs: **Play** (playing in your browser: below) and **Rooms and scores**:

- **Your games, by what they want:** **Your turn** first, then **Open rooms** anyone can join, games **Going on**, and those **Finished lately**. Each card shows its players, the scores the Kindles last sent (★ the winner), whose turn it is and when it last moved. A manager sees every game in the household.
- **Activity:** what happened in your games, in words, in a card that scrolls on its own: "Ball 46 called.", "Maya played 3 tiles.", "Sam joined.", "Will passed."
- **A game's page** (tap its card), for a game going on or finished:
  - **How it stands** (or **How it ended**): the game's board, drawn from its moves. Word Tiles: the board with every tile and the words played, newest first. Battleship: both seas with the hits and misses, and the ships once the game is over. Hangman: the word as far as it's guessed and the wrong letters, and the whole word once it's over. Bingo: the balls called. Mancala: the pits and stores. A challenge: everyone's time. Mosaic has no board here, only its scores.
  - **Details**: when it started, how long it's run, how many turns each player has taken, and how it ended.
  - **What happened**: the newest moves in words.
- **Today's word**: who has played today's Five Letters word (the one the hub sets for everyone, a new one at the hub's midnight) and in how many guesses. The page never shows the word.
- **Players**: everyone on the hub, with how many games they've played and won with people here. Open someone for **their stats**: games finished (as their Kindles count them, alone too), games with people and how many won, days running, trophies; a table by game; their record against each person; every game finished with this week's, this month's and the best time; and their latest games. Someone who turned off "Show me on the hub's leaderboard" on their Kindle is listed and shown only to themselves and managers.
- For the game's maker or a manager, a game's page also has **Room and settings**:
  - **Close the room to new players**, or **Open the room to anyone**. People asked can still come.
  - **Seconds between balls** (Bingo, 3 to 120), changed while it's playing: the hub calls at the new pace at once, and the Kindles say so.
  - **Turn limit** in days (games with turns).
  - **Seats**: at least those taken.
  - **Close the game**: it's over for everyone, with nobody winning; the Kindles say it was closed on the hub.
- **Game settings** (managers), for the whole household:
  - **Played online**: which games can be started on the hub. A Kindle asking for one that's off is told a manager turned it off.
  - **Bingo's seconds between balls** in new rooms.
  - **A turn limit** for new games with turns.

  Games going on keep theirs; change one on its own page.
- Each change is in the Activity log.

### Play: the games in your browser

The **Games** tab opens on **Play** (its other sub-tab is **Rooms and scores**, described above). Play is your [game board](Game-Board), laid out as on a Kindle, on a computer or a phone, signed in as yourself. Every game on a Kindle's board is here, and they're the same games: what's going on your Kindle goes on here, and what you play here is on your Kindle after its next check-in (with the Game board on and the Kindle joined to the hub).

<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/hub-words.png" alt="The Words tab on a phone" width="250">
<img src="https://raw.githubusercontent.com/9retirement6irk/GZreader/main/docs/screenshots/hub-crossword.png" alt="A crossword in the phone browser" width="250">

On a phone, the board shows three cards across. Open a game to use the full width and tap **×** beside its title to return to the board. In Five Letters you can tap the letter keys, correct a letter with **⌫**, then tap **Enter**. Tap the text field if you prefer your phone’s keyboard.

- **Game board** across the top, with today's date. Under it, as on a Kindle:
  - **Keep playing**: the games going, two of them a tap from their page ("3 going · 1 more under the tabs").
  - **Invites**: a red strip when someone on the hub has asked you to a game. Tap it for the list.
  - **Words**, **Puzzles**, **Tables** and **Cards**: a tab for each kind of game, with a card each game: its picture, how it stands ("Space · started", "Choose a theme"), a ▶ ring on one that's going, and **Your turn**, **Invite** or **Open game** on a table game waiting on you. Swipe sideways on a phone, or use the arrow keys on a tab, to change tabs. `/play#tables` opens on a tab, `/play#maze` on a game's card.
  - **Trophies** (how many of the 54 are won, the latest, and how near the next one is), **This week** (the days running, a square a day) and **Friends** (the games waiting on you, the invites, and **Leaderboard**, on Rooms and scores).
- **A game's card** opens its sheet: **Continue** when one's going, and **New game**:
  - **Crossword**, **Word search** and **Scramble** ask for a theme: **This season**, **A bit of everything**, or one of the board's categories and seasons. A theme a Kindle made (from a book, today's paper, flashcards or the AI) is played here as it is, and **New game** on its page offers **the same theme** again.
  - These and the **Maze**, the **Sudoku**, **Five Letters** and **Groups of Four** have **Easy**, **Normal** and **Hard**, as on a Kindle. The page remembers your choice; a Kindle keeps its own.
  - **Mahjong** asks which table: **Pyramid** or **Towers**.
  - The table games (**Mancala**, **Hangman**, **Battleship**, **Bingo**, **Mosaic**, **Word Tiles**) start an **Open game** on the hub (Word Tiles: for 2, 3 or 4) that anyone can join from their Kindle or their browser, and list your games of it and the ones you can join. Playing the computer is on your Kindle.
  - **Five Letters** has both: **New game** on your own, and under **With people** an **Open game** for two, head to head.
  - **With people…** starts a game with the people you choose, as a Kindle's **New game with friends** does. Tick people on your hub (and your guests); they get the invite on their Kindle, or on the hub's Games page in a browser, a phone's too. **People without a Kindle** (− and +) keeps seats for people who join with the game's code; the game's page shows the code as soon as it opens. Word Tiles also has **A turn within**. At the top it says how many the game takes: a Bingo game takes 12 (you and 11 more), Word Tiles and Hangman 4, the others 2.
- **The puzzles on your own**:
  - **Crossword**: tap a square (tap it again to turn between across and down) and type; the clue you're on shows above the grid, and a clue in the lists takes you to its word. **Check** marks the wrong squares (and counts as help, as on a Kindle). On an easy one each word's first letter is printed.
  - **Word search**: drag across a word, or tap its first letter and then its last.
  - **Scramble**: tap two letters to swap them; a word put right moves on to the next. **Hint** puts a letter right.
  - **Maze**: the arrows (on the page, or the keyboard's) walk to the next turning, or draw your way through with a finger or the mouse.
  - **Sudoku**: tap a square, then a number on the pad (or type it). **Check** marks the wrong ones.
  - **Mahjong**: tap a free tile, then its match. **Hint**, **Shuffle** and **Undo** as on a Kindle.
  - **Pattern Tiles**: tap a tile, then another with the same ground, frame or heart.
  - **Triangles**: tap a dot, then another, to draw a line of the picture.
  - **Five Letters**, **Groups of Four**, **Spelling Hive** and **Letter Square**, as before.
  A puzzle made here is made from the same seed and rules as a Kindle's, so a Kindle plays exactly the one you see (a maze started here keeps its size on the Kindle). A finished one goes into the board's history and totals, and the Kindle gives you the trophies they earn when it takes them; the board counts those already. If you play on both at once, your Kindle keeps its game and adds the hub's finished ones to its history, as with two Kindles.
- **A table game's page** shows the board from your side and waits for the others' moves: it moves on by itself when someone plays, on their Kindle or here.
  - **Mancala**: your pits along the bottom and your store on the right. Tap a pit to sow it.
  - **Hangman**: whoever started it types the word (only they and the hub know it); the others tap letters in turn.
  - **Five Letters with two**: type a five-letter word for the other player (only you and the hub know it), then guess theirs in six tries, in your own time; the hub marks each guess. Under your grid you see how their guesses at your word were marked. Fewer guesses wins.
  - **Battleship**: **Shuffle** your fleet till you like it, then **Put to sea**. Tap a square of their sea to fire on your turn. Your ships are drawn as ships, each over its own squares; a hit is a red cross on the deck, and a ship you've sunk is drawn dark where it lay in their sea.
  - **Bingo**: everyone presses **Ready**, and the hub calls the first ball once everyone is (the page says who's ready and who isn't yet). If you made the game and are ready yourself, **Start anyway** begins the calling without the ones it's waiting for (it asks first). If you made the game, **Call time** sets how often a ball comes (5 to 60 seconds), before the calling starts or while it's on. Tap a number on your card once it's called; a line of five is your BINGO. (Your daubs are kept in that browser.)
  - **Mosaic**: tap tiles of one colour on a tray or in the middle, then one of your rows (the ones they fit are outlined) or the floor.
  - **Word Tiles**: tap a tile on your rack, then a square (a blank asks which letter); tap a tile you laid to take it back. **Play** sends the turn; **Swap…** and **Pass** as on a Kindle. Words are checked against GZreader's own word list, which the hub downloads from GZreader's site the first time (as it does the dictionary).
  - **Five Dice**: for two to six. On your turn press **Roll**, tap the dice to keep, **Roll again** (three rolls at most), then press the outlined number in the box you want to fill. The hub rolls the dice and keeps the score. **Rules** has the scoring. A table for more than two can be started sooner by whoever made it (**Start with 2**).
  - **Four in a Row**: for two. The hub says who goes first (their discs are the red ones). On your turn press any place in a column: your disc falls to the lowest empty place, shown by a dashed ring. The last disc played has a dot, and the winning four are ringed.
  - **Category Rush**: for two to eight, everyone at once. Whoever made the game presses a line to set the time, the categories and the rounds; everyone presses **Ready**. Then type something beginning with the round's letter in each box before the clock runs out, and press **Done** (it asks first if a box is empty). What you type goes to the hub as you leave each box, and nobody sees it until the round ends. The answers are then shown with their points: press someone else's answer to object to it, and again to take that back. The page isn't drawn again under a box you're typing in, so a phone's keyboard stays up.
  - **Dots and Boxes**: for two to four. On your turn press between two dots to draw a line; the place to press is wider than the line. The fourth side of a box makes it yours, with your letter in it, and you go again. The last line drawn is marked, and the boxes are counted by each name.
  - **Checkers**: for two. The hub says who goes first, with the red pieces; you see the board from your own side, your pieces at the foot of it. Press one of your pieces (those you can move have a white ring), then one of the squares marked with a dot. You must jump when you can: where a jump lands has a ring round its dot, and a piece that can jump again is picked up for you. A crown marks a king. The squares the last piece moved between are lighter, a cross is where a piece was taken, and the pieces left are counted by each name.
  - **Crazy Eights** for two to six. Only you see your hand. Match suit or rank, or play an eight to name the suit. First out wins.
  - **Go Fish** for two to six. Ask a friend for a rank you hold. Collect all four to make a book. Most books wins.
  - **Rummy** for two to six. Draw a card, discard one and group your hand into sets and runs. The hub finds your best groups.
  - Open **Word search** or **Crossword** to choose co-op or a race. Open **Spelling Hive** for Hive Together and **Mahjong** for Mahjong Turns. The same menus still offer solo play and challenges.
  - **Hive Together** lets two to six players fill one shared list. Everyone can enter words at the same time.
  - **Co-op Word Search** for two to six. Find all eight words as a team on one grid.
  - **Word Search Race** for two to six. Play on one shared grid. Choose the first and last letters of a word to claim it. The first correct claim earns a point.
  - **Crossword Race** for two to six. Solve clues on one live grid. Each first correct answer scores one point. The highest score wins.
  - **Co-op Crossword** for two to six. Choose a clue and fill the same crossword at the same time. Everyone sees the letters from each solved clue.
  - **Mahjong Turns** for two to six. Share a stack of tiles with two to six players. Take one matching pair per turn. Most pairs wins.
  - **Last Card** for two to six. Match the suit or number on the single discard pile. Matching both gives no extra turn. Empty your hand first to win.
  - **Property Sets** for two to six. Play one card from your private hand each turn. Build a home, shop and park in one district for a bonus, collect rent or bid for a building. Highest score after twelve turns each wins.
  - **Tripoly** for two to six. Bid for a suit, then play poker and Michigan Rummy on one round board. See [Tripoly](Game-Board#tripoly) for the rules.
  - **Property Lane**: for two to six. Whoever made the game presses **Theme** and **The game ends** to choose them, then **Start**. On your turn press **Roll**; where you land is shown in the middle of the board with what it costs and earns, and **Buy** or **Don't buy** when nobody owns it. Press any space to see its card (press it again to go back); on your turn the card of a place of yours has buttons to build, sell a house, mortgage or pay a mortgage off. Each player's money is by their name, and the list under the board says where everyone is. **What happened** on the page has the last thirty things anyone did. If you owe more than you have, the game waits while you raise it; **Go bankrupt** asks first.
  - **Give up** ends the game, as on a Kindle.
  - **Leave game** is beside each game you're in, in a card's **On your hub** list and in **Friends**. It says what leaving does and asks first, as on a Kindle: with two playing you forfeit and the other player wins; with more, the game goes on without you and comes off your lists; a game that hasn't begun has nothing to forfeit, and passes to the next player if you made it. A game with no **Give up** of its own has **Leave game** on its page too: a Bingo room, Hangman with several guessing, a table that hasn't begun.
  - **Close game** ends a game for everyone with nobody winning. You can close a game you started; a manager can close any game in their lists. It's on the game's page, and beside each game in a card's **On your hub** list and in **Friends**. It asks first. The players' Kindles and pages then say the game was closed.
  - **At the end**, the page asks as a Kindle does: **Play again**, or another game for as many people. If someone asks first, their invite comes up there: **Play** or **No thanks**.
  - **People without a Kindle?** While your game has a seat free, **Make a code**. The page shows where they go (your hub's `/join` address) and a six-digit code. Tell them both, or **Copy the link** (or **Share…** on a phone), which has the code in it. They type the code and their own name on a phone or a computer and play in its browser, with no account. The code works for a day, until the seats are taken. Their phone must be able to reach your hub.
- **Manage guest** appears beside each of your guests under **With people…**. If the guest changes browsers or clears their data, choose **New private link** and send it only to them. It opens their existing games and invites. Their earlier links still work. If they have no games, invite them first. **Remove guest** asks for confirmation, cancels their invites, revokes all their links and frees the name for a new guest. Finish or close games they are playing first.
- **The join page** (`/join`): the code, then their name. A wrong code says so; after too many wrong codes it asks them to wait a few minutes. The browser remembers them: on the same page later, **Your games here** takes them back to their games, and a new code joins them under the same name without asking it. Another person can't take a name a guest of yours already has.
- **A guest's page** (where the code or a link takes them): their game, **Play** or **No thanks** to an invite, and the board as anyone's; nothing else of your hub. If they have more than one game going, buttons at the top switch between them. At the end it asks **Play again** (the same game), and when you play again with them their page follows into the new game. The link keeps working for their next games until they haven't played for 30 days.
- A win in the browser counts as one with people on the hub, in the Games tab's stats.
- **Challenges** (the same puzzle for each of you, fastest wins) are on the Play page as they are on a Kindle, and a challenge is the same puzzle in both places. A puzzle's card has **Challenge friends…** under **Challenges**: tick who (up to 7 people on your hub) and each of you gets it, on their Kindle or on this page. A crossword, word search or scramble is made from the theme you're playing, so start a game of it first.
  - The challenges you're in or asked to are listed on the puzzle's card and in **Friends**. One you're asked to says **Answer**: its page asks **Play** or **No thanks**.
  - A challenge's page is the puzzle itself, your own copy of it: your own game of that kind stays where you left it. The clock starts with your first move, and the page says what counts as help in that puzzle (30 seconds each) and what counts as not finished.
  - When you finish, the page shows your time, the results so far and who's still to finish, with your finished puzzle under them to look at. It turns to the final results by itself when the last person finishes. Nobody sees the others' times before they've finished their own.
  - Whoever made a challenge, or a manager, can **Close challenge**, on its page and beside it in the lists.
  - Spelling Hive and Letter Square are made from GZreader's word lists, which the hub downloads from GZreader's site. A hub that can't get them says so, and those two are then played on Kindles only.

## The dictionary

A Kindle joined to the hub downloads GZreader's English dictionary (9 MB, Open English WordNet) from the hub, not from GZreader's website. The first time a Kindle asks, the hub fetches it from the website, checks it against the website's list (its size and SHA‑256), and keeps it in its data folder (`dictionary/`). After that every Kindle gets the hub's copy. The hub checks the website's list again at most every six hours and takes a new edition when there is one, removing the old one. If the website can't be reached, the copy it has is served. If the hub can't give it to a Kindle at all, the Kindle downloads it from the website itself.

`HUB_DICTIONARY_SITE` changes where the hub fetches it from (set it empty for none).

## Card themes

Open **Customization → Card themes** to design a set for [Last Card and Property Sets](Game-Board#card-themes). **Generate theme** picks from built-in names. With Hub AI enabled, you can enter a description for the AI service. You can also type the names yourself. Review the preview, then press **Save theme**.

Each person can keep 24 sets. Use a title of up to 16 characters and four names of up to 8 characters each. All five must be different and use only letters and spaces. Choose a set under **Theme** before starting either game. To remove one, open **Delete…** under its preview and confirm. Your readers refresh their collections at check-in.

## Stickers: the packs Kindles download

Everyone has a **Customization** tab at the top, with the sub-tabs **Sleep and wallpaper** (below), **Stickers**, **Paper**, **Wallpapers**, **Ornaments** and **Card themes** (and **Daily paper** for managers). A member's show only their own packs (see [Your own packs](#your-own-packs) below); a manager's show every pack. **Stickers** shows the Kindle's own [Stickers window](Notes): a sheet with a tab for each sticker pack, to edit. A Kindle joined to the hub gets its sticker packs from here, not from GZreader's site: the Stickers window's **+ Packs** tab lists the hub's packs, and each Kindle downloads only the ones wanted there. A downloaded pack is then kept as the hub has it: after you change it here, the Kindle brings it up to date by itself at its next check-in (about every half hour with Wi‑Fi on), and a pack you remove here is taken off the Kindles that had it. A pack new here isn't downloaded by itself; it shows in + Packs.

- **GZreader's own packs** (Whimsy, Neon dream, Planner) are put in when the hub first starts. After that they're packs like any other: change them or remove them. If you remove one, **Put GZreader's packs back** adds it again as it comes.
- **+ New pack** makes a pack: type its name in the box that opens there and press Enter. **Rename pack** (or a double-click on the open pack's tab) and **Remove pack** are on its sheet. Names are always typed where they are: Enter or clicking away saves, Esc leaves it as it was. Removing asks on the page, with **Remove** or **Keep**.
- **Upload stickers…** adds SVG or PNG files to the pack shown (or drop the files on the sheet). A PNG can be up to 1 MB and an SVG up to 512 kB. A sticker is named from its file; click a name to change it. The hub refuses an SVG with scripts, animation, a DOCTYPE or links to other files.
- **Reorder** by dragging a sticker with the mouse to another place. Drag a sticker onto another pack's tab to move it there. Drag a tab to change the packs' order.
- **Sub-packs** group a pack's stickers, the way GZreader's Paper tab has Lines and Grids and dots. **New sub-pack** makes one. The sheet then shows a section for each sub-pack, after the stickers that are in none.
  - A sub-pack can have sub-packs of its own, up to three deep (for example Animals › Farm › Birds): **+ Sub-pack** on its heading makes one inside it.
  - Drag a sticker into a section to put it in that sub-pack, or onto a sticker there to place it before that one.
  - Drag a section's heading onto another heading to put it before that one, or into another sub-pack's section to put it inside. Drag it into **Not in a sub-pack** to make it one of the pack's own again. Click its name to rename it.
  - **▾** folds a section away (with what's inside it); **▸** opens it again. The page remembers this in your browser.
  - Its cross takes the sub-pack away. Its stickers and sub-packs stay where it was.

  On the Kindle, a pack's Stickers tab shows one sub-pack at a time: its name is a button that opens the list of them (each with how many stickers it has), as Kid Pix's categories do. One inside another is named with the ones it's in, “Animals › Farm”; stickers in no sub-pack are under **Other**. The sub-pack you last opened is the one shown next time. A pack can have up to 100, counting every depth.
- The cross on a sticker removes it.
- **Kid Pix** has a tab that can't be changed. Those stickers aren't on the hub: a Kindle gets them from its Memos server, and only when that Memos has them (the Memos fork with its Kid Pix plugin).

A hub keeps up to 40 packs of up to 1,000 stickers each (512 MB of stickers in all). On a Kindle the packs show in colour on colour screens; SVGs are drawn by KOReader's SVG reader, which knows shapes, paths and gradients but not text or filters, so a fancy SVG may look different there (a PNG always looks the same).

The Kindle downloads the whole pack for offline use. When you open it in a drawing, the Stickers window loads only the pictures in view. Scrolling frees the pictures that leave the window and loads the next rows from the device.

### Packs as a file: export and import

Under the sheet on the Stickers, Paper, Wallpapers and Ornaments pages there's a row **Export as a file** and a button **Import a file…**.

- **This pack** downloads the pack shown as one ZIP file: its pictures as you uploaded them, their names and order, and its sub-packs.
- **All sticker packs** (or paper, wallpaper, ornament packs) downloads every pack on that page.
- **Everything** downloads every pack of the hub, of all four kinds: your whole set-up of packs in one file. Keep it as a copy, or import it on another hub to set that one up the same.
- **Import a file…** reads such a file back in, into whichever kinds it holds. For a pack that's on the hub already it asks there: **Replace it** puts the file's pack in its place (the Kindles that downloaded it follow at their next check-in), **Keep both** adds the file's as a second pack.

What a file holds is only packs: nothing about people, Kindles or sign-ins. GZreader's own paper pages are named in it, not carried (a Kindle draws them itself). When a file is read in, every picture is checked as an upload is, with the same limits; one that fails is left out and the page says how many. A file can be 1 GB at most. Behind a reverse proxy, a big import also needs the proxy to allow an upload that size.


## Papers: paper packs and your own backgrounds

**Customization → Paper** holds the paper packs Kindles joined to the hub can download: more pages to draw and write on. A Kindle joined to the hub gets its paper packs from here, not from GZreader's site: when drawing, the Paper window's **+ Packs** tab lists the hub's packs, and each Kindle downloads only the ones wanted there. A downloaded pack is then kept as the hub has it, from the Kindle's next check-in; a pack removed at the hub is taken off the Kindles that had it (pages already drawn on its paper keep it).

- **GZreader's own papers** come first: **Paper**, **Planners**, **Health** and **Money**, the Paper window's own tabs, with their groups as sub-packs (Lines, Grids and dots, Layouts…; Day, Week, Month…). Each page is marked **GZ**: it comes with GZreader and the Kindle draws it (a dated planner page for this month or year), so there's nothing to upload or download. Here you arrange them:
  - rename a page or a pack;
  - reorder pages, sort them into sub-packs, or move them to another pack (one of your own too);
  - leave some out (the cross);
  - put one back: under a pack, **GZreader's pages left out of this pack** lists the ones that aren't in any pack, each with **Put back** (it goes back into its own sub-pack, at the end).

  The **planner books** are in Planners → Books, marked **GZ · Book**: the year planner, daily planner book, focus planner, monthly goals, budget and bullet journal. Each is a note of many linked pages, so a Kindle offers it only when you start a new drawing, not as a page's paper. Rename them, reorder them, move them to another pack or leave them out like the pages.

  A Kindle that downloads one of these packs from **+ Packs** shows it in place of its own tab of that name, as you arranged it. Until then it has GZreader's own tabs as they come. When a GZreader update adds a page, a hub puts it in once, in its own sub-pack; if you leave it out after that, it stays out.
- **GZreader's other packs** are put in when the hub first starts: **Music** (GZreader's own music page first, then guitar tab, chord boxes and the rest) and **Games** (hangman, sudoku grids, noughts and crosses and more). After that they're packs like any other. If you remove one of GZreader's packs, **Put GZreader's packs back** adds it again as it comes. A hub set up before keeps the packs it had then: remove the ones you don't want (Grids and guides, Work, School) with the pack's cross.
- **Your own PDF books**. Open a pack or choose **+ New pack**, then **Upload books…**. Select one or more PDF planners or coloring books, or drop them on the pack. Each book gets a first-page cover marked **PDF · Book** and keeps its original pages and navigation links. Picture settings such as **Pale** affect only **Upload pages…**.
- **Tags for new drawings**. Choose **Pack tags** to set defaults for all pages and books in a pack, including its sub-packs. Click the tags or **+ Tags** under a cover to override that setting for one item. Choose **Custom tags**, type up to eight names separated by spaces or commas (for example `#coloring #flowers`), then **Save tags**. **No tags** also removes the usual `#planner` default for new books. **Use pack setting** clears an override. The Kindle picks up changes when it updates the pack. Existing notes keep their tags.
  - On a paired Kindle, go to **Notes → Draw → + Packs** and choose **Download** or **Update** beside the pack. In the pack’s tab, choose the cover and tap **Create**. This makes a private copy in Memos. Tap page links with a finger and write or color with the pen. Open the note to continue, or choose the same cover again for a clean copy.
  - Use PDFs without password protection, up to 24 MB each. The hub holds up to 256 MB of PDF books, with a 64 MB limit for each person’s own packs. Your reverse proxy and Memos attachment limit also need to allow the file size. A book takes one of the pack’s 60 spaces.
- **Your own backgrounds**: make a pack with **+ New pack**, then **Upload pages…** (or drop files on the sheet). Any photo or picture your browser can open works. It's made to fit in the browser before it's sent: a page's size (1113 × 1440), grey in a few shades so the file stays small. **Whole picture** keeps all of it with white edges; **Pale, to write over** fades it so ink shows on top; **In colour** keeps its colours for colour Kindles. A PNG that is a page's size already is kept exactly as it is.
- **Rename** a page by clicking its name; remove it with the cross. **Reorder** by dragging a page to another place, drag it onto another pack's tab to move it there, and drag a tab to change the packs' order.
- **Sub-packs** work as on the Stickers page (**New sub-pack**, then drag pages into its section). On the Kindle, each downloaded pack has a tab of its own in the Paper window, and its sub-packs are the names along the top (All, then each sub-pack), like the Paper tab's Lines and Grids and dots.
- A page can be 700 kB at most (it goes into every drawing page drawn on it), 60 pages a pack, 40 packs.


## Wallpapers: wallpaper packs and your own photos

**Customization → Wallpapers** works like Customization → Paper (sub-packs too, though the Kindle's wallpaper window lists a pack's wallpapers together). It holds the wallpaper packs the hub's Kindles can download (Settings → Sleep and wallpaper → Home background → Choose a wallpaper → + Packs). GZreader's two packs are put in when the hub first starts. For your own photos, make a pack and **Upload wallpapers…**: each is made to fit a screen in the browser (1072 × 1448, a JPEG in colour; **Pale** fades it so Home stays easy to read). A wallpaper can be 1000 kB at most, 40 a pack.

## Ornaments

**Customization → Ornaments**: the packs of things standing on the bookshelves that the hub's Kindles can download (Bookshelf theme → **Ornament packs…**). It works like **Stickers**:

- **GZreader's own packs** come first: Plants, Clocks and lights, Vases and jugs, Curios (with the sub-packs Figures and Seaside) and Seasonal. Rename, reorder, sort into sub-packs, move to other packs or remove; **Put GZreader's packs back** adds a removed one again. The pumpkin and the Christmas tree keep their seasons wherever you move them.
- **Your own**: make a pack with **+ New pack**, then **Upload ornaments…**. A photo of one thing on a clear background (a PNG with transparency) works best. The page cuts away the clear edges, makes it 400 pixels at most, in greys, and keeps its colour picture for colour Kindles. Its bottom edge stands on the shelf.
- **Seasons**: under each ornament is when it stands: **All year**, or its dates (**20 Nov – 6 Jan**). Click them to change them: **All year**, or **Between two dates**, a day and a month for each, then **Save**. A season may run over New Year. Any ornament can have one, GZreader's or your own.
- **New seasonal ornaments**: above the sheet, **New ones stand** sets the season the next uploads get. Choose **Between two dates** and the dates, then **Upload ornaments…**.
- On a Kindle, an ornament with a season stands on the shelves only in its season, unless you ticked or unticked it by hand in **Which ornaments**.
- A Kindle keeps the packs it downloaded as they are here, from its next check-in.

## Your own packs

A pack of stickers, paper, wallpapers or ornaments is everyone's (every Kindle of the hub can download it) or one person's own: then only that person's Kindles can download it.

- **A member's pages** under Customization show only their own packs. **+ New pack** makes one of their own; they upload, rename, sort and remove there as described above. The household's packs and Kid Pix aren't on their pages, and neither are Put GZreader's packs back and the packs file row.
- **A manager's pages** show every pack. A person's own has their name on its tab (“Maya's”, or “Yours”). **Whose pack**, beside Rename pack, makes the pack shown someone's own (yours too) or **Everyone's** again. A pack a manager makes with + New pack is everyone's until you choose otherwise.
- A Kindle that had downloaded a pack it may no longer have takes it off at its next check-in. A Kindle that may now have one finds it in + Packs, as with any new pack.
- A person can have up to 10 packs of their own of each kind. Their own stickers can be 64 MB together, and their own papers, wallpapers or ornaments a quarter of what the hub keeps of each kind. Everyone's packs count towards the hub's 40 a kind; a person's own don't.
- When a person is removed from the hub, their own packs go too. A packs file doesn't say whose a pack is: imported packs are everyone's, except that one put in the place of a person's own pack stays theirs.

## Sleep and wallpaper: the same on all your Kindles

**Customization → Sleep and wallpaper** (the tab opens on it) sets how your Kindles look between books: the picture behind Home and the tabs, and the sleep screen. They're the same on every Kindle of yours. Each Kindle takes them at its next check-in, and a change made on a Kindle (Settings → Sleep and wallpaper) shows here after that Kindle's check-in, then goes to your other Kindles.

- **Home background**: **No wallpaper**, **A picture from your Immich album**, or a picture: one of yours, or one of the hub's wallpaper packs. The frame on the left shows it behind Home's shelves. **Opacity** fades it; **Invert with dark mode** is the Kindle's setting of that name. A Kindle without an Immich album keeps its own wallpaper.
- **+ Upload pictures…** takes photos and pictures. Each is made to fill a screen in the browser (1072 × 1448, a JPEG, its edges cropped) and kept in your own wallpaper pack **Your pictures**, made the first time (see [Your own packs](#your-own-packs)). The last one uploaded becomes your wallpaper.
- **Sleep screen**: the choices on the Kindle (Settings → Sleep and wallpaper → Wallpaper): the book's cover while reading and a picture elsewhere (GZreader's own), Book cover, A picture, Reading progress, Book status, Today's or This week's calendar (on Kindles with a calendar), and Leave the screen as it is.
- **Pictures from**, for the two picture ones: the Kindle's screensavers folder, your Immich album, or one of the hub's wallpaper packs. Each Kindle downloads that pack's pictures for its sleep screen, and keeps them up to date when the pack changes. On the Kindle this is "A picture from your hub" in Settings → Sleep and wallpaper → Wallpaper.
- Every choice is saved at once. If one of your Kindles changed them meanwhile, the page says so and shows what the Kindle has, to choose again.
- A Kindle takes them only on Home with nothing open over it, so nothing is drawn again over a book. A picture of a pack it hasn't downloaded is downloaded first. A picture only one Kindle has (one of its own, or one chosen there by hand) shows here as that Kindle's; your other Kindles keep theirs.
- Managers have **Whose** at the top, to set someone else's. A member sees only their own.

The first of your Kindles to check in with this version sends what it has to the hub, and your other Kindles take that, so they all match from then on.

## What the hub keeps

- Accounts (a password only as a hash) and the household.
- Each device's name, model, version, battery, last check-in, storage, memory, firmware, the last warning in its log, and which services it's connected to (never a password or token).
- Sign-ins, only locked: the hub can't open them. Your own feeds, locked for the other Kindles, and sent in readable form only when a Kindle asks an enabled hub for an edition (in `/data/paper/feeds`, one file a person, not in the database). Turning off **Make the paper on the hub** deletes the readable lists without touching sealed sync.
- The daily paper's stories, pictures and summaries, for a few days (in `/data/paper` and the database).
- Each person's game board and paper settings, and the games people are playing together.
- The sticker packs and their pictures.
- GZreader's dictionary and the games' word list, as downloaded from GZreader's site (in `/data/dictionary` and `/data/game-words`).
- The activity log (a year of it).
- The hub's AI key, if one is set (`/data/ai_key`), and a line for each AI request: who, which Kindle, what for, tokens and cost, never what was asked.
- The household's daily paper settings and its own feeds (Customization → Daily paper).
- Each Kindle's last few backups, sealed (in `/data/backups`), and nightly copies of the hub's own database (in `/data/backups/hub`).

The hub creates its database and SQLite working files with access limited to the hub account. The account needs permission to set file modes on the data volume. Back up the `/data` folder.
