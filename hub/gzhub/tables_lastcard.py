"""Last Card. The two piles trade places after every play."""
from . import tables
from .table_themes import Themed


def suit(c):
    return c % 4 + 1


def rank(c):
    return c // 4 % 7 + 1


def sides(s, c):
    return [i for i, fits in enumerate((suit(c) == suit(s["tops"][0]), rank(c) == rank(s["tops"][1]))) if fits]


class LastCard(Themed):
    KIND, TITLE = "lastcard", "Last Card"
    WHAT = "Match one pile or bridge both"
    ICON = "M2 5h9v14H2z M13 5h9v14h-9z M5 12h3 M16 12h3"
    RULES = ("Empty your five cards first. Match the suit on the left or number on the right. "
             "The piles swap places after every play. A card fitting both is a bridge. Choose which pile takes it, "
             "then play again. When stuck, draw once and pass the turn. Old discards are shuffled back in. "
             "After 120 turns or if all pass, fewest cards wins. Equal leaders tie.")

    def deal(self, s, rng):
        deck = list(range(56))
        rng.shuffle(deck)
        s.update(deck=deck, tops=[deck.pop(), deck.pop()], used=[], turns=0, passed=[],
                 hands=[[deck.pop() for _ in range(5)] if i not in s.get("out", []) else [] for i in range(s["n"])])

    def resign(self, state, seat):
        if seat == state["turn"]:
            state.pop("bridge", None)
        return super().resign(state, seat)

    def play(self, s, seat, name, pick, rng):
        hand = s["hands"][seat]
        legal = {str(c): c for c in hand if sides(s, c)}
        if "bridge" in s:
            if name not in ("left", "right"):
                raise tables.Refused("bad_move")
            card = s.pop("bridge")
            side = int(name == "right")
        elif name in legal:
            card = legal[name]
            if len(sides(s, card)) == 2:
                s["bridge"] = card
                return tables.Quiet("")
            side = sides(s, card)[0]
        elif not legal and name == "draw":
            if not s["deck"] and s["used"]:
                s["deck"], s["used"] = s["used"], []
                rng.shuffle(s["deck"])
            if s["deck"]:
                hand.append(s["deck"].pop())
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
        bridge = len(sides(s, card)) == 2
        hand.remove(card)
        s["used"].append(s["tops"][side])
        s["tops"][side] = card
        s["tops"].reverse()
        s["turns"] += 1
        s["passed"] = []
        if not bridge:
            self.pass_on(s)
        return "played %s %d%s" % (s["theme"][suit(card)], rank(card), " across both piles" if bridge else "")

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
        return s["theme"][0] if s["setting"] else "%s or %d" % (s["theme"][suit(s["tops"][0])], rank(s["tops"][1]))

    def view(self, s, seat, names):
        if s["setting"]:
            return self.setup_view(s, seat, names)
        mine = not s.get("done") and seat == s["turn"] and not self.result(s)
        status = names[s["turn"]] + " to play"
        buttons = []
        top = [dict(t=str(rank(c)), suit=s["theme"][suit(c)]) for c in s["tops"]]
        areas = [dict(type="text", t="Left • suit      Right • number"), dict(type="hand", cards=top)]
        if seat is not None and seat not in s.get("out", []):
            cards = []
            for c in s["hands"][seat]:
                card = dict(t=str(rank(c)), suit=s["theme"][suit(c)])
                if mine and "bridge" not in s and sides(s, c):
                    card["act"] = str(c)
                cards.append(card)
            areas.append(dict(type="text", t="Your hand"))
            areas.append(dict(type="hand", cards=cards))
            if mine:
                status = "Match " + self.glance(s, names)
                if "bridge" in s:
                    status = "Bridge! Choose a pile, then play again."
                    buttons = [dict(id="left", label="Left"), dict(id="right", label="Right")]
                elif not any("act" in c for c in cards):
                    buttons = [dict(id="draw", label="Draw" if s["deck"] or s["used"] else "Pass", main=True)]
        return dict(status=status, areas=areas, seats=[str(len(h)) for h in s["hands"]], buttons=buttons)


tables.register(LastCard())
