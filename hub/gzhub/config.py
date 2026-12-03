"""The hub's settings, all from the environment (see hub/README.md)."""
import os
from urllib.parse import urlparse


def flag(env, name, default=False):
    value = env.get(name)
    if value is None or value == "":
        return default
    return value.strip().lower() in ("1", "true", "yes", "on")


class Config:
    def __init__(self, env=None):
        env = os.environ if env is None else env
        self.data_dir = env.get("HUB_DATA", "/data")
        self.host = env.get("HUB_HOST", "0.0.0.0")
        self.port = int(env.get("HUB_PORT", "8377"))
        # The address people and devices use, e.g. https://hub.example.com or
        # https://example.com/hub behind a reverse proxy. Links, redirects,
        # the OIDC redirect address and the cookie's Secure flag come from it.
        self.base_url = (env.get("HUB_BASE_URL") or "").rstrip("/")
        parsed = urlparse(self.base_url) if self.base_url else None
        self.prefix = (parsed.path.rstrip("/") if parsed else "")
        self.secure = bool(parsed and parsed.scheme == "https")
        self.password_login = flag(env, "HUB_PASSWORD_LOGIN", True)
        self.oidc_issuer = (env.get("HUB_OIDC_ISSUER") or "").rstrip("/")
        self.oidc_client_id = env.get("HUB_OIDC_CLIENT_ID") or ""
        self.oidc_client_secret = env.get("HUB_OIDC_CLIENT_SECRET") or ""
        self.oidc_name = env.get("HUB_OIDC_NAME") or "single sign-on"
        self.oidc_scopes = env.get("HUB_OIDC_SCOPES") or "openid profile email"
        self.oidc_admin_group = env.get("HUB_OIDC_ADMIN_GROUP") or ""
        # (only for tests and a provider on the same private network)
        self.oidc_insecure = flag(env, "HUB_OIDC_INSECURE", False)
        self.session_days = int(env.get("HUB_SESSION_DAYS", "30"))
        # (Kindle backups, gzhub/backups.py: how many each Kindle keeps, and the largest one taken, in MB)
        self.backups_keep = max(1, int(env.get("HUB_BACKUPS_KEEP", "5") or 5))
        self.backup_max_mb = max(1, int(env.get("HUB_BACKUP_MAX_MB", "64") or 64))
        # (the hub's own database, copied each night: at this hour (UTC; "off": never), the last so many kept)
        hour = (env.get("HUB_DB_BACKUP_HOUR") or "3").strip().lower()
        self.db_backup_hour = None if hour in ("off", "no", "none", "-1") else max(0, min(23, int(hour) if hour.isdigit() else 3))
        self.db_backups_keep = max(1, int(env.get("HUB_DB_BACKUPS_KEEP", "7") or 7))
        # (how long the activity log keeps a line)
        self.activity_days = max(7, int(env.get("HUB_ACTIVITY_DAYS", "365") or 365))
        # (where the hub fetches GZreader's English dictionary from for its Kindles: GZreader's site; empty: none)
        self.dictionary_site = (env.get("HUB_DICTIONARY_SITE", "https://9retirement6irk.github.io/GZreader/dictionary") or "").rstrip("/")
        # (what the household calls its hub: the top of every page, "The Anderson library", say)
        self.name = (env.get("HUB_NAME") or "").strip()[:60]
        # (set by a test image's build: "beta-<what's in hub/>"; empty for a release's)
        build = env.get("HUB_BUILD") or ""
        self.build = build if len(build) <= 40 and all(ch.isalnum() or ch in "-._" for ch in build) else ""

    @property
    def oidc(self):
        return bool(self.oidc_issuer and self.oidc_client_id)

    @property
    def backups_dir(self):
        return os.path.join(self.data_dir, "backups")

    @property
    def db_backups_dir(self):
        return os.path.join(self.data_dir, "backups", "hub")

    @property
    def db_path(self):
        return os.path.join(self.data_dir, "hub.sqlite3")

    def url(self, path):
        """A full address for `path` ("/oidc/callback"), for the outside world."""
        return (self.base_url or "") + path

    def problems(self):
        out = []
        if self.oidc and not self.base_url:
            out.append("HUB_OIDC_ISSUER is set but HUB_BASE_URL isn't: the sign-in can't come back without it")
        if self.oidc and not self.oidc_insecure and not self.oidc_issuer.startswith("https://"):
            out.append("HUB_OIDC_ISSUER must be https:// (the sign-in trusts the provider's certificate)")
        if not self.oidc and not self.password_login:
            out.append("HUB_PASSWORD_LOGIN is off and no OIDC provider is set: nobody could sign in")
        return out
