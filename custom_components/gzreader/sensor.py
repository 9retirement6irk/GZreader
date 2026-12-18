"""Sensors: each Kindle's battery, storage, last check-in, versions and last problem; each person's games."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

from homeassistant.components.sensor import SensorDeviceClass, SensorEntity, SensorEntityDescription, SensorStateClass
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import PERCENTAGE, EntityCategory, UnitOfInformation, UnitOfTime
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN
from .entity import KindleEntity, PersonEntity, track_new


def stamp(value: Any) -> datetime | None:
    return datetime.fromtimestamp(value, tz=timezone.utc) if isinstance(value, (int, float)) and value > 0 else None


@dataclass(frozen=True, kw_only=True)
class GZSensor(SensorEntityDescription):
    value: Callable[[dict[str, Any]], Any]
    extra: Callable[[dict[str, Any]], dict[str, Any] | None] | None = None


KINDLE_SENSORS = (
    GZSensor(key="battery", name="Battery", device_class=SensorDeviceClass.BATTERY, native_unit_of_measurement=PERCENTAGE,
             state_class=SensorStateClass.MEASUREMENT, value=lambda d: d.get("battery")),
    GZSensor(key="last_checkin", name="Last check-in", device_class=SensorDeviceClass.TIMESTAMP, value=lambda d: stamp(d.get("last_seen"))),
    GZSensor(key="storage_free", name="Storage free", device_class=SensorDeviceClass.DATA_SIZE, native_unit_of_measurement=UnitOfInformation.BYTES,
             suggested_unit_of_measurement=UnitOfInformation.GIGABYTES, suggested_display_precision=2, state_class=SensorStateClass.MEASUREMENT,
             value=lambda d: d.get("storage_free")),
    GZSensor(key="storage_used", name="Storage used", native_unit_of_measurement=PERCENTAGE, state_class=SensorStateClass.MEASUREMENT,
             icon="mdi:harddisk", suggested_display_precision=0,
             value=lambda d: round(100 - d["storage_free"] * 100 / d["storage_total"], 1) if d.get("storage_total") and d.get("storage_free") is not None else None),
    GZSensor(key="version", name="GZreader version", icon="mdi:book-open-page-variant", entity_category=EntityCategory.DIAGNOSTIC, value=lambda d: d.get("version")),
    GZSensor(key="firmware", name="Firmware", icon="mdi:chip", entity_category=EntityCategory.DIAGNOSTIC, value=lambda d: d.get("firmware")),
    GZSensor(key="uptime", name="Uptime", device_class=SensorDeviceClass.DURATION, native_unit_of_measurement=UnitOfTime.SECONDS,
             suggested_unit_of_measurement=UnitOfTime.HOURS, entity_category=EntityCategory.DIAGNOSTIC, entity_registry_enabled_default=False,
             value=lambda d: d.get("uptime")),
    GZSensor(key="last_backup", name="Last backup", device_class=SensorDeviceClass.TIMESTAMP, entity_category=EntityCategory.DIAGNOSTIC,
             value=lambda d: stamp(d.get("last_backup"))),
    GZSensor(key="problem", name="Last problem", icon="mdi:alert-circle-outline", entity_category=EntityCategory.DIAGNOSTIC,
             value=lambda d: (d.get("problem") or {}).get("text"),
             extra=lambda d: {"level": (d.get("problem") or {}).get("level"), "at": stamp((d.get("problem") or {}).get("at"))} if d.get("problem") else None),
    GZSensor(key="waiting", name="Waiting for check-in", icon="mdi:tray-full", state_class=SensorStateClass.MEASUREMENT,
             entity_category=EntityCategory.DIAGNOSTIC, value=lambda d: d.get("waiting")),
)

PERSON_SENSORS = (
    GZSensor(key="finished", name="Games finished", icon="mdi:puzzle-check", state_class=SensorStateClass.TOTAL_INCREASING,
             value=lambda p: (p.get("games") or {}).get("finished")),
    GZSensor(key="this_week", name="Games this week", icon="mdi:calendar-week", state_class=SensorStateClass.MEASUREMENT,
             value=lambda p: (p.get("games") or {}).get("this_week")),
    GZSensor(key="this_month", name="Games this month", icon="mdi:calendar-month", state_class=SensorStateClass.MEASUREMENT,
             value=lambda p: (p.get("games") or {}).get("this_month")),
    GZSensor(key="best_run", name="Best run", icon="mdi:fire", value=lambda p: (p.get("games") or {}).get("best_run")),
    GZSensor(key="online_won", name="Games won with people", icon="mdi:trophy", state_class=SensorStateClass.TOTAL_INCREASING,
             value=lambda p: (p.get("games") or {}).get("online_won")),
    GZSensor(key="going", name="Games going on", icon="mdi:account-group", state_class=SensorStateClass.MEASUREMENT,
             value=lambda p: (p.get("games") or {}).get("going")),
)


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry, async_add_entities: AddEntitiesCallback) -> None:
    coordinator = hass.data[DOMAIN][entry.entry_id]
    track_new(coordinator, async_add_entities,
              lambda kid: [KindleSensor(coordinator, kid, d) for d in KINDLE_SENSORS],
              lambda pid: [PersonSensor(coordinator, pid, d) for d in PERSON_SENSORS])


class KindleSensor(KindleEntity, SensorEntity):
    entity_description: GZSensor

    def __init__(self, coordinator, kindle_id: int, description: GZSensor) -> None:
        super().__init__(coordinator, kindle_id, description.key)
        self.entity_description = description

    @property
    def native_value(self) -> Any:
        return self.entity_description.value(self.kindle) if self.kindle else None

    @property
    def extra_state_attributes(self) -> dict[str, Any] | None:
        if self.entity_description.extra and self.kindle:
            return self.entity_description.extra(self.kindle)
        return None


class PersonSensor(PersonEntity, SensorEntity):
    entity_description: GZSensor

    def __init__(self, coordinator, person_id: int, description: GZSensor) -> None:
        super().__init__(coordinator, person_id, description.key)
        self.entity_description = description

    @property
    def native_value(self) -> Any:
        return self.entity_description.value(self.person) if self.person else None
