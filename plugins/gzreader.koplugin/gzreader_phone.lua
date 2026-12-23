--[[--
Set up the Kindle from a browser (a phone's or a computer's): one page,
opened with a QR code or by typing the Kindle's address, for every connection
and for sending books.

- Grimmory: sign in with a password or single sign-on, or disconnect.
- Notes (Memos): address and access token, or disconnect.
- Calendar: a CalDAV account (connect, disconnect, show or hide each of its
  calendars) and calendar links (add, rename, replace the link, show or hide,
  remove).
- House (Home Assistant): address and long-lived token, or disconnect.
- Recipes (Mealie): address and API token, or single sign-on, or disconnect.
- Immich: address and API key, the album, what its pictures are for (the
  sleep screen, the Home wallpaper; gzreader_immich.lua), or disconnect.
- Sleep screen: pictures made in the browser for this screen (its size; grey,
  or in colour for a colour screen) go into the screensavers folder; which
  sleep screen; take off ones.
- Paper and stickers: your own backgrounds for drawings (made in the browser
  to fit a page, kept in settings/gzreader-notepaper/), your own stickers
  (SVG or PNG), and the paper and sticker packs: downloaded, taken off.
- Home wallpaper (on the Sleep screen tab): your own pictures made in the
  browser for this screen, put in resources/wallpapers and used; None; the
  wallpaper packs.
- Wi-Fi (Kindles): the networks saved on the Kindle; add one (a name in
  range or typed, its password) or forget one. Shared with every Kindle of
  the device hub when that's on (gzreader_hubwifi.lua). Names are shown,
  passwords never sent back; neither is logged.
- Send books: files from the browser go into the GZreader folder.
- Diagnostics (while diagnostic logging is on): download the log.

Two ways in, both while the page is on the Kindle's screen:
- the QR code: a secret address (no PIN needed);
- the Kindle's address typed into a browser (http://192.168.1.20, or with
  :8642 where port 80 can't be used): the browser asks for the 6-digit PIN
  shown on the Kindle, then goes to the same secret address. 5 wrong PINs
  turn the PIN off (the QR code still works; opening the page again makes a
  new PIN).

The Kindle Keyboard has no camera: the Kindle shows a QR code with a secret
address served by the Kindle itself (gzreader_pairserver.lua); the phone opens
it. The page works while the code is on the Kindle's screen (Back closes it,
10 minutes without anything happening too). Forms post back to the Kindle and
the phone is sent back to the page (POST, then a redirect), with what happened
at the top. Passwords, tokens and calendar links are never written to the log.

Opened from the setup guide, from each Connect with QR code (Grimmory, Notes,
Calendar) and from the quick panel (Send books).
]]

local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local Log = require("gzreader_log")
local _ = require("gettext")
local T = require("ffi/util").template

local Phone = {
    -- The setup page's forms that sign in to or disconnect a service, each with the part of GZreader the
    -- device hub can look after (gzreader_hub.lua's Hub.AREAS) and the page's section it's in.
    MANAGED_ROUTES = {
        ["/grimmory"] = { "books", "grimmory" }, ["/grimmory/apikey"] = { "books", "grimmory" }, ["/grimmory/disconnect"] = { "books", "grimmory" },
        ["/memos"] = { "notes", "notes" }, ["/memos/disconnect"] = { "notes", "notes" },
        ["/immich"] = { "photos", "immich" }, ["/immich/disconnect"] = { "photos", "immich" },
        ["/house"] = { "house", "house" }, ["/house/disconnect"] = { "house", "house" },
        ["/recipes"] = { "recipes", "recipes" }, ["/recipes/disconnect"] = { "recipes", "recipes" },
        ["/caldav"] = { "calendar", "calendar" }, ["/caldav/disconnect"] = { "calendar", "calendar" },
        ["/ai"] = { "ai", "ai" },
        ["/plex/oauth"] = { "music", "music" }, ["/plex/disconnect"] = { "music", "music" },
        ["/podcasts"] = { "podcasts", "podcasts" }, ["/podcasts/disconnect"] = { "podcasts", "podcasts" },
    },
    TIMEOUT = 10 * 60,  -- seconds without a request
    MAX_FAILED = 10,    -- failed sign-ins (all services) before the page closes
    PIN_TRIES = 5,      -- wrong PINs before the PIN stops working
    MAX_MB = 1024,      -- per book
    MAX_PICTURE_MB = 20, -- per sleep screen picture
    MAX_WALLPAPER_MB = 2, -- per wallpaper of your own (a JPEG made by the page to fit the screen)
    ACCEPT = ".epub,.pdf,.mobi,.azw,.azw3,.prc,.fb2,.fbz,.cbz,.cbr,.cbt,.djvu,.txt,.rtf,.html,.htm,.doc,.docx,.odt,.md,.chm,.zip",
    session = nil,
}

local function toast(text)
    pcall(function() -- (modal: above the QR code screen, which is modal too)
        UIManager:show(require("ui/widget/notification"):new{ text = text, timeout = 3, modal = true })
    end)
end

local function host(url) return tostring(url or ""):gsub("^https?://", ""):gsub("/.*$", "") end

--- GZreader's single sign-on hand-off page (docs/oauth2-callback.html, on the
--- repository's GitHub Pages): one redirect address for every Kindle.
Phone.SSO_RELAY = "https://9retirement6irk.github.io/GZreader/oauth2-callback"

--- Where the identity provider sends the phone after signing in, and
--- whether it's a hand-off page (true) or the Kindle itself (false).
--- Settings → Accounts and services → Books → Single sign-on redirect: "relay"
--- (GZreader's page, the default), "kindle" (this Kindle's own address), or the address
--- of the same page hosted elsewhere (https://…/oauth2-callback).
function Phone.ssoRedirect(plugin, origin)
    local v = G_reader_settings:readSetting("gzreader_sso_redirect")
    if v == "kindle" then return origin .. "/oauth2-callback", false end
    if type(v) == "string" and v:match("^https://[^/]+/.*oauth2%-callback$") then return v, true end
    return Phone.SSO_RELAY, true
end

--- scheme://host[:port] of an address (what Grimmory compares the Origin with).
function Phone.originOf(u) return tostring(u):match("^(https?://[^/?#]+)") end

-- The Notes and Calendar tabs' modules (their connect, disconnect, links…),
-- loaded when an action needs them; the page itself is drawn from the stored
-- settings only.
local function Notes() return require("gzreader_notes") end
local function Calendar() return require("gzreader_calendar") end

--- A calendar link's display name and id (as gzreader_calendar.lua has them).
local function feedName(f)
    if f.name and f.name ~= "" then return f.name end
    if f.own_name and f.own_name ~= "" then return f.own_name end
    return host(f.url) ~= "" and host(f.url) or _("Calendar link")
end
local function feedId(f)
    if not f.id then f.id = require("gzreader_pairserver").randomToken(4) end
    return f.id
end

--- What the page shows now.
local function state(S, flash)
    local plugin = S.plugin
    flash = flash or {}
    local sec = flash.section
    local st = { base = S.base, flash = flash.text and { ok = flash.ok, text = flash.text } or nil }
    -- Grimmory
    local store = plugin.store
    local g = { connected = plugin.api and plugin.api:isPaired() or false, username = store.username, backend = plugin:backend(),
        bookorbit_note = require("gzreader_bookorbit").note(),
        bookorbit_api_key = plugin.api.hasApiKey ~= nil and plugin.api:hasApiKey() or false,
        bookorbit_key_needs = require("gzreader_bookorbit").KEY_NEEDS,
        -- (a BookOrbit setting that works against the Kindle, said in words)
        bookorbit_advice = plugin.api.settingsAdvice ~= nil and plugin.api:settingsAdvice() and plugin:describeError("bookorbit_" .. plugin.api:settingsAdvice()) or nil,
        host = host(store.server) }
    g.redirect_uri, g.sso_relay = Phone.ssoRedirect(plugin, S.origin)
    g.form = sec == "grimmory" and flash.form
        -- (copied from another GZreader: its address and account, to sign in with)
        or (not g.connected and type(S.opts.grimmory_form) == "table" and S.opts.grimmory_form)
        or { server = store.server, username = store.username }
    -- (opened for the other book server, from the setup guide: that one picked, its
    -- form empty: the saved address and name are this server's)
    local hint = type(S.opts.grimmory_form) == "table" and S.opts.grimmory_form.backend
    if hint and hint ~= g.backend and not (sec == "grimmory" and flash.form) then
        g.form = { backend = hint }
        g.other = true
    end
    if sec == "grimmory" then g.error, g.key_error = flash.error, flash.key_error end
    -- single sign-on: asked from Grimmory when the form is in view (not
    -- connected, or a sign-in just tried); otherwise what was learnt before
    if not g.connected or sec == "grimmory" then
        g.sso = S.ssoInfo(g.form.server)
    else
        local known = store.grimmory_sso
        if type(known) == "table" and known.server == g.form.server then g.sso = known.info end
    end
    st.grimmory = g
    -- Memos
    local ms = store.memos or {}
    st.memos = { connected = ms.server ~= nil and ms.token ~= nil, user = ms.user, host = host(ms.server),
        form = sec == "notes" and flash.form or { server = ms.server }, error = sec == "notes" and flash.error or nil }
    st.memos.redirect_uri, st.memos.sso_relay = g.redirect_uri, g.sso_relay
    -- calendars
    local cs = store.caldav or {}
    local cals = {}
    for _i, c in ipairs(cs.calendars or {}) do cals[#cals + 1] = { href = c.href, name = c.name, shown = c.enabled ~= false } end
    st.caldav = { connected = cs.server ~= nil and cs.username ~= nil and cs.password ~= nil, username = cs.username,
        host = host(cs.server),
        calendars = cals, form = sec == "caldav" and flash.form or { server = cs.server, username = cs.username },
        error = sec == "caldav" and flash.error or nil }
    local links = {}
    for _i, f in ipairs(store.calendar_feeds or {}) do
        links[#links + 1] = { id = feedId(f), name = feedName(f), custom_name = f.name,
            own_name = f.own_name, host = host(f.url), shown = f.enabled ~= false }
    end
    st.links = { list = links, error = sec == "links" and flash.error or nil, results = flash.links_html }
    do
        local Holidays = require("gzreader_holidays")
        local hc = Holidays.conf(plugin)
        local countries = {}
        for _i, c in ipairs(Holidays.COUNTRIES) do countries[#countries + 1] = { id = c.id, name = c.name } end
        st.holidays = { enabled = hc.enabled, country = hc.country, countries = countries }
    end
    -- music (Plex): Kindles with audio
    if require("gzreader_touch").player() then
        local ps = store.plex or {}
        local servers = {}
        for _i, sv in ipairs(ps.servers or {}) do
            servers[#servers + 1] = { id = sv.id, name = sv.name, current = sv.id == (ps.server or {}).id }
        end
        st.plex = { connected = ps.token ~= nil and ps.server ~= nil, username = ps.username, server = (ps.server or {}).name,
            servers = servers, error = sec == "music" and flash.error or nil }
        -- Music Assistant's speakers, on Kindles whose sound goes out over Bluetooth (gzreader_musicassistant.lua):
        -- a part of the House tab. The token is never sent back to the page.
        if require("gzreader_touch").btAudio() then
            local mas = type(store.musicassistant) == "table" and store.musicassistant or {}
            st.speakers = { connected = mas.server ~= nil and mas.token ~= nil, host = host(mas.server), input = mas.input_name,
                form = sec == "speakers" and flash.form or { server = mas.server }, error = sec == "speakers" and flash.error or nil }
        end
    end
    -- Immich: the album's pictures for the sleep screen and the wallpaper
    local im = store.immich or {}
    local Immich = require("gzreader_immich")
    local okw, W = pcall(require, "common/gz_immich_wallpaper")
    local SleepMode = require("gzsleepmode")
    st.immich = { connected = Immich:new(im):isConnected(), user = im.user, host = host(im.server),
        albums = im.albums or {}, album = im.album, count = Immich.count(plugin), counts = Immich.COUNTS,
        pictures = #Immich.have(), at = im.at, refresh_error = im.error,
        sleep = SleepMode.current(G_reader_settings), wallpaper = okw and W.isOn() or false,
        form = sec == "immich" and flash.form or { server = im.server }, error = sec == "immich" and flash.error or nil }
    st.immich.redirect_uri, st.immich.sso_relay = g.redirect_uri, g.sso_relay
    -- the sleep screen's pictures (the screensavers folder)
    local Usb = require("gzreader_usbsync")
    st.sleep = { mode = SleepMode.current(G_reader_settings), names = Usb.screensavers(), screen = Usb.screenSize(),
        colour = require("gzreader_colour").enabled() or nil, -- (pictures made in colour for a colour screen)
        immich = im.album ~= nil, max_mb = Phone.MAX_PICTURE_MB, received = S.pictures,
        error = sec == "sleep" and flash.error or nil }
    -- paper and stickers: your own backgrounds and stickers, and the packs downloaded
    st.drawing = Phone.drawingState(plugin, S, sec == "drawing" and flash.error or nil)
    -- access (Cloudflare)
    local Access = require("gzreader_access")
    local ac = store.access or {}
    local extra = {}
    for h in tostring(ac.hosts or ""):gmatch("[^%s,;]+") do extra[h:lower()] = true end
    local auto = {}
    for _i, h in ipairs(Access.hosts(plugin)) do if not extra[h] then auto[#auto + 1] = h end end
    st.access = { enabled = ac.enabled == true, key = ac.key, hosts = ac.hosts, auto = auto, cf_id = ac.cf_id,
        cf_secret_set = ac.cf_secret ~= nil, rule = ac.key and Access.ruleExpression(plugin) or nil,
        error = sec == "access" and flash.error or nil }
    -- the AI connection (gzreader_ai.lua): whether each key is set, never the key.
    -- Not on the Kindles without Wi-Fi.
    local AI = require("gzreader_ai")
    if not require("gzreader_usbsync").noWifi() then
        local ai = AI.settings(plugin)
        local provider = AI.provider(plugin)
        st.ai = { provider = provider, name = provider and AI.name(provider) or nil, chosen = provider or "claude", uses = AI.uses(plugin),
            claude_set = (ai.claude.key or "") ~= "", claude_model = ai.claude.model, claude_default = AI.CLAUDE_MODEL,
            openai_set = (ai.openai.key or "") ~= "", openai_url = ai.openai.url, openai_model = ai.openai.model,
            openai_default = AI.OPENAI_URL, error = sec == "ai" and flash.error or nil }
    end
    -- handwriting to text (the drawing screen's Write and To text): touch Kindles
    if require("gzreader_touch").on() then
        local Hw = require("gzreader_handwriting")
        local provider = AI.provider(plugin)
        st.handwriting = { engine = Hw.engine(plugin), chosen = Hw.settings(plugin).engine, ai_name = provider and AI.name(provider) or nil,
            error = sec == "handwriting" and flash.error or nil }
    end
    -- Home Assistant (the House tab): not on the Kindles without Wi-Fi
    if not require("gzreader_usbsync").noWifi() then
        local hs = store.homeassistant or {}
        st.house = { connected = hs.server ~= nil and hs.token ~= nil, name = hs.name, host = host(hs.server),
            form = sec == "house" and flash.form or { server = hs.server }, error = sec == "house" and flash.error or nil }
    end
    -- Mealie (the Recipes tab): not on the Kindles without Wi-Fi
    if not require("gzreader_usbsync").noWifi() then
        local ml = store.mealie or {}
        local redirect_uri, relay = Phone.ssoRedirect(plugin, S.origin)
        st.recipes = { connected = ml.server ~= nil and ml.token ~= nil, name = ml.name or ml.username, host = host(ml.server),
            sso = ml.sso == true, redirect_uri = redirect_uri, sso_relay = relay,
            form = sec == "recipes" and flash.form or { server = ml.server }, error = sec == "recipes" and flash.error or nil }
    end
    -- PinePods (the Podcasts tab): on Kindles with Wi-Fi that can play sound. The key is never sent back to the page.
    if not require("gzreader_usbsync").noWifi() and require("gzreader_touch").player() then
        local pp = type(store.pinepods) == "table" and store.pinepods or {}
        st.podcasts = { connected = pp.server ~= nil and pp.key ~= nil, host = host(pp.server),
            form = sec == "podcasts" and flash.form or { server = pp.server }, error = sec == "podcasts" and flash.error or nil }
    end
    -- the device hub (gzreader_hub.lua): not on the Kindles without Wi-Fi
    if not require("gzreader_usbsync").noWifi() then
        local Hub = require("gzreader_hub")
        local hb = type(store.hub) == "table" and store.hub or {}
        -- (sections whose sign-in the hub looks after: their forms are greyed, with a line saying so)
        local managed, sections = Hub.managed(plugin), {}
        for route, to in pairs(Phone.MANAGED_ROUTES) do
            if managed[to[1]] then sections[#sections + 1] = { section = to[2], route = route } end
        end
        table.sort(sections, function(a, b) return a.route < b.route end)
        st.managed = sections
        st.devicehub = { connected = Hub.connected(plugin), name = Hub.connected(plugin) and Hub.name(plugin) or nil,
            host = host(hb.server), owner = hb.owner,
            form = sec == "devicehub" and flash.form or { server = hb.server }, error = sec == "devicehub" and flash.error or nil }
    end
    -- Wi-Fi (Kindles): the networks saved here; never a password
    st.wifi = Phone.wifiState(plugin, sec == "wifi" and flash.error or nil)
    -- the daily paper (gzreader_daily.lua): not on the Kindles without Wi-Fi
    st.paper = require("gzreader_daily").pageState(plugin)
    if st.paper and sec == "paper" then st.paper.error = flash.error end
    st.start = S.opts.section or "grimmory"
    -- diagnostics: the log, while diagnostic logging is on
    if store.logging_disabled ~= true then st.diagnostics = { level = store.log_level } end
    -- books
    local dir = plugin:libraryDir()
    local free = Phone.freeBytes(dir)
    st.books = { folder = dir:match("[^/]+$"), received = S.received, accept = Phone.ACCEPT, max_mb = Phone.MAX_MB,
        free_mb = free and math.floor(free / 1048576) or nil }
    return st
end

local function resultsHtml(results)
    local function esc(x) return (tostring(x or ""):gsub("[&<>\"']", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;" })) end
    local rows = {}
    for _i, r in ipairs(results or {}) do
        if r.ok then
            rows[#rows + 1] = '<p class="ok">✓ ' .. esc(r.label) .. (r.note and (" (" .. esc(r.note) .. ")")
                or (r.count and (" (" .. esc(r.count) .. " events this month)") or "")) .. "</p>"
        else
            rows[#rows + 1] = '<p class="err">✗ ' .. esc(r.label) .. ": " .. esc(r.err) .. "</p>"
        end
    end
    return table.concat(rows)
end

--- A file name for a book from the phone: safe on the Kindle's drive, not
--- taken yet in `dir`. nil if it isn't a book the Kindle can open.
function Phone.bookName(dir, name)
    name = tostring(name or ""):gsub("[%c]", ""):gsub("^.*[/\\]", ""):gsub("^%.+", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" or not name:find("%.%w+$") then return nil end
    local ext_l = name:match("(%.[^.]+)$"):lower()
    if not ("," .. Phone.ACCEPT .. ","):find("," .. ext_l .. ",", 1, true) then return nil end
    -- safe on the Kindle's FAT drive: no \ / : * ? " < > |, no trailing dots or spaces
    local stem, ext = name:match("^(.*)(%.[^.]+)$")
    stem = stem:gsub('[\\/:%*%?"<>|]', "_"):gsub("[%.%s]+$", "")
    if #stem > 180 then stem = stem:sub(1, 180):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") end
    if stem == "" then stem = "Book" end
    ext = ext:lower()
    local candidate, n = stem .. ext, 1
    while lfs.attributes(dir .. "/" .. candidate, "mode") do
        n = n + 1
        candidate = stem .. " (" .. n .. ")" .. ext
    end
    return candidate
end

--- Free space on the drive holding `dir` (bytes), or nil.
function Phone.freeBytes(dir)
    local ok, du = pcall(util.diskUsage, dir)
    return ok and type(du) == "table" and du.available or nil
end

--- The typed PIN is the PIN (every digit compared, whatever the first wrong one).
function Phone.samePin(typed, pin)
    typed, pin = tostring(typed or ""), tostring(pin or "")
    if #pin == 0 or #typed ~= #pin then return false end
    local diff = 0
    for i = 1, #pin do
        if typed:byte(i) ~= pin:byte(i) then diff = diff + 1 end
    end
    return diff == 0
end

--- Also listen on port 80 (the address is then just the IP), where it can
--- be used; false: only the page's own port.
Phone.PORT80 = 80

local function mb(bytes) return string.format("%.1f MB", (bytes or 0) / 1048576) end

--- A sleep screen picture's name in the screensavers folder (`name` from
--- the browser: letters, digits, spaces, - and _, then .png or .jpg; one
--- already there gets " (2)"), or nil when it isn't a picture.
function Phone.pictureName(dir, name)
    if type(name) ~= "string" then return nil end
    name = name:match("[^/\\]+$") or ""
    local stem, ext = name:match("^(.-)%.(%w+)$")
    ext = ext and ext:lower()
    if not (ext == "png" or ext == "jpg" or ext == "jpeg") then return nil end
    stem = stem:gsub("[^%w _%-%(%)]+", "-"):gsub("^[-%s.]+", ""):gsub("[-%s]+$", ""):sub(1, 40)
    if stem == "" then stem = "picture" end
    return Phone.freeName(dir, stem .. "." .. ext)
end

--- `name`, or "<name> (2).<ext>"… when one is there already.
function Phone.freeName(dir, name)
    local stem, ext = name:match("^(.-)(%.%w+)$")
    local final, k = name, 2
    while lfs.attributes(dir .. "/" .. final, "mode") do
        final = (stem or name) .. " (" .. k .. ")" .. (ext or "")
        k = k + 1
    end
    return final
end

--- The upload hook for a sleep screen picture (made to fit by the page).
function Phone.pictureUpload(S, raw, length)
    local Usb = require("gzreader_usbsync")
    local dir = Usb.screensaverDir()
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local name = Phone.pictureName(dir, raw)
    if not name then return { error = 415, message = T(_("%1: not a picture (PNG or JPEG)."), tostring(raw or "?")) } end
    if not length or length <= 0 then return { error = 411, message = T(_("%1: empty file."), name) } end
    if length > Phone.MAX_PICTURE_MB * 1048576 then
        return { error = 413, message = T(_("%1: too big (%2; up to %3 MB)."), name, mb(length), Phone.MAX_PICTURE_MB) }
    end
    local free = Phone.freeBytes(dir)
    if free and free < length + 5 * 1048576 then
        return { error = 507, message = T(_("%1: not enough space on the Kindle (%2 free)."), name, mb(free)) }
    end
    local tmp = dir .. "/.gz-upload-" .. require("gzreader_pairserver").randomToken(4) .. ".part"
    return {
        file = tmp,
        done = function(ok, why)
            if not ok then
                os.remove(tmp)
                Log.warn("phone: sleep screen picture not received:", tostring(why))
                return 400, "text/plain", T(_("%1: the upload stopped (%2)."), name, tostring(why))
            end
            local final = Phone.freeName(dir, name) -- (another of that name may have come meanwhile)
            os.rename(tmp, dir .. "/" .. final)
            S.pictures[#S.pictures + 1] = final
            S.changes.pictures = (S.changes.pictures or 0) + 1
            Log.info("phone: sleep screen picture received,", length, "bytes")
            toast(T(_("Sleep screen picture: %1"), final))
            return 200, "text/plain", T(_("%1 is on the Kindle."), final)
        end,
    }
end

---------------------------------------------------------------- paper and stickers

local function Notepaper() return require("gzreader_notepaper") end
local function Stickers() return require("gzreader_stickers") end
local function PaperPacks() return require("gzreader_paperpacks") end

--- The two kinds of pack the page looks after: how each is listed, fetched, downloaded and taken off.
function Phone.packKind(plugin, kind)
    if kind == "papers" then
        local store = PaperPacks().store
        return { installed = function() return store:installed().packs end, state = function(p) return store:state(p) end,
            list = function() return store:fetchList(PaperPacks().fetcher(plugin)) end,
            install = function(p) return store:install(PaperPacks().fetcher(plugin), p) end,
            remove = function(slug) PaperPacks()._groups = nil; return store:remove(slug) end,
            why = function(err) return PaperPacks().why(err) end }
    elseif kind == "wallpapers" then
        local Wall = require("gzreader_wallpapers")
        local store = Wall.store
        return { installed = function() return store:installed().packs end, state = function(p) return store:state(p) end,
            list = function() return store:fetchList(Wall.fetcher(plugin)) end,
            install = function(p) return store:install(Wall.fetcher(plugin), p) end,
            remove = function(slug) return store:remove(slug) end,
            why = function(err) return Wall.why(err == "unreachable" and Wall.fromHub(plugin) and "hub_unreachable" or err) end }
    elseif kind == "stickers" then
        local St = Stickers()
        local function fetcher() return St.fromHub(plugin) and St.hubFetcher(plugin) or St.siteFetcher() end
        return { installed = function() return St.installed().packs end, state = function(p) return St.packState(p) end,
            list = function() return St.fetchPacks(fetcher()) end,
            install = function(p) return St.install(fetcher(), p) end,
            remove = function(slug) return St.remove(slug) end,
            why = function(err) return St.why(err == "unreachable" and (St.fromHub(plugin) and "hub_unreachable" or "packs_unreachable") or err) end }
    end
end

--- What the page's Paper and stickers section shows.
function Phone.drawingState(plugin, S, err)
    local out = { error = err, colour = require("gzreader_colour").enabled() or nil, max_paper_kb = math.floor(Notepaper().MAX_BYTES / 1024),
        page = { w = Notepaper().W, h = Notepaper().H }, papers = {}, stickers = {}, packs = {}, received = S.drawing_received or {} }
    for _i, p in ipairs(Notepaper().own()) do out.papers[#out.papers + 1] = p.id:sub(5) end
    local own = Stickers().own()
    for _i, it in ipairs(own and own.items or {}) do out.stickers[#out.stickers + 1] = { id = it.id, name = it.name } end
    -- the Home wallpaper: your own pictures, which one is used
    local Wall = require("gzreader_wallpapers")
    local kinds = { "papers", "stickers" }
    if Wall.available() then
        local now = Wall.current()
        out.wallpaper = { names = {}, current = now, other = now == nil, max_mb = Phone.MAX_WALLPAPER_MB }
        for _i, p in ipairs(Wall.own()) do out.wallpaper.names[#out.wallpaper.names + 1] = p.id:sub(6) end
        kinds[3] = "wallpapers"
    end
    for _i, kind in ipairs(kinds) do
        local K = Phone.packKind(plugin, kind)
        local rows, listed = {}, {}
        local offer = S.pack_offers and S.pack_offers[kind]
        for _k, p in ipairs(offer and offer.packs or {}) do
            listed[p.slug] = true
            rows[#rows + 1] = { slug = p.slug, name = p.name, count = #p.items, state = K.state(p) or "none" }
        end
        for _k, p in ipairs(K.installed()) do
            if not listed[p.slug] and not p.own then rows[#rows + 1] = { slug = p.slug, name = p.name, count = #p.items, state = "same" } end
        end
        out.packs[kind] = { rows = rows, looked = offer ~= nil }
    end
    return out
end

--- The upload hook for one of your own backgrounds (a PNG the page made to fit).
function Phone.paperUpload(S, raw, length)
    local NP = Notepaper()
    local dir = NP.ownDir()
    if not dir then return { error = 500, message = _("This Kindle has no settings folder.") } end
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local name = Phone.pictureName(dir, raw)
    if not name or not name:lower():match("%.png$") then return { error = 415, message = T(_("%1: not a PNG picture."), tostring(raw or "?")) } end
    if not length or length <= 0 then return { error = 411, message = T(_("%1: empty file."), name) } end
    if length > NP.MAX_BYTES then
        return { error = 413, message = T(_("%1: too big (%2 kB; up to %3 kB)."), name, math.floor(length / 1024), math.floor(NP.MAX_BYTES / 1024)) }
    end
    local tmp = dir .. "/.gz-upload-" .. require("gzreader_pairserver").randomToken(4) .. ".part"
    return {
        file = tmp,
        done = function(ok, why)
            local w, h
            if ok then w, h = NP.pngSize(tmp) end
            if not ok or not w or w < 1 or h < 1 or math.max(w, h) > NP.MAX_SIDE then
                os.remove(tmp)
                Log.warn("phone: background not kept:", ok and "not a page-sized PNG" or tostring(why))
                return 400, "text/plain", ok and T(_("%1: not a picture the Kindle can use as paper."), name) or T(_("%1: the upload stopped (%2)."), name, tostring(why))
            end
            local final = Phone.freeName(dir, name)
            os.rename(tmp, dir .. "/" .. final)
            S.drawing_received = S.drawing_received or {}
            S.drawing_received[#S.drawing_received + 1] = final
            S.changes.drawing = true
            Log.info("phone: a background received,", length, "bytes")
            toast(T(_("Paper: %1"), (final:gsub("%.png$", ""))))
            return 200, "text/plain", T(_("%1 is on the Kindle: in the Paper window's Yours tab."), (final:gsub("%.png$", "")))
        end,
    }
end

--- The upload hook for a wallpaper of your own (a JPEG or PNG the page made to fit this screen). `use`: the wallpaper from now on.
function Phone.wallpaperUpload(S, raw, length, use)
    local Wall = require("gzreader_wallpapers")
    local dir = Wall.ownDir()
    if lfs.attributes(dir, "mode") ~= "directory" then
        lfs.mkdir((dir:gsub("/[^/]+$", "")))
        lfs.mkdir(dir)
    end
    local name = Phone.pictureName(dir, raw)
    if not name then return { error = 415, message = T(_("%1: not a picture (PNG or JPEG)."), tostring(raw or "?")) } end
    if not length or length <= 0 then return { error = 411, message = T(_("%1: empty file."), name) } end
    if length > Phone.MAX_WALLPAPER_MB * 1048576 then
        return { error = 413, message = T(_("%1: too big (%2; up to %3 MB)."), name, mb(length), Phone.MAX_WALLPAPER_MB) }
    end
    local tmp = dir .. "/.gz-upload-" .. require("gzreader_pairserver").randomToken(4) .. ".part"
    return {
        file = tmp,
        done = function(ok, why)
            local fh = ok and io.open(tmp, "rb")
            local head = fh and fh:read(8) or ""
            if fh then fh:close() end
            local Packs = require("gzreader_packs")
            local lower = name:lower()
            local good = (lower:match("%.png$") and Packs.looksLike("png", head)) or (lower:match("%.jpe?g$") and Packs.looksLike("jpg", head))
            if not ok or not good then
                os.remove(tmp)
                Log.warn("phone: wallpaper not kept:", ok and "not a picture" or tostring(why))
                return 400, "text/plain", ok and T(_("%1: not a JPEG or PNG picture."), name) or T(_("%1: the upload stopped (%2)."), name, tostring(why))
            end
            local final = Phone.freeName(dir, name)
            os.rename(tmp, dir .. "/" .. final)
            S.changes.wallpaper = true
            Log.info("phone: a wallpaper received,", length, "bytes")
            local used = use and Wall.use({ id = "file:" .. final, path = dir .. "/" .. final })
            return 200, "text/plain", used and T(_("%1 is the Home wallpaper now."), final) or T(_("%1 is on the Kindle."), final)
        end,
    }
end

--- The upload hook for one of your own stickers (an SVG or a PNG, as it is).
function Phone.stickerUpload(S, raw, length)
    local St = Stickers()
    local name = tostring(raw or ""):match("[^/\\]+$") or ""
    if not name:lower():match("%.svg$") and not name:lower():match("%.png$") then
        return { error = 415, message = T(_("%1: stickers are SVG or PNG pictures."), name ~= "" and name or "?") }
    end
    if not length or length <= 0 then return { error = 411, message = T(_("%1: empty file."), name) } end
    if length > St.MAX_OWN_PNG then return { error = 413, message = T(_("%1: too big for a sticker (1 MB at most)."), name) } end
    local tmp = St.packDir() .. "/.gz-upload-" .. require("gzreader_pairserver").randomToken(4) .. ".part"
    return {
        file = tmp,
        done = function(ok, why)
            local fh = ok and io.open(tmp, "rb")
            local data = fh and fh:read("*a")
            if fh then fh:close() end
            os.remove(tmp)
            if not data then return 400, "text/plain", T(_("%1: the upload stopped (%2)."), name, tostring(why)) end
            local added, err = St.addOwn(St.nameFromFile(name), data)
            if not added then
                local words = err == "full" and _("that's as many stickers of your own as the Kindle keeps")
                    or err == "too_big" and _("too big for a sticker (a PNG 1 MB, an SVG 512 kB at most)")
                    or err == "no_size" and _("its size can't be read (an SVG needs a viewBox, or a width and a height)")
                    or _("not an SVG or PNG picture")
                Log.warn("phone: sticker not kept:", tostring(err))
                return 400, "text/plain", name .. ": " .. words .. "."
            end
            S.changes.drawing = true
            Log.info("phone: a sticker received,", length, "bytes")
            return 200, "text/plain", T(_("%1 is on the Kindle: in the Stickers window's My stickers tab."), St.nameFromFile(name))
        end,
    }
end

--- Open the page; opts.section ("grimmory", "notes", "calendar", "books")
--- is where the phone starts; opts.on_close(changes) runs when it closes.
--- The Wi-Fi tab (gzreader_wifiprofiles.lua): the networks saved on this Kindle (names: which one it's on, and
--- whether each can be shared), the names in range, whether the hub shares them (gzreader_hubwifi.lua's status).
--- nil on a Kindle without Wi-Fi, or where its Wi-Fi service can't be asked. Never a password.
function Phone.wifiState(plugin, err)
    if require("gzreader_usbsync").noWifi() then return nil end
    local P = require("gzreader_wifiprofiles")
    if not P.available() then return nil end
    local list = P.list()
    local current = P.current()
    local saved, have = {}, {}
    for _i, p in ipairs(list or {}) do
        have[p.name] = true
        saved[#saved + 1] = { name = p.name, current = p.name == current or nil, shareable = (p.psk ~= nil or p.open == true) or nil }
    end
    table.sort(saved, function(a, b)
        if (a.current or false) ~= (b.current or false) then return a.current == true end
        return a.name:lower() < b.name:lower()
    end)
    local near = {}
    for _i, n in ipairs(P.inRange()) do
        if #near >= 25 then break end
        near[#near + 1] = { name = n.name, secured = n.secured, saved = have[n.name] or nil }
    end
    return { networks = saved, unreadable = list == nil or nil, near = near, shared = require("gzreader_hubwifi").status(plugin), error = err }
end

--- Save a network from the Wi-Fi tab's form ({ name, password }): true and what to say, or false and why. The hub
--- gets it soon when it's shared. Neither the name nor the password is logged.
function Phone.wifiAdd(plugin, form)
    local P = require("gzreader_wifiprofiles")
    local name = tostring(form.name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local psk = tostring(form.password or "")
    if not P.validName(name) then return false, _("Type the network's name (up to 32 characters), or pick one in range.") end
    if not P.validPsk(psk) then return false, _("A Wi-Fi password is 8 to 63 characters long (or 64 hex digits).") end
    if psk == "" then
        for _i, n in ipairs(P.inRange()) do
            if n.name == name and n.secured then return false, _("This network needs its password.") end
        end
    end
    if name == P.current() then return false, _("Connect the Kindle to a different network before changing this one.") end
    local ok, why = P.add(name, psk)
    if not ok then
        Log.warn("phone page: a Wi-Fi network wasn't saved:", tostring(why))
        return false, _("The Kindle didn't save the network. Check its name and password, and try again.")
    end
    Log.info("phone page: a Wi-Fi network was saved", psk == "" and "(an open one)" or "")
    local HubWifi = require("gzreader_hubwifi")
    if HubWifi.on(plugin) then HubWifi.soon(plugin) end
    if HubWifi.status(plugin) == "on" then
        return true, _("Saved on this Kindle. Only networks the Kindle can share will reach other Kindles.")
    end
    return true, _("Saved on this Kindle. It connects by itself when the network is in range.")
end

--- Forget a network from the Wi-Fi tab ({ name }): not the one the Kindle is on (this page reaches it through it).
--- true and what to say, or false and why.
function Phone.wifiForget(plugin, form)
    local P = require("gzreader_wifiprofiles")
    local name = tostring(form.name or "")
    if name == P.current() then
        return false, _("The Kindle is on this network now, and this page reaches it through that network: forget it on the Kindle itself.")
    end
    local ok, why = P.forget(name)
    if not ok then
        Log.warn("phone page: a Wi-Fi network wasn't forgotten:", tostring(why))
        return false, _("The Kindle didn't forget the network. Try again.")
    end
    Log.info("phone page: a Wi-Fi network was forgotten")
    local HubWifi = require("gzreader_hubwifi")
    if HubWifi.on(plugin) then HubWifi.soon(plugin) end
    if HubWifi.status(plugin) == "on" then
        return true, _("Forgotten on this Kindle, and your hub stops giving it out. The other Kindles keep theirs.")
    end
    return true, _("Forgotten on this Kindle.")
end

function Phone.open(plugin, opts)
    opts = opts or {}
    if Phone.session then return Phone.session end
    local PairServer, PairPage = require("gzreader_pairserver"), require("gzreader_pairpage")
    local Api = require("gzreader_api")
    local S = { plugin = plugin, opts = opts, flashes = {}, failed = 0, received = {}, pictures = {}, changes = {},
        sso_cache = {}, last = os.time() }
    S.token = PairServer.randomToken(16)
    S.base = "/phone/" .. S.token
    S.pin, S.pin_tries = require("gzreader_spake").pin(), 0
    Phone.session = S

    local server, server80, screen, idle_task, done
    local function finish(reason)
        if done then return end
        done = true
        Phone.session = nil
        if idle_task then UIManager:unschedule(idle_task) end
        if server then UIManager:removeZMQ(server); server:stop() end
        if server80 then UIManager:removeZMQ(server80); server80:stop() end
        if screen then UIManager:close(screen); screen = nil end
        pcall(function() require("gzreader_awake").release("phone") end)
        pcall(function() require("gzreader_wifips").release("phone") end)
        plugin.pairing = nil
        Log.info("phone page closed:", reason or "back")
        Phone.afterClose(S)
    end
    S.finish = finish

    local function touch()
        S.last = os.time()
        if idle_task then UIManager:unschedule(idle_task) end
        idle_task = function()
            if server and server:uploading() then return touch() end
            finish("expired")
        end
        UIManager:scheduleIn(Phone.TIMEOUT, idle_task)
    end

    local function flashId(f)
        local id = PairServer.randomToken(4)
        S.flashes[id] = f
        return id
    end
    local function back(f, anchor)
        return 303, "text/plain", S.base .. "?m=" .. flashId(f) .. "#" .. (anchor or f.section or "")
    end
    local function failedLogin()
        S.failed = S.failed + 1
        if S.failed >= Phone.MAX_FAILED then
            UIManager:nextTick(function()
                finish("too many failed sign-ins")
                UIManager:show(InfoMessage:new{ text = _("The setup page closed after too many failed sign-ins.") })
            end)
            return true
        end
    end

    -- Grimmory: what to offer for single sign-on (asked once per address)
    function S.ssoInfo(server_input)
        if not server_input or server_input == "" then return nil end
        local cached = S.sso_cache[server_input]
        if cached ~= nil then return cached end
        local srv = Api.normalizeServer(server_input)
        if not srv then return nil end
        local base, settings = plugin:clientFor("grimmory"):publicSettings(srv)
        if not base or type(settings) ~= "table" then return nil end
        local info = false
        if settings.oidcEnabled == true then
            local pd = type(settings.oidcProviderDetails) == "table" and settings.oidcProviderDetails or {}
            info = { name = Api.str(pd.providerName), only = settings.oidcForceOnlyMode == true }
        end
        S.sso_cache[server_input] = info
        plugin.store.grimmory_sso = { server = server_input, info = info } -- (for the page while connected)
        return info
    end

    local function grimmoryOk()
        S.changes.grimmory = true
        -- (the server signed in to: Grimmory or BookOrbit)
        local said = T(_("Connected to %1 as %2."), plugin:serverName(), plugin.store.username or "?")
        toast(said)
        return back({ ok = true, text = said, section = "grimmory" })
    end
    local function grimmoryFailed(form, err)
        if failedLogin() then return 200, "text/html", PairPage.gone() end
        return back({ section = "grimmory", error = err, form = { server = form.server, username = form.username, backend = form.backend } })
    end

    local function startSso(form)
        local srv = Api.normalizeServer(form.server or "")
        if not srv then return grimmoryFailed(form, _("Enter your Grimmory address first.")) end
        local client = plugin:clientFor("grimmory") -- (single sign-on is Grimmory's)
        client.explicit_https = (form.server or ""):match("^%s*https://") ~= nil
        local base, settings = client:publicSettings(srv)
        if not base then return grimmoryFailed(form, plugin:describeError(settings)) end
        local pd = type(settings.oidcProviderDetails) == "table" and settings.oidcProviderDetails or {}
        if settings.oidcEnabled ~= true or not Api.str(pd.clientId) or not Api.str(pd.issuerUri) then
            return grimmoryFailed(form, _("Single sign-on isn't turned on for this Grimmory server."))
        end
        local auth_ep = Api.discoverAuthorizationEndpoint(pd.issuerUri)
        if not auth_ep then return grimmoryFailed(form, _("Couldn't reach your identity provider from the Kindle.")) end
        local st = Api.oidcState(base)
        if not st then return grimmoryFailed(form, _("Grimmory didn't start single sign-on. Try again.")) end
        local redirect_uri, relay = Phone.ssoRedirect(plugin, S.origin)
        S.sso = { base = base, state = st, verifier = PairServer.randomToken(32), nonce = PairServer.randomToken(16),
            redirect_uri = redirect_uri, relay = relay }
        local q = Api.query{
            response_type = "code", client_id = pd.clientId, redirect_uri = S.sso.redirect_uri,
            scope = Api.str(pd.scopes) or "openid profile email offline_access",
            code_challenge = Api.pkceChallenge(S.sso.verifier), code_challenge_method = "S256",
            state = st, nonce = S.sso.nonce,
        }
        Log.info("sso: redirecting phone to", auth_ep, "redirect_uri", S.sso.redirect_uri)
        local sep = auth_ep:find("?", 1, true) and "&" or "?"
        local auth_url = auth_ep .. sep .. q:sub(2)
        if not relay then return 302, nil, auth_url end
        -- the hand-off page remembers the way back to this Kindle, then opens the provider
        local esc = require("socket.url").escape
        return 302, nil, redirect_uri .. "#back=" .. esc(S.origin .. "/oauth2-callback") .. "&go=" .. esc(auth_url)
    end

    -- (a single sign-on that isn't Grimmory's: session.kind -> its own finish)
    local ssoFinishers = {}
    local function finishSso(query)
        local params = PairServer.parseForm(query)
        local session = S.sso
        if session and ssoFinishers[session.kind] then return ssoFinishers[session.kind](params, session, query) end
        if params.error then
            S.sso = nil
            return grimmoryFailed({ server = session and session.base },
                T(_("Sign-in didn't complete: %1"), params.error_description or params.error))
        end
        if not session or not params.code or params.state ~= session.state then
            return 200, "text/html", PairPage.gone()
        end
        S.sso = nil -- single use
        local previous = plugin:signedInAs()
        local ok, err = plugin:clientFor("grimmory"):oidcExchange(session.base, {
            code = params.code, code_verifier = session.verifier, redirect_uri = session.redirect_uri,
            nonce = session.nonce, state = session.state,
        }, Phone.originOf(session.redirect_uri))
        if ok then
            Log.info("sso: signed in as", tostring(plugin.store.username), session.relay and "(hand-off page)" or "(this Kindle's address)")
            plugin:afterLogin(previous, "grimmory")
            return grimmoryOk()
        end
        Log.warn("sso: exchange failed:", tostring(err))
        return grimmoryFailed({ server = session.base }, T(_("Grimmory rejected the sign-in: %1"), plugin:describeError(err)))
    end

    local routes = {}
    routes["/grimmory"] = function(form)
        if form.action == "sso" and form.backend ~= "bookorbit" then return startSso(form) end
        if form.action == "sso" and form.backend == "bookorbit" then
            return grimmoryFailed(form, T(_("BookOrbit is signed in to with its %1 sync user name and password, not single sign-on."), "KOReader"))
        end
        local ok, err
        if form.action == "apikey" then form.backend = "bookorbit" end
        if form.action == "apikey" or form.backend == "bookorbit" and (form.api_key or ""):gsub("%s+", "") ~= "" and (form.password or "") == "" then
            -- (BookOrbit with only an API key: the key gets the e-reader sign-in itself)
            ok, err = plugin:connectWithApiKey(form.server or "", form.api_key or "")
        else
            ok, err = plugin:connect(form.server or "", form.username or "", form.password or "", form.backend)
        end
        if ok then return grimmoryOk() end
        return grimmoryFailed(form, err)
    end
    -- BookOrbit's API key (audiobooks): checked against the server, never echoed back
    routes["/grimmory/apikey"] = function(form)
        local ok, err = plugin:setBookOrbitApiKey(form.api_key or "")
        if ok then
            -- said on the page and on the Kindle: accepted (and what the key can do), or removed
            local said = plugin:bookOrbitKeyReport()
            toast((form.api_key or ""):gsub("%s+", "") == "" and _("The BookOrbit API key was removed.") or _("BookOrbit accepted the API key."))
            return back({ ok = true, text = said, section = "grimmory" })
        end
        return back({ section = "grimmory", key_error = err })
    end
    routes["/grimmory/disconnect"] = function()
        if plugin.sync then pcall(plugin.sync.onLeave, plugin.sync) end
        pcall(plugin.api.logout, plugin.api)
        plugin.api:clearTokens()
        S.changes.grimmory = true
        Log.info("phone: disconnected from", plugin:serverName())
        toast(T(_("Disconnected from %1."), plugin:serverName()))
        return back({ ok = true, text = T(_("Disconnected from %1. Downloaded books stay on the Kindle."), plugin:serverName()), section = "grimmory" })
    end
    -- Plex: its own sign-in page (a "strong" PIN), then back here
    local function Music() return require("gzreader_music") end
    routes["/plex/oauth"] = function()
        local plex = Music().plex(plugin)
        local pin, err = plex:newPin(true)
        plugin:save()
        if not pin then return back({ section = "music", error = T(_("Couldn't reach Plex: %1"), tostring(err)) }) end
        S.plex_pin = pin
        Log.info("plex: sending the phone to Plex's sign-in")
        return 302, nil, plex:authUrl(pin, S.origin .. S.base .. "/plex/done")
    end
    local function plexDone()
        local pin = S.plex_pin
        if not pin then return back({ section = "music", error = _("That Plex sign-in has expired: sign in again.") }) end
        local plex = Music().plex(plugin)
        local token
        for _try = 1, 6 do -- (Plex may take a moment to mark the PIN signed in)
            token = plex:checkPin(pin)
            if token then break end
            require("socket").sleep(1)
        end
        if not token then return back({ section = "music", error = _("Plex didn't finish the sign-in. Try again.") }) end
        S.plex_pin = nil
        local ok, err = plex:connect(token)
        if not ok then
            local msgs = { no_server = _("This Plex account has no Plex Media Server."),
                server_unreachable = _("Couldn't reach your Plex Media Server from the Kindle's Wi-Fi.") }
            return back({ section = "music", error = msgs[err] or tostring(err) })
        end
        plugin:save()
        S.changes.music = true
        toast(T(_("Signed in to Plex as %1."), plugin.store.plex.username or "?"))
        return back({ ok = true, text = T(_("Signed in to Plex as %1 (%2)."), plugin.store.plex.username or "?",
            (plugin.store.plex.server or {}).name or "?"), section = "music" })
    end
    routes["/plex/server"] = function(form)
        local plex = Music().plex(plugin)
        local ok, err = plex:connect(plugin.store.plex.token, form.id)
        plugin:save()
        if not ok then return back({ section = "music", error = tostring(err) }) end
        S.changes.music = true
        return back({ ok = true, text = T(_("Using the Plex server “%1”."), (plugin.store.plex.server or {}).name or "?"), section = "music" })
    end
    routes["/plex/disconnect"] = function()
        Music().plex(plugin):signOut()
        plugin:save()
        S.changes.music = true
        return back({ ok = true, text = _("Signed out of Plex. Downloaded music stays on the Kindle."), section = "music" })
    end
    -- the Access key / Cloudflare service token
    routes["/access"] = function(form)
        local Access = require("gzreader_access")
        local ac = plugin.store.access or {}
        plugin.store.access = ac
        ac.enabled = form.enabled == "1"
        if ac.enabled and (not ac.key or form.new_key == "1") then Access.newKey(plugin) end
        ac.hosts = (form.hosts or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if form.cf_clear == "1" then
            ac.cf_id, ac.cf_secret = nil, nil
        else
            local id = (form.cf_id or ""):gsub("%s", "")
            if id ~= "" then ac.cf_id = id end
            local secret = (form.cf_secret or ""):gsub("%s", "")
            if secret ~= "" then ac.cf_secret = secret end
            if id == "" then ac.cf_id, ac.cf_secret = nil, nil end
        end
        plugin:save()
        Log.info("access: key", ac.enabled and "on" or "off", "service token", ac.cf_id and "set" or "none")
        return back({ ok = true, text = _("Saved."), section = "access" })
    end
    -- The AI connection: the service and its keys (an empty key field keeps the one
    -- saved; keys are never logged, nor sent back to the page)
    routes["/ai"] = function(form)
        local AI = require("gzreader_ai")
        local s = AI.settings(plugin)
        local function trim(v) return (tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
        local function saved(text)
            plugin:save()
            S.changes.ai = true
            Log.info("ai: set on the setup page: service", tostring(AI.provider(plugin)),
                "· Claude key", (s.claude.key or "") ~= "" and "set" or "none", "· service key", (s.openai.key or "") ~= "" and "set" or "none")
            return back({ ok = true, text = text, section = "ai" })
        end
        if form.clear == "1" then
            AI.clear(plugin)
            return saved(_("The AI keys are removed."))
        end
        local provider = form.provider == "openai" and "openai" or "claude"
        local ckey, cmodel = trim(form.claude_key), trim(form.claude_model)
        local url, okey, omodel = trim(form.openai_url), trim(form.openai_key), trim(form.openai_model)
        local function fail(err) return back({ section = "ai", error = err }) end
        if url ~= "" and not AI.safeUrl(url) then
            return fail(_("The service address must start with https:// (http:// only for a computer on your own network)."))
        end
        if provider == "claude" and ckey == "" and (s.claude.key or "") == "" then return fail(_("Claude needs its API key.")) end
        if provider == "openai" and ((okey == "" and (s.openai.key or "") == "") or omodel == "") then
            return fail(_("The online service needs its key and a model's name."))
        end
        if ckey ~= "" then s.claude.key = ckey end
        s.claude.model = cmodel ~= "" and cmodel or nil
        s.openai.url = url ~= "" and url or nil
        if okey ~= "" then s.openai.key = okey end
        s.openai.model = omodel ~= "" and omodel or nil
        AI.setProvider(plugin, provider)
        return saved(provider == "claude" and _("Saved: AI is Claude.") or _("Saved: AI is the online service."))
    end
    -- Handwriting to text: read on the Kindle, or with the AI connection
    routes["/handwriting"] = function(form)
        local Hw = require("gzreader_handwriting")
        local AI = require("gzreader_ai")
        local s = Hw.settings(plugin)
        if form.engine == "ai" and not AI.ready(plugin) then
            return back({ section = "handwriting", error = _("Reading with AI needs a key first: see the AI tab.") })
        end
        s.engine = form.engine == "ai" and "ai" or "kindle"
        plugin:save()
        S.changes.handwriting = true
        Log.info("handwriting: set on the setup page: read", Hw.engine(plugin) == "kindle" and "on the Kindle" or ("with AI (" .. Hw.engine(plugin) .. ")"))
        return back({ ok = true, section = "handwriting",
            text = Hw.engine(plugin) == "kindle" and _("Saved: your writing is read on the Kindle.") or T(_("Saved: your writing is read with AI (%1)."), AI.name(Hw.engine(plugin))) })
    end
    -- Home Assistant (gzreader_homeassistant.lua): address and long-lived token
    routes["/house"] = function(form)
        local HA = require("gzreader_homeassistant")
        local ok, err = HA.connect(plugin, form.server or "", form.token or "")
        if not ok then
            if failedLogin() then return 200, "text/html", PairPage.gone() end
            return back({ section = "house", error = err, form = { server = form.server } })
        end
        S.changes.house = true
        local name = plugin.store.homeassistant.name or _("Home Assistant")
        toast(T(_("House: connected to %1."), name))
        return back({ ok = true, text = T(_("Connected to %1. Turn the House tab on in Settings → Accounts and services → House."), name), section = "house" })
    end
    routes["/house/disconnect"] = function()
        require("gzreader_homeassistant").disconnect(plugin)
        S.changes.house = true
        toast(_("House: disconnected from Home Assistant."))
        return back({ ok = true, text = _("Disconnected from Home Assistant."), section = "house" })
    end
    -- Music Assistant (gzreader_musicassistant.lua): address and long-lived token, for the quick panel's Output
    routes["/speakers"] = function(form)
        local MA = require("gzreader_musicassistant")
        local ok, err = MA.connect(plugin, form.server or "", form.token or "")
        if not ok then
            if failedLogin() then return 200, "text/html", PairPage.gone() end
            return back({ section = "speakers", error = err, form = { server = form.server } }, "house")
        end
        S.changes.speakers = true
        toast(_("Speakers: connected to Music Assistant."))
        return back({ ok = true, text = _("Connected to Music Assistant. While this Kindle plays over Bluetooth, its quick panel has Output."), section = "speakers" }, "house")
    end
    routes["/speakers/disconnect"] = function()
        require("gzreader_musicassistant").disconnect(plugin)
        S.changes.speakers = true
        toast(_("Speakers: disconnected from Music Assistant."))
        return back({ ok = true, text = _("Disconnected from Music Assistant."), section = "speakers" }, "house")
    end
    -- Mealie (gzreader_mealie.lua): single sign-on through the same hand-off
    -- as Grimmory's. Mealie's sign-on for apps gives what the browser needs;
    -- the state is ours (Mealie keeps none for an app).
    local function recipesFailed(form, err)
        return back({ section = "recipes", error = err, form = { server = form and form.server } })
    end
    local function startMealieSso(form)
        local Mealie = require("gzreader_mealie")
        local sso, err = Mealie.ssoStart(form.server or "")
        if not sso then return recipesFailed(form, err) end
        local redirect_uri, relay = Phone.ssoRedirect(plugin, S.origin)
        S.sso = { kind = "mealie", base = sso.base, about = sso.about, server = form.server,
            state = PairServer.randomToken(16), verifier = PairServer.randomToken(32), nonce = PairServer.randomToken(16),
            redirect_uri = redirect_uri, relay = relay }
        local q = Api.query{
            response_type = "code", client_id = sso.client_id, redirect_uri = redirect_uri, scope = sso.scope,
            code_challenge = Api.pkceChallenge(S.sso.verifier), code_challenge_method = "S256",
            state = S.sso.state, nonce = S.sso.nonce,
        }
        Log.info("recipes: single sign-on: redirecting the browser to", Phone.originOf(sso.authorization_endpoint), "redirect_uri", redirect_uri)
        local sep = sso.authorization_endpoint:find("?", 1, true) and "&" or "?"
        local auth_url = sso.authorization_endpoint .. sep .. q:sub(2)
        if not relay then return 302, nil, auth_url end
        local esc = require("socket.url").escape
        return 302, nil, redirect_uri .. "#back=" .. esc(S.origin .. "/oauth2-callback") .. "&go=" .. esc(auth_url)
    end
    local function finishMealieSso(params, session)
        if params.error then
            S.sso = nil
            return recipesFailed(session, T(_("Sign-in didn't complete: %1"), params.error_description or params.error))
        end
        if not params.code or params.state ~= session.state then
            return 200, "text/html", PairPage.gone()
        end
        S.sso = nil -- single use
        local ok, err = require("gzreader_mealie").ssoFinish(plugin, session, params.code)
        if not ok then return recipesFailed(session, err) end
        S.changes.recipes = true
        local said = T(_("Recipes: connected to Mealie as %1."), (plugin.store.mealie or {}).name or "?")
        toast(said)
        return back({ ok = true, text = T(_("Connected to Mealie as %1. Turn the Recipes tab on in Settings → Accounts and services → Recipes."),
            (plugin.store.mealie or {}).name or "?"), section = "recipes" })
    end
    -- (back at /oauth2-callback: Mealie's sign-ins are finished here, any other as before)
    local otherSso = finishSso
    finishSso = function(query)
        local session = S.sso
        if session and session.kind == "mealie" then return finishMealieSso(PairServer.parseForm(query), session) end
        return otherSso(query)
    end
    -- Mealie (gzreader_mealie.lua): address and API token, or single sign-on
    routes["/recipes"] = function(form)
        if form.action == "sso" then return startMealieSso(form) end
        local ok, err = require("gzreader_mealie").connect(plugin, form.server or "", form.token or "")
        if not ok then
            if failedLogin() then return 200, "text/html", PairPage.gone() end
            return recipesFailed(form, err)
        end
        S.changes.recipes = true
        local name = plugin.store.mealie.name or "?"
        toast(T(_("Recipes: connected to Mealie as %1."), name))
        return back({ ok = true, text = T(_("Connected to Mealie as %1. Turn the Recipes tab on in Settings → Accounts and services → Recipes."), name), section = "recipes" })
    end
    -- the device hub: join with the portal's code, rename, leave
    routes["/devicehub"] = function(form)
        local Hub = require("gzreader_hub")
        local ok, err = Hub.connect(plugin, form.server or "", form.code or "")
        if not ok then
            if failedLogin() then return 200, "text/html", PairPage.gone() end
            return back({ section = "devicehub", error = err, form = { server = form.server } })
        end
        S.changes.devicehub = true
        toast(T(_("Device hub: joined as “%1”."), Hub.name(plugin)))
        return back({ ok = true, text = T(_("Joined the hub as “%1”."), Hub.name(plugin)), section = "devicehub" })
    end
    routes["/devicehub/name"] = function(form)
        local Hub = require("gzreader_hub")
        if not Hub.rename(plugin, form.name or "") then
            return back({ section = "devicehub", error = _("Enter a name for this device.") })
        end
        S.changes.devicehub = true
        Hub.checkin(plugin, { force = true })
        return back({ ok = true, text = T(_("This device is now “%1”."), Hub.name(plugin)), section = "devicehub" })
    end
    routes["/devicehub/disconnect"] = function()
        require("gzreader_hub").disconnect(plugin)
        S.changes.devicehub = true
        toast(_("Device hub: disconnected."))
        return back({ ok = true, text = _("Disconnected from the hub."), section = "devicehub" })
    end
    -- Wi-Fi: a network saved on the Kindle, or forgotten; wifid asked to look for networks again
    routes["/wifi/add"] = function(form)
        local ok, text = Phone.wifiAdd(plugin, form)
        if not ok then return back({ section = "wifi", error = text }) end
        S.changes.wifi = true
        toast(_("Wi-Fi network saved."))
        return back({ ok = true, text = text, section = "wifi" })
    end
    routes["/wifi/forget"] = function(form)
        local ok, text = Phone.wifiForget(plugin, form)
        if not ok then return back({ section = "wifi", error = text }) end
        S.changes.wifi = true
        return back({ ok = true, text = text, section = "wifi" })
    end
    routes["/wifi/scan"] = function()
        local looked = require("gzreader_wifiprofiles").scan()
        if not looked then return back({ section = "wifi", error = _("The Kindle didn't finish looking for networks. Try again.") }) end
        return back({ ok = true, text = _("Looked for networks again: the ones in range are offered for the name."), section = "wifi" })
    end
    routes["/recipes/disconnect"] = function()
        require("gzreader_mealie").disconnect(plugin)
        S.changes.recipes = true
        toast(_("Recipes: disconnected from Mealie."))
        return back({ ok = true, text = _("Disconnected from Mealie."), section = "recipes" })
    end
    -- PinePods (gzreader_pinepods.lua): address and API key
    routes["/podcasts"] = function(form)
        local ok, err = require("gzreader_pinepods").connect(plugin, form.server or "", form.key or "")
        if not ok then
            if failedLogin() then return 200, "text/html", PairPage.gone() end
            return back({ section = "podcasts", error = err, form = { server = form.server } })
        end
        S.changes.podcasts = true
        toast(_("Podcasts: connected to PinePods."))
        return back({ ok = true, text = _("Connected to PinePods. Turn the Podcasts tab on in Settings → Accounts and services → Podcasts."), section = "podcasts" })
    end
    routes["/podcasts/disconnect"] = function()
        require("gzreader_pinepods").disconnect(plugin)
        S.changes.podcasts = true
        toast(_("Podcasts: disconnected from PinePods."))
        return back({ ok = true, text = _("Disconnected from PinePods."), section = "podcasts" })
    end
    -- the daily paper: its switches and feeds (addresses are never logged)
    routes["/paper"] = function(form)
        require("gzreader_daily").pageSave(plugin, form)
        -- (a town typed for the weather: looked up now; neither it nor where it is gets logged)
        local town = (form.town or ""):gsub("^%s+", ""):gsub("%s+$", "")
        local town_error
        if town ~= "" then
            local W = require("gzreader_weather")
            local found, err = W.geocode(town)
            if found then
                local w = W.store(plugin)
                w.lat, w.lon, w.place = found.lat, found.lon, found.place
                w.unit = w.unit or found.unit
            else
                town_error = err == "not found" and _("Saved, but no town of that name was found for the weather: try it with its country, or a bigger town nearby.")
                    or _("Saved, but the town couldn't be looked up for the weather just now.")
            end
        end
        plugin:save()
        S.changes.paper = true
        if town_error then return back({ section = "paper", error = town_error }) end
        return back({ ok = true, text = _("Saved. The paper is made again the next time Home is shown."), section = "paper" })
    end
    routes["/paper/add"] = function(form)
        local added, skipped = require("gzreader_daily").pageAdd(plugin, form.feeds)
        if added == 0 then
            return back({ section = "paper", error = _("No feed was added: each line needs a feed's address (https://…), one that isn't in the paper already.") })
        end
        plugin:save()
        S.changes.paper = true
        Log.info("daily paper:", added, "feeds added from the setup page")
        return back({ ok = true, section = "paper", text = skipped > 0
            and T(_("%1 feeds added; %2 lines weren't feeds, or were there already."), added, skipped) or T(_("%1 feeds added."), added) })
    end
    routes["/paper/remove"] = function(form)
        if not require("gzreader_daily").pageRemove(plugin, form.n, form.count) then
            return back({ section = "paper", error = _("The list changed meanwhile: look again and remove the one you meant.") })
        end
        plugin:save()
        S.changes.paper = true
        return back({ ok = true, text = _("Removed."), section = "paper" })
    end
    local function memosFailed(form, err)
        if failedLogin() then return 200, "text/html", PairPage.gone() end
        return back({ section = "notes", error = err, form = { server = form.server } })
    end
    -- Single sign-on (a Memos with an identity provider): to the provider through
    -- the same hand-off page as Grimmory's, back at /oauth2-callback (ssoFinishers.memos).
    local function startMemosSso(form)
        local Memos = require("gzreader_memos")
        local srv = Memos.normalizeServer(form.server or "")
        if not srv then return memosFailed(form, _("Enter your Memos address first.")) end
        local Lan = require("gzreader_lan")
        local providers, err = Memos.ssoProviders(srv)
        if not providers and err == "unreachable" and Lan.plainRetry(form.server or "") then
            -- (no https:// typed and no HTTPS there: a Memos on the home network)
            local plain = srv:gsub("^https://", "http://")
            local p2, e2 = Memos.ssoProviders(plain)
            if p2 or e2 ~= "unreachable" then srv, providers, err = plain, p2, e2 end
        end
        if not providers then
            if err == "unreachable" and not (form.server or ""):match("^%s*https?://") and not Lan.isPrivate(srv) then return memosFailed(form, Lan.noHttpsText()) end
            if err == "unreachable" then return memosFailed(form, _("Couldn't reach Memos at that address.")) end
            return memosFailed(form, T(_("That doesn't look like a Memos server (%1)."), tostring(err)))
        end
        local provider = providers[1]
        if not provider then return memosFailed(form, _("Single sign-on isn't set up on this Memos server.")) end
        local redirect_uri, relay = Phone.ssoRedirect(plugin, S.origin)
        local session = { kind = "memos", base = srv, input = form.server, provider = provider.name, state = PairServer.randomToken(16),
            verifier = PairServer.randomToken(32), redirect_uri = redirect_uri, relay = relay }
        local auth_url = Memos.ssoAuthUrl(provider, redirect_uri, session.state, Api.pkceChallenge(session.verifier))
        S.sso = session
        Log.info("memos sso: redirecting phone to", (auth_url:match("^https?://[^/?#]+") or "?"), "redirect_uri", redirect_uri)
        if not relay then return 302, nil, auth_url end
        local esc = require("socket.url").escape
        return 302, nil, redirect_uri .. "#back=" .. esc(S.origin .. "/oauth2-callback") .. "&go=" .. esc(auth_url)
    end
    local memosConnected
    ssoFinishers.memos = function(params, session)
        if params.error then
            S.sso = nil
            return memosFailed({ server = session.input }, T(_("Sign-in didn't complete: %1"), params.error_description or params.error))
        end
        if not params.code or params.state ~= session.state then return 200, "text/html", PairPage.gone() end
        S.sso = nil -- single use
        local name = "GZreader"
        pcall(function() name = "GZreader (" .. require("gzreader_copy").deviceName(plugin) .. ")" end)
        local token, err = require("gzreader_memos").ssoFinish(session.base, session.provider, params.code, session.redirect_uri, session.verifier, name)
        if not token then
            Log.warn("memos sso: not finished:", tostring(err))
            if tostring(err):match("^no_token:") then
                return memosFailed({ server = session.input }, T(_("Signed in, but Memos didn't let the Kindle make its access token (%1)."), tostring(err):sub(10)))
            end
            return memosFailed({ server = session.input }, T(_("Memos didn't accept the sign-in: %1"), tostring(err)))
        end
        Log.info("memos sso: signed in; this Kindle's own access token made", session.relay and "(hand-off page)" or "(this Kindle's address)")
        local ok, cerr = Notes().connect(plugin, session.base, token)
        if not ok then return memosFailed({ server = session.input }, cerr) end
        return memosConnected()
    end
    routes["/memos"] = function(form)
        if form.action == "sso" then return startMemosSso(form) end
        local ok, err = Notes().connect(plugin, form.server, form.token)
        if not ok then return memosFailed(form, err) end
        return memosConnected()
    end
    memosConnected = function()
        S.changes.notes = true
        Notes().notes = nil
        toast(T(_("Notes: connected to Memos as %1."), plugin.store.memos.user or "?"))
        return back({ ok = true, text = T(_("Notes connected to Memos as %1."), plugin.store.memos.user or "?"), section = "notes" })
    end
    -- Immich (gzreader_immich.lua)
    local function Immich() return require("gzreader_immich") end
    local function immichFailed(form, err)
        if failedLogin() then return 200, "text/html", PairPage.gone() end
        return back({ section = "immich", error = err, form = { server = form.server } })
    end
    -- Single sign-on (Immich's OAuth): to the identity provider through the same
    -- hand-off page as Grimmory's, back at /oauth2-callback (ssoFinishers.immich).
    local function startImmichSso(form)
        local srv = Immich().normalizeServer(form.server or "")
        if not srv then return immichFailed(form, _("Enter your Immich address first.")) end
        local Lan = require("gzreader_lan")
        local info, err = Immich().ssoInfo(srv)
        if info == nil and err == "unreachable" and Lan.plainRetry(form.server or "") then
            -- (no https:// typed and no HTTPS there: an Immich on the home network)
            local plain = srv:gsub("^https://", "http://")
            local i2, e2 = Immich().ssoInfo(plain)
            if i2 ~= nil or e2 ~= "unreachable" then srv, info, err = plain, i2, e2 end
        end
        if info == nil then
            if err == "unreachable" and not (form.server or ""):match("^%s*https?://") and not Lan.isPrivate(srv) then return immichFailed(form, Lan.noHttpsText()) end
            if err == "unreachable" then return immichFailed(form, _("Couldn't reach Immich at that address.")) end
            return immichFailed(form, T(_("That doesn't look like an Immich server (%1)."), tostring(err)))
        end
        if info == false then return immichFailed(form, _("Single sign-on isn't turned on for this Immich server.")) end
        local redirect_uri, relay = Phone.ssoRedirect(plugin, S.origin)
        local session = { kind = "immich", base = srv, input = form.server, state = PairServer.randomToken(16),
            verifier = PairServer.randomToken(32), redirect_uri = redirect_uri, relay = relay }
        local auth_url, serr = Immich().ssoStart(srv, redirect_uri, session.state, Api.pkceChallenge(session.verifier))
        if not auth_url then
            Log.warn("immich sso: not started:", tostring(serr))
            return immichFailed(form, T(_("Immich didn't start single sign-on (%1)."), tostring(serr)))
        end
        if relay and not auth_url:find("code_challenge_method=S256", 1, true) then
            -- (Immich leaves PKCE out when the provider doesn't list it; the hand-off page only opens a sign-in that has it)
            return immichFailed(form, _("Your identity provider doesn't offer PKCE, which GZreader's sign-in page needs. Connect with an API key instead."))
        end
        S.sso = session
        Log.info("immich sso: redirecting phone to", (auth_url:match("^https?://[^/?#]+") or "?"), "redirect_uri", redirect_uri)
        if not relay then return 302, nil, auth_url end
        local esc = require("socket.url").escape
        return 302, nil, redirect_uri .. "#back=" .. esc(S.origin .. "/oauth2-callback") .. "&go=" .. esc(auth_url)
    end
    local immichConnected
    ssoFinishers.immich = function(params, session, query)
        if params.error then
            S.sso = nil
            return immichFailed({ server = session.input }, T(_("Sign-in didn't complete: %1"), params.error_description or params.error))
        end
        if not params.code or params.state ~= session.state then return 200, "text/html", PairPage.gone() end
        S.sso = nil -- single use
        local name = "GZreader"
        pcall(function() name = "GZreader (" .. require("gzreader_copy").deviceName(plugin) .. ")" end)
        local key, err = Immich().ssoFinish(session.base, session.redirect_uri .. "?" .. query, session.state, session.verifier, name)
        if not key then
            Log.warn("immich sso: not finished:", tostring(err))
            if tostring(err):match("^no_key:") then
                return immichFailed({ server = session.input }, T(_("Signed in, but Immich didn't let the Kindle make its API key (%1)."), tostring(err):sub(8)))
            end
            return immichFailed({ server = session.input }, T(_("Immich didn't accept the sign-in: %1"), tostring(err)))
        end
        Log.info("immich sso: signed in; this Kindle's own API key made", session.relay and "(hand-off page)" or "(this Kindle's address)")
        local ok, cerr = Immich().connect(plugin, session.base, key)
        if not ok then return immichFailed({ server = session.input }, cerr) end
        return immichConnected()
    end
    routes["/immich"] = function(form)
        if form.action == "sso" then return startImmichSso(form) end
        local ok, err = Immich().connect(plugin, form.server or "", form.key or "")
        if not ok then return immichFailed(form, err) end
        return immichConnected()
    end
    immichConnected = function()
        S.changes.immich = true
        local st = plugin.store.immich
        toast(_("Immich: connected."))
        if st.album then Immich().refresh(plugin, { force = true }) end
        return back({ ok = true, section = "immich", text = st.album and T(_("Connected to Immich. Album: %1."), st.album.name)
            or T(_("Connected to Immich (%1 albums). Now choose an album."), #(st.albums or {})) })
    end
    routes["/immich/use"] = function(form)
        local st = plugin.store.immich or {}
        if not Immich():new(st):isConnected() then return back({ section = "immich", error = _("Connect Immich first.") }) end
        local was = (st.album or {}).id
        if form.album and form.album ~= "" then
            for _i, a in ipairs(st.albums or {}) do if a.id == form.album then Immich().setAlbum(plugin, a) end end
        end
        local n = tonumber(form.count)
        for _i, c in ipairs(Immich().COUNTS) do if c == n then st.count = n end end
        local SleepMode = require("gzsleepmode")
        local cur = SleepMode.current(G_reader_settings)
        if form.sleep == "immich_auto" or form.sleep == "immich" then
            SleepMode.use(G_reader_settings, form.sleep)
        elseif form.sleep == "none" and (cur == "immich_auto" or cur == "immich") then
            SleepMode.use(G_reader_settings, cur == "immich_auto" and "auto" or "random_image")
        end
        plugin:save()
        local okw, W = pcall(require, "common/gz_immich_wallpaper")
        if okw then
            if form.wallpaper == "1" and not W.isOn() then W.turnOn(Immich().randomPicture())
            elseif form.wallpaper ~= "1" and W.isOn() then W.turnOff() end
        end
        S.changes.immich = true
        if st.album and (st.album.id ~= was or #Immich().have() == 0) then Immich().refresh(plugin, { force = true }) end
        return back({ ok = true, section = "immich", text = st.album and T(_("Saved. Pictures from “%1” come to the Kindle in a minute."), st.album.name)
            or _("Saved.") })
    end
    routes["/immich/albums"] = function()
        local albums, err = Immich().client(plugin):albums()
        if not albums then return back({ section = "immich", error = T(_("Couldn't get the albums from Immich (%1)."), tostring(err)) }) end
        plugin.store.immich.albums = albums
        plugin:save()
        return back({ ok = true, section = "immich", text = T(_("%1 albums."), #albums) })
    end
    routes["/immich/refresh"] = function()
        Immich().refresh(plugin, { force = true })
        return back({ ok = true, section = "immich", text = _("Getting new pictures from the album…") })
    end
    routes["/immich/disconnect"] = function()
        Immich().disconnect(plugin)
        S.changes.immich = true
        toast(_("Immich: disconnected."))
        return back({ ok = true, section = "immich", text = _("Immich disconnected; its pictures are off the Kindle.") })
    end
    -- paper and stickers: your own taken off; the packs looked for, downloaded, taken off
    routes["/drawing/paper/remove"] = function(form)
        local NP = Notepaper()
        local name, known = form.name or "", false
        for _i, p in ipairs(NP.own()) do if p.id == "own:" .. name then known = true end end
        if not known then return back({ section = "drawing", error = _("That paper isn't on the Kindle.") }) end
        os.remove(NP.ownDir() .. "/" .. name)
        S.changes.drawing = true
        Log.info("phone: a background taken off")
        return back({ ok = true, section = "drawing", text = T(_("%1 taken off. Pages already drawn on it keep it."), (name:gsub("%.[Pp][Nn][Gg]$", ""))) })
    end
    routes["/drawing/sticker/remove"] = function(form)
        if not Stickers().removeOwn(form.id or "") then return back({ section = "drawing", error = _("That sticker isn't on the Kindle.") }) end
        S.changes.drawing = true
        return back({ ok = true, section = "drawing", text = _("Sticker taken off. The ones already on a page stay there.") })
    end
    routes["/drawing/packs/find"] = function(form)
        local K = Phone.packKind(plugin, form.kind)
        if not K then return 404, "text/plain", "Not found" end
        local where = form.kind == "wallpapers" and "sleep" or "drawing"
        local list, err = K.list()
        if not list then return back({ section = where, error = K.why(err) }) end
        S.pack_offers = S.pack_offers or {}
        S.pack_offers[form.kind] = list
        return back({ ok = true, section = where, text = #list.packs > 0 and T(_("%1 packs to choose from."), #list.packs) or _("No packs to download yet.") })
    end
    routes["/drawing/packs/get"] = function(form)
        local K = Phone.packKind(plugin, form.kind)
        local pack
        for _i, p in ipairs(K and S.pack_offers and S.pack_offers[form.kind] and S.pack_offers[form.kind].packs or {}) do
            if p.slug == form.slug then pack = p end
        end
        local where = form.kind == "wallpapers" and "sleep" or "drawing"
        if not pack then return back({ section = where, error = _("Look for packs again: the list changed.") }) end
        local ok, err = K.install(pack)
        if not ok then return back({ section = where, error = K.why(err) }) end
        S.changes.drawing = true
        return back({ ok = true, section = where, text = T(_("%1 is on the Kindle."), pack.name) })
    end
    routes["/drawing/packs/remove"] = function(form)
        local K = Phone.packKind(plugin, form.kind)
        local found
        for _i, p in ipairs(K and K.installed() or {}) do if p.slug == form.slug and not p.own then found = p end end
        local where = form.kind == "wallpapers" and "sleep" or "drawing"
        if not found then return back({ section = where, error = _("That pack isn't on the Kindle.") }) end
        K.remove(found.slug)
        S.changes.drawing = true
        return back({ ok = true, section = where, text = T(_("%1 taken off. It can be downloaded again."), found.name) })
    end
    -- the Home wallpaper: one of your own used, none, one taken off
    routes["/drawing/wallpaper/use"] = function(form)
        local Wall = require("gzreader_wallpapers")
        local name = form.name or ""
        if name == "" then
            Wall.use(Wall.NONE)
            S.changes.wallpaper = true
            return back({ ok = true, section = "sleep", text = _("No Home wallpaper now.") })
        end
        local item
        for _i, p in ipairs(Wall.own()) do if p.id == "file:" .. name then item = p end end
        if not item then return back({ section = "sleep", error = _("That wallpaper isn't on the Kindle.") }) end
        local ok = Wall.use(item)
        if not ok then return back({ section = "sleep", error = _("The Kindle can't read that picture.") }) end
        S.changes.wallpaper = true
        return back({ ok = true, section = "sleep", text = T(_("%1 is the Home wallpaper now."), name) })
    end
    routes["/drawing/wallpaper/remove"] = function(form)
        local Wall = require("gzreader_wallpapers")
        local name = form.name or ""
        local item
        for _i, p in ipairs(Wall.own()) do if p.id == "file:" .. name then item = p end end
        if not item then return back({ section = "sleep", error = _("That wallpaper isn't on the Kindle.") }) end
        if Wall.current() == item.id then Wall.use(Wall.NONE) end
        os.remove(item.path)
        S.changes.wallpaper = true
        Log.info("phone: a wallpaper taken off")
        return back({ ok = true, section = "sleep", text = T(_("%1 taken off."), name) })
    end
    -- the sleep screen: which one, pictures taken off
    routes["/sleep/mode"] = function(form)
        local SleepMode = require("gzsleepmode")
        local m = form.mode
        if m == "auto" or m == "immich_auto" or m == "immich" then
            SleepMode.use(G_reader_settings, m)
        elseif m == "always" then
            SleepMode.use(G_reader_settings, "random_image")
        else
            return back({ section = "sleep", error = _("Choose a sleep screen.") })
        end
        S.changes.sleep = true
        return back({ ok = true, section = "sleep", text = _("Sleep screen saved.") })
    end
    routes["/sleep/remove"] = function(form)
        local name = form.name or ""
        local Usb = require("gzreader_usbsync")
        local known = false
        for _i, n in ipairs(Usb.screensavers()) do if n == name then known = true end end
        if not known then return back({ section = "sleep", error = _("That picture isn't on the Kindle.") }) end
        os.remove(Usb.screensaverDir() .. "/" .. name)
        S.changes.sleep = true
        Log.info("phone: sleep screen picture taken off")
        return back({ ok = true, section = "sleep", text = T(_("%1 taken off."), name) })
    end
    routes["/memos/disconnect"] = function()
        Notes().disconnect(plugin)
        S.changes.notes = true
        toast(_("Notes: disconnected from Memos."))
        return back({ ok = true, text = _("Notes disconnected from Memos."), section = "notes" })
    end
    routes["/caldav"] = function(form)
        local ok, err = Calendar().connect(plugin, form.server, form.username, form.password)
        if not ok then
            if failedLogin() then return 200, "text/html", PairPage.gone() end
            return back({ section = "caldav", error = err, form = { server = form.server, username = form.username } }, "calendar")
        end
        S.changes.calendar = true
        Calendar().calendarsChanged()
        local n = #((plugin.store.caldav or {}).calendars or {})
        toast(T(_("Calendar: %1 calendars connected."), n))
        return back({ ok = true, text = T(_("CalDAV account connected: %1 calendars."), n), section = "calendar" })
    end
    routes["/caldav/disconnect"] = function()
        Calendar().disconnect(plugin)
        S.changes.calendar = true
        toast(_("Calendar: CalDAV account disconnected."))
        return back({ ok = true, text = _("CalDAV account disconnected (calendar links stay)."), section = "calendar" })
    end
    routes["/calendar/show"] = function(form)
        for _i, c in ipairs((plugin.store.caldav or {}).calendars or {}) do
            if c.href == form.href then
                c.enabled = form.shown == "1"
                plugin:save()
                S.changes.calendar = true
                Calendar().cached_at = nil
                return back({ ok = true, text = T(c.enabled and _("“%1” is shown.") or _("“%1” is hidden."), c.name or "?"), section = "calendar" })
            end
        end
        return back({ section = "links", error = _("That calendar isn't on the Kindle any more.") }, "calendar")
    end
    routes["/calendar/holidays"] = function(form)
        local c = require("gzreader_holidays").set(plugin, { enabled = form.shown == "1", country = form.country })
        Log.info("calendar: holidays", c.enabled and ("on, " .. c.country) or "off", "(phone page)")
        S.changes.calendar = true
        local name = require("gzreader_holidays").country(c.country).name
        return back({ ok = true, section = "calendar",
            text = c.enabled and T(_("Holidays (%1) are shown."), name) or _("Holidays are hidden.") })
    end
    routes["/links"] = function(form)
        -- a name and a link per row (name_1/url_1, …); an older page's "Name | link" lines too
        local entries = {}
        for i = 1, 20 do
            local url = (form["url_" .. i] or ""):gsub("^%s+", ""):gsub("%s+$", "")
            local name = (form["name_" .. i] or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if url ~= "" then entries[#entries + 1] = { url = url, name = name ~= "" and name or nil } end
        end
        for _i, e in ipairs(Calendar().parseLinkLines(form.links)) do entries[#entries + 1] = e end
        if #entries == 0 then return back({ section = "links", error = _("Paste at least one calendar link.") }, "calendar") end
        local results = Calendar().addFeeds(plugin, entries)
        local added = 0
        for _i, r in ipairs(results) do if r.ok and not r.note then added = added + 1 end end
        if added > 0 then
            S.changes.calendar = true
            Calendar().calendarsChanged()
            toast(T(_("Calendar: %1 links added."), added))
        end
        return back({ section = "links", links_html = resultsHtml(results),
            ok = added > 0 or nil, text = added > 0 and T(_("Calendar: %1 links added."), added) or nil }, "calendar")
    end
    routes["/link"] = function(form)
        local feeds = Calendar().feeds(plugin)
        local index, f
        for i, x in ipairs(feeds) do if Calendar().feedId(x) == form.id then index, f = i, x end end
        if not f then return back({ section = "links", error = _("That calendar link isn't on the Kindle any more.") }, "calendar") end
        if form.action == "remove" then
            local name = Calendar().feedName(f)
            Calendar().removeFeed(plugin, index)
            S.changes.calendar = true
            toast(T(_("Calendar: removed “%1”."), name))
            return back({ ok = true, text = T(_("Removed “%1”."), name), section = "calendar" })
        end
        local new_url = (form.url or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if new_url ~= "" then
            local url, res = Calendar().checkFeed(new_url)
            if not url then return back({ section = "links", error = T(_("The new link didn't work: %1"), tostring(res)) }, "calendar") end
            f.url, f.own_name = url, res.name or f.own_name
            Calendar().calendarsChanged()
            Log.info("calendar: link replaced", require("gzreader_caldav").feedLabel(url))
        end
        local name = (form.name or ""):gsub("^%s+", ""):gsub("%s+$", "")
        f.name = name ~= "" and name or nil
        f.enabled = form.shown == "1"
        plugin:save()
        Calendar().cached_at = nil
        S.changes.calendar = true
        return back({ ok = true, text = T(_("Saved “%1”."), Calendar().feedName(f)), section = "calendar" })
    end

    -- A sign-in the device hub looks after isn't changed from this page: the hub would put it back, and the
    -- other devices wouldn't get the change. (The page greys those forms; this is for a form sent anyway.)
    for route, to in pairs(Phone.MANAGED_ROUTES) do
        local inner = routes[route]
        if inner then
            routes[route] = function(form)
                local ok, managed = pcall(function() return require("gzreader_hub").managed(plugin) end)
                if ok and managed[to[1]] then
                    return back({ ok = false, section = to[2], text = _("Managed by your hub: change this sign-in at the hub (Credentials).") })
                end
                return inner(form)
            end
        end
    end

    -- the typed-in address: the PIN on the Kindle's screen, then the page
    local function pinPage(method, body)
        local st = { tries_left = Phone.PIN_TRIES - S.pin_tries, off = S.pin_tries >= Phone.PIN_TRIES }
        if method == "GET" or st.off then return 200, "text/html", PairPage.pin(st) end
        if method ~= "POST" then return 405, "text/plain", "Method not allowed" end
        local typed = tostring(PairServer.parseForm(body).pin or ""):gsub("%D", "")
        if Phone.samePin(typed, S.pin) then
            Log.info("phone page: PIN accepted")
            return 303, "text/plain", S.base .. (S.opts.section and ("#" .. S.opts.section) or "")
        end
        S.pin_tries = S.pin_tries + 1
        Log.info("phone page: wrong PIN", S.pin_tries, "of", Phone.PIN_TRIES)
        st.tries_left, st.off, st.wrong = Phone.PIN_TRIES - S.pin_tries, S.pin_tries >= Phone.PIN_TRIES, true
        if st.off and screen and screen.setPin then
            screen:setPin(nil, _("PIN off: 5 wrong tries"))
        end
        return 200, "text/html", PairPage.pin(st)
    end

    -- Diagnostics: the log as a file (made when asked; passwords and tokens are never in it)
    local function logFile()
        if plugin.store.logging_disabled == true then return 404, "text/plain", "Not found" end
        local lib = plugin:libraryDir()
        Log.probe_device = require("device"):isKindle()
        -- built in the cache and deleted there (nothing left next to the GZreader folder)
        local data_dir = require("datastorage"):getDataDir()
        pcall(function() require("libs/libkoreader-lfs").mkdir(data_dir .. "/cache") end)
        local content, filename = Log.exportText(data_dir .. "/cache", data_dir .. "/crash.log")
        if not content then return 500, "text/plain", "Couldn't save the log: " .. tostring(filename) end
        Log.pruneExports(lib:match("^(.+)/[^/]+$") or lib) -- (logs earlier versions left there: the newest few stay)
        Log.info("log sent to the browser", filename, #content, "bytes")
        return 200, "text/plain", content, { ["Content-Disposition"] = 'attachment; filename="' .. filename .. '"' }
    end

    server = PairServer:new{
        handler = function(method, full_path, _headers, body)
            local path, query = full_path:match("^([^?]*)%??(.*)$")
            if done then return 200, "text/html", PairPage.gone() end
            if path == "/oauth2-callback" and method == "GET" then touch(); return finishSso(query) end
            if path == "/" or path == "/pin" then touch(); return pinPage(method, body) end
            if path ~= S.base and path:sub(1, #S.base + 1) ~= S.base .. "/" then return 404, "text/plain", "Not found" end
            touch()
            local sub = path:sub(#S.base + 1)
            if sub == "" then
                if method ~= "GET" then return 405, "text/plain", "Method not allowed" end
                local m = PairServer.parseForm(query).m
                local f = m and S.flashes[m]
                return 200, "text/html", PairPage.hub(state(S, f))
            end
            if sub == "/plex/done" and method == "GET" then return plexDone() end
            if sub == "/log" and method == "GET" then return logFile() end
            if sub == "/hand.ttf" and method == "GET" then
                -- the page's handwriting: the Patrick Hand GZreader already carries for sticky notes
                local here = ((debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "plugins/gzreader.koplugin"):gsub("^%./", "")
                local fh = io.open(here .. "/fonts/PatrickHand-Regular.ttf", "rb")
                if not fh then return 404, "text/plain", "Not found" end
                local data = fh:read("*a"); fh:close()
                return 200, "font/ttf", data, { ["Cache-Control"] = "max-age=86400" }
            end
            local route = routes[sub]
            if not route then return 404, "text/plain", "Not found" end
            if method ~= "POST" then return 405, "text/plain", "Method not allowed" end
            return route(PairServer.parseForm(body))
        end,
        -- books: the request body is the file
        upload = function(method, full_path, _headers, length)
            local path, query = full_path:match("^([^?]*)%??(.*)$")
            if not done and method == "POST" and path == S.base .. "/sleep/upload" then
                touch()
                return Phone.pictureUpload(S, PairServer.parseForm(query).name, length)
            end
            if not done and method == "POST" and path == S.base .. "/drawing/paper/upload" then
                touch()
                return Phone.paperUpload(S, PairServer.parseForm(query).name, length)
            end
            if not done and method == "POST" and path == S.base .. "/drawing/wallpaper/upload" then
                touch()
                local q = PairServer.parseForm(query)
                return Phone.wallpaperUpload(S, q.name, length, q.use == "1")
            end
            if not done and method == "POST" and path == S.base .. "/drawing/sticker/upload" then
                touch()
                return Phone.stickerUpload(S, PairServer.parseForm(query).name, length)
            end
            if done or method ~= "POST" or path ~= S.base .. "/upload" then return nil end
            touch()
            local dir = plugin:libraryDir()
            local raw = PairServer.parseForm(query).name
            local name = Phone.bookName(dir, raw)
            if not name then
                return { error = 415, message = T(_("%1: not a book the Kindle can open."), tostring(raw or "?")) }
            end
            if not length or length <= 0 then return { error = 411, message = T(_("%1: empty file."), name) } end
            if length > Phone.MAX_MB * 1048576 then
                return { error = 413, message = T(_("%1: too big (%2; up to %3 MB)."), name, mb(length), Phone.MAX_MB) }
            end
            local free = Phone.freeBytes(dir)
            if free and free < length + 20 * 1048576 then
                return { error = 507, message = T(_("%1: not enough space on the Kindle (%2 free)."), name, mb(free)) }
            end
            local tmp = dir .. "/.gz-upload-" .. PairServer.randomToken(4) .. ".part"
            local started = os.time()
            return {
                file = tmp,
                done = function(ok, why)
                    if not ok then
                        Log.warn("phone: book not received:", name, tostring(why))
                        return 400, "text/plain", T(_("%1: the upload stopped (%2)."), name, tostring(why))
                    end
                    -- (another book of that name may have arrived meanwhile)
                    local final = Phone.bookName(dir, name) or name
                    os.rename(tmp, dir .. "/" .. final)
                    S.received[#S.received + 1] = final
                    S.changes.books = (S.changes.books or 0) + 1
                    touch()
                    Log.info("phone: book received", final, length, "bytes in", os.time() - started, "s")
                    toast(T(_("Book received: %1"), final))
                    return 200, "text/plain", T(_("%1 (%2) is on the Kindle."), final, mb(length))
                end,
            }
        end,
    }

    local ok, serr = server:start()
    if not ok then
        Phone.session = nil
        return UIManager:show(InfoMessage:new{ text = T(_("Couldn't start: %1"), tostring(serr)) })
    end
    local hint_host = plugin.store.server and plugin.store.server:match("^https?://([^/:]+)")
    local iface = NetworkMgr.getNetworkInterfaceName and NetworkMgr:getNetworkInterfaceName() or nil
    local ip, why = PairServer.localIp(hint_host, iface)
    if not ip then
        Log.err("phone page: no local IP;", tostring(why))
        server:stop()
        Phone.session = nil
        return UIManager:show(InfoMessage:new{
            text = _("Couldn't find this Kindle's Wi-Fi address. Make sure Wi-Fi is connected.") .. "\n\n" .. tostring(why) })
    end
    S.origin = T("http://%1:%2", ip, server.port)
    S.server = server
    plugin.pairing = true
    UIManager:insertZMQ(server)
    -- port 80 too, where it can be used, so that the address is just the IP
    -- (it only sends the browser to the PIN page)
    S.address = T("%1:%2", ip, server.port)
    if Phone.PORT80 then
        server80 = PairServer:new{ port = Phone.PORT80, exact_port = true, keep_wifi = false, handler = function()
            return 302, "text/plain", S.origin .. "/"
        end }
        if server80:start() then
            UIManager:insertZMQ(server80)
            S.address = Phone.PORT80 == 80 and ip or T("%1:%2", ip, Phone.PORT80)
        else
            server80 = nil
        end
    end
    pcall(function() require("gzreader_awake").hold("phone", { what = "phone page", still = function() return Phone.session == S end }) end) -- (uploads take a while)
    pcall(function() require("gzreader_wifips").hold("phone") end) -- (Wi-Fi power saving off: uploads at full speed)
    Log.info("phone page open on", S.origin, "section", tostring(opts.section))
    local url = S.origin .. S.base .. (opts.section and ("#" .. opts.section) or "")
    screen = require("gzreader_pairscreen"):new{
        url = url,
        title = opts.title or _("Set up from your browser"),
        instructions = opts.instructions or _("Scan this code with your phone to set up GZreader connections and send books."),
        address = S.address,
        pin = S.pin,
        footer = _("Press Back when you're done."),
        button_text = _("Done"),
        on_cancel = function() screen = nil; finish("back") end,
    }
    UIManager:show(screen)
    touch()
    return S
end

--- After the page closed: one summary, and the caller's own follow-up.
function Phone.afterClose(S)
    local lines = {}
    local plugin = S.plugin
    local ch = S.changes
    if ch.grimmory then
        lines[#lines + 1] = plugin.api:isPaired() and T(_("%1: connected as %2."), plugin:serverName(), plugin.store.username or "?")
            or _("Books: disconnected.")
    end
    if ch.notes then
        local m = plugin.store.memos or {}
        lines[#lines + 1] = m.token and T(_("Notes: connected to Memos as %1."), m.user or "?") or _("Notes: disconnected.")
    end
    if ch.calendar then lines[#lines + 1] = _("Calendar: updated.") end
    if ch.immich then
        local im = plugin.store.immich or {}
        lines[#lines + 1] = im.key and (im.album and T(_("Immich: album “%1”."), im.album.name) or _("Immich: connected (no album chosen yet)."))
            or _("Immich: disconnected.")
    end
    if ch.pictures then lines[#lines + 1] = T(_("%1 sleep screen pictures received."), ch.pictures) end
    if ch.music then
        local ps = plugin.store.plex or {}
        lines[#lines + 1] = ps.token and T(_("Music: signed in to Plex as %1."), ps.username or "?") or _("Music: signed out of Plex.")
    end
    if ch.paper then
        lines[#lines + 1] = require("gzreader_daily").enabled(plugin) and _("Daily paper: on, its feeds as you set them.") or _("Daily paper: off.")
        pcall(function() require("common/gz_view").redrawHome() end)
    end
    if ch.ai then
        local AI = require("gzreader_ai")
        local p = AI.provider(plugin)
        lines[#lines + 1] = p and T(_("AI: set up (%1)."), AI.name(p)) or _("AI: not set up.")
    end
    if ch.handwriting or ch.ai then
        local e = require("gzreader_handwriting").engine(plugin)
        if ch.handwriting or e ~= "kindle" then
            lines[#lines + 1] = e == "kindle" and _("Handwriting to text: read on the Kindle.") or T(_("Handwriting to text: read with AI (%1)."), require("gzreader_ai").name(e))
        end
    end
    if ch.speakers then
        local ms = type(plugin.store.musicassistant) == "table" and plugin.store.musicassistant or {}
        lines[#lines + 1] = ms.token and _("Speakers: connected to Music Assistant.") or _("Speakers: disconnected from Music Assistant.")
    end
    if ch.house then
        local hs = plugin.store.homeassistant or {}
        lines[#lines + 1] = hs.token and T(_("House: connected to %1."), hs.name or _("Home Assistant")) or _("House: disconnected.")
    end
    if ch.devicehub then
        local Hub = require("gzreader_hub")
        lines[#lines + 1] = Hub.connected(plugin) and T(_("Device hub: joined as “%1”."), Hub.name(plugin)) or _("Device hub: disconnected.")
    end
    if ch.recipes then
        local ms = plugin.store.mealie or {}
        lines[#lines + 1] = ms.token and T(_("Recipes: connected to Mealie as %1."), ms.name or "?") or _("Recipes: disconnected.")
    end
    if ch.podcasts then
        local pp = type(plugin.store.pinepods) == "table" and plugin.store.pinepods or {}
        lines[#lines + 1] = pp.key and _("Podcasts: connected to PinePods.") or _("Podcasts: disconnected.")
    end
    if ch.wifi then lines[#lines + 1] = _("Wi-Fi: saved networks changed.") end
    if ch.books then
        lines[#lines + 1] = T(_("%1 books received (the Downloads tab shows them)."), ch.books)
        pcall(function()
            local fm = require("apps/filemanager/filemanager").instance
            if fm and fm.onRefresh then fm:onRefresh() end
        end)
    end
    if ch.calendar then
        pcall(function()
            local Cal = require("gzreader_calendar")
            Cal.cached_at = nil
            if Cal.board and not Cal.board._gz_closed then Cal.syncOnOpen(plugin) end
        end)
    end
    if #lines > 0 then UIManager:show(InfoMessage:new{ text = table.concat(lines, "\n"), timeout = 6 }) end
    if S.opts.on_close then
        local ok, err = pcall(S.opts.on_close, ch)
        if not ok then Log.warn("phone page: after close:", tostring(err)) end
    end
end

return Phone
