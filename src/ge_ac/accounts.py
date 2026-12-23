"""Who to log in as, and the saved login in the macOS Keychain.

The Keychain holds a single entry, under the name in ``SERVICE``. It is JSON with
the email, the region, and GE's refresh token, which lets us connect without a
password. After an update of the app, macOS asks the user about every entry that
the app reads. That is why there is only one, and why the helper reads it once,
when it starts.

The password is never saved. If the Keychain can't be used, for example because
it is locked, the functions here log a warning instead of raising an error.
"""

import json
import logging
import sys
from dataclasses import dataclass, field

import keyring
from keyring.errors import KeyringError, PasswordDeleteError

# The packaged app gets its own entry: macOS asks for permission when one
# program reads Keychain items that another one created. PyInstaller sets
# sys.frozen in the program it builds.
SERVICE = "ACtrl" if getattr(sys, "frozen", False) else "ge-ac"
ACCOUNT_KEY = "account"

_LOGGER = logging.getLogger(__name__)


@dataclass
class Account:
    """A SmartHQ account.

    Attributes:
        email: The email the user logs in with.
        region: Where the account was made, "US" or "EU".
        password: Only filled in while logging in, and empty at any other time.
        token: GE's newest refresh token, or empty if there is none. It changes
            often, so accounts that differ only in their token count as equal.
    """

    email: str
    region: str = "US"
    # repr=False keeps the password and token out of logs and error messages.
    password: str = field(default="", repr=False)
    token: str = field(default="", repr=False, compare=False)


def load_account() -> Account | None:
    """Return the account that was logged in last, or None if there is none.

    None can also mean that the Keychain can't be read.
    """
    try:
        saved = keyring.get_password(SERVICE, ACCOUNT_KEY)
    except KeyringError as e:
        _LOGGER.warning("Couldn't read the saved login from Keychain: %s", e)
        return None
    return Account(**json.loads(saved)) if saved else None


def save_account(account: Account) -> bool:
    """Save the account and its token, but not its password.

    This replaces whichever account was saved before.

    Returns:
        Whether macOS let us save it.
    """
    login = {"email": account.email, "region": account.region, "token": account.token}
    try:
        keyring.set_password(SERVICE, ACCOUNT_KEY, json.dumps(login))
    except KeyringError as e:
        _LOGGER.warning("Couldn't save the login to Keychain: %s", e)
        return False
    return True


def forget_account() -> None:
    """Delete the saved account and its token from the Keychain."""
    try:
        keyring.delete_password(SERVICE, ACCOUNT_KEY)
    except PasswordDeleteError:
        pass  # It wasn't saved.
    except KeyringError as e:
        _LOGGER.warning("Couldn't delete the saved login from Keychain: %s", e)
