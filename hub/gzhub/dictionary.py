"""GZreader's English dictionary, for the Kindles joined to this hub (the owner, 2026-12-02).

The hub fetches it from GZreader's site (HUB_DICTIONARY_SITE: docs/dictionary on GitHub Pages; tests give their own)
once a Kindle asks for it, checks it against the site's list (its size and SHA-256), keeps it in the data folder
(dictionary/<version>.zip, the one before taken away), and serves it at /api/v1/dictionary/, shaped as the site
serves it (index.json and gzreader-dictionary.zip), so a Kindle downloads it the same way from either. The site's
list is asked for again at most every LIST_HOURS; when the site can't be reached, what's kept is served.
Standard library only."""
import hashlib
import json
import os
import re
import ssl
import threading
import time
import urllib.error
import urllib.request

FILE = "gzreader-dictionary.zip"
MAX_ZIP = 40 * 1024 * 1024
MAX_LIST = 16 * 1024
LIST_HOURS = 6
VERSION = re.compile(r"[\w.-]{1,80}")


def parse_list(data, file=FILE):
    """The site's list, checked: {version, size, sha256, file} or None. `file`: the zip it must name."""
    if not isinstance(data, dict):
        return None
    version, size, sha, name = data.get("version"), data.get("size"), data.get("sha256"), data.get("file")
    if not (isinstance(version, str) and VERSION.fullmatch(version) and isinstance(size, int) and not isinstance(size, bool)
            and 0 < size <= MAX_ZIP and isinstance(sha, str) and re.fullmatch(r"[0-9a-f]{64}", sha) and name == file):
        return None
    return {"version": version, "size": size, "sha256": sha, "file": file}


class Dictionary:
    """`file`, `folder`, `what`: another of GZreader's downloads kept the same way (the games' word lists:
    gzhub/play.py)."""
    def __init__(self, data_dir, site, log=None, fetch=None, clock=time.time, file=FILE, folder="dictionary", what="dictionary"):
        self.dir = os.path.join(data_dir, folder)
        self.file_name, self.what = file, what
        self.site = (site or "").rstrip("/")
        self.log = log or (lambda line: None)
        self.fetch = fetch or self._fetch
        self.clock = clock
        self.lock = threading.Lock()
        self.listed, self.asked = None, 0

    def _fetch(self, url, limit):
        """The body at `url` (https only, the certificate checked; tests: http to 127.0.0.1), at most `limit` bytes."""
        if not (url.startswith("https://") or url.startswith("http://127.0.0.1")):
            raise OSError("not https")
        req = urllib.request.Request(url, headers={"User-Agent": "GZreader hub"})
        with urllib.request.urlopen(req, timeout=60, context=ssl.create_default_context()) as resp:
            body = resp.read(limit + 1)
        if len(body) > limit:
            raise OSError("too big")
        return body

    def kept(self):
        """The list of the one kept here, or None."""
        try:
            with open(os.path.join(self.dir, "kept.json"), encoding="utf-8") as fh:
                info = parse_list(json.load(fh), self.file_name)
        except (OSError, ValueError):
            return None
        if info and os.path.isfile(self._path(info)) and os.path.getsize(self._path(info)) == info["size"]:
            return info
        return None

    def _path(self, info):
        return os.path.join(self.dir, info["version"] + ".zip")

    def index(self):
        """The list to give a Kindle: the site's (asked again every LIST_HOURS), else the one kept, else None."""
        with self.lock:
            now = self.clock()
            if self.site and (self.listed is None or now - self.asked >= LIST_HOURS * 3600):
                self.asked = now
                try:
                    found = parse_list(json.loads(self.fetch(self.site + "/index.json", MAX_LIST).decode()), self.file_name)
                    if found:
                        self.listed = found
                    else:
                        self.log("%s: the site's list isn't one" % self.what)
                except (OSError, ValueError, urllib.error.URLError) as err:
                    self.log("%s: the site not reached (%s)" % (self.what, type(err).__name__))
            return self.listed or self.kept()

    def file(self):
        """The zip's bytes for the list index() gives, fetched from the site and checked the first time; or None."""
        info = self.index()
        if not info:
            return None
        with self.lock:
            path = self._path(info)
            if os.path.isfile(path) and os.path.getsize(path) == info["size"]:
                with open(path, "rb") as fh:
                    return fh.read()
            try:
                body = self.fetch(self.site + "/" + self.file_name, MAX_ZIP)
            except (OSError, urllib.error.URLError) as err:
                self.log("%s: not fetched from the site (%s)" % (self.what, type(err).__name__))
                return None
            if len(body) != info["size"] or hashlib.sha256(body).hexdigest() != info["sha256"]:
                self.log("%s: what the site gave isn't the one its list names: not kept" % self.what)
                return None
            os.makedirs(self.dir, exist_ok=True)
            tmp = path + ".new"
            with open(tmp, "wb") as fh:
                fh.write(body)
            os.replace(tmp, path)
            with open(os.path.join(self.dir, "kept.json.new"), "w", encoding="utf-8") as fh:
                json.dump(info, fh)
            os.replace(os.path.join(self.dir, "kept.json.new"), os.path.join(self.dir, "kept.json"))
            for name in os.listdir(self.dir):
                if name.endswith(".zip") and name != os.path.basename(path):
                    os.remove(os.path.join(self.dir, name))
            self.log("%s: %s kept for the %s (%d bytes)" % (self.what, info["version"], "Kindles" if self.what == "dictionary" else "Play tab", len(body)))
            return body
