"""The hub's database: one SQLite file, one connection, one lock.

Nothing here holds a secret in the clear: passwords are scrypt hashes, and
session cookies, device tokens and enrolment codes are kept as SHA-256
hashes of the random values handed out.
"""
import hashlib
import json
import os
import secrets
import sqlite3
import threading
import time

SCHEMA = 17

TABLES = """
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY,
    username TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL DEFAULT '',
    email TEXT NOT NULL DEFAULT '',
    oidc_sub TEXT UNIQUE,
    pw_hash TEXT,
    is_admin INTEGER NOT NULL DEFAULT 0,
    created INTEGER NOT NULL
);
-- Guests: a friend handed one of a person's devices plays games on the hub as a player of their own (server.py,
-- X-GZ-Guest). A guest is a users row that can't sign in (no password, no single sign-on) and isn't one of the
-- household: not on Users, no devices, sign-ins or paper.
CREATE TABLE IF NOT EXISTS guests (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    host INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    last_used INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS card_themes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    names TEXT NOT NULL,
    UNIQUE(user_id, names)
);
CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    csrf TEXT NOT NULL,
    expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS enrol_codes (
    code_hash TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS devices (
    id INTEGER PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    model TEXT NOT NULL DEFAULT '',
    version TEXT NOT NULL DEFAULT '',
    battery INTEGER,
    charging INTEGER,
    accounts TEXT NOT NULL DEFAULT '[]',
    auto_update INTEGER NOT NULL DEFAULT 0,
    enrolled INTEGER NOT NULL,
    last_seen INTEGER,
    health TEXT NOT NULL DEFAULT '{}',
    backup_every TEXT NOT NULL DEFAULT 'off'
);
-- The vault (see server.py): everything here is either public (a device's
-- public key, a service's name) or ciphertext only a browser holding the
-- vault passphrase, or a device holding its private key, can open.
CREATE TABLE IF NOT EXISTS vault (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    salt TEXT NOT NULL,
    iterations INTEGER NOT NULL,
    proof TEXT NOT NULL,
    rev INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS person_keys (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    wrapped TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS device_keys (
    device_id INTEGER PRIMARY KEY REFERENCES devices(id) ON DELETE CASCADE,
    pubkey TEXT NOT NULL,
    epk TEXT,
    wrapped TEXT
);
-- a manager's passkeys that unlock the vault (static/vault.js): the passkey's id (public), the salt its PRF is
-- asked with, and the passphrase's key sealed under what the passkey's PRF gives (only that passkey opens it)
CREATE TABLE IF NOT EXISTS vault_passkeys (
    id INTEGER PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    credential TEXT NOT NULL UNIQUE,
    salt TEXT NOT NULL,
    sealed TEXT NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    created INTEGER NOT NULL,
    used INTEGER
);
CREATE TABLE IF NOT EXISTS vault_items (
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    service TEXT NOT NULL,
    label TEXT NOT NULL DEFAULT '',
    sealed TEXT NOT NULL,
    rev INTEGER NOT NULL,
    PRIMARY KEY (user_id, service)
);
-- what every device of the hub shares (server.py's SHARED: the Wi-Fi networks), sealed with the household key that
-- the vault's page seals for each person (their vault item "house"): the hub can't read it
CREATE TABLE IF NOT EXISTS shared_items (
    service TEXT PRIMARY KEY,
    label TEXT NOT NULL DEFAULT '',
    sealed TEXT NOT NULL,
    rev INTEGER NOT NULL
);
-- a person's own daily paper feeds: sealed under their vault key (gzhub/paper.py), with how many there are
CREATE TABLE IF NOT EXISTS paper_feeds (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    sealed TEXT NOT NULL,
    count INTEGER NOT NULL DEFAULT 0,
    rev INTEGER NOT NULL
);
-- what a person's devices keep the same between them (the game board, the daily paper's settings, …):
-- one JSON document a key, and a number that goes up with each change
CREATE TABLE IF NOT EXISTS states (
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    key TEXT NOT NULL,
    value TEXT NOT NULL,
    rev INTEGER NOT NULL,
    PRIMARY KEY (user_id, key)
);
-- the game server (gzhub/games.py)
CREATE TABLE IF NOT EXISTS game_stats (
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    game TEXT NOT NULL,
    stats TEXT NOT NULL,
    updated INTEGER NOT NULL,
    PRIMARY KEY (user_id, game)
);
CREATE TABLE IF NOT EXISTS messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    from_user INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    to_user INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    text TEXT NOT NULL,
    at INTEGER NOT NULL,
    read_at INTEGER
);
CREATE TABLE IF NOT EXISTS games (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL,
    state TEXT NOT NULL,
    open INTEGER NOT NULL DEFAULT 0,
    created_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    seq INTEGER NOT NULL DEFAULT 0,
    turn INTEGER,
    setup TEXT NOT NULL,
    result TEXT
);
CREATE TABLE IF NOT EXISTS game_players (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    seat INTEGER NOT NULL,
    PRIMARY KEY (game_id, user_id)
);
-- what only the hub knows of a game: its seed (handed out) and the deck it draws from (never handed out)
CREATE TABLE IF NOT EXISTS game_secrets (
    game_id INTEGER PRIMARY KEY REFERENCES games(id) ON DELETE CASCADE,
    seed INTEGER NOT NULL,
    deck TEXT
);
CREATE TABLE IF NOT EXISTS game_events (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    seq INTEGER NOT NULL,
    user_id INTEGER,
    kind TEXT NOT NULL,
    body TEXT NOT NULL,
    at INTEGER NOT NULL,
    PRIMARY KEY (game_id, seq)
);
-- a game with hands (setup.hands): what each player holds, drawn from the deck (never handed out until the game is over)
CREATE TABLE IF NOT EXISTS game_hands (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    items TEXT NOT NULL,
    PRIMARY KEY (game_id, user_id)
);
-- what a player has the hub keep for a game, unseen by the others until it's over (Battleship's fleet, Hangman's word):
-- a small table of keys and values; another player's move can look one key up (`probe`)
CREATE TABLE IF NOT EXISTS game_keeps (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    data TEXT NOT NULL,
    PRIMARY KEY (game_id, user_id)
);
-- what goes with an event: the items it spent from a hand (for everyone), and what only its player sees (a private draw's items, a secret spend)
CREATE TABLE IF NOT EXISTS game_event_extra (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    seq INTEGER NOT NULL,
    spent TEXT,
    private TEXT,
    PRIMARY KEY (game_id, seq)
);
-- invites to a game (gzhub/games.py): who's asked, by whom; they join it (and the invite goes) or say no
CREATE TABLE IF NOT EXISTS game_invites (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    invited_by INTEGER NOT NULL,
    at INTEGER NOT NULL,
    PRIMARY KEY (game_id, user_id)
);
-- what a game looks like now, as its players' devices last said (gzhub/games.py's glance): scores, a small board, the winner
CREATE TABLE IF NOT EXISTS game_glance (
    game_id INTEGER PRIMARY KEY REFERENCES games(id) ON DELETE CASCADE,
    body TEXT NOT NULL,
    by_user INTEGER NOT NULL,
    at INTEGER NOT NULL
);
-- playing again (gzhub/games.py's `next`): the game made after a game, by one of its players
CREATE TABLE IF NOT EXISTS game_next (
    game_id INTEGER PRIMARY KEY REFERENCES games(id) ON DELETE CASCADE,
    next_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    by_user INTEGER,
    at INTEGER NOT NULL
);
-- Leave game (gzhub/games.py's `hide`, gzhub/play.py's leave): a game someone left that goes on without them. They
-- keep their place in it (its list of moves is played again with them in it, out of the game), but it's off their lists
CREATE TABLE IF NOT EXISTS game_left (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at INTEGER NOT NULL,
    PRIMARY KEY (game_id, user_id)
);
-- a guest without a Kindle, asked to a game with a link to play on the hub's pages (gzhub/games.py's guest links,
-- gzhub/play.py's guest page): what the link holds is kept only as its SHA-256, as a device's token is. The link is
-- the guest's: it opens the games they play in or are asked to, and goes when they're forgotten (30 days unplayed)
CREATE TABLE IF NOT EXISTS guest_links (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    token_hash TEXT NOT NULL UNIQUE,
    guest_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    game_id INTEGER REFERENCES games(id) ON DELETE SET NULL,
    by_user INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_at INTEGER NOT NULL,
    used_at INTEGER
);
-- a code for people without a Kindle to join a game with, on the /join page (gzhub/games.py's make_code): its SHA-256
CREATE TABLE IF NOT EXISTS game_codes (
    code_hash TEXT PRIMARY KEY,
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    by_user INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    expires INTEGER NOT NULL
);
-- a table game the hub referees (gzhub/tables.py): the table itself, unseen (the dice, the deck, every hand), and a
-- number that goes up with each move
CREATE TABLE IF NOT EXISTS table_states (
    game_id INTEGER PRIMARY KEY REFERENCES games(id) ON DELETE CASCADE,
    body TEXT NOT NULL,
    rev INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
-- a challenge played on the hub's page (gzhub/challenges.py): each player's own copy of its puzzle, as far as they've
-- got, the time of their first move and the helps taken
CREATE TABLE IF NOT EXISTS challenge_plays (
    game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    body TEXT NOT NULL,
    began INTEGER,
    helps INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (game_id, user_id)
);
-- a person's daily paper (gzhub/paper.py): JSON, and a number that goes up with each change
CREATE TABLE IF NOT EXISTS papers (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    state TEXT NOT NULL,
    rev INTEGER NOT NULL
);
-- The activity log (server.py's Hub.activity): what happened on the hub, by whom, to whom, newest last. The text
-- is the hub's own words, with names and service names only: never a password, token, code or sign-in. Kept
-- HUB_ACTIVITY_DAYS days. A person or device that's gone keeps its lines (their ids are just no longer found).
CREATE TABLE IF NOT EXISTS activity (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    at INTEGER NOT NULL,
    kind TEXT NOT NULL,
    text TEXT NOT NULL,
    actor INTEGER,
    person INTEGER,
    device INTEGER,
    origin TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS activity_person ON activity (person, id);
-- Actions asked of a device from the hub's page (server.py's ACTIONS): waiting (for its next check-in), sent (in a
-- check-in's answer), then done or failed with the device's note. The last ACTIONS_KEPT of each device are kept.
CREATE TABLE IF NOT EXISTS device_actions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id INTEGER NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    action TEXT NOT NULL,
    by_user INTEGER,
    at INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'waiting',
    sent_at INTEGER,
    done_at INTEGER,
    note TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS device_actions_device ON device_actions (device_id, id);
-- Kindle backups (gzhub/backups.py): each a file in <data>/backups/<person>/<id>.gzb, sealed on the Kindle under its
-- person's vault key (the hub can't open it); here only what's on the label. A backup stays when its Kindle is removed
-- (device_id becomes NULL: a new Kindle of theirs can take it), and goes with its person.
CREATE TABLE IF NOT EXISTS backups (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_id INTEGER REFERENCES devices(id) ON DELETE SET NULL,
    device_name TEXT NOT NULL,
    model TEXT NOT NULL DEFAULT '',
    version TEXT NOT NULL DEFAULT '',
    kind TEXT NOT NULL,
    made_at INTEGER NOT NULL,
    size INTEGER NOT NULL,
    what TEXT NOT NULL DEFAULT '[]'
);
-- The hub as an AI gateway (gzhub/aigateway.py): each request a Kindle sent through it, never what was asked
CREATE TABLE IF NOT EXISTS ai_usage (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    at INTEGER NOT NULL,
    user_id INTEGER,
    device_id INTEGER,
    what TEXT NOT NULL DEFAULT '',
    model TEXT NOT NULL DEFAULT '',
    tokens_in INTEGER NOT NULL DEFAULT 0,
    tokens_out INTEGER NOT NULL DEFAULT 0,
    cost REAL NOT NULL DEFAULT 0,
    ms INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS ai_usage_at ON ai_usage (at);
-- The hub's own settings, set on its pages (gzhub/games.py's household: "games" → which games are played online, …)
CREATE TABLE IF NOT EXISTS hub_settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
-- Today's word (gzhub/daily.py): how each person did with a day's word; one each a day
CREATE TABLE IF NOT EXISTS daily_results (
    game TEXT NOT NULL,
    day TEXT NOT NULL,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    tries INTEGER NOT NULL,
    won INTEGER NOT NULL,
    at INTEGER NOT NULL,
    PRIMARY KEY (game, day, user_id)
);
-- Signed requests (server.py, GZH1): each request's nonce, so none can be sent twice.
CREATE TABLE IF NOT EXISTS device_nonces (
    device_id INTEGER NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    nonce TEXT NOT NULL,
    at INTEGER NOT NULL,
    PRIMARY KEY (device_id, nonce)
);
-- small facts of the hub itself, by name (the sticker library's version, …)
CREATE TABLE IF NOT EXISTS meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
-- the sticker packs every device of the hub has (gzhub/stickers.py); a sticker's picture is kept here whole
CREATE TABLE IF NOT EXISTS sticker_packs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    tint TEXT NOT NULL,
    edge TEXT NOT NULL,
    pos INTEGER NOT NULL,
    origin TEXT NOT NULL DEFAULT '',
    owner INTEGER REFERENCES users(id) ON DELETE CASCADE  -- (a person's own pack; NULL: the household's)
);
CREATE TABLE IF NOT EXISTS stickers (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pack_id INTEGER NOT NULL REFERENCES sticker_packs(id) ON DELETE CASCADE,
    pos INTEGER NOT NULL,
    name TEXT NOT NULL,
    type TEXT NOT NULL,
    w INTEGER NOT NULL,
    h INTEGER NOT NULL,
    file TEXT NOT NULL,
    data BLOB NOT NULL
);
CREATE INDEX IF NOT EXISTS stickers_by_file ON stickers (file);
-- a sticker pack's sub-packs (gzhub/subpacks.py); a sticker's `grp` (added on start: gzhub/subpacks.ensure_column) names one
CREATE TABLE IF NOT EXISTS sticker_groups (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pack_id INTEGER NOT NULL REFERENCES sticker_packs(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    pos INTEGER NOT NULL
);
-- packs of other pictures every device of the hub can download (gzhub/pictures.py: `kind` "papers"); a picture is kept here whole,
-- with the small picture a Kindle's window shows for it (`tile`), when it has one
CREATE TABLE IF NOT EXISTS picture_packs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL,
    slug TEXT NOT NULL,
    name TEXT NOT NULL,
    tint TEXT NOT NULL,
    edge TEXT NOT NULL,
    pos INTEGER NOT NULL,
    origin TEXT NOT NULL DEFAULT '',
    owner INTEGER REFERENCES users(id) ON DELETE CASCADE,  -- (a person's own pack; NULL: the household's)
    UNIQUE (kind, slug)
);
CREATE TABLE IF NOT EXISTS pictures (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pack_id INTEGER NOT NULL REFERENCES picture_packs(id) ON DELETE CASCADE,
    pos INTEGER NOT NULL,
    name TEXT NOT NULL,
    type TEXT NOT NULL,
    w INTEGER NOT NULL,
    h INTEGER NOT NULL,
    file TEXT NOT NULL,
    data BLOB NOT NULL,
    tile_file TEXT,
    tile BLOB
);
CREATE INDEX IF NOT EXISTS pictures_by_file ON pictures (file);
CREATE INDEX IF NOT EXISTS pictures_by_tile ON pictures (tile_file);
-- a picture pack's sub-packs (gzhub/subpacks.py); a picture's `grp` names one
CREATE TABLE IF NOT EXISTS picture_groups (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pack_id INTEGER NOT NULL REFERENCES picture_packs(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    pos INTEGER NOT NULL
);
"""


# Columns added after their table was first made: (table, column, its definition), each added when missing.
COLUMNS = [
    # (whose a pack is: a person's own, gone with them; NULL, the household's, as every pack was before: gzhub/stickers.py)
    ("sticker_packs", "owner", "INTEGER REFERENCES users(id) ON DELETE CASCADE"),
    ("picture_packs", "owner", "INTEGER REFERENCES users(id) ON DELETE CASCADE"),
    # Paper only. NULL inherits, '' explicitly starts notes without tags.
    ("picture_packs", "drawing_tags", "TEXT"),
    ("pictures", "drawing_tags", "TEXT"),
    ("devices", "health", "TEXT NOT NULL DEFAULT '{}'"),  # (SCHEMA 11: gzhub/server.py's clean_health)
    ("devices", "backup_every", "TEXT NOT NULL DEFAULT 'off'"),  # (SCHEMA 13: gzhub/backups.py: off, day, week)
    # (a "connect" action's sign-in, sealed for that one Kindle by its person's browser: {service, epk, sealed}; only
    # {service} once it's done)
    ("device_actions", "payload", "TEXT NOT NULL DEFAULT ''"),
]


def digest(value):
    """What's kept of a random token or code: its SHA-256, in hex."""
    return hashlib.sha256(value.encode()).hexdigest()


class Database:
    def __init__(self, path):
        folder = os.path.dirname(path)
        if folder:
            os.makedirs(folder, mode=0o700, exist_ok=True)
        # SQLite takes the permissions for its WAL and shared memory from
        # the database when opening them. Secure these before any writes,
        # including files left after an interrupted run.
        if path and path != ":memory:":
            for suffix in ("", "-wal", "-shm", "-journal"):
                flags = os.O_RDWR | getattr(os, "O_NOFOLLOW", 0)
                if not suffix:
                    flags |= os.O_CREAT
                try:
                    fd = os.open(os.fspath(path) + suffix, flags, 0o600)
                except FileNotFoundError:
                    if suffix:
                        continue
                    raise
                try:
                    os.fchmod(fd, 0o600)
                finally:
                    os.close(fd)
        self.lock = threading.RLock()
        self.conn = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
        self.conn.row_factory = sqlite3.Row
        self.conn.execute("PRAGMA foreign_keys = ON")
        self.conn.execute("PRAGMA journal_mode = WAL")
        self.conn.execute("PRAGMA secure_delete = ON")  # (what's removed is overwritten, not left in the file)
        with self.lock:
            self.conn.executescript(TABLES)
            # (columns added to a table an older hub made: CREATE TABLE IF NOT EXISTS leaves that table as it was)
            for table, column, kind in COLUMNS:
                have = [row["name"] for row in self.conn.execute("PRAGMA table_info(%s)" % table)]
                if column not in have:
                    self.conn.execute("ALTER TABLE %s ADD COLUMN %s %s" % (table, column, kind))
            self.conn.execute("PRAGMA user_version = %d" % SCHEMA)

    def run(self, sql, args=()):
        with self.lock:
            return self.conn.execute(sql, args)

    def one(self, sql, args=()):
        with self.lock:
            return self.conn.execute(sql, args).fetchone()

    def all(self, sql, args=()):
        with self.lock:
            return self.conn.execute(sql, args).fetchall()

    def close(self):
        with self.lock:
            self.conn.close()

    # ------------------------------------------------------------ users
    def user_count(self):
        return self.one("SELECT COUNT(*) AS n FROM users")["n"]

    def user(self, user_id):
        return self.one("SELECT * FROM users WHERE id = ?", (user_id,))

    def user_by_name(self, username):
        return self.one("SELECT * FROM users WHERE username = ? COLLATE NOCASE", (username,))

    def user_by_sub(self, sub):
        return self.one("SELECT * FROM users WHERE oidc_sub = ?", (sub,))

    def add_user(self, username, display_name="", email="", pw_hash=None, oidc_sub=None, is_admin=False):
        cur = self.run(
            "INSERT INTO users (username, display_name, email, pw_hash, oidc_sub, is_admin, created) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (username, display_name, email, pw_hash, oidc_sub, 1 if is_admin else 0, int(time.time())))
        return cur.lastrowid

    def people(self):
        """Everyone in the household (not guests), with how many devices each has, managers first."""
        return self.all(
            "SELECT users.*, (SELECT COUNT(*) FROM devices WHERE devices.user_id = users.id) AS device_count "
            "FROM users WHERE users.id NOT IN (SELECT user_id FROM guests) ORDER BY is_admin DESC, username COLLATE NOCASE")

    GUESTS_EACH = 8          # guests one person's devices may have at once
    GUEST_DAYS = 30          # a guest not played as for this long is forgotten (with their games)

    def guest_for(self, host, name):
        """The player a guest of `host` called `name` is (made the first time): their user id, or None when `host`
        has GUESTS_EACH guests already. The same name is the same guest, whatever the letter case."""
        now = int(time.time())
        with self.lock:
            for old in self.all("SELECT user_id FROM guests WHERE host != user_id AND last_used < ?", (now - self.GUEST_DAYS * 86400,)):
                self.run("DELETE FROM users WHERE id = ?", (old["user_id"],))
            row = self.one("SELECT user_id FROM guests WHERE host = ? AND name = ? COLLATE NOCASE", (host, name))
            if row:
                self.run("UPDATE guests SET last_used = ? WHERE user_id = ?", (now, row["user_id"]))
                return row["user_id"]
            if self.one("SELECT COUNT(*) AS n FROM guests WHERE host = ?", (host,))["n"] >= self.GUESTS_EACH:
                return None
            host_row = self.user(host)
            hosted_by = (host_row["display_name"] or host_row["username"]) if host_row else "?"
            cur = self.run("INSERT INTO users (username, display_name, created) VALUES (?, ?, ?)",
                           ("~guest~%d~%s" % (host, secrets.token_hex(4)), "%s (%s's guest)" % (name, hosted_by), now))
            self.run("INSERT INTO guests (user_id, host, name, last_used) VALUES (?, ?, ?, ?)", (cur.lastrowid, host, name, now))
            return cur.lastrowid

    def is_guest(self, user_id):
        return self.one("SELECT 1 FROM guests WHERE user_id = ?", (user_id,)) is not None

    def update_user(self, user_id, **fields):
        allowed = {"display_name", "email", "pw_hash", "oidc_sub", "is_admin"}
        names = [k for k in fields if k in allowed]
        if not names:
            return
        self.run("UPDATE users SET %s WHERE id = ?" % ", ".join(k + " = ?" for k in names),
                 [fields[k] for k in names] + [user_id])

    def remove_user(self, user_id):
        """The person, their sign-ins and their devices (which lose their tokens), and their guests."""
        with self.lock:
            self.run("DELETE FROM users WHERE id IN (SELECT user_id FROM guests WHERE host = ?)", (user_id,))
            self.run("DELETE FROM users WHERE id = ?", (user_id,))

    # ------------------------------------------------------------ daily paper
    def paper(self, user_id):
        """(state as JSON text, rev), or (None, 0) for a person whose paper the hub hasn't been given."""
        row = self.one("SELECT state, rev FROM papers WHERE user_id = ?", (user_id,))
        return (row["state"], row["rev"]) if row else (None, 0)

    def set_paper(self, user_id, state_json):
        """Keep `state_json` as the person's paper; returns its new rev (the same one if nothing changed)."""
        with self.lock:
            old, rev = self.paper(user_id)
            if old == state_json:
                return rev
            self.run("INSERT INTO papers (user_id, state, rev) VALUES (?, ?, 1) "
                     "ON CONFLICT(user_id) DO UPDATE SET state = excluded.state, rev = papers.rev + 1", (user_id, state_json))
            return rev + 1

    # ------------------------------------------------------------ shared state
    def state(self, user_id, key):
        """(value as JSON text, rev), or (None, 0)."""
        row = self.one("SELECT value, rev FROM states WHERE user_id = ? AND key = ?", (user_id, key))
        return (row["value"], row["rev"]) if row else (None, 0)

    def state_keys(self, user_id):
        return [row["key"] for row in self.all("SELECT key FROM states WHERE user_id = ? ORDER BY key", (user_id,))]

    def set_state(self, user_id, key, value_json):
        """Keep the document; returns its new rev (the same one if nothing changed)."""
        with self.lock:
            old, rev = self.state(user_id, key)
            if old == value_json:
                return rev
            self.run("INSERT INTO states (user_id, key, value, rev) VALUES (?, ?, ?, 1) "
                     "ON CONFLICT(user_id, key) DO UPDATE SET value = excluded.value, rev = states.rev + 1", (user_id, key, value_json))
            return rev + 1

    def paper_feeds(self, user_id):
        """A person's own feeds as kept: (sealed, count, rev), or (None, 0, 0)."""
        row = self.one("SELECT sealed, count, rev FROM paper_feeds WHERE user_id = ?", (user_id,))
        return (row["sealed"], row["count"], row["rev"]) if row else (None, 0, 0)

    def set_paper_feeds(self, user_id, sealed, count):
        """Keep the sealed list; returns its new rev."""
        with self.lock:
            self.run("INSERT INTO paper_feeds (user_id, sealed, count, rev) VALUES (?, ?, ?, 1) "
                     "ON CONFLICT(user_id) DO UPDATE SET sealed = excluded.sealed, count = excluded.count, rev = paper_feeds.rev + 1",
                     (user_id, sealed, count))
            return self.paper_feeds(user_id)[2]

    def is_unused(self, user_id):
        """Has nothing ever been done with this account? No manager's rights, password, device, key, sign-in, paper or game of its own."""
        user = self.user(user_id)
        if not user or user["is_admin"] or user["pw_hash"]:
            return False
        have = {row["name"] for row in self.all("SELECT name FROM sqlite_master WHERE type = 'table'")}
        for table in ("devices", "person_keys", "vault_items", "papers", "paper_feeds", "states", "game_stats", "game_players"):
            if table in have and self.one("SELECT 1 FROM %s WHERE user_id = ? LIMIT 1" % table, (user_id,)):
                return False
        return not self.one("SELECT 1 FROM messages WHERE from_user = ? OR to_user = ? LIMIT 1", (user_id, user_id))

    def end_sessions_of(self, user_id):
        self.run("DELETE FROM sessions WHERE user_id = ?", (user_id,))

    # ------------------------------------------------------------ sessions
    def add_session(self, token, user_id, csrf, lifetime):
        self.run("DELETE FROM sessions WHERE expires < ?", (int(time.time()),))
        self.run("INSERT INTO sessions (token_hash, user_id, csrf, expires) VALUES (?, ?, ?, ?)",
                 (digest(token), user_id, csrf, int(time.time()) + lifetime))

    def session(self, token):
        return self.one("SELECT * FROM sessions WHERE token_hash = ? AND expires >= ?", (digest(token), int(time.time())))

    def end_session(self, token):
        self.run("DELETE FROM sessions WHERE token_hash = ?", (digest(token),))

    # ------------------------------------------------------------ enrolment codes
    def add_code(self, code, user_id, lifetime):
        self.run("DELETE FROM enrol_codes WHERE expires < ?", (int(time.time()),))
        self.run("INSERT INTO enrol_codes (code_hash, user_id, expires) VALUES (?, ?, ?)",
                 (digest(code), user_id, int(time.time()) + lifetime))

    def take_code(self, code):
        """The user a code was made for, or None. A code works once."""
        with self.lock:
            row = self.one("SELECT * FROM enrol_codes WHERE code_hash = ? AND expires >= ?", (digest(code), int(time.time())))
            if not row:
                return None
            self.run("DELETE FROM enrol_codes WHERE code_hash = ?", (digest(code),))
            return row["user_id"]

    # ------------------------------------------------------------ devices
    def add_device(self, user_id, token, name, model, version):
        cur = self.run(
            "INSERT INTO devices (user_id, token_hash, name, model, version, enrolled, last_seen) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (user_id, digest(token), name, model, version, int(time.time()), int(time.time())))
        return cur.lastrowid

    def device(self, device_id):
        return self.one("SELECT * FROM devices WHERE id = ?", (device_id,))

    def device_by_token(self, token):
        return self.one("SELECT * FROM devices WHERE token_hash = ?", (digest(token),))

    def devices(self, user_id=None):
        """Every device (an admin's view), or one person's, newest check-in first."""
        sql = ("SELECT devices.*, users.username AS owner, users.display_name AS owner_name FROM devices "
               "JOIN users ON users.id = devices.user_id")
        if user_id is None:
            return self.all(sql + " ORDER BY COALESCE(last_seen, 0) DESC, devices.id")
        return self.all(sql + " WHERE user_id = ? ORDER BY COALESCE(last_seen, 0) DESC, devices.id", (user_id,))

    def update_device(self, device_id, **fields):
        allowed = {"name", "model", "version", "battery", "charging", "accounts", "auto_update", "last_seen", "health", "backup_every"}
        names = [k for k in fields if k in allowed]
        if not names:
            return
        self.run("UPDATE devices SET %s WHERE id = ?" % ", ".join(k + " = ?" for k in names),
                 [fields[k] for k in names] + [device_id])

    def move_device(self, device_id, user_id):
        with self.lock:
            self.run("UPDATE devices SET user_id = ? WHERE id = ?", (user_id, device_id))
            # (it held the other person's vault key: it gets its new person's)
            self.run("UPDATE device_keys SET epk = NULL, wrapped = NULL WHERE device_id = ?", (device_id,))

    # ------------------------------------------------------------ the vault
    def vault(self):
        return self.one("SELECT * FROM vault WHERE id = 1")

    def start_vault(self, salt, iterations, proof):
        with self.lock:
            if self.vault():
                return False
            self.run("INSERT INTO vault (id, salt, iterations, proof) VALUES (1, ?, ?, ?)", (salt, iterations, proof))
            return True

    def person_key(self, user_id):
        row = self.one("SELECT wrapped FROM person_keys WHERE user_id = ?", (user_id,))
        return row["wrapped"] if row else None

    # ------------------------------------------------------------ passkeys that unlock the vault
    PASSKEYS_EACH = 10

    def vault_passkeys(self, user_id):
        return self.all("SELECT id, credential, salt, sealed, name, created, used FROM vault_passkeys WHERE user_id = ? ORDER BY id", (user_id,))

    def add_vault_passkey(self, user_id, credential, salt, sealed, name, now=None):
        """Returns the new id, or None when the manager has PASSKEYS_EACH already or the passkey is known."""
        with self.lock:
            if self.one("SELECT COUNT(*) AS n FROM vault_passkeys WHERE user_id = ?", (user_id,))["n"] >= self.PASSKEYS_EACH:
                return None
            if self.one("SELECT 1 FROM vault_passkeys WHERE credential = ?", (credential,)):
                return None
            return self.run("INSERT INTO vault_passkeys (user_id, credential, salt, sealed, name, created) VALUES (?, ?, ?, ?, ?, ?)",
                            (user_id, credential, salt, sealed, name, int(now or time.time()))).lastrowid

    def remove_vault_passkey(self, user_id, passkey_id):
        return self.run("DELETE FROM vault_passkeys WHERE id = ? AND user_id = ?", (passkey_id, user_id)).rowcount > 0

    def used_vault_passkey(self, user_id, passkey_id, now=None):
        return self.run("UPDATE vault_passkeys SET used = ? WHERE id = ? AND user_id = ?", (int(now or time.time()), passkey_id, user_id)).rowcount > 0

    def set_person_key(self, user_id, wrapped):
        """A person's vault key, sealed under the passphrase's key. Made once."""
        with self.lock:
            if self.person_key(user_id):
                return False
            self.run("INSERT INTO person_keys (user_id, wrapped) VALUES (?, ?)", (user_id, wrapped))
            return True

    def use_nonce(self, device_id, nonce, keep=7 * 86400):
        """A signed request's nonce, once: False when this device has sent it before (a request sent again)."""
        now = int(time.time())
        with self.lock:
            self.run("DELETE FROM device_nonces WHERE at < ?", (now - keep,))
            try:
                self.run("INSERT INTO device_nonces (device_id, nonce, at) VALUES (?, ?, ?)", (device_id, nonce, now))
            except sqlite3.IntegrityError:
                return False
            return True

    def rekey_person(self, user_id, wrapped, items, feeds):
        """A person's new vault key (sealed under the passphrase's key), with everything of theirs sealed again under it.

        `items`: {service: sealed} for exactly the services they have; `feeds`: the paper feeds sealed again, or None
        when they have none. Every device of theirs loses the old key (it's handed the new one again). False, and nothing
        changed, when what was sent doesn't match what's kept."""
        with self.lock:
            have = {row["service"]: row for row in self.vault_items(user_id)}
            if set(have) != set(items) or not self.person_key(user_id) or (feeds is None) != (self.paper_feeds(user_id)[0] is None):
                return False
            self.run("BEGIN")
            try:
                self.run("UPDATE person_keys SET wrapped = ? WHERE user_id = ?", (wrapped, user_id))
                for service, sealed in items.items():
                    self.run("UPDATE vault SET rev = rev + 1 WHERE id = 1")
                    rev = self.one("SELECT rev FROM vault WHERE id = 1")["rev"]
                    self.run("UPDATE vault_items SET sealed = ?, rev = ? WHERE user_id = ? AND service = ?", (sealed, rev, user_id, service))
                if feeds is not None:
                    self.run("UPDATE paper_feeds SET sealed = ?, rev = rev + 1 WHERE user_id = ?", (feeds, user_id))
                self.run("UPDATE device_keys SET epk = NULL, wrapped = NULL WHERE device_id IN (SELECT id FROM devices WHERE user_id = ?)", (user_id,))
                self.run("COMMIT")
            except Exception:
                self.run("ROLLBACK")
                raise
            return True

    def device_key(self, device_id):
        return self.one("SELECT * FROM device_keys WHERE device_id = ?", (device_id,))

    def set_device_pubkey(self, device_id, pubkey):
        """What a device says its public key is. A new one drops the key handed to the old."""
        with self.lock:
            row = self.device_key(device_id)
            if row and row["pubkey"] == pubkey:
                return
            self.run("INSERT OR REPLACE INTO device_keys (device_id, pubkey, epk, wrapped) VALUES (?, ?, NULL, NULL)", (device_id, pubkey))

    def hand_device_key(self, device_id, pubkey, epk, wrapped):
        """The person's vault key, sealed for this device's public key (by a browser)."""
        cur = self.run("UPDATE device_keys SET epk = ?, wrapped = ? WHERE device_id = ? AND pubkey = ?", (epk, wrapped, device_id, pubkey))
        return cur.rowcount == 1

    def vault_items(self, user_id):
        return self.all("SELECT service, label, sealed, rev FROM vault_items WHERE user_id = ? ORDER BY service", (user_id,))

    def vault_rev(self, user_id):
        return self.one("SELECT COALESCE(MAX(rev), 0) AS r FROM vault_items WHERE user_id = ?", (user_id,))["r"]

    def put_vault_item(self, user_id, service, label, sealed):
        with self.lock:
            # (a counter of its own: a number is never used twice, also after a removal)
            self.run("UPDATE vault SET rev = rev + 1 WHERE id = 1")
            rev = self.one("SELECT rev FROM vault WHERE id = 1")["rev"]
            self.run("INSERT OR REPLACE INTO vault_items (user_id, service, label, sealed, rev) VALUES (?, ?, ?, ?, ?)",
                     (user_id, service, label, sealed, rev))
            return rev

    def remove_vault_item(self, user_id, service):
        self.run("DELETE FROM vault_items WHERE user_id = ? AND service = ?", (user_id, service))

    def shared_item(self, service):
        """What every device of the hub shares (sealed): {service, label, sealed, rev}, or None."""
        return self.one("SELECT service, label, sealed, rev FROM shared_items WHERE service = ?", (service,))

    def put_shared_item(self, service, label, sealed, base):
        """Replace what every device shares, if it's still what the sender started from (`base`: its rev, 0 for none).
        Returns the new rev, or None when someone changed it meanwhile."""
        with self.lock:
            have = self.shared_item(service)
            if base != (have["rev"] if have else 0):
                return None
            # (the vault's counter: a number never used twice)
            self.run("UPDATE vault SET rev = rev + 1 WHERE id = 1")
            row = self.one("SELECT rev FROM vault WHERE id = 1")
            rev = row["rev"] if row else (have["rev"] if have else 0) + 1
            self.run("INSERT OR REPLACE INTO shared_items (service, label, sealed, rev) VALUES (?, ?, ?, ?)", (service, label, sealed, rev))
            return rev

    # ------------------------------------------------------------ actions asked of a device
    ACTIONS_KEPT = 20

    def ask_action(self, device_id, action, by_user):
        """A new action for the device (or the one of that kind already waiting): (id, True when new)."""
        with self.lock:
            row = self.one("SELECT id FROM device_actions WHERE device_id = ? AND action = ? AND state = 'waiting'", (device_id, action))
            if row:
                return row["id"], False
            new_id = self.run("INSERT INTO device_actions (device_id, action, by_user, at) VALUES (?, ?, ?, ?)",
                              (device_id, action, by_user, int(time.time()))).lastrowid
            self.run("DELETE FROM device_actions WHERE device_id = ? AND id NOT IN (SELECT id FROM device_actions WHERE device_id = ? ORDER BY id DESC LIMIT ?)",
                     (device_id, device_id, self.ACTIONS_KEPT))
            return new_id, True

    def cancel_action(self, device_id, action_id):
        """A waiting action taken back. True when it was waiting."""
        return self.run("DELETE FROM device_actions WHERE id = ? AND device_id = ? AND state = 'waiting'", (action_id, device_id)).rowcount > 0

    def actions(self, device_id, limit=5):
        return self.all("SELECT * FROM device_actions WHERE device_id = ? ORDER BY id DESC LIMIT ?", (device_id, limit))

    def ask_connect(self, device_id, payload, by_user):
        """A sign-in for the device to connect with (`payload`: {service, epk, sealed}, sealed for it in its person's
        browser). One of the same service still waiting is replaced (not a feed for the daily paper: each is one of
        its own). Returns its id."""
        with self.lock:
            waiting = self.all("SELECT id, payload FROM device_actions WHERE device_id = ? AND action = 'connect' AND state = 'waiting'", (device_id,))
            for row in waiting if payload["service"] != "paper_feed" else []:
                try:
                    if json.loads(row["payload"] or "{}").get("service") == payload["service"]:
                        self.run("DELETE FROM device_actions WHERE id = ?", (row["id"],))
                except ValueError:
                    pass
            new_id = self.run("INSERT INTO device_actions (device_id, action, by_user, at, payload) VALUES (?, 'connect', ?, ?, ?)",
                              (device_id, by_user, int(time.time()), json.dumps(payload, sort_keys=True))).lastrowid
            self.run("DELETE FROM device_actions WHERE device_id = ? AND id NOT IN (SELECT id FROM device_actions WHERE device_id = ? ORDER BY id DESC LIMIT ?)",
                     (device_id, device_id, self.ACTIONS_KEPT))
            return new_id

    def send_actions(self, device_id):
        """The waiting ones, for a check-in's answer: marked sent. A connect action carries its sealed sign-in."""
        with self.lock:
            rows = self.all("SELECT id, action, payload FROM device_actions WHERE device_id = ? AND state = 'waiting' ORDER BY id", (device_id,))
            if rows:
                self.run("UPDATE device_actions SET state = 'sent', sent_at = ? WHERE device_id = ? AND state = 'waiting'", (int(time.time()), device_id))
            out = []
            for row in rows:
                one = {"id": row["id"], "action": row["action"]}
                if row["action"] == "connect":
                    try:
                        one.update(json.loads(row["payload"] or "{}"))
                    except ValueError:
                        pass
                out.append(one)
            return out

    def finish_action(self, device_id, action_id, ok, note):
        """How it went, as the device says; only for one of its own that was sent. The row, or None."""
        with self.lock:
            row = self.one("SELECT * FROM device_actions WHERE id = ? AND device_id = ? AND state = 'sent'", (action_id, device_id))
            if not row:
                return None
            self.run("UPDATE device_actions SET state = ?, done_at = ?, note = ? WHERE id = ?", ("done" if ok else "failed", int(time.time()), note, action_id))
            if row["action"] == "connect":
                # (the sealed sign-in isn't kept once the Kindle has it: which service it was is)
                try:
                    service = json.loads(row["payload"] or "{}").get("service")
                except ValueError:
                    service = None
                self.run("UPDATE device_actions SET payload = ? WHERE id = ?", (json.dumps({"service": service}), action_id))
            return row

    # ------------------------------------------------------------ the activity log
    def add_activity(self, kind, text, actor=None, person=None, device=None, origin="", keep_days=365, now=None):
        """One line in the activity log; lines older than `keep_days` go (checked every hundredth line)."""
        now = int(time.time() if now is None else now)
        with self.lock:
            row_id = self.run("INSERT INTO activity (at, kind, text, actor, person, device, origin) VALUES (?, ?, ?, ?, ?, ?, ?)",
                              (now, kind, text[:300], actor, person, device, (origin or "")[:64])).lastrowid
            if row_id % 100 == 0:
                self.run("DELETE FROM activity WHERE at < ?", (now - keep_days * 86400,))
        return row_id

    def activity(self, person=None, before=None, limit=100, kinds=None):
        """The log, newest first: everything, or what was done by or to one person (`person`); `before`: an id, for the
        next page; `kinds`: only these kinds."""
        where, args = [], []
        if person is not None:
            where.append("(actor = ? OR person = ?)")
            args += [person, person]
        if before is not None:
            where.append("id < ?")
            args.append(before)
        if kinds:
            where.append("kind IN (%s)" % ",".join("?" * len(kinds)))
            args += list(kinds)
        return self.all("SELECT * FROM activity%s ORDER BY id DESC LIMIT ?" % (" WHERE " + " AND ".join(where) if where else ""), args + [limit])

    def remove_device(self, device_id):
        self.run("DELETE FROM devices WHERE id = ?", (device_id,))
