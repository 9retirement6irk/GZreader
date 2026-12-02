--[[--
Paper packs: more pages to draw and write on that aren't part of GZreader
(grids and guides, music, paper games, work, school; all GZreader's own,
made by tools/gzreader/make_paper_packs.py). Each pack is downloaded from the
Paper window's "+ Packs" tab and kept on the Kindle (gzreader_packs.lua:
<data>/papers/). A pack's paper is a paper like the others: "pack:<id>",
its picture a letter page at Memos' stored size, its tile the small picture
the window shows.

A Kindle joined to a device hub gets its packs from the hub instead of the
site (its manager edits them on the hub's Papers page: new packs, your own
backgrounds uploaded, the order): the same list and files from the hub's
/api/v1/papers/. The Kindle has only the packs downloaded there, kept as the
hub has them (M.syncHub, when a check-in says the hub's changed).

A page drawn on a pack's paper keeps the picture in the drawing itself, so
it stays on its paper when the pack is taken off the Kindle.
]]

local Packs = require("gzreader_packs")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

local M = {
    TAB = "packs", -- the Paper window's tab for getting packs
    TAB_OF = "packtab:", -- a downloaded pack's own tab: TAB_OF .. its slug
    MANAGE = "\0manage", -- its "Get packs" chip (not a group's name)
    store = Packs.new{ kind = "papers", types = { png = true }, max_file = 700 * 1024, max_side = 1440 },
}

--- How this Kindle fetches paper packs (gzreader_packs.lua: fetch(path, max)):
--- from its hub when it's joined to one (the hub's Papers page), else from GZreader's site.
function M.fetcher(plugin) return M.store:fetcher(plugin) end

--- Whether the packs are the hub's.
function M.fromHub(plugin) return Packs.fromHub(plugin) end

--- The downloaded packs brought up to date with the hub's, in the background (a check-in said they changed).
function M.syncHub(plugin, on_done)
    return M.store:syncHub(plugin, function(ok, err)
        M._groups = nil
        if on_done then on_done(ok, err) end
    end)
end

--- The downloaded packs as the Paper window's groups: { { label, slug, items = { paper } } },
--- a paper being { id = "pack:<id>", label, path, tile, w, h, pack }.
function M.groups()
    local list = M.store:installed()
    if M._groups and M._from == list then return M._groups end
    local out = {}
    for _i, pk in ipairs(list.packs) do
        local g = { label = pk.name, slug = pk.slug, tint = Packs.colour(pk.tint), edge = Packs.colour(pk.edge), items = {} }
        for _k, it in ipairs(pk.items) do
            local path = M.store:fileOf(it)
            if lfs.attributes(path, "mode") == "file" then
                local tile = M.store:tileOf(it)
                g.items[#g.items + 1] = { id = "pack:" .. it.id, label = it.name ~= "" and it.name or pk.name, path = path,
                    tile = tile and lfs.attributes(tile, "mode") == "file" and tile or nil, w = it.w, h = it.h, pack = pk.slug }
            end
        end
        if #g.items > 0 then out[#out + 1] = g end
    end
    M._groups, M._from = out, list
    return out
end

--- The downloaded packs as the Paper window's tabs, one a pack after GZreader's own: { { id ("packtab:<slug>"),
--- label, tint, edge, groups = { { label, items } } } }. A pack's sub-packs are its groups (its chips); its papers
--- in none come first, under the pack's name.
function M.tabs()
    local out = {}
    for _i, g in ipairs(M.groups()) do
        local pk
        for _k, one in ipairs(M.store:installed().packs) do if one.slug == g.slug then pk = one end end
        local groups = {}
        local by = {}
        local loose = { label = g.label, items = {} }
        groups[1] = loose
        for _k, name in ipairs(pk and pk.groups or {}) do
            by[name] = { label = name, items = {} }
            groups[#groups + 1] = by[name]
        end
        local group_of = {}
        for _k, it in ipairs(pk and pk.items or {}) do group_of["pack:" .. it.id] = it.group end
        for _k, paper in ipairs(g.items) do
            local into = by[group_of[paper.id] or ""] or loose
            into.items[#into.items + 1] = paper
        end
        local kept = {}
        for _k, one in ipairs(groups) do if #one.items > 0 then kept[#kept + 1] = one end end
        out[#out + 1] = { id = M.TAB_OF .. g.slug, label = g.label, tint = g.tint, edge = g.edge, groups = kept, pack = g.slug }
    end
    return out
end

--- Every downloaded pack's papers, in the packs' order.
function M.papers()
    local out = {}
    for _i, g in ipairs(M.groups()) do
        for _k, p in ipairs(g.items) do out[#out + 1] = p end
    end
    return out
end

--- Paper `id` ("pack:<id>") when its pack is on this Kindle.
function M.get(id)
    for _i, p in ipairs(M.papers()) do if p.id == id then return p end end
end

--- Why fetching failed, in words.
function M.why(err)
    if err == "unreachable" then return _("Couldn't reach GZreader's paper packs. Check the Wi-Fi and try again.") end
    if err == "hub_unreachable" then return _("Couldn't reach your hub for the paper packs. Check the Wi-Fi and try again.") end
    if err == "not_the_file" or err == "not_a_picture" then return _("A page didn't arrive as it should have, so the pack wasn't kept. Try again.") end
    return _("Couldn't fetch the paper packs.") .. " (" .. tostring(err) .. ")"
end

return M
