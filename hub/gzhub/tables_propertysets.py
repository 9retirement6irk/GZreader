"""Property Sets. Draft buildings from an open market for eight turns each."""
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


class PropertySets(Themed):
    KIND, TITLE = "propertysets", "Property Sets"
    WHAT = "Draft buildings and complete districts"
    ICON = "M2 11L8 5L14 11V21H2Z M14 11V3H22V21H14 M17 8H19 M17 13H19"
    RULES = ("Choose one of four buildings from the market. Each property earns one point. A Home, Shop and Park "
             "in one district make a set worth five extra points. Two different buildings in that district left "
             "over after making sets earn one extra point per pair. Everyone takes eight turns. Highest score wins. "
             "Equal leaders tie.")

    def deal(self, s, rng):
        deck = list(range(12)) * 5
        rng.shuffle(deck)
        s.update(deck=deck, market=[deck.pop() for _ in range(4)], plots=[[] for _ in range(s["n"])])

    def scores(self, s):
        return [score(plots) for plots in s["plots"]] if not s["setting"] else None

    def result(self, s):
        if s["setting"]:
            return None
        active = [i for i in range(s["n"]) if i not in s.get("out", [])]
        if any(len(s["plots"][i]) < 8 for i in active):
            return None
        points = self.scores(s)
        high = max(points[i] for i in active)
        best = [i for i in active if points[i] == high]
        return dict(winner=best[0] if len(best) == 1 else None, scores=points)

    def play(self, s, seat, name, pick, rng):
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
        status = "Choose property %d of 8" % (len(s["plots"][seat]) + 1) if mine else names[s["turn"]] + " to play"
        cards = []
        for i, c in enumerate(s["market"]):
            card = dict(t=BUILDINGS[c % 3], suit=s["theme"][1 + c // 3])
            if mine:
                card["act"] = "buy:%d" % i
            cards.append(card)
        areas = [dict(type="hand", cards=cards), dict(type="text", t="H • Home     S • Shop     P • Park")]
        rows = []
        for district, label in enumerate(s["theme"][1:]):
            cells = []
            for plots in s["plots"]:
                marks = "".join("HSP"[i] * plots.count(3 * district + i) for i in range(3))
                cells.append(dict(t=marks or "–"))
            rows.append(dict(t=label, cells=cells))
        rows.append(dict(t="Points", bold=True, cells=[dict(t=str(n)) for n in self.scores(s)]))
        areas.append(dict(type="sheet", cols=[dict(t=name, me=i == seat, turn=i == s["turn"]) for i, name in enumerate(names)], rows=rows))
        return dict(status=status, areas=areas, buttons=[], seats=list(map(str, self.scores(s))))


tables.register(PropertySets())
