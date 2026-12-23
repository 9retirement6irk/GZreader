"""Take one matching pair per turn from a shared Mahjong solitaire board."""
from . import tables, tilegames as mj


class MahjongTurns(tables.Rules):
    KIND, TITLE = "mahjongturns", "Mahjong Turns"
    MAX = 6
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    WHAT = "Take one pair, then pass the turn"
    ICON = "M2 3h9v18H2z M13 3h9v18H13z M5 12h3 M16 12h3"
    RULES = ("Take one matching pair per turn. Free tiles have nothing on top and at least one side open. "
             "Any two seasons or any two flowers match. Press the same tile twice to cancel. "
             "If there are no free pairs, the remaining tiles are shuffled automatically. Most pairs wins.")

    def new(self, n, setup, rng):
        game = mj.new_mahjong("towers", lambda count: rng.randint(1, count))
        game.pop("plan", None)
        return dict(n=n, turn=rng.randrange(n), scores=[0] * n, game=game)

    def scores(self, state):
        return state["scores"]

    def result(self, state):
        if mj.left(state["game"]["tiles"]):
            return None
        active = [i for i in range(state["n"]) if i not in state.get("out", [])]
        scores = state["scores"]
        high = max(scores[i] for i in active)
        leaders = [i for i in active if scores[i] == high]
        return dict(winner=leaders[0] if len(leaders) == 1 else None, scores=scores)

    def act(self, state, seat, name, pick, rng):
        if state["turn"] != seat:
            raise tables.Refused("not_your_turn")
        game = state["game"]
        tiles = game["tiles"]
        if name != "pair" or not isinstance(pick, list) or len(pick) != 2 or not all(type(i) is int for i in pick):
            raise tables.Refused("bad_move")
        if sorted(pick) not in mj.pairs_now(tiles):
            raise tables.Refused("bad_move")
        for i in pick:
            tiles[i - 1]["gone"] = True
        state["scores"][seat] += 1
        self.pass_on(state)
        if mj.left(tiles) and not mj.pairs_now(tiles):
            if not mj.mahjong_shuffle(game, lambda count: rng.randint(1, count)):
                # A lone stack can have just one accessible tile. Lay the remaining tiles in rows.
                for i, t in enumerate(t for t in tiles if not t.get("gone")):
                    t.update(x=i % 10, y=i // 10, z=0)
                mj.mahjong_shuffle(game, lambda count: rng.randint(1, count))
            game.pop("plan", None)
            return "took a pair. No pairs were free so the hub shuffled"
        return "took a pair"

    def glance(self, state, names):
        return "%d pairs left" % (mj.left(state["game"]["tiles"]) // 2)

    def view(self, state, seat, names):
        tiles = state["game"]["tiles"]
        occupied, free = mj.occupied(tiles), set(mj.free_tiles(tiles))
        active = not state.get("done") and not self.result(state) and "gave_up" not in state
        mine = active and seat == state["turn"]
        area = dict(type="tiles", cols=max(t["x"] for t in tiles) + 1, rows=max(t["y"] for t in tiles) + 1,
                    tiles=[], act="pair" if mine else None)
        for i, t in enumerate(tiles, 1):
            if t.get("gone"):
                continue
            tile = dict(id=i, x=t["x"], y=t["y"], z=t["z"], free=i in free)
            if (t["x"], t["y"], t["z"] + 1) not in occupied:
                tile.update(s=t["s"], n=t["n"])
            area["tiles"].append(tile)
        status = "Choose a matching pair" if mine else names[state["turn"]] + " to play"
        return dict(status=status, seats=list(map(str, self.scores(state))), buttons=[],
                    areas=[area, dict(type="text", t=self.glance(state, names))])


tables.register(MahjongTurns())
