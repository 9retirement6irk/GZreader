-- Open every offline practice table on real KOReader widgets. No device registration.
local s = { start = 14 }
local function add(step) s[#s+1] = step end
local function ui() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end

add({fn=function()
    for i=#ui()._window_stack,1,-1 do
        local w=ui()._window_stack[i].widget
        if w.name=="setup guide" or w.name=="QR code screen" then ui():close(w) end
    end
    plugin().store.practice = {}
end,after=2})
for k in ("sharedhive sharedcross wordrace wordcoop mahjongturns fivedice fourinarow dotsandboxes checkers categoryrush crazyeights gofish rummy lastcard propertysets tripoly propertylane bingo wordguess hangman"):gmatch("%w+") do
    add({fn=function(E)
        E.w = require("gzreader_practice").open(plugin(), k, "versus")
        assert(E.w.room.practice and not E.w.watcher)
        if k=="lastcard" or k=="propertysets" or k=="propertylane" then assert(E.w.room.practice.started) end
        if k=="propertylane" then E.w:act("roll") end
        if k=="fivedice" then E.w:act("roll",{}) end
        if k=="sharedhive" then
            E.w:put(E.w:form(),1,E.w.room.practice.hive.words[1])
            E.w:press(E.w.room.view.buttons[1])
            assert(E.w.room.practice.scores[1]==1)
        end
    end,after=2})
    add({shot="computer-"..k})
    add({fn=function(E)
        assert(#E.w.targets>1, k)
        E.say("ok   offline "..k)
        E.w:onTbClose()
    end,after=1})
end
return s
