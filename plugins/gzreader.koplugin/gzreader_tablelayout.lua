-- The three themed Kindle tables. Keep actions and eligibility on the
-- table view, so a computer game and a Hub game use the same controls.
local Layout = {}
local BB = require("ffi/blitbuffer")
local GC = require("gzreader_gamecolour")
local Font = require("ui/font")
local Screen = require("device").screen
local UI = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template
local black, white = BB.COLOR_BLACK, BB.COLOR_WHITE
local floor, min, max = math.floor, math.min, math.max

-- Hub table cells contain marks (HHS). Offline tables give the three counts.
function Layout.counts(text)
    local h,s,p = text:match("^(%d+) / (%d+) / (%d+)$")
    if h then return {tonumber(h),tonumber(s),tonumber(p)} end
    local counts = {}
    for i,letter in ipairs({"H","S","P"}) do
        local _, n = text:gsub(letter, "")
        counts[i] = n
    end
    return counts
end

function Layout.offer(track, buttons)
    local mine = tonumber(track.mine)
    local player = mine and track.players and track.players[mine+1]
    if not player or not tonumber(player.at) or not tonumber(player.cash) then return end
    local space = track.spaces[player.at+1]
    if not space or not tonumber(space.p) then return end
    for _i,b in ipairs(buttons) do
        if b.id=="buy" then
            local money = track.money or "$"
            return {space=space, at=player.at, price=money..space.p, after=money..(player.cash-space.p),
                rent=space.base_rent or (space.k=="place" and money..floor(space.p/2) or nil)}
        end
    end
end

-- Line art on a 20-unit square, legible on a monochrome panel.
local paths = {
    Reef={{10,19,10,2},{4,6,4,11,10,14,16,11,16,5},{1,9,1,12,6,16,14,16,19,12,19,9},{5,19,15,19}},
    Shell={{7,18,1,9,2,5,6,4,10,2,14,4,18,5,19,9,13,18,7,18},{6,4,9,17},{10,2,10,17},{14,4,11,17}},
    Wave={{1,14,4,13,9,5,12,3,16,3,19,6,15,6,13,8,13,11,16,13,19,13},{1,17,5,17,10,14,15,17,19,16}},
    Sail={{10,13,10,1,3,13,10,13},{13,5,17,13,13,13,13,5},{1,16,19,16,16,19,4,19,1,16}},
    Home={{1,10,10,2,19,10},{4,8,4,18,8,18,8,12,12,12,12,18,16,18,16,8}},
    Shop={{1,9,4,3,16,3,19,9,1,9},{3,9,3,18,17,18,17,9},{7,18,7,13,12,13,12,18},{7,4,6,9},{13,4,14,9}},
    Park={{4,18,16,18},{10,18,10,11},{6,14,2,11,4,7,7,6,8,3,12,3,14,7,17,7,18,11,15,14,6,14}},
    Bid={{3,14,12,5},{7,4,10,1,17,8,14,11,7,4},{8,18,18,18},{10,15,16,15}},
    check={{4,10,8,14,16,6}},
    close={{5,5,15,15},{15,5,5,15}},
    person={{3,17,5,13,10,12,15,13,17,17,3,17}},
    computer={{2,3,18,3,18,14,2,14,2,3},{10,14,10,18},{6,18,14,18}},
    deed={{4,2,16,2,16,18,4,18,4,2},{7,6,13,6},{7,10,13,10},{7,14,11,14}},
    card={{5,1,16,1,16,17,5,17,5,1},{2,5,2,19,13,19},{8,9,11,6,14,9,11,12,8,9}},
}
local function icon(bb, name, x, y, d, ink)
    local r = max(1,floor(d/30))
    for _i,path in ipairs(paths[name] or {}) do
        for i=3,#path,2 do
            local ax,ay,dx,dy = path[i-2],path[i-1],path[i]-path[i-2],path[i+1]-path[i-1]
            local n = max(1,math.ceil(max(math.abs(dx),math.abs(dy))*d/20/r))
            for k=0,n do
                GC.disc(bb, floor(x+(ax+dx*k/n)*d/20),floor(y+(ay+dy*k/n)*d/20),r,ink)
            end
        end
    end
    if name=="person" then GC.disc(bb,x+floor(d/2),y+floor(d*.32),floor(d*.17),ink,r*2) end
end

local function viewer(title, text)
    UI:show(require("ui/widget/textviewer"):new{title=title,text=text,justified=false})
    return true
end

local function more(page)
    local menu
    local function option(label, run)
        return {{text=label, callback=function() UI:close(menu); run(page) end}}
    end
    menu=require("ui/widget/buttondialog"):new{buttons={
        option(_("Rules"),page.rules), option(page:mayGiveUp() and _("Leave") or _("Close"),page.leave)}}
    UI:show(menu)
    return true
end

local Paint = {}
Paint.__index = Paint

function Paint:u(n) return floor(n*self.scale+0.5) end

-- Coordinates are in pixels. Anchor text at its vertical middle.
function Paint:label(str,x,cy,width,size,align,ink,font)
    local face = Font:getFace(font or "smallinfofontbold",max(6,floor(size*160/Screen:getDPI()+0.5)))
    if font=="cfont" then
        -- Fit long themed names such as Alpha Spaceport in the board centre.
        local probe = require("ui/widget/textwidget"):new{text=tostring(str or ""),face=face}
        local wide = probe:getSize().w
        probe:free()
        if wide>width then
            face=Font:getFace(font,max(8,floor(size*160/Screen:getDPI()*width/wide*.97)))
        end
    end
    local t = self.page:text(tostring(str or ""),face,max(1,floor(width)),ink or black)
    local w,h = t:getSize().w,t:getSize().h
    t:paintTo(self.bb,floor(x+(width-w)*(align or 0.5)),floor(cy-h/2))
    return w
end

function Paint:section(y, title, tail)
    local a = self:label(title,self.x,y,self.w*.52,self:u(15),0)
    local b = self:label(tail,self.x+self.w*.52,y,self.w*.48,self:u(16),1)
    local pad = self:u(14)
    if self.w > a+b+2*pad then self.bb:paintRect(self.x+a+pad,y,self.w-a-b-pad*2,self.thin,self.grey) end
end

function Paint:badge(name,x,cy,d,active)
    local cx = x+floor(d/2)
    GC.disc(self.bb,cx,cy,floor(d/2),black,not active and self.thin or nil)
    icon(self.bb,name,x+floor(d*.15),cy-floor(d*.35),floor(d*.7),active and white or black)
end

function Paint:header(y)
    local x,w,bb = self.x,self.w,self.bb
    local d = self:u(35)
    bb:paintRoundedRect(x,y,d,d,black,self:u(7))
    icon(bb,self.kind=="lastcard" and "card" or self.kind=="propertysets" and "Home" or "deed",
        x+self:u(5),y+self:u(5),d-self:u(10),white)
    self:label(self.v.title,x+d+self.gap,y+floor(d/2),w*.52,self:u(26),0,nil,"cfont")
    local right = x+w
    if self.page.touch then
        right = right-d
        GC.disc(bb,right+floor(d/2),y+floor(d/2),floor(d/2),black,self.thin)
        icon(bb,"close",right,y,d,black)
        self.page.close = {x=right-self.origin-self.gap,y=0,w=d+2*self.gap,h=d+self:u(24)}
        right = right-self.gap
    end
    local practice = self.page.room.practice
    local theme = practice and require("gzreader_tablethemes").names[self.kind][practice.theme] or self.a.theme
    if type(theme)=="string" then self:label(theme,x+w*.62,y+floor(d/2),right-x-w*.62,self:u(16),1) end
    y = y+d+self:u(12)
    bb:paintRect(x,y,w,self.thick,black)
    y = y+self:u(15)
    local seats = self.v.seats or {}
    local cols = #seats<=2 and 2 or 3
    local sw = floor((w-(cols-1)*self.gap)/cols)
    local sh = self:u(cols==2 and 48 or 37)
    for i,s in ipairs(seats) do
        local sx,sy = x+(i-1)%cols*(sw+self.gap),y+floor((i-1)/cols)*(sh+self.gap)
        local cy = sy+floor(sh/2)
        bb:paintBorder(sx,sy,sw,sh,s.turn and self.thick or self.thin,s.turn and black or self.grey,self:u(10))
        local pad = self:u(10)
        if cols==2 then
            self:badge(practice and not s.me and "computer" or "person",sx+pad,cy,self:u(28),s.turn)
            pad = pad+self:u(37)
        end
        local score = s.out and _("Out") or tostring(s.text or "")
        if cols==2 and not s.out and tonumber(score) then
            if self.kind=="lastcard" then score=score..(score=="1" and _(" card") or _(" cards"))
            elseif self.kind=="propertysets" then score=score..(score=="1" and _(" pt") or _(" pts")) end
        end
        local width = sw-pad-self.gap
        local size = self:u(cols==2 and 17 or 14)
        local used = self:label(score,sx+pad+width*.48,cy,width*.52,size,1)
        local name = s.me and _("You") or s.name
        if self.kind=="propertysets" and #seats>3 then name=i.." · "..name end
        self:label(name,sx+pad,cy,width-used-self.gap,size,0)
    end
    return y+math.ceil(#seats/cols)*(sh+self.gap)+self:u(5)
end

function Paint:message(y, text)
    if not text or text=="" then return y end
    local h=self:u(39)
    self.bb:paintRoundedRect(self.x,y,self.w,h,self.light,self:u(8))
    local log = self.screen.said(self.v)
    local pad = self:u(12)
    self:label(text,self.x+pad,y+floor(h/2),self.w-2*pad,self:u(16),0)
    if log then
        self:label("›",self.x+self.w-pad,y+floor(h/2),pad,self:u(20))
        self.page:target("said",self.x,y,self.w,h,function() return self.page:happened() end)
    end
    return y+h+self.gap
end

function Paint:buttons(bottom)
    local page,items = self.page,{}
    local function add(key,label,run,main)
        items[#items+1] = {key=key,label=label,run=run,main=main}
    end
    for _i,b in ipairs(self.v.buttons or {}) do
        local label = b.label
        if self.offer and b.id=="buy" then label=T(_("Buy %1"),self.offer.price)
        elseif self.offer and b.id=="pass" then label=_("Pass") end
        add("btn:"..b.id,label,function() return page:press(b) end,b.main or b.id=="buy" or b.id=="bank" or b.id=="roll")
    end
    if self.kind=="propertylane" then
        local pick = page:trackPick(self.a)
        local at = pick.at or tonumber(self.a.focus)
        local sp = at and self.a.spaces[at+1]
        if sp then
            add("deed",_("Deed"),function()
                local lines = table.concat(sp.lines or {},"\n")
                if type(sp.st)=="string" then lines=sp.st.."\n"..lines end
                return viewer(sp.t,lines)
            end)
        end
        add("more",_("More…"),function() return more(page) end)
    else
        add("rules",_("Rules"),function() return page:rules() end)
        if self.kind=="lastcard" and #items<=2 then
            add("effects",_("Card effects"),function()
                return viewer(_("Card effects"),_("1   Skip the next player.\n\n3   Reverse direction. With two players this skips a turn.\n\n5   Give the next player two cards.\n\n7   Play on any card and choose the next suit."))
            end)
        end
        add("leave",page:mayGiveUp() and _("Leave") or _("Close"),function() return page:leave() end)
    end
    local h = self:u(48)
    local y = bottom-h
    local w = floor((self.w-(#items-1)*self.gap)/#items)
    for i,b in ipairs(items) do
        local x = self.x+(i-1)*(w+self.gap)
        if b.main then self.bb:paintRoundedRect(x,y,w,h,black,self.gap)
        else self.bb:paintBorder(x,y,w,h,self.thin,black,self.gap) end
        self:label(b.label,x+self.gap/2,y+h/2,w-self.gap,self:u(#items>4 and 15 or 17),nil,b.main and white or black)
        page:target(b.key,x,y,w,h,b.run)
    end
    if page.keys then self:label(_("5-way to choose  ·  Press to play  ·  Back to close"),self.x,bottom+self:u(14),self.w,self:u(13)) end
    return y-self:u(14)
end

function Paint:symbol(name,cx,cy,d,ink)
    if name=="Rent" then
        GC.disc(self.bb,cx,cy,floor(d/2),ink,max(1,floor(d*.06)))
        self:label("$",cx-d/2,cy,d,d*.65,nil,ink)
    elseif paths[name] then
        icon(self.bb,name,cx-floor(d/2),cy-floor(d/2),d,ink)
    else
        -- Other themes and custom suits always keep their full name below.
        GC.disc(self.bb,cx,cy,floor(d/2),ink,max(1,floor(d*.05)))
        self:label(name:match("^%a") or "•",cx-d/2,cy,d,d*.56,nil,ink)
    end
end

function Paint:card(c,x,y,w,h,top)
    local bb,rad = self.bb,min(self.gap,floor(h/6))
    local action = type(c.act)=="string" and c.act
    local ink = (action or top) and black or BB.gray(.68)
    local pad = min(self.gap,floor(w/9))
    if action then
        self.page.prefer_first = self.page.prefer_first or "act:"..action
        self.page:target("act:"..action,x,y,w,h,function() return self.page:act(action) end)
    end
    if top or action then
        bb:paintRoundedRect(x,y+self.thick*2,w,h,black,rad)
        bb:paintRoundedRect(x,y,w,h,white,rad)
        bb:paintBorder(x,y,w,h,self.thick,black,rad)
    else
        bb:paintRoundedRect(x,y,w,h,self.light,rad)
        local dash = max(2,self:u(5))
        for dx=rad,w-rad-dash,dash*2 do
            bb:paintRect(x+dx,y,dash,self.thin,self.grey)
            bb:paintRect(x+dx,y+h-self.thin,dash,self.thin,self.grey)
        end
        for dy=rad,h-rad-dash,dash*2 do
            bb:paintRect(x,y+dy,self.thin,dash,self.grey)
            bb:paintRect(x+w-self.thin,y+dy,self.thin,dash,self.grey)
        end
    end
    local name,suit = tostring(c.t or ""),tostring(c.suit or "")
    local rank,effect = name:match("^(%d+) (.+)$")
    local last = self.kind=="lastcard"
    local special = name=="Rent" or name=="Bid"
    local cx = x+floor(w/2)
    if h < self:u(74) then
        self:label(name,x+pad,y+h*.3,w-2*pad,min(h*.33,self:u(17)),nil,ink)
        self:label(suit,x+pad,y+h*.71,w-2*pad,min(h*.27,self:u(15)),nil,ink)
        return
    end
    if last then
        self:label(rank or name,x+pad,y+h*.15,w/2,min(h*.19,w*.27),0,ink)
        if action then
            local d=min(floor(h*.16),floor(w*.23))
            GC.disc(bb,x+w-pad-floor(d/2),y+floor(h*.15),floor(d/2),black)
            icon(bb,"check",x+w-pad-d,y+floor(h*.15-d/2),d,white)
        end
    elseif special then
        bb:paintRoundedRect(x+pad,y+pad,w-2*pad,floor(h*.17),ink,self:u(4))
        self:label(name,x+pad,y+pad+h*.085,w-2*pad,min(h*.13,self:u(18)),nil,white)
    end
    self:symbol(last and suit or name,cx,y+floor(h*(last and .46 or .48)),floor(min(w*.51,h*.32)),ink)
    self:label(suit,x+self.thin,y+h*(effect and .75 or .816),w-2*self.thin,min(h*.14,w*.19),nil,ink)
    if effect then self:label(effect:upper(),x,y+h*.9,w,min(h*.091,w*.13),nil,ink) end
end

function Paint:hand(y,bottom,cards,cols)
    local rows = max(1,math.ceil(#cards/cols))
    local w = floor((self.w-(cols-1)*self.gap)/cols)
    local h = floor((bottom-y-(rows-1)*self.gap)/rows)
    for i,c in ipairs(cards) do
        local row = floor((i-1)/cols)
        local used = min(cols,#cards-row*cols)
        local x = self.x+floor((cols-used)*(w+self.gap)/2)+(i-1)%cols*(w+self.gap)
        self:card(c,x,y+row*(h+self.gap),w,h)
    end
end

function Paint:lastCard(y,bottom)
    local cards, count = self.handArea.cards,0
    for _i,c in ipairs(cards) do if type(c.act)=="string" then count=count+1 end end
    y = self:message(y,self.note)
    local cols = #cards>20 and 8 or #cards>10 and 6 or 5
    local rows = max(1,math.ceil(#cards/cols))
    local space = bottom-y
    local hint = count>0 and rows<3 and self:u(39) or 0
    local field = floor(min(space*.64, max(space*.27,space-self:u(46)-hint-rows*self:u(144))))
    local bb,x,w = self.bb,self.x,self.w
    bb:paintRoundedRect(x,y,w,field,self.light,self:u(16))
    self:label(self.v.status,x+self.gap,y+field*.116,w-2*self.gap,min(self:u(30),field*.145),nil,nil,"cfont")
    local h = floor(min(field*.665,w*.5))
    local cw = floor(h*.74)
    self:card(self.a.cards[1],x+floor((w-cw)/2),y+floor(field*.23),cw,h,true)
    y = y+field
    self:section(y+self:u(24),_("YOUR HAND"),T(_("%1 playable"),count))
    self:hand(y+self:u(44),bottom-hint,cards,cols)
    if hint>0 then self:label(_("Choose a marked card to play."),x,bottom-hint*.36,w,self:u(16)) end
end

function Paint:sets(y,bottom)
    local sheet,x,w,bb = self.sheet,self.x,self.w,self.bb
    local rows,cols = sheet.rows,sheet.cols
    self:section(y+self:u(14),_("DISTRICTS"),self.v.status)
    y=y+self:u(42)
    local notice = self.note
    if notice=="" and self.page.room.practice and self.v.areas[2].t~="Home / Shop / Park" then notice=self.v.areas[2].t end
    local h = bottom-y-self:u(48)-floor(min(self:u(167),(bottom-y)*.315))-(notice~="" and self:u(39) or 0)
    local label = floor(w*(#cols>3 and .19 or .30))
    local col = floor((w-label)/#cols)
    local rh = floor(h/6)
    bb:paintBorder(x,y,w,h,self.thin,black,self.gap)
    for row=0,5 do
        local cy = y+floor((row+.5)*rh)
        local r = rows[row]
        local pad = self.gap
        if row>0 then
            bb:paintRect(x+pad,y+row*rh,w-2*pad,self.thin,row==1 and black or self.grey)
            if #cols<=3 and row<=4 then
                self:symbol(r.t,x+pad+self:u(12),cy,min(self:u(24),floor(rh*.66)),black)
                pad=pad+self:u(32)
            end
        end
        self:label(r and r.t or _("District"),x+pad,cy,label-pad,self:u(17),0)
        for i,c in ipairs(cols) do
            local left=x+label+(i-1)*col
            if row==0 or row==5 then
                local text=row==0 and (c.me and _("You") or c.t) or r.cells[i].t
                if row==0 and #cols>3 then text=tostring(i) end
                self:label(text,left,cy,col,self:u(17))
            else
                local counts = Layout.counts(tostring(r.cells[i].t))
                local d = min(self:u(32),floor(rh*.68),floor(col*.276))
                local gap = floor(d*.14)
                for k,name in ipairs({"Home","Shop","Park"}) do
                    local n = counts[k]
                    local bx,by = left+floor((col-d)/2)+(k-2)*(d+gap),cy-floor(d/2)
                    bb:paintRoundedRect(bx,by,d,d,n>0 and black or self.light,floor(d/5))
                    if d>=self:u(23) then
                        self:symbol(name,bx+floor(d/2),cy,floor(d*.68),n>0 and white or self.grey)
                    else
                        self:label(name:sub(1,1),bx,cy,d,d*.65,nil,n>0 and white or self.grey)
                    end
                    if n>1 then
                        local rad = max(4,floor(d*.31))
                        GC.disc(bb,bx+d-1,by+1,rad,white)
                        GC.disc(bb,bx+d-1,by+1,rad,black,self.thin)
                        self:label(n,bx+d-rad-1,by+1,rad*2,rad*1.25)
                    end
                end
            end
        end
    end
    y = self:message(y+h+self.gap,notice)
    self:section(y+self:u(11),self.banking and _("BANK A CARD") or _("PLAY A CARD"),_("Home + Shop + Park = set"))
    self:hand(y+self:u(34),bottom,self.handArea.cards,4)
end

function Paint:centre(x,y,w,h,sp)
    local bb,sale = self.bb,self.offer
    local dice = self.a.dice
    if type(dice)=="table" and tonumber(dice[1]) and tonumber(dice[2]) then
        local d = floor(h*.104)
        for i=1,2 do
            local dx,dy = x+floor(w*.225)+(i-1)*floor(d*1.25), y+floor(h*.073)
            bb:paintBorder(dx,dy,d,d,self.thick,black,floor(d*.15))
            for _i,p in ipairs(self.screen.PIPS[dice[i]] or {}) do
                GC.disc(bb,dx+floor(d*((p-1)%3+1)/4),dy+floor(d*(floor((p-1)/3)+1)/4),floor(d*.081),black)
            end
        end
        self:label(T(_("You rolled %1"),dice[1]+dice[2]),x+w*.5,y+h*.126,w*.46,h*.062,0)
    end
    if not sale then
        local first = not self.a.dice
        self:symbol(first and "deed" or "Home",x+floor(w/2),y+floor(h*.34),floor(h*.19),black)
        self:label(first and _("Property Lane") or sp.t,x,y+h*.565,w,h*.11,nil,nil,"cfont")
        self:label(first and _("Roll the dice to start.") or table.concat(sp.lines or {},"  ·  "),x,y+h*.72,w,h*.058)
        self:label(_("Select any space to see its deed."),x,y+h*.875,w,h*.05)
        return
    end
    local name = tostring(sale.space.t)
    self:symbol(name:match("^%S+") or "deed",x+floor(w/2),y+floor(h*.338),floor(h*.17),black)
    self:label(_("FOR SALE"),x,y+h*.52,w,h*.055)
    self:label(name,x,y+h*.647,w,h*.118,nil,nil,"cfont")
    bb:paintRect(x+floor(w*.08),y+floor(h*.76),floor(w*.84),self.thin,black)
    bb:paintRect(x+floor(w/2),y+floor(h*.79),self.thin,floor(h*.19),black)
    for i,v in ipairs({sale.price,sale.rent or _("See deed")}) do
        local left=x+(i-1)*w/2
        self:label(i==1 and _("Price") or _("Base rent"),left,y+h*.827,w/2,h*.054)
        self:label(v,left,y+h*.922,w/2,h*.087)
    end
end

function Paint:lane(y,bottom)
    local track, sale, page = self.a,self.offer,self.page
    local summary = self.v.areas[2]
    local round = track.round_label or (summary and tostring(summary.t):match("^[^.]+")) or ""
    local quick = page.room.practice and self.v.state=="playing"
    self:section(y+self:u(13),round:upper(),(quick or sale) and _("Your turn") or _("PROPERTY LANE"))
    y=y+self:u(35)
    if not sale and not quick then
        local box=page:box(self.v.status or "",Font:getFace("smallinfofontbold",max(9,floor(self:u(16)*160/Screen:getDPI()))),self.w,self:u(66))
        box:paintTo(self.bb,self.x,y)
        y=y+box:getSize().h+self.gap
    end
    y=self:message(y,self.note)
    if sale then
        local h = self:u(46)
        bottom = bottom-h
        self.bb:paintBorder(self.x,bottom,self.w,h,self.thin,black,self.gap)
        self:label(_("Cash after purchase"),self.x+self.gap,bottom+h/2,self.w*.65,self:u(17),0)
        self:label(sale.after,self.x+self.w*.65,bottom+h/2,self.w*.35-self.gap,self:u(20),1)
        bottom = bottom-self.gap
    end
    local labels={}
    for i,s in ipairs(self.v.seats) do
        labels[i] = tostring(track.marks[i] or "").." · "..(s.me and _("You") or s.name)
    end
    local cols = min(3,max(1,#labels))
    local col = floor(self.w/cols)
    local rows = math.ceil(#labels/cols)
    for i,name in ipairs(labels) do
        local cy=bottom-self:u(14)-(rows-1-floor((i-1)/cols))*self:u(22)
        self:label(name,self.x+(i-1)%cols*col,cy,col,self:u(15))
    end
    local room = bottom-self:u(36)-(rows-1)*self:u(22)-y
    page.lanePanel = (sale or quick) and self
    self.screen.AREAS.track.draw(page,self.bb,track,self.x,y,self.w,room)
    page.lanePanel = nil
end

-- Only replace the play layout when all its parts are present. Set-up,
-- older market games and unfamiliar views keep the generic table.
function Layout.draw(screen,page,bb,x,y,w,h,v)
    local kind = page.room.kind
    local a = v.areas and v.areas[1]
    if not a or not v.seats or not v.buttons or w>h then return false end
    local p=setmetatable({screen=screen,page=page,bb=bb,kind=kind,v=v,a=a,origin=x,
        scale=min(w/600,h/800),light=BB.gray(.065),grey=BB.gray(.38)},Paint)
    if kind=="lastcard" then
        p.handArea=v.areas[3]
        if a.id~="discard" or not a.cards[1] or not p.handArea or not p.handArea.cards then return false end
    elseif kind=="propertysets" then
        p.sheet,p.handArea=v.areas[3],a
        if not a.cards or not p.sheet or not p.sheet.rows or not p.sheet.rows[5] or p.sheet.rows[5].t~="Coins" then return false end
        for _i,b in ipairs(v.buttons) do if b.id=="bank" and b.label=="Cancel" then p.banking=true end end
    elseif kind=="propertylane" and a.type=="track" and a.marks then
        p.offer=Layout.offer(a,v.buttons)
    else return false end
    p.x,p.w,p.gap=x+p:u(18),w-2*p:u(18),p:u(10)
    p.thin,p.thick=max(1,p:u(1)),max(2,p:u(2))
    p.note=page.note~="" and page.note or (type(v.note)=="string" and v.note or "")
    local top=p:header(y+p:u(14))
    local bottom=p:buttons(y+h-p:u(page.keys and 40 or 18))
    if kind=="lastcard" then p:lastCard(top,bottom)
    elseif kind=="propertysets" then p:sets(top,bottom)
    else p:lane(top,bottom) end
    return true
end

return Layout
