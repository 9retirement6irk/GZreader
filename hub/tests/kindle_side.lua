-- The Kindle's side of the vault, for test_vault_browser.py: GZreader's own
-- gzreader_hubvault.lua, run with luajit.
--   luajit kindle_side.lua <plugin dir> keypair            -> "<private hex> <public hex>"
--   luajit kindle_side.lua <plugin dir> open <private> <public> <file with GET /api/v1/vault's JSON>
--                                                           -> one line per sign-in: the opened JSON text
--   luajit kindle_side.lua <plugin dir> offer <private> <public> <device id> <file with a connect action's JSON>
--                                                           -> the sign-in a person sealed for this Kindle, opened
--   luajit kindle_side.lua <plugin dir> seal <private> <public> <vault file> <service> <file with the sign-in's JSON>
--                                                           -> the sign-in sealed under the person's key, as the Kindle sends it
local dir, what = arg[1], arg[2]
package.path = dir .. "/?.lua;" .. package.path
-- (the plugin's JSON module wants KOReader around it: the sealed text is handed back as it is)
package.loaded["gzreader_json"] = { decode = function(text) return { service = text:match('"service":"([%w_]+)"'), text = text } end,
    encode = function(t) return t.text end }
local Vault = require("gzreader_hubvault")
if what == "keypair" then
    local priv, pub = Vault.keypair()
    print(priv .. " " .. pub)
elseif what == "open" then
    local priv, pub = arg[3], arg[4]
    local f = assert(io.open(arg[5])); local text = f:read("*a"); f:close()
    local device, person = text:match('"device": ?(%d+)'), text:match('"person": ?(%d+)')
    local epk, wrapped = text:match('"epk": ?"(%x+)"'), text:match('"wrapped": ?"(%x+)"')
    local key = Vault.openKey(priv, pub, { epk = epk, wrapped = wrapped }, device)
    if not key then print("NO KEY"); os.exit(1) end
    for item in text:gmatch('{"service".-}') do
        local opened = Vault.openItem(key, person, { service = item:match('"service": ?"([%w_]+)"'), sealed = item:match('"sealed": ?"(%x+)"') })
        print(opened and opened.text or "NOT OPENED")
    end
elseif what == "feeds" then
    -- <private> <public> <vault file> <file with the sealed list> -> the list's JSON text, opened with the person's key
    local priv, pub = arg[3], arg[4]
    local f = assert(io.open(arg[5])); local text = f:read("*a"); f:close()
    local device, person = text:match('"device": ?(%d+)'), text:match('"person": ?(%d+)')
    local key = Vault.openKey(priv, pub, { epk = text:match('"epk": ?"(%x+)"'), wrapped = text:match('"wrapped": ?"(%x+)"') }, device)
    if not key then print("NO KEY"); os.exit(1) end
    local s = assert(io.open(arg[6])); local sealed = s:read("*a"):gsub("%s+", ""); s:close()
    local plain = require("gzreader_spake").open(key, sealed, "gzhub:paper:" .. person)
    print(plain or "NOT OPENED")
elseif what == "offer" then
    -- <private> <public> <device id> <file with a connect action's JSON> -> the sign-in's JSON text, opened as the Kindle does
    local f = assert(io.open(arg[6])); local text = f:read("*a"); f:close()
    local offer = { service = text:match('"service": ?"([%w_]+)"'), epk = text:match('"epk": ?"(%x+)"'), sealed = text:match('"sealed": ?"(%x+)"') }
    local opened = Vault.openOffer(arg[3], arg[4], offer, arg[5])
    print(opened and opened.text or "NOT OPENED")
elseif what == "seal" then
    local priv, pub = arg[3], arg[4]
    local f = assert(io.open(arg[5])); local text = f:read("*a"); f:close()
    local device, person = text:match('"device": ?(%d+)'), text:match('"person": ?(%d+)')
    local key = Vault.openKey(priv, pub, { epk = text:match('"epk": ?"(%x+)"'), wrapped = text:match('"wrapped": ?"(%x+)"') }, device)
    if not key then print("NO KEY"); os.exit(1) end
    local d = assert(io.open(arg[7])); local plain = d:read("*a"); d:close()
    print(Vault.sealItem(key, person, { service = arg[6], text = plain }))
end
