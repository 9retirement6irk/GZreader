#!/usr/bin/env python3
"""Home Assistant's way into the hub (gzhub/integrations.py): a manager makes a token on the Devices page; with it,
the Kindles and people are read, and notifications go to Kindles, handed over at their next check-in.

    python3 hub/tests/test_integrations.py
"""
import json
import os
import re
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from test_hub import Client, HubCase  # noqa: E402
from gzhub import integrations  # noqa: E402


class Integrations(HubCase):
    def setUp(self):
        super().setUp()
        self.make_admin()
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya",
                                      "password": "maya's long password", "password2": "maya's long password"})
        self.will_id = self.hub.db.user_by_name("will")["id"]
        self.maya_id = self.hub.db.user_by_name("maya")["id"]

    def token(self, name="Home Assistant"):
        status, text, _h = self.web.post("/integrations/add", {"csrf": self.web.csrf(), "name": name})
        self.assertEqual(status, 200)
        return re.search(r"<code data-new-token>(gzha_[A-Za-z0-9_-]+)</code>", text).group(1)

    def ask(self, path, data=None, token=None):
        c = Client(self.port, self.hub.config.prefix)
        headers = {"Authorization": "Bearer " + token} if token else {}
        if data is None:
            status, text, _h = c.request("GET", path, headers=headers)
        else:
            headers["Content-Type"] = "application/json"
            status, text, _h = c.request("POST", path, body=data, headers=headers)
        return status, (json.loads(text) if text.startswith("{") else text)

    def kindle(self, **more):
        status, joined = self.enrol(**more)
        self.assertEqual(status, 201, joined)
        return joined["token"], joined["device"]["id"]

    def checkin(self, token, **body):
        return Client(self.port, self.hub.config.prefix).api("/api/v1/checkin", body, token)[1]

    def test_tokens_on_the_devices_page(self):
        token = self.token()
        self.assertTrue(token.startswith("gzha_"))
        page = self.web.get("/devices")[1]
        self.assertIn('id="integrations"', page)
        self.assertIn("<b>Home Assistant</b>", page)
        self.assertNotIn(token, page)  # (shown once, when it's made)
        self.assertNotIn(token, json.dumps([dict(r) for r in integrations.tokens(self.hub.db)]))  # (only its SHA-256 kept)
        self.assertNotIn(token, " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity")))
        # not for someone who isn't a manager
        maya = Client(self.port, self.hub.config.prefix)
        maya.post("/login", {"username": "maya", "password": "maya's long password"})
        self.assertNotIn('id="integrations"', maya.get("/devices")[1])
        self.assertEqual(maya.post("/integrations/add", {"csrf": maya.csrf(), "name": "x"})[0], 403)
        # without the page's token, nothing
        self.assertEqual(self.web.post("/integrations/add", {"csrf": "wrong", "name": "x"})[0], 403)
        # removed: it no longer gets in
        self.assertEqual(self.ask("/api/v1/ha/status", token=token)[0], 200)
        row = integrations.tokens(self.hub.db)[0]
        self.assertIsNotNone(row["used"])
        self.web.post("/integrations/%d/remove" % row["id"], {"csrf": self.web.csrf()})
        self.assertEqual(self.ask("/api/v1/ha/status", token=token)[0], 401)

    def test_status(self):
        token = self.token()
        self.assertEqual(self.ask("/api/v1/ha/status")[0], 401)
        self.assertEqual(self.ask("/api/v1/ha/status", token="gzha_nope")[0], 401)
        ktoken, kid = self.kindle(name="Kitchen Kindle")
        # (a device's own token isn't one of these)
        self.assertEqual(self.ask("/api/v1/ha/status", token=ktoken)[0], 401)
        self.checkin(ktoken, version="2026.12.18", model="Kindle Paperwhite 3", battery=57, charging=True,
                     health={"free": 1000000, "total": 4000000, "memory": 200, "uptime": 3600, "firmware": "5.16.2",
                             "problem": {"level": "error", "text": "something broke", "ago": 30}},
                     game_stats={"all": {"played": 12, "wk": 3, "mo": 9, "best": 4}})
        status, got = self.ask("/api/v1/ha/status", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(got["hub"]["name"], "GZreader hub")
        [d] = got["devices"]
        self.assertEqual((d["id"], d["name"], d["person_id"], d["model"], d["version"], d["battery"], d["charging"], d["online"]),
                         (kid, "Kitchen Kindle", self.will_id, "Kindle Paperwhite 3", "2026.12.18", 57, True, True))
        self.assertEqual((d["storage_free"], d["storage_total"], d["memory"], d["uptime"], d["firmware"]), (1000000, 4000000, 200, 3600, "5.16.2"))
        self.assertEqual((d["problem"]["level"], d["problem"]["text"]), ("error", "something broke"))
        self.assertLess(d["seconds_since"], 5)
        people = {p["name"]: p for p in got["people"]}
        self.assertEqual(people["will"]["devices"], [kid])
        self.assertEqual((people["will"]["games"]["finished"], people["will"]["games"]["this_week"], people["will"]["games"]["best_run"]), (12, 3, 4))
        self.assertEqual(people["Maya"]["devices"], [])
        self.assertNotIn("token", json.dumps(got).lower().replace("tokens", ""))

    def test_notifications_on_check_in(self):
        token = self.token()
        k1, id1 = self.kindle(name="Kitchen Kindle")
        # (Maya's Kindle: joined with a code made for her)
        _s, text, _h = self.web.post("/devices/add", {"csrf": self.web.csrf(), "person": str(self.maya_id)})
        k2, id2 = self.kindle(code=re.search(r'class="code">([A-Z0-9-]+)<', text).group(1), name="Maya's Kindle")
        self.assertEqual(self.ask("/api/v1/ha/notify", {"message": "", "all": True}, token)[1]["error"], "no_message")
        self.assertEqual(self.ask("/api/v1/ha/notify", {"message": "hi"}, token)[1]["error"], "no_devices")
        self.assertEqual(self.ask("/api/v1/ha/notify", {"message": "hi", "devices": [999]}, token)[1]["error"], "unknown_device")
        self.assertEqual(self.ask("/api/v1/ha/notify", {"message": "hi", "people": [999]}, token)[1]["error"], "unknown_person")
        self.assertEqual(self.ask("/api/v1/ha/notify", {"message": "hi", "all": True, "timeout": -1}, token)[1]["error"], "bad_timeout")
        self.assertEqual(self.ask("/api/v1/ha/notify", {"message": "hi", "all": True})[0], 401)
        status, sent = self.ask("/api/v1/ha/notify", {"title": "Dinner", "message": "Dinner's ready!\x07", "timeout": 30, "people": [self.maya_id]}, token)
        self.assertEqual(status, 200, sent)
        self.assertEqual([s["device"] for s in sent["sent"]], [id2])
        status, sent_all = self.ask("/api/v1/ha/notify", {"message": "x" * 900, "all": True}, token)
        self.assertEqual(sorted(s["device"] for s in sent_all["sent"]), sorted([id1, id2]))
        status = self.ask("/api/v1/ha/status", token=token)[1]
        self.assertEqual({d["id"]: d["waiting"] for d in status["devices"]}, {id1: 1, id2: 2})
        # Maya's Kindle checks in: both, in order, with their words; Will's: the one for everyone
        answer = self.checkin(k2)
        notes = answer["notices"]
        self.assertEqual(notes[0], {"id": notes[0]["id"], "title": "Dinner", "message": "Dinner's ready!", "timeout": 30})
        self.assertEqual(len(notes[1]["message"]), 500)
        self.assertNotIn("title", notes[1])
        self.assertNotIn("notices", self.checkin(k2))  # (handed over once)
        self.assertEqual(len(self.checkin(k1)["notices"]), 1)
        # the Kindle says it showed it: in the activity log (never the words) and on the Home Assistant card
        self.checkin(k2, notices_shown=[notes[0]["id"], 99999, "x"])
        self.checkin(k1, notices_shown=[notes[0]["id"]])  # (not Will's Kindle's to say)
        log = " ".join(r["text"] for r in self.hub.db.all("SELECT text FROM activity"))
        self.assertIn('Home Assistant sent a notification to the Kindle "Maya\'s Kindle".', log)
        self.assertEqual(log.count('The Kindle "Maya\'s Kindle" showed a notification from Home Assistant.'), 1)
        self.assertNotIn("showed a notification", log.replace('The Kindle "Maya\'s Kindle" showed', ""))
        self.assertNotIn("Dinner", log)
        page = self.web.get("/devices")[1]
        self.assertIn("Notifications lately", page)
        self.assertRegex(page, r'data-notice="%d"><b>Maya&#x27;s Kindle</b> · shown' % notes[0]["id"])
        self.assertEqual({d["id"]: d["waiting"] for d in self.ask("/api/v1/ha/status", token=token)[1]["devices"]}, {id1: 0, id2: 0})
        # a Kindle that's removed takes its notifications with it
        self.ask("/api/v1/ha/notify", {"message": "later", "devices": [id1]}, token)
        self.hub.db.remove_device(id1)
        self.assertEqual(self.hub.db.one("SELECT COUNT(*) AS n FROM device_notices WHERE device_id = ?", (id1,))["n"], 0)

    def test_actions(self):
        token = self.token()
        k1, id1 = self.kindle()
        self.assertEqual(self.ask("/api/v1/ha/action", {"device": id1, "action": "format"}, token)[1]["error"], "unknown_action")
        self.assertEqual(self.ask("/api/v1/ha/action", {"device": 999, "action": "backup"}, token)[0], 404)
        status, got = self.ask("/api/v1/ha/action", {"device": id1, "action": "backup"}, token)
        self.assertEqual((status, got["new"]), (200, True))
        self.assertEqual(self.ask("/api/v1/ha/action", {"device": id1, "action": "backup"}, token)[1]["new"], False)  # (one waiting already)
        self.assertEqual([a["action"] for a in self.checkin(k1)["actions"]], ["backup"])


if __name__ == "__main__":
    unittest.main(verbosity=1)
