"""The safety net itself: nothing here may reach the real world."""

import asyncio
import os
import socket

import aiohttp
import keyring
import pytest

from ge_ac import accounts
from protections import MemoryKeyring, RealNetworkError


def test_keychain_is_in_memory(keychain):
    assert isinstance(keyring.get_keyring(), MemoryKeyring)
    accounts.save_token("name@example.com", "a-token")
    assert list(keychain.values()) == ["a-token"]


@pytest.fixture
def blocked(protections):
    attempts = protections[1]
    yield attempts
    attempts.clear()  # these were on purpose


def test_sockets_are_blocked(blocked):
    with pytest.raises(RealNetworkError):
        socket.create_connection(("192.0.2.1", 443))
    with socket.socket() as s, pytest.raises(RealNetworkError):
        s.connect(("192.0.2.1", 443))
    assert len(blocked) == 2


def test_event_loop_connections_are_blocked(blocked):
    """asyncio connects non-blocking sockets itself, so check that path too."""

    async def connect():
        await asyncio.open_connection("192.0.2.1", 443)

    with pytest.raises(RealNetworkError):
        asyncio.run(connect())
    assert blocked


def test_aiohttp_is_blocked(blocked):
    async def fetch():
        async with aiohttp.ClientSession() as session:
            await session.get("https://192.0.2.1/")

    with pytest.raises((RealNetworkError, aiohttp.ClientError)):
        asyncio.run(fetch())
    assert blocked


def test_env_file_is_not_loaded(tmp_path, monkeypatch):
    (tmp_path / ".env").write_text("SMARTHQ_EMAIL=x@example.com\n")
    monkeypatch.chdir(tmp_path)
    with pytest.raises(ValueError, match="SMARTHQ_EMAIL"):
        accounts.account_from_env()
    assert "SMARTHQ_EMAIL" not in os.environ
