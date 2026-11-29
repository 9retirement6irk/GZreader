"""The hub's database: one SQLite file, one connection, one lock.

Nothing here holds a secret in the clear: passwords are scrypt hashes, and
session cookies, device tokens and enrolment codes are kept as SHA-256
hashes of the random values handed out.
"""
import hashlib
import os
import sqlite3
import threading
import time

SCHEMA = 1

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
    last_seen INTEGER
);
"""


def digest(value):
    """What's kept of a random token or code: its SHA-256, in hex."""
    return hashlib.sha256(value.encode()).hexdigest()


class Database:
    def __init__(self, path):
        folder = os.path.dirname(path)
        if folder:
            os.makedirs(folder, exist_ok=True)
        self.lock = threading.RLock()
        self.conn = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
        self.conn.row_factory = sqlite3.Row
        self.conn.execute("PRAGMA foreign_keys = ON")
        self.conn.execute("PRAGMA journal_mode = WAL")
        with self.lock:
            self.conn.executescript(TABLES)
            self.conn.execute("PRAGMA user_version = %d" % SCHEMA)
        try:
            os.chmod(path, 0o600)
        except OSError:
            pass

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
        """Everyone, with how many devices each has, managers first."""
        return self.all(
            "SELECT users.*, (SELECT COUNT(*) FROM devices WHERE devices.user_id = users.id) AS device_count "
            "FROM users ORDER BY is_admin DESC, username COLLATE NOCASE")

    def manager_count(self):
        return self.one("SELECT COUNT(*) AS n FROM users WHERE is_admin = 1")["n"]

    def update_user(self, user_id, **fields):
        allowed = {"display_name", "email", "pw_hash", "oidc_sub", "is_admin"}
        names = [k for k in fields if k in allowed]
        if not names:
            return
        self.run("UPDATE users SET %s WHERE id = ?" % ", ".join(k + " = ?" for k in names),
                 [fields[k] for k in names] + [user_id])

    def remove_user(self, user_id):
        """The person, their sign-ins and their devices (which lose their tokens)."""
        self.run("DELETE FROM users WHERE id = ?", (user_id,))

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
        allowed = {"name", "model", "version", "battery", "charging", "accounts", "auto_update", "last_seen"}
        names = [k for k in fields if k in allowed]
        if not names:
            return
        self.run("UPDATE devices SET %s WHERE id = ?" % ", ".join(k + " = ?" for k in names),
                 [fields[k] for k in names] + [device_id])

    def move_device(self, device_id, user_id):
        self.run("UPDATE devices SET user_id = ? WHERE id = ?", (user_id, device_id))

    def remove_device(self, device_id):
        self.run("DELETE FROM devices WHERE id = ?", (device_id,))
