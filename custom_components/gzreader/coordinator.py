"""Asks the hub how its Kindles are, every minute."""
from __future__ import annotations

from datetime import timedelta
import logging
from typing import Any

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.exceptions import ConfigEntryAuthFailed
from homeassistant.helpers.update_coordinator import DataUpdateCoordinator, UpdateFailed

from .api import GZreaderAuthError, GZreaderError, GZreaderHub
from .const import DOMAIN, SCAN_SECONDS

_LOGGER = logging.getLogger(__name__)


class GZreaderCoordinator(DataUpdateCoordinator[dict[str, Any]]):
    """`data`: {"hub": {...}, "devices": {id: {...}}, "people": {id: {...}}}."""

    config_entry: ConfigEntry

    def __init__(self, hass: HomeAssistant, entry: ConfigEntry, hub: GZreaderHub) -> None:
        super().__init__(hass, _LOGGER, config_entry=entry, name=DOMAIN, update_interval=timedelta(seconds=SCAN_SECONDS))
        self.hub = hub

    async def _async_update_data(self) -> dict[str, Any]:
        try:
            got = await self.hub.status()
        except GZreaderAuthError as err:
            raise ConfigEntryAuthFailed(str(err)) from err
        except GZreaderError as err:
            raise UpdateFailed(str(err)) from err
        return {"hub": got.get("hub") or {},
                "devices": {d["id"]: d for d in got.get("devices") or [] if isinstance(d, dict) and isinstance(d.get("id"), int)},
                "people": {p["id"]: p for p in got.get("people") or [] if isinstance(p, dict) and isinstance(p.get("id"), int)}}
