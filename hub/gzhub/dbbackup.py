"""Copies of the hub's own database: each night at HUB_DB_BACKUP_HOUR (UTC), and when a manager asks; the last
HUB_DB_BACKUPS_KEEP kept in <data>/backups/hub.

A copy is made with SQLite's own backup (safe while the hub runs), checked (quick_check), and put in place whole
(written beside, then renamed). It holds what the database holds: accounts with their password hashes, devices with
their token hashes, sealed sign-ins and feeds (which nobody can open without the vault passphrase or a device's key),
the activity log. Kindle backups are files beside it (<data>/backups/<person>), not in it.

To take one back: stop the hub, put the copy in place of <data>/hub.sqlite3 (and delete hub.sqlite3-wal and
hub.sqlite3-shm), start the hub.
"""
import os
import re
import sqlite3
import threading
import time

NAME = re.compile(r"hub-(\d{4}-\d{2}-\d{2})-(\d{6})\.sqlite3")
CHECK_EVERY = 15 * 60  # seconds between looks for the night's copy


class DbBackups:
    def __init__(self, db, config, log=None):
        self.db, self.config = db, config
        self.log = log or (lambda _line: None)
        self.making = threading.Lock()

    def folder(self):
        return self.config.db_backups_dir

    def list(self):
        """The copies there are, newest first: [{name, size, at}]."""
        folder = self.folder()
        out = []
        if os.path.isdir(folder):
            for name in os.listdir(folder):
                if NAME.fullmatch(name):
                    st = os.stat(os.path.join(folder, name))
                    out.append({"name": name, "size": st.st_size, "at": int(st.st_mtime)})
        return sorted(out, key=lambda b: b["name"], reverse=True)

    def path(self, name):
        """The file of a copy called `name`, or None (only names this makes, only in its folder)."""
        if not isinstance(name, str) or not NAME.fullmatch(name):
            return None
        where = os.path.join(self.folder(), name)
        return where if os.path.isfile(where) else None

    def make(self, now=None):
        """A copy now. Returns its name, or None when it couldn't be made (said in the log)."""
        now = time.time() if now is None else now
        name = time.strftime("hub-%Y-%m-%d-%H%M%S.sqlite3", time.gmtime(now))
        folder = self.folder()
        with self.making:
            try:
                os.makedirs(folder, mode=0o700, exist_ok=True)
                part = os.path.join(folder, name + ".part")
                target = sqlite3.connect(part)
                try:
                    with self.db.lock:
                        self.db.conn.backup(target)
                    ok = target.execute("PRAGMA quick_check").fetchone()[0] == "ok"
                finally:
                    target.close()
                if not ok:
                    os.remove(part)
                    self.log("hub backup: the copy didn't check out; not kept")
                    return None
                os.chmod(part, 0o600)
                os.replace(part, os.path.join(folder, name))
            except (OSError, sqlite3.Error) as err:
                self.log("hub backup: couldn't make a copy (%s)" % type(err).__name__)
                return None
            for old in self.list()[self.config.db_backups_keep:]:
                try:
                    os.remove(os.path.join(folder, old["name"]))
                except OSError:
                    pass
        self.log("hub backup: a copy of the database was made")
        return name

    def due(self, now=None):
        """Is tonight's copy due: past the hour (UTC), and none made yet today?"""
        if self.config.db_backup_hour is None:
            return False
        now = time.time() if now is None else now
        today = time.strftime("%Y-%m-%d", time.gmtime(now))
        if time.gmtime(now).tm_hour < self.config.db_backup_hour:
            return False
        return not any(NAME.fullmatch(b["name"]).group(1) == today for b in self.list())

    def start(self, on_made=None):
        """Look every CHECK_EVERY seconds, in a thread of its own, and make the night's copy when it's due."""
        def loop():
            while True:
                try:
                    if self.due():
                        name = self.make()
                        if name and on_made:
                            on_made(name)
                except Exception as err:  # (never the hub's end)
                    self.log("hub backup: %s" % type(err).__name__)
                time.sleep(CHECK_EVERY)
        thread = threading.Thread(target=loop, name="db-backups", daemon=True)
        thread.start()
        return thread
