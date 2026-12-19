"""What the integration's entities share: their devices in Home Assistant (the hub, each Kindle, each person)."""
from __future__ import annotations

from typing import Any

from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.helpers.update_coordinator import CoordinatorEntity

from .const import DOMAIN
from .coordinator import GZreaderCoordinator


def hub_ident(coordinator: GZreaderCoordinator) -> tuple[str, str]:
    return (DOMAIN, "%s-hub" % coordinator.config_entry.entry_id)


def kindle_ident(coordinator: GZreaderCoordinator, kindle_id: int) -> tuple[str, str]:
    return (DOMAIN, "%s-kindle-%d" % (coordinator.config_entry.entry_id, kindle_id))


def person_ident(coordinator: GZreaderCoordinator, person_id: int) -> tuple[str, str]:
    return (DOMAIN, "%s-person-%d" % (coordinator.config_entry.entry_id, person_id))


def hub_info(coordinator: GZreaderCoordinator) -> DeviceInfo:
    hub = (coordinator.data or {}).get("hub") or {}
    return DeviceInfo(identifiers={hub_ident(coordinator)}, name="GZreader hub", manufacturer="GZreader", model="Device hub",
                      sw_version=hub.get("version"), configuration_url=coordinator.hub.url)


class KindleEntity(CoordinatorEntity[GZreaderCoordinator]):
    """An entity of one Kindle on the hub."""

    _attr_has_entity_name = True

    def __init__(self, coordinator: GZreaderCoordinator, kindle_id: int, key: str) -> None:
        super().__init__(coordinator)
        self.kindle_id = kindle_id
        self._attr_unique_id = "%s-kindle-%d-%s" % (coordinator.config_entry.entry_id, kindle_id, key)
        d = self.kindle or {}
        self._attr_device_info = DeviceInfo(
            identifiers={kindle_ident(coordinator, kindle_id)}, name=d.get("name") or "Kindle %d" % kindle_id,
            manufacturer="Amazon", model=d.get("model") or "Kindle", sw_version=d.get("version"),
            via_device=hub_ident(coordinator), configuration_url="%s/devices" % coordinator.hub.url)

    @property
    def kindle(self) -> dict[str, Any] | None:
        return ((self.coordinator.data or {}).get("devices") or {}).get(self.kindle_id)

    @property
    def available(self) -> bool:
        return super().available and self.kindle is not None


class PersonEntity(CoordinatorEntity[GZreaderCoordinator]):
    """An entity of one person on the hub."""

    _attr_has_entity_name = True

    def __init__(self, coordinator: GZreaderCoordinator, person_id: int, key: str) -> None:
        super().__init__(coordinator)
        self.person_id = person_id
        self._attr_unique_id = "%s-person-%d-%s" % (coordinator.config_entry.entry_id, person_id, key)
        p = self.person or {}
        self._attr_device_info = DeviceInfo(identifiers={person_ident(coordinator, person_id)}, name="%s (GZreader)" % (p.get("name") or person_id),
                                            manufacturer="GZreader", model="Person on the hub", via_device=hub_ident(coordinator))

    @property
    def person(self) -> dict[str, Any] | None:
        return ((self.coordinator.data or {}).get("people") or {}).get(self.person_id)

    @property
    def available(self) -> bool:
        return super().available and self.person is not None


def track_new(coordinator: GZreaderCoordinator, async_add_entities, make_kindle, make_person=None) -> None:
    """Entities for each Kindle (and person) now, and for each that joins later."""
    seen_k: set[int] = set()
    seen_p: set[int] = set()

    def add() -> None:
        data = coordinator.data or {}
        new = []
        for kid in data.get("devices") or {}:
            if kid not in seen_k:
                seen_k.add(kid)
                new += make_kindle(kid)
        if make_person:
            for pid in data.get("people") or {}:
                if pid not in seen_p:
                    seen_p.add(pid)
                    new += make_person(pid)
        if new:
            async_add_entities(new)

    add()
    coordinator.config_entry.async_on_unload(coordinator.async_add_listener(add))
