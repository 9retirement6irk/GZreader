-- GZreader's own papers, written out for the device hub's default paper packs
-- (tools/gzreader/make_builtin_papers.py reads what this writes):
--   GZ_EMU_TREE=<tree>/koreader run.sh export_builtin_papers.lua <out>
-- <out>/builtin.json: { tabs: [ { id, label, tint, edge, groups: [ { label, items: [ { ref, label, file } ] } ] } ] }
-- and <out>/pages/<n>.png: each page as the Kindle has it (a planner page drawn
-- here, as the Kindle draws it the first time it's used). Planner books (notes
-- of many linked pages, `book`) too: a picture of their first page.
local s = { start = 10 }
s[#s + 1] = { fn = function(E)
    local JSON = require("gzreader_json")
    local Notepaper = require("gzreader_notepaper")
    require("gzreader_planner").register()
    os.execute("mkdir -p '" .. E.out .. "/pages'")
    local function copy(from, to)
        local fin = io.open(from, "rb"); if not fin then return false end
        local data = fin:read("*a"); fin:close()
        local fout = io.open(to, "wb"); fout:write(data); fout:close()
        return true
    end
    local n, out = 0, { tabs = {} }
    for _i, t in ipairs(Notepaper.TABS) do
        if not t.own then
            local tab = { id = t.id, label = t.label, tint = t.tint, edge = t.edge, groups = {} }
            for _j, g in ipairs(t.groups or {}) do
                local group = { label = g.label, items = {} }
                local all = {}
                -- (Music: a hub has it in its Music pack, not in Paper, the owner 2026-12-01)
                for _k, id in ipairs(g.ids or {}) do if id ~= "music" then all[#all + 1] = Notepaper.get(id) end end
                for _k, it in ipairs(g.items or {}) do all[#all + 1] = it end
                for _k, p in ipairs(all) do
                    local path
                    if p.create_only and p.id:sub(1, 8) == "planner:" then
                        -- a planner book (a note of many linked pages): its first page, made as the Kindle makes it
                        local Planner = require("gzreader_planner")
                        local b = Planner.BOOKS[p.id:sub(9)]
                        local doc = b and Planner.make(b.id, b.choices and b.choices(os.date("*t"))[1].arg or nil)
                        local pdf = E.out .. "/book.pdf"
                        if doc and doc:write(pdf) then
                            local h = require("gzreader_pdfmarkup").open(pdf)
                            path = E.out .. "/book-" .. b.id .. ".png"
                            if not (h and h.render(1, path, Notepaper.H)) then path = nil end
                            if h then h.close() end
                            os.remove(pdf)
                        end
                    else
                        path = p and Notepaper.path(p)
                    end
                    local entry = { ref = p.id, label = p.label, book = p.create_only or nil }
                    if path then
                        n = n + 1
                        entry.file = "pages/" .. n .. ".png"
                        if not copy(path, E.out .. "/" .. entry.file) then entry.file = nil end
                    end
                    group.items[#group.items + 1] = entry
                end
                if #group.items > 0 then tab.groups[#tab.groups + 1] = group end
            end
            out.tabs[#out.tabs + 1] = tab
        end
    end
    local f = io.open(E.out .. "/builtin.json", "w")
    f:write(JSON.encode(out))
    f:close()
    E.say("builtin papers: " .. n .. " pages written")
end, after = 1 }
return s
