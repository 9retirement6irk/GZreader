"""custom_components/gzreader in Home Assistant (its own test kit), against a real hub (hub/gzhub) on this machine:
adding the hub, the Kindles' and people's entities, a notification (an entity's and the service's) given to a Kindle
at its next check-in, a button, and a removed token asking for a new one.

    pip install pytest-homeassistant-custom-component
    pytest hub/tests/ha
"""
import re
import tempfile

import pytest

from homeassistant import config_entries
from homeassistant.core import HomeAssistant
from homeassistant.data_entry_flow import FlowResultType
from homeassistant.helpers import device_registry as dr, entity_registry as er
from pytest_homeassistant_custom_component.common import MockConfigEntry

from custom_components.gzreader.const import DOMAIN
from test_hub import Client, start_hub


@pytest.fixture(autouse=True)
def auto_enable_custom_integrations(enable_custom_integrations):
    yield


class Hub:
    """A hub with Will (a manager), his Kindle, Maya and hers, and a token for Home Assistant."""

    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.hub, self.server, self.log = start_hub(self.tmp.name)
        self.port = self.server.server_address[1]
        self.url = "http://127.0.0.1:%d" % self.port
        self.web = Client(self.port)
        self.web.post("/setup", {"username": "will", "password": "a long password", "password2": "a long password"})
        self.web.post("/people/add", {"csrf": self.web.csrf(), "username": "maya", "display_name": "Maya",
                                      "password": "maya's long password", "password2": "maya's long password"})
        self.maya = self.hub.db.user_by_name("maya")["id"]
        self.kindles = {}
        for name, person in (("Kitchen Kindle", None), ("Maya's Kindle", self.maya)):
            form = {"csrf": self.web.csrf()}
            if person:
                form["person"] = str(person)
            code = re.search(r'class="code">([A-Z0-9-]+)<', self.web.post("/devices/add", form)[1]).group(1)
            _s, joined = Client(self.port).api("/api/v1/enrol", {"code": code, "model": "Kindle Paperwhite 3", "version": "2026.12.18", "name": name})
            self.kindles[name] = (joined["device"]["id"], joined["token"])
        self.checkin("Kitchen Kindle", battery=57, charging=True, health={"free": 1_000_000_000, "total": 4_000_000_000, "firmware": "5.16.2"},
                     game_stats={"all": {"played": 12, "wk": 3, "mo": 9, "best": 4}})
        self.checkin("Maya's Kindle", battery=12)
        text = self.web.post("/integrations/add", {"csrf": self.web.csrf(), "name": "Home Assistant"})[1]
        self.token = re.search(r"<code data-new-token>(gzha_[A-Za-z0-9_-]+)</code>", text).group(1)

    def checkin(self, name, **body):
        return Client(self.port).api("/api/v1/checkin", body, self.kindles[name][1])[1]

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.hub.db.close()
        self.tmp.cleanup()


@pytest.fixture
def gzhub(socket_enabled):
    hub = Hub()
    yield hub
    hub.close()


async def add(hass: HomeAssistant, hub: Hub) -> MockConfigEntry:
    entry = MockConfigEntry(domain=DOMAIN, data={"url": hub.url, "token": hub.token, "verify_ssl": True}, unique_id=hub.url)
    entry.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entry.entry_id)
    await hass.async_block_till_done()
    return entry


async def test_adding_the_hub(hass: HomeAssistant, gzhub: Hub) -> None:
    result = await hass.config_entries.flow.async_init(DOMAIN, context={"source": config_entries.SOURCE_USER})
    assert result["type"] is FlowResultType.FORM
    result = await hass.config_entries.flow.async_configure(result["flow_id"], {"url": gzhub.url, "token": "gzha_wrong", "verify_ssl": True})
    assert result["errors"] == {"base": "invalid_auth"}
    result = await hass.config_entries.flow.async_configure(result["flow_id"], {"url": "http://127.0.0.1:1", "token": gzhub.token, "verify_ssl": True})
    assert result["errors"] == {"base": "cannot_connect"}
    result = await hass.config_entries.flow.async_configure(result["flow_id"], {"url": gzhub.url + "/", "token": " " + gzhub.token, "verify_ssl": True})
    assert result["type"] is FlowResultType.CREATE_ENTRY
    assert result["data"] == {"url": gzhub.url, "token": gzhub.token, "verify_ssl": True}
    await hass.async_block_till_done()


async def test_kindles_and_people(hass: HomeAssistant, gzhub: Hub) -> None:
    await add(hass, gzhub)
    devices = {d.name: d for d in dr.async_get(hass).devices.values()}
    assert {"GZreader hub", "Kitchen Kindle", "Maya's Kindle", "will (GZreader)", "Maya (GZreader)"} <= set(devices)
    assert devices["Kitchen Kindle"].model == "Kindle Paperwhite 3"
    assert devices["Kitchen Kindle"].sw_version == "2026.12.18"
    assert hass.states.get("sensor.kitchen_kindle_battery").state == "57"
    assert hass.states.get("binary_sensor.kitchen_kindle_charging").state == "on"
    assert hass.states.get("binary_sensor.kitchen_kindle_online").state == "on"
    assert hass.states.get("sensor.kitchen_kindle_storage_used").state == "75.0"
    assert hass.states.get("sensor.kitchen_kindle_gzreader_version").state == "2026.12.18"
    assert hass.states.get("sensor.kitchen_kindle_last_check_in").state not in ("unknown", "unavailable")
    assert hass.states.get("sensor.maya_s_kindle_battery").state == "12"
    assert hass.states.get("sensor.will_gzreader_games_finished").state == "12"
    assert hass.states.get("sensor.will_gzreader_games_this_week").state == "3"
    assert hass.states.get("notify.kitchen_kindle_notification") is not None
    # a Kindle that joins later gets its entities at the next look
    form = {"csrf": gzhub.web.csrf()}
    code = re.search(r'class="code">([A-Z0-9-]+)<', (await hass.async_add_executor_job(gzhub.web.post, "/devices/add", form))[1]).group(1)
    await hass.async_add_executor_job(Client(gzhub.port).api, "/api/v1/enrol", {"code": code, "model": "Kindle", "version": "1", "name": "Den Kindle"})
    coordinator = hass.data[DOMAIN][next(iter(hass.data[DOMAIN]))]
    await coordinator.async_refresh()
    await hass.async_block_till_done()
    assert hass.states.get("notify.den_kindle_notification") is not None


async def test_notifications_reach_the_kindle_at_its_check_in(hass: HomeAssistant, gzhub: Hub) -> None:
    await add(hass, gzhub)
    await hass.services.async_call("notify", "send_message", {"entity_id": "notify.kitchen_kindle_notification", "title": "Dinner",
                                                              "message": "Dinner's ready!"}, blocking=True)
    answer = await hass.async_add_executor_job(lambda: gzhub.checkin("Kitchen Kindle"))
    assert [(n["title"], n["message"]) for n in answer["notices"]] == [("Dinner", "Dinner's ready!")]
    # the service: a person (each of their Kindles), with seconds on screen
    maya = next(d for d in dr.async_get(hass).devices.values() if d.name == "Maya (GZreader)")
    got = await hass.services.async_call(DOMAIN, "send_notification", {"message": "Bedtime", "timeout": 20, "device_id": [maya.id]},
                                         blocking=True, return_response=True)
    assert [s["device"] for s in got["sent"]] == [gzhub.kindles["Maya's Kindle"][0]]
    answer = await hass.async_add_executor_job(lambda: gzhub.checkin("Maya's Kindle"))
    assert [(n["message"], n["timeout"]) for n in answer["notices"]] == [("Bedtime", 20)]
    # everyone
    got = await hass.services.async_call(DOMAIN, "send_notification", {"message": "Hello", "everyone": True}, blocking=True, return_response=True)
    assert len(got["sent"]) == 2
    with pytest.raises(Exception):
        await hass.services.async_call(DOMAIN, "send_notification", {"message": "nobody"}, blocking=True)


async def test_a_button(hass: HomeAssistant, gzhub: Hub) -> None:
    await add(hass, gzhub)
    await hass.services.async_call("button", "press", {"entity_id": "button.kitchen_kindle_back_up_now"}, blocking=True)
    answer = await hass.async_add_executor_job(lambda: gzhub.checkin("Kitchen Kindle"))
    assert [a["action"] for a in answer["actions"]] == ["backup"]
    assert er.async_get(hass).async_get("button.kitchen_kindle_restart_gzreader") is not None


async def test_a_removed_token_asks_for_a_new_one(hass: HomeAssistant, gzhub: Hub) -> None:
    entry = await add(hass, gzhub)
    from gzhub import integrations
    row = integrations.tokens(gzhub.hub.db)[0]
    await hass.async_add_executor_job(gzhub.web.post, "/integrations/%d/remove" % row["id"], {"csrf": gzhub.web.csrf()})
    coordinator = hass.data[DOMAIN][entry.entry_id]
    await coordinator.async_refresh()
    await hass.async_block_till_done()
    flows = hass.config_entries.flow.async_progress()
    assert any(f["context"]["source"] == "reauth" for f in flows)
