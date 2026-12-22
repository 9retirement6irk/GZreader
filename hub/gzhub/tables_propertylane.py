"""Property Lane: the family game of buying places round a board, charging rent, building houses and hotels, and
trying not to go bankrupt (the owner, 2026-12-21: "Can you also build an uno, monopoly, and monopoly deal. All with
themes and ai theme generators"; the name is GZreader's own, agreed with him). For two to six.

The board, the sums and what happens are the game as everyone knows it. The names of the places, the two decks'
names, every card's wording and the look of it are GZreader's own, and come from a theme
(gzhub/propertylane_themes.py): a theme changes names only.

Forty spaces round the board, from 0 (Start, the corner at the foot on the right) clockwise: the foot of the board
right to left, the left side upwards, the top left to right, the right side downwards. Twenty-two streets in eight
sets, four stations, two works, two taxes, three spaces of each deck, and the corners: Start, jail (10), a rest
(20), go to jail (30).

A turn: roll both dice and move. A place nobody owns can be bought for its price. On someone else's place, rent:
a street's own, doubled when its owner has the whole set and it has no houses, and more with each house; a
station's by how many stations its owner has; one of the works' by the dice. A double gives another roll; a third
double in a turn sends the player to jail. In jail: roll a double, pay the fine, or use a card; after a third turn
there the fine is paid and the roll is moved. On their own turn a player may build on a whole set (evenly, with no
place of the set mortgaged), sell houses back for half, mortgage a place with no houses on its set for half its
price, and pay a mortgage off for a tenth more. Someone who owes more than they have must raise it by selling
houses and mortgaging, or go bankrupt: to another player everything they have goes to that player; to the bank
their places go back to the bank.

Kept simple, on purpose (agents/unfinished.md): a place not bought stays with the bank (no auctions yet); no
trading between players yet; the bank never runs out of houses; a mortgaged place that changes hands stays
mortgaged at no charge.

The game ends as whoever made it chose: when one player is left; when the first player is out (the richest of the
rest wins); or after a number of rounds (the richest wins). What a player is worth: their money, each place at its
price (half when mortgaged), and each house at what it cost.

The state: {n, phase: "setup" | "play", opts: {theme, length}, names: {…} (the theme, copied in when the game
starts), turn, first (who went first: a round ends when the turn comes back to them), round, step: "roll" | "buy" |
"end", again (a double: another roll after this), doubles, dice, pos: [], cash: [], jail: [] (0, or which turn in
jail this is), owner: [40], houses: [40] (5: a hotel), mort: [40], decks: {luck: [the cards' order], fund: […]},
at: {luck, fund} (how many drawn), held: {luck, fund} (who keeps that deck's jail card), debts: [[who owes, whom
(None: the bank), how much], …] (the game waits for the first), card: {deck, id} (the last one drawn), focus (the
space to show), last: [from, to] (the last move), bust: [seats, in the order they went], out, over: {winner}}.

A line of what happened names another player as "{seat}": tables.py writes their name there ("you" for whoever
reads it).
"""
from . import tables, table_themes, propertylane_themes as themes
from .tables import Minor, Refused
from .tables_dotsandboxes import marks_for

SPACES, START_CASH, SALARY, FINE, JAIL, GO_TO_JAIL, JAIL_TURNS = 40, 1500, 200, 50, 10, 30, 3
HOTEL = 5
LENGTHS = ("last", "first", "r15", "r30")
LENGTH_SAID = {"last": "Until one player is left", "first": "Until the first player is out", "r15": "15 rounds", "r30": "30 rounds"}

# The streets, by set: where they are, what each costs, its rents (bare, then with 1 to 4 houses, then a hotel), and
# what a house costs there.
SETS = (
    ((1, 60, (2, 10, 30, 90, 160, 250)), (3, 60, (4, 20, 60, 180, 320, 450)), 50),
    ((6, 100, (6, 30, 90, 270, 400, 550)), (8, 100, (6, 30, 90, 270, 400, 550)), (9, 120, (8, 40, 100, 300, 450, 600)), 50),
    ((11, 140, (10, 50, 150, 450, 625, 750)), (13, 140, (10, 50, 150, 450, 625, 750)), (14, 160, (12, 60, 180, 500, 700, 900)), 100),
    ((16, 180, (14, 70, 200, 550, 750, 950)), (18, 180, (14, 70, 200, 550, 750, 950)), (19, 200, (16, 80, 220, 600, 800, 1000)), 100),
    ((21, 220, (18, 90, 250, 700, 875, 1050)), (23, 220, (18, 90, 250, 700, 875, 1050)), (24, 240, (20, 100, 300, 750, 925, 1100)), 150),
    ((26, 260, (22, 110, 330, 800, 975, 1150)), (27, 260, (22, 110, 330, 800, 975, 1150)), (29, 280, (24, 120, 360, 850, 1025, 1200)), 150),
    ((31, 300, (26, 130, 390, 900, 1100, 1275)), (32, 300, (26, 130, 390, 900, 1100, 1275)), (34, 320, (28, 150, 450, 1000, 1200, 1400)), 200),
    ((37, 350, (35, 175, 500, 1100, 1300, 1500)), (39, 400, (50, 200, 600, 1400, 1700, 2000)), 200),
)
STATIONS, STATION_PRICE, STATION_RENT = (5, 15, 25, 35), 200, (25, 50, 100, 200)
WORKS, WORKS_PRICE, WORKS_TIMES = (12, 28), 150, (4, 10)
TAXES = {4: 200, 38: 100}
LUCK_AT, FUND_AT = (7, 22, 36), (2, 17, 33)


def make_board():
    board = [{"k": "rest"} for _i in range(SPACES)]
    board[0], board[JAIL], board[20], board[GO_TO_JAIL] = {"k": "start"}, {"k": "jail"}, {"k": "rest"}, {"k": "gotojail"}
    for group, streets in enumerate(SETS):
        for at, price, rents in streets[:-1]:
            board[at] = {"k": "street", "g": group, "price": price, "rents": rents, "house": streets[-1]}
    for at in STATIONS:
        board[at] = {"k": "station", "price": STATION_PRICE}
    for at in WORKS:
        board[at] = {"k": "works", "price": WORKS_PRICE}
    for at, sum_ in TAXES.items():
        board[at] = {"k": "tax", "pay": sum_}
    for at in LUCK_AT:
        board[at] = {"k": "luck"}
    for at in FUND_AT:
        board[at] = {"k": "fund"}
    return board


BOARD = make_board()
GROUPS = [[at for at, _price, _rents in streets[:-1]] for streets in SETS]
OWNABLE = [at for at, space in enumerate(BOARD) if "price" in space]

# The cards: (its id, what it does, its first sentence in a theme that has none of its own). What it does:
# ("gain", sum), ("pay", sum), ("start",), ("to", space), ("back", spaces), ("jail",), ("free",) (kept: out of jail),
# ("near", "station" | "works"), ("repairs", a house, a hotel), ("each_pay", sum), ("each_gain", sum).
LUCK = (
    ("L1", ("start",), "Off you go."),
    ("L2", ("to", 24), "You're wanted across town."),
    ("L3", ("to", 11), "A friend is waiting for you."),
    ("L4", ("near", "works"), "There's work to be done."),
    ("L5", ("near", "station"), "You've a journey to make."),
    ("L6", ("near", "station"), "Off on your travels."),
    ("L7", ("gain", 50), "Your stall does well at the market."),
    ("L8", ("free",), "A friend in the right place."),
    ("L9", ("back", 3), "You dropped something on the way."),
    ("L10", ("jail",), "Caught!"),
    ("L11", ("repairs", 25, 100), "Your buildings need looking after."),
    ("L12", ("pay", 15), "A fine for going too fast."),
    ("L13", ("to", 5), "Time for a day out."),
    ("L14", ("to", 39), "You fancy a stroll somewhere grand."),
    ("L15", ("each_pay", 50), "You treat everyone to cake."),
    ("L16", ("gain", 150), "Your savings have grown."),
)
FUND = (
    ("F1", ("start",), "Back to the beginning."),
    ("F2", ("gain", 200), "You find a forgotten savings book."),
    ("F3", ("pay", 50), "The vet's bill has come."),
    ("F4", ("gain", 50), "You sell your old bicycle."),
    ("F5", ("free",), "Somebody owes you a favour."),
    ("F6", ("jail",), "The game is up."),
    ("F7", ("gain", 100), "Your club's savings are shared out."),
    ("F8", ("gain", 20), "You paid too much tax last year."),
    ("F9", ("each_gain", 10), "It's your birthday."),
    ("F10", ("gain", 100), "Your raffle ticket wins."),
    ("F11", ("pay", 100), "The roof needs mending."),
    ("F12", ("pay", 50), "Music lessons to pay for."),
    ("F13", ("gain", 25), "You mend a neighbour's fence."),
    ("F14", ("repairs", 40, 115), "The street is being dug up."),
    ("F15", ("gain", 10), "Second prize in the garden show."),
    ("F16", ("gain", 100), "A great-aunt remembers you."),
)
DECKS = {"luck": LUCK, "fund": FUND}
CARDS = {card[0]: card for deck in DECKS.values() for card in deck}
FREE = {"luck": "L8", "fund": "F5"}


# ---------------------------------------------------------------- what a state says
def gone(state):
    """The seats out of the game: bankrupt, or gave up."""
    return list(state.get("bust") or []) + list(state.get("out") or [])


def playing(state):
    away = gone(state)
    return [seat for seat in range(state["n"]) if seat not in away]


def sum_of(state, amount):
    return "%s%d" % (state["names"]["money"] if "names" in state else "$", amount)


def place(state, at):
    return state["names"]["spaces"][at]


def has_set(state, seat, group):
    return all(state["owner"][at] == seat for at in GROUPS[group])


def rent_of(state, at, dice=0, card=None):
    """What landing on `at` costs someone who isn't its owner. `dice`: the roll that brought them (the works'
    rent); `card`: "station" (a card's: twice the rent), "works" (a card's: ten times the dice)."""
    space, owner = BOARD[at], state["owner"][at]
    if owner is None or state["mort"][at]:
        return 0
    if space["k"] == "street":
        built = state["houses"][at]
        if built:
            return space["rents"][built]
        return space["rents"][0] * (2 if has_set(state, owner, space["g"]) else 1)
    if space["k"] == "station":
        count = sum(1 for other in STATIONS if state["owner"][other] == owner)
        return STATION_RENT[count - 1] * (2 if card == "station" else 1)
    count = sum(1 for other in WORKS if state["owner"][other] == owner)
    return dice * (WORKS_TIMES[1] if card == "works" else WORKS_TIMES[count - 1])


def mortgage_of(at):
    return BOARD[at]["price"] // 2


def redeem_of(at):
    """What paying a mortgage off costs: the mortgage and a tenth more."""
    return mortgage_of(at) + (mortgage_of(at) + 5) // 10


def buildings(state, seat):
    """How many houses and how many hotels `seat` has."""
    built = [state["houses"][at] for at in OWNABLE if state["owner"][at] == seat]
    return sum(count for count in built if count < HOTEL), sum(1 for count in built if count == HOTEL)


def worth(state, seat):
    """What `seat` is worth: their money, each place at its price (half when mortgaged), each house at its cost."""
    if seat in gone(state):
        return 0
    total = state["cash"][seat]
    for at in OWNABLE:
        if state["owner"][at] == seat:
            total += mortgage_of(at) if state["mort"][at] else BOARD[at]["price"]
            total += state["houses"][at] * BOARD[at].get("house", 0)
    return total


def can_raise(state, seat):
    """The most `seat` could have in hand: their money, half of every house, a mortgage on every place not mortgaged."""
    total = state["cash"][seat]
    for at in OWNABLE:
        if state["owner"][at] == seat:
            total += state["houses"][at] * BOARD[at].get("house", 0) // 2
            total += 0 if state["mort"][at] else mortgage_of(at)
    return total


def may(state, seat, what, at):
    """May `seat` do `what` ("build", "sell", "mortgage", "redeem") to the place at `at`, as the board stands? (Whose
    turn it is, and whether they owe anything, is asked elsewhere.)"""
    if not 0 <= at < SPACES or "price" not in BOARD[at] or state["owner"][at] != seat:
        return False
    space, built = BOARD[at], state["houses"][at]
    group = GROUPS[space["g"]] if space["k"] == "street" else [at]
    if what == "mortgage":
        return not state["mort"][at] and not any(state["houses"][other] for other in group)
    if what == "redeem":
        return state["mort"][at] and state["cash"][seat] >= redeem_of(at)
    if space["k"] != "street":
        return False
    others = [state["houses"][other] for other in group]
    if what == "build":
        return (has_set(state, seat, space["g"]) and not any(state["mort"][other] for other in group) and built < HOTEL
                and built == min(others) and state["cash"][seat] >= space["house"])
    if what == "sell":
        return built > 0 and built == max(others)
    return False


# ---------------------------------------------------------------- money
def pay(state, seat, to, amount):
    state["cash"][seat] -= amount
    if to is not None:
        state["cash"][to] += amount


def charge(state, seat, to, amount):
    """`seat` owes `to` (None: the bank) a sum: paid at once when they have it, else kept as a debt the game waits
    for. Returns True when it was paid."""
    if amount <= 0:
        return True
    if state["cash"][seat] >= amount:
        pay(state, seat, to, amount)
        return True
    state["debts"].append([seat, to, amount])
    return False


def settle(state):
    """Pay the debts that can be paid now, the first first. Returns those paid: [seat, to, amount] each."""
    paid = []
    while state["debts"] and state["cash"][state["debts"][0][0]] >= state["debts"][0][2]:
        seat, to, amount = state["debts"].pop(0)
        to = to if to not in gone(state) else None
        pay(state, seat, to, amount)
        paid.append([seat, to, amount])
    return paid


def richest(state):
    """Whoever of those still playing is worth the most: their seat, or None when two are level."""
    seats = playing(state)
    best = max(worth(state, seat) for seat in seats)
    top = [seat for seat in seats if worth(state, seat) == best]
    return top[0] if len(top) == 1 else None


def check_end(state):
    left = playing(state)
    length = state["opts"]["length"]
    if len(left) <= 1:
        state["over"] = {"winner": left[0] if left else None, "why": "last"}
    elif length == "first" and gone(state):
        state["over"] = {"winner": richest(state), "why": "first"}
    elif length.startswith("r") and state["round"] >= int(length[1:]):
        state["over"] = {"winner": richest(state), "why": "rounds"}
    return "over" in state


def next_turn(state):
    """The turn to the next player still in the game. A round ends when it comes to (or passes) whoever went first."""
    away, seat = gone(state), state["turn"]
    for _i in range(state["n"]):
        seat = (seat + 1) % state["n"]
        if seat == state["first"]:
            state["round"] += 1
        if seat not in away:
            break
    state.update(turn=seat, step="roll", again=False, doubles=0)


def leave(state, seat, to):
    """`seat` is out of the game. Their houses are sold back; with `to` a player still in the game, everything they
    have goes to that player; else their places go back to the bank and their jail cards to the decks."""
    for at in OWNABLE:
        if state["owner"][at] == seat and state["houses"][at]:
            state["cash"][seat] += state["houses"][at] * BOARD[at]["house"] // 2
            state["houses"][at] = 0
    if to is not None and to not in gone(state) and to != seat:
        state["cash"][to] += max(0, state["cash"][seat])
    else:
        to = None
    for at in OWNABLE:
        if state["owner"][at] == seat:
            state["owner"][at] = to
            if to is None:
                state["mort"][at] = False
    for deck in DECKS:
        if state["held"][deck] == seat:
            state["held"][deck] = to
    state["cash"][seat] = 0
    state["jail"][seat] = 0
    state["debts"] = [debt for debt in state["debts"] if debt[0] != seat and debt[1] != seat]
    settle(state)


def after_leaving(state, seat):
    """With `seat` gone: is the game over? If it was their turn, it's the next player's."""
    if not check_end(state) and state["turn"] == seat:
        next_turn(state)
        check_end(state)


class PropertyLane(tables.Rules):
    THEME_NAMES = tuple(t["title"] for t in themes.THEMES)
    KIND, TITLE, V = "propertylane", "Property Lane", 1
    MIN, MAX = 2, 6
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    SAID = 30  # (with six at the table a good deal happens between one's turns: the lines are kept to be read as a list)
    WHAT = "Buy places round the board, charge rent, build houses and hotels. Don't go bankrupt."
    ICON = "M3 3h18v18H3zM7 7h10v10H7zM3 7h4M3 11h4M3 15h4M17 7h4M17 11h4M17 15h4M7 3v4M11 3v4M15 3v4M7 17v4M11 17v4M15 17v4"
    RULES = "\n\n".join((
        "Property Lane is for two to six. Everyone starts with 1500 and goes round the board, buying places and charging rent on them. Whoever made the game chooses its "
        "theme (what the places are called) and how it ends, then presses Start. The hub rolls the dice and keeps the money.",
        "YOUR TURN. Press Roll. Pass the first corner and you collect 200. Roll a double and you go again; a third double in one turn sends you to jail. When you've "
        "finished, press End turn.",
        "BUYING. Land on a place nobody owns and you may buy it for its price. If you don't, it stays with the bank.",
        "RENT. Land on someone else's place and you pay them rent. A street's rent doubles when its owner has the whole set, and goes up with each house. A station's "
        "rent goes by how many stations its owner has. One of the works charges 4 times your dice, or 10 times when its owner has both. A mortgaged place charges nothing.",
        "BUILDING. On your own turn, press one of your places to see what you can do with it. With every street of a set, and none of them mortgaged, you can build "
        "houses on it: evenly, one street never more than a house ahead of another. The fifth house is a hotel. A house sells back for half what it cost.",
        "MORTGAGES. A place with no houses on its set can be mortgaged for half its price. Paying the mortgage off costs a tenth more.",
        "CARDS. Land on one of the two decks' spaces and the top card is turned over: money in or out, a move, a trip to jail, or a card to keep that gets you out of it.",
        "JAIL. You go there from the corner opposite, by a card, or by a third double. To get out: roll a double (you move by it, with no second roll), pay 50 before you "
        "roll, or use a card. After a third turn there you pay the 50 and move by your roll. Just visiting costs nothing.",
        "OWING. If you owe more than you have, the game waits while you raise it: press your places to sell houses or mortgage. If you can't, or won't, you go bankrupt. "
        "Owe another player and everything you have goes to them; owe the bank and your places go back to it. Giving up while you owe a player is the same.",
        "THE END. As whoever made the game chose: when one player is left; when the first player is out, the richest of the rest wins; or after a number of rounds, the "
        "richest wins. What you're worth is your money, your places at their prices (half when mortgaged), and your houses at what they cost.",
    ))

    # ---------------------------------------------------------------- the table
    def new(self, n, setup, rng):
        preset = next((t for t in themes.THEMES if t["title"] == setup.get("theme")), themes.THEMES[0])
        return {"n": n, "phase": "setup", "opts": {"theme": preset["id"], "length": LENGTHS[0]}}

    def maker(self, state):
        """Whoever sets the game up: the first seat still at the table."""
        left = [seat for seat in range(state["n"]) if seat not in (state.get("out") or [])]
        return left[0] if left else None

    def turn(self, state):
        if "over" in state:
            return None
        if state["phase"] == "setup":
            return self.maker(state)
        return state["debts"][0][0] if state["debts"] else state["turn"]

    def scores(self, state):
        if state["phase"] == "setup":
            return None
        return [worth(state, seat) for seat in range(state["n"])]

    def result(self, state):
        if "over" not in state:
            return None
        return {"winner": state["over"]["winner"], "scores": self.scores(state)}

    def begin_play(self, state, rng):
        """Start: the theme copied in, the decks shuffled, everyone on the first corner with their money, and the hub
        choosing who goes first."""
        n = state["n"]
        theme = state.get("custom") or themes.by_id(state["opts"]["theme"])
        names = [""] * SPACES
        names[0], names[JAIL], names[20], names[GO_TO_JAIL] = theme["start"], theme["jail"][:1].upper() + theme["jail"][1:], theme["rest"], theme["gotojail"]
        for at, name in zip([at for group in GROUPS for at in group], theme["streets"]):
            names[at] = name
        for at, name in zip(STATIONS, theme["stations"]):
            names[at] = name
        for at, name in zip(WORKS, theme["works"]):
            names[at] = name
        for at, name in zip(sorted(TAXES), theme["taxes"]):
            names[at] = name
        for at in LUCK_AT:
            names[at] = theme["decks"][0]
        for at in FUND_AT:
            names[at] = theme["decks"][1]
        decks = {}
        for deck, cards in DECKS.items():
            order = [card[0] for card in cards]
            rng.shuffle(order)
            decks[deck] = order
        seats = [seat for seat in range(n) if seat not in (state.get("out") or [])]
        first = rng.choice(seats)
        state.update(phase="play", names={"title": theme["title"], "money": theme["money"], "start": theme["start"], "jail": theme["jail"], "spaces": names,
                                          "decks": list(theme["decks"]), "cards": dict(theme.get("cards") or {})},
                     turn=first, first=first, round=0, step="roll", again=False, doubles=0, dice=None, pos=[0] * n,
                     cash=[START_CASH if seat in seats else 0 for seat in range(n)], jail=[0] * n,
                     owner=[None] * SPACES, houses=[0] * SPACES, mort=[False] * SPACES, decks=decks, at={"luck": 0, "fund": 0}, held={"luck": None, "fund": None},
                     debts=[], card=None, focus=None, last=None, bust=[])

    # ---------------------------------------------------------------- moving
    def jailed(self, state, seat, parts):
        state["pos"][seat], state["jail"][seat] = JAIL, 1
        state.update(again=False, doubles=0, focus=JAIL)
        parts.append("went to %s" % state["names"]["jail"])

    def forward(self, state, seat, to, parts):
        """On to space `to`, forwards: past (or onto) the first corner there's the salary."""
        if to <= state["pos"][seat]:
            state["cash"][seat] += SALARY
            parts.append("%s %s (+%s)" % ("reached" if to == 0 else "passed", state["names"]["start"], sum_of(state, SALARY)))
        state["pos"][seat] = to

    def draw(self, state, deck):
        order = state["decks"][deck]
        while True:
            card = order[state["at"][deck] % len(order)]
            state["at"][deck] += 1
            if card != FREE[deck] or state["held"][deck] is None:
                return card

    def card_text(self, state, card_id, mover=None):
        """A card as it reads: its own first sentence (the theme's, when it has one), then what it does."""
        _id, does, first = CARDS[card_id]
        names = state["names"]
        first = names["cards"].get(card_id) or first
        what, start, salary = does[0], names["start"], sum_of(state, SALARY)
        if what == "gain":
            then = "Collect %s." % sum_of(state, does[1])
        elif what == "pay":
            then = "Pay %s." % sum_of(state, does[1])
        elif what == "start":
            then = "Go on to %s and collect %s." % (start, salary)
        elif what == "to":
            then = "Go on to %s. If you pass %s, collect %s." % (place(state, does[1]), start, salary)
        elif what == "back":
            then = "Go back %d spaces." % does[1]
        elif what == "jail":
            then = "Go straight to %s. You don't pass %s." % (names["jail"], start)
        elif what == "free":
            then = "Keep this card: it gets you out of %s once." % names["jail"]
        elif what == "near" and does[1] == "station":
            then = "Go on to the next station. If nobody owns it you may buy it; if someone does, pay them twice its rent."
        elif what == "near":
            then = "Go on to the next of the works. If nobody owns it you may buy it; if someone does, the dice are rolled and you pay them ten times the roll."
        elif what == "repairs":
            then = "Pay %s for each house you have and %s for each hotel." % (sum_of(state, does[1]), sum_of(state, does[2]))
        elif what == "each_pay":
            then = "Pay every other player %s." % sum_of(state, does[1])
        else:
            then = "Collect %s from every other player." % sum_of(state, does[1])
        return "%s %s" % (first, then)

    def take_card(self, state, seat, deck, rng, parts):
        card_id = self.draw(state, deck)
        state["card"] = {"deck": deck, "id": card_id, "seat": seat}
        does = CARDS[card_id][1]
        what = does[0]
        parts.append("drew a %s card" % state["names"]["decks"][0 if deck == "luck" else 1])
        if what == "gain":
            state["cash"][seat] += does[1]
            parts.append("collected %s" % sum_of(state, does[1]))
        elif what == "pay":
            self.owe(state, seat, None, does[1], parts)
        elif what == "start":
            self.forward(state, seat, 0, parts)
            state["focus"] = 0
        elif what == "to":
            self.forward(state, seat, does[1], parts)
            self.land(state, seat, rng, parts)
        elif what == "back":
            state["pos"][seat] = (state["pos"][seat] - does[1]) % SPACES
            self.land(state, seat, rng, parts)
        elif what == "jail":
            self.jailed(state, seat, parts)
        elif what == "free":
            state["held"][deck] = seat
            parts.append("kept it")
        elif what == "near":
            at = state["pos"][seat]
            ahead = [(other - at) % SPACES for other in (STATIONS if does[1] == "station" else WORKS)]
            self.forward(state, seat, (at + min(step for step in ahead if step)) % SPACES, parts)
            self.land(state, seat, rng, parts, card=does[1])
        elif what == "repairs":
            houses, hotels = buildings(state, seat)
            self.owe(state, seat, None, houses * does[1] + hotels * does[2], parts)
        elif what == "each_pay":
            paid = [charge(state, seat, other, does[1]) for other in playing(state) if other != seat]
            parts.append("%s everyone %s" % ("paid" if all(paid) else "couldn't pay", sum_of(state, does[1])))
        elif what == "each_gain":
            paid = [charge(state, other, seat, does[1]) for other in playing(state) if other != seat]
            parts.append(("collected %s from everyone" if all(paid) else "asked everyone for %s") % sum_of(state, does[1]))

    def owe(self, state, seat, to, amount, parts, what=None):
        if amount <= 0:
            return
        whom = "the bank" if to is None else "{%d}" % to
        paid = charge(state, seat, to, amount)
        # (said so that it reads after "You" as well as after a name: "paid", "couldn't pay")
        parts.append("%s %s %s%s" % ("paid" if paid else "couldn't pay", whom, sum_of(state, amount), " " + what if what else ""))

    def land(self, state, seat, rng, parts, card=None):
        """What happens where `seat` has come to. `card`: "station" or "works", when a card sent them there."""
        at = state["pos"][seat]
        space, owner = BOARD[at], state["owner"][at]
        state["focus"] = at
        # (the first corner is only ever come to forwards: "reached Start (+$200)" has said it)
        if space["k"] not in ("luck", "fund", "start"):
            parts.append("landed on %s" % place(state, at))
        if "price" in space:
            if owner is None:
                state["step"] = "buy"
            elif owner != seat and not state["mort"][at]:
                dice = sum(state["dice"] or [0, 0])
                if card == "works":
                    again = [rng.randint(1, 6), rng.randint(1, 6)]
                    dice = sum(again)
                    parts.append("rolled %d and %d for it" % tuple(again))
                self.owe(state, seat, owner, rent_of(state, at, dice, card), parts, "rent")
        elif space["k"] == "tax":
            self.owe(state, seat, None, space["pay"], parts)
        elif space["k"] in ("luck", "fund"):
            self.take_card(state, seat, space["k"], rng, parts)
        elif space["k"] == "gotojail":
            self.jailed(state, seat, parts)

    def moved(self, state, seat, total, rng, parts):
        """`seat` moves `total` on from where they are, and what happens there happens."""
        was = state["pos"][seat]
        if was + total >= SPACES:
            self.forward(state, seat, (was + total) % SPACES, parts)
        else:
            state["pos"][seat] = was + total
        state["step"] = None
        self.land(state, seat, rng, parts)
        state["last"] = [was, state["pos"][seat]]
        if state["step"] != "buy":
            state["step"] = "roll" if state["again"] else "end"

    # ---------------------------------------------------------------- what a player does
    def act(self, state, seat, name, pick, rng):
        if "over" in state:
            raise Refused("over")
        if seat in gone(state):
            raise Refused("out")
        if state["phase"] == "setup":
            if name == "custom":
                if seat != self.maker(state):
                    raise Refused("not_maker")
                theme = themes.district_theme(table_themes.checked(pick))
                if themes.problems(theme):
                    raise Refused("bad_move")
                state["custom"], state["opts"]["theme"] = theme, theme["id"]
                return "chose the theme " + theme["title"]
            return self.set_up(state, seat, name, rng)
        debtor = state["debts"][0][0] if state["debts"] else None
        if name.split(":")[0] in ("build", "sell", "mortgage", "redeem"):
            return self.manage(state, seat, name, debtor)
        if debtor is not None:
            if seat != debtor:
                raise Refused("not_your_turn")
            if name != "bust":
                raise Refused("bad_move")
            _seat, to, amount = state["debts"][0]
            state["bust"].append(seat)
            leave(state, seat, to)
            after_leaving(state, seat)
            return "went bankrupt, owing %s %s" % ("the bank" if to is None else "{%d}" % to, sum_of(state, amount))
        if seat != state["turn"]:
            raise Refused("not_your_turn")
        step, parts = state["step"], []
        if name == "roll" and step == "roll":
            dice = [rng.randint(1, 6), rng.randint(1, 6)]
            double = dice[0] == dice[1]
            state.update(dice=dice, card=None, again=False)
            parts.append("rolled %d and %d" % tuple(dice))
            if state["jail"][seat]:
                if double:
                    state["jail"][seat] = 0
                    parts.append("a double: out of %s" % state["names"]["jail"])
                elif state["jail"][seat] >= JAIL_TURNS:
                    state["jail"][seat] = 0
                    self.owe(state, seat, None, FINE, parts, "to leave %s" % state["names"]["jail"])
                else:
                    state["jail"][seat] += 1
                    state.update(step="end", focus=JAIL)
                    return ", ".join(parts) + " and stayed in %s" % state["names"]["jail"]
            elif double:
                state["doubles"] += 1
                if state["doubles"] >= 3:
                    parts[-1] = "rolled a third double"
                    self.jailed(state, seat, parts)
                    state["step"] = "end"
                    return ", ".join(parts)
                state["again"] = True
            self.moved(state, seat, sum(dice), rng, parts)
            return ", ".join(parts)
        if name == "pay" and step == "roll" and state["jail"][seat] and state["cash"][seat] >= FINE:
            pay(state, seat, None, FINE)
            state["jail"][seat] = 0
            return "paid %s to leave %s" % (sum_of(state, FINE), state["names"]["jail"])
        if name == "card" and step == "roll" and state["jail"][seat] and seat in state["held"].values():
            deck = "luck" if state["held"]["luck"] == seat else "fund"
            state["held"][deck] = None
            state["jail"][seat] = 0
            return "used a card to leave %s" % state["names"]["jail"]
        if name in ("buy", "pass") and step == "buy":
            at = state["pos"][seat]
            if name == "buy":
                if state["cash"][seat] < BOARD[at]["price"]:
                    raise Refused("bad_move")
                pay(state, seat, None, BOARD[at]["price"])
                state["owner"][at] = seat
            state["step"] = "roll" if state["again"] else "end"
            return ("bought %s for %s" % (place(state, at), sum_of(state, BOARD[at]["price"]))) if name == "buy" else "didn't buy %s" % place(state, at)
        if name == "end" and step == "end":
            next_turn(state)
            check_end(state)
            # (no news by itself: the table's note goes on saying what the turn did)
            return Minor("ended the turn")
        raise Refused("bad_move")

    def set_up(self, state, seat, name, rng):
        if seat != self.maker(state):
            raise Refused("not_maker")
        if name == "opt:theme":
            state.pop("custom", None)
            ids = themes.ids()
            now = state["opts"]["theme"]
            state["opts"]["theme"] = ids[(ids.index(now) + 1) % len(ids)] if now in ids else ids[0]
            return "chose the theme %s" % themes.by_id(state["opts"]["theme"])["title"]
        if name == "opt:length":
            now = state["opts"]["length"]
            state["opts"]["length"] = LENGTHS[(LENGTHS.index(now) + 1) % len(LENGTHS)] if now in LENGTHS else LENGTHS[0]
            return "set the game's end: %s" % LENGTH_SAID[state["opts"]["length"]].lower()
        if name == "go":
            self.begin_play(state, rng)
            return "started the game"
        raise Refused("bad_move")

    def manage(self, state, seat, name, debtor):
        """Build, sell, mortgage, pay a mortgage off: on your own turn; someone who owes may only raise money."""
        what, _sep, where = name.partition(":")
        if not where.isascii() or not where.isdigit() or len(where) > 2:
            raise Refused("bad_move")
        at = int(where)
        if debtor is not None:
            if seat != debtor:
                raise Refused("not_your_turn")
            if what not in ("sell", "mortgage"):
                raise Refused("bad_move")
        elif seat != state["turn"]:
            raise Refused("not_your_turn")
        if not may(state, seat, what, at):
            raise Refused("bad_move")
        space = BOARD[at]
        if what == "build":
            pay(state, seat, None, space["house"])
            state["houses"][at] += 1
            said = "built a %s on %s" % ("hotel" if state["houses"][at] == HOTEL else "house", place(state, at))
        elif what == "sell":
            state["cash"][seat] += space["house"] // 2
            state["houses"][at] -= 1
            said = "sold a %s on %s" % ("hotel" if state["houses"][at] == HOTEL - 1 else "house", place(state, at))
        elif what == "mortgage":
            state["cash"][seat] += mortgage_of(at)
            state["mort"][at] = True
            said = "mortgaged %s" % place(state, at)
        else:
            pay(state, seat, None, redeem_of(at))
            state["mort"][at] = False
            said = "paid off the mortgage on %s" % place(state, at)
        state["focus"] = at
        # (money raised for a debt: it's paid as soon as there's enough, and said)
        for _seat, to, amount in settle(state):
            said += ", paid %s %s" % ("the bank" if to is None else "{%d}" % to, sum_of(state, amount))
        return said

    def resign(self, state, seat):
        if seat in gone(state):
            raise Refused("out")
        state.setdefault("out", []).append(seat)
        if state["phase"] == "setup":
            left = [other for other in range(state["n"]) if other not in state["out"]]
            if len(left) <= 1:
                state["over"] = {"winner": left[0] if left else None, "why": "last"}
            return "gave up"
        # (giving up while owing another player is no way round it: what they have goes to that player, as in a
        # bankruptcy; otherwise their places go back to the bank)
        owed = next((debt[1] for debt in state["debts"] if debt[0] == seat and debt[1] is not None and debt[1] not in gone(state)), None)
        leave(state, seat, owed)
        after_leaving(state, seat)
        return "gave up" if owed is None else "gave up, leaving everything to {%d}" % owed

    def glance(self, state, names):
        if state["phase"] == "setup":
            return "Not started yet"
        return " · ".join("%s %s" % (names[seat], sum_of(state, state["cash"][seat])) for seat in playing(state))

    # ---------------------------------------------------------------- what a player sees
    def deed(self, state, at):
        """What a space is, as lines to read."""
        space = BOARD[at]
        kind = space["k"]
        names = state["names"]

        def s(amount):
            return sum_of(state, amount)
        if kind == "street":
            rents = space["rents"]
            return ["Price %s" % s(space["price"]), "Rent %s, or %s with the whole set" % (s(rents[0]), s(rents[0] * 2)),
                    "With 1 house %s, 2 houses %s" % (s(rents[1]), s(rents[2])), "3 houses %s, 4 houses %s" % (s(rents[3]), s(rents[4])),
                    "With a hotel %s" % s(rents[5]), "A house costs %s. Mortgage %s" % (s(space["house"]), s(mortgage_of(at))),
                    "A set with %s" % " and ".join(place(state, other) for other in GROUPS[space["g"]] if other != at)]
        if kind == "station":
            return ["Price %s" % s(space["price"]), "Rent %s with one station, %s with two" % (s(STATION_RENT[0]), s(STATION_RENT[1])),
                    "%s with three, %s with all four" % (s(STATION_RENT[2]), s(STATION_RENT[3])), "Mortgage %s" % s(mortgage_of(at))]
        if kind == "works":
            return ["Price %s" % s(space["price"]), "Rent: %d times the dice" % WORKS_TIMES[0], "With both works: %d times the dice" % WORKS_TIMES[1],
                    "Mortgage %s" % s(mortgage_of(at))]
        if kind == "tax":
            return ["Pay the bank %s." % s(space["pay"])]
        if kind in ("luck", "fund"):
            return ["Turn over the top card and do what it says."]
        if kind == "start":
            return ["Collect %s each time you pass." % s(SALARY)]
        if kind == "jail":
            return ["Just visiting, unless you were sent here."]
        if kind == "gotojail":
            return ["Go straight to %s." % names["jail"]]
        return ["Nothing happens here."]

    def view(self, state, seat, names):
        over = self.result(state) is not None or "gave_up" in state or state.get("done") is True
        if state["phase"] == "setup":
            return self.view_setup(state, seat, names, over)
        away, n = gone(state), state["n"]
        debt = state["debts"][0] if state["debts"] and not over else None
        whose = None if over else (debt[0] if debt else state["turn"])
        mine = seat is not None and seat == whose and seat not in away
        marks = marks_for(names)

        def s(amount):
            return sum_of(state, amount)

        def name_of(other):
            return "you" if other == seat else names[other]
        # the board
        here = {}
        for other in range(n):
            if other not in away:
                here.setdefault(state["pos"][other], []).append(other)
        raising = mine and debt is not None
        spaces = []
        for at in range(SPACES):
            space = BOARD[at]
            one = {"k": space["k"], "t": place(state, at), "lines": self.deed(state, at)}
            if "g" in space:
                one["g"] = space["g"]
            if "pay" in space:
                one["pay"] = space["pay"]
            if "price" in space:
                owner, built = state["owner"][at], state["houses"][at]
                one["p"] = space["price"]
                if space["k"] == "street":
                    one["base_rent"] = s(space["rents"][0])
                elif space["k"] == "station":
                    one["base_rent"] = s(STATION_RENT[0])
                elif space["k"] == "works":
                    one["base_rent"] = "%d × dice" % WORKS_TIMES[0]
                if owner is None:
                    one["st"] = "Nobody owns it."
                else:
                    one["o"] = owner
                    what = ("with a hotel" if built == HOTEL else "with 1 house" if built == 1 else "with %d houses" % built) if built else ""
                    if state["mort"][at]:
                        one["m"], what = True, "mortgaged"
                    one["st"] = "%s%s." % ("Yours" if owner == seat else "%s's" % names[owner], ", " + what if what else "")
                    if built:
                        one["h"] = built
                if mine:
                    acts = []
                    if not raising and may(state, seat, "build", at):
                        acts.append({"id": "build:%d" % at, "label": "Build a %s (%s)" % ("hotel" if built == HOTEL - 1 else "house", s(space["house"]))})
                    if may(state, seat, "sell", at):
                        acts.append({"id": "sell:%d" % at, "label": "Sell a %s (+%s)" % ("hotel" if built == HOTEL else "house", s(space["house"] // 2))})
                    if may(state, seat, "mortgage", at):
                        acts.append({"id": "mortgage:%d" % at, "label": "Mortgage (+%s)" % s(mortgage_of(at))})
                    if not raising and may(state, seat, "redeem", at):
                        acts.append({"id": "redeem:%d" % at, "label": "Pay off the mortgage (%s)" % s(redeem_of(at))})
                    if acts:
                        one["acts"] = acts
            if at in here:
                one["w"] = here[at]
            spaces.append(one)
        players = []
        for other in range(n):
            one = {"cash": state["cash"][other], "at": state["pos"][other]}
            if other in away:
                one["gone"] = "bankrupt" if other in state["bust"] else "gave up"
            elif state["jail"][other]:
                one["jail"] = True
            players.append(one)
        area = {"type": "track", "id": "board", "theme": state["names"]["title"], "spaces": spaces, "players": players, "marks": marks, "mine": seat, "money": state["names"]["money"],
                "turn": whose, "dice": state["dice"], "focus": state["focus"], "last": state["last"]}
        card = state.get("card")
        if card:
            area["card"] = {"t": state["names"]["decks"][0 if card["deck"] == "luck" else 1], "x": self.card_text(state, card["id"])}
        # what to say, and what to press
        buttons, status = [], ""
        if over:
            pass
        elif debt is not None:
            to = "the bank" if debt[1] is None else name_of(debt[1])
            if mine:
                enough = can_raise(state, seat) >= debt[2]
                status = "You owe %s %s and have %s. %s" % (to, s(debt[2]), s(state["cash"][seat]),
                                                           "Press your places to sell houses or mortgage, until you have it." if enough
                                                           else "You can't raise that much.")
                # (it can't be taken back: the button asks first)
                buttons.append({"id": "bust", "label": "Go bankrupt", "main": not enough,
                                "ask": "Go bankrupt? Everything you own goes to %s, and you are out of the game." % to})
            else:
                status = "Waiting for %s, who owes %s %s." % (names[debt[0]], to, s(debt[2]))
        elif not mine:
            status = "%s's turn." % names[state["turn"]]
        elif state["step"] == "roll":
            jail = state["jail"][seat]
            if jail:
                status = "You're in %s (turn %d of %d): roll a double, pay %s, or use a card." % (state["names"]["jail"], jail, JAIL_TURNS, s(FINE))
                buttons.append({"id": "roll", "label": "Roll", "main": True})
                if state["cash"][seat] >= FINE:
                    buttons.append({"id": "pay", "label": "Pay %s" % s(FINE)})
                if seat in state["held"].values():
                    buttons.append({"id": "card", "label": "Use card"})
            else:
                status = "You rolled a double: roll again." if state["doubles"] else "Your turn: roll the dice."
                buttons.append({"id": "roll", "label": "Roll again" if state["doubles"] else "Roll", "main": True})
        elif state["step"] == "buy":
            at = state["pos"][seat]
            price = BOARD[at]["price"]
            if state["cash"][seat] >= price:
                status = "%s is for sale at %s. You have %s." % (place(state, at), s(price), s(state["cash"][seat]))
                buttons.append({"id": "buy", "label": "Buy (%s)" % s(price), "main": True})
            else:
                status = "%s is for sale at %s, and you have %s. Mortgage something to buy it, or leave it." % (place(state, at), s(price), s(state["cash"][seat]))
            buttons.append({"id": "pass", "label": "Don't buy"})
        else:
            status = "Press a place of yours to build or mortgage. Then end your turn."
            buttons.append({"id": "end", "label": "End turn", "main": True})
        seats = []
        for other in range(n):
            seats.append({"t": "bankrupt" if other in state["bust"] else "" if other in away else s(state["cash"][other])})
        length = state["opts"]["length"]
        text = "Round %d%s. %s." % (state["round"] + 1, " of %s" % length[1:] if length.startswith("r") else "", LENGTH_SAID[length] if not length.startswith("r")
                                    else "The richest wins")
        out = {"status": status, "areas": [area, {"type": "text", "t": text}], "buttons": buttons, "seats": seats,
               "over": "Nobody is ahead: a tie."}
        if over and "over" in state and state["over"]["why"] != "last":
            out["scores"] = "Worth: " + ", ".join("%s %s" % (names[other], s(worth(state, other))) for other in playing(state))
        return out

    def view_setup(self, state, seat, names, over):
        maker = self.maker(state)
        opts = state["opts"]
        theme = state.get("custom") or themes.by_id(opts["theme"])
        rows = [{"t": "Theme", "v": theme["title"]}, {"t": "The game ends", "v": LENGTH_SAID[opts["length"]]}]
        buttons, status = [], ""
        if not over:
            if seat is not None and seat == maker:
                rows[0].update(act="opt:theme", press=True)
                rows[1].update(act="opt:length", press=True)
                status = "Yours to set up: press a line to change it. Then press Start."
                buttons.append({"id": "go", "label": "Start", "main": True})
                buttons.append(dict(id="custom", label="AI theme", generate=table_themes.PROMPT))
            else:
                status = "%s sets the game up." % (names[maker] if maker is not None else "Nobody")
        return {"status": status, "areas": [{"type": "form", "id": "setup", "rows": rows},
                                            {"type": "text", "t": "%s: from %s to %s." % (theme["title"], theme["streets"][0], theme["streets"][21])}],
                "buttons": buttons, "seats": [{"t": ""} for _i in range(state["n"])], "over": "The game was never started."}


tables.register(PropertyLane())
