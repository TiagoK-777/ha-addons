"""Config flow for the WhatsApp (Evolution API) integration."""

from __future__ import annotations

import logging
from typing import Any

import voluptuous as vol
from aiohttp import ClientError

from homeassistant.config_entries import ConfigFlow
from homeassistant.data_entry_flow import FlowResult
from homeassistant.helpers.aiohttp_client import async_get_clientsession
from homeassistant.helpers import selector

from .const import CONF_API_KEY, CONF_CLIENT_ID, CONF_HOST, DOMAIN

_LOGGER = logging.getLogger(__name__)

STEP_SCHEMA = vol.Schema(
    {
        vol.Required(CONF_HOST, default="http://localhost:49152"): selector.TextSelector(),
        vol.Required(CONF_API_KEY): selector.TextSelector(
            selector.TextSelectorConfig(type=selector.TextSelectorType.PASSWORD)
        ),
        vol.Optional(CONF_CLIENT_ID, default="default"): selector.TextSelector(),
    }
)


class WhatsAppConfigFlow(ConfigFlow, domain=DOMAIN):
    """Handle a config flow for WhatsApp via Evolution API."""

    VERSION = 1

    async def async_step_user(self, user_input: dict[str, Any] | None = None) -> FlowResult:
        """Handle the configuration step."""
        errors: dict[str, str] = {}

        if user_input is not None:
            host = user_input[CONF_HOST].strip().rstrip("/")
            api_key = user_input[CONF_API_KEY]
            client_id = user_input.get(CONF_CLIENT_ID) or "default"

            can_connect, error_reason = await self._test_connection(host, api_key)
            if can_connect:
                await self.async_set_unique_id(host)
                self._abort_if_unique_id_configured()
                return self.async_create_entry(
                    title=f"WhatsApp ({client_id})",
                    data={CONF_HOST: host, CONF_API_KEY: api_key, CONF_CLIENT_ID: client_id},
                )
            errors["base"] = error_reason

        return self.async_show_form(
            step_id="user",
            data_schema=self.add_suggested_values_to_schema(STEP_SCHEMA, user_input),
            errors=errors,
        )

    async def _test_connection(self, host: str, api_key: str) -> tuple[bool, str]:
        """Verify Evolution API reachability and apikey."""
        session = async_get_clientsession(self.hass)
        url = f"{host}/instance/fetchInstances"
        try:
            async with session.get(url, headers={"apikey": api_key}, timeout=10) as resp:
                if resp.status in (401, 403):
                    return False, "invalid_auth"
                if resp.status >= 500:
                    return False, "server_error"
                if resp.status >= 400:
                    return False, "invalid_response"
        except (ClientError, TimeoutError) as err:
            _LOGGER.debug("Connection error talking to Evolution API %s: %s", url, err)
            return False, "cannot_connect"
        return True, ""
