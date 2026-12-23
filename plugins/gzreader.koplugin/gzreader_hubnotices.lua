--[[--
Notifications from the device hub: Home Assistant's (custom_components/gzreader, through the hub: gzhub/integrations.py).
The hub hands them over in a check-in's answer (`notices`: { {id, title, message, timeout} }); each is shown once, at
once, over whatever is on screen, until it's tapped away (or for `timeout` seconds). The next check-in says which were
shown (`notices_shown`: { id }), which the hub puts in its activity log and on its Home Assistant card.

On a touch screen one that fits on one line is said on the bar across the top (gzreader_noticebar.lua): its title, a
dot, its words, with OK. A longer one is in the middle of the screen, as on a Kindle with keys.
]]

local UIManager = require("ui/uimanager")
local Log = require("gzreader_log")

local HN = {
    TITLE_MAX = 80, MESSAGE_MAX = 500, TIMEOUT_MAX = 3600,
    KEEP_SEEN = 40,  -- ids remembered (none is shown twice)
}

local function store(plugin)
    local st = plugin.store.hub
    if type(st) ~= "table" then return nil end
    st.notices_seen = type(st.notices_seen) == "table" and st.notices_seen or {}
    st.notices_shown = type(st.notices_shown) == "table" and st.notices_shown or {}
    return st
end

local function clean(s, most)
    return (tostring(s):gsub("[%z\1-\8\11-\31\127]", " "):sub(1, most))
end

--- What a notification says: its title, a blank line, its words. nil for one without words.
function HN.text(n)
    if type(n) ~= "table" or type(n.message) ~= "string" then return nil end
    local message = clean(n.message, HN.MESSAGE_MAX)
    if not message:find("%S") then return nil end
    local title = type(n.title) == "string" and clean(n.title, HN.TITLE_MAX) or ""
    return title:find("%S") and (title .. "\n\n" .. message) or message
end

--- A notification on one line, for the bar across the top: its title, a dot, its words (pure). nil for one without words.
function HN.line(n)
    local text = HN.text(n)
    if not text then return nil end
    return (text:gsub("%s*\n+%s*", " \u{00B7} ", 1):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

--- A check-in's answer: show the new ones. Returns how many were shown.
function HN.take(plugin, list)
    local st = store(plugin)
    if not st or type(list) ~= "table" then return 0 end
    local shown = 0
    for _i, n in ipairs(list) do
        local id = type(n) == "table" and tonumber(n.id) or nil
        local seen = false
        for _j, v in ipairs(st.notices_seen) do if v == id then seen = true end end
        if id and not seen then
            st.notices_seen[#st.notices_seen + 1] = id
            while #st.notices_seen > HN.KEEP_SEEN do table.remove(st.notices_seen, 1) end
            local text = HN.text(n)
            if text then
                local timeout = n.timeout
                timeout = type(timeout) == "number" and timeout >= 1 and timeout <= HN.TIMEOUT_MAX and math.floor(timeout) or nil
                local InfoMessage = require("ui/widget/infomessage")
                -- (touch screens: on the bar across the top when it fits on one line; else in the middle, as before)
                UIManager:show(require("gzreader_noticebar").message(InfoMessage, { text = text, timeout = timeout, notice = true, bar = HN.line(n) }))
                st.notices_shown[#st.notices_shown + 1] = id
                shown = shown + 1
                Log.info("hub: a notification shown (" .. #text .. " characters)")
            end
        end
    end
    if shown > 0 then plugin:saveSoon() end
    return shown
end

--- For a check-in: the ones shown since the last (nil: none).
function HN.report(plugin)
    local st = store(plugin)
    if not st or #st.notices_shown == 0 then return nil end
    local out = {}
    for i, id in ipairs(st.notices_shown) do out[i] = id end
    return out
end

--- A check-in got through: those it said were shown are off the list.
function HN.sent(plugin, list)
    local st = store(plugin)
    if not st or type(list) ~= "table" then return end
    local gone = {}
    for _i, id in ipairs(list) do gone[id] = true end
    local left = {}
    for _i, id in ipairs(st.notices_shown) do if not gone[id] then left[#left + 1] = id end end
    st.notices_shown = left
end

return HN
