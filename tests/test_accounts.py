"""Account storage. The password must never be saved."""

import json

import keyring
from keyring.errors import KeyringError

from ge_ac import accounts
from ge_ac.accounts import Account
from simulated_ge import EMAIL, PASSWORD


def test_nothing_saved():
    assert accounts.load_account() is None


def test_account_round_trip():
    assert accounts.save_account(Account(EMAIL, "EU", token="a-token"))
    saved = accounts.load_account()
    assert (saved.email, saved.region, saved.token) == (EMAIL, "EU", "a-token")


def test_password_is_never_saved(keychain):
    accounts.save_account(Account(EMAIL, "US", PASSWORD, "a-token"))
    assert PASSWORD not in repr(keychain)
    assert accounts.load_account().password == ""


def test_everything_is_in_one_entry(keychain):
    """After an update, macOS asks the user about every entry."""
    accounts.save_account(Account(EMAIL, "US", token="a-token"))
    [(key, saved)] = keychain.items()
    assert key == (accounts.SERVICE, accounts.ACCOUNT_KEY)
    assert json.loads(saved) == {"email": EMAIL, "region": "US", "token": "a-token"}


def test_secrets_are_not_in_repr():
    text = repr(Account(EMAIL, "US", PASSWORD, "a-token"))
    assert PASSWORD not in text and "a-token" not in text


def test_newest_login_wins(keychain):
    accounts.save_account(Account(EMAIL, "US", token="old"))
    accounts.save_account(Account("other@example.com", "EU", token="new"))
    assert accounts.load_account() == Account("other@example.com", "EU")
    assert accounts.load_account().token == "new"
    assert len(keychain) == 1


def test_forget_deletes_everything(keychain, logged_in):
    accounts.forget_account()
    assert keychain == {}


def test_forget_when_nothing_is_saved():
    accounts.forget_account()


def test_locked_keychain_is_survivable(monkeypatch, caplog):
    def refuse(*_):
        raise KeyringError("locked")

    for name in ("get_password", "set_password", "delete_password"):
        monkeypatch.setattr(keyring, name, refuse)
    assert not accounts.save_account(Account(EMAIL, "US", PASSWORD, "a-token"))
    accounts.forget_account()
    assert accounts.load_account() is None
    assert caplog.text.count("locked") == 3
    assert PASSWORD not in caplog.text and "a-token" not in caplog.text
