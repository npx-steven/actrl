import gehomesdk
import keyring
import pytest

from ge_ac import accounts, controller
from protections import MemoryKeyring, protect
from simulated_ge import EMAIL, SAVED_TOKEN, SimCloud, portable


@pytest.fixture(autouse=True)
def protections(monkeypatch):
    """Blocks the real Keychain and network. Yields (fake Keychain, blocked)."""
    saved, blocked = protect(monkeypatch)
    assert keyring.get_keyring() is saved
    # The SDK shares appliances between clients, so they'd leak between tests
    gehomesdk.GeAppliance._appliance_cache.clear()
    yield saved, blocked
    assert not blocked, f"Tried to use the real network: {blocked}"


@pytest.fixture
def keychain(protections) -> dict[tuple[str, str], str]:
    saved: MemoryKeyring = protections[0]
    return saved.items


@pytest.fixture
def ac():
    return portable()


@pytest.fixture
def cloud(monkeypatch, ac):
    """The simulated GE cloud, with the real portable unit on the account."""
    cloud = SimCloud([ac])
    cloud.install(monkeypatch)
    return cloud


@pytest.fixture
def logged_in():
    """A login saved earlier: account and token, no password."""
    account = accounts.Account(EMAIL, "US")
    accounts.save_account(account)
    accounts.save_token(EMAIL, SAVED_TOKEN)
    return account


@pytest.fixture
def quick_timeout(monkeypatch):
    """Give up on an unanswered command after 0.3 s instead of 10."""
    monkeypatch.setattr(controller, "COMMAND_SECONDS", 0.3)
