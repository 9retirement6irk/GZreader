"""Adding a GZreader hub: its address and a token made on its Devices page (Home Assistant card)."""
from __future__ import annotations

from collections.abc import Mapping
from typing import Any

import voluptuous as vol

from homeassistant.config_entries import ConfigFlow, ConfigFlowResult
from homeassistant.helpers.aiohttp_client import async_get_clientsession

from .api import GZreaderAuthError, GZreaderError, GZreaderHub
from .const import CONF_TOKEN, CONF_URL, CONF_VERIFY_SSL, DOMAIN


def clean_url(url: str) -> str:
    url = url.strip().rstrip("/")
    return url if "://" in url else "http://" + url


class GZreaderConfigFlow(ConfigFlow, domain=DOMAIN):
    VERSION = 1

    async def _check(self, url: str, token: str, verify: bool) -> tuple[dict[str, Any] | None, str | None]:
        try:
            got = await GZreaderHub(async_get_clientsession(self.hass, verify), url, token, verify).status()
        except GZreaderAuthError:
            return None, "invalid_auth"
        except GZreaderError:
            return None, "cannot_connect"
        return got, None

    async def async_step_user(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        errors: dict[str, str] = {}
        if user_input is not None:
            url = clean_url(user_input[CONF_URL])
            await self.async_set_unique_id(url.lower())
            self._abort_if_unique_id_configured()
            _got, error = await self._check(url, user_input[CONF_TOKEN].strip(), user_input[CONF_VERIFY_SSL])
            if error:
                errors["base"] = error
            else:
                return self.async_create_entry(title="GZreader hub",
                                               data={CONF_URL: url, CONF_TOKEN: user_input[CONF_TOKEN].strip(), CONF_VERIFY_SSL: user_input[CONF_VERIFY_SSL]})
        return self.async_show_form(step_id="user", errors=errors, data_schema=vol.Schema({
            vol.Required(CONF_URL, default=(user_input or {}).get(CONF_URL, "")): str,
            vol.Required(CONF_TOKEN): str,
            vol.Required(CONF_VERIFY_SSL, default=True): bool,
        }))

    async def async_step_reauth(self, entry_data: Mapping[str, Any]) -> ConfigFlowResult:
        return await self.async_step_reauth_confirm()

    async def async_step_reauth_confirm(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        entry = self._get_reauth_entry()
        errors: dict[str, str] = {}
        if user_input is not None:
            token = user_input[CONF_TOKEN].strip()
            _got, error = await self._check(entry.data[CONF_URL], token, entry.data.get(CONF_VERIFY_SSL, True))
            if error:
                errors["base"] = error
            else:
                return self.async_update_reload_and_abort(entry, data_updates={CONF_TOKEN: token})
        return self.async_show_form(step_id="reauth_confirm", errors=errors, data_schema=vol.Schema({vol.Required(CONF_TOKEN): str}),
                                    description_placeholders={"url": entry.data[CONF_URL]})
