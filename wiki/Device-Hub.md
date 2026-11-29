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

### Other settings

| Setting | What |
|---|---|
| `HUB_DATA` | Where the database is (`/data`) |
| `HUB_PORT`, `HUB_HOST` | What it listens on (`8377`, every address) |
| `HUB_SESSION_DAYS` | How long a sign-in to the portal lasts (30) |

## People: the household

The hub is made for one person looking after a household's devices. The
portal's **People** page (managers only) lists everyone:

- **Add a person** with a user name and a name. A password is optional:
  someone with no way to sign in (a child, say) still has devices, which
  you add and manage for them.
- With single sign-on, give a person the user name your identity provider
  uses for them: their first sign-in then takes that account, with the
  devices you already attached to it.
- **Make a manager / Make a member**, **Rename**, **Set password** (which
  signs them out everywhere), and **Remove**, which also takes their
  devices off the hub. You can't change your own role or remove yourself:
  another manager has to.

A **manager** sees every device, grouped by person, can add a device *for*
anyone (the **For** list beside Add a device), and can **Move** a device to
another person; it keeps checking in as before. A **member** sees and
changes only their own devices.

## Adding a device

In the portal, **Add a device** shows a code (it works once, for 15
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
- Sign-in cookies, device tokens and enrolment codes only as SHA-256
  hashes, so the database alone can't be used to pose as anyone.
- Its log has one line per request (method, path, status). No addresses of
  callers, no bodies, tokens or codes.

It keeps no passwords, API keys, access tokens or calendar links of your
other services.
