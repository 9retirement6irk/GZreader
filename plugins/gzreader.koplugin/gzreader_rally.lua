-- Last Card. Draw one vector table, but keep each action in the normal
-- touch and five-way target list. Only public counts appear at other seats.
local Art = require("gzreader_cardart")
local Board = require("gzreader_tripolyboard")
local GC = require("gzreader_gamecolour")
local _ = require("gettext")
local T = require("ffi/util").template
local floor, min, max = math.floor, math.min, math.max
local Rally = {}

local animals = {
    "M5 6L15 12H25L35 6 31 27 20 35 9 27Z",
    "M6 9L20 14 34 9V22A14 14 0 0 1 6 22Z",
    "M12 17Q4 -2 14 4L20 15 26 4Q36 -2 28 17Q40 34 20 35Q0 34 12 17",
}
local badges = {"#e57940","#80b3dc","#c895d4","#60c69e","#ffce63","#fa8491"}
local function safe(str,limit)
    local name = tostring(str or ""):gsub("[%c]"," ")
    local at = 0
    for i in name:gmatch("()[^\128-\191]") do
        at=at+1
        if at>limit then name=name:sub(1,i-1).."…"; break end
    end
    return (name:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"))
end

function Rally.draw(p,y,bottom)
    local page,v,cards = p.page,p.v,p.handArea.cards
    local colour = GC.on()
    local gold = colour and "#ffda59" or "white"
    local ink = "#15141b"
    local parts = {}
    local function add(str,...) parts[#parts+1]=string.format(str,...) end
    local function rect(x,top,w,h,r,fill,stroke,thick)
        add('<rect x="%g" y="%g" width="%g" height="%g" rx="%g" fill="%s" stroke="%s" stroke-width="%g"/>',
            x,top,w,h,r,fill,stroke or "none",thick or 0)
    end
    local function text(x,cy,size,label,fill,limit)
        add('<text x="%g" y="%g" font-size="%g" fill="%s">%s</text>',x,cy,size,fill,safe(label,limit))
    end
    local function group(x,cy,angle,scale)
        add('<g transform="translate(%g %g) rotate(%g) scale(%g)">',x,cy,angle,scale)
    end
    local function back(x,cy,angle,scale,live)
        group(x,cy,angle,scale)
        rect(-50,-70,100,140,8,"white",live and gold or ink,live and 7 or 2)
        rect(-45,-65,90,130,5,colour and "#202d46" or "#222")
        for i=-2,2 do
            add('<path d="M-44 %dL44 %d" stroke="#555e70" stroke-width="2"/>',i*18-26,i*18+26)
        end
        add('<path d="M0 -43L39 0 0 43 -39 0Z" stroke="white" stroke-width="2" fill="%s"/>',colour and "#c62e23" or "#444")
        text(0,11,32,"LC","white",2)
        add('</g>')
    end
    local function face(c,cx,cy,w,angle,live)
        group(cx,cy,angle,w/100)
        rect(-50,-70,100,140,7,"white",live and gold or ink,live and 7 or 2)
        add('<g transform="translate(-50 -70)">%s</g>',Art.face(tostring(c.t or ""),tostring(c.suit or ""),p.suits or {},true))
        if live then
            rect(24,-80,30,30,15,gold,ink,2)
            add('<path d="M30 -65L37 -58 48 -72" fill="none" stroke="black" stroke-width="4"/>')
        end
        add('</g>')
    end

    local cols = #cards<=5 and 5 or #cards<=12 and 6 or 7
    local rows = max(1,math.ceil(#cards/cols))
    -- Compress the table above multi-row hands. Very large hands use the compact grid.
    local height = 490+(rows==1 and 198 or rows*140+24)
    local scale = min(p.w/600,(bottom-y)/height)
    local width,h = floor(600*scale),floor(height*scale)
    local x = p.x+floor((p.w-width)/2)
    if rows>3 or scale<p.scale*.65 then return false end
    local targets = {}
    local function target(key,cx,cy,w,bh,fn)
        targets[#targets+1]={key,x+floor((cx-w/2)*scale),y+floor((cy-bh/2)*scale),floor(w*scale),floor(bh*scale),fn}
    end
    rect(0,0,600,height,0,colour and "#bd202a" or "#494949")
    for i=1,38 do
        add('<path transform="translate(300 263) rotate(%g)" d="M-25 -570L0 -%d 33 -550Z" fill="%s"/>',
            i*360/38,155+i%5*37,colour and (i%2==1 and "#92192a" or "#ac1823") or "#373737")
    end
    add('<g transform="translate(120 124)%s">',p.a.backwards and " translate(360 0) scale(-1 1)" or "")
    for _,angle in ipairs({0,180}) do
        add('<path transform="rotate(%d 180 145)" fill="%s" d="M18 119C44 -5 257 -34 331 83L351 66 340 127 282 103 307 94C256 -3 63 2 18 119Z"/>',angle,gold)
    end
    add('</g>')
    local seats,me = v.seats,(tonumber(v.me) or 0)+1
    local total = #seats-1
    local sides = total>=3
    local across = sides and total-2 or total
    local turn = v.state=="over" and _("Game over") or _("Your turn")
    for i=1,total do
        local id=(me+i-1)%#seats+1
        local s=seats[id]
        local side=sides and (i==1 or i==total)
        local sx=side and (i==1 and 82 or 518) or (i-(sides and 1 or 0)-.5)*600/across
        local sy=side and 120 or 33
        local count=tonumber(tostring(s.text or ""):match("^%d+")) or 0
        local n=s.out and 0 or min(count,5)
        for j=1,n do
            local d=j-(n+1)/2
            back(side and (i==1 and 55 or 545)+d*5 or sx+d*24,side and 232+d*22 or 87+d*d,
                (side and (i==1 and 75 or -75) or 0)+d*6,.51)
        end
        if s.turn and v.state~="over" then turn=T(_("%1’s turn"),s.name) end
        local fg=s.turn and ink or "white"
        rect(sx-78,sy-22,156,44,22,s.turn and gold or ink,"white",2)
        group(sx-75,sy-19,0,.95)
        rect(0,0,40,40,20,badges[id] or gold)
        add('<path d="%s" fill="#fff6dc" stroke="black" stroke-width="2"/>',animals[(id-1)%3+1])
        add('<path d="M14 19V22M26 19V22M18 26H22L20 28Z" stroke="black" stroke-width="3"/></g>')
        text(sx,sy+6,#s.name>6 and 13 or 17,s.name,fg,8)
        rect(sx+40,sy-16,32,32,16,"white")
        text(sx+56,sy+6,17,s.out and "–" or count,ink,2)
    end
    local draw
    for _,b in ipairs(v.buttons) do if b.id=="draw" and b.label~="Pass" then draw=b end end
    for i=3,0,-1 do back(230+i,265+i*3,-9,.91,i==0 and draw) end
    if draw then target("stock",230,265,98,134,function() return page:press(draw) end) end
    face(p.a.cards[1],360,265,105,9)
    group(300,418,-3,1)
    local tw=min(510,max(192,#turn*14+32))
    rect(-tw/2,-22,tw,44,5,gold,ink,3)
    text(0,8,23,turn,ink,28)
    add('</g>')
    text(300,474,22,v.status,"white",38)
    rect(0,490,600,height-490,0,colour and "#72152a" or "#282828")
    local cw=rows==1 and (cols==5 and 96 or 83) or 78
    local step=560/cols
    for i,c in ipairs(cards) do
        local row=floor((i-1)/cols)
        local d=(i-1)%cols-(min(cols,#cards-row*cols)-1)/2
        local act=type(c.act)=="string" and c.act
        local cx=300+d*step
        local cy=rows==1 and 582+d*d*4 or 574+row*140
        if act then
            cy=cy-12
            target("act:"..act,cx,cy,step,cw*1.42,function() return page:act(act) end)
        end
        face(c,cx,cy,cw,rows==1 and d*5 or 0,act)
    end
    text(300,height-6,16,T(_("You · %1"),#cards),"white",24)
    if not Board.paint(p.bb,x,y,width,h,"600 "..height,table.concat(parts)) then return false end
    for _,t in ipairs(targets) do
        page.prefer_first=page.prefer_first or t[1]
        page:target(unpack(t))
    end
    return true
end
return Rally
