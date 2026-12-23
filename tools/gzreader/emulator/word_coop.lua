-- Open the team tile on a joined board, then use its offline teammate.
local s = { start = 14 }
local function add(t) s[#s + 1] = t end
local function ui() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function press(E, text)
    for _, row in ipairs(E.board.asking.buttons) do
        if row[1].text == text then return row[1].callback() end
    end
    error("Missing " .. text)
end
add({ fn = function(E)
    for i = #ui()._window_stack, 1, -1 do
        local w = ui()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then ui():close(w) end
    end
    local p = plugin()
    require("gzreader_gameboard").applySetup(p, { gz_paper = true, gz_games = true })
    require("gzreader_daily").fetch = function() return nil, "offline" end
    require("gzreader_hubgames").available = function() return false end
    E.board = require("gzreader_gameboardscreen").show(p)
end, after = 3 })
add({ fn = function(E)
    require("gzreader_hubgames").available = function() return true end
    E.board:play("words")
end, after = 2 })
add({ shot = "word-search" })
add({ fn = function(E)
    local choices = {}
    for _, row in ipairs(E.board.asking.buttons) do
        if row[1].group == "new" and row[1].id ~= "alone" then choices[#choices+1] = row[1].text end
    end
    assert(table.concat(choices, "|") == "Co-op Word Search|Word Search Race|Challenge friends…")
    press(E, "Co-op Word Search")
end, after = 2 })
add({ shot = "team-menu" })
add({ fn = function(E)
    press(E, "With the computer")
    E.w = require("gzreader_tablescreen").instance
end, after = 3 })
add({ fn = function(E)
    local w, game = E.w, E.w.room.practice
    assert(game.kind == "wordcoop" and not game.due)
    local word = game.ws.words[1]
    local first = (word.y-1)*9 + word.x-1
    local last = first + (word.dx+word.dy*9)*(#word.word-1)
    if w.touch then
        assert(w.ges_events.TbSwipe)
        local b = w.race.board
        local function pt(i) return { x=b.x+b.cell*(i%9+0.5), y=b.y+b.cell*(math.floor(i/9)+0.5) } end
        w:onTbSwipe(nil, { pos=pt(last), end_pos=pt(first) })
    else
        for _, i in ipairs({first,last}) do
            for _, t in ipairs(w.targets) do if t.key == "letter:" .. i then t.run(); break end end
        end
    end
    assert(game.scores[1] == 1 and game.scores[2] == 1)
    E.say("ok   one team, two finds")
end, after = 3 })
add({ shot = "team" })
return s
