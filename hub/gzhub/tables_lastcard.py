"""Last Card. The two piles trade places after every play."""
from . import tables
from .table_themes import Themed


def suit(c):
    return c % 4 + 1


def rank(c):
    return c // 4 % 7 + 1


def left(s):
    return s.get("called") or suit(s["tops"][0])


def sides(s, c):
    fits = [i for i, ok in enumerate((suit(c) == left(s), rank(c) == rank(s["tops"][1]))) if ok]
    return fits or ([0] if s.get("powers") and rank(c) == 7 else [])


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
    WHAT = "Match one pile or bridge both"
    ICON = "M2 5h9v14H2z M13 5h9v14h-9z M5 12h3 M16 12h3"
    RULES = ("Empty your five cards first. Match the suit on the left or number on the right. "
             "The piles swap places after every play. A card fitting both is a bridge. Choose which pile takes it, "
             "then play again. Ones skip, threes reverse direction (skip with two), fives give the next player two cards. "
             "Sevens always fit and call the next suit. A bridge still gives just one extra turn. "
             "When stuck draw once and play if possible. Old discards are shuffled back in. "
             "After 120 turns or if all pass, fewest cards wins. Equal leaders tie.")

    def deal(self, s, rng):
        deck = list(range(56))
        rng.shuffle(deck)
        s.update(powers=True, deck=deck, tops=[deck.pop(), deck.pop()], used=[], turns=0, passed=[],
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
            state.pop("bridge", None)
            state.pop("choosing", None)
        return super().resign(state, seat)

    def play(self, s, seat, name, pick, rng):
        if "choosing" in s:
            if name not in ("suit:1", "suit:2", "suit:3", "suit:4"):
                raise tables.Refused("bad_move")
            s["called"] = int(name[-1])
            if not s.pop("choosing"):
                self.pass_on(s)
            return "called " + s["theme"][s["called"]]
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
            if draw(s, seat, rng):
                if s.get("powers") and sides(s, hand[-1]):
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
        bridge = len(sides(s, card)) == 2
        hand.remove(card)
        s["used"].append(s["tops"][side])
        s["tops"][side] = card
        s["tops"].reverse()
        s["turns"] += 1
        s["passed"] = []
        s.pop("called", None)
        text = "played %s %d%s" % (s["theme"][suit(card)], rank(card), " across both piles" if bridge else "")
        power = rank(card) if s.get("powers") and hand else None
        if power == 7:
            s["choosing"] = bridge
            return text + " · wild"
        if power == 3:
            s["backwards"] = not s.get("backwards")
            text += " · reversed"
        self.pass_on(s)
        if power == 5:
            count = sum(draw(s, s["turn"], rng) for _ in range(2))
            text += " · drew %d for the next player" % count
        if bridge:
            s["turn"] = seat
        elif power == 1 or (power == 3 and s["n"] - len(s.get("out", [])) == 2):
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
        return s["theme"][0] if s["setting"] else "%s or %d" % (s["theme"][left(s)], rank(s["tops"][1]))

    def view(self, s, seat, names):
        if s["setting"]:
            return self.setup_view(s, seat, names)
        mine = not s.get("done") and seat == s["turn"] and not self.result(s)
        status = names[s["turn"]] + " to play"
        buttons = []
        top = [dict(t=str(rank(c)), suit=s["theme"][suit(c)]) for c in s["tops"]]
        areas = [dict(type="text", t="Left • suit      Right • number"), dict(type="hand", cards=top)]
        if s.get("called"):
            top[0]["suit"] = s["theme"][left(s)]
        if seat is not None and seat not in s.get("out", []):
            cards = []
            for c in s["hands"][seat]:
                card = dict(t=face(s, c), suit=s["theme"][suit(c)])
                if mine and "bridge" not in s and "choosing" not in s and sides(s, c):
                    card["act"] = str(c)
                cards.append(card)
            areas.append(dict(type="text", t="Your hand"))
            areas.append(dict(type="hand", cards=cards))
            if mine:
                status = "Match " + self.glance(s, names)
                if "choosing" in s:
                    status = "Call the next suit"
                    buttons = [dict(id="suit:%d" % i, label=t) for i, t in enumerate(s["theme"][1:], 1)]
                elif "bridge" in s:
                    status = "Bridge! Choose a pile, then play again."
                    buttons = [dict(id="left", label="Left"), dict(id="right", label="Right")]
                elif not any("act" in c for c in cards):
                    buttons = [dict(id="draw", label="Draw" if s["deck"] or s["used"] else "Pass", main=True)]
        return dict(status=status, areas=areas, seats=[str(len(h)) for h in s["hands"]], buttons=buttons)


tables.register(LastCard())
