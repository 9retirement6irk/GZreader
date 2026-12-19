--[[--
A game on the board played from somewhere else than its own place: a
challenge's copy of it (gzreader_challenge.lua: the same deal for everyone
asked) or today's word from the hub (gzreader_dailyword.lua).

The board's own games (Five Letters, Groups of Four, Spelling Hive, Letter
Square, Pattern Tiles, Triangles) each keep one game going, in
store.games.<its key> = { played, wins, game }: their rules read it with
state(plugin) and replace it with deal(plugin), and their screens ask the
rules every time. So while a borrowed game's screen is open, the rules'
state() answers with the borrowed table (`slot`: { played, wins, game },
kept by whoever lends it; opts.label: what the screen's top line says in
place of "Game 3 · won 2", set on the slot while it's lent) and deal() deals nothing (it says why:
opts.deal_text): the screen plays the borrowed game as it plays its own,
and your own game of that kind stays as you left it. A move (play, hint)
is followed by opts.on_move(game, what the move returned, "play" or "hint"). When the screen closes the rules are
theirs again, then opts.on_close().

One at a time: the game's screen covers the whole screen.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")

local Slot = {
    -- the rules' functions that make a move (after each: on_move)
    MOVES = { "play", "hint" },
}

--- The rules module and the screen module of board game `kind`.
function Slot.modules(kind)
    local t = require("gzreader_gameboardscreen").TABLES[kind]
    if not t then return nil end
    return require(t[1]), require(t[2])
end

--- Give the rules back (the borrowed game's screen closed, or never opened).
function Slot.release()
    local a = Slot.active
    if not a then return end
    Slot.active = nil
    for name, fn in pairs(a.was) do a.rules[name] = fn end
end

--- Lend `slot` ({ played, wins, game }) to `rules` until Slot.release(): state() answers with it, deal() deals
--- nothing (on_deal()), and each move is followed by on_move(slot.game). Returns false while another is lent.
function Slot.lend(rules, slot, on_move, on_deal)
    if Slot.active then return false end
    local a = { rules = rules, slot = slot, was = { state = rules.state, deal = rules.deal } }
    rules.state = function() return slot, slot.game end
    rules.deal = function()
        if on_deal then pcall(on_deal) end
        return slot, slot.game
    end
    for _i, name in ipairs(Slot.MOVES) do
        local fn = rules[name]
        if type(fn) == "function" then
            a.was[name] = fn
            rules[name] = function(...)
                local out, why = fn(...)
                if on_move then
                    local ok, err = pcall(on_move, slot.game, out, name)
                    if not ok then Log.warn("game slot: after a move:", tostring(err)) end
                end
                return out, why
            end
        end
    end
    Slot.active = a
    return true
end

--- Play `slot` on board game `kind`'s screen. opts: on_move(game, out), deal_text (said when New game is asked
--- for), on_close(game). Returns the screen, or nil (another borrowed game is open, or the screen didn't open).
function Slot.open(plugin, kind, slot, opts)
    opts = opts or {}
    local rules, screen = Slot.modules(kind)
    if not rules or type(slot) ~= "table" or type(slot.game) ~= "table" then return nil end
    -- (the kind's own game, open under a menu: it would show the borrowed one)
    if screen.instance and not screen.instance.closed then UIManager:close(screen.instance) end
    slot.label = opts.label
    local lent = Slot.lend(rules, slot, opts.on_move, function()
        if opts.deal_text then UIManager:show(require("ui/widget/infomessage"):new{ text = opts.deal_text, timeout = 4 }) end
    end)
    if not lent then
        slot.label = nil
        return nil
    end
    local ok, page = pcall(screen.show, plugin, { on_close = function()
        Slot.release()
        slot.label = nil
        if opts.on_close then pcall(opts.on_close, slot.game) end
    end })
    if not ok or not page then
        Slot.release()
        slot.label = nil
        Log.warn("game slot: the screen didn't open:", kind, ok and "" or tostring(page))
        return nil
    end
    return page
end

return Slot
