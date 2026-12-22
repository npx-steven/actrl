"""Keeps tests away from the real Keychain, GE's servers and the real .env.

Used by conftest.py, and by helper_process.py for tests that start the helper
as its own process.
"""

import socket

import keyring
from keyring.backend import KeyringBackend
from keyring.errors import PasswordDeleteError


class RealNetworkError(AssertionError):
    pass


class MemoryKeyring(KeyringBackend):
    priority = 1

    def __init__(self):
        super().__init__()
        self.items: dict[tuple[str, str], str] = {}

    def get_password(self, service: str, username: str) -> str | None:
        return self.items.get((service, username))

    def set_password(self, service: str, username: str, password: str) -> None:
        self.items[service, username] = password

    def delete_password(self, service: str, username: str) -> None:
        try:
            del self.items[service, username]
        except KeyError:
            raise PasswordDeleteError("not saved") from None


def protect(monkeypatch) -> tuple[MemoryKeyring, list[str]]:
    """Install everything. Returns the fake Keychain and the blocked connections.

    The code under test may catch the error, so callers also check the list.
    """
    saved = MemoryKeyring()
    monkeypatch.setattr(keyring.core, "_keyring_backend", saved)

    blocked: list[str] = []

    def block(*args, **_):
        blocked.append(repr(args[1:] or args))
        raise RealNetworkError(f"A test tried to use the real network: {blocked[-1]}")

    for name in ("connect", "connect_ex", "sendto"):
        monkeypatch.setattr(socket.socket, name, block)
    for name in ("create_connection", "getaddrinfo", "gethostbyname"):
        monkeypatch.setattr(socket, name, block)

    from ge_ac import accounts

    monkeypatch.setenv("PYTHON_DOTENV_DISABLED", "1")
    monkeypatch.setattr(accounts, "load_dotenv", lambda *_, **__: False)
    for name in ("SMARTHQ_EMAIL", "SMARTHQ_PASS", "SMARTHQ_REGION"):
        monkeypatch.delenv(name, raising=False)

    return saved, blocked
