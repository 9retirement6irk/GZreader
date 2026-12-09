--[[--
Music Assistant (https://music-assistant.io): send what this Kindle plays to a
speaker of the house.

A Kindle with Bluetooth audio connects to ToothSpin (a Bluetooth receiver for
Music Assistant: https://github.com/eknoes/toothspin), which shows up in Music
Assistant as an input, "<the Kindle's name> (Bluetooth)". While music, an
audiobook or read aloud plays, the quick panel's Output tile lists Music
Assistant's speakers; choosing one asks Music Assistant to play this Kindle's
input there.

- Sign-in: Music Assistant's address and a long-lived token (Music Assistant →
  Settings → your profile → Long-lived access tokens), sent as "Authorization:
  Bearer". Kept in GZreader's secrets like the other tokens, never logged.
- The API: one POST /api { command, args, message_id } per command (the same
  commands as its WebSocket API). Used: players/all, player_queues/play_media,
  players/cmd/stop, players/cmd/set_members. GET /info (no sign-in) says it's
  Music Assistant and which version.
- This Kindle's input: one of Music Assistant's players of type "source"
  (ToothSpin makes one per paired device). Played as
  "sendspin_source://audio_source/<its id>". Which one is this Kindle's is
  kept once chosen (store.musicassistant.input), guessed when there's one, or
  one with "kindle" in its name.

Nothing here draws but MA.choose (the tile's box); requests run in the
background (gzreader_async.lua).
]]

local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local MA = {
    PORT = 8095,
    SOURCE = "sendspin_source://audio_source/",
    SOURCES = "sendspin_source://",
    SPEAKER_TYPES = { player = true, group = true, stereo_pair = true, multi_channel = true },
}
MA.__index = MA

function MA:new(store)
    return setmetatable({ store = store or {} }, self)
end

function MA:isConnected()
    return type(self.store.server) == "string" and type(self.store.token) == "string"
end

--- The client for the plugin's own sign-in.
function MA.client(plugin)
    return MA:new(type(plugin.store.musicassistant) == "table" and plugin.store.musicassistant or {})
end

--- The address typed or pasted: "mass.local" → http://mass.local:8095 (Music
--- Assistant's own port, plain HTTP on the home network); an address with
--- https:// or a port is kept; a page's path dropped. nil when it's no address.
function MA.normalizeServer(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    local scheme = s:match("^(%a+)://")
    if scheme and scheme:lower() ~= "http" and scheme:lower() ~= "https" then return nil end
    if not scheme then s = "http://" .. s end
    local base = s:match("^(%a+://[^/?#]+)")
    if not base then return nil end
    local hostport = base:match("://(.+)$")
    if hostport:find("[%s@]") then return nil end
    if not scheme and not hostport:match(":%d+$") and not hostport:match("^%[.*%]$") then
        base = base .. ":" .. MA.PORT
    end
    return base
end

--- One command. → its result, or nil and why: "not_connected", "unreachable",
--- "unauthorized", "not_found" (no API there), "refused" (with Music
--- Assistant's own words as a third value), "http_<code>".
function MA:command(command, args, opts)
    opts = opts or {}
    if not self:isConnected() then return nil, "not_connected" end
    self.sent = (self.sent or 0) + 1
    -- (no args: the key is left out; an empty Lua table would be sent as a list, which Music Assistant refuses)
    local body = { command = command, message_id = tostring(self.sent) }
    if type(args) == "table" and next(args) ~= nil then body.args = args end
    local code, data = require("gzreader_api").rawRequest("POST", self.store.server .. "/api", {
        headers = { ["Authorization"] = "Bearer " .. self.store.token },
        body = body,
        timeouts = opts.timeouts or { 6, 15 },
    })
    if not code then return nil, "unreachable" end
    if code == 401 or code == 403 then return nil, "unauthorized" end
    if code == 404 or code == 405 then return nil, "not_found" end
    if type(data) == "table" and data.error_code ~= nil then
        return nil, "refused", type(data.details) == "string" and data.details or nil
    end
    if code >= 400 then return nil, "http_" .. code end
    -- (a command with nothing to say answers null: that's done, not failed)
    if data == nil then return true end
    return data
end

--- Is the address a Music Assistant that takes the token? → { version }, or nil and why.
function MA:check()
    local code, info = require("gzreader_api").rawRequest("GET", self.store.server .. "/info", { timeouts = { 6, 12 } })
    if not code then return nil, "unreachable" end
    if type(info) ~= "table" or (info.server_version == nil and info.server_id == nil) then return nil, "not_ma" end
    local players, err = self:command("players/all")
    if not players then return nil, err end
    if type(players) ~= "table" then return nil, "bad_answer" end
    return { version = type(info.server_version) == "string" and info.server_version or nil }
end

---------------------------------------------------------------- what's there (pure)

local function str(v) return type(v) == "string" and v ~= "" and v or nil end

local function list(v)
    local out = {}
    if type(v) == "table" then
        for _i, x in ipairs(v) do if type(x) == "string" then out[#out + 1] = x end end
    end
    return out
end

--- Music Assistant's inputs (its players of type "source": what ToothSpin makes for a paired
--- device), by name: { { id, name, available } }.
function MA.inputs(players)
    local out = {}
    for _i, p in ipairs(type(players) == "table" and players or {}) do
        if type(p) == "table" and p.type == "source" and str(p.player_id) then
            out[#out + 1] = { id = p.player_id, name = str(p.name) or p.player_id, available = p.available ~= false }
        end
    end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

--- The speakers to choose from (players and groups that are there), by name:
--- { { id, name, playing (the input's address it plays, or nil), synced_to, members } }.
function MA.speakers(players)
    local out = {}
    for _i, p in ipairs(type(players) == "table" and players or {}) do
        if type(p) == "table" and MA.SPEAKER_TYPES[p.type] and p.available == true and str(p.player_id) then
            local active = str(p.active_source) or ""
            local busy = p.playback_state ~= nil and p.playback_state ~= "idle"
            out[#out + 1] = { id = p.player_id, name = str(p.name) or p.player_id,
                playing = busy and active:sub(1, #MA.SOURCES) == MA.SOURCES and active or nil,
                synced_to = str(p.synced_to), members = list(p.group_members) }
        end
    end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

function MA.uri(input_id) return MA.SOURCE .. tostring(input_id) end

--- Which input is this Kindle's: the one kept, while it's still there; else the only one;
--- else the only one with "kindle" in its name; else nil (the tile asks).
function MA.guess(inputs, kept)
    for _i, inp in ipairs(inputs or {}) do
        if kept and inp.id == kept then return inp end
    end
    if #(inputs or {}) == 1 then return inputs[1] end
    local found
    for _i, inp in ipairs(inputs or {}) do
        if inp.name:lower():find("kindle", 1, true) then
            if found then return nil end
            found = inp
        end
    end
    return found
end

--- The speakers playing the input now (the ones that lead: a speaker following another plays what its leader does).
function MA.playingOn(speakers, uri)
    local out = {}
    for _i, s in ipairs(speakers or {}) do
        if s.playing == uri and not s.synced_to then out[#out + 1] = s end
    end
    return out
end

--- The commands that make `player_id` the one speaker playing the input (`uri`), or, with no
--- player_id, stop it everywhere: { { command, args } … }. Nothing when that's how it already is.
--- A speaker following another is taken out of its group first; the speakers that played the
--- input are stopped after the new one has started, so the sound doesn't drop out between.
function MA.plan(speakers, uri, player_id)
    local by_id = {}
    for _i, s in ipairs(speakers or {}) do by_id[s.id] = s end
    local leaders = MA.playingOn(speakers, uri)
    local out = {}
    if player_id then
        local target = by_id[player_id]
        if not target then return nil, "gone" end
        local alone = #leaders == 1 and leaders[1].id == player_id
        if not (alone and not target.synced_to) then
            if target.synced_to then
                out[#out + 1] = { "players/cmd/set_members", { target_player = target.synced_to, player_ids_to_remove = { player_id } } }
            end
            if not (target.playing == uri and not target.synced_to) then
                out[#out + 1] = { "player_queues/play_media", { queue_id = player_id, media = uri } }
            end
        end
    end
    for _i, s in ipairs(leaders) do
        if s.id ~= player_id then out[#out + 1] = { "players/cmd/stop", { player_id = s.id } } end
    end
    return out
end

--- What the tile says: "Output", or "Output: Bedroom" while this Kindle's input plays there.
function MA.label(playing_names)
    if type(playing_names) ~= "table" or #playing_names == 0 then return _("Output") end
    if #playing_names == 1 then return T(_("Output: %1"), playing_names[1]) end
    return T(_("Output: %1 speakers"), #playing_names)
end

---------------------------------------------------------------- asking and sending

--- Everything the Output box needs, in one go (a background process): { players }, or nil and why.
function MA:look()
    local players, err, more = self:command("players/all")
    if not players then return nil, err, more end
    if type(players) ~= "table" then return nil, "bad_answer" end
    return { players = players }
end

--- Run a plan, a command at a time; stops at the first that fails. → true, or nil and why.
function MA:run(plan)
    for _i, step in ipairs(plan or {}) do
        local ok, err, more = self:command(step[1], step[2])
        if not ok then return nil, err, more end
    end
    return true
end

local WHY = {
    unreachable = _("Couldn't reach Music Assistant at that address. Is it on this Wi-Fi?"),
    unauthorized = _("Music Assistant didn't accept that token."),
    not_found = _("That doesn't look like Music Assistant (no API there)."),
    not_ma = _("That doesn't look like Music Assistant."),
    not_connected = _("Connect to Music Assistant first."),
    bad_answer = _("Music Assistant's answer wasn't what GZreader expected."),
    gone = _("That speaker isn't there any more."),
}
function MA.why(err, more)
    if err == "refused" then return T(_("Music Assistant said no: %1"), more or _("no reason given")) end
    return WHY[err] or T(_("Music Assistant: %1"), tostring(err))
end

--- Check the address and token and keep them (plugin.store.musicassistant): true, or false and why (to show).
function MA.connect(plugin, server_input, token)
    local server = MA.normalizeServer(server_input)
    token = tostring(token or ""):gsub("%s+", "")
    if not server then return false, _("That address doesn't look right.") end
    if token == "" then return false, _("Paste a long-lived token from Music Assistant (Settings → your profile → Long-lived access tokens).") end
    local Lan = require("gzreader_lan")
    local bare = not tostring(server_input):match("^%s*%a[%w+.-]*://") -- (no scheme typed)
    if bare and not Lan.isPrivate(server) then
        -- an address on the internet: HTTPS only (the token isn't sent over plain HTTP unless http:// is typed)
        server = server:gsub("^http://", "https://"):gsub(":" .. MA.PORT .. "$", "")
    end
    local info, err, more = MA:new({ server = server, token = token }):check()
    Log.info("music assistant: connecting to", server, info and "ok" or ("failed: " .. tostring(err)))
    if not info then return false, MA.why(err, more) end
    local old = type(plugin.store.musicassistant) == "table" and plugin.store.musicassistant or {}
    local same = old.server == server
    plugin.store.musicassistant = { server = server, token = token, version = info.version,
        input = same and old.input or nil, input_name = same and old.input_name or nil }
    plugin:save()
    return true
end

--- Forget the address and token.
function MA.disconnect(plugin)
    plugin.store.musicassistant = nil
    plugin:save()
    Log.info("music assistant: disconnected")
end

---------------------------------------------------------------- the quick panel's tile and its box

--- Is something of GZreader's playing (or paused in its player): music, an audiobook, read aloud, a narration?
function MA.somethingPlays(plugin, ui)
    local function loaded(name) return package.loaded[name] end
    local M = loaded("gzreader_music")
    if type(M) == "table" and M.current then return true end
    local A = loaded("gzreader_audiobook")
    if type(A) == "table" and A.current and A.current.book then return true end
    if plugin and plugin.tts and plugin.tts.active then return true end
    local N = loaded("gzreader_narration")
    if type(N) == "table" and N.current and N.current.playing and (not ui or N.current.ui == ui) then return true end
    return false
end

--- The Output tile: on a Kindle whose sound goes out over Bluetooth, signed in to Music Assistant,
--- with a Bluetooth speaker connected (ToothSpin is one), while something plays. nil otherwise.
function MA.tile(plugin, ui)
    local ok, tile = pcall(function()
        if not MA.client(plugin):isConnected() then return nil end
        local Touch = require("gzreader_touch")
        if not Touch.btAudio() then return nil end
        if require("gzreader_tts").bluetoothAudio() ~= true then return nil end
        if not MA.somethingPlays(plugin, ui) then return nil end
        local st = plugin.store.musicassistant
        return { id = "output", icon = "volume_high", label = MA.label(st.playing_on), on = type(st.playing_on) == "table" and #st.playing_on > 0,
            run = function() MA.choose(plugin) end }
    end)
    return ok and tile or nil
end

local function note(text, timeout)
    local UIManager = require("ui/uimanager")
    local w = require("ui/widget/infomessage"):new{ text = text, timeout = timeout }
    UIManager:show(w)
    return w
end

--- Ask Music Assistant in the background, then done(result, err, more) on the screen's side.
local function background(plugin, what, fn, done)
    local UIManager = require("ui/uimanager")
    require("gzreader_net").run(function()
        local msg = note(what, 0)
        require("gzreader_async").run(nil, function()
            local c = MA.client(plugin)
            local res, err, more = fn(c)
            return res, err, more
        end, function(res, err, more)
            UIManager:close(msg)
            done(res, err, more)
        end, "music assistant")
    end, { reason = "asking Music Assistant" })
end

--- Which of Music Assistant's inputs is this Kindle's: a list to pick from. then(input) once picked.
function MA.pickInput(plugin, inputs, then_do)
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local rows = {}
    for _i, inp in ipairs(inputs) do
        rows[#rows + 1] = { { text = inp.name .. (inp.available and "" or " " .. _("(not connected)")), align = "left", callback = function()
            UIManager:close(dialog)
            local st = plugin.store.musicassistant
            st.input, st.input_name = inp.id, inp.name
            plugin:save()
            if then_do then then_do(inp) end
        end } }
    end
    dialog = ButtonDialog:new{ title = _("Which of Music Assistant's inputs is this Kindle?"), buttons = rows }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

--- The box with the speakers: ✓ on the one this Kindle's input plays on; a tap sends it there,
--- "This Kindle's headphones only" stops it on the speakers.
function MA.showSpeakers(plugin, input, players)
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local speakers = MA.speakers(players)
    local uri = MA.uri(input.id)
    local on = {}
    for _i, s in ipairs(MA.playingOn(speakers, uri)) do on[s.id] = true end
    local dialog
    local function send(player_id, name)
        UIManager:close(dialog)
        local plan, perr = MA.plan(speakers, uri, player_id)
        if not plan then return note(MA.why(perr), 4) end
        if #plan == 0 then return end
        background(plugin, player_id and T(_("Sending the sound to %1…"), name) or _("Stopping it on the speakers…"),
            function(c) return c:run(plan) end,
            function(ok, err, more)
                if not ok then
                    Log.warn("music assistant: output not changed:", tostring(err))
                    return note(MA.why(err, more), 5)
                end
                local st = plugin.store.musicassistant
                st.playing_on = player_id and { name } or nil
                Log.info("music assistant: output", player_id and "set to a speaker" or "off")
                note(player_id and T(_("Playing on %1."), name) or _("Stopped on the speakers."), 2)
            end)
    end
    local rows = {}
    for _i, s in ipairs(speakers) do
        local follows = s.synced_to and not on[s.id]
        rows[#rows + 1] = { { text = (on[s.id] and "\u{2713} " or "") .. s.name .. (follows and " " .. _("(in a group)") or ""), align = "left",
            callback = function() send(s.id, s.name) end } }
    end
    if #speakers == 0 then
        rows[#rows + 1] = { { text = _("Music Assistant has no speakers that are on."), enabled = false } }
    end
    if next(on) then
        rows[#rows + 1] = { { text = _("Stop on the speakers"), align = "left", callback = function() send(nil) end } }
    end
    rows[#rows + 1] = { { text = T(_("This Kindle is: %1"), input.name), align = "left", callback = function()
        UIManager:close(dialog)
        MA.pickInput(plugin, MA.inputs(players), function(inp) MA.showSpeakers(plugin, inp, players) end)
    end } }
    dialog = ButtonDialog:new{ title = _("Play this Kindle's sound on"), buttons = rows }
    local add = rawget(_G, "__ZEN_DIALOG_SHORTCUTS")
    if add then pcall(add, dialog) end
    UIManager:show(dialog)
    return dialog
end

--- The Output tile's box: asks Music Assistant what's there, then shows the speakers (or first asks
--- which input is this Kindle's, or says none is there).
function MA.choose(plugin)
    background(plugin, _("Asking Music Assistant…"), function(c) return c:look() end, function(res, err, more)
        if not res then
            Log.warn("music assistant: couldn't ask for the speakers:", tostring(err))
            return note(MA.why(err, more), 5)
        end
        local st = plugin.store.musicassistant
        local inputs = MA.inputs(res.players)
        if #inputs == 0 then
            return note(_("Music Assistant has no Bluetooth input yet. Connect this Kindle's Bluetooth to ToothSpin first; it then shows in Music Assistant as “… (Bluetooth)”."), 8)
        end
        local input = MA.guess(inputs, st.input)
        if not input then
            return MA.pickInput(plugin, inputs, function(inp) MA.showSpeakers(plugin, inp, res.players) end)
        end
        if st.input ~= input.id then
            st.input, st.input_name = input.id, input.name
            plugin:save()
        end
        -- (what the tile says next time: where it plays now)
        local names = {}
        for _i, s in ipairs(MA.playingOn(MA.speakers(res.players), MA.uri(input.id))) do names[#names + 1] = s.name end
        st.playing_on = #names > 0 and names or nil
        MA.showSpeakers(plugin, input, res.players)
    end)
end

---------------------------------------------------------------- Settings → Accounts and services → Music → Music Assistant

--- Connect by typing: the address and the token.
function MA.typeConnect(plugin, after)
    local UIManager = require("ui/uimanager")
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local st = type(plugin.store.musicassistant) == "table" and plugin.store.musicassistant or {}
    local d
    d = MultiInputDialog:new{
        title = _("Connect to Music Assistant"),
        fields = {
            { description = _("Music Assistant address"), text = st.server or "", hint = "homeassistant.local:8095" },
            { description = _("Long-lived token"), text = "", hint = _("Settings → your profile in Music Assistant"), text_type = "password" },
        },
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(d) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local f = d:getFields()
                UIManager:close(d)
                require("gzreader_net").run(function()
                    local ok, err = MA.connect(plugin, f[1], f[2])
                    note(ok and _("Connected to Music Assistant. While this Kindle plays over Bluetooth, the quick panel has Output.") or err, ok and 5 or nil)
                    if ok and after then after() end
                end, { reason = "connecting to Music Assistant" })
            end },
        } },
    }
    UIManager:show(d)
    d:onShowKeyboard()
    return d
end

function MA.settingsItems(plugin)
    local function st() return type(plugin.store.musicassistant) == "table" and plugin.store.musicassistant or {} end
    local function on() return MA.client(plugin):isConnected() end
    local function close(touchmenu)
        if touchmenu and touchmenu.closeMenu then pcall(touchmenu.closeMenu, touchmenu) end
    end
    return {
        { text_func = function()
              if not on() then return _("Not connected") end
              return T(_("Connected to Music Assistant (%1)"), (tostring(st().server):gsub("^https?://", "")))
          end, enabled = false },
        { text = _("Connect by typing"),
          help_text = _("Music Assistant's address and a long-lived token (in Music Assistant: Settings → your profile → Long-lived access tokens). The token is long: the device hub can send it to this Kindle instead."),
          callback = function(touchmenu) close(touchmenu); MA.typeConnect(plugin) end },
        { text_func = function() return T(_("This Kindle's input: %1"), st().input_name or _("chosen when you first use Output")) end,
          enabled_func = on,
          help_text = _("ToothSpin gives each Bluetooth device that connects to it an input in Music Assistant, named after the device. This is the one the Output tile plays on your speakers."),
          callback = function(touchmenu)
              close(touchmenu)
              background(plugin, _("Asking Music Assistant…"), function(c) return c:look() end, function(res, err, more)
                  if not res then return note(MA.why(err, more), 5) end
                  local inputs = MA.inputs(res.players)
                  if #inputs == 0 then return note(_("Music Assistant has no Bluetooth input yet. Connect this Kindle's Bluetooth to ToothSpin first."), 6) end
                  MA.pickInput(plugin, inputs)
              end)
          end },
        { text = _("About Music Assistant and ToothSpin"), keep_menu_open = true,
          callback = function()
              note(_("With Music Assistant and ToothSpin (a Bluetooth receiver for it) in your house, this Kindle can play on any of Music Assistant's speakers. Connect the Kindle's Bluetooth to ToothSpin as you would to headphones. While music, an audiobook or read aloud plays, the quick panel has an Output tile: choose a speaker, and Music Assistant plays this Kindle's sound there."))
          end },
        { text = _("Disconnect"), enabled_func = on,
          callback = function(touchmenu)
              close(touchmenu)
              MA.disconnect(plugin)
              note(_("Disconnected from Music Assistant."), 3)
          end },
    }
end

return MA
