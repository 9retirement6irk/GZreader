"""One shared Spelling Hive. Guesses are checked against a private answer list on the hub."""
import json
import math
from functools import lru_cache
from pathlib import Path

from . import solo, tables

Hive = solo.SpellingHive


@lru_cache(maxsize=1)
def deals():
    # Generated offline so a new table never waits for a dictionary download with the database locked.
    return tuple(json.loads(Path(__file__).with_name("shared_hives.json").read_text()).items())


class SharedHive(tables.Rules):
    KIND, TITLE = "sharedhive", "Hive Together"
    MAX, LOOSE = 6, True
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    WHAT = "One hive, one shared word list"
    ICON = "M12 2L21 7V17L12 22L3 17V7Z M12 7L16 10V14L12 17L8 14V10Z"
    RULES = ("Reach Brilliant together. Use only the seven letters shown. Every word needs the centre letter and at "
             "least four letters. Repeat letters as often as you like. Four letters earn one point, longer words "
             "one per letter. All seven different letters earn seven extra. Each word counts once for the whole group. "
             "Everyone can add words at once. Reach 70% of the points to finish together.")

    def new(self, n, setup, rng):
        letters, words = rng.choice(deals())
        total = sum(Hive.points(w, letters) for w in words)
        return dict(n=n, game=dict(letters=letters, words=words, total=total, score=0, found=[]),
                    goal=math.ceil(Hive.GOAL * total), entries=[0] * n, feedback=[""] * n)

    def waits(self, state):
        return [] if self.result(state) else [s for s in range(state["n"]) if s not in state.get("out", [])]

    def resign(self, state, seat):
        # A teammate leaving need not finish the puzzle for everyone else.
        state.setdefault("out", []).append(seat)
        if len(state["out"]) == state["n"]:
            state["abandoned"] = True
        return "left the hive"

    def act(self, state, seat, name, pick, rng):
        if name == "draft":
            # The normal one-line form saves while typing. Only an explicit submission counts.
            return tables.Quiet("")
        if name != "add" or not isinstance(pick, list) or len(pick) != 1 or not isinstance(pick[0], str) or len(pick[0]) > 15:
            raise tables.Refused("bad_move")
        k = state["game"]
        result, _ = Hive.act("word", {"hive": {"game": k}}, {"word": pick[0]}, None)
        state["entries"][seat] += 1
        state["feedback"][seat] = solo.WHY.get(result.get("error"), "")
        if result.get("error"):
            return tables.Quiet("")
        return "added %s (+%d)" % (k["found"][-1].upper(), result["points"])

    def result(self, state):
        if state["game"]["score"] >= state["goal"] or state.get("abandoned"):
            if state.get("race"):
                a, b = state["points"]
                return {"winner": None if a == b else int(b > a), "scores": [a, b]}
            return {"winner": None}
        return None

    def glance(self, state, names):
        return "%d / %d points · %d words" % (state["game"]["score"], state["goal"], len(state["game"]["found"]))

    def view(self, state, seat, names):
        k = state["game"]
        letters = k["letters"].upper()
        status = self.glance(state, names)
        areas = [dict(type="text", t="Centre • %s     %s" % (letters[0], "  ".join(letters[1:])))]
        buttons = []
        if not state.get("done") and seat in self.waits(state):
            if state["feedback"][seat]:
                status = state["feedback"][seat]
            areas.append(dict(type="form", id="word", local_only=True, key="word-%d" % state["entries"][seat], head=letters[0],
                              rows=[dict(t="Your word", v="", act="draft", max=15)]))
            buttons.append(dict(id="add", label="Add word", main=True, pick="word"))
        areas.append(dict(type="text", t="  ·  ".join(sorted(k["found"])).upper() or "No words yet"))
        if state.get("race"):
            score = "%s %d · %s %d" % (names[0], state["points"][0], names[1], state["points"][1])
            return dict(status=status, areas=areas, buttons=buttons, seats=list(map(str, state["points"])), over=score)
        return dict(status=status, areas=areas, buttons=buttons, over="Everyone left." if state.get("abandoned") else "Brilliant! " + status)


tables.register(SharedHive())
