-- Play the portrait tables with the actual tap targets or five-way.
local s = {start=14}
local function add(fn) s[#s+1]={fn=fn,after=3} end
local function shot(name) s[#s+1]={shot=name} end
local function ui() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function target(w,key)
    for _,t in ipairs(w.targets) do if t.key==key then return t end end
    error("missing action "..key)
end
local function press(w,key)
    local t=target(w,key)
    if w.touch then w:onTbTap(nil,{pos={x=w.dimen.x+t.x+math.floor(t.w/2),y=w.dimen.y+t.y+math.floor(t.h/2)}})
    else w.focus_key=key; w:onTbPress() end
end
local function open(E,kind,seed)
    math.randomseed(seed)
    E.w=require("gzreader_practice").open(plugin(),kind,"versus")
end
local function dismiss(E)
    local stack=ui()._window_stack
    local dialog=stack[#stack].widget
    assert(dialog~=E.w)
    ui():close(dialog)
end

add(function(E)
    for i=#ui()._window_stack,1,-1 do
        local w=ui()._window_stack[i].widget
        if w.name=="setup guide" or w.name=="QR code screen" then ui():close(w) end
    end
    plugin().store.practice={}
    open(E,"propertylane",1)
end)
shot("lane")
add(function(E) press(E.w,"btn:roll") end)
shot("offer")
add(function(E)
    target(E.w,"btn:pass")
    target(E.w,"btn:buy")
    for i=0,39 do target(E.w,"sp:"..i) end
    press(E.w,"deed")
end)
add(dismiss)
add(function(E) press(E.w,"more") end)
add(dismiss)
add(function(E) press(E.w,"btn:buy") end)
add(function(E)
    assert(not E.w.room.practice.offer and E.w.room.practice.round==2)
    E.w:onTbClose()
    open(E,"lastcard",14)
end)
shot("last-card")
add(function(E)
    for _,t in ipairs(E.w.targets) do assert(t.key~="effects") end
    assert(E.w:view().rules:find("Card effects.+1  Skip.+3  Reverse.+5  Give.+7  Play"))
    press(E.w,"rules")
end)
shot("last-card-rules")
add(dismiss)
add(function(E) press(E.w,"act:play:3") end)
shot("last-card-wild")
add(function(E) press(E.w,"btn:suit:3") end)
add(function(E)
    assert(not E.w.room.practice.choose)
    E.w:onTbClose()
    open(E,"propertysets",6)
end)
add(function(E) press(E.w,"act:play:1") end)
shot("property-sets")
add(function(E) press(E.w,"btn:bank") end)
add(function(E)
    assert(E.w.room.practice.banking)
    press(E.w,"act:play:2")
end)
add(function(E)
    assert(E.w.room.practice.round==2)
    E.w:onTbClose()
    E.say("ok   three portrait tables, deed, more, wild suit and banking")
end)
return s
