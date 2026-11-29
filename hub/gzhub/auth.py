"""Signing in: passwords (scrypt), and OpenID Connect with a code and PKCE.

OIDC here is the authorization code flow of a confidential client. The hub
gets the tokens itself, straight from the provider's token endpoint over
TLS, so it relies on that connection for who issued them (OpenID Connect
Core 3.1.3.7 allows this in place of checking the ID token's signature) and
then checks the token's issuer, audience, nonce and expiry, and that the
userinfo answer is about the same person. That keeps the hub free of
dependencies. HUB_OIDC_ISSUER therefore has to be https://.
"""
import base64
import hashlib
import re
import hmac
import json
import secrets
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request

CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"  # (no 0/O, 1/I/L)


# ---------------------------------------------------------------- passwords
def hash_password(password):
    salt = secrets.token_bytes(16)
    key = hashlib.scrypt(password.encode(), salt=salt, n=2 ** 14, r=8, p=1, dklen=32)
    return "scrypt$%s$%s" % (base64.b64encode(salt).decode(), base64.b64encode(key).decode())


def check_password(password, stored):
    try:
        kind, salt, key = (stored or "").split("$")
        if kind != "scrypt":
            return False
        made = hashlib.scrypt(password.encode(), salt=base64.b64decode(salt), n=2 ** 14, r=8, p=1, dklen=32)
        return hmac.compare_digest(made, base64.b64decode(key))
    except (ValueError, TypeError):
        return False


# ---------------------------------------------------------------- random values
def new_token(prefix=""):
    return prefix + secrets.token_urlsafe(32)


def new_code():
    """An enrolment code to read off the portal and type on a Kindle: XXXX-XXXX."""
    raw = "".join(secrets.choice(CODE_ALPHABET) for _ in range(8))
    return raw[:4] + "-" + raw[4:]


def clean_code(text):
    """A typed code as it was made: capitals, no spaces or dashes, dash put back."""
    raw = "".join(ch for ch in (text or "").upper() if ch.isalnum())
    return raw[:4] + "-" + raw[4:] if len(raw) == 8 else raw


# ---------------------------------------------------------------- attempts
class Attempts:
    """Too many wrong tries for one key: wait. In memory; a restart forgets."""

    def __init__(self, limit=5, wait=60):
        self.limit, self.wait, self.seen = limit, wait, {}

    def blocked(self, key):
        count, since = self.seen.get(key, (0, 0))
        if count >= self.limit and time.time() - since < self.wait:
            return True
        if count >= self.limit:
            self.seen.pop(key, None)
        return False

    def failed(self, key):
        count, _since = self.seen.get(key, (0, 0))
        self.seen[key] = (count + 1, time.time())
        if len(self.seen) > 5000:
            self.seen.clear()

    def passed(self, key):
        self.seen.pop(key, None)


# ---------------------------------------------------------------- OpenID Connect
class OidcError(Exception):
    pass


def b64url(data):
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


# What the provider's own error codes (RFC 6749 5.2) usually mean for whoever set the hub up.
HINTS = {
    "invalid_client": "it doesn't accept the hub's client ID and secret: check HUB_OIDC_CLIENT_ID and HUB_OIDC_CLIENT_SECRET against the provider's",
    "invalid_grant": "it refused the sign-in's code: the redirect address registered at the provider has to be exactly this hub's, ending /oidc/callback",
    "unauthorized_client": "this client isn't allowed the authorization code sign-in at the provider",
    "invalid_scope": "it doesn't allow the scopes asked for (HUB_OIDC_SCOPES)",
}


def _json(url, data=None, headers=None, timeout=15, step="provider"):
    """JSON from one of the provider's addresses. `step` names it in an error ("token address", …)."""
    req = urllib.request.Request(url, data=data, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout, context=ssl.create_default_context()) as resp:
            return json.loads(resp.read(1024 * 1024).decode() or "{}")
    except urllib.error.HTTPError as err:
        # The provider's error code says which setting is wrong. Only the code is passed on (a short
        # word from a fixed list in the standard): never its description, which is free text.
        code = ""
        try:
            answer = json.loads(err.read(64 * 1024).decode() or "{}")
            code = answer.get("error") if isinstance(answer, dict) and isinstance(answer.get("error"), str) else ""
        except (ValueError, OSError):
            pass
        code = code if re.fullmatch(r"[a-z_]{1,40}", code or "") else ""
        text = "the provider's %s answered %d" % (step, err.code) if step != "provider" else "the provider answered %d" % err.code
        if code:
            text += " (%s)" % code
            if code in HINTS:
                text += ": " + HINTS[code]
        raise OidcError(text) from None
    except (urllib.error.URLError, OSError, ValueError):
        raise OidcError("the provider couldn't be reached") from None


class Oidc:
    def __init__(self, config):
        self.config = config
        self.meta = None
        self.pending = {}  # state -> {nonce, verifier, at}

    def discover(self):
        if self.meta is None:
            meta = _json(self.config.oidc_issuer + "/.well-known/openid-configuration")
            for key in ("authorization_endpoint", "token_endpoint", "userinfo_endpoint"):
                if not isinstance(meta.get(key), str):
                    raise OidcError("the provider's configuration has no " + key)
                if not self.config.oidc_insecure and not meta[key].startswith("https://"):
                    raise OidcError("the provider's " + key + " isn't https")
            if meta.get("issuer", "").rstrip("/") != self.config.oidc_issuer:
                raise OidcError("the provider names another issuer")
            self.meta = meta
        return self.meta

    def start(self, link=None):
        """The provider's sign-in address for a new attempt. `link`: the id of the signed-in person
        who is adding this sign-in to their own account (the answer is then theirs, not a new session)."""
        meta = self.discover()
        now = time.time()
        for key in [k for k, v in self.pending.items() if now - v["at"] > 600]:
            del self.pending[key]
        if len(self.pending) > 1000:
            self.pending.clear()
        state, nonce, verifier = secrets.token_urlsafe(24), secrets.token_urlsafe(24), secrets.token_urlsafe(48)
        self.pending[state] = {"nonce": nonce, "verifier": verifier, "at": now, "link": link}
        query = urllib.parse.urlencode({
            "response_type": "code", "client_id": self.config.oidc_client_id,
            "redirect_uri": self.config.url("/oidc/callback"), "scope": self.config.oidc_scopes,
            "state": state, "nonce": nonce,
            "code_challenge": b64url(hashlib.sha256(verifier.encode()).digest()), "code_challenge_method": "S256"})
        sep = "&" if "?" in meta["authorization_endpoint"] else "?"
        return meta["authorization_endpoint"] + sep + query

    def finish(self, state, code):
        """Who signed in: {sub, username, name, email, groups}. Raises OidcError."""
        attempt = self.pending.pop(state or "", None)
        if not attempt or time.time() - attempt["at"] > 600:
            raise OidcError("this sign-in wasn't started here, or took too long")
        if not code:
            raise OidcError("the provider sent no code")
        meta = self.discover()
        form = {"grant_type": "authorization_code", "code": code, "redirect_uri": self.config.url("/oidc/callback"),
                "client_id": self.config.oidc_client_id, "code_verifier": attempt["verifier"]}
        if self.config.oidc_client_secret:
            form["client_secret"] = self.config.oidc_client_secret
        tokens = _json(meta["token_endpoint"], urllib.parse.urlencode(form).encode(),
                       {"Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"}, step="token address")
        claims = self.claims(tokens.get("id_token"), attempt["nonce"])
        access = tokens.get("access_token")
        if not isinstance(access, str) or not access:
            raise OidcError("the provider sent no access token")
        info = _json(meta["userinfo_endpoint"], headers={"Authorization": "Bearer " + access, "Accept": "application/json"}, step="user-info address")
        if info.get("sub") != claims["sub"]:
            raise OidcError("the provider's answers are about different people")
        merged = dict(claims)
        merged.update(info)
        groups = merged.get("groups")
        return {
            "sub": str(claims["sub"]),
            "username": str(merged.get("preferred_username") or merged.get("email") or claims["sub"])[:80],
            "name": str(merged.get("name") or "")[:120],
            "email": str(merged.get("email") or "")[:200],
            "groups": [str(g) for g in groups] if isinstance(groups, list) else [],
            "link": attempt.get("link"),
        }

    def claims(self, id_token, nonce):
        try:
            payload = id_token.split(".")[1]
            claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        except (AttributeError, IndexError, ValueError):
            raise OidcError("the provider sent no usable ID token") from None
        audience = claims.get("aud")
        audience = audience if isinstance(audience, list) else [audience]
        if str(claims.get("iss", "")).rstrip("/") != self.config.oidc_issuer:
            raise OidcError("the ID token is from another issuer")
        if self.config.oidc_client_id not in audience:
            raise OidcError("the ID token is for another client")
        if claims.get("nonce") != nonce:
            raise OidcError("the ID token doesn't belong to this sign-in")
        if not isinstance(claims.get("exp"), (int, float)) or claims["exp"] < time.time() - 60:
            raise OidcError("the ID token has expired")
        if not claims.get("sub"):
            raise OidcError("the ID token names nobody")
        return claims
