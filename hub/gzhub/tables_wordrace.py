"""Everyone searches one grid. An endpoint pair is checked under the table lock."""
from . import puzzles, tables


class WordRace(tables.Rules):
    TEAM = False
    KIND, TITLE = "wordrace", "Word Search Race"
    MAX, LOOSE = 6, True
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    WHAT = "Find a word before your friends do"
    ICON = "M3 3h18v18H3z M7 7l10 10 M12 7h4 M7 12v4"
    RULES = ("Search together. Draw along a word or tap its ends in either order. "
             "Press your starting letter again to clear it. Letters can be shared. The first person to claim "
             "a word gets one point. Most points when every word is found wins. Equal leaders tie.")

    def new(self, n, setup, rng):
        puzzle = puzzles.word_search(rng.randrange(2**31), size=9, count=8, dirs=8)
        return dict(n=n, puzzle=puzzle, claims={}, feedback=[""] * n)

    def waits(self, state):
        return [] if self.result(state) else [i for i in range(state["n"]) if i not in state.get("out", [])]

    def scores(self, state):
        return [list(state["claims"].values()).count(i) for i in range(state["n"])]

    def result(self, state):
        if len(state["claims"]) < len(state["puzzle"]["words"]):
            return None
        scores = self.scores(state)
        active = [i for i in range(state["n"]) if i not in state.get("out", [])]
        high = max(scores[i] for i in active)
        leaders = [i for i in active if scores[i] == high]
        return dict(winner=leaders[0] if len(leaders) == 1 else None, scores=scores)

    def act(self, state, seat, name, pick, rng):
        p = state["puzzle"]
        if name != "claim" or not isinstance(pick, list) or len(pick) != 2 or not all(type(i) is int and 0 <= i < len(p["grid"]) for i in pick):
            raise tables.Refused("bad_move")
        size = p["size"]
        a, b = pick
        index = puzzles.word_at(p, a % size + 1, a // size + 1, b % size + 1, b // size + 1)
        word = p["words"][index - 1]["word"] if index else None
        if not word or word in state["claims"]:
            repeat = "Already found." if self.TEAM else "Already claimed."
            state["feedback"][seat] = repeat if word else "Try another pair of letters."
            return tables.Quiet("")
        state["feedback"][seat] = ""
        state["claims"][word] = seat
        return "found " + word

    def glance(self, state, names):
        return "%d left to find" % (len(state["puzzle"]["words"]) - len(state["claims"]))

    def view(self, state, seat, names):
        p, claims = state["puzzle"], state["claims"]
        live = not state.get("done") and seat in self.waits(state)
        left, marked, words = [], set(), []
        for w in p["words"]:
            if w["word"] not in claims:
                left.append(w["word"])
                words.append(dict(word=w["word"]))
            else:
                # Only revealed words need coordinates for the rings on Kindle.
                words.append({k: w[k] for k in ("word", "x", "y", "dx", "dy")})
                for i in range(len(w["word"])):
                    marked.add((w["y"] + i*w["dy"] - 1) * p["size"] + w["x"] + i*w["dx"] - 1)
        grid = dict(type="letters", cols=p["size"], rows=p["size"], cells=p["grid"], words=words, marked=sorted(marked), act="claim" if live else None)
        status = (state["feedback"][seat] or "Draw along a word or tap its ends") if live else self.glance(state, names)
        areas = [grid, dict(type="text", id="remaining", t="  ·  ".join(left) or "All words found!")]
        if self.TEAM:
            if live:
                status = self.glance(state, names) + " · " + status
            return dict(status=status, areas=areas, buttons=[],
                        over="Everyone left." if state.get("abandoned") else "Solved together! " + self.glance(state, names))
        return dict(status=status, areas=areas, seats=list(map(str, self.scores(state))), buttons=[])


class CoopWordSearch(WordRace):
    KIND, TITLE = "wordcoop", "Co-op Word Search"
    TEAM = True
    ICON = "M3 3h18v18H3z M7 7l10 10 M7 17L17 7"
    WHAT = "Find all the words together"
    RULES = ("Work together on one grid. Draw along a word or tap its ends in either order. "
             "Everyone can search at once. A word found by anyone is crossed off for everyone. "
             "Find the whole list to finish as a team. When playing with the computer, it helps after each find.")

    def new(self, n, setup, rng):
        state = super().new(n, setup, rng)
        state["computer"] = bool(setup.get("computer"))
        return state

    def scores(self, state):
        return None

    def result(self, state):
        if len(state["claims"]) == len(state["puzzle"]["words"]):
            return dict(winner=None, solved=True)
        if state.get("abandoned"):
            return dict(winner=None, solved=False)

    def resign(self, state, seat):
        # Keep every found word, even if its finder leaves.
        out = state.setdefault("out", [])
        out.append(seat)
        if len(out) == state["n"] or state["computer"]:
            state["abandoned"] = True
        return "left the team"

    def glance(self, state, names):
        return "Team · %d of %d found" % (len(state["claims"]), len(state["puzzle"]["words"]))


tables.register(WordRace())
tables.register(CoopWordSearch())
