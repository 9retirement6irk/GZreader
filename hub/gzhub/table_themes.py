"""A host chooses the labels used at this table. Card values and actions never come from a theme."""
import json

from . import tables

KINDS = ("lastcard", "propertysets")
LIMIT = 24

THEMES = (
    ("Harbour", "Reef", "Wave", "Shell", "Sail"),
    ("Night Sky", "Moon", "Sun", "Star", "Comet"),
    ("Garden", "Rose", "Lily", "Fern", "Ivy"),
    ("Woodland", "Owl", "Hare", "Fox", "Bear"),
)
PROMPT = ("Invent a title and four distinct short names for a family game. "
          "Return exactly five lines, title first, one name per line, letters and spaces only. "
          "No numbering. At most 16 characters for the title, 8 per suit. The theme is ")


def checked(pick):
    if not isinstance(pick, str) or len(pick) > 120:
        raise tables.Refused("bad_move")
    names = [s.strip() for s in pick.strip().splitlines()]
    if len(names) != 5 or len({s.casefold() for s in names}) != 5:
        raise tables.Refused("bad_move")
    for i, s in enumerate(names):
        if not 0 < len(s) <= (8 if i else 16) or not s.replace(" ", "").isalpha():
            raise tables.Refused("bad_move")
    return names


def collection(db, owner):
    """A title may be reused. Keep a stable, unambiguous option even after a deletion."""
    result = []
    for row in db.all("SELECT id, names FROM card_themes WHERE user_id=? ORDER BY id", (owner,)):
        names = json.loads(row["names"])
        result.append(dict(id=row["id"], label=names[0] + " · " + str(row["id"]), names=names))
    return result


def save(db, owner, names):
    with db.lock:
        packed = json.dumps(names)
        if db.one("SELECT 1 FROM card_themes WHERE user_id=? AND names=?", (owner, packed)):
            return True
        if len(collection(db, owner)) >= LIMIT:
            return False
        db.run("INSERT INTO card_themes(user_id, names) VALUES (?, ?)", (owner, packed))
        return True


class Themed(tables.Rules):
    THEME_NAMES = tuple(t[0] for t in THEMES)
    MAX = 6
    SEAT_CHOICES = (2, 3, 4, 5, 6)

    def new(self, n, setup, rng):
        preset = next((t for t in THEMES if t[0] == setup.get("theme")), THEMES[0])
        return dict(n=n, turn=0, theme=list(setup.get("card_labels") or preset), setting=True)

    def setup_view(self, state, seat, names):
        mine = not state.get("done") and seat == state["turn"]
        row = dict(t="Theme", v=state["theme"][0])
        buttons = []
        if mine:
            row.update(act="theme", press=True)
            buttons = [dict(id="startgame", label="Start", main=True), dict(id="custom", label="AI theme", generate=PROMPT)]
        return dict(status="Choose a theme and start" if mine else names[state["turn"]] + " is choosing a theme",
                    areas=[dict(type="form", id="setup", rows=[row]), dict(type="text", t="  ·  ".join(state["theme"][1:]))],
                    buttons=buttons)

    def act(self, state, seat, name, pick, rng):
        if seat != state["turn"]:
            raise tables.Refused("not_your_turn")
        if not state["setting"]:
            return self.play(state, seat, name, pick, rng)
        if name == "startgame":
            state["setting"] = False
            self.deal(state, rng)
            return "started " + self.TITLE
        if name == "custom":
            state["theme"] = checked(pick)
        elif name == "theme":
            options = [list(t) for t in THEMES]
            at = options.index(state["theme"]) if state["theme"] in options else -1
            state["theme"] = options[(at + 1) % len(options)]
        else:
            raise tables.Refused("bad_move")
        return "chose " + state["theme"][0]
