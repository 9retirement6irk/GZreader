"""One live grid. Everyone can choose their own clue. Only correct answers change the shared fill."""
from . import puzzles, tables


def positions(cw, word):
    first = (word["y"] - 1) * cw["cols"] + word["x"] - 1
    step = 1 if word["d"] == "a" else cw["cols"]
    return [first + i * step for i in range(len(word["word"]))]


def title(word):
    return "%d %s" % (word["n"], "Across" if word["d"] == "a" else "Down")


class SharedCross(tables.Rules):
    KIND, TITLE = "sharedcross", "Co-op Crossword"
    MAX, LOOSE = 6, True
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    WHAT = "Solve one crossword together"
    ICON = "M2 2h20v20H2z M2 9h20 M2 15h20 M9 2v20 M15 2v20"
    RULES = ("Everyone solves at the same time. Select a square or use Next clue. "
             "Press a crossing again to change direction. Enter the whole highlighted word and press Check. "
             "Correct answers fill the grid for everyone. Wrong guesses stay private. Finish the grid together.")

    def new(self, n, setup, rng):
        entries = [dict(word=w, clue=puzzles.clues()[w]) for w in puzzles.word_list() if puzzles.clues().get(w)]
        cw = puzzles.crossword(rng.randrange(2**31), entries, size=10, count=7)
        cells = puzzles.cross_cells(cw)
        fill = ["." if i + 1 in cells else "#" for i in range(cw["cols"] * cw["rows"])]
        return dict(n=n, puzzle=cw, fill=fill, focus=[i % len(cw["words"]) for i in range(n)], feedback=[""] * n)

    def waits(self, state):
        return [] if self.result(state) else [i for i in range(state["n"]) if i not in state.get("out", [])]

    def resign(self, state, seat):
        state.setdefault("out", []).append(seat)
        if len(state["out"]) == state["n"]:
            state["abandoned"] = True
        return "left the crossword"

    def result(self, state):
        if "." not in state["fill"] or state.get("abandoned"):
            if state.get("race"):
                scores = state["points"]
                active = [i for i in range(state["n"]) if i not in state.get("out", [])]
                best = max((scores[i] for i in active), default=None)
                leaders = [i for i in active if scores[i] == best]
                return {"winner": leaders[0] if len(leaders) == 1 else None, "scores": scores}
            return {"winner": None}
        return None

    def choices(self, state):
        cw = state["puzzle"]
        return [i for i, w in enumerate(cw["words"]) if any(state["fill"][j] == "." for j in positions(cw, w))]

    def current(self, state, seat):
        choices = self.choices(state)
        index = state["focus"][seat]
        return next((i for i in choices if i >= index), choices[0]) if choices else None

    def act(self, state, seat, name, pick, rng):
        cw = state["puzzle"]
        choices = self.choices(state)
        index = self.current(state, seat)
        if name == "next":
            state["focus"][seat] = choices[(choices.index(index) + 1) % len(choices)]
            state["feedback"][seat] = ""
            return tables.Quiet("")
        if name == "square" and type(pick) is int:
            hits = [i for i in choices if pick in positions(cw, cw["words"][i])]
            if hits:
                state["focus"][seat] = next((i for i in hits if i != index), hits[0])
                state["feedback"][seat] = ""
            return tables.Quiet("")
        if name == "draft":
            return tables.Quiet("")
        if not isinstance(pick, list) or len(pick) != 1 or not isinstance(pick[0], str) or len(pick[0]) > 10:
            raise tables.Refused("bad_move")
        # The clue number is part of the action. A partner solving it cannot redirect a pending answer.
        if name != "solve:%d" % index:
            raise tables.Refused("stale")
        w = cw["words"][index]
        if pick[0].strip().upper() != w["word"]:
            state["feedback"][seat] = "Try another answer."
            return tables.Quiet("")
        for j, ch in zip(positions(cw, w), w["word"]):
            state["fill"][j] = ch
        state["feedback"] = [""] * state["n"]
        if "points" in state:
            state["points"][seat] += 1
        return "solved " + title(w)

    def glance(self, state, names):
        return "%d squares left" % state["fill"].count(".")

    def view(self, state, seat, names):
        cw = state["puzzle"]
        live = not state.get("done") and seat in self.waits(state)
        grid = dict(type="crossgrid", cols=cw["cols"], rows=cw["rows"], cells="".join(state["fill"]), marked=[])
        areas, buttons = [grid], []
        status = self.glance(state, names)
        if live:
            index = self.current(state, seat)
            word = cw["words"][index]
            grid.update(marked=positions(cw, word), act="square")
            status = state["feedback"][seat] or status
            areas.append(dict(type="text", t="%s • %s (%d)" % (title(word), word["clue"], len(word["word"]))))
            areas.append(dict(type="form", id="answer", key="clue-%d" % index, local_only=True,
                              rows=[dict(t="Answer", act="draft", v="", max=len(word["word"]))]))
            buttons = [dict(id="solve:%d" % index, label="Check", main=True, pick="answer"), dict(id="next", label="Next clue")]
        if state.get("race"):
            score = " · ".join("%s %d" % pair for pair in zip(names, state["points"]))
            return dict(status=status, areas=areas, buttons=buttons, seats=list(map(str, state["points"])), over=score)
        return dict(status=status, areas=areas, buttons=buttons, over="Everyone left." if state.get("abandoned") else "Crossword solved together!")


class CrossRace(SharedCross):
    KIND, TITLE = "crossrace", "Crossword Race"
    WHAT = "One point per answer"
    RULES = ("Solve the same grid at the same time. Select a square or press Next clue, enter the whole "
             "word and press Check. The first correct answer to each clue earns one point. "
             "Most points when the grid is full wins. Equal leaders tie.")
    resign = tables.Rules.resign

    def scores(self, state):
        return state["points"]

    def new(self, n, setup, rng):
        return dict(super().new(n, setup, rng), points=[0] * n, race=True)


tables.register(SharedCross())
tables.register(CrossRace())
