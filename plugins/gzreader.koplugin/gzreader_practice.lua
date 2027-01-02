-- Offline tables share the Hub renderer. Only the position is saved, never the view or a network room.
local P = {}
local groups = {
    fivedice = "boards", fourinarow = "boards", checkers = "boards", dotsandboxes = "boards", mahjongturns = "boards",
    crazyeights = "cards", gofish = "cards", rummy = "cards", lastcard = "cards", propertysets = "cards", propertylane = "cards",
    tripoly = "tripoly",
    bingo = "words", wordguess = "words", hangman = "words", sharedcross = "words", crossrace = "words", sharedhive = "words", wordrace = "words", wordcoop = "words", categoryrush = "words",
}

function P.array(n, fn)
    local out = {}
    for i = 1, n do out[i] = fn(i) end
    return out
end

function P.pick(t) return t[math.random(#t)] end
function P.shuffle(t)
    for i = #t, 2, -1 do local j = math.random(i); t[i], t[j] = t[j], t[i] end
    return t
end

function P.finish(s, a, b)
    s.over = true
    s.scores = { a, b }
    s.result = a == b and "Draw" or (a > b and "You win!" or "Computer wins")
end

function P.view(s, status, rules, areas, buttons)
    local score = s.scores or {}
    return { me = 0, rev = s.rev, title = s.title, state = s.over and "over" or "playing", status = s.over and s.result or s.note or status,
        rules = rules, areas = areas, buttons = s.over and {} or buttons or {}, note = s.over and status or nil,
        seats = { { me = true, name = "You", text = tostring(score[1] or ""), turn = not s.over },
            { name = "Computer", text = tostring(score[2] or "") } } }
end

function P.button(id, label, pick) return { id = id, label = label, pick = pick } end
function P.text(t) return { type = "text", t = t } end

function P.new(kind, mode, title)
    local s = { kind = kind, mode = mode, title = title or kind, scores = { 0, 0 }, rev = 0 }
    P.update(s, "init")
    return s
end

function P.delay(s)
    if s.due and not s.over then return math.max(1, s.due - os.time()) end
end

function P.update(s, action, pick)
    if action == "resign" then s.over, s.result = true, "You gave up" end
    if s.over then action = nil end
    if action then s.rev, s.note = s.rev + 1, nil end
    local rules = require("gzreader_practice_" .. groups[s.kind])
    return rules[s.kind](P, s, action, pick)
end

function P.open(plugin, kind, mode, after)
    local store = plugin.store
    store.practice = store.practice or {}
    local saved = store.practice[kind]
    local function start()
        local s = mode == "resume" and saved or P.new(kind, mode, require("gzreader_gameboardscreen").gameName(kind))
        local themes = require("gzreader_tablethemes")
        if mode ~= "resume" and themes.names[kind] then
            local _, decks = themes.options(plugin, kind)
            s.theme = themes.index(plugin, kind)
            local deck = decks[s.theme]
            if deck then
                -- Snapshot the set so a later check-in cannot change a saved hand.
                s.theme, s.deck_title, s.custom_suits = 1, deck[1], {deck[2],deck[3],deck[4],deck[5]}
            end
            P.update(s, "start")
        end
        store.practice[kind] = s
        return require("gzreader_tablescreen").show(plugin, { room = { kind = kind, practice = s }, on_close = after })
    end
    if saved and not saved.over and mode ~= "resume" then
        return require("ui/uimanager"):show(require("ui/widget/confirmbox"):new{
            text = "Replace your unfinished computer game?", ok_text = "Start again", ok_callback = start })
    end
    return start()
end

return P
