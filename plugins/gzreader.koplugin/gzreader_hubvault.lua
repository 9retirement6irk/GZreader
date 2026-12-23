--[[--
The device's side of the hub's vault (hub/README.md, "The vault"; the
portal's Credentials page, hub/gzhub/static/vault.js).

The hub keeps each person's sign-ins sealed so that it can't read them. A
device opens them with a key pair of its own:

  - at joining it makes a P-256 key pair; only the public key goes to the
    hub, the private key stays with the other sign-ins on the device;
  - a manager's browser seals the person's vault key for that public key
    (ECDH with a one-time key, HKDF-SHA-256): `Vault.openKey` opens it;
  - each sign-in is sealed under the vault key: `Vault.openItem`.

"Sealed" is gzreader_spake.lua's: AES-256-GCM as hex(nonce | ciphertext |
tag), with a label as additional data. Keys travel as lower-case hex: a
private key is 32 bytes, a public key 65 (uncompressed).

Nothing here logs or returns a key except to its caller.
]]

local ffi = require("ffi")
local S = require("gzreader_spake")

local DECLS = {
    "typedef struct bignum_st BIGNUM;",
    "typedef struct bignum_ctx BN_CTX;",
    "typedef struct ec_key_st EC_KEY;",
    "typedef struct ec_group_st EC_GROUP;",
    "typedef struct ec_point_st EC_POINT;",
    "BIGNUM *BN_bin2bn(const unsigned char *s, int len, BIGNUM *ret);",
    "void BN_clear_free(BIGNUM *a);",
    "int BN_bn2binpad(const BIGNUM *a, unsigned char *to, int tolen);",
    "EC_KEY *EC_KEY_new_by_curve_name(int nid);",
    "void EC_KEY_free(EC_KEY *key);",
    "int EC_KEY_generate_key(EC_KEY *key);",
    "const EC_GROUP *EC_KEY_get0_group(const EC_KEY *key);",
    "const BIGNUM *EC_KEY_get0_private_key(const EC_KEY *key);",
    "const EC_POINT *EC_KEY_get0_public_key(const EC_KEY *key);",
    "int EC_KEY_set_private_key(EC_KEY *key, const BIGNUM *prv);",
    "EC_POINT *EC_POINT_new(const EC_GROUP *group);",
    "void EC_POINT_free(EC_POINT *point);",
    "size_t EC_POINT_point2oct(const EC_GROUP *group, const EC_POINT *p, int form, unsigned char *buf, size_t len, BN_CTX *ctx);",
    "int EC_POINT_oct2point(const EC_GROUP *group, EC_POINT *p, const unsigned char *buf, size_t len, BN_CTX *ctx);",
    "int EC_POINT_mul(const EC_GROUP *group, EC_POINT *r, const BIGNUM *n, const EC_POINT *q, const BIGNUM *m, BN_CTX *ctx);",
    "int ECDH_compute_key(void *out, size_t outlen, const EC_POINT *pub_key, const EC_KEY *ecdh, void *kdf);",
}
for _i, d in ipairs(DECLS) do pcall(ffi.cdef, d) end -- (some are declared already)

local P256, UNCOMPRESSED = 415, 4 -- NID_X9_62_prime256v1; POINT_CONVERSION_UNCOMPRESSED
local WRAP_INFO = "gzhub-vault-wrap-v1"

local C
local function lib()
    if C then return C end
    local tries = {}
    if ffi.loadlib then tries[#tries + 1] = function() return ffi.loadlib("crypto", "57") end end
    for _i, name in ipairs({ "libs/libcrypto.so.57", "libcrypto.so.57", "libcrypto.so.3", "libcrypto.so.1.1", "crypto" }) do
        tries[#tries + 1] = function() return ffi.load(name) end
    end
    for _i, try in ipairs(tries) do
        local ok, l = pcall(try)
        if ok and l and pcall(function() return l.EC_KEY_new_by_curve_name end) then C = l; return C end
    end
    error("libcrypto not found")
end

local Vault = {}

--- Can this device do the vault's arithmetic at all?
function Vault.available() return (pcall(lib)) and S.available() end

local function isHex(s, bytes) return type(s) == "string" and #s == bytes * 2 and s:match("^[0-9a-f]+$") ~= nil end

local function newKey() return ffi.gc(lib().EC_KEY_new_by_curve_name(P256), lib().EC_KEY_free) end

-- (a public key's 65 bytes from a point)
local function octets(key, point)
    local L = lib()
    local buf = ffi.new("unsigned char[65]")
    if L.EC_POINT_point2oct(L.EC_KEY_get0_group(key), point, UNCOMPRESSED, buf, 65, nil) ~= 65 then return nil end
    return ffi.string(buf, 65)
end

-- (an EC_KEY holding this private key, with the group's point type at hand)
local function privateKey(priv_hex)
    if not isHex(priv_hex, 32) then return nil end
    local L = lib()
    local key = newKey()
    local raw = S.unhex(priv_hex)
    local n = ffi.gc(L.BN_bin2bn(raw, 32, nil), L.BN_clear_free)
    if key == nil or n == nil or L.EC_KEY_set_private_key(key, n) ~= 1 then return nil end
    return key, n
end

--- A new key pair: private (64 hex), public (130 hex).
function Vault.keypair()
    local L = lib()
    local key = newKey()
    if key == nil or L.EC_KEY_generate_key(key) ~= 1 then error("no key pair") end
    local buf = ffi.new("unsigned char[32]")
    if L.BN_bn2binpad(L.EC_KEY_get0_private_key(key), buf, 32) ~= 32 then error("no key pair") end
    local pub = octets(key, L.EC_KEY_get0_public_key(key))
    if not pub then error("no key pair") end
    return S.hex(ffi.string(buf, 32)), S.hex(pub)
end

--- The public key belonging to a private one, or nil.
function Vault.publicOf(priv_hex)
    local L = lib()
    local key, n = privateKey(priv_hex)
    if not key then return nil end
    local group = L.EC_KEY_get0_group(key)
    local point = ffi.gc(L.EC_POINT_new(group), L.EC_POINT_free)
    if L.EC_POINT_mul(group, point, n, nil, nil, nil) ~= 1 then return nil end
    local pub = octets(key, point)
    return pub and S.hex(pub) or nil
end

--- What the two sides share (32 bytes), from my private key and their
--- public one; nil if theirs isn't a point on the curve.
function Vault.shared(priv_hex, their_pub_hex)
    if not isHex(their_pub_hex, 65) then return nil end
    local L = lib()
    local key = privateKey(priv_hex)
    if not key then return nil end
    local group = L.EC_KEY_get0_group(key)
    local point = ffi.gc(L.EC_POINT_new(group), L.EC_POINT_free)
    local raw = S.unhex(their_pub_hex)
    if L.EC_POINT_oct2point(group, point, raw, 65, nil) ~= 1 then return nil end
    local out = ffi.new("unsigned char[32]")
    if L.ECDH_compute_key(out, 32, point, key, nil) ~= 32 then return nil end
    return ffi.string(out, 32)
end

-- HKDF-SHA-256 (RFC 5869) with a salt of 32 zero bytes, one block out.
local function wrapKey(shared, epk_hex, pub_hex, info)
    local prk = S.hmac(string.rep("\0", 32), shared)
    return S.hmac(prk, (info or WRAP_INFO) .. S.unhex(epk_hex) .. S.unhex(pub_hex) .. "\1")
end
local OFFER_INFO = "gzhub-vault-offer-v1"

--- A public key's short name, the same as on the hub's Credentials page: AB12-CD34.
function Vault.fingerprint(pub_hex)
    if not isHex(pub_hex, 65) then return nil end
    local h = S.hex(S.sha256(S.unhex(pub_hex))):upper()
    return h:sub(1, 4) .. "-" .. h:sub(5, 8)
end

--- The person's vault key (32 bytes), from the hub's `key` = { epk, wrapped }
--- for this device; nil when it wasn't sealed for this key pair or device.
function Vault.openKey(priv_hex, pub_hex, key, device_id)
    if type(key) ~= "table" or not isHex(key.epk, 65) or type(key.wrapped) ~= "string" or not isHex(pub_hex, 65) then return nil end
    local shared = Vault.shared(priv_hex, key.epk)
    if not shared then return nil end
    local vault_key = S.open(wrapKey(shared, key.epk, pub_hex), key.wrapped, "gzhub:device:" .. tostring(device_id))
    return vault_key and #vault_key == 32 and vault_key or nil
end

--- One sign-in, opened: the table the Credentials page sealed ({ v, service,
--- server, … }), or nil when it can't be opened or isn't for this service.
function Vault.openItem(vault_key, person_id, item)
    if type(item) ~= "table" or type(item.service) ~= "string" or type(item.sealed) ~= "string" then return nil end
    local plain = S.open(vault_key, item.sealed, "gzhub:item:" .. tostring(person_id) .. ":" .. item.service)
    if not plain then return nil end
    local ok, data = pcall(require("gzreader_json").decode, plain)
    if not ok or type(data) ~= "table" or data.service ~= item.service then return nil end
    return data
end

--- A person's own daily paper feeds ({ { url, name, topic, on } }), sealed
--- under their vault key as the hub keeps them, and opened again (nil when
--- it can't be, or isn't a list).
function Vault.sealFeeds(vault_key, person_id, feeds)
    local Json = require("gzreader_json")
    return S.seal(vault_key, Json.encode(Json.list(feeds)), "gzhub:paper:" .. tostring(person_id))
end

function Vault.openFeeds(vault_key, person_id, sealed)
    if type(sealed) ~= "string" then return nil end
    local plain = S.open(vault_key, sealed, "gzhub:paper:" .. tostring(person_id))
    if not plain then return nil end
    local ok, list = pcall(require("gzreader_json").decode, plain)
    if not ok or type(list) ~= "table" then return nil end
    return list
end

--- A sign-in a person typed on their own page at the hub (static/connect.js), sealed for this device alone:
--- `offer` = { service, epk, sealed } (a "connect" action). The sign-in's table ({ v, service, server, … }), or
--- nil when it isn't for this device's key, or for another service.
function Vault.openOffer(priv_hex, pub_hex, offer, device_id)
    if type(offer) ~= "table" or type(offer.service) ~= "string" or not isHex(offer.epk, 65) or type(offer.sealed) ~= "string"
        or not isHex(pub_hex, 65) then return nil end
    local shared = Vault.shared(priv_hex, offer.epk)
    if not shared then return nil end
    local plain = S.open(wrapKey(shared, offer.epk, pub_hex, OFFER_INFO), offer.sealed, "gzhub:offer:" .. tostring(device_id) .. ":" .. offer.service)
    if not plain then return nil end
    local ok, data = pcall(require("gzreader_json").decode, plain)
    if not ok or type(data) ~= "table" or data.service ~= offer.service then return nil end
    return data
end

--- What connect.js does, for tests: { service, epk, sealed } for the device with this public key.
function Vault.sealOffer(pub_hex, device_id, data)
    local once_priv, epk = Vault.keypair()
    local shared = Vault.shared(once_priv, pub_hex)
    if not shared then return nil end
    return { service = data.service, epk = epk,
        sealed = S.seal(wrapKey(shared, epk, pub_hex, OFFER_INFO), require("gzreader_json").encode(data), "gzhub:offer:" .. tostring(device_id) .. ":" .. data.service) }
end

-- The other side (what the Credentials page does), for tests and for a
-- device handing a key on later.

--- { epk, wrapped }: `vault_key` sealed for the device with this public key.
function Vault.sealKey(vault_key, pub_hex, device_id)
    local once_priv, epk = Vault.keypair()
    local shared = Vault.shared(once_priv, pub_hex)
    if not shared then return nil end
    return { epk = epk, wrapped = S.seal(wrapKey(shared, epk, pub_hex), vault_key, "gzhub:device:" .. tostring(device_id)) }
end

--- A sign-in (a table with `service`) sealed under a person's vault key.
function Vault.sealItem(vault_key, person_id, data)
    return S.seal(vault_key, require("gzreader_json").encode(data), "gzhub:item:" .. tostring(person_id) .. ":" .. data.service)
end

return Vault
