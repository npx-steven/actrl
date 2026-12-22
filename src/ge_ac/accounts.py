"""Who to log in as, and the saved login in the macOS Keychain.

The CLI reads the account from .env. The menu bar app asks for it and saves the
email, region and GE's refresh token. The password is never saved.
"""

import json
import logging
import os
import sys
from dataclasses import dataclass, field
from pathlib import Path

import keyring
from dotenv import load_dotenv
from keyring.errors import KeyringError, PasswordDeleteError



def _service() -> str:
    """The name of our Keychain entries.

    Each packaged program gets its own: macOS asks for permission when one
    program reads Keychain items that another one created, and logging out of
    one app shouldn't log out the other.
    """
    if not getattr(sys, "frozen", False):
        return "ge-ac"
    return "AC Control" if Path(sys.executable).name == "ac-helper" else "AC Menu"


SERVICE = _service()
ACCOUNT_KEY = "account"

_LOGGER = logging.getLogger(__name__)


@dataclass
class Account:
    email: str
    region: str = "US"
    password: str = field(default="", repr=False)


def account_from_env() -> Account:
    load_dotenv()
    names = ("SMARTHQ_EMAIL", "SMARTHQ_REGION", "SMARTHQ_PASS")
    missing = [name for name in names if not os.environ.get(name)]
    if missing:
        raise ValueError(f"Missing {', '.join(missing)} (set in .env)")
    return Account(*(os.environ[name] for name in names))


def load_account() -> Account | None:
    saved = _get(ACCOUNT_KEY)
    return Account(**json.loads(saved)) if saved else None


def save_account(account: Account) -> None:
    _set(ACCOUNT_KEY, json.dumps({"email": account.email, "region": account.region}))


def load_token(email: str) -> str | None:
    return _get(email)


def save_token(email: str, token: str) -> None:
    _set(email, token)


def forget(account: Account) -> None:
    """Delete the saved login."""
    for key in (account.email, ACCOUNT_KEY):
        try:
            keyring.delete_password(SERVICE, key)
        except PasswordDeleteError:
            pass  # wasn't saved
        except KeyringError as e:
            _LOGGER.warning("Couldn't delete the saved login from Keychain: %s", e)


def _get(key: str) -> str | None:
    try:
        return keyring.get_password(SERVICE, key)
    except KeyringError as e:
        _LOGGER.warning("Couldn't read the saved login from Keychain: %s", e)
        return None


def _set(key: str, value: str) -> None:
    try:
        keyring.set_password(SERVICE, key, value)
    except KeyringError as e:
        _LOGGER.warning("Couldn't save the login to Keychain: %s", e)
