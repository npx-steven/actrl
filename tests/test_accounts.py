"""Account storage. The password must never be saved."""

import json
import sys

import keyring
import pytest
from keyring.errors import KeyringError

from ge_ac import accounts
from ge_ac.accounts import Account
from simulated_ge import EMAIL, PASSWORD


def test_nothing_saved():
    assert accounts.load_account() is None
    assert accounts.load_token(EMAIL) is None


def test_account_round_trip():
    accounts.save_account(Account(EMAIL, "EU"))
    assert accounts.load_account() == Account(EMAIL, "EU")


def test_password_is_never_saved(keychain):
    accounts.save_account(Account(EMAIL, "US", PASSWORD))
    accounts.save_token(EMAIL, "a-token")
    assert PASSWORD not in repr(keychain)
    assert accounts.load_account().password == ""
    saved = json.loads(keychain[accounts.SERVICE, accounts.ACCOUNT_KEY])
    assert saved == {"email": EMAIL, "region": "US"}


def test_password_is_not_in_repr():
    assert PASSWORD not in repr(Account(EMAIL, "US", PASSWORD))


def test_newest_token_wins():
    accounts.save_token(EMAIL, "old")
    accounts.save_token(EMAIL, "new")
    assert accounts.load_token(EMAIL) == "new"


def test_forget_deletes_everything(keychain, logged_in):
    accounts.forget(logged_in)
    assert keychain == {}


def test_forget_when_nothing_is_saved():
    accounts.forget(Account(EMAIL))


def test_locked_keychain_is_survivable(monkeypatch, caplog):
    def refuse(*_):
        raise KeyringError("locked")

    for name in ("get_password", "set_password", "delete_password"):
        monkeypatch.setattr(keyring, name, refuse)
    account = Account(EMAIL, "US", PASSWORD)
    accounts.save_account(account)
    accounts.save_token(EMAIL, "a-token")
    accounts.forget(account)
    assert accounts.load_account() is None
    assert accounts.load_token(EMAIL) is None
    assert "locked" in caplog.text
    assert PASSWORD not in caplog.text


def test_account_from_env(cli_env):
    assert accounts.account_from_env() == Account(EMAIL, "US", PASSWORD)


@pytest.mark.parametrize("name", ["SMARTHQ_EMAIL", "SMARTHQ_REGION", "SMARTHQ_PASS"])
def test_account_from_env_names_what_is_missing(cli_env, monkeypatch, name):
    monkeypatch.delenv(name)
    with pytest.raises(ValueError, match=name) as error:
        accounts.account_from_env()
    assert PASSWORD not in str(error.value)


def test_each_packaged_program_has_its_own_login(monkeypatch):
    assert accounts._service() == "ge-ac"
    monkeypatch.setattr(sys, "frozen", True, raising=False)
    monkeypatch.setattr(sys, "executable", "/Applications/AC Menu.app/Contents/MacOS/AC Menu")
    assert accounts._service() == "AC Menu"
    monkeypatch.setattr(sys, "executable", "/Applications/AC Control.app/Contents/Resources/ac-helper/ac-helper")
    assert accounts._service() == "AC Control"
