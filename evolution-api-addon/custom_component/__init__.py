"""Custom integration to send messages through an Evolution API server/add-on."""

from __future__ import annotations

import logging
from typing import Any

import voluptuous as vol
from aiohttp import ClientError

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, ServiceCall
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import config_validation as cv
from homeassistant.helpers.aiohttp_client import async_get_clientsession
from homeassistant.helpers.typing import ConfigType

from .const import (
    CONF_API_KEY,
    CONF_CLIENT_ID,
    CONF_CLIENT_ID_SNAKE,
    CONF_HOST,
    DEFAULT_PORT,
    DOMAIN,
    SERVICE_SEND_AUDIO,
    SERVICE_SEND_MEDIA,
    SERVICE_SEND_MESSAGE,
)

_LOGGER = logging.getLogger(__name__)

API_SCHEMA = vol.Schema(
    {
        vol.Required(CONF_HOST): cv.string,
        vol.Required(CONF_API_KEY): cv.string,
        vol.Optional(CONF_CLIENT_ID, default="default"): cv.string,
    }
)

CONFIG_SCHEMA = vol.Schema({DOMAIN: API_SCHEMA}, extra=vol.ALLOW_EXTRA)

SERVICE_COMMON_FIELDS = {
    vol.Optional("apikey", default=""): cv.string,
    vol.Optional(CONF_CLIENT_ID, default=""): cv.string,
    vol.Optional("delay", default=1200): vol.All(vol.Coerce(int), vol.Range(min=0)),
    vol.Optional("linkPreview", default=False): cv.boolean,
}

SERVICE_SEND_MESSAGE_SCHEMA = vol.Schema(
    {vol.Required("to"): cv.string, vol.Required("message"): cv.string, **SERVICE_COMMON_FIELDS}
)
SERVICE_SEND_MEDIA_SCHEMA = vol.Schema(
    {
        vol.Required("to"): cv.string,
        vol.Required("media"): cv.string,
        vol.Required("mediatype"): cv.string,
        vol.Optional("mimetype", default=""): cv.string,
        vol.Optional("caption", default=""): cv.string,
        vol.Optional("fileName", default=""): cv.string,
        **SERVICE_COMMON_FIELDS,
    }
)
SERVICE_SEND_AUDIO_SCHEMA = vol.Schema(
    {vol.Required("to"): cv.string, vol.Required("audio"): cv.string, **SERVICE_COMMON_FIELDS}
)


def normalized_host(value: str | None) -> str:
    """Return host URL without trailing slash (strip accidental scheme duplicates)."""
    url = (value or f"http://localhost:{DEFAULT_PORT}").strip().rstrip("/")
    return url


def _settings_from_mapping(mapping: dict[str, Any]) -> dict[str, str]:
    """Extract normalized connection settings."""
    client_id = mapping.get(CONF_CLIENT_ID) or mapping.get(CONF_CLIENT_ID_SNAKE) or "default"
    return {
        CONF_HOST: normalized_host(mapping.get(CONF_HOST)),
        CONF_API_KEY: str(mapping.get(CONF_API_KEY) or ""),
        CONF_CLIENT_ID: client_id,
    }


async def async_setup(hass: HomeAssistant, config: ConfigType) -> bool:
    """Set up integration from configuration.yaml (backward compatibility)."""
    current = hass.data.setdefault(DOMAIN, {})
    if config.get(DOMAIN):
        current.update(_settings_from_mapping(config[DOMAIN]))

    _async_register_services(hass)
    return True


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    """Set up integration from a UI config entry."""
    hass.data.setdefault(DOMAIN, {}).update(_settings_from_mapping(dict(entry.data)))
    _async_register_services(hass)
    entry.async_on_unload(entry.add_update_listener(_async_entry_updated))
    return True


async def async_unload_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    """Unload a config entry."""
    return True


async def _async_entry_updated(hass: HomeAssistant, entry: ConfigEntry) -> None:
    """Reload when config entry changes."""
    await hass.config_entries.async_reload(entry.entry_id)


def _async_register_services(hass: HomeAssistant) -> None:
    """Register service actions once (idempotent)."""
    session = async_get_clientsession(hass)

    async def _send(call: ServiceCall, endpoint: str, payload: dict[str, Any]) -> None:
        current = hass.data.get(DOMAIN, {})
        api_key = call.data.get("apikey") or current.get(CONF_API_KEY) or ""
        client_id = call.data.get(CONF_CLIENT_ID) or current.get(CONF_CLIENT_ID) or "default"
        host = current.get(CONF_HOST) or f"http://localhost:{DEFAULT_PORT}"
        url = f"{host}/message/{endpoint}/{client_id}"

        headers = {"Content-Type": "application/json", "apikey": api_key}
        try:
            async with session.post(url, json=payload, headers=headers, timeout=30) as resp:
                if not (200 <= resp.status < 300):
                    body = await resp.text()
                    raise HomeAssistantError(
                        f"Evolution API retornou HTTP {resp.status} em {endpoint}: {body[:300]}"
                    )
        except (ClientError, TimeoutError) as err:
            raise HomeAssistantError(
                f"Falha de conexão com a Evolution API ({url}): {err}"
            ) from err

    async def send_message(call: ServiceCall) -> None:
        await _send(
            call,
            "sendText",
            {
                "number": call.data["to"].split("@")[0],
                "text": call.data["message"],
                "delay": call.data.get("delay", 1200),
                "linkPreview": call.data.get("linkPreview", False),
            },
        )

    async def send_media(call: ServiceCall) -> None:
        await _send(
            call,
            "sendMedia",
            {
                "number": call.data["to"].split("@")[0],
                "mediatype": call.data["mediatype"],
                "mimetype": call.data.get("mimetype") or "",
                "caption": call.data.get("caption") or "",
                "media": call.data["media"],
                "fileName": call.data.get("fileName") or "",
                "delay": call.data.get("delay", 1200),
                "linkPreview": call.data.get("linkPreview", False),
            },
        )

    async def send_audio(call: ServiceCall) -> None:
        await _send(
            call,
            "sendWhatsAppAudio",
            {
                "number": call.data["to"].split("@")[0],
                "audio": call.data["audio"],
                "delay": call.data.get("delay", 1200),
                "linkPreview": call.data.get("linkPreview", False),
            },
        )

    if not hass.services.has_service(DOMAIN, SERVICE_SEND_MESSAGE):
        hass.services.async_register(
            DOMAIN, SERVICE_SEND_MESSAGE, send_message, schema=SERVICE_SEND_MESSAGE_SCHEMA
        )
    if not hass.services.has_service(DOMAIN, SERVICE_SEND_MEDIA):
        hass.services.async_register(
            DOMAIN, SERVICE_SEND_MEDIA, send_media, schema=SERVICE_SEND_MEDIA_SCHEMA
        )
    if not hass.services.has_service(DOMAIN, SERVICE_SEND_AUDIO):
        hass.services.async_register(
            DOMAIN, SERVICE_SEND_AUDIO, send_audio, schema=SERVICE_SEND_AUDIO_SCHEMA
        )
