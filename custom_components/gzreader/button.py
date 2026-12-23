"""Buttons: what a Kindle's card on the hub can ask it to do, done at its next check-in."""
from __future__ import annotations

from homeassistant.components.button import ButtonDeviceClass, ButtonEntity
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import EntityCategory
from homeassistant.core import HomeAssistant
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .api import GZreaderError
from .const import ACTIONS, DOMAIN
from .entity import KindleEntity, track_new

CLASSES = {"restart": ButtonDeviceClass.RESTART, "update": ButtonDeviceClass.UPDATE}
ICONS = {"backup": "mdi:cloud-upload", "signins": "mdi:key-chain"}


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry, async_add_entities: AddEntitiesCallback) -> None:
    coordinator = hass.data[DOMAIN][entry.entry_id]
    track_new(coordinator, async_add_entities, lambda kid: [KindleButton(coordinator, kid, action) for action in ACTIONS])


class KindleButton(KindleEntity, ButtonEntity):
    _attr_entity_category = EntityCategory.CONFIG

    def __init__(self, coordinator, kindle_id: int, action: str) -> None:
        super().__init__(coordinator, kindle_id, "do-" + action)
        self.action = action
        self._attr_name = ACTIONS[action]
        self._attr_device_class = CLASSES.get(action)
        self._attr_icon = ICONS.get(action)

    async def async_press(self) -> None:
        try:
            await self.coordinator.hub.action(self.kindle_id, self.action)
        except GZreaderError as err:
            raise HomeAssistantError(str(err)) from err
        await self.coordinator.async_request_refresh()
