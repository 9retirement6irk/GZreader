"""A notify entity for each Kindle: the message is shown on it at its next check-in (notify.send_message)."""
from __future__ import annotations

from homeassistant.components.notify import NotifyEntity, NotifyEntityFeature
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .api import GZreaderError
from .const import DOMAIN
from .entity import KindleEntity, track_new


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry, async_add_entities: AddEntitiesCallback) -> None:
    coordinator = hass.data[DOMAIN][entry.entry_id]
    track_new(coordinator, async_add_entities, lambda kid: [KindleNotify(coordinator, kid)])


class KindleNotify(KindleEntity, NotifyEntity):
    _attr_name = "Notification"
    _attr_supported_features = NotifyEntityFeature.TITLE

    def __init__(self, coordinator, kindle_id: int) -> None:
        super().__init__(coordinator, kindle_id, "notify")

    async def async_send_message(self, message: str, title: str | None = None) -> None:
        try:
            await self.coordinator.hub.notify(message, title=title, devices=[self.kindle_id])
        except GZreaderError as err:
            raise HomeAssistantError(str(err)) from err
        await self.coordinator.async_request_refresh()
