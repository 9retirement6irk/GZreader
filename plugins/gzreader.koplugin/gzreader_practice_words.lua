local W = {}
local _ = require("gettext")
local T = require("ffi/util").template
local puzzles = require("gzreader_puzzles")

local function form(s,label,n)
    return { type="form", id="answer", key="answer-"..s.rev, local_only=true,
        rows={{t=label,act="draft",v="",max=n}} }
end
local function answer(pick) return tostring(pick and pick[1] or ""):upper():gsub("%s","") end
local function award(s,i) s.scores[i] = s.scores[i]+1 end
local function due(s,seconds)
    local now = os.time()
    if not s.due then s.due = now+seconds end
    if now < s.due then return false end
    s.due = now+seconds
    return true
end
local function help(s,correct)
    if s.mode == "team" then return correct end
    return due(s,35)
end
local function solved(P,s)
    P.finish(s,unpack(s.scores))
    if s.mode == "team" then s.result = _("Solved together!") end
end

function W.sharedhive(P,s,act,pick)
    local H = require("gzreader_hive")
    if act == "init" then
        local deal = P.pick(require("gzreader_practice_lists").hives)
        local words = {}
        for word in deal[2]:gmatch("%l+") do words[#words+1] = word end
        s.hive = H.build(deal[1],deal[1]:sub(1,1),words)
    end
    local g,correct = s.hive,false
    if act == "add" then
        if H.submit(g,answer(pick)) then award(s,1); correct = true
        else s.note = "Try a new word using the centre letter" end
    end
    if not s.over and not g.over and help(s,correct) then
        for _,w in ipairs(g.words) do
            if H.submit(g,w) then award(s,2); break end
        end
    end
    if g.over then solved(P,s) end
    local a = form(s,"Your word",15)
    local centre = g.letters:sub(1,1):upper()
    local status = g.letters:upper().."   "..g.score.." / "..H.goal(g).." points"
    return P.view(s,status,"Use the first letter in every word of four letters or more. Repeat letters freely. Reach Brilliant together or compete for most words.",
        {P.text("Centre: "..centre.."     "..g.letters:sub(2):upper()),a,P.text(table.concat(g.found," · "):upper())},
        {P.button("add","Add word","answer")})
end

local function positions(cw,w)
    local first = (w.y-1)*cw.cols+w.x-1
    local list = {}
    for i=1,#w.word do list[i] = first+(i-1)*(w.d=="a" and 1 or cw.cols) end
    return list
end
function W.sharedcross(P,s,act,pick)
    if act == "init" then
        local words = require("gzreader_gamewords")
        local entries = {}
        for _,theme in ipairs(words.THEMES) do
            for _,e in ipairs(words.entries(theme)) do entries[#entries+1] = e end
        end
        s.cw = puzzles.crossword("practice",P.shuffle(entries),10,8)
        s.fill = P.array(s.cw.rows*s.cw.cols,function() return "#" end)
        for _,w in ipairs(s.cw.words) do for _,i in ipairs(positions(s.cw,w)) do s.fill[i+1] = "." end end
        s.at = 1
    end
    local cw = s.cw
    local function nextWord(from, square)
        for j=1,#cw.words do
            local n = (from+j-1)%#cw.words+1
            local free,hit = false,square==nil
            for _,i in ipairs(positions(cw,cw.words[n])) do
                if i == square then hit = true end
                if s.fill[i+1] == "." then free = true end
            end
            if free and hit then return n end
        end
    end
    local function fill(n,side)
        local w = cw.words[n]
        for j,i in ipairs(positions(cw,w)) do s.fill[i+1] = w.word:sub(j,j) end
        award(s,side)
    end
    local correct = false
    if act == "next" then s.at = nextWord(s.at) or s.at
    elseif act == "square" then s.at = nextWord(s.at,pick) or s.at
    elseif act == "solve" then
        if answer(pick) == cw.words[s.at].word then fill(s.at,1); correct = true
        else s.note = "Try another answer" end
    end
    if not s.over and help(s,correct) then
        local n = nextWord(s.at)
        if n then fill(n,2) end
    end
    local next_at = nextWord(s.at-1)
    if not next_at then solved(P,s) else s.at = next_at end
    local w = cw.words[s.at]
    local grid = {type="crossgrid",cols=cw.cols,rows=cw.rows,cells=table.concat(s.fill),marked=positions(cw,w),act=not s.over and "square" or nil}
    local a = form(s,"Answer",10)
    a.key = "clue-"..s.at.."-"..s.rev
    return P.view(s,"Choose a clue", "Fill the shared grid. Each correct answer earns a point in a race.",
        {grid,P.text(w.n..(w.d=="a" and " across · " or " down · ")..w.clue.." ("..#w.word..")"),a},
        {P.button("solve","Check","answer"),P.button("next","Next clue")})
end

W.crossrace = W.sharedcross

function W.wordrace(P,s,act,pick)
    local coop = s.kind == "wordcoop"
    if act == "init" then
        s.mode = coop and "team" or "versus"
        s.ws,s.found = puzzles.wordSearch(tostring(math.random(9999999)),9,8),{}
    end
    local g = s.ws
    local correct = false
    if act == "claim" then
        local a,b = unpack(pick)
        local i = puzzles.wordAt(g,a%9+1,math.floor(a/9)+1,b%9+1,math.floor(b/9)+1)
        if i and not s.found[g.words[i].word] then
            s.found[g.words[i].word] = 1
            award(s,1)
            correct = true
        else s.note = coop and _("Choose a word still on the list") or _("Choose an unclaimed word") end
    end
    local remaining, marked, words = {},{},{}
    local bot = not s.over and ((coop and correct) or (not coop and due(s,18)))
    for _i,w in ipairs(g.words) do
        if bot and not s.found[w.word] then
            s.found[w.word] = 2
            award(s,2)
            bot = false
            if coop then s.helped = w.word end
        end
        words[#words+1] = s.found[w.word] and w or {word=w.word}
        if s.found[w.word] then
            for j=0,#w.word-1 do marked[#marked+1] = (w.y-1+j*w.dy)*9+w.x-1+j*w.dx end
        else remaining[#remaining+1]=w.word end
    end
    if #remaining == 0 then solved(P,s) end
    local areas = {{type="letters",cols=9,rows=9,cells=g.grid,words=words,marked=marked,act=not s.over and "claim" or nil}}
    if coop then
        local progress = T(_("Team · %1 of %2 found"), #words - #remaining, #words)
        local v = P.view(s, progress, _("Find all the words together. Draw along a word, circle it or tap its ends. The computer helps after each word you find."), areas)
        v.seats[1].text, v.seats[2].text = "", ""
        if s.over or s.note then v.note = progress
        elseif s.helped then v.note = T(_("Computer found %1"), s.helped)
        else v.note = _("Draw along a word or tap its ends") end
        return v
    end
    return P.view(s,_("Draw along a word or tap its ends"),_("Claim a word before the computer finds it. Draw along it, circle it or tap its ends. Either direction counts."),areas)
end

W.wordcoop = W.wordrace

function W.bingo(P,s,act)
    local B = require("gzreader_bingo")
    if act == "init" then
        local function seed() return math.random(10000000) end
        s.order,s.cards,s.calls = B.order(seed()),{B.card(seed()),B.card(seed())},0
    end
    if act == "call" then s.calls = s.calls+1 end
    local called,won,rows = {[0]=true},{},{}
    for i=1,s.calls do called[s.order[i]] = true end
    for j,card in ipairs(s.cards) do
        local marks = P.array(25,function(i) return called[card[i]] and "1" or "0" end)
        won[j] = B.line(table.concat(marks)) and 1 or 0
        s.scores[j] = #table.concat(marks):gsub("0","")
    end
    if won[1]+won[2]>0 then P.finish(s,unpack(won)) end
    for r=1,5 do
        rows[r] = { t="",cells=P.array(5,function(c)
            local n = s.cards[1][(r-1)*5+c]
            return {t=called[n] and "●" or tostring(n)}
        end) }
    end
    return P.view(s,s.calls>0 and B.name(s.order[s.calls]) or "Call a ball",
        "Both cards mark automatically. First to complete a row, column or diagonal wins.",
        {{type="sheet",cols=P.array(5,function(i) return {t=("BINGO"):sub(i,i)} end),rows=rows}},
        {P.button("call","Next ball")})
end

function W.wordguess(P,s,act,pick)
    local G = require("gzreader_wordguess")
    if act=="init" then s.secret,s.history = P.pick(G.words()),{} end
    if act=="guess" then
        local word = G.clean(answer(pick))
        if word then
            local possible = {}
            for _,w in ipairs(G.words()) do
                local ok = true
                for _,r in ipairs(s.history) do if G.marks(w,r.bot) ~= r.feedback then ok = false;break end end
                if ok then possible[#possible+1]=w end
            end
            local bot = P.pick(possible)
            s.history[#s.history+1]={word=word,marks=G.marks(s.secret,word),bot=bot,feedback=G.marks(s.secret,bot)}
            if bot == s.secret or word == s.secret or #s.history == 6 then
                P.finish(s,word==s.secret and 1 or 0,bot==s.secret and 1 or 0)
            end
        else s.note = "Try a five-letter word" end
    end
    local rows = {}
    for _,r in ipairs(s.history) do rows[#rows+1]={t=r.word,cells={{t=r.marks},{t=r.bot},{t=r.feedback}}} end
    local areas = {P.text("g = right place · y = elsewhere · . = absent")}
    if #rows>0 then areas[#areas+1]={type="sheet",cols={{t="You"},{t="Computer"},{t="Marks"}},rows=rows} end
    areas[#areas+1]=form(s,"Five letters",5)
    return P.view(s,s.over and s.secret or "Guess the same hidden word","You and the computer get six rounds. First correct guess wins.",areas,
        {P.button("guess","Guess","answer")})
end

function W.hangman(P,s,act,pick)
    local H = require("gzreader_hangman")
    if act == "hide" then
        local w = H.clean(pick[1])
        if w then s.word,s.game = w,H.new(#w,H.gaps(w)) else s.note="Choose a word or short phrase" end
    elseif act == "guess" then
        local ch = ("ETAOINSHRDLUCMFPGWYBVKXJQZ"):sub(#s.game.tried+1,#s.game.tried+1)
        H.apply(s.game,ch,H.places(s.word,ch))
        if s.game.over then P.finish(s,s.game.won and 0 or 1,s.game.won and 1 or 0) end
    end
    local rules = "Hide a word. Let the computer guess one letter at a time. You win if it runs out of guesses."
    if not s.game then return P.view(s,"Choose a secret word",rules,{form(s,"Word",24)},{P.button("hide","Hide","answer")}) end
    return P.view(s,s.game.show,rules,{P.text("Tried: "..s.game.tried),P.text("Misses: "..s.game.misses)}, {P.button("guess","Computer guesses")})
end

function W.categoryrush(P,s,act,pick)
    local lists = require("gzreader_practice_lists").categories
    if act=="init" then s.round = 0 end
    if act=="init" or act=="next" then
        s.round,s.review = s.round+1,nil
        local i = math.random(20)
        s.letter = ("ABCDEFGHIJKLMNOPRSTW"):sub(i,i)
        local pool = P.shuffle(P.array(#lists,function(j) return j end))
        s.cats = P.array(6,function(j) return pool[j] end)
    elseif act=="done" then
        s.review = {}
        for i,n in ipairs(s.cats) do
            local yours,bot = (pick[i] or ""):upper():match("^%s*(.-)%s*$"),""
            for w in lists[n][2]:gmatch("%a+") do if w:sub(1,1)==s.letter then bot=w:upper();break end end
            if yours ~= bot then
                if yours:sub(1,1)==s.letter then award(s,1) end
                if bot ~= "" then award(s,2) end
            end
            s.review[i]={t=lists[n][1],cells={{t=yours},{t=bot}}}
        end
        if s.round==3 then P.finish(s,unpack(s.scores)) end
    end
    local rules = "Use the chosen letter. Matching answers score nothing. Three untimed rounds on the honour system."
    local status = "Round "..s.round.." · "..s.letter
    if s.review then return P.view(s,status,rules,{{type="sheet",cols={{t="You"},{t="Computer"}},rows=s.review}}, {P.button("next","Next round")}) end
    return P.view(s,status,rules,{{type="form",id="answers",key="round"..s.round,head=s.letter,local_only=true,
        rows=P.array(6,function(i) return {t=lists[s.cats[i]][1],v="",act="draft:"..i,max=40} end)}},{P.button("done","Done","answers")})
end
return W
