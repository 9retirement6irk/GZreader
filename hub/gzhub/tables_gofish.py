"""Go Fish. The pond and hands contain ranks only. A book accounts for all four of a rank."""
from . import tables
from .tables_crazyeights import RANKS, face


def players(state):
    return [i for i in range(state["n"]) if i not in state.get("out", [])]


def refill(state):
    """Lay books down and give each empty hand one card, while the pond lasts."""
    for i in players(state):
        hand = state["hands"][i]
        for rank in set(hand):
            if hand.count(rank) == 4:
                state["books"][i].append(rank)
                hand[:] = [r for r in hand if r != rank]
        if not hand and state["pond"]:
            hand.append(state["pond"].pop())


class GoFish(tables.Rules):
    KIND, TITLE = "gofish", "Go Fish"
    MAX = 6
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    WHAT = "Ask for cards and collect sets of four"
    ICON = "M2 6l6 6-6 6z M8 12Q14 2 22 12Q14 22 8 12 M17 11h1"
    RULES = ("Collect books of four cards of the same rank. Two or three players get seven cards each, otherwise five. "
             "Choose someone and ask for a rank in your hand. They give you every card of that rank. "
             "If they have none, go fish! You draw one if any are left. "
             "Ask again if you got what you wanted from the other player or the pond. "
             "An empty hand gets one card while the pond lasts. Most books wins when the cards run out.")

    def new(self, n, setup, rng):
        pond = list(RANKS * 4)
        rng.shuffle(pond)
        hands = [[pond.pop() for _ in range(7 if n <= 3 else 5)] for _ in range(n)]
        state = dict(n=n, pond=pond, hands=hands, books=[[] for _ in range(n)], turn=rng.randrange(n))
        refill(state)
        return state

    def targets(self, state):
        return [i for i in players(state) if i != state["turn"] and state["hands"][i]]

    def target(self, state):
        targets = self.targets(state)
        return targets[0] if len(targets) == 1 else state.get("target")

    def ready(self, state):
        state.pop("target", None)
        refill(state)
        if any(state["hands"][i] for i in players(state)):
            while not state["hands"][state["turn"]]:
                self.pass_on(state)

    def resign(self, state, seat):
        text = super().resign(state, seat)
        # Return unbooked cards so no rank becomes impossible to finish. Shuffle before the next draw.
        state["pond"].extend(state["hands"][seat])
        state["hands"][seat] = []
        state["shuffle"] = True
        state.pop("target", None)
        if "gave_up" not in state and not state["hands"][state["turn"]]:
            self.pass_on(state)
        return text

    def act(self, state, seat, name, pick, rng):
        if state["turn"] != seat:
            raise tables.Refused("not_your_turn")
        if state.get("shuffle"):
            rng.shuffle(state["pond"])
            del state["shuffle"]
        hand, target = state["hands"][seat], self.target(state)
        if name == "fish" and state["pond"] and (not hand or not self.targets(state)):
            hand.append(state["pond"].pop())
            self.ready(state)
            return "drew a card"
        if name == "change" and "target" in state:
            del state["target"]
            return tables.Minor("changed their mind")
        if target is None and name in ["who:%d" % i for i in self.targets(state)]:
            state["target"] = int(name[4:])
            return tables.Minor("picked {%d}" % state["target"])
        if target is None or name not in ["ask:" + rank for rank in hand]:
            raise tables.Refused("bad_move")
        rank = name[-1]
        other = state["hands"][target]
        count = other.count(rank)
        text = "asked {%d} for %s" % (target, face(rank))
        if count:
            hand.extend([rank] * count)
            other[:] = [r for r in other if r != rank]
            text += " and got %d" % count
        else:
            caught = state["pond"].pop() if state["pond"] else None
            if caught:
                hand.append(caught)
            if caught != rank:
                self.pass_on(state)
            text += " and drew the right card" if caught == rank else " and went fishing" if caught else " and passed"
        if hand.count(rank) == 4:
            text += " — book complete!"
        self.ready(state)
        return text

    def scores(self, state):
        return [len(b) for b in state["books"]]

    def result(self, state):
        active = players(state)
        if state["pond"] or any(state["hands"][i] for i in active):
            return None
        scores = self.scores(state)
        high = max(scores[i] for i in active)
        best = [i for i in active if scores[i] == high]
        return {"winner": best[0] if len(best) == 1 else None, "scores": scores}

    def glance(self, state, names):
        return "%d books · %d left to draw" % (sum(self.scores(state)), len(state["pond"]))

    def view(self, state, seat, names):
        mine = not state.get("done") and seat == state["turn"] and "gave_up" not in state and not self.result(state)
        target = self.target(state)
        status = names[state["turn"]] + " to play"
        areas, buttons = [dict(type="text", t=self.glance(state, names))], []
        if mine:
            if not state["hands"][seat] or not self.targets(state):
                status = "Draw from the pond"
                buttons.append(dict(id="fish", label="Go fish", main=True))
            elif target is None:
                status = "Who will you ask?"
                areas.append(dict(type="hand", cards=[dict(t=names[i], suit="", act="who:%d" % i) for i in self.targets(state)]))
            else:
                status = "Ask %s for a rank" % names[target]
                if "target" in state:
                    buttons.append(dict(id="change", label="Change"))
        if seat in players(state):
            hand = state["hands"][seat]
            cards = []
            for rank in RANKS:
                if rank in hand:
                    c = dict(t=face(rank), suit="× %d" % hand.count(rank))
                    if mine and target is not None:
                        c["act"] = "ask:" + rank
                    cards.append(c)
            areas.append(dict(type="hand", cards=cards))
            if state["books"][seat]:
                areas.append(dict(type="text", t="Your books • " + "  ".join(map(face, state["books"][seat]))))
        return dict(status=status, areas=areas, buttons=buttons, seats=["1 book" if n == 1 else "%d books" % n for n in self.scores(state)])


tables.register(GoFish())
