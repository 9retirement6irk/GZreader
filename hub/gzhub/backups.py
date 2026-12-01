"""Kindle backups: a Kindle's own settings, game progress and reading statistics, kept at the hub.

What's backed up is chosen and packed on the Kindle (gzreader_hubbackup.lua), and sealed there under its person's
vault key (AES-256-GCM, label "gzhub:backup:<person>"): the hub keeps a file it can't open, and a label it can read
(which Kindle, when, how big, what's in it). Notes, drawings and highlights aren't in it: they're kept by their own
services. Nor are the Kindle's sign-ins or its place on the hub: a backup taken onto another Kindle leaves that one's.

Kept: the last HUB_BACKUPS_KEEP of each Kindle (older ones go as a new one comes). A backup stays when its Kindle is
removed (a new Kindle of the same person can take it) and goes with its person. Files are under <data>/backups.
"""
import base64
import binascii
import os
import re
import time

KINDS = ("auto", "asked", "device")   # made by the schedule, asked from the hub, started on the Kindle
EVERY = ("off", "day", "week")
WHAT = re.compile(r"[a-z_]{1,24}")


class Backups:
    def __init__(self, db, config):
        self.db, self.config = db, config

    def path(self, user_id, backup_id):
        return os.path.join(self.config.backups_dir, str(int(user_id)), "%d.gzb" % int(backup_id))

    def add(self, dev, sealed_b64, kind, what):
        """A Kindle's backup: (the row, None) or (None, why)."""
        try:
            blob = base64.b64decode(sealed_b64 or "", validate=True)
        except (binascii.Error, ValueError):
            return None, "bad_request"
        if len(blob) < 28:
            return None, "bad_request"
        if len(blob) > self.config.backup_max_mb * 1024 * 1024:
            return None, "too_big"
        kind = kind if kind in KINDS else "device"
        what = [w for w in (what if isinstance(what, list) else []) if isinstance(w, str) and WHAT.fullmatch(w)][:12]
        import json
        with self.db.lock:
            backup_id = self.db.run(
                "INSERT INTO backups (user_id, device_id, device_name, model, version, kind, made_at, size, what) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (dev["user_id"], dev["id"], dev["name"], dev["model"], dev["version"], kind, int(time.time()), len(blob), json.dumps(what))).lastrowid
            where = self.path(dev["user_id"], backup_id)
            os.makedirs(os.path.dirname(where), mode=0o700, exist_ok=True)
            part = where + ".part"
            with open(part, "wb") as handle:
                handle.write(blob)
            os.chmod(part, 0o600)
            os.replace(part, where)
            # (the last few of this Kindle: older ones go)
            for old in self.db.all("SELECT id, user_id FROM backups WHERE device_id = ? ORDER BY id DESC LIMIT -1 OFFSET ?",
                                   (dev["id"], self.config.backups_keep)):
                self.remove(old["id"])
        return self.get(backup_id), None

    def get(self, backup_id):
        return self.db.one("SELECT * FROM backups WHERE id = ?", (backup_id,))

    def of_person(self, user_id):
        return self.db.all("SELECT * FROM backups WHERE user_id = ? ORDER BY id DESC", (user_id,))

    def of_device(self, device_id):
        return self.db.all("SELECT * FROM backups WHERE device_id = ? ORDER BY id DESC", (device_id,))

    def last_of_device(self, device_id):
        return self.db.one("SELECT * FROM backups WHERE device_id = ? ORDER BY id DESC LIMIT 1", (device_id,))

    def read(self, backup_id):
        """The sealed file, base64 (as it came), or None when it's gone."""
        row = self.get(backup_id)
        if not row:
            return None
        try:
            with open(self.path(row["user_id"], backup_id), "rb") as handle:
                return base64.b64encode(handle.read()).decode()
        except OSError:
            return None

    def remove(self, backup_id):
        row = self.get(backup_id)
        if not row:
            return False
        self.db.run("DELETE FROM backups WHERE id = ?", (backup_id,))
        try:
            os.remove(self.path(row["user_id"], backup_id))
        except OSError:
            pass
        return True

    def forget_person(self, user_id):
        """A person removed: their backups go too (the rows go with them in the database; here the files)."""
        folder = os.path.join(self.config.backups_dir, str(int(user_id)))
        if os.path.isdir(folder):
            for name in os.listdir(folder):
                try:
                    os.remove(os.path.join(folder, name))
                except OSError:
                    pass
            try:
                os.rmdir(folder)
            except OSError:
                pass
