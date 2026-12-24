"""Property Sets. Build districts from a private hand. Old market games still finish under their original rules."""
from . import tables
from .table_themes import Themed

BUILDINGS = ("Home", "Shop", "Park")


def score(plots):
    """Use complete sets first. At most two types remain to pair in each district."""
    points = len(plots)
    for district in range(4):
        counts = [plots.count(district * 3 + i) for i in range(3)]
        full, middle, _ = sorted(counts)
        points += 5 * full + middle - full
    return points


RENT, BID = 12, 13
ROUNDS = 12
BANK_VALUE = 2


def loose(plots):
    """The most recent building that isn't needed for a complete district."""
    for card in reversed(plots):
        start = card // 3 * 3
        if plots.count(card) > min(plots.count(start + i) for i in range(3)):
            return card
    return None


def rent(plots):
    return 1 + sum(all(i in plots for i in range(start, start + 3)) for start in range(0, 12, 3))


class PropertySets(Themed):
    KIND, TITLE = "propertysets", "Property Sets"
    WHAT = "Build districts, bid and collect rent"
    ICON = "M2 11L8 5L14 11V21H2Z M14 11V3H22V21H14 M17 8H19 M17 13H19"
    RULES = ("Each turn play one card, then refill your private hand. Build a property for a point. "
             "A Home, Shop and Park in one district earn five extra points. A leftover pair earns one extra. "
             "Bank any card for two coins. Rent takes one coin plus one per finished district from each rival, "
             "limited by their cash. Bid pays two coins to the next rival for their newest unprotected building. "
             "If a bid cannot go through, bank it. Each two coins score one point. Highest score after 12 turns each wins.")

    def deal(self, s, rng):
        deck = list(range(12)) * 7 + [RENT, BID] * 12
        rng.shuffle(deck)
        s.update(deck=deck, hands=[[deck.pop() for _ in range(4)] for _ in range(s["n"])],
                 plots=[[] for _ in range(s["n"])], cash=[2] * s["n"], plays=[0] * s["n"], used=[])

    def scores(self, s):
        if not s["setting"]:
            return [score(plots) + (s["cash"][i] // 2 if "cash" in s else 0) for i, plots in enumerate(s["plots"])]

    def resign(self, state, seat):
        if seat == state["turn"]:
            state.pop("banking", None)
        return super().resign(state, seat)

    def result(self, s):
        if s["setting"]:
            return None
        active = [i for i in range(s["n"]) if i not in s.get("out", [])]
        if any((s["plays"][i] < ROUNDS if "plays" in s else len(s["plots"][i]) < 8) for i in active):
            return None
        points = self.scores(s)
        high = max(points[i] for i in active)
        best = [i for i in active if points[i] == high]
        return dict(winner=best[0] if len(best) == 1 else None, scores=points)

    def play(self, s, seat, name, pick, rng):
        if "hands" not in s:
            return self.market(s, seat, name)
        if name == "bank":
            s["banking"] = not s.get("banking")
            return tables.Quiet("")
        if name not in ("play:0", "play:1", "play:2", "play:3"):
            raise tables.Refused("bad_move")
        i = int(name[-1])
        card = s["hands"][seat][i]
        s["hands"][seat][i] = s["deck"].pop()
        s["plays"][seat] += 1
        self.pass_on(s)
        other = s["turn"]
        target = loose(s["plots"][other])
        cash, plots = s["cash"], s["plots"][seat]
        if s.pop("banking", False) or (card == BID and (cash[seat] < 2 or target is None)):
            s["used"].append(card)
            cash[seat] += BANK_VALUE
            return "banked a card for two coins"
        if card == RENT:
            s["used"].append(card)
            due, total = rent(plots), 0
            for rival in range(s["n"]):
                if rival != seat and rival not in s.get("out", []):
                    paid = min(due, cash[rival])
                    cash[rival] -= paid
                    total += paid
            cash[seat] += total
            return "collected %d in rent" % total
        if card == BID:
            s["used"].append(card)
            cash[seat] -= 2
            cash[other] += 2
            s["plots"][other].remove(target)
            card = target
            what = "bought"
        else:
            what = "built"
        plots.append(card)
        return "%s the %s in %s" % (what, BUILDINGS[card % 3], s["theme"][1 + card // 3])

    def market(self, s, seat, name):
        if name not in ("buy:0", "buy:1", "buy:2", "buy:3"):
            raise tables.Refused("bad_move")
        i = int(name[-1])
        card = s["market"][i]
        s["plots"][seat].append(card)
        s["market"][i] = s["deck"].pop()
        self.pass_on(s)
        return "took the %s in %s" % (BUILDINGS[card % 3], s["theme"][1 + card // 3])

    def glance(self, s, names):
        if s["setting"]:
            return s["theme"][0]
        return "%s · %d properties taken" % (s["theme"][0], sum(map(len, s["plots"])))

    def view(self, s, seat, names):
        if s["setting"]:
            return self.setup_view(s, seat, names)
        mine = not s.get("done") and seat == s["turn"] and not self.result(s)
        status = names[s["turn"]] + " to play"
        cards, buttons = [], []
        if "hands" in s:
            if mine:
                status = ("Bank a card" if s.get("banking") else "Play a card") + " · %d of %d" % (s["plays"][seat] + 1, ROUNDS)
                buttons.append(dict(id="bank", label="Cancel" if s.get("banking") else "Bank a card"))
            if seat is not None and seat not in s.get("out", []):
                for i, c in enumerate(s["hands"][seat]):
                    card = (dict(t=BUILDINGS[c % 3], suit=s["theme"][1 + c // 3]) if c < RENT else
                            dict(t="Rent" if c == RENT else "Bid", suit="Action"))
                    if mine:
                        card["act"] = "play:%d" % i
                    cards.append(card)
        else:
            if mine:
                status = "Choose property %d of 8" % (len(s["plots"][seat]) + 1)
            for i, c in enumerate(s["market"]):
                card = dict(t=BUILDINGS[c % 3], suit=s["theme"][1 + c // 3])
                if mine:
                    card["act"] = "buy:%d" % i
                cards.append(card)
        hand = dict(type="hand", cards=cards, theme=s["theme"][0], suits=s["theme"][1:])
        if cards and "hands" in s:
            hand.update(bank_value=BANK_VALUE, banking=bool(mine and s.get("banking")), rent=rent(s["plots"][seat]))
        areas = [hand, dict(type="text", t="H • Home     S • Shop     P • Park")]
        rows = []
        for district, label in enumerate(s["theme"][1:]):
            cells = []
            for plots in s["plots"]:
                marks = "".join("HSP"[i] * plots.count(3 * district + i) for i in range(3))
                cells.append(dict(t=marks or "–"))
            rows.append(dict(t=label, cells=cells))
        if "cash" in s:
            rows.append(dict(t="Coins", cells=[dict(t=str(n)) for n in s["cash"]]))
        rows.append(dict(t="Points", bold=True, cells=[dict(t=str(n)) for n in self.scores(s)]))
        areas.append(dict(type="sheet", cols=[dict(t=name, me=i == seat, turn=i == s["turn"]) for i, name in enumerate(names)], rows=rows))
        return dict(status=status, areas=areas, buttons=buttons, seats=list(map(str, self.scores(s))))


tables.register(PropertySets())
