-- Illustrated cards for Last Card and Property Sets. Match static/cardart.js.
local GC = require("gzreader_gamecolour")
local plates = require("gzreader_cardplates")
local _ = require("gettext")
local T = require("ffi/util").template
local Art = {}
local aliases = { Rose="Flower", Lily="Flower", Fern="Leaf", Ivy="Leaf" }
local emblems = {"Gem","Crown","Star","Leaf","Moon","Sun","Wave","Sail"}
local colors = {"#00665d","#964027","#244b87","#793865"}
local fmt, floor = string.format, math.floor
local function length(s) return select(2, s:gsub("[^\128-\191]", "")) end

local function path(d,fill,ink,width,transform)
    return fmt('<path d="%s" fill="%s" stroke="%s" stroke-width="%s" transform="%s"/>',
        d,fill,ink,width,transform or "translate(0 0)")
end
local function label(x,y,size,text,ink)
    local safe = text:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;")
    return fmt('<text x="%d" y="%d" fill="%s" font-size="%d">%s</text>',x,y,ink,size,safe)
end

-- District colours match the order of the rows in the score sheet.
Art.districts = {"#077b56","#1662ae","#c43340","#83419b"}
local function deed(title,suit,index,colour,hand)
    local rent = title=="Rent"
    local action = rent or title=="Bid"
    local black,white = colour and "#14181e" or "black", colour and "#fffefa" or "white"
    local band = colour and Art.districts[index] or "#333"
    if action then band=colour and (rent and "#cf243a" or "#f4af21") or "#aaa" end
    local value,banking = tonumber(hand.bank_value),hand.banking
    local card = {
        '<g font-family="sans-serif" stroke-linejoin="round">',
        fmt('<rect x="4" y="4" width="92" height="132" rx="4" fill="%s" stroke="%s" stroke-width="2"/>',white,black),
        label(value and 61 or 50,21,action and 14 or 11,action and _("ACTION") or _("PROPERTY"),black),
    }
    if action then
        card[#card+1]=path("M5 30H95V103H5Z",band,black,1.8)
        card[#card+1]=path("M5 40L95 30V58L5 68Z",white,black,2)
        card[#card+1]='<g transform="rotate(-6 50 49)">'..label(50,57,23,title:upper(),black)..'</g>'
    else
        card[#card+1]=path("M5 30H95V55H5Z",band,black,1.8)
        card[#card+1]=label(50,48,math.min(18,83/math.max(1,length(suit))),suit:upper(),white)
        card[#card+1]=label(50,73,18,title:upper(),black)
    end
    local fill = action and (colour and "#ffce45" or "#bbb") or band
    for i,d in ipairs(plates[title]) do
        card[#card+1]=path(d,({white,fill,"none"})[i],black,action and 3 or 2.6,
            action and "translate(31 65) scale(.63)" or banking and "translate(25 75) scale(.82)" or "translate(20 75)")
    end
    -- Only private hands can be banked. Older market games have no coin indices.
    if value then
        local coin = fmt('<circle cx="17" cy="17" r="10.5" fill="%s" stroke="%s" stroke-width="2"/>',
            banking and black or white,black)..label(17,23,17,tostring(value),banking and white or black)
        card[#card+1]=coin..'<g transform="rotate(180 50 70)">'..coin..'</g>'
    end
    local x=value and 38 or 50
    if banking and value then
        card[#card+1]=label(x,117,13,_("BANK"),black)..label(x,130,11,T(_("%1 COINS"),value),black)
    elseif action then
        local due=hand.rent and T(_("UP TO %1"),hand.rent) or _("COLLECT")
        card[#card+1]=label(x,117,13,rent and due or _("PAY 2"),black)
        card[#card+1]=label(x,130,11,rent and _("PER RIVAL") or _("OR BANK"),black)
    else
        card[#card+1]=path(value and "M10 114H68" or "M21 114H79","none",black,1.5)..label(x,129,12,_("1 POINT"),black)
    end
    card[#card+1]='</g>'
    return table.concat(card)
end

local function face(title, suit, suits, last, hand)
    local index, offset = 1, 0
    for i,name in ipairs(suits or {}) do
        if type(name)=="string" then
            if name==suit then index=i end
            offset=offset+length(name)
        end
    end
    local colour = GC.on()
    if not last and (title=="Home" or title=="Shop" or title=="Park" or title=="Rent" or title=="Bid") then
        return deed(title,suit,index,colour,hand or {})
    end
    local ink = colour and colors[index] or "#252525"
    local gold,cream,dark = colour and "#efb850" or "#bbb", colour and "#fffbec" or "white", "#171d29"
    local key = last and (aliases[suit] or suit) or title
    local plate = key~="figures" and plates[key] or plates[emblems[(index-1+offset)%#emblems+1]]
    local rank,power = title:match("^(%d+)%s*(.*)$")
    local figure = last and plates.figures[tonumber(rank)]
    if figure then
        local card = {
            '<g font-family="sans-serif" stroke-linejoin="round"><rect x="4" y="4" width="92" height="132" rx="5" fill="'..ink..'"/>',
            path("M4 81L25 110H4ZM96 33L75 4H96Z",cream,"none",0),
            path("M4 72L31 110M69 4L96 42","none",cream,2),
            path(figure,"none",cream,11,"translate(5 0) skewX(-6)"),
            label(16,25,20,rank,cream),
            path("M4 110H96V131Q96 136 91 136H9Q4 136 4 131Z",cream,"none",0),
            label(50,103,15,power:upper(),cream),
        }
        for i,d in ipairs(plate) do
            card[#card+1]=path(d,({ink,cream,"none"})[i],dark,3,"translate(6 112) scale(0.36)")
        end
        card[#card+1]=label(60,129,math.min(17,98/math.max(1,length(suit))),suit,dark)..'</g>'
        return table.concat(card)
    end
    local parts = {
        '<g stroke-linejoin="round"><rect x="4" y="4" width="92" height="132" rx="5" fill="'..ink..'"/>',
        path("M10 18Q18 18 18 10H82Q82 18 90 18V122Q82 122 82 130H18Q18 122 10 122Z","none",gold,1.5),
    }
    for i=0,23 do
        parts[#parts+1]=path("M47 25L50 16 53 25 50 29Z",i%2==1 and gold or cream,"none",0,"rotate(".. (i*15) .." 50 60)")
    end
    parts[#parts+1]=fmt('<circle cx="50" cy="60" r="34" fill="%s" stroke="%s" stroke-width="2"/><circle cx="50" cy="60" r="31" fill="none" stroke="%s" stroke-width="2"/>',cream,dark,gold)
    for i,d in ipairs(plate) do
        parts[#parts+1]=path(d,({ink,gold,"none"})[i],dark,2,"translate(23 33) scale(0.9)")
    end
    parts[#parts+1]=path("M7 7H93V27H7Z",ink,gold,1)..label(50,23,18,title,cream)
        ..path("M22 121H44L50 115 56 121H78L50 126Z",gold,"none",0)
    parts[#parts+1]=path("M3 91L16 95H84L97 91 94 103 97 115 84 111H16L3 115 6 103Z",cream,dark,1.7)
        ..label(50,109,math.min(17,95/math.max(1,length(suit))),suit,dark)..'</g>'
    return table.concat(parts)
end

function Art.draw(bb,x,y,w,h,title,suit,suits,last,hand)
    local width = math.min(w,floor(h/1.4))
    local height = floor(width*1.4)
    if width<28 then return false end
    return require("gzreader_tripolyboard").paint(bb,x+floor((w-width)/2),y+floor((h-height)/2),width,height,
        "100 140",face(title,suit,type(suits)=="table" and suits or {},last,hand))
end
Art.face = face
return Art
