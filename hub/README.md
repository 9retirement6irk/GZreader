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

The image is built and published by `.github/workflows/gzreader-hub.yml`
as `ghcr.io/9retirement6irk/gzreader-hub` (`latest` from main; a release's
name when a GZreader release is published).
