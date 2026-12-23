"""The hub's API for Home Assistant (hub/gzhub/integrations.py), over aiohttp. No Home Assistant in here."""
from __future__ import annotations

import asyncio
from typing import Any

import aiohttp


class GZreaderError(Exception):
    """The hub couldn't be asked."""


class GZreaderAuthError(GZreaderError):
    """The hub doesn't know the token (removed, or never made)."""


class GZreaderHub:
    def __init__(self, session: aiohttp.ClientSession, url: str, token: str, verify_ssl: bool = True) -> None:
        self._session = session
        self.url = url.rstrip("/")
        self._token = token
        self._ssl = None if verify_ssl else False

    async def _ask(self, method: str, path: str, data: dict | None = None) -> dict[str, Any]:
        try:
            async with asyncio.timeout(20):
                async with self._session.request(method, self.url + path, json=data, ssl=self._ssl,
                                                 headers={"Authorization": "Bearer " + self._token}) as resp:
                    if resp.status == 401:
                        raise GZreaderAuthError("the hub doesn't know this token")
                    try:
                        body = await resp.json(content_type=None)
                    except (ValueError, aiohttp.ContentTypeError) as err:
                        raise GZreaderError("the hub's answer isn't one (HTTP %d)" % resp.status) from err
                    if resp.status >= 400:
                        raise GZreaderError("the hub said %s (HTTP %d)" % (body.get("error") if isinstance(body, dict) else "no", resp.status))
                    if not isinstance(body, dict):
                        raise GZreaderError("the hub's answer isn't one")
                    return body
        except (aiohttp.ClientError, TimeoutError) as err:
            raise GZreaderError("the hub can't be reached: %s" % (err or type(err).__name__)) from err

    async def status(self) -> dict[str, Any]:
        """The hub, its Kindles and its people."""
        return await self._ask("GET", "/api/v1/ha/status")

    async def notify(self, message: str, title: str | None = None, timeout: int | None = None,
                     devices: list[int] | None = None, people: list[int] | None = None, everyone: bool = False) -> list[dict]:
        """A notification for each Kindle named (and each of the people's): shown at its next check-in."""
        data: dict[str, Any] = {"message": message}
        if title:
            data["title"] = title
        if timeout:
            data["timeout"] = int(timeout)
        if devices:
            data["devices"] = [int(d) for d in devices]
        if people:
            data["people"] = [int(p) for p in people]
        if everyone:
            data["all"] = True
        return (await self._ask("POST", "/api/v1/ha/notify", data)).get("sent", [])

    async def action(self, device: int, action: str) -> dict[str, Any]:
        """Ask a Kindle to do one of its card's actions at its next check-in."""
        return await self._ask("POST", "/api/v1/ha/action", {"device": int(device), "action": action})
