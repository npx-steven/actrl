"""Who to log in as, and the saved login in the macOS Keychain.

The Keychain holds two entries under the name in ``SERVICE``:

* ``"account"``: the email and region, as JSON.
* the email itself: GE's refresh token, which lets us connect without a password.

The password is never saved. If the Keychain can't be used, for example because
it is locked, the functions here log a warning instead of raising an error. The
app is then logged out, because every new connection reads the token from here.
"""

import json
import logging
import sys
from dataclasses import dataclass, field

import keyring
from keyring.errors import KeyringError, PasswordDeleteError

# The packaged app gets its own entries: macOS asks for permission when one
# program reads Keychain items that another one created. PyInstaller sets
# sys.frozen in the program it builds.
SERVICE = "AC Control" if getattr(sys, "frozen", False) else "ge-ac"
ACCOUNT_KEY = "account"

_LOGGER = logging.getLogger(__name__)


@dataclass
class Account:
    """A SmartHQ account.

    Attributes:
        email: The email the user logs in with.
        region: Where the account was made, "US" or "EU".
        password: Only filled in while logging in, and empty at any other time.
    """

    email: str
    region: str = "US"
    # repr=False keeps the password out of logs and error messages.
    password: str = field(default="", repr=False)


def load_account() -> Account | None:
    """Return the account that was logged in last, or None if there is none."""
    saved = _get(ACCOUNT_KEY)
    return Account(**json.loads(saved)) if saved else None


def save_account(account: Account) -> None:
    """Remember the account's email and region, but not its password."""
    _set(ACCOUNT_KEY, json.dumps({"email": account.email, "region": account.region}))


def load_token(email: str) -> str | None:
    """Return the saved refresh token for this email, or None if there is none."""
    return _get(email)


def save_token(email: str, token: str) -> bool:
    """Save GE's refresh token, replacing the previous one for this email.

    Returns:
        Whether macOS let us save it.
    """
    return _set(email, token)


def forget(account: Account) -> None:
    """Delete the account and its refresh token from the Keychain."""
    for key in (account.email, ACCOUNT_KEY):
        try:
            keyring.delete_password(SERVICE, key)
        except PasswordDeleteError:
            pass  # It wasn't saved.
        except KeyringError as e:
            _LOGGER.warning("Couldn't delete the saved login from Keychain: %s", e)


def _get(key: str) -> str | None:
    """Read one Keychain entry. None if it's missing or can't be read."""
    try:
        return keyring.get_password(SERVICE, key)
    except KeyringError as e:
        _LOGGER.warning("Couldn't read the saved login from Keychain: %s", e)
        return None


def _set(key: str, value: str) -> bool:
    """Write one Keychain entry. False, with a warning in the log, if that fails."""
    try:
        keyring.set_password(SERVICE, key, value)
    except KeyringError as e:
        _LOGGER.warning("Couldn't save the login to Keychain: %s", e)
        return False
    return True
