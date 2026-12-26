-- Hit-test editable objects in scene units. Cache outlines for one eraser pass.
local Shapes = require("gzreader_drawshapes")
local Objects = {}

function Objects.sticker(sk, el)
    local cd = type(el.customData) == "table" and el.customData
    if cd and cd.gzSticker ~= nil then return cd.gzSticker == true end
    -- Older stamps have no tag. Check just the PNG header for the stamp renderer's
    -- two pixels per scene unit. Ordinary imported photos retain their own size.
    local file = sk.base and sk.base.files and sk.base.files[el.fileId]
    local url = file and file.dataURL
    local header = type(url) == "string" and url:sub(1,54):match("^data:image/png;base64,(.+)")
    local data = header and require("gzreader_b64").decode(header)
    if not data or #data < 24 or data:sub(1,8) ~= "\137PNG\r\n\26\n" then return false end
    local function size(i)
        local a,b,c,d = data:byte(i,i+3)
        return ((a*256+b)*256+c)*256+d
    end
    return math.abs(size(17)-2*(tonumber(el.width) or 0)) <= 1 and math.abs(size(21)-2*(tonumber(el.height) or 0)) <= 1
end

local function target(sk, el, text)
    if el.locked or el.isDeleted then return end
    local box = text or (el.type == "image" and Objects.sticker(sk, el))
    local closed = el.type == "ellipse" or el.type == "rectangle" or el.type == "diamond"
    local line = el.type == "line" or el.type == "arrow"
    if not (box or closed or line) or Shapes.isNote(el) then return end
    local x0,y0,x1,y1 = Shapes.box(el)
    local t = { el=el, text=text, x0=x0, y0=y0, x1=x1, y1=y1 }
    if not box then
        t.width = (tonumber(el.strokeWidth) or 1)/2
        t.path = closed and Shapes.outline(el) or Shapes.path(el)
        t.fill = closed and Shapes.filled(el)
        t.heads = line and Shapes.heads(el) or {}
        local function extend(x,y)
            t.x0,t.y0 = math.min(t.x0,x),math.min(t.y0,y)
            t.x1,t.y1 = math.max(t.x1,x),math.max(t.y1,y)
        end
        for _,p in ipairs(t.path) do extend(p[1],p[2]) end
        for _,h in ipairs(t.heads) do extend(h[3],h[4]); extend(h[5],h[6]) end
    end
    return t
end

local function hit(t, x, y, radius, distance)
    local r = radius + (t.width or 0)
    if x<t.x0-r or y<t.y0-r or x>t.x1+r or y>t.y1+r then return false end
    if not t.path or (t.fill and require("gzreader_lasso").inside(t.path,x,y)) then return true end
    for j=2,#t.path do
        local a,b = t.path[j-1],t.path[j]
        if distance(x,y,a[1],a[2],b[1],b[2]) <= r then return true end
    end
    for _,h in ipairs(t.heads) do
        if distance(x,y,h[1],h[2],h[3],h[4]) <= r or distance(x,y,h[1],h[2],h[5],h[6]) <= r then return true end
    end
    return false
end

function Objects.erase(sk, c, from, cx, cy, out)
    if not c.targets then
        c.targets = {}
        for _,el in ipairs(sk.texts) do
            if not sk.text_gone[el] then c.targets[#c.targets+1] = target(sk,el,true) end
        end
        for _,el in ipairs(sk.locked) do c.targets[#c.targets+1] = target(sk,el,false) end
    end
    if #c.targets == 0 then return end
    local radius = sk:radius(sk.eraser_width or 4)
    local dx,dy = cx-from[1],cy-from[2]
    local steps = math.max(1,math.ceil(math.max(math.abs(dx),math.abs(dy))/math.max(1,radius)))
    for k=1,steps do
        if #c.targets == 0 then break end
        local x,y = sk:toScene(from[1]+dx*k/steps,from[2]+dy*k/steps)
        for i=#c.targets,1,-1 do
            local t = c.targets[i]
            if hit(t,x,y,radius/sk.per_unit,sk.distToSegment) then
                table.remove(c.targets,i)
                if t.text then
                    sk.text_gone[t.el] = true
                    c.texts[#c.texts+1] = t.el
                else
                    -- Keep base.elements in order. Sketch:scene filters it against sk.locked.
                    for j,el in ipairs(sk.locked) do
                        if el == t.el then
                            c.objects[#c.objects+1] = { index=j, el=table.remove(sk.locked,j) }
                            break
                        end
                    end
                end
                if sk.selection then sk.selection=nil; out.sel_changed=true end
                out.redraw,out.objects = true,true
                out.erased = (out.erased or 0)+1
            end
        end
    end
end

return Objects
