"""Binary sensors: each Kindle charging, checked in lately (online), and with an error in its log."""
from __future__ import annotations

from homeassistant.components.binary_sensor import BinarySensorDeviceClass, BinarySensorEntity
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import EntityCategory
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN
from .entity import KindleEntity, track_new

KINDS = (
    ("charging", "Charging", BinarySensorDeviceClass.BATTERY_CHARGING, None, lambda d: d.get("charging")),
    # (as the hub's Devices page says "On now": checked in within ten minutes)
    ("online", "Online", BinarySensorDeviceClass.CONNECTIVITY, None, lambda d: d.get("online")),
    ("problem", "Error in its log", BinarySensorDeviceClass.PROBLEM, EntityCategory.DIAGNOSTIC,
     lambda d: (d.get("problem") or {}).get("level") == "error"),
)


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry, async_add_entities: AddEntitiesCallback) -> None:
    coordinator = hass.data[DOMAIN][entry.entry_id]
    track_new(coordinator, async_add_entities, lambda kid: [KindleBinary(coordinator, kid, *k) for k in KINDS])


class KindleBinary(KindleEntity, BinarySensorEntity):
    def __init__(self, coordinator, kindle_id, key, name, device_class, category, value) -> None:
        super().__init__(coordinator, kindle_id, key)
        self._attr_name = name
        self._attr_device_class = device_class
        self._attr_entity_category = category
        self._value = value

    @property
    def is_on(self) -> bool | None:
        got = self._value(self.kindle) if self.kindle else None
        return None if got is None else bool(got)
