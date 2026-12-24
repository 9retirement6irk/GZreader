-- Private practice hands. The screen gets actions only for the player's own cards.
local C = {}
local suits = {"Clubs","Diamonds","Hearts","Spades"}
local ranks = {"A","2","3","4","5","6","7","8","9","10","J","Q","K"}
local function suit(c) return (c-1)%4+1 end
local function rank(c) return math.floor((c-1)/4)+1 end
local function number(c) return (rank(c)-1)%7+1 end
local function name(c) return ranks[rank(c)].." "..suits[suit(c)] end
local function deck(P,n) return P.shuffle(P.array(n,function(i) return i end)) end
local function draw(s,p)
    if #s.deck == 0 and s.used and #s.used > 0 then
        s.deck,s.used = require("gzreader_practice").shuffle(s.used),{}
    end
    if #s.deck == 0 then return end
    local hand = s.hands[p]
    hand[#hand+1] = table.remove(s.deck)
    return hand[#hand]
end
local function deal(P,s,n,size)
    s.deck,s.used,s.hands,s.turns = deck(P,n),{},{ {},{} },0
    for _=1,size do draw(s,1);draw(s,2) end
end
local powers = { [1]=" Skip", [3]=" Turn", [5]=" +2", [7]=" Wild" }
local function hand(s,legal,theme)
    local cards = {}
    for i,c in ipairs(s.hands[1]) do
        local act = not s.over and legal(c) and "play:"..i or nil
        cards[i] = {t=theme and (number(c)..(s.powers and powers[number(c)] or "")) or ranks[rank(c)],suit=(theme or suits)[suit(c)],act=act}
    end
    local top = not theme and (s.tops and s.tops[1] or s.pile and s.pile[#s.pile])
    return {type="hand",suits=theme,id=theme and "lastcard" or nil,cards=cards,
        upcard=top and {t=ranks[rank(top)],suit=suits[suit(top)]} or nil}
end
local presets = require("gzreader_tablethemes")
local themes = presets.suits
local function setting(P,s,act)
    if act=="init" then s.theme=1 end
    if act=="theme" then s.theme=s.theme%#themes+1 end
    if not s.started and act~="start" then
        return P.view(s,"Choose a theme","Choose the names to play with.",{P.text(table.concat((s.laneThemes and presets.districts or themes)[s.theme]," · "))},
            {P.button("theme","Change theme"),P.button("start","Start")})
    end
    s.started = true
end

-- Both games shed cards onto one face-up discard. Each has its own wild and action cards.
local function shed(P,s,act)
    local last = s.kind=="lastcard"
    if last then
        local setup = setting(P,s,act)
        if setup then return setup end
    end
    if act=="start" or act=="init" then
        deal(P,s,last and 56 or 52,last and 5 or 7)
        s.powers = last
        s.tops,s.passes = {table.remove(s.deck)},0
        s.suit = suit(s.tops[1])
    end
    local theme = last and (s.custom_suits or themes[s.theme]) or nil
    local function fits(c)
        if last then
            return suit(c)==(s.called or suit(s.tops[1])) or number(c)==number(s.tops[1]) or (s.powers and number(c)==7)
        end
        return rank(c)==8 or suit(c)==s.suit or rank(c)==rank(s.tops[1])
    end
    local function moves(p)
        local list = {}
        for i,c in ipairs(s.hands[p]) do if fits(c) then list[#list+1]=i end end
        return list
    end
    local function play(p,index)
        local cards = s.hands[p]
        local again = false
        if not index then
            if #moves(p)>0 then return end
            local c = draw(s,p)
            s.passes = c and 0 or s.passes+1
            again = (not last or s.powers) and c and fits(c)
            if again and s.powers then return false end
        else
            local c = cards[index]
            if not c or not fits(c) then return end
            -- Cover the discard, including any second card exposed in a saved deal.
            for _,top in ipairs(s.tops) do s.used[#s.used+1]=top end
            s.tops={c}
            if last then
                s.called=nil
                if s.powers and #cards>1 then
                    local power=number(c)
                    if power==1 or power==3 then
                        again=true
                    elseif power==5 then
                        draw(s,3-p)
                        draw(s,3-p)
                    elseif power==7 then
                        if p==1 then s.choose=true
                        else s.called=suit(cards[index==1 and 2 or 1]) end
                    end
                end
            else
                s.suit=suit(c)
                if rank(c)==8 and #cards>1 then
                    if p==1 then s.choose=true else s.suit=suit(cards[index==1 and 2 or 1]) end
                end
            end
            table.remove(cards,index)
            s.passes=0
        end
        s.turns=s.turns+1
        if #cards==0 or s.passes>=2 or s.turns>=(s.powers and 120 or 240) then
            s.over=true
            local diff=#s.hands[2]-#s.hands[1]
            s.result=diff>0 and "You win!" or diff<0 and "Computer wins" or "Draw"
        end
        return not again and not s.choose
    end
    local reply
    if s.choose then
        local pick=act and tonumber(act:match("^suit:([1-4])$"))
        if pick then
            if last then s.called=pick else s.suit=pick end
            s.choose,reply=nil,true
        end
    elseif act=="draw" then reply=play(1)
    elseif act and act:match("^play:%d+$") then reply=play(1,tonumber(act:sub(6))) end
    if reply then
        while not s.over do
            local options=moves(2)
            if play(2,#options>0 and P.pick(options) or nil) then break end
        end
    end
    s.scores = {#s.hands[1].." cards",#s.hands[2].." cards"}
    local status
    local buttons = {}
    if last then
        status = "Match "..theme[s.called or suit(s.tops[1])].." or "..number(s.tops[1])
    else status = "Match "..ranks[rank(s.tops[1])].." or "..suits[s.suit] end
    if s.choose then
        status="Choose the suit"
        for i,v in ipairs(theme or suits) do buttons[i]=P.button("suit:"..i,v) end
    elseif #moves(1)==0 then buttons={P.button("draw",#s.deck+#s.used>0 and "Draw" or "Pass")} end
    local rules=last and "Match the suit or number on the middle card. Cover it with your play. Empty your hand first."
        or "Match rank or suit. An eight changes the suit. If blocked, draw. Empty your hand first."
    if s.powers then
        rules=rules.." Draw if stuck, then play if you can.\n\nCard effects\n1  Skip the next player.\n3  Reverse direction. With two players, take another turn.\n5  Give the next player two cards. They still take their turn.\n7  Play on any card and choose the next suit.\n\nFewest cards wins after 120 turns."
    end
    local areas={}
    if last then
        local n=number(s.tops[1])
        areas[1]={type="hand",id="discard",suits=theme,cards={
            {t=n..(s.powers and powers[n] or ""),suit=theme[s.called or suit(s.tops[1])]},
        }}
        areas[2]=P.text("Your hand")
    end
    areas[#areas+1]=hand(s,function(c) return not s.choose and fits(c) end,theme)
    return P.view(s,status,rules,areas,buttons)
end
C.crazyeights,C.lastcard=shed,shed

local function books(s,p)
    local counts,cards = {},s.hands[p]
    for _,c in ipairs(cards) do counts[rank(c)]=(counts[rank(c)] or 0)+1 end
    for i=#cards,1,-1 do if counts[rank(cards[i])]==4 then table.remove(cards,i) end end
    for _,n in pairs(counts) do if n==4 then s.scores[p]=s.scores[p]+1 end end
    if #cards==0 and #s.deck>0 then draw(s,p) end
    return counts
end
function C.gofish(P,s,act)
    if act=="init" then deal(P,s,52,7);books(s,1);books(s,2) end
    local function ask(p,r)
        local me,other = s.hands[p],s.hands[3-p]
        local old=#me
        for i=#other,1,-1 do if rank(other[i])==r then me[#me+1]=table.remove(other,i) end end
        local got=#me-old
        local again=got>0
        if not again then local c=draw(s,p); again=c and rank(c)==r end
        s.note=(p==1 and "You asked for " or "Computer asked for ")..ranks[r]..(got>0 and " · took "..got or " · go fish")
        books(s,p);books(s,3-p)
        if #me==0 or #other==0 then P.finish(s,unpack(s.scores)) end
        return again
    end
    local r=act and tonumber(act:match("^ask:(%d+)$"))
    if r and not ask(1,r) then while not s.over and ask(2,rank(P.pick(s.hands[2]))) do end end
    local cards,counts={},{}
    for _,c in ipairs(s.hands[1]) do counts[rank(c)]=(counts[rank(c)] or 0)+1 end
    for i,label in ipairs(ranks) do
        if counts[i] then cards[#cards+1]={t=label,suit="× "..counts[i],act=not s.over and "ask:"..i or nil} end
    end
    return P.view(s,"Ask for a rank","Ask for cards of a rank you hold. Make books of four. A match gives another turn.",
        {P.text(#s.deck.." cards in the pond"),{type="hand",cards=cards}})
end

-- The lowest unmatched score, trying every disjoint set and run containing the lowest remaining card.
local function deadwood(cards)
    local held,memo={},{}
    for _,c in ipairs(cards) do held[c]=true end
    local function cost()
        local key,first="",nil
        for i=1,52 do if held[i] then first=first or i;key=key..string.char(i) end end
        if not first then return 0 end
        if memo[key] then return memo[key] end
        held[first]=nil
        local best=math.min(10,rank(first))+cost()
        local same={}
        for i=first+1,first+4-suit(first) do if held[i] then same[#same+1]=i end end
        for i,a in ipairs(same) do
            for j=i+1,#same do
                local b=same[j]
                held[a],held[b]=nil,nil
                best=math.min(best,cost())
                held[a],held[b]=true,true
            end
        end
        if #same==3 then
            for _,c in ipairs(same) do held[c]=nil end
            best=math.min(best,cost())
            for _,c in ipairs(same) do held[c]=true end
        end
        local last=first
        while held[last+4] do
            last=last+4; held[last]=nil
            if last>=first+8 then best=math.min(best,cost()) end
        end
        for c=first,last,4 do held[c]=true end
        memo[key]=best
        return best
    end
    return cost()
end
function C.rummy(P,s,act)
    if act=="init" then deal(P,s,52,10);s.pile={table.remove(s.deck)} end
    local function discard(p,i)
        s.pile[#s.pile+1]=table.remove(s.hands[p],i)
        s.drawn=nil
        s.turns=s.turns+1
        local a,b=deadwood(s.hands[1]),deadwood(s.hands[2])
        if (p==1 and a==0) or (p==2 and b==0) or #s.deck==0 or s.turns>=60 then
            s.over=true;s.result=a==b and "Draw" or a<b and "You win!" or "Computer wins"
            s.scores={a,b}
        end
    end
    if act=="pile" or act=="deck" then
        local c=table.remove(s[act])
        s.hands[1][11],s.drawn=c,act
    elseif act and act:match("^play:") then
        discard(1,tonumber(act:sub(6)))
        if not s.over then
            draw(s,2)
            local at,least=1,math.huge
            for i=1,11 do
                local c=table.remove(s.hands[2],i)
                local cost=deadwood(s.hands[2])
                table.insert(s.hands[2],i,c)
                if cost<least then at,least=i,cost end
            end
            discard(2,at)
        end
    end
    if not s.over then s.scores={deadwood(s.hands[1]),"?"} end
    return P.view(s,s.drawn and "Choose your discard" or "Draw from the deck or discard pile",
        "Make sets or runs of at least three. Aces are low. Lowest unmatched points wins.",
        {P.text("Discard: "..name(s.pile[#s.pile]).." · Deck: "..#s.deck),
         hand(s,function(c) return s.drawn and (s.drawn~="pile" or c~=s.hands[1][11]) end)},
        not s.drawn and {P.button("deck","Draw"),P.button("pile","Take discard")} or {})
end

local buildings = {"Home","Shop","Park"}
local function value(plots)
    local points = #plots
    local sets = { {0,0,0},{0,0,0},{0,0,0},{0,0,0} }
    for _,c in ipairs(plots) do
        local count=sets[math.floor((c-1)/3)+1]
        local i=(c-1)%3+1
        count[i]=count[i]+1
    end
    local labels={}
    for i,count in ipairs(sets) do
        labels[i]=table.concat(count," / ")
        table.sort(count)
        points=points+4*count[1]+count[2]
    end
    return points,labels
end
-- Old saves keep their public market and original scoring.
local function market(P,s,act)
    local function buy(p,i)
        table.insert(s.plots[p],s.market[i])
        s.market[i]=table.remove(s.deck)
    end
    local choice=act and tonumber(act:match("^buy:(%d)$"))
    if choice then
        buy(1,choice)
        local best,at=-1,1
        for i,c in ipairs(s.market) do
            table.insert(s.plots[2],c)
            local reward=value(s.plots[2])
            table.remove(s.plots[2])
            if reward>best then best,at=reward,i end
        end
        buy(2,at)
    end
    local a,yours=value(s.plots[1])
    local b,theirs=value(s.plots[2])
    s.scores={a,b}
    if #s.plots[1]==8 then P.finish(s,a,b) end
    local cards,rows={},{}
    for i,c in ipairs(s.market) do
        cards[i]={t=buildings[(c-1)%3+1],suit=(s.custom_suits or themes[s.theme])[math.floor((c-1)/3)+1],act=not s.over and "buy:"..i or nil}
        rows[i]={t=(s.custom_suits or themes[s.theme])[i],cells={{t=yours[i]},{t=theirs[i]}}}
    end
    return P.view(s,"Choose a building · "..#s.plots[1].." of 8",
        "Draft eight buildings. Each scores one. A Home, Shop and Park together score five extra. A leftover pair scores one extra.",
        {{type="hand",suits=s.custom_suits or themes[s.theme],cards=cards},P.text("Home / Shop / Park"),{type="sheet",cols={{t="You"},{t="Computer"}},rows=rows}})
end

local RENT, BID, BANK_VALUE = 13, 14, 2
local function districtCounts(plots)
    local counts, complete = {}, 0
    for _,card in ipairs(plots) do counts[card]=(counts[card] or 0)+1 end
    for i=1,12,3 do
        if counts[i] and counts[i+1] and counts[i+2] then complete=complete+1 end
    end
    for i=#plots,1,-1 do
        local c=plots[i]
        local a=c-(c-1)%3
        if counts[c]>math.min(counts[a] or 0,counts[a+1] or 0,counts[a+2] or 0) then return complete,i end
    end
    return complete
end

function C.propertysets(P,s,act)
    local setup=setting(P,s,act)
    if setup then return setup end
    if s.market then return market(P,s,act) end
    if act=="start" then
        s.deck=P.shuffle(P.array(108,function(i) return i<=84 and (i-1)%12+1 or RENT+i%2 end))
        s.hands,s.plots,s.cash,s.round={{},{}},{{},{}},{2,2},0
        for _=1,4 do draw(s,1);draw(s,2) end
    end
    local function play(p,index,bank)
        local card,other=s.hands[p][index],3-p
        s.hands[p][index]=table.remove(s.deck)
        local complete=districtCounts(s.plots[p])
        local _,target=districtCounts(s.plots[other])
        if bank or (card==BID and (s.cash[p]<2 or not target)) then
            s.cash[p]=s.cash[p]+BANK_VALUE
            return "banked a card"
        elseif card==RENT then
            local paid=math.min(1+complete,s.cash[other])
            s.cash[p],s.cash[other]=s.cash[p]+paid,s.cash[other]-paid
            return "collected "..paid.." rent"
        elseif card==BID then
            s.cash[p],s.cash[other]=s.cash[p]-2,s.cash[other]+2
            local taken=table.remove(s.plots[other],target)
            table.insert(s.plots[p],taken)
            return "bought your "..(s.custom_suits or themes[s.theme])[math.floor((taken-1)/3)+1].." "..buildings[(taken-1)%3+1]
        end
        table.insert(s.plots[p],card)
        return "built a "..buildings[(card-1)%3+1]
    end
    if act=="bank" then s.banking=not s.banking end
    local index=act and tonumber(act:match("^play:([1-4])$"))
    if index then
        play(1,index,s.banking)
        s.banking=nil
        s.round=s.round+1
        local best,at=-1,1
        for i,c in ipairs(s.hands[2]) do
            local reward
            if c==RENT then reward=math.min(1+districtCounts(s.plots[2]),s.cash[1])
            elseif c==BID then reward=2
            else
                local before=value(s.plots[2])
                table.insert(s.plots[2],c)
                reward=value(s.plots[2])-before
                table.remove(s.plots[2])
            end
            if reward>best then best,at=reward,i end
        end
        s.reply=play(2,at,best==0)
    end
    local a,yours=value(s.plots[1])
    local b,theirs=value(s.plots[2])
    s.scores={a+math.floor(s.cash[1]/2),b+math.floor(s.cash[2]/2)}
    if s.round>=12 then P.finish(s,s.scores[1],s.scores[2]) end
    local cards,rows={},{}
    for i,c in ipairs(s.hands[1]) do
        cards[i]={t=c==RENT and "Rent" or c==BID and "Bid" or buildings[(c-1)%3+1],
            suit=c>=RENT and "Action" or (s.custom_suits or themes[s.theme])[math.floor((c-1)/3)+1],act=not s.over and "play:"..i or nil}
        rows[i]={t=(s.custom_suits or themes[s.theme])[i],cells={{t=yours[i]},{t=theirs[i]}}}
    end
    rows[5]={t="Coins",cells={{t=tostring(s.cash[1])},{t=tostring(s.cash[2])}}}
    local status=(s.banking and "Bank a card" or "Play a card").." · "..math.min(s.round+1,12).." of 12"
    local note=s.reply and "Computer "..s.reply or "Home / Shop / Park"
    return P.view(s,status,
        "Play one card each turn. A building scores one. Home, Shop and Park together score five extra. A leftover pair scores one extra. Bank any card for two coins (one point). Rent takes one coin plus one per complete district, up to their balance. Bid pays two coins for their newest building outside a set, or banks if impossible. Most points after 12 turns wins.",
        {{type="hand",suits=s.custom_suits or themes[s.theme],cards=cards,
          bank_value=BANK_VALUE,banking=s.banking,rent=1+districtCounts(s.plots[1])},P.text(note),{type="sheet",cols={{t="You"},{t="Computer"}},rows=rows}},
        {P.button("bank",s.banking and "Cancel" or "Bank a card")})
end

-- Short offline match: 15 rounds. Cash and purchased sites both count at the finish.
function C.propertylane(P,s,act)
    if act=="init" then s.laneThemes=true end
    local setup=setting(P,s,act)
    if setup then return setup end
    if act=="start" then
        s.round,s.players,s.owner=1,{{cash=1500,at=0},{cash=1500,at=0}},{}
    end
    local function place(at)
        local price=80+math.floor(at/4)*20
        local district=math.floor(at/10)+1
        local label=(s.laneThemes and presets.districts or themes)[s.theme][district].." "..at%10
        return price,district,label
    end
    local function buy(p)
        local player=s.players[p]
        local price=place(player.at)
        player.cash=player.cash-price
        s.owner[tostring(player.at)]=p
    end
    local function roll(p)
        local you,other=s.players[p],s.players[3-p]
        local dice={math.random(6),math.random(6)}
        if p==1 then s.dice=dice end
        you.at=you.at+dice[1]+dice[2]
        if you.at>=40 then you.cash=you.cash+200;you.at=you.at-40 end
        local price,_,label=place(you.at)
        local owner=s.owner[tostring(you.at)]
        if you.at%10==0 then you.cash=you.cash+100
        elseif you.at%5==0 then you.cash=you.cash-75
        elseif owner and owner~=p then
            you.cash=you.cash-price/2
            other.cash=other.cash+price/2
        elseif not owner and you.cash>=price then
            if p==1 then s.offer=label.." · $"..price else buy(p) end
        end
    end
    if act=="roll" then roll(1)
    elseif act=="buy" or act=="pass" then
        if act=="buy" then buy(1) end
        s.offer=nil
    end
    if not s.offer and (act=="roll" or act=="buy" or act=="pass") then roll(2);s.round=s.round+1 end
    local spaces={}
    local worth={s.players[1].cash,s.players[2].cash}
    for at=0,39 do
        local price,district,label=place(at)
        local owner=s.owner[tostring(at)]
        local sp={k="place",t=label,p=price,g=district,lines={"Price $"..price,"Rent $"..price/2},w={}}
        if at%10==0 then sp={k="start",t="Bonus",lines={"Collect $100"},w={}}
        elseif at%5==0 then sp={k="tax",t="Fee",pay=75,lines={"Pay $75"},w={}}
        elseif owner then
            sp.o=owner-1
            worth[owner]=worth[owner]+price
            sp.lines[3]=owner==1 and "Yours" or "Computer"
        end
        for i,v in ipairs(s.players) do if v.at==at then table.insert(sp.w,i-1) end end
        spaces[at+1]=sp
    end
    s.scores={"$"..s.players[1].cash,"$"..s.players[2].cash}
    if s.round>15 then P.finish(s,unpack(worth)) end
    local status=s.offer or "Quick game · Round "..math.min(s.round,15).." of 15"
    local track={type="track",id="board",round_label="Round "..math.min(s.round,15).." of 15",spaces=spaces,players=s.players,marks={"Y","C"},mine=0,money="$",turn=0,dice=s.dice,focus=s.players[1].at}
    return P.view(s,status,"15 rounds. Buy sites and earn half the price in rent. Passing the start pays $200. Highest total of cash and sites wins.",
        {track},s.offer and {P.button("buy","Buy"),P.button("pass","Pass")} or {P.button("roll","Roll")})
end
return C
