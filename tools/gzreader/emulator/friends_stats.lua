-- Friends' reading on the reading stats page (gzreader_friendsscreen.lua, gzreader_friends.lua),
-- against the mock BookOrbit (tests/mock_bookorbit.py on 127.0.0.1:18096): sign in with the
-- API key, open the stats page (Home's stats widget opens it), the You and Friends tabs,
-- the list of friends who share, a detailed friend (periods, the books page), a friend who
-- shares a summary, what you share. Checks in <out>/friends_stats-checks.txt.
--   python3 -I tests/mock_bookorbit.py 18096 &
--   GZ_EMU_MODEL=pw3|k3 GZ_EMU_TREE=<tree>/koreader ./run.sh friends_stats.lua <out>
local s = { start = 16 }
local function add(t) s[#s + 1] = t end
local BO = "http://127.0.0.1:18096"
local KEY = "bok_" .. string.rep("a1B2c3D4e5", 4) .. "f6G7h8I9j"
local checks = {}
local function check(E, ok, msg)
    checks[#checks + 1] = (ok and "ok   " or "FAIL ") .. msg
    E.say(checks[#checks])
end
local function UIM() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function top() local st = UIM()._window_stack; return st[#st] and st[#st].widget end
local function http(method, path, body)
    local ltn12, json = require("ltn12"), require("gzreader_json")
    local out = {}
    local src = body and json.encode(body) or nil
    local h = {}
    if src then h["Content-Type"] = "application/json"; h["Content-Length"] = #src end
    local _, code = require("socket.http").request{ url = BO .. path, method = method, headers = h,
        source = src and ltn12.source.string(src) or nil, sink = ltn12.sink.table(out) }
    local ok, data = pcall(json.decode, table.concat(out))
    return code, ok and data or nil
end
--- Press on an item of the Friends page: a tap at its middle, or (keys) the focus moved to it and Press.
local function press(E, page, match)
    local target
    for _i, it in ipairs(page.items or {}) do if match(it) then target = it end end
    if not target then E.say("nothing to press") return false end
    if page.touch then
        page:onFrTap(nil, { pos = { x = page.dimen.x + target.x + math.floor(target.w / 2), y = page.dimen.y + target.y + math.floor(target.h / 2) } })
    else
        for i, it in ipairs(page.focusable or {}) do if it == target then page.focus = i end end
        page:onFrPress()
    end
    return true
end

add({ fn = function()
    for i = #UIM()._window_stack, 1, -1 do
        local w = UIM()._window_stack[i].widget
        if w.name == "setup guide" or w.name == "QR code screen" then UIM():close(w) end
    end
    http("POST", "/_mock/reset")
end, after = 4 })
add({ fn = function(E)
    local p = plugin()
    local ok, err = p:connect(BO, "will-kindle", "hunter22", "bookorbit")
    local kok = p:setBookOrbitApiKey(KEY)
    E.say("sign-in:", tostring(ok), tostring(err), "key:", tostring(kok))
    require("gzreader_statspage").show(p)
end, after = 6 })
add({ shot = "friends-1-you" })
add({ fn = function(E)
    local page = top()
    check(E, page and page.name == "reading stats page", "Home's stats widget's page: the You tab")
    -- to Friends: a tap on its tab, or Right
    if require("device"):isTouchDevice() then
        local t = page.friendsTab and page.friendsTab()
        check(E, t ~= nil, "two tabs at the top: You and Friends")
        if t then page:onTapClose(nil, { pos = { x = t.x + math.floor(t.w / 2), y = t.y + math.floor(t.h / 2) } }) end
    else
        page:onAnyKeyPressed(nil, { key = "Right" })
    end
end, after = 6 })
add({ shot = "friends-2-list" })
add({ fn = function(E)
    local f = require("gzreader_friendsscreen").instance
    E.f = f
    local names = {}
    for _i, r in ipairs(f and f.list or {}) do names[#names + 1] = r.name end
    local _, st = http("GET", "/_mock/state")
    check(E, f ~= nil and table.concat(names, ",") == "jo,Mira,Sam" and f.private == 1 and #(st.looks or {}) == 0,
        "Friends tab: the friends who share (" .. table.concat(names, ", ") .. "), one keeps theirs private, and nobody was looked at")
    press(E, f, function(it) return it.id == "friend" and it.friend.name == "Mira" end)
end, after = 6 })
add({ shot = "friends-3-mira" })
add({ fn = function(E)
    local f = E.f
    local _, st = http("GET", "/_mock/state")
    check(E, f.view == "friend" and f.summary and f.summary.periodDays == 30 and f.detail ~= nil and #st.looks == 1,
        "Mira opened: her last 30 days and her books, one look recorded by BookOrbit")
    if f.touch then press(E, f, function(it) return it.id == "period" and it.days == 90 end) else f:onFrMove("e") end
end, after = 6 })
add({ shot = "friends-4-mira-90" })
add({ fn = function(E)
    local f = E.f
    local _, st = http("GET", "/_mock/state")
    local view = f.summary and require("gzreader_friends").view(f.summary, f.period)
    check(E, f.period == 90 and f.summary.periodDays == 90 and view and #view.bars == 13 and #st.looks == 1,
        "90 days: the numbers again, a bar a week, the same look")
    press(E, f, function(it) return it.id == "books" end)
end, after = 4 })
add({ shot = "friends-5-mira-books" })
add({ fn = function(E)
    local f = E.f
    check(E, f.page_n == 2, "Books ›: her books page")
    press(E, f, function(it) return it.id == "back" end)
end, after = 4 })
add({ fn = function(E)
    local f = E.f
    check(E, f.view == "list", "‹ Friends: back to the list")
    press(E, f, function(it) return it.id == "friend" and it.friend.name == "Sam" end)
end, after = 6 })
add({ shot = "friends-6-sam" })
add({ fn = function(E)
    local f = E.f
    local hasBooks = false
    for _i, it in ipairs(f.items or {}) do if it.id == "books" then hasBooks = true end end
    check(E, f.view == "friend" and f.summary and f.summary.sharingLevel == "summary" and f.detail == nil and not hasBooks,
        "Sam shares a summary: the numbers, no books page")
    press(E, f, function(it) return it.id == "back" end)
end, after = 4 })
add({ fn = function(E)
    press(E, E.f, function(it) return it.id == "sharing" end)
end, after = 4 })
add({ shot = "friends-7-sharing" })
add({ fn = function(E)
    local f = E.f
    local levels, looked = 0, false
    for _i, it in ipairs(f.items or {}) do if it.id == "level" then levels = levels + 1 end end
    check(E, f.view == "sharing" and levels == 3 and f.mine == "private", "What you share: Private, Summary, Detailed; now Private")
    press(E, f, function(it) return it.id == "level" and it.level.id == "summary" end)
    -- (nothing on the page about who looked)
    for _i, w in ipairs(f.widgets or {}) do if tostring(w.text or ""):lower():find("looked at you", 1, true) then looked = true end end
    E.looked = looked
end, after = 6 })
add({ shot = "friends-8-shared" })
add({ fn = function(E)
    local f = E.f
    local _, st = http("GET", "/_mock/state")
    check(E, f.mine == "summary" and st.my_sharing == "summary" and not E.looked, "Summary chosen: saved to BookOrbit; nothing about who looked")
    f:toYou()
end, after = 6 })
add({ fn = function(E)
    local page = top()
    check(E, page and page.name == "reading stats page" and require("gzreader_friendsscreen").instance == nil, "the You tab again")
    require("ui/uimanager"):close(page)
end, after = 4 })
add({ fn = function(E)
    local Friends = require("gzreader_friends")
    check(E, next(Friends.looks) == nil, "closed: the looks forgotten")
    local f = io.open(E.out .. "/friends_stats-checks.txt", "w")
    f:write(table.concat(checks, "\n") .. "\n")
    f:close()
end, after = 1 })
return s
