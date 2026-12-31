-- Play Meowdoku on a touch reader or with the 5-way, then finish a saved game.
local script = { start = 14 }
local function add(fn) script[#script+1] = { fn = fn, after = 2 } end
local function shot(name) script[#script+1] = { shot = name } end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function open()
    local set = require("gzreader_gameboard").playing(plugin(), "meowdoku")
    return require("gzreader_puzzlescreen").show(plugin(), "meowdoku", {set=set})
end
local function tap(w, n)
    local pad = w.pad
    w:onPzTap(nil, {pos={x=pad.x + math.floor((n-.5)*pad.w), y=pad.y + math.floor(pad.h/2)}})
end

add(function(E)
    local ui = require("ui/uimanager")
    for i = #ui._window_stack, 1, -1 do
        local w = ui._window_stack[i].widget
        if w.name=="setup guide" or w.name=="QR code screen"
                or (type(w.text)=="string" and w.text:find("^Documents will be rendered in color")) then
            ui:close(w)
        end
    end
    E.board = require("gzreader_gameboardscreen").show(plugin())
    assert(E.board:cardOf("meowdoku"))
end)
shot("puzzles")
add(function(E)
    local board = require("gzreader_gameboard")
    board.start(plugin(), "meowdoku", board.meowdokuSet(1798000001))
    E.board:continue("meowdoku")
    E.w = require("gzreader_puzzlescreen").instance
end)
shot("empty")
local function square(w, i)
    local b = w.board
    w:onPzTap(nil, {pos={x=b.x + ((i-1)%b.n+.5)*b.cell, y=b.y + (math.floor((i-1)/b.n)+.5)*b.cell}})
end
add(function(E)
    local w = E.w
    local m = w.meow
    assert(w.kind=="meowdoku" and w.catImages and m.n==10 and m.lives==3)
    if w.touch then
        square(w,1)
        assert(m.fill:sub(1,1)=="x")
        square(w,1)
        tap(w,2)
        square(w, m.answer:find("%."))
        assert(m.lives==2)
        tap(w,4)
        tap(w,2)
    else
        w:onPzPress()
        assert(m.fill:sub(1,1)=="x")
        w:onPzPress()
        w:onPzMove("s")
        w:onPzMove("n")
        assert(w.cur==1)
    end
    local count = 0
    for i = 1,#m.fill do
        if m.answer:sub(i,i)=="C" and count<4 then
            if w.touch then square(w,i) else w.cur=i; w:onPzNextTab() end
            count = count + 1
        end
    end
    assert(m.lives==3 and m.score==100 and w.info.found==4)
    E.fill=m.fill
end)
shot("grid")
add(function(E) E.w:onPzClose() end)
add(function(E)
    E.w = open()
    assert(E.w.meow.fill==E.fill and E.w.meow.score==100)
end)
shot("resumed")
add(function(E)
    local w = E.w
    if w.touch then tap(w,3) else w:onPzPrevTab() end
    assert(w.meow.hints==1 and w.info.found==5)
    for i = 1,#w.meow.fill do
        if w.meow.answer:sub(i,i)=="C" then w:catMove("cat", i) end
    end
    assert(w.info.done and require("gzreader_gameboard").progress(plugin(),"meowdoku")=="done")
    E.say("ok   Meowdoku, mark, find, save, reopen and solve")
end)
shot("solved")
return script
