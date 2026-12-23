# GZreader's device hub

A small server your GZreaders check in to: the portal lists each device
with its name, when it was last seen, what it's connected to, and a switch
for installing updates automatically. Sign in with a password or with your
identity provider (OIDC). Made to sit behind a reverse proxy.

How to run and set it up: [the wiki's Device hub page](../wiki/Device-Hub.md).

Images: `ghcr.io/<owner>/gzreader-hub:latest` from main and a release's name with each release (`.github/workflows/gzreader-hub.yml`); `:beta` from the `beta` branch, together with GZreader's own test builds (`.github/workflows/gzreader-beta.yml`, job `hub`). A test image is built only when something under `hub/` changed or a new week began, is also tagged `beta-<first 12 of hub/'s tree>-w<year and ISO week>`, and carries that name in `HUB_BUILD` (shown at start, at the foot of the portal's pages and in `GET /api/v1/hub`).

## Layout

- `gzhub/server.py`: the web server (portal and device API), `python3 -m gzhub`.
- `gzhub/auth.py`: passwords, enrolment codes, OpenID Connect.
- `gzhub/db.py`: the SQLite database.
- `gzhub/pages.py`: the portal's HTML.
- `gzhub/config.py`: settings from the environment.
- `gzhub/packfile.py`: packs written out as a file and read back in (below).
- `gzhub/pictures.py` also keeps the wallpaper packs (kind `wallpapers`: the Wallpapers page, `/wallpapers/…`, `/api/v1/wallpapers/…`, `checkin` answering `wallpapers: {rev}`; JPEG or PNG, 1000 kB and 4096 px a side at most; `gzhub/wallpaper_packs/` from `tools/gzreader/make_wallpapers.py`).
- `gzhub/builtin_papers/`: GZreader's own papers (Paper, Planners, Health, Money) as the paper library's first packs, slugs `gzreader-paper`, `gzreader-planners`, `gzreader-health`, `gzreader-money`, origin `gzreader-builtin`, put in once (`meta.papers_builtin_seeded`, older hubs too). An item is `type: "builtin"` with `ref` (the page's id on the Kindle; its `data` column holds the ref, never served) and a tile for the page; devices get `{id, name, type: "builtin", ref, w, h, group?}` and fetch nothing for it. A ref `planner:<id>` is a planner book (the state marks it `book`; a Kindle offers it only for a new drawing). A site pack may carry builtin items too (Music's `music`). `state()` gives each of the four packs `left_out` (GZreader's pages in no pack; `POST /papers/put-back {pack, ref}` puts one back in its own sub-pack), and a page GZreader adds later is put in once (`meta.papers_builtin_known`). Written by `tools/gzreader/emulator/export_builtin_papers.lua` then `tools/gzreader/make_builtin_papers.py`; the plugin suite checks the list matches `Notepaper.TABS`.
- `gzhub/subpacks.py`: sub-packs for both libraries (tables `sticker_groups` and `picture_groups`; a column `grp` on `stickers` and `pictures`, added on start), and `static/subpacks.js`, the pages' sections for them.
- `gzhub/pictures.py`: the paper packs (the Papers page, `static/pictures.js`; tables `picture_packs` and `pictures`); `gzhub/paper_packs/`: GZreader's own, written by `tools/gzreader/make_paper_packs.py` (the same files as `docs/papers/`). Devices read them as they read the stickers: `GET /api/v1/papers/index.json` (items also carry `tile`, the id of a small PNG among the files) and `/api/v1/papers/files/<id>.png`; `checkin` answers `papers: {rev}`. The portal's side mirrors the Stickers page's under `/papers/…` (`picture`/`pictures` where that says `sticker`/`stickers`), plus `POST /papers/tile?picture=<id>` with a page's tile as the body. Only PNGs are kept (700 kB and 1440 px a side at most); the page's script makes a photo fit before sending it.
- `gzhub/stickers.py`: the sticker library (the Stickers page, `static/stickers.js`); `gzhub/sticker_packs/`: GZreader's own packs, written by `tools/gzreader/make_stickers.py` (the same files as `docs/stickers/`).
- `gzhub/play.py`: the Games tab's Play (`/play`, `/play/api/…`; `static/play.js`, `static/play.css`): the table games in the Kindles' rooms. `gzhub/gameboard.py`: the page as a Kindle's game board (`GET /play/api/board`: the eighteen games' cards and how each stands, Keep playing, the trophies, this week, the invites). The games on your own change the person's `games` document (below) as a Kindle does: `gzhub/solo.py` (the daily word puzzles), `gzhub/puzzles.py` (the crossword, word search, scramble, maze and sudoku, ported from `gzreader_puzzles.lua` with its own generator, so a set makes the same puzzle on both) and `gzhub/tilegames.py` (Mahjong, Pattern Tiles, Triangles); `/play/api/solo/<kind>[/<move>]`. Their lists, themes, levels, trophies (with each one's rule, read from its Lua test), layouts and pictures: `gzhub/play_data.json`, written from the plugin by `tools/gzreader/make_hub_play_data.py`. `tests/test_play.py` checks the ports against the plugin with luajit (`tests/puzzles_side.lua`, `tests/solo_side.lua`); `tests/test_play_browser.py` plays them in Chromium.
- `tests/test_hub.py`: everything end to end, with a stand-in identity provider.
- `Dockerfile`, `compose.example.yml`.

Standard library only (Python 3.9 or newer): there is nothing to install.

    HUB_DATA=/tmp/hub-data HUB_PORT=8377 python3 -m gzhub   # from this folder

`HUB_DB_BACKUP_HOUR` (default 3, UTC; `off`) and `HUB_DB_BACKUPS_KEEP` (default 7): copies of the hub's own database (`gzhub/dbbackup.py`, a thread started in `main()` looking every 15 minutes; SQLite's backup API under the database lock, `quick_check`, written beside and renamed, mode 600) in `<data>/backups/hub/hub-YYYY-MM-DD-HHMMSS.sqlite3`. Managers: `POST /hub/backup-now`, `GET /hub/backups/<name>` (only names of that pattern, only in that folder).

`HUB_BACKUPS_KEEP` (default 5) and `HUB_BACKUP_MAX_MB` (default 64): Kindle backups (`gzhub/backups.py`, table `backups`, files `<data>/backups/<person>/<id>.gzb`, mode 600). The Kindle (`gzreader_hubbackup.lua`) packs them (`GZB1`, `Z` zstd or `P` plain, a JSON header line, then each part), seals them under its person's vault key (AES-256-GCM, raw bytes, label `gzhub:backup:<person>`) and sends them base64 in `POST /api/v1/backups {sealed, kind, what}` (409 `no_key` from a device without its key; this route alone takes a body up to the limit). `GET /api/v1/backups` lists the person's, `GET /api/v1/backups/<id>` returns one, `POST /api/v1/backups/<id>/taken` notes it. How often (`devices.backup_every`: off, day, week) goes both ways in a check-in like the name; the answer's `backup.ago` is how long ago the Kindle's last was made.

`HUB_ACTIVITY_DAYS` (default 365, at least 7): how long the activity log (`/activity`, table `activity`, `Hub.activity`) keeps a line. A line is the hub's own words with names only (never a password, token, code or anything sealed), who did it (`actor`), whose it is (`person`), the device, and the address it came from (the last `X-Forwarded-For` entry when the peer is a private address). Failed sign-ins and enrolments (`Hub.NOISY`) are kept to 30 lines in ten minutes. The container's log gets only `activity: <kind>`.

`HUB_DICTIONARY_SITE` (optional) is where the hub fetches GZreader's English dictionary from for its Kindles (default `https://9retirement6irk.github.io/GZreader/dictionary`; empty: the hub doesn't offer it, and Kindles download it from GZreader's site themselves). It's kept in the data folder's `dictionary/`.

`HUB_NAME` (optional) is the household's name for the hub, shown at the top of every page. The pages' fonts, Lora and Patrick Hand (SIL Open Font License, `gzhub/static/fonts/`), are served by the hub itself at `/static/fonts/` (also before signing in; the pages' policy allows fonts only from the hub).
    python3 tests/test_hub.py

## The Devices tab

`GET /devices` (`pages.devices_page`, `server.devices_page`): every device a person may see (`db.devices`), from what
check-ins already record: nothing new is stored and devices send nothing new. `pages.device_status` words the last
check-in ("on" within `AWAKE`, 10 minutes); `pages.devices_summary` counts; `pages.version_key` compares versions
("behind" is against the newest version among the listed devices, not against a release feed).

## The device API (version 1)

JSON over HTTPS, under the hub's address.

| Call | Who | What |
|---|---|---|
| `GET /api/v1/hub` | anyone | `{name, version, api}`: is this a hub? |
| `POST /api/v1/enrol` | a new device | `{code, name, model, version}` → `201 {token, device: {id, name, auto_update}, owner}`. `403 bad_code`, `429 too_many_tries` |
| `POST /api/v1/checkin` | the device (GZH1, below) | `{version, model, battery, charging, accounts: [{service, server, user, host}], name, auto_update, changed: ["name", "auto_update"]}` → `{device: {id, name, auto_update}, time}`. The hub takes `name` / `auto_update` only when listed in `changed`; otherwise its own value stands and is sent back. `401 unknown_device` once removed |
| `POST /api/v1/leave` | the device (GZH1, below) | The device removes itself |
| `GET /api/v1/vault` | the device (GZH1, below) | `{person, device, key: {epk, wrapped} or null, items: [{service, sealed, rev}]}`: the device's sealed copy of its person's vault key, and their sealed sign-ins (none until the key was handed over) |

**How a device signs in (GZH1).** The token from `/enrol` isn't sent again. Each request carries `Authorization: GZH1 <device id>.<nonce>.<signature>`: a fresh random nonce (32 hex) and `HMAC-SHA-256(SHA-256(token), "GZH1 request\n" + method + "\n" + path + "\n" + nonce + "\n" + hex SHA-256 of the body)`, where `path` is the API path without the hub's prefix or the query. The hub keeps only `SHA-256(token)`, refuses a nonce it has seen from that device (table `device_nonces`, a week), and signs its answer: `X-GZ-Proof: HMAC-SHA-256(SHA-256(token), "GZH1 reply\n" + nonce + "\n" + status + "\n" + hex SHA-256 of the body)`. The device takes no answer without a good proof (`Hub.request` in `gzreader_hub.lua`), talks to a hub only over HTTPS with the certificate checked (`gzreader_tls.lua`; plain http only to 127.0.0.1), and follows no redirects. `Authorization: Bearer <token>` still works for GZreaders from before signing; their answers carry no proof.

`enrol` and `checkin` also take `pubkey` (the device's P-256 public key, 65 bytes uncompressed, in hex), and `checkin` answers with `vault: {rev, key}` (the newest sign-in's number, and whether the device has been handed its key).

`checkin` also takes `paper: {rev, feeds_rev, key, state?, feeds?, count?}` and answers `paper: {rev, feeds_rev, state?, feeds?}`: a person's daily paper (`gzhub/paper.py`).

- `state` = `{enabled, defaults: {<feed id>: bool}}`, the plain part. The device's is taken when `changed` lists `"paper"`, or when the hub has none for that person; otherwise the hub's goes back whenever the device's `rev` isn't the hub's.
- `feeds` = the person's own feeds, **sealed** (see "The vault"): the JSON list `[{url, name?, topic?, on}]` under the person's vault key, label `gzhub:paper:<person id>`. The hub can't read it and keeps only it and `count`. It goes the same way under `"paper_feeds"` and `feeds_rev`, and only to and from a device that has been handed the key (`key: true`). The vault's script writes it with `POST /credentials/paper {person, sealed, count}`.
- `checkin`'s `vault` answer carries `person` and `box: {epk, wrapped}`, the device's own sealed copy of the person's key, so it can seal and open the list.
- A database from before this, with readable feeds in it, is scrubbed at start (`paper.scrub`); the devices bring them back sealed.

A person has one library: saving a `grimmory` sign-in removes their `bookorbit` one and the other way round (`ONE_OF` in `server.py`), from the page and from a device alike; for a device the other kind counts as `have`.

`POST /api/v1/vault/item` (a device's token) `{service, label, sealed, replace?}` → `{rev}`: a device that holds its person's key sends one of its own sign-ins, sealed like any item. `409 no_key` before it has been handed the key; `409 have` when the hub already keeps one for that service and `replace` isn't `true`.

## Stickers

A device of the hub downloads sticker packs from the hub in the site's place: only the ones chosen on it (the Stickers window's + Packs). `checkin` answers `stickers: {rev}`; a device whose own number differs reads the library and brings the packs it has downloaded up to date (a pack the hub no longer has is taken off; a new one is not downloaded). The library is shaped as GZreader's site serves its packs (`docs/stickers/`):

- `GET /api/v1/stickers/index.json` (the device) → `{version: 1, rev, packs: [{slug, name, tint, edge, groups?, items: [{id, name, type, w, h, group?}]}]}`: the household's packs and the device's person's own (`sticker_packs.owner`; the same for papers, wallpapers and ornaments, and for the files). `groups` (only when the pack has sub-packs) is their names in order; an item's `group` is one of them (absent: in none). `type` is `svg` or `png`; `w` and `h` are the sticker's size on a page at 1x (the longer side 72); `id` is the first 16 hex digits of the file's SHA-256.
- `GET /api/v1/stickers/files/<id>.<type>` (the device) → the picture. A device keeps it only when its SHA-256 starts with `<id>`.

The portal's side (JSON with `X-CSRF-Token`, each answering the library as `GET /stickers/data` gives it): a manager's every pack, with `people` and each pack's `owner`; a member's own packs only (`stickers.scope_where`: anything else is "gone", and `restore` is a manager's). `POST /stickers/pack/add {name}` (a member's: their own), `/pack/rename {pack, name}`, `/pack/remove {pack}`, `/pack/order {packs: [ids]}`, `/stickers/order {pack, stickers: [ids]}`, `/stickers/rename {sticker, name}`, `/stickers/remove {sticker}`, `/stickers/move {sticker, pack, group?, before?}` (into another pack and/or one of its sub-packs, before sticker `before` or at the end of the sub-pack), `/stickers/group/add {pack, name}` (answers `made_group`), `/group/rename {group, name}`, `/group/remove {group}` (its stickers stay, in none), `/group/order {pack, groups: [ids]}`, `/stickers/restore {}`, `/stickers/pack/owner {pack, owner}` (managers: a person's id, or `null` for everyone's), and `POST /stickers/upload?pack=<id>&file=<name>` with the file as the body. A refusal is `400 {error: "refused", why}`. Uploads are checked (`stickers.inspect`): a PNG by its header; an SVG as XML without a DOCTYPE, scripts, event handlers, animation, foreign content or links out. Pictures are in the database (`stickers.data`), and served with `default-src 'none'`.

## Packs as a file

`gzhub/packfile.py` (managers only; the controls are `static/packfile.js`):

- `GET /packs/export` → every pack of the hub as one ZIP; `?kind=stickers|papers|wallpapers|ornaments` → that kind's packs; `&pack=<id>` → one pack. Written to a temporary file in the data folder and sent in pieces.
- `POST /packs/import` (the ZIP as the body, `X-CSRF-Token`; `?replace=1` puts a pack in the place of the one with its slug, else it's added under another slug) → `{packs: {kind: n}, items, replaced, left, left_packs, why, words}`. 1 GB at most.

The file: `packs.json` (`{format: "gzreader-packs", version: 1, made, libraries: {<kind>: [{slug, name, tint, edge, own, groups: [{name, in}], items: [{name, file, tile, group, ref, meta}]}]}}`; `in` and `group` are places in the pack's `groups` list), `files/<kind>/<id>.<type>` and `tiles/<kind>/<id>.png`. Reading one in goes through the same checks and limits as the pages' uploads (`stickers.inspect`, `pictures.Library.inspect`); members are read by the names the list gives (16 hex digits and a type), never unpacked to disk, and never more of one than a picture may be.

## Shared state: what a person's devices keep the same

`checkin` takes `state: {<key>: {rev, value?}}` and answers `state: {<key>: {rev, value?, conflict?, refused?}}`. Each key is one JSON document of a person's (today `games`: the game board, and `paper_settings`: the daily paper's settings; see `gzreader_hubsync.lua`). The hub looks inside one only for the Play tab, which plays the games on your own in `games` (a new version of it, under the database's lock).

- A device sends `value` when the document changed there, with the `rev` of the hub's it changed it on top of (0: it never had the hub's).
- The hub takes it only when that `rev` is its own (or it has none), and answers the new `rev`.
- Otherwise the hub's comes back with `conflict: true`: the device puts the two together and sends the result on top of that `rev` at its next check-in. So two devices that both changed a document can't overwrite each other unseen.
- With no `value`, the hub's document comes back whenever the device's `rev` isn't the hub's.
- `refused`: a document over 384 KB, or more than 24 keys for a person.

Documents are kept readable in the database and never logged. `checkin` also takes `game_stats` (below).

## Connecting a service yourself

A member's own page lists, for each category, what their Kindles say they're connected to (the check-in's `accounts`) and whether the vault keeps a sign-in for them, with a form for each service in `pages.CONNECT_FIELDS` (the vault's fields; a test keeps them in step with `static/vault.js`). The form isn't a `<form>`: without the script nothing is sent.

- `static/connect.js` seals `{v: 1, service, …fields}` for each of the person's Kindles that sent a public key: ECDH P-256 between a one-time key and the Kindle's public key, HKDF-SHA-256 (salt 32 zero bytes, info `"gzhub-vault-offer-v1" | one-time public key | the Kindle's public key`), AES-256-GCM with the label `gzhub:offer:<device id>:<service>`.
- `POST /connect {service, offers: [{device, pub, epk, sealed}]}` (the page's CSRF token as `X-CSRF-Token`): only to the person's own Kindles, and only for the public key the hub has for each. Each becomes a `connect` action (`device_actions.payload`: `{service, epk, sealed}`; a waiting one of the same service is replaced). Sent in the check-in's `actions` with the payload; once done, only `{service}` is kept.
- The Kindle (`gzreader_hubactions.lua`, `gzreader_hubvault.lua`'s `openOffer`) connects with it once Home is on screen and, when it holds the person's vault key, sends it to `POST /api/v1/vault/item` sealed under that key with `replace`.

## The game server

`gzhub/games.py`. The rules of every game live on the devices; the hub orders events and passes them along. All of these take a device's token, and a device acts for its person.

| | |
|---|---|
| `GET /api/v1/people` | `{me, people: [{id, name, stats: {<game>: {<field>: number or short text}}, together, guest_of?}]}`. Totals come from `checkin`'s `game_stats: {<game>: {…}}`; `together`: how many games that person has finished with the one asking, `wins`/`losses`: how many of those the one asking won and lost against them (the game's result's `winner`, or its glance's); `guest_of`: a guest's person |
| `GET /api/v1/messages?after=<id>` | `{messages: [{id, from, to, text, at, read}]}`: those to or from this person |
| `POST /api/v1/messages` | `{to, text}` (500 characters at most) → `{id}` |
| `POST /api/v1/messages/read` | `{upto}` → `{unread}` |
| `GET /api/v1/games` | `{me, games: […]}`: the games this person is in, the ones they're asked to (`invited` has their id), and open rooms they may join |
| `POST /api/v1/games` | `{kind, players: [ids], setup: {…}, turn?, open?, invite?}` → `{game}`. `setup` is the game's own (a seed, a board): the hub doesn't read it. `invite: [ids]`: people asked to the game (not open to anyone else; a seat kept for each; `400 bad_players` when they don't fit `seats`) |
| `GET /api/v1/games/<id>` | `{me, game: {id, kind, state, open, by, players, turn, seq, setup, result, created, updated, hub_seed, deck_left, seats, invited, glance, pace, late, hands}}`. `invited`: those asked who haven't joined or said no; `glance`: the latest a player's device said of it; `pace`: the days a turn may take (null: no limit); `late`: the turn has taken longer. `hub_seed`: the hub's own random number for the game, the same for every player (for whatever is dealt at the start); `deck_left`: how many items the hub's deck still holds (null: no deck); `hands`: once the game is over, what each player held (a game with hands) |
| `POST /api/v1/games/<id>/join` | an open room, or a game you're asked to → `{game}`; `409 full` once it has `seats` players (`setup.seats`, 2 to 12; 12 when not set), counting the seats kept for those asked |
| `POST /api/v1/games/<id>/glance` | `{glance: {…}}` (a player; 2 KB at most) → `{ok}`: what the game looks like now, as the player's device works it out (Word Tiles: `scores`, a small `board`, and once it's over `final` and `winner`), for the lists of games; the hub keeps the latest and reads only `winner` |
| `POST /api/v1/games/<id>/skip` | a late turn skipped by another player (`409 not_late`, `409 your_turn`) → `{game}`: a `skip` event `{who}`, the turn to the next seat. A game is `late` when it has a turn limit (`setup.pace`, days, 1 to 14) and its turn hasn't moved for longer |
| `POST /api/v1/games/<id>/decline` | someone asked says no → `{game}`; a `decline` event `{who}` on the list |
| `POST /api/v1/games/<id>/uninvite` | `{who}`: the game's maker takes an invite back → `{game}`; an `uninvite` event `{who}` |
| `GET /api/v1/games/<id>/events?after=<seq>&wait=<seconds>` | `{seq, turn, state, result, players, events: [{seq, by, kind, body, at}]}`. With `wait` (25 at most) the hub holds the request until there's an event past `after` |
| `POST /api/v1/games/<id>/events` | `{kind, body, after?, turn?, over?}` → `{seq}`. `kind: "move"` needs `after` = the newest `seq` (`409 stale` with the newest otherwise) and, when the game has a `turn`, must come from that person (`409 not_your_turn`); `turn` says who's next. `over: {…}` ends the game with that result. Other kinds (`chat`, `claim`, …) are just put on the list; `draw`, `join`, `decline`, `uninvite` and `skip` are the hub's own and a device can't post them. In a game with hands (`setup.hands: true`): `spend: [items]` takes them out of the poster's hand (`409 not_in_hand` for anything not held) and shows them on the event (`spent`) unless `secret: true` (then only the poster sees them, as `mine.spent`); `back: true` puts them back into the deck, shuffled; `draw: n` (20 at most) then draws that many for the poster, privately, as the next event, and answers `{seq, items}` |
| `GET /api/v1/leaderboard?period=week\|month\|all` | `{period, week, month, me, people: [{id, name}], total: [{id, n}], games: {<game>: [{id, n, best}]}, running: [{id, n, best}], challenges: [{id, n}]}`, most first. From `checkin`'s `game_stats` (each game's `played`, `week`+`wk`, `month`+`mo`, `best`; `all` the same for every game with `run`, `best_run`, `trophies`, and `hide: 1` to be left off), and the challenges each has won. `week` is the Monday of the hub's week (YYYY-MM-DD); a device's `wk` counts only while its `week` is that one |
| `POST /api/v1/games/<id>/draw` | `{count?, after?, private?}` → `{seq, items, left}`. For a game made with `setup.deck` (`{size: n}`: the numbers 1..n; or `{items: [...]}`, 500 at most): the hub shuffled it when the game was made and keeps it unseen; this takes the next `count` (1 unless set) and puts them on the list as a `draw` event, by whoever asked. `setup.draw` says who may ask: `any` (the default), `creator` or `turn` (`409 not_yours`). With `after`, only on top of the newest `seq` (two players asking at once: one draw). `409 empty` when it's all drawn, `400 no_deck` without one. `private: true`: the others see only how many (`body: {count, left}`); the drawer sees the items as `mine.items`. In a game with hands what's drawn goes into the drawer's hand. With `setup.every` (seconds, 3 to 120) the hub draws by itself: once a player has drawn the first, the hub draws the next item every that many seconds (as the game's creator), and a player's own draw is refused (`409 auto`); it draws only while someone asks for the game's news, and a request held for news (`wait`) is answered with its next draw (Bingo's rooms: every 8 s) |

**The portal's game pages.** `GET /games/<id>` draws the game's board from its events (`gzhub/boards.py`: Word Tiles, Battleship, Hangman, Bingo, Mancala, a challenge's times; it only draws, and a move that doesn't fit is left out) and a Details card. `GET /games/player/<id>` is one person's stats (`Games.person_stats`: the games with people the hub saw, by game and against each person, plus the totals their devices sent); a person whose totals say `hide` is shown only to themselves and managers.

**Keeps.** For a game where each player hides something the others ask about a piece at a time (Battleship's fleet, Hangman's word). An event of any kind may carry `keep: {<key>: <value>, …}` (128 keys at most, each 1 to 16 of `A-Z a-z 0-9 _ -`; 2 KB as JSON): the hub keeps it for that player, once per player and game (`409 kept_already`), and gives it to nobody else. `GET /api/v1/games/<id>` answers `my_keep` (the asker's own), `keeps: true` (this hub can), `keepers: [ids]`; once the game is over, `kept: {"<id>": {…}}` there and in the events' answer shows every keep. A move may carry `probe: {of: <player>, key: <key>}`: the hub writes that player's value for the key (or `null`) into the move's body as `found`, for everyone (`409 no_keep` when that player has none, or it's the mover's own). `found` in a body a device sent is always taken out, so only the hub says what was found. Battleship keeps `{"<square 1-100>": <ship 1-5>}` and its shots are `{at: <square>}`; Hangman keeps `{"<letter>": [places]}`, its `word` event says `{len, gaps}` and its guesses are `{l: <letter>}`. Either ends with an `end` event from whichever device first sees the last ship sunk or the word finished.

**Challenges.** A game of kind `challenge` is one puzzle for everyone asked (`invite`), each playing on their own: `setup` = `{game: cross|words|scramble|maze|mahjong|wordguess|groups|hive|square|pattern|triangles, title, spec, v, seats}` (`spec`: what makes the same puzzle on every device). It has no turns. Each player posts one `result` event `{done, d (seconds), h (help taken)}`; a second gets `409 done_already` (posting a result answers `{seq, state, result}`). The hub ends it once every player has a result and nobody is still asked, or 7 days after it began (when it's next looked at), with a `settled` event and the result `{winner (0: none or a tie), ranking: [{who, done, d, h, place}]}`: finished first, then `d` + 30 s per help. In `GET /api/v1/games` a challenge has `challenge: {game, title, results: [ids with a result]}` in place of its setup. The household can turn challenges off like any game kind.

**Today's word** (`gzhub/daily.py`). One Five Letters word a day for everyone: `GET /api/v1/daily/wordguess` → `{game, day, word, tries, results: [{id, name, tries, won}], me}` (`day`: the hub's own date; a new word at its midnight), `POST /api/v1/daily/wordguess` `{day, tries, won}` → `{day, results, me}` puts the caller's result: one per person per day, the first stands, for today or yesterday (`409 wrong_day` otherwise). The word comes from the Kindle's own list in an order of this hub's own (a key made once, in `hub_settings`), so none repeats until all have come. The Games page shows who has played, never the word. Nothing of it is logged.

**Guests.** A device that sends `X-GZ-Guest: <name>` (percent-encoded UTF-8, 30 characters at most) on a game call plays as a guest of its person: a player of their own (table `guests`; a `users` row that can't sign in, named "<name> (<person>'s guest)"), made the first time a name is used, the same guest for the same name. A person has at most 8 guests (`409 too_many_guests`); a guest not played as for 30 days is forgotten with their games. Guests aren't on Users, have no devices, sign-ins or paper, and go when their person is removed. So two devices signed in as one person can play each other: one hands itself to a friend.

`checkin` answers `games: {unread, your_turn, invites}`. Message texts and events are kept readable in the database and never logged. What a move means is the devices' business: the hub can't tell a legal move from an illegal one.

## The AI gateway

`gzhub/aigateway.py`. One AI key on the hub for the household: Kindles ask through the hub and never hold the key.

- **Setting it up** (managers, **AI** → **Settings**, `/ai/settings`): the service (Claude, or one that speaks OpenAI's Chat Completions API, with its address), the model, and the key. The key is kept in `/data/ai_key` (mode 600), not in the database, so the nightly database copies don't carry it. `HUB_AI_KEY` in the environment is used instead when set, and can't be changed on the page.
- **Asking**: `POST /api/v1/ai/ask`, signed like a device's other requests, `{text, system, history: [{role, text}], pngs: [base64 PNG], max_tokens, what}` → `{text, model}`. Errors: `409 no_gateway`, `402 limit` with `whose` (`person` or `household`: whose monthly limit is reached), `502 service` with `why`, `400 bad_request`. The hub asks again once, changed, where the Kindle used to (an OpenAI-style model that wants `max_completion_tokens`; an answer cut off before any text). `checkin` answers `ai: {on, name, model}` or `{on: false}`.
- **Usage**: each request is a row in `ai_usage`: when, person, Kindle, what it was for (`what`, the Kindle's word), model, tokens in and out (the service's own count), cost, time taken, and whether it worked. What was asked and answered is never kept or logged. Rows older than 400 days are deleted.
- **Cost** is worked out from the prices on the AI tab, in USD per million tokens. Claude's are filled in from Anthropic's list as of December 2026 (Haiku 5.5 $0.10/$0.50, Sonnet 5.5 $2/$10, Opus 5.5 $4/$20). A dated model name is priced as its undated one. A model with no price counts as $0, and the page says so.
- **Limits**: a month's limit in USD for the household (everyone's spending together) and one per person; months are UTC. With `alert` on, the activity log notes it once a month (`ai_limit`) when a person or the household reaches 80%.
- **People's pages** (Users): while the gateway is ready (`Gateway.ready`: on, a key, a model), every person's AI shows as connected through it (`entry["hub_ai"]`: the service, the model, this month's spending, their limit, and `over` once a limit is reached), with a green dot (amber when `over`) and its line at the top of the AI section (`pages.hub_ai_html`); a key of their own, sealed in the vault, is offered after it. The dots and the AI tile carry `data-hub`, which `vault.js` keeps when it redraws the marks.
- **Try it**: `POST /ai/test` (managers) asks for one word with the saved key and model; recorded as a request (`what` "test", no Kindle) and shown as "Last tried" on Settings. Who set the key and when are kept in the settings (never the key).
- **The page**: `GET /ai?period=month|30|all&failed=1`. Managers see the household, members their own use.

## The daily paper

`gzhub/dailypaper.py`. The hub makes each Kindle's daily paper: feeds, whole stories and pictures fetched once for the household (in parallel, kept: a feed 75 minutes, a page 2 days, a picture 3 days), summaries and the order through the AI gateway (a summary once a story, kept 4 days in `paper_summaries`).

- **The feeds**: a Kindle sends the list its paper is made from (`[{url, name, topic}]`, GZreader's own that are ticked and the person's own) only with a request for an edition, after `GET /api/v1/paper/status` (`{on}`, signed; asked before each try) says the hub makes papers; never at check-in (a `paper.list` an older Kindle sends is ignored). Kept in `/data/paper/feeds/<person>.json` (mode 600), not in the database, and deleted (with the jobs, previews and fetched feeds) when **Make the paper on the hub** is turned off, or at start when it's off; sealed feed sync is untouched. The check-in answer's `paper.edition` says whether the hub makes papers. An address is never logged: its site only.
- **An edition**: `POST /api/v1/paper/edition {day, tz, feeds, full, pictures, ai, ai_order, good, screen: {w, h, colour}}` → `200` the edition in `gzreader_daily.lua`'s shape (with `made_by: "hub"`; `ai: "hub"`, `summaries` and `ai_order` when the hub's AI did them; a story's picture as `pic: {id, kind}`), or `202 {wait}` while it's being made (a reverse proxy may cut a request after 100 s), `400`, or `502 {error}`. `GET /api/v1/paper/pictures/<id>` serves a picture.
- **Laid out for the Kindle**: of the sizes a feed offers a picture in (`media:content` widths, `srcset`), the smallest at least two thirds of the screen's width; with pictures on, the AI is asked to open with a story with a picture.
- **Made ahead**: every 10 minutes the hub looks for people whose local time (their Kindle's `tz`) is between 4 and 5 and who read a paper made here in the last 7 days, and makes theirs once that day, so feeds, pages, pictures and summaries are waiting. Its AI use is counted under the person, with no Kindle ("The hub" on the AI tab).
- Feeds and pages are read as `gzreader_feeds.lua` and `gzreader_article.lua` read them, in Python.
- **The household's settings** (Customization → Daily paper, `/dailypaper`; `hub_settings` key `paper_hub`): made on the hub or not (off: `409 off`, and the check-in's `paper.edition` is false, so Kindles make their own), made ahead and its hour, whole stories, stories from each feed and in each section, and up to 12 feeds of the household's own, added to everyone's.
- **Previews**: `/paper/<person>/preview` (managers; a member their own) and `/dailypaper/preview` (GZreader's own feeds, `DEFAULT_URLS`, and the household's), laid out as a newspaper page; pictures from `/paper/pictures/<id>`. Made in the background (the page says so and is asked again); a preview asks the AI for nothing.
- **The AI's part** (AI → Settings → Daily paper summaries; the gateway's `paper_on`, `paper_model`): off, the gateway refuses `what: "paper"` (`403 paper_off`) and the hub writes none; `paper_model` is the model asked for the paper.

## Sleep and wallpaper

`gzhub/sleepwall.py`, the Customization tab's first page (`/sleep-and-wallpaper`, `static/sleepwall.js`): a person's Home background and sleep screen, kept in their shared-state document `wallpaper` (above; on the Kindle, `gzreader_wallsync.lua`), so every Kindle of theirs has the same ones and a change made on one goes to the others.

- The document: `home = {pic: none|pack|file|immich|other, pack, id (pic pack: a wallpaper pack's slug and a picture's id), name (pic file: a Kindle's own picture), opacity (0–100), invert}` and `sleep = {mode (gzsleepmode.lua's: auto, cover, random_image, readingprogress, bookstatus, gz_calendar, gz_calendar_week, disable…), source: folder|immich|hub, pack (source hub)}`.
- `GET /sleep-and-wallpaper/data[?person=<id>]` → `{rev, known, settings: {home, sleep}, packs: [{id, slug, name, own, items: [{id, name, type, tile}]}], upload, limits, person}`: the wallpaper packs the person's Kindles can download (theirs first). `?person=` is a manager's; a member asking for someone else gets 404.
- `POST /sleep-and-wallpaper/save {person?, rev, home, sleep}` writes a new version of the document, as the Play tab does `games` (under the database's lock), only on top of `rev`: otherwise `409 {error: "changed", …the data as it is now}`. A picture must be one of the person's packs' (household or own); a Kindle's own picture (`file`, `other`) can only be kept as it is. Logged without names; the activity log notes who changed whose.
- `POST /sleep-and-wallpaper/pack {person?}` → `{pack}`: the person's own wallpaper pack "Your pictures" (origin `pictures`), made the first time; the page uploads into it through `/wallpapers/upload` and `/wallpapers/tile`.

## The vault

The vault's script on a manager's Users page (`gzhub/static/vault.js`) does all the encryption in the manager's browser; the hub stores what it's given.

- **Sealed** = AES-256-GCM as `hex(nonce 12 | ciphertext | tag 16)`, with a label as additional data.
- **Passphrase key** = PBKDF2-HMAC-SHA-256 (600,000 rounds, a 16-byte salt kept at the hub). The hub also keeps `proof` = sealed `"gzhub-vault"`, label `gzhub:check`, so a wrong passphrase is noticed.
- **A person's vault key** = 32 random bytes, sealed under the passphrase key, label `gzhub:person:<person id>`.
- **A sign-in** = JSON `{v: 1, service, server, …}` sealed under the person's vault key, label `gzhub:item:<person id>:<service>`. Fields by service are in `SERVICES` in `vault.js`.
- **A passkey** (a manager's, instead of the passphrase): the passphrase key's 32 bytes, sealed under HKDF-SHA-256(the passkey's WebAuthn PRF output for a random 32-byte salt; salt 32 zero bytes; info `"gzhub-vault-passkey-v1"`), label `gzhub:passkey:<credential id, base64url>`. The hub keeps the credential id, the salt (hex), the sealed key, a name and when it was added and last used, per manager (table `vault_passkeys`, at most 10 each). Routes (a manager's session and CSRF header): `POST /credentials/passkey {credential, salt, sealed, name}` → `{id}` (`409 too_many` past 10, or a credential already kept), `POST /credentials/passkey/remove {id}`, `POST /credentials/passkey/used {id}`; `GET /credentials/data` lists the manager's own under `passkeys`, with `me: {id, name}`. The hub never checks the WebAuthn assertion: it isn't a sign-in, and nothing the hub keeps opens without the passkey's PRF.
- **For a device** = the person's vault key sealed under HKDF-SHA-256(ECDH P-256 between a one-time key and the device's public key; salt 32 zero bytes; info `"gzhub-vault-wrap-v1" | one-time public key | device public key`), label `gzhub:device:<device id>`. The hub keeps the one-time public key (`epk`) beside it.
- **The household key** = 32 random bytes, made once by the vault's script (when the padlock opens and no person has one) and kept for each person as their vault item `house`: `{v: 1, service: "house", key: <64 hex>}` sealed like a sign-in (`UNLISTED`: not under a heading of their page; a device can't send one). `POST /credentials/house {items: [{person, sealed}]}`. A device gets it as `house: {sealed, rev}` in `GET /api/v1/vault`, apart from `items` (a GZreader before it would call it a sign-in that didn't work), and `checkin`'s `vault` has `house: true` once its person has it.
- **What every device shares** (`SHARED`, table `shared_items`): the Wi‑Fi networks (`gzreader_hubwifi.lua`), `{v: 1, service: "wifi", networks: [{name, psk} or {name, open: true}]}` sealed under the household key, label `gzhub:shared:wifi`. A device with a key gets `shared: [{service, sealed, rev}]` in `GET /api/v1/vault` and `shared: <rev>` in `checkin`'s `vault`; it sends a new list with `POST /api/v1/vault/item {service: "wifi", sealed, label, base}`, the Users page's card with `POST /credentials/shared {service, sealed, label, base}`. Taken only when `base` is the rev kept now (0 for none); `409 changed` otherwise, so two Kindles can't overwrite each other unseen. Each only in the answers when there is one.

The image is built and published by `.github/workflows/gzreader-hub.yml`
as `ghcr.io/9retirement6irk/gzreader-hub` (`latest` from main; a release's
name when a GZreader release is published).

Sub-packs (`gzhub/subpacks.py`) nest three deep: the group tables' `parent` column (added to older databases at start). `POST …/group/add {pack, name, parent?}`, `…/group/move {group, parent, before}` (with what's inside; never into itself, never deeper), and removing one leaves its items and sub-packs in its parent. Devices get the names as paths, "Lines › Wide", each after the one it's in, cut to the 60 bytes a Kindle keeps. The pages (`static/subpacks.js`, `static/inline.js`) edit names in place and ask before removing in place: no `prompt`/`confirm`.

Ornaments (`pictures.Library(db, "ornaments")`, the Wallpapers tab's second sub-tab `/ornaments`): GZreader's own packs from `gzhub/ornament_packs` (the site's `docs/ornaments`, written by `tools/gzreader/make_ornament_packs.py`). An ornament is a grey PNG with transparency, its `tile` its colour picture; `tall`, `season`, `when` and `key` are kept in the picture's `meta` (JSON) and served with it. Devices read `/api/v1/ornaments/…`; `checkin` answers `ornaments: {rev}`.
