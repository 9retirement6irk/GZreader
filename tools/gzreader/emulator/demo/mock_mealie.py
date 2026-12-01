"""A small Mealie for the Recipes tab's tests and the emulator.

Mirrors the parts of Mealie's REST API GZreader uses (checked against
Mealie's source, mealie/routes):
  GET    /api/app/about                    version, enableOidc, … (no sign-in)
  GET    /api/users/self                   who the token is
  GET    /api/recipes                      page, perPage, orderBy, orderDirection,
                                           search, categories (an id or a slug)
  GET    /api/recipes/<slug>               one recipe: ingredients, steps, notes
  GET    /api/media/recipes/<id>/images/min-original.webp   its picture (Apple pie has one)
  GET    /api/organizers/categories        every category
  POST   /api/recipes                      {name}: 201 with the new recipe's slug
  PATCH  /api/recipes/<slug>               description, recipeIngredient,
                                           recipeInstructions, recipeCategory
  POST   /api/recipes/create/url           {url}: 201 with a slug (400 when the
                                           address has "nothing" in it)
  GET    /api/groups/self                  aiProviderSettings.aiEnabled
  POST   /api/recipes/create/ai            multipart: content (text), images (PNG
                                           files), documents (PDFs), any mix: 201 with
                                           a slug (Mealie's AI read them); 400
                                           with detail.message when it can't
  POST   /api/recipes/create/image         the same, a Mealie from before /create/ai
  POST   /api/recipes/<slug>/assets        multipart: name, icon, extension, file
  POST   /api/users/api-tokens             {name}: 201 with the new token
  DELETE /api/users/api-tokens/<id>
Single sign-on for apps (not with --old; enableOidc false with --no-oidc):
  GET    /api/auth/oauth/native/config     authorization_endpoint, client_id, scope
  POST   /api/auth/oauth/native/token      {code, code_verifier, redirect_uri,
                                           nonce}: a session token, if the
                                           verifier fits the challenge
The identity provider is played here too: GET /idp/authorize takes the
request an app sends a browser with and answers {"code", "state"} as JSON
(a real one redirects the browser to redirect_uri with them).

Sign-in: "Authorization: Bearer <token>": TOKEN below (an API token made in
Mealie), a session token from single sign-on, or a token made here.

  python3 -I mock_mealie.py PORT [--no-oidc] [--old]

Test helpers: GET /__state (the request log, the tokens made, sign-ons
started, imports asked for, recipes patched), GET /__recipe?slug=<slug>,
POST /__reset, POST /__offline?on=1, POST /__rename?slug=<slug>&name=<name>,
POST /__set?readonly=1 (no adding recipes) or ?no_patch=1 (a new recipe's
contents are refused) or ?no_assets=1 (attaching files refused);
POST /__picture?kind=html|big (what a recipe's picture answers with; none: a
WebP), /__state's "pictures" counts the pictures served,
POST /__ai?mode=on|off|none|fail|old (Mealie's AI: set up, not set up, a
Mealie that doesn't say, set up but it can't read the drawing, a Mealie
without /create/ai). /__state also has "drawn" (what the AI was sent: path,
content, images, documents) and
"assets" (files attached).
"""
import base64, hashlib, json, re, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs, unquote

TOKEN = "mealie-test-token"
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 0
NO_OIDC = "--no-oidc" in sys.argv
OLD = "--old" in sys.argv
LOCK = threading.Lock()

CATEGORIES = [
    {"id": "c0000000-0000-4000-8000-000000000001", "name": "Dinner", "slug": "dinner"},
    {"id": "c0000000-0000-4000-8000-000000000002", "name": "Baking", "slug": "baking"},
    {"id": "c0000000-0000-4000-8000-000000000003", "name": "Breakfast", "slug": "breakfast"},
]
CAT = {c["slug"]: c for c in CATEGORIES}


def unit(name, plural=None, abbr="", use=False):
    return {"id": None, "name": name, "pluralName": plural, "abbreviation": abbr, "useAbbreviation": use}


def food(name, plural=None):
    return {"id": None, "name": name, "pluralName": plural}


def recipe(n, slug, name, cats=(), **more):
    r = {
        "id": "a0000000-0000-4000-8000-%012d" % n, "slug": slug, "name": name, "description": "",
        "recipeServings": 0, "recipeYieldQuantity": 0, "recipeYield": None,
        "totalTime": None, "prepTime": None, "performTime": None, "rating": None, "orgURL": None,
        "recipeCategory": [CAT[c] for c in cats], "tags": [], "tools": [],
        "createdAt": "2026-01-%02dT10:00:00" % (1 + n % 28), "order": n,
        "recipeIngredient": [], "recipeInstructions": [], "notes": [],
    }
    r.update(more)
    return r


# A 300 x 200 WebP of a pie on a table (made once with Pillow), base64.
PICTURE_WEBP = (
    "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"
)


def picture(kind=None):
    """A recipe's picture: a small WebP (a pie on a table, PICTURE_WEBP: kept here as bytes,
    so the mock needs no imaging library); `kind`
    "html": a sign-in page instead, "big": more than a picture may be."""
    if kind == "html":
        return b"<html><body>Sign in</body></html>"
    if kind == "big":
        return b"RIFF\x00\x00\x00\x00WEBP" + b"\x00" * (3 * 1024 * 1024)
    import base64
    return base64.b64decode(PICTURE_WEBP)


def initial():
    recipes = [
        recipe(101, "apple-pie", "Apple pie", ["baking"], description="A **classic** pie with a butter crust.",
               recipeServings=8, totalTime="1 hour 20 minutes", prepTime="30 minutes", performTime="50 minutes", rating=5,
               orgURL="https://recipes.example.com/apple-pie", image="Ab12",
               recipeIngredient=[
                   {"title": "Crust", "quantity": 2.5, "unit": unit("cup", "cups"), "food": food("flour"), "note": "sifted",
                    "display": "2 ½ cups flour, sifted"},
                   {"quantity": 1, "unit": unit("cup", "cups"), "food": food("butter"), "note": "cold", "display": "1 cup butter, cold"},
                   {"title": "Filling", "quantity": 6, "unit": None, "food": food("apple", "apples"), "note": "peeled and sliced", "display": ""},
                   {"quantity": 0.75, "unit": unit("cup", "cups"), "food": food("sugar"), "note": "",
                    "display": "<sup>3</sup>⁄<sub>4</sub> cup sugar"},
                   {"quantity": 2, "unit": unit("teaspoon", "teaspoons", "tsp", True), "food": food("cinnamon"), "note": "", "display": ""},
                   {"quantity": 0, "unit": None, "food": None, "note": "a pinch of salt", "display": ""},
               ],
               recipeInstructions=[
                   {"title": "Crust", "text": "Rub the butter into the flour, add **cold water** and rest the dough for 30 minutes."},
                   {"title": "", "text": "Roll out half and line the dish."},
                   {"title": "Filling", "text": "Toss the apples with the sugar and cinnamon."},
                   {"title": "", "text": "Fill, cover with the rest of the dough and bake at 190 °C for 50 minutes.\n\nSee [the notes](https://recipes.example.com/notes)."},
               ],
               notes=[{"title": "Apples", "text": "Tart ones keep their shape."}, {"title": "", "text": "Good cold the next day."}]),
        recipe(102, "banana-bread", "Banana bread", ["baking", "breakfast"], description="Uses up brown bananas.",
               recipeYieldQuantity=1, recipeYield="loaf", totalTime="PT1H5M",
               recipeIngredient=[{"quantity": 3, "unit": None, "food": food("banana", "bananas"), "note": "ripe", "display": "3 bananas, ripe"}],
               recipeInstructions=[{"title": "", "text": "Mash, mix, bake for an hour."}]),
        recipe(103, "chili", "Chili", ["dinner"], description="", recipeServings=6, totalTime="2 hours",
               recipeIngredient=[{"quantity": 2, "unit": unit("can", "cans"), "food": food("bean", "beans"), "note": "", "display": "2 cans beans"}],
               recipeInstructions=[{"title": "", "text": "Simmer for two hours."}]),
        recipe(104, "empty-idea", "Empty idea"),
    ]
    for i in range(1, 57):
        recipes.append(recipe(i, "weeknight-%02d" % i, "Weeknight dinner %02d" % i, ["dinner"], totalTime="30 minutes"))
    return recipes


STATE = {"recipes": initial(), "log": [], "offline": False, "tokens": {}, "sessions": {}, "pending": {}, "next_id": 1, "sso": [],
         "imports": [], "patches": [], "no_assets": False, "ai": "on", "drawn": [], "assets": []}


def new_recipe(name, **more):
    """A recipe made through the API: its slug from its name, unlike any other."""
    base = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "recipe"
    slug, n = base, 1
    while any(r["slug"] == slug for r in STATE["recipes"]):
        slug = "%s-%d" % (base, n)
        n += 1
    r = recipe(900 + len(STATE["recipes"]), slug, name, **more)
    STATE["recipes"].append(r)
    return r

USER = {"id": "b0000000-0000-4000-8000-000000000001", "username": "sam", "fullName": "Sam Example",
        "email": "sam@example.com", "group": "Home", "household": "Family", "admin": False}


def b64url(raw):
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def summary(r):
    keep = ("id", "slug", "name", "description", "recipeServings", "recipeYieldQuantity", "recipeYield", "totalTime",
            "prepTime", "performTime", "rating", "orgURL", "recipeCategory", "tags", "tools")
    return {k: r[k] for k in keep}


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body, ctype="application/json"):
        raw = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def who(self):
        """What the request's token is: "api" (TOKEN or one made here), "session", or None."""
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Bearer "):
            return None
        t = auth[7:]
        if t == TOKEN or t in [v["token"] for v in STATE["tokens"].values()]:
            return "api"
        if t in STATE["sessions"]:
            return "session"
        return None

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            return json.loads(raw.decode() or "{}")
        except ValueError:
            return {}

    def form(self):
        """A multipart/form-data body: [{name, filename, type, data}]."""
        ctype = self.headers.get("Content-Type", "")
        m = re.search(r"boundary=([^;]+)", ctype)
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        if not ctype.startswith("multipart/form-data") or not m:
            return []
        out = []
        for chunk in raw.split(b"--" + m.group(1).encode())[1:]:
            if chunk.startswith(b"--"):
                break
            head, _sep, data = chunk.partition(b"\r\n\r\n")
            head = head.decode("utf-8", "replace")
            name = re.search(r'name="([^"]*)"', head)
            fn = re.search(r'filename="([^"]*)"', head)
            ty = re.search(r"Content-Type: *(\S+)", head)
            out.append({"name": name.group(1) if name else "", "filename": fn.group(1) if fn else None,
                        "type": ty.group(1) if ty else None, "data": data[:-2] if data.endswith(b"\r\n") else data})
        return out

    def handle_all(self, method):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        with LOCK:
            # test helpers
            if u.path == "/__state":
                return self.send(200, {"log": STATE["log"], "sso": STATE["sso"], "sessions": len(STATE["sessions"]),
                                       "imports": STATE["imports"], "patches": STATE["patches"],
                                       "drawn": STATE["drawn"], "assets": STATE["assets"],
                                       "tokens": [{"id": k, "name": v["name"]} for k, v in sorted(STATE["tokens"].items())],
                                       "pictures": STATE.get("pictures", 0),
                                       "recipes": len(STATE["recipes"])})
            if u.path == "/__reset":
                STATE.update({"recipes": initial(), "log": [], "offline": False, "tokens": {}, "sessions": {}, "pending": {},
                              "next_id": 1, "sso": [], "imports": [], "patches": [], "readonly": False, "no_patch": False,
                              "no_assets": False, "ai": "on", "drawn": [], "assets": [], "pictures": 0, "picture": None})
                return self.send(200, {})
            if u.path == "/__offline":
                STATE["offline"] = q.get("on", ["1"])[0] == "1"
                return self.send(200, {})
            if u.path == "/__set":
                for k in ("readonly", "no_patch", "no_assets"):
                    if k in q:
                        STATE[k] = q[k][0] == "1"
                return self.send(200, {})
            if u.path == "/__picture":
                # what a recipe's picture answers with: ?kind=html|big, or none for the picture
                STATE["picture"] = q.get("kind", [None])[0]
                return self.send(200, {})
            if u.path == "/__ai":
                STATE["ai"] = q.get("mode", ["on"])[0]
                return self.send(200, {})
            if u.path == "/__recipe":
                for r in STATE["recipes"]:
                    if r["slug"] == q.get("slug", [""])[0]:
                        return self.send(200, r)
                return self.send(404, {})
            if u.path == "/__rename":
                for r in STATE["recipes"]:
                    if r["slug"] == q.get("slug", [""])[0]:
                        r["name"] = q.get("name", [""])[0]
                return self.send(200, {})
            if STATE["offline"]:
                return self.send(503, {"detail": "offline"})
            STATE["log"].append(method + " " + self.path.split("?")[0] + (" auth" if self.headers.get("Authorization") else ""))

            # the identity provider (an app sends the browser here)
            if u.path == "/idp/authorize" and method == "GET":
                need = ("response_type", "client_id", "redirect_uri", "scope", "code_challenge", "code_challenge_method", "state", "nonce")
                if any(k not in q for k in need) or q["code_challenge_method"][0] != "S256" or q["client_id"][0] != "mealie-web":
                    return self.send(400, {"error": "invalid_request"})
                code = "code-%d" % (len(STATE["pending"]) + 1)
                STATE["pending"][code] = {"challenge": q["code_challenge"][0], "redirect_uri": q["redirect_uri"][0], "nonce": q["nonce"][0]}
                STATE["sso"].append({"redirect_uri": q["redirect_uri"][0], "scope": q["scope"][0]})
                return self.send(200, {"code": code, "state": q["state"][0]})

            if u.path == "/api/app/about" and method == "GET":
                return self.send(200, {"production": True, "version": "v3.9.2", "demoStatus": False, "allowSignup": False,
                                       "allowPasswordLogin": True, "enableOidc": not NO_OIDC, "oidcRedirect": False,
                                       "oidcProviderName": "Example ID", "tokenTime": 48})
            if u.path == "/api/auth/oauth/native/config" and method == "GET":
                if OLD or NO_OIDC:
                    return self.send(404, {"detail": "Not Found" if OLD else "OIDC is not configured"})
                return self.send(200, {"authorization_endpoint": "http://127.0.0.1:%d/idp/authorize" % self.server.server_address[1],
                                       "client_id": "mealie-web", "scope": "openid email profile"})
            if u.path == "/api/auth/oauth/native/token" and method == "POST":
                if OLD or NO_OIDC:
                    return self.send(404, {"detail": "Not Found"})
                b = self.body()
                p = STATE["pending"].pop(b.get("code") or "", None)
                ok = (p is not None and b.get("redirect_uri") == p["redirect_uri"] and b.get("nonce") == p["nonce"]
                      and b64url(hashlib.sha256(str(b.get("code_verifier") or "").encode()).digest()) == p["challenge"])
                if not ok:
                    return self.send(401, {"detail": "Unauthorized"})
                t = "session-%d" % (len(STATE["sessions"]) + 1)
                STATE["sessions"][t] = True
                return self.send(200, {"access_token": t, "token_type": "bearer", "expires_in": 172800})

            # everything below needs a token
            kind = self.who()
            if not kind:
                return self.send(401, {"detail": "Could not validate credentials"})
            if u.path == "/api/users/self" and method == "GET":
                return self.send(200, USER)
            if u.path == "/api/users/api-tokens" and method == "POST":
                b = self.body()
                if not b.get("name"):
                    return self.send(422, {"detail": "name"})
                i = STATE["next_id"]
                STATE["next_id"] += 1
                STATE["tokens"][i] = {"name": b["name"], "token": "made-token-%d" % i}
                return self.send(201, {"name": b["name"], "id": i, "createdAt": "2026-11-24T12:00:00", "token": "made-token-%d" % i})
            if u.path.startswith("/api/users/api-tokens/") and method == "DELETE":
                try:
                    i = int(u.path.rsplit("/", 1)[1])
                except ValueError:
                    return self.send(422, {"detail": "id"})
                if i not in STATE["tokens"]:
                    return self.send(404, {"detail": "no such token"})
                gone = STATE["tokens"].pop(i)
                return self.send(200, {"tokenDelete": gone["name"]})
            if u.path == "/api/groups/self" and method == "GET":
                g = {"id": "g0000000-0000-4000-8000-000000000001", "name": "Home", "slug": "home", "preferences": {}}
                if STATE["ai"] != "none":
                    on = STATE["ai"] != "off"
                    g["aiProviderSettings"] = {"defaultProviderId": "p1" if on else None, "audioProviderId": None, "imageProviderId": None,
                                               "enrichNonAiImports": False, "providers": [], "aiEnabled": on,
                                               "audioProviderEnabled": False, "imageProviderEnabled": False, "enrichNonAiImportsEnabled": False}
                return self.send(200, g)
            if u.path in ("/api/recipes/create/ai", "/api/recipes/create/image") and method == "POST":
                if u.path.endswith("/ai") and STATE["ai"] == "old":
                    return self.send(404, {"detail": "Not Found"})
                if STATE.get("readonly"):
                    return self.send(403, {"detail": "You do not have permission to create recipes."})
                parts = self.form()
                images = [p for p in parts if p["name"] == "images" and p.get("filename")]
                documents = [p for p in parts if p["name"] == "documents" and p.get("filename")]
                content = next((p["data"].decode() for p in parts if p["name"] == "content" and not p.get("filename")), None)
                STATE["drawn"].append({"path": u.path, "content": content,
                                       "images": [{"filename": p["filename"], "type": p["type"], "png": p["data"][:8] == b"\x89PNG\r\n\x1a\n",
                                                   "bytes": len(p["data"])} for p in images],
                                       "documents": [{"filename": p["filename"], "type": p["type"], "pdf": p["data"][:5] == b"%PDF-",
                                                      "bytes": len(p["data"])} for p in documents]})
                if u.path.endswith("/image") and not images:
                    return self.send(422, {"detail": "images"})
                if not images and not documents and not content:
                    return self.send(400, {"detail": {"message": "No content, images, URL, or documents were provided", "error": True}})
                if STATE["ai"] == "off":
                    return self.send(400, {"detail": {"message": "AI is not enabled for this group", "error": True}})
                if STATE["ai"] == "fail":
                    return self.send(400, {"detail": {"message": "Unable to parse recipe from images", "error": True}})
                r = new_recipe("Drawn pancakes", description="Read from a drawing.", recipeServings=2,
                               recipeIngredient=[{"quantity": 1, "unit": None, "food": food("egg", "eggs"), "note": "", "display": "1 egg"}],
                               recipeInstructions=[{"title": "", "text": "Whisk and fry."}])
                return self.send(201, r["slug"])
            if u.path.startswith("/api/recipes/") and u.path.endswith("/assets") and method == "POST":
                slug = unquote(u.path[len("/api/recipes/"):-len("/assets")])
                if STATE.get("no_assets"):
                    return self.send(500, {"detail": "boom"})
                f = {p["name"]: p for p in self.form()}
                if not all(k in f for k in ("name", "icon", "extension", "file")):
                    return self.send(422, {"detail": "fields"})
                for r in STATE["recipes"]:
                    if r["slug"] == slug:
                        a = {"name": f["name"]["data"].decode(), "icon": f["icon"]["data"].decode(),
                             "fileName": re.sub(r"[^a-z0-9]+", "-", f["name"]["data"].decode().lower()).strip("-") + "." + f["extension"]["data"].decode()}
                        r.setdefault("assets", []).append(a)
                        STATE["assets"].append(dict(a, slug=slug, extension=f["extension"]["data"].decode(),
                                                    png=f["file"]["data"][:8] == b"\x89PNG\r\n\x1a\n", pdf=f["file"]["data"][:5] == b"%PDF-",
                                                    bytes=len(f["file"]["data"])))
                        return self.send(200, a)
                return self.send(404, {"detail": "no such recipe"})
            if u.path == "/api/organizers/categories" and method == "GET":
                return self.send(200, {"page": 1, "per_page": -1, "total": len(CATEGORIES), "total_pages": 1,
                                       "items": CATEGORIES, "next": None, "previous": None})
            if u.path == "/api/recipes" and method == "POST":
                if STATE.get("readonly"):
                    return self.send(403, {"detail": "You do not have permission to create recipes."})
                b = self.body()
                name = (b.get("name") or "").strip()
                if not name:
                    return self.send(422, {"detail": "name"})
                return self.send(201, new_recipe(name)["slug"])
            if u.path == "/api/recipes/create/url" and method == "POST":
                if STATE.get("readonly"):
                    return self.send(403, {"detail": "You do not have permission to create recipes."})
                b = self.body()
                url = b.get("url") or ""
                STATE["imports"].append({k: v for k, v in b.items() if k != "url"})
                if "nothing" in url or not url.startswith("http"):
                    return self.send(400, {"detail": {"message": "No recipe data found", "error": True}})
                r = new_recipe("Imported soup", orgURL=url, description="Read from a web page.", recipeServings=4,
                               recipeIngredient=[{"quantity": 2, "unit": None, "food": food("leek", "leeks"), "note": "", "display": "2 leeks"}],
                               recipeInstructions=[{"title": "", "text": "Simmer."}])
                return self.send(201, r["slug"])
            if u.path.startswith("/api/recipes/") and method == "PATCH":
                slug = unquote(u.path[len("/api/recipes/"):])
                b = self.body()
                if STATE.get("no_patch"):
                    return self.send(500, {"detail": "boom"})
                for r in STATE["recipes"]:
                    if r["slug"] == slug:
                        for ing in b.get("recipeIngredient") or []:
                            if not isinstance(ing.get("note", ""), str):
                                return self.send(422, {"detail": "note"})
                        for st in b.get("recipeInstructions") or []:
                            if not isinstance(st.get("text"), str):
                                return self.send(422, {"detail": "text"})
                        for c in b.get("recipeCategory") or []:
                            if not all(c.get(k) for k in ("id", "name", "slug")):
                                return self.send(422, {"detail": "category"})
                        for k in ("description", "recipeIngredient", "recipeInstructions", "recipeCategory"):
                            if k in b:
                                r[k] = b[k]
                        STATE["patches"].append({"slug": slug, "keys": sorted(b.keys())})
                        return self.send(200, r)
                return self.send(404, {"detail": "no such recipe"})
            if u.path == "/api/recipes" and method == "GET":
                items = list(STATE["recipes"])
                search = (q.get("search", [""])[0] or "").lower()
                if search:
                    def hit(r):
                        text = r["name"] + " " + (r["description"] or "") + " " + " ".join(
                            ((i.get("food") or {}).get("name") or "") + " " + (i.get("note") or "") for i in r["recipeIngredient"])
                        return search in text.lower()
                    items = [r for r in items if hit(r)]
                for c in q.get("categories", []):
                    items = [r for r in items if any(c in (k["id"], k["slug"]) for k in r["recipeCategory"])]
                order, direction = q.get("orderBy", ["created_at"])[0], q.get("orderDirection", ["desc"])[0]
                if order == "name":
                    items.sort(key=lambda r: r["name"].lower(), reverse=direction == "desc")
                else:
                    items.sort(key=lambda r: r["order"], reverse=direction == "desc")
                page, per = int(q.get("page", ["1"])[0]), int(q.get("perPage", ["50"])[0])
                total = len(items)
                pages = max(1, -(-total // per)) if per > 0 else 1
                part = items if per <= 0 else items[(page - 1) * per:page * per]
                return self.send(200, {"page": page, "per_page": per, "total": total, "total_pages": pages,
                                       "items": [summary(r) for r in part], "next": None, "previous": None})
            if u.path.startswith("/api/media/recipes/") and method == "GET":
                # a recipe's picture (Mealie's small one): only for a recipe that has one
                rid, _images, name = (u.path[len("/api/media/recipes/"):].split("/") + ["", ""])[:3]
                for r in STATE["recipes"]:
                    if r["id"] == rid and r.get("image") and name == "min-original.webp":
                        STATE["pictures"] = STATE.get("pictures", 0) + 1
                        return self.send(200, picture(STATE.get("picture")), "image/webp")
                return self.send(404, {"detail": "no such picture"})
            if u.path.startswith("/api/recipes/") and method == "GET":
                slug = unquote(u.path[len("/api/recipes/"):])
                for r in STATE["recipes"]:
                    if r["slug"] == slug:
                        return self.send(200, r)
                return self.send(404, {"detail": "no such recipe"})
            return self.send(404, {"detail": "Not Found"})

    def do_GET(self):
        self.handle_all("GET")

    def do_POST(self):
        self.handle_all("POST")

    def do_DELETE(self):
        self.handle_all("DELETE")

    def do_PATCH(self):
        self.handle_all("PATCH")


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    print("mock Mealie on", srv.server_address[1], flush=True)
    srv.serve_forever()
