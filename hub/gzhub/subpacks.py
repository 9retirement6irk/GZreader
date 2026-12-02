"""Sub-packs: named groups inside a pack, as GZreader's own Paper tab has Lines,
Grids and dots, and Layouts. Used by the stickers (gzhub/stickers.py) and the
other picture packs (gzhub/pictures.py: papers, wallpapers) alike.

A pack keeps its sub-packs in an order of their own; an item is in one of its
pack's sub-packs or in none (then it's shown first, before the sub-packs). A
sub-pack can be empty (made first, filled after). Removing one leaves its
items in the pack, in no sub-pack.

Devices read them in the index as names: a pack's `groups` (in order) and an
item's `group`. A Kindle that doesn't know sub-packs reads the pack as before.
"""
from .stickers import Refused, clean

MAX_GROUPS = 20  # in a pack


def ensure_column(db, table, column="grp"):
    """Item table `table` given its sub-pack column, on a hub whose database is from before sub-packs."""
    with db.lock:
        names = {row["name"] for row in db.all("PRAGMA table_info(%s)" % table)}
        if column not in names:
            db.run("ALTER TABLE %s ADD COLUMN %s INTEGER" % (table, column))


class Subpacks:
    """The sub-packs of one library: `group_table` (id, pack_id, name, pos) beside its items' table, whose `grp` names one.
    `owns(pack_id)` says whether a pack is this library's; `bump()` marks the library changed."""

    def __init__(self, db, group_table, item_table, owns, bump):
        self.db, self.table, self.items, self.owns, self.bump = db, group_table, item_table, owns, bump
        ensure_column(db, item_table)

    def of(self, pack_id):
        return self.db.all("SELECT id, pack_id, name, pos FROM %s WHERE pack_id = ? ORDER BY pos, id" % self.table, (pack_id,))

    def get(self, group_id):
        if not isinstance(group_id, int) or isinstance(group_id, bool):
            return None
        row = self.db.one("SELECT id, pack_id, name, pos FROM %s WHERE id = ?" % self.table, (group_id,))
        return row if row and self.owns(row["pack_id"]) else None

    def names(self, pack_id):
        """{ group id: name } of pack `pack_id`."""
        return {row["id"]: row["name"] for row in self.of(pack_id)}

    def check_name(self, pack_id, name, but=None):
        name = clean(name)
        if not name:
            raise Refused("Give the sub-pack a name.")
        for row in self.of(pack_id):
            if row["id"] != but and row["name"].casefold() == name.casefold():
                raise Refused("This pack has a sub-pack called “%s” already." % row["name"])
        return name

    def add(self, pack_id, name):
        with self.db.lock:
            if not self.owns(pack_id):
                raise Refused("That pack is gone.")
            name = self.check_name(pack_id, name)
            if len(self.of(pack_id)) >= MAX_GROUPS:
                raise Refused("That's as many sub-packs as a pack holds (%d)." % MAX_GROUPS)
            row = self.db.one("SELECT COALESCE(MAX(pos), 0) + 1 AS pos FROM %s WHERE pack_id = ?" % self.table, (pack_id,))
            made = self.db.run("INSERT INTO %s (pack_id, name, pos) VALUES (?, ?, ?)" % self.table, (pack_id, name, row["pos"])).lastrowid
            self.bump()
            return made

    def rename(self, group_id, name):
        with self.db.lock:
            group = self.get(group_id)
            if not group:
                raise Refused("That sub-pack is gone.")
            name = self.check_name(group["pack_id"], name, but=group_id)
            self.db.run("UPDATE %s SET name = ? WHERE id = ?" % self.table, (name, group_id))
            self.bump()

    def remove(self, group_id):
        """The sub-pack goes; its items stay in the pack, in no sub-pack."""
        with self.db.lock:
            if not self.get(group_id):
                raise Refused("That sub-pack is gone already.")
            self.db.run("UPDATE %s SET grp = NULL WHERE grp = ?" % self.items, (group_id,))
            self.db.run("DELETE FROM %s WHERE id = ?" % self.table, (group_id,))
            self.bump()

    def order(self, pack_id, ids):
        with self.db.lock:
            if (not self.owns(pack_id) or not isinstance(ids, list)
                    or sorted(ids, key=str) != sorted((row["id"] for row in self.of(pack_id)), key=str)):
                raise Refused("The sub-packs changed meanwhile. Look again.")
            for pos, group_id in enumerate(ids, 1):
                self.db.run("UPDATE %s SET pos = ? WHERE id = ?" % self.table, (pos, group_id))
            self.bump()

    def check_target(self, pack_id, group_id):
        """Sub-pack `group_id` (None: none) is one of pack `pack_id`'s; else Refused."""
        if group_id is None:
            return None
        group = self.get(group_id)
        if not group or group["pack_id"] != pack_id:
            raise Refused("That sub-pack is gone.")
        return group_id

    def place(self, item_id, pack_id, group_id, before, set_pos):
        """Item `item_id` (already in pack `pack_id`) put in sub-pack `group_id` (None: none), before item `before` (None: at
        the end of that sub-pack). `set_pos(ids)` writes the pack's items' order."""
        with self.db.lock:
            group_id = self.check_target(pack_id, group_id)
            self.db.run("UPDATE %s SET grp = ? WHERE id = ?" % self.items, (group_id, item_id))
            rows = self.db.all("SELECT id, grp FROM %s WHERE pack_id = ? ORDER BY pos, id" % self.items, (pack_id,))
            ids = [row["id"] for row in rows if row["id"] != item_id]
            if before is not None and before in ids and before != item_id:
                at = ids.index(before)
            else:
                # (at the end of its sub-pack: after the last item that's in it, else where the sub-pack's items start)
                same = [i for i, row in enumerate(r for r in rows if r["id"] != item_id) if row["grp"] == group_id]
                at = same[-1] + 1 if same else len(ids)
            ids.insert(at, item_id)
            set_pos(ids)
            self.bump()

    # ------------------------------------------------------------ what's read
    def for_index(self, pack_id, items):
        """The pack's sub-packs for devices: (names in order, { item id: name }), from `items` (rows with id and grp)."""
        names = self.names(pack_id)
        order = [row["name"] for row in self.of(pack_id)]
        return order, {item["id"]: names.get(item["grp"]) for item in items}

    def for_page(self, pack_id):
        return [{"id": row["id"], "name": row["name"]} for row in self.of(pack_id)]
