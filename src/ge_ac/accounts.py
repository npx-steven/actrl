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

    None can also mean that the Keychain can't be read, or that the entry is
    damaged. The next login then replaces it.
    """
    try:
        saved = keyring.get_password(SERVICE, ACCOUNT_KEY)
    except KeyringError as e:
        _LOGGER.warning("Couldn't read the saved login from Keychain: %s", e)
        return None
    if not saved:
        return None
    try:
        login = json.loads(saved)
        account = Account(login["email"], login.get("region", "US"), token=login.get("token", ""))
        if not all(type(text) is str for text in (account.email, account.region, account.token)):
            raise TypeError("a value isn't text")
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError) as e:
        # Only the kind of error: its text could contain part of the token.
        _LOGGER.warning("The saved login in Keychain is damaged: %s", type(e).__name__)
        return None
    return account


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


def forget_account() -> bool:
    """Delete the saved account and its token from the Keychain.

    Returns:
        Whether it is gone, which is also true if nothing was saved.
    """
    try:
        try:
            keyring.delete_password(SERVICE, ACCOUNT_KEY)
        except PasswordDeleteError:
            # Either nothing was saved or macOS refused. Only a look can tell.
            if keyring.get_password(SERVICE, ACCOUNT_KEY) is not None:
                raise
    except KeyringError as e:
        _LOGGER.warning("Couldn't delete the saved login from Keychain: %s", e)
        return False
    return True
