--[[--
Journal entries, as the Memos fork's journaling mode writes them
(github.com/9retirement6irk/memos, web/src/lib/journal).

A journal entry is an ordinary note. How you felt, what you did, the goals you
met and the weather are tags on its last line (#mood/pleasant #mood/today
#felt/grateful #impact/work #did/reading #goals/worked-out #weather/clear/37f),
so any Memos shows, searches and filters by them (the fork, 2026-12-04: goals
and weather were a checklist and a line of text before; older entries keep
those). This module is the
words and the writing (no screen: gzreader_journalscreen.lua); it must write
an entry exactly as the web editor does, so the fork's Insights read entries
from a Kindle like its own.

The fork keeps each user's journal settings at /api/journal/settings (which
space entries go to, tag prefixes, activities, goals). A Memos without it
(stock Memos) gets the defaults.
]]

local _ = require("gettext")

local Journal = {}

--- From very unpleasant to very pleasant (the fork's VALENCES, Apple's seven steps).
Journal.VALENCES = {
    "very-unpleasant", "unpleasant", "slightly-unpleasant", "neutral", "slightly-pleasant", "pleasant", "very-pleasant",
}
Journal.VALENCE_LABELS = {
    ["very-unpleasant"] = _("Very unpleasant"), ["unpleasant"] = _("Unpleasant"),
    ["slightly-unpleasant"] = _("Slightly unpleasant"), ["neutral"] = _("Neutral"),
    ["slightly-pleasant"] = _("Slightly pleasant"), ["pleasant"] = _("Pleasant"), ["very-pleasant"] = _("Very pleasant"),
}
--- (short, for seven buttons in a row)
Journal.VALENCE_SHORT = { "\u{2212}3", "\u{2212}2", "\u{2212}1", "0", "+1", "+2", "+3" }

Journal.KINDS = { "today", "now" }
Journal.KIND_LABELS = { today = _("Overall today"), now = _("Right now") }

--- The fork's feeling words, with where each usually sits from -1 to 1.
Journal.FEELINGS = {
    amazed = 0.9, amused = 0.6, angry = -0.9, annoyed = -0.4, anxious = -0.7, ashamed = -0.8, brave = 0.6, calm = 0.3,
    confident = 0.7, content = 0.4, disappointed = -0.5, discouraged = -0.6, disgusted = -0.8, drained = -0.4,
    embarrassed = -0.5, excited = 0.9, frustrated = -0.6, grateful = 0.7, guilty = -0.6, happy = 0.8, hopeful = 0.5,
    hopeless = -1, indifferent = 0, irritated = -0.4, jealous = -0.5, joyful = 1, lonely = -0.6, overwhelmed = -0.7,
    passionate = 0.8, peaceful = 0.5, proud = 0.8, relieved = 0.4, sad = -0.7, satisfied = 0.5, scared = -0.8,
    stressed = -0.6, surprised = 0.1, worried = -0.5,
}

--- What's behind a feeling.
Journal.IMPACTS = {
    "community", "current-events", "dating", "education", "family", "fitness", "friends", "health", "hobbies", "identity",
    "money", "partner", "self-care", "spirituality", "tasks", "travel", "weather", "work",
}

Journal.SUGGESTED_FEELINGS = 10

--- The fork's prompts (journal.prompt.p1 to p20; p9 to p20 from its "Add twelve
--- journal prompts", 2026-11-29). They're in its web app's translations, not
--- anything its server hands out, so they're copied here.
Journal.PROMPTS = {
    _("What's one small thing you want to remember about today?"),
    _("What made you smile?"),
    _("What did you learn?"),
    _("What are you grateful for right now?"),
    _("What took most of your energy?"),
    _("Who did you spend time with?"),
    _("What would you do differently?"),
    _("What are you looking forward to?"),
    _("What was the best part of your day?"),
    _("What was hard today, and how did you handle it?"),
    _("What did you do just for yourself?"),
    _("What surprised you today?"),
    _("What would make tomorrow a good day?"),
    _("What are you proud of?"),
    _("What did you notice today that you'd usually miss?"),
    _("What's been on your mind lately?"),
    _("Who made a difference to you today?"),
    _("What kindness did you give or receive today?"),
    _("What do you want to let go of?"),
    _("What would you tell your future self?"),
}

Journal.DEFAULT_ACTIVITIES = { "work", "exercise", "family", "reading", "music", "friends", "travel", "gaming", "drawing" }
-- each one's icon, as the fork's defaults (lib/journal/settings.ts), and the icons an activity can have
Journal.DEFAULT_ICONS = { work = "briefcase", exercise = "dumbbell", family = "users", reading = "book-open", music = "music",
    friends = "coffee", travel = "plane", gaming = "gamepad", drawing = "palette" }
Journal.ACTIVITY_ICONS = { "briefcase", "dumbbell", "users", "book-open", "music", "coffee", "plane", "gamepad", "palette",
    "utensils", "tree", "heart", "star" }

local function words(id) -- "current-events" → "Current events"
    local s = tostring(id):gsub("%-", " ")
    return (s:gsub("^%l", string.upper))
end
Journal.words = words

--- A tag segment from a label: lowercase, words joined by "-", only what tags allow.
function Journal.tagSegment(label)
    local s = tostring(label or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
    s = s:gsub("[%s/]+", "-")
    -- letters and digits (any script: bytes of UTF-8 kept), _ - + &
    s = s:gsub("[^%w_%-+&\128-\255]", "")
    s = s:gsub("%-+", "-"):gsub("^%-", ""):gsub("%-$", "")
    return s
end

--- A tag prefix as typed, ending in one "/" when it isn't empty.
function Journal.normalizePrefix(prefix)
    local parts = {}
    for seg in (tostring(prefix or "") .. "/"):gmatch("([^/]*)/") do
        local s = Journal.tagSegment(seg)
        if s ~= "" then parts[#parts + 1] = s end
    end
    return #parts > 0 and (table.concat(parts, "/") .. "/") or ""
end

local function indexOf(list, v)
    for i, x in ipairs(list) do if x == v then return i end end
end

--- A step as a number from -1 to 1.
function Journal.valenceScore(valence)
    return ((indexOf(Journal.VALENCES, valence) or 4) - 4) / 3
end

--- Feeling words, the nearest to a step first (all of them, nearest neutral first, without one).
function Journal.feelingsNear(valence)
    local score = valence and Journal.valenceScore(valence) or 0
    local ids = {}
    for id in pairs(Journal.FEELINGS) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b)
        local da, db = math.abs(Journal.FEELINGS[a] - score), math.abs(Journal.FEELINGS[b] - score)
        if math.abs(da - db) > 1e-9 then return da < db end
        return a < b
    end)
    return ids
end

--- The built-in causes, as the settings' list holds them: { { id } }.
function Journal.builtInImpacts()
    local out = {}
    for i, id in ipairs(Journal.IMPACTS) do out[i] = { id = id } end
    return out
end

--- The settings a user starts with (the fork's defaultJournalSettings; only what a Kindle uses).
function Journal.defaults()
    local acts = {}
    for i, id in ipairs(Journal.DEFAULT_ACTIVITIES) do acts[i] = { id = id, label = words(id), icon = Journal.DEFAULT_ICONS[id] } end
    return {
        space = "", moodTagPrefix = "mood/", feelingTagPrefix = "felt/", impactTagPrefix = "impact/", impacts = Journal.builtInImpacts(),
        activityTagPrefix = "did/", activities = acts, goals = {}, showPrompt = true, dateHeading = false,
        goalTagPrefix = "goals/", weatherTagPrefix = "weather/",
        -- (place and weather: gzreader_journalplace.lua)
        addLocation = true, addWeather = true, defaultCity = "", temperatureUnit = "fahrenheit",
    }
end

local function strings(list)
    local out = {}
    for _i, v in ipairs(type(list) == "table" and list or {}) do
        if type(v) == "string" and v ~= "" then out[#out + 1] = v end
    end
    return out
end

--- Settings from the server's document (or nil: the defaults), keeping only
--- what's of the right kind. Nothing but these fields is kept on the Kindle.
function Journal.settings(stored)
    local s = Journal.defaults()
    if type(stored) ~= "table" then return s end
    for _i, k in ipairs({ "space", "moodTagPrefix", "feelingTagPrefix", "impactTagPrefix", "activityTagPrefix", "goalTagPrefix", "weatherTagPrefix" }) do
        if type(stored[k]) == "string" then s[k] = stored[k] end
    end
    for _i, k in ipairs({ "showPrompt", "dateHeading", "addLocation", "addWeather" }) do
        if type(stored[k]) == "boolean" then s[k] = stored[k] end
    end
    if type(stored.defaultCity) == "string" then s.defaultCity = stored.defaultCity:sub(1, 120) end
    if stored.temperatureUnit == "celsius" or stored.temperatureUnit == "fahrenheit" then s.temperatureUnit = stored.temperatureUnit end
    if not s.space:match("^spaces/[A-Za-z0-9_-]+$") then s.space = "" end
    -- the causes: the user's list (built-in ones and their own, the fork since 2026-12-04), or
    -- from before it could be edited, the built-in ones less those left out
    if type(stored.impacts) == "table" then
        local list, seen = {}, {}
        for _i, it in ipairs(stored.impacts) do
            if type(it) == "table" and type(it.id) == "string" and it.id ~= "" and not it.id:find("/", 1, true) and not seen[it.id] then
                seen[it.id] = true
                list[#list + 1] = { id = it.id, label = (type(it.label) == "string" and it.label ~= "") and it.label or nil }
            end
        end
        s.impacts = list
    elseif type(stored.hiddenImpacts) == "table" then
        local hidden = {}
        for _i, id in ipairs(strings(stored.hiddenImpacts)) do hidden[id] = true end
        local list = {}
        for _i, id in ipairs(Journal.IMPACTS) do if not hidden[id] then list[#list + 1] = { id = id } end end
        s.impacts = list
    end
    if type(stored.goals) == "table" then s.goals = strings(stored.goals) end
    if type(stored.activities) == "table" then
        local acts = {}
        for _i, a in ipairs(stored.activities) do
            if type(a) == "table" and type(a.id) == "string" and a.id ~= "" then
                local icon = type(a.icon) == "string" and indexOf(Journal.ACTIVITY_ICONS, a.icon) and a.icon or "star"
                acts[#acts + 1] = { id = a.id, label = (type(a.label) == "string" and a.label ~= "") and a.label or words(a.id), icon = icon }
            end
        end
        s.activities = acts
    end
    return s
end

--- The causes offered, in the user's order: their ids.
function Journal.impacts(settings)
    local out = {}
    for _i, it in ipairs(settings and settings.impacts or Journal.builtInImpacts()) do out[#out + 1] = it.id end
    return out
end

function Journal.isBuiltInImpact(id)
    for _i, v in ipairs(Journal.IMPACTS) do if v == id then return true end end
    return false
end

--- A cause's name: the user's own for it, else a built-in one's words, else its id (the fork's impactLabel).
function Journal.impactLabel(settings, id)
    for _i, it in ipairs(settings and settings.impacts or {}) do
        if it.id == id and it.label then return it.label end
    end
    return Journal.isBuiltInImpact(id) and words(id) or tostring(id)
end

--- The skies the weather can be (the fork's WEATHER_KINDS).
Journal.WEATHER_KINDS = { "clear", "mostly-clear", "partly-cloudy", "cloudy", "fog", "drizzle", "rain", "snow", "thunderstorm" }

--- The weather's tag, like "#weather/partly-cloudy/51f"; nil without a prefix (the fork's weatherTag).
function Journal.weatherTag(w, prefix)
    local p = Journal.normalizePrefix(prefix or "")
    if p == "" or type(w) ~= "table" or not tonumber(w.temperature) or not indexOf(Journal.WEATHER_KINDS, w.kind) then return nil end
    local t = tonumber(w.temperature)
    t = math.floor(t + 0.5) -- (as JavaScript's Math.round: halves go up, -3.5 → -3)
    return "#" .. p .. w.kind .. "/" .. t .. (w.unit == "celsius" and "c" or "f")
end

--- The tags that record a state of mind, in the order they're written. Nothing without a step.
-- the five faces the fork's mood scale replaced, read as the nearest step
Journal.LEGACY_MOODS = { awful = "very-unpleasant", bad = "unpleasant", okay = "neutral", good = "pleasant", great = "very-pleasant" }

--- The step a note's tags record (`tags` without "#"), as the web reads it
--- (moodFromTags: the mood prefix, then a step or one of the old faces), or nil.
function Journal.valenceFromTags(tags, prefix)
    local p = Journal.normalizePrefix(prefix or "mood/"):lower()
    if p == "" then return nil end
    for _i, t in ipairs(tags or {}) do
        t = tostring(t):lower()
        if t:sub(1, #p) == p then
            local v = t:sub(#p + 1)
            if indexOf(Journal.VALENCES, v) then return v end
            if Journal.LEGACY_MOODS[v] then return Journal.LEGACY_MOODS[v] end
        end
    end
    return nil
end

--- mind: { valence, kind, feelings = {…}, impacts = {…} }
function Journal.mindTags(mind, kind, prefixes)
    if not (mind and mind.valence and indexOf(Journal.VALENCES, mind.valence)) then return {} end
    local mood = Journal.normalizePrefix(prefixes.moodTagPrefix)
    local out = { "#" .. mood .. mind.valence, "#" .. mood .. (mind.kind or kind or "today") }
    for _i, id in ipairs(mind.feelings or {}) do
        if Journal.FEELINGS[id] then out[#out + 1] = "#" .. Journal.normalizePrefix(prefixes.feelingTagPrefix) .. id end
    end
    -- (a cause of the user's own too: any one-segment id, as the fork writes it)
    for _i, id in ipairs(mind.impacts or {}) do
        if type(id) == "string" and id ~= "" and not id:find("/", 1, true) then
            out[#out + 1] = "#" .. Journal.normalizePrefix(prefixes.impactTagPrefix) .. id
        end
    end
    return out
end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

--- The entry as Markdown (the fork's composeEntry).
--- parts: heading, prompt, body, goals = { { label, done } }, weather ({ temperature,
--- unit, kind }), mind, mindKind, activities = { ids }, and the settings' tag
--- prefixes (goals met and the weather are tags too, after the rest); drawn:
--- the prompt was answered with a drawing (no words): kept, as the web keeps
--- it when there are words (the owner, 2026-11-19: an entry drawn on the
--- Kindle lost its prompt).
function Journal.compose(parts)
    local blocks = {}
    local body = trim(parts.body)
    if parts.heading and parts.heading ~= "" then blocks[#blocks + 1] = "## " .. parts.heading end
    if parts.prompt and parts.prompt ~= "" and (body ~= "" or parts.drawn) then blocks[#blocks + 1] = "> " .. parts.prompt end
    if body ~= "" then blocks[#blocks + 1] = body end
    local tags = parts.mind and Journal.mindTags(parts.mind, parts.mindKind, parts) or {}
    for _i, id in ipairs(parts.activities or {}) do
        tags[#tags + 1] = "#" .. Journal.normalizePrefix(parts.activityTagPrefix) .. id
    end
    local goal = Journal.normalizePrefix(parts.goalTagPrefix or "")
    if goal ~= "" then
        local seen = {}
        for _i, g in ipairs(parts.goals or {}) do
            local id = g.done and Journal.tagSegment(g.label) or ""
            if id ~= "" and not seen[id] then seen[id] = true; tags[#tags + 1] = "#" .. goal .. id end
        end
    end
    local sky = parts.weather and Journal.weatherTag(parts.weather, parts.weatherTagPrefix)
    if sky then tags[#tags + 1] = sky end
    if #tags > 0 then blocks[#blocks + 1] = table.concat(tags, " ") end
    return table.concat(blocks, "\n\n") .. "\n"
end

--- The date heading ("Sunday, November 15, 2026", as the web editor writes it in English).
function Journal.heading(time)
    local t = os.date("*t", time)
    return os.date("%A, %B ", time) .. t.day .. ", " .. t.year
end

--- Adds `id` to a list of choices, or takes it out (in the order chosen, as the web editor keeps them).
function Journal.toggle(list, id)
    for i, v in ipairs(list) do
        if v == id then table.remove(list, i); return false end
    end
    list[#list + 1] = id
    return true
end

function Journal.has(list, id) return indexOf(list or {}, id) ~= nil end

--- An entry from the journal screen's state and the settings.
--- state: valence, kind, feelings, impacts, activities (lists of ids, in the
--- order chosen), goals = { [i] = true }, prompt, body, weather ({ temperature,
--- unit, kind }: gzreader_journalplace.lua); opts.drawn: there's a drawing.
function Journal.entry(state, settings, time, opts)
    local goals = {}
    for i, label in ipairs(settings.goals or {}) do goals[i] = { label = label, done = state.goals and state.goals[i] == true } end
    return Journal.compose{
        heading = settings.dateHeading and Journal.heading(time) or nil,
        prompt = settings.showPrompt and state.prompt or nil,
        body = state.body or "",
        drawn = opts and opts.drawn or nil,
        goals = goals,
        weather = settings.addWeather ~= false and state.weather or nil,
        mind = { valence = state.valence, kind = state.kind, feelings = state.feelings or {}, impacts = state.impacts or {} },
        mindKind = "today",
        activities = state.activities or {},
        moodTagPrefix = settings.moodTagPrefix, feelingTagPrefix = settings.feelingTagPrefix,
        impactTagPrefix = settings.impactTagPrefix, activityTagPrefix = settings.activityTagPrefix,
        goalTagPrefix = settings.goalTagPrefix, weatherTagPrefix = settings.weatherTagPrefix,
    }
end

--- Is there anything to save?
function Journal.isEmpty(state)
    if state.valence or trim(state.body) ~= "" then return false end
    if #(state.activities or {}) > 0 then return false end
    for _k, v in pairs(state.goals or {}) do if v then return false end end
    return true
end

return Journal
