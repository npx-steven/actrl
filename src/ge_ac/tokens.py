"""Keeps the SmartHQ refresh token in the macOS Keychain."""

import logging

import keyring
from keyring.errors import KeyringError

SERVICE = "ge-ac"

_LOGGER = logging.getLogger(__name__)


def load_token(email: str) -> str | None:
    try:
        return keyring.get_password(SERVICE, email)
    except KeyringError as e:
        _LOGGER.warning("Couldn't read the saved login from Keychain: %s", e)
        return None


def save_token(email: str, token: str) -> None:
    try:
        keyring.set_password(SERVICE, email, token)
    except KeyringError as e:
        _LOGGER.warning("Couldn't save the login to Keychain: %s", e)
