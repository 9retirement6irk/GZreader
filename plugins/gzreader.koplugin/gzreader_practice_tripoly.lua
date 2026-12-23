-- Two-player Tripoly on the Kindle. Only the position goes into the practice save.
local _ = require("gettext")
local T = require("ffi/util").template
local ante = 8 -- Five ranks, King–Queen, 8–9–10 and Kitty. Poker bets fill the pot.
local ranks, suits = "23456789TJQKA", "CDHS"
local names = { C = _("Clubs"), D = _("Diamonds"), H = _("Hearts"), S = _("Spades") }
local players = { _("You"), _("Computer") }
local kinds = { _("High card"), _("Pair"), _("Two pair"), _("Three of a kind"), _("Straight"),
    _("Flush"), _("Full house"), _("Four of a kind"), _("Straight flush") }
local rules = _("Most chips wins. Start with 100. Put one chip on each of the eight outer spaces each round. Unclaimed chips carry over.\n\nThe dealer takes the unseen extra hand or offers it for bids. The buyer pays the dealer and swaps for good. The unused hand stays out as the Ghost Deck. Bid for suit until someone passes. The winner pays the Kitty and chooses. If both pass the dealer chooses free.\n\nThe non-dealer opens poker. Your best five are marked. Tap one and a replacement to change them. Check, bet, raise, call or fold. The best hand wins the pot. Keep a chip per card for the final payout.\n\nMichigan Rummy uses both full hands. The non-dealer leads any card. Follow in suit up to ace. If blocked, the last player leads their lowest opposite color. Say No red or No black to pass. If neither can play, lead your lowest card. Collect 10 through ace in the chosen suit and King–Queen if you play both in that suit. The first player to play 8, 9 and 10 in any one suit wins that space. Order doesn’t matter. First out gets the Kitty and a chip per card left. Deal again or finish.")

local function rank(c) return ranks:find(c:sub(1, 1), 1, true) end
local function suit(c) return c:sub(2) end
local function face(r) return r == 9 and "10" or ranks:sub(r, r) end
local function label(c) return T(_("%1 of %2"), face(rank(c)), names[suit(c)]) end
local function red(c) return suit(c) == "H" or suit(c) == "D" end
local function index(list, v)
    for i, c in ipairs(list) do if c == v then return i end end
end

-- Base 14 digits give equal hands equal scores, with kickers after the groups.
local function poker(cards)
    local counts, flush, order = {}, true, {}
    for i = 1, 5 do
        local r = rank(cards[i])
        if not counts[r] then order[#order + 1] = r end
        counts[r] = (counts[r] or 0) + 1
        if suit(cards[i]) ~= suit(cards[1]) then flush = false end
    end
    table.sort(order, function(a, b) return counts[a] * 14 + a > counts[b] * 14 + b end)
    local first, second = counts[order[1]], counts[order[2]]
    local wheel = #order == 5 and order[1] == 13 and order[2] == 4
    local straight = #order == 5 and (wheel or order[1] - order[5] == 4)
    local kind = straight and flush and 9 or first == 4 and 8 or first == 3 and second == 2 and 7
        or flush and 6 or straight and 5 or first == 3 and 4 or second == 2 and 3 or first == 2 and 2 or 1
    local score = kind
    if wheel then order = { 4, 3, 2, 1, 0 } end
    for i = 1, 5 do score = score * 14 + (order[i] or 0) end
    return score, kind
end

local function best(hand)
    local highest, chosen, five = 0, {}, {}
    local function search(i, start)
        if i > 5 then
            local score = poker(five)
            if score > highest then highest, chosen = score, { unpack(five) } end
            return
        end
        for j = start, #hand - (5 - i) do
            five[i] = hand[j]
            search(i + 1, j + 1)
        end
    end
    search(1, 1)
    return chosen
end

local function deal(P, s)
    s.round, s.phase, s.turn = s.round + 1, "deal", s.dealer
    s.kitty, s.pot, s.bet, s.paid = 2, 0, 0, { 0, 0 }
    s.suit, s.last, s.five, s.summary, s.news = nil, nil, nil, nil, nil
    s.played = {}
    for i = 1, ante - 1 do s.board[i] = (s.board[i] or 0) + 2 end
    local deck = P.shuffle(P.array(52, function(i)
        local r, u = (i - 1) % 13 + 1, math.ceil(i / 13)
        return ranks:sub(r, r) .. suits:sub(u, u)
    end))
    s.hands, s.ghost = { {}, {} }, {}
    local piles = { s.hands[3 - s.dealer], s.hands[s.dealer], s.ghost }
    for i, c in ipairs(deck) do
        local pile = piles[(i - 1) % 3 + 1]
        pile[#pile + 1] = c
    end
    for p = 1, 2 do
        s.scores[p] = s.scores[p] - ante
        table.sort(s.hands[p], function(a, b)
            if suit(a) == suit(b) then return rank(a) < rank(b) end
            return suit(a) < suit(b)
        end)
    end
end

local function swap(s, p) s.hands[p], s.ghost = s.ghost, s.hands[p] end
local function auction(s)
    s.phase, s.bid, s.high, s.turn = "suit", 0, nil, 3 - s.dealer
end
local function spare(s, p) return s.scores[p] - #s.hands[p] end

local function showdown(s, folded)
    local a, b = poker(s.five[1]), poker(s.five[2])
    local winner = folded and 3 - folded or (a > b and 1 or b > a and 2)
    if winner then
        s.scores[winner] = s.scores[winner] + s.pot
    else
        for p = 1, 2 do s.scores[p] = s.scores[p] + s.pot / 2 end
    end
    s.summary = T(_("Poker · %1 · %2 chips"), winner and players[winner] or _("Tie"), s.pot)
    s.folded, s.phase, s.pot, s.turn = folded, "show", 0, 1
end

local function bet(s, p, move, amount)
    if move == "fold" then return showdown(s, p) end
    if move == "bet" then s.bet = s.bet + amount end
    local cost = s.bet - s.paid[p]
    s.scores[p], s.pot, s.paid[p] = s.scores[p] - cost, s.pot + cost, s.bet
    if move == "call" and (cost > 0 or p == s.dealer) then return showdown(s) end
    s.turn = 3 - p
end

local function playable(s, p)
    local hand, need = s.hands[p], s.need
    if need == "any" then return hand end
    if need ~= "red" and need ~= "black" and need ~= "low" then return { need } end
    local low, options = 14, {}
    for _, c in ipairs(hand) do
        if need == "low" or red(c) == (need == "red") then
            if rank(c) < low then low, options = rank(c), {} end
            if rank(c) == low then options[#options + 1] = c end
        end
    end
    return options
end

local function play(P, s, p, c)
    if not c then
        s.news = T(_("%1 · %2"), players[p], s.need == "red" and _("No red!") or _("No black!"))
        s.turn = 3 - p
        if s.turn == s.leader then s.need = "low" end
        return
    end
    table.remove(s.hands[p], index(s.hands[p], c))
    s.last = c
    -- Only cards played by the same seat in the same suit count, in any order.
    s.played = s.played or {}
    s.played[c] = p
    local u, total, won = suit(c), 0, {}
    local function take(i, name)
        if (s.board[i] or 0) > 0 then
            total, s.board[i] = total + s.board[i], 0
            won[#won + 1] = name
        end
    end
    if u == s.suit then
        if rank(c) > 8 then take(rank(c) - 8, label(c)) end
        if s.played["Q" .. u] == p and s.played["K" .. u] == p then take(6, _("King–Queen")) end
    end
    if s.played["8" .. u] == p and s.played["9" .. u] == p and s.played["T" .. u] == p then take(7, _("8–9–10")) end
    if total > 0 then
        s.news = T(_("%1 took %2 chips for %3"), players[p], total, table.concat(won, " + "))
        s.scores[p] = s.scores[p] + total
    end
    if #s.hands[p] == 0 then
        local cards = #s.hands[3 - p]
        s.scores[p] = s.scores[p] + s.kitty + cards
        s.scores[3 - p] = s.scores[3 - p] - cards
        s.summary = T(_("%1 went out · Kitty %2 + %3 for cards"), players[p], s.kitty, cards)
        s.kitty, s.phase, s.turn = 0, "round", 1
        if math.min(unpack(s.scores)) < ante + 18 then
            s.news = _("Too few chips to deal again.")
            P.finish(s, unpack(s.scores))
        end
        return
    end
    local r = rank(c) + 1
    local next_card = ranks:sub(r, r) .. suit(c)
    for i = 1, 2 do
        if index(s.hands[i], next_card) then
            s.need, s.turn = next_card, i
            return
        end
    end
    s.need, s.leader = red(c) and "black" or "red", p
end

local function act(P, s, action)
    local p = s.turn
    local move, arg = action:match("^(%w+):?(.*)$")
    if move == "swap" or move == "sell" then
        if move == "swap" then
            swap(s, p)
            auction(s)
        else
            s.phase, s.turn, s.bid = "extra", 3 - p, 0
        end
    elseif s.phase == "extra" then
        if move == "bid" then
            local price = tonumber(arg)
            s.scores[p], s.scores[s.dealer] = s.scores[p] - price, s.scores[s.dealer] + price
            swap(s, p)
            s.news = T(_("%1 bought the extra hand for %2"), players[p], price)
        else
            s.news = _("The extra hand stayed out.")
        end
        auction(s)
    elseif s.phase == "suit" then
        if move == "bid" then
            s.bid, s.high, s.turn = s.bid + tonumber(arg), p, 3 - p
        elseif s.high or p == s.dealer then
            s.turn, s.phase = s.high or s.dealer, "choose"
            s.kitty = s.kitty + s.bid
            s.scores[s.turn] = s.scores[s.turn] - s.bid
        else
            s.turn = s.dealer
        end
    elseif s.phase == "choose" then
        s.suit, s.phase, s.turn = arg, "poker", 3 - s.dealer
        s.five = { best(s.hands[1]), best(s.hands[2]) }
    elseif move == "pick" then
        local five = s.five[1]
        local i = index(five, arg)
        if i then table.remove(five, i) else five[#five + 1] = arg end
    elseif move == "best" then
        s.five[1] = best(s.hands[1])
    elseif s.phase == "poker" then
        bet(s, p, move, tonumber(arg))
    elseif move == "rummy" then
        s.phase, s.turn, s.need = "rummy", 3 - s.dealer, "any"
    elseif s.phase == "rummy" then
        play(P, s, p, move == "play" and arg or nil)
    elseif move == "next" then
        s.dealer = 3 - s.dealer
        deal(P, s)
    elseif move == "finish" then
        P.finish(s, unpack(s.scores))
    end
end

local function limit(s)
    return math.min(spare(s, 1) + s.paid[1], spare(s, 2) + s.paid[2])
end

local function computer(s)
    local hand = s.hands[2]
    if s.phase == "poker" then
        local _, strength = poker(s.five[2])
        if s.bet == 0 and strength >= 5 and limit(s) > 0 then return "bet:1" end
        return s.bet > 2 * strength - 1 and "fold" or "call"
    elseif s.phase == "rummy" then
        local choices = playable(s, 2)
        local card = choices[1]
        for _, c in ipairs(choices) do
            if suit(c) == s.suit and (suit(card) ~= s.suit or rank(c) < rank(card)) then card = c end
        end
        return card and "play:" .. card or "void"
    end
    local value, count, chosen = { C = 0, D = 0, H = 0, S = 0 }, 0, "C"
    for _, c in ipairs(hand) do
        local u, spot = suit(c), rank(c) - 8
        if spot > 0 then
            count, value[u] = count + 1, value[u] + s.board[spot]
            if value[u] > value[chosen] then chosen = u end
        end
    end
    if s.phase == "choose" then return "suit:" .. chosen end
    if s.phase == "deal" then return count >= 6 and "sell" or "swap" end
    local target = s.phase == "extra" and 7 - count or value[chosen]
    return s.bid < math.min(target, spare(s, 2)) and "bid:1" or "pass"
end

local function cardFace(c)
    return { t = face(rank(c)), suit = names[suit(c)], code = suit(c) }
end

local function describe(five)
    local _, kind = poker(five)
    return kinds[kind]
end

local function view(P, s)
    local phase, actions, areas = s.phase, {}, {}
    local function button(id, text) actions[#actions + 1] = P.button(id, text) end
    local line = T(_("Round %1 · Dealer %2 · Kitty %3"), s.round, players[s.dealer], s.kitty)
    if s.suit then line = line .. " · " .. names[s.suit] end
    areas[1] = P.text(line)
    areas[2] = { type = "hand", id = "tripoly", mat = true, suit = s.suit or "H", kitty = s.kitty, pot = s.pot,
        pair = s.board[6] or 0, run = s.board[7] or 0,
        cards = P.array(5, function(i) return { t = face(i + 8), chips = s.board[i] } end) }
    local status, options, hint
    if phase == "deal" then
        status, hint = _("Take the extra hand or sell it?"), _("Taking it replaces your hand for good.")
        button("swap", _("Take extra"))
        button("sell", _("Offer for bids"))
    elseif phase == "extra" or phase == "suit" then
        status = phase == "extra" and _("Buy the extra hand?") or _("Bid to choose the suit")
        hint = s.bid > 0 and T(_("Computer leads at %1"), s.bid) or _("No bid yet")
        for _i, inc in ipairs({ 1, 5, 10 }) do
            if s.bid + inc <= spare(s, 1) then button("bid:" .. inc, T(_("Bid %1"), s.bid + inc)) end
        end
        button("pass", _("Pass"))
    elseif phase == "choose" then
        status = _("Choose the winning suit")
        for i = 1, 4 do
            local u = suits:sub(i, i)
            button("suit:" .. u, names[u])
        end
    elseif phase == "poker" then
        status = T(_("Poker · Pot %1 · Bet %2"), s.pot, s.bet)
        if #s.five[1] == 5 then
            hint = describe(s.five[1])
            local cost = s.bet - s.paid[1]
            button("call", cost == 0 and _("Check") or T(_("Call %1"), cost))
            for _j, i in ipairs({ 1, 5 }) do
                if s.bet + i <= limit(s) then
                    button("bet:" .. i, T(s.bet > 0 and _("Raise %1") or _("Bet %1"), i))
                end
            end
        else
            hint = T(_("Pick five · %1/5"), #s.five[1])
            button("best", _("Best five"))
        end
        button("fold", _("Fold"))
    elseif phase == "show" then
        status = s.summary
        if s.folded then
            hint = T(_("%1 folded"), players[s.folded])
        else
            for p = 1, 2 do
                areas[#areas + 1] = { type = "hand", id = "tripoly", caption = players[p] .. " · " .. describe(s.five[p]),
                    cards = P.array(5, function(i) return cardFace(s.five[p][i]) end) }
            end
        end
        button("rummy", _("Michigan Rummy"))
    elseif phase == "rummy" then
        options = playable(s, 1)
        local prompts = { any = _("Lead any card"), red = _("Lowest red"), black = _("Lowest black"), low = _("Lead lowest") }
        status = prompts[s.need] or T(_("Play %1"), label(s.need))
        hint = T(_("Michigan Rummy · Computer has %1 cards"), #s.hands[2])
        if s.last then hint = hint .. T(_(" · Last %1"), label(s.last)) end
        if #options == 0 then button("void", s.need == "red" and _("No red!") or _("No black!")) end
    else
        status, hint = _("Another round?"), s.summary
        button("finish", _("Finish game"))
        button("next", _("Deal again"))
    end
    if hint then areas[#areas + 1] = P.text(hint) end
    if phase ~= "round" and phase ~= "show" and not s.over then
        local cards = {}
        for i, c in ipairs(s.hands[1]) do
            local card = cardFace(c)
            if phase == "poker" then
                card.selected = index(s.five[1], c) ~= nil
                if card.selected or #s.five[1] < 5 then card.act = "pick:" .. c end
            elseif options and index(options, c) then card.act = "play:" .. c end
            cards[i] = card
        end
        areas[#areas + 1] = { type = "hand", id = "tripoly", cols = 6, cards = cards }
    end
    local v = P.view(s, status, rules, areas, actions)
    v.note = s.news
    for i = 1, 2 do v.seats[i].text = T(_("%1 chips"), s.scores[i]) end
    return v
end

local function tripoly(P, s, action)
    if action == "init" then
        s.dealer, s.round, s.board, s.scores = 1, 0, {}, { 100, 100 }
        deal(P, s)
    elseif action then
        s.news = nil
        act(P, s, action)
        while not s.over and s.turn == 2 do act(P, s, computer(s)) end
    end
    return view(P, s)
end

return { tripoly = tripoly }
