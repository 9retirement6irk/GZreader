-- Exercise the offline route, then reopen the saved position without creating a Hub room.
local s={start=14}
local function add(t) s[#s+1]=t end
local function ui() return require("ui/uimanager") end
local function plugin() return require("apps/filemanager/filemanager").instance.gzreader end
local function press(E,txt)
 for _,row in ipairs(E.board.asking.buttons) do
 if row[1].text==txt then row[1].callback();return end
 end
 error("missing "..txt)
end
add({fn=function(E)
 for i=#ui()._window_stack,1,-1 do
  local w=ui()._window_stack[i].widget
  if w.name=="setup guide" or w.name=="QR code screen" then ui():close(w) end
 end
 local p=plugin()
 require("gzreader_gameboard").applySetup(p,{gz_paper=true,gz_games=true})
 require("gzreader_daily").fetch=function() return nil,"offline" end
 require("gzreader_hubgames").available=function() return false end
 E.board=require("gzreader_gameboardscreen").show(p)
end,after=4})
add({shot="words"})
for _,k in ipairs({"cross","hive","words","mahjong"}) do
 for _,mode in ipairs(require("gzreader_gameboardscreen").MODES[k]) do
 add({fn=function(E) E.board:play(k) end,after=2})
 add({shot=mode.."-menu"})
 add({fn=function(E)
 local GS=require("gzreader_gameboardscreen")
 press(E,GS.gameName(mode))
 end,after=2})
 add({shot=mode.."-variants"})
 add({fn=function(E) press(E,(k=="cross" or mode=="wordcoop") and "With the computer" or "Against the computer") end,after=2})
 add({fn=function(E)
     local page=require("gzreader_tablescreen").instance
     assert(page and page.room.practice)
     E.saved = page.room.practice
     page:onTbClose()
 end,after=2})
 add({fn=function(E)
     E.board:play(mode)
     press(E,"Continue with computer")
     local page=require("gzreader_tablescreen").instance
     assert(page and page.room.practice == E.saved)
     page:onTbClose()
 end,after=2})
 end
end
add({fn=function(E) E.board:play("maze") end,after=2})
add({fn=function(E) press(E,"Race the computer (1:30)") end,after=3})
add({shot="maze-trial"})
return s
