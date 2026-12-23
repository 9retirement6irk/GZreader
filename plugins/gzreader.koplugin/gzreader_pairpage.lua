-- HTML served to the browser (a phone's or a computer's) during setup. Self-contained, no external assets.

local PairPage = {}

local function esc(s)
    return (tostring(s or ""):gsub("[&<>\"']", {
        ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;",
    }))
end

local STYLE = [[
:root{--bg:#faf1e4;--card:#fffaf0;--ink:#2e211b;--muted:#7a6252;--line:#e3d4bd;--accent:#b5583a;--accent2:#8a3f27;--bad:#9b2c1f;--good:#2f7a4a;--chip:#fff3c4;--blue:#b5583a;--off:#a8957f;--rule:#dfe8f2;--margin:#e8a8a0;--pen:#22406b;--wood:#3d2b22;--wood2:#8d6a48;--tan:#f0c987;--frame:#8b5e3c;--cork:#c99a5e;--cd1:#b5854b;--cd2:#d8ad73;--n1:#fdf6d3;--n2:#e3efe0;--n3:#fde3d6;--n4:#e6e7f5;--hand:"Patrick Hand","Bradley Hand","Segoe Print",cursive}
@media (prefers-color-scheme:dark){:root{--bg:#241a15;--card:#33271f;--ink:#f3e6d3;--muted:#c2aa92;--line:#4a3a2f;--accent:#d0734f;--bad:#ef9a83;--good:#79c48f;--chip:#4a3a24;--blue:#e0b56c;--off:#8a7765;--rule:#3e3a3e;--margin:#7a4038;--pen:#b9cdf0;--wood:#17100c;--wood2:#4a3524;--frame:#5a3a24;--cork:#8f6a3f;--cd1:#7e5b33;--cd2:#9e7848;--n1:#e8dfb8;--n2:#cfdccb;--n3:#e8cdbf;--n4:#d2d3e2}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 Georgia,"Noto Serif","Times New Roman",serif;padding:24px 16px}
main{max-width:420px;margin:0 auto}
h1{font-size:22px;margin:0 0 4px;letter-spacing:-.01em}
p.sub{margin:0 0 20px;color:var(--muted);font-size:14px}
form,.card{background:var(--card);border:0;border-radius:3px;padding:18px;box-shadow:0 6px 16px rgba(60,35,20,.2)}
label{display:block;font-size:12px;letter-spacing:1.4px;text-transform:uppercase;color:var(--muted);margin:0 0 6px}
input{width:100%;font:inherit;padding:11px 12px;border:1px solid var(--line);border-radius:8px;background:transparent;color:inherit;margin:0 0 14px}
input:focus{outline:2px solid var(--accent);outline-offset:1px}
input.pin{font-size:28px;letter-spacing:.25em;text-align:center;font-variant-numeric:tabular-nums}
button{width:100%;font:inherit;font-weight:700;padding:12px;border:0;border-radius:999px;background:var(--accent);color:#fffaf0;cursor:pointer;box-shadow:0 3px 0 var(--accent2)}
button:disabled{opacity:.6}
button.alt{background:transparent;color:var(--ink);border:1px solid var(--line);margin-top:10px;box-shadow:none}
.or{display:flex;align-items:center;gap:10px;color:var(--muted);font-size:12px;margin:16px 0 6px}
.or:before,.or:after{content:"";flex:1;border-top:1px solid var(--line)}
code{font-size:12px;word-break:break-all;background:var(--bg);padding:1px 4px;border-radius:4px}
details{margin-top:14px}summary{cursor:pointer;font-size:14px;color:var(--muted)}
.err{color:var(--bad);font-size:14px;margin:0 0 14px}
.ok{color:var(--good);font-weight:600}
.note{color:var(--muted);font-size:12px;margin-top:16px}
]]

local function shell(title, inner, body_class)
    local page = table.concat({
        '<!doctype html><html lang="en"><head><meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width,initial-scale=1">',
        '<meta name="robots" content="noindex">',
        "<title>", esc(title), "</title><style>", STYLE, "</style></head><body",
        body_class and (' class="' .. body_class .. '"') or "", "><main>",
        inner,
        "</main></body></html>",
    })
    -- (on a Nook the page talks about the Nook)
    local okd, Device = pcall(require, "device")
    if okd and Device.isNook and Device:isNook() then page = page:gsub("Kindle", "Nook") end
    return page
end

function PairPage.gone()
    return shell("Link expired", '<h1>This page has closed</h1><div class="card"><p>The page works while its QR code is on the Kindle\'s screen. To open it again: Send books in the quick panel (Menu, or on a touch Kindle swipe down from the top), or Connect with QR code in the Grimmory, Notes or Calendar tab.</p></div>')
end

--- The Kindle's address typed into a browser: the PIN on its screen first.
--- st = { tries_left, wrong, off }.
function PairPage.pin(st)
    st = st or {}
    local inner
    if st.off then
        inner = '<div class="card"><p class="err" style="margin:0 0 8px">The PIN is off after 5 wrong tries.</p>'
            .. '<p style="margin:0">Scan the QR code on the Kindle\'s screen instead, or close setup on the Kindle and open it again for a new PIN.</p></div>'
    else
        inner = '<form method="post" action="/" autocomplete="off">'
            .. '<label for="pin">PIN</label>'
            .. '<input id="pin" name="pin" class="pin" inputmode="numeric" autocomplete="one-time-code" maxlength="7" placeholder="123 456" required autofocus>'
            .. (st.wrong and ('<p class="err">That isn\'t the PIN. ' .. (st.tries_left == 1 and "1 try left." or (esc(st.tries_left) .. " tries left.")) .. "</p>") or "")
            .. '<button type="submit">Continue</button></form>'
            .. (st.log and '<p class="note">The PIN is under the QR code on the Kindle\'s screen, while it\'s sending the log.</p>'
                or '<p class="note">The PIN is under the QR code on the Kindle\'s screen, while setup is open there (Connect in its quick panel).</p>')
    end
    -- (st.log: the diagnostic log's page, GZreader → Send the diagnostic log)
    return shell(st.log and "Diagnostic log" or "Kindle setup", (st.log and "<h1>Get the diagnostic log</h1>" or "<h1>Set up your Kindle</h1>")
        .. '<p class="sub">Enter the PIN shown on the Kindle\'s screen.</p>' .. inner)
end

---------------------------------------------------------------- the phone page

local HUB_STYLE = [[
body.hub main{max-width:1040px}
a{color:inherit;text-underline-offset:2px}
a.button{display:block;text-align:center;font-weight:700;padding:12px;border-radius:999px;background:var(--accent);color:#fffaf0;text-decoration:none;box-shadow:0 3px 0 var(--accent2)}
body.hub{padding-top:0}
header.kindle{position:relative;display:flex;align-items:center;gap:14px;margin:0 -16px 20px;padding:22px 20px 30px;color:#faf1e4;background:radial-gradient(ellipse at 85% 0%,var(--wood2) 0%,var(--wood) 60%)}
header.kindle::after{content:"";position:absolute;left:0;right:0;bottom:0;height:10px;background:repeating-linear-gradient(45deg,#b5583a 0 6px,#a24c31 6px 12px)}
header.kindle .chip{width:46px;height:60px;border-radius:6px;background:#ebe4d6;border:3px solid #d7cfbf;color:#3d2b22;box-shadow:0 4px 8px rgba(0,0,0,.4);display:flex;align-items:center;justify-content:center;flex:none;transform:rotate(-6deg)}
header.kindle h1{margin:0;font-size:22px}header.kindle p.sub{margin:2px 0 0;display:flex;align-items:center;gap:6px;color:var(--tan)}
nav{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:18px 14px;margin:0 0 10px;padding:18px 14px;border:12px solid var(--frame);border-radius:12px;background-color:var(--cork);background-image:radial-gradient(var(--cd1) 1px,transparent 1.5px),radial-gradient(var(--cd2) 1px,transparent 1.5px);background-size:7px 7px,11px 11px;box-shadow:inset 0 0 0 2px rgba(0,0,0,.15),0 8px 18px rgba(60,35,20,.25)}
nav a{position:relative;display:flex;flex-direction:column;align-items:center;gap:6px;padding:16px 4px 10px;background:var(--n1);color:#2e211b;text-decoration:none;font-size:13px;font-weight:700;text-align:center;line-height:1.2;box-shadow:0 4px 8px rgba(60,35,20,.3);transform:rotate(-2deg)}
nav a:nth-child(4n+2){background:var(--n2);transform:rotate(1.5deg)}nav a:nth-child(4n+3){background:var(--n3);transform:rotate(-1deg)}nav a:nth-child(4n){background:var(--n4);transform:rotate(2deg)}
nav a.off{background:#efe6d6 !important;color:#8f7d6b;border:1px dashed #b9a78f;box-shadow:0 3px 6px rgba(60,35,20,.2)}
nav a.on{outline:3px solid var(--accent);outline-offset:2px;background:#fff3c4 !important;color:#2e211b}
nav a svg{width:26px;height:26px;flex:none}
nav a .b{position:absolute;top:-6px;right:-6px;width:24px;height:24px;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:20px;font-weight:400;font-family:var(--hand);color:#2f7a4a}
nav a .b svg{width:12px;height:12px}
.b.hub{background:radial-gradient(circle at 35% 35%,#c44a3a,#8e2418);color:#f6d7c9;box-shadow:0 2px 3px rgba(0,0,0,.35)}.b.on{top:2px;right:4px;transform:rotate(-8deg)}.b.off{top:2px;right:6px;color:#a8957f}
.legend{display:flex;flex-wrap:wrap;justify-content:center;gap:6px 16px;color:var(--muted);font-size:12px;font-weight:600;margin:12px 0 16px}
.legend span{display:inline-flex;align-items:center;gap:6px}.legend i{width:12px;height:12px;border-radius:50%;display:inline-block}
.legend i.hub{background:radial-gradient(circle at 35% 35%,#c44a3a,#8e2418)}.legend i.on,.legend i.off{width:auto;height:auto;border-radius:0;font-style:normal;font-family:var(--hand);font-size:18px;line-height:1}.legend i.on{color:#2f7a4a}.legend i.off{color:var(--off)}
section{background-color:var(--card);border:0;border-radius:3px;padding:22px 18px 18px 46px;margin:0 0 16px;scroll-margin-top:60px;box-shadow:0 8px 18px rgba(60,35,20,.2);background-image:linear-gradient(90deg,transparent 0 28px,var(--margin) 28px 30px,transparent 30px),repeating-linear-gradient(transparent 0 31px,var(--rule) 31px 32px)}
section h2{font-family:Georgia,serif}
p.managed{background:#8e2418 !important;color:#f6d7c9 !important;border-radius:10px !important}
.js section.tab{display:none}.js section.tab.on{display:block}
details.box{border-top:1px solid var(--line);margin-top:14px;padding-top:12px}
details.box>summary{font-size:15px;font-weight:600;color:var(--ink)}
section h2{font-size:18px;margin:0 0 2px}
section .what{color:var(--muted);font-size:14px;margin:0 0 14px}
.status{display:flex;align-items:center;gap:8px;font-size:15px;margin:0 0 14px}
.dot{width:9px;height:9px;border-radius:50%;background:var(--line);flex:none}
.dot.on{background:var(--good)}
form{background:none;border:0;padding:0;margin:0;box-shadow:none}
.flash{border-radius:12px;padding:12px 14px;margin:0 0 16px;font-size:15px;border:1px solid var(--line);background:var(--card)}
.flash.ok{color:var(--good)}.flash.bad{color:var(--bad)}
.row{border-top:1px solid var(--line);padding:12px 0 2px}
.row:first-of-type{border-top:0;padding-top:0}
.row h3{font-size:15px;margin:0 0 8px;display:flex;justify-content:space-between;gap:8px}
.row h3 small{color:var(--muted);font-weight:400;font-size:12px}
.check{display:flex;align-items:center;gap:8px;font-size:14px;margin:0 0 12px;font-weight:400}
.check input{width:auto;margin:0}
.two{display:flex;gap:8px}.two button{flex:1}
.pair{border-left:3px solid var(--line);padding-left:10px;margin:0 0 12px}
.js-only{display:none}.js .js-only{display:block}
button.danger{background:transparent;color:var(--bad);border:1px solid var(--line);box-shadow:none}
button.small{width:auto;padding:8px 14px;font-size:14px}
textarea{width:100%;font:inherit;padding:11px 12px;border:1px solid var(--line);border-radius:10px;background:transparent;color:inherit;margin:0 0 14px}
#up p,.results p{margin:6px 0;font-size:14px;word-break:break-word}
.drop{border:2px dashed var(--line);border-radius:12px;padding:16px;text-align:center;margin:0 0 12px;color:var(--muted);font-size:14px}
.drop input{margin:10px 0 0}
select.sel{width:100%;font:inherit;padding:10px;border:1px solid var(--line);border-radius:10px;background:transparent;color:inherit;margin:0 0 14px}
/* wide screens: the tabs down the side, the page beside them */
@media (min-width:760px){
body{padding:40px 28px}
h1{font-size:26px}
.layout{display:grid;grid-template-columns:320px minmax(0,1fr);gap:28px;align-items:start}
body.hub{padding-top:0}
header.kindle{margin:0 -28px 28px;padding:26px 28px 34px}
nav{grid-template-columns:repeat(2,minmax(0,1fr));position:sticky;top:24px}
.legend{margin:12px 0 0}
section{padding:26px 28px 26px 64px;scroll-margin-top:24px;background-image:linear-gradient(90deg,transparent 0 42px,var(--margin) 42px 44px,transparent 44px),repeating-linear-gradient(transparent 0 31px,var(--rule) 31px 32px)}
section h2{font-size:20px}
section>form,section>.what,section>.status,section>.err,section>details,section>p,section>a.button{max-width:600px}
.drop{padding:28px}
}
@media (min-width:1100px){.layout{grid-template-columns:340px minmax(0,1fr)}}
]]

local function form(action, inner, busy)
    return '<form method="post" action="' .. esc(action) .. '" autocomplete="off"'
        .. ' onsubmit="var b=event.submitter;if(b){setTimeout(function(){b.disabled=true;b.textContent=\'' .. (busy or "Working…") .. '\'},0)}">'
        .. inner .. "</form>"
end

--- A labelled text field: id (unique on the page), the form field's name.
local function input(id, name, label, value, attrs)
    return '<label for="' .. esc(id) .. '">' .. esc(label) .. '</label><input id="' .. esc(id) .. '" name="' .. name .. '" '
        .. (attrs or "") .. ' value="' .. esc(value) .. '">'
end

local URL_ATTRS = 'inputmode="url" autocapitalize="off" autocorrect="off" spellcheck="false"'
local NAME_ATTRS = 'autocapitalize="off" autocorrect="off" spellcheck="false"'

local function status(on, text)
    return '<p class="status"><span class="dot' .. (on and " on" or "") .. '"></span><span>' .. text .. "</span></p>"
end

local function confirmJs(text)
    return ' onclick="return confirm(\'' .. esc(text):gsub("'", "\\'") .. '\')"'
end

local function grimmorySection(st, base)
    local g = st.grimmory or {}
    local orbit = g.backend == "bookorbit"
    -- which book server the form is for: the one typed last, else the one signed in to
    local picked = ((g.form or {}).backend or g.backend) == "bookorbit" and "bookorbit" or "grimmory"
    -- The heading names the server: the one connected, else the one chosen below (it follows the choice).
    local title = g.connected and (orbit and "BookOrbit" or "Grimmory") or (picked == "bookorbit" and "BookOrbit" or "Grimmory")
    local parts = { '<section id="grimmory" class="tab"><h2 id="g_title"' .. (g.connected and ' data-fixed="1"' or "") .. ">" .. title .. "</h2>",
        '<p class="what">Your book library: browse and download books on the Kindle, reading progress kept in sync.</p>' }
    if g.connected then
        parts[#parts + 1] = status(true, (orbit and "Connected to BookOrbit as <b>" or "Connected as <b>") .. esc(g.username) .. "</b> · " .. esc(g.host))
        if orbit then
            parts[#parts + 1] = '<p class="note">' .. esc(g.bookorbit_note or "") .. "</p>"
            if g.bookorbit_advice then parts[#parts + 1] = '<p class="err">' .. esc(g.bookorbit_advice) .. "</p>" end
            -- the API key for BookOrbit's audiobooks (never shown back: only whether one is kept)
            if g.key_error then parts[#parts + 1] = '<p class="err">' .. esc(g.key_error) .. "</p>" end
            parts[#parts + 1] = form(base .. "/grimmory/apikey",
                '<label for="g_apikey">API key (audiobooks, collections, book requests)' .. (g.bookorbit_api_key and " (one is saved)" or "") .. "</label>"
                .. '<input id="g_apikey" name="api_key" type="password" autocomplete="off" placeholder="bok_…">'
                .. '<p class="note">From BookOrbit: Settings → You → API keys → Create API key. ' .. esc(g.bookorbit_key_needs or "")
                .. " Needed for audiobooks, changing collections and book requests. Leave empty and save to remove it.</p>"
                .. '<button type="submit">Save API key</button>', "Checking…")
        end
        parts[#parts + 1] = form(base .. "/grimmory/disconnect",
            '<button class="danger" type="submit"' .. confirmJs("Disconnect the Kindle from " .. (orbit and "BookOrbit" or "Grimmory") .. "? Downloaded books stay on the Kindle.")
            .. ">Disconnect</button>", "Disconnecting…")
        parts[#parts + 1] = "<details" .. (g.other and " open" or "") .. "><summary>Sign in again or with another account</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "Not connected")
    end
    if g.error then parts[#parts + 1] = '<p class="err">' .. esc(g.error) .. "</p>" end
    -- Each server's own way in, in its own block: only the chosen server's block shows and is sent
    -- (the other's fields are disabled, so a browser leaves them out).
    local function block(server, inner)
        local on = picked == server
        return '<div data-for="' .. server .. '"' .. (on and "" or ' style="display:none"') .. ">" .. inner .. "</div>"
    end
    local function off(server) return picked == server and "" or " disabled" end
    -- Grimmory: user name and password, and single sign-on when the server has it
    local sso = g.sso
    local sso_block = ""
    if sso ~= false then
        local label = type(sso) == "table" and sso.name and ("Sign in with " .. sso.name) or "Sign in with SSO"
        sso_block = '<button class="' .. ((type(sso) == "table" and sso.only) and "" or "alt")
            .. '" type="submit" name="action" value="sso" formnovalidate' .. off("grimmory") .. ">" .. esc(label) .. "</button>"
            .. '<p class="note">For single sign-on, your identity provider must allow this redirect address: <code>'
            .. esc(g.redirect_uri or "") .. "</code>"
            .. (g.sso_relay and " (the same for every Kindle; the browser just needs to be on the Kindle's Wi-Fi to finish)" or "")
            .. "</p>"
    end
    local pw = input("g_username", "username", "Username", (g.form or {}).username, 'autocomplete="username" ' .. NAME_ATTRS .. off("grimmory"))
        .. '<label for="g_password">Password</label><input id="g_password" name="password" type="password" autocomplete="current-password"' .. off("grimmory") .. ">"
        .. '<button type="submit" name="action" value="password"' .. off("grimmory") .. ">Connect</button>"
    local grim
    if type(sso) == "table" and sso.only then
        grim = sso_block .. "<details><summary>Use a local Grimmory password instead</summary>" .. pw .. "</details>"
    elseif sso ~= false then
        grim = pw .. '<div class="or">or</div>' .. sso_block
    else
        grim = pw
    end
    -- BookOrbit: an API key alone (it fetches, or makes, the e-reader sign-in), or the KOReader
    -- sync user name and password. BookOrbit's e-reader sign-in has no single sign-on.
    local bo = '<label for="g_signin_key">BookOrbit API key</label>'
        .. '<input id="g_signin_key" name="api_key" type="password" autocomplete="off" placeholder="bok_…"' .. off("bookorbit") .. ">"
        .. '<p class="note">The easy way: with the key alone, the Kindle gets your KOReader sync sign-in from BookOrbit (or makes one if you have none) '
        .. "and keeps the key for audiobooks, collections and book requests. Make it in BookOrbit: Settings → You → API keys → Create API key. "
        .. esc(g.bookorbit_key_needs or "") .. "</p>"
        .. '<button type="submit" name="action" value="apikey" formnovalidate' .. off("bookorbit") .. ">Connect with the API key</button>"
        .. '<div class="or">or</div>'
        .. "<details" .. (((g.form or {}).username or "") ~= "" and " open" or "") .. "><summary>Use the KOReader sync user name and password instead</summary>"
        .. input("g_ko_username", "username", "KOReader sync user name", (g.form or {}).username, 'autocomplete="username" ' .. NAME_ATTRS .. off("bookorbit"))
        .. '<label for="g_ko_password">KOReader sync password</label><input id="g_ko_password" name="password" type="password" autocomplete="current-password"' .. off("bookorbit") .. ">"
        .. '<p class="note">From BookOrbit\'s Settings → Devices → KOReader (not your website sign-in). ' .. esc(g.bookorbit_note or "") .. "</p>"
        .. '<button class="alt" type="submit" name="action" value="password"' .. off("bookorbit") .. ">Connect</button></details>"
    local which = '<label for="g_backend">Book server</label><select id="g_backend" name="backend">'
        .. '<option value="grimmory">Grimmory</option>'
        .. '<option value="bookorbit"' .. (picked == "bookorbit" and " selected" or "") .. ">BookOrbit</option></select>"
    parts[#parts + 1] = form(base .. "/grimmory",
        which .. input("g_server", "server", "Server address", (g.form or {}).server, 'required placeholder="https://books.example.com or 192.168.1.20:6060" ' .. URL_ATTRS)
        .. block("grimmory", grim) .. block("bookorbit", bo), "Connecting…")
    -- choosing a server shows its block, names the heading after it, and switches the other's fields off
    parts[#parts + 1] = '<script>(function(){var s=document.getElementById("g_backend"),t=document.getElementById("g_title");if(!s||!s.form)return;'
        .. 'function set(){var v=s.value,g=s.form.querySelectorAll("[data-for]"),i,j,e;'
        .. 'if(t&&!t.getAttribute("data-fixed"))t.textContent=v=="bookorbit"?"BookOrbit":"Grimmory";'
        .. 'for(i=0;i<g.length;i++){var on=g[i].getAttribute("data-for")==v;g[i].style.display=on?"":"none";'
        .. 'e=g[i].querySelectorAll("input,button");for(j=0;j<e.length;j++)e[j].disabled=!on;}}'
        .. "s.onchange=set;set();})();</script>"
    if g.connected then parts[#parts + 1] = "</div></details>" end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

-- Handwriting to text (gzreader_handwriting.lua), in the Notes tab: where it's
-- read. The key for reading it with AI is the AI tab's.
local function handwritingPart(st, base)
    local h = st.handwriting
    if not h then return "" end
    local ai = h.ai_name
    local function choice(value, label, off)
        return '<label class="check"><input type="radio" name="engine" value="' .. value .. '"' .. (h.chosen == value and " checked" or "")
            .. (off and " disabled" or "") .. "> " .. label .. "</label>"
    end
    local parts = { '<h2 id="handwriting" style="margin-top:22px">Handwriting to text</h2>',
        '<p class="what">While drawing, the text tool\'s Write and the lasso\'s To text turn your writing into typed text. It can be read on the Kindle (nothing leaves it), or with AI: then only the writing being read is sent, as a black-and-white picture, never the page or your other notes.</p>',
        status(h.engine ~= "kindle", "Your writing is read " .. (h.engine == "kindle" and "<b>on the Kindle</b>" or ("with AI: <b>" .. esc(ai or "") .. "</b>"))) }
    if h.error then parts[#parts + 1] = '<p class="err">' .. esc(h.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/handwriting",
        choice("kindle", "On the Kindle") .. choice("ai", ai and ("With AI: " .. esc(ai)) or "With AI", not ai)
        .. '<p class="note">' .. (ai and "The AI service and its key are in the <a href=\"#ai\">AI tab</a>."
            or "To read it with AI, first give a key in the <a href=\"#ai\">AI tab</a>.") .. "</p>"
        .. '<button type="submit">Save</button>', "Saving…")
    return table.concat(parts)
end

-- The AI connection (gzreader_ai.lua): one key for everything that uses AI.
-- A key saved on the Kindle is never sent back to the page: it says "set",
-- and a field left empty keeps it.
local function aiSection(st, base)
    local a = st.ai
    if not a then return "" end
    local function choice(value, label)
        return '<label class="check"><input type="radio" name="provider" value="' .. value .. '"' .. (a.chosen == value and " checked" or "")
            .. "> " .. esc(label) .. "</label>"
    end
    local function key(id, name, label, set, hint)
        return '<label for="' .. id .. '">' .. esc(label) .. (set and " (set: leave empty to keep it)" or "") .. '</label><input id="' .. id
            .. '" name="' .. name .. '" type="password" placeholder="' .. esc(set and "••••••••" or hint) .. '" ' .. NAME_ATTRS .. ">"
    end
    local parts = { '<section id="ai" class="tab"><h2>AI</h2>',
        '<p class="what">One key of your own for everything on the Kindle that asks an AI service something: reading your handwriting (Notes), the daily paper\'s AI edition, and whatever comes next. Nothing is sent until you switch a use on, and then only what it needs: the writing being read, as a picture, or a news story\'s headline and text for its summary.</p>',
        status(a.provider ~= nil, a.provider and ("Set up: <b>" .. esc(a.name) .. "</b>") or "Not set up") }
    if a.provider then
        local uses = {}
        for _i, u in ipairs(a.uses or {}) do uses[#uses + 1] = esc(u) end
        parts[#parts + 1] = '<p class="note">Used for: ' .. (#uses > 0 and table.concat(uses, ", ") or "nothing yet (switch it on in the Notes tab or the Daily paper tab)") .. ".</p>"
    end
    if a.error then parts[#parts + 1] = '<p class="err">' .. esc(a.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/ai",
        choice("claude", "Claude (Anthropic)") .. choice("openai", "An online service (OpenAI-style)")
        .. '<details' .. ((a.chosen == "claude" or not a.claude_set) and " open" or "") .. '><summary>Claude</summary><div style="margin-top:10px">'
        .. key("ai_ckey", "claude_key", "Claude API key", a.claude_set, "sk-ant-…")
        .. input("ai_cmodel", "claude_model", "Model (empty: " .. a.claude_default .. ")", a.claude_model, 'placeholder="' .. esc(a.claude_default) .. '" ' .. NAME_ATTRS)
        .. '<p class="note">An API key from console.anthropic.com → API keys. Paid by use: reading a few handwritten words costs a fraction of a cent.</p>'
        .. "</div></details>"
        .. '<details' .. (a.chosen == "openai" and " open" or "") .. '><summary>An online service (OpenAI-style)</summary><div style="margin-top:10px">'
        .. input("ai_url", "openai_url", "Service address (empty: " .. a.openai_default .. ")", a.openai_url, 'placeholder="' .. esc(a.openai_default) .. '" ' .. URL_ATTRS)
        .. key("ai_okey", "openai_key", "Service key", a.openai_set, "sk-…")
        .. input("ai_omodel", "openai_model", "Model", a.openai_model, 'placeholder="the model\'s name" ' .. NAME_ATTRS)
        .. '<p class="note">Any service that speaks OpenAI\'s Chat Completions API: OpenAI itself, or a model you run yourself (http:// only for a computer on your own network). For handwriting the model must read pictures.</p>'
        .. "</div></details>"
        .. '<button type="submit">Save</button>', "Saving…")
    if a.claude_set or a.openai_set then
        parts[#parts + 1] = form(base .. "/ai",
            '<input type="hidden" name="clear" value="1"><button class="danger" type="submit"'
            .. confirmJs("Remove the AI keys from the Kindle? Handwriting is then read on the Kindle, and the daily paper is the ordinary one.") .. ">Remove the keys</button>", "Removing…")
    end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

local function memosSection(st, base)
    local m = st.memos or {}
    local parts = { '<section id="notes" class="tab"><h2>Notes (Memos)</h2>',
        '<p class="what">The Notes tab shows your <a href="https://usememos.com">Memos</a> notes as sticky notes; write, edit and tick checklists on the Kindle.</p>' }
    if m.connected then
        parts[#parts + 1] = status(true, "Connected as <b>" .. esc(m.user) .. "</b> · " .. esc(m.host))
        parts[#parts + 1] = form(base .. "/memos/disconnect",
            '<button class="danger" type="submit"' .. confirmJs("Disconnect Notes from Memos? The notes kept on the Kindle are removed; your notes in Memos stay.")
            .. ">Disconnect</button>", "Disconnecting…")
        parts[#parts + 1] = "<details><summary>Change the address or access token</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "Not connected")
    end
    if m.error then parts[#parts + 1] = '<p class="err">' .. esc(m.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/memos",
        input("m_server", "server", "Memos address", (m.form or {}).server, 'required placeholder="https://memos.example.com" ' .. URL_ATTRS)
        .. '<label for="m_token">Access token</label><input id="m_token" name="token" type="password" required ' .. NAME_ATTRS .. ">"
        .. '<button type="submit">Connect</button>'
        .. '<div class="or">or</div><button class="alt" type="submit" name="action" value="sso" formnovalidate>Sign in with single sign-on (SSO)</button>'
        .. '<p class="note">Single sign-on needs an identity provider set up in Memos (Settings → SSO), and <code>' .. esc(m.redirect_uri or "") .. "</code> as a redirect URI on Memos' client there"
        .. (m.sso_relay and " (the same for every Kindle)" or "") .. '. The Kindle then makes an access token for itself in Memos, described “GZreader (this Kindle)”, and keeps only that.</p>'
        .. '<details><summary>Where do I get an access token?</summary><p class="note">In Memos: Settings → My account → Access Tokens → create one (no expiry, or a long one). The Kindle keeps the token, never your password.</p></details>',
        "Connecting…")
    if m.connected then parts[#parts + 1] = "</div></details>" end
    parts[#parts + 1] = handwritingPart(st, base)
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

-- Music Assistant's speakers (gzreader_musicassistant.lua), in the House tab under Home Assistant: on Kindles whose
-- sound goes out over Bluetooth. The token is typed here and never shown again.
local function speakersPart(st, base)
    local m = st.speakers
    if not m then return "" end
    local parts = { '<h2 id="speakers" style="margin-top:28px">Speakers (Music Assistant)</h2>',
        '<p class="what">With <a href="https://music-assistant.io">Music Assistant</a> and <a href="https://github.com/eknoes/toothspin">ToothSpin</a> in your house, this Kindle can play on any of Music Assistant\'s speakers: connect its Bluetooth to ToothSpin, play something, and choose a speaker with the quick panel\'s Output tile. It\'s a sign-in of its own, beside Home Assistant\'s: the House tab doesn\'t use it, and the Music tab\'s music comes from Plex.</p>' }
    if m.connected then
        parts[#parts + 1] = status(true, "Connected to <b>Music Assistant</b> · " .. esc(m.host)
            .. (m.input and (" · this Kindle is <b>" .. esc(m.input) .. "</b>") or ""))
        parts[#parts + 1] = form(base .. "/speakers/disconnect",
            '<button class="danger" type="submit"' .. confirmJs("Disconnect from Music Assistant? The address and token are removed from the Kindle (delete the token in Music Assistant too).")
            .. ">Disconnect</button>", "Disconnecting…")
        parts[#parts + 1] = "<details><summary>Change the address or token</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "Not connected")
    end
    if m.error then parts[#parts + 1] = '<p class="err">' .. esc(m.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/speakers",
        input("s_server", "server", "Music Assistant address", (m.form or {}).server, 'required placeholder="homeassistant.local:8095" ' .. URL_ATTRS)
        .. '<label for="s_token">Long-lived token</label><input id="s_token" name="token" type="password" required ' .. NAME_ATTRS .. ">"
        .. '<button type="submit">Connect</button>'
        .. '<details><summary>Where do I get a token?</summary><p class="note">In Music Assistant: Settings → your profile → Long-lived access tokens → create one, and copy it here.</p></details>'
        .. '<details><summary>Which address?</summary><p class="note">The one you open Music Assistant with on this Wi‑Fi, e.g. <code>homeassistant.local:8095</code> or <code>192.168.1.20:8095</code> (port 8095 is added when there\'s none).</p></details>',
        "Connecting…")
    if m.connected then parts[#parts + 1] = "</div></details>" end
    return table.concat(parts)
end

local function houseSection(st, base)
    local h = st.house
    if not h then return "" end
    local parts = { '<section id="house" class="tab"><h2>House (Home Assistant)</h2>',
        '<p class="what">The House tab shows your <a href="https://www.home-assistant.io">Home Assistant</a> rooms with their lights, switches, thermostats, locks and scenes, to switch from the Kindle. Turn the tab on in Settings → Accounts and services → House.</p>' }
    if h.connected then
        parts[#parts + 1] = status(true, "Connected to <b>" .. esc(h.name or "Home Assistant") .. "</b> · " .. esc(h.host))
        parts[#parts + 1] = form(base .. "/house/disconnect",
            '<button class="danger" type="submit"' .. confirmJs("Disconnect from Home Assistant? The address and token are removed from the Kindle (delete the token in Home Assistant too).")
            .. ">Disconnect</button>", "Disconnecting…")
        parts[#parts + 1] = "<details><summary>Change the address or token</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "Not connected")
    end
    if h.error then parts[#parts + 1] = '<p class="err">' .. esc(h.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/house",
        input("h_server", "server", "Home Assistant address", (h.form or {}).server, 'required placeholder="homeassistant.local:8123" ' .. URL_ATTRS)
        .. '<label for="h_token">Long-lived access token</label><input id="h_token" name="token" type="password" required ' .. NAME_ATTRS .. ">"
        .. '<button type="submit">Connect</button>'
        .. '<details><summary>Where do I get a token?</summary><p class="note">In Home Assistant: your profile (bottom left) → Security → Long-lived access tokens → Create token. Copy it here: Home Assistant shows it only once. A token made by an administrator also brings your rooms (areas); with another one the tab groups things by kind. The Kindle keeps the token, never your password, and never writes it to its log.</p></details>'
        .. '<details><summary>Which address?</summary><p class="note">The one you open Home Assistant with on this Wi‑Fi, e.g. <code>homeassistant.local:8123</code> or <code>192.168.1.20:8123</code> (port 8123 is added when there\'s none). A Home Assistant Cloud or other https:// address works too.</p></details>',
        "Connecting…")
    if h.connected then parts[#parts + 1] = "</div></details>" end
    -- (Music Assistant's speakers: here, not under Music: it sends this Kindle's sound to a speaker, it isn't a library)
    parts[#parts + 1] = speakersPart(st, base)
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

-- Mealie (the Recipes tab): an API token, or single sign-on.
-- PinePods (the Podcasts tab): its address and an API key, typed here and never shown again.
local function podcastsSection(st, base)
    local p = st.podcasts
    if not p then return "" end
    local parts = { '<section id="podcasts" class="tab"><h2>Podcasts (PinePods)</h2>',
        '<p class="what">The Podcasts tab plays the shows of your <a href="https://www.pinepods.online">PinePods</a>: what you were listening to, your queue, the latest episodes and each show. Episodes are downloaded to the Kindle, and PinePods is told how far you got. Turn the tab on in Settings → Accounts and services → Podcasts.</p>' }
    if p.connected then
        parts[#parts + 1] = status(true, "Connected to <b>PinePods</b> · " .. esc(p.host))
        parts[#parts + 1] = form(base .. "/podcasts/disconnect",
            '<button class="danger" type="submit"' .. confirmJs("Disconnect from PinePods? The address and API key are removed from the Kindle (delete the key in PinePods too). Episodes on the Kindle stay.")
            .. ">Disconnect</button>", "Disconnecting…")
        parts[#parts + 1] = "<details><summary>Change the address or key</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "Not connected")
    end
    if p.error then parts[#parts + 1] = '<p class="err">' .. esc(p.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/podcasts",
        input("pp_server", "server", "PinePods address", (p.form or {}).server, 'required placeholder="pinepods.example.com" ' .. URL_ATTRS)
        .. '<label for="pp_key">API key</label><input id="pp_key" name="key" type="password" required ' .. NAME_ATTRS .. ">"
        .. '<button type="submit">Connect</button>'
        .. '<details><summary>Where do I get an API key?</summary><p class="note">In PinePods: Settings → API keys → create one, and copy it here.</p></details>'
        .. '<details><summary>Which address?</summary><p class="note">The one you open PinePods with, e.g. <code>pinepods.example.com</code> or, at home, <code>192.168.1.20:8040</code>.</p></details>',
        "Connecting…")
    if p.connected then parts[#parts + 1] = "</div></details>" end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

-- The device hub (gzreader_hub.lua; the wiki's Device hub page).
local function deviceHubSection(st, base)
    local h = st.devicehub
    if not h then return "" end
    local parts = { '<section id="devicehub" class="tab"><h2>Device hub</h2>',
        '<p class="what">A GZreader hub is a small server of your own that the GZreaders of a household check in to: its page lists each device with its name, when it was last seen and what it\'s connected to.</p>' }
    if h.connected then
        parts[#parts + 1] = status(true, "Joined <b>" .. esc(h.host or "?") .. "</b> as <b>" .. esc(h.name or "?") .. "</b>"
            .. (h.owner and (" · " .. esc(h.owner)) or ""))
        if h.error then parts[#parts + 1] = '<p class="err">' .. esc(h.error) .. "</p>" end
        parts[#parts + 1] = form(base .. "/devicehub/name",
            input("h_name", "name", "Device name", h.name, 'required maxlength="60"')
            .. '<button type="submit">Rename</button>', "Renaming…")
        parts[#parts + 1] = form(base .. "/devicehub/disconnect",
            '<button class="danger" type="submit"' .. confirmJs("Disconnect from the hub? This Kindle is taken off the hub's list. Its accounts and settings stay as they are.")
            .. ">Disconnect</button>", "Disconnecting…")
    else
        parts[#parts + 1] = status(false, "Not connected")
        if h.error then parts[#parts + 1] = '<p class="err">' .. esc(h.error) .. "</p>" end
        parts[#parts + 1] = form(base .. "/devicehub",
            input("h_server", "server", "Hub address", (h.form or {}).server, 'required placeholder="hub.example.com" ' .. URL_ATTRS)
            .. input("h_code", "code", "Code", "", 'required placeholder="ABCD-EFGH" autocapitalize="characters" autocomplete="off"')
            .. '<button type="submit">Join</button>'
            .. '<details><summary>Where do I get a code?</summary><p class="note">Open your hub\'s page, sign in, and press Add a Kindle under your name (Users). The code works once, for 15 minutes. The hub gets this Kindle\'s name, model, GZreader version, battery and the names of its connected accounts; never a password, key or token.</p></details>',
            "Joining…")
    end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

-- Wi-Fi (Kindles; gzreader_phone.lua's wifiState): the networks saved on the Kindle, each with Forget (not the one it's
-- on: this page reaches it through that one); a network added by its name (one in range, or typed) and password.
local function wifiSection(st, base)
    local w = st.wifi
    if not w then return "" end
    local parts = { '<section id="wifi" class="tab"><h2>Wi‑Fi</h2>',
        '<p class="what">The Wi‑Fi networks this Kindle joins by itself. Add one here instead of typing its password on the Kindle\'s keyboard.</p>' }
    if w.shared == "on" then
        parts[#parts + 1] = status(true, "Shared with every Kindle on your hub")
    elseif w.shared == "waiting" then
        parts[#parts + 1] = status(false, "Shared through your hub once this Kindle has its keys: a manager opens the padlock on the hub\'s page")
    elseif w.shared == "off" then
        parts[#parts + 1] = status(false, "Not shared through your hub (Settings → Device hub → Share Wi‑Fi networks on the Kindle)")
    end
    if w.error then parts[#parts + 1] = '<p class="err">' .. esc(w.error) .. "</p>" end
    if w.unreadable then
        parts[#parts + 1] = '<p class="note">The Kindle\'s saved networks couldn\'t be read just now. Close this page and open it again.</p>'
    elseif #w.networks > 0 then
        local rows = { "<label>Saved on this Kindle</label>" }
        for _i, n in ipairs(w.networks) do
            local tags = {}
            if n.current then tags[#tags + 1] = "connected now" end
            if w.shared == "on" and not n.shareable then tags[#tags + 1] = "its password can\'t be read here, so it isn\'t shared" end
            rows[#rows + 1] = '<div class="row" style="display:flex;align-items:center;justify-content:space-between;gap:10px;padding-bottom:10px"><span><b>'
                .. esc(n.name) .. "</b>" .. (#tags > 0 and ('<br><span class="note" style="margin:0">' .. table.concat(tags, " · ") .. "</span>") or "") .. "</span>"
                .. (n.current and "" or ('<button class="danger small" type="submit" name="name" value="' .. esc(n.name) .. '"'
                    .. confirmJs("Forget this network on the Kindle?") .. ">Forget</button>"))
                .. "</div>"
        end
        parts[#parts + 1] = form(base .. "/wifi/forget", table.concat(rows), "Forgetting…")
    end
    local near = {}
    for _i, n in ipairs(w.near or {}) do
        if not n.saved then near[#near + 1] = '<option value="' .. esc(n.name) .. '"></option>' end
    end
    parts[#parts + 1] = form(base .. "/wifi/add",
        '<p style="font-size:16px;margin:4px 0 12px"><b>Add a network</b></p>'
        .. input("w_name", "name", "Network name", "", 'required maxlength="32" list="w_near" placeholder="' .. (#near > 0 and "Pick one in range, or type it" or "Type its name") .. '" ' .. NAME_ATTRS)
        .. '<datalist id="w_near">' .. table.concat(near) .. "</datalist>"
        .. '<label for="w_pass">Password</label><input id="w_pass" name="password" type="password" maxlength="64" autocomplete="new-password" ' .. NAME_ATTRS .. ">"
        .. '<button type="submit">Save on this Kindle</button>'
        .. '<button class="alt" type="submit" formaction="' .. esc(base .. "/wifi/scan") .. '" formnovalidate>Look for networks again</button>'
        .. '<p class="note">Leave the password empty for an open network. A hidden network: type its name exactly as the router has it.</p>',
        "Saving…")
    parts[#parts + 1] = '<details><summary>About Wi‑Fi here</summary><p class="note">The Kindle keeps its networks itself: this page asks it to save or forget one, and never shows a saved password. '
        .. "With a device hub, every Kindle on the hub shares the networks saved on it: one saved on any of them is saved on the others at their next check-in, and a changed password reaches them too. "
        .. "The list is sealed with the household key, which the hub itself can\'t open. Forgetting a network here takes it off the hub\'s list; the other Kindles keep theirs. "
        .. "This page needs the Kindle on Wi‑Fi already, so a Kindle\'s very first network is still typed on the Kindle.</p></details>"
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

local function recipesSection(st, base)
    local r = st.recipes
    if not r then return "" end
    local parts = { '<section id="recipes" class="tab"><h2>Recipes (Mealie)</h2>',
        '<p class="what">The Recipes tab shows the recipes of your <a href="https://mealie.io">Mealie</a>, to search and read on the Kindle. Turn the tab on in Settings → Accounts and services → Recipes.</p>' }
    if r.connected then
        parts[#parts + 1] = status(true, "Connected as <b>" .. esc(r.name or "?") .. "</b> · " .. esc(r.host)
            .. (r.sso and " · single sign-on" or ""))
        parts[#parts + 1] = form(base .. "/recipes/disconnect",
            '<button class="danger" type="submit"' .. confirmJs(r.sso
                and "Disconnect from Mealie? The address and token are removed from the Kindle, and Mealie is asked to delete the token GZreader made."
                or "Disconnect from Mealie? The address and token are removed from the Kindle (delete the token in Mealie too).")
            .. ">Disconnect</button>", "Disconnecting…")
        parts[#parts + 1] = "<details><summary>Change the address or sign in again</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "Not connected")
    end
    if r.error then parts[#parts + 1] = '<p class="err">' .. esc(r.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/recipes",
        input("r_server", "server", "Mealie address", (r.form or {}).server, 'required placeholder="mealie.example.com" ' .. URL_ATTRS)
        .. '<label for="r_token">API token</label><input id="r_token" name="token" type="password" ' .. NAME_ATTRS .. ">"
        .. '<button type="submit" name="action" value="token">Connect</button>'
        .. '<div class="or">or</div>'
        .. '<button class="alt" type="submit" name="action" value="sso">Sign in with single sign-on</button>'
        .. '<details><summary>Where do I get a token?</summary><p class="note">In Mealie: your profile (top right) → API tokens → name it and Generate. Copy it here: Mealie shows it only once. The Kindle keeps the token, never your password, and never writes it to its log.</p></details>'
        .. '<details><summary>Single sign-on</summary><p class="note">For a Mealie that signs you in through an identity provider (OIDC: Authentik, Authelia, Keycloak, Pocket ID…). Leave the token empty and press the button: you sign in at your provider in this browser, and the Kindle then asks Mealie for an API token of its own, listed as <b>GZreader</b> in your Mealie profile. It needs a Mealie new enough to sign apps in, and this address allowed as a redirect for Mealie at your provider:<br><code>'
        .. esc(r.redirect_uri or "") .. "</code>"
        .. (r.sso_relay and " (the same for every Kindle; the browser just needs to be on the Kindle's Wi‑Fi to finish)" or "")
        .. "</p></details>",
        "Connecting…")
    if r.connected then parts[#parts + 1] = "</div></details>" end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

-- The daily paper (gzreader_daily.lua): on/off, on the shelf, which feeds.
local function paperSection(st, base)
    local p = st.paper
    if not p then return "" end
    local function tick(name, on, label)
        return '<label class="check"><input type="checkbox" name="' .. esc(name) .. '" value="1"' .. (on and " checked" or "") .. "> " .. label .. "</label>"
    end
    local parts = { '<section id="paper" class="tab"><h2>Daily paper</h2>',
        '<p class="what">A newspaper on Home\'s bookshelf, put together once a day from the news feeds you tick (a feed is a site\'s list of its newest stories: RSS or Atom). The Kindle fetches them itself over Wi‑Fi, from 5 in the morning, and keeps the paper to read with Wi‑Fi off.</p>' }
    parts[#parts + 1] = status(p.enabled, p.enabled and (p.stories and ("On · the last paper has " .. esc(p.stories) .. " stories") or "On · no paper fetched yet") or "Off")
    if p.error then parts[#parts + 1] = '<p class="err">' .. esc(p.error) .. "</p>" end
    local rows = { tick("enabled", p.enabled, "<b>Daily paper</b>"), tick("shelf", p.shelf, "Show it on Home's bookshelf"),
        tick("full", p.full, "Whole stories (each short story's own page is fetched too)"),
        tick("pictures", p.pictures, "With pictures (in opened stories, and a few on the pages)"),
        tick("calendar", p.calendar, "Today's calendar events on the front page") }
    if p.ai_ready or p.ai then
        rows[#rows + 1] = tick("ai", p.ai, "AI edition: a summary of each story, and pages of articles with their pictures")
            .. '<p class="note" style="margin:-4px 0 10px">Each story\'s headline and text are sent to the AI service of the <a href="#ai">AI tab</a> when the paper is fetched; nothing about you is.'
            .. (p.ai_ready and "" or " <b>The AI tab has no key yet.</b>") .. "</p>"
    else
        rows[#rows + 1] = '<p class="note" style="margin:0 0 10px">An AI edition (a summary of each story, pages of articles with their pictures) can be switched on here once the <a href="#ai">AI tab</a> has a key.</p>'
    end
    local wx = p.weather or {}
    rows[#rows + 1] = tick("weather", wx.on, "Weather on the front page")
    if wx.source == "ha" then
        rows[#rows + 1] = '<p class="note" style="margin:-4px 0 10px">The weather comes from your Home Assistant.</p>'
    else
        rows[#rows + 1] = input("p_town", "town", "Town for the weather" .. (wx.place and (" (now: " .. esc(wx.place) .. "; leave empty to keep it)") or ""), "",
                'placeholder="Springfield, Illinois" ' .. NAME_ATTRS)
            .. '<label for="p_unit">Degrees</label><select id="p_unit" name="unit" class="sel"><option value=""' .. (not wx.unit and " selected" or "")
            .. '>As the town\'s country uses</option><option value="C"' .. (wx.unit == "C" and " selected" or "") .. '>Celsius</option><option value="F"' .. (wx.unit == "F" and " selected" or "") .. ">Fahrenheit</option></select>"
            .. '<p class="note" style="margin:-4px 0 10px">From Open-Meteo (open-meteo.com), which is sent the town\'s name once and then its rounded coordinates.</p>'
    end
    local topic
    for _i, f in ipairs(p.defaults or {}) do
        if f.topic ~= topic then
            topic = f.topic
            rows[#rows + 1] = '<p style="font-size:14px;margin:12px 0 4px"><b>' .. esc(topic) .. "</b></p>"
        end
        rows[#rows + 1] = tick("d_" .. f.id, f.on, esc(f.name) .. ' <span style="font-size:13px;color:var(--muted)">' .. esc(f.site) .. "</span>")
    end
    if #(p.own or {}) > 0 then
        rows[#rows + 1] = '<p style="font-size:14px;margin:12px 0 4px"><b>Your feeds</b></p>'
        for _i, f in ipairs(p.own) do
            rows[#rows + 1] = tick("f_" .. f.n, f.on, esc(f.name or f.site) .. ' <span style="font-size:13px;color:var(--muted)">' .. esc(f.site)
                .. (f.topic and (" · " .. esc(f.topic)) or "") .. "</span>")
        end
    end
    rows[#rows + 1] = '<input type="hidden" name="count" value="' .. #(p.own or {}) .. '">'
    rows[#rows + 1] = '<button type="submit" style="margin-top:12px">Save</button>'
    parts[#parts + 1] = form(base .. "/paper", table.concat(rows), "Saving…")
    parts[#parts + 1] = '<details class="box"' .. (#(p.own or {}) == 0 and " open" or "") .. "><summary>Add feeds</summary>"
        .. form(base .. "/paper/add",
            '<label for="p_feeds">One feed per line: its address, or <code>Name | address</code>, or <code>Section | Name | address</code></label>'
            .. '<textarea id="p_feeds" name="feeds" rows="4" autocapitalize="off" autocorrect="off" spellcheck="false" required placeholder="https://blog.example.com/feed&#10;Knitting weekly | https://knitting.example.com/rss"></textarea>'
            .. '<button type="submit">Add</button>'
            .. '<p class="note">Most news sites and blogs have a feed; look for “RSS” at the foot of the site, or try its address with <code>/feed</code> or <code>/rss</code> after it. Up to ' .. esc(p.max or "") .. " feeds of your own. Addresses are kept on the Kindle and never written to its log.</p>",
            "Adding…")
        .. "</details>"
    if #(p.own or {}) > 0 then
        local list = { '<details class="box"><summary>Remove a feed</summary>' }
        for _i, f in ipairs(p.own) do
            list[#list + 1] = form(base .. "/paper/remove",
                '<input type="hidden" name="n" value="' .. f.n .. '"><input type="hidden" name="count" value="' .. #p.own .. '">'
                .. '<button class="danger" type="submit"' .. confirmJs("Remove this feed from the paper?") .. ">Remove " .. esc(f.name or f.site)
                .. (f.name and (" (" .. esc(f.site) .. ")") or "") .. "</button>", "Removing…")
        end
        list[#list + 1] = "</details>"
        parts[#parts + 1] = table.concat(list)
    end
    parts[#parts + 1] = '<p class="note">Fetching a feed tells its site this Kindle\'s internet address, as opening the site in a browser would; nothing else is sent.</p></section>'
    return table.concat(parts)
end

local function calendarSection(st, base)
    local c = st.caldav or {}
    local links = st.links or {}
    local parts = { '<section id="calendar" class="tab"><h2>Calendar</h2>',
        '<p class="what">The Calendar tab shows calendars from a CalDAV account (Nextcloud, iCloud, Fastmail, Google, Radicale…) and from calendar links (webcal:// or https://….ics, such as Proton Calendar\'s share links). Read-only.</p>' }
    if links.error then parts[#parts + 1] = '<p class="err">' .. esc(links.error) .. "</p>" end
    if links.results then parts[#parts + 1] = '<div class="results">' .. links.results .. "</div>" end
    -- the calendars there are now
    local cals = {}
    for _i, cal in ipairs(c.calendars or {}) do
        cals[#cals + 1] = '<div class="row">' .. form(base .. "/calendar/show",
            '<input type="hidden" name="href" value="' .. esc(cal.href) .. '">'
            .. "<h3>" .. esc(cal.name) .. " <small>CalDAV</small></h3>"
            .. '<label class="check"><input type="checkbox" name="shown" value="1"' .. (cal.shown and " checked" or "") .. '> Show its events</label>'
            .. '<button class="alt small" type="submit">Save</button>', "Saving…") .. "</div>"
    end
    for _i, f in ipairs(links.list or {}) do
        cals[#cals + 1] = '<div class="row">' .. form(base .. "/link",
            '<input type="hidden" name="id" value="' .. esc(f.id) .. '">'
            .. "<h3>" .. esc(f.name) .. " <small>link · " .. esc(f.host) .. "</small></h3>"
            .. input("name_" .. f.id, "name", "Name", f.custom_name or "", 'placeholder="' .. esc(f.own_name or f.name) .. '" ' .. NAME_ATTRS)
            .. input("url_" .. f.id, "url", "Replace the link (leave empty to keep it)", "", 'placeholder="webcal://…" ' .. URL_ATTRS)
            .. '<label class="check"><input type="checkbox" name="shown" value="1"' .. (f.shown and " checked" or "") .. '> Show its events</label>'
            .. '<div class="two"><button class="alt small" type="submit" name="action" value="save">Save</button>'
            .. '<button class="danger small" type="submit" name="action" value="remove"' .. confirmJs("Remove this calendar link from the Kindle?") .. ">Remove</button></div>",
            "Saving…") .. "</div>"
    end
    if #cals > 0 then
        parts[#parts + 1] = "<h3 style=\"font-size:15px;margin:4px 0 10px\">Your calendars</h3>" .. table.concat(cals)
    end
    -- holidays (gzreader_holidays.lua): worked out on the Kindle
    local h = st.holidays
    if h then
        local opts = {}
        for _i, k in ipairs(h.countries or {}) do
            opts[#opts + 1] = '<option value="' .. esc(k.id) .. '"' .. (k.id == h.country and " selected" or "") .. ">" .. esc(k.name) .. "</option>"
        end
        parts[#parts + 1] = '<details class="box"' .. (h.enabled and " open" or "") .. '><summary>Holidays</summary><div style="margin-top:10px">'
            .. form(base .. "/calendar/holidays",
                '<label class="check"><input type="checkbox" name="shown" value="1"' .. (h.enabled and " checked" or "") .. "> Show holidays</label>"
                .. '<label for="h_country">Country</label><select id="h_country" name="country" class="sel">' .. table.concat(opts) .. "</select>"
                .. '<button class="alt small" type="submit">Save</button>'
                .. '<p class="note">A calendar of their own, worked out on the Kindle: no link, account or Wi-Fi needed.</p>', "Saving…")
            .. "</div></details>"
    end
    -- calendar links: a name and a link for each (more with "Add another link")
    local rows = {}
    for i = 1, 3 do
        rows[#rows + 1] = '<div class="pair">'
            .. input("ln_" .. i, "name_" .. i, "Name (optional)", "", 'placeholder="' .. (i == 1 and "Family" or i == 2 and "Work" or "School") .. '" ' .. NAME_ATTRS)
            .. input("lu_" .. i, "url_" .. i, "Calendar link", "", 'placeholder="webcal://calendar.example.com/…" ' .. URL_ATTRS .. (i == 1 and " required" or ""))
            .. "</div>"
    end
    parts[#parts + 1] = '<details class="box"' .. ((#cals == 0 or links.error) and " open" or "") .. '><summary>Add calendar links</summary><div style="margin-top:10px">'
    parts[#parts + 1] = form(base .. "/links",
        '<div id="pairs">' .. table.concat(rows) .. "</div>"
        .. '<p class="js-only"><button class="alt small" type="button" id="more_links">Add another link</button></p>'
        .. '<button type="submit">Add links</button>'
        .. '<p class="note">A name and a link for each calendar (webcal:// or https://….ics); empty rows are skipped. Links are secret: the Kindle keeps them to sync and never writes them to its log.</p>'
        .. '<details><summary>Proton Calendar</summary><p class="note">Proton Calendar on the web: Settings → Calendars → a calendar → Share → Share with anyone → Create link (Full view shows event details). Do this for each calendar.</p></details>'
        .. '<details><summary>Google, Outlook, iCloud</summary><p class="note">Google: Settings → your calendar → Secret address in iCal format. Outlook: Settings → Calendar → Shared calendars → Publish → ICS. iCloud: share a calendar as a Public Calendar.</p></details>',
        "Checking…")
    -- (another name + link row, up to 20; without JavaScript there are three)
    parts[#parts + 1] = '<script>(function(){var b=document.getElementById("more_links"),p=document.getElementById("pairs");if(!b||!p)return;'
        .. 'b.onclick=function(){var n=p.children.length+1;if(n>20)return;var r=p.children[0].cloneNode(true);'
        .. 'r.querySelectorAll("label,input").forEach(function(e){var i=e.getAttribute("id"),f=e.getAttribute("for"),m=e.getAttribute("name");'
        .. 'if(i)e.id=i.replace(/_\\d+$/,"_"+n);if(f)e.setAttribute("for",f.replace(/_\\d+$/,"_"+n));if(m)e.name=m.replace(/_\\d+$/,"_"+n);'
        .. 'if(e.tagName=="INPUT"){e.value="";e.required=false;e.placeholder=/^name/.test(e.name)?"":e.placeholder}});p.appendChild(r);r.querySelector("input").focus()}})()</script>'
    parts[#parts + 1] = "</div></details>"
    -- CalDAV account
    parts[#parts + 1] = '<details class="box"' .. ((not c.connected and #cals == 0 or c.error) and " open" or "") .. '><summary>CalDAV account</summary><div style="margin-top:10px">'
    if c.connected then
        parts[#parts + 1] = status(true, "<b>" .. esc(c.username) .. "</b> · " .. esc(c.host) .. " · " .. esc(#(c.calendars or {})) .. " calendars")
        parts[#parts + 1] = form(base .. "/caldav/disconnect",
            '<button class="danger" type="submit"' .. confirmJs("Disconnect the CalDAV account? Its password and events are removed from the Kindle; calendar links stay.")
            .. ">Disconnect the account</button>", "Disconnecting…")
        parts[#parts + 1] = "<details><summary>Connect again or another account</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "No account")
    end
    if c.error then parts[#parts + 1] = '<p class="err">' .. esc(c.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/caldav",
        input("c_server", "server", "CalDAV address", (c.form or {}).server, 'required placeholder="https://cloud.example.com/remote.php/dav" ' .. URL_ATTRS)
        .. input("c_username", "username", "User name", (c.form or {}).username, 'required ' .. NAME_ATTRS)
        .. '<label for="c_password">Password (an app password where your server has them)</label><input id="c_password" name="password" type="password" required>'
        .. '<button type="submit">Connect</button>'
        .. '<details><summary>Which address?</summary><p class="note">Nextcloud: https://your.server/remote.php/dav · iCloud: https://caldav.icloud.com · Fastmail: https://caldav.fastmail.com · Google: https://apidata.googleusercontent.com/caldav/v2/ · Radicale or Baïkal: the server address.</p></details>',
        "Connecting…")
    if c.connected then parts[#parts + 1] = "</div></details>" end
    parts[#parts + 1] = "</div></details></section>"
    return table.concat(parts)
end


local function musicSection(st, base)
    local m = st.plex
    if not m then return "" end
    local parts = { '<section id="music" class="tab"><h2>Music (Plex)</h2>',
        '<p class="what">Albums and playlists from your Plex Media Server, to play while you read (the Music tab; turn it on in Settings → Accounts and services → Music → Music tab).</p>' }
    if m.error then parts[#parts + 1] = '<p class="err">' .. esc(m.error) .. "</p>" end
    if m.connected then
        parts[#parts + 1] = status(true, "Signed in as <b>" .. esc(m.username) .. "</b> · " .. esc(m.server))
        if #(m.servers or {}) > 1 then
            local opts = {}
            for _i, sv in ipairs(m.servers) do
                opts[#opts + 1] = '<option value="' .. esc(sv.id) .. '"' .. (sv.current and " selected" or "") .. ">" .. esc(sv.name) .. "</option>"
            end
            parts[#parts + 1] = form(base .. "/plex/server", '<label for="p_server">Plex server</label><select id="p_server" name="id" style="width:100%;font:inherit;padding:10px;border:1px solid var(--line);border-radius:10px;background:transparent;color:inherit;margin:0 0 12px">'
                .. table.concat(opts) .. '</select><button class="alt small" type="submit">Use this server</button>', "Connecting…")
        end
        parts[#parts + 1] = form(base .. "/plex/disconnect",
            '<button class="danger" type="submit" style="margin-top:12px"' .. confirmJs("Sign out of Plex on the Kindle? Downloaded music stays.") .. ">Sign out</button>", "Signing out…")
    else
        parts[#parts + 1] = status(false, "Not signed in")
        parts[#parts + 1] = form(base .. "/plex/oauth", '<button type="submit">Sign in with Plex</button>', "Opening Plex…")
        parts[#parts + 1] = '<p class="note">Plex\'s own sign-in page opens, then brings you back here. Or on the Kindle: Music tab → Sign in with a code (plex.tv/link).</p>'
    end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

local SLEEP_LABELS = {
    auto = "The book's cover while reading, a picture from the screensavers folder elsewhere",
    always = "A picture from the screensavers folder, always",
    immich_auto = "The book's cover while reading, a picture from Immich elsewhere",
    immich = "A picture from Immich, always",
}

local function radio(name, value, label, checked)
    return '<label class="check"><input type="radio" name="' .. name .. '" value="' .. esc(value) .. '"' .. (checked and " checked" or "") .. "> " .. esc(label) .. "</label>"
end

local function immichSection(st, base)
    local m = st.immich or {}
    local parts = { '<section id="immich" class="tab"><h2>Immich</h2>',
        '<p class="what">Pictures from one of your <a href="https://immich.app">Immich</a> albums for the sleep screen and the Home wallpaper. The Kindle keeps a few of them (made to fit its screen) and gets new ones now and then on Wi‑Fi.</p>' }
    if m.error then parts[#parts + 1] = '<p class="err">' .. esc(m.error) .. "</p>" end
    if m.connected then
        parts[#parts + 1] = status(true, "Connected to <b>" .. esc(m.host) .. "</b>" .. (m.user and (" as <b>" .. esc(m.user) .. "</b>") or ""))
        -- the album and what it's for
        local opts = { m.album and "" or '<option value="" selected>Choose an album…</option>' }
        local cur = (m.album or {}).id
        local listed = false
        for _i, a in ipairs(m.albums or {}) do
            listed = listed or a.id == cur
            opts[#opts + 1] = '<option value="' .. esc(a.id) .. '"' .. (a.id == cur and " selected" or "") .. ">" .. esc(a.name) .. " (" .. esc(a.count) .. ")</option>"
        end
        if cur and not listed then opts[#opts + 1] = '<option value="' .. esc(cur) .. '" selected>' .. esc(m.album.name) .. "</option>" end
        local counts = {}
        for _i, n in ipairs(m.counts or { 10, 20, 50 }) do
            counts[#counts + 1] = '<option value="' .. n .. '"' .. (n == m.count and " selected" or "") .. ">" .. n .. " pictures</option>"
        end
        local sl = m.sleep
        local immich_sleep = sl == "immich_auto" or sl == "immich"
        parts[#parts + 1] = form(base .. "/immich/use",
            '<label for="i_album">Album</label><select id="i_album" name="album" class="sel">' .. table.concat(opts) .. "</select>"
            .. '<p style="font-size:14px;font-weight:600;margin:4px 0 8px">Sleep screen</p>'
            .. radio("sleep", "immich_auto", SLEEP_LABELS.immich_auto, sl == "immich_auto")
            .. radio("sleep", "immich", SLEEP_LABELS.immich, sl == "immich")
            .. radio("sleep", "none", "Not used for the sleep screen", not immich_sleep)
            .. '<label class="check"><input type="checkbox" name="wallpaper" value="1"' .. (m.wallpaper and " checked" or "") .. "> Home wallpaper: a picture from the album (another one each time new pictures come)</label>"
            .. '<label for="i_count">Pictures kept on the Kindle</label><select id="i_count" name="count" class="sel">' .. table.concat(counts) .. "</select>"
            .. '<button type="submit">Save</button>', "Saving…")
        local where = m.pictures .. (m.pictures == 1 and " picture" or " pictures") .. " on the Kindle"
            .. (m.at and (" · last brought " .. os.date("%Y-%m-%d %H:%M", m.at)) or "")
        parts[#parts + 1] = '<p class="note">' .. esc(where) .. (m.refresh_error and (' · <span class="err">the last try failed (' .. esc(m.refresh_error) .. ")</span>") or "") .. "</p>"
        parts[#parts + 1] = '<div class="two" style="margin-top:12px">' .. form(base .. "/immich/refresh", '<button class="alt small" type="submit">Get new pictures now</button>', "Asking…")
            .. form(base .. "/immich/albums", '<button class="alt small" type="submit">Update the album list</button>', "Asking…") .. "</div>"
        parts[#parts + 1] = form(base .. "/immich/disconnect",
            '<button class="danger" type="submit" style="margin-top:12px"' .. confirmJs("Disconnect Immich? Its pictures are removed from the Kindle; the sleep screen goes back to the screensavers folder.")
            .. ">Disconnect</button>", "Disconnecting…")
        parts[#parts + 1] = "<details><summary>Change the address or API key</summary><div style=\"margin-top:12px\">"
    else
        parts[#parts + 1] = status(false, "Not connected")
    end
    parts[#parts + 1] = form(base .. "/immich",
        input("i_server", "server", "Immich address (or an album's address from your browser)", (m.form or {}).server, 'required placeholder="https://photos.example.com" ' .. URL_ATTRS)
        .. '<label for="i_key">API key</label><input id="i_key" name="key" type="password" required ' .. NAME_ATTRS .. ">"
        .. '<button type="submit">Connect</button>'
        .. '<div class="or">or</div><button class="alt" type="submit" name="action" value="sso" formnovalidate>Sign in with single sign-on (SSO)</button>'
        .. '<p class="note">Single sign-on needs Immich\'s OAuth turned on, and <code>' .. esc(m.redirect_uri or "") .. "</code> as a redirect URI on Immich's client at your identity provider"
        .. (m.sso_relay and " (the same for every Kindle)" or "") .. '. The Kindle then makes an API key for itself in Immich, named “GZreader (this Kindle)”, and keeps only that.</p>'
        .. '<details><summary>Where do I get an API key?</summary><p class="note">In Immich: your picture (top right) → Account Settings → API Keys → New API Key. Give it at least album.read, asset.read and asset.view. Add user.read only to show your name. The Kindle keeps the key, never your password, and never writes it to its log.</p></details>',
        "Connecting…")
    if m.connected then parts[#parts + 1] = "</div></details>" end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

local function sleepSection(st, base)
    local sl = st.sleep or {}
    local sc = sl.screen or { w = 600, h = 800 }
    local parts = { '<section id="sleep" class="tab"><h2>Sleep screen</h2>',
        '<p class="what">Your own pictures for the sleep screen: made in this browser to fit the Kindle\'s screen (',
        esc(sc.w), " × ", esc(sc.h), sl.colour and ', in colour' or ', in grey', ') and put in its <code>screensavers</code> folder. Nothing is sent anywhere else.</p>' }
    if sl.error then parts[#parts + 1] = '<p class="err">' .. esc(sl.error) .. "</p>" end
    -- which sleep screen
    local mode = sl.mode == "random_image" and "always" or sl.mode
    local radios = { radio("mode", "auto", SLEEP_LABELS.auto, mode == "auto"), radio("mode", "always", SLEEP_LABELS.always, mode == "always") }
    if sl.immich or mode == "immich_auto" or mode == "immich" then
        radios[#radios + 1] = radio("mode", "immich_auto", SLEEP_LABELS.immich_auto, mode == "immich_auto")
        radios[#radios + 1] = radio("mode", "immich", SLEEP_LABELS.immich, mode == "immich")
    end
    if not SLEEP_LABELS[mode or ""] then
        radios[#radios + 1] = '<p class="note" style="margin:0 0 12px">Now: another sleep screen, chosen on the Kindle (Settings → Sleep and wallpaper → Wallpaper).</p>'
    end
    parts[#parts + 1] = form(base .. "/sleep/mode", table.concat(radios) .. '<button class="alt small" type="submit">Use this sleep screen</button>', "Saving…")
    -- adding pictures (made here: the Kindle's size, grey (in colour for a colour screen), PNG)
    local received = {}
    for _i, name in ipairs(sl.received or {}) do received[#received + 1] = '<p class="ok">✓ ' .. esc(name) .. "</p>" end
    parts[#parts + 1] = table.concat({
        '<h3 style="font-size:15px;margin:18px 0 8px">Add pictures</h3>',
        '<div class="drop"><label for="ss_files" style="margin:0">Photos and pictures (JPEG, PNG, and whatever else this browser can open)</label>',
        '<input id="ss_files" type="file" multiple accept="image/*"></div>',
        '<label for="ss_fit">How they fit the screen</label><select id="ss_fit" class="sel"><option value="cover">Fill the screen (edges cropped)</option><option value="contain">Whole picture (white edges)</option></select>',
        '<button id="ss_send" type="button">Send to Kindle</button>',
        '<div id="ss_up">', table.concat(received), '</div>',
        '<script>(function(){var BASE=', string.format("%q", base), ',W=', tonumber(sc.w) or 600, ',H=', tonumber(sc.h) or 800, ',C=', sl.colour and "true" or "false", ';',
        'var f=document.getElementById("ss_files"),b=document.getElementById("ss_send"),out=document.getElementById("ss_up");',
        'function say(t,c){var p=document.createElement("p");p.textContent=t;if(c)p.className=c;out.appendChild(p);return p}',
        'function make(file,fit){return createImageBitmap(file).then(function(img){var c=document.createElement("canvas");c.width=W;c.height=H;var g=c.getContext("2d");g.fillStyle="#fff";g.fillRect(0,0,W,H);',
        'var k=fit=="contain"?Math.min(W/img.width,H/img.height):Math.max(W/img.width,H/img.height),w=img.width*k,h=img.height*k;g.imageSmoothingQuality="high";g.drawImage(img,(W-w)/2,(H-h)/2,w,h);if(img.close)img.close();',
        'if(!C){var d=g.getImageData(0,0,W,H),px=d.data;for(var i=0;i<px.length;i+=4){var y=Math.round(.299*px[i]+.587*px[i+1]+.114*px[i+2]);px[i]=px[i+1]=px[i+2]=y;px[i+3]=255}g.putImageData(d,0,0)}',
        'return new Promise(function(ok,bad){c.toBlob(function(x){x?ok(x):bad(new Error("couldn\'t make the picture"))},"image/png")})})}',
        'b.onclick=function(){var list=[].slice.call(f.files);if(!list.length){say("Choose one or more pictures first.","err");return}var fit=document.getElementById("ss_fit").value,sent=0;',
        'b.disabled=true;b.textContent="Sending…";next();',
        'function next(){var file=list.shift();if(!file){b.disabled=false;b.textContent="Send to Kindle";f.value="";if(sent)say("Reload the page to see them in the list below.","note");return}',
        'var row=say(file.name+" …"),name=(file.name.replace(/\\.[^.]*$/,"")||"picture")+".png";',
        'make(file,fit).then(function(png){var x=new XMLHttpRequest();x.open("POST",BASE+"/sleep/upload?name="+encodeURIComponent(name));',
        'x.onload=function(){var ok=x.status==200;if(ok)sent++;row.textContent=(ok?"✓ ":"✗ ")+x.responseText;row.className=ok?"ok":"err";next()};',
        'x.onerror=function(){row.textContent="✗ "+file.name+": the connection to the Kindle was lost";row.className="err";next()};x.send(png)},',
        'function(){row.textContent="✗ "+file.name+": this browser can\'t open that picture (an iPhone photo: choose it from Photos, which sends a JPEG)";row.className="err";next()})}}})();</script>',
    })
    -- the pictures there
    local rows = {}
    for _i, name in ipairs(sl.names or {}) do
        rows[#rows + 1] = '<div class="row">' .. form(base .. "/sleep/remove",
            '<input type="hidden" name="name" value="' .. esc(name) .. '">'
            .. "<h3>" .. esc(name) .. ' <button class="danger small" type="submit"' .. confirmJs("Take this picture off the Kindle?") .. ">Take off</button></h3>", "Taking off…") .. "</div>"
    end
    parts[#parts + 1] = '<h3 style="font-size:15px;margin:18px 0 8px">On the Kindle</h3>'
    parts[#parts + 1] = #rows > 0 and table.concat(rows) or '<p class="note" style="margin-top:0">No pictures yet: add some, or the Kindle shows its own.</p>'
    parts[#parts + 1] = PairPage.wallpaperPart and PairPage.wallpaperPart(st, base) or ""
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

-- Paper and stickers: your own backgrounds (made here to fit a page) and stickers, and the packs of each.
local function drawingSection(st, base)
    local d = st.drawing
    if not d then return "" end
    local parts = { '<section id="drawing" class="tab"><h2>Paper and stickers</h2>',
        '<p class="what">For drawings and handwritten notes: your own backgrounds and stickers, and the packs that don\'t come with GZreader. Nothing is sent anywhere but to the Kindle.</p>' }
    if d.error then parts[#parts + 1] = '<p class="err">' .. esc(d.error) .. "</p>" end
    local function h3(text) return '<h3 style="font-size:15px;margin:18px 0 8px">' .. text .. "</h3>" end
    local function hiddenField(name, value) return '<input type="hidden" name="' .. name .. '" value="' .. esc(value) .. '">' end
    -- your own backgrounds
    parts[#parts + 1] = table.concat({
        h3("Your own backgrounds"),
        '<p class="note" style="margin-top:0">A photo or picture as the paper of a page: made in this browser to fit (', esc(d.page.w), " × ", esc(d.page.h),
        ", up to ", esc(d.max_paper_kb), ' kB). It appears in the Paper window\'s <b>Yours</b> tab.</p>',
        '<div class="drop"><label for="dp_files" style="margin:0">Photos and pictures</label><input id="dp_files" type="file" multiple accept="image/*"></div>',
        '<label for="dp_fit">How they fit the page</label><select id="dp_fit" class="sel"><option value="cover">Fill the page (edges cropped)</option><option value="contain">Whole picture (white edges)</option></select>',
        '<label class="check"><input type="checkbox" id="dp_pale" checked> Pale, to write over</label>',
        d.colour and '<label class="check"><input type="checkbox" id="dp_colour"> In colour</label>' or "",
        '<button id="dp_send" type="button">Send to Kindle</button><div id="dp_up"></div>',
        '<script>(function(){var BASE=', string.format("%q", base), ',W=', tonumber(d.page.w) or 1113, ',H=', tonumber(d.page.h) or 1440, ',MAX=', (tonumber(d.max_paper_kb) or 600) * 1024, ';',
        'var f=document.getElementById("dp_files"),b=document.getElementById("dp_send"),out=document.getElementById("dp_up");',
        'function say(t,c){var p=document.createElement("p");p.textContent=t;if(c)p.className=c;out.appendChild(p);return p}',
        'function blob(c){return new Promise(function(ok){c.toBlob(function(x){ok(x)},"image/png")})}',
        'function make(img,o,levels){var c=document.createElement("canvas");c.width=W;c.height=H;var g=c.getContext("2d");g.fillStyle="#fff";g.fillRect(0,0,W,H);',
        'var k=o.fit=="contain"?Math.min(W/img.width,H/img.height):Math.max(W/img.width,H/img.height),w=img.width*k,h=img.height*k;g.imageSmoothingQuality="high";g.drawImage(img,(W-w)/2,(H-h)/2,w,h);',
        'var d=g.getImageData(0,0,W,H),px=d.data,s=255/(levels-1);for(var i=0;i<px.length;i+=4){var r=px[i],gg=px[i+1],bl=px[i+2];',
        'if(!o.colour){r=gg=bl=.299*r+.587*gg+.114*bl}if(o.pale){r=255-(255-r)*.3;gg=255-(255-gg)*.3;bl=255-(255-bl)*.3}',
        'px[i]=Math.round(Math.round(r/s)*s);px[i+1]=Math.round(Math.round(gg/s)*s);px[i+2]=Math.round(Math.round(bl/s)*s);px[i+3]=255}g.putImageData(d,0,0);return blob(c)}',
        'function fitted(file,o){return createImageBitmap(file).then(function(img){var steps=o.colour?[16,8,6,4]:[16,8,4];',
        'function go(n){if(n>=steps.length){if(img.close)img.close();return null}return make(img,o,steps[n]).then(function(x){if(x&&x.size<=MAX){if(img.close)img.close();return x}return go(n+1)})}return go(0)})}',
        'b.onclick=function(){var list=[].slice.call(f.files);if(!list.length){say("Choose one or more pictures first.","err");return}',
        'var c=document.getElementById("dp_colour"),o={fit:document.getElementById("dp_fit").value,pale:document.getElementById("dp_pale").checked,colour:!!(c&&c.checked)},sent=0;',
        'b.disabled=true;b.textContent="Sending…";next();',
        'function next(){var file=list.shift();if(!file){b.disabled=false;b.textContent="Send to Kindle";f.value="";if(sent)say("Reload the page to see them in the list below.","note");return}',
        'var row=say(file.name+" …"),name=(file.name.replace(/\\.[^.]*$/,"")||"paper")+".png";',
        'fitted(file,o).then(function(png){if(!png){row.textContent="✗ "+file.name+": still too big after making it fit (try it pale, or not in colour)";row.className="err";next();return}',
        'var x=new XMLHttpRequest();x.open("POST",BASE+"/drawing/paper/upload?name="+encodeURIComponent(name));',
        'x.onload=function(){var ok=x.status==200;if(ok)sent++;row.textContent=(ok?"✓ ":"✗ ")+x.responseText;row.className=ok?"ok":"err";next()};',
        'x.onerror=function(){row.textContent="✗ "+file.name+": the connection to the Kindle was lost";row.className="err";next()};x.send(png)},',
        'function(){row.textContent="✗ "+file.name+": this browser can\'t open that picture";row.className="err";next()})}}})();</script>',
    })
    local rows = {}
    for _i, name in ipairs(d.papers or {}) do
        rows[#rows + 1] = '<div class="row">' .. form(base .. "/drawing/paper/remove", hiddenField("name", name)
            .. "<h3>" .. esc((name:gsub("%.[Pp][Nn][Gg]$", ""))) .. ' <button class="danger small" type="submit"' .. confirmJs("Take this paper off the Kindle?") .. ">Take off</button></h3>", "Taking off…") .. "</div>"
    end
    parts[#parts + 1] = #rows > 0 and table.concat(rows) or '<p class="note" style="margin-top:0">None of your own yet.</p>'
    -- your own stickers
    parts[#parts + 1] = table.concat({
        h3("Your own stickers"),
        '<p class="note" style="margin-top:0">SVG or PNG pictures (a PNG up to 1 MB, an SVG up to 512 kB; a clear background looks best). They appear in the Stickers window\'s <b>My stickers</b> tab.</p>',
        '<div class="drop"><label for="ds_files" style="margin:0">Sticker pictures</label><input id="ds_files" type="file" multiple accept=".svg,.png,image/svg+xml,image/png"></div>',
        '<button id="ds_send" type="button">Send to Kindle</button><div id="ds_up"></div>',
        '<script>(function(){var BASE=', string.format("%q", base), ';var f=document.getElementById("ds_files"),b=document.getElementById("ds_send"),out=document.getElementById("ds_up");',
        'function say(t,c){var p=document.createElement("p");p.textContent=t;if(c)p.className=c;out.appendChild(p);return p}',
        'b.onclick=function(){var list=[].slice.call(f.files);if(!list.length){say("Choose one or more pictures first.","err");return}var sent=0;b.disabled=true;b.textContent="Sending…";next();',
        'function next(){var file=list.shift();if(!file){b.disabled=false;b.textContent="Send to Kindle";f.value="";if(sent)say("Reload the page to see them in the list below.","note");return}',
        'var row=say(file.name+" …"),x=new XMLHttpRequest();x.open("POST",BASE+"/drawing/sticker/upload?name="+encodeURIComponent(file.name));',
        'x.onload=function(){var ok=x.status==200;if(ok)sent++;row.textContent=(ok?"✓ ":"✗ ")+x.responseText;row.className=ok?"ok":"err";next()};',
        'x.onerror=function(){row.textContent="✗ "+file.name+": the connection to the Kindle was lost";row.className="err";next()};x.send(file)}}})();</script>',
    })
    rows = {}
    for _i, it in ipairs(d.stickers or {}) do
        rows[#rows + 1] = '<div class="row">' .. form(base .. "/drawing/sticker/remove", hiddenField("id", it.id)
            .. "<h3>" .. esc(it.name ~= "" and it.name or "Sticker") .. ' <button class="danger small" type="submit"' .. confirmJs("Take this sticker off the Kindle?") .. ">Take off</button></h3>", "Taking off…") .. "</div>"
    end
    parts[#parts + 1] = #rows > 0 and table.concat(rows) or '<p class="note" style="margin-top:0">None of your own yet.</p>'
    -- the packs
    for _i, kind in ipairs({ { "papers", "Paper packs", "pages" }, { "stickers", "Sticker packs", "stickers" } }) do
        parts[#parts + 1] = PairPage.packRows(d, base, kind)
    end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

--- A kind of pack's rows on the page: `kind` = { "papers", "Paper packs", "pages" }.
function PairPage.packRows(d, base, kind)
    local parts, rows = {}, {}
    local function h3(text) return '<h3 style="font-size:15px;margin:18px 0 8px">' .. text .. "</h3>" end
    local function hiddenField(name, value) return '<input type="hidden" name="' .. name .. '" value="' .. esc(value) .. '">' end
    do
        local k = (d.packs or {})[kind[1]] or { rows = {} }
        parts[#parts + 1] = h3(kind[2])
        for _k, p in ipairs(k.rows) do
            local buttons = {}
            if p.state ~= "same" then
                buttons[#buttons + 1] = form(base .. "/drawing/packs/get", hiddenField("kind", kind[1]) .. hiddenField("slug", p.slug)
                    .. '<button class="alt small" type="submit">' .. (p.state == "changed" and "Update" or "Download") .. "</button>", "Downloading…")
            end
            if p.state ~= "none" then
                buttons[#buttons + 1] = form(base .. "/drawing/packs/remove", hiddenField("kind", kind[1]) .. hiddenField("slug", p.slug)
                    .. '<button class="danger small" type="submit"' .. confirmJs("Take this pack off the Kindle?") .. ">Take off</button>", "Taking off…")
            end
            rows[#rows + 1] = '<div class="row"><h3>' .. esc(p.name) .. ' <span class="note">' .. esc(p.count) .. " " .. kind[3]
                .. (p.state == "same" and " · on the Kindle" or p.state == "changed" and " · a newer one to download" or "") .. "</span></h3>" .. table.concat(buttons) .. "</div>"
        end
        parts[#parts + 1] = #rows > 0 and table.concat(rows) or ('<p class="note" style="margin-top:0">' .. (k.looked and "No packs to download yet." or "None on the Kindle yet.") .. "</p>")
        parts[#parts + 1] = form(base .. "/drawing/packs/find", hiddenField("kind", kind[1])
            .. '<button class="alt small" type="submit">' .. (k.looked and "Look again" or "Look for packs to download") .. "</button>", "Looking…")
    end
    return table.concat(parts)
end

-- The Home wallpaper, on the Sleep screen tab: your own pictures made here for this screen, None, the wallpaper packs.
local function wallpaperPart(st, base)
    local d, sl = st.drawing, st.sleep or {}
    local w = d and d.wallpaper
    if not w then return "" end
    local sc = sl.screen or { w = 600, h = 800 }
    local function hiddenField(name, value) return '<input type="hidden" name="' .. name .. '" value="' .. esc(value) .. '">' end
    local parts = { '<h2 style="margin-top:28px">Home wallpaper</h2>',
        '<p class="what">A picture behind Home and the tabs (on the Kindle: Settings → Sleep and wallpaper → Home background → Choose a wallpaper). Yours are made in this browser to fit the screen.</p>',
        '<div class="drop"><label for="wp_files" style="margin:0">Photos and pictures</label><input id="wp_files" type="file" multiple accept="image/*"></div>',
        '<label for="wp_fit">How they fit the screen</label><select id="wp_fit" class="sel"><option value="cover">Fill the screen (edges cropped)</option><option value="contain">Whole picture (white edges)</option></select>',
        '<label class="check"><input type="checkbox" id="wp_pale"> Pale, so Home stays easy to read</label>',
        '<label class="check"><input type="checkbox" id="wp_use" checked> Use it as the wallpaper now</label>',
        '<button id="wp_send" type="button">Send to Kindle</button><div id="wp_up"></div>',
        '<script>(function(){var BASE=', string.format("%q", base), ',W=', tonumber(sc.w) or 600, ',H=', tonumber(sc.h) or 800, ',C=', sl.colour and "true" or "false", ',MAX=', (tonumber(w.max_mb) or 2) * 1048576, ';',
        'var f=document.getElementById("wp_files"),b=document.getElementById("wp_send"),out=document.getElementById("wp_up");',
        'function say(t,c){var p=document.createElement("p");p.textContent=t;if(c)p.className=c;out.appendChild(p);return p}',
        'function make(file,o){return createImageBitmap(file).then(function(img){var c=document.createElement("canvas");c.width=W;c.height=H;var g=c.getContext("2d");g.fillStyle="#fff";g.fillRect(0,0,W,H);',
        'var k=o.fit=="contain"?Math.min(W/img.width,H/img.height):Math.max(W/img.width,H/img.height),w=img.width*k,h=img.height*k;g.imageSmoothingQuality="high";g.drawImage(img,(W-w)/2,(H-h)/2,w,h);if(img.close)img.close();',
        'if(!C||o.pale){var d=g.getImageData(0,0,W,H),px=d.data;for(var i=0;i<px.length;i+=4){var r=px[i],gg=px[i+1],bl=px[i+2];if(!C){r=gg=bl=.299*r+.587*gg+.114*bl}',
        'if(o.pale){r=255-(255-r)*.35;gg=255-(255-gg)*.35;bl=255-(255-bl)*.35}px[i]=r;px[i+1]=gg;px[i+2]=bl;px[i+3]=255}g.putImageData(d,0,0)}',
        'function go(q){return new Promise(function(ok){c.toBlob(function(x){ok(x)},"image/jpeg",q)}).then(function(x){return (x&&x.size>MAX&&q>.5)?go(q-.15):x})}return go(.85)})}',
        'b.onclick=function(){var list=[].slice.call(f.files);if(!list.length){say("Choose one or more pictures first.","err");return}',
        'var o={fit:document.getElementById("wp_fit").value,pale:document.getElementById("wp_pale").checked},use=document.getElementById("wp_use").checked,sent=0;',
        'b.disabled=true;b.textContent="Sending…";next();',
        'function next(){var file=list.shift();if(!file){b.disabled=false;b.textContent="Send to Kindle";f.value="";if(sent)say("Reload the page to see them in the list below.","note");return}',
        'var row=say(file.name+" …"),name=(file.name.replace(/\\.[^.]*$/,"")||"wallpaper")+".jpg";',
        'make(file,o).then(function(jpg){var x=new XMLHttpRequest();x.open("POST",BASE+"/drawing/wallpaper/upload?name="+encodeURIComponent(name)+(use&&!list.length?"&use=1":""));',
        'x.onload=function(){var ok=x.status==200;if(ok)sent++;row.textContent=(ok?"✓ ":"✗ ")+x.responseText;row.className=ok?"ok":"err";next()};',
        'x.onerror=function(){row.textContent="✗ "+file.name+": the connection to the Kindle was lost";row.className="err";next()};x.send(jpg)},',
        'function(){row.textContent="✗ "+file.name+": this browser can\'t open that picture";row.className="err";next()})}}})();</script>' }
    local rows = {}
    for _i, name in ipairs(w.names or {}) do
        local on = w.current == "file:" .. name
        rows[#rows + 1] = '<div class="row"><h3>' .. esc(name) .. (on and ' <span class="note">· the wallpaper now</span>' or "") .. "</h3>"
            .. (on and "" or form(base .. "/drawing/wallpaper/use", hiddenField("name", name) .. '<button class="alt small" type="submit">Use</button>', "Saving…"))
            .. form(base .. "/drawing/wallpaper/remove", hiddenField("name", name)
                .. '<button class="danger small" type="submit"' .. confirmJs("Take this wallpaper off the Kindle?") .. ">Take off</button>", "Taking off…") .. "</div>"
    end
    parts[#parts + 1] = #rows > 0 and table.concat(rows) or '<p class="note">None of your own yet.</p>'
    if w.current ~= "none" then
        parts[#parts + 1] = form(base .. "/drawing/wallpaper/use", hiddenField("name", "")
            .. '<button class="alt small" type="submit">No wallpaper</button>' .. (w.other and ' <span class="note">Now: one chosen on the Kindle.</span>' or ""), "Saving…")
    end
    parts[#parts + 1] = PairPage.packRows(d, base, { "wallpapers", "Wallpaper packs", "wallpapers" })
    parts[#parts + 1] = '<p class="note">A pack\'s wallpapers are chosen on the Kindle: Settings → Sleep and wallpaper → Home background → Choose a wallpaper.</p>'
    return table.concat(parts)
end

PairPage.wallpaperPart = wallpaperPart

local function accessSection(st, base)
    local a = st.access or {}
    local parts = { '<section id="access" class="tab"><h2>Access</h2>',
        '<p class="what">If Cloudflare (or another proxy) blocks the Kindle with bot checks, GZreader can send a secret key to your servers for a rule that lets it through. Only to these servers, never anywhere else.</p>' }
    if a.error then parts[#parts + 1] = '<p class="err">' .. esc(a.error) .. "</p>" end
    parts[#parts + 1] = form(base .. "/access",
        '<label class="check"><input type="checkbox" name="enabled" value="1"' .. (a.enabled and " checked" or "") .. "> Send the key (header <code>X-GZreader-Key</code>)</label>"
        .. '<p style="font-size:14px;margin:0 0 6px">The key: <code>' .. esc(a.key or "") .. "</code></p>"
        .. '<label class="check"><input type="checkbox" name="new_key" value="1"> Make a new key</label>'
        .. input("a_hosts", "hosts", "Other servers (host names; each covers its subdomains)", a.hosts or "", 'placeholder="photos.example.com" ' .. NAME_ATTRS)
        .. '<p class="note" style="margin:-8px 0 14px">Already included: ' .. esc(table.concat(a.auto or {}, ", ")) .. "</p>"
        .. '<details><summary>Cloudflare Access (Zero Trust) service token</summary><div style="margin-top:10px">'
        .. input("a_cfid", "cf_id", "Client ID", a.cf_id or "", NAME_ATTRS)
        .. '<label for="a_cfsecret">Client Secret' .. (a.cf_secret_set and " (saved; leave empty to keep it)" or "") .. '</label><input id="a_cfsecret" name="cf_secret" type="password" ' .. NAME_ATTRS .. ">"
        .. '<label class="check"><input type="checkbox" name="cf_clear" value="1"> Remove the service token</label></div></details>'
        .. '<button type="submit" style="margin-top:12px">Save</button>', "Saving…")
    if a.enabled and a.rule then
        parts[#parts + 1] = '<details class="box" open><summary>The Cloudflare rule</summary>'
            .. '<p class="note">Cloudflare → your domain → Security → WAF → Custom rules → Create rule → Edit expression, paste this, Action: <b>Skip</b>, tick All remaining custom rules, All rate limiting rules, All managed rules, All Super Bot Fight Mode rules and (under More) Browser Integrity Check and Security Level. Put it first. Bot Fight Mode (Security → Bots) can\'t be skipped: turn it off if it blocks the Kindle.</p>'
            .. '<textarea rows="4" readonly onclick="this.select()">' .. esc(a.rule) .. "</textarea></details>"
    end
    parts[#parts + 1] = "</section>"
    return table.concat(parts)
end

local function booksSection(st, base)
    local b = st.books or {}
    local received = {}
    for _i, name in ipairs(b.received or {}) do received[#received + 1] = '<p class="ok">✓ ' .. esc(name) .. "</p>" end
    return table.concat({
        '<section id="books" class="tab"><h2>Send books</h2>',
        '<p class="what">Books from this browser go straight onto the Kindle (into the ', esc(b.folder or "GZreader"),
        ' folder; the Downloads tab shows them). No Grimmory needed.</p>',
        '<div class="drop"><label for="files" style="margin:0">EPUB, PDF, MOBI, AZW3, FB2, CBZ, TXT…</label>',
        '<input id="files" type="file" multiple accept="', esc(b.accept or ""), '"></div>',
        '<button id="send" type="button">Send to Kindle</button>',
        '<div id="up">', table.concat(received), '</div>',
        '<p class="note">Up to ', esc(b.max_mb or 0), ' MB each', b.free_mb and (" · " .. esc(b.free_mb) .. " MB free on the Kindle") or "",
        '. Keep this page open until each book shows ✓.</p>',
        '<script>(function(){var BASE=', string.format("%q", base), ';var f=document.getElementById("files"),b=document.getElementById("send"),out=document.getElementById("up");',
        'b.onclick=function(){var list=[].slice.call(f.files);if(!list.length){var p=document.createElement("p");p.className="err";p.textContent="Choose one or more books first.";out.appendChild(p);return}',
        'b.disabled=true;b.textContent="Sending…";next();',
        'function next(){var file=list.shift();if(!file){b.disabled=false;b.textContent="Send to Kindle";f.value="";return}',
        'var row=document.createElement("p");row.textContent=file.name+" …";out.appendChild(row);',
        'var x=new XMLHttpRequest();x.open("POST",BASE+"/upload?name="+encodeURIComponent(file.name));',
        'x.upload.onprogress=function(e){if(e.lengthComputable)row.textContent=file.name+" "+Math.round(e.loaded*100/e.total)+"%"};',
        'x.onload=function(){var ok=x.status==200;row.textContent=(ok?"✓ ":"✗ ")+x.responseText;row.className=ok?"ok":"err";next()};',
        'x.onerror=function(){row.textContent="✗ "+file.name+": the connection to the Kindle was lost";row.className="err";next()};',
        'x.send(file)}}})();</script>',
        "</section>",
    })
end

local function diagnosticsSection(st, base)
    if not st.diagnostics then return "" end
    return table.concat({
        '<section id="diagnostics" class="tab"><h2>Diagnostics</h2>',
        '<p class="what">The diagnostic log says what GZreader did and what went wrong, for a bug report or a chat about it. Passwords, tokens and calendar links are never in it.</p>',
        '<a class="button" href="', esc(base), '/log" download>Download the log</a>',
        '<p class="note">It\'s put together when you tap (a few seconds), and saved on the Kindle too. Diagnostic logging can be turned off on the Kindle: Settings → General → Diagnostic logging.</p>',
        "</section>",
    })
end

--- The setup page: every connection and sending books. `st` (see gzreader_phone.lua):
--- base, flash = { ok, text }, grimmory, memos, caldav, links, immich, books, sleep.
-- Sections whose sign-in the device hub looks after (st.managed, from gzreader_phone.lua): the forms that
-- would sign in or disconnect are greyed out and can't be sent, under a line saying who manages them.
local function managedScript(st, base)
    if type(st.managed) ~= "table" or #st.managed == 0 then return "" end
    local routes = {}
    for _i, m in ipairs(st.managed) do routes[#routes + 1] = '["' .. esc(m.section) .. '","' .. esc(base .. m.route) .. '"]' end
    return '<style>form.managed{opacity:.45}form.managed *{pointer-events:none}p.managed{border-radius:12px;padding:10px 12px;font-size:14px;background:var(--ink);color:var(--card)}</style>'
        .. '<script>(function(){var M=[' .. table.concat(routes, ",") .. '],seen={};M.forEach(function(m){var s=document.getElementById(m[0]);if(!s)return;'
        .. 'if(!seen[m[0]]){seen[m[0]]=1;var p=document.createElement("p");p.className="managed";'
        .. 'p.textContent="Managed by your hub. This sign-in is set at the hub for all of your devices: change it there (Users, then your name).";'
        .. 'var h=s.querySelector("h2");if(h&&h.nextSibling)s.insertBefore(p,h.nextSibling);else s.appendChild(p)}'
        .. '[].forEach.call(s.querySelectorAll("form"),function(f){if(f.getAttribute("action")!==m[1])return;f.className+=" managed";'
        .. 'f.addEventListener("submit",function(e){e.preventDefault()});'
        .. '[].forEach.call(f.querySelectorAll("input,select,textarea,button"),function(c){c.disabled=true})})})})();</script>'
end

-- The tabs' icons: one stroked path each (24x24), drawn inline (the page loads nothing else).
local ICONS = {
    grimmory = "M4 19.5A2.5 2.5 0 0 1 6.5 17H20V2H6.5A2.5 2.5 0 0 0 4 4.5v15zM4 19.5A2.5 2.5 0 0 0 6.5 22H20v-5",
    notes = "M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z",
    calendar = "M3 4h18v18H3zM16 2v4M8 2v4M3 10h18",
    house = "M3 10l9-7 9 7v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM9 22V12h6v10",
    recipes = "M3 2v7a2 2 0 0 0 2 2h4a2 2 0 0 0 2-2V2M7 2v20M21 15V2a5 5 0 0 0-5 5v6a2 2 0 0 0 2 2h3zm0 0v7",
    devicehub = "M12 2l9 5v10l-9 5-9-5V7zM12 12l9-5M12 12v10M12 12L3 7",
    wifi = "M2 8.5a15 15 0 0 1 20 0M5 12a10 10 0 0 1 14 0M8.5 15.5a5 5 0 0 1 7 0M12 19h.01",
    podcasts = "M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3zM19 10v2a7 7 0 0 1-14 0v-2M12 19v3M8 22h8",
    paper = "M4 22h16a2 2 0 0 0 2-2V4a2 2 0 0 0-2-2H8a2 2 0 0 0-2 2v16a2 2 0 0 1-4 0v-9h4M18 14h-8M15 18h-5M10 6h8v4h-8z",
    ai = "M12 3l1.9 5.8L20 11l-6.1 2.2L12 19l-1.9-5.8L4 11l6.1-2.2z",
    music = "M9 18V5l12-2v13M9 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM21 16a3 3 0 1 1-6 0 3 3 0 0 1 6 0z",
    immich = "M3 5h18v14H3zM8.5 10a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3zM21 15l-5-5L5 19",
    books = "M12 3v12M7 8l5-5 5 5M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4",
    sleep = "M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z",
    drawing = "M7 3h8l4 4v14H7zM15 3v4h4M10 17l4.5-4.5 2 2L12 19h-2z",
    access = "M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z",
    diagnostics = "M22 12h-4l-3 9L9 3l-3 9H2",
    kindle = "M7 2h10a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zM11 18h2",
}

local function icon(name, size)
    return '<svg width="' .. (size or 24) .. '" height="' .. (size or 24) .. '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" '
        .. 'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="' .. ICONS[name] .. '"></path></svg>'
end

function PairPage.hub(st)
    local base = st.base
    local flash = ""
    if st.flash then
        flash = '<div class="flash ' .. (st.flash.ok and "ok" or "bad") .. '">' .. (st.flash.ok and "✓ " or "")
            .. esc(st.flash.text) .. "</div>"
    end
    -- one tab at a time (all of them, one under the other, without JavaScript). A tab's mark: set at the hub,
    -- set on this Kindle, or not set (false; a tab with no such thing has none: `plain`).
    local tabs = { { "grimmory", "Books", (st.grimmory or {}).connected or false }, { "notes", "Notes", (st.memos or {}).connected or false },
        { "calendar", "Calendar", ((st.caldav or {}).connected or #((st.links or {}).list or {}) > 0 or (st.holidays or {}).enabled) or false } }
    if st.house then tabs[#tabs + 1] = { "house", "House", st.house.connected or false } end
    if st.recipes then tabs[#tabs + 1] = { "recipes", "Recipes", st.recipes.connected or false } end
    if st.podcasts then tabs[#tabs + 1] = { "podcasts", "Podcasts", st.podcasts.connected or false } end
    if st.devicehub then tabs[#tabs + 1] = { "devicehub", "Hub", st.devicehub.connected or false } end
    if st.wifi then tabs[#tabs + 1] = { "wifi", "Wi‑Fi" } end
    if st.paper then tabs[#tabs + 1] = { "paper", "Daily paper", st.paper.enabled or false } end
    if st.ai then tabs[#tabs + 1] = { "ai", "AI", st.ai.provider ~= nil } end
    if st.plex then tabs[#tabs + 1] = { "music", "Music", st.plex.connected or false } end
    tabs[#tabs + 1] = { "immich", "Photos", (st.immich or {}).connected or false }
    tabs[#tabs + 1] = { "books", "Send books" }
    tabs[#tabs + 1] = { "sleep", "Sleep screen" }
    if st.drawing then tabs[#tabs + 1] = { "drawing", "Paper and stickers" } end
    tabs[#tabs + 1] = { "access", "Access", (st.access or {}).enabled or false }
    if st.diagnostics then tabs[#tabs + 1] = { "diagnostics", "Diagnostics" } end
    local from_hub = {}
    for _i, m in ipairs(type(st.managed) == "table" and st.managed or {}) do from_hub[m.section] = true end
    local hub_on = st.devicehub and st.devicehub.connected
    local nav = {}
    for _i, t in ipairs(tabs) do
        local mark, cls = "", ""
        if from_hub[t[1]] then
            mark = '<span class="b hub" title="From the hub">' .. icon("devicehub", 12) .. "</span>"
        elseif t[3] == true then
            mark = '<span class="b on" title="Set on this Kindle">✓</span>'
        elseif t[3] == false then
            mark, cls = '<span class="b off" title="Not set">+</span>', ' class="off"'
        end
        nav[#nav + 1] = '<a href="#' .. t[1] .. '" data-tab="' .. t[1] .. '"' .. cls .. ">" .. icon(t[1]) .. '<span class="l">' .. t[2] .. "</span>" .. mark .. "</a>"
    end
    local legend = hub_on and ('<p class="legend"><span><i class="hub"></i>Sealed by the hub</span>'
        .. '<span><i class="on">✓</i>This Kindle</span><span><i class="off">+</i>Not set</span></p>') or ""
    local alias = '{"caldav":"calendar","links":"calendar","handwriting":"notes"}'
    return shell("Kindle setup", table.concat({
        "<style>@font-face{font-family:'Patrick Hand';src:url('", esc(base), "/hand.ttf') format('truetype');font-display:swap}", HUB_STYLE, "</style>",
        "<script>document.documentElement.className='js'</script>",
        '<header class="kindle"><span class="chip">', icon("kindle", 26), "</span><div><h1>Set up your Kindle</h1>",
        hub_on and ('<p class="sub">' .. icon("devicehub", 14) .. esc(st.devicehub.name or "") .. " · " .. esc(st.devicehub.host or "") .. "</p>")
            or '<p class="sub">Everything here goes straight to your Kindle over your Wi‑Fi.</p>',
        "</div></header>",
        '<div class="layout"><div><nav>', table.concat(nav), "</nav>", legend, "</div><div>",
        flash,
        grimmorySection(st, base), memosSection(st, base), calendarSection(st, base), musicSection(st, base),
        immichSection(st, base), booksSection(st, base), sleepSection(st, base), drawingSection(st, base), accessSection(st, base), diagnosticsSection(st, base),
        '<p class="note">This page works while setup is open on the Kindle\'s screen; press Back (or Done) there when you\'re done.</p>',
        houseSection(st, base), -- (after the note: one tab at a time with JavaScript; below the rest without)
        recipesSection(st, base),
        podcastsSection(st, base),
        deviceHubSection(st, base),
        wifiSection(st, base),
        paperSection(st, base),
        aiSection(st, base),
        "</div></div>",
        '<script>(function(){var A=', alias, ';function show(id){id=A[id]||id;var s=document.getElementById(id);if(!s||!/\\btab\\b/.test(s.className))id="', ({ handwriting = "notes", caldav = "calendar", links = "calendar" })[st.start or ""] or st.start or "grimmory", '";',
        '[].forEach.call(document.querySelectorAll("section.tab"),function(e){e.className=e.id==id?"tab on":"tab"});',
        '[].forEach.call(document.querySelectorAll("nav a"),function(a){a.className=(a.className.replace(/\\bon\\b/g,"").trim()+(a.getAttribute("data-tab")==id?" on":"")).trim()});',
        'var on=document.querySelector("nav a.on");if(on&&on.scrollIntoView)try{on.scrollIntoView({inline:"center",block:"nearest"})}catch(e){}}',
        '[].forEach.call(document.querySelectorAll("nav a"),function(a){a.onclick=function(e){e.preventDefault();var id=a.getAttribute("data-tab");show(id);history.replaceState(null,"","#"+id);window.scrollTo(0,0)}});',
        'show(location.hash.slice(1));window.onhashchange=function(){show(location.hash.slice(1))}})();</script>',
        managedScript(st, base),
    }), "hub")
end

return PairPage
