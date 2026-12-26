"""Closed Rummy. The hub finds non-overlapping melds privately after each draw and discard."""
from functools import lru_cache

from . import tables
from .tables_crazyeights import RANKS, SUITS, face, label


def best(hand):
    """Return unmatched points and one optimal grouping. The hand has at most eleven cards."""
    ordered = sorted(hand, key=lambda c: (c[1], RANKS.index(c[0])))
    values = [min(10, RANKS.index(c[0]) + 1) for c in ordered]
    choices = [[] for _ in hand]

    def add(indices):
        choices[indices[0]].append(sum(1 << i for i in indices))

    for i, card in enumerate(ordered):
        same = [j for j in range(i + 1, len(hand)) if ordered[j][0] == card[0]]
        for x, j in enumerate(same):
            for k in same[x + 1:]:
                add([i, j, k])
        if len(same) == 3:
            add([i] + same)
        for j in range(i + 1, len(hand)):
            if ordered[j][1] != card[1] or RANKS.index(ordered[j][0]) != RANKS.index(card[0]) + j - i:
                break
            if j >= i + 2:
                add(range(i, j + 1))

    @lru_cache(None)
    def solve(mask):
        if not mask:
            return 0, ()
        # The first remaining card is unmatched or starts one of the groups still available.
        bit = mask & -mask
        i = bit.bit_length() - 1
        cost, groups = solve(mask ^ bit)
        result = cost + values[i], groups
        for group in choices[i]:
            if mask & group == group:
                points, others = solve(mask ^ group)
                if points < result[0]:
                    result = points, (group,) + others
        return result

    points, groups = solve((1 << len(hand)) - 1)
    return points, [[c for i, c in enumerate(ordered) if group & (1 << i)] for group in groups]


class Rummy(tables.Rules):
    KIND, TITLE = "rummy", "Rummy"
    MAX = 6
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    WHAT = "Make sets and runs"
    ICON = "M2 8h9v13H2z M7 8V5h9v13h-5 M12 5V2h9v13h-5"
    RULES = ("Closed Rummy. Draw one and discard one. You cannot immediately discard a card taken from the discard pile. "
             "Make sets of three or four of a rank and runs of three or more consecutive cards in a suit. Aces are low. "
             "Each card can count once. The hub groups your hand for you. Finish a turn with all cards grouped to win. "
             "After the final draw and discard, or 30 turns per starting player, lowest unmatched points wins. "
             "Aces count one, faces ten, other cards their number. Equal lowest scores tie.")

    def new(self, n, setup, rng):
        deck = [r + s for s in SUITS for r in RANKS]
        rng.shuffle(deck)
        size = 10 if n == 2 else 7 if n <= 4 else 6
        hands = [[deck.pop() for _ in range(size)] for _ in range(n)]
        return dict(n=n, hands=hands, deck=deck, pile=[deck.pop()], turn=rng.randrange(n), turns=0)

    def resign(self, state, seat):
        if seat == state["turn"] and "drawn" in state:
            # Restore the pile as it stood at the start of the interrupted turn.
            state[state.pop("drawn")].append(state["hands"][seat].pop())
        return super().resign(state, seat)

    def scores(self, state):
        return [best(h)[0] for h in state["hands"]]

    def result(self, state):
        if "won" in state:
            return dict(winner=state["won"], scores=self.scores(state))
        if "drawn" not in state and (not state["deck"] or state["turns"] >= 30 * state["n"]):
            scores = self.scores(state)
            active = [i for i in range(state["n"]) if i not in state.get("out", [])]
            low = min(scores[i] for i in active)
            winners = [i for i in active if scores[i] == low]
            return dict(winner=winners[0] if len(winners) == 1 else None, scores=scores)
        return None

    def discards(self, state):
        hand = state["hands"][state["turn"]]
        return hand[:-1] if state["drawn"] == "pile" else hand

    def act(self, state, seat, name, pick, rng):
        if seat != state["turn"]:
            raise tables.Refused("not_your_turn")
        hand = state["hands"][seat]
        if "drawn" not in state:
            if name not in ("deck", "pile") or not state[name]:
                raise tables.Refused("bad_move")
            hand.append(state[name].pop())
            state["drawn"] = name
            return "drew from the deck" if name == "deck" else "took " + label(hand[-1])
        if name not in ["drop:" + c for c in self.discards(state)]:
            raise tables.Refused("bad_move")
        card = name[5:]
        hand.remove(card)
        state["pile"].append(card)
        del state["drawn"]
        state["turns"] += 1
        if not best(hand)[0]:
            state["won"] = seat
        else:
            self.pass_on(state)
        return "discarded " + label(card)

    def glance(self, state, names):
        top = label(state["pile"][-1]) if state["pile"] else "empty"
        return "Discard • %s   Deck • %d" % (top, len(state["deck"]))

    def view(self, state, seat, names):
        over = state.get("done") or "gave_up" in state or self.result(state)
        mine = not over and seat == state["turn"]
        status = names[state["turn"]] + " to play"
        buttons, areas = [], [dict(type="text", t=self.glance(state, names))]
        legal = []
        if mine:
            if "drawn" in state:
                legal = self.discards(state)
                status = "Drew %s. Discard one." % label(state["hands"][seat][-1])
            else:
                status = "Draw one card"
                buttons = [dict(id="deck", label="Deck", main=True), dict(id="pile", label="Discard pile")]
        if seat is not None and seat not in state.get("out", []):
            hand = state["hands"][seat]
            points, groups = best(hand)
            cards = []
            for c in sorted(hand, key=lambda c: (c[1], RANKS.index(c[0]))):
                card = dict(t=face(c), suit=SUITS[c[1]])
                if c in legal:
                    card["act"] = "drop:" + c
                cards.append(card)
            hand_view = dict(type="hand", cards=cards)
            if state["pile"]:
                top = state["pile"][-1]
                hand_view["upcard"] = dict(t=face(top), suit=SUITS[top[1]])
            areas.append(hand_view)
            lines = ["Unmatched points • %d" % points]
            for group in groups:
                if group[0][1] == group[1][1]:
                    lines.append(SUITS[group[0][1]] + " • " + " ".join(map(face, group)))
                else:
                    lines.append("Set of %s • " % face(group[0]) + ", ".join(SUITS[c[1]] for c in group))
            areas.append(dict(type="text", t="\n".join(lines)))
        seats = [str(n) for n in self.scores(state)] if over else ["%d cards" % len(h) for h in state["hands"]]
        return dict(status=status, areas=areas, buttons=buttons, seats=seats, over="Tied for lowest points.")


tables.register(Rummy())
