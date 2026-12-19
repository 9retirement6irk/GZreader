-- Also loaded by the standalone watchdog. No KOReader dependencies.
local secrets = {
    password = true, passwordmd5 = true, accesstoken = true, refreshtoken = true,
    code = true, codeverifier = true, state = true, nonce = true, token = true,
    idtoken = true, clientsecret = true, passcode = true,
}

-- Only HTTP credential fields consume the rest of a line. "JIT code:"
-- and "state:" in diagnostic prose are not authentication headers.
local headers = {
    apikey = true, xapikey = true,
    authorization = true, proxyauthorization = true, cookie = true, setcookie = true,
    xplextoken = true, xauthtoken = true,
}

local function header(key)
    return headers[key:lower():gsub("[_%-]", "")]
end

local function secret(key)
    return header(key) or secrets[key:lower():gsub("[_%-]", "")]
end

-- Skip escaped quotes in JSON. If a log line was cut short, hide the rest
-- of the value up to the line break, leaving the next log line intact.
local function strings(s)
    local parts, start, at = {}, 1, 1
    while true do
        local _, last, key = s:find('"([%w_%-]+)"%s*:%s*"', at)
        if not last then break end
        at = last + 1
        if secret(key) then
            parts[#parts + 1] = s:sub(start, last) .. "<redacted>"
            while true do
                at = s:find('[\\"\r\n]', at) or #s + 1
                if s:sub(at, at) ~= "\\" then break end
                at = at + 2
            end
            start = at
        end
    end
    parts[#parts + 1] = s:sub(start)
    return table.concat(parts)
end

return function(s)
    s = s:gsub("(/pair/)%x+", "%1<token>")
    if s:find(":", 1, true) then
        s = s:gsub("[^\r\n]+", function(line)
            for key, pos in line:gmatch("%f[%w_%-]([%w_%-]+):[ \t]*()") do
                if header(key) then return line:sub(1, pos - 1) .. "<redacted>" end
            end
        end)
        s = s:gsub("([Hh][Tt][Tt][Pp][Ss]?://)[^/%s?#@]+@", "%1<redacted>@")
        if s:find('"', 1, true) then s = strings(s) end
    end
    s = s:gsub("([Bb][Ee][Aa][Rr][Ee][Rr][ \t]+)[%w%-%._~+/=]+", "%1<redacted>")
    s = s:gsub("(GZH1[ \t]+)[%w%-%._~+/=]+", "%1<redacted>")
    if s:find("=", 1, true) then
        s = s:gsub('(%f[%w_%-]([%w_%-]+)=)[^&%s"]*', function(prefix, key)
            if secret(key) then return prefix .. "<redacted>" end
        end)
    end
    return s
end
