"""Crazy Eights. Only the viewer's cards ever reach the table screen."""
from . import tables

SUITS = {"C": "Clubs", "D": "Diamonds", "H": "Hearts", "S": "Spades"}
RANKS = "A23456789TJQK"


def face(card):
    return "10" if card[0] == "T" else card[0]


def label(card):
    return face(card) + " of " + SUITS[card[1]]


class CrazyEights(tables.Rules):
    KIND, TITLE = "crazyeights", "Crazy Eights"
    MAX = 6
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    WHAT = "Match suit or rank. Eights are wild."
    ICON = "M5 3h14v18H5z M12 12a3 3 0 1 0 0-6 3 3 0 1 0 0 6a3 3 0 1 0 0 6 3 3 0 1 0 0-6"
    RULES = ("First to empty your hand wins. Two players get seven cards each, otherwise five. "
             "Play a card matching the top card's rank or the current suit. Any eight lets you choose the next suit. "
             "If stuck, draw once. Play the card if it fits, otherwise the turn passes. "
             "Old discards are shuffled back in. If everyone has to pass, fewest cards wins. Equal best hands tie.")

    def new(self, n, setup, rng):
        deck = [rank + suit for suit in SUITS for rank in RANKS]
        rng.shuffle(deck)
        hands = [[deck.pop() for _ in range(7 if n == 2 else 5)] for _ in range(n)]
        top = next(c for c in deck if c[0] != "8")
        deck.remove(top)
        return dict(n=n, turn=rng.randrange(n), deck=deck, hands=hands, pile=[top], suit=top[1], passed=[])

    def moves(self, state):
        if state.get("choose"):
            return ["suit:" + suit for suit in SUITS]
        top = state["pile"][-1]
        plays = ["play:" + c for c in state["hands"][state["turn"]]
                 if c[0] in ("8", top[0]) or c[1] == state["suit"]]
        return plays or ["draw" if state["deck"] or len(state["pile"]) > 1 else "pass"]

    def resign(self, state, seat):
        if state["turn"] == seat:
            state.pop("choose", None)
        return super().resign(state, seat)

    def act(self, state, seat, name, pick, rng):
        if seat != state["turn"] or self.result(state) or "gave_up" in state:
            raise tables.Refused("not_your_turn")
        if name not in self.moves(state):
            raise tables.Refused("bad_move")
        hand = state["hands"][seat]
        if name == "pass":
            state["passed"].append(seat)
            self.pass_on(state)
            return "passed"
        state["passed"] = []
        if name == "draw":
            if not state["deck"]:
                state["deck"], state["pile"] = state["pile"][:-1], state["pile"][-1:]
                rng.shuffle(state["deck"])
            hand.append(state["deck"].pop())
            if not self.moves(state)[0].startswith("play:"):
                self.pass_on(state)
            return "drew a card"
        if name.startswith("suit:"):
            state["suit"] = name[-1]
            del state["choose"]
            self.pass_on(state)
            return "chose " + SUITS[state["suit"]]
        card = name[5:]
        hand.remove(card)
        state["pile"].append(card)
        state["suit"] = card[1]
        if not hand:
            state["winner"] = seat
        elif card[0] == "8":
            state["choose"] = True
        else:
            self.pass_on(state)
        return "played " + label(card)

    def result(self, state):
        if "winner" in state:
            return {"winner": state["winner"]}
        active = [i for i in range(state["n"]) if i not in state.get("out", [])]
        if active and all(i in state["passed"] for i in active):
            counts = {i: len(state["hands"][i]) for i in active}
            best = min(counts.values())
            winners = [i for i in active if counts[i] == best]
            return {"winner": winners[0] if len(winners) == 1 else None}
        return None

    def glance(self, state, names):
        top = state["pile"][-1]
        return label(top) + (" · " + SUITS[state["suit"]] if top[0] == "8" and not state.get("choose") else "")

    def view(self, state, seat, names):
        over = state.get("done") or "gave_up" in state or self.result(state)
        mine = not over and seat == state["turn"]
        moves = self.moves(state) if mine else []
        buttons, areas = [], [{"type": "text", "t": "On top • " + self.glance(state, names)}]
        status = "" if over else names[state["turn"]] + " to play"
        if mine:
            status = "Play an outlined card"
            if moves[0] in ("draw", "pass"):
                status = "No match"
                buttons.append(dict(id=moves[0], label=moves[0].title(), main=True))
            elif state.get("choose"):
                status = "Choose a suit"
                areas.append(dict(type="hand", cards=[dict(t=s, suit="", act="suit:" + k) for k, s in SUITS.items()]))
        if seat is not None and seat not in state.get("out", []):
            cards = []
            for c in sorted(state["hands"][seat], key=lambda c: (c[1], RANKS.index(c[0]))):
                card = dict(t=face(c), suit=SUITS[c[1]])
                if "play:" + c in moves:
                    card["act"] = "play:" + c
                cards.append(card)
            hand_view = dict(type="hand", cards=cards)
            if state["pile"]:
                top = state["pile"][-1]
                hand_view["upcard"] = dict(t=face(top), suit=SUITS[top[1]])
            areas.append(hand_view)
        return dict(status=status, areas=areas, buttons=buttons,
                    seats=["%d" % len(hand) for hand in state["hands"]], over="Tied for fewest cards.")


tables.register(CrazyEights())
