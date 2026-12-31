"""Last Card. Match the suit or number on the face-up discard."""
from . import tables
from .table_themes import Themed


def suit(c):
    return c % 4 + 1


def rank(c):
    return c // 4 % 7 + 1


def active_suit(s):
    return s.get("called") or suit(s["tops"][0])


def fits(s, c):
    return (suit(c) == active_suit(s) or rank(c) == rank(s["tops"][0])
            or (s.get("powers") and rank(c) == 7))


def draw(s, seat, rng):
    if not s["deck"] and s["used"]:
        s["deck"], s["used"] = s["used"], []
        rng.shuffle(s["deck"])
    if s["deck"]:
        s["hands"][seat].append(s["deck"].pop())
        return True
    return False


def face(s, c):
    value = rank(c)
    power = {1: "Skip", 3: "Turn", 5: "+2", 7: "Wild"}.get(value) if s.get("powers") else None
    return str(value) + (" " + power if power else "")


class LastCard(Themed):
    KIND, TITLE = "lastcard", "Last Card"
    WHAT = "Match the suit or number"
    ICON = "M5 2h14v20H5z M9 12a3 3 0 1 0 6 0 3 3 0 1 0-6 0"
    RULES = ("Empty your five cards first. Match the suit or number on the middle card. "
             "Each play covers it and sets the next match. Draw if stuck, then play if you can."
             "\n\nCard effects\n1  Skip the next player.\n"
             "3  Reverse direction. With two players, take another turn.\n"
             "5  Give the next player two cards. They still take their turn.\n"
             "7  Play on any card and choose the next suit.\n\n"
             "Old discards are shuffled back in. "
             "After 120 turns or if all pass, fewest cards wins. Equal leaders tie.")

    def deal(self, s, rng):
        deck = list(range(56))
        rng.shuffle(deck)
        s.update(powers=True, deck=deck, tops=[deck.pop()], used=[], turns=0, passed=[],
                 hands=[[deck.pop() for _ in range(5)] if i not in s.get("out", []) else [] for i in range(s["n"])])

    def pass_on(self, state):
        if not state.get("backwards"):
            return super().pass_on(state)
        for _ in range(state["n"]):
            state["turn"] = (state["turn"] - 1) % state["n"]
            if state["turn"] not in state.get("out", []):
                break

    def resign(self, state, seat):
        if seat == state["turn"]:
            state.pop("choosing", None)
        return super().resign(state, seat)

    def play(self, s, seat, name, pick, rng):
        if "choosing" in s:
            if name not in ("suit:1", "suit:2", "suit:3", "suit:4"):
                raise tables.Refused("bad_move")
            s["called"] = int(name[-1])
            del s["choosing"]
            self.pass_on(s)
            return "called " + s["theme"][s["called"]]
        hand = s["hands"][seat]
        legal = {str(c): c for c in hand if fits(s, c)}
        if name in legal:
            card = legal[name]
        elif not legal and name == "draw":
            if draw(s, seat, rng):
                if s.get("powers") and fits(s, hand[-1]):
                    return "drew a playable card"
                text = "drew a card"
                s["passed"] = []
            else:
                s["passed"].append(seat)
                text = "passed"
            s["turns"] += 1
            self.pass_on(s)
            return text
        else:
            raise tables.Refused("bad_move")
        hand.remove(card)
        # A resumed deal can have a second exposed card. Retire both without losing either.
        s["used"].extend(s["tops"])
        s["tops"] = [card]
        s["turns"] += 1
        s["passed"] = []
        s.pop("called", None)
        text = "played %s %d" % (s["theme"][suit(card)], rank(card))
        power = rank(card) if s.get("powers") and hand else None
        if power == 7:
            s["choosing"] = True
            return text + " · wild"
        if power == 3:
            s["backwards"] = not s.get("backwards")
            text += " · reversed"
        self.pass_on(s)
        if power == 5:
            count = sum(draw(s, s["turn"], rng) for _ in range(2))
            text += " · drew %d for the next player" % count
        if power == 1 or (power == 3 and s["n"] - len(s.get("out", [])) == 2):
            self.pass_on(s)
            text += " · skipped"
        return text

    def result(self, s):
        if s["setting"]:
            return None
        active = [i for i in range(s["n"]) if i not in s.get("out", [])]
        low = min(len(s["hands"][i]) for i in active)
        if not low or s["turns"] >= 120 or all(i in s["passed"] for i in active):
            best = [i for i in active if len(s["hands"][i]) == low]
            return {"winner": best[0] if len(best) == 1 else None}
        return None

    def glance(self, s, names):
        return s["theme"][0] if s["setting"] else "%s or %d" % (s["theme"][active_suit(s)], rank(s["tops"][0]))

    def view(self, s, seat, names):
        if s["setting"]:
            return self.setup_view(s, seat, names)
        mine = not s.get("done") and seat == s["turn"] and not self.result(s)
        status = names[s["turn"]] + " to play"
        buttons = []
        top = dict(t=face(s, s["tops"][0]), suit=s["theme"][active_suit(s)])
        areas = [dict(type="hand", id="discard", backwards=bool(s.get("backwards")), cards=[top], theme=s["theme"][0], suits=s["theme"][1:])]
        if seat is not None and seat not in s.get("out", []):
            cards = []
            for c in s["hands"][seat]:
                card = dict(t=face(s, c), suit=s["theme"][suit(c)])
                if mine and "choosing" not in s and fits(s, c):
                    card["act"] = str(c)
                cards.append(card)
            areas.append(dict(type="text", t="Your hand"))
            areas.append(dict(type="hand", id="lastcard", cards=cards, suits=s["theme"][1:]))
            if mine:
                status = "Match " + self.glance(s, names)
                if "choosing" in s:
                    status = "Call the next suit"
                    buttons = [dict(id="suit:%d" % i, label=t) for i, t in enumerate(s["theme"][1:], 1)]
                elif not any("act" in c for c in cards):
                    buttons = [dict(id="draw", label="Draw" if s["deck"] or s["used"] else "Pass", main=True)]
        return dict(status=status, areas=areas, seats=[str(len(h)) for h in s["hands"]], buttons=buttons)


tables.register(LastCard())
