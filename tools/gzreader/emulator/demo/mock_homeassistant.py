"""A small Home Assistant for the House tab's tests and the emulator.

Mirrors the parts of Home Assistant's REST API GZreader uses:
  GET   /api/                      {"message": "API running."}
  GET   /api/config                location_name, version, unit_system
  GET   /api/states                every state
  GET   /api/states/<entity_id>    one state (the room sensor)
  POST  /api/template              {template}: GZreader's House template only
                                   (marked gzreader-house-v1), answered from
                                   the states below as Home Assistant would
                                   render it; 401 with --no-admin (a token
                                   that isn't an administrator's)
  POST  /api/services/<d>/<s>      {entity_id, brightness_pct, temperature}:
                                   the states it changed; a media player's
                                   answer has none (as Home Assistant's: the
                                   player changes afterwards)
  POST  /api/services/music_assistant/get_library?return_response
  POST  /api/services/music_assistant/search?return_response
                                   {"changed_states": [], "service_response":
                                   {…}} from LIBRARY below
  POST  /api/template              {template} marked gzreader-scents-v1: the
                                   Scents' picks and rooms (render_scents)
  POST  /api/services/todo/get_items?return_response
                                   the to-do lists below (TODO), by entity
  POST  /api/services/todo/update_item, add_item: change them
  HEAD  /local/community/homeassistant_cards/fragrance-cards.js
                                   200 while the Fragrance Cards are "installed"
                                   (POST /__cards?on=0 takes them off), 404 else
  script.turn_on of the fragrance scripts, select/input_select
  select_option, input_button press, switch/light on/off for the Scents'
  entities (SC): recorded in the log, changing SC
Sign-in: "Authorization: Bearer <token>" (TOKEN below).

  python3 -I mock_homeassistant.py PORT [--no-admin]

The house is the mockup's: a living room (with a Music Assistant speaker and
a TV), a kitchen, outside, a switch in no room and three scenes. Test helpers: GET /__state (states and the request
log), POST /__reset, POST /__offline?on=1, POST /__set?id=<entity>&state=<s>.
"""
import copy, json, os, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

TOKEN = "ha-test-token"
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 0
NO_ADMIN = "--no-admin" in sys.argv
LOCK = threading.Lock()

AREAS = [
    ("living_room", "Living room", ["light.living_room_ceiling", "light.floor_lamp", "climate.thermostat",
                                    "sensor.living_room_temperature", "sensor.living_room_power",
                                    "media_player.living_room_speaker", "media_player.living_room_tv"]),
    ("kitchen", "Kitchen", ["light.under_cabinet", "switch.kettle"]),
    ("outside", "Outside", ["light.porch", "lock.front_door", "cover.garage_door", "binary_sensor.back_door"]),
    ("attic", "Attic", []),
]


def initial():
    def st(eid, state, **attrs):
        return {"entity_id": eid, "state": state, "attributes": attrs,
                "last_changed": "2026-11-12T10:00:00+00:00", "last_updated": "2026-11-12T10:00:00+00:00"}
    return [
        st("light.living_room_ceiling", "on", friendly_name="Living room Ceiling light", brightness=204,
           supported_color_modes=["brightness"]),
        st("light.floor_lamp", "off", friendly_name="Floor lamp", supported_color_modes=["onoff"]),
        st("climate.thermostat", "heat", friendly_name="Thermostat", current_temperature=20.5, temperature=21,
           hvac_action="heating", min_temp=7, max_temp=35, target_temp_step=0.5, hvac_modes=["off", "heat", "cool", "dry"]),
        st("sensor.living_room_temperature", "20.5", friendly_name="Living room Temperature",
           device_class="temperature", unit_of_measurement="°C"),
        st("sensor.living_room_power", "120", friendly_name="Living room Power", device_class="power",
           unit_of_measurement="W"),
        st("media_player.living_room_speaker", "paused", friendly_name="Living room Speaker", device_class="speaker",
           volume_level=0.3, is_volume_muted=False, shuffle=False, repeat="off", media_title="Blue in Green",
           media_artist="Example Quartet", app_id="music_assistant", supported_features=8322623),
        st("media_player.living_room_tv", "off", friendly_name="TV", device_class="tv", supported_features=384),
        st("light.under_cabinet", "off", friendly_name="Kitchen Under-cabinet lights",
           supported_color_modes=["hs", "color_temp"]),
        st("switch.kettle", "off", friendly_name="Kettle"),
        st("light.porch", "on", friendly_name="Porch light", supported_color_modes=["onoff"]),
        st("lock.front_door", "locked", friendly_name="Front door"),
        st("cover.garage_door", "closed", friendly_name="Garage door", device_class="garage", current_position=0),
        st("binary_sensor.back_door", "off", friendly_name="Back door", device_class="door"),
        st("switch.coffee_maker", "off", friendly_name="Coffee maker"),
        st("automation.morning", "on", friendly_name="Morning"),
        # (a room sensor, for the board's featured room following you: its state is a room's name)
        st("sensor.phone_room", "Living room", friendly_name="Phone room"),
        st("scene.goodnight", "2026-11-11T22:00:00+00:00", friendly_name="Goodnight"),
        st("scene.leaving", "unknown", friendly_name="Leaving"),
        st("scene.movie", "unknown", friendly_name="Movie"),
    ]


STATE = {"states": initial(), "log": [], "offline": False, "cards": True}

C = {"light", "switch", "fan", "input_boolean", "climate", "lock", "cover", "script", "media_player"}
MA_ENTRY = "ma-entry-1"
LIBRARY = {
    "playlist": [{"name": "Evening", "uri": "library://playlist/1", "media_type": "playlist", "owner": "Home"},
                 {"name": "Morning", "uri": "library://playlist/2", "media_type": "playlist", "owner": "Home"}],
    "album": [{"name": "Kind of Example", "uri": "library://album/7", "media_type": "album", "version": "Remastered",
               "artists": [{"name": "Example Quartet"}]}],
    "artist": [{"name": "Example Quartet", "uri": "library://artist/3", "media_type": "artist"}],
    "radio": [],
    "track": [{"name": "Blue in Green", "uri": "library://track/9", "media_type": "track",
               "artists": [{"name": "Example Quartet"}]}],
}
if os.environ.get("GZ_HA_DEMO_MUSIC"):
    # a fuller library, for looking at Music Assistant's lists (the tours; the tests use the small one)
    def many(kind, names, by=None):
        return [dict({"name": n, "uri": "library://%s/%d" % (kind, 100 + i), "media_type": kind},
                     **({"artists": [{"name": by[i % len(by)]}]} if by else {})) for i, n in enumerate(names)]
    LIBRARY["radio"] = many("radio", ["Example FM", "Jazz Around the Clock", "Classic Rock Radio", "Coffee House Radio", "Deep Forest Radio",
                                      "Dinner Party Radio", "Lofi Sleep Radio", "News and Talk", "Sunday Baroque", "The Corner 106.1",
                                      "Reggae Roots", "World Service"])
    LIBRARY["playlist"] += many("playlist", ["Cooking", "Long drive", "Rainy day", "Workout", "Sunday morning"])
    LIBRARY["album"] += many("album", ["Blue Hour", "Northern Lights", "Paper Boats", "Second Sight", "The Long Way Round"],
                             ["Example Quartet", "The Placeholders", "Ada Sample"])
    LIBRARY["artist"] += many("artist", ["The Placeholders", "Ada Sample", "Lorem Trio"])
NAMES = {i["uri"]: i for items in LIBRARY.values() for i in items}


def scents_initial():
    """The Scents: to-do lists (one item per scent) and the entities the
    template reads, kept apart from STATE so the House tab's tests don't
    see them."""
    def item(uid, summary, desc, status="needs_action"):
        return {"uid": uid, "summary": summary, "description": desc, "status": status}
    todo = {
        "todo.fragrances": [
            item("p1", "Cedar Smoke", "Brand: Example House\nType: Eau de parfum\nStars: 4/5\nLast used: 2026-11-20\n"
                 "Parfumo: https://parfumo.example.com/Perfumes/Cedar_Smoke\nImage: /local/parfumo/cedar-smoke.jpg\nAccords: Woody, Smoky, Spicy\nNotes: Cedar, Birch tar, Pepper\n"
                 "Parfumo score: 7.5/10\nLongevity: 7.8/10\nSillage: 6.1/10\nSeason votes: Winter 40%, Fall 39%, Spring 15%, Summer 5%\n"
                 "Occasion votes: Evening 30%, Leisure 25%\nInspired by: A Famous Fireplace"),
            item("p2", "Sea Glass Mist", "Brand: Example Body\nType: Body mist\nStars: unrated\nLast used: unknown\n"
                 "Parfumo: https://parfumo.example.com/Perfumes/Sea_Glass\nAccords: Aquatic, Fresh, Citrus\nParfumo score: ?/10"),
            item("p3", "Vanilla Oak", "Brand: Example House\nType: Eau de parfum\nStars: unrated\nLast used: unknown\nAccords: Sweet, Woody\nLiked: 1"),
            item("p4", "Old Rose", "Brand: Example House\nStars: 3/5\nAccords: Floral", "completed"),
        ],
        "todo.pura_pods": [
            item("q1", "Apple Cider", "Brand: Example Pods\nCategory: Spice\nPods: 1\nPod level: 40%\nStars: unrated\nNotes: Top: apple; Base: musk\nFeels: Warm, cosy"),
            item("q2", "Sea Salt", "Category: Fresh\nPods: 2 (1 open)\nPod level: 100%\nStars: 5/5"),
            item("q3", "Holiday Fir", "Category: Woods\nPods: 0\nPod level: 100%\nCar refills: 1"),
        ],
        "todo.scentsy_bars": [
            item("r1", "Desert Night", "Category: Woods\nBars: 1\nStars: 4/5"),
        ],
        "todo.candles": [
            item("c1", "Balsam", "Category: Woods\nCandles: 1"),
        ],
        "todo.groceries": [item("g1", "Milk", "")],
    }
    sc = {
        "input_text.wear_suggestion_day": "Cedar Smoke (93) — smoky woods for a cold, wet day 🌲",
        "input_text.wear_suggestion_evening": "Vanilla Oak (88) — warm and sweet for a night in",
        "input_text.wear_scores": "Cedar Smoke 93 · Vanilla Oak 88 · Sea Glass Mist 61",
        "input_text.scent_suggestion_whole_home": "Rainy woods: Main: Apple Cider · Bed: Desert Night",
        "input_text.scent_suggestion_main_room": "Pura: slot 1 Apple Cider, medium (80) — apple and spice for a grey day",
        "input_text.scent_scores_main_room": "Apple Cider 80 · Sea Salt 61",
        "input_text.scent_suggestion_bedroom": "Scentsy: Desert Night (90) — calm clay and sandalwood",
        "input_text.scent_scores_bedroom": "Desert Night 90",
        "select.main_room_diffuser_fragrance": "off",
        "select.main_room_diffuser_intensity": "off",
        "sensor.main_room_diffuser_slot_1_fragrance": "Apple Cider",
        "sensor.main_room_diffuser_slot_1_fragrance_remaining": "40.0",
        "sensor.main_room_diffuser_slot_2_fragrance": "Sea Salt",
        "sensor.main_room_diffuser_slot_2_fragrance_remaining": "90.0",
        "input_select.main_room_scentsy_bar": "None",
        "input_select.bedroom_scentsy_bar": "Desert Night",
        "switch.bedroom_scentsy": "off",
        "input_select.kitchen_candle": "Balsam",
        "input_text.scent_suggestion_office": "Pura: slot 2 🆕Sea Salt, medium (77) — a clean, bright office for a grey morning",
        "select.office_diffuser_fragrance": "slot_2",
        "select.office_diffuser_intensity": "medium",
        "sensor.office_diffuser_slot_1_fragrance": "Apple Cider",
        "sensor.office_diffuser_slot_1_fragrance_remaining": "12.0",
        "sensor.office_diffuser_slot_2_fragrance": "Sea Salt",
        "sensor.office_diffuser_slot_2_fragrance_remaining": "64.0",
        "input_text.scent_suggestion_bathroom": "Scentsy: Desert Night (70) — already warming",
        "input_select.bathroom_scentsy_bar": "Desert Night",
        "switch.bathroom_scentsy": "on",
        "light.candle_warmer_lamp": "off",
    }
    return {"todo": todo, "sc": sc}


SCENTS = scents_initial()


def tiny_png(w=24, h=40):
    """A small grey bottle-ish picture (PNG), for /local/… (Parfumo's pictures)."""
    import struct, zlib
    rows = b""
    for y in range(h):
        row = b"\x00"
        for x in range(w):
            inside = 6 <= x < w - 6 and (y >= 12 or 9 <= x < w - 9)
            row += bytes([90 if inside else 255])
        rows += row
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
SCENT_SCRIPTS = {"script.fragrance_feedback", "script.scent_feedback", "script.scent_apply_suggestion"}


def render_scents():
    sc = SCENTS["sc"]
    def st(eid):
        return {"i": eid, "s": sc[eid], "lc": "2026-11-29T13:40:02.879801+00:00", "n": eid} if eid in sc else None
    rooms = []
    for k in ("main_room", "office", "bedroom", "bathroom"):
        if ("input_text.scent_suggestion_" + k) not in sc:
            continue
        p = "select.%s_diffuser_fragrance" % k
        pura = None
        if p in sc:
            pura = {"i": p, "s": sc[p], "o": ["off", "slot_1", "slot_2"], "in": sc.get("select.%s_diffuser_intensity" % k),
                    "io": ["off", "gentle", "medium", "strong"],
                    "b": [{"n": sc.get("sensor.%s_diffuser_slot_%d_fragrance" % (k, n), "unknown"),
                           "r": sc.get("sensor.%s_diffuser_slot_%d_fragrance_remaining" % (k, n), "unknown"),
                           "p": "/local/pura/%s-%d.png?v=2" % (k, n), "c": ["#646B51", "#3D3E4D"][n - 1]} for n in (1, 2)]}
        warm = [st("switch.%s_scentsy" % k)] if ("switch.%s_scentsy" % k) in sc else []
        rooms.append({"k": k, "n": k.replace("_", " ").title(), "s": sc["input_text.scent_suggestion_" + k],
                      "lc": "2026-11-29T11:30:03+00:00", "sc": sc.get("input_text.scent_scores_" + k, "unknown"),
                      "pura": pura, "bar": st("input_select.%s_scentsy_bar" % k), "warm": warm,
                      "candle": None, "lamp": "light.candle_warmer_lamp" if k == "main_room" else None})
    return json.dumps({"v": 1, "lists": [{"i": i, "n": i.split(".")[1].replace("_", " ").title()} for i in SCENTS["todo"]],
                       "day": st("input_text.wear_suggestion_day"), "evening": st("input_text.wear_suggestion_evening"),
                       "scores": st("input_text.wear_scores"), "wear_refresh": "input_button.refresh_wear_suggestion",
                       "home_refresh": "input_button.refresh_scent_suggestions", "whole": st("input_text.scent_suggestion_whole_home"),
                       "scripts": [x.split(".")[1] for x in sorted(SCENT_SCRIPTS)], "candles": ["input_select.kitchen_candle"],
                       "lamps": ["light.candle_warmer_lamp"], "rooms": rooms}, ensure_ascii=False)


def scents_call(domain, service, data):
    """A Scents service: the states it changed ([]), or None (not one of them)."""
    todo, sc = SCENTS["todo"], SCENTS["sc"]
    eid = data.get("entity_id")
    if domain == "todo" and service == "update_item" and eid in todo:
        for it in todo[eid]:
            if it["uid"] == data.get("item") or it["summary"] == data.get("item"):
                if "description" in data:
                    it["description"] = data["description"]
                if "status" in data:
                    it["status"] = data["status"]
                return []
        return None
    if domain == "todo" and service == "add_item" and eid in todo:
        todo[eid].append({"uid": "n%d" % (len(todo[eid]) + 1), "summary": data.get("item"),
                          "description": data.get("description", ""), "status": "needs_action"})
        return []
    if domain == "script" and service == "turn_on" and eid in SCENT_SCRIPTS:
        return []
    if domain == "input_button" and service == "press" and eid in ("input_button.refresh_wear_suggestion", "input_button.refresh_scent_suggestions"):
        return []
    ids = eid if isinstance(eid, list) else [eid]
    if not ids or not all(isinstance(i, str) and i in sc for i in ids):
        return None
    for i in ids:
        if service == "select_option" and domain in ("select", "input_select"):
            sc[i] = data.get("option")
        elif service in ("turn_on", "turn_off", "toggle") and domain in ("switch", "light"):
            sc[i] = {"turn_on": "on", "turn_off": "off", "toggle": "off" if sc[i] == "on" else "on"}[service]
        else:
            return None
    return []
SC = {"temperature", "humidity"}
BC = {"door", "window", "garage_door", "opening", "lock"}


def by_id(eid):
    for s in STATE["states"]:
        if s["entity_id"] == eid:
            return s
    return None


def area_of(eid):
    for aid, _name, ids in AREAS:
        if eid in ids:
            return aid
    return None


def shown(s):
    d = s["entity_id"].split(".")[0]
    dc = s["attributes"].get("device_class")
    return d in C or (d == "sensor" and dc in SC) or (d == "binary_sensor" and dc in BC)


def obj(s):
    """One device as the House template renders it."""
    a = s["attributes"]
    if s["entity_id"].startswith("media_player."):
        return {"i": s["entity_id"], "s": s["state"], "n": a.get("friendly_name", s["entity_id"]),
                "c": a.get("device_class"), "v": a.get("volume_level"), "mu": a.get("is_volume_muted"),
                "sh": a.get("shuffle"), "rp": a.get("repeat"), "mt": a.get("media_title"),
                "ar": a.get("media_artist"), "sf": a.get("supported_features"), "ap": a.get("app_id"),
                "ce": MA_ENTRY if a.get("app_id") == "music_assistant" else None}
    modes = [m for m in (a.get("supported_color_modes") or []) if m not in ("onoff", "unknown")]
    return {"i": s["entity_id"], "s": s["state"], "n": a.get("friendly_name", s["entity_id"]),
            "b": a.get("brightness"), "d": len(modes) > 0, "u": a.get("unit_of_measurement"),
            "c": a.get("device_class"), "t": a.get("current_temperature"), "g": a.get("temperature"),
            "a": a.get("hvac_action"), "lo": a.get("min_temp"), "hi": a.get("max_temp"),
            "st": a.get("target_temp_step"), "p": a.get("current_position"),
            "rgb": a.get("rgb_color"), "hm": a.get("hvac_modes"),
            "cm": any(m in ("hs", "rgb", "rgbw", "rgbww", "xy") for m in (a.get("supported_color_modes") or []))}


def render_house():
    rooms = []
    for aid, name, ids in AREAS:
        rooms.append({"id": aid, "name": name, "e": [obj(by_id(i)) for i in ids if by_id(i) and shown(by_id(i))]})
    other = [obj(s) for s in STATE["states"]
             if s["entity_id"].split(".")[0] in C - {"script"} and not area_of(s["entity_id"])]
    scenes = [obj(s) for s in STATE["states"] if s["entity_id"].startswith("scene.")]
    return json.dumps({"v": 1, "rooms": rooms, "other": other, "scenes": scenes}, ensure_ascii=False)


def media(s, service, data):
    """A media player's service; False when it isn't one."""
    a = s["attributes"]
    if service == "media_play":
        s["state"] = "playing"
    elif service == "media_pause":
        s["state"] = "paused"
    elif service == "volume_set":
        a["volume_level"] = float(data["volume_level"])
    elif service == "volume_mute":
        a["is_volume_muted"] = bool(data["is_volume_muted"])
    elif service == "shuffle_set":
        a["shuffle"] = bool(data["shuffle"])
    elif service == "repeat_set" and data.get("repeat") in ("off", "all", "one"):
        a["repeat"] = data["repeat"]
    elif service in ("media_next_track", "media_previous_track"):
        a["media_title"] = "Next song" if service == "media_next_track" else "Song before"
    elif service == "turn_on":
        s["state"] = "on"
    elif service == "turn_off":
        s["state"] = "off"
    else:
        return False
    return True


def call(domain, service, data):
    """Run a service; the states it changed, or None (unknown service)."""
    ids = data.get("entity_id")
    if ids is None and domain == "light" and service in ("turn_on", "turn_off") and data.get("area_id"):
        # every light of an area
        ids = [i for aid, _n, lst in AREAS if aid == data["area_id"] for i in lst if i.startswith("light.")]
        if not ids:
            return None
    if domain == "music_assistant" and service == "play_media":
        s = by_id(ids)
        item = NAMES.get(data.get("media_id"))
        if not s or not item or s["attributes"].get("app_id") != "music_assistant" or data.get("enqueue") != "replace":
            return None
        s["state"] = "playing"
        s["attributes"]["media_title"] = item["name"]
        s["attributes"]["media_content_id"] = item["uri"]
        return []
    if domain == "media_player":
        s = by_id(ids)
        return [] if s and ids.startswith("media_player.") and media(s, service, data) else None
    ids = ids if isinstance(ids, list) else [ids]
    changed = []
    for eid in ids:
        s = by_id(eid)
        if not s or not eid.startswith(domain + "."):
            return None
        a = s["attributes"]
        if service == "turn_on" and domain == "scene":
            # Goodnight: every light off
            if eid == "scene.goodnight":
                for l in STATE["states"]:
                    if l["entity_id"].startswith("light.") and l["state"] == "on":
                        l["state"] = "off"
                        l["attributes"].pop("brightness", None)
                        changed.append(l)
            s["state"] = "2026-11-12T22:00:00+00:00"
            changed.append(s)
            continue
        if service == "turn_on" and domain == "script":
            changed.append(s)
            continue
        if service in ("turn_on", "turn_off", "toggle") and domain in ("light", "switch", "fan", "input_boolean"):
            on = {"turn_on": True, "turn_off": False, "toggle": s["state"] != "on"}[service]
            s["state"] = "on" if on else "off"
            if domain == "light":
                if on and "brightness_pct" in data and "onoff" not in a.get("supported_color_modes", []):
                    a["brightness"] = round(int(data["brightness_pct"]) * 255 / 100)
                elif on and "onoff" not in a.get("supported_color_modes", []):
                    a.setdefault("brightness", 255)
                elif not on:
                    a.pop("brightness", None)
                if on and "rgb_color" in data:
                    a["rgb_color"] = [int(x) for x in data["rgb_color"]]
                elif on and any(m in ("hs", "rgb", "xy") for m in a.get("supported_color_modes", [])):
                    a.setdefault("rgb_color", [255, 180, 107])
                elif not on:
                    a.pop("rgb_color", None)
        elif domain == "climate" and service == "set_temperature":
            a["temperature"] = data.get("temperature")
        elif domain == "climate" and service == "set_hvac_mode" and data.get("hvac_mode") in a.get("hvac_modes", []):
            s["state"] = data["hvac_mode"]
            a["hvac_action"] = {"heat": "heating", "cool": "cooling", "off": "off"}.get(data["hvac_mode"], "idle")
        elif domain == "lock" and service in ("lock", "unlock"):
            s["state"] = "locked" if service == "lock" else "unlocked"
        elif domain == "cover" and service in ("open_cover", "close_cover"):
            s["state"] = "open" if service == "open_cover" else "closed"
            a["current_position"] = 100 if service == "open_cover" else 0
        else:
            return None
        changed.append(s)
    return changed


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, *a):
        pass

    def send(self, code, body, ctype="application/json"):
        data = body.encode() if isinstance(body, str) else json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            return json.loads(raw) if raw else {}
        except ValueError:
            return None

    def handle_all(self, method):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        with LOCK:
            if u.path == "/__state":
                return self.send(200, {"states": STATE["states"], "log": STATE["log"], "scents": SCENTS})
            if u.path == "/__reset":
                STATE.update({"states": initial(), "log": [], "offline": False, "cards": True})
                SCENTS.update(scents_initial())
                return self.send(200, {"ok": True})
            if u.path == "/__cards":
                STATE["cards"] = q.get("on", ["1"])[0] == "1"
                return self.send(200, {"ok": True})
            if u.path == "/__offline":
                STATE["offline"] = q.get("on", ["0"])[0] == "1"
                return self.send(200, {"ok": True})
            if u.path == "/__set":
                s = by_id(q.get("id", [""])[0])
                if s:
                    s["state"] = q.get("state", [s["state"]])[0]
                return self.send(200, {"ok": s is not None})
            if STATE["offline"]:
                self.close_connection = True
                return
            STATE["log"].append(method + " " + self.path)
            if self.headers.get("Authorization") != "Bearer " + TOKEN:
                return self.send(401, "401: Unauthorized", "text/plain")
            if method == "HEAD":
                ok = STATE["cards"] and u.path == "/local/community/homeassistant_cards/fragrance-cards.js"
                self.send_response(200 if ok else 404)
                self.send_header("Content-Type", "text/javascript" if ok else "text/plain")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if method == "GET" and u.path.startswith("/local/"):
                data = tiny_png()
                self.send_response(200)
                self.send_header("Content-Type", "image/png")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            if method == "GET" and u.path == "/api/":
                return self.send(200, {"message": "API running."})
            if method == "GET" and u.path == "/api/config":
                return self.send(200, {"location_name": "Home", "version": "2026.11.1",
                                       "unit_system": {"temperature": "°C", "length": "km"}})
            if method == "GET" and u.path == "/api/states":
                return self.send(200, STATE["states"])
            if method == "GET" and u.path.startswith("/api/states/"):
                one = by_id(u.path[len("/api/states/"):])
                return self.send(200, one) if one else self.send(404, {"message": "Entity not found."})
            if method == "POST" and u.path == "/api/template":
                data = self.body()
                if NO_ADMIN:
                    return self.send(401, "401: Unauthorized", "text/plain")
                if isinstance(data, dict) and "gzreader-scents-v1" in str(data.get("template")):
                    return self.send(200, render_scents(), "text/plain; charset=utf-8")
                if not isinstance(data, dict) or "gzreader-house-v1" not in str(data.get("template")):
                    return self.send(400, {"message": "Error rendering template: not GZreader's"})
                return self.send(200, render_house(), "text/plain; charset=utf-8")
            if method == "POST" and u.path.startswith("/api/services/"):
                parts = u.path.split("/")
                data = self.body()
                if len(parts) != 5 or not isinstance(data, dict):
                    return self.send(400, {"message": "Data should be valid JSON."})
                if parts[3] == "music_assistant" and parts[4] in ("get_library", "search"):
                    if "return_response" not in q and "return_response" not in u.query:
                        return self.send(400, {"message": "Service call requires responses but caller did not ask for responses."})
                    if data.get("config_entry_id") != MA_ENTRY:
                        return self.send(400, {"message": "Config entry not found."})
                    if parts[4] == "get_library":
                        items = LIBRARY.get(data.get("media_type"))
                        if items is None or data.get("order_by") != "sort_name":
                            return self.send(400, {"message": "Invalid media type."})
                        off, lim = int(data.get("offset", 0)), int(data.get("limit", 25))
                        res = {"items": items[off:off + lim], "limit": lim, "offset": off, "media_type": data["media_type"]}
                    else:
                        want = str(data.get("name", "")).lower()
                        res = {k + "s" if k != "radio" else k: [i for i in v if want in i["name"].lower()][:int(data.get("limit", 5))]
                               for k, v in LIBRARY.items()}
                    return self.send(200, {"changed_states": [], "service_response": res})
                if parts[3] == "todo" and parts[4] == "get_items":
                    if "return_response" not in q and "return_response" not in u.query:
                        return self.send(400, {"message": "Service call requires responses but caller did not ask for responses."})
                    ids = data.get("entity_id")
                    ids = ids if isinstance(ids, list) else [ids]
                    want = data.get("status") or ["needs_action"]
                    want = want if isinstance(want, list) else [want]
                    if not all(i in SCENTS["todo"] for i in ids):
                        return self.send(400, {"message": "Entity not found."})
                    res = {i: {"items": [copy.deepcopy(it) for it in SCENTS["todo"][i] if it["status"] in want]} for i in ids}
                    return self.send(200, {"changed_states": [], "service_response": res})
                changed = scents_call(parts[3], parts[4], data)
                if changed is not None:
                    STATE["log"].append("SCENTS " + json.dumps({"d": parts[3], "s": parts[4], "data": data}, ensure_ascii=False, sort_keys=True))
                    return self.send(200, changed)
                changed = call(parts[3], parts[4], data)
                if changed is None:
                    return self.send(400, {"message": "Service not found."})
                return self.send(200, copy.deepcopy(changed))
            return self.send(404, {"message": "Not found"})

    def do_GET(self):
        self.handle_all("GET")

    def do_POST(self):
        self.handle_all("POST")

    def do_HEAD(self):
        self.handle_all("HEAD")


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    print("mock Home Assistant on", srv.server_address[1], flush=True)
    srv.serve_forever()
