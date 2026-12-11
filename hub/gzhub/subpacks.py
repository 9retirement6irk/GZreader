"""Sub-packs: named groups inside a pack, as GZreader's own Paper tab has Lines,
Grids and dots, and Layouts. Used by the stickers (gzhub/stickers.py) and the
other picture packs (gzhub/pictures.py: papers, wallpapers) alike.

A pack keeps its sub-packs in an order of their own; an item is in one of its
pack's sub-packs or in none (then it's shown first, before the sub-packs). A
sub-pack can be empty (made first, filled after), and can hold sub-packs of its
own, MAX_DEPTH deep (the owner, 2026-12-01: "a category inside a category").
Removing one leaves its items and its own sub-packs where it was: in the
sub-pack it was in, or in the pack.

Devices read them in the index as names: a pack's `groups` (in order, each
sub-pack after the one it's in) and an item's `group`. One inside another is
named with the one it's in, "Lines › Wide", so a Kindle shows it as a group of
its own as it is. A Kindle that doesn't know sub-packs reads the pack as before.
"""
from .stickers import Refused, clean

MAX_GROUPS = 100  # in a pack, at every depth (20 until 2026-12-05: the owner's pack of 109 stickers needed more)
MAX_DEPTH = 3  # a sub-pack, one inside it, and one inside that
SEP = " › "
MAX_NAME_BYTES = 60  # (a Kindle keeps a sub-pack's name to 60 bytes: gzreader_packs.lua groupsOf)


def short(name):
    """`name` cut to MAX_NAME_BYTES of UTF-8, on a character's edge."""
    data = name.encode("utf-8")
    if len(data) <= MAX_NAME_BYTES:
        return name
    return data[:MAX_NAME_BYTES].decode("utf-8", "ignore").rstrip()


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
        ensure_column(db, group_table, "parent")  # (the sub-pack it's in; NULL: in the pack)

    def of(self, pack_id):
        """The pack's sub-packs in the order they're shown: each one's own right after it (depth first), each with its
        `depth` (1: in the pack)."""
        rows = [dict(row) for row in self.db.all("SELECT id, pack_id, name, pos, parent FROM %s WHERE pack_id = ? ORDER BY pos, id"
                                                 % self.table, (pack_id,))]
        ids = {row["id"] for row in rows}
        kids = {}
        for row in rows:
            parent = row["parent"] if row["parent"] in ids else None
            row["parent"] = parent
            kids.setdefault(parent, []).append(row)
        out, seen = [], set()

        def walk(parent, depth):
            for row in kids.get(parent, []):
                if row["id"] in seen:
                    continue
                seen.add(row["id"])
                row["depth"] = depth
                out.append(row)
                walk(row["id"], depth + 1)
        walk(None, 1)
        for row in rows:  # (a loop a broken database could hold: shown in the pack)
            if row["id"] not in seen:
                row["parent"], row["depth"] = None, 1
                out.append(row)
        return out

    def get(self, group_id):
        if not isinstance(group_id, int) or isinstance(group_id, bool):
            return None
        row = self.db.one("SELECT id, pack_id, name, pos, parent FROM %s WHERE id = ?" % self.table, (group_id,))
        return row if row and self.owns(row["pack_id"]) else None

    def below(self, group_id, rows=None):
        """Ids of the sub-packs inside `group_id`, at any depth."""
        rows = rows if rows is not None else self.of(self.get(group_id)["pack_id"])
        out, todo = set(), [group_id]
        while todo:
            one = todo.pop()
            for row in rows:
                if row["parent"] == one and row["id"] not in out:
                    out.add(row["id"])
                    todo.append(row["id"])
        return out

    def height(self, group_id, rows):
        """How many deep the sub-packs inside `group_id` go (0: none)."""
        kids = [row["id"] for row in rows if row["parent"] == group_id]
        return 1 + max(self.height(k, rows) for k in kids) if kids else 0

    def check_parent(self, pack_id, parent):
        """Sub-pack `parent` (None: the pack itself) can take a sub-pack: it's this pack's, and not MAX_DEPTH deep already."""
        if parent is None:
            return None, 0
        rows = self.of(pack_id)
        row = next((r for r in rows if r["id"] == parent), None)
        if not row:
            raise Refused("That sub-pack is gone.")
        if row["depth"] >= MAX_DEPTH:
            raise Refused("Sub-packs go %d deep at most." % MAX_DEPTH)
        return parent, row["depth"]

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

    def add(self, pack_id, name, parent=None):
        """A new sub-pack in the pack, or inside sub-pack `parent`: its last."""
        with self.db.lock:
            if not self.owns(pack_id):
                raise Refused("That pack is gone.")
            name = self.check_name(pack_id, name)
            if len(self.of(pack_id)) >= MAX_GROUPS:
                raise Refused("That's as many sub-packs as a pack holds (%d)." % MAX_GROUPS)
            parent, _depth = self.check_parent(pack_id, parent)
            row = self.db.one("SELECT COALESCE(MAX(pos), 0) + 1 AS pos FROM %s WHERE pack_id = ?" % self.table, (pack_id,))
            made = self.db.run("INSERT INTO %s (pack_id, name, pos, parent) VALUES (?, ?, ?, ?)" % self.table,
                               (pack_id, name, row["pos"], parent)).lastrowid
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
        """The sub-pack goes; its items and its own sub-packs stay where it was (in the sub-pack it was in, or the pack)."""
        with self.db.lock:
            group = self.get(group_id)
            if not group:
                raise Refused("That sub-pack is gone already.")
            up = group["parent"] if self.get(group["parent"]) else None
            self.db.run("UPDATE %s SET grp = ? WHERE grp = ?" % self.items, (up, group_id))
            self.db.run("UPDATE %s SET parent = ?, pos = ? WHERE parent = ?" % self.table, (up, group["pos"], group_id))
            self.db.run("DELETE FROM %s WHERE id = ?" % self.table, (group_id,))
            self.bump()

    def move(self, group_id, parent, before):
        """Sub-pack `group_id` put inside sub-pack `parent` (None: in the pack), before its sub-pack `before` (None: last),
        with what's inside it. Not into itself or one inside it, nor deeper than MAX_DEPTH."""
        with self.db.lock:
            group = self.get(group_id)
            if not group:
                raise Refused("That sub-pack is gone.")
            pack_id = group["pack_id"]
            rows = self.of(pack_id)
            if parent is not None and (parent == group_id or parent in self.below(group_id, rows)):
                raise Refused("A sub-pack can't go inside itself.")
            parent, depth = self.check_parent(pack_id, parent)
            if depth + 1 + self.height(group_id, rows) > MAX_DEPTH:
                raise Refused("Sub-packs go %d deep at most: that would make them deeper." % MAX_DEPTH)
            siblings = [row["id"] for row in rows if row["parent"] == parent and row["id"] != group_id]
            at = siblings.index(before) if before in siblings else len(siblings)
            siblings.insert(at, group_id)
            self.db.run("UPDATE %s SET parent = ? WHERE id = ?" % self.table, (parent, group_id))
            for pos, one in enumerate(siblings, 1):
                self.db.run("UPDATE %s SET pos = ? WHERE id = ?" % self.table, (pos, one))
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
    def paths(self, pack_id):
        """[(id, name for devices)] in order: one inside another named with the ones it's in, "Lines › Wide"
        (within the 60 bytes a Kindle keeps)."""
        rows = self.of(pack_id)
        by_id = {row["id"]: row for row in rows}
        out = []
        for row in rows:
            parts, one = [], row
            while one is not None:
                parts.insert(0, one["name"])
                one = by_id.get(one["parent"])
            out.append((row["id"], short(SEP.join(parts))))
        return out

    def for_index(self, pack_id, items):
        """The pack's sub-packs for devices: (names in order, { item id: name }), from `items` (rows with id and grp)."""
        paths = self.paths(pack_id)
        names = dict(paths)
        return [name for _id, name in paths], {item["id"]: names.get(item["grp"]) for item in items}

    def for_page(self, pack_id):
        return [{"id": row["id"], "name": row["name"], "parent": row["parent"], "depth": row["depth"]} for row in self.of(pack_id)]
