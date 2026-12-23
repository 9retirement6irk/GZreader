"""Tripoly. One deck, a blind extra hand and a board that survives the deal."""
from collections import Counter
from itertools import combinations

from . import tables
from .tables_crazyeights import SUITS, face, label

RANKS = "23456789TJQKA"
BOARD = "TJQKA"
SPACES = (*BOARD, "KQ", "8910")
ANTE = len(SPACES) + 1  # Kitty. The center pot takes poker bets.
HANDS = ("High card", "Pair", "Two pair", "Three of a kind", "Straight",
         "Flush", "Full house", "Four of a kind", "Straight flush")


def poker(cards):
    """A comparable five-card score. Group size first, then rank, including all kickers."""
    counts = Counter(RANKS.index(c[0]) for c in cards)
    groups, ranks = zip(*sorted(((v, k) for k, v in counts.items()), reverse=True))
    if len(ranks) == 5:
        flush = len({c[1] for c in cards}) == 1
        wheel = ranks == (12, 3, 2, 1, 0)
        if wheel or ranks[0] - ranks[-1] == 4:
            return (8 if flush else 4, 3 if wheel else ranks[0])
        return (5 if flush else 0, *ranks)
    return ({(4, 1): 7, (3, 2): 6, (3, 1): 3, (2, 2): 2, (2, 1): 1}[groups[:2]], *ranks)


def best(hand):
    return list(max(combinations(hand, 5), key=poker))


def card_face(c):
    return dict(t=face(c), suit=SUITS[c[1]], code=c[1])


def display(cards):
    return " ".join(face(c) + c[1] for c in cards)


def color(card):
    return "red" if card[1] in "HD" else "black"


def players(s):
    """In play order, starting on the dealer's right."""
    return [(s["dealer"] - i) % s["n"] for i in range(1, s["n"] + 1)
            if (s["dealer"] - i) % s["n"] not in s["out"]]


def right(s, seat):
    order = players(s)
    return order[(order.index(seat) + 1) % len(order)]


def deal(s, rng):
    s.update(before=s["chips"][:], carried=s["board"].copy())
    seats = players(s)
    deck = [r + suit for suit in SUITS for r in RANKS]
    rng.shuffle(deck)
    hands = [[] for _ in range(s["n"])]
    extra = []
    piles = [hands[p] for p in seats] + [extra]
    for i, pile in enumerate(piles):
        pile.extend(sorted(deck[i::len(piles)], key=lambda c: (c[1], RANKS.index(c[0]))))
    for p in seats:
        s["chips"][p] -= ANTE
    for space in SPACES:
        s["board"][space] = s["board"].get(space, 0) + len(seats)
    s.update(round=s["round"] + 1, phase="deal", turn=s["dealer"], hands=hands, ghost=extra,
             kitty=len(seats), suit=None, pot=0, last=None, played={}, showdown="", ready=[], folded=[],
             bet=0, paid=[0] * s["n"], five=[[] for _ in hands], summary="")


def auction(s, phase):
    s.update(phase=phase, turn=None, high=None, bid=0, passed=[s["dealer"]] if phase == "extra" else [])


def bidders(s):
    return [p for p in players(s) if p != s["high"] and p not in s["passed"]]


def swap(s, p):
    s["hands"][p], s["ghost"] = s["ghost"], s["hands"][p]


def bid(s, p, move):
    if move == "pass":
        s["passed"].append(p)
        text = "passed"
    else:
        s.update(high=p, bid=s["bid"] + int(move.split(":")[1]))
        text = "bid %d" % s["bid"]
    if bidders(s):
        return text
    winner, price = s["high"], s["bid"]
    if winner is not None:
        s["chips"][winner] -= price
    if s["phase"] == "extra":
        if winner is not None:
            swap(s, winner)
            s["chips"][s["dealer"]] += price
            text += ". The extra hand went to {%d} for %d" % (winner, price)
        else:
            text += ". The extra hand stayed out"
        auction(s, "suit")
    else:
        s["kitty"] += price
        s.update(phase="choose", turn=s["dealer"] if winner is None else winner)
        text += ". Suit choice goes to {%d} for %d" % (s["turn"], price)
    return text


def contenders(s):
    return [p for p in players(s) if p not in s["folded"]]


def showdown(s):
    live = contenders(s)
    scores = {p: poker(s["five"][p]) for p in live}
    top = max(scores.values())
    winners = [p for p in live if scores[p] == top]
    share, odd = divmod(s["pot"], len(winners))
    for i, p in enumerate(winners):
        s["chips"][p] += share + (i < odd)
    if len(live) > 1:
        for p in live:
            tables.said(s, p, "showed %s (%s)" % (display(s["five"][p]), HANDS[scores[p][0]]), Tripoly.SAID)
    result = "%s · %s · %d chips" % (" & ".join("{%d}" % p for p in winners),
                                    HANDS[top[0]] if len(live) > 1 else "Others folded", s["pot"])
    s.update(phase="show", turn=None, pot=0, showdown=result)


def bet(s, p, move):
    s["owing"].remove(p)
    if move == "fold":
        s["folded"].append(p)
        text = "folded"
    else:
        if move.startswith("bet:"):
            text = "raised to" if s["bet"] else "bet"
            s["bet"] += int(move.split(":")[1])
            text += " %d" % s["bet"]
            s["owing"] = [other for other in contenders(s) if other != p]
        else:
            text = "called" if s["paid"][p] < s["bet"] else "checked"
        due = s["bet"] - s["paid"][p]
        s["paid"][p] += due
        s["chips"][p] -= due
        s["pot"] += due
    if len(contenders(s)) == 1 or not s["owing"]:
        showdown(s)
    else:
        while s["turn"] not in s["owing"]:
            s["turn"] = right(s, s["turn"])
    return text


def playable(hand, need):
    if need == "any":
        return hand
    if need not in ("red", "black", "low"):
        return [need] if need in hand else []
    choices = [c for c in hand if need == "low" or color(c) == need]
    low = min((RANKS.index(c[0]) for c in choices), default=-1)
    return [c for c in choices if RANKS.index(c[0]) == low]


def settle(s, p):
    collected = 0
    for other in players(s):
        amount = len(s["hands"][other])
        s["chips"][other] -= amount
        collected += amount
    s["chips"][p] += collected + s["kitty"]
    summary = "{%d} went out · Kitty %d + %d for cards" % (p, s["kitty"], collected)
    s.update(phase="round", turn=None, summary=summary, kitty=0)
    check_chips(s)


def check_chips(s):
    seats = players(s)
    # Keep a chip per card available so nobody needs to borrow or make a side pot.
    if min(s["chips"][i] for i in seats) < ANTE + (52 + len(seats)) // (len(seats) + 1):
        s["phase"] = "end"
        s["summary"] += ". Too few chips to deal again."


def collect(s, p, c):
    """Track played cards, not cards held. A combination can finish in either order."""
    played = s.setdefault("played", {})
    played[c] = p
    rank, suit = c
    spaces = []
    if suit == s["suit"] and rank in BOARD:
        spaces.append(rank)
        if rank in "KQ" and all(played.get(r + suit) == p for r in "KQ"):
            spaces.append("KQ")
    if rank in "89T" and all(played.get(r + suit) == p for r in "89T"):
        spaces.append("8910")
    won = [key for key in spaces if s["board"].get(key)]
    if not won:
        return ""
    amount = sum(s["board"][key] for key in won)
    for key in won:
        s["board"][key] = 0
    s["chips"][p] += amount
    labels = {"T": "10", "KQ": "King–Queen", "8910": "8–9–10"}
    return " and took %d (%s)" % (amount, " + ".join(labels.get(key, key) for key in won))


def play(s, p, move):
    if move == "void":
        text = "said “No %s!”" % s["need"]
        s["turn"] = right(s, p)
        if s["turn"] == s["leader"]:
            s["need"] = "low"
        return text
    c = move.split(":")[1]
    s["hands"][p].remove(c)
    s["last"] = c
    text = "played " + label(c) + collect(s, p, c)
    if not s["hands"][p]:
        settle(s, p)
        return text
    if c[0] != "A":
        nxt = RANKS[RANKS.index(c[0]) + 1] + c[1]
        for other in players(s):
            if nxt in s["hands"][other]:
                s.update(turn=other, need=nxt)
                return text
    s.update(leader=p, need="black" if color(c) == "red" else "red")
    return text


def spare(s, p):
    return s["chips"][p] - len(s["hands"][p])


def buttons(s, p):
    phase = s["phase"]
    if phase == "deal":
        return [("swap", "Take extra"), ("sell", "Offer for bids")]
    if phase in ("extra", "suit"):
        return [("bid:%d" % i, "Bid %d" % (s["bid"] + i)) for i in (1, 5, 10)
                if s["bid"] + i <= spare(s, p)] + [("pass", "Pass")]
    if phase == "choose":
        return [("suit:" + code, name) for code, name in SUITS.items()]
    if phase == "poker":
        if len(s["five"][p]) != 5:
            return [("best", "Best five"), ("fold", "Fold")]
        cost = s["bet"] - s["paid"][p]
        limit = min(spare(s, i) + s["paid"][i] for i in contenders(s))
        bets = [("bet:%d" % i, ("Raise " if s["bet"] else "Bet ") + str(i))
                for i in (1, 5) if s["bet"] + i <= limit]
        return [("call", "Call %d" % cost if cost else "Check")] + bets + [("fold", "Fold")]
    if phase == "show":
        return [("rummy", "Michigan Rummy")]
    if phase == "rummy" and not playable(s["hands"][p], s["need"]):
        return [("void", "No %s!" % s["need"])]
    if phase == "round":
        return [("next", "Deal again"), ("finish", "Finish game")]
    return []


class Tripoly(tables.Rules):
    KIND, TITLE = "tripoly", "Tripoly"
    MAX = 6
    SEAT_CHOICES = (2, 3, 4, 5, 6)
    SAID = 64
    WHAT = "Bid for a suit, win at poker and race to empty your hand."
    ICON = "M3 3h12v17H3z M9 6l3 5-3 5-3-5z M22 16a6 6 0 1 1-12 0 6 6 0 1 1 12 0 M19 16a3 3 0 1 1-6 0 3 3 0 1 1 6 0"
    RULES = ("Most chips wins. Start with 100. Each round put one chip on each of the eight outer spaces. "
             "Unclaimed chips carry over. The dealer swaps blind or offers the extra hand for bids. The buyer pays "
             "the dealer and swaps for good. The unused hand stays out as the Ghost Deck.\n\n"
             "Bid in any order. Passing leaves that auction. The last high bidder for suit pays the Kitty and chooses. "
             "If all pass, the dealer chooses free. Keep one chip per card for the final payout.\n\n"
             "Poker starts on the dealer’s right. Your best five are marked. Tap a marked card and a replacement to change them. "
             "Check, bet, raise, call or fold. Bets must be affordable for everyone still in. Best five wins the pot. "
             "Ties split it, spare chips from the dealer’s right. Only those still in reveal their five.\n\n"
             "Michigan Rummy uses everyone’s full hand. The player on the dealer’s right leads any card. Follow in suit "
             "up to ace. If blocked, the last player leads their lowest opposite color. Say No red or No black to pass "
             "right. If nobody has that color, lead your lowest card. Collect 10 through ace in the chosen suit and King–Queen if you play both in that suit. "
             "The first player to play 8, 9 and 10 in any one suit wins that space. Order doesn’t matter. "
             "First out gets the Kitty and one chip per remaining card. Deal again if everyone agrees and can pay.")

    def new(self, n, setup, rng):
        s = dict(n=n, dealer=0, round=0, chips=[100] * n, board=dict.fromkeys(SPACES, 0), out=[])
        deal(s, rng)
        return s

    def waits(self, s):
        if s["phase"] in ("extra", "suit"):
            return bidders(s)
        if s["phase"] in ("round", "show"):
            return [p for p in players(s) if p not in s["ready"]]
        return super().waits(s)

    def act(self, s, seat, name, pick, rng):
        if seat not in self.waits(s):
            raise tables.Refused("not_your_turn")
        phase = s["phase"]
        hand = s["hands"][seat]
        if phase == "poker" and name.startswith("pick:") and name[5:] in hand:
            c, five = name[5:], s["five"][seat]
            if c in five:
                five.remove(c)
            elif len(five) < 5:
                five.append(c)
            else:
                raise tables.Refused("bad_move")
            return tables.Quiet("picked")
        if phase == "rummy" and name.startswith("play:") and name[5:] in playable(hand, s["need"]):
            return play(s, seat, name)
        if name not in dict(buttons(s, seat)):
            raise tables.Refused("bad_move")
        if phase == "deal":
            if name == "swap":
                swap(s, seat)
                auction(s, "suit")
                return "took the extra hand"
            auction(s, "extra")
            return "offered the extra hand for bids"
        if phase in ("extra", "suit"):
            return bid(s, seat, name)
        if phase == "choose":
            seats = players(s)
            for p in seats:
                s["five"][p] = best(s["hands"][p])
            s.update(suit=name[-1], phase="poker", turn=seats[0], owing=seats)
            return "chose " + SUITS[s["suit"]]
        if phase == "poker":
            if name == "best":
                s["five"][seat] = best(hand)
                return tables.Quiet("picked")
            return bet(s, seat, name)
        if phase == "rummy":
            return play(s, seat, name)
        if name == "finish":
            s["phase"] = "end"
            return "finished the game"
        s["ready"].append(seat)
        if not self.waits(s):
            if phase == "show":
                s.update(phase="rummy", turn=players(s)[0], need="any", ready=[])
                return "started Michigan Rummy"
            s["dealer"] = right(s, s["dealer"])
            deal(s, rng)
        return "is ready for Michigan Rummy" if phase == "show" else "chose another round"

    def resign(self, s, seat):
        text = super().resign(s, seat)
        if "gave_up" in s:
            return text
        # An abandoned hand changes the sequence and the auction. Void this deal,
        # keeping completed deals and previously unclaimed board chips intact.
        if s["phase"] != "round":
            s.update(chips=s["before"], board=s["carried"], phase="round", turn=None, suit=None,
                     kitty=0, pot=0, summary="Deal cancelled. Chips restored.", hands=[[] for _ in range(s["n"])])
        s["ready"] = []
        if s["dealer"] == seat:
            s["dealer"] = players(s)[-1]
        check_chips(s)
        return text

    def scores(self, s):
        return s["chips"]

    def result(self, s):
        if s["phase"] == "end":
            high = max(s["chips"][i] for i in players(s))
            winners = [i for i in players(s) if s["chips"][i] == high]
            return dict(winner=winners[0] if len(winners) == 1 else None, scores=s["chips"])

    def glance(self, s, names):
        return " · ".join("%s %d" % (names[i], s["chips"][i]) for i in players(s))

    def computer(self, s, seat):
        phase, hand = s["phase"], s["hands"][seat]
        moves = dict(buttons(s, seat))

        def value(suit):
            return sum(s["board"][c[0]] for c in hand if c[0] in BOARD and c[1] == suit)

        if phase == "deal":
            return "sell" if sum(c[0] in BOARD for c in hand) >= 6 else "swap"
        if phase in ("extra", "suit"):
            target = 7 - sum(c[0] in BOARD for c in hand) if phase == "extra" else max(map(value, SUITS))
            return "bid:1" if "bid:1" in moves and s["bid"] < target else "pass"
        if phase == "choose":
            return "suit:" + max(SUITS, key=value)
        if phase == "poker":
            strength = poker(s["five"][seat])[0]
            if s["bet"] == 0 and strength >= 4 and "bet:1" in moves:
                return "bet:1"
            return "fold" if s["bet"] > 2 * strength + 1 else "call"
        if phase == "show":
            return "rummy"
        if phase == "rummy":
            options = playable(hand, s["need"])
            if not options:
                return "void"
            return "play:" + min(options, key=lambda c: (c[1] != s["suit"], RANKS.index(c[0])))
        return "next" if seat == 1 else "finish"

    def view(self, s, seat, names):
        phase = s["phase"]
        active = not s.get("done") and seat in self.waits(s)
        mine = seat in players(s)
        def who(p):
            return tables.who(names, p, seat, True)

        turn = who(s["turn"]) if s["turn"] is not None else ""
        extra = ""
        if phase == "deal":
            status = "%s · Take the extra hand or sell it?" % turn
            extra = "Taking it replaces your hand for good."
        elif phase in ("extra", "suit"):
            high = "No bid" if s["high"] is None else "High bid · %s · %d" % (who(s["high"]), s["bid"])
            status = ("Extra hand" if phase == "extra" else "Suit auction") + " · " + high
            extra = "Bid or pass in any order." if active else "Waiting for bids."
        elif phase == "choose":
            status = "%s · Choose a suit" % turn
        elif phase == "poker":
            status = "Poker · %s · Pot %d · Bet %d" % (turn, s["pot"], s["bet"])
            if mine:
                five = s["five"][seat]
                extra = "Folded" if seat in s["folded"] else (
                    HANDS[poker(five)[0]] if len(five) == 5 else "Pick five · %d/5" % len(five))
        elif phase == "show":
            status = "Poker · " + tables.named(s["showdown"], names, seat)
            if not active:
                extra = "Waiting for the others."
        elif phase == "rummy":
            need = s["need"]
            prompt = {"any": "Lead any card", "low": "Lead lowest", "red": "Lowest red", "black": "Lowest black"}
            status = "%s · %s" % (turn, prompt[need] if need in prompt else "Play " + label(need))
            extra = "Michigan Rummy · " + ("Last " + label(s["last"]) if s["last"] else "First lead")
        else:
            status = "Another round?" if active else "Round complete"
            extra = tables.named(s["summary"], names, seat)
        line = "Round %d · Dealer %s · Kitty %d" % (s["round"], who(s["dealer"]), s["kitty"])
        if s["suit"]:
            line += " · " + SUITS[s["suit"]]
        mat = dict(type="hand", id="tripoly", mat=True, suit=s["suit"] or "H", kitty=s["kitty"], pot=s["pot"],
                   pair=s["board"].get("KQ", 0), run=s["board"].get("8910", 0),
                   cards=[dict(t=face(r), chips=s["board"][r]) for r in BOARD])
        areas = [dict(type="text", t=line), mat]
        if extra:
            areas.append(dict(type="text", t=extra))
        if phase == "show" and len(contenders(s)) > 1:
            for i in contenders(s):
                five = s["five"][i]
                areas.append(dict(type="hand", id="tripoly", caption="%s · %s" % (who(i), HANDS[poker(five)[0]]),
                                  cards=[card_face(c) for c in five]))
        if mine and phase not in ("show", "round", "end"):
            cards = []
            for c in s["hands"][seat]:
                card = card_face(c)
                if phase == "poker" and seat not in s["folded"]:
                    card["selected"] = c in s["five"][seat]
                    if active and (card["selected"] or len(s["five"][seat]) < 5):
                        card["act"] = "pick:" + c
                if active and phase == "rummy" and c in playable(s["hands"][seat], s["need"]):
                    card["act"] = "play:" + c
                cards.append(card)
            areas.append(dict(type="hand", id="tripoly", cols=6, cards=cards))
        actions = [dict(id=k, label=v) for k, v in buttons(s, seat)] if active else []
        seats = ["%d chips" % chips + (" · %d cards" % len(s["hands"][i]) if phase == "rummy" else "")
                 for i, chips in enumerate(s["chips"])]
        return dict(status=status, areas=areas, seats=seats, buttons=actions)


tables.register(Tripoly())
