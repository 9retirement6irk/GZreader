"""GZreader: the Kindles on a GZreader device hub, in Home Assistant.

Reads each Kindle's battery, storage, last check-in and versions, and each person's games, from the hub; sends
notifications that a Kindle shows when it next checks in with the hub; and asks a Kindle to restart, update, back up
or take its sign-ins again. The hub's side is hub/gzhub/integrations.py.
"""
from __future__ import annotations

from functools import partial

import voluptuous as vol

from homeassistant.config_entries import ConfigEntry
from homeassistant.const import ATTR_DEVICE_ID, Platform
from homeassistant.core import HomeAssistant, ServiceCall, ServiceResponse, SupportsResponse
from homeassistant.exceptions import HomeAssistantError, ServiceValidationError
from homeassistant.helpers import config_validation as cv, device_registry as dr
from homeassistant.helpers.aiohttp_client import async_get_clientsession

from .api import GZreaderError, GZreaderHub
from .const import (ATTR_EVERYONE, ATTR_MESSAGE, ATTR_TIMEOUT, ATTR_TITLE, CONF_TOKEN, CONF_URL, CONF_VERIFY_SSL, DOMAIN,
                    SERVICE_NOTIFY)
from .coordinator import GZreaderCoordinator
from .entity import hub_ident

PLATFORMS = [Platform.SENSOR, Platform.BINARY_SENSOR, Platform.BUTTON, Platform.NOTIFY]

NOTIFY_SCHEMA = vol.Schema({
    vol.Required(ATTR_MESSAGE): vol.All(cv.string, vol.Length(min=1, max=500)),
    vol.Optional(ATTR_TITLE): vol.All(cv.string, vol.Length(max=80)),
    vol.Optional(ATTR_TIMEOUT): vol.All(vol.Coerce(int), vol.Range(min=0, max=3600)),
    vol.Optional(ATTR_DEVICE_ID): vol.All(cv.ensure_list, [cv.string]),
    vol.Optional(ATTR_EVERYONE, default=False): cv.boolean,
})


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    hub = GZreaderHub(async_get_clientsession(hass, entry.data.get(CONF_VERIFY_SSL, True)), entry.data[CONF_URL], entry.data[CONF_TOKEN],
                      entry.data.get(CONF_VERIFY_SSL, True))
    coordinator = GZreaderCoordinator(hass, entry, hub)
    await coordinator.async_config_entry_first_refresh()
    hass.data.setdefault(DOMAIN, {})[entry.entry_id] = coordinator
    info = coordinator.data.get("hub") or {}
    dr.async_get(hass).async_get_or_create(config_entry_id=entry.entry_id, identifiers={hub_ident(coordinator)}, name="GZreader hub",
                                           manufacturer="GZreader", model="Device hub", sw_version=info.get("version"),
                                           configuration_url=hub.url)
    await hass.config_entries.async_forward_entry_setups(entry, PLATFORMS)
    if not hass.services.has_service(DOMAIN, SERVICE_NOTIFY):
        hass.services.async_register(DOMAIN, SERVICE_NOTIFY, partial(_send, hass), schema=NOTIFY_SCHEMA,
                                     supports_response=SupportsResponse.OPTIONAL)
    return True


async def async_unload_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    unloaded = await hass.config_entries.async_unload_platforms(entry, PLATFORMS)
    if unloaded:
        hass.data[DOMAIN].pop(entry.entry_id, None)
        if not hass.data[DOMAIN]:
            hass.services.async_remove(DOMAIN, SERVICE_NOTIFY)
    return unloaded


async def _send(hass: HomeAssistant, call: ServiceCall) -> ServiceResponse:
    """gzreader.send_notification: to the Kindles chosen (a person chosen: each of theirs), or to every Kindle."""
    coordinators: dict[str, GZreaderCoordinator] = hass.data.get(DOMAIN, {})
    wanted: dict[str, dict[str, list[int]]] = {}
    registry = dr.async_get(hass)
    for device_id in call.data.get(ATTR_DEVICE_ID, []):
        device = registry.async_get(device_id)
        found = False
        for domain, ident in device.identifiers if device else ():
            if domain != DOMAIN:
                continue
            for entry_id in coordinators:
                prefix = entry_id + "-"
                if ident.startswith(prefix):
                    kind, _sep, number = ident[len(prefix):].partition("-")
                    if kind in ("kindle", "person") and number.isdigit():
                        wanted.setdefault(entry_id, {"devices": [], "people": []})["devices" if kind == "kindle" else "people"].append(int(number))
                        found = True
        if not found:
            raise ServiceValidationError("%s isn't a Kindle or a person on a GZreader hub" % device_id)
    everyone = call.data.get(ATTR_EVERYONE)
    if everyone:
        for entry_id in coordinators:
            wanted.setdefault(entry_id, {"devices": [], "people": []})
    if not wanted:
        raise ServiceValidationError("Choose a Kindle or a person, or send it to everyone")
    sent = []
    for entry_id, chosen in wanted.items():
        try:
            sent += await coordinators[entry_id].hub.notify(call.data[ATTR_MESSAGE], title=call.data.get(ATTR_TITLE),
                                                           timeout=call.data.get(ATTR_TIMEOUT), devices=chosen["devices"],
                                                           people=chosen["people"], everyone=bool(everyone))
        except GZreaderError as err:
            raise HomeAssistantError(str(err)) from err
        await coordinators[entry_id].async_request_refresh()
    return {"sent": sent}
