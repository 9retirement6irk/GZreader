-- Offline positions survive a save and resume. Play through the choices actually offered by each table.
package.path = arg[1].."/?.lua;"..arg[2].."/?.lua;"..package.path
package.loaded.gettext = function(t) return t end
package.loaded["ffi/util"] = { template = function(t, ...)
    local args = {...}
    return (t:gsub("%%(%d)",function(i) return tostring(args[tonumber(i)]) end))
end }
local json = require("dkjson")
local P = require("gzreader_practice")
local tests = 0
local function choose(s,v)
    local k = s.kind
    if k=="tripoly" and s.phase=="poker" then return "call" end
    if k=="sharedhive" then
        for _,word in ipairs(s.hive.words) do
            if require("gzreader_hive").check(s.hive,word) then return "add",{word} end
        end
    elseif k=="sharedcross" or k=="crossrace" then return "solve",{s.cw.words[s.at].word}
    elseif k=="categoryrush" and not s.review then return "done",{"","","","","",""}
    elseif k=="hangman" and not s.word then return "hide",{"PENCIL"}
    elseif k=="wordguess" then return "guess",{s.secret}
    elseif k=="mahjongturns" then return "pair",require("gzreader_mahjong").pairsNow(s.game.tiles)[1]
    elseif k=="wordrace" or k=="wordcoop" then
        for _,w in ipairs(s.ws.words) do
            if not s.found[w.word] then
                local i=(w.y-1)*9+w.x-1
                return "claim",{i,i+(w.dy*9+w.dx)*(#w.word-1)}
            end
        end
    end
    for _,a in ipairs(v.areas) do
        for _,c in ipairs(a.cards or {}) do if c.act then return c.act end end
        for _,c in ipairs(a.col_acts or {}) do if c then return c end end
        for _,row in ipairs(a.type=="sheet" and a.rows or {}) do
            for _,c in ipairs(row.cells) do if c.act then return c.act end end
        end
        for _,list in ipairs({a.h or {},a.v or {},type(a.cells)=="table" and a.cells or {}}) do
            for _,row in ipairs(list) do
                for _,c in ipairs(row) do
                    if c.act then return c.act end
                    if c.to and c.to[1] then return c.to[1].act end
                end
            end
        end
    end
    for _,b in ipairs(v.buttons) do if b.id~="theme" then return b.id end end
    error(k.." has no legal action")
end
local function play(k,mode)
    local s=P.new(k,mode)
    local v=P.update(s)
    for i=1,600 do
        if s.over then break end
        if i==3 then s=assert(json.decode(json.encode(s))); v=P.update(s) end
        local act,pick=choose(s,v)
        v=P.update(s,act,pick)
    end
    assert(s.over and v.state=="over" and s.result,k.." failed to end")
    tests=tests+1
end
for i=1,5 do
    math.randomseed(i)
    for _,k in ipairs(require("gzreader_tablegames").ORDER) do play(k,"versus") end
    for _,k in ipairs({"bingo","hangman","wordguess","sharedcross","sharedhive"}) do play(k,"team") end
end
for _,kind in ipairs({"sharedcross","crossrace","sharedhive","wordrace"}) do
    local s=P.new(kind,"versus")
    s.due=os.time()-1
    P.update(s)
    assert(s.scores[2]==1 and P.delay(s)>0)
    P.update(s)
    assert(s.scores[2]==1)
end
local team=P.new("wordcoop","team")
local first=P.update(team)
assert(not P.delay(team) and first.seats[1].text=="" and first.status=="Team · 0 of 8 found")
local act,pick=choose(team,first)
local shared=P.update(team,act,pick)
assert(shared.status=="Team · 2 of 8 found" and shared.note:find("Computer found"))
team=assert(json.decode(json.encode(team)))
P.update(team,act,pick)
assert(team.scores[1]==1 and team.scores[2]==1 and not P.delay(team))
for _=1,3 do P.update(team,choose(team,P.update(team))) end
assert(team.over and team.result=="Solved together!" and team.scores[1]==4 and team.scores[2]==4)
do
    local themes = require("gzreader_tablethemes")
    local label = "Winter · 12"
    local plugin = {store={hub={card_themes={{label=label,names={"Winter","Snow","Ice","Wind","Rain"}}}}},save=function() end}
    local oldScreen,oldBoard=package.loaded.gzreader_tablescreen,package.loaded.gzreader_gameboardscreen
    package.loaded.gzreader_tablescreen={show=function(_,opts) return opts.room.practice end}
    package.loaded.gzreader_gameboardscreen={gameName=function(kind) return kind end}
    for _,kind in ipairs({"lastcard","propertysets"}) do
        themes.set(plugin,kind,5)
        local body={kind=kind,setup={}}
        themes.apply(plugin,body)
        assert(body.setup.theme==label)
        local saved = P.open(plugin,kind,"versus")
        assert(saved.deck_title=="Winter" and saved.custom_suits[2]=="Ice")
    end
    plugin.store.hub.card_themes={}
    assert(themes.index(plugin,"lastcard")==1 and #themes.options(plugin,"propertylane")==4)
    local resumed = P.open(plugin,"propertysets","resume")
    assert(P.update(resumed).areas[3].rows[1].t=="Snow")
    package.loaded.gzreader_tablescreen,package.loaded.gzreader_gameboardscreen=oldScreen,oldBoard
end
local cards=P.new("lastcard","versus")
P.update(cards,"start")
assert(#cards.tops==1 and #cards.deck==45)
cards.hands={{13,6,33,14,25},{16,12}}
cards.tops={5}
local view=P.update(cards)
assert(view.status=="Match Reef or 2" and #view.areas[1].cards==1 and not view.areas[1].cards[1].act)
local held=view.areas[3].cards
assert(held[1].act and held[2].act and held[3].act and not held[4].act and held[5].act)
cards.deck={15}
P.update(cards,"play:3")
assert(cards.tops[1]==33 and #cards.tops==1 and #cards.hands[2]==3 and cards.turns==2)
local wild=P.update(cards,"play:4")
assert(cards.choose and #wild.buttons==4 and #wild.areas[1].cards==1)
P.update(cards,"suit:5")
assert(cards.choose)
cards=assert(json.decode(json.encode(cards)))
cards.hands[2]={14}
cards.deck={6}
P.update(cards,"suit:4")
assert(not cards.choose and cards.called==4 and #cards.hands[2]==2 and cards.tops[1]==25)
cards.tops,cards.hands,cards.called,cards.bridge,cards.used={5,14},{{13,6},{8}},nil,1,{}
cards.deck={11}
P.update(cards,"play:1")
assert(#cards.tops==1 and cards.used[1]==5 and cards.used[2]==14)
local sets=P.new("propertysets","versus")
P.update(sets,"start")
sets.hands={{13,14,4,5},{1,2,3,4}}
sets.deck={1,2,3,4}
sets.plots={{4,5,6},{7,1,2,3}}
do
    local hand=P.update(sets).areas[1]
    assert(hand.rent==2 and hand.bank_value==2 and not hand.banking)
    local colour=true
    package.loaded.gzreader_gamecolour={on=function() return colour end}
    local art=require("gzreader_cardart")
    local function face(title,area)
        return art.face(title,"A&B",{"West","A&B"},false,area)
    end
    for _,title in ipairs({"Home","Shop","Park"}) do
        local body=face(title,hand)
        assert(body:find("A&amp;B") and body:find(art.districts[2]) and body:find("1 POINT"))
        assert(not face(title,{}):find("<circle"))
    end
    assert(face("Bid",hand):find("PAY 2") and face("Rent",hand):find("UP TO 2"))
    colour=false
    assert(not face("Park",hand):find(art.districts[2]))
    local bank=face("Shop",P.update(sets,"bank").areas[1])
    assert(bank:find("2 COINS") and not bank:find("1 POINT"))
    P.update(sets,"bank")
    package.loaded.gzreader_cardart,package.loaded.gzreader_gamecolour=nil,nil
end
P.update(sets,"play:1")
assert(sets.cash[1]==4 and sets.cash[2]==0)
P.update(sets,"bank")
P.update(sets,"play:2")
assert(sets.cash[1]==6 and #sets.hands[1]==4 and sets.round==2)
local trip=P.new("tripoly","versus")
assert(trip.scores[1]==92 and trip.kitty==2 and #trip.ghost==17)
local mat=P.update(trip).areas[2]
assert(mat.id=="tripoly" and mat.suit=="H" and mat.pot==0 and mat.pair==2 and mat.run==2)
local extra=table.concat(trip.ghost)
P.update(trip,"swap")
assert(table.concat(trip.hands[1])==extra)
P.update(trip,"bid:10")
assert(trip.phase=="choose")
trip.hands={{"TH","JH","QH","KH","AH","4S"},{"2C","3C","4C","5C","6C"}}
P.update(trip,"suit:H")
assert(not table.concat(trip.five[1]):find("4S"))
trip=assert(json.decode(json.encode(trip)))
P.update(trip,"pick:TH")
assert(#trip.five[1]==4)
P.update(trip,"best")
local chips=trip.scores[1]
P.update(trip,"bet:1")
assert(trip.phase=="show" and trip.scores[1]==chips+2)
trip.hands={{"TH","3H"},{"4H","6H"}}
trip.phase,trip.need,trip.turn="rummy","any",1
P.update(trip,"play:TH")
assert(trip.need=="black" and trip.board[1]==0)
P.update(trip,"void")
assert(trip.need=="low" and trip.turn==1)
local kitty=trip.kitty
P.update(trip,"play:3H")
assert(trip.phase=="round" and trip.scores[1]==chips+6+kitty)
P.update(trip,"next")
assert(trip.round==2 and trip.dealer==2 and trip.board[1]==2 and trip.board[5]==4)
assert(trip.board[6]==4 and trip.board[7]==4 and not next(trip.played))
trip.phase,trip.need,trip.turn,trip.suit="rummy","any",1,"D"
trip.hands={{"QD","KD","8C","9C","TC"},{"2H"}}
local before=trip.scores[1]
P.update(trip,"play:QD")
trip=assert(json.decode(json.encode(trip)))
P.update(trip,"play:KD")
assert(trip.board[6]==0 and trip.scores[1]==before+12)
P.update(trip,"play:8C")
P.update(trip,"play:9C")
P.update(trip,"play:TC")
assert(trip.board[7]==0 and trip.board[1]==2 and trip.phase=="round" and trip.scores[1]==before+19)
local dice=P.new("fivedice","versus")
P.update(dice,"roll",{})
P.update(dice,"roll",{0,1,2,3,4})
assert(dice.rolls==1)
print(tests.." offline games passed")
