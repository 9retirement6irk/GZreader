# GZreader's device hub

A small server your GZreaders check in to: the portal lists each device
with its name, when it was last seen, what it's connected to, and a switch
for installing updates automatically. Sign in with a password or with your
identity provider (OIDC). Made to sit behind a reverse proxy.

How to run and set it up: [the wiki's Device hub page](../wiki/Device-Hub.md).

## Layout

- `gzhub/server.py`: the web server (portal and device API), `python3 -m gzhub`.
- `gzhub/auth.py`: passwords, enrolment codes, OpenID Connect.
- `gzhub/db.py`: the SQLite database.
- `gzhub/pages.py`: the portal's HTML.
- `gzhub/config.py`: settings from the environment.
- `tests/test_hub.py`: everything end to end, with a stand-in identity provider.
- `Dockerfile`, `compose.example.yml`.

Standard library only (Python 3.9 or newer): there is nothing to install.

    HUB_DATA=/tmp/hub-data HUB_PORT=8377 python3 -m gzhub   # from this folder
    python3 tests/test_hub.py

## The device API (version 1)

JSON over HTTPS, under the hub's address.

| Call | Who | What |
|---|---|---|
| `GET /api/v1/hub` | anyone | `{name, version, api}`: is this a hub? |
| `POST /api/v1/enrol` | a new device | `{code, name, model, version}` → `201 {token, device: {id, name, auto_update}, owner}`. `403 bad_code`, `429 too_many_tries` |
| `POST /api/v1/checkin` | `Authorization: Bearer <token>` | `{version, model, battery, charging, accounts: [{service, server, user, host}], name, auto_update, changed: ["name", "auto_update"]}` → `{device: {id, name, auto_update}, time}`. The hub takes `name` / `auto_update` only when listed in `changed`; otherwise its own value stands and is sent back. `401 unknown_device` once removed |
| `POST /api/v1/leave` | `Authorization: Bearer <token>` | The device removes itself |
| `GET /api/v1/vault` | `Authorization: Bearer <token>` | `{person, device, key: {epk, wrapped} or null, items: [{service, sealed, rev}]}`: the device's sealed copy of its person's vault key, and their sealed sign-ins (none until the key was handed over) |

`enrol` and `checkin` also take `pubkey` (the device's P-256 public key, 65 bytes uncompressed, in hex), and `checkin` answers with `vault: {rev, key}` (the newest sign-in's number, and whether the device has been handed its key).

`checkin` also takes `paper: {rev, state?}` and answers `paper: {rev, state?}`: a person's daily paper (`gzhub/paper.py`), `state` = `{enabled, defaults: {<feed id>: bool}, feeds: [{url, name?, topic?, on}]}`. The device's state is taken when `changed` lists `"paper"`, or when the hub has none for that person; otherwise the hub's state goes back whenever the device's `rev` isn't the hub's. Feed addresses are never logged.

`POST /api/v1/vault/item` (a device's token) `{service, label, sealed, replace?}` → `{rev}`: a device that holds its person's key sends one of its own sign-ins, sealed like any item. `409 no_key` before it has been handed the key; `409 have` when the hub already keeps one for that service and `replace` isn't `true`.

## The vault

The Credentials page (`gzhub/static/vault.js`) does all the encryption in the manager's browser; the hub stores what it's given.

- **Sealed** = AES-256-GCM as `hex(nonce 12 | ciphertext | tag 16)`, with a label as additional data.
- **Passphrase key** = PBKDF2-HMAC-SHA-256 (600,000 rounds, a 16-byte salt kept at the hub). The hub also keeps `proof` = sealed `"gzhub-vault"`, label `gzhub:check`, so a wrong passphrase is noticed.
- **A person's vault key** = 32 random bytes, sealed under the passphrase key, label `gzhub:person:<person id>`.
- **A sign-in** = JSON `{v: 1, service, server, …}` sealed under the person's vault key, label `gzhub:item:<person id>:<service>`. Fields by service are in `SERVICES` in `vault.js`.
- **For a device** = the person's vault key sealed under HKDF-SHA-256(ECDH P-256 between a one-time key and the device's public key; salt 32 zero bytes; info `"gzhub-vault-wrap-v1" | one-time public key | device public key`), label `gzhub:device:<device id>`. The hub keeps the one-time public key (`epk`) beside it.

The image is built and published by `.github/workflows/gzreader-hub.yml`
as `ghcr.io/9retirement6irk/gzreader-hub` (`latest` from main; a release's
name when a GZreader release is published).
