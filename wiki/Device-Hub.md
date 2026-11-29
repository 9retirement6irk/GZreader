A small server of your own that your GZreaders check in to.

The device hub is for a household with several GZreaders. Each device
checks in when its Wi‑Fi comes up, and the hub's web page (the portal)
shows them all:

- each device's **name**, which you can change from the portal or on the
  device;
- when it was **last seen**, its model, GZreader version and battery;
- which **accounts** it's connected to (Books, Notes, Photos…: the service,
  server and user name, never a password, key or token);
- an **Install updates automatically** switch per device
  ([Updates and test builds](Updates-and-Test-Builds)).

It's optional: GZreader works the same without one. The hub is new and
growing; connecting accounts from the portal and games between devices are
planned, not there yet.

## Running it

The hub ships as a Docker image built from GZreader's repository:
`ghcr.io/9retirement6irk/gzreader-hub`. It needs nothing else (no database
server); its data is one SQLite file in `/data`.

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

(`hub/compose.example.yml` in the repository has the same with the
single sign-on lines.) Open the address: the first visit asks you to make
the administrator's account.

### Test builds of the hub

Like GZreader itself, the hub has test builds: changes that are waiting to
be merged, built together. Use the image tag `beta` instead of `latest`:

    image: ghcr.io/9retirement6irk/gzreader-hub:beta
    pull_policy: always

`pull_policy: always` makes every redeploy fetch the newest test image
(`docker compose pull && docker compose up -d` does the same by hand). A new
one is published whenever a change to the hub joins the test builds; the
foot of every page of the portal says which build is running (*Test build
beta-…*). Test builds can change the database in ways a release doesn't
undo, so back up `/data` before moving a hub you rely on to `beta`, and
don't expect to go back to `latest` with the same data until the changes
are released. The GZreader on your devices should be on test builds too
([Updates and test builds](Updates-and-Test-Builds)): the two are built
from the same changes.

### Behind a reverse proxy

The hub speaks plain HTTP and expects a reverse proxy in front for HTTPS.
Set `HUB_BASE_URL` to the address people and Kindles will use; links, the
single sign-on redirect and the cookie's `Secure` flag follow it.

Caddy:

    hub.example.com {
        reverse_proxy 127.0.0.1:8377
    }

Under a path instead of its own name (`HUB_BASE_URL:
https://example.com/hub`), either form works, whether the proxy keeps the
prefix or strips it:

    example.com {
        handle /hub/* {
            reverse_proxy 127.0.0.1:8377
        }
    }

nginx: `location / { proxy_pass http://127.0.0.1:8377; }` (or
`location /hub/ { … }`).

Kindles have to reach the same address, so it must be reachable from where
they are (at home, or from outside if you want them to check in there).
Don't put the proxy's own sign-in wall (forward auth) in front of
`/api/`: devices sign in to the hub with their own token, not as a person.

### Signing in with your identity provider (OIDC)

Add at your provider (Authentik, Pocket ID, Authelia, Keycloak…) a
confidential client with the redirect URI `<HUB_BASE_URL>/oidc/callback`,
then set:

| Setting | What |
|---|---|
| `HUB_OIDC_ISSUER` | The provider's issuer address (`https://…`; the hub reads `/.well-known/openid-configuration` under it) |
| `HUB_OIDC_CLIENT_ID`, `HUB_OIDC_CLIENT_SECRET` | The client's id and secret |
| `HUB_OIDC_NAME` | The button's words: "Sign in with *name*" |
| `HUB_OIDC_ADMIN_GROUP` | Optional: people whose `groups` include it are managers, checked at every sign-in |
| `HUB_OIDC_SCOPES` | Optional; `openid profile email` unless set (add `groups` if your provider needs it for the group above) |
| `HUB_PASSWORD_LOGIN` | `off` leaves only single sign-on, once it works |

Each person who signs in gets their own account (or takes the one a
manager made for their user name: see People below), and sees their own
devices. Managers see every device. The first person ever to sign in is a
manager.

**Already have an account with a password?** A first single sign-on doesn't
take over an account that has a password (anyone your provider lets in
under that user name would get it): it makes a new one beside it. To have
single sign-on open *your* account instead, sign in with the password, and
on the **Devices** page, under *Your account*, press **Link …**, then
**Continue to …**: you sign in at your provider once, and from then on both ways open the same
account. If a second account had already been made by an earlier single
sign-on and nothing was done with it, linking removes it; if it has
devices or sign-ins of its own, a manager removes it on the People page
first.

**If the sign-in doesn't complete**, the sign-in page gives the provider's
own reason and the hub's log has the same line (`oidc: …`):

- *invalid_client*: the client ID or secret isn't the provider's. Copy both
  again; in an `.env` file leave the secret unquoted.
- *invalid_grant*: the redirect address registered at the provider has to
  be exactly `<HUB_BASE_URL>/oidc/callback`.
- *the provider names another issuer*: `HUB_OIDC_ISSUER` must be the
  issuer the provider's own configuration names (with Authentik:
  `https://<authentik>/application/o/<application's slug>/`).

### Other settings

| Setting | What |
|---|---|
| `HUB_DATA` | Where the database is (`/data`) |
| `HUB_PORT`, `HUB_HOST` | What it listens on (`8377`, every address) |
| `HUB_SESSION_DAYS` | How long a sign-in to the portal lasts (30) |

## The hub's page

Two tabs at the top: **Users** and **Games**, then the **padlock** (managers)
and Sign out.

**Users** shows a card for each person. Yours is the big one: your Kindles
(a dot each: green, it has its key; orange, waiting for it; grey, it hasn't
sent one yet), **Add a Kindle**, and a tile for each of your services, with
✓ when the hub keeps a sign-in for it and + when it doesn't. The others'
cards show their Kindles and a row of dots for what's kept. Tap a card, or a
tile, for that person's page: **Kindles**, the services (Books, Notes,
Photos, Recipes, House, Calendar, Music, AI), **Daily paper** and **Account**
down the side, one at a time. A member sees only their own page, without
the services.

The **padlock** locks and unlocks the sign-ins (the vault, below). Tap it:
locked, it asks for the passphrase; unlocked, it has **Lock**. Either way it
lists every Kindle and whether it has its key, and, unlocked, **Look for new
Kindles** (the refresh button) hands a key to any that are waiting. Moving
between people and their services keeps it unlocked; a page that reloads
(after Save on a Kindle, the paper or an account) locks it again.

## People: the household

The hub is made for one person looking after a household's devices.
Managers see everyone on **Users**:

- **Add a user** (the last card) with a user name and a name. A password is optional:
  someone with no way to sign in (a child, say) still has devices, which
  you add and manage for them.
- With single sign-on, give a person the user name your identity provider
  uses for them: their first sign-in then takes that account, with the
  devices you already attached to it.
- On a person's **Account**: **Make a manager / Make a member**, **Rename**,
  **Set password** (which signs them out everywhere), and **Remove**, which
  also takes their devices off the hub. You can't change your own role or
  remove yourself: another manager has to.

A **manager** sees every device on its person's page (**Kindles**), can add
a Kindle *for* anyone (**Add a Kindle** on their card or page), and can
**Move** a device to another person; it keeps checking in as before. A
**member** sees and changes only their own devices.

## Credentials: sign-ins kept for each person's devices

A manager keeps the sign-ins of a person's services at the hub, on that
person's page (unlock the padlock first): Books (Grimmory or BookOrbit), Notes (Memos),
Photos (Immich), Recipes (Mealie), House (Home Assistant), Calendar
(CalDAV), and the AI connection's keys (Claude, or an OpenAI-compatible
service with its address and model). Every device of that person picks them
up, and picks up a change when you make one.

Their page has the services down the side, as the Kindle's own setup page
has them: Books, Notes, Photos, Recipes, House, Calendar, Music and AI. A
green dot (and a ✓ on the person's card) marks one the hub keeps a sign-in
for.

**Music (Plex).** Under **Music**, press **Sign in with Plex**: Plex's
own sign-in page opens in a window of its own; sign in there (with
whatever Plex offers: password, Google, Apple…) and the window closes by
itself. The hub page gets a token for the account from Plex and seals it
here like any sign-in: neither the password nor the token reaches the hub
readable. Each of the person's devices signs in to Plex with it at its next
check-in and finds the account's server, as when signing in on the
Kindle. (Allow pop-ups for the hub's page if the window doesn't open.) A
token can also be pasted, and a Kindle already signed in to Plex can send
its own (*Send sign-ins to the hub*).

**Books is one library.** A device reads from BookOrbit *or* Grimmory, so
the hub keeps one or the other for a person: Books asks which kind, and
once one is saved the other isn't offered until you remove it.

An AI key is kept on the device as if it had been typed in Settings →
Accounts and services → AI; nothing is asked of the service, so a key that
doesn't work shows when it's first used. A key for an OpenAI-compatible
service is only taken when its address is HTTPS or a computer on the home
network, the same rule as on the device.

On the device: at a check-in the hub says when there's something newer; the
device fetches it, opens it with its own key and signs in to each service
as if you had typed the sign-in on the setup page. A message says what was
connected ("From your hub: signed in to Photos."). It never does this while
a book is open (it waits and looks again every minute), and a sign-in that
doesn't work is reported once and not tried again until you change it at
the hub or press *Check in now*. Settings → Accounts and services → Device
hub has **Sign-ins from the hub** (on unless you turn it off: off keeps
what the device has and takes nothing) and **This device's key**.

**Managed by your hub.** Once a device has the hub's sign-in for a service,
that service is managed by the hub on that device:

- Settings → Accounts and services shows *Managed by hub* beside it, and
  its page starts with *Managed by your hub*; the rows that would sign in,
  connect or disconnect are greyed out. Everything else on the page (the
  album, which calendars show, and so on) works as before.
- The Kindle's setup page (the one you open from a phone or computer)
  greys the same service's sign-in forms, with a line saying why, and
  refuses one sent anyway.

Change a managed sign-in at the hub. To take a device out of it, turn off
*Sign-ins from the hub* on that device, or remove the sign-in at the hub.
Some sign-in dialogs opened from inside a tab aren't greyed yet; a sign-in
changed there is put back by the next *Check in now*.

**Calendar links.** A calendar's secret address (an ICS link from Google,
iCloud, Proton, Outlook…) is under **Calendar** on the person's page:
each link with its name and address, to rename, change, remove, or add
more; then **Save links**. A device that already has some can send them
(*Send sign-ins to the hub* lists **Calendar links**).

Each of the person's devices follows the list at its next check-in: it
adds the links it lacks, takes a new name, and removes a link that came
from the hub and was taken off the list there. A link a device only ever
had itself (never sent to the hub) stays on it. Like a sign-in, the list
is sealed before it reaches the hub: you see it in your browser with the
vault open; the hub itself can't read it.

**Nothing arrives?** A device can take sign-ins only after you have
unlocked the padlock once since it joined: that's what hands it
its key (the page then lists it as *has the key*; *Look for new devices*
does the same while the page is open). *Check in now* on the device says so
when it's still waiting.

**Sending a device's sign-ins to the hub.** A Kindle that was already
signed in to things before it joined can put those sign-ins on the hub, so
you don't type them again on the person's page: Settings → Accounts and
services → Device hub → **Send sign-ins to the hub**. It lists the services
this device is signed in to (Books with BookOrbit, Notes, Photos, Recipes,
House, Calendar, calendar links, AI keys), each with a tick:

- one the hub has nothing for starts ticked;
- one the hub already has starts unticked and says *replaces the hub's*:
  tick it only if this device's is the right one;
- **Send the ticked ones** seals each on the device with your key and
  sends it. Your other devices pick them up at their next check-in.

The device must have been handed its key first (unlock the padlock once
after it joins). The hub still can't read what's sent. Books with
Grimmory can't be sent: a device keeps no Grimmory password, so type that
one on the person's page.

**The hub can't read them.** They're encrypted in your browser before
they're saved:

- The first time, you choose a **vault passphrase**. You type it in the
  padlock whenever you add or change sign-ins; it never leaves the
  browser. **If it's lost, nobody can open what's saved, the hub
  included:** you'd enter the sign-ins again.
- Each person has their own key. It's handed to each of their devices
  sealed for that device alone (the device makes a key pair when it joins
  and sends only the public half). A device added later is handed the key
  the next time you unlock the padlock (*Look for new Kindles* in it does
  it at once); until then it has nothing to open.
- Moving a device to another person takes the old person's key away from
  the hub's copy for it; it gets the new person's at your next unlock.
- **Remove** takes a sign-in off the hub. Devices already connected stay
  connected.

What the hub does hold: which services a person has a sign-in for, each
one's host name (shown in the list), the devices' public keys, and the
encrypted blobs.

What this protects, and what it doesn't: someone who copies the hub's
database, or reads its disk or backups, gets nothing they can open. Someone
who takes over the *running* hub could serve you a changed page that
captures the passphrase as you type it, or swap in a device key of their
own before you unlock. Each device's key has a short name (like
`16C0-6010`) on the person's page and in the device's hub settings: if
the two match, the key is the device's own. The page needs HTTPS (or
localhost): browsers only offer the encryption there.

## Daily paper: the same paper on all of a person's devices

Each person's page has **Daily paper** (a member has their own):
whether the [daily paper](Daily-Paper) is on, and which of GZreader's
own feeds are ticked.

**A person's own feeds are kept sealed.** A feed's address can carry a key,
so the hub treats the list of a person's own feeds like a sign-in: it's
encrypted with that person's key before it reaches the hub, and the hub
stores it but can't read it. Not the addresses, not the sites, not the
names; it only knows how many there are. So:

- a manager adds, unticks and removes them under **Own feeds** on the
  person's **Daily paper** (with the padlock unlocked). Paste feeds one a line: an address,
  `Name | address` or `Section | Name | address` (24 at most);
- on a device they're changed as always (Settings, the setup page, a
  `feeds.txt`);
- a device shares its own feeds with the hub only once it has been handed
  its person's key (unlock the padlock once after it joins). Until
  then its own feeds stay on it, and only on/off and the ticks are shared.

How changes travel:

- A change at the hub reaches each of that person's devices at its next
  check-in, and today's paper is made again.
- A change on a device goes to the hub at its next check-in and from there
  to their other devices. If both changed, the device's change wins.
- A Kindle that already had a paper when it joined brings it to the hub,
  if the hub has none for that person yet. If the hub already has one, the
  hub's replaces the device's.
- Only these are shared. Pictures, whole stories, the weather box, the AI
  edition and where the paper shows stay each device's own.

Kindles without Wi-Fi have no part in this.

## The game board and the daily paper, the same on all your devices

A person's devices keep these the same through the hub, with nothing to
set up:

- **The game board**: the games you have going (pick a crossword up on
  another Kindle where you left it), the history of finished puzzles, the
  totals and the achievements. The hub's **Games** page shows each person's
  totals.
- **The daily paper's settings**: pictures, whole stories, today's
  calendar, the AI edition and its order, the front page and the type, the
  story order, and the weather box (on or off, degrees, town). Together
  with on/off and the feeds (above), the paper is set up the same
  everywhere.

How it goes:

- Each device brings its changes at its check-in (when Wi-Fi comes up, at
  most every 30 minutes, or *Check in now*) and takes the others' then. So
  "the same" means *after both have checked in*, not at once.
- If you played on two devices before either checked in, nothing is lost:
  the second device puts the two together. Every finished puzzle is in the
  history once, achievements are joined, and of a game that was going on
  on both, the second device's own stays.
- The board is never changed under a game that's open: it's taken when the
  device is on Home.
- A Kindle new to the hub picks up the games going on there and adds its
  own history; for the paper's settings it takes the hub's.

Not shared: the day's paper itself (each device fetches and lays out its
own edition, so the stories can differ a little), the paper's own
puzzles of the day, and the words a device read from its books for themed
puzzles. The hub keeps these documents readable in its database (they hold
no sign-in; the weather box's town is in the paper's settings).

## Games: the hub as a game server

The hub can pass games between the household's Kindles. *(The hub's side
is here; the games on the Kindle that use it come with the GZreader
versions that say so in their changelog.)*

- **Totals**: each device sends its game totals at check-in, and the hub's
  **Games** page shows everyone's.
- **Messages**: short messages between people on the hub.
- **Games with turns** (a word game, say): the hub keeps the list of moves
  and whose turn it is. Nobody needs to be awake at the same time.
- **Live rooms** (bingo): everyone in the room sees each call within a
  moment. While a game screen is open the Kindle keeps a request to the hub
  open, and the hub answers it the instant something happens (or after 25
  seconds, when the Kindle asks again). A reverse proxy's usual settings
  allow this.

The rules stay on the Kindles: the hub puts moves in order and lets only
the person whose turn it is move, but can't tell a legal move from an
illegal one. Everyone on a hub can see everyone's name and game totals.

## Adding a device

In the portal, **Add a Kindle** (on a person's card, or their Kindles) shows a code (it works once, for 15
minutes). On the GZreader, enter the hub's address and that code, in any of
these places:

- **Settings → Accounts and services → Device hub** → *Connect by typing*,
  or *Connect with QR code* for the setup page's **Hub** tab on your phone;
- the **setup guide** at first start: on *Set up with your phone*, the
  setup page has the Hub tab; on *Set up on this device*, tick **Device
  hub** and it's in the list that opens when the guide ends.

The device then belongs to whoever made the code. **Remove** in the portal,
or **Disconnect** on the device, takes it out again; a device removed in
the portal notices at its next check-in and forgets the hub.

On the device, Settings → Accounts and services → Device hub shows the hub,
when the device last checked in, and its **Device name**, which you can
change there (or on the setup page's Hub tab). *Check in now* doesn't wait
for the next time. A device checks in when Wi‑Fi comes up, at most every 30
minutes. Kindles without Wi‑Fi (the Kindle 2 and DX) can't join.

The log says `hub: joined …`, `hub: checked in`, `hub: this device's name
set by the hub`.

Changes made in the portal (a name, the update switch) reach a device at
its next check-in, so a sleeping Kindle gets them when it next wakes with
Wi‑Fi. A change made on the device goes the other way at the same moment;
if both changed, the device's own change wins.

## What the hub keeps

- Accounts: a user name, display name and e-mail address (from your
  provider), and for a password account a salted scrypt hash.
- Devices: name, model, GZreader version, battery, last check-in, the list
  of connected accounts as above, the update switch.
- Each person's daily paper: on or off and the ticks. Their own feeds
  only as a sealed list it can't read, and how many there are.
- Games: each person's game totals, messages between people, and the moves
  of their games (readable; never in the log).
- Each person's game board and daily paper settings, as their devices
  keep them (readable; never in the log).
- Sign-in cookies, device tokens and enrolment codes only as SHA-256
  hashes, so the database alone can't be used to pose as anyone.
- Its log has one line per request (method, path, status). No addresses of
  callers, no bodies, tokens or codes.

It keeps no passwords, API keys, access tokens or calendar links of your
other services.
